from datetime import datetime, timedelta, timezone
from uuid import UUID
from zoneinfo import ZoneInfo

from app import worker
from app.core.enums import DoseStatus, RecordStatus
from app.core.types import utcnow
from app.models import CaregiverNotification, ReminderSchedule, ScheduledDose
from app.services import doses
from tests.test_fixes import make_paired_phone
from tests.test_permissions import link_caregiver, setup


def _create_med_and_schedule(client, headers, name="Panadol", times=None, repeat="daily", patient_id=None):
    payload = {"name": name, "strength": "500 mg", "instructions": "After food"}
    if patient_id:
        payload["patient_id"] = patient_id
    r_med = client.post("/medicines", json=payload, headers=headers)
    assert r_med.status_code == 201, r_med.text
    mid = r_med.json()["medicine_id"]
    r_sched = client.post(
        f"/medicines/{mid}/schedule",
        json={"times": times or ["08:00"], "repeat": repeat},
        headers=headers,
    )
    assert r_sched.status_code == 200, r_sched.text
    return mid


def test_timezone_generation_karachi_and_london(client, api, db, monkeypatch):
    # Freeze utcnow() at 2026-01-10 00:00:00 UTC (winter in London: UTC+0; Karachi: UTC+5)
    fixed_winter = datetime(2026, 1, 10, 0, 0, tzinfo=timezone.utc)
    monkeypatch.setattr("app.services.doses.utcnow", lambda: fixed_winter)

    p_khi = api.signup("Patient", "Ali", "ali@example.com")
    mid_khi = _create_med_and_schedule(client, p_khi["h"], times=["08:00"], repeat="daily")
    sched_khi = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_khi)).one()
    khi_doses = (
        db.query(ScheduledDose)
        .filter_by(schedule_id=sched_khi.schedule_id)
        .order_by(ScheduledDose.scheduled_time)
        .all()
    )
    assert len(khi_doses) == 7
    assert khi_doses[0].scheduled_time == datetime(2026, 1, 10, 3, 0, tzinfo=timezone.utc)

    p_lon = api.signup("Patient", "Bob", "bob@example.com")
    assert client.put("/profile", json={"timezone": "Europe/London"}, headers=p_lon["h"]).status_code == 200
    mid_lon = _create_med_and_schedule(client, p_lon["h"], times=["08:00"], repeat="daily")
    sched_lon = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_lon)).one()
    lon_winter = (
        db.query(ScheduledDose)
        .filter_by(schedule_id=sched_lon.schedule_id)
        .order_by(ScheduledDose.scheduled_time)
        .first()
    )
    assert lon_winter.scheduled_time == datetime(2026, 1, 10, 8, 0, tzinfo=timezone.utc)

    # In summer (BST = UTC+1), 08:00 Europe/London becomes 07:00 UTC
    fixed_summer = datetime(2026, 7, 10, 0, 0, tzinfo=timezone.utc)
    monkeypatch.setattr("app.services.doses.utcnow", lambda: fixed_summer)
    r_upd = client.post(
        f"/medicines/{mid_lon}/schedule",
        json={"times": ["08:00"], "repeat": "daily"},
        headers=p_lon["h"],
    )
    assert r_upd.status_code == 200
    lon_summer = (
        db.query(ScheduledDose)
        .filter(ScheduledDose.schedule_id == sched_lon.schedule_id, ScheduledDose.scheduled_time >= fixed_summer)
        .order_by(ScheduledDose.scheduled_time)
        .first()
    )
    assert lon_summer.scheduled_time == datetime(2026, 7, 10, 7, 0, tzinfo=timezone.utc)
    assert lon_summer.scheduled_time.astimezone(ZoneInfo("Europe/London")).hour == 8


def test_repeat_weekdays_and_schedule_replace_keeps_no_duplicates(client, api, db, monkeypatch):
    fixed_now = datetime(2026, 12, 7, 0, 0, tzinfo=timezone.utc)  # Monday
    monkeypatch.setattr("app.services.doses.utcnow", lambda: fixed_now)

    p = api.signup("Patient", "Ali", "ali@example.com")
    mid = _create_med_and_schedule(client, p["h"], times=["08:00"], repeat="days:1,3,5")
    sched = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid)).one()
    rows = db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).order_by(ScheduledDose.scheduled_time).all()
    tz = ZoneInfo("Asia/Karachi")
    weekdays = [r.scheduled_time.astimezone(tz).isoweekday() for r in rows]
    assert weekdays == [1, 3, 5]

    # Mark the first future dose as Taken (e.g. answered early) and re-save schedule with new time
    rows[0].response = DoseStatus.Taken
    rows[0].responded_at = fixed_now
    db.commit()

    # Calling set_schedule twice creates no duplicates and replaces only future unanswered doses
    r1 = client.post(f"/medicines/{mid}/schedule", json={"times": ["09:00"], "repeat": "days:1,3,5"}, headers=p["h"])
    r2 = client.post(f"/medicines/{mid}/schedule", json={"times": ["09:00"], "repeat": "days:1,3,5"}, headers=p["h"])
    assert r1.status_code == 200 and r2.status_code == 200

    after = (
        db.query(ScheduledDose)
        .filter_by(schedule_id=sched.schedule_id)
        .order_by(ScheduledDose.scheduled_time)
        .all()
    )
    times = [r.scheduled_time for r in after]
    assert len(times) == len(set(times))
    # Answered 08:00 dose stayed; 3 unanswered 09:00 doses were generated
    assert len(after) == 4
    assert after[0].response == DoseStatus.Taken
    assert [r.scheduled_time.astimezone(tz).hour for r in after[1:]] == [9, 9, 9]


def test_edit_pauses_and_clears_future_doses_confirm_resumes_and_extend_works(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    mid = _create_med_and_schedule(client, p["h"], times=["08:00", "20:00"], repeat="daily")
    sched = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid)).one()
    assert db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).count() >= 10

    # Add one already-answered future dose to verify clear_future_doses preserves answered doses
    answered = db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).first()
    answered.response = DoseStatus.Taken
    db.commit()

    # Editing Confirmed medicine -> Unreviewed, schedule paused, future unanswered doses removed
    r_upd = client.put(f"/medicines/{mid}", json={"instructions": "With water"}, headers=p["h"])
    assert r_upd.status_code == 200
    assert r_upd.json()["status"] == RecordStatus.Unreviewed
    assert r_upd.json()["schedule"]["paused"] is True
    db.expire_all()
    remaining = db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).all()
    assert len(remaining) == 1 and remaining[0].dose_id == answered.dose_id

    # extend_dose_windows skips paused schedules
    assert doses.extend_dose_windows(db) == 0

    # Confirming resumes schedule and regenerates future doses without duplicating answered slot
    r_conf = client.put(f"/medicines/{mid}/confirm", headers=p["h"])
    assert r_conf.status_code == 200
    assert r_conf.json()["status"] == RecordStatus.Confirmed
    assert r_conf.json()["schedule"]["paused"] is False
    assert db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).count() >= 10


def test_mark_not_confirmed_after_60_minutes_only_and_worker_job(client, api, db):
    patient, caregiver = setup(api)
    link_caregiver(
        client,
        patient,
        caregiver,
        [{"section": "MyMedicines", "can_view": True, "can_edit": False}],
    )
    mid = _create_med_and_schedule(client, patient["h"], times=["08:00"], repeat="daily")
    sched = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid)).one()
    dose_list = (
        db.query(ScheduledDose)
        .filter_by(schedule_id=sched.schedule_id)
        .order_by(ScheduledDose.scheduled_time)
        .all()
    )
    due_past = dose_list[0]
    still_open = dose_list[1]
    due_past.scheduled_time = utcnow() - timedelta(minutes=61)
    still_open.scheduled_time = utcnow() - timedelta(minutes=59)
    db.commit()

    worker.not_confirmed_job(db)
    db.expire_all()
    assert db.get(ScheduledDose, due_past.dose_id).response == DoseStatus.NotConfirmed
    assert db.get(ScheduledDose, still_open.dose_id).response is None
    assert db.query(CaregiverNotification).count() == 1


def test_dose_status_rules_late_idempotent_overwrite_and_windows(client, api, db):
    patient, caregiver = setup(api)
    link_caregiver(
        client,
        patient,
        caregiver,
        [{"section": "MyMedicines", "can_view": True, "can_edit": True}],
    )
    mid = _create_med_and_schedule(client, patient["h"], times=["08:00", "20:00"], repeat="daily")
    sched = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid)).one()
    all_doses = (
        db.query(ScheduledDose)
        .filter_by(schedule_id=sched.schedule_id)
        .order_by(ScheduledDose.scheduled_time)
        .all()
    )
    d1, d2, d3 = all_doses[0], all_doses[1], all_doses[2]
    now = utcnow()
    d1.scheduled_time = now - timedelta(hours=8)
    d2.scheduled_time = now - timedelta(hours=3)
    d3.scheduled_time = now - timedelta(minutes=30)
    db.commit()

    # Future responded_at (> +5 min) -> 422 future_time
    r_fut = client.post(
        f"/doses/{d3.dose_id}/status",
        json={"response": "Taken", "responded_at": (now + timedelta(minutes=10)).isoformat()},
        headers=patient["h"],
    )
    assert r_fut.status_code == 422 and r_fut.json()["detail"]["code"] == "future_time"

    # Answer > 15 min early -> 409 too_early
    r_early = client.post(
        f"/doses/{d3.dose_id}/status",
        json={"response": "Taken", "responded_at": (d3.scheduled_time - timedelta(minutes=16)).isoformat()},
        headers=patient["h"],
    )
    assert r_early.status_code == 409 and r_early.json()["detail"]["code"] == "too_early"

    # NotConfirmed before 60 minutes -> 422 window_open
    r_open = client.post(
        f"/doses/{d3.dose_id}/status",
        json={"response": "NotConfirmed", "responded_at": now.isoformat()},
        headers=patient["h"],
    )
    assert r_open.status_code == 422 and r_open.json()["detail"]["code"] == "window_open"

    # Answer at or after next dose time -> 409 too_late
    r_too_late = client.post(
        f"/doses/{d1.dose_id}/status",
        json={"response": "Taken", "responded_at": d2.scheduled_time.isoformat()},
        headers=patient["h"],
    )
    assert r_too_late.status_code == 409 and r_too_late.json()["detail"]["code"] == "too_late"

    # Real late answer before next dose is kept with late=True (including overriding NotConfirmed)
    d2.response = DoseStatus.NotConfirmed
    db.commit()
    r_late = client.post(
        f"/doses/{d2.dose_id}/status",
        json={"response": "Taken", "responded_at": (d2.scheduled_time + timedelta(minutes=75)).isoformat()},
        headers=patient["h"],
    )
    assert r_late.status_code == 200
    body_late = r_late.json()
    assert body_late["response"] == DoseStatus.Taken and body_late["late"] is True
    assert body_late["medicine_name"] == "Panadol"

    # Sending same answer twice changes nothing (no extra notification)
    notifs_before = db.query(CaregiverNotification).count()
    r_dup = client.post(
        f"/doses/{d2.dose_id}/status",
        json={"response": "Taken", "responded_at": (d2.scheduled_time + timedelta(minutes=75)).isoformat()},
        headers=patient["h"],
    )
    assert r_dup.status_code == 200 and r_dup.json()["response"] == DoseStatus.Taken
    assert db.query(CaregiverNotification).count() == notifs_before

    # NotConfirmed never overwrites Taken or Skipped
    r_nc = client.post(
        f"/doses/{d2.dose_id}/status",
        json={"response": "NotConfirmed", "responded_at": now.isoformat()},
        headers=patient["h"],
    )
    assert r_nc.status_code == 200 and r_nc.json()["response"] == DoseStatus.Taken
    assert db.query(CaregiverNotification).count() == notifs_before

    # Offline answer recorded on time (within 60 min) synced hours later -> late=False, even after NotConfirmed & d2!
    d1.response = DoseStatus.NotConfirmed
    db.commit()
    r_offline = client.post(
        f"/doses/{d1.dose_id}/status",
        json={"response": "Skipped", "responded_at": (d1.scheduled_time + timedelta(minutes=10)).isoformat()},
        headers=patient["h"],
    )
    assert r_offline.status_code == 200
    assert r_offline.json()["response"] == DoseStatus.Skipped
    assert r_offline.json()["late"] is False


def test_only_patient_can_answer_and_feature_disabled_blocks_phone(client, api, db):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone_disabled = make_paired_phone(client, sara, ["PersonalHealthWallet"], name="Nana")
    mid = _create_med_and_schedule(client, sara["h"], times=["08:00"], repeat="daily", patient_id=pid)
    sched = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid)).one()
    dose = db.query(ScheduledDose).filter_by(schedule_id=sched.schedule_id).first()
    dose.scheduled_time = utcnow() - timedelta(minutes=5)
    db.commit()

    # Caregiver cannot call GET /doses (403 patient_only) or answer a dose (403 access_denied)
    r_cg_list = client.get("/doses", headers=sara["h"])
    assert r_cg_list.status_code == 403 and r_cg_list.json()["detail"]["code"] == "patient_only"
    r_cg_ans = client.post(
        f"/doses/{dose.dose_id}/status",
        json={"response": "Taken", "responded_at": utcnow().isoformat()},
        headers=sara["h"],
    )
    assert r_cg_ans.status_code == 403 and r_cg_ans.json()["detail"]["code"] == "access_denied"

    # Patient on caregiver-created profile without MedicineReminders gets 403 on GET /doses & POST /doses/{id}/status
    assert client.get("/doses", headers=phone_disabled).status_code == 403
    r_phone_ans = client.post(
        f"/doses/{dose.dose_id}/status",
        json={"response": "Taken", "responded_at": utcnow().isoformat()},
        headers=phone_disabled,
    )
    assert r_phone_ans.status_code == 403 and r_phone_ans.json()["detail"]["code"] == "access_denied"

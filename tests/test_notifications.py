"""Phase 6 tests: caregiver dose notifications, settings, visibility, and mocked FCM push delivery."""
import logging
from datetime import timedelta
from uuid import UUID

import firebase_admin
import pytest
from firebase_admin import messaging

from app import worker
from app.core.config import settings
from app.core.types import utcnow
from app.models import CaregiverNotification, DeviceToken, ReminderSchedule, ScheduledDose
from app.services import push
from tests.test_fixes import make_paired_phone
from tests.test_permissions import link_caregiver, setup


@pytest.fixture
def mock_fcm(monkeypatch):
    """Patch firebase_admin so tests capture FCM pushes without network calls or credential files."""
    sent = []
    fake_app = object()
    monkeypatch.setattr(push, "_app", None)
    monkeypatch.setattr(settings, "fcm_credentials_path", "/fake/firebase-service-account.json")
    monkeypatch.setattr(firebase_admin.credentials, "Certificate", lambda path: {"path": path})
    monkeypatch.setattr(firebase_admin, "initialize_app", lambda cred: fake_app)

    def _fake_send(message, app=None):
        sent.append((message, app))
        return "projects/elderly-test/messages/1"

    monkeypatch.setattr(messaging, "send", _fake_send)
    yield sent, fake_app
    push._app = None


def _setup_patient_medicine_and_doses(client, db, patient, name="Atorvastatin", strength="20 mg"):
    mid = client.post(
        "/medicines",
        json={"name": name, "strength": strength, "instructions": "Take at night"},
        headers=patient["h"],
    ).json()["medicine_id"]
    r = client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00", "20:00"], "repeat": "daily"},
                    headers=patient["h"])
    assert r.status_code == 200, r.text
    doses = db.query(ScheduledDose).order_by(ScheduledDose.scheduled_time).all()
    for idx, d in enumerate(doses):
        d.scheduled_time = utcnow() - timedelta(minutes=10) if idx == 0 else utcnow() + timedelta(hours=6 + idx)
    db.commit()
    return mid, doses


def _answer_dose(client, headers, dose_id, response="Taken"):
    return client.post(
        f"/doses/{dose_id}/status",
        json={"response": response, "responded_at": utcnow().isoformat()},
        headers=headers,
    )


def _assert_push_has_no_sensitive_details(message, *, patient_name: str, medicine_name: str):
    title = message.notification.title or ""
    body = message.notification.body or ""
    data_values = " ".join(str(v) for v in (message.data or {}).values())
    combined = f"{title} {body} {data_values}"
    for forbidden in (patient_name, medicine_name, "Taken", "Skipped", "NotConfirmed", "Not Confirmed"):
        assert forbidden.lower() not in combined.lower(), f"Sensitive detail {forbidden!r} leaked in push: {combined!r}"


def test_permitted_caregiver_with_setting_on_gets_in_app_and_push_without_sensitive_details(
    client, api, db, mock_fcm
):
    sent, fake_app = mock_fcm
    patient, caregiver = setup(api)
    link_caregiver(
        client,
        patient,
        caregiver,
        [{"section": "MyMedicines", "can_view": True, "can_edit": False}],
    )
    assert client.put(
        "/device-tokens",
        json={"token": "caregiver-fcm-token-001", "platform": "android"},
        headers=caregiver["h"],
    ).status_code == 204
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient, name="Atorvastatin", strength="20 mg")

    r = _answer_dose(client, patient["h"], doses[0].dose_id, "Taken")
    assert r.status_code == 200, r.text

    notifs = client.get("/notifications", headers=caregiver["h"]).json()
    assert len(notifs) == 1
    assert notifs[0]["patient_id"] == patient["id"]
    assert notifs[0]["dose_id"] == str(doses[0].dose_id)
    assert notifs[0]["status"] == "Taken"
    assert notifs[0]["late"] is False
    assert "Atorvastatin" not in notifs[0]["text"]
    assert "20 mg" not in notifs[0]["text"]

    assert len(sent) == 1
    msg, app_used = sent[0]
    assert app_used is fake_app
    assert msg.token == "caregiver-fcm-token-001"
    assert msg.data == {"type": "dose_update"}
    _assert_push_has_no_sensitive_details(msg, patient_name="Ali", medicine_name="Atorvastatin")


def test_notification_setting_off_suppresses_updates_and_validates_caller(client, api, db, mock_fcm):
    sent, _ = mock_fcm
    patient, caregiver = setup(api)
    other_cg = api.signup("Caregiver", "Omar", "omar@example.com")

    # Pending link cannot have notification settings changed yet
    pending_r = client.post("/links", json={"caregiver_email": "sara@example.com"}, headers=patient["h"])
    link_id = pending_r.json()["link_id"]
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": False}, headers=caregiver["h"]
    ).status_code == 404

    # Activate link and grant View on MyMedicines
    assert client.put(f"/links/{link_id}", json={"status": "Active"}, headers=caregiver["h"]).status_code == 200
    assert client.put(
        f"/links/{link_id}/permissions",
        json={"permissions": [{"section": "MyMedicines", "can_view": True, "can_edit": False}]},
        headers=patient["h"],
    ).status_code == 200
    client.put("/device-tokens", json={"token": "sara-token-0001", "platform": "android"}, headers=caregiver["h"])

    # Patient and unrelated caregiver are rejected
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": False}, headers=patient["h"]
    ).status_code == 403
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": False}, headers=other_cg["h"]
    ).status_code == 404

    # Caregiver disables notifications for this link
    toggle = client.put("/notification-settings", json={"link_id": link_id, "enabled": False}, headers=caregiver["h"])
    assert toggle.status_code == 200 and toggle.json() == {"link_id": link_id, "enabled": False}

    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)
    assert _answer_dose(client, patient["h"], doses[0].dose_id, "Taken").status_code == 200
    assert client.get("/notifications", headers=caregiver["h"]).json() == []
    assert sent == []

    # Re-enabling restores notifications for subsequent dose updates
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": True}, headers=caregiver["h"]
    ).status_code == 200
    doses[1].scheduled_time = utcnow() - timedelta(minutes=5)
    db.commit()
    assert _answer_dose(client, patient["h"], doses[1].dose_id, "Skipped").status_code == 200
    assert len(client.get("/notifications", headers=caregiver["h"]).json()) == 1
    assert len(sent) == 1

    # Revoked link cannot change notification settings
    assert client.put(f"/links/{link_id}", json={"status": "Revoked"}, headers=patient["h"]).status_code == 200
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": False}, headers=caregiver["h"]
    ).status_code == 404


def test_caregiver_without_my_medicines_view_gets_no_notifications(client, api, db, mock_fcm):
    sent, _ = mock_fcm
    patient, caregiver = setup(api)
    link_caregiver(
        client,
        patient,
        caregiver,
        [{"section": "Allergies", "can_view": True, "can_edit": True}],
    )
    client.put(
        "/device-tokens",
        json={"token": "sara-no-med-perm-token", "platform": "android"},
        headers=caregiver["h"],
    )
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)

    assert _answer_dose(client, patient["h"], doses[0].dose_id, "Taken").status_code == 200
    assert db.query(CaregiverNotification).count() == 0
    assert client.get("/notifications", headers=caregiver["h"]).json() == []
    assert sent == []


def test_caregiver_created_profile_creator_gets_updates_and_can_toggle(client, api, db, mock_fcm):
    sent, _ = mock_fcm
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone = make_paired_phone(client, sara, ["MedicineReminders"], name="Dada")
    link_id = client.get("/patients", headers=sara["h"]).json()[0]["link_id"]
    client.put("/device-tokens", json={"token": "creator-fcm-token-1", "platform": "ios"}, headers=sara["h"])

    mid = client.post(
        "/medicines",
        json={"patient_id": pid, "name": "Metformin", "strength": "500 mg"},
        headers=sara["h"],
    ).json()["medicine_id"]
    client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00", "20:00"], "repeat": "daily"}, headers=sara["h"])
    sent.clear()  # ignore schedule_sync data messages sent to patient

    doses = db.query(ScheduledDose).order_by(ScheduledDose.scheduled_time).all()
    doses[0].scheduled_time = utcnow() - timedelta(minutes=10)
    doses[1].scheduled_time = utcnow() + timedelta(hours=6)
    db.commit()

    assert _answer_dose(client, phone, doses[0].dose_id, "Taken").status_code == 200
    notifs = client.get("/notifications", headers=sara["h"]).json()
    assert len(notifs) == 1 and notifs[0]["patient_id"] == pid
    assert len(sent) == 1
    assert sent[0][0].token == "creator-fcm-token-1"
    _assert_push_has_no_sensitive_details(sent[0][0], patient_name="Dada", medicine_name="Metformin")

    # Creator can turn off notifications for the profile they created
    assert client.put(
        "/notification-settings", json={"link_id": link_id, "enabled": False}, headers=sara["h"]
    ).status_code == 200
    doses[1].scheduled_time = utcnow() - timedelta(minutes=5)
    db.commit()
    assert _answer_dose(client, phone, doses[1].dose_id, "Skipped").status_code == 200
    assert len(client.get("/notifications", headers=sara["h"]).json()) == 1
    assert len(sent) == 1


def test_two_caregivers_each_receive_independent_entries_and_pushes(client, api, db, mock_fcm):
    sent, _ = mock_fcm
    patient, sara = setup(api)
    omar = api.signup("Caregiver", "Omar", "omar@example.com")
    omar["email"] = "omar@example.com"

    link_sara = link_caregiver(
        client, patient, sara, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    link_omar = link_caregiver(
        client, patient, omar, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "sara-device-token", "platform": "android"}, headers=sara["h"])
    client.put("/device-tokens", json={"token": "omar-device-token", "platform": "android"}, headers=omar["h"])

    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)
    assert _answer_dose(client, patient["h"], doses[0].dose_id, "Taken").status_code == 200

    assert len(client.get("/notifications", headers=sara["h"]).json()) == 1
    assert len(client.get("/notifications", headers=omar["h"]).json()) == 1
    assert {m.token for m, _ in sent} == {"sara-device-token", "omar-device-token"}

    # Turning off Omar's notifications keeps Sara's working
    assert client.put(
        "/notification-settings", json={"link_id": link_omar, "enabled": False}, headers=omar["h"]
    ).status_code == 200
    assert link_sara != link_omar
    sent.clear()
    doses[1].scheduled_time = utcnow() - timedelta(minutes=5)
    db.commit()
    assert _answer_dose(client, patient["h"], doses[1].dose_id, "Skipped").status_code == 200
    assert len(client.get("/notifications", headers=sara["h"]).json()) == 2
    assert len(client.get("/notifications", headers=omar["h"]).json()) == 1
    assert [m.token for m, _ in sent] == ["sara-device-token"]


def test_get_notifications_hides_entries_after_revocation_or_permission_removal(client, api, db, mock_fcm):
    patient, caregiver = setup(api)
    link_id = link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)
    assert _answer_dose(client, patient["h"], doses[0].dose_id, "Taken").status_code == 200

    # Patient cannot call GET /notifications
    assert client.get("/notifications", headers=patient["h"]).status_code == 403
    assert len(client.get("/notifications", headers=caregiver["h"]).json()) == 1

    # Removing View on MyMedicines hides old entries
    assert client.put(
        f"/links/{link_id}/permissions",
        json={"permissions": [{"section": "MyMedicines", "can_view": False, "can_edit": False}]},
        headers=patient["h"],
    ).status_code == 200
    assert client.get("/notifications", headers=caregiver["h"]).json() == []

    # Restoring View shows them again, then revoking the link hides them immediately
    assert client.put(
        f"/links/{link_id}/permissions",
        json={"permissions": [{"section": "MyMedicines", "can_view": True, "can_edit": False}]},
        headers=patient["h"],
    ).status_code == 200
    assert len(client.get("/notifications", headers=caregiver["h"]).json()) == 1

    assert client.put(f"/links/{link_id}", json={"status": "Revoked"}, headers=patient["h"]).status_code == 200
    assert client.get("/notifications", headers=caregiver["h"]).json() == []


def test_unregistered_fcm_token_is_deleted_and_valid_token_kept(client, api, db, monkeypatch, mock_fcm):
    sent, _ = mock_fcm
    patient, caregiver = setup(api)
    link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "expired-unregistered-token", "platform": "android"},
               headers=caregiver["h"])
    client.put("/device-tokens", json={"token": "still-valid-token-1234", "platform": "ios"},
               headers=caregiver["h"])

    def _send_with_unregistered(message, app=None):
        if message.token == "expired-unregistered-token":
            raise messaging.UnregisteredError("Requested entity was not found.")
        sent.append((message, app))
        return "ok"

    monkeypatch.setattr(messaging, "send", _send_with_unregistered)
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)

    r = _answer_dose(client, patient["h"], doses[0].dose_id, "Taken")
    assert r.status_code == 200
    remaining = [row.token for row in db.query(DeviceToken).all()]
    assert remaining == ["still-valid-token-1234"]
    assert [m.token for m, _ in sent] == ["still-valid-token-1234"]


def test_fcm_send_exception_does_not_fail_api_call_or_undo_commit(client, api, db, monkeypatch, mock_fcm):
    patient, caregiver = setup(api)
    link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "caregiver-token-exception", "platform": "android"},
               headers=caregiver["h"])
    monkeypatch.setattr(messaging, "send", lambda *args, **kwargs: (_ for _ in ()).throw(RuntimeError("FCM outage")))
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)

    r = _answer_dose(client, patient["h"], doses[0].dose_id, "Taken")
    assert r.status_code == 200 and r.json()["response"] == "Taken"
    db.expire_all()
    assert db.get(ScheduledDose, doses[0].dose_id).response == "Taken"
    assert db.query(CaregiverNotification).count() == 1
    assert db.query(DeviceToken).count() == 1


def test_fcm_init_failure_logs_resets_app_and_does_not_crash_request(
    client, api, db, monkeypatch, caplog, mock_fcm
):
    patient, caregiver = setup(api)
    link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "caregiver-token-init-fail", "platform": "android"},
               headers=caregiver["h"])
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)
    monkeypatch.setattr(push, "_app", None)
    monkeypatch.setattr(
        firebase_admin, "initialize_app", lambda cred: (_ for _ in ()).throw(RuntimeError("Bad Firebase cert"))
    )

    with caplog.at_level(logging.ERROR, logger="elderly.push"):
        r = _answer_dose(client, patient["h"], doses[0].dose_id, "Taken")

    assert r.status_code == 200 and r.json()["response"] == "Taken"
    assert push._app is None
    assert "FCM initialization failed" in caplog.text
    db.expire_all()
    assert db.get(ScheduledDose, doses[0].dose_id).response == "Taken"
    assert db.query(CaregiverNotification).count() == 1


def test_empty_fcm_credentials_path_skips_send_without_crashing(client, api, db, monkeypatch):
    monkeypatch.setattr(push, "_app", None)
    monkeypatch.setattr(settings, "fcm_credentials_path", "")
    monkeypatch.setattr(
        firebase_admin,
        "initialize_app",
        lambda *args, **kwargs: pytest.fail("initialize_app should not be called when FCM_CREDENTIALS_PATH is empty"),
    )
    monkeypatch.setattr(
        messaging,
        "send",
        lambda *args, **kwargs: pytest.fail("messaging.send should not be called when FCM_CREDENTIALS_PATH is empty"),
    )

    patient, caregiver = setup(api)
    link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "caregiver-token-no-fcm", "platform": "android"},
               headers=caregiver["h"])
    client.put("/device-tokens", json={"token": "patient-token-no-fcm", "platform": "android"}, headers=patient["h"])
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient)

    r = _answer_dose(client, patient["h"], doses[0].dose_id, "Taken")
    assert r.status_code == 200
    assert len(client.get("/notifications", headers=caregiver["h"]).json()) == 1


def test_worker_not_confirmed_job_creates_notification_and_sends_general_push(client, api, db, mock_fcm):
    sent, _ = mock_fcm
    patient, caregiver = setup(api)
    link_caregiver(
        client, patient, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    client.put("/device-tokens", json={"token": "worker-cg-fcm-token", "platform": "android"}, headers=caregiver["h"])
    _mid, doses = _setup_patient_medicine_and_doses(client, db, patient, name="Metformin")
    doses[0].scheduled_time = utcnow() - timedelta(minutes=61)
    db.commit()

    worker.not_confirmed_job(db)

    db.expire_all()
    assert db.get(ScheduledDose, doses[0].dose_id).response == "NotConfirmed"
    notifs = client.get("/notifications", headers=caregiver["h"]).json()
    assert len(notifs) == 1 and notifs[0]["status"] == "NotConfirmed"
    assert len(sent) == 1
    msg, _ = sent[0]
    assert msg.token == "worker-cg-fcm-token"
    assert msg.data == {"type": "dose_update"}
    _assert_push_has_no_sensitive_details(msg, patient_name="Ali", medicine_name="Metformin")


def _seed_notifications(db, caregiver_id, schedule_id, patient_name: str, count: int, start_time):
    cg_uuid = UUID(str(caregiver_id))
    doses = []
    for i in range(count):
        d = ScheduledDose(
            schedule_id=schedule_id,
            scheduled_time=start_time + timedelta(minutes=i),
            response="Taken",
            late=False,
        )
        db.add(d)
        doses.append(d)
    db.flush()
    for i, d in enumerate(doses):
        db.add(
            CaregiverNotification(
                caregiver_id=cg_uuid,
                dose_id=d.dose_id,
                text=f"New dose update for {patient_name}",
                created_at=start_time + timedelta(minutes=i),
            )
        )
    db.commit()
    return doses


def test_get_notifications_limit_100_applies_after_authorization_filtering(client, api, db, mock_fcm):
    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    caregiver["email"] = "sara@example.com"
    patient_a = api.signup("Patient", "Patient A", "a@example.com")
    patient_b = api.signup("Patient", "Patient B", "b@example.com")
    patient_c = api.signup("Patient", "Patient C", "c@example.com")

    link_caregiver(client, patient_a, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}])
    link_b = link_caregiver(
        client, patient_b, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    link_c = link_caregiver(
        client, patient_c, caregiver, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )

    mid_a, _ = _setup_patient_medicine_and_doses(client, db, patient_a, name="Med A")
    mid_b, _ = _setup_patient_medicine_and_doses(client, db, patient_b, name="Med B")
    mid_c, _ = _setup_patient_medicine_and_doses(client, db, patient_c, name="Med C")

    sched_a = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_a)).one()
    sched_b = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_b)).one()
    sched_c = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_c)).one()

    base = utcnow() - timedelta(days=5)
    # 2 older notifications for active, authorized Patient A
    _seed_notifications(db, caregiver["id"], sched_a.schedule_id, "Patient A", 2, base)
    # >100 newer notifications for Patient B (later revoked) and Patient C (later View removed)
    _seed_notifications(db, caregiver["id"], sched_b.schedule_id, "Patient B", 105, base + timedelta(hours=10))
    _seed_notifications(db, caregiver["id"], sched_c.schedule_id, "Patient C", 15, base + timedelta(hours=20))

    assert client.put(f"/links/{link_b}", json={"status": "Revoked"}, headers=patient_b["h"]).status_code == 200
    assert client.put(
        f"/links/{link_c}/permissions",
        json={"permissions": [{"section": "MyMedicines", "can_view": False, "can_edit": False}]},
        headers=patient_c["h"],
    ).status_code == 200

    notifs = client.get("/notifications", headers=caregiver["h"]).json()
    assert len(notifs) == 2
    assert all(n["patient_id"] == patient_a["id"] for n in notifs)
    assert notifs[0]["created_at"] > notifs[1]["created_at"]


def test_get_notifications_limit_100_creator_access_and_cap(client, api, db, mock_fcm):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    sara["email"] = "sara@example.com"
    pid, _pair, _phone = make_paired_phone(client, sara, ["MedicineReminders"], name="Dada")
    mid_created = client.post(
        "/medicines",
        json={"patient_id": pid, "name": "Metformin"},
        headers=sara["h"],
    ).json()["medicine_id"]
    assert client.post(
        f"/medicines/{mid_created}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=sara["h"]
    ).status_code == 200
    sched_created = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_created)).one()

    revoked_patient = api.signup("Patient", "Other", "other@example.com")
    link_revoked = link_caregiver(
        client, revoked_patient, sara, [{"section": "MyMedicines", "can_view": True, "can_edit": False}]
    )
    mid_revoked, _ = _setup_patient_medicine_and_doses(client, db, revoked_patient, name="Aspirin")
    sched_revoked = db.query(ReminderSchedule).filter_by(medicine_id=UUID(mid_revoked)).one()

    base = utcnow() - timedelta(days=5)
    _seed_notifications(db, sara["id"], sched_created.schedule_id, "Dada", 3, base)
    _seed_notifications(db, sara["id"], sched_revoked.schedule_id, "Other", 105, base + timedelta(hours=10))
    assert client.put(
        f"/links/{link_revoked}", json={"status": "Revoked"}, headers=revoked_patient["h"]
    ).status_code == 200

    notifs = client.get("/notifications", headers=sara["h"]).json()
    assert len(notifs) == 3
    assert all(n["patient_id"] == pid for n in notifs)
    assert [n["created_at"] for n in notifs] == sorted([n["created_at"] for n in notifs], reverse=True)

    # Verify the 100-row cap still holds across >100 authorized notifications (newest 100 returned)
    _seed_notifications(db, sara["id"], sched_created.schedule_id, "Dada", 102, base + timedelta(hours=20))
    capped = client.get("/notifications", headers=sara["h"]).json()
    assert len(capped) == 100
    assert all(n["patient_id"] == pid for n in capped)
    assert [n["created_at"] for n in capped] == sorted([n["created_at"] for n in capped], reverse=True)

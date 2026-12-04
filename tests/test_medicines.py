import io
from datetime import timedelta

from PIL import Image

from app.core.types import utcnow
from app.models import ScheduledDose
from app.services import doses


def png_bytes():
    buf = io.BytesIO()
    Image.new("RGB", (20, 20), "white").save(buf, "PNG")
    return buf.getvalue()


def test_manual_medicine_is_confirmed(client, api):
    p = api.signup("Patient", "Ali", "ali@example.com")
    r = client.post("/medicines", json={"name": "Panadol", "strength": "500 mg"}, headers=p["h"])
    assert r.status_code == 201 and r.json()["status"] == "Confirmed" and r.json()["source"] == "Manual"


def test_ocr_result_stays_unreviewed_until_confirmed(client, api):
    p = api.signup("Patient", "Ali", "ali@example.com")
    r = client.post("/ocr", files={"file": ("rx.png", png_bytes(), "image/png")}, headers=p["h"])
    body = r.json()
    assert r.status_code == 200 and body["usable"] and body["medicine"]["status"] == "Unreviewed"
    mid = body["medicine"]["medicine_id"]
    # no reminder for an Unreviewed record (FR-24)
    r = client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=p["h"])
    assert r.status_code == 409
    assert client.put(f"/medicines/{mid}/confirm", headers=p["h"]).json()["status"] == "Confirmed"


def test_editing_a_confirmed_medicine_pauses_reminders(client, api):
    p = api.signup("Patient", "Ali", "ali@example.com")
    mid = client.post("/medicines", json={"name": "Panadol"}, headers=p["h"]).json()["medicine_id"]
    schedule = {"times": ["08:00", "20:00"], "repeat": "daily"}
    r = client.post(f"/medicines/{mid}/schedule", json=schedule, headers=p["h"])
    assert r.status_code == 200 and r.json()["schedule"]["paused"] is False
    r = client.put(f"/medicines/{mid}", json={"strength": "1000 mg"}, headers=p["h"])
    assert r.json()["status"] == "Unreviewed" and r.json()["schedule"]["paused"] is True
    r = client.put(f"/medicines/{mid}/confirm", headers=p["h"])
    assert r.json()["schedule"]["paused"] is False


def _first_dose(client, db, p):
    mid = client.post("/medicines", json={"name": "Panadol"}, headers=p["h"]).json()["medicine_id"]
    client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=p["h"])
    return db.query(ScheduledDose).order_by(ScheduledDose.scheduled_time).first()


def test_missing_response_becomes_not_confirmed_never_taken(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    dose = _first_dose(client, db, p)
    dose.scheduled_time = utcnow() - timedelta(minutes=61)
    db.commit()
    doses.mark_not_confirmed(db)
    db.commit()
    db.refresh(dose)
    assert dose.response == "NotConfirmed"


def test_on_time_and_late_answers(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    dose = _first_dose(client, db, p)
    dose.scheduled_time = utcnow() - timedelta(minutes=10)
    db.commit()
    r = client.post(f"/doses/{dose.dose_id}/status", headers=p["h"],
                    json={"response": "Taken", "responded_at": utcnow().isoformat()})
    assert r.status_code == 200 and r.json()["response"] == "Taken" and r.json()["late"] is False


def test_late_answer_is_flagged(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    dose = _first_dose(client, db, p)
    dose.scheduled_time = utcnow() - timedelta(minutes=90)
    dose.response = "NotConfirmed"
    db.commit()
    r = client.post(f"/doses/{dose.dose_id}/status", headers=p["h"],
                    json={"response": "Skipped", "responded_at": utcnow().isoformat()})
    # DD-15: a real late answer is accepted before the next dose and carries a late flag
    assert r.status_code == 200 and r.json()["response"] == "Skipped" and r.json()["late"] is True

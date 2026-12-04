"""Tests for the corrections FIX-01 to FIX-10 (revision 2 of the guide)."""
import io
from datetime import timedelta
from pathlib import Path

from PIL import Image

from app.core.types import utcnow
from app.models import AuditEntry, ScheduledDose, User, WalletRecord
from tests.test_permissions import link_caregiver, setup


def image_bytes(fmt="JPEG"):
    buf = io.BytesIO()
    Image.new("RGB", (30, 30), "gray").save(buf, fmt)
    return buf.getvalue()


def make_paired_phone(client, caregiver, features, name="Dada"):
    pid = client.post("/patient-profiles", json={"name": name, "features": features},
                      headers=caregiver["h"]).json()["patient"]["account_id"]
    code = client.post("/pairing-codes", json={"patient_id": pid}, headers=caregiver["h"]).json()["code"]
    pair = client.post("/pairings", json={"code": code}).json()
    return pid, pair, {"Authorization": f"Bearer {pair['access_token']}"}


def test_fix01_paired_phone_reads_faces_but_cannot_enrol(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone = make_paired_phone(client, sara, ["FaceRecognition"])
    body = {"patient_id": pid, "name": "Sara", "relationship_or_role": "Daughter", "consent_given": True}
    eid = client.post("/enrolments", json=body, headers=sara["h"]).json()["enrolment_id"]
    client.post(f"/enrolments/{eid}/face", files={"file": ("f.jpg", image_bytes(), "image/jpeg")}, headers=sara["h"])
    assert len(client.get("/enrolments", headers=phone).json()) == 1
    assert len(client.get(f"/enrolments/{eid}/signature", headers=phone).json()["signature"]) == 128
    own = {"name": "X", "relationship_or_role": "Friend", "consent_given": True}
    assert client.post("/enrolments", json=own, headers=phone).status_code == 403  # FR-32 still holds
    assert client.delete(f"/enrolments/{eid}", headers=phone).status_code == 403


def test_fix01_feature_off_still_blocks_face_download(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    _pid, _pair, phone = make_paired_phone(client, sara, ["PersonalHealthWallet"])
    assert client.get("/enrolments", headers=phone).status_code == 403


def test_fix02_refresh_rotates_and_sign_out_revokes(client, api):
    api.signup("Patient", "Ali", "ali@example.com")
    login = client.post("/sessions", json={"email": "ali@example.com", "password": "Password123"}).json()
    r = client.post("/sessions/refresh", json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 200
    new = r.json()
    assert client.post("/sessions/refresh", json={"refresh_token": login["refresh_token"]}).status_code == 401
    h = {"Authorization": f"Bearer {new['access_token']}"}
    assert client.get("/profile", headers=h).status_code == 200
    assert client.delete("/sessions", headers=h).status_code == 204
    assert client.get("/profile", headers=h).status_code == 401  # the session ended at once
    assert client.post("/sessions/refresh", json={"refresh_token": new["refresh_token"]}).status_code == 401


def test_fix02_paired_phone_gets_a_long_refreshable_session(client, api, db):
    from app.models import UserSession
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    _pid, pair, _phone = make_paired_phone(client, sara, ["PersonalHealthWallet"])
    session = db.query(UserSession).filter_by(is_paired_device=True).one()
    assert session.expires_at > utcnow() + timedelta(days=300)
    assert client.post("/sessions/refresh", json={"refresh_token": pair["refresh_token"]}).status_code == 200


def test_fix03_reminders_only_profile_sees_medicine_name_and_fix07_blocks_early_answer(client, api, db):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone = make_paired_phone(client, sara, ["MedicineReminders"], name="Nana")
    mid = client.post("/medicines", json={"patient_id": pid, "name": "Metformin", "strength": "500 mg"},
                      headers=sara["h"]).json()["medicine_id"]
    client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=sara["h"])
    doses = client.get("/doses", headers=phone).json()
    assert doses and doses[0]["medicine_name"] == "Metformin" and doses[0]["strength"] == "500 mg"
    assert client.get(f"/medicines/{mid}", headers=phone).status_code == 200  # reminders feature is enough
    assert client.get("/wallet/Allergies", headers=phone).status_code == 403  # the Wallet stays closed
    dose = db.query(ScheduledDose).order_by(ScheduledDose.scheduled_time).first()
    dose.scheduled_time = utcnow() + timedelta(hours=2)
    db.commit()
    r = client.post(f"/doses/{dose.dose_id}/status", headers=phone,
                    json={"response": "Taken", "responded_at": utcnow().isoformat()})
    assert r.status_code == 409 and r.json()["detail"]["code"] == "too_early"


def test_fix04_phone_sees_feature_changes_in_profile(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, pair, phone = make_paired_phone(client, sara, ["PersonalHealthWallet"])
    assert pair["user"]["features"]["FaceRecognition"] is False
    client.put(f"/patient-profiles/{pid}/features", json={"features": ["PersonalHealthWallet", "FaceRecognition"]},
               headers=sara["h"])
    assert client.get("/profile", headers=phone).json()["features"]["FaceRecognition"] is True


def test_fix05_schedule_changes_send_a_silent_sync_to_the_patient(client, api, monkeypatch):
    calls = []
    monkeypatch.setattr("app.services.push.send_data_to_accounts",
                        lambda db, ids, data: calls.append((list(ids), data)))
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, _phone = make_paired_phone(client, sara, ["MedicineReminders"])
    mid = client.post("/medicines", json={"patient_id": pid, "name": "Metformin"},
                      headers=sara["h"]).json()["medicine_id"]
    client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=sara["h"])
    assert calls[-1][1]["type"] == "schedule_sync" and str(calls[-1][0][0]) == pid
    client.put(f"/medicines/{mid}", json={"strength": "1000 mg"}, headers=sara["h"])  # pauses the reminders
    assert len(calls) == 2
    client.put(f"/medicines/{mid}/confirm", headers=sara["h"])  # resumes them
    assert len(calls) == 3


def test_fix06_timezone_update_and_delete_one_created_profile(client, api, db):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone = make_paired_phone(client, sara, ["PersonalHealthWallet"])
    r = client.put(f"/patients/{pid}/profile", json={"timezone": "Europe/London"}, headers=sara["h"])
    assert r.status_code == 200 and r.json()["timezone"] == "Europe/London"
    r = client.put(f"/patients/{pid}/profile", json={"timezone": "Nowhere/Land"}, headers=sara["h"])
    assert r.status_code == 422
    omar = api.signup("Caregiver", "Omar", "omar@example.com")
    assert client.delete(f"/patient-profiles/{pid}", headers=omar["h"]).status_code == 403
    assert client.delete(f"/patient-profiles/{pid}", headers=sara["h"]).status_code == 204
    assert db.query(User).filter_by(role="Patient").count() == 0
    assert db.query(User).filter_by(role="Caregiver").count() == 2  # accounts stay
    assert client.get("/profile", headers=phone).status_code == 401  # the paired phone is signed out
    assert [a.action for a in db.query(AuditEntry)] == ["profile.remove"]


def test_fix09_caregiver_reads_dose_history_only_with_view(client, api):
    patient, caregiver = setup(api)
    mid = client.post("/medicines", json={"name": "Panadol"}, headers=patient["h"]).json()["medicine_id"]
    client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=patient["h"])
    url = f"/patients/{patient['id']}/doses"
    link_id = link_caregiver(client, patient, caregiver, perms=None)
    assert client.get(url, headers=caregiver["h"]).status_code == 403
    client.put(f"/links/{link_id}/permissions", headers=patient["h"],
               json={"permissions": [{"section": "MyMedicines", "can_view": True, "can_edit": False}]})
    r = client.get(url, headers=caregiver["h"])
    assert r.status_code == 200 and r.json()[0]["medicine_name"] == "Panadol"


def test_fix10_ocr_keeps_the_image_only_with_prescription_image_permission(client, api, db):
    patient, caregiver = setup(api)
    link_id = link_caregiver(client, patient, caregiver,
                             [{"section": "MyMedicines", "can_view": True, "can_edit": True}])
    files = {"file": ("rx.jpg", image_bytes(), "image/jpeg")}
    r = client.post("/ocr", data={"patient_id": patient["id"]}, files=files, headers=caregiver["h"])
    assert r.status_code == 200 and r.json()["usable"] is True
    assert db.query(WalletRecord).count() == 0  # no permission: the image was not kept
    assert not [p for p in Path("test_storage").rglob("*") if p.is_file()]
    client.put(f"/links/{link_id}/permissions", headers=patient["h"],
               json={"permissions": [{"section": "PrescriptionImages", "can_view": True, "can_edit": True}]})
    files = {"file": ("rx.jpg", image_bytes(), "image/jpeg")}
    client.post("/ocr", data={"patient_id": patient["id"]}, files=files, headers=caregiver["h"])
    assert db.query(WalletRecord).count() == 1


def test_profile_editing_stays_patient_only_as_in_fr05(client, api):
    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    assert client.put("/profile", json={"name": "Sara K"}, headers=caregiver["h"]).status_code == 403

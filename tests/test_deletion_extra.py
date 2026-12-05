"""Phase 8 tests: UC-15 account deletion, grace period, cascades, audit retention, and SEC-12/SEC-13."""
import io
from datetime import timedelta
from pathlib import Path
from uuid import UUID

from PIL import Image

from app import worker
from app.core.config import settings
from app.core.types import utcnow
from app.main import app
from app.models import (
    AuditEntry,
    CaregiverLink,
    DeletionRequest,
    DeviceToken,
    FaceEnrolment,
    MedicineRecord,
    ReminderSchedule,
    ScheduledDose,
    User,
    UserSession,
    WalletRecord,
)
from tests.test_fixes import make_paired_phone
from tests.test_permissions import link_caregiver, setup


def _img_bytes(fmt: str = "JPEG") -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), "gray").save(buf, fmt)
    return buf.getvalue()


def test_duplicate_deletion_request_returns_409_and_get_lists_history(client, api):
    patient = api.signup("Patient", "Ali", "ali@example.com")

    first = client.post("/deletion-requests", headers=patient["h"])
    assert first.status_code == 201, first.text
    body = first.json()
    assert body["status"] == "Scheduled"
    rid1 = body["request_id"]

    # Second request while one is Scheduled -> 409 already_requested
    dup = client.post("/deletion-requests", headers=patient["h"])
    assert dup.status_code == 409
    assert dup.json()["detail"]["code"] == "already_requested"

    listed = client.get("/deletion-requests", headers=patient["h"])
    assert listed.status_code == 200
    assert [row["request_id"] for row in listed.json()] == [rid1]

    # Cancelling lets the user submit a new deletion request later
    cancel_r = client.put(f"/deletion-requests/{rid1}", json={"status": "Cancelled"}, headers=patient["h"])
    assert cancel_r.status_code == 200
    second = client.post("/deletion-requests", headers=patient["h"])
    assert second.status_code == 201
    rid2 = second.json()["request_id"]

    history = client.get("/deletion-requests", headers=patient["h"]).json()
    assert [row["request_id"] for row in history] == [rid2, rid1]
    assert [row["status"] for row in history] == ["Scheduled", "Cancelled"]


def test_caregiver_created_profile_cannot_request_own_deletion(client, api):
    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    _pid, _pair, phone = make_paired_phone(client, caregiver, ["PersonalHealthWallet"], name="Dada")

    r = client.post("/deletion-requests", headers=phone)
    assert r.status_code == 403
    assert r.json()["detail"]["code"] == "account_only"
    assert client.get("/deletion-requests", headers=phone).json() == []


def test_cancel_deletion_inside_grace_period_and_refused_after_deadline_or_wrong_actor(client, api, db):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    other = api.signup("Patient", "Other", "other@example.com")

    rid = client.post("/deletion-requests", headers=patient["h"]).json()["request_id"]

    # Wrong user gets 404; non-Cancelled status gets 422
    assert client.put(f"/deletion-requests/{rid}", json={"status": "Cancelled"}, headers=other["h"]).status_code == 404
    bad_status = client.put(f"/deletion-requests/{rid}", json={"status": "Completed"}, headers=patient["h"])
    assert bad_status.status_code == 422
    assert bad_status.json()["detail"]["code"] == "invalid_status"

    # Cancel within 7-day grace period keeps account even after scheduled_for passes
    cancel = client.put(f"/deletion-requests/{rid}", json={"status": "Cancelled"}, headers=patient["h"])
    assert cancel.status_code == 200 and cancel.json()["status"] == "Cancelled"
    row = db.get(DeletionRequest, UUID(rid))
    row.scheduled_for = utcnow() - timedelta(minutes=1)
    db.commit()
    worker.deletions_job(db)
    db.expire_all()
    assert db.get(User, UUID(patient["id"])) is not None
    assert db.get(DeletionRequest, UUID(rid)).status == "Cancelled"

    # New request whose grace period has passed cannot be cancelled (409 cannot_cancel)
    rid2 = client.post("/deletion-requests", headers=patient["h"]).json()["request_id"]
    row2 = db.get(DeletionRequest, UUID(rid2))
    row2.scheduled_for = utcnow() - timedelta(seconds=1)
    db.commit()
    late_cancel = client.put(f"/deletion-requests/{rid2}", json={"status": "Cancelled"}, headers=patient["h"])
    assert late_cancel.status_code == 409
    assert late_cancel.json()["detail"]["code"] == "cannot_cancel"
    assert db.get(DeletionRequest, UUID(rid2)).status == "Scheduled"


def test_due_deletion_removes_user_files_face_backups_sessions_and_preserves_audit_and_completed_record(
    client, api, db
):
    api.signup("Patient", "Ali", "ali@example.com")
    login = client.post("/sessions", json={"email": "ali@example.com", "password": "Password123"}).json()
    headers = {"Authorization": f"Bearer {login['access_token']}"}
    pid = UUID(login["user"]["account_id"])

    # Populate wallet text + encrypted/stored image, medicine + schedule, face backup, and FCM token
    assert client.put(
        "/wallet/Allergies", json={"details": {"description": "Peanuts"}}, headers=headers
    ).status_code == 200
    assert (
        client.put(
            "/wallet/PrescriptionImages",
            files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=headers,
        ).status_code
        == 200
    )
    mid = client.post("/medicines", json={"name": "Panadol", "strength": "500 mg"}, headers=headers).json()[
        "medicine_id"
    ]
    assert (
        client.post(f"/medicines/{mid}/schedule", json={"times": ["08:00"], "repeat": "daily"}, headers=headers)
        .status_code
        == 200
    )
    eid = client.post(
        "/enrolments",
        json={"name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=headers,
    ).json()["enrolment_id"]
    assert (
        client.post(
            f"/enrolments/{eid}/face",
            files={"file": ("face.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=headers,
        ).status_code
        == 200
    )
    assert client.put("/device-tokens", json={"token": "fcm-token-1234567890"}, headers=headers).status_code == 204
    assert len([p for p in Path(settings.storage_dir).rglob("*") if p.is_file()]) == 1

    # Request deletion and age past the 7-day grace period
    rid = UUID(client.post("/deletion-requests", headers=headers).json()["request_id"])
    req = db.get(DeletionRequest, rid)
    assert req.scheduled_for >= utcnow() + timedelta(days=6, hours=23)
    req.scheduled_for = utcnow() - timedelta(minutes=1)
    db.commit()

    worker.deletions_job(db)
    db.expire_all()

    # All user data, sessions, tokens, medicines, schedules, doses, face backups, and disk files are gone
    assert db.get(User, pid) is None
    assert db.query(WalletRecord).count() == 0
    assert db.query(MedicineRecord).count() == 0
    assert db.query(ReminderSchedule).count() == 0
    assert db.query(ScheduledDose).count() == 0
    assert db.query(FaceEnrolment).count() == 0
    assert db.query(DeviceToken).count() == 0
    assert db.query(UserSession).count() == 0
    assert [p for p in Path(settings.storage_dir).rglob("*") if p.is_file()] == []

    # Existing JWT and refresh token stop working immediately
    assert client.get("/profile", headers=headers).status_code == 401
    assert client.post("/sessions/refresh", json={"refresh_token": login["refresh_token"]}).status_code == 401

    # D-15 / PR-04: Completed DeletionRequest and AuditEntry rows survive account deletion
    completed = db.get(DeletionRequest, rid)
    assert completed is not None and completed.status == "Completed"
    assert sorted(a.action for a in db.query(AuditEntry).all()) == ["face.enrol", "medicine.confirm"]


def test_deleting_caregiver_deletes_created_profiles_and_keeps_patient_managed_patients(client, api, db):
    patient_managed, caregiver = setup(api)
    link_caregiver(
        client,
        patient_managed,
        caregiver,
        perms=[{"section": "Allergies", "can_view": True, "can_edit": False}],
    )
    assert (
        client.put(
            "/wallet/PrescriptionImages",
            files={"file": ("pm_rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=patient_managed["h"],
        ).status_code
        == 200
    )

    # Caregiver also owns a CaregiverCreated profile with files, medicine, face backup, and paired phone session
    created_pid, created_pair, created_phone = make_paired_phone(
        client,
        caregiver,
        ["PersonalHealthWallet", "MedicineReminders", "FaceRecognition"],
        name="Dada",
    )
    assert (
        client.put(
            f"/patients/{created_pid}/wallet/PrescriptionImages",
            files={"file": ("cg_rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=caregiver["h"],
        ).status_code
        == 200
    )
    eid = client.post(
        "/enrolments",
        json={"patient_id": created_pid, "name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=caregiver["h"],
    ).json()["enrolment_id"]
    assert (
        client.post(
            f"/enrolments/{eid}/face",
            files={"file": ("sara.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=caregiver["h"],
        ).status_code
        == 200
    )
    assert len([p for p in Path(settings.storage_dir).rglob("*") if p.is_file()]) == 2

    rid = UUID(client.post("/deletion-requests", headers=caregiver["h"]).json()["request_id"])
    row = db.get(DeletionRequest, rid)
    row.scheduled_for = utcnow() - timedelta(minutes=1)
    db.commit()

    worker.deletions_job(db)
    db.expire_all()

    # Caregiver and CaregiverCreated profile are gone, along with created profile's files/faces/sessions
    assert db.get(User, UUID(caregiver["id"])) is None
    assert db.get(User, UUID(created_pid)) is None
    assert db.query(FaceEnrolment).count() == 0
    assert db.query(CaregiverLink).count() == 0
    assert client.get("/profile", headers=created_phone).status_code == 401
    assert client.post("/sessions/refresh", json={"refresh_token": created_pair["refresh_token"]}).status_code == 401

    # PatientManaged account and its files/sessions remain untouched
    pm_user = db.get(User, UUID(patient_managed["id"]))
    assert pm_user is not None
    assert client.get("/profile", headers=patient_managed["h"]).status_code == 200
    pm_records = db.query(WalletRecord).filter_by(patient_id=UUID(patient_managed["id"])).all()
    assert len(pm_records) == 1
    assert len([p for p in Path(settings.storage_dir).rglob("*") if p.is_file()]) == 1
    assert (Path(settings.storage_dir) / pm_records[0].file_key).is_file()
    assert db.get(DeletionRequest, rid).status == "Completed"


def test_audit_purge_job_deletes_entries_older_than_365_days_and_keeps_newer(api, db):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    pid = UUID(patient["id"])
    now = utcnow()

    old_400 = AuditEntry(
        acting_user_id=pid, action="face.enrol", affected_item="enrolment:old400", time=now - timedelta(days=400)
    )
    old_366 = AuditEntry(
        acting_user_id=pid, action="link.revoke", affected_item="link:old366", time=now - timedelta(days=366)
    )
    recent_364 = AuditEntry(
        acting_user_id=pid, action="medicine.confirm", affected_item="medicine:keep364", time=now - timedelta(days=364)
    )
    recent_1 = AuditEntry(
        acting_user_id=pid, action="permission.update", affected_item="link:keep1", time=now - timedelta(days=1)
    )
    db.add_all([old_400, old_366, recent_364, recent_1])
    db.commit()

    worker.audit_purge_job(db)
    db.expire_all()

    remaining_items = {row.affected_item for row in db.query(AuditEntry).all()}
    assert remaining_items == {"medicine:keep364", "link:keep1"}


def test_sec13_no_medical_advice_routes_and_errors_never_leak_secrets(client, api):
    paths = [getattr(r, "path", "").lower() for r in app.routes]
    for forbidden in ("diagnos", "prescrib", "recommend", "dose-change", "recognis", "recogniz"):
        assert not any(forbidden in p for p in paths), f"Forbidden route keyword {forbidden} found in {paths}"

    # Validation errors must not echo back submitted password or secret inputs
    bad_secret_pw = "short-secret-pw-99"
    r_pw = client.post(
        "/accounts",
        json={"role": "Patient", "name": "Ali", "email": "ali@example.com", "password": "abc"},
    )
    assert r_pw.status_code == 422
    assert r_pw.json()["detail"]["code"] == "validation_error"
    assert "input" not in r_pw.text

    r_refresh = client.post("/sessions/refresh", json={"refresh_token": bad_secret_pw[:5]})
    assert r_refresh.status_code == 422
    assert "short" not in r_refresh.text

    # Auth errors never reveal password hashes or internal details
    patient = api.signup("Patient", "Ali", "ali2@example.com")
    assert "password_hash" not in client.get("/profile", headers=patient["h"]).text

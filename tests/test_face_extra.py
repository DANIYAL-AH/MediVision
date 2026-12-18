"""Phase 7 tests: consent-first face enrolment, encryption, privacy, permissions, and housekeeping."""
import io
from datetime import timedelta
from pathlib import Path
from uuid import UUID

import pytest
from cryptography.fernet import Fernet
from PIL import Image

from app import worker
from app.core.config import settings
from app.core.types import utcnow
from app.main import app
from app.models import AuditEntry, FaceEnrolment
from app.routers import face as face_router
from app.services.face_engine import (
    ARCFACE_DST,
    OnnxFaceEngine,
    StubFaceEngine,
    get_face_engine,
    pack,
    procrustes_similarity_2d,
)
from tests.test_fixes import make_paired_phone
from tests.test_permissions import link_caregiver, setup


def _img_bytes(fmt: str = "JPEG") -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), "beige").save(buf, fmt)
    return buf.getvalue()


def test_no_consent_returns_422_and_creates_no_row(client, api, db):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    r = client.post(
        "/enrolments",
        json={"name": "Uncle Tariq", "relationship_or_role": "Uncle", "consent_given": False},
        headers=patient["h"],
    )
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "consent_required"
    assert db.query(FaceEnrolment).count() == 0
    assert db.query(AuditEntry).count() == 0

    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, _phone = make_paired_phone(client, caregiver, ["FaceRecognition"])
    r_cg = client.post(
        "/enrolments",
        json={"patient_id": pid, "name": "Aunt", "relationship_or_role": "Aunt", "consent_given": False},
        headers=caregiver["h"],
    )
    assert r_cg.status_code == 422
    assert r_cg.json()["detail"]["code"] == "consent_required"
    assert db.query(FaceEnrolment).count() == 0


def test_face_upload_never_writes_photo_and_encrypts_backup_when_key_set(client, api, db, monkeypatch):
    assert face_router._fernet is not None
    fernet = Fernet(Fernet.generate_key())
    monkeypatch.setattr(face_router, "_fernet", fernet)

    patient = api.signup("Patient", "Ali", "ali@example.com")
    eid = client.post(
        "/enrolments",
        json={"name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]

    # Incomplete enrolment is not listed and cannot restore a signature yet
    assert client.get("/enrolments", headers=patient["h"]).json() == []
    assert client.get(f"/enrolments/{eid}/signature", headers=patient["h"]).status_code == 404

    upload = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("face.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    )
    assert upload.status_code == 200, upload.text
    enrolled_sig = upload.json()["signature"]
    assert len(enrolled_sig) == 128

    # Photo is never written anywhere in storage_dir
    assert [p for p in Path(settings.storage_dir).rglob("*") if p.is_file()] == []

    # signature_backup in DB is encrypted (NOT raw packed bytes) and decrypts to packed signature
    row = db.get(FaceEnrolment, UUID(eid))
    raw_packed = pack(enrolled_sig)
    assert row.signature_backup is not None
    assert row.signature_backup != raw_packed
    assert fernet.decrypt(row.signature_backup) == raw_packed

    listed = client.get("/enrolments", headers=patient["h"]).json()
    assert len(listed) == 1 and listed[0]["enrolment_id"] == eid
    assert "signature_backup" not in listed[0]

    restored = client.get(f"/enrolments/{eid}/signature", headers=patient["h"])
    assert restored.status_code == 200
    assert restored.json()["signature"] == pytest.approx(enrolled_sig, rel=1e-6, abs=1e-6)


def test_non_image_empty_and_no_usable_face_rejected(client, api, db, monkeypatch):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    eid = client.post(
        "/enrolments",
        json={"name": "Omar", "relationship_or_role": "Son", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]

    r_txt = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("fake.jpg", b"not-an-image", "image/jpeg")},
        headers=patient["h"],
    )
    assert r_txt.status_code == 422 and r_txt.json()["detail"]["code"] == "invalid_image"

    r_gif = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("anim.gif", _img_bytes("GIF"), "image/gif")},
        headers=patient["h"],
    )
    assert r_gif.status_code == 422 and r_gif.json()["detail"]["code"] == "invalid_image"

    r_empty = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("empty.png", b"", "image/png")},
        headers=patient["h"],
    )
    assert r_empty.status_code == 422 and r_empty.json()["detail"]["code"] == "empty_file"

    class _NoFaceEngine:
        def signature(self, image_bytes: bytes):
            return None

    monkeypatch.setattr(face_router, "get_face_engine", lambda: _NoFaceEngine())
    r_none = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("blurry.png", _img_bytes("PNG"), "image/png")},
        headers=patient["h"],
    )
    assert r_none.status_code == 422 and r_none.json()["detail"]["code"] == "no_usable_face"
    db.expire_all()
    assert db.get(FaceEnrolment, UUID(eid)).signature_backup is None
    assert db.query(AuditEntry).filter_by(action="face.enrol").count() == 0


def test_caregiver_created_profile_face_permissions_and_feature_toggle(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid, _pair, phone = make_paired_phone(client, sara, ["FaceRecognition"], name="Dada")

    enrol = client.post(
        "/enrolments",
        json={"patient_id": pid, "name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=sara["h"],
    )
    assert enrol.status_code == 201
    eid = enrol.json()["enrolment_id"]

    assert client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("sara.png", _img_bytes("PNG"), "image/png")},
        headers=sara["h"],
    ).status_code == 200

    # Paired patient phone cannot enrol, upload face, or remove
    assert client.post(
        "/enrolments",
        json={"name": "Friend", "relationship_or_role": "Friend", "consent_given": True},
        headers=phone,
    ).status_code == 403
    assert client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("x.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=phone,
    ).status_code == 403
    assert client.delete(f"/enrolments/{eid}", headers=phone).status_code == 403

    # Paired patient phone can read/restore while FaceRecognition is enabled
    assert len(client.get("/enrolments", headers=phone).json()) == 1
    assert len(client.get(f"/enrolments/{eid}/signature", headers=phone).json()["signature"]) == 128

    # Turning FaceRecognition off immediately blocks read/restore on the paired phone
    assert client.put(
        f"/patient-profiles/{pid}/features",
        json={"features": ["PersonalHealthWallet"]},
        headers=sara["h"],
    ).status_code == 200
    assert client.get("/enrolments", headers=phone).status_code == 403
    assert client.get(f"/enrolments/{eid}/signature", headers=phone).status_code == 403

    # Creator can still read and remove
    assert len(client.get("/enrolments", params={"patient_id": pid}, headers=sara["h"]).json()) == 1
    assert client.delete(f"/enrolments/{eid}", headers=sara["h"]).status_code == 204


def test_linked_caregiver_of_patient_managed_account_denied_all_face_routes(client, api):
    patient, caregiver = setup(api)
    other_patient = api.signup("Patient", "Other", "other@example.com")
    all_perms = [
        {"section": s, "can_view": True, "can_edit": True}
        for s in (
            "MyMedicines",
            "PrescriptionImages",
            "Allergies",
            "Appointments",
            "HealthHistory",
            "EmergencyProfile",
        )
    ]
    link_caregiver(client, patient, caregiver, all_perms)

    eid = client.post(
        "/enrolments",
        json={"name": "Brother", "relationship_or_role": "Brother", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]
    assert client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("b.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    ).status_code == 200

    for caller_headers in (caregiver["h"], other_patient["h"]):
        assert client.post(
            "/enrolments",
            json={
                "patient_id": patient["id"],
                "name": "Friend",
                "relationship_or_role": "Friend",
                "consent_given": True,
            },
            headers=caller_headers,
        ).status_code == 403
        assert client.post(
            f"/enrolments/{eid}/face",
            files={"file": ("x.jpg", _img_bytes("JPEG"), "image/jpeg")},
            headers=caller_headers,
        ).status_code == 403
        assert (
            client.get("/enrolments", params={"patient_id": patient["id"]}, headers=caller_headers).status_code == 403
        )
        assert client.get(f"/enrolments/{eid}/signature", headers=caller_headers).status_code == 403
        assert client.delete(f"/enrolments/{eid}", headers=caller_headers).status_code == 403


def test_audit_entries_and_idempotent_double_delete(client, api, db):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    eid = client.post(
        "/enrolments",
        json={"name": "Grandma Fatima", "relationship_or_role": "Grandmother", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]
    assert client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("g.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    ).status_code == 200

    assert client.delete(f"/enrolments/{eid}", headers=patient["h"]).status_code == 204
    assert client.delete(f"/enrolments/{eid}", headers=patient["h"]).status_code == 204
    db.expire_all()
    assert db.query(FaceEnrolment).count() == 0

    audits = db.query(AuditEntry).order_by(AuditEntry.time).all()
    assert [a.action for a in audits] == ["face.enrol", "face.remove"]
    for a in audits:
        assert a.affected_item == f"enrolment:{eid}"
        assert "Fatima" not in a.affected_item and "Grandmother" not in a.affected_item


def test_housekeeping_job_removes_abandoned_enrolments_after_one_hour(api, db):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    pid = UUID(patient["id"])
    now = utcnow()

    stale_incomplete = FaceEnrolment(
        patient_id=pid,
        name="Abandoned",
        relationship_or_role="Neighbor",
        consented_by="Abandoned",
        enrolled_by=pid,
        consent_time=now - timedelta(hours=2),
        signature_backup=None,
    )
    fresh_incomplete = FaceEnrolment(
        patient_id=pid,
        name="InProgress",
        relationship_or_role="Friend",
        consented_by="InProgress",
        enrolled_by=pid,
        consent_time=now - timedelta(minutes=30),
        signature_backup=None,
    )
    completed_old = FaceEnrolment(
        patient_id=pid,
        name="Enrolled",
        relationship_or_role="Sister",
        consented_by="Enrolled",
        enrolled_by=pid,
        consent_time=now - timedelta(hours=2),
        signature_backup=b"encrypted-backup",
    )
    db.add_all([stale_incomplete, fresh_incomplete, completed_old])
    db.commit()

    worker.housekeeping_job(db)

    db.expire_all()
    remaining_names = {row.name for row in db.query(FaceEnrolment).all()}
    assert remaining_names == {"InProgress", "Enrolled"}


def test_no_recognise_endpoint_and_onnx_engine_real_models():
    paths = [getattr(r, "path", "") for r in app.routes]
    assert not any("recognis" in p.lower() or "recogniz" in p.lower() for p in paths)

    get_face_engine.cache_clear()
    engine1 = get_face_engine()
    engine2 = get_face_engine()
    assert isinstance(engine1, StubFaceEngine)
    assert engine1 is engine2

    # Real ONNX engine loads YuNet + MobileFaceNet models and rejects non-face/blank images cleanly
    onnx = OnnxFaceEngine("models/face_recognizer.onnx", "models/face_detection_yunet_2023mar.onnx")
    assert onnx.detect_and_crop(b"not-an-image") is None
    assert onnx.signature(_img_bytes("JPEG")) is None

    # Procrustes 2D alignment exactly recovers known scale+rotation+translation on 5 landmarks
    import numpy as np

    src = np.array(ARCFACE_DST, dtype=np.float64) * 2.0 + np.array([15.0, 25.0])
    mat = procrustes_similarity_2d(src, ARCFACE_DST)
    ones = np.ones((5, 1), dtype=np.float64)
    mapped = (mat @ np.hstack([src, ones]).T).T
    assert np.max(np.abs(mapped - np.array(ARCFACE_DST))) < 1e-6


def test_default_test_key_encrypts_and_restores_signature(client, api, db):
    assert face_router._fernet is not None
    patient = api.signup("Patient", "Ali", "ali@example.com")
    eid = client.post(
        "/enrolments",
        json={"name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]

    upload = client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("face.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    )
    assert upload.status_code == 200
    enrolled_sig = upload.json()["signature"]

    row = db.get(FaceEnrolment, UUID(eid))
    assert row.signature_backup is not None
    assert row.signature_backup != pack(enrolled_sig)

    restored = client.get(f"/enrolments/{eid}/signature", headers=patient["h"])
    assert restored.status_code == 200
    assert restored.json()["signature"] == pytest.approx(enrolled_sig, rel=1e-6, abs=1e-6)


def test_missing_encryption_key_returns_503_and_preserves_checks(client, api, db, monkeypatch):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    other = api.signup("Patient", "Other", "other@example.com")

    eid_complete = client.post(
        "/enrolments",
        json={"name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]
    assert client.post(
        f"/enrolments/{eid_complete}/face",
        files={"file": ("sara.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    ).status_code == 200

    eid_incomplete = client.post(
        "/enrolments",
        json={"name": "Omar", "relationship_or_role": "Son", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]

    enrol_audits_before = db.query(AuditEntry).filter_by(action="face.enrol").count()
    assert enrol_audits_before == 1

    monkeypatch.setattr(face_router, "_fernet", None)
    monkeypatch.setattr(face_router, "get_face_engine", lambda: pytest.fail("face engine must not run without key"))

    # Authorization still runs before encryption check on upload
    r_unauth_up = client.post(
        f"/enrolments/{eid_incomplete}/face",
        files={"file": ("x.jpg", b"not-an-image", "image/jpeg")},
        headers=other["h"],
    )
    assert r_unauth_up.status_code == 403
    assert r_unauth_up.json()["detail"]["code"] == "access_denied"

    # Authorized upload fails with 503 before image validation/processing, DB write, or audit logging
    r_503_up = client.post(
        f"/enrolments/{eid_incomplete}/face",
        files={"file": ("bad.jpg", b"not-an-image", "image/jpeg")},
        headers=patient["h"],
    )
    assert r_503_up.status_code == 503
    assert r_503_up.json()["detail"]["code"] == "encryption_unavailable"
    db.expire_all()
    assert db.get(FaceEnrolment, UUID(eid_incomplete)).signature_backup is None
    assert db.query(AuditEntry).filter_by(action="face.enrol").count() == enrol_audits_before

    # Authorization and missing-signature (404) checks still run before decryption on restore
    assert client.get(f"/enrolments/{eid_complete}/signature", headers=other["h"]).status_code == 403
    r_404 = client.get(f"/enrolments/{eid_incomplete}/signature", headers=patient["h"])
    assert r_404.status_code == 404
    assert r_404.json()["detail"]["code"] == "not_found"

    r_503_get = client.get(f"/enrolments/{eid_complete}/signature", headers=patient["h"])
    assert r_503_get.status_code == 503
    assert r_503_get.json()["detail"]["code"] == "encryption_unavailable"
    assert "signature" not in r_503_get.json()


def test_invalid_token_on_restore_returns_503_safely(client, api, monkeypatch):
    patient = api.signup("Patient", "Ali", "ali@example.com")
    eid = client.post(
        "/enrolments",
        json={"name": "Sara", "relationship_or_role": "Daughter", "consent_given": True},
        headers=patient["h"],
    ).json()["enrolment_id"]
    assert client.post(
        f"/enrolments/{eid}/face",
        files={"file": ("sara.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    ).status_code == 200

    # Switch to a different key so decryption raises InvalidToken
    monkeypatch.setattr(face_router, "_fernet", Fernet(Fernet.generate_key()))
    r = client.get(f"/enrolments/{eid}/signature", headers=patient["h"])
    assert r.status_code == 503
    body = r.json()
    assert body["detail"]["code"] == "encryption_unavailable"
    assert "InvalidToken" not in body["detail"]["message"]
    assert "signature" not in body

import io
import json
from pathlib import Path

from PIL import Image

from app.core.enums import RecordStatus, Source
from app.models import AuditEntry, MedicineRecord, WalletRecord
from app.routers import ocr as ocr_router
from app.services import ocr_engine as ocr_engine_mod
from app.services import storage as storage_mod
from app.services.ocr_engine import OcrResult, StubOcrEngine, get_ocr_engine
from tests.test_permissions import link_caregiver, setup


def _img_bytes(fmt: str = "JPEG") -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (24, 24), "white").save(buf, fmt)
    return buf.getvalue()


def _assert_no_storage_leaks(payload) -> None:
    dumped = json.dumps(payload)
    assert "file_key" not in dumped
    assert "test_storage" not in dumped
    assert "private_storage" not in dumped
    assert "http://" not in dumped
    assert "https://" not in dumped


def test_ocr_stub_creates_unreviewed_medicine_with_timing_headers_and_blocks_schedule(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    r = client.post(
        "/ocr",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=p["h"],
    )
    assert r.status_code == 200
    assert "x-ocr-time-ms" in r.headers
    assert int(r.headers["x-ocr-time-ms"]) >= 0

    body = r.json()
    _assert_no_storage_leaks(body)
    assert body["usable"] is True
    assert body["processing_ms"] == int(r.headers["x-ocr-time-ms"])
    assert len(body["lines"]) >= 1

    med = body["medicine"]
    assert med["source"] == Source.OCR
    assert med["status"] == RecordStatus.Unreviewed
    assert db.query(AuditEntry).filter_by(action="medicine.confirm").count() == 0
    assert db.query(WalletRecord).filter_by(section="PrescriptionImages").count() == 1

    # Cannot schedule an Unreviewed medicine (FR-24 / SEC-08)
    r_sched = client.post(
        f"/medicines/{med['medicine_id']}/schedule",
        json={"times": ["08:00"], "repeat": "daily"},
        headers=p["h"],
    )
    assert r_sched.status_code == 409 and r_sched.json()["detail"]["code"] == "not_confirmed"


def test_ocr_no_lines_returns_usable_false_and_creates_no_medicine(client, api, db, monkeypatch):
    class EmptyEngine:
        def extract(self, image_bytes: bytes) -> OcrResult:
            return OcrResult(lines=[], fields={"name": None, "strength": None, "instructions": None})

    monkeypatch.setattr(ocr_router, "get_ocr_engine", lambda: EmptyEngine())
    p = api.signup("Patient", "Ali", "ali@example.com")

    r = client.post(
        "/ocr",
        files={"file": ("blank.png", _img_bytes("PNG"), "image/png")},
        headers=p["h"],
    )
    assert r.status_code == 200
    assert "x-ocr-time-ms" in r.headers
    body = r.json()
    assert body["usable"] is False
    assert body["lines"] == []
    assert body["medicine"] is None
    assert isinstance(body["processing_ms"], int)
    assert db.query(MedicineRecord).count() == 0


def test_ocr_engine_failure_returns_503_and_deletes_stored_image(client, api, db, monkeypatch):
    class BrokenEngine:
        def extract(self, image_bytes: bytes) -> OcrResult:
            raise RuntimeError("model crashed")

    monkeypatch.setattr(ocr_router, "get_ocr_engine", lambda: BrokenEngine())
    p = api.signup("Patient", "Ali", "ali@example.com")

    r = client.post(
        "/ocr",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=p["h"],
    )
    assert r.status_code == 503
    assert r.json()["detail"]["code"] == "ocr_unavailable"
    assert db.query(MedicineRecord).count() == 0
    assert db.query(WalletRecord).count() == 0
    assert [f for f in Path("test_storage").rglob("*") if f.is_file()] == []


def test_ocr_empty_name_cannot_be_confirmed_until_corrected(client, api, db, monkeypatch):
    class UnclearNameEngine:
        def extract(self, image_bytes: bytes) -> OcrResult:
            return OcrResult(
                lines=["???"],
                fields={"name": "", "strength": "500 mg", "instructions": "Once daily"},
            )

    monkeypatch.setattr(ocr_router, "get_ocr_engine", lambda: UnclearNameEngine())
    p = api.signup("Patient", "Ali", "ali@example.com")

    r = client.post(
        "/ocr",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=p["h"],
    )
    assert r.status_code == 200
    mid = r.json()["medicine"]["medicine_id"]
    assert r.json()["medicine"]["status"] == RecordStatus.Unreviewed

    r_conf_fail = client.put(f"/medicines/{mid}/confirm", headers=p["h"])
    assert r_conf_fail.status_code == 422
    assert r_conf_fail.json()["detail"]["code"] == "name_required"
    assert db.query(AuditEntry).filter_by(action="medicine.confirm").count() == 0

    r_fix = client.put(f"/medicines/{mid}", json={"name": "Paracetamol"}, headers=p["h"])
    assert r_fix.status_code == 200 and r_fix.json()["status"] == RecordStatus.Unreviewed

    r_conf_ok = client.put(f"/medicines/{mid}/confirm", headers=p["h"])
    assert r_conf_ok.status_code == 200 and r_conf_ok.json()["status"] == RecordStatus.Confirmed
    assert db.query(AuditEntry).filter_by(action="medicine.confirm").count() == 1


def test_ocr_permissions_and_prescription_image_retention(client, api, db):
    patient, caregiver = setup(api)

    # Caregiver omitting patient_id -> 422 patient_required
    r_no_pid = client.post(
        "/ocr",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=caregiver["h"],
    )
    assert r_no_pid.status_code == 422 and r_no_pid.json()["detail"]["code"] == "patient_required"

    # Caregiver with View-only on MyMedicines cannot run OCR -> 403
    link_id = link_caregiver(
        client,
        patient,
        caregiver,
        [{"section": "MyMedicines", "can_view": True, "can_edit": False}],
    )
    r_denied = client.post(
        "/ocr",
        data={"patient_id": patient["id"]},
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=caregiver["h"],
    )
    assert r_denied.status_code == 403 and r_denied.json()["detail"]["code"] == "access_denied"

    # Caregiver with Edit on MyMedicines but NO Edit on PrescriptionImages gets Unreviewed medicine, no image kept
    client.put(
        f"/links/{link_id}/permissions",
        json={"permissions": [{"section": "MyMedicines", "can_view": True, "can_edit": True}]},
        headers=patient["h"],
    )
    r_ok = client.post(
        "/ocr",
        data={"patient_id": patient["id"]},
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=caregiver["h"],
    )
    assert r_ok.status_code == 200
    assert r_ok.json()["usable"] is True
    assert r_ok.json()["medicine"]["source"] == Source.OCR
    assert r_ok.json()["medicine"]["status"] == RecordStatus.Unreviewed
    assert db.query(WalletRecord).count() == 0
    assert [f for f in Path("test_storage").rglob("*") if f.is_file()] == []


def test_ocr_rejects_invalid_empty_and_oversized_files(client, api, db, monkeypatch):
    p = api.signup("Patient", "Ali", "ali@example.com")

    r_fake = client.post(
        "/ocr",
        files={"file": ("fake.jpg", b"plain text not an image", "image/jpeg")},
        headers=p["h"],
    )
    assert r_fake.status_code == 422 and r_fake.json()["detail"]["code"] == "invalid_image"

    r_empty = client.post(
        "/ocr",
        files={"file": ("empty.jpg", b"", "image/jpeg")},
        headers=p["h"],
    )
    assert r_empty.status_code == 422 and r_empty.json()["detail"]["code"] == "empty_file"

    monkeypatch.setattr(storage_mod.settings, "max_upload_mb", 1)
    r_big = client.post(
        "/ocr",
        files={"file": ("big.jpg", b"0" * (1024 * 1024 + 1), "image/jpeg")},
        headers=p["h"],
    )
    assert r_big.status_code == 413 and r_big.json()["detail"]["code"] == "file_too_large"
    assert db.query(MedicineRecord).count() == 0
    assert db.query(WalletRecord).count() == 0


def test_get_ocr_engine_uses_lru_cache(monkeypatch):
    monkeypatch.setattr(ocr_engine_mod.settings, "ocr_engine", "stub")
    get_ocr_engine.cache_clear()
    try:
        first = get_ocr_engine()
        second = get_ocr_engine()
        assert isinstance(first, StubOcrEngine)
        assert first is second
    finally:
        get_ocr_engine.cache_clear()

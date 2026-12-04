import io
import json
from pathlib import Path
from uuid import UUID, uuid4

import pytest
from cryptography.fernet import Fernet
from PIL import Image

from app.core.enums import RecordStatus, Source
from app.models import AuditEntry, MedicineRecord, WalletRecord
from app.services import storage as storage_mod
from app.services.storage import LocalPrivateStorage
from tests.test_permissions import link_caregiver, setup


def _img_bytes(fmt: str = "JPEG") -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (24, 24), "navy").save(buf, fmt)
    return buf.getvalue()


def _assert_no_storage_leaks(payload) -> None:
    dumped = json.dumps(payload)
    assert "file_key" not in dumped
    assert "test_storage" not in dumped
    assert "private_storage" not in dumped
    assert "http://" not in dumped
    assert "https://" not in dumped


def test_wallet_section_actions_allowed_and_forbidden(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")

    # Allergies: add + view work; update -> 403
    r_al = client.put("/wallet/Allergies", json={"details": {"description": "Peanuts"}}, headers=p["h"])
    assert r_al.status_code == 200
    al_list = client.get("/wallet/Allergies", headers=p["h"]).json()
    assert len(al_list) == 1
    _assert_no_storage_leaks(al_list)
    r_al_upd = client.put(
        "/wallet/Allergies",
        json={"record_id": r_al.json()["record_id"], "details": {"description": "Tree nuts"}},
        headers=p["h"],
    )
    assert r_al_upd.status_code == 403 and r_al_upd.json()["detail"]["code"] == "access_denied"

    # HealthHistory: add + view work; update -> 403
    r_hh = client.put("/wallet/HealthHistory", json={"details": {"details": "Appendectomy 2010"}}, headers=p["h"])
    assert r_hh.status_code == 200
    assert len(client.get("/wallet/HealthHistory", headers=p["h"]).json()) == 1
    r_hh_upd = client.put(
        "/wallet/HealthHistory",
        json={"record_id": r_hh.json()["record_id"], "details": {"details": "Edited"}},
        headers=p["h"],
    )
    assert r_hh_upd.status_code == 403 and r_hh_upd.json()["detail"]["code"] == "access_denied"

    # Appointments: add + view + update work; unknown record_id -> 404
    r_ap = client.put(
        "/wallet/Appointments",
        json={"details": {"date_time": "2026-12-10T10:00:00Z", "doctor": "Dr. Khan"}},
        headers=p["h"],
    )
    assert r_ap.status_code == 200
    ap_id = r_ap.json()["record_id"]
    r_ap_upd = client.put(
        "/wallet/Appointments",
        json={"record_id": ap_id, "details": {"date_time": "2026-12-12T11:00:00Z", "doctor": "Dr. Sara"}},
        headers=p["h"],
    )
    assert r_ap_upd.status_code == 200 and r_ap_upd.json()["record_id"] == ap_id
    ap_list = client.get("/wallet/Appointments", headers=p["h"]).json()
    assert len(ap_list) == 1 and ap_list[0]["details"]["doctor"] == "Dr. Sara"
    r_ap_missing = client.put(
        "/wallet/Appointments",
        json={"record_id": str(uuid4()), "details": {"date_time": "2026-12-12T11:00:00Z"}},
        headers=p["h"],
    )
    assert r_ap_missing.status_code == 404 and r_ap_missing.json()["detail"]["code"] == "not_found"

    # EmergencyProfile: only one row per patient; second PUT updates it; GET returns the single row
    r_ep1 = client.put(
        "/wallet/EmergencyProfile",
        json={"details": {"emergency_contact": "0300-1111111"}},
        headers=p["h"],
    )
    r_ep2 = client.put(
        "/wallet/EmergencyProfile",
        json={"details": {"emergency_contact": "0300-2222222", "blood_group": "O+"}},
        headers=p["h"],
    )
    assert r_ep1.status_code == 200 and r_ep2.status_code == 200
    assert r_ep1.json()["record_id"] == r_ep2.json()["record_id"]
    ep_list = client.get("/wallet/EmergencyProfile", headers=p["h"]).json()
    assert len(ep_list) == 1 and ep_list[0]["details"]["emergency_contact"] == "0300-2222222"
    ep_rows = db.query(WalletRecord).filter_by(section="EmergencyProfile").all()
    assert len(ep_rows) == 1 and ep_rows[0].details["emergency_contact"] == "0300-2222222"

    # MyMedicines list via wallet route returns medicines without file_key/URLs
    r_med = client.post("/medicines", json={"name": "Panadol", "strength": "500 mg"}, headers=p["h"])
    assert r_med.status_code == 201
    med_list = client.get("/wallet/MyMedicines", headers=p["h"]).json()
    assert len(med_list) == 1 and med_list[0]["name"] == "Panadol"
    _assert_no_storage_leaks(med_list)

    # JSON PUT on MyMedicines -> 400 wrong_route;
    # JSON PUT on PrescriptionImages hits upload route (422 validation_error)
    r_wrong_med = client.put("/wallet/MyMedicines", json={"details": {"name": "X"}}, headers=p["h"])
    assert r_wrong_med.status_code == 400 and r_wrong_med.json()["detail"]["code"] == "wrong_route"
    r_wrong_img = client.put("/wallet/PrescriptionImages", json={"details": {"x": "y"}}, headers=p["h"])
    assert r_wrong_img.status_code == 422 and r_wrong_img.json()["detail"]["code"] == "validation_error"


@pytest.mark.parametrize(
    ("section", "details"),
    [
        ("Allergies", {"notes": "no description"}),
        ("Allergies", {"description": "   "}),
        ("Allergies", {"description": 123}),
        ("Appointments", {"doctor": "Dr. X"}),
        ("Appointments", {"date_time": "   "}),
        ("HealthHistory", {"summary": "no details"}),
        ("HealthHistory", {"details": ""}),
        ("EmergencyProfile", {"blood_group": "O+"}),
        ("EmergencyProfile", {"emergency_contact": "   "}),
    ],
)
def test_wallet_missing_required_field_returns_422(client, api, section, details):
    p = api.signup("Patient", "Ali", "ali@example.com")
    r = client.put(f"/wallet/{section}", json={"details": details}, headers=p["h"])
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "missing_field"


def test_wallet_details_size_limit(client, api):
    p = api.signup("Patient", "Ali", "ali@example.com")
    # Over 8000 characters in str(details) -> 413 too_large
    r_big = client.put(
        "/wallet/Allergies",
        json={"details": {"description": "x" * 8001}},
        headers=p["h"],
    )
    assert r_big.status_code == 413
    assert r_big.json()["detail"]["code"] == "too_large"

    # Under 8000 characters succeeds
    r_ok = client.put(
        "/wallet/Allergies",
        json={"details": {"description": "x" * 7900}},
        headers=p["h"],
    )
    assert r_ok.status_code == 200


def test_wallet_caregiver_permissions_and_patient_isolation(client, api):
    patient, caregiver = setup(api)
    other_patient = api.signup("Patient", "Bilal", "bilal@example.com")
    ap = client.put(
        "/wallet/Appointments",
        json={"details": {"date_time": "2026-12-10T10:00:00Z"}},
        headers=patient["h"],
    ).json()
    client.put("/wallet/Allergies", json={"details": {"description": "Dust"}}, headers=patient["h"])
    up = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=patient["h"],
    ).json()
    med = client.post("/medicines", json={"name": "Panadol"}, headers=patient["h"]).json()

    # Patient B cannot read, write, upload, download, delete, or view/edit/confirm Patient A's records
    # (even when sending missing fields or an unknown record_id, permission check runs first -> 403)
    assert client.get(f"/patients/{patient['id']}/wallet/Allergies", headers=other_patient["h"]).status_code == 403
    assert client.put(
        f"/patients/{patient['id']}/wallet/Appointments",
        json={"record_id": str(uuid4()), "details": {}},
        headers=other_patient["h"],
    ).status_code == 403
    assert client.put(
        f"/patients/{patient['id']}/wallet/PrescriptionImages",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=other_patient["h"],
    ).status_code == 403
    assert client.get(
        f"/patients/{patient['id']}/wallet/PrescriptionImages/{up['record_id']}/file",
        headers=other_patient["h"],
    ).status_code == 403
    assert client.delete(
        f"/patients/{patient['id']}/wallet/PrescriptionImages/{up['record_id']}",
        headers=other_patient["h"],
    ).status_code == 403
    assert client.get(f"/medicines/{med['medicine_id']}", headers=other_patient["h"]).status_code == 403
    assert client.put(
        f"/medicines/{med['medicine_id']}", json={"strength": "100 mg"}, headers=other_patient["h"]
    ).status_code == 403
    assert client.put(f"/medicines/{med['medicine_id']}/confirm", headers=other_patient["h"]).status_code == 403

    # Cross-patient record_id on own route cannot touch another patient's record -> 404
    assert client.put(
        "/wallet/Appointments",
        json={"record_id": ap["record_id"], "details": {"date_time": "2026-12-11T10:00:00Z"}},
        headers=other_patient["h"],
    ).status_code == 404
    assert client.get(
        f"/wallet/PrescriptionImages/{up['record_id']}/file", headers=other_patient["h"]
    ).status_code == 404
    assert client.delete(
        f"/wallet/PrescriptionImages/{up['record_id']}", headers=other_patient["h"]
    ).status_code == 404

    # Active link with NO permissions -> cannot list any section
    link_id = link_caregiver(client, patient, caregiver, perms=None)
    for sec in ("Allergies", "Appointments", "MyMedicines", "PrescriptionImages"):
        assert client.get(f"/patients/{patient['id']}/wallet/{sec}", headers=caregiver["h"]).status_code == 403

    # View only across Allergies, Appointments, MyMedicines, PrescriptionImages
    client.put(
        f"/links/{link_id}/permissions",
        json={
            "permissions": [
                {"section": "Allergies", "can_view": True, "can_edit": False},
                {"section": "Appointments", "can_view": True, "can_edit": False},
                {"section": "MyMedicines", "can_view": True, "can_edit": False},
                {"section": "PrescriptionImages", "can_view": True, "can_edit": False},
            ]
        },
        headers=patient["h"],
    )
    assert client.get(f"/patients/{patient['id']}/wallet/Allergies", headers=caregiver["h"]).status_code == 200
    assert client.get(f"/patients/{patient['id']}/wallet/MyMedicines", headers=caregiver["h"]).status_code == 200
    assert client.get(f"/medicines/{med['medicine_id']}", headers=caregiver["h"]).status_code == 200
    assert client.get(
        f"/patients/{patient['id']}/wallet/PrescriptionImages/{up['record_id']}/file",
        headers=caregiver["h"],
    ).status_code == 200

    # View only cannot add, update, upload, delete, or confirm -> 403
    assert client.put(
        f"/patients/{patient['id']}/wallet/Allergies",
        json={"details": {"description": "Pollen"}},
        headers=caregiver["h"],
    ).status_code == 403
    assert client.put(
        f"/patients/{patient['id']}/wallet/Appointments",
        json={"record_id": ap["record_id"], "details": {"date_time": "2026-12-12T10:00:00Z"}},
        headers=caregiver["h"],
    ).status_code == 403
    assert client.put(
        f"/patients/{patient['id']}/wallet/PrescriptionImages",
        files={"file": ("rx2.png", _img_bytes("PNG"), "image/png")},
        headers=caregiver["h"],
    ).status_code == 403
    assert client.delete(
        f"/patients/{patient['id']}/wallet/PrescriptionImages/{up['record_id']}",
        headers=caregiver["h"],
    ).status_code == 403
    assert client.post(
        "/medicines", json={"patient_id": patient["id"], "name": "Aspirin"}, headers=caregiver["h"]
    ).status_code == 403
    assert client.put(
        f"/medicines/{med['medicine_id']}", json={"strength": "250 mg"}, headers=caregiver["h"]
    ).status_code == 403
    assert client.put(f"/medicines/{med['medicine_id']}/confirm", headers=caregiver["h"]).status_code == 403

    # Grant Edit -> caregiver can add/update/upload/delete on permitted sections
    client.put(
        f"/links/{link_id}/permissions",
        json={
            "permissions": [
                {"section": "Appointments", "can_view": True, "can_edit": True},
                {"section": "PrescriptionImages", "can_view": True, "can_edit": True},
                {"section": "MyMedicines", "can_view": True, "can_edit": True},
            ]
        },
        headers=patient["h"],
    )
    assert client.put(
        f"/patients/{patient['id']}/wallet/Appointments",
        json={"record_id": ap["record_id"], "details": {"date_time": "2026-12-15T10:00:00Z"}},
        headers=caregiver["h"],
    ).status_code == 200
    up_cg = client.put(
        f"/patients/{patient['id']}/wallet/PrescriptionImages",
        files={"file": ("rx2.png", _img_bytes("PNG"), "image/png")},
        headers=caregiver["h"],
    )
    assert up_cg.status_code == 200
    assert client.delete(
        f"/patients/{patient['id']}/wallet/PrescriptionImages/{up_cg.json()['record_id']}",
        headers=caregiver["h"],
    ).status_code == 204


def test_caregiver_created_profile_wallet_and_feature_toggle(client, api):
    sara = api.signup("Caregiver", "Sara", "sara@example.com")
    pid = client.post(
        "/patient-profiles",
        json={"name": "Dada", "features": ["MedicineReminders"]},
        headers=sara["h"],
    ).json()["patient"]["account_id"]
    code = client.post("/pairing-codes", json={"patient_id": pid}, headers=sara["h"]).json()["code"]
    pair = client.post("/pairings", json={"code": code}).json()
    phone_h = {"Authorization": f"Bearer {pair['access_token']}"}

    # Caregiver creator has full wallet & medicine access
    assert client.put(
        f"/patients/{pid}/wallet/Allergies",
        json={"details": {"description": "Sulfa"}},
        headers=sara["h"],
    ).status_code == 200
    med = client.post("/medicines", json={"patient_id": pid, "name": "Metformin"}, headers=sara["h"])
    assert med.status_code == 201

    # Paired phone without PersonalHealthWallet cannot access wallet sections, but can view medicine (MedicineReminders)
    assert client.get("/wallet/Allergies", headers=phone_h).status_code == 403
    assert client.put("/wallet/Allergies", json={"details": {"description": "X"}}, headers=phone_h).status_code == 403
    assert client.get(f"/medicines/{med.json()['medicine_id']}", headers=phone_h).status_code == 200


def test_image_upload_validation_and_size_cap(client, api, monkeypatch):
    p = api.signup("Patient", "Ali", "ali@example.com")

    r_jpg = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("rx.jpg", _img_bytes("JPEG"), "image/jpeg")},
        headers=p["h"],
    )
    assert r_jpg.status_code == 200

    r_png = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("rx.png", _img_bytes("PNG"), "image/png")},
        headers=p["h"],
    )
    assert r_png.status_code == 200

    # Text file renamed to .jpg must be rejected with 422 invalid_image
    r_fake = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("fake.jpg", b"not actually an image", "image/jpeg")},
        headers=p["h"],
    )
    assert r_fake.status_code == 422 and r_fake.json()["detail"]["code"] == "invalid_image"

    # Unsupported image format (e.g., GIF) -> 422 invalid_image
    r_gif = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("rx.gif", _img_bytes("GIF"), "image/gif")},
        headers=p["h"],
    )
    assert r_gif.status_code == 422 and r_gif.json()["detail"]["code"] == "invalid_image"

    # Empty file -> 422 empty_file
    r_empty = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("empty.jpg", b"", "image/jpeg")},
        headers=p["h"],
    )
    assert r_empty.status_code == 422 and r_empty.json()["detail"]["code"] == "empty_file"

    # File over MAX_UPLOAD_MB must be rejected with 413 file_too_large
    monkeypatch.setattr(storage_mod.settings, "max_upload_mb", 1)
    oversized = b"0" * (1024 * 1024 + 1)
    r_big = client.put(
        "/wallet/PrescriptionImages",
        files={"file": ("big.jpg", oversized, "image/jpeg")},
        headers=p["h"],
    )
    assert r_big.status_code == 413 and r_big.json()["detail"]["code"] == "file_too_large"


def test_encrypted_storage_download_permissions_delete_and_no_file_key_leak(client, api, db, monkeypatch):
    key = Fernet.generate_key().decode()
    monkeypatch.setattr(storage_mod.settings, "file_encryption_key", key)
    storage_mod.get_storage.cache_clear()
    try:
        patient, caregiver = setup(api)
        link_id = link_caregiver(
            client,
            patient,
            caregiver,
            perms=[{"section": "PrescriptionImages", "can_view": False, "can_edit": False}],
        )

        # Create a non-file record to verify image download/delete refuse non-file record_id
        al = client.put("/wallet/Allergies", json={"details": {"description": "Dust"}}, headers=patient["h"]).json()

        plain = _img_bytes("PNG")
        r_up = client.put(
            "/wallet/PrescriptionImages",
            files={"file": ("rx.png", plain, "image/png")},
            headers=patient["h"],
        )
        assert r_up.status_code == 200
        up_json = r_up.json()
        _assert_no_storage_leaks(up_json)
        assert "url" not in up_json and "path" not in up_json
        record_id = up_json["record_id"]

        # Stored bytes on disk must be encrypted (NOT plain image bytes)
        files = [f for f in Path("test_storage").rglob("*") if f.is_file()]
        assert len(files) == 1
        disk_bytes = files[0].read_bytes()
        assert disk_bytes != plain
        assert not disk_bytes.startswith(b"\x89PNG")
        assert Fernet(key.encode()).decrypt(disk_bytes) == plain

        # Listing must not expose file_key or path
        listed = client.get("/wallet/PrescriptionImages", headers=patient["h"]).json()
        assert len(listed) == 1
        assert listed[0]["has_file"] is True
        _assert_no_storage_leaks(listed)

        # Download requires auth and View permission; returns content-type & privacy headers
        dl_own = f"/wallet/PrescriptionImages/{record_id}/file"
        dl_cg = f"/patients/{patient['id']}/wallet/PrescriptionImages/{record_id}/file"
        assert client.get(dl_own).status_code == 401
        assert client.get(dl_cg, headers=caregiver["h"]).status_code == 403
        assert client.get(f"/wallet/PrescriptionImages/{al['record_id']}/file", headers=patient["h"]).status_code == 404
        assert client.delete(f"/wallet/PrescriptionImages/{al['record_id']}", headers=patient["h"]).status_code == 404

        client.put(
            f"/links/{link_id}/permissions",
            json={"permissions": [{"section": "PrescriptionImages", "can_view": True, "can_edit": False}]},
            headers=patient["h"],
        )
        r_dl = client.get(dl_cg, headers=caregiver["h"])
        assert r_dl.status_code == 200
        assert r_dl.content == plain
        assert r_dl.headers["content-type"] == "image/png"
        assert r_dl.headers["cache-control"] == "private, no-store"
        assert r_dl.headers["x-content-type-options"] == "nosniff"

        # Caregiver with View only cannot delete; patient delete removes DB row and disk file
        assert client.delete(
            f"/patients/{patient['id']}/wallet/PrescriptionImages/{record_id}",
            headers=caregiver["h"],
        ).status_code == 403
        assert client.delete(f"/wallet/PrescriptionImages/{record_id}", headers=patient["h"]).status_code == 204
        assert db.query(WalletRecord).filter_by(section="PrescriptionImages").count() == 0
        assert [f for f in Path("test_storage").rglob("*") if f.is_file()] == []
        assert client.get(dl_own, headers=patient["h"]).status_code == 404
    finally:
        storage_mod.get_storage.cache_clear()


@pytest.mark.parametrize("bad_key", ["../secret.jpg", "a/../b.jpg", "/etc/passwd", "a\\b.jpg", "noext", ""])
def test_storage_refuses_traversal_keys(tmp_path, bad_key):
    store = LocalPrivateStorage(str(tmp_path), "")
    with pytest.raises(ValueError, match="invalid storage key"):
        store.put(bad_key, b"data")
    with pytest.raises(ValueError, match="invalid storage key"):
        store.get(bad_key)
    with pytest.raises(ValueError, match="invalid storage key"):
        store.delete(bad_key)


def test_medicine_lifecycle_confirm_and_audit(client, api, db):
    patient, caregiver = setup(api)

    # Caregiver omitting patient_id -> 422 patient_required
    r_no_pid = client.post("/medicines", json={"name": "Panadol"}, headers=caregiver["h"])
    assert r_no_pid.status_code == 422 and r_no_pid.json()["detail"]["code"] == "patient_required"

    # Whitespace-only manual medicine name -> 422 name_required
    r_blank = client.post("/medicines", json={"name": "   "}, headers=patient["h"])
    assert r_blank.status_code == 422 and r_blank.json()["detail"]["code"] == "name_required"

    # Manual medicine -> Confirmed + one medicine.confirm audit entry, no file_key or medicine name in audit
    r_man = client.post(
        "/medicines",
        json={"name": "  Panadol  ", "strength": "500 mg", "instructions": "Twice daily"},
        headers=patient["h"],
    )
    assert r_man.status_code == 201
    med_json = r_man.json()
    assert med_json["name"] == "Panadol"
    assert med_json["status"] == "Confirmed" and med_json["source"] == "Manual"
    _assert_no_storage_leaks(med_json)
    mid = med_json["medicine_id"]

    audits = db.query(AuditEntry).all()
    assert len(audits) == 1
    assert audits[0].action == "medicine.confirm"
    assert audits[0].affected_item == f"medicine:{mid}"
    assert str(audits[0].acting_user_id) == patient["id"]
    assert "Panadol" not in audits[0].affected_item

    # Empty PUT keeps Confirmed status
    r_noop = client.put(f"/medicines/{mid}", json={}, headers=patient["h"])
    assert r_noop.status_code == 200 and r_noop.json()["status"] == "Confirmed"

    # Editing a Confirmed medicine turns it back to Unreviewed
    r_upd = client.put(f"/medicines/{mid}", json={"instructions": "After food"}, headers=patient["h"])
    assert r_upd.status_code == 200 and r_upd.json()["status"] == "Unreviewed"

    # Confirming returns it to Confirmed and records a second medicine.confirm audit entry
    r_reconf = client.put(f"/medicines/{mid}/confirm", headers=patient["h"])
    assert r_reconf.status_code == 200 and r_reconf.json()["status"] == "Confirmed"
    assert db.query(AuditEntry).filter_by(action="medicine.confirm").count() == 2

    # Confirming an Unreviewed medicine with empty name fails with 422 name_required and writes no audit entry
    blank_med = MedicineRecord(
        patient_id=UUID(patient["id"]), name="   ", source=Source.OCR, status=RecordStatus.Unreviewed
    )
    db.add(blank_med)
    db.commit()
    r_conf = client.put(f"/medicines/{blank_med.medicine_id}/confirm", headers=patient["h"])
    assert r_conf.status_code == 422 and r_conf.json()["detail"]["code"] == "name_required"
    assert db.query(AuditEntry).filter_by(action="medicine.confirm").count() == 2

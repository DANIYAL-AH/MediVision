from datetime import timedelta
from uuid import UUID

from app import worker
from app.core.enums import LinkStatus, WalletSection
from app.core.types import utcnow
from app.models import AuditEntry, CaregiverLink, PairingCode
from tests.test_permissions import link_caregiver, setup


def test_allowed_and_forbidden_link_transitions(client, api):
    patient, caregiver = setup(api)
    outsider = api.signup("Caregiver", "Omar", "omar@example.com")

    # 1. Pending -> Declined (only caregiver)
    r = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r.status_code == 201
    link1 = r.json()["link_id"]

    # Forbidden: patient cannot accept or decline; caregiver cannot cancel; pending cannot become revoked/expired
    assert client.put(f"/links/{link1}", json={"status": "Active"}, headers=patient["h"]).status_code == 403
    assert client.put(f"/links/{link1}", json={"status": "Declined"}, headers=patient["h"]).status_code == 403
    assert client.put(f"/links/{link1}", json={"status": "Cancelled"}, headers=caregiver["h"]).status_code == 403
    assert client.put(f"/links/{link1}", json={"status": "Revoked"}, headers=patient["h"]).status_code == 409
    assert client.put(f"/links/{link1}", json={"status": "Expired"}, headers=patient["h"]).status_code == 409
    assert client.put(f"/links/{link1}", json={"status": "Active"}, headers=outsider["h"]).status_code == 404

    r_dec = client.put(f"/links/{link1}", json={"status": "Declined"}, headers=caregiver["h"])
    assert r_dec.status_code == 200 and r_dec.json()["status"] == "Declined"
    # Terminal: Declined cannot transition to Active or Cancelled
    for actor_h in (caregiver["h"], patient["h"]):
        r_term = client.put(f"/links/{link1}", json={"status": "Active"}, headers=actor_h)
        assert r_term.status_code == 409 and r_term.json()["detail"]["code"] == "invalid_transition"

    # 2. Pending -> Cancelled (only patient)
    link2 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"]).json()["link_id"]
    r_can = client.put(f"/links/{link2}", json={"status": "Cancelled"}, headers=patient["h"])
    assert r_can.status_code == 200 and r_can.json()["status"] == "Cancelled"
    assert client.put(f"/links/{link2}", json={"status": "Active"}, headers=caregiver["h"]).status_code == 409

    # 3. Pending -> Active (caregiver) -> Revoked (only patient)
    link3 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"]).json()["link_id"]
    r_act = client.put(f"/links/{link3}", json={"status": "Active"}, headers=caregiver["h"])
    assert r_act.status_code == 200 and r_act.json()["status"] == "Active"
    assert client.put(f"/links/{link3}", json={"status": "Revoked"}, headers=caregiver["h"]).status_code == 403
    assert client.put(f"/links/{link3}", json={"status": "Cancelled"}, headers=patient["h"]).status_code == 409

    r_rev = client.put(f"/links/{link3}", json={"status": "Revoked"}, headers=patient["h"])
    assert r_rev.status_code == 200 and r_rev.json()["status"] == "Revoked"
    assert client.put(f"/links/{link3}", json={"status": "Active"}, headers=caregiver["h"]).status_code == 409


def test_invitation_unknown_email_and_duplicate_open_invitation(client, api):
    patient, caregiver = setup(api)
    other_patient = api.signup("Patient", "Bilal", "bilal@example.com")

    r_missing = client.post("/links", json={"caregiver_email": "nobody@example.com"}, headers=patient["h"])
    assert r_missing.status_code == 404
    assert r_missing.json()["detail"]["code"] == "caregiver_not_found"

    # A Patient account email is not a Caregiver account
    r_wrong_role = client.post("/links", json={"caregiver_email": "bilal@example.com"}, headers=patient["h"])
    assert r_wrong_role.status_code == 404
    assert r_wrong_role.json()["detail"]["code"] == "caregiver_not_found"

    # Duplicate Pending invitation -> 409
    r1 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r1.status_code == 201
    link_id = r1.json()["link_id"]
    r_dup_pending = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r_dup_pending.status_code == 409
    assert r_dup_pending.json()["detail"]["code"] == "link_exists"

    # Duplicate Active invitation -> 409
    client.put(f"/links/{link_id}", json={"status": "Active"}, headers=caregiver["h"])
    r_dup_active = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r_dup_active.status_code == 409
    assert r_dup_active.json()["detail"]["code"] == "link_exists"
    assert other_patient["id"] != patient["id"]


def test_pending_link_expires_when_touched_and_in_worker(client, api, db):
    patient, caregiver = setup(api)

    # 1. Expired when touched via GET /links and PUT /links/{id}
    r1 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    link1_id = UUID(r1.json()["link_id"])
    row1 = db.get(CaregiverLink, link1_id)
    row1.expires_at = utcnow() - timedelta(minutes=1)
    db.commit()

    listed = client.get("/links", headers=caregiver["h"]).json()
    assert len(listed) == 1 and listed[0]["status"] == "Expired"

    r_accept = client.put(f"/links/{link1_id}", json={"status": "Active"}, headers=caregiver["h"])
    assert r_accept.status_code == 409 and r_accept.json()["detail"]["code"] == "invalid_transition"

    # Re-inviting after expiry succeeds; test expiry when touched via POST /links
    r2 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r2.status_code == 201
    link2_id = UUID(r2.json()["link_id"])
    row2 = db.get(CaregiverLink, link2_id)
    row2.expires_at = utcnow() - timedelta(minutes=1)
    db.commit()

    r3 = client.post("/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"])
    assert r3.status_code == 201
    db.expire_all()
    assert db.get(CaregiverLink, link2_id).status == LinkStatus.Expired

    # 2. Expired by worker.expire_links_job
    link3_id = UUID(r3.json()["link_id"])
    row3 = db.get(CaregiverLink, link3_id)
    row3.expires_at = utcnow() - timedelta(seconds=5)
    db.commit()

    worker.expire_links_job(db)
    db.expire_all()
    assert db.get(CaregiverLink, link3_id).status == LinkStatus.Expired


def test_permissions_require_active_link_and_audit_only_real_changes(client, api, db):
    patient, caregiver = setup(api)
    link_id = client.post(
        "/links", json={"caregiver_email": caregiver["email"]}, headers=patient["h"]
    ).json()["link_id"]
    perm_body = {"permissions": [{"section": "Allergies", "can_view": True, "can_edit": False}]}

    # Pending link cannot receive permissions
    r_pend = client.put(f"/links/{link_id}/permissions", json=perm_body, headers=patient["h"])
    assert r_pend.status_code == 409 and r_pend.json()["detail"]["code"] == "link_not_active"
    assert db.query(AuditEntry).count() == 0

    # Active link accepts permissions and writes 1 audit entry
    client.put(f"/links/{link_id}", json={"status": "Active"}, headers=caregiver["h"])
    r_set = client.put(f"/links/{link_id}/permissions", json=perm_body, headers=patient["h"])
    assert r_set.status_code == 200
    entries = db.query(AuditEntry).all()
    assert len(entries) == 1
    assert entries[0].action == "permission.update"
    assert entries[0].acting_user_id == UUID(patient["id"])

    # Repeating the exact same permission writes NO new audit entry
    r_same = client.put(f"/links/{link_id}/permissions", json=perm_body, headers=patient["h"])
    assert r_same.status_code == 200
    assert db.query(AuditEntry).count() == 1

    # Changing permission writes 1 more audit entry
    r_chg = client.put(
        f"/links/{link_id}/permissions",
        json={"permissions": [{"section": "Allergies", "can_view": True, "can_edit": True}]},
        headers=patient["h"],
    )
    assert r_chg.status_code == 200
    assert db.query(AuditEntry).count() == 2

    # Revoking writes link.revoke, blocks permissions update, and denies next request immediately
    assert client.put(f"/links/{link_id}", json={"status": "Revoked"}, headers=patient["h"]).status_code == 200
    actions = [a.action for a in db.query(AuditEntry).order_by(AuditEntry.time).all()]
    assert actions == ["permission.update", "permission.update", "link.revoke"]

    assert client.put(f"/links/{link_id}/permissions", json=perm_body, headers=patient["h"]).status_code == 409
    assert client.get(f"/patients/{patient['id']}/wallet/Allergies", headers=caregiver["h"]).status_code == 403


def test_get_patients_lists_permissions_for_both_arrangements(client, api):
    patient, caregiver = setup(api)
    link_caregiver(
        client,
        patient,
        caregiver,
        perms=[{"section": "Allergies", "can_view": True, "can_edit": False}],
    )
    created_resp = client.post(
        "/patient-profiles",
        json={"name": "Dada", "features": ["MedicineReminders", "FaceRecognition"]},
        headers=caregiver["h"],
    )
    assert created_resp.status_code == 201
    created_pid = created_resp.json()["patient"]["account_id"]

    patients = client.get("/patients", headers=caregiver["h"]).json()
    by_id = {p["patient_id"]: p for p in patients}
    assert set(by_id) == {patient["id"], created_pid}

    pm = by_id[patient["id"]]
    assert pm["arrangement"] == "PatientManaged"
    assert pm["features"] is None
    assert pm["permissions"] == [{"section": "Allergies", "can_view": True, "can_edit": False}]

    cc = by_id[created_pid]
    assert cc["arrangement"] == "CaregiverCreated"
    assert cc["features"] == {
        "PersonalHealthWallet": False,
        "MedicineReminders": True,
        "FaceRecognition": True,
    }
    expected_sections = {s.value for s in WalletSection}
    assert {p["section"] for p in cc["permissions"]} == expected_sections
    assert all(p["can_view"] is True and p["can_edit"] is True for p in cc["permissions"])


def test_pairing_code_expiry_replacement_and_wrong_code(client, api, db):
    caregiver = api.signup("Caregiver", "Sara", "sara@example.com")
    pid = client.post(
        "/patient-profiles",
        json={"name": "Nana", "features": ["PersonalHealthWallet"]},
        headers=caregiver["h"],
    ).json()["patient"]["account_id"]

    # Wrong pairing code -> 400 invalid_code
    r_wrong = client.post("/pairings", json={"code": "WRONGCODE"})
    assert r_wrong.status_code == 400 and r_wrong.json()["detail"]["code"] == "invalid_code"

    # Newer code cancels older unused code
    code1 = client.post("/pairing-codes", json={"patient_id": pid}, headers=caregiver["h"]).json()["code"]
    code2 = client.post("/pairing-codes", json={"patient_id": pid}, headers=caregiver["h"]).json()["code"]
    r_old = client.post("/pairings", json={"code": code1})
    assert r_old.status_code == 400 and r_old.json()["detail"]["code"] == "invalid_code"

    # Expired code (> 10 minutes) -> 400 invalid_code
    latest = db.query(PairingCode).filter_by(used=False).one()
    latest.expires_at = utcnow() - timedelta(minutes=1)
    db.commit()
    r_exp = client.post("/pairings", json={"code": code2})
    assert r_exp.status_code == 400 and r_exp.json()["detail"]["code"] == "invalid_code"

    # Fresh code works once, fails on reuse
    code3 = client.post("/pairing-codes", json={"patient_id": pid}, headers=caregiver["h"]).json()["code"]
    r_ok = client.post("/pairings", json={"code": code3})
    assert r_ok.status_code == 200 and r_ok.json()["features"]["PersonalHealthWallet"] is True
    r_reuse = client.post("/pairings", json={"code": code3})
    assert r_reuse.status_code == 400 and r_reuse.json()["detail"]["code"] == "invalid_code"

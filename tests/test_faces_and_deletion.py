import io
from datetime import timedelta
from uuid import UUID

from PIL import Image

from app.core.types import utcnow
from app.models import AuditEntry, DeletionRequest, FaceEnrolment, User
from app.services import deletion


def jpeg():
    buf = io.BytesIO()
    Image.new("RGB", (30, 30), "gray").save(buf, "JPEG")
    return buf.getvalue()


def test_no_consent_means_nothing_is_stored(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    body = {"name": "Uncle", "relationship_or_role": "Uncle", "consent_given": False}
    assert client.post("/enrolments", json=body, headers=p["h"]).status_code == 422
    assert db.query(FaceEnrolment).count() == 0


def test_enrol_then_remove_deletes_the_backup_and_audits(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    body = {"name": "Uncle", "relationship_or_role": "Uncle", "consent_given": True}
    eid = client.post("/enrolments", json=body, headers=p["h"]).json()["enrolment_id"]
    r = client.post(f"/enrolments/{eid}/face", files={"file": ("f.jpg", jpeg(), "image/jpeg")}, headers=p["h"])
    assert r.status_code == 200 and len(r.json()["signature"]) == 128
    assert db.get(FaceEnrolment, UUID(eid)).signature_backup is not None
    assert client.delete(f"/enrolments/{eid}", headers=p["h"]).status_code == 204
    assert client.delete(f"/enrolments/{eid}", headers=p["h"]).status_code == 204  # safe to repeat
    db.expire_all()
    assert db.query(FaceEnrolment).count() == 0
    assert sorted(a.action for a in db.query(AuditEntry)) == ["face.enrol", "face.remove"]


def test_linked_caregiver_cannot_enrol_faces(client, api):
    p = api.signup("Patient", "Ali", "ali@example.com")
    c = api.signup("Caregiver", "Sara", "sara@example.com")
    link = client.post("/links", json={"caregiver_email": "sara@example.com"}, headers=p["h"]).json()["link_id"]
    client.put(f"/links/{link}", json={"status": "Active"}, headers=c["h"])
    body = {"patient_id": p["id"], "name": "Uncle", "relationship_or_role": "Uncle", "consent_given": True}
    assert client.post("/enrolments", json=body, headers=c["h"]).status_code == 403


def test_deletion_can_be_cancelled_and_runs_after_the_grace_period(client, api, db):
    p = api.signup("Patient", "Ali", "ali@example.com")
    r = client.post("/deletion-requests", headers=p["h"])
    assert r.status_code == 201 and r.json()["status"] == "Scheduled"
    rid = r.json()["request_id"]
    assert client.put(f"/deletion-requests/{rid}", json={"status": "Cancelled"}, headers=p["h"]).status_code == 200

    r = client.post("/deletion-requests", headers=p["h"])  # request again, then let 7 days pass
    row = db.get(DeletionRequest, UUID(r.json()["request_id"]))
    row.scheduled_for = utcnow() - timedelta(minutes=1)
    db.commit()
    assert deletion.process_due_deletions(db) == 1
    db.expire_all()
    assert db.query(User).count() == 0
    assert db.get(DeletionRequest, row.request_id).status == "Completed"

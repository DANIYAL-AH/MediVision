"""Component: Face Signature Service (IFaceSignature, INT-07). UC-13.
Recognition itself (UC-14) runs on the phone, so there is no recognise endpoint here (FR-37)."""
from uuid import UUID

from cryptography.fernet import Fernet, InvalidToken
from fastapi import APIRouter, Depends, File, Response, UploadFile
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.deps import get_current_user
from app.core.errors import access_denied, api_error
from app.core.security import fernet_for
from app.core.types import utcnow
from app.models import FaceEnrolment, User
from app.schemas import EnrolmentIn, EnrolmentOut
from app.services import audit
from app.services.face_engine import get_face_engine, pack, unpack
from app.services.permission import can_manage_faces, can_read_faces
from app.services.storage import read_upload, validate_image

router = APIRouter(tags=["face"])
_fernet = fernet_for(settings.face_backup_key)


def _require_fernet() -> Fernet:
    if _fernet is None:
        raise api_error(503, "encryption_unavailable", "Face signature encryption is not configured.")
    return _fernet


def _protect(raw: bytes) -> bytes:
    return _require_fernet().encrypt(raw)


def _unprotect(raw: bytes) -> bytes:
    try:
        return _require_fernet().decrypt(raw)
    except InvalidToken:
        raise api_error(503, "encryption_unavailable", "Face signature backup could not be decrypted.") from None


def _get(db: Session, actor: User, enrolment_id: UUID) -> FaceEnrolment:
    row = db.get(FaceEnrolment, enrolment_id)
    if row is None or not can_manage_faces(db, actor, row.patient_id):
        raise access_denied()
    return row


@router.post("/enrolments", response_model=EnrolmentOut, status_code=201)
def create_enrolment(body: EnrolmentIn, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Consent comes FIRST (FR-33): without it nothing is stored and no photo may be taken."""
    patient_id = body.patient_id or actor.account_id
    if not can_manage_faces(db, actor, patient_id):
        raise access_denied()
    if not body.consent_given:
        raise api_error(422, "consent_required", "The person must agree before a face image is captured.")
    row = FaceEnrolment(patient_id=patient_id, name=body.name.strip(),
                        relationship_or_role=body.relationship_or_role.strip(),
                        consented_by=(body.consented_by or body.name).strip(),
                        enrolled_by=actor.account_id, consent_time=utcnow())
    db.add(row)
    db.commit()
    return row


@router.post("/enrolments/{enrolment_id}/face")
def upload_face(enrolment_id: UUID, file: UploadFile = File(...), actor: User = Depends(get_current_user),
                db: Session = Depends(get_db)):
    """Creates the signature, keeps an encrypted backup and DISCARDS the photo (DD-07, SEC-05)."""
    row = _get(db, actor, enrolment_id)
    _require_fernet()
    data = read_upload(file)
    validate_image(data)
    signature = get_face_engine().signature(data)  # the photo lives only in memory
    del data
    if signature is None:
        raise api_error(422, "no_usable_face", "No clear face was found. Please try again in better light.")
    row.signature_backup = _protect(pack(signature))
    audit.record(db, actor.account_id, "face.enrol", f"enrolment:{row.enrolment_id}")
    db.commit()
    return {"enrolment_id": row.enrolment_id, "signature": signature}


@router.get("/enrolments", response_model=list[EnrolmentOut])
def list_enrolments(patient_id: UUID | None = None, actor: User = Depends(get_current_user),
                    db: Session = Depends(get_db)):
    pid = patient_id or actor.account_id
    if not can_read_faces(db, actor, pid):  # FIX-01: a paired patient phone may read, not manage
        raise access_denied()
    return db.scalars(select(FaceEnrolment).where(
        FaceEnrolment.patient_id == pid, FaceEnrolment.signature_backup.is_not(None))).all()


@router.get("/enrolments/{enrolment_id}/signature")
def restore_signature(enrolment_id: UUID, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """PROPOSED (D-17): lets a new or paired phone download signatures from the protected backup (UC-14)."""
    row = db.get(FaceEnrolment, enrolment_id)
    if row is None or not can_read_faces(db, actor, row.patient_id):  # FIX-01
        raise access_denied()
    if row.signature_backup is None:
        raise api_error(404, "not_found", "No signature stored.")
    return {"enrolment_id": row.enrolment_id, "signature": unpack(_unprotect(row.signature_backup))}


@router.delete("/enrolments/{enrolment_id}", status_code=204)
def remove_enrolment(enrolment_id: UUID, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """FR-36: deletes the enrolment and the backup signature. Safe to repeat: the phone may replay it."""
    row = db.get(FaceEnrolment, enrolment_id)
    if row is None:
        return Response(status_code=204)  # already removed
    row = _get(db, actor, enrolment_id)
    audit.record(db, actor.account_id, "face.remove", f"enrolment:{row.enrolment_id}")
    db.delete(row)
    db.commit()
    return Response(status_code=204)

"""Component: Face Signature Service (IFaceSignature, INT-07). UC-13.
Recognition itself (UC-14) runs on the phone, so there is no recognise endpoint here (FR-37)."""
import re
from datetime import datetime
from hashlib import sha256
from uuid import UUID

from cryptography.fernet import Fernet, InvalidToken
from fastapi import APIRouter, Depends, File, Form, HTTPException, Response, UploadFile
from sqlalchemy import select, update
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
from app.services.face_engine import (
    FACE_UNAVAILABLE,
    MODEL_VERSION_PREFIX,
    get_face_engine,
    is_stub_signature,
    pack,
    unpack,
    validate_signature,
)
from app.services.permission import can_manage_faces, can_read_faces
from app.services.storage import read_upload, validate_image

router = APIRouter(tags=["face"])
_fernet = fernet_for(settings.face_backup_key)
_CONSENT_TTL_SECONDS = 15 * 60
_VERSION_TAG = re.compile(re.escape(MODEL_VERSION_PREFIX.encode()) + rb"[0-9a-f]{64}")
_EMBEDDING_BYTES = 128 * 4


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


def _consent_challenge(enrolment_id: UUID, actor_id: UUID, recorded_at: datetime) -> bytes:
    return f"renew:{enrolment_id}:{actor_id}:{recorded_at.isoformat()}".encode()


def _signature_payload(enrolment_id: UUID, backup: bytes) -> dict:
    raw = _unprotect(backup)
    version = None
    if len(raw) != _EMBEDDING_BYTES:
        tag, _, raw = raw.partition(b"\n")
        if not _VERSION_TAG.fullmatch(tag):
            raise api_error(503, "invalid_face_signature", "The saved face signature is invalid.")
        version = tag.decode()
    if len(raw) != _EMBEDDING_BYTES or not validate_signature(signature := unpack(raw), unit=version is not None):
        raise api_error(503, "invalid_face_signature", "The saved face signature is invalid.")
    if version is None and not is_stub_signature(signature):
        version = "legacy-unversioned"
    payload = {"enrolment_id": enrolment_id, "signature": signature}
    if version is not None:
        payload.update(model_version=version, signature_revision=sha256(backup).hexdigest())
    return payload


def _require_enrolment_writes() -> None:
    if not settings.face_enrolment_writes_enabled:
        raise api_error(503, "face_engine_unavailable", "Face enrolment is temporarily unavailable. Try again later.")


def _require_renewal(row: FaceEnrolment, actor: User, renewal_token: str | None) -> None:
    try:
        recorded = _require_fernet().decrypt((renewal_token or "").encode(), ttl=_CONSENT_TTL_SECONDS)
    except InvalidToken:
        recorded = b""
    if recorded != _consent_challenge(row.enrolment_id, actor.account_id, row.consent_time):
        raise api_error(422, "consent_required", "Record fresh consent before taking a new photo.")


@router.post("/enrolments", response_model=EnrolmentOut, response_model_exclude_none=True, status_code=201)
def create_enrolment(body: EnrolmentIn, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Consent comes FIRST (FR-33): without it nothing is stored and no photo may be taken."""
    patient_id = body.patient_id or actor.account_id
    if not can_manage_faces(db, actor, patient_id):
        raise access_denied()
    if not body.consent_given:
        raise api_error(422, "consent_required", "The person must agree before a face image is captured.")
    _require_enrolment_writes()
    if body.renew_enrolment_id is not None:
        row = _get(db, actor, body.renew_enrolment_id)
        if row.patient_id != patient_id or row.signature_backup is None:
            raise api_error(409, "conflict", "This enrolment cannot be renewed.")
        existing = _signature_payload(row.enrolment_id, row.signature_backup)
        if existing.get("model_version") != "legacy-unversioned" and not is_stub_signature(existing["signature"]):
            raise api_error(409, "conflict", "This enrolment already has a compatible face signature.")
        recorded_at = utcnow()
        recorded = db.execute(
            update(FaceEnrolment).where(
                FaceEnrolment.enrolment_id == row.enrolment_id,
                FaceEnrolment.signature_backup == row.signature_backup,
                FaceEnrolment.consent_time == row.consent_time,
            ).values(consent_time=recorded_at, consented_by=(body.consented_by or row.name).strip()),
        )
        if recorded.rowcount != 1:
            raise api_error(409, "conflict", "This enrolment changed. Refresh the list.")
        token = _protect(_consent_challenge(row.enrolment_id, actor.account_id, recorded_at)).decode()
        db.commit()
        return EnrolmentOut.model_validate(row).model_copy(update={
            "consent_time": recorded_at, "renewal_token": token,
        })
    row = FaceEnrolment(patient_id=patient_id, name=body.name.strip(),
                        relationship_or_role=body.relationship_or_role.strip(),
                        consented_by=(body.consented_by or body.name).strip(),
                        enrolled_by=actor.account_id, consent_time=utcnow())
    db.add(row)
    db.commit()
    return row


@router.post("/enrolments/{enrolment_id}/face")
def upload_face(enrolment_id: UUID, file: UploadFile = File(...), actor: User = Depends(get_current_user),
                db: Session = Depends(get_db), replace_legacy: bool = Form(False),
                renewal_token: str | None = Form(None)):
    """Creates the signature, keeps an encrypted backup and DISCARDS the photo (DD-07, SEC-05)."""
    row = _get(db, actor, enrolment_id)
    _require_enrolment_writes()
    _require_fernet()
    previous = row.signature_backup
    if replace_legacy:
        if previous is None:
            raise api_error(409, "conflict", "This enrolment no longer needs a new face photo. Refresh the list.")
        existing = _signature_payload(enrolment_id, previous)
        if existing.get("model_version") != "legacy-unversioned" and not is_stub_signature(existing["signature"]):
            raise api_error(409, "conflict", "This enrolment no longer needs a new face photo. Refresh the list.")
        _require_renewal(row, actor, renewal_token)
    elif previous is not None:
        raise api_error(409, "conflict", "A face signature is already saved. Use Re-enrol for an older signature.")
    data = read_upload(file)
    validate_image(data)
    engine = get_face_engine()
    try:
        signature = engine.signature(data)  # the photo lives only in memory
    except HTTPException:
        raise
    except Exception as error:
        raise api_error(503, "face_engine_unavailable", FACE_UNAVAILABLE) from error
    finally:
        del data
    if signature is None:
        raise api_error(422, "no_usable_face", "No clear face was found. Please try again in better light.")
    if replace_legacy and is_stub_signature(signature):
        raise api_error(503, "face_engine_unavailable", "Face enrolment requires the ONNX face engine.")
    version = getattr(engine, "model_version", None)
    if not validate_signature(signature, unit=version is not None):
        raise api_error(503, "face_engine_unavailable", FACE_UNAVAILABLE)
    raw = pack(signature)
    if version is not None:
        tag = version.encode()
        if not _VERSION_TAG.fullmatch(tag):
            raise api_error(503, "face_engine_unavailable", FACE_UNAVAILABLE)
        raw = tag + b"\n" + raw
    backup = _protect(raw)
    saved = db.execute(
        update(FaceEnrolment)
        .where(FaceEnrolment.enrolment_id == enrolment_id, FaceEnrolment.signature_backup == previous,
               FaceEnrolment.consent_time == row.consent_time)
        .values(signature_backup=backup)
    )
    if saved.rowcount != 1:
        raise api_error(409, "conflict", "This enrolment changed while the photo was processed. Refresh the list.")
    audit.record(db, actor.account_id, "face.enrol", f"enrolment:{enrolment_id}")
    db.commit()
    return _signature_payload(enrolment_id, backup) if version is not None else {
        "enrolment_id": enrolment_id, "signature": signature,
    }


@router.get("/enrolments", response_model=list[EnrolmentOut], response_model_exclude_none=True)
def list_enrolments(patient_id: UUID | None = None, actor: User = Depends(get_current_user),
                    db: Session = Depends(get_db)):
    pid = patient_id or actor.account_id
    if not can_read_faces(db, actor, pid):  # FIX-01: a paired patient phone may read, not manage
        raise access_denied()
    rows = db.scalars(select(FaceEnrolment).where(
        FaceEnrolment.patient_id == pid, FaceEnrolment.signature_backup.is_not(None))).all()
    return [EnrolmentOut.model_validate(row).model_copy(update={
        "signature_revision": sha256(row.signature_backup).hexdigest(),
    }) for row in rows]


@router.get("/enrolments/{enrolment_id}/signature")
def restore_signature(enrolment_id: UUID, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """PROPOSED (D-17): lets a new or paired phone download signatures from the protected backup (UC-14)."""
    row = db.get(FaceEnrolment, enrolment_id)
    if row is None or not can_read_faces(db, actor, row.patient_id):  # FIX-01
        raise access_denied()
    if row.signature_backup is None:
        raise api_error(404, "not_found", "No signature stored.")
    return _signature_payload(row.enrolment_id, row.signature_backup)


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

"""Component: Wallet and Medicines (IWallet), part 1: Wallet sections. UC-06, UC-12."""
from uuid import UUID

from fastapi import APIRouter, Depends, File, Response, UploadFile
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.deps import get_current_user
from app.core.enums import Action, WalletSection
from app.core.errors import api_error
from app.models import MedicineRecord, ReminderSchedule, User, WalletRecord
from app.schemas import MedicineOut, ScheduleOut, WalletPutIn
from app.services.permission import require_access
from app.services.storage import get_storage, new_key, read_upload, validate_image

router = APIRouter(tags=["wallet"])

# Minimum fields per section, taken from the domain model (Figure 4.38). More fields = decision D-20.
REQUIRED = {
    WalletSection.Allergies: "description",
    WalletSection.Appointments: "date_time",
    WalletSection.HealthHistory: "details",
    WalletSection.EmergencyProfile: "emergency_contact",
}


def medicine_out(db: Session, med: MedicineRecord) -> MedicineOut:
    schedule = db.scalar(select(ReminderSchedule).where(ReminderSchedule.medicine_id == med.medicine_id))
    out = MedicineOut.model_validate(med)
    out.schedule = ScheduleOut.model_validate(schedule) if schedule else None
    return out


def _list(db: Session, actor: User, patient_id: UUID, section: WalletSection):
    require_access(db, actor, patient_id, section, Action.view)
    if section == WalletSection.MyMedicines:
        meds = db.scalars(select(MedicineRecord).where(MedicineRecord.patient_id == patient_id)
                          .order_by(MedicineRecord.created_at)).all()
        return [medicine_out(db, m) for m in meds]
    rows = db.scalars(select(WalletRecord).where(
        WalletRecord.patient_id == patient_id, WalletRecord.section == section)
        .order_by(WalletRecord.created_at)).all()
    return [{"record_id": r.record_id, "section": r.section, "details": r.details,
             "has_file": r.file_key is not None, "created_at": r.created_at} for r in rows]


def _put(db: Session, actor: User, patient_id: UUID, section: WalletSection, body: WalletPutIn):
    if section in (WalletSection.MyMedicines, WalletSection.PrescriptionImages):
        raise api_error(400, "wrong_route", "Use /medicines for medicines and the upload route for images.")
    require_access(db, actor, patient_id, section, Action.add)  # deny unauthorised callers before lookup/validation
    key = REQUIRED[section]
    if not isinstance(body.details.get(key), str) or not body.details[key].strip():
        raise api_error(422, "missing_field", f"'{key}' is required for {section.value}.")
    if len(str(body.details)) > 8000:
        raise api_error(413, "too_large", "These details are too long.")
    record = None
    if section == WalletSection.EmergencyProfile:  # one Emergency Profile per patient
        record = db.scalar(select(WalletRecord).where(
            WalletRecord.patient_id == patient_id, WalletRecord.section == section))
    elif body.record_id is not None:
        record = db.get(WalletRecord, body.record_id)
        if record is None or record.patient_id != patient_id or record.section != section:
            raise api_error(404, "not_found", "Record not found.")
    action = Action.update if record is not None else Action.add
    require_access(db, actor, patient_id, section, action)  # Edit access, and the action must exist
    if record is None:
        record = WalletRecord(patient_id=patient_id, section=section, details=body.details)
        db.add(record)
    else:
        record.details = body.details
    db.commit()
    return {"record_id": record.record_id, "section": record.section, "details": record.details}


def _upload(db: Session, actor: User, patient_id: UUID, file: UploadFile):
    require_access(db, actor, patient_id, WalletSection.PrescriptionImages, Action.add)
    data = read_upload(file)
    ext, content_type = validate_image(data)
    key = new_key(patient_id, ext)
    get_storage().put(key, data)
    record = WalletRecord(patient_id=patient_id, section=WalletSection.PrescriptionImages,
                          details={"content_type": content_type, "origin": "upload"}, file_key=key)
    db.add(record)
    db.commit()
    return {"record_id": record.record_id, "section": record.section}


def _record(db: Session, patient_id: UUID, record_id: UUID) -> WalletRecord:
    record = db.get(WalletRecord, record_id)
    if record is None or record.patient_id != patient_id or record.file_key is None:
        raise api_error(404, "not_found", "File not found.")
    return record


def _download(db: Session, actor: User, patient_id: UUID, record_id: UUID):
    require_access(db, actor, patient_id, WalletSection.PrescriptionImages, Action.view)
    record = _record(db, patient_id, record_id)
    return Response(content=get_storage().get(record.file_key), media_type=record.details["content_type"],
                    headers={"Cache-Control": "private, no-store"})


def _remove(db: Session, actor: User, patient_id: UUID, record_id: UUID):
    require_access(db, actor, patient_id, WalletSection.PrescriptionImages, Action.remove)
    record = _record(db, patient_id, record_id)
    get_storage().delete(record.file_key)
    db.delete(record)
    db.commit()
    return Response(status_code=204)


# ---- Routes for the signed-in user's own wallet. Fixed paths are declared BEFORE /{section}. ----
@router.put("/wallet/PrescriptionImages")
def upload_own(file: UploadFile = File(...), user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return _upload(db, user, user.account_id, file)


@router.get("/wallet/PrescriptionImages/{record_id}/file")
def download_own(record_id: UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return _download(db, user, user.account_id, record_id)


@router.delete("/wallet/PrescriptionImages/{record_id}", status_code=204)
def remove_own(record_id: UUID, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return _remove(db, user, user.account_id, record_id)


@router.get("/wallet/{section}")
def list_own(section: WalletSection, user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return _list(db, user, user.account_id, section)


@router.put("/wallet/{section}")
def put_own(section: WalletSection, body: WalletPutIn, user: User = Depends(get_current_user),
            db: Session = Depends(get_db)):
    return _put(db, user, user.account_id, section, body)


# ---- Same routes for a caregiver working on a patient's wallet (UC-12). ----
@router.put("/patients/{patient_id}/wallet/PrescriptionImages")
def upload_for(patient_id: UUID, file: UploadFile = File(...), user: User = Depends(get_current_user),
               db: Session = Depends(get_db)):
    return _upload(db, user, patient_id, file)


@router.get("/patients/{patient_id}/wallet/PrescriptionImages/{record_id}/file")
def download_for(patient_id: UUID, record_id: UUID, user: User = Depends(get_current_user),
                 db: Session = Depends(get_db)):
    return _download(db, user, patient_id, record_id)


@router.delete("/patients/{patient_id}/wallet/PrescriptionImages/{record_id}", status_code=204)
def remove_for(patient_id: UUID, record_id: UUID, user: User = Depends(get_current_user),
               db: Session = Depends(get_db)):
    return _remove(db, user, patient_id, record_id)


@router.get("/patients/{patient_id}/wallet/{section}")
def list_for(patient_id: UUID, section: WalletSection, user: User = Depends(get_current_user),
             db: Session = Depends(get_db)):
    return _list(db, user, patient_id, section)


@router.put("/patients/{patient_id}/wallet/{section}")
def put_for(patient_id: UUID, section: WalletSection, body: WalletPutIn, user: User = Depends(get_current_user),
            db: Session = Depends(get_db)):
    return _put(db, user, patient_id, section, body)

"""Component: Medicine OCR (IOcr, INT-06). UC-07 steps 1 to 3."""
import logging
import time
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, Response, UploadFile
from sqlalchemy.orm import Session

from app.core.database import get_db
from app.core.deps import get_current_user
from app.core.enums import Action, RecordStatus, Role, Source, WalletSection
from app.core.errors import api_error
from app.models import MedicineRecord, User, WalletRecord
from app.routers.wallet import medicine_out
from app.schemas import OcrOut
from app.services.ocr_engine import get_ocr_engine
from app.services.permission import check_access, require_access
from app.services.storage import get_storage, new_key, read_upload, validate_image

router = APIRouter(tags=["ocr"])
log = logging.getLogger("elderly.ocr")


@router.post("/ocr", response_model=OcrOut)
def read_prescription(response: Response, file: UploadFile = File(...), patient_id: UUID | None = Form(None),
                      actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    pid = patient_id or (actor.account_id if actor.role == Role.Patient else None)
    if pid is None:
        raise api_error(422, "patient_required", "Say which patient this prescription is for.")
    require_access(db, actor, pid, WalletSection.MyMedicines, Action.add)
    data = read_upload(file)
    ext, content_type = validate_image(data)

    key = new_key(pid, ext)
    get_storage().put(key, data)  # the image is stored privately (Figure 4.29)
    try:
        started = time.perf_counter()
        result = get_ocr_engine().extract(data)
        elapsed_ms = int((time.perf_counter() - started) * 1000)  # model time on the backend (VAR-04)
    except Exception:
        get_storage().delete(key)
        log.exception("OCR engine failed")
        raise api_error(503, "ocr_unavailable",
                        "Reading the prescription failed. Please enter the medicine manually.")
    log.info("ocr_ms=%d lines=%d", elapsed_ms, len(result.lines))
    response.headers["X-OCR-Time-Ms"] = str(elapsed_ms)

    if check_access(db, actor, pid, WalletSection.PrescriptionImages, Action.add):
        db.add(WalletRecord(patient_id=pid, section=WalletSection.PrescriptionImages,  # FIX-10 (D-24)
                            details={"content_type": content_type, "origin": "ocr"}, file_key=key))
    else:  # no permission to keep prescription images: the upload was only needed for reading it
        get_storage().delete(key)
    if not result.lines:  # no usable text: the app offers manual entry (UC-08)
        db.commit()
        return OcrOut(usable=False, message="No readable text was found. Please enter the medicine manually.",
                      lines=[], processing_ms=elapsed_ms)
    f = result.fields
    med = MedicineRecord(patient_id=pid, name=(f.get("name") or "")[:200], strength=f.get("strength"),
                         instructions=f.get("instructions"), source=Source.OCR,
                         status=RecordStatus.Unreviewed)  # NEVER Confirmed here (FR-23)
    db.add(med)
    db.commit()
    return OcrOut(usable=True, message="Please check and correct the details, then confirm.",
                  lines=result.lines, processing_ms=elapsed_ms, medicine=medicine_out(db, med))

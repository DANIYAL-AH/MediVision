"""Component: Wallet and Medicines (IWallet), part 2: medicines, reminders and doses.
UC-07 (confirm), UC-08, UC-09, UC-10."""
from datetime import timedelta
from uuid import UUID

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.deps import get_current_user
from app.core.enums import Action, DoseStatus, Feature, RecordStatus, Role, Source, WalletSection
from app.core.errors import access_denied, api_error
from app.core.types import utcnow
from app.models import MedicineRecord, ReminderSchedule, ScheduledDose, User
from app.routers.wallet import medicine_out
from app.schemas import DoseOut, DoseStatusIn, MedicineIn, MedicineOut, MedicineUpdateIn, ScheduleIn
from app.services import audit, doses, push
from app.services.notifications import notify_dose_update
from app.services.permission import can_view_medicine, patient_may_use_feature, require_access

router = APIRouter(tags=["medicines"])


def _medicine_for(db: Session, actor: User, medicine_id: UUID, action: Action) -> MedicineRecord:
    med = db.get(MedicineRecord, medicine_id)
    if med is None:
        raise access_denied()  # same answer as "no access": nothing leaks
    require_access(db, actor, med.patient_id, WalletSection.MyMedicines, action)
    return med


def _sync_patient_phone(db: Session, med: MedicineRecord) -> None:
    """FIX-05: silent push telling the patient's phone to fetch /doses and reschedule its local reminders."""
    push.send_data_to_accounts(db, [med.patient_id], {"type": "schedule_sync", "medicine_id": str(med.medicine_id)})


@router.post("/medicines", response_model=MedicineOut, status_code=201)
def add_medicine_manually(body: MedicineIn, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """UC-08: a manual entry is saved as Confirmed (DD-13) and audited (FR-42)."""
    patient_id = body.patient_id or (actor.account_id if actor.role == Role.Patient else None)
    if patient_id is None:
        raise api_error(422, "patient_required", "Say which patient this medicine is for.")
    require_access(db, actor, patient_id, WalletSection.MyMedicines, Action.add)
    if not body.name.strip():
        raise api_error(422, "name_required", "Enter the medicine name.")
    med = MedicineRecord(patient_id=patient_id, name=body.name.strip(), strength=body.strength,
                         instructions=body.instructions, source=Source.Manual, status=RecordStatus.Confirmed)
    db.add(med)
    db.flush()
    audit.record(db, actor.account_id, "medicine.confirm", f"medicine:{med.medicine_id}")
    db.commit()
    return medicine_out(db, med)


@router.get("/medicines/{medicine_id}", response_model=MedicineOut)
def get_medicine(medicine_id: UUID, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    med = db.get(MedicineRecord, medicine_id)
    if med is None or not can_view_medicine(db, actor, med.patient_id):  # FIX-03
        raise access_denied()
    return medicine_out(db, med)


@router.put("/medicines/{medicine_id}", response_model=MedicineOut)
def update_medicine(medicine_id: UUID, body: MedicineUpdateIn, actor: User = Depends(get_current_user),
                    db: Session = Depends(get_db)):
    """Correcting OCR text, or editing a medicine. PROPOSED route (D-21): the diagrams show 'correct(fields)'
    without a path. Editing a Confirmed record returns it to Unreviewed and pauses reminders (DD-14)."""
    med = _medicine_for(db, actor, medicine_id, Action.update)
    changes = body.model_dump(exclude_unset=True)
    if not changes:
        return medicine_out(db, med)
    for field, value in changes.items():
        setattr(med, field, value.strip() if isinstance(value, str) else value)
    paused_now = False
    if med.status == RecordStatus.Confirmed:
        med.status = RecordStatus.Unreviewed
        schedule = db.scalar(select(ReminderSchedule).where(ReminderSchedule.medicine_id == med.medicine_id))
        if schedule:
            schedule.paused = True
            doses.clear_future_doses(db, schedule.schedule_id)
            paused_now = True
    db.commit()
    if paused_now:  # FIX-05: the patient's phone must drop the paused reminders at once
        _sync_patient_phone(db, med)
    return medicine_out(db, med)


@router.put("/medicines/{medicine_id}/confirm", response_model=MedicineOut)
def confirm_medicine(medicine_id: UUID, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """FR-23: only an authorised person can confirm. Unclear (empty) text cannot be confirmed."""
    med = _medicine_for(db, actor, medicine_id, Action.update)
    if not med.name.strip():
        raise api_error(422, "name_required", "Enter the medicine name before confirming.")
    med.status = RecordStatus.Confirmed
    audit.record(db, actor.account_id, "medicine.confirm", f"medicine:{med.medicine_id}")
    schedule = db.scalar(select(ReminderSchedule).where(ReminderSchedule.medicine_id == med.medicine_id))
    resumed = False
    if schedule and schedule.paused:  # reminders resume once the record is confirmed again
        schedule.paused = False
        doses.generate_doses(db, schedule, db.get(User, med.patient_id))
        resumed = True
    db.commit()
    if resumed:  # FIX-05
        _sync_patient_phone(db, med)
    return medicine_out(db, med)


@router.post("/medicines/{medicine_id}/schedule", response_model=MedicineOut)
def set_schedule(medicine_id: UUID, body: ScheduleIn, actor: User = Depends(get_current_user),
                 db: Session = Depends(get_db)):
    """FR-24: reminder times and repeat, only for a Confirmed record (DD-04)."""
    med = _medicine_for(db, actor, medicine_id, Action.update)
    if med.status != RecordStatus.Confirmed:
        raise api_error(409, "not_confirmed", "Confirm this medicine before setting a reminder.")
    own_phone = actor.account_id == med.patient_id
    if own_phone and not patient_may_use_feature(db, med.patient_id, Feature.MedicineReminders):
        raise access_denied()
    schedule = db.scalar(select(ReminderSchedule).where(ReminderSchedule.medicine_id == med.medicine_id))
    if schedule is None:
        schedule = ReminderSchedule(medicine_id=med.medicine_id, times=body.times, repeat=body.repeat, paused=False)
        db.add(schedule)
        db.flush()
    else:
        schedule.times, schedule.repeat, schedule.paused = body.times, body.repeat, False
        doses.clear_future_doses(db, schedule.schedule_id)
    doses.generate_doses(db, schedule, db.get(User, med.patient_id))
    db.commit()
    _sync_patient_phone(db, med)  # FIX-05: a reminder set by a caregiver must reach the patient's phone now
    return medicine_out(db, med)


def _dose_out(dose: ScheduledDose, med: MedicineRecord) -> DoseOut:
    """FIX-03: the dose carries the medicine details, so a profile with only MedicineReminders can show them."""
    return DoseOut(dose_id=dose.dose_id, schedule_id=dose.schedule_id, medicine_id=med.medicine_id,
                   medicine_name=med.name, strength=med.strength, instructions=med.instructions,
                   scheduled_time=dose.scheduled_time, response=dose.response, late=dose.late)


def _query_doses(db: Session, patient_id: UUID, days: int) -> list[DoseOut]:
    now = utcnow()
    rows = db.execute(
        select(ScheduledDose, MedicineRecord)
        .join(ReminderSchedule, ReminderSchedule.schedule_id == ScheduledDose.schedule_id)
        .join(MedicineRecord, MedicineRecord.medicine_id == ReminderSchedule.medicine_id)
        .where(MedicineRecord.patient_id == patient_id,
               ScheduledDose.scheduled_time >= now - timedelta(days=1),
               ScheduledDose.scheduled_time <= now + timedelta(days=min(max(days, 1), 14)))
        .order_by(ScheduledDose.scheduled_time)).all()
    return [_dose_out(dose, med) for dose, med in rows]


@router.get("/doses", response_model=list[DoseOut])
def list_doses(days: int = 2, actor: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """PROPOSED (D-12): the phone needs dose ids to answer reminders and to sync offline answers."""
    if actor.role != Role.Patient:
        raise api_error(403, "patient_only", "Use /patients/{id}/doses for caregiver access.")
    if not patient_may_use_feature(db, actor.account_id, Feature.MedicineReminders):
        raise access_denied()
    return _query_doses(db, actor.account_id, days)


@router.get("/patients/{patient_id}/doses", response_model=list[DoseOut])
def list_patient_doses(patient_id: UUID, days: int = 2, actor: User = Depends(get_current_user),
                       db: Session = Depends(get_db)):
    """FIX-09 (D-21): a caregiver with View on My Medicines (or the creator) reads the scheduled doses (UC-12)."""
    require_access(db, actor, patient_id, WalletSection.MyMedicines, Action.view)
    return _query_doses(db, patient_id, days)


@router.post("/doses/{dose_id}/status", response_model=DoseOut)
def record_dose_status(dose_id: UUID, body: DoseStatusIn, actor: User = Depends(get_current_user),
                       db: Session = Depends(get_db)):
    """UC-10 / FR-26, FR-27, FR-31: the phone sends a response, live or when it syncs after being offline."""
    dose = db.get(ScheduledDose, dose_id)
    schedule = db.get(ReminderSchedule, dose.schedule_id) if dose else None
    med = db.get(MedicineRecord, schedule.medicine_id) if schedule else None
    if med is None or med.patient_id != actor.account_id or actor.role != Role.Patient:
        raise access_denied()  # only the patient records a response
    if not patient_may_use_feature(db, actor.account_id, Feature.MedicineReminders):
        raise access_denied()
    now = utcnow()
    if body.responded_at > now + timedelta(minutes=5):
        raise api_error(422, "future_time", "The response time is in the future.")
    window_end = doses.window_end(dose)
    changed = False

    if body.response in (DoseStatus.Taken, DoseStatus.Skipped):
        if dose.response in (DoseStatus.Taken, DoseStatus.Skipped):
            return _dose_out(dose, med)  # already answered: syncing twice does nothing
        earliest = dose.scheduled_time - timedelta(minutes=settings.early_dose_grace_minutes)
        if body.responded_at < earliest:  # FIX-07: tomorrow's dose cannot be marked Taken today
            raise api_error(409, "too_early", "This dose is not due yet.")
        nxt = doses.next_dose_time(db, dose)
        if nxt is not None and body.responded_at >= nxt:
            raise api_error(409, "too_late", "This dose can no longer be answered: the next dose is due.")
        dose.response = body.response
        dose.responded_at = body.responded_at
        dose.late = body.responded_at > window_end  # a real late answer keeps a late flag (DD-15)
        changed = True
    elif body.response == DoseStatus.NotConfirmed:
        if dose.response is not None:
            return _dose_out(dose, med)  # never overwrite a real answer
        if now < window_end:
            raise api_error(422, "window_open", "The 60-minute answer time has not ended yet.")
        dose.response = DoseStatus.NotConfirmed  # never stored as Taken (SEC-09)
        changed = True

    targets = notify_dose_update(db, dose) if changed else []
    db.commit()
    push.send_to_accounts(db, targets, "Elderly", "You have a new dose update.", {"type": "dose_update"})
    return _dose_out(dose, med)

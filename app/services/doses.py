"""Scheduled doses: creating them from a schedule, and the 60-minute Not Confirmed rule."""
import uuid
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.enums import DoseStatus
from app.core.types import utcnow
from app.models import MedicineRecord, ReminderSchedule, ScheduledDose, User
from app.services.notifications import notify_dose_update


def occurs_on(repeat: str, day: date) -> bool:
    if repeat == "daily":
        return True
    if repeat.startswith("days:"):
        return day.isoweekday() in {int(x) for x in repeat[5:].split(",")}
    return False


def generate_doses(db: Session, schedule: ReminderSchedule, patient: User, days: int | None = None) -> int:
    """Creates future doses for the next `days` days. Safe to run again: existing rows are kept."""
    if schedule.paused:
        return 0
    days = days or settings.dose_generation_days
    tz = ZoneInfo(patient.timezone)
    now = utcnow()
    first_day = now.astimezone(tz).date()
    existing = set(
        db.scalars(select(ScheduledDose.scheduled_time).where(ScheduledDose.schedule_id == schedule.schedule_id))
    )
    created = 0
    for offset in range(days):
        day = first_day + timedelta(days=offset)
        if not occurs_on(schedule.repeat, day):
            continue
        for hhmm in schedule.times:
            hour, minute = (int(x) for x in hhmm.split(":"))
            when = datetime(day.year, day.month, day.day, hour, minute, tzinfo=tz).astimezone(timezone.utc)
            if when <= now or when in existing:
                continue
            db.add(ScheduledDose(schedule_id=schedule.schedule_id, scheduled_time=when))
            created += 1
    return created


def clear_future_doses(db: Session, schedule_id: uuid.UUID) -> None:
    """Removes doses that have not happened yet and have no answer (used when a schedule changes or pauses)."""
    db.execute(
        delete(ScheduledDose).where(
            ScheduledDose.schedule_id == schedule_id,
            ScheduledDose.scheduled_time > utcnow(),
            ScheduledDose.response.is_(None),
        )
    )


def next_dose_time(db: Session, dose: ScheduledDose) -> datetime | None:
    return db.scalar(
        select(func.min(ScheduledDose.scheduled_time)).where(
            ScheduledDose.schedule_id == dose.schedule_id, ScheduledDose.scheduled_time > dose.scheduled_time
        )
    )


def window_end(dose: ScheduledDose) -> datetime:
    return dose.scheduled_time + timedelta(minutes=settings.dose_response_minutes)


def mark_not_confirmed(db: Session) -> list[uuid.UUID]:
    """FR-27 / SEC-09: a dose with no answer after 60 minutes becomes Not Confirmed. NEVER Taken.
    Returns caregiver ids to push to after the caller commits."""
    cutoff = utcnow() - timedelta(minutes=settings.dose_response_minutes)
    doses = db.scalars(
        select(ScheduledDose)
        .where(ScheduledDose.response.is_(None), ScheduledDose.scheduled_time <= cutoff)
        .limit(500)
    ).all()
    targets: list[uuid.UUID] = []
    for dose in doses:
        dose.response = DoseStatus.NotConfirmed
        targets += notify_dose_update(db, dose)
    return targets


def extend_dose_windows(db: Session) -> int:
    """Daily job: keeps every active schedule filled for the next few days (D-12)."""
    total = 0
    for schedule in db.scalars(select(ReminderSchedule).where(ReminderSchedule.paused.is_(False))):
        medicine = db.get(MedicineRecord, schedule.medicine_id)
        patient = db.get(User, medicine.patient_id)
        total += generate_doses(db, schedule, patient)
    return total

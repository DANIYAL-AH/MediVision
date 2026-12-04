"""Dose-status notifications for caregivers (UC-11, FR-28, FR-29)."""
import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.enums import Action, LinkStatus, WalletSection
from app.models import (
    CaregiverLink,
    CaregiverNotification,
    MedicineRecord,
    NotificationSetting,
    ReminderSchedule,
    ScheduledDose,
    User,
)
from app.services.permission import check_access


def notify_dose_update(db: Session, dose: ScheduledDose) -> list[uuid.UUID]:
    """Adds in-app notifications for every caregiver who is allowed to get this update.
    Returns the caregiver ids to push to AFTER the caller commits."""
    schedule = db.get(ReminderSchedule, dose.schedule_id)
    medicine = db.get(MedicineRecord, schedule.medicine_id)
    patient = db.get(User, medicine.patient_id)
    links = db.scalars(
        select(CaregiverLink).where(
            CaregiverLink.patient_id == patient.account_id, CaregiverLink.status == LinkStatus.Active
        )
    ).all()
    targets: list[uuid.UUID] = []
    for link in links:
        setting = db.get(NotificationSetting, link.link_id)
        if setting is None or not setting.enabled:  # caregiver's own notification settings
            continue
        caregiver = db.get(User, link.caregiver_id)
        # View permission for My Medicines (or being the creator of the profile) is required
        if not check_access(db, caregiver, patient.account_id, WalletSection.MyMedicines, Action.view):
            continue
        db.add(
            CaregiverNotification(
                caregiver_id=caregiver.account_id,
                dose_id=dose.dose_id,
                text=f"New dose update for {patient.name}",  # general text only
            )
        )
        targets.append(caregiver.account_id)
    return targets

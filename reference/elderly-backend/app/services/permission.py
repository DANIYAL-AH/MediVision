"""Permission Control (component IPermission). The ONLY place that decides who may see what.

Rules come from Table 4.19 and SEC-01/SEC-02:
  1. A patient with their own account is always authorised for their own data.
  2. A patient on a caregiver-created profile can use only the features the caregiver selected.
  3. A caregiver is authorised for a patient-managed account only through an Active link plus the
     View / Edit permission for that Wallet section.
  4. A caregiver is authorised for a profile they created (Active link, arrangement CaregiverCreated).
  5. Everything else is denied.
"""
import uuid

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.enums import (
    SECTION_ACTIONS,
    Action,
    Arrangement,
    Feature,
    LinkStatus,
    Role,
    WalletSection,
)
from app.core.errors import access_denied
from app.models import CaregiverLink, FeatureSetting, SectionPermission, User


def created_link_for_patient(db: Session, patient_id: uuid.UUID) -> CaregiverLink | None:
    """The Active caregiver-created link of this patient profile, if the profile is caregiver-created."""
    return db.scalar(
        select(CaregiverLink).where(
            CaregiverLink.patient_id == patient_id,
            CaregiverLink.arrangement == Arrangement.CaregiverCreated,
            CaregiverLink.status == LinkStatus.Active,
        )
    )


def active_link(db: Session, caregiver_id: uuid.UUID, patient_id: uuid.UUID) -> CaregiverLink | None:
    return db.scalar(
        select(CaregiverLink).where(
            CaregiverLink.patient_id == patient_id,
            CaregiverLink.caregiver_id == caregiver_id,
            CaregiverLink.status == LinkStatus.Active,
        )
    )


def feature_enabled(db: Session, link_id: uuid.UUID, feature: Feature) -> bool:
    row = db.scalar(
        select(FeatureSetting).where(FeatureSetting.link_id == link_id, FeatureSetting.feature == feature)
    )
    return bool(row and row.enabled)


def patient_may_use_feature(db: Session, patient_id: uuid.UUID, feature: Feature) -> bool:
    """For a patient's own phone. Caregiver-created profiles are limited to the selected features."""
    created = created_link_for_patient(db, patient_id)
    if created is None:
        return True
    return feature_enabled(db, created.link_id, feature)


def check_access(
    db: Session, actor: User, patient_id: uuid.UUID, section: WalletSection, action: Action
) -> bool:
    if action not in SECTION_ACTIONS[section]:
        return False  # this section does not offer that action (e.g. deleting an allergy)
    needs_edit = action != Action.view

    if actor.account_id == patient_id:  # rule 1 and 2
        if actor.role != Role.Patient:
            return False
        return patient_may_use_feature(db, patient_id, Feature.PersonalHealthWallet)

    if actor.role != Role.Caregiver:
        return False
    link = active_link(db, actor.account_id, patient_id)
    if link is None:  # Pending, Declined, Cancelled, Expired, Revoked or Removed gives no access
        return False
    if link.arrangement == Arrangement.CaregiverCreated:  # rule 4
        return True
    perm = db.scalar(  # rule 3
        select(SectionPermission).where(
            SectionPermission.link_id == link.link_id, SectionPermission.section == section
        )
    )
    if perm is None:
        return False
    return perm.can_edit if needs_edit else perm.can_view


def require_access(
    db: Session, actor: User, patient_id: uuid.UUID, section: WalletSection, action: Action
) -> None:
    if not check_access(db, actor, patient_id, section, action):
        raise access_denied()  # same answer whether the patient exists or not: no information leaks


def can_manage_patient(db: Session, actor: User, patient_id: uuid.UUID) -> bool:
    """Creator of a caregiver-created profile (FR-30)."""
    link = active_link(db, actor.account_id, patient_id) if actor.role == Role.Caregiver else None
    return bool(link and link.arrangement == Arrangement.CaregiverCreated)


def can_manage_faces(db: Session, actor: User, patient_id: uuid.UUID) -> bool:
    """FR-32: the patient enrols in a patient-managed account; the managing caregiver enrols in a
    caregiver-created profile. Linked caregivers of patient-managed accounts have no face
    permission in the Design Document, so they are denied (decision D-17)."""
    if actor.account_id == patient_id:
        return actor.role == Role.Patient and created_link_for_patient(db, patient_id) is None
    return can_manage_patient(db, actor, patient_id)


def can_read_faces(db: Session, actor: User, patient_id: uuid.UUID) -> bool:
    """FIX-01: a paired patient phone may DOWNLOAD the enrolled signatures for offline recognition (UC-14)
    when FaceRecognition is enabled. Enrolling and removing stay with can_manage_faces (FR-32)."""
    if can_manage_faces(db, actor, patient_id):
        return True
    if actor.account_id == patient_id and actor.role == Role.Patient:
        return patient_may_use_feature(db, patient_id, Feature.FaceRecognition)
    return False


def can_view_medicine(db: Session, actor: User, patient_id: uuid.UUID) -> bool:
    """FIX-03: a patient with MedicineReminders enabled can read their own medicine details for the
    reminder screen, even when PersonalHealthWallet is switched off."""
    if check_access(db, actor, patient_id, WalletSection.MyMedicines, Action.view):
        return True
    if actor.account_id == patient_id and actor.role == Role.Patient:
        return patient_may_use_feature(db, patient_id, Feature.MedicineReminders)
    return False

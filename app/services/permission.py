from datetime import datetime, timezone
from uuid import UUID

from fastapi import HTTPException, status
from sqlalchemy.orm import Session

from app.models import CaregiverLink, SectionPermission, User

VALID_SECTIONS = {
    "medicines",
    "allergies",
    "appointments",
    "health_history",
    "emergency_profile",
}


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _is_expired(dt_value: datetime | None) -> bool:
    if dt_value is None:
        return False
    if dt_value.tzinfo is None:
        dt_value = dt_value.replace(tzinfo=timezone.utc)
    return dt_value <= _utc_now()


def _normalize_id(value) -> str | None:
    if value is None:
        return None
    try:
        return str(UUID(str(value)))
    except (ValueError, TypeError):
        return str(value)


def get_active_caregiver_link(db: Session, patient_id, caregiver_id) -> CaregiverLink | None:
    link = (
        db.query(CaregiverLink)
        .filter(
            CaregiverLink.patient_id == patient_id,
            CaregiverLink.caregiver_id == caregiver_id,
            CaregiverLink.status == "active",
        )
        .order_by(CaregiverLink.created_at.desc())
        .first()
    )
    if link is None or _is_expired(link.expires_at):
        return None

    return link


def ensure_section_access(
    db: Session,
    actor_user: User,
    patient_id,
    section: str,
    need_edit: bool = False,
) -> bool:
    if section not in VALID_SECTIONS:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Unknown section: {section}",
        )

    if _normalize_id(actor_user.id) == _normalize_id(patient_id):
        return True

    if actor_user.role != "caregiver":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Not authorized to access this patient's records",
        )

    link = get_active_caregiver_link(db, patient_id=patient_id, caregiver_id=actor_user.id)
    if link is None:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="No active caregiver link found for this patient",
        )

    perm = (
        db.query(SectionPermission)
        .filter(
            SectionPermission.link_id == link.id,
            SectionPermission.section == section,
        )
        .first()
    )

    if perm is None or not perm.can_view:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"View permission denied for section '{section}'",
        )

    if need_edit and not perm.can_edit:
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail=f"Edit permission denied for section '{section}'",
        )

    return True
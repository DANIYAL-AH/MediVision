from datetime import datetime, timezone
from uuid import UUID

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.security import TokenDecodeError, decode_access_token
from app.database import get_db
from app.models import CaregiverLink, SectionPermission, User, UserSession

bearer_scheme = HTTPBearer(auto_error=False)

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


def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Depends(bearer_scheme),
    db: Session = Depends(get_db),
) -> User:
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing or invalid authentication credentials",
        )

    try:
        account_id, session_id = decode_access_token(credentials.credentials)
    except TokenDecodeError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired token",
        )

    session = (
        db.query(UserSession)
        .filter(
            UserSession.id == session_id,
            UserSession.user_id == account_id,
            UserSession.revoked.is_(False),
        )
        .first()
    )
    if session is None or _is_expired(session.expires_at):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session has been revoked or expired",
        )

    user = db.query(User).filter(User.id == account_id).first()
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Account not found",
        )

    return user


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


def require_section_permission(section: str, need_edit: bool = False):
    def _dependency(
        patient_id: str,
        current_user: User = Depends(get_current_user),
        db: Session = Depends(get_db),
    ) -> User:
        ensure_section_access(
            db=db,
            actor_user=current_user,
            patient_id=patient_id,
            section=section,
            need_edit=need_edit,
        )
        return current_user

    return _dependency
"""Audit entries (FR-42, DIR-07). They store ids and action names only: no health details (PR-02)."""
import uuid

from sqlalchemy.orm import Session

from app.models import AuditEntry


def record(db: Session, acting_user_id: uuid.UUID, action: str, affected_item: str) -> None:
    """Adds an entry to the CURRENT transaction; the caller commits, so the change and its
    audit entry are saved together or not at all."""
    db.add(AuditEntry(acting_user_id=acting_user_id, action=action, affected_item=affected_item))

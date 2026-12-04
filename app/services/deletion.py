"""Account and data deletion (UC-15, FR-43, PR-04). Audit entries are kept for 1 year."""
import logging
from datetime import timedelta

from sqlalchemy import delete, select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.enums import Arrangement, DeletionStatus, LinkStatus
from app.core.types import utcnow
from app.models import AuditEntry, CaregiverLink, DeletionRequest, User, WalletRecord
from app.services.storage import get_storage

log = logging.getLogger("elderly.deletion")


def execute_deletion(db: Session, account_id) -> None:
    """Deletes the account, every profile the caregiver created, their files and face signature backups.
    Foreign keys use ON DELETE CASCADE, so deleting the user rows removes the dependent rows."""
    user = db.get(User, account_id)
    ids = [account_id]
    if user is not None:
        created = db.scalars(
            select(CaregiverLink.patient_id).where(
                CaregiverLink.caregiver_id == account_id,
                CaregiverLink.arrangement == Arrangement.CaregiverCreated,
                CaregiverLink.status == LinkStatus.Active,
            )
        ).all()
        ids += list(created)
    storage = get_storage()
    for key in db.scalars(
        select(WalletRecord.file_key).where(WalletRecord.patient_id.in_(ids), WalletRecord.file_key.is_not(None))
    ):
        storage.delete(key)
    db.execute(delete(User).where(User.account_id.in_(ids)))


def process_due_deletions(db: Session) -> int:
    now = utcnow()
    due = db.scalars(
        select(DeletionRequest).where(
            DeletionRequest.status == DeletionStatus.Scheduled, DeletionRequest.scheduled_for <= now
        )
    ).all()
    for req in due:
        execute_deletion(db, req.account_id)
        req.status = DeletionStatus.Completed
        db.commit()
        log.info("Deletion request %s completed", req.request_id)
    return len(due)


def purge_old_audit_entries(db: Session) -> int:
    cutoff = utcnow() - timedelta(days=settings.audit_retention_days)
    result = db.execute(delete(AuditEntry).where(AuditEntry.time < cutoff))
    db.commit()
    return result.rowcount or 0

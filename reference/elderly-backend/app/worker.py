"""Background jobs. Run as a SEPARATE process: python -m app.worker
(One worker process only, so jobs never run twice.)"""
import logging

from apscheduler.schedulers.blocking import BlockingScheduler
from sqlalchemy import update
from sqlalchemy.orm import Session

from app.core.database import SessionLocal
from app.core.enums import LinkStatus
from app.core.types import utcnow
from app.models import CaregiverLink, FaceEnrolment, PairingCode, PasswordResetCode
from app.services import deletion, doses, push

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
log = logging.getLogger("elderly.worker")


def _run(job):
    def wrapper():
        with SessionLocal() as db:
            try:
                job(db)
            except Exception:
                db.rollback()
                log.exception("Job %s failed", job.__name__)
    wrapper.__name__ = job.__name__
    return wrapper


def not_confirmed_job(db: Session):  # every minute: FR-27
    targets = doses.mark_not_confirmed(db)
    db.commit()
    push.send_to_accounts(db, targets, "Elderly", "You have a new dose update.", {"type": "dose_update"})


def extend_doses_job(db: Session):  # daily
    doses.extend_dose_windows(db)
    db.commit()


def expire_links_job(db: Session):  # hourly: invitations expire after 7 days (UC-04)
    db.execute(update(CaregiverLink).where(
        CaregiverLink.status == LinkStatus.Pending, CaregiverLink.expires_at <= utcnow()
    ).values(status=LinkStatus.Expired))
    db.commit()


def deletions_job(db: Session):  # every 15 minutes: UC-15
    deletion.process_due_deletions(db)


def audit_purge_job(db: Session):  # daily: audit entries older than 1 year (PR-04)
    deletion.purge_old_audit_entries(db)


def housekeeping_job(db: Session):  # daily: expired one-time codes, enrolments that never got a face (PR-03)
    now = utcnow()
    from sqlalchemy import delete
    from datetime import timedelta
    db.execute(delete(PasswordResetCode).where(PasswordResetCode.expires_at < now))
    db.execute(delete(PairingCode).where(PairingCode.expires_at < now))
    db.execute(delete(FaceEnrolment).where(
        FaceEnrolment.signature_backup.is_(None), FaceEnrolment.consent_time < now - timedelta(hours=1)))
    db.commit()


if __name__ == "__main__":
    scheduler = BlockingScheduler(timezone="UTC")
    scheduler.add_job(_run(not_confirmed_job), "interval", minutes=1)
    scheduler.add_job(_run(expire_links_job), "interval", hours=1)
    scheduler.add_job(_run(deletions_job), "interval", minutes=15)
    scheduler.add_job(_run(extend_doses_job), "cron", hour=0, minute=30)
    scheduler.add_job(_run(audit_purge_job), "cron", hour=1, minute=0)
    scheduler.add_job(_run(housekeeping_job), "cron", hour=1, minute=30)
    log.info("Worker started")
    scheduler.start()

"""Caregiver push notifications through Firebase Cloud Messaging (INT-05, EIR-05).
Texts are general on purpose: no medicine names or dose details (PR-02, SEC-11)."""
import logging
import uuid
from collections.abc import Iterable

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.models import DeviceToken

log = logging.getLogger("elderly.push")
_app = None


def _firebase_app():
    global _app
    if _app is None and settings.fcm_credentials_path:
        try:
            import firebase_admin
            from firebase_admin import credentials

            app = firebase_admin.initialize_app(credentials.Certificate(settings.fcm_credentials_path))
        except Exception:
            _app = None
            log.exception("FCM initialization failed")
            return None
        _app = app
    return _app


def send_to_accounts(
    db: Session, account_ids: Iterable[uuid.UUID], title: str, body: str, data: dict[str, str]
) -> None:
    """Call this AFTER db.commit(), so a push is never sent for data that failed to save."""
    ids = list(account_ids)
    if not ids:
        return
    tokens = db.scalars(select(DeviceToken).where(DeviceToken.account_id.in_(ids))).all()
    app = _firebase_app()
    if app is None:
        log.info("FCM is not configured; skipped %d push message(s)", len(tokens))
        return
    from firebase_admin import messaging

    for t in tokens:
        try:
            messaging.send(
                messaging.Message(
                    token=t.token,
                    notification=messaging.Notification(title=title, body=body),
                    data=data,
                ),
                app=app,
            )
        except messaging.UnregisteredError:
            db.delete(t)  # the phone no longer uses this token
        except Exception:  # FCM problems must never break a request
            log.exception("FCM send failed")
    db.commit()


def send_data_to_accounts(db: Session, account_ids: Iterable[uuid.UUID], data: dict[str, str]) -> None:
    """FIX-05: a silent, data-only message. It shows nothing to the user; it tells the phone to refresh
    its doses and reschedule its local reminders at once. Call it AFTER db.commit()."""
    ids = list(account_ids)
    if not ids:
        return
    tokens = db.scalars(select(DeviceToken).where(DeviceToken.account_id.in_(ids))).all()
    app = _firebase_app()
    if app is None:
        log.info("FCM is not configured; skipped %d silent sync message(s)", len(tokens))
        return
    from firebase_admin import messaging

    for t in tokens:
        try:
            messaging.send(messaging.Message(token=t.token, data=data), app=app)
        except messaging.UnregisteredError:
            db.delete(t)
        except Exception:
            log.exception("FCM silent sync send failed")
    db.commit()

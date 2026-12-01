"""FastAPI dependencies: current user, role checks and a simple rate limiter."""
import time
from collections import defaultdict, deque

import jwt
from fastapi import Depends, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.enums import Role
from app.core.errors import api_error
from app.core.security import decode_access_token
from app.core.types import utcnow
from app.models import User, UserSession

_bearer = HTTPBearer(auto_error=False)


def get_current_session(
    creds: HTTPAuthorizationCredentials | None = Depends(_bearer),
    db: Session = Depends(get_db),
) -> tuple[User, UserSession]:
    """Every protected route depends on this: no valid token, or a revoked or expired session, means 401 (NFR-06)."""
    if creds is None:
        raise api_error(401, "not_authenticated", "Please sign in.")
    ended = api_error(401, "invalid_token", "Your session has ended. Please sign in again.")
    try:
        account_id, session_id = decode_access_token(creds.credentials)
    except (jwt.PyJWTError, ValueError, KeyError):
        raise ended
    session = db.get(UserSession, session_id)
    if session is None or session.account_id != account_id or session.revoked or session.expires_at <= utcnow():
        raise ended
    user = db.get(User, account_id)
    if user is None:
        raise ended
    return user, session


def get_current_user(pair: tuple[User, UserSession] = Depends(get_current_session)) -> User:
    return pair[0]


def require_caregiver(user: User = Depends(get_current_user)) -> User:
    if user.role != Role.Caregiver:
        raise api_error(403, "caregiver_only", "Only caregiver accounts can do this.")
    return user


def require_own_patient_account(user: User = Depends(get_current_user)) -> User:
    """A patient who manages their own account (not a caregiver-created profile)."""
    if user.role != Role.Patient or user.password_hash is None:
        raise api_error(403, "patient_account_only", "Only a patient who manages their own account can do this.")
    return user


_hits: dict[str, deque] = defaultdict(deque)


def rate_limit(name: str, max_calls: int, per_seconds: int):
    """In-memory limiter per client IP. Fine for one server process (see Part 14 for scaling)."""

    def dependency(request: Request) -> None:
        if not settings.rate_limit_enabled:
            return
        client = request.client.host if request.client else "unknown"
        key = f"{name}:{client}"
        now = time.monotonic()
        window = _hits[key]
        while window and now - window[0] > per_seconds:
            window.popleft()
        if len(window) >= max_calls:
            raise api_error(429, "too_many_requests", "Too many attempts. Please wait a little and try again.")
        window.append(now)

    return dependency

"""Password hashing (Argon2id), tokens, one-time codes and encryption helpers."""
import hashlib
import hmac
import secrets
from datetime import timedelta
from uuid import UUID

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from cryptography.fernet import Fernet

from app.core.config import settings
from app.core.types import utcnow

# argon2-cffi's PasswordHasher uses Argon2id by default (NFR-05, SEC-04).
_ph = PasswordHasher()
DUMMY_HASH = _ph.hash("not-a-real-password")  # used to keep sign-in timing similar for unknown emails


def hash_password(password: str) -> str:
    return _ph.hash(password)


def verify_password(stored_hash: str, password: str) -> bool:
    try:
        return _ph.verify(stored_hash, password)
    except (VerificationError, InvalidHashError):
        return False


def create_access_token(account_id: UUID, session_id: UUID) -> tuple[str, int]:
    """The token carries the session id (sid), which is checked against user_sessions on every request."""
    now = utcnow()
    exp = now + timedelta(minutes=settings.access_token_minutes)
    payload = {"sub": str(account_id), "sid": str(session_id), "iat": now, "exp": exp}
    token = jwt.encode(payload, settings.secret_key, algorithm="HS256")
    return token, settings.access_token_minutes * 60


def decode_access_token(token: str) -> tuple[UUID, UUID]:
    payload = jwt.decode(token, settings.secret_key, algorithms=["HS256"])
    return UUID(payload["sub"]), UUID(payload["sid"])


def new_refresh_token() -> str:
    return secrets.token_urlsafe(48)  # stored only as a keyed hash, like the other codes


def hash_code(code: str) -> str:
    """One-time codes are stored only as keyed hashes, never in plain text."""
    return hmac.new(settings.secret_key.encode(), code.encode(), hashlib.sha256).hexdigest()


def codes_equal(a: str, b: str) -> bool:
    return hmac.compare_digest(a, b)


def new_reset_code() -> str:
    return f"{secrets.randbelow(10**6):06d}"  # 6 digits (D-05: length is PROPOSED)


_PAIRING_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"  # no 0/O/1/I/L: easy to type


def new_pairing_code() -> str:
    return "".join(secrets.choice(_PAIRING_ALPHABET) for _ in range(8))  # D-05


def fernet_for(key: str) -> Fernet | None:
    return Fernet(key.encode()) if key else None

from datetime import timedelta
import hashlib
import hmac
import secrets
from uuid import UUID
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError
from cryptography.fernet import Fernet
import jwt
from app.core.config import settings
from app.core.types import utcnow

_ph = PasswordHasher()
DUMMY_HASH = _ph.hash("not-a-real-password")
_PAIRING_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"


class TokenDecodeError(Exception):
    """Raised when an access token is invalid, expired, or malformed."""


def hash_password(password: str) -> str:
    return _ph.hash(password)


def verify_password(stored_hash: str | None, password: str) -> bool:
    if not stored_hash:
        return False
    try:
        return _ph.verify(stored_hash, password)
    except (VerificationError, InvalidHashError):
        return False


def verify_dummy_password(password: str) -> None:
    try:
        _ph.verify(DUMMY_HASH, password)
    except (VerificationError, InvalidHashError):
        pass


def create_access_token(account_id: UUID, session_id: UUID) -> tuple[str, int]:
    now = utcnow()
    exp = now + timedelta(minutes=settings.access_token_minutes)
    payload = {
        "sub": str(account_id),
        "sid": str(session_id),
        "iat": now,
        "exp": exp,
    }
    token = jwt.encode(payload, settings.secret_key, algorithm="HS256")
    return token, settings.access_token_minutes * 60


def decode_access_token(token: str) -> tuple[UUID, UUID]:
    try:
        payload = jwt.decode(token, settings.secret_key, algorithms=["HS256"])
        sub = payload.get("sub")
        sid = payload.get("sid")
        if not sub or not sid:
            raise TokenDecodeError("Token missing subject or session")
        return UUID(str(sub)), UUID(str(sid))
    except (jwt.PyJWTError, ValueError, TypeError) as exc:
        raise TokenDecodeError("Invalid or expired access token") from exc


def new_refresh_token() -> str:
    return secrets.token_urlsafe(48)


def hash_code(code: str, *, normalize_upper: bool = False) -> str:
    cleaned = code.strip()
    if normalize_upper:
        cleaned = cleaned.upper()
    return hmac.new(settings.secret_key.encode("utf-8"), cleaned.encode("utf-8"), hashlib.sha256).hexdigest()


def codes_equal(a: str, b: str) -> bool:
    return hmac.compare_digest(a, b)


def new_reset_code() -> str:
    return f"{secrets.randbelow(10**6):06d}"


def new_pairing_code() -> str:
    return "".join(secrets.choice(_PAIRING_ALPHABET) for _ in range(8))


def fernet_for(key: str | None) -> Fernet | None:
    if not key:
        return None
    try:
        return Fernet(key.encode("utf-8"))
    except ValueError as exc:
        raise ValueError("Invalid Fernet encryption key") from exc
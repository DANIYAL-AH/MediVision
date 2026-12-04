"""Component: Accounts and Auth (IAuth). UC-01, UC-03, UC-15."""
from datetime import timedelta
from uuid import UUID

from fastapi import APIRouter, Depends, Response
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.deps import get_current_session, get_current_user, rate_limit, require_own_patient_account
from app.core.enums import DeletionStatus
from app.core.errors import api_error
from app.core.security import (
    DUMMY_HASH,
    codes_equal,
    create_access_token,
    hash_code,
    hash_password,
    new_refresh_token,
    new_reset_code,
    verify_password,
)
from app.core.types import utcnow
from app.models import DeletionRequest, DeviceToken, FeatureSetting, PasswordResetCode, User, UserSession
from app.schemas import (
    DeletionOut,
    DeletionUpdateIn,
    DeviceTokenIn,
    DisplaySettingsIn,
    LoginIn,
    ProfileIn,
    RefreshIn,
    RegisterIn,
    ResetConfirmIn,
    ResetRequestIn,
    TokenOut,
    UserOut,
)
from app.core.enums import Feature
from app.services.mailer import send_reset_code
from app.services.permission import created_link_for_patient

router = APIRouter(tags=["accounts"])
_reset_failures: dict[UUID, int] = {}  # wrong-code counter (per server process)


@router.post("/accounts", response_model=UserOut, status_code=201,
             dependencies=[Depends(rate_limit("register", 20, 3600))])
def register(body: RegisterIn, db: Session = Depends(get_db)):
    """FR-01, FR-02: the role (Patient or Caregiver) is chosen at registration."""
    email = body.email.lower()
    if db.scalar(select(User.account_id).where(User.email == email)):
        raise api_error(409, "email_taken", "An account with this email already exists.")
    user = User(name=body.name.strip(), email=email, password_hash=hash_password(body.password), role=body.role)
    db.add(user)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        raise api_error(409, "email_taken", "An account with this email already exists.")
    return user


def user_out(db: Session, user: User) -> UserOut:
    """FIX-04: for a caregiver-created profile the answer includes the live feature settings, so the
    patient's home screen can refresh when the caregiver changes them (FR-07, FR-40)."""
    out = UserOut.model_validate(user)
    created = created_link_for_patient(db, user.account_id)
    if created is not None:
        rows = {r.feature: r.enabled for r in db.scalars(
            select(FeatureSetting).where(FeatureSetting.link_id == created.link_id))}
        out.features = {f.value: rows.get(f.value, False) for f in Feature}
    return out


def validate_timezone(name: str) -> None:
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
    try:
        ZoneInfo(name)
    except (ZoneInfoNotFoundError, ValueError):
        raise api_error(422, "invalid_timezone", "This time zone is not known.")


def issue_session(db: Session, user: User, *, is_paired: bool = False) -> TokenOut:
    """FIX-02: creates a revocable session. A paired phone (no password) gets a long sliding refresh window."""
    raw_refresh = new_refresh_token()
    days = settings.paired_refresh_token_days if is_paired else settings.refresh_token_days
    session = UserSession(account_id=user.account_id, refresh_token_hash=hash_code(raw_refresh),
                          is_paired_device=is_paired, expires_at=utcnow() + timedelta(days=days))
    db.add(session)
    db.commit()
    access, ttl = create_access_token(user.account_id, session.session_id)
    return TokenOut(access_token=access, refresh_token=raw_refresh, expires_in=ttl, user=user_out(db, user))


@router.post("/sessions", response_model=TokenOut, dependencies=[Depends(rate_limit("login", 10, 60))])
def sign_in(body: LoginIn, db: Session = Depends(get_db)):
    user = db.scalar(select(User).where(User.email == body.email.lower()))
    stored = user.password_hash if user else None
    ok = verify_password(stored or DUMMY_HASH, body.password)  # always hash-check: similar timing
    if not (user and stored and ok):
        raise api_error(401, "invalid_credentials", "The email or password is not correct.")
    return issue_session(db, user, is_paired=False)


@router.post("/sessions/refresh", response_model=TokenOut, dependencies=[Depends(rate_limit("refresh", 30, 60))])
def refresh_session(body: RefreshIn, db: Session = Depends(get_db)):
    """FIX-02: swaps a refresh token for a new access token AND a new refresh token (the old one stops working)."""
    session = db.scalar(select(UserSession).where(
        UserSession.refresh_token_hash == hash_code(body.refresh_token),
        UserSession.revoked.is_(False), UserSession.expires_at > utcnow()))
    user = db.get(User, session.account_id) if session else None
    if session is None or user is None:
        raise api_error(401, "invalid_token", "Your session has ended. Please sign in again.")
    raw_refresh = new_refresh_token()
    session.refresh_token_hash = hash_code(raw_refresh)
    if session.is_paired_device:  # sliding window: a phone in daily use never has to be paired again
        session.expires_at = utcnow() + timedelta(days=settings.paired_refresh_token_days)
    db.commit()
    access, ttl = create_access_token(user.account_id, session.session_id)
    return TokenOut(access_token=access, refresh_token=raw_refresh, expires_in=ttl, user=user_out(db, user))


@router.delete("/sessions", status_code=204)
def sign_out(pair: tuple[User, UserSession] = Depends(get_current_session), db: Session = Depends(get_db)):
    """FIX-02: the session ends immediately; its access and refresh tokens stop working."""
    pair[1].revoked = True
    db.commit()
    return Response(status_code=204)


@router.post("/password-resets", status_code=202, dependencies=[Depends(rate_limit("reset-request", 5, 3600))])
def request_reset(body: ResetRequestIn, db: Session = Depends(get_db)):
    user = db.scalar(select(User).where(User.email == body.email.lower()))
    if user and user.password_hash:
        db.execute(update(PasswordResetCode).where(
            PasswordResetCode.account_id == user.account_id, PasswordResetCode.used.is_(False)).values(used=True))
        code = new_reset_code()
        db.add(PasswordResetCode(
            account_id=user.account_id, code=hash_code(code), used=False,
            expires_at=utcnow() + timedelta(minutes=settings.reset_code_minutes)))
        db.commit()
        _reset_failures.pop(user.account_id, None)
        send_reset_code(user.email, code)
    # Same answer whether or not the email exists, so nobody can probe which emails are registered.
    return {"message": "If this email is registered, a code has been sent."}


@router.put("/password-resets", dependencies=[Depends(rate_limit("reset-confirm", 10, 3600))])
def confirm_reset(body: ResetConfirmIn, db: Session = Depends(get_db)):
    bad = api_error(400, "invalid_code", "The code is wrong or has expired.")
    user = db.scalar(select(User).where(User.email == body.email.lower()))
    if user is None:
        raise bad
    row = db.scalar(select(PasswordResetCode).where(
        PasswordResetCode.account_id == user.account_id, PasswordResetCode.used.is_(False),
        PasswordResetCode.expires_at > utcnow()).order_by(PasswordResetCode.expires_at.desc()))
    if row is None:
        raise bad
    if not codes_equal(row.code, hash_code(body.code)):
        _reset_failures[user.account_id] = _reset_failures.get(user.account_id, 0) + 1
        if _reset_failures[user.account_id] >= 5:  # too many guesses: burn the code
            row.used = True
            db.commit()
            _reset_failures.pop(user.account_id, None)
        raise bad
    row.used = True  # one use only
    user.password_hash = hash_password(body.new_password)
    db.commit()
    _reset_failures.pop(user.account_id, None)
    return {"message": "Your password has been changed."}


@router.get("/profile", response_model=UserOut)
def get_profile(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return user_out(db, user)  # includes the live features of a caregiver-created profile (FIX-04)


@router.put("/profile", response_model=UserOut)
def update_profile(body: ProfileIn, user: User = Depends(require_own_patient_account),
                   db: Session = Depends(get_db)):
    """FR-05: a patient updates their own profile."""
    if body.name is not None:
        user.name = body.name.strip()
    if body.date_of_birth is not None:
        user.date_of_birth = body.date_of_birth
    if body.timezone is not None:
        validate_timezone(body.timezone)
        user.timezone = body.timezone
    db.commit()
    return user


@router.put("/display-settings", response_model=UserOut)
def set_display_settings(body: DisplaySettingsIn, user: User = Depends(get_current_user),
                         db: Session = Depends(get_db)):
    """FR-38, FR-39: a copy is stored so the settings follow the user to another phone."""
    user.text_size = body.text_size
    user.high_contrast = body.high_contrast
    db.commit()
    return user


@router.put("/device-tokens", status_code=204)
def register_device_token(body: DeviceTokenIn, user: User = Depends(get_current_user),
                          db: Session = Depends(get_db)):
    """PROPOSED (D-16): the app sends its FCM token after sign-in."""
    row = db.scalar(select(DeviceToken).where(DeviceToken.token == body.token))
    if row:
        row.account_id, row.platform = user.account_id, body.platform
    else:
        db.add(DeviceToken(account_id=user.account_id, token=body.token, platform=body.platform))
    db.commit()
    return Response(status_code=204)


# ---------------------------------------------------------------- UC-15 deletion
@router.post("/deletion-requests", response_model=DeletionOut, status_code=201)
def request_deletion(user: User = Depends(get_current_user),
                     db: Session = Depends(get_db)):
    if user.password_hash is None:
        raise api_error(403, "account_only", "A caregiver manages this profile and can request its deletion.")
    if db.scalar(select(DeletionRequest).where(
            DeletionRequest.account_id == user.account_id, DeletionRequest.status == DeletionStatus.Scheduled)):
        raise api_error(409, "already_requested", "A deletion request is already scheduled.")
    now = utcnow()
    req = DeletionRequest(account_id=user.account_id, status=DeletionStatus.Submitted, submitted_at=now,
                          scheduled_for=now + timedelta(days=settings.deletion_grace_days))
    db.add(req)
    db.flush()
    req.status = DeletionStatus.Scheduled  # Submitted, then Scheduled (UC-15 step 2)
    db.commit()
    return req


@router.get("/deletion-requests", response_model=list[DeletionOut])
def list_deletion_requests(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    return db.scalars(select(DeletionRequest).where(DeletionRequest.account_id == user.account_id)
                      .order_by(DeletionRequest.submitted_at.desc())).all()


@router.put("/deletion-requests/{request_id}", response_model=DeletionOut)
def update_deletion_request(request_id: UUID, body: DeletionUpdateIn, user: User = Depends(get_current_user),
                            db: Session = Depends(get_db)):
    req = db.get(DeletionRequest, request_id)
    if req is None or req.account_id != user.account_id:
        raise api_error(404, "not_found", "Deletion request not found.")
    if body.status != DeletionStatus.Cancelled:
        raise api_error(422, "invalid_status", "Only Cancelled can be set by the user.")
    if req.status != DeletionStatus.Scheduled or utcnow() >= req.scheduled_for:
        raise api_error(409, "cannot_cancel", "This request can no longer be cancelled.")
    req.status = DeletionStatus.Cancelled
    db.commit()
    return req

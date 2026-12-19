"""Send signup and reset codes through the authorized Gmail API mailbox."""
import base64
import json
import logging
from contextlib import closing
from email.message import EmailMessage
from email.policy import SMTP
from http.client import HTTPSConnection, HTTPException
from urllib.parse import urlencode

from app.core.config import settings

log = logging.getLogger("elderly.mail")

_GMAIL_SENDER = "fyp20pk@gmail.com"
_GOOGLE_TOKEN_HOST = "oauth2.googleapis.com"
_GOOGLE_USERINFO_HOST = "openidconnect.googleapis.com"
_GMAIL_API_HOST = "gmail.googleapis.com"


def _request(host: str, method: str, path: str, body: bytes | None, headers: dict[str, str]) -> tuple[int, bytes]:
    with closing(HTTPSConnection(host, timeout=10)) as connection:
        connection.request(method, path, body=body, headers=headers)
        response = connection.getresponse()
        return response.status, response.read()


def _access_token() -> str | None:
    client_secret = settings.gmail_client_secret.get_secret_value().strip()
    refresh_token = settings.gmail_refresh_token.get_secret_value().strip()
    if not settings.gmail_client_id.strip() or not client_secret or not refresh_token:
        log.warning("Gmail API credentials are not configured")
        return None

    body = urlencode({
        "client_id": settings.gmail_client_id.strip(),
        "client_secret": client_secret,
        "refresh_token": refresh_token,
        "grant_type": "refresh_token",
    }).encode()
    try:
        status, response_body = _request(
            _GOOGLE_TOKEN_HOST,
            "POST",
            "/token",
            body,
            {"Content-Type": "application/x-www-form-urlencoded"},
        )
    except (OSError, HTTPException) as error:
        log.warning("Gmail OAuth token request failed (%s)", type(error).__name__)
        return None
    if status != 200:
        log.warning("Gmail OAuth token request rejected (HTTP %d)", status)
        return None

    try:
        token = json.loads(response_body).get("access_token")
    except (AttributeError, ValueError):
        log.warning("Gmail OAuth token response was invalid")
        return None
    if not isinstance(token, str) or not token:
        log.warning("Gmail OAuth token response did not contain an access token")
        return None
    return token


def _authorized_sender(access_token: str) -> bool:
    try:
        status, response_body = _request(
            _GOOGLE_USERINFO_HOST,
            "GET",
            "/v1/userinfo",
            None,
            {"Authorization": f"Bearer {access_token}"},
        )
    except (OSError, HTTPException) as error:
        log.warning("Gmail sender verification failed (%s)", type(error).__name__)
        return False
    if status != 200:
        log.warning("Gmail sender verification rejected (HTTP %d)", status)
        return False

    try:
        identity = json.loads(response_body)
    except ValueError:
        log.warning("Gmail sender verification response was invalid")
        return False
    if not isinstance(identity, dict):
        log.warning("Gmail sender verification response was invalid")
        return False
    email = identity.get("email")
    if (
        not isinstance(email, str)
        or email.strip().lower() != _GMAIL_SENDER
        or identity.get("email_verified") is not True
    ):
        log.warning("Authorized Gmail account does not match the configured sender")
        return False
    return True


def _send_via_gmail(to_email: str, subject: str, body: str) -> bool:
    access_token = _access_token()
    if access_token is None or not _authorized_sender(access_token):
        return False

    message = EmailMessage(policy=SMTP)
    message["To"] = to_email
    message["From"] = _GMAIL_SENDER
    message["Subject"] = subject
    message.set_content(body)
    raw_message = base64.urlsafe_b64encode(message.as_bytes()).decode("ascii")
    payload = json.dumps({"raw": raw_message}).encode()
    try:
        status, _ = _request(
            _GMAIL_API_HOST,
            "POST",
            "/gmail/v1/users/me/messages/send",
            payload,
            {
                "Authorization": f"Bearer {access_token}",
                "Content-Type": "application/json",
            },
        )
    except (OSError, HTTPException) as error:
        log.warning("Gmail OTP delivery failed (%s)", type(error).__name__)
        return False
    if not 200 <= status < 300:
        log.warning("Gmail OTP delivery rejected (HTTP %d)", status)
        return False
    return True


def _send_code(to_email: str, code: str, purpose: str, minutes: int) -> bool:
    subject = f"MediVision {purpose} code"
    body = (
        f"Your one-time code is {code}.\n"
        f"It is valid for {minutes} minutes and can be used once.\n"
        "If you did not request this code, you can ignore this email."
    )
    return _send_via_gmail(to_email, subject, body)


def send_reset_code(to_email: str, code: str) -> bool:
    return _send_code(to_email, code, "password reset", settings.reset_code_minutes)


def send_registration_code(to_email: str, code: str) -> bool:
    return _send_code(to_email, code, "email verification", settings.registration_code_minutes)

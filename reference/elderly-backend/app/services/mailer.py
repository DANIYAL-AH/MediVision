"""Password reset codes by email through SMTP (INT-09, FR-04)."""
import logging
import smtplib
from email.message import EmailMessage

from app.core.config import settings

log = logging.getLogger("elderly.mail")


def send_reset_code(to_email: str, code: str) -> None:
    if not settings.smtp_host:
        if settings.env in ("dev", "test"):
            log.warning("SMTP not configured. DEV ONLY: reset code for %s is %s", to_email, code)
        else:
            log.error("SMTP is not configured: cannot send the reset code")
        return
    msg = EmailMessage()
    msg["Subject"] = "Your Elderly password reset code"
    msg["From"] = settings.smtp_from
    msg["To"] = to_email
    msg.set_content(
        f"Your one-time code is {code}.\n"
        f"It is valid for {settings.reset_code_minutes} minutes and can be used once.\n"
        "If you did not ask for it, you can ignore this email."
    )
    try:
        with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=15) as smtp:
            smtp.starttls()
            if settings.smtp_user:
                smtp.login(settings.smtp_user, settings.smtp_password)
            smtp.send_message(msg)
    except (smtplib.SMTPException, OSError):
        log.exception("Could not send the reset code email")  # never log the code itself here

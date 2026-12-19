"""Application settings, read from environment variables and the .env file."""
from functools import lru_cache

from pydantic import SecretStr
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    env: str = "dev"  # dev | test | prod
    database_url: str = "postgresql+psycopg://elderly:elderly_dev_password@localhost:5432/elderly"
    secret_key: str = "change-me"
    rate_limit_enabled: bool = True

    # --- Values FIXED by the Design Document ---------------------------------
    reset_code_minutes: int = 10       # UC-01: reset code valid 10 minutes, one use
    pairing_code_minutes: int = 10     # UC-02: pairing code valid 10 minutes, one use
    link_expiry_days: int = 7          # UC-04: invitation expires after 7 days
    dose_response_minutes: int = 60    # FR-27 / UC-10: Not Confirmed after 60 minutes
    deletion_grace_days: int = 7       # UC-15: deletion after a 7-day grace period
    audit_retention_days: int = 365    # PR-04: audit entries kept 1 year

    # --- PROPOSED values: NOT in the Design Document, confirm with your supervisor ---
    access_token_minutes: int = 60     # D-03: short-lived access token (FIX-02)
    refresh_token_days: int = 30       # D-03: normal accounts
    paired_refresh_token_days: int = 365  # D-03: paired phones, sliding window
    early_dose_grace_minutes: int = 15  # D-12/D-13: earliest answer before the due time (FIX-07)
    min_password_length: int = 8       # D-04: password rule
    dose_generation_days: int = 7      # D-12: how far ahead doses are created
    max_upload_mb: int = 10            # D-18: upload size cap

    registration_email_verification_required: bool = True
    registration_code_minutes: int = 10
    gmail_client_id: str = ""
    gmail_client_secret: SecretStr = SecretStr("")
    gmail_refresh_token: SecretStr = SecretStr("")

    fcm_credentials_path: str = ""

    storage_dir: str = "./private_storage"
    file_encryption_key: str = ""
    face_backup_key: str = ""

    ocr_engine: str = "stub"           # stub | trocr   (TrOCR is PROPOSED, MS-05)
    trocr_model_path: str = "microsoft/trocr-base-handwritten"
    face_engine: str = "onnx"          # MobileFaceNet + YuNet ONNX. Stub is for tests only.
    face_enrolment_writes_enabled: bool = False
    face_model_path: str = "models/face_recognizer.onnx"
    face_detector_model_path: str = "models/face_detection_yunet_2023mar.onnx"


@lru_cache
def get_settings() -> Settings:
    s = Settings()
    if s.env == "prod":
        problems = []
        if s.secret_key == "change-me" or len(s.secret_key) < 32:
            problems.append("SECRET_KEY must be a random value of at least 32 characters")
        if not s.file_encryption_key or not s.face_backup_key:
            problems.append("FILE_ENCRYPTION_KEY and FACE_BACKUP_KEY must be set")
        if (
            not s.gmail_client_id.strip()
            or not s.gmail_client_secret.get_secret_value().strip()
            or not s.gmail_refresh_token.get_secret_value().strip()
        ):
            problems.append("GMAIL_CLIENT_ID, GMAIL_CLIENT_SECRET, and GMAIL_REFRESH_TOKEN must be set")
        if problems:
            raise RuntimeError("Unsafe production configuration: " + "; ".join(problems))
    return s


settings = get_settings()

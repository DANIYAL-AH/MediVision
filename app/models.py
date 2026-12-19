"""PostgreSQL schema: Table 4.20 of the Design Document, plus clearly marked PROPOSED additions."""
import uuid
from datetime import date, datetime

from sqlalchemy import (
    JSON,
    Boolean,
    Date,
    ForeignKey,
    Index,
    Integer,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
    Uuid,
)
from sqlalchemy.orm import Mapped, mapped_column

from app.core.database import Base
from app.core.types import UTCDateTime, utcnow


def uuid_pk():
    return mapped_column(Uuid, primary_key=True, default=uuid.uuid4)


def user_fk(*, nullable=False, ondelete="CASCADE", index=False):
    return mapped_column(
        Uuid, ForeignKey("users.account_id", ondelete=ondelete), nullable=nullable, index=index
    )


class User(Base):
    __tablename__ = "users"
    account_id: Mapped[uuid.UUID] = uuid_pk()
    name: Mapped[str] = mapped_column(String(120))
    # email and password_hash are NULL for a caregiver-created patient profile (D-07)
    email: Mapped[str | None] = mapped_column(String(254), unique=True, index=True, nullable=True)
    password_hash: Mapped[str | None] = mapped_column(String(255), nullable=True)
    role: Mapped[str] = mapped_column(String(20))  # Role
    text_size: Mapped[int] = mapped_column(Integer, default=100)  # percent (D-08)
    high_contrast: Mapped[bool] = mapped_column(Boolean, default=False)
    # PROPOSED additions (D-09): date_of_birth is in the class diagram, timezone is needed for reminders
    date_of_birth: Mapped[date | None] = mapped_column(Date, nullable=True)
    timezone: Mapped[str] = mapped_column(String(64), default="Asia/Karachi")
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)


class CaregiverLink(Base):
    __tablename__ = "caregiver_links"
    link_id: Mapped[uuid.UUID] = uuid_pk()
    patient_id: Mapped[uuid.UUID] = user_fk(index=True)
    caregiver_id: Mapped[uuid.UUID] = user_fk(index=True)
    arrangement: Mapped[str] = mapped_column(String(20))  # Arrangement
    status: Mapped[str] = mapped_column(String(20))  # LinkStatus
    expires_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)


class SectionPermission(Base):
    __tablename__ = "section_permissions"
    __table_args__ = (UniqueConstraint("link_id", "section"),)
    permission_id: Mapped[uuid.UUID] = uuid_pk()
    link_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("caregiver_links.link_id", ondelete="CASCADE"))
    section: Mapped[str] = mapped_column(String(30))  # WalletSection
    can_view: Mapped[bool] = mapped_column(Boolean, default=False)
    can_edit: Mapped[bool] = mapped_column(Boolean, default=False)


class FeatureSetting(Base):
    __tablename__ = "feature_settings"
    __table_args__ = (UniqueConstraint("link_id", "feature"),)
    feature_id: Mapped[uuid.UUID] = uuid_pk()
    link_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("caregiver_links.link_id", ondelete="CASCADE"))
    feature: Mapped[str] = mapped_column(String(40))  # Feature (PROPOSED values, D-06)
    enabled: Mapped[bool] = mapped_column(Boolean, default=False)


class NotificationSetting(Base):
    __tablename__ = "notification_settings"
    link_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("caregiver_links.link_id", ondelete="CASCADE"), primary_key=True
    )
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)  # default is PROPOSED (D-14)


class PairingCode(Base):
    __tablename__ = "pairing_codes"
    code_id: Mapped[uuid.UUID] = uuid_pk()
    link_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("caregiver_links.link_id", ondelete="CASCADE"))
    code: Mapped[str] = mapped_column(String(64), index=True)  # keyed hash, not the plain code
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    used: Mapped[bool] = mapped_column(Boolean, default=False)


class SignupEmailCode(Base):
    __tablename__ = "signup_email_codes"

    email: Mapped[str] = mapped_column(String(254), primary_key=True)
    code_hash: Mapped[str] = mapped_column(String(64))
    requested_at: Mapped[datetime] = mapped_column(UTCDateTime)
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime, index=True)
    attempts: Mapped[int] = mapped_column(Integer, default=0)


class PasswordResetCode(Base):
    __tablename__ = "password_reset_codes"
    code_id: Mapped[uuid.UUID] = uuid_pk()
    account_id: Mapped[uuid.UUID] = user_fk(index=True)
    code: Mapped[str] = mapped_column(String(64))  # keyed hash, not the plain code
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    used: Mapped[bool] = mapped_column(Boolean, default=False)


class WalletRecord(Base):
    """Allergies, Appointments, Health History, Emergency Profile and Prescription images."""

    __tablename__ = "wallet_records"
    __table_args__ = (Index("ix_wallet_patient_section", "patient_id", "section"),)
    record_id: Mapped[uuid.UUID] = uuid_pk()
    patient_id: Mapped[uuid.UUID] = user_fk()
    section: Mapped[str] = mapped_column(String(30))
    details: Mapped[dict] = mapped_column(JSON, default=dict)
    file_key: Mapped[str | None] = mapped_column(String(300), nullable=True)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow, onupdate=utcnow)


class MedicineRecord(Base):
    __tablename__ = "medicine_records"
    medicine_id: Mapped[uuid.UUID] = uuid_pk()
    patient_id: Mapped[uuid.UUID] = user_fk(index=True)
    name: Mapped[str] = mapped_column(String(200), default="")
    strength: Mapped[str | None] = mapped_column(String(100), nullable=True)
    administered_dose: Mapped[str | None] = mapped_column(String(100), nullable=True)
    dosage_form: Mapped[str | None] = mapped_column(String(80), nullable=True)
    frequency: Mapped[str | None] = mapped_column(String(100), nullable=True)
    route: Mapped[str | None] = mapped_column(String(80), nullable=True)
    duration: Mapped[str | None] = mapped_column(String(100), nullable=True)
    instructions: Mapped[str | None] = mapped_column(Text, nullable=True)
    ocr_metadata: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    source: Mapped[str] = mapped_column(String(10))  # Source
    status: Mapped[str] = mapped_column(String(12))  # RecordStatus
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow, onupdate=utcnow)


class ReminderSchedule(Base):
    __tablename__ = "reminder_schedules"
    schedule_id: Mapped[uuid.UUID] = uuid_pk()
    medicine_id: Mapped[uuid.UUID] = mapped_column(
        ForeignKey("medicine_records.medicine_id", ondelete="CASCADE"), unique=True
    )
    times: Mapped[list] = mapped_column(JSON)  # ["08:00", "20:00"] local time (D-11)
    repeat: Mapped[str] = mapped_column(String(40))  # "daily" or "days:1,3,5" (D-11)
    paused: Mapped[bool] = mapped_column(Boolean, default=False)


class ScheduledDose(Base):
    __tablename__ = "scheduled_doses"
    __table_args__ = (
        UniqueConstraint("schedule_id", "scheduled_time"),
        Index("ix_dose_response_time", "response", "scheduled_time"),
    )
    dose_id: Mapped[uuid.UUID] = uuid_pk()
    schedule_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("reminder_schedules.schedule_id", ondelete="CASCADE"))
    scheduled_time: Mapped[datetime] = mapped_column(UTCDateTime)
    response: Mapped[str | None] = mapped_column(String(12), nullable=True)  # DoseStatus, NULL = waiting
    late: Mapped[bool] = mapped_column(Boolean, default=False)
    responded_at: Mapped[datetime | None] = mapped_column(UTCDateTime, nullable=True)  # PROPOSED (D-13)


class FaceEnrolment(Base):
    __tablename__ = "face_enrolments"
    enrolment_id: Mapped[uuid.UUID] = uuid_pk()
    patient_id: Mapped[uuid.UUID] = user_fk(index=True)
    name: Mapped[str] = mapped_column(String(120))
    relationship_or_role: Mapped[str] = mapped_column(String(80))
    consented_by: Mapped[str] = mapped_column(String(120))
    enrolled_by: Mapped[uuid.UUID | None] = user_fk(nullable=True, ondelete="SET NULL")
    consent_time: Mapped[datetime] = mapped_column(UTCDateTime)
    signature_backup: Mapped[bytes | None] = mapped_column(LargeBinary, nullable=True)  # encrypted


class CaregiverNotification(Base):
    __tablename__ = "caregiver_notifications"
    notification_id: Mapped[uuid.UUID] = uuid_pk()
    caregiver_id: Mapped[uuid.UUID] = user_fk(index=True)
    dose_id: Mapped[uuid.UUID] = mapped_column(ForeignKey("scheduled_doses.dose_id", ondelete="CASCADE"))
    text: Mapped[str] = mapped_column(String(200))
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)


class AuditEntry(Base):
    """acting_user_id has NO foreign key on purpose: audit entries outlive the account (D-15)."""

    __tablename__ = "audit_entries"
    audit_id: Mapped[uuid.UUID] = uuid_pk()
    acting_user_id: Mapped[uuid.UUID] = mapped_column(Uuid)
    action: Mapped[str] = mapped_column(String(60))
    affected_item: Mapped[str] = mapped_column(String(200))
    time: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow, index=True)


class DeletionRequest(Base):
    """account_id has NO foreign key on purpose: the Completed record outlives the account (D-15)."""

    __tablename__ = "deletion_requests"
    __table_args__ = (Index("ix_deletion_status_when", "status", "scheduled_for"),)
    request_id: Mapped[uuid.UUID] = uuid_pk()
    account_id: Mapped[uuid.UUID] = mapped_column(Uuid, index=True)
    status: Mapped[str] = mapped_column(String(12))  # DeletionStatus
    submitted_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)
    scheduled_for: Mapped[datetime] = mapped_column(UTCDateTime)


class DeviceToken(Base):
    """PROPOSED table (D-16): FCM needs a device token per phone; Table 4.20 has no place for it."""

    __tablename__ = "device_tokens"
    token_id: Mapped[uuid.UUID] = uuid_pk()
    account_id: Mapped[uuid.UUID] = user_fk(index=True)
    token: Mapped[str] = mapped_column(String(300), unique=True)
    platform: Mapped[str] = mapped_column(String(20), default="android")
    updated_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow, onupdate=utcnow)


class UserSession(Base):
    """PROPOSED table (D-03): revocable sessions with refresh tokens (FIX-02). Lets sign-out really end a
    session and stops a passwordless paired phone being locked out every day."""

    __tablename__ = "user_sessions"
    session_id: Mapped[uuid.UUID] = uuid_pk()
    account_id: Mapped[uuid.UUID] = user_fk(index=True)
    refresh_token_hash: Mapped[str] = mapped_column(String(64), unique=True, index=True)
    is_paired_device: Mapped[bool] = mapped_column(Boolean, default=False)
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    expires_at: Mapped[datetime] = mapped_column(UTCDateTime)
    created_at: Mapped[datetime] = mapped_column(UTCDateTime, default=utcnow)

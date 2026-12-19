"""Request and response bodies (Pydantic)."""
import re
import uuid
from datetime import date, datetime
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, EmailStr, Field, StringConstraints, field_validator

from app.core.config import settings
from app.core.enums import (
    DeletionStatus,
    DoseStatus,
    Feature,
    LinkStatus,
    Role,
    WalletSection,
)

Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]
TIME_RE = re.compile(r"^([01]\d|2[0-3]):[0-5]\d$")
REPEAT_RE = re.compile(r"^(daily|days:[1-7](,[1-7])*)$")


def _check_password(value: str) -> str:
    if len(value) < settings.min_password_length:
        raise ValueError(f"Password must have at least {settings.min_password_length} characters")
    if len(value) > 128:
        raise ValueError("Password is too long")
    return value


# ---------------------------------------------------------------- accounts
class RegisterIn(BaseModel):
    role: Role
    name: Name
    email: EmailStr
    password: str

    verification_code: str | None = Field(default=None, pattern=r"^[0-9]{6}$")

    @field_validator("password")
    @classmethod
    def validate_password(cls, value: str) -> str:
        return _check_password(value)


class SignupEmailCodeIn(BaseModel):
    email: EmailStr


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    account_id: uuid.UUID
    name: str
    email: str | None
    role: Role
    text_size: int
    high_contrast: bool
    date_of_birth: date | None
    timezone: str
    features: dict[str, bool] | None = None  # FIX-04: live feature settings, for caregiver-created profiles


class LoginIn(BaseModel):
    email: EmailStr
    password: str


class TokenOut(BaseModel):
    access_token: str
    refresh_token: str  # FIX-02: used once to get a new access token
    token_type: str = "bearer"
    expires_in: int
    user: UserOut


class RefreshIn(BaseModel):
    refresh_token: str = Field(min_length=20, max_length=200)


class ResetRequestIn(BaseModel):
    email: EmailStr


class ResetConfirmIn(BaseModel):
    email: EmailStr
    code: str = Field(min_length=6, max_length=6)
    new_password: str

    @field_validator("new_password")
    @classmethod
    def validate_new_password(cls, value: str) -> str:
        return _check_password(value)


class ProfileIn(BaseModel):
    name: Name | None = None
    date_of_birth: date | None = None
    timezone: str | None = Field(default=None, max_length=64)


class DisplaySettingsIn(BaseModel):
    text_size: int = Field(ge=100, le=200)  # percent; NFR-08 requires support up to 200%
    high_contrast: bool


class DeviceTokenIn(BaseModel):
    token: str = Field(min_length=10, max_length=300)
    platform: str = Field(default="android", max_length=20)


class DeletionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    request_id: uuid.UUID
    status: DeletionStatus
    submitted_at: datetime
    scheduled_for: datetime


class DeletionUpdateIn(BaseModel):
    status: DeletionStatus


# ---------------------------------------------------------------- caregivers
class PatientProfileIn(BaseModel):
    name: Name
    date_of_birth: date | None = None
    features: list[Feature]


class PatientProfileOut(BaseModel):
    patient: UserOut
    link_id: uuid.UUID
    features: dict[str, bool]


class FeaturesIn(BaseModel):
    features: list[Feature]


class PairingCodeIn(BaseModel):
    patient_id: uuid.UUID


class PairingCodeOut(BaseModel):
    code: str
    expires_at: datetime


class PairingIn(BaseModel):
    code: str = Field(min_length=4, max_length=20)


class PairingOut(TokenOut):
    features: dict[str, bool]


class LinkCreateIn(BaseModel):
    caregiver_email: EmailStr


class LinkStatusIn(BaseModel):
    status: LinkStatus


class PermissionItem(BaseModel):
    section: WalletSection
    can_view: bool
    can_edit: bool


class PermissionsIn(BaseModel):
    permissions: list[PermissionItem]


class NotificationSettingsIn(BaseModel):
    link_id: uuid.UUID
    enabled: bool


# ---------------------------------------------------------------- wallet & medicines
class WalletPutIn(BaseModel):
    record_id: uuid.UUID | None = None
    patient_id: uuid.UUID | None = None  # only used on the caregiver route
    details: dict


class MedicineIn(BaseModel):
    patient_id: uuid.UUID | None = None
    name: Annotated[str, Field(min_length=1, max_length=200)]
    strength: str | None = Field(default=None, max_length=100)
    administered_dose: str | None = Field(default=None, max_length=100)
    dosage_form: str | None = Field(default=None, max_length=80)
    frequency: str | None = Field(default=None, max_length=100)
    route: str | None = Field(default=None, max_length=80)
    duration: str | None = Field(default=None, max_length=100)
    instructions: str | None = Field(default=None, max_length=2000)


class MedicineUpdateIn(BaseModel):
    name: Annotated[str, Field(min_length=1, max_length=200)] | None = None
    strength: str | None = Field(default=None, max_length=100)
    administered_dose: str | None = Field(default=None, max_length=100)
    dosage_form: str | None = Field(default=None, max_length=80)
    frequency: str | None = Field(default=None, max_length=100)
    route: str | None = Field(default=None, max_length=80)
    duration: str | None = Field(default=None, max_length=100)
    instructions: str | None = Field(default=None, max_length=2000)


class ScheduleIn(BaseModel):
    times: list[str] = Field(min_length=1, max_length=12)
    repeat: str = "daily"

    @field_validator("times")
    @classmethod
    def validate_times(cls, value: list[str]) -> list[str]:
        for t in value:
            if not TIME_RE.match(t):
                raise ValueError("Times must look like 08:30 (24-hour, HH:MM)")
        return sorted(set(value))

    @field_validator("repeat")
    @classmethod
    def validate_repeat(cls, value: str) -> str:
        if not REPEAT_RE.match(value):
            raise ValueError("repeat must be 'daily' or 'days:1,3,5' (1 = Monday ... 7 = Sunday)")
        return value


class ScheduleOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    schedule_id: uuid.UUID
    times: list[str]
    repeat: str
    paused: bool


class OcrFieldOut(BaseModel):
    value: str | None = None
    source_text: str = ""
    status: Literal["readable", "needs_review", "unknown", "unreadable"]


class OcrMedicineFieldsOut(BaseModel):
    medicine_name: OcrFieldOut
    strength: OcrFieldOut
    administered_dose: OcrFieldOut
    dosage_form: OcrFieldOut
    frequency: OcrFieldOut
    route: OcrFieldOut
    duration: OcrFieldOut
    instructions: OcrFieldOut


class OcrMedicineReviewOut(BaseModel):
    fields: OcrMedicineFieldsOut
    safety_warnings: list[str] = []
    raw_ocr_text: str = ""
    other_text: str = ""
    model_id: str | None = None
    prompt_version: str | None = None


class MedicineOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    medicine_id: uuid.UUID
    patient_id: uuid.UUID
    name: str
    strength: str | None
    administered_dose: str | None = None
    dosage_form: str | None = None
    frequency: str | None = None
    route: str | None = None
    duration: str | None = None
    instructions: str | None
    source: str
    status: str
    schedule: ScheduleOut | None = None
    ocr_review: OcrMedicineReviewOut | None = None


class DoseOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    dose_id: uuid.UUID
    schedule_id: uuid.UUID
    medicine_id: uuid.UUID  # FIX-03: the reminder screen needs these without Wallet access
    medicine_name: str
    strength: str | None
    instructions: str | None
    scheduled_time: datetime
    response: DoseStatus | None
    late: bool


class DoseStatusIn(BaseModel):
    response: DoseStatus
    responded_at: datetime  # when the patient actually answered (needed for offline sync, D-13)

    @field_validator("responded_at")
    @classmethod
    def validate_aware(cls, value: datetime) -> datetime:
        if value.tzinfo is None:
            raise ValueError("responded_at must include a time zone, e.g. 2026-11-20T08:05:00Z")
        return value


class OcrExtractedItemOut(BaseModel):
    medicine: MedicineOut
    fields: OcrMedicineFieldsOut
    safety_warnings: list[str] = []


class OcrOut(BaseModel):
    usable: bool
    message: str
    lines: list[str]
    processing_ms: int
    medicine: MedicineOut | None = None
    medicines: list[MedicineOut] = []
    extracted_medicines: list[OcrExtractedItemOut] = []
    raw_ocr_text: str = ""
    other_text: str = ""
    safety_warnings: list[str] = []
    preprocessing_warnings: list[str] = []


# ---------------------------------------------------------------- face
class EnrolmentIn(BaseModel):
    patient_id: uuid.UUID | None = None
    name: Name
    relationship_or_role: Annotated[str, Field(min_length=1, max_length=80)]
    consent_given: bool
    consented_by: str | None = Field(default=None, max_length=120)
    renew_enrolment_id: uuid.UUID | None = None


class EnrolmentOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    enrolment_id: uuid.UUID
    patient_id: uuid.UUID
    name: str
    relationship_or_role: str
    consent_time: datetime
    renewal_token: str | None = None
    signature_revision: str | None = None

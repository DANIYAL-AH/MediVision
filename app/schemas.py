from datetime import datetime
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, EmailStr, Field, model_validator

RoleType = Literal["patient", "caregiver"]
ArrangementType = Literal["patient-managed", "caregiver-created"]
TextSizeType = Literal["small", "medium", "large", "extra_large"]

SectionName = Literal[
    "medicines",
    "allergies",
    "appointments",
    "health_history",
    "emergency_profile",
]
LinkStatusType = Literal[
    "pending",
    "active",
    "declined",
    "cancelled",
    "expired",
    "revoked",
    "removed",
]
LinkRespondAction = Literal["accept", "decline"]


# --- Auth & Sessions ---


class RegisterRequest(BaseModel):
    role: RoleType
    full_name: str = Field(min_length=1, max_length=150)
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    timezone: str = Field(default="UTC", min_length=1, max_length=64)
    text_size: TextSizeType = "medium"
    high_contrast: bool = False


class LoginRequest(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)


class PairPatientRequest(BaseModel):
    pairing_code: str = Field(min_length=6, max_length=32)
    caregiver_id: UUID | None = None


class RefreshTokenRequest(BaseModel):
    refresh_token: str = Field(min_length=1)


class LogoutRequest(BaseModel):
    refresh_token: str | None = None
    all_devices: bool = False


class PasswordResetRequest(BaseModel):
    email: EmailStr


class PasswordResetConfirmRequest(BaseModel):
    email: EmailStr
    code: str = Field(min_length=4, max_length=16)
    new_password: str = Field(min_length=8, max_length=128)


class UpdateUserSettingsRequest(BaseModel):
    text_size: TextSizeType | None = None
    high_contrast: bool | None = None
    timezone: str | None = Field(default=None, min_length=1, max_length=64)
    full_name: str | None = Field(default=None, min_length=1, max_length=150)


class TokenPairResponse(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    session_id: UUID


class UserMeResponse(BaseModel):
    id: UUID
    role: str
    full_name: str
    email: str | None = None
    arrangement: str
    text_size: str
    high_contrast: bool
    timezone: str
    created_at: datetime

    model_config = {"from_attributes": True}


class PairingCodeResponse(BaseModel):
    patient_id: UUID
    pairing_code: str
    expires_at: datetime


class MessageResponse(BaseModel):
    detail: str


# --- Caregiver Links & Section Permissions ---


class CreateCaregiverCreatedPatientRequest(BaseModel):
    full_name: str = Field(min_length=1, max_length=150)
    timezone: str = Field(default="UTC", min_length=1, max_length=64)
    text_size: TextSizeType = "large"
    high_contrast: bool = True
    pairing_expires_in_minutes: int = Field(default=1440, ge=5, le=10080)


class CreateCaregiverInviteRequest(BaseModel):
    patient_id: UUID | None = None
    caregiver_id: UUID | None = None
    invited_email: EmailStr | None = None
    arrangement: ArrangementType = "patient-managed"
    expires_at: datetime | None = None

    @model_validator(mode="after")
    def validate_target(self):
        if self.caregiver_id is None and self.invited_email is None:
            raise ValueError("Provide either caregiver_id or invited_email")
        return self


class RespondCaregiverLinkRequest(BaseModel):
    action: LinkRespondAction


class SectionPermissionItem(BaseModel):
    section: SectionName
    can_view: bool = False
    can_edit: bool = False

    @model_validator(mode="after")
    def validate_edit_requires_view(self):
        if self.can_edit and not self.can_view:
            raise ValueError("can_edit cannot be true when can_view is false")
        return self


class UpdateSectionPermissionsRequest(BaseModel):
    permissions: list[SectionPermissionItem] = Field(min_length=1)


class SectionPermissionResponse(BaseModel):
    section: SectionName
    can_view: bool
    can_edit: bool
    updated_at: datetime | None = None

    model_config = {"from_attributes": True}


class NotificationSettingsRequest(BaseModel):
    notify_missed_dose: bool
    notify_low_stock: bool
    notify_appointments: bool


class NotificationSettingsResponse(BaseModel):
    link_id: UUID
    notify_missed_dose: bool
    notify_low_stock: bool
    notify_appointments: bool

    model_config = {"from_attributes": True}


class CaregiverLinkResponse(BaseModel):
    id: UUID
    patient_id: UUID
    caregiver_id: UUID | None = None
    invited_email: str | None = None
    arrangement: str
    status: str
    expires_at: datetime | None = None
    created_at: datetime

    model_config = {"from_attributes": True}
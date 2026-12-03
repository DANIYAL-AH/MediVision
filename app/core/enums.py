"""Enumerations. Names and values come from the domain model (Figure 4.38)."""
from enum import StrEnum


class Role(StrEnum):
    Patient = "Patient"
    Caregiver = "Caregiver"


class Arrangement(StrEnum):
    PatientManaged = "PatientManaged"
    CaregiverCreated = "CaregiverCreated"


class LinkStatus(StrEnum):
    Pending = "Pending"
    Active = "Active"
    Declined = "Declined"
    Cancelled = "Cancelled"
    Expired = "Expired"
    Revoked = "Revoked"
    Removed = "Removed"


class WalletSection(StrEnum):
    MyMedicines = "MyMedicines"
    Allergies = "Allergies"
    Appointments = "Appointments"
    HealthHistory = "HealthHistory"
    EmergencyProfile = "EmergencyProfile"
    PrescriptionImages = "PrescriptionImages"


class RecordStatus(StrEnum):
    Unreviewed = "Unreviewed"
    Confirmed = "Confirmed"


class Source(StrEnum):
    OCR = "OCR"
    Manual = "Manual"


class DoseStatus(StrEnum):
    Taken = "Taken"
    Skipped = "Skipped"
    NotConfirmed = "NotConfirmed"  # shown to users as "Not Confirmed"


class DeletionStatus(StrEnum):
    Submitted = "Submitted"
    Scheduled = "Scheduled"
    Cancelled = "Cancelled"
    Completed = "Completed"


class Feature(StrEnum):
    """PROPOSED (decision D-06): the Design Document does not list the feature keys.
    These follow the patient home screen in Figure 4.43."""

    PersonalHealthWallet = "PersonalHealthWallet"
    MedicineReminders = "MedicineReminders"
    FaceRecognition = "FaceRecognition"


class Action(StrEnum):
    view = "view"
    add = "add"
    update = "update"
    remove = "remove"


# What each Wallet section allows (UC-06 alternative flow B, FR-13 to FR-18).
SECTION_ACTIONS: dict[WalletSection, set[Action]] = {
    WalletSection.MyMedicines: {Action.view, Action.add, Action.update},
    WalletSection.Allergies: {Action.view, Action.add},
    WalletSection.Appointments: {Action.view, Action.add, Action.update},
    WalletSection.HealthHistory: {Action.view, Action.add},
    WalletSection.EmergencyProfile: {Action.view, Action.add, Action.update},
    WalletSection.PrescriptionImages: {Action.view, Action.add, Action.remove},
}

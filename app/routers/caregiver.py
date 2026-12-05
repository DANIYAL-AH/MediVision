"""Component: Caregiver Links and Notifications (ICaregiver). UC-02, UC-04, UC-05, UC-11, UC-12."""
from datetime import timedelta
from uuid import UUID

from fastapi import APIRouter, Depends, Response
from sqlalchemy import and_, delete, exists, or_, select
from sqlalchemy.orm import Session

from app.core.config import settings
from app.core.database import get_db
from app.core.deps import get_current_user, rate_limit, require_caregiver, require_own_patient_account
from app.core.enums import (Arrangement, Feature, LinkStatus, Role, WalletSection)
from app.core.errors import api_error
from app.core.security import hash_code, new_pairing_code
from app.core.types import utcnow
from app.models import (CaregiverLink, CaregiverNotification, FeatureSetting, MedicineRecord, NotificationSetting,
                        PairingCode, ReminderSchedule, ScheduledDose, SectionPermission, User, WalletRecord)
from app.schemas import (FeaturesIn, LinkCreateIn, LinkStatusIn, NotificationSettingsIn, PairingCodeIn,
                         PairingCodeOut, PairingIn, PairingOut, PatientProfileIn, PatientProfileOut,
                         PermissionsIn, ProfileIn, UserOut)
from app.routers.account import issue_session, user_out, validate_timezone
from app.services import audit, push
from app.services.permission import can_manage_patient
from app.services.storage import get_storage

router = APIRouter(tags=["caregivers"])


def _features(db: Session, link_id) -> dict[str, bool]:
    rows = {r.feature: r.enabled for r in db.scalars(select(FeatureSetting).where(FeatureSetting.link_id == link_id))}
    return {f.value: rows.get(f.value, False) for f in Feature}


def _set_features(db: Session, link_id, enabled: list[Feature]) -> None:
    existing = {r.feature: r for r in db.scalars(select(FeatureSetting).where(FeatureSetting.link_id == link_id))}
    for f in Feature:
        if f.value in existing:
            existing[f.value].enabled = f in enabled
        else:
            db.add(FeatureSetting(link_id=link_id, feature=f.value, enabled=f in enabled))


# ------------------------------------------------------------ UC-02 caregiver-created profiles
@router.post("/patient-profiles", response_model=PatientProfileOut, status_code=201)
def create_patient_profile(body: PatientProfileIn, caregiver: User = Depends(require_caregiver),
                           db: Session = Depends(get_db)):
    """FR-06, FR-07: no email and no password; the patient's phone is paired with a one-time code."""
    patient = User(name=body.name.strip(), email=None, password_hash=None, role=Role.Patient,
                   date_of_birth=body.date_of_birth)
    db.add(patient)
    db.flush()
    link = CaregiverLink(patient_id=patient.account_id, caregiver_id=caregiver.account_id,
                         arrangement=Arrangement.CaregiverCreated, status=LinkStatus.Active)
    db.add(link)
    db.flush()
    _set_features(db, link.link_id, body.features)
    db.add(NotificationSetting(link_id=link.link_id, enabled=True))
    db.commit()
    return PatientProfileOut(patient=UserOut.model_validate(patient), link_id=link.link_id,
                             features=_features(db, link.link_id))


@router.put("/patient-profiles/{patient_id}/features", response_model=dict[str, bool])
def update_features(patient_id: UUID, body: FeaturesIn, caregiver: User = Depends(require_caregiver),
                    db: Session = Depends(get_db)):
    """PROPOSED (D-06): the creator can change the selected features later."""
    link = _creator_link(db, caregiver, patient_id)
    _set_features(db, link.link_id, body.features)
    db.commit()
    return _features(db, link.link_id)


@router.put("/patients/{patient_id}/profile", response_model=UserOut)
def update_created_profile(patient_id: UUID, body: ProfileIn, caregiver: User = Depends(require_caregiver),
                           db: Session = Depends(get_db)):
    """FR-30: the creator manages the profile details. PROPOSED route (D-07)."""
    _creator_link(db, caregiver, patient_id)
    patient = db.get(User, patient_id)
    if body.name is not None:
        patient.name = body.name.strip()
    if body.date_of_birth is not None:
        patient.date_of_birth = body.date_of_birth
    if body.timezone is not None:  # FIX-06: reminder times are converted with this time zone
        validate_timezone(body.timezone)
        patient.timezone = body.timezone
    db.commit()
    return user_out(db, patient)


@router.delete("/patient-profiles/{patient_id}", status_code=204)
def delete_created_profile(patient_id: UUID, caregiver: User = Depends(require_caregiver),
                           db: Session = Depends(get_db)):
    """FIX-06 (D-26): deletes ONE profile the caregiver created, without deleting the caregiver's account.
    Its files, links, reminders, face backups and paired sessions go with it (Figure 4.20, Removed)."""
    link = _creator_link(db, caregiver, patient_id)
    storage = get_storage()
    for key in db.scalars(select(WalletRecord.file_key).where(
            WalletRecord.patient_id == patient_id, WalletRecord.file_key.is_not(None))):
        storage.delete(key)
    audit.record(db, caregiver.account_id, "profile.remove", f"patient:{patient_id}:link:{link.link_id}")
    db.execute(delete(User).where(User.account_id == patient_id))  # database cascade removes the rest
    db.commit()
    return Response(status_code=204)


def _creator_link(db: Session, caregiver: User, patient_id: UUID) -> CaregiverLink:
    if not can_manage_patient(db, caregiver, patient_id):
        raise api_error(403, "access_denied", "You do not have access to this information.")
    return db.scalar(select(CaregiverLink).where(
        CaregiverLink.patient_id == patient_id, CaregiverLink.caregiver_id == caregiver.account_id,
        CaregiverLink.arrangement == Arrangement.CaregiverCreated, CaregiverLink.status == LinkStatus.Active))


@router.post("/pairing-codes", response_model=PairingCodeOut, status_code=201)
def create_pairing_code(body: PairingCodeIn, caregiver: User = Depends(require_caregiver),
                        db: Session = Depends(get_db)):
    link = _creator_link(db, caregiver, body.patient_id)
    for old in db.scalars(select(PairingCode).where(
            PairingCode.link_id == link.link_id, PairingCode.used.is_(False))):
        old.used = True  # only the newest code works
    code = new_pairing_code()
    expires = utcnow() + timedelta(minutes=settings.pairing_code_minutes)
    db.add(PairingCode(link_id=link.link_id, code=hash_code(code), expires_at=expires, used=False))
    db.commit()
    return PairingCodeOut(code=code, expires_at=expires)  # shown once: the app draws it as a QR code too


@router.post("/pairings", response_model=PairingOut, dependencies=[Depends(rate_limit("pairing", 10, 600))])
def pair_phone(body: PairingIn, db: Session = Depends(get_db)):
    """The patient's phone signs in to the profile WITHOUT a password, using the one-time code."""
    code = body.code.strip().upper().replace("-", "").replace(" ", "")
    row = db.scalar(select(PairingCode).where(
        PairingCode.code == hash_code(code), PairingCode.used.is_(False), PairingCode.expires_at > utcnow()))
    if row is None:
        raise api_error(400, "invalid_code", "The code is wrong or has expired.")
    row.used = True
    link = db.get(CaregiverLink, row.link_id)
    patient = db.get(User, link.patient_id)
    session = issue_session(db, patient, is_paired=True)  # FIX-02: long sliding session, no daily lock-out
    return PairingOut(**session.model_dump(), features=_features(db, link.link_id))


# ------------------------------------------------------------ UC-04 / UC-05 links
def _expire_if_needed(db: Session, link: CaregiverLink) -> CaregiverLink:
    if link.status == LinkStatus.Pending and link.expires_at and link.expires_at <= utcnow():
        link.status = LinkStatus.Expired
        db.commit()
    return link


def _link_out(db: Session, link: CaregiverLink) -> dict:
    patient, caregiver = db.get(User, link.patient_id), db.get(User, link.caregiver_id)
    perms = db.scalars(select(SectionPermission).where(SectionPermission.link_id == link.link_id)).all()
    setting = db.get(NotificationSetting, link.link_id)
    return {
        "link_id": link.link_id, "status": link.status, "arrangement": link.arrangement,
        "expires_at": link.expires_at,
        "patient": {"account_id": patient.account_id, "name": patient.name},
        "caregiver": {"account_id": caregiver.account_id, "name": caregiver.name, "email": caregiver.email},
        "permissions": [{"section": p.section, "can_view": p.can_view, "can_edit": p.can_edit} for p in perms],
        "notifications_enabled": bool(setting and setting.enabled),
    }


@router.post("/links", status_code=201, dependencies=[Depends(rate_limit("invite", 20, 3600))])
def invite_caregiver(body: LinkCreateIn, patient: User = Depends(require_own_patient_account),
                     db: Session = Depends(get_db)):
    """FR-08: the link starts as Pending and becomes Active only after the caregiver accepts."""
    caregiver = db.scalar(select(User).where(User.email == body.caregiver_email.lower(), User.role == Role.Caregiver))
    if caregiver is None:
        raise api_error(404, "caregiver_not_found", "No caregiver account was found with this email.")
    for existing in db.scalars(select(CaregiverLink).where(
            CaregiverLink.patient_id == patient.account_id, CaregiverLink.caregiver_id == caregiver.account_id,
            CaregiverLink.arrangement == Arrangement.PatientManaged,
            CaregiverLink.status.in_([LinkStatus.Pending, LinkStatus.Active]))):
        if _expire_if_needed(db, existing).status in (LinkStatus.Pending, LinkStatus.Active):
            raise api_error(409, "link_exists", "This caregiver is already invited or linked.")
    link = CaregiverLink(patient_id=patient.account_id, caregiver_id=caregiver.account_id,
                         arrangement=Arrangement.PatientManaged, status=LinkStatus.Pending,
                         expires_at=utcnow() + timedelta(days=settings.link_expiry_days))
    db.add(link)
    db.flush()
    db.add(NotificationSetting(link_id=link.link_id, enabled=True))
    db.commit()
    push.send_to_accounts(db, [caregiver.account_id], "Elderly", "You have a new invitation.", {"type": "invitation"})
    return _link_out(db, link)


@router.get("/links")
def list_links(user: User = Depends(get_current_user), db: Session = Depends(get_db)):
    """Patient: their caregivers and permissions (FR-10). Caregiver: invitations and active links."""
    column = CaregiverLink.patient_id if user.role == Role.Patient else CaregiverLink.caregiver_id
    links = db.scalars(select(CaregiverLink).where(
        column == user.account_id, CaregiverLink.arrangement == Arrangement.PatientManaged,
        CaregiverLink.status.in_([LinkStatus.Pending, LinkStatus.Active, LinkStatus.Expired]))).all()
    return [_link_out(db, _expire_if_needed(db, ln)) for ln in links]


_TRANSITIONS = {  # (from, to): who may do it
    (LinkStatus.Pending, LinkStatus.Active): "caregiver",
    (LinkStatus.Pending, LinkStatus.Declined): "caregiver",
    (LinkStatus.Pending, LinkStatus.Cancelled): "patient",
    (LinkStatus.Active, LinkStatus.Revoked): "patient",
}


@router.put("/links/{link_id}")
def change_link(link_id: UUID, body: LinkStatusIn, user: User = Depends(get_current_user),
                db: Session = Depends(get_db)):
    link = db.get(CaregiverLink, link_id)
    if link is None or user.account_id not in (link.patient_id, link.caregiver_id) \
            or link.arrangement != Arrangement.PatientManaged:
        raise api_error(404, "not_found", "Link not found.")
    _expire_if_needed(db, link)
    who = "patient" if user.account_id == link.patient_id else "caregiver"
    allowed = _TRANSITIONS.get((LinkStatus(link.status), body.status))
    if allowed is None:
        raise api_error(409, "invalid_transition", f"A {link.status} link cannot become {body.status}.")
    if allowed != who:
        raise api_error(403, "access_denied", "You cannot make this change.")
    link.status = body.status
    if body.status == LinkStatus.Revoked:  # a revocation is a permission change: audit it (FR-42)
        audit.record(db, user.account_id, "link.revoke", f"link:{link.link_id}")
    db.commit()  # takes effect at once: the next request is checked against the new status
    return _link_out(db, link)


@router.put("/links/{link_id}/permissions")
def set_permissions(link_id: UUID, body: PermissionsIn, patient: User = Depends(require_own_patient_account),
                    db: Session = Depends(get_db)):
    """FR-09: View and Edit are separate, per Wallet section. Each real change is audited."""
    link = db.get(CaregiverLink, link_id)
    if link is None or link.patient_id != patient.account_id or link.arrangement != Arrangement.PatientManaged:
        raise api_error(404, "not_found", "Link not found.")
    if link.status != LinkStatus.Active:
        raise api_error(409, "link_not_active", "Permissions can be set only after the caregiver accepts.")
    for item in body.permissions:
        row = db.scalar(select(SectionPermission).where(
            SectionPermission.link_id == link_id, SectionPermission.section == item.section))
        if row is None:
            row = SectionPermission(link_id=link_id, section=item.section, can_view=False, can_edit=False)
            db.add(row)
        if (row.can_view, row.can_edit) != (item.can_view, item.can_edit):
            row.can_view, row.can_edit = item.can_view, item.can_edit
            audit.record(db, patient.account_id, "permission.update", f"link:{link_id}:{item.section}")
    db.commit()
    return _link_out(db, link)


# ------------------------------------------------------------ UC-11 / UC-12
@router.put("/notification-settings")
def set_notification_settings(body: NotificationSettingsIn, caregiver: User = Depends(require_caregiver),
                              db: Session = Depends(get_db)):
    link = db.get(CaregiverLink, body.link_id)
    if link is None or link.caregiver_id != caregiver.account_id or link.status != LinkStatus.Active:
        raise api_error(404, "not_found", "Link not found.")
    setting = db.get(NotificationSetting, link.link_id)
    if setting is None:
        db.add(NotificationSetting(link_id=link.link_id, enabled=body.enabled))
    else:
        setting.enabled = body.enabled
    db.commit()
    return {"link_id": link.link_id, "enabled": body.enabled}


@router.get("/notifications")
def list_notifications(caregiver: User = Depends(require_caregiver), db: Session = Depends(get_db)):
    """The in-app list. Entries for patients the caregiver can no longer see are hidden (FR-12)."""
    authorized_link = exists(
        select(1)
        .select_from(CaregiverLink)
        .outerjoin(
            SectionPermission,
            and_(
                SectionPermission.link_id == CaregiverLink.link_id,
                SectionPermission.section == WalletSection.MyMedicines,
            ),
        )
        .where(
            CaregiverLink.caregiver_id == caregiver.account_id,
            CaregiverLink.patient_id == MedicineRecord.patient_id,
            CaregiverLink.status == LinkStatus.Active,
            or_(
                CaregiverLink.arrangement == Arrangement.CaregiverCreated,
                SectionPermission.can_view.is_(True),
            ),
        )
    )
    rows = db.execute(
        select(CaregiverNotification, ScheduledDose, MedicineRecord.patient_id)
        .join(ScheduledDose, ScheduledDose.dose_id == CaregiverNotification.dose_id)
        .join(ReminderSchedule, ReminderSchedule.schedule_id == ScheduledDose.schedule_id)
        .join(MedicineRecord, MedicineRecord.medicine_id == ReminderSchedule.medicine_id)
        .where(
            CaregiverNotification.caregiver_id == caregiver.account_id,
            MedicineRecord.patient_id != caregiver.account_id,
            authorized_link,
        )
        .order_by(CaregiverNotification.created_at.desc())
        .limit(100)
    ).all()
    return [
        {
            "notification_id": n.notification_id,
            "text": n.text,
            "created_at": n.created_at,
            "patient_id": patient_id,
            "dose_id": dose.dose_id,
            "status": dose.response,
            "late": dose.late,
        }
        for n, dose, patient_id in rows
    ]


@router.get("/patients")
def list_patients(caregiver: User = Depends(require_caregiver), db: Session = Depends(get_db)):
    """UC-12: patients with an Active link, and the profiles this caregiver created."""
    links = db.scalars(select(CaregiverLink).where(
        CaregiverLink.caregiver_id == caregiver.account_id, CaregiverLink.status == LinkStatus.Active)).all()
    out = []
    for link in links:
        patient = db.get(User, link.patient_id)
        created = link.arrangement == Arrangement.CaregiverCreated
        if created:
            perms = [{"section": s.value, "can_view": True, "can_edit": True} for s in WalletSection]
        else:
            perms = [{"section": p.section, "can_view": p.can_view, "can_edit": p.can_edit}
                     for p in db.scalars(select(SectionPermission).where(SectionPermission.link_id == link.link_id))]
        out.append({"patient_id": patient.account_id, "name": patient.name, "arrangement": link.arrangement,
                    "link_id": link.link_id, "permissions": perms,
                    "features": _features(db, link.link_id) if created else None})
    return out

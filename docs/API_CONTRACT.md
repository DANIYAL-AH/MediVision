# API contract (frozen from `app.openapi()`, Phase 9)

Paths are fixed by the Design Document sequence diagrams (Figures 4.23 to 4.37) except routes marked *proposed* in `docs/DECISIONS.md` (`D-21`). Do not rename routes without approval.

- **OpenAPI export:** [`docs/openapi.json`](openapi.json) (`Elderly API` `1.0.0`: **51** operations across **42** paths and **47** schemas).
- **Production docs guard:** `/docs` and `/openapi.json` return `404` when `ENV=prod`.
- **Standard error format:** `{"detail": {"code": "...", "message": "..."}}` (`validation_error` also includes `fields`).
- **Auth:** `Authorization: Bearer <access token>` unless noted (public: `POST /accounts`, `POST /sessions`, `POST /sessions/refresh`, `POST /password-resets`, `PUT /password-resets`, `POST /pairings`, `GET /health`).

Total routes: 51

| Method | Path | Router file | Function | Purpose |
|---|---|---|---|---|
| POST | `/accounts` | `account.py` | `register` | FR-01, FR-02: the role (Patient or Caregiver) is chosen at registration. |
| GET | `/deletion-requests` | `account.py` | `list_deletion_requests` |  |
| POST | `/deletion-requests` | `account.py` | `request_deletion` |  |
| PUT | `/deletion-requests/{request_id}` | `account.py` | `update_deletion_request` |  |
| PUT | `/device-tokens` | `account.py` | `register_device_token` | PROPOSED (D-16): the app sends its FCM token after sign-in. |
| PUT | `/display-settings` | `account.py` | `set_display_settings` | FR-38, FR-39: a copy is stored so the settings follow the user to another phone. |
| POST | `/password-resets` | `account.py` | `request_reset` |  |
| PUT | `/password-resets` | `account.py` | `confirm_reset` |  |
| GET | `/profile` | `account.py` | `get_profile` |  |
| PUT | `/profile` | `account.py` | `update_profile` | FR-05: a patient updates their own profile. |
| DELETE | `/sessions` | `account.py` | `sign_out` | FIX-02: the session ends immediately; its access and refresh tokens stop working. |
| POST | `/sessions` | `account.py` | `sign_in` |  |
| POST | `/sessions/refresh` | `account.py` | `refresh_session` | FIX-02: swaps a refresh token for a new access token AND a new refresh token (the old one stops working). |
| GET | `/links` | `caregiver.py` | `list_links` | Patient: their caregivers and permissions (FR-10). Caregiver: invitations and active links. |
| POST | `/links` | `caregiver.py` | `invite_caregiver` | FR-08: the link starts as Pending and becomes Active only after the caregiver accepts. |
| PUT | `/links/{link_id}` | `caregiver.py` | `change_link` |  |
| PUT | `/links/{link_id}/permissions` | `caregiver.py` | `set_permissions` | FR-09: View and Edit are separate, per Wallet section. Each real change is audited. |
| PUT | `/notification-settings` | `caregiver.py` | `set_notification_settings` |  |
| GET | `/notifications` | `caregiver.py` | `list_notifications` | The in-app list. Entries for patients the caregiver can no longer see are hidden (FR-12). |
| POST | `/pairing-codes` | `caregiver.py` | `create_pairing_code` |  |
| POST | `/pairings` | `caregiver.py` | `pair_phone` | The patient's phone signs in to the profile WITHOUT a password, using the one-time code. |
| POST | `/patient-profiles` | `caregiver.py` | `create_patient_profile` | FR-06, FR-07: no email and no password; the patient's phone is paired with a one-time code. |
| DELETE | `/patient-profiles/{patient_id}` | `caregiver.py` | `delete_created_profile` | FIX-06 (D-26): deletes ONE profile the caregiver created, without deleting the caregiver's account. |
| PUT | `/patient-profiles/{patient_id}/features` | `caregiver.py` | `update_features` | PROPOSED (D-06): the creator can change the selected features later. |
| GET | `/patients` | `caregiver.py` | `list_patients` | UC-12: patients with an Active link, and the profiles this caregiver created. |
| PUT | `/patients/{patient_id}/profile` | `caregiver.py` | `update_created_profile` | FR-30: the creator manages the profile details. PROPOSED route (D-07). |
| PUT | `/patients/{patient_id}/wallet/PrescriptionImages` | `wallet.py` | `upload_for` |  |
| DELETE | `/patients/{patient_id}/wallet/PrescriptionImages/{record_id}` | `wallet.py` | `remove_for` |  |
| GET | `/patients/{patient_id}/wallet/PrescriptionImages/{record_id}/file` | `wallet.py` | `download_for` |  |
| GET | `/patients/{patient_id}/wallet/{section}` | `wallet.py` | `list_for` |  |
| PUT | `/patients/{patient_id}/wallet/{section}` | `wallet.py` | `put_for` |  |
| PUT | `/wallet/PrescriptionImages` | `wallet.py` | `upload_own` |  |
| DELETE | `/wallet/PrescriptionImages/{record_id}` | `wallet.py` | `remove_own` |  |
| GET | `/wallet/PrescriptionImages/{record_id}/file` | `wallet.py` | `download_own` |  |
| GET | `/wallet/{section}` | `wallet.py` | `list_own` |  |
| PUT | `/wallet/{section}` | `wallet.py` | `put_own` |  |
| GET | `/doses` | `medicine.py` | `list_doses` | PROPOSED (D-12): the phone needs dose ids to answer reminders and to sync offline answers. |
| POST | `/doses/{dose_id}/status` | `medicine.py` | `record_dose_status` | UC-10 / FR-26, FR-27, FR-31: the phone sends a response, live or when it syncs after being offline. |
| POST | `/medicines` | `medicine.py` | `add_medicine_manually` | UC-08: a manual entry is saved as Confirmed (DD-13) and audited (FR-42). |
| GET | `/medicines/{medicine_id}` | `medicine.py` | `get_medicine` |  |
| PUT | `/medicines/{medicine_id}` | `medicine.py` | `update_medicine` | Correcting OCR text, or editing a medicine. PROPOSED route (D-21): the diagrams show 'correct(fields)' |
| PUT | `/medicines/{medicine_id}/confirm` | `medicine.py` | `confirm_medicine` | FR-23: only an authorised person can confirm. Unclear (empty) text cannot be confirmed. |
| POST | `/medicines/{medicine_id}/schedule` | `medicine.py` | `set_schedule` | FR-24: reminder times and repeat, only for a Confirmed record (DD-04). |
| GET | `/patients/{patient_id}/doses` | `medicine.py` | `list_patient_doses` | FIX-09 (D-21): a caregiver with View on My Medicines (or the creator) reads the scheduled doses (UC-12). |
| POST | `/ocr` | `ocr.py` | `read_prescription` |  |
| GET | `/enrolments` | `face.py` | `list_enrolments` |  |
| POST | `/enrolments` | `face.py` | `create_enrolment` | Consent comes FIRST (FR-33): without it nothing is stored and no photo may be taken. |
| DELETE | `/enrolments/{enrolment_id}` | `face.py` | `remove_enrolment` | FR-36: deletes the enrolment and the backup signature. Safe to repeat: the phone may replay it. |
| POST | `/enrolments/{enrolment_id}/face` | `face.py` | `upload_face` | Creates the signature, keeps an encrypted backup and DISCARDS the photo (DD-07, SEC-05). |
| GET | `/enrolments/{enrolment_id}/signature` | `face.py` | `restore_signature` | PROPOSED (D-17): lets a new or paired phone download signatures from the protected backup (UC-14). |
| GET | `/health` | `main.py` | `health` |  |

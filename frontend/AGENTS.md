# AGENTS.md: Elderly Flutter Frontend (`frontend/`, package `medi_vision`)

These rules are locked from `docs/DESIGN_DOCUMENT.txt`, `docs/DECISIONS.md`, `docs/API_CONTRACT.md`, `docs/FLUTTER_HANDOFF.md`, and `docs/openapi.json`. Follow all of them in every frontend phase.

## 1. One App, Role & Feature Gating
- Build **one** Flutter app (`Elderly`, package `medi_vision`).
- Screens and navigation depend on the signed-in user's role (`Patient` or `Caregiver`).
- For a caregiver-created patient phone (`CaregiverCreated` profile), screens and actions also depend on live `user.features` (`PersonalHealthWallet`, `MedicineReminders`, `FaceRecognition`) fetched from `GET /profile` (including on app resume/foreground). Hide or disable any module whose flag is `false`.

## 2. API Contract & Base URL
- Call the existing frozen FastAPI backend only (`docs/API_CONTRACT.md` and `docs/openapi.json`). **Never** invent routes or rename endpoints.
- Base URL comes from `--dart-define=API_BASE_URL=...`:
  - Android emulator default: `http://10.0.2.2:8000`
  - iOS simulator and desktop default: `http://127.0.0.1:8000`
- Use `Content-Type: application/json` for all requests except:
  - Multipart image uploads: `POST /ocr`, `PUT /wallet/PrescriptionImages`, `PUT /patients/{patient_id}/wallet/PrescriptionImages`, `POST /enrolments/{enrolment_id}/face`
  - Binary image downloads: `GET /wallet/PrescriptionImages/{record_id}/file`, `GET /patients/{patient_id}/wallet/PrescriptionImages/{record_id}/file`

## 3. Error Format
- Backend errors follow `{"detail": {"code": "...", "message": "..."}}`.
- Pydantic `422 validation_error` responses also include `detail.fields` (`[{"field": "...", "message": "..."}]`).
- Always display `message` (and relevant field errors when present) clearly to the user.

## 4. Token Storage & Single-Flight Refresh
- Store `access_token` and `refresh_token` **only** in `flutter_secure_storage` (Android Keystore / iOS Keychain).
- **Never** store tokens in `SharedPreferences`, plain SQLite, logs, or crash reports.
- Refresh is **single-flight**:
  1. On `401` (not on login `401 invalid_credentials`), acquire the single-flight refresh lock.
  2. Call `POST /sessions/refresh` with `{"refresh_token": storedRefreshToken}` and **no** `Authorization` header.
  3. On `200 OK`, **write the new `refresh_token` and `access_token` to `flutter_secure_storage` BEFORE** releasing the lock or retrying any queued request.
  4. If `POST /sessions/refresh` returns `401 invalid_token` (or `not_authenticated`), clear local tokens and navigate to sign-in.

## 5. Timezones & Status Words
- All API timestamps are timezone-aware UTC ISO-8601. Display times in the user's timezone, default `Asia/Karachi`.
- Status words must stay exact across every screen:
  - `Unreviewed`
  - `Confirmed`
  - `Taken`
  - `Skipped`
  - `Not Confirmed`
  - `possible match`
  - `Not Recognised`
  - `Unable to Recognise`

## 6. Safety, Scope & Privacy Boundaries
- **Never** add diagnosis, prescribing, dose-change advice, low-stock alerts, appointment notifications, fall detection, or a voice assistant.
- **Face recognition runs only on the phone.** It must **never** sign the user in and **never** open health records. Consent must be recorded before any face photo is captured.
- Reminders may be scheduled **only** for `Confirmed` medicines (never `Unreviewed`).

## 7. Accessibility & Layout
- `text_size` is an integer percent from `100` to `200` (applied via text scaling).
- High-contrast theme (`high_contrast`) is required alongside the normal theme (at least 4.5:1 contrast).
- Every layout must remain readable and usable at `200%` text size without clipping or hiding essential controls.

# Flutter Developer Hand-off Guide

Contract source of truth: [`docs/API_CONTRACT.md`](API_CONTRACT.md) and [`docs/openapi.json`](openapi.json) (`51` operations, `42` paths, `47` schemas).

---

## 1. Base URLs per Environment

| Environment | Base URL | Notes |
|---|---|---|
| **Local — Android Emulator** | `http://10.0.2.2:8000` | `10.0.2.2` maps to host `127.0.0.1` (`uvicorn app.main:app --reload`) |
| **Local — iOS Simulator / Desktop** | `http://127.0.0.1:8000` | Direct loopback |
| **Local — Physical Phone (same Wi-Fi)** | `http://<HOST_LAN_IP>:8000` | Start Uvicorn with `--host 0.0.0.0 --port 8000` |
| **Production (HTTPS via Caddy)** | `https://<DOMAIN>` | TLS 1.2/1.3 via Caddy; `/docs` and `/openapi.json` return `404` (`ENV=prod`) |

- All endpoints use JSON (`Content-Type: application/json`), except multipart uploads (`POST /ocr`, `PUT /wallet/PrescriptionImages`, `PUT /patients/{patient_id}/wallet/PrescriptionImages`, `POST /enrolments/{enrolment_id}/face`) and binary image downloads (`GET .../PrescriptionImages/{record_id}/file`).
- All timestamps sent and returned by the API are **timezone-aware UTC ISO-8601** (e.g., `2026-12-05T08:05:00Z`).

---

## 2. Token Storage

Store `access_token` and `refresh_token` **only** in platform-encrypted secure storage (`flutter_secure_storage` using Android Keystore / iOS Keychain). Never store tokens in `SharedPreferences`, plain SQLite, logs, or crash reports.

- **Access token TTL:** `60` minutes (`expires_in: 3600` seconds; JWT carrying `sub` + `sid`).
- **Refresh token TTL:**
  - Standard Patient / Caregiver sign-in (`POST /sessions`): `30` days.
  - Caregiver-created paired patient phone (`POST /pairings`): `365` days **sliding window** (reset to `+365` days on every successful `POST /sessions/refresh`).
- **Sign out (`DELETE /sessions`):** Revokes the session on the backend immediately; clear both tokens locally even if the network call fails.

---

## 3. Refresh Interceptor Flow ("Save the New Refresh Token First")

Refresh tokens are **single-use and rotated** on every `POST /sessions/refresh` call (`D-03`, `FIX-02`). Replaying an already-rotated `refresh_token` immediately returns `401 invalid_token`.

Implement a **single-flight mutex / lock** in your HTTP client (`dio` `QueuedInterceptor` or equivalent) so concurrent `401` responses share **one** refresh call:

1. Request fails with HTTP `401` (`not_authenticated` or `invalid_token`).
2. Acquire the refresh lock. If another request already refreshed the token while waiting, retry with the newly saved `access_token`.
3. Call `POST /sessions/refresh` with `{"refresh_token": storedRefreshToken}` (do **not** attach the expired `Authorization` header).
4. On `200 OK` (`TokenOut`):
   - **CRITICAL RULE: Save the new `refresh_token` (and `access_token`) to `flutter_secure_storage` FIRST** (`await storage.write(...)`) **before** releasing the lock or retrying any queued request. If the app crashes or a second request fires before persisting the new `refresh_token`, the old token is already invalidated and the user would be forced to sign in again.
5. Retry the original failed request once with `Authorization: Bearer <new_access_token>`.
6. If `POST /sessions/refresh` itself fails with `401 invalid_token`, clear local tokens and navigate to sign-in (or re-pairing screen for a caregiver-created profile).

---

## 4. Standard Error Format & Complete Error Code Catalog

Every API error uses:

```json
{
  "detail": {
    "code": "access_denied",
    "message": "You do not have access to this information."
  }
}
```

For Pydantic request validation errors (`422 validation_error`), `detail` also includes `fields`:

```json
{
  "detail": {
    "code": "validation_error",
    "message": "Some details are not valid.",
    "fields": [
      {"field": "password", "message": "Value error, Password must have at least 8 characters"}
    ]
  }
}
```

*(Note: `GET /health` returns `503 {"status": "error", "database": "unavailable"}` when the database is unreachable.)*

### Complete Error Code Catalog (Verified from `app/`)

| HTTP | `detail.code` | Where Returned / Meaning |
|---|---|---|
| `400` | `invalid_code` | `PUT /password-resets`, `POST /pairings` — wrong or expired 6-digit reset / 8-char pairing code |
| `400` | `wrong_route` | `PUT /wallet/MyMedicines` (or `PrescriptionImages`) — use `/medicines` or the upload route |
| `401` | `not_authenticated` | Missing `Authorization: Bearer ...` header |
| `401` | `invalid_token` | Expired/invalid JWT, revoked/expired session, or replayed/expired refresh token |
| `401` | `invalid_credentials` | `POST /sessions` — wrong email or password |
| `403` | `access_denied` | Permission check denied (`permission.py`), non-creator caregiver, or feature disabled |
| `403` | `caregiver_only` | Patient calling a Caregiver-only route (`POST /patient-profiles`, `GET /patients`, `GET /notifications`, etc.) |
| `403` | `patient_account_only` | Caregiver or passwordless paired phone calling own-patient routes (`PUT /profile`, `/links`, `/links/{id}/permissions`) |
| `403` | `patient_only` | Caregiver calling `GET /doses` (use `GET /patients/{patient_id}/doses`) |
| `403` | `account_only` | Passwordless caregiver-created phone calling `POST /deletion-requests` |
| `404` | `not_found` | Missing wallet record/file, link, deletion request, or face signature backup |
| `404` | `caregiver_not_found` | `POST /links` — no Caregiver account exists for `caregiver_email` |
| `409` | `email_taken` | `POST /accounts` — email already registered (case-insensitive) |
| `409` | `link_exists` | `POST /links` — `Pending` or `Active` link already exists for this caregiver & patient |
| `409` | `invalid_transition` | `PUT /links/{link_id}` — disallowed status transition in `_TRANSITIONS` |
| `409` | `link_not_active` | `PUT /links/{link_id}/permissions` — link must be `Active` first |
| `409` | `not_confirmed` | `POST /medicines/{id}/schedule` — OCR medicine is still `Unreviewed` (`FR-24`, `SEC-08`) |
| `409` | `too_early` | `POST /doses/{dose_id}/status` — `responded_at` is >15 minutes before `scheduled_time` (`D-13`) |
| `409` | `too_late` | `POST /doses/{dose_id}/status` — `responded_at` is at or after the next dose's `scheduled_time` |
| `409` | `already_requested` | `POST /deletion-requests` — a `Scheduled` deletion request already exists |
| `409` | `cannot_cancel` | `PUT /deletion-requests/{id}` — request is no longer `Scheduled` or 7-day grace window elapsed |
| `413` | `too_large` | `PUT /wallet/{section}` — serialized `details` > 8000 chars |
| `413` | `file_too_large` | Image upload exceeds `MAX_UPLOAD_MB` (`10` MB default) |
| `422` | `validation_error` | Pydantic request/parameter validation error (`detail.fields` included) |
| `422` | `invalid_timezone` | `PUT /profile`, `PUT /patients/{id}/profile` — unknown IANA timezone name |
| `422` | `invalid_status` | `PUT /deletion-requests/{id}` — status other than `Cancelled` |
| `422` | `patient_required` | Caregiver calling `POST /medicines` or `POST /ocr` without `patient_id` |
| `422` | `name_required` | Blank medicine name on `POST /medicines` or `PUT /medicines/{id}/confirm` |
| `422` | `future_time` | `POST /doses/{dose_id}/status` — `responded_at` > 5 minutes in the future |
| `422` | `window_open` | `POST /doses/{dose_id}/status` — client sent `NotConfirmed` before the 60-minute window closed |
| `422` | `missing_field` | `PUT /wallet/{section}` — missing required field (`description`, `date_time`, `details`, `emergency_contact`) |
| `422` | `empty_file` | Image upload with `0` bytes |
| `422` | `invalid_image` | Image upload that is not a valid JPEG or PNG |
| `422` | `consent_required` | `POST /enrolments` — `consent_given` is `false` (`FR-33`) |
| `422` | `no_usable_face` | `POST /enrolments/{id}/face` — no clear face detected in uploaded photo |
| `429` | `too_many_requests` | Rate limit exceeded (`/accounts`, `/sessions`, `/sessions/refresh`, `/password-resets`, `/pairings`, `/links`) |
| `503` | `ocr_unavailable` | `POST /ocr` — OCR engine raised an error; prompt user for manual entry (`POST /medicines`) |
| `503` | `encryption_unavailable` | `POST /enrolments/{id}/face` or `GET /enrolments/{id}/signature` — `FACE_BACKUP_KEY` missing or decryption failed |
| `*` | `error` | Fallback wrapper in `app/core/errors.py` for framework HTTP errors (e.g., `404` unknown path, `405`) |

---

## 5. Offline Dose Answers & Sync Rules (`UC-10`, `D-13`, `D-25`, `SEC-09`)

1. Fetch upcoming/recent doses via `GET /doses?days=2` (range clamped `1..14`, includes `-1` day to `+days`) and cache them in local SQLite to schedule local reminders (`INT-03`).
2. When the patient taps **Taken** or **Skipped** (online or offline), record the exact local timestamp **converted to timezone-aware UTC ISO-8601** as `responded_at` in the local queue.
3. On sync, send `POST /doses/{dose_id}/status`:
   ```json
   {
     "response": "Taken",
     "responded_at": "2026-12-05T08:12:00Z"
   }
   ```
4. **Backend time-window rules:**
   - **Too early (`409 too_early`):** `responded_at < scheduled_time - 15 minutes` (`early_dose_grace_minutes`). Do not retry as valid; show `"This dose is not due yet."`
   - **Too late (`409 too_late`):** `responded_at >= next_dose_time` for that schedule. Discard queued answer from pending sync and refresh `GET /doses`.
   - **Late flag (`late: true`):** If `responded_at > scheduled_time + 60 minutes` (and still before the next dose), the backend keeps the real answer and sets `late: true`.
   - **Overrides `NotConfirmed` (`D-13`, `D-25`):** Even if the 60-minute worker (`not_confirmed_job`) already marked the dose `NotConfirmed`, a valid offline `Taken`/`Skipped` response with an earlier/valid `responded_at` overwrites `NotConfirmed`. `NotConfirmed` **never** overwrites `Taken` or `Skipped`.
   - **Idempotent replay:** Sending `Taken`/`Skipped` when the dose is already `Taken` or `Skipped` returns `200` with the current `DoseOut` (safe for offline retry loops).
   - **Future timestamp (`422 future_time`):** `responded_at > server_now + 5 minutes` is rejected.

---

## 6. FCM Push Message Types (`INT-05`, `D-16`, `PR-02`, `SEC-11`)

Register the device token immediately after `POST /sessions`, `POST /pairings`, and token refresh (`FirebaseMessaging.onTokenRefresh`) via `PUT /device-tokens`:
```json
{"token": "<fcm_token>", "platform": "android"}
```

| `data["type"]` | Target App | Visible Notification? | Action in Flutter App |
|---|---|---|---|
| `dose_update` | Caregiver | Yes (`"Elderly"` / `"You have a new dose update."`) | Fetch `GET /notifications` and refresh `GET /patients/{patient_id}/doses` |
| `invitation` | Caregiver | Yes (`"Elderly"` / `"You have a new invitation."`) | Fetch `GET /links` to display pending invitation |
| `schedule_sync` | Patient | **No (silent data-only)** | Includes `data["medicine_id"]`; fetch `GET /doses`, refresh `GET /medicines/{medicine_id}`, reschedule local notifications |

Push notifications intentionally contain **no** patient name, medicine name, or dose status (`PR-02`, `SEC-11`).

---

## 7. Paired-Phone Refresh Flows (`CaregiverCreated` Profiles)

1. **Live feature flags (`FIX-04`, `D-06`):**
   - Call `GET /profile` on app resume / foreground.
   - Read `user.features`: `{"PersonalHealthWallet": bool, "MedicineReminders": bool, "FaceRecognition": bool}`.
   - Hide/disable any module whose flag is `false` (the backend enforces `403` on disabled features).
2. **Face enrolments & signatures (`FIX-01`, `D-17`, `UC-14`):**
   - When `user.features["FaceRecognition"] == true`, call `GET /enrolments` to get the current list of completed enrolments (`enrolment_id`, `name`, `relationship_or_role`, `consent_time`).
   - Download each missing `128`-float vector via `GET /enrolments/{enrolment_id}/signature` (`{"enrolment_id": "...", "signature": [float, ...]}`) into local SQLite, and delete any local signature whose `enrolment_id` no longer appears in `GET /enrolments` (`FR-36`, `SEC-06`).
   - Paired phones are **read-only** for faces (`POST /enrolments`, `POST /enrolments/{id}/face`, `DELETE /enrolments/{id}` return `403`).
   - **Critical parity rule:** On-phone recognition (`UC-14`) must use the **exact same** face model, `112x112` RGB alignment, `(x - 127.5) / 128.0` normalization, and L2-normalization as the backend ([`docs/FACE_ENGINE.md`](FACE_ENGINE.md)). While `FACE_ENGINE=stub`, signatures are SHA-512 test vectors (demo only).

---

## 8. Endpoint Matrix by App Role (`ACD-05`)

### Shared (Patient & Caregiver)
- Auth & sessions: `POST /accounts`, `POST /sessions`, `POST /sessions/refresh`, `DELETE /sessions`, `POST /password-resets`, `PUT /password-resets`
- Profile, display, push & deletion: `GET /profile`, `PUT /display-settings`, `PUT /device-tokens`, `GET /deletion-requests`, `POST /deletion-requests`, `PUT /deletion-requests/{request_id}`, `GET /health` *(note: `POST /deletion-requests` returns `403 account_only` for passwordless paired phones)*

### Patient App (`PatientManaged` & Paired `CaregiverCreated` Phone)
- Own profile (`PatientManaged` only): `PUT /profile`
- Caregiver links (`PatientManaged` only): `POST /links`, `GET /links`, `PUT /links/{link_id}` (`Cancelled`/`Revoked`), `PUT /links/{link_id}/permissions`
- Own Wallet & Medicines (gated by `PersonalHealthWallet` on paired phone): `GET/PUT /wallet/{section}`, `PUT/DELETE /wallet/PrescriptionImages*`, `GET /wallet/PrescriptionImages/{record_id}/file`, `POST /medicines`, `GET/PUT /medicines/{medicine_id}`, `PUT /medicines/{medicine_id}/confirm`, `POST /medicines/{medicine_id}/schedule`, `POST /ocr`
- Dose reminders & offline sync (gated by `MedicineReminders` on paired phone): `GET /doses`, `POST /doses/{dose_id}/status`
- Face enrolments:
  - `PatientManaged`: full access (`GET/POST /enrolments`, `POST /enrolments/{id}/face`, `GET /enrolments/{id}/signature`, `DELETE /enrolments/{id}`)
  - `CaregiverCreated` paired phone (gated by `FaceRecognition`): read-only (`GET /enrolments`, `GET /enrolments/{id}/signature`)

### Caregiver App
- Links & invitations: `GET /links`, `PUT /links/{link_id}` (`Active`/`Declined`)
- Caregiver-created patient profiles: `POST /patient-profiles`, `PUT /patient-profiles/{patient_id}/features`, `PUT /patients/{patient_id}/profile`, `DELETE /patient-profiles/{patient_id}`, `POST /pairing-codes` *(paired phone calls public `POST /pairings`)*
- Patient data (`GET /patients` lists linked + created patients):
  - Wallet & Medicines (requires `Active` link + section View/Edit, or creator): `GET/PUT /patients/{patient_id}/wallet/{section}`, `PUT/DELETE /patients/{patient_id}/wallet/PrescriptionImages*`, `GET /patients/{patient_id}/wallet/PrescriptionImages/{record_id}/file`, `POST /medicines` (with `patient_id`), `GET/PUT /medicines/{medicine_id}`, `PUT /medicines/{medicine_id}/confirm`, `POST /medicines/{medicine_id}/schedule`, `POST /ocr` (with `patient_id`)
  - Dose history (`MyMedicines` View or creator): `GET /patients/{patient_id}/doses`
  - Notifications: `PUT /notification-settings`, `GET /notifications`
  - Face enrolments (`CaregiverCreated` creator **only**; denied on `PatientManaged` accounts): `GET/POST /enrolments`, `POST /enrolments/{id}/face`, `GET /enrolments/{id}/signature`, `DELETE /enrolments/{id}`

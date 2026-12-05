# Phase 8 Report: Account Deletion, Audit Retention, and Security Review (UC-15)

**Branch:** `feature/phase-0-1` (base commit `9575064 Complete Phases 2 through 5`, with preserved uncommitted Phase 6 & Phase 7 changes)  
**Date:** 2026-12-05

## Done

1. **Deletion & Audit-Retention Code Review (`UC-15`, `FR-42`, `FR-43`, `PR-04`, `D-15`):**
   - Verified `app/routers/account.py` (`POST /deletion-requests`, `GET /deletion-requests`, `PUT /deletion-requests/{request_id}`), `app/services/deletion.py` (`execute_deletion`, `process_due_deletions`, `purge_old_audit_entries`), `app/worker.py` (`deletions_job`, `audit_purge_job`), and `app/models.py` (`DeletionRequest`, `AuditEntry`, cascade rules).
   - Confirmed no Phase 8 source bugs existed; left `app/services/deletion.py`, `app/routers/account.py`, `app/worker.py`, `app/routers/medicine.py`, `app/services/permission.py`, `app/services/storage.py`, `app/core/config.py`, `app/models.py`, and all Phase 6 & Phase 7 files untouched.
   - Skipped optional DB CHECK constraints and partial unique indexes (`Section 6.7`) per approval; no schema changes or Alembic migrations were created.

2. **Added Phase 8 Test Suite (`tests/test_deletion_extra.py`):**
   - Added 7 test functions covering:
     - `POST /deletion-requests` duplicate `Scheduled` request rejection (`409 already_requested`), `GET /deletion-requests` ordering/history, and re-requesting after `Cancelled`.
     - Caregiver-created profile paired phone denied `POST /deletion-requests` (`403 account_only`).
     - Cancellation inside the 7-day grace period (keeping account/data even after `scheduled_for` passes), refusal after `scheduled_for` (`409 cannot_cancel`), non-`Cancelled` status rejection (`422 invalid_status`), and cross-user isolation (`404 not_found`).
     - Due deletion via `worker.deletions_job(db)`: deletes `User`, `WalletRecord` + disk files in `STORAGE_DIR`, `MedicineRecord`, `ReminderSchedule`, `ScheduledDose`, `FaceEnrolment` + signature backups, `DeviceToken`, and `UserSession` (revoking existing JWTs and refresh tokens with `401`), while preserving `AuditEntry` rows and the `Completed` `DeletionRequest` row (`D-15`, `PR-04`).
     - Caregiver deletion deleting all `CaregiverCreated` profiles (and their files, face backups, and paired sessions) while preserving independent `PatientManaged` patients, their files, and their sessions (removing only the `CaregiverLink`).
     - `worker.audit_purge_job(db)` deleting `AuditEntry` rows older than 365 days while keeping entries newer than 365 days.
     - `SEC-13` route check (no diagnosis, prescribing, dose-change, or face-recognition endpoints) and secret/error-leak checks (`422 validation_error` never echoes submitted `input`, `/profile` never exposes `password_hash`).

3. **Added Security Checklist & Log/Error Hygiene Audit (`docs/SECURITY_CHECKLIST.md`):**
   - Documented every control `SEC-01` through `SEC-13` with exact enforcing modules/functions and proving tests.
   - Audited all `logging` calls across `app/` and error serializers in `app/core/errors.py` and `app/schemas.py`, confirming zero `print()` calls and no leakage of passwords, tokens, hashes, one-time codes (`prod`), medicine names, or `file_key`s in logs or error payloads.

4. **Verification:**
   - `ruff check app tests` passed (`All checks passed!`).
   - Targeted Phase 8 tests (`11 passed`) and the complete suite (`122 passed`) passed identically on SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Added (Phase 8):**
  - `tests/test_deletion_extra.py` (7 test functions)
  - `docs/SECURITY_CHECKLIST.md`
  - `docs/phase-reports/PHASE_8.md` (this report)
- **Modified in Phase 8:** None (`app/services/deletion.py`, `app/routers/account.py`, `app/worker.py` required no edits).
- **Preserved Untouched (existing uncommitted Phase 6 & Phase 7 work):**
  - Phase 6: `M app/routers/caregiver.py`, `M app/services/push.py`, `?? docs/FCM_SETUP.md`, `?? docs/phase-reports/PHASE_6.md`, `?? tests/test_notifications.py`
  - Phase 7: `M app/routers/face.py`, `M tests/conftest.py`, `?? docs/FACE_ENGINE.md`, `?? docs/phase-reports/PHASE_7.md`, `?? tests/test_face_extra.py`

## Commands Run and Real Results

### 1. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!` (exit `0`)

### 2. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_deletion_extra.py tests/test_faces_and_deletion.py` -> `11 passed, 1 warning in 12.56s` (exit `0`)
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `122 passed, 11 warnings in 114.46s (0:01:54)` (exit `0`)

### 3. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `.\.venv\Scripts\pytest.exe -q tests/test_deletion_extra.py tests/test_faces_and_deletion.py` -> `11 passed, 1 warning in 19.78s` (exit `0`)
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `122 passed, 11 warnings in 180.87s (0:03:00)` (exit `0`)

### 4. Exact Git Status (`git status -sb`)
```text
## feature/phase-0-1...origin/feature/phase-0-1
 M app/routers/caregiver.py
 M app/routers/face.py
 M app/services/push.py
 M tests/conftest.py
?? docs/FACE_ENGINE.md
?? docs/FCM_SETUP.md
?? docs/SECURITY_CHECKLIST.md
?? docs/phase-reports/PHASE_6.md
?? docs/phase-reports/PHASE_7.md
?? docs/phase-reports/PHASE_8.md
?? tests/test_deletion_extra.py
?? tests/test_face_extra.py
?? tests/test_notifications.py
```

## Tests Added

In `tests/test_deletion_extra.py` (7 test functions):
1. `test_duplicate_deletion_request_returns_409_and_get_lists_history`
2. `test_caregiver_created_profile_cannot_request_own_deletion`
3. `test_cancel_deletion_inside_grace_period_and_refused_after_deadline_or_wrong_actor`
4. `test_due_deletion_removes_user_files_face_backups_sessions_and_preserves_audit_and_completed_record`
5. `test_deleting_caregiver_deletes_created_profiles_and_keeps_patient_managed_patients`
6. `test_audit_purge_job_deletes_entries_older_than_365_days_and_keeps_newer`
7. `test_sec13_no_medical_advice_routes_and_errors_never_leak_secrets`

## Security Limitations

1. **Dev/test `FILE_ENCRYPTION_KEY` plaintext fallback (`app/services/storage.py`):** `LocalPrivateStorage` encrypts prescription image files with Fernet when `FILE_ENCRYPTION_KEY` is configured and `app/core/config.py` requires `FILE_ENCRYPTION_KEY` at startup when `ENV=prod`; however, in `ENV=dev` or `ENV=test`, if `FILE_ENCRYPTION_KEY` is blank, `LocalPrivateStorage` writes image bytes unencrypted to disk (left untouched per Phase 8 scope).
2. **In-memory rate-limit and reset-failure counters (`app/core/deps.py`, `app/routers/account.py`):** `_hits` and `_reset_failures` are per-process in-memory structures designed for a single API process.
3. **Optional DB CHECK constraints and partial unique indexes (`Section 6.7`):** Skipped per Phase 8 scope decision; constraints are enforced in application schemas and routers.
4. **Inline ownership/role checks in `app/routers/medicine.py` and `app/routers/account.py`:** Left untouched per Phase 8 scope decision (see `docs/phase-reports/PHASE_5.md`).

## Manual Checks (for the human — Swagger UI & Worker)

1. Start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs`.
2. Register/sign in as a Patient (`POST /accounts`, `POST /sessions`), click **Authorize**, upload a prescription image (`PUT /wallet/PrescriptionImages`), and verify the file exists under `./private_storage/<patient_id>/`.
3. Call `POST /deletion-requests` -> verify `201` with `status: "Scheduled"` and `scheduled_for` 7 days ahead; call `POST /deletion-requests` again -> verify `409 already_requested`.
4. Call `GET /deletion-requests` -> verify the `Scheduled` entry; call `PUT /deletion-requests/{request_id}` with `{"status": "Cancelled"}` -> verify `200` and `status: "Cancelled"`.
5. Submit a new `POST /deletion-requests`, update `deletion_requests.scheduled_for` to the past in the dev PostgreSQL database, and run `.\.venv\Scripts\python.exe -c "from app.core.database import SessionLocal; from app import worker; db = SessionLocal(); worker.deletions_job(db)"`.
6. Verify the user row and `./private_storage/<patient_id>/` file are deleted, `GET /profile` returns `401`, and the `deletion_requests` row remains with `status = 'Completed'`.

## Open Questions

- None for Phase 8. (Phase 9 contract freeze and Flutter hand-off remain next, pending commit/merge decisions for Phases 6–8.)

## Risks

- **File/DB ordering in `execute_deletion` (`app/services/deletion.py`):** `storage.delete(key)` runs before `db.commit()` inside `process_due_deletions`; if a database commit failed unexpectedly after file deletion, deleted disk files could not be rolled back. Low operational risk because `execute_deletion` runs only on due accounts inside the single worker process.

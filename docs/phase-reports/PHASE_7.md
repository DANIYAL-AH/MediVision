# Phase 7 Report: Face Enrolment Backend (UC-13)

**Branch:** `feature/phase-0-1` (base commit `9575064 Complete Phases 2 through 5`, with preserved Phase 6 uncommitted changes)  
**Date:** 2026-12-04

## Done

1. **Phase 7 Design & Code Audit + Encryption Hardening:**
   - Verified `app/routers/face.py` (`POST /enrolments`, `POST /enrolments/{id}/face`, `GET /enrolments`, `GET /enrolments/{id}/signature`, `DELETE /enrolments/{id}`), `app/services/face_engine.py` (`FaceEngine`, `StubFaceEngine`, `OnnxFaceEngine`, `pack`, `unpack`, `get_face_engine`), `app/services/permission.py` (`can_manage_faces`, `can_read_faces`), and `app/worker.py` (`housekeeping_job`) against `UC-13`, `FR-32`–`FR-37`, `DD-07`, `SEC-05`–`SEC-07`, `PR-03`, `Table 4.23`, `Figure 4.35`, and Decision `D-17`.
   - Hardened `app/routers/face.py` to remove the plaintext fallback when `FACE_BACKUP_KEY` is missing (`_fernet is None`):
     - Kept module-level `face._fernet = fernet_for(settings.face_backup_key)` and `app/core/config.py` `ENV=prod` startup validation intact.
     - Added `_require_fernet()` raising `503` (`detail.code = "encryption_unavailable"`) when `_fernet is None`.
     - `upload_face` checks `_require_fernet()` after authorization (`_get`) and before image reading/validation, face-engine processing, database updates, or audit logging.
     - `restore_signature` preserves authorization (`can_read_faces`) and missing-signature (`404 not_found`) checks before decryption, and `_unprotect()` catches `InvalidToken` and returns `503 encryption_unavailable` without exposing raw bytes or cryptographic details.
   - Confirmed `OnnxFaceEngine.detect_and_crop` remains unimplemented (`NotImplementedError`, deferred to MS-05) and no server-side recognition or face-login endpoint exists.

2. **Added Phase 7 Test Key & Test Suite (`tests/conftest.py`, `tests/test_face_extra.py`):**
   - Added a test-only generated Fernet `FACE_BACKUP_KEY` in `tests/conftest.py` before app import.
   - Added 11 test functions in `tests/test_face_extra.py` covering:
     - `consent_given=False` returning `422 consent_required` and storing zero `FaceEnrolment` / `AuditEntry` rows (both patient-managed and `CaregiverCreated`).
     - Uploaded face photo never written anywhere in `STORAGE_DIR` (`test_storage`).
     - Fernet encryption of `signature_backup` when `FACE_BACKUP_KEY` is configured (both patched and default `conftest.py` test key), incomplete enrolments excluded from `GET /enrolments` and returning `404` on `/signature`, and restored signature matching the enrolled 128-float signature within `float32` `pack`/`unpack` precision (`pytest.approx(..., rel=1e-6, abs=1e-6)`).
     - Missing key (`_fernet = None`) returning `503 encryption_unavailable` on upload (after `403` auth check, before image processing/DB writes/`face.enrol` audit) and on restore (after `403` auth and `404` missing-signature checks), and `InvalidToken` on restore returning `503 encryption_unavailable` safely without exposing cryptographic details or raw bytes.
     - Non-image (`.jpg` text, `.gif`), empty file (`422 empty_file`), and `FaceEngine.signature(...) -> None` (`422 no_usable_face`, no `signature_backup`, no `face.enrol` audit).
     - `CaregiverCreated` profile: creator manages enrol/upload/read/restore/remove; paired patient phone gets `403` on enrol/upload/remove, can read/restore when `FaceRecognition` is ON, and gets `403` immediately when `FaceRecognition` is turned OFF.
     - Linked caregiver of a `PatientManaged` account (even with full Wallet `View`/`Edit`) and unrelated patients get `403` on all 5 face routes.
     - Audit entries `face.enrol` and `face.remove` contain only `enrolment:<uuid>` (no person names or relationships), and calling `DELETE /enrolments/{id}` twice returns `204` both times with only one `face.remove` audit entry.
     - `worker.housekeeping_job(db)` removes incomplete enrolments (`signature_backup IS NULL`) older than 1 hour while keeping incomplete ones under 1 hour and completed ones older than 1 hour.
     - No `/recognise` / `/recognize` route exists, `get_face_engine()` uses `@lru_cache`, and `OnnxFaceEngine.detect_and_crop` raises `NotImplementedError`.

3. **Added Face Engine Documentation (`docs/FACE_ENGINE.md`):**
   - Documented `FaceEngine`, the `StubFaceEngine` warning (fake SHA-512 vectors, not real recognition), `OnnxFaceEngine` (`detect_and_crop` left for MS-05), `pack`/`unpack` (`<128f` `float32` precision), the requirement that phone and backend use the exact same model and preprocessing, mandatory Fernet backup encryption (`503 encryption_unavailable` with no plaintext fallback), and all consent/privacy/security rules.

4. **Verification:**
   - `ruff check app tests` passes cleanly (`All checks passed!`).
   - Targeted face/fix tests (`26 passed`) and full repository suite (`115 passed`) pass identically on both SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Modified (Phase 7 + test harness):**
  - `app/routers/face.py` (mandatory Fernet encryption, `_require_fernet()`, safe `InvalidToken` `503` handling)
  - `tests/conftest.py` (test-only `FACE_BACKUP_KEY`)
- **Added (Phase 7):**
  - `tests/test_face_extra.py` (11 test functions)
  - `docs/FACE_ENGINE.md`
  - `docs/phase-reports/PHASE_7.md` (this report)
- **Preserved Untouched:**
  - Phase 6 uncommitted work: `app/routers/caregiver.py`, `app/services/push.py`, `docs/FCM_SETUP.md`, `docs/phase-reports/PHASE_6.md`, `tests/test_notifications.py`.
  - Config, storage, and other services/tests: `app/core/config.py`, `app/services/storage.py`, `app/services/face_engine.py`, `app/services/permission.py`, `app/worker.py`, `tests/test_faces_and_deletion.py`, `tests/test_fixes.py`.

## Commands Run and Real Results

### 1. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!`

### 2. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_face_extra.py tests/test_faces_and_deletion.py tests/test_fixes.py` -> `26 passed, 1 warning in 28.03s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `115 passed, 11 warnings in 124.15s (0:02:04)`

### 3. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `.\.venv\Scripts\pytest.exe -q tests/test_face_extra.py tests/test_faces_and_deletion.py tests/test_fixes.py` -> `26 passed, 1 warning in 32.41s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `115 passed, 11 warnings in 132.64s (0:02:12)`

### 4. Scope Check (`git status --short`)
- Phase 6 (preserved): `M app/routers/caregiver.py`, `M app/services/push.py`, `?? docs/FCM_SETUP.md`, `?? docs/phase-reports/PHASE_6.md`, `?? tests/test_notifications.py`
- Phase 7 + test harness: `M app/routers/face.py`, `M tests/conftest.py`, `?? docs/FACE_ENGINE.md`, `?? docs/phase-reports/PHASE_7.md`, `?? tests/test_face_extra.py`

## Tests Added

In `tests/test_face_extra.py` (11 test functions):
1. `test_no_consent_returns_422_and_creates_no_row`
2. `test_face_upload_never_writes_photo_and_encrypts_backup_when_key_set`
3. `test_non_image_empty_and_no_usable_face_rejected`
4. `test_caregiver_created_profile_face_permissions_and_feature_toggle`
5. `test_linked_caregiver_of_patient_managed_account_denied_all_face_routes`
6. `test_audit_entries_and_idempotent_double_delete`
7. `test_housekeeping_job_removes_abandoned_enrolments_after_one_hour`
8. `test_no_recognise_endpoint_and_onnx_detect_not_implemented`
9. `test_default_test_key_encrypts_and_restores_signature`
10. `test_missing_encryption_key_returns_503_and_preserves_checks`
11. `test_invalid_token_on_restore_returns_503_safely`

## Manual Checks (for the human — Swagger UI)

Ensure `FACE_BACKUP_KEY` is set in `.env` (a valid Fernet key; otherwise `POST /enrolments/{id}/face` and `GET /enrolments/{id}/signature` return `503 encryption_unavailable`), then start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs`:
1. Register/sign in as a Patient (`POST /accounts`, `POST /sessions`) and click **Authorize**.
2. Call `POST /enrolments` with `{"name": "Aunt", "relationship_or_role": "Aunt", "consent_given": false}` -> verify `422` (`detail.code == "consent_required"`).
3. Call `POST /enrolments` with `{"name": "Aunt", "relationship_or_role": "Aunt", "consent_given": true}` -> verify `201` and copy `enrolment_id`.
4. Call `POST /enrolments/{enrolment_id}/face` uploading a `.jpg` file -> verify `200` with a 128-number stub `signature`, and confirm no photo file appears in `./private_storage/`.
5. Call `GET /enrolments/{enrolment_id}/signature` -> verify `200` returns the 128-number signature (matching within `float32` precision).
6. Call `DELETE /enrolments/{enrolment_id}` twice -> verify both return `204`.

## Open Questions

- None for Phase 7. (Real MobileFaceNet ONNX model selection and `OnnxFaceEngine.detect_and_crop` implementation remain deferred to MS-05.)

## Risks & Limitations

- **Stub engine (`FACE_ENGINE=stub`):** `StubFaceEngine` generates deterministic fake 128-float SHA-512 vectors and performs no real face detection or recognition; real biometric accuracy and threshold validation depend on MS-05 (`OnnxFaceEngine.detect_and_crop` + MobileFaceNet ONNX model).
- **Module-level `_fernet` in `app/routers/face.py`:** `_fernet` is constructed once at import time from `settings.face_backup_key`. In `ENV=prod`, `app/core/config.py` enforces `FACE_BACKUP_KEY` at startup; in all environments, if `_fernet` is `None` (or decryption raises `InvalidToken`), face upload and signature restore fail closed with `503 encryption_unavailable` rather than falling back to plaintext.
- **`float32` backup packing precision:** `POST /enrolments/{id}/face` returns 64-bit Python floats from `StubFaceEngine`, while `signature_backup` packs 32-bit floats (`<128f`), introducing `~3e-8` rounding on `GET /enrolments/{id}/signature` (negligible for cosine similarity).

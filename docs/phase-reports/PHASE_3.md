# Phase 3 Report: Personal Health Wallet and Medicines (UC-06, UC-08, Medicine Confirmation)

**Branch:** `feature/phase-0-1`  
**Date:** 2026-12-04

## Done

1. **Design Document & `SECTION_ACTIONS` Audit (Task 1):**
   - Verified `SECTION_ACTIONS` in `app/core/enums.py` against `UC-06` alternative flow B, `FR-13` to `FR-18`, `DIR-03`, `DIR-05`, `NFR-07`, `SEC-05`, `Figures 4.21, 4.28, 4.30, 4.34`, and decisions `D-18`, `D-20`:
     - `MyMedicines`: `{view, add, update}` — matches UC-06(B) & FR-13.
     - `PrescriptionImages`: `{view, add, remove}` — matches UC-06(B) & FR-14.
     - `Allergies`: `{view, add}` — matches UC-06(B) & FR-15 (updates return `403 access_denied`).
     - `Appointments`: `{view, add, update}` — matches UC-06(B) & FR-16.
     - `HealthHistory`: `{view, add}` — matches UC-06(B) & FR-17 (updates return `403 access_denied`).
     - `EmergencyProfile`: `{view, add, update}` — matches UC-06(B) & FR-18 (with `Action.view` supporting `GET /wallet/EmergencyProfile`; second `PUT` updates the single per-patient row).
   - No blocking mismatches found in `SECTION_ACTIONS` or `app/models.py` (`WalletRecord`, `MedicineRecord`).

2. **Scoped Phase 3 Bug Fixes:**
   - **`app/routers/wallet.py` (`_put`):** Added `require_access(db, actor, patient_id, section, Action.add)` immediately after the `wrong_route` check so unauthorized callers receive `403 access_denied` before `REQUIRED[section]` (`422 missing_field`), size checks (`413 too_large`), or `WalletRecord` lookups (`404 not_found`). The second `require_access(db, actor, patient_id, section, action)` remains in place so `Action.update` is still denied (`403`) on `Allergies` and `HealthHistory`.
   - **`app/routers/medicine.py` (`add_medicine_manually`):** Added `if not body.name.strip(): raise api_error(422, "name_required", "Enter the medicine name.")` after `require_access(...)` so whitespace-only manual medicine names cannot be saved as `Confirmed` (honoring UC-08 step 2 and FR-23).
   - Out-of-scope Phase 5 endpoints (`POST /doses/{dose_id}/status`, schedules) were NOT modified.

3. **Comprehensive Test Coverage (`tests/test_wallet_extra.py`):**
   - Replaced/completed `tests/test_wallet_extra.py` with 18 test cases (7 test functions + parametrization) covering every Phase 3 requirement across SQLite and PostgreSQL.

4. **Verification:**
   - `ruff check app tests` passed with zero issues.
   - All Phase 3 gates and Phase 0–2 regression suites passed identically on SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Modified (Phase 3 IN SCOPE):**
  - `app/routers/wallet.py` (+1 line in `_put`)
  - `app/routers/medicine.py` (+2 lines in `add_medicine_manually`)
- **Added / Updated (Phase 3 IN SCOPE):**
  - `tests/test_wallet_extra.py` (18 test cases including parametrized cases)
  - `docs/phase-reports/PHASE_3.md` (this report)
- **Preserved Untouched:**
  - `tests/test_links_extra.py`, `docs/phase-reports/PHASE_2.md`, and all out-of-scope `app/` modules (`ocr`, `doses`, `face`, `account`, `caregiver`, `models.py`).

## Requirement-to-Test Coverage Matrix

| Requirement / Phase 3 Rule | Endpoint(s) / Component | Test(s) Proving It |
|---|---|---|
| Section actions (`Allergies`, `HealthHistory`: add+view, update -> `403`; `Appointments`: add+view+update, missing `record_id` -> `404`; `EmergencyProfile`: single row updated on second PUT + view; `MyMedicines`: list + `400 wrong_route` on JSON PUT; `PrescriptionImages`: multipart upload route returns `422` on JSON) | `GET/PUT /wallet/{section}`, `PUT /wallet/PrescriptionImages` | `tests/test_wallet_extra.py::test_wallet_section_actions_allowed_and_forbidden`, `tests/test_permissions.py::test_allergies_can_be_added_but_not_updated` |
| Required fields (`description`, `date_time`, `details`, `emergency_contact`) missing, whitespace, or non-string -> `422 missing_field` (D-20) | `PUT /wallet/{section}` | `tests/test_wallet_extra.py::test_wallet_missing_required_field_returns_422` (9 parametrized cases) |
| Details size limit (`> 8000` chars -> `413 too_large`; `<= 8000` succeeds) | `PUT /wallet/{section}` | `tests/test_wallet_extra.py::test_wallet_details_size_limit` |
| Patient/caregiver isolation & permissions (Patient B -> `403`; cross-patient `record_id` -> `404`; Active link with no perms -> `403`; View-only -> list/download/view medicine OK, add/update/upload/delete/confirm -> `403`; Edit -> allowed; `CaregiverCreated` creator access & `PersonalHealthWallet` feature toggle) | `GET/PUT/DELETE /patients/{id}/wallet/...`, `/medicines*`, `permission.py` | `tests/test_wallet_extra.py::test_wallet_caregiver_permissions_and_patient_isolation`, `test_caregiver_created_profile_wallet_and_feature_toggle`, `tests/test_permissions.py` |
| Image upload validation (JPEG & PNG accepted; text renamed `.jpg` -> `422 invalid_image`; GIF -> `422 invalid_image`; empty file -> `422 empty_file`; `> MAX_UPLOAD_MB` -> `413 file_too_large`; D-18) | `PUT /wallet/PrescriptionImages`, `storage.py` | `tests/test_wallet_extra.py::test_image_upload_validation_and_size_cap` |
| Encryption at rest, authenticated downloads, privacy headers, delete removes DB row + disk file, non-file `record_id` -> `404` | `PUT/GET/DELETE /wallet/PrescriptionImages*`, `storage.py` | `tests/test_wallet_extra.py::test_encrypted_storage_download_permissions_delete_and_no_file_key_leak` |
| Storage path traversal & key validation (`../`, `a/../b`, `/etc/passwd`, `a\b`, `noext`, `""` -> `ValueError`) | `LocalPrivateStorage` (`app/services/storage.py`) | `tests/test_wallet_extra.py::test_storage_refuses_traversal_keys` (6 parametrized cases) |
| Manual medicine (`Confirmed` + `Manual` + `medicine.confirm` audit without medicine name; whitespace name -> `422 name_required`; caregiver missing `patient_id` -> `422 patient_required`), edit `Confirmed` -> `Unreviewed`, confirm `Unreviewed` -> `Confirmed` + audit, empty-name confirm -> `422 name_required` | `POST /medicines`, `GET/PUT /medicines/{id}`, `PUT /medicines/{id}/confirm` | `tests/test_wallet_extra.py::test_medicine_lifecycle_confirm_and_audit`, `tests/test_medicines.py::test_manual_medicine_is_confirmed`, `test_ocr_result_stays_unreviewed_until_confirmed`, `test_editing_a_confirmed_medicine_pauses_reminders` |
| Privacy / no leak (`file_key`, disk paths, public URLs never appear in responses) | All Wallet, Image, and Medicine routes | `tests/test_wallet_extra.py::_assert_no_storage_leaks` (asserted across wallet lists, image upload/list, manual medicine) |

## Exact Commands Executed & Real Results

### 1. Lint (`ruff`)
- Command: `.\.venv\Scripts\ruff.exe check app tests`
- Result: `All checks passed!` (exit code 0)

### 2. SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_permissions.py -k allergies` -> `1 passed, 4 deselected, 1 warning in 0.93s`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k manual` -> `1 passed, 5 deselected, 1 warning in 1.53s`
- `.\.venv\Scripts\pytest.exe -q tests/test_permissions.py tests/test_wallet_extra.py` -> `27 passed, 1 warning in 23.88s`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k "manual or unreviewed or pauses"` -> `3 passed, 3 deselected, 1 warning in 2.52s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix05 or fix10"` -> `2 passed, 9 deselected, 1 warning in 2.40s`
- Regression (`tests/test_health.py tests/test_auth.py tests/test_accounts_extra.py tests/test_caregiver_created.py tests/test_links_extra.py`): `30 passed, 1 warning in 36.35s`

### 3. PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `$env:TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"`
- `.\.venv\Scripts\pytest.exe -q tests/test_permissions.py -k allergies` -> `1 passed, 4 deselected, 1 warning in 1.78s`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k manual` -> `1 passed, 5 deselected, 1 warning in 1.69s`
- `.\.venv\Scripts\pytest.exe -q tests/test_permissions.py tests/test_wallet_extra.py` -> `27 passed, 1 warning in 34.98s`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k "manual or unreviewed or pauses"` -> `3 passed, 3 deselected, 1 warning in 4.38s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix05 or fix10"` -> `2 passed, 9 deselected, 1 warning in 3.94s`
- Regression (`tests/test_health.py tests/test_auth.py tests/test_accounts_extra.py tests/test_caregiver_created.py tests/test_links_extra.py`): `30 passed, 1 warning in 42.85s`

### 4. Unfiltered `tests/test_medicines.py` Baseline Observation (Pre-fix, Out-of-Scope Phase 5 Tests)
- Running the unfiltered `tests/test_medicines.py` fails on 2 Phase 5 dose-status tests (`test_on_time_and_late_answers` and `test_late_answer_is_flagged`) with `fastapi.exceptions.ResponseValidationError` because `POST /doses/{dose_id}/status` (`record_dose_status` in `app/routers/medicine.py:211`, Phase 5 scope) returns an ORM `ScheduledDose` instead of `_dose_out(dose, med)` for `response_model=DoseOut`. Per `PHASE_3.md` (`NOT schedule or doses`), those Phase 5 routes were left untouched for Phase 5.

## Privacy & Security Verification Findings (Task 4)

- **No public URLs or file paths leaked:** Inspected `app/main.py`, `app/routers/wallet.py`, `app/routers/medicine.py`, and `app/schemas.py`. No `StaticFiles` mount exists. `WalletRecord` listing returns `{"record_id", "section", "details", "has_file", "created_at"}` (boolean `has_file` only; `file_key` is never serialized). Image upload returns `{"record_id", "section"}`. Medicine responses use `MedicineOut` (`medicine_id`, `patient_id`, `name`, `strength`, `instructions`, `source`, `status`, `schedule`).
- **Private download & cache headers:** `GET /wallet/PrescriptionImages/{id}/file` and `GET /patients/{id}/wallet/PrescriptionImages/{id}/file` require Bearer authentication and `Action.view` permission via `require_access`, and return `Cache-Control: private, no-store` plus `X-Content-Type-Options: nosniff`.
- **Encryption at rest & path traversal:** `LocalPrivateStorage` encrypts file bytes with Fernet whenever `FILE_ENCRYPTION_KEY` is configured and rejects traversal/invalid keys (`..`, leading `/`, `\`) with `ValueError`.
- **Route precedence detail:** `PUT /wallet/PrescriptionImages` (`upload_own`) is registered before `PUT /wallet/{section}` (`put_own`), so sending a JSON body to `/wallet/PrescriptionImages` fails FastAPI multipart validation (`422 validation_error`) rather than reaching `_put`'s `400 wrong_route` branch (which `PUT /wallet/MyMedicines` reaches).
- **Audit hygiene:** `medicine.confirm` audit entries store only `acting_user_id`, `action="medicine.confirm"`, and `affected_item="medicine:<uuid>"` (no medicine names or health details).

## Risks & Limitations

- **Dev `.env` encryption key:** In development, encryption at rest only occurs when `FILE_ENCRYPTION_KEY` is set in `.env` (in `prod`, `app/core/config.py` enforces it).
- **Phase 5 dependency:** As noted above, `POST /doses/{dose_id}/status` (`test_on_time_and_late_answers`, `test_late_answer_is_flagged`) remains broken until Phase 5 fixes `record_dose_status` to return `_dose_out(dose, med)`.
- **Unlinked `PUT /wallet/{section}` with non-`PrescriptionImages` JSON:** Verified via automated tests; manual Swagger checks should be run by the developer against PostgreSQL dev DB.

## Manual Checks (Swagger UI)

Start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs` (ensure `FILE_ENCRYPTION_KEY` is set in `.env` for the storage check):

1. **Register/Sign in a Patient** via `POST /accounts` and `POST /sessions`, then click **Authorize** with the returned `access_token`.
2. **Add an Allergy:** `PUT /wallet/Allergies` with `{"details": {"description": "Penicillin"}}` -> `200`; `GET /wallet/Allergies` -> `200`; re-call `PUT /wallet/Allergies` with that `record_id` -> `403 access_denied`.
3. **Add & Update an Appointment:** `PUT /wallet/Appointments` with `{"details": {"date_time": "2026-12-20T09:00:00Z", "doctor": "Dr. Khan"}}` -> `200`, then update it using its `record_id` -> `200`.
4. **Set Emergency Profile Twice:** `PUT /wallet/EmergencyProfile` with `{"details": {"emergency_contact": "0300-1111111"}}`, then call again with `{"details": {"emergency_contact": "0300-2222222"}}` -> verify both return the **same** `record_id` and `GET /wallet/EmergencyProfile` returns 1 record.
5. **Upload, Download, and Delete a JPEG:**
   - `PUT /wallet/PrescriptionImages` uploading a valid `.jpg` -> `200` with `record_id` (no `file_key` or path).
   - Open `./private_storage/<patient_id>/`: confirm the file on disk cannot be opened as a JPEG image (it starts with Fernet ciphertext, not `FF D8 FF`) when `FILE_ENCRYPTION_KEY` is set.
   - `GET /wallet/PrescriptionImages/{record_id}/file` -> `200` returns the original JPEG.
   - `DELETE /wallet/PrescriptionImages/{record_id}` -> `204`; confirm the file is gone from `./private_storage/<patient_id>/` and re-downloading returns `404`.

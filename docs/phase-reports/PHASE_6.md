# Phase 6 Report: Caregiver Notifications and Dose History (UC-11, UC-12)

**Branch:** `feature/phase-0-1` (base commit `9575064 Complete Phases 2 through 5`)  
**Date:** 2026-12-04

## Done

1. **Phase 6 Audit & Design Document Verification:**
   - Verified `app/services/notifications.py` (`notify_dose_update`), `app/services/push.py` (`_firebase_app`, `send_to_accounts`, `send_data_to_accounts`), `app/routers/caregiver.py` (`PUT /notification-settings`, `GET /notifications`, `GET /patients`), and push call sites in `app/routers/medicine.py` (`record_dose_status`, `_sync_patient_phone`), `app/routers/caregiver.py` (`invite_caregiver`), and `app/worker.py` (`not_confirmed_job`) against `UC-11`, `UC-12`, `FR-28`, `FR-29`, `FR-30`, `PR-02`, `SEC-11`, `INT-05`, `Figures 4.33 and 4.34`, and decisions `D-14`, `D-16`, `D-27`.
   - Confirmed `PUT /notification-settings`, `GET /notifications`, and `GET /patients/{patient_id}/doses` enforce caregiver role, active-link ownership, `MyMedicines` View (or `CaregiverCreated` creator access), and hide prior notifications immediately upon revocation or permission removal.
   - Confirmed all FCM pushes are invoked after `db.commit()` and use general text (`"You have a new dose update."` / `{"type": "dose_update"}`, `"You have a new invitation."` / `{"type": "invitation"}`, and silent `{"type": "schedule_sync", "medicine_id": ...}`), with no patient name, medicine name, or dose status in push payloads.

2. **Hardened `_firebase_app()` (`app/services/push.py`):**
   - Wrapped `firebase_admin.initialize_app(credentials.Certificate(settings.fcm_credentials_path))` in `try/except Exception`.
   - On initialization failure, logs the full traceback via `log.exception("FCM initialization failed")`, keeps `push._app = None` (never leaving `_app` in an invalid state), and returns `None` safely so post-commit API and worker flows never crash or roll back.

3. **Fixed `GET /notifications` Authorization Query & Eliminated N+1 Queries (`app/routers/caregiver.py`):**
   - Updated `list_notifications` to join `ScheduledDose`, `ReminderSchedule`, and `MedicineRecord` and apply a SQL `EXISTS(...)` authorization filter (requiring `CaregiverLink.status == LinkStatus.Active` and either `Arrangement.CaregiverCreated` or `SectionPermission` `MyMedicines` `can_view=True`, matching `check_access`) **before** `.order_by(CaregiverNotification.created_at.desc()).limit(100)`.
   - Eliminated per-notification N+1 `db.get` / `check_access` queries while preserving the exact response schema, descending order, and 100-row cap on authorized results.

4. **Added Phase 6 Test Suite (`tests/test_notifications.py`):**
   - Added 13 test functions using mocked `firebase_admin` covering permissions, `PUT /notification-settings`, `CaregiverCreated` creator notifications, two-caregiver fan-out, push payload privacy, `GET /notifications` hiding after revocation or `MyMedicines` View removal, `>100` newer revoked/unauthorized notifications not hiding older authorized notifications (for both `PatientManaged` and `CaregiverCreated` links) while keeping the 100-row cap on authorized results, `messaging.UnregisteredError` token deletion, generic `messaging.send` exception resilience, `_firebase_app()` initialization failure resilience, empty `FCM_CREDENTIALS_PATH` behavior, and `worker.not_confirmed_job` notification/push delivery.

5. **Added FCM Setup Guide (`docs/FCM_SETUP.md`):**
   - Documented Firebase project creation, downloading the Admin SDK service account JSON without committing it (`.gitignore` ignores `.env`, `secrets/`, and `*firebase*.json`), setting `FCM_CREDENTIALS_PATH`, fallback/error behavior, and the three Flutter message contracts (`dose_update`, `invitation`, `schedule_sync`).

6. **Verified Ruff, SQLite, and PostgreSQL:**
   - `ruff check app tests` passes cleanly (`All checks passed!`).
   - Targeted Phase 6 tests (`tests/test_fixes.py -k fix09` and `tests/test_notifications.py`) and the full repository test suite (`104 passed`) pass on both SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Modified (Phase 6 IN SCOPE):**
  - `app/routers/caregiver.py` (`list_notifications` SQL-level authorization filtering before `.limit(100)`)
  - `app/services/push.py` (hardened `_firebase_app()` exception handling and `_app` state safety)
- **Added (Phase 6 IN SCOPE):**
  - `tests/test_notifications.py` (13 test functions)
  - `docs/FCM_SETUP.md`
  - `docs/phase-reports/PHASE_6.md` (this report)
- **Preserved Untouched:**
  - `app/services/permission.py`, `app/worker.py`, `app/services/notifications.py`, `app/routers/medicine.py`, `tests/test_fixes.py`, and all Phase 2–5 files (committed at `9575064`).

## Commands Run and Real Results

### 1. Baseline Check (Pre-edit)
- SQLite: `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix09` -> `1 passed, 10 deselected, 1 warning in 1.73s`
- PostgreSQL (`medivision_dev_test`): `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix09` -> `1 passed, 10 deselected, 1 warning in 2.33s`

### 2. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!`

### 3. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix09` -> `1 passed, 10 deselected, 1 warning in 1.38s`
- `.\.venv\Scripts\pytest.exe -q tests/test_notifications.py` -> `13 passed, 11 warnings in 19.91s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `104 passed, 11 warnings in 98.46s (0:01:38)`

### 4. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix09` -> `1 passed, 10 deselected, 1 warning in 1.58s`
- `.\.venv\Scripts\pytest.exe -q tests/test_notifications.py` -> `13 passed, 11 warnings in 22.85s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) -> `104 passed, 11 warnings in 109.14s (0:01:49)`

### 5. Scope Check (`git status --short`)
- `M app/routers/caregiver.py`
- `M app/services/push.py`
- `?? docs/FCM_SETUP.md`
- `?? docs/phase-reports/PHASE_6.md`
- `?? tests/test_notifications.py`

## Tests Added

In `tests/test_notifications.py` (13 test functions):
1. `test_permitted_caregiver_with_setting_on_gets_in_app_and_push_without_sensitive_details`
2. `test_notification_setting_off_suppresses_updates_and_validates_caller`
3. `test_caregiver_without_my_medicines_view_gets_no_notifications`
4. `test_caregiver_created_profile_creator_gets_updates_and_can_toggle`
5. `test_two_caregivers_each_receive_independent_entries_and_pushes`
6. `test_get_notifications_hides_entries_after_revocation_or_permission_removal`
7. `test_unregistered_fcm_token_is_deleted_and_valid_token_kept`
8. `test_fcm_send_exception_does_not_fail_api_call_or_undo_commit`
9. `test_fcm_init_failure_logs_resets_app_and_does_not_crash_request`
10. `test_empty_fcm_credentials_path_skips_send_without_crashing`
11. `test_worker_not_confirmed_job_creates_notification_and_sends_general_push`
12. `test_get_notifications_limit_100_applies_after_authorization_filtering`
13. `test_get_notifications_limit_100_creator_access_and_cap`

## Manual Checks (for the human — Swagger UI & Real Firebase)

1. Create a Firebase project, download the Python service account JSON (do not commit it), and set `FCM_CREDENTIALS_PATH` in `.env`.
2. Start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs`.
3. Sign in as a Caregiver, register a real device FCM token via `PUT /device-tokens`, and link to a Patient with `View` on `MyMedicines` (`PUT /links/{link_id}/permissions`).
4. As the Patient, record a dose response via `POST /doses/{dose_id}/status`.
5. Confirm the caregiver's phone receives a push with general text (`"You have a new dose update."` and no medicine name, dose, or status) and that `GET /notifications` shows the in-app entry.

## Open Questions

- None for Phase 6.

## Risks & Limitations

- **Live Firebase delivery not executed in automated tests:** Automated tests mock `firebase_admin` (`Certificate`, `initialize_app`, `messaging.send`); end-to-end delivery to physical Android/iOS devices requires a real Firebase project and manual check above (`ACD-10`, `RSK-07`).
- **`firebase-admin==7.8.0` deprecation warning:** `app/services/push.py` passes `token=t.token` to `messaging.Message(...)`, which emits `DeprecationWarning: Message.token is deprecated. Use Message.fid instead.` in `firebase-admin 7.8.0` (though `Message.token` remains the active FCM device-token field in this release; `fid` is separate).

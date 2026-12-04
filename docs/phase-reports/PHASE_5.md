# Phase 5 Report: Reminders, Doses and the Background Worker (UC-09, UC-10)

**Branch:** `feature/phase-0-1`  
**Date:** 2026-12-04

## Done

1. **Design Document, Figure 4.32, and Decision Audit (Task 1):**
   - Compared `app/services/doses.py`, `app/worker.py`, `app/models.py` (`ReminderSchedule`, `ScheduledDose`), and `app/routers/medicine.py` (`set_schedule`, `list_doses`, `list_patient_doses`, `record_dose_status`) against `UC-09`, `UC-10`, `FR-24` to `FR-27`, `FR-31`, `SEC-09`, `DD-04`, `DD-05`, `DD-09`, `DD-14`, `DD-15`, `Figures 4.22, 4.31, 4.32`, and decisions `D-11`, `D-12`, `D-13`, `D-25`.
   - Verified `doses.py` and `worker.py` match `reference/elderly-backend/` and all Phase 5 rules cleanly.

2. **Fixed `record_dose_status` Bug (`app/routers/medicine.py`):**
   - Root cause of the two failing baseline tests (`test_on_time_and_late_answers` and `test_late_answer_is_flagged`): `POST /doses/{dose_id}/status` declares `response_model=DoseOut`, which requires `medicine_id`, `medicine_name`, `strength`, and `instructions`, but all three `return` paths in `record_dose_status` (lines `191`, `204`, and `213`) returned the raw ORM `ScheduledDose` (`return dose`).
   - Updated all three return paths in `record_dose_status` to `return _dose_out(dose, med)`.

3. **New Tests (`tests/test_doses_extra.py`):**
   - Added 6 comprehensive test functions covering timezone conversion (`Asia/Karachi` `08:00` -> `03:00 UTC`; `Europe/London` winter/summer DST), `repeat="days:1,3,5"` weekday generation, schedule replacement without duplicates (preserving answered doses), edit->pause/clear and confirm->resume/regenerate (plus `extend_dose_windows`), 60-minute `mark_not_confirmed` and `worker.not_confirmed_job`, all dose-status boundaries (`future_time`, `too_early`, `window_open`, `too_late`), real late answers with `late=true`, idempotency, `NotConfirmed` never overwriting `Taken`/`Skipped`, offline sync (`responded_at` on time -> `late=false`), patient-only enforcement, and `MedicineReminders` feature gating.

4. **Verification on SQLite, PostgreSQL, Ruff, and Live Worker:**
   - `ruff check app tests` passes cleanly (`All checks passed!`).
   - All Phase 5 gates and the **entire** repository suite (`91 passed`) pass on both SQLite and PostgreSQL (`medivision_dev_test`).
   - Ran `python -u -m app.worker` for ~75 seconds against the dev PostgreSQL database (`148e182823c0 (head)`) and confirmed the 1-minute interval job executed cleanly without errors.

## Files Changed

- **Modified (Phase 5 IN SCOPE):**
  - `app/routers/medicine.py` (3 return statements in `record_dose_status` changed from `return dose` to `return _dose_out(dose, med)`)
- **Added (Phase 5 IN SCOPE):**
  - `tests/test_doses_extra.py`
  - `docs/phase-reports/PHASE_5.md` (this report)
- **Preserved Untouched:**
  - `app/services/doses.py`, `app/worker.py`, `app/models.py`, `app/services/permission.py`, `app/schemas.py`, `tests/test_medicines.py`, `tests/test_fixes.py`, plus all existing uncommitted Phase 2, 3, and 4 files (`app/routers/wallet.py`, `docs/OCR_ENGINE.md`, `docs/phase-reports/PHASE_2.md`, `PHASE_3.md`, `PHASE_4.md`, `tests/test_links_extra.py`, `test_wallet_extra.py`, `test_ocr_extra.py`).

## Requirement-to-Test Coverage Matrix

| Phase 5 Requirement / Rule | Component / Endpoint | Test(s) Proving It |
|---|---|---|
| `08:00 Asia/Karachi` -> `03:00 UTC`; `Europe/London` -> `08:00` local (winter & BST) | `doses.generate_doses` | `tests/test_doses_extra.py::test_timezone_generation_karachi_and_london` |
| `repeat="days:1,3,5"` generates doses only on Mon/Wed/Fri (`isoweekday` 1,3,5) | `doses.occurs_on`, `generate_doses` | `tests/test_doses_extra.py::test_repeat_weekdays_and_schedule_replace_keeps_no_duplicates` |
| Saving schedule twice creates no duplicates and replaces future unanswered doses | `POST /medicines/{id}/schedule`, `clear_future_doses` | `tests/test_doses_extra.py::test_repeat_weekdays_and_schedule_replace_keeps_no_duplicates` |
| Edit `Confirmed` medicine pauses schedule & clears future unanswered doses; confirm resumes & regenerates; `extend_dose_windows` skips paused | `PUT /medicines/{id}`, `PUT /medicines/{id}/confirm`, `doses.extend_dose_windows` | `tests/test_doses_extra.py::test_edit_pauses_and_clears_future_doses_confirm_resumes_and_extend_works`, `tests/test_medicines.py::test_editing_a_confirmed_medicine_pauses_reminders`, `tests/test_fixes.py::test_fix05_schedule_changes_send_a_silent_sync_to_the_patient` |
| `mark_not_confirmed` / `worker.not_confirmed_job` marks `NotConfirmed` only after 60 minutes, never `Taken` | `doses.mark_not_confirmed`, `worker.not_confirmed_job` | `tests/test_doses_extra.py::test_mark_not_confirmed_after_60_minutes_only_and_worker_job`, `tests/test_medicines.py::test_missing_response_becomes_not_confirmed_never_taken` |
| Real late answer before next dose -> `late=true`; overrides `NotConfirmed` | `POST /doses/{id}/status` | `tests/test_doses_extra.py::test_dose_status_rules_late_idempotent_overwrite_and_windows`, `tests/test_medicines.py::test_late_answer_is_flagged` |
| Same answer sent twice is idempotent (no duplicate notification); `NotConfirmed` never overwrites `Taken`/`Skipped` | `POST /doses/{id}/status` | `tests/test_doses_extra.py::test_dose_status_rules_late_idempotent_overwrite_and_windows` |
| `NotConfirmed` before 60m -> `422 window_open`; `>15m` early -> `409 too_early`; `>= next_dose_time` -> `409 too_late`; `> now + 5m` -> `422 future_time` | `POST /doses/{id}/status` | `tests/test_doses_extra.py::test_dose_status_rules_late_idempotent_overwrite_and_windows`, `tests/test_fixes.py::test_fix03_reminders_only_profile_sees_medicine_name_and_fix07_blocks_early_answer` |
| Offline on-time `responded_at` synced hours later -> `late=false` | `POST /doses/{id}/status` | `tests/test_doses_extra.py::test_dose_status_rules_late_idempotent_overwrite_and_windows`, `tests/test_medicines.py::test_on_time_and_late_answers` |
| Caregiver denied (`403 access_denied` on answer, `403 patient_only` on `GET /doses`); profile without `MedicineReminders` gets `403` | `GET /doses`, `POST /doses/{id}/status` | `tests/test_doses_extra.py::test_only_patient_can_answer_and_feature_disabled_blocks_phone` |

## Commands Run and Real Results

### 1. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` → `All checks passed!`

### 2. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py` → `6 passed, 1 warning in 5.29s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix03 or fix05"` → `2 passed, 9 deselected, 1 warning in 2.60s`
- `.\.venv\Scripts\pytest.exe -q tests/test_doses_extra.py` → `6 passed, 1 warning in 7.53s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) → `91 passed, 1 warning in 81.99s (0:01:21)`

### 3. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `$env:TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py` → `6 passed, 1 warning in 5.86s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k "fix03 or fix05"` → `2 passed, 9 deselected, 1 warning in 2.63s`
- `.\.venv\Scripts\pytest.exe -q tests/test_doses_extra.py` → `6 passed, 1 warning in 6.98s`
- Full suite (`.\.venv\Scripts\pytest.exe -q`) → `91 passed, 1 warning in 80.42s (0:01:20)`

### 4. Background Worker Verification (`Task 4`)
- Verified dev DB migration head: `.\.venv\Scripts\alembic.exe current` → `148e182823c0 (head)`
- Ran `.\.venv\Scripts\python.exe -u -m app.worker` for 75 seconds against the dev database, then stopped the worker cleanly. Log output:

```text
2026-12-04 16:49:44,682 elderly.worker Worker started
2026-12-04 16:49:44,686 apscheduler.scheduler Added job "_run.<locals>.wrapper" to job store "default"
...
2026-12-04 16:49:44,687 apscheduler.scheduler Scheduler started
2026-12-04 16:50:44,676 apscheduler.executors.default Running job "_run.<locals>.wrapper (trigger: interval[0:01:00], next run at: 2026-12-04 11:50:44 UTC)" (scheduled at 2026-12-04 11:50:44.667618+00:00)
2026-12-04 16:50:44,789 apscheduler.executors.default Job "_run.<locals>.wrapper (trigger: interval[0:01:00], next run at: 2026-12-04 11:51:44 UTC)" executed successfully
```

## Tests Added

In `tests/test_doses_extra.py` (6 test functions):
1. `test_timezone_generation_karachi_and_london`
2. `test_repeat_weekdays_and_schedule_replace_keeps_no_duplicates`
3. `test_edit_pauses_and_clears_future_doses_confirm_resumes_and_extend_works`
4. `test_mark_not_confirmed_after_60_minutes_only_and_worker_job`
5. `test_dose_status_rules_late_idempotent_overwrite_and_windows`
6. `test_only_patient_can_answer_and_feature_disabled_blocks_phone`

## Manual Checks (Swagger UI & Dev DB)

1. Start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs`.
2. Sign in as a Patient (`POST /accounts`, `POST /sessions`), click **Authorize**, create a manual medicine via `POST /medicines` (e.g., `{"name": "Panadol", "strength": "500 mg"}`), and set a schedule via `POST /medicines/{medicine_id}/schedule` with `{"times": ["08:00"], "repeat": "daily"}`.
3. Call `GET /doses`: verify each returned dose includes `medicine_name: "Panadol"` and `strength: "500 mg"`.
4. With `.\.venv\Scripts\python.exe -m app.worker` running, move one `scheduled_doses.scheduled_time` row > 60 minutes into the past in the dev PostgreSQL database and wait 1 minute: verify its `response` becomes `NotConfirmed` (never `Taken`).

## Open Questions

- **Permission Check Architecture (`AGENTS.md` Rule 1):** `list_doses` (`if actor.role != Role.Patient`) and `record_dose_status` (`if med is None or med.patient_id != actor.account_id or actor.role != Role.Patient`) still have inline role/ownership checks alongside `patient_may_use_feature` (`app/services/permission.py` was out of Phase 5 scope). Decide whether to consolidate them into `app/services/permission.py` in Phase 8 security review.

## Risks

- **Worker job name in APScheduler logs:** `_run(job)` in `app/worker.py` sets `wrapper.__name__ = job.__name__`, while APScheduler 3 logs `wrapper.__qualname__` (`_run.<locals>.wrapper`), making individual job triggers look identical by name in INFO logs unless `functools.wraps(job)` is used. Low operational risk since exceptions log `Job %s failed` with `job.__name__`.
- **Notification delivery (Phase 6):** Caregiver in-app `CaregiverNotification` rows and push triggers (`push.send_to_accounts`) are invoked on dose status / `NotConfirmed`, while full Phase 6 FCM/notification verification remains for Phase 6.

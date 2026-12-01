# PHASE 5: Reminders, doses and the background worker (UC-09, UC-10)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 5: Reminders, doses and the background worker (UC-09, UC-10)
DESIGN DOCUMENT REFERENCES: UC-09, UC-10; FR-24 to FR-27, FR-31; SEC-09; DD-04, DD-05, DD-09, DD-14, DD-15; Figures 4.31 and 4.32; decisions D-11, D-12, D-13, D-25.

GOAL
Reminder schedules produce correctly timed doses in the patient's time zone; answers (Taken, Skipped, NotConfirmed) follow the 60-minute and offline rules; the worker marks unanswered doses NotConfirmed. The backend never rings the phone (reminders are local notifications on the phone).

IN SCOPE (touch only these)
- app/routers/medicine.py (schedule, /doses, /patients/{id}/doses)
- app/services/doses.py
- app/worker.py (not_confirmed_job, extend_doses_job)
- app/models.py (ReminderSchedule, ScheduledDose)
- tests/test_medicines.py, tests/test_fixes.py, new tests/test_doses_extra.py

ENDPOINTS COVERED
- POST /medicines/{id}/schedule
- GET /doses
- GET /patients/{id}/doses
- POST /doses/{id}/status

TASKS (in this order)
1. Compare doses.py and record_dose_status with Figure 4.32 and decisions D-12, D-13, D-25. Report mismatches before coding.
2. Run the selected tests on SQLite then PostgreSQL. Fix real bugs only.
3. Add tests/test_doses_extra.py: 08:00 Asia/Karachi becomes 03:00 UTC and a patient in Europe/London gets 08:00 local; repeat days:1,3,5 creates doses only on those weekdays; saving a schedule twice creates no duplicate doses (unique rule) and replaces future unanswered doses; editing a Confirmed medicine pauses the schedule and removes future unanswered doses; confirming resumes and regenerates; mark_not_confirmed sets NotConfirmed only after 60 minutes and never Taken; a real late answer before the next dose is kept with late=true; the same answer sent twice changes nothing; a NotConfirmed message never overwrites Taken or Skipped; NotConfirmed before 60 minutes gives 422 window_open; an answer more than 15 minutes early gives 409 too_early; an answer after the next dose time gives 409 too_late; an offline answer with an old responded_at that was on time is NOT late even though it syncs hours later; only the patient (not a caregiver) can answer; a patient on a caregiver-created profile without MedicineReminders gets 403.
4. Run `python -m app.worker` for 70 seconds against the dev database and confirm in its log that the minute job runs without errors (paste the log lines).
5. Do not send notifications in this phase beyond what the existing code already does; Phase 6 owns notifications.

TESTS
- Existing tests that must pass: `pytest -q tests/test_medicines.py` and `pytest -q tests/test_fixes.py -k "fix03 or fix05"` plus the new tests
- New tests to write: tests/test_doses_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: add a medicine, set times ["08:00"] daily, GET /doses shows medicine name and strength
- Move one dose into the past in the database, wait one minute with the worker running: response becomes NotConfirmed

OUT OF SCOPE (do not do these)
- FCM delivery (Phase 6)
- the phone-side scheduling of local notifications (Flutter team)

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_5.md written

DELIVERABLES
- Dose rules verified incl. offline sync cases
- tests/test_doses_extra.py
- worker log excerpt
- docs/phase-reports/PHASE_5.md

STOP AND ASK ME IF
- the 15-minute or 60-minute window needs to change; a rule in D-13 turns out wrong in a test.

FINAL REPORT: save docs/phase-reports/PHASE_5.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

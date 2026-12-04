# PHASE 6: Caregiver notifications and dose history (UC-11, UC-12)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 6: Caregiver notifications and dose history (UC-11, UC-12)
DESIGN DOCUMENT REFERENCES: UC-11, UC-12; FR-28, FR-29, FR-30; PR-02; SEC-11; INT-05; Figures 4.33 and 4.34; decisions D-14, D-16, D-27.

GOAL
Caregivers receive general-text dose updates (in-app list and push) only when permitted and enabled; revoked access hides old updates; pushes are sent after commit and never break a request.

IN SCOPE (touch only these)
- app/services/notifications.py
- app/services/push.py
- app/routers/caregiver.py (/notification-settings, /notifications)
- app/routers/medicine.py (only the call sites of push)
- tests/test_fixes.py, new tests/test_notifications.py

ENDPOINTS COVERED
- PUT /notification-settings
- GET /notifications
- GET /patients (already Phase 2)

TASKS (in this order)
1. Run the selected tests on SQLite then PostgreSQL. Fix real bugs only.
2. Add tests/test_notifications.py with a mocked firebase_admin: caregiver with View on My Medicines and setting on gets an in-app entry and a push; setting off gets nothing; no View permission gets nothing; the creator of a caregiver-created profile gets updates; two caregivers each get their own entry; push body and data contain no patient name, medicine name or status; GET /notifications hides entries after revocation; an invalid FCM token (UnregisteredError) is deleted from device_tokens; an FCM exception does not fail the API call; with FCM_CREDENTIALS_PATH empty nothing is sent and nothing crashes.
3. Write docs/FCM_SETUP.md: how to create the Firebase project, download the service account JSON (never commit it), set FCM_CREDENTIALS_PATH, and the three message types the Flutter team must handle: dose_update, invitation, schedule_sync.
4. Do not add low-stock or appointment notifications: they are not in the Design Document.

TESTS
- Existing tests that must pass: `pytest -q tests/test_fixes.py -k fix09` plus the new tests
- New tests to write: tests/test_notifications.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- With a real Firebase project (human): register a device token via PUT /device-tokens and trigger a dose update; check the push text is general

OUT OF SCOPE (do not do these)
- low-stock or appointment alerts
- Flutter message handlers

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_6.md written

DELIVERABLES
- Notification rules verified by tests
- docs/FCM_SETUP.md
- docs/phase-reports/PHASE_6.md

STOP AND ASK ME IF
- someone asks for extra notification types.

FINAL REPORT: save docs/phase-reports/PHASE_6.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

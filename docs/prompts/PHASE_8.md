# PHASE 8: Deletion, audit retention, security review and hardening (UC-15)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 8: Deletion, audit retention, security review and hardening (UC-15)
DESIGN DOCUMENT REFERENCES: UC-15; FR-42, FR-43; PR-04; SEC-01 to SEC-13; NFR-05 to NFR-07; Figure 4.37; Section 4.8; decision D-15.

GOAL
Account deletion with a 7-day cancellable grace period removes all data and files; audit entries are purged after 1 year; the full test-suite is green; and a security checklist proves every SEC rule with a test or a code reference.

IN SCOPE (touch only these)
- app/services/deletion.py
- app/routers/account.py (/deletion-requests routes)
- app/worker.py (deletions_job, audit_purge_job)
- tests/*
- docs/SECURITY_CHECKLIST.md (new)

ENDPOINTS COVERED
- POST /deletion-requests
- GET /deletion-requests
- PUT /deletion-requests/{id}

TASKS (in this order)
1. Run the whole suite on SQLite then PostgreSQL. Fix real bugs only.
2. Add tests/test_deletion_extra.py: a second request while one is Scheduled gives 409; cancel works inside the 7 days and not after; a due request deletes the user, wallet files on disk, face backups and sessions; deleting a caregiver also deletes the profiles they created but NOT patient-managed patients; audit entries and the Completed deletion record remain; audit_purge_job deletes entries older than 365 days and keeps newer ones; a caregiver-created profile cannot request its own deletion (403 account_only).
3. Write docs/SECURITY_CHECKLIST.md: one row per SEC-01 to SEC-13: the rule, the code that enforces it, the test that proves it. Any row without a test gets a new test now.
4. Review logs and error messages: no passwords, tokens, hashes, codes, medicine names or file keys are logged or returned.
5. OPTIONAL hardening (CHECK constraints and partial unique indexes from the schema document, section 6.7) is NOT applied unless I say so. If I do: one new Alembic migration, values must use the code's casing (Patient, Active, NotConfirmed, MyMedicines ...).

TESTS
- Existing tests that must pass: `pytest -q` (the full suite, now including the new files)
- New tests to write: tests/test_deletion_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: request deletion, check status Scheduled, cancel; set scheduled_for in the past in the database, run the worker, confirm the account and its files are gone

OUT OF SCOPE (do not do these)
- new features
- schema changes without my approval

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_8.md written

DELIVERABLES
- Full suite green on both databases
- docs/SECURITY_CHECKLIST.md
- tests/test_deletion_extra.py
- docs/phase-reports/PHASE_8.md

STOP AND ASK ME IF
- a SEC rule cannot be shown by a test; a data-retention question arises (ask the supervisor).

FINAL REPORT: save docs/phase-reports/PHASE_8.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

# PHASE 2: Permission control, caregiver links and caregiver-created profiles (UC-02, UC-04, UC-05)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 2: Permission control, caregiver links and caregiver-created profiles (UC-02, UC-04, UC-05)
DESIGN DOCUMENT REFERENCES: UC-02, UC-04, UC-05; FR-06 to FR-12, FR-30; SEC-01 to SEC-03; Figures 4.20, 4.24, 4.26, 4.27; Table 4.19; decisions D-06, D-07, D-26, D-27.

GOAL
The permission core and the whole caregiver-link life cycle work: invitation, accept/decline/cancel/revoke/expire, per-section View/Edit, caregiver-created profiles with features, pairing codes and paired-phone sessions. Every access decision goes through app/services/permission.py.

IN SCOPE (touch only these)
- app/services/permission.py
- app/services/audit.py
- app/routers/caregiver.py (everything except /notification-settings and /notifications)
- app/models.py (CaregiverLink, SectionPermission, FeatureSetting, NotificationSetting, PairingCode)
- app/worker.py (expire_links_job only)
- tests/test_permissions.py, tests/test_caregiver_created.py, tests/test_fixes.py, new tests/test_links_extra.py

ENDPOINTS COVERED
- POST /patient-profiles
- PUT /patient-profiles/{id}/features
- DELETE /patient-profiles/{id}
- PUT /patients/{id}/profile
- POST /pairing-codes
- POST /pairings
- POST /links
- GET /links
- PUT /links/{id}
- PUT /links/{id}/permissions
- GET /patients

TASKS (in this order)
1. Compare the rules in Table 4.19 and Figure 4.20 (docs/DESIGN_DOCUMENT.txt) with services/permission.py and the _TRANSITIONS table in caregiver.py. Report mismatches before coding.
2. Run the selected existing tests on SQLite then PostgreSQL. Fix real bugs only.
3. Add tests/test_links_extra.py: every allowed and every forbidden link transition (e.g. patient cannot accept, nobody can go Declined to Active); invitation to an unknown email gives 404 caregiver_not_found; duplicate open invitation gives 409; a Pending link older than 7 days becomes Expired when touched and when worker.expire_links_job runs; permissions can be set only on an Active link; an unchanged permission writes NO audit entry while a changed one writes exactly one with action permission.update; revoke writes link.revoke; a revoked caregiver is denied on the very next request; a created-profile caregiver has all sections; GET /patients lists permissions correctly for both arrangements; a pairing code works once, expires after 10 minutes and a newer code cancels the older one; wrong pairing code gives invalid_code.
4. Search the code for any permission decision made outside permission.py (role or ownership checks in routers). Move or report each one. Only 'role == caregiver/patient' dependency guards (require_caregiver, require_own_patient_account) and ownership lookups of the object being edited are allowed.
5. Do not touch Wallet, medicines, doses or faces.

TESTS
- Existing tests that must pass: `pytest -q tests/test_permissions.py tests/test_caregiver_created.py` and `pytest -q tests/test_fixes.py -k "fix02_paired or fix04 or fix06"` plus the new tests
- New tests to write: tests/test_links_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger with two tokens: patient invites caregiver, caregiver accepts, patient grants Allergies View only, caregiver sees it but cannot edit, patient revokes, caregiver is denied at once
- Caregiver creates a patient profile with MedicineReminders only, creates a pairing code, a second client redeems it at POST /pairings and gets tokens + features

OUT OF SCOPE (do not do these)
- Wallet content endpoints
- push notifications
- face routes

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_2.md written

DELIVERABLES
- Permission core verified with a table in the report: each rule in Table 4.19 -> the test that proves it
- tests/test_links_extra.py
- docs/phase-reports/PHASE_2.md

STOP AND ASK ME IF
- you find a case where the Design Document does not say who may do something (add it to docs/DECISIONS.md as a proposal, do not decide).

FINAL REPORT: save docs/phase-reports/PHASE_2.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

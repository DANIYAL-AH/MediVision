# PHASE 7: Face enrolment backend (UC-13)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 7: Face enrolment backend (UC-13)
DESIGN DOCUMENT REFERENCES: UC-13; FR-32 to FR-37; DD-07; SEC-05 to SEC-07; PR-03; Table 4.23; Figure 4.35; decision D-17.

GOAL
Consent-first enrolment, signature creation through the FaceEngine interface, encrypted backup, removal, and read access for a paired patient phone. The photo is never stored. There is no recognise endpoint.

IN SCOPE (touch only these)
- app/routers/face.py
- app/services/face_engine.py
- app/services/permission.py (can_manage_faces, can_read_faces only)
- app/worker.py (housekeeping_job)
- tests/test_faces_and_deletion.py, tests/test_fixes.py, new tests/test_face_extra.py
- docs/FACE_ENGINE.md (new)

ENDPOINTS COVERED
- POST /enrolments
- POST /enrolments/{id}/face
- GET /enrolments
- GET /enrolments/{id}/signature
- DELETE /enrolments/{id}

TASKS (in this order)
1. Run the selected tests on SQLite then PostgreSQL. Fix real bugs only.
2. Add tests/test_face_extra.py: no consent gives 422 consent_required and creates no row; the uploaded photo is not written anywhere in storage_dir; signature_backup in the database is NOT the raw packed signature when FACE_BACKUP_KEY is set; restore returns the same signature that enrolment returned; non-image upload gives 422; an engine returning None gives 422 no_usable_face; a patient on a caregiver-created profile cannot enrol or remove but can read when FaceRecognition is on and gets 403 when it is off; a linked caregiver of a patient-managed account is denied everything; audit entries face.enrol and face.remove exist and contain no names; housekeeping_job removes enrolments that never received a face after 1 hour; DELETE twice returns 204 both times.
3. Write docs/FACE_ENGINE.md: the FaceEngine interface, the stub engine warning (fake vectors, NOT recognition), and the rule that the phone and the backend must use the same model and preprocessing. Leave OnnxFaceEngine.detect_and_crop unimplemented (MS-05).
4. Do not add any face matching, face login or server-side recognition.

TESTS
- Existing tests that must pass: `pytest -q tests/test_faces_and_deletion.py -k "consent or enrol or linked"` and `pytest -q tests/test_fixes.py -k fix01` plus the new tests
- New tests to write: tests/test_face_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: enrol with consent_given=false (422); enrol with true, upload a JPEG, receive a 128-number stub signature, delete twice

OUT OF SCOPE (do not do these)
- real face model and detection (MS-05)
- recognition (UC-14 is phone-only)

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_7.md written

DELIVERABLES
- Face enrolment verified
- docs/FACE_ENGINE.md
- tests/test_face_extra.py
- docs/phase-reports/PHASE_7.md

STOP AND ASK ME IF
- the supervisor decides the server backup must be removed (then ask before dropping signature_backup and the restore route).

FINAL REPORT: save docs/phase-reports/PHASE_7.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

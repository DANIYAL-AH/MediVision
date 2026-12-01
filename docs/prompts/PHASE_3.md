# PHASE 3: Personal Health Wallet and medicines (UC-06, UC-08, medicine confirmation)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 3: Personal Health Wallet and medicines (UC-06, UC-08, medicine confirmation)
DESIGN DOCUMENT REFERENCES: UC-06, UC-08, UC-12; FR-13 to FR-18, FR-21 to FR-23, DIR-03, DIR-05, NFR-07, SEC-05; Figures 4.21, 4.28, 4.30, 4.34; decisions D-18, D-20.

GOAL
All Wallet sections and manual medicines work with the exact add/view/update/remove rules of UC-06, prescription images are stored privately and served only through permission-checked routes, and a confirmed medicine can be edited back to Unreviewed.

IN SCOPE (touch only these)
- app/routers/wallet.py
- app/routers/medicine.py (POST/GET/PUT /medicines*, confirm; NOT schedule or doses)
- app/services/storage.py
- app/models.py (WalletRecord, MedicineRecord)
- tests/test_permissions.py, tests/test_medicines.py, new tests/test_wallet_extra.py

ENDPOINTS COVERED
- GET/PUT /wallet/{section}
- PUT /wallet/PrescriptionImages
- GET /wallet/PrescriptionImages/{id}/file
- DELETE /wallet/PrescriptionImages/{id}
- the same under /patients/{id}/wallet/...
- POST /medicines
- GET /medicines/{id}
- PUT /medicines/{id}
- PUT /medicines/{id}/confirm

TASKS (in this order)
1. Compare SECTION_ACTIONS in app/core/enums.py with UC-06 alternative flow B and FR-13 to FR-18. Report mismatches before coding.
2. Run the selected tests on SQLite then PostgreSQL. Fix real bugs only.
3. Add tests/test_wallet_extra.py: per section, each allowed action works and each forbidden action returns 403 (allergies and health history cannot be updated; only one Emergency Profile per patient; appointments can be added and updated); missing required field gives 422 missing_field; details over 8000 characters gives 413; caregiver without View cannot list; caregiver with View but no Edit cannot add; patient A cannot read patient B; image upload accepts JPEG and PNG, rejects a text file renamed .jpg with 422 invalid_image, rejects files over MAX_UPLOAD_MB with 413; the stored file on disk is NOT plain image bytes when FILE_ENCRYPTION_KEY is set; download needs a token and View; delete removes the file from storage; storage keys with '..' are refused; editing a Confirmed medicine makes it Unreviewed; confirm with an empty name gives 422 name_required; manual medicine writes one audit entry medicine.confirm.
4. Check that no route returns a file path or a public URL; file_key never appears in any response.

TESTS
- Existing tests that must pass: `pytest -q tests/test_permissions.py -k allergies` and `pytest -q tests/test_medicines.py -k manual` plus the new tests
- New tests to write: tests/test_wallet_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: add an allergy, an appointment, set the Emergency Profile twice (second call updates), upload a JPEG, download it, delete it
- Open the private storage folder: files must not be openable as images (encrypted) when the key is set

OUT OF SCOPE (do not do these)
- OCR (Phase 4)
- reminder schedules and doses (Phase 5)
- extra Wallet fields beyond D-20

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_3.md written

DELIVERABLES
- Wallet and medicine routes verified
- tests/test_wallet_extra.py
- docs/phase-reports/PHASE_3.md

STOP AND ASK ME IF
- you think a Wallet section needs more fields: propose in DECISIONS.md, do not add.

FINAL REPORT: save docs/phase-reports/PHASE_3.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

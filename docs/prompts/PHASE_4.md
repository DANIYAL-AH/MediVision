# PHASE 4: Medicine OCR with the engine interface (UC-07)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 4: Medicine OCR with the engine interface (UC-07)
DESIGN DOCUMENT REFERENCES: UC-07; FR-19 to FR-23; SR-01; DD-03, DD-08, DD-12; Table 4.22; Figures 4.29 and 4.42; decisions D-19, D-24.

GOAL
POST /ocr stores the image privately, runs an OcrEngine, creates an UNREVIEWED medicine, never confirms anything by itself, and fails safely (manual entry offered). The engine is replaceable. Only the stub engine is used in this phase.

IN SCOPE (touch only these)
- app/routers/ocr.py
- app/services/ocr_engine.py
- tests/test_medicines.py, tests/test_fixes.py, new tests/test_ocr_extra.py
- docs/OCR_ENGINE.md (new)

ENDPOINTS COVERED
- POST /ocr

TASKS (in this order)
1. Run the selected tests on SQLite then PostgreSQL. Fix real bugs only.
2. Add tests/test_ocr_extra.py: with a stub engine returning no lines the answer is usable=false and no medicine is created; with an engine that raises, the answer is 503 ocr_unavailable and the stored image is deleted; the response has header X-OCR-Time-Ms and field processing_ms; the created medicine has source OCR and status Unreviewed; confirming with an empty name is refused; a caregiver with Edit on My Medicines but no Edit on Prescription images gets the medicine but no image is kept; invalid image type gives 422; engine is created once (lru_cache).
3. Write docs/OCR_ENGINE.md: the OcrEngine interface, how to add an engine, what the placeholder parse_fields does and why it is a placeholder, and the rule that OCR output is never trusted (FR-23, SR-01).
4. Do NOT install torch, transformers or paddleocr and do NOT enable OCR_ENGINE=trocr. The real model is decided at MS-05 by the OCR study (D-19). Do not claim any accuracy figure anywhere.

TESTS
- Existing tests that must pass: `pytest -q tests/test_medicines.py -k ocr` and `pytest -q tests/test_fixes.py -k fix10` plus the new tests
- New tests to write: tests/test_ocr_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: upload any JPEG to POST /ocr: usable=true, medicine status Unreviewed
- POST /medicines/{id}/schedule on it must answer 409 not_confirmed until PUT /medicines/{id}/confirm

OUT OF SCOPE (do not do these)
- real OCR models
- dictionary correction of medicine names (undecided in the Design Document)
- any accuracy claim

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_4.md written

DELIVERABLES
- OCR flow verified with the stub engine
- docs/OCR_ENGINE.md
- tests/test_ocr_extra.py
- docs/phase-reports/PHASE_4.md

STOP AND ASK ME IF
- someone asks to enable a real model or to auto-confirm OCR text.

FINAL REPORT: save docs/phase-reports/PHASE_4.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

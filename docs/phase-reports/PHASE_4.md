# Phase 4 Report: Medicine OCR with the Engine Interface (UC-07)

**Branch:** `feature/phase-0-1`  
**Date:** 2026-12-04

## Done

1. **Phase 4 Code & Design Audit:**
   - Verified `app/routers/ocr.py` (`POST /ocr`) and `app/services/ocr_engine.py` (`OcrEngine`, `OcrResult`, `parse_fields`, `StubOcrEngine`, `TrOcrEngine`, `get_ocr_engine`) against `UC-07`, `FR-19` to `FR-23`, `SR-01`, `SEC-08`, `DD-03`, `DD-08`, `DD-12`, `Table 4.22`, `Figures 4.29 and 4.42`, and decisions `D-19`, `D-24`.
   - Verified `app/routers/ocr.py` and `app/services/ocr_engine.py` match `reference/elderly-backend/` and contain no Phase 4 bugs; left both files unchanged.
   - Kept `OCR_ENGINE=stub`; did not install `torch`, `transformers`, or `paddleocr`, did not add dictionary correction, and made no OCR accuracy claims.

2. **OCR Architecture & Safety Documentation (`docs/OCR_ENGINE.md`):**
   - Documented the `OcrEngine` `Protocol` and `OcrResult` dataclass, `@lru_cache` reuse via `get_ocr_engine()`, how to add or swap engines with lazy imports, how the placeholder `parse_fields()` works (Decision `D-19`), and the mandatory safety rules (`FR-23`, `SR-01`, `DD-03`, `SEC-08`: OCR output is never trusted, stays `Unreviewed`, cannot drive reminders until confirmed, and falls back to manual entry).

3. **New Tests (`tests/test_ocr_extra.py`):**
   - Added 7 test functions covering stub OCR flow (`Unreviewed` + `OCR` source, `X-OCR-Time-Ms` + `processing_ms`, `409 not_confirmed` on scheduling, no `medicine.confirm` audit entry), empty-lines fallback (`usable=False`, no `MedicineRecord`), engine exception handling (`503 ocr_unavailable` + stored image deleted), empty extracted name refusal (`422 name_required` on confirm until edited), caregiver permissions and `D-24` image-retention rules, invalid/empty/oversized upload rejection (`422 invalid_image`, `422 empty_file`, `413 file_too_large`), and `@lru_cache` singleton reuse of `get_ocr_engine()`.

4. **Verification on SQLite and PostgreSQL:**
   - Verified `ruff check app tests` passes cleanly (`All checks passed!`).
   - Verified all Phase 4 tests (`test_medicines.py -k ocr`, `test_fixes.py -k fix10`, `test_ocr_extra.py`) and Phase 0–3 regression tests pass identically on SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Added (Phase 4 IN SCOPE):**
  - `tests/test_ocr_extra.py`
  - `docs/OCR_ENGINE.md`
  - `docs/phase-reports/PHASE_4.md` (this report)
- **Modified in Phase 4:**
  - None (`app/routers/ocr.py` and `app/services/ocr_engine.py` required no changes).
- **Preserved Untouched (Existing Uncommitted Phase 2 & Phase 3 Files):**
  - `app/routers/medicine.py`, `app/routers/wallet.py`, `tests/test_links_extra.py`, `tests/test_wallet_extra.py`, `docs/phase-reports/PHASE_2.md`, `docs/phase-reports/PHASE_3.md`.

## Requirement-to-Test Coverage Matrix

| Phase 4 Requirement / Rule | Endpoint / Component | Test(s) Proving It |
|---|---|---|
| `StubOcrEngine` creates `Unreviewed` `MedicineRecord` (`source="OCR"`), sets `X-OCR-Time-Ms` & `processing_ms`, writes no `medicine.confirm` audit, blocks scheduling (`409 not_confirmed`), leaks no `file_key`/path/URL | `POST /ocr`, `POST /medicines/{id}/schedule` | `tests/test_ocr_extra.py::test_ocr_stub_creates_unreviewed_medicine_with_timing_headers_and_blocks_schedule`, `tests/test_medicines.py::test_ocr_result_stays_unreviewed_until_confirmed` |
| Engine returning no lines -> `usable=False`, `lines=[]`, `medicine=None`, no `MedicineRecord` created (`UC-07` alt A / `FR-22`) | `POST /ocr` | `tests/test_ocr_extra.py::test_ocr_no_lines_returns_usable_false_and_creates_no_medicine` |
| Engine raising exception -> `503 ocr_unavailable`, temporary stored file deleted, zero DB rows committed | `POST /ocr`, `storage.py` | `tests/test_ocr_extra.py::test_ocr_engine_failure_returns_503_and_deletes_stored_image` |
| Unclear/empty extracted name cannot be confirmed (`422 name_required`); editing via `PUT /medicines/{id}` then confirming succeeds (`FR-21`, `FR-23`) | `POST /ocr`, `PUT /medicines/{id}`, `PUT /medicines/{id}/confirm` | `tests/test_ocr_extra.py::test_ocr_empty_name_cannot_be_confirmed_until_corrected` |
| Permissions & `D-24` image retention: caregiver missing `patient_id` -> `422 patient_required`; View-only `MyMedicines` -> `403`; Edit `MyMedicines` without Edit `PrescriptionImages` -> medicine saved (`Unreviewed`), image deleted, zero `WalletRecord` rows | `POST /ocr`, `permission.py` | `tests/test_ocr_extra.py::test_ocr_permissions_and_prescription_image_retention`, `tests/test_fixes.py::test_fix10_ocr_keeps_the_image_only_with_prescription_image_permission` |
| Upload validation: non-image `.jpg` -> `422 invalid_image`; empty file -> `422 empty_file`; `> MAX_UPLOAD_MB` -> `413 file_too_large` (`D-18`) | `POST /ocr`, `storage.py` | `tests/test_ocr_extra.py::test_ocr_rejects_invalid_empty_and_oversized_files` |
| Engine instantiated once via `@lru_cache` | `get_ocr_engine()` | `tests/test_ocr_extra.py::test_get_ocr_engine_uses_lru_cache` |

## Commands Run and Real Results

### 1. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` → `All checks passed!`

### 2. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k ocr` → `1 passed, 5 deselected, 1 warning in 1.39s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix10` → `1 passed, 10 deselected, 1 warning in 2.25s`
- `.\.venv\Scripts\pytest.exe -q tests/test_ocr_extra.py` → `7 passed, 1 warning in 6.88s`
- Phase 0–3 regression (`.\.venv\Scripts\pytest.exe -q tests/test_health.py tests/test_auth.py tests/test_accounts_extra.py tests/test_permissions.py tests/test_caregiver_created.py tests/test_links_extra.py tests/test_wallet_extra.py tests/test_medicines.py -k "not on_time_and_late_answers and not late_answer_is_flagged"`) → `61 passed, 2 deselected, 1 warning in 72.76s`

### 3. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `$env:TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"`
- `.\.venv\Scripts\pytest.exe -q tests/test_medicines.py -k ocr` → `1 passed, 5 deselected, 1 warning in 1.96s`
- `.\.venv\Scripts\pytest.exe -q tests/test_fixes.py -k fix10` → `1 passed, 10 deselected, 1 warning in 2.06s`
- `.\.venv\Scripts\pytest.exe -q tests/test_ocr_extra.py` → `7 passed, 1 warning in 7.10s`
- Phase 0–3 regression (`.\.venv\Scripts\pytest.exe -q tests/test_health.py tests/test_auth.py tests/test_accounts_extra.py tests/test_permissions.py tests/test_caregiver_created.py tests/test_links_extra.py tests/test_wallet_extra.py tests/test_medicines.py -k "not on_time_and_late_answers and not late_answer_is_flagged"`) → `61 passed, 2 deselected, 1 warning in 54.47s`

*(Note: `test_on_time_and_late_answers` and `test_late_answer_is_flagged` in `tests/test_medicines.py` were deselected in the regression command because they exercise `POST /doses/{dose_id}/status`, which is out-of-scope Phase 5 functionality.)*

## Tests Added

In `tests/test_ocr_extra.py` (7 test functions):
1. `test_ocr_stub_creates_unreviewed_medicine_with_timing_headers_and_blocks_schedule`
2. `test_ocr_no_lines_returns_usable_false_and_creates_no_medicine`
3. `test_ocr_engine_failure_returns_503_and_deletes_stored_image`
4. `test_ocr_empty_name_cannot_be_confirmed_until_corrected`
5. `test_ocr_permissions_and_prescription_image_retention`
6. `test_ocr_rejects_invalid_empty_and_oversized_files`
7. `test_get_ocr_engine_uses_lru_cache`

## Manual Checks (Swagger UI)

Start the API (`.\.venv\Scripts\uvicorn.exe app.main:app --reload`) and open `http://127.0.0.1:8000/docs`:

1. Register/sign in as a Patient via `POST /accounts` and `POST /sessions`, then click **Authorize** with the Bearer `access_token`.
2. Call `POST /ocr` and upload any valid `.jpg` file → verify HTTP `200`, response header `X-OCR-Time-Ms` and `processing_ms`, `usable: true`, and `medicine.status: "Unreviewed"` (with `source: "OCR"`). Copy the `medicine_id`.
3. Call `POST /medicines/{medicine_id}/schedule` with `{"times": ["08:00"], "repeat": "daily"}` → verify HTTP `409` (`detail.code == "not_confirmed"`).
4. Call `PUT /medicines/{medicine_id}/confirm` → verify HTTP `200` and `status: "Confirmed"`.
5. Repeat `POST /medicines/{medicine_id}/schedule` with `{"times": ["08:00"], "repeat": "daily"}` → verify HTTP `200`.

## Open Questions

- None for Phase 4. (Real OCR model selection, PaddleOCR/TrOCR integration, and whether a medicine-name dictionary correction step is used remain deferred to the MS-05 OCR study per `D-19` and `Table 4.22`.)

## Risks

- `StubOcrEngine` returns fixed text without reading image pixels (`OCR_ENGINE=stub`), and `parse_fields()` is a placeholder heuristic (`D-19`); real handwriting extraction remains unvalidated here until MS-05.
- `app/routers/ocr.py` slices `name` to `[:200]` while passing `strength=f.get("strength")` directly (`MedicineRecord.strength` is `String(100)`); future custom/real `OcrEngine` implementations should ensure `strength` does not exceed 100 characters.

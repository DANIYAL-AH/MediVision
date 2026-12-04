# Medicine OCR Engine (`IOcr` / `INT-06`)

This document describes the backend OCR component (`app/services/ocr_engine.py` and `app/routers/ocr.py`), how engines are swapped behind the `OcrEngine` interface, how the placeholder field parser works, and the safety rules governing OCR output.

---

## 1. Current Status (`OCR_ENGINE=stub`)

- The backend currently runs **`OCR_ENGINE=stub`** (`StubOcrEngine`), which returns fixed sample prescription lines (`["Paracetamol 500 mg", "1 tablet twice a day after meals"]`) without inspecting image pixels or installing ML dependencies (`torch`, `transformers`, `paddleocr`).
- Per **Decision D-19** and **Design Document Table 4.22 / DD-08**, the production handwriting OCR pipeline (**PaddleOCR** text detector + fine-tuned **TrOCR** reader, `Figure 4.42`) is evaluated and finalized separately at **MS-05**.
- **No OCR accuracy claim** is made for the stub or placeholder implementation.

---

## 2. The `OcrEngine` Interface & Caching

Defined in `app/services/ocr_engine.py`:

```python
@dataclass
class OcrResult:
    lines: list[str]
    fields: dict[str, str | None] = field(default_factory=dict)  # name, strength, instructions


class OcrEngine(Protocol):
    def extract(self, image_bytes: bytes) -> OcrResult: ...
```

- `get_ocr_engine()` is decorated with `@functools.lru_cache`, so the configured engine (including heavy ML weights when enabled in the future) is instantiated **once per process** and reused across requests.
- `app/routers/ocr.py` (`POST /ocr`) depends ONLY on `get_ocr_engine().extract(data)` returning an `OcrResult`. The router handles authentication, `MyMedicines` Edit permission checks, image validation (`JPEG`/`PNG`, `MAX_UPLOAD_MB`), private encrypted storage (`PrescriptionImages` retention only when permitted by **D-24**), timing (`X-OCR-Time-Ms` header and `processing_ms` field), and safe failure handling (`503 ocr_unavailable` with file cleanup).

---

## 3. How to Add or Replace an Engine

1. Implement a class satisfying `OcrEngine` with `extract(self, image_bytes: bytes) -> OcrResult`:
   - Keep heavy ML imports (`torch`, `paddleocr`, `transformers`, etc.) **inside** `__init__` / `extract` (as `TrOcrEngine` does) so `OCR_ENGINE=stub` and tests remain fast and dependency-free.
   - Return `OcrResult(lines=[], ...)` when no readable text is detected so `POST /ocr` returns `usable=False` and prompts manual entry (`UC-08`, `FR-22`).
   - Raise an exception on unrecoverable engine failures; `POST /ocr` catches it, deletes the temporary stored image, logs only non-sensitive metadata, and returns `503 ocr_unavailable`.
2. Add any new configuration keys (e.g., model path) to `app/core/config.py` (`Settings`) and `.env.example`.
3. Select the new engine inside `get_ocr_engine()` in `app/services/ocr_engine.py` based on `settings.ocr_engine`.
4. Do **not** alter `app/routers/ocr.py` permissions, `Unreviewed` status handling, or error codes when swapping engines.

---

## 4. Placeholder `parse_fields(lines)` (Decision D-19)

`parse_fields(lines: list[str]) -> dict[str, str | None]` is an explicit **placeholder**:

1. Strips blank lines; if none remain, returns `{"name": None, "strength": None, "instructions": None}`.
2. Searches all lines for the first match of `_STRENGTH` (`\b\d+(?:\.\d+)?\s?(?:mg|mcg|g|ml|iu|%)\b`, case-insensitive) for `strength`.
3. Uses `lines[0]` as `name` and joins `lines[1:]` with spaces for `instructions` (or `None`).

**Why it is a placeholder:** The Design Document specifies that medicine fields (`name`, `strength`, `instructions`) are identified for user review (`FR-20`, `Table 4.22`), but leaves the parsing heuristic open (`D-19`) and explicitly notes that medicine-name dictionary correction is undecided (`Table 4.22`). Real handwritten prescriptions vary widely in line order and layout; therefore `parse_fields` only pre-fills the review form and is never treated as authoritative.

---

## 5. Non-Negotiable Safety Rules (`FR-23`, `SR-01`, `DD-03`, `SEC-08`)

1. **OCR output is NEVER trusted or auto-confirmed:** `POST /ocr` always saves extracted records with `source="OCR"` and `status="Unreviewed"`, and writes **no** `medicine.confirm` audit entry.
2. **Human review & explicit confirmation required:** Only an authorized patient or caregiver (with Edit permission on `MyMedicines`) may review/edit (`PUT /medicines/{id}`) and explicitly confirm (`PUT /medicines/{id}/confirm`), which sets `status="Confirmed"` and writes the `medicine.confirm` audit entry (`FR-21`, `FR-23`, `FR-42`).
3. **Empty/unclear names cannot be confirmed:** `PUT /medicines/{id}/confirm` refuses empty or whitespace-only names with `422 name_required`.
4. **No reminders for unconfirmed records:** `POST /medicines/{id}/schedule` rejects `Unreviewed` records with `409 not_confirmed` (`FR-24`, `DD-04`, `SEC-08`).
5. **Safe fallback to manual entry:** Whenever OCR produces no readable lines (`usable=False`) or fails (`503 ocr_unavailable`), no `MedicineRecord` is created and the user is directed to manual entry (`UC-08`, `FR-22`).
6. **No medical advice or diagnosis (`SR-01`):** The OCR component extracts/pre-fills text only and never diagnoses, prescribes, or recommends dose changes.

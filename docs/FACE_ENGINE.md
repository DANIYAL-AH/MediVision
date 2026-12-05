# Face Signature Engine (`IFaceSignature` / `INT-07`)

This document describes the backend face-signature component (`app/services/face_engine.py` and `app/routers/face.py`), the `StubFaceEngine` vs `OnnxFaceEngine` contract, and the privacy/safety rules governing facial data.

---

## 1. Current Status (`FACE_ENGINE=stub`)

- **DEVELOPMENT / TEST STUB ONLY:** The backend currently runs **`FACE_ENGINE=stub`** (`StubFaceEngine`), which derives a deterministic fake 128-float vector from a SHA-512 hash of the uploaded image bytes (`[(b - 127.5) / 127.5 for b in digest[:128]]`).
- **NOT REAL FACE RECOGNITION:** `StubFaceEngine` does **not** detect faces, crop/align landmarks, or compute facial embeddings. Do **not** treat stub outputs as biometric similarity or release `FACE_ENGINE=stub` to real users.
- Per **Design Document Table 4.23** and **Decision D-17**, the production face-recognition model (**MobileFaceNet** via ONNX) and the face-detection/alignment method are finalized separately at **MS-05**.

---

## 2. The `FaceEngine` Interface & Caching

Defined in `app/services/face_engine.py`:

```python
class FaceEngine(Protocol):
    def signature(self, image_bytes: bytes) -> list[float] | None:
        """Returns the face signature, or None when no usable face is found."""
        ...
```

- `get_face_engine()` is decorated with `@functools.lru_cache`, instantiating the configured engine once per process (`StubFaceEngine` by default, or `OnnxFaceEngine(settings.face_model_path)` when `FACE_ENGINE=onnx`).
- `pack(signature)` and `unpack(raw)` serialize/deserialize signatures as little-endian IEEE 32-bit floats (`<Nf`). Because `StubFaceEngine` returns 64-bit Python floats while `signature_backup` stores `<128f` packed 32-bit floats, restored values match within `float32` precision (`~3e-8`).
- **OnnxFaceEngine (`MS-05` placeholder):**
  - `OnnxFaceEngine.__init__` lazily imports `onnxruntime` and opens the ONNX model.
  - `OnnxFaceEngine.detect_and_crop(self, image_bytes: bytes)` intentionally raises `NotImplementedError` until the team selects and validates the face detection/alignment method at **MS-05**.
  - Once `detect_and_crop` returns an aligned `112x112` RGB `float32` face array (or `None` when no clear face is found), `OnnxFaceEngine.signature` normalizes `(face - 127.5) / 128.0`, runs MobileFaceNet inference, and L2-normalizes the resulting vector.

---

## 3. Critical Rule: Phone & Backend Must Match Model & Preprocessing

Per **UC-13**, **UC-14**, **DD-07**, and **Table 4.23**:
- **Recognition runs ONLY on the patient's phone** (offline cosine similarity against locally stored signatures). There is **no** backend `/recognise` endpoint (`FR-37`, `SEC-07`).
- **Exact parity required:** The Flutter mobile app (for live recognition in `UC-14`) and the backend (for enrolment signature creation and encrypted backup in `UC-13`) **must use the exact same face model weights, detection/alignment pipeline, input size (`112x112` RGB), normalization (`(x - 127.5) / 128.0`), and L2-normalization**. Any mismatch will break cosine-similarity matching (`DD-07`: if the model changes, enrolled people must be re-enrolled with a new photo because original photos are never kept).

---

## 4. Non-Negotiable Privacy & Security Rules (`FR-32`–`FR-37`, `SEC-05`–`SEC-07`, `PR-03`, `D-17`)

1. **Consent comes first (`FR-33`, `SEC-06`):** `POST /enrolments` rejects `consent_given=false` with `422 consent_required` and stores nothing. `housekeeping_job` (`app/worker.py`) deletes incomplete enrolments (`signature_backup IS NULL`) after 1 hour.
2. **Enrolment photo is NEVER stored (`DD-07`, `SEC-05`):** `POST /enrolments/{id}/face` reads and validates the JPEG/PNG in memory, generates the signature, discards the bytes (`del data`), and never writes the photo to `STORAGE_DIR`.
3. **Encrypted backup required (`SEC-05`, `D-17`):** `signature_backup` is always encrypted with Fernet using `FACE_BACKUP_KEY` (`face._fernet`, required by `app/core/config.py` at startup in `ENV=prod`) and is only returned to authorized callers via `GET /enrolments/{id}/signature`. There is **no** plaintext fallback in any environment: if `FACE_BACKUP_KEY` is missing (`_fernet is None`) or decryption fails (`InvalidToken`), `POST /enrolments/{id}/face` (after authorization, before image processing/DB writes/audits) and `GET /enrolments/{id}/signature` (after authorization and `404` checks) fail safely with `503 encryption_unavailable` without exposing raw bytes or cryptographic details.
4. **Role & feature boundaries (`FR-32`, `D-17`):**
   - Patient-managed account: only the patient may enrol, view/restore, or remove; linked caregivers are denied on all face endpoints (`403`).
   - Caregiver-created profile: only the creator caregiver may enrol or remove (`FR-32`); the paired patient phone may only list (`GET /enrolments`) and download (`GET /enrolments/{id}/signature`) signatures, and only when the `FaceRecognition` feature is enabled.
5. **No face sign-in (`FR-37`, `SEC-07`):** Face signatures are never used for authentication or health-record access.
6. **Idempotent removal & clean audits (`FR-36`, `FR-42`, `PR-02`):** `DELETE /enrolments/{id}` removes the enrolment and backup (returning `204` even on replay), and `face.enrol` / `face.remove` audit entries store only `enrolment:<uuid>` (never person names).

# Production Release Checklist

Complete every item below before releasing the backend to real patients and caregivers.

## 1. Engine & Demo-Only Gate (CRITICAL)
- [ ] **Stub engines replaced OR release explicitly marked "DEMO ONLY":**
  - Confirmed `OCR_ENGINE` (`TrOCR` + `PaddleOCR`, `MS-05` / `D-19`) replaces `OCR_ENGINE=stub` ([`docs/OCR_ENGINE.md`](OCR_ENGINE.md)), **OR** the build is strictly labelled **DEMO ONLY** for supervisor/internal demonstration.
  - Confirmed `FACE_ENGINE=onnx` with `OnnxFaceEngine.detect_and_crop` implemented (`MS-05`, matching the Flutter app's MobileFaceNet preprocessing) replaces `FACE_ENGINE=stub` ([`docs/FACE_ENGINE.md`](FACE_ENGINE.md)), **OR** the build is strictly labelled **DEMO ONLY**.

## 2. Transport, Configuration & Secrets
- [ ] **HTTPS enabled:** Caddy serves traffic over valid TLS (`DOMAIN` configured in `.env.prod`); API port `8000` is not publicly exposed.
- [ ] **`ENV=prod` active:** `/docs` and `/openapi.json` return `404`.
- [ ] **Strong production keys set:** `SECRET_KEY` (>= 32 random chars), `FILE_ENCRYPTION_KEY`, and `FACE_BACKUP_KEY` generated uniquely for production (startup fails if missing/weak).
- [ ] **Keys backed up outside the server:** `.env.prod` (`SECRET_KEY`, `FILE_ENCRYPTION_KEY`, `FACE_BACKUP_KEY`) stored in an encrypted off-server vault (losing keys makes stored images, face backups, and tokens unrecoverable).
- [ ] **SMTP configured:** Production SMTP credentials verified for password-reset emails (`POST /password-resets`).

## 3. Infrastructure, Worker & Backups
- [ ] **Database migrated cleanly:** `alembic upgrade head` applied and `alembic check` reports no drift.
- [ ] **Single worker running:** Exactly one `worker` container active (`docker compose ps` shows `worker` Up; logs show `Worker started` and `Scheduler started`).
- [ ] **Backups scheduled & restore-tested:** Automated off-server backups verified for both PostgreSQL (`pgdata_prod`) and `/data/private_storage` (`storage_prod`) per [`docs/DEPLOY.md`](DEPLOY.md).

## 4. Mobile & External Integration Verification
- [ ] **Firebase FCM tested on target phones:** Real `secrets/firebase.json` deployed (`chmod 600`) and `dose_update`, `invitation`, and silent `schedule_sync` verified end-to-end on physical Android/iOS target phones ([`docs/FCM_SETUP.md`](FCM_SETUP.md), `ACD-10`, `RSK-07`).
- [ ] **Flutter app integrated against frozen contract:** Mobile build validated against [`docs/API_CONTRACT.md`](API_CONTRACT.md), [`docs/openapi.json`](openapi.json), and [`docs/FLUTTER_HANDOFF.md`](FLUTTER_HANDOFF.md) (including refresh-token rotation and offline dose sync).

## 5. Governance, Testing & Sign-off (`LR-01`, `LR-02`, `D-22`)
- [ ] **Legal & ethics review completed (`LR-01`, `LR-02`, `ER-01`, `ER-02`):** Applicable data-protection/privacy laws, informed consent procedures, and model/library licences reviewed and approved with supervisor guidance.
- [ ] **Software Testing Document updated (`D-22`):** Measured API/OCR/face latency limits (`NFR-01`–`NFR-03`), accuracy benchmarks (`NFR-04`), and confirmed cosine-similarity threshold recorded in the Software Testing Document.
- [ ] **Security checklist signed off:** All `SEC-01`–`SEC-13` controls verified per [`docs/SECURITY_CHECKLIST.md`](SECURITY_CHECKLIST.md).
- [ ] **Automated quality gates green:** `ruff check app tests` clean and full `pytest -q` passing on both SQLite and PostgreSQL.

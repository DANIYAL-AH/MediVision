# Phase 9 Report: Contract Freeze, Flutter Hand-off, and Deployment

**Branch:** `feature/phase-0-1` (base commit `9575064 Complete Phases 2 through 5`, preserving uncommitted Phase 6–8 work)  
**Date:** 2026-12-05

## Done

1. **API Contract Freeze & OpenAPI Export (`docs/API_CONTRACT.md`, `docs/openapi.json`):**
   - Verified live routes and schemas directly via `app.openapi()` (avoiding direct `app.routes` iteration due to `_IncludedRouter` wrappers in the installed FastAPI version).
   - Exported `docs/openapi.json` (`93,255` bytes; **42** paths, **51** operations, **47** component schemas; `Elderly API` `1.0.0`).
   - Regenerated `docs/API_CONTRACT.md` header/metadata from `app.openapi()` (`51` operations across `42` paths, `47` schemas, `ENV=prod` `/docs` and `/openapi.json` disabled).

2. **Flutter Hand-off Guide (`docs/FLUTTER_HANDOFF.md`):**
   - Documented base URLs per environment, `flutter_secure_storage` token storage (`30`-day normal vs `365`-day sliding paired-phone refresh window, `60`-min access token TTL), single-flight `POST /sessions/refresh` flow with the **"save the new refresh token first"** rule, standard `{"detail": {"code", "message"}}` error format, and the complete error-code catalog (`37` unique `(status, code)` pairs from `api_error` calls plus `validation_error`, fallback `error`, and `/health` `503`).
   - Documented offline dose answers (`POST /doses/{dose_id}/status` with UTC `responded_at`, `409 too_early`, `409 too_late`, `422 future_time`, `422 window_open`, `late: true`, `NotConfirmed` override, idempotency), FCM message types (`dose_update`, `invitation`, silent `schedule_sync`), paired-phone refresh (`GET /profile` `features`, `GET /enrolments`, `GET /enrolments/{id}/signature` + MobileFaceNet preprocessing parity), and Patient vs. Caregiver endpoint matrix.

3. **Production Docker, Compose, Caddy & `.gitignore` (`Dockerfile`, `docker-compose.yml`, `Caddyfile`, `.gitignore`):**
   - Added `.env.prod` to `.gitignore`.
   - Updated `Dockerfile` (`WORKDIR /srv`, non-root `appuser` owning `/data/private_storage` and `/srv`, `--proxy-headers --forwarded-allow-ips=*`).
   - Updated `docker-compose.yml` with the 4-service stack (`db` PostgreSQL 16 with healthcheck, `api`, single `worker`, `caddy` HTTPS proxy on `80`/`443`), shared `storage_prod:/data/private_storage`, read-only `./secrets:/run/secrets:ro` (`FCM_CREDENTIALS_PATH=/run/secrets/firebase.json`, optional when `firebase.json` is absent), and `.env.prod` env-file loading.
   - Populated `Caddyfile` with `{$DOMAIN:localhost}`, `request_body { max_size 12MB }`, and `reverse_proxy api:8000`.

4. **Isolated Docker & Caddy Production Smoke Test:**
   - Built and launched an isolated Compose project (`-p medivision_p9_smoke`) using a temporary `.env.prod` (`ENV=prod`, `DOMAIN=localhost`, generated secrets) without touching `medivision_pg_dev` or its volumes.
   - Verified `alembic upgrade head`, `alembic current`, and `alembic check` inside `api`; verified `https://localhost/health` returned `200`, `/docs` and `/openapi.json` returned `404` under `ENV=prod`, weak `SECRET_KEY` failed startup with `RuntimeError`, and `worker` started and remained running.
   - Stopped and removed the isolated smoke containers/network (`docker compose -p medivision_p9_smoke down`, no destructive volume flags), deleted temporary `.env.prod` and empty `secrets/`, and confirmed `medivision_pg_dev` remained `Up (healthy)`.

5. **Deployment & Release Documentation (`docs/DEPLOY.md`, `docs/RELEASE_CHECKLIST.md`, `README.md`):**
   - Created `docs/DEPLOY.md` (server setup, `.env.prod` template, initial deploy/migration, PostgreSQL + `storage_prod` backup & restore commands, update procedure, single-worker monitoring).
   - Created `docs/RELEASE_CHECKLIST.md` (mandatory replacement of stub engines or explicit **DEMO ONLY** marking, HTTPS, off-server key backups, physical-device FCM tests, `LR-01`/`LR-02` legal & ethics review, `D-22` Software Testing Document metrics).
   - Updated `README.md` with links to all Phase 9 hand-off, deployment, and checklist documents.

6. **Verification:**
   - `ruff check app tests` clean; full suite (`122 passed`) green on both SQLite and PostgreSQL (`medivision_dev_test`).

## Files Changed

- **Modified (Phase 9):**
  - `docs/API_CONTRACT.md`
  - `Dockerfile`
  - `docker-compose.yml`
  - `Caddyfile`
  - `README.md`
  - `.gitignore` (added `.env.prod`)
- **Added (Phase 9):**
  - `docs/openapi.json` (`42` paths, `51` operations, `47` schemas, `93,255` bytes)
  - `docs/FLUTTER_HANDOFF.md`
  - `docs/DEPLOY.md`
  - `docs/RELEASE_CHECKLIST.md`
  - `docs/phase-reports/PHASE_9.md` (this report)
- **Preserved Untouched:**
  - All `app/**`, `tests/**`, `alembic/**`, and `.github/**` files.
  - Uncommitted Phase 6–8 work: `app/routers/caregiver.py`, `app/routers/face.py`, `app/services/push.py`, `tests/conftest.py`, `docs/FACE_ENGINE.md`, `docs/FCM_SETUP.md`, `docs/SECURITY_CHECKLIST.md`, `docs/phase-reports/PHASE_6.md`, `PHASE_7.md`, `PHASE_8.md`, `tests/test_deletion_extra.py`, `tests/test_face_extra.py`, `tests/test_notifications.py`.

## Commands Run and Real Results

### 1. OpenAPI Export
- `.\.venv\Scripts\python.exe -c "... app.openapi() ..."` -> `EXPORTED_OK paths= 42 ops= 51 schemas= 47 bytes= 93255`

### 2. Isolated Docker / Caddy Production Smoke Test (`-p medivision_p9_smoke`)
- `docker compose -p medivision_p9_smoke build` -> exit `0` (`medivision_p9_smoke-api` and `medivision_p9_smoke-worker` built)
- `docker compose -p medivision_p9_smoke up -d` + `docker compose -p medivision_p9_smoke ps`:
  - `db`: `Up (healthy)` | `api`: `Up` | `worker`: `Up` | `caddy`: `Up` (`80`, `443`)
- `docker compose -p medivision_p9_smoke exec -T api alembic upgrade head / current / check`:
  - `148e182823c0 (head)`
  - `No new upgrade operations detected.`
- Caddy HTTPS checks (`https://localhost` with `verify=False` for internal self-signed cert):
  - `/health` -> `200 {"status":"ok","database":"connected"}`
  - `/docs` -> `404 {"detail":{"code":"error","message":"Not Found"}}`
  - `/openapi.json` -> `404 {"detail":{"code":"error","message":"Not Found"}}`
- Weak `SECRET_KEY` check (`docker compose -p medivision_p9_smoke run --rm --no-deps -e SECRET_KEY=weak api python -c "import app.main"`):
  - Exit `1`: `RuntimeError: Unsafe production configuration: SECRET_KEY must be a random value of at least 32 characters`
- Worker logs (`docker compose -p medivision_p9_smoke logs worker --tail 20`):
  - `elderly.worker Worker started`, `apscheduler.scheduler Scheduler started` (container remained `Up` throughout)
- Cleanup & dev DB preservation:
  - `docker compose -p medivision_p9_smoke down`, deleted temporary `.env.prod` and empty `secrets/`
  - `docker ps --filter "name=medivision_pg_dev"` -> `medivision_pg_dev Up About an hour (healthy)`

### 3. Lint & Full Test Suites (Post-Final Edits)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!` (exit `0`)
- SQLite (`.\.venv\Scripts\pytest.exe -q`) -> `122 passed, 11 warnings in 109.47s (0:01:49)` (exit `0`)
- PostgreSQL (`TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"`, `.\.venv\Scripts\pytest.exe -q`) -> `122 passed, 11 warnings in 131.53s (0:02:11)` (exit `0`)

### 4. Exact Final Git Status (`git status -sb`)
```text
## feature/phase-0-1...origin/feature/phase-0-1
 M .gitignore
 M Caddyfile
 M Dockerfile
 M README.md
 M app/routers/caregiver.py
 M app/routers/face.py
 M app/services/push.py
 M docker-compose.yml
 M docs/API_CONTRACT.md
 M tests/conftest.py
?? docs/DEPLOY.md
?? docs/FACE_ENGINE.md
?? docs/FCM_SETUP.md
?? docs/FLUTTER_HANDOFF.md
?? docs/RELEASE_CHECKLIST.md
?? docs/SECURITY_CHECKLIST.md
?? docs/openapi.json
?? docs/phase-reports/PHASE_6.md
?? docs/phase-reports/PHASE_7.md
?? docs/phase-reports/PHASE_8.md
?? docs/phase-reports/PHASE_9.md
?? tests/test_deletion_extra.py
?? tests/test_face_extra.py
?? tests/test_notifications.py
```

## Tests Added

- None (per `docs/prompts/PHASE_9.md`: `New tests to write: none`).

## Deployment Limitations & External Dependencies

- **Local smoke test != live production deployment:** Passing the local `localhost` Caddy smoke test confirms container packaging, migrations, reverse-proxy routing, and `ENV=prod` startup guards only. Real server deployment still requires `D-23` answers (VM/hosting, DNS domain, SMTP credentials, off-server backup storage, and real Firebase credentials).
- **Stub engines:** `OCR_ENGINE=stub` and `FACE_ENGINE=stub` remain configured until `MS-05` models (`TrOCR`/`PaddleOCR` and `MobileFaceNet` + `OnnxFaceEngine.detect_and_crop`) are integrated.
- **No container-native ML libs in `requirements.txt`:** `requirements-ml.txt` is intentionally separate until `MS-05` model weights are finalized.

## Remaining Release Blockers

1. **`D-23` Infrastructure & Secrets:** Hosting VM, domain name, production SMTP service, off-server backup target, and real `secrets/firebase.json`.
2. **`D-19` & `MS-05` AI Models:** Confirm and integrate production OCR (`TrOCR` + `PaddleOCR`) and Face (`MobileFaceNet` + `detect_and_crop`) engines (or ship explicitly marked **DEMO ONLY**).
3. **`D-22` Software Testing Document:** Record latency limits, accuracy benchmarks, and confirmed face similarity threshold.
4. **`LR-01` / `LR-02` Governance:** Record model/dataset licences and complete legal/ethics review before real user data.
5. **Physical Device FCM & Flutter Integration:** Verify push notifications and offline sync end-to-end on target Android/iOS phones.

## Manual Checks (for the human — Real Server Deployment)

Once `D-23` is decided on your target server, follow `docs/DEPLOY.md` and `docs/RELEASE_CHECKLIST.md`:
1. Provision Ubuntu + Docker, open ports `80`/`443`, clone repo, create `secrets/` (add `firebase.json` when ready), and populate `.env.prod` (`ENV=prod`, `DOMAIN=<real-domain>`, generated keys).
2. Run `docker compose build`, `docker compose up -d`, `docker compose exec api alembic upgrade head`, and `alembic check`.
3. Verify `https://<real-domain>/health` (`200`) with a valid Let's Encrypt cert, `/docs` (`404`), single `worker` running, and test one PostgreSQL + `storage_prod` backup/restore cycle.

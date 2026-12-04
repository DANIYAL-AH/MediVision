# Phase 1 Report: Accounts, Sessions and Profile (UC-01, UC-03)

**Branch:** `phase-0-reconcile` (after Phase 0 baseline commit `e82b6b6`)  
**Date:** 2026-12-03

## Done

1. **Phase 0 Final Cleanup (pre-Phase 1):**
   - Restored out-of-scope modifications inside `reference/elderly-backend/` (`app/core/types.py`, `tests/conftest.py`) and removed untracked `reference/elderly-backend/pytest.ini`.
   - Verified `app/models.py` matches `reference/elderly-backend/app/models.py`, `app/config.py` and `app/database.py` remain deleted, and `alembic check` reports no schema drift against PostgreSQL (`148e182823c0 (head)`).
   - Set `SMTP_FROM=no-reply@example.com` in `.env` (gitignored) and committed the Phase 0 baseline (`e82b6b6`, `"chore(phase-0): reconcile schema, core config, migrations, and CI"`).
2. **Design Document & API Contract Audit:**
   - Compared all 11 Phase 1 endpoints (`POST /accounts`, `POST /sessions`, `POST /sessions/refresh`, `DELETE /sessions`, `POST /password-resets`, `PUT /password-resets`, `GET /profile`, `PUT /profile`, `PUT /display-settings`, `PUT /device-tokens`, `GET /health`) against UC-01, UC-03, Figures 4.23 & 4.25 in `docs/DESIGN_DOCUMENT.txt`, `docs/DECISIONS.md`, and `docs/API_CONTRACT.md`. All routes, schemas, and `{"detail": {"code", "message"}}` error shapes match.
   - Confirmed in `app/core/security.py` and `app/routers/account.py` that `sign_in` always runs Argon2id `verify_password(stored or DUMMY_HASH, body.password)` for unknown or passwordless emails.
   - Confirmed across `app/` that no log statement prints passwords, JWTs, refresh tokens, or password/token hashes (only `app/services/mailer.py` logs the 6-digit reset code at `WARNING` strictly in `dev`/`test` when `smtp_host` is unconfigured).
3. **Bug Fixes Applied (within Phase 1 IN SCOPE):**
   - `app/routers/account.py` (`request_reset`): cleared `_reset_failures.pop(user.account_id, None)` when issuing a new reset code so prior failed guesses on an old code do not burn a newly issued code early.
   - `app/schemas.py` (`Name`): switched to `StringConstraints(strip_whitespace=True, min_length=1, max_length=120)` so whitespace-only names are rejected with `422 validation_error` instead of storing an empty string.
4. **Tests Added & Verified on SQLite and PostgreSQL:**
   - Created `tests/test_accounts_extra.py` (13 test cases covering all 11 required Phase 1 behaviors plus whitespace-only name validation).
   - Verified all Phase 1 existing tests (`7 passed, 9 deselected`) and all new tests (`13 passed`) on both SQLite and PostgreSQL (`medivision_dev_test`), and confirmed `ruff check app tests` passes cleanly.

## Files Changed

- **Modified (Phase 1 IN SCOPE):**
  - `app/routers/account.py`
  - `app/schemas.py`
- **Added (Phase 1 IN SCOPE):**
  - `tests/test_accounts_extra.py`
  - `docs/phase-reports/PHASE_1.md`
- **Local gitignored config updated:**
  - `.env` (`SMTP_FROM=no-reply@example.com`)

## Commands Run and Real Results

### 1. Schema & Phase 0 Commit Verification
- `git add -A ; git commit -m "chore(phase-0): reconcile schema, core config, migrations, and CI"` -> `[phase-0-reconcile e82b6b6]`
- `alembic current` -> `148e182823c0 (head)`
- `alembic check` -> `No new upgrade operations detected.`

### 2. Lint (`ruff`)
- `.\.venv\Scripts\ruff.exe check app tests` -> `All checks passed!`

### 3. Tests on SQLite (`sqlite:///./test_elderly.db`)
- `.\.venv\Scripts\pytest.exe -q tests/test_auth.py tests/test_fixes.py -k "register or duplicate or plain_text or reset_code or protected or fix02_refresh or profile_editing"`
  - `7 passed, 9 deselected, 1 warning in 6.43s`
- `.\.venv\Scripts\pytest.exe -q tests/test_accounts_extra.py`
  - `13 passed, 1 warning in 12.81s`

### 4. Tests on PostgreSQL (`postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test`)
- `$env:TEST_DATABASE_URL="postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"; .\.venv\Scripts\pytest.exe -q tests/test_auth.py tests/test_fixes.py -k "register or duplicate or plain_text or reset_code or protected or fix02_refresh or profile_editing"`
  - `7 passed, 9 deselected, 1 warning in 6.40s`
- `.\.venv\Scripts\pytest.exe -q tests/test_accounts_extra.py`
  - `13 passed, 1 warning in 14.27s`

### 5. Scope Check (`git status --short`)
- `M app/routers/account.py`
- `M app/schemas.py`
- `?? tests/test_accounts_extra.py`
- `?? docs/phase-reports/PHASE_1.md`

## Tests Added

In `tests/test_accounts_extra.py` (13 test cases):
1. `test_email_stored_lowercase_and_duplicate_case_insensitive`: verifies email normalization on `POST /accounts` and `409 email_taken` on mixed-case/lowercase duplicates.
2. `test_password_length_limits_rejected_with_validation_error[1234567]`: rejects 7-char passwords on `POST /accounts` and `PUT /password-resets` with `422 validation_error`.
3. `test_password_length_limits_rejected_with_validation_error[a*129]`: rejects 129-char passwords on `POST /accounts` and `PUT /password-resets` with `422 validation_error`.
4. `test_whitespace_only_name_rejected`: rejects whitespace-only names on `POST /accounts` and `PUT /profile` with `422 validation_error`.
5. `test_multiple_null_email_users_coexist`: verifies multiple caregiver-created style `User` rows with `email=None` coexist under the PostgreSQL unique index.
6. `test_refresh_token_cannot_be_reused_after_rotation`: verifies old refresh token returns `401 invalid_token` after rotation.
7. `test_expired_session_returns_401_invalid_token`: verifies expired session returns `401 invalid_token` on `GET /profile` and `POST /sessions/refresh`.
8. `test_revoked_session_cannot_refresh`: verifies revoked session returns `401 invalid_token` on `POST /sessions/refresh`.
9. `test_reset_code_is_hashed_in_db`: verifies plain 6-digit reset code is never stored in `password_reset_codes` (stored as 64-char keyed HMAC hash).
10. `test_five_wrong_reset_codes_burn_the_code`: verifies 5 wrong codes mark the code `used=True`, rejecting a 6th attempt even with the real code, and verifies a fresh `POST /password-resets` clears failure tracking.
11. `test_unknown_email_reset_returns_same_202_response`: verifies `POST /password-resets` returns identical `202` status and JSON for registered and unknown emails without creating a reset row.
12. `test_put_device_tokens_updates_owner_when_reused`: verifies `PUT /device-tokens` reassigns `account_id` and updates `platform` when another user sends the same FCM token.
13. `test_rate_limit_returns_429_when_enabled`: verifies `rate_limit` returns `429 too_many_requests` when `RATE_LIMIT_ENABLED=true`.

## Manual Checks (for the human — Swagger UI)

Start the API with `.\.venv\Scripts\uvicorn.exe app.main:app --reload` and open `http://127.0.0.1:8000/docs`:
1. **Register & Profile:** Register a `Patient` and a `Caregiver` via `POST /accounts`; sign in via `POST /sessions`; click **Authorize** with the Patient's `access_token`; verify `GET /profile` returns `200`.
2. **Password Reset (Dev Log):** Call `POST /password-resets` for the registered email; copy the 6-digit code from the Uvicorn console warning log (`SMTP not configured. DEV ONLY: reset code for ... is ...`); call `PUT /password-resets` with the code and a new password; confirm `POST /sessions` fails (`401`) with the old password and succeeds (`200`) with the new password.
3. **Refresh & Sign-Out:** Sign in via `POST /sessions`; call `POST /sessions/refresh` once (`200`), then call it a second time with the **old** refresh token (`401 invalid_token`); authorize with the new access token, call `DELETE /sessions` (`204`), then call `GET /profile` (`401 invalid_token`).

## Open Questions

- None for Phase 1. (Reminder: the 2 `tests/test_medicines.py` failures recorded in `docs/phase-reports/PHASE_0.md` remain intentionally deferred to Phase 5.)

## Risks

- `_reset_failures` in `app/routers/account.py` and `_hits` in `app/core/deps.py` are in-memory per-process structures (as designed for a single API worker process); scaling to multiple API processes later would require moving rate-limit and reset-attempt counters to shared storage.
- `Name` in `app/schemas.py` is shared by `PatientProfileIn` and `EnrolmentIn`, so whitespace-only names are now rejected there as well (intended and safe).

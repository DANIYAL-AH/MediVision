# PHASE 1: Accounts, sessions and profile (UC-01, UC-03)

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 1: Accounts, sessions and profile (UC-01, UC-03)
DESIGN DOCUMENT REFERENCES: UC-01, UC-03; FR-01 to FR-05, FR-38, FR-39; NFR-05; SEC-04; Figures 4.23 and 4.25; decisions D-03, D-04, D-05, D-08, D-09, D-16.

GOAL
Registration, sign-in with revocable sessions and refresh tokens, sign-out, password reset by emailed one-time code, patient profile, display settings and device-token registration are verified against real PostgreSQL and covered by tests.

IN SCOPE (touch only these)
- app/core/*.py
- app/models.py (User, UserSession, PasswordResetCode, DeviceToken)
- app/schemas.py (account part)
- app/routers/account.py (everything except the /deletion-requests routes)
- app/services/mailer.py
- app/main.py
- tests/test_auth.py, tests/test_fixes.py, new tests/test_accounts_extra.py

ENDPOINTS COVERED
- POST /accounts
- POST /sessions
- POST /sessions/refresh
- DELETE /sessions
- POST /password-resets
- PUT /password-resets
- GET /profile
- PUT /profile
- PUT /display-settings
- PUT /device-tokens
- GET /health

TASKS (in this order)
1. Read the in-scope files and compare each endpoint with Figures 4.23 and 4.25 in docs/DESIGN_DOCUMENT.txt (use the text around them) and docs/API_CONTRACT.md. List any mismatch BEFORE coding.
2. Run the selected existing tests on SQLite then PostgreSQL. Fix real bugs only.
3. Add tests/test_accounts_extra.py covering: email stored lower-case and duplicate detected case-insensitively; password shorter than 8 and longer than 128 rejected with code validation_error; two caregiver-created style users with NULL email can coexist on PostgreSQL (unique index allows several NULLs); refresh token cannot be reused after rotation; expired session returns 401 invalid_token; revoked session cannot refresh; reset code is hashed in the database (the plain code never appears in the table); 5 wrong reset codes burn the code; unknown email on POST /password-resets gives the same 202 answer as a known email; PUT /device-tokens updates the owner when the same token is sent by another user; rate limiting returns 429 when RATE_LIMIT_ENABLED=true (test it by calling the limiter dependency directly or by a dedicated test setting).
4. Confirm by reading the code that sign-in verifies against DUMMY_HASH for unknown emails (same timing) and that no log line prints a password, token or hash.
5. Do not change the routes or the error format.

TESTS
- Existing tests that must pass: `pytest -q tests/test_auth.py tests/test_fixes.py -k "register or duplicate or plain_text or reset_code or protected or fix02_refresh or profile_editing"` plus the new tests
- New tests to write: tests/test_accounts_extra.py as listed in TASKS

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- Swagger: register a Patient and a Caregiver; sign in; Authorize with the access token; GET /profile works
- Request a password reset; read the 6-digit code from the server log (SMTP is empty in dev); reset; old password fails, new password works
- Sign in, call POST /sessions/refresh once (works), twice with the old token (401), DELETE /sessions then GET /profile (401)

OUT OF SCOPE (do not do these)
- caregiver links, wallet, medicines, OCR, doses, faces
- real SMTP delivery (only the dev log path is tested)
- the /deletion-requests routes (Phase 8)

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_1.md written

DELIVERABLES
- All endpoints above verified on PostgreSQL
- tests/test_accounts_extra.py
- docs/phase-reports/PHASE_1.md with the Swagger checks you could not run yourself marked as 'for the human'

STOP AND ASK ME IF
- a Design Document figure and the code disagree; you want to change a token lifetime or password rule (D-03, D-04).

FINAL REPORT: save docs/phase-reports/PHASE_1.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

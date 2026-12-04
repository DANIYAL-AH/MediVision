# AGENTS.md: Elderly (repo folder: MediVision)

## Mission (do not drift)
Build the BACKEND of "Elderly": a Flutter mobile app that helps elderly patients and their caregivers manage a
Personal Health Wallet, medicine reminders (with OCR of prescriptions), caregiver permissions, and offline face
recognition of familiar people. The backend is Python FastAPI + PostgreSQL. Nothing else is in scope.

Source of truth, in this order (if two conflict, the earlier one wins):
1. docs/DESIGN_DOCUMENT.txt  (the approved Design Document)
2. docs/DECISIONS.md          (items the Design Document leaves open, with the agreed default)
3. reference/elderly-backend/ (reference implementation: compiled and linted, NOT yet run against PostgreSQL)
4. docs/API_CONTRACT.md and this file
If something is still unclear: STOP and ask. Do not guess, do not invent requirements.

## Locked stack
Python 3.12, FastAPI (plain `def` routes), SQLAlchemy 2.0 + psycopg 3, Alembic, PostgreSQL 16 (Docker for dev),
Pydantic v2, argon2-cffi (Argon2id), PyJWT, cryptography (Fernet), firebase-admin (FCM), smtplib, APScheduler
(one worker process), Pillow, pytest + httpx + ruff.
NEVER introduce: bcrypt, passlib, python-jose, Firestore/Realtime Database, any second primary database, public file URLs.

## Non-negotiable rules (each comes from the Design Document)
1. Permission checks live ONLY in app/services/permission.py. Routers call it; no ad-hoc role or ownership checks. (SEC-01, SEC-02)
2. Passwords: Argon2id only. Reset codes, pairing codes and refresh tokens are stored only as keyed HMAC hashes. (NFR-05, SEC-04)
3. Prescription images and face data: private storage only, returned only by permission-checked endpoints. (NFR-07, SEC-05)
4. OCR results are always Unreviewed until a person confirms them. Reminders exist only for Confirmed medicines. (FR-23, FR-24, SEC-08)
5. A dose with no answer after 60 minutes is NotConfirmed, never Taken. A real late answer is kept with late=true. (FR-27, SEC-09)
6. Face recognition runs ONLY on the phone. The backend does enrolment (consent first), signature creation, encrypted backup,
   and read access for a paired phone. No recognise endpoint. Faces are never used to sign in. (FR-37, SEC-07)
7. Audit entries only for: permission change, link revoke, medicine confirmation, face enrol/remove, profile removal.
   Store ids and action names only, never health details. (FR-42)
8. Push notification text is general: no medicine names, no doses. (PR-02, SEC-11)
9. Account deletion: 7-day grace period, then delete all data and files; audit entries are kept 1 year. (FR-43, PR-04)
10. The system never diagnoses, prescribes, or advises dose changes (SR-01). Fall detection and voice assistant are excluded.
    Do NOT add features that are not in the Design Document (for example low-stock or appointment notifications, extra Wallet fields).
    Put such ideas in docs/DECISIONS.md as proposals instead.
11. Schema = the 17 tables in app/models.py. Change it ONLY with a new Alembic migration and only after the human approves.
    Never edit a migration that was already applied. All times are timezone-aware UTC. All ids are UUID.
12. Routes and the error format {"detail": {"code", "message"}} follow docs/API_CONTRACT.md. Do not rename routes.

## How to work
- Use Planning mode: write the plan first, wait for approval, then implement.
- One phase at a time. Open docs/prompts/PHASE_N.md; stay inside its scope list; do not touch other files.
- Prefer adapting reference/ over writing new code. Keep functions small, typed, synchronous.
- Never weaken, skip or delete a test to make it pass. If a test looks wrong, explain why and ask.
- Before saying "done" run: `ruff check app tests` and `pytest -q`; after Phase 0 also run pytest against PostgreSQL (TEST_DATABASE_URL).
- Ask before any destructive command: `docker compose down -v`, DROP/TRUNCATE, `git reset --hard`, force push, deleting migrations.
- Never commit secrets (.env, firebase json, keys). Only .env.example is committed.
- Be honest about what you ran and what you did not. Paste real failing output. Never claim success without running.
- End every task with a report: Done / Files changed / Commands run and results / Open questions / Risks.
  Save it as docs/phase-reports/PHASE_N.md.

## Commands (Windows PowerShell, venv active)
- Start DB:      docker compose -f docker-compose.dev.yml up -d
- Migrate:       alembic upgrade head ; alembic current ; alembic check
- Run API:       uvicorn app.main:app --reload
- Run worker:    python -m app.worker
- Lint, tests:   ruff check app tests ; pytest -q
- Tests on PG:   $env:TEST_DATABASE_URL="postgresql+psycopg://USER:PASS@localhost:5432/DBNAME_test"; pytest -q
- Schema check:  Get-Content scripts\check_schema.sql | docker compose -f docker-compose.dev.yml exec -T db psql -U USER -d DBNAME

# PHASE 0: Foundation and schema reconciliation

> How to use: open a NEW agent conversation in Antigravity or Cursor, choose **Planning mode**, and paste everything below the line.
> When the agent shows its plan, read it, ask for changes, and only then approve. Run the gate commands yourself at the end.

---

You are working on the Elderly backend (repo folder MediVision). First read AGENTS.md, docs/DECISIONS.md and docs/API_CONTRACT.md, then the parts of docs/DESIGN_DOCUMENT.txt named below. Work in Planning mode: write an implementation plan and WAIT for my approval before changing any file.

PHASE 0: Foundation and schema reconciliation
DESIGN DOCUMENT REFERENCES: Chapter 4 data design (Table 4.20, Figure 4.41), Table 5.7 and 5.8 (tools). No use cases yet.

GOAL
Make the repository match the APPROVED schema (reference/elderly-backend/app/models.py, 17 tables), run on the Docker PostgreSQL, create the schema only through Alembic, and get the whole reference test-suite green on SQLite and PostgreSQL. After this phase the foundation is frozen.

IN SCOPE (touch only these)
- whole repository root (app/, tests/, scripts/, alembic/, alembic.ini, requirements*.txt, .env.example, .gitignore, .github/workflows/ci.yml, README.md)
- docker-compose.dev.yml (only to align names and ports; show a diff first)

TASKS (in this order)
1. STEP A, INSPECT ONLY (change nothing). Report: (1) repo tree, 2 levels; (2) tables and columns in the current app/models.py and alembic/versions/*, each marked same-as-reference / different / missing / extra, especially: table and primary-key names, text_size type, CHECK constraints, lower/upper-case enum values, and whether user_sessions, device_tokens, feature_settings, wallet_records, medicine_records, face_enrolments, audit_entries, deletion_requests exist; (3) whether requirements*.txt contains passlib, bcrypt or python-jose; (4) the DB service name, database, user and port in docker-compose.dev.yml and whether the container is healthy. THEN STOP AND WAIT for my decision.
2. STEP B, only after I approve. Copy from reference/elderly-backend into the repo root: app/**, tests/**, scripts/**, alembic/env.py, alembic/script.py.mako, alembic.ini, requirements*.txt. Do not overwrite docker-compose*.yml, Dockerfile, Caddyfile or .github/ without showing me the diff first. Merge .gitignore and .env.example (keep names SECRET_KEY, DATABASE_URL, FCM_CREDENTIALS_PATH, STORAGE_DIR, FILE_ENCRYPTION_KEY, FACE_BACKUP_KEY).
3. Make DATABASE_URL in .env.example point to the compose database (host localhost, driver postgresql+psycopg).
4. Remove passlib, bcrypt and python-jose everywhere (requirements and code). `grep -rniE 'passlib|bcrypt|jose' .` must find nothing outside docs/.
5. ASK ME before any destructive step. If the current DB uses the old schema: `docker compose -f docker-compose.dev.yml down -v`, delete the old alembic/versions/*.py, start the DB, then `alembic revision --autogenerate -m "initial schema"`. Read the generated file: it must create exactly 17 tables, contain `import app.core.types`, and have no stray drop statements. Then `alembic upgrade head`.
6. Run scripts/check_schema.sql through docker compose exec and compare with the expected values written in that file (17 tables + alembic_version, 100 columns, 17 foreign keys, audit_entries and deletion_requests absent from the FK list, section 7 returns no rows, section 8 as expected).
7. Run `alembic check`: it must report no drift between models and database.
8. Change tests/conftest.py so that `TEST_DATABASE_URL` (if set) is used instead of the SQLite file, and add a short README section: how to create the test database (`CREATE DATABASE <name>_test;`) and how to run tests on it.
9. Copy docs/ci.yml.example to .github/workflows/ci.yml (adapt names).
10. Run the FULL test-suite on SQLite, then on PostgreSQL. Fix PostgreSQL-specific problems in this phase (types, JSON, UUID, timezone, FK order). If a failure is a domain bug (not a PostgreSQL or setup problem), do NOT fix it here: record it in the report under the phase that owns it (1 to 8).

TESTS
- Existing tests that must pass: `pytest -q` (all 34 tests) on SQLite; then the same on PostgreSQL
- New tests to write: only the conftest change; no new product tests in this phase

MANUAL CHECKS (I will do these in Swagger; give me the exact steps)
- `uvicorn app.main:app --reload`, open http://127.0.0.1:8000/health (200) and /docs (Swagger lists the routes)
- `alembic current` shows one revision at head

OUT OF SCOPE (do not do these)
- any new endpoint or feature
- changing the approved schema
- Flutter, OCR models, FCM

DONE MEANS (all must be true)
- `ruff check app tests` is clean
- the listed tests pass on SQLite (`pytest -q ...`) AND on PostgreSQL (`TEST_DATABASE_URL`)
- no file outside IN SCOPE was changed (show `git status`)
- docs/phase-reports/PHASE_0.md written

DELIVERABLES
- Repo = approved schema; one initial migration creating 17 tables
- check_schema.sql output pasted in the report and matching the expected values
- CI workflow file; README with run + test instructions
- docs/phase-reports/PHASE_0.md including a list of any test failures and the phase that owns each

STOP AND ASK ME IF
- the current database holds data that matters; a test fails and you cannot tell if the test or the code is wrong; docker or alembic errors you cannot resolve in 2 attempts.

FINAL REPORT: save docs/phase-reports/PHASE_0.md with: Done / Files changed / Commands run and their real results / Tests added / Open questions / Risks. Do not say 'done' without having run the commands.

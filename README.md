# Elderly / MediVision Backend

FastAPI + PostgreSQL backend for the Elderly app (Personal Health Wallet, Medicine Reminders & OCR, Caregiver Permissions, and encrypted Face Enrolment backup).

## Prerequisites

- Python 3.12
- Docker Desktop (for PostgreSQL 16)

## Setup

1. Create and activate a virtual environment, then install dependencies:

   ```powershell
   python -m venv .venv
   .\.venv\Scripts\Activate.ps1
   pip install -r requirements-dev.txt
   ```

2. Create `.env` from `.env.example` and generate strong local secrets for `SECRET_KEY`, `FILE_ENCRYPTION_KEY`, and `FACE_BACKUP_KEY`:

   ```powershell
   Copy-Item .env.example .env
   python -c "import secrets; print('SECRET_KEY=' + secrets.token_urlsafe(48))"
   python -c "from cryptography.fernet import Fernet; print('FILE_ENCRYPTION_KEY=' + Fernet.generate_key().decode()); print('FACE_BACKUP_KEY=' + Fernet.generate_key().decode())"
   ```

3. Start the PostgreSQL development container and apply Alembic migrations:

   ```powershell
   docker compose -f docker-compose.dev.yml up -d
   alembic upgrade head
   alembic current
   alembic check
   ```

4. Verify the 17-table schema:

   ```powershell
   Get-Content scripts\check_schema.sql | docker compose -f docker-compose.dev.yml exec -T db psql -U medivision -d medivision_dev
   ```

## Run the API and Worker

```powershell
uvicorn app.main:app --reload
```

- Health check: `http://127.0.0.1:8000/health`
- Swagger UI (non-prod): `http://127.0.0.1:8000/docs`

Run the background dose/deletion worker in a separate terminal:

```powershell
python -m app.worker
```

## Lint and Tests

Run linting:

```powershell
ruff check app tests
```

Run the test suite on SQLite (default):

```powershell
pytest -q
```

### Running Tests on PostgreSQL

Create a dedicated test database (its name **must** end with `_test`; `tests/conftest.py` refuses any non-`_test` PostgreSQL database):

```powershell
docker compose -f docker-compose.dev.yml exec -T db psql -U medivision -d medivision_dev -c "CREATE DATABASE medivision_dev_test;"
```

Run the full test suite against PostgreSQL:

```powershell
$env:TEST_DATABASE_URL = "postgresql+psycopg://medivision:medivision_dev_pass@localhost:5432/medivision_dev_test"
pytest -q
Remove-Item Env:TEST_DATABASE_URL
```

## Documentation & Hand-off

- **Frozen API Contract & OpenAPI:** [`docs/API_CONTRACT.md`](docs/API_CONTRACT.md) and [`docs/openapi.json`](docs/openapi.json)
- **Flutter Integration Guide:** [`docs/FLUTTER_HANDOFF.md`](docs/FLUTTER_HANDOFF.md)
- **Production Deployment & Backups:** [`docs/DEPLOY.md`](docs/DEPLOY.md) (`Dockerfile`, `docker-compose.yml`, `Caddyfile`)
- **Release & Security Checklists:** [`docs/RELEASE_CHECKLIST.md`](docs/RELEASE_CHECKLIST.md) and [`docs/SECURITY_CHECKLIST.md`](docs/SECURITY_CHECKLIST.md)
- **Engines & Push Setup:** [`docs/OCR_ENGINE.md`](docs/OCR_ENGINE.md), [`docs/FACE_ENGINE.md`](docs/FACE_ENGINE.md), and [`docs/FCM_SETUP.md`](docs/FCM_SETUP.md)

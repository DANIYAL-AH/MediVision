# Production Deployment Guide

Production stack (`docker-compose.yml`): **Caddy 2 (HTTPS)** -> **FastAPI (`api`)**, **single APScheduler worker (`worker`)**, and **PostgreSQL 16 (`db`)**, sharing `/data/private_storage` (`storage_prod`).

> **Important:** Real public deployment depends on supervisor decisions **`D-23`** (server/domain/SMTP/backup target), **`D-19` / `MS-05`** (confirmed OCR & face models), and **`LR-02`** (legal/ethics sign-off). Until stub engines are replaced, mark any live instance **demo only**.

---

## 1. Server Setup

1. Provision an Ubuntu LTS server with **Docker Engine** and **Docker Compose v2**.
2. Open firewall ports **80/tcp** (ACME challenge & HTTP->HTTPS redirect) and **443/tcp** (HTTPS). Keep port `5432` and `8000` closed externally (`docker-compose.yml` only publishes `80` and `443`).
3. Point your DNS `A` / `AAAA` record (e.g., `api.example.com`) to the server's public IP.
4. Clone the repository and create an empty `./secrets` directory (do **not** create an empty `firebase.json` inside it):
   ```bash
   mkdir -p secrets
   chmod 700 secrets
   ```
   When you have your real Firebase Admin SDK service account JSON, copy it to `secrets/firebase.json` (`chmod 600 secrets/firebase.json`). If `secrets/firebase.json` is absent, `app/services/push.py` skips FCM safely without crashing.

---

## 2. Create `.env.prod` (Never Commit)

`.gitignore` excludes `.env.prod`. Create `.env.prod` directly on the server (`chmod 600 .env.prod`) and back up its keys outside the server:

```dotenv
ENV=prod
DOMAIN=api.example.com

POSTGRES_USER=elderly
POSTGRES_DB=elderly
POSTGRES_PASSWORD=REPLACE_WITH_STRONG_PASSWORD
DATABASE_URL=postgresql+psycopg://elderly:REPLACE_WITH_STRONG_PASSWORD@db:5432/elderly

# Generate SECRET_KEY (>= 32 chars):
#   python3 -c "import secrets; print(secrets.token_urlsafe(48))"
SECRET_KEY=REPLACE_WITH_RANDOM_SECRET_AT_LEAST_32_CHARS

# Generate Fernet keys:
#   python3 -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"
FILE_ENCRYPTION_KEY=REPLACE_WITH_FERNET_KEY
FACE_BACKUP_KEY=REPLACE_WITH_FERNET_KEY

SMTP_HOST=smtp.example.com
SMTP_PORT=587
SMTP_USER=smtp-user
SMTP_PASSWORD=smtp-password
SMTP_FROM=no-reply@example.com

# Keep stub ONLY for demo environments; use confirmed MS-05 models for real users:
OCR_ENGINE=stub
FACE_ENGINE=stub
```

- `ENV=prod` enforces `SECRET_KEY`, `FILE_ENCRYPTION_KEY`, and `FACE_BACKUP_KEY` at startup (`app/core/config.py`) and disables `/docs` and `/openapi.json` (`404`).
- `STORAGE_DIR=/data/private_storage` and `FCM_CREDENTIALS_PATH=/run/secrets/firebase.json` are set by `docker-compose.yml`.

---

## 3. Initial Build, Migration & Verification

```bash
docker compose build
docker compose up -d
docker compose exec api alembic upgrade head
docker compose exec api alembic current
docker compose exec api alembic check
```

Verify HTTPS and disabled docs:
```bash
curl -f https://api.example.com/health
# Expected: {"status":"ok","database":"connected"}

curl -i https://api.example.com/docs
# Expected: HTTP/2 404
```

*(For local self-signed HTTPS smoke testing without a domain, set `ENV=prod` and `DOMAIN=localhost` in a temporary `.env.prod` and test `curl -k https://localhost/health`.)*

---

## 4. Backup & Restore (Database AND Private Storage Volume)

Back up **both** PostgreSQL (`pgdata_prod`) and encrypted prescription images (`storage_prod`) on a regular schedule, and store backups + `.env.prod` encryption keys **off the server**.

### PostgreSQL Backup
```bash
mkdir -p backups
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -Fc "$POSTGRES_DB"' > "backups/db_$(date -u +%Y%m%dT%H%M%SZ).dump"
```

### Private Storage Volume Backup (`/data/private_storage`)
Note the Compose volume prefix (defaults to `<repo_folder>_storage_prod`; check exact name with `docker volume ls`):
```bash
docker run --rm \
  -v medivision_storage_prod:/data:ro \
  -v "$(pwd)/backups:/backup" \
  alpine tar -czf "/backup/storage_$(date -u +%Y%m%dT%H%M%SZ).tar.gz" -C /data .
```

### PostgreSQL Restore
```bash
docker compose stop api worker
cat backups/db_<TIMESTAMP>.dump | docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists'
docker compose start api worker
```

### Private Storage Volume Restore
```bash
docker compose stop api worker
docker run --rm \
  -v medivision_storage_prod:/data \
  -v "$(pwd)/backups:/backup:ro" \
  alpine sh -c 'rm -rf /data/* && tar -xzf /backup/storage_<TIMESTAMP>.tar.gz -C /data && chown -R 1000:1000 /data'
docker compose start api worker
```
*(Files inside `storage_prod` are Fernet-encrypted using `FILE_ENCRYPTION_KEY`, so restoring requires the matching `FILE_ENCRYPTION_KEY` in `.env.prod`.)*

---

## 5. Update Procedure

```bash
git pull origin main
docker compose build
docker compose up -d
docker compose exec api alembic upgrade head
docker compose exec api alembic check
curl -f https://api.example.com/health
```

---

## 6. Monitoring the Single Worker

`worker` runs `python -m app.worker` (APScheduler). **Never run more than one `worker` container** against the same database, or scheduled jobs (dose updates, push notifications, deletions, audit purge) will fire twice.

```bash
docker compose ps
docker compose logs -f --tail=100 worker
```

Confirm startup logs show `elderly.worker Worker started` and `apscheduler.scheduler Scheduler started`, and monitor for any `Job <name> failed` exceptions. Restart if unhealthy:
```bash
docker compose restart worker
```

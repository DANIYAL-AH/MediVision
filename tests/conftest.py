import os
import shutil
from urllib.parse import urlparse

from cryptography.fernet import Fernet

_test_db_url = os.environ.get("TEST_DATABASE_URL", "").strip()
if _test_db_url:
    if _test_db_url.startswith("postgresql"):
        _db_name = urlparse(_test_db_url).path.lstrip("/")
        if not _db_name.endswith("_test"):
            raise RuntimeError(
                f"Refusing to run tests on non-test PostgreSQL database {_db_name!r} "
                "(database name must end with '_test')."
            )
else:
    _test_db_url = "sqlite:///./test_elderly.db"

# These MUST be set before the app is imported. Tests use SQLite or a *_test DB, never your real database.
os.environ.update(
    ENV="test",
    DATABASE_URL=_test_db_url,
    SECRET_KEY="test-secret-key-for-tests-only-0123456789",
    FACE_BACKUP_KEY=Fernet.generate_key().decode(),
    RATE_LIMIT_ENABLED="false",
    REGISTRATION_EMAIL_VERIFICATION_REQUIRED="false",
    STORAGE_DIR="./test_storage",
    OCR_ENGINE="stub",
    FACE_ENGINE="stub",
    FACE_ENROLMENT_WRITES_ENABLED="true",
)

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app.core.database import Base, SessionLocal, engine  # noqa: E402
from app.main import app  # noqa: E402


@pytest.fixture(autouse=True)
def fresh_database():
    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    yield
    shutil.rmtree("./test_storage", ignore_errors=True)


@pytest.fixture
def client():
    return TestClient(app)


@pytest.fixture
def db():
    with SessionLocal() as session:
        yield session


class Api:
    """Small helper so tests read like the user stories."""

    def __init__(self, client):
        self.c = client

    def signup(self, role, name, email, password="Password123"):
        r = self.c.post("/accounts", json={"role": role, "name": name, "email": email, "password": password})
        assert r.status_code == 201, r.text
        r = self.c.post("/sessions", json={"email": email, "password": password})
        assert r.status_code == 200, r.text
        body = r.json()
        return {"id": body["user"]["account_id"], "h": {"Authorization": f"Bearer {body['access_token']}"}}


@pytest.fixture
def api(client):
    return Api(client)

import os
import shutil

# These MUST be set before the app is imported. Tests use SQLite, never your real database.
os.environ.update(
    ENV="test", DATABASE_URL="sqlite:///./test_elderly.db", SECRET_KEY="test-secret-key-for-tests-only-0123456789",
    RATE_LIMIT_ENABLED="false", STORAGE_DIR="./test_storage", OCR_ENGINE="stub", FACE_ENGINE="stub",
)

import pytest
from fastapi.testclient import TestClient

from app.core.database import Base, SessionLocal, engine
from app.main import app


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

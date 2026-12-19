from fastapi.testclient import TestClient
from sqlalchemy.exc import OperationalError

import app.models  # noqa: F401
from app.core.database import Base, get_db
from app.main import app


class _BrokenDB:
    def execute(self, statement):
        raise OperationalError("SELECT 1", {}, Exception("db down"))


def test_health_ok(client):
    response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "database": "connected"}


def test_health_db_unavailable():
    def _override_db():
        yield _BrokenDB()

    app.dependency_overrides[get_db] = _override_db
    try:
        with TestClient(app) as broken_client:
            response = broken_client.get("/health")
        assert response.status_code == 503
        assert response.json() == {"status": "error", "database": "unavailable"}
    finally:
        app.dependency_overrides.clear()


def test_all_models_registered():
    assert len(Base.metadata.tables) == 18
    assert "signup_email_codes" in Base.metadata.tables

from datetime import timedelta

from app.core.types import utcnow
from app.models import PasswordResetCode


def test_register_and_sign_in(client, api):
    api.signup("Patient", "Ali", "ali@example.com")
    r = client.post("/sessions", json={"email": "ali@example.com", "password": "wrong-password"})
    assert r.status_code == 401 and r.json()["detail"]["code"] == "invalid_credentials"


def test_duplicate_email_rejected(client, api):
    api.signup("Patient", "Ali", "ali@example.com")
    r = client.post("/accounts", json={"role": "Caregiver", "name": "X", "email": "ALI@example.com",
                                       "password": "Password123"})
    assert r.status_code == 409


def test_password_is_not_stored_in_plain_text(client, api, db):
    from app.models import User
    api.signup("Patient", "Ali", "ali@example.com")
    stored = db.query(User).one().password_hash
    assert stored.startswith("$argon2id$") and "Password123" not in stored


def test_password_reset_code_is_single_use_and_expires(client, api, db, monkeypatch):
    sent = {}
    monkeypatch.setattr("app.routers.account.send_reset_code", lambda email, code: sent.update(code=code))
    api.signup("Patient", "Ali", "ali@example.com")
    client.post("/password-resets", json={"email": "ali@example.com"})
    body = {"email": "ali@example.com", "code": sent["code"], "new_password": "NewPassword456"}
    assert client.put("/password-resets", json=body).status_code == 200
    assert client.put("/password-resets", json=body).status_code == 400  # a code works only once
    login = {"email": "ali@example.com", "password": "NewPassword456"}
    assert client.post("/sessions", json=login).status_code == 200
    # an expired code is refused
    client.post("/password-resets", json={"email": "ali@example.com"})
    row = db.query(PasswordResetCode).filter_by(used=False).one()
    row.expires_at = utcnow() - timedelta(minutes=1)
    db.commit()
    body["code"] = sent["code"]
    assert client.put("/password-resets", json=body).status_code == 400


def test_every_protected_route_rejects_requests_without_a_token(client):
    fake = "00000000-0000-0000-0000-000000000001"
    routes = [("GET", "/profile"), ("PUT", "/profile"), ("PUT", "/display-settings"), ("GET", "/links"),
              ("POST", "/links"), ("GET", "/patients"), ("GET", "/notifications"), ("GET", "/wallet/Allergies"),
              ("PUT", "/wallet/Allergies"), ("POST", "/medicines"), ("GET", f"/medicines/{fake}"),
              ("POST", f"/doses/{fake}/status"), ("POST", "/ocr"), ("POST", "/enrolments"),
              ("DELETE", f"/enrolments/{fake}"), ("POST", "/deletion-requests"), ("POST", "/patient-profiles"),
              ("GET", f"/patients/{fake}/wallet/Allergies"),
              ("GET", f"/patients/{fake}/doses"), ("GET", "/doses"), ("DELETE", "/sessions"),
              ("DELETE", f"/patient-profiles/{fake}"), ("GET", "/enrolments")]
    for method, path in routes:
        assert client.request(method, path).status_code == 401, (method, path)  # NFR-06

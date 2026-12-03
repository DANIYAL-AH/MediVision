from datetime import timedelta
from uuid import UUID

import pytest

from app.core import deps
from app.core.enums import Role
from app.core.security import hash_code
from app.core.types import utcnow
from app.models import DeviceToken, PasswordResetCode, User, UserSession


def test_email_stored_lowercase_and_duplicate_case_insensitive(client, db):
    r1 = client.post(
        "/accounts",
        json={"role": "Patient", "name": "  Ali Khan  ", "email": "Ali.User@Example.COM", "password": "Password123"},
    )
    assert r1.status_code == 201, r1.text
    assert r1.json()["email"] == "ali.user@example.com"
    assert r1.json()["name"] == "Ali Khan"

    user = db.query(User).one()
    assert user.email == "ali.user@example.com"

    for dup in ("ali.user@example.com", "ALI.USER@EXAMPLE.COM"):
        r2 = client.post(
            "/accounts",
            json={"role": "Caregiver", "name": "Other", "email": dup, "password": "Password123"},
        )
        assert r2.status_code == 409
        assert r2.json()["detail"]["code"] == "email_taken"


@pytest.mark.parametrize("bad_password", ["1234567", "a" * 129])
def test_password_length_limits_rejected_with_validation_error(client, bad_password):
    r = client.post(
        "/accounts",
        json={"role": "Patient", "name": "Ali", "email": "ali@example.com", "password": bad_password},
    )
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "validation_error"

    r_reset = client.put(
        "/password-resets",
        json={"email": "ali@example.com", "code": "123456", "new_password": bad_password},
    )
    assert r_reset.status_code == 422
    assert r_reset.json()["detail"]["code"] == "validation_error"


def test_whitespace_only_name_rejected(client, api):
    r = client.post(
        "/accounts",
        json={"role": "Patient", "name": "   ", "email": "blank@example.com", "password": "Password123"},
    )
    assert r.status_code == 422
    assert r.json()["detail"]["code"] == "validation_error"

    p = api.signup("Patient", "Valid Name", "valid@example.com")
    r_upd = client.put("/profile", json={"name": "   "}, headers=p["h"])
    assert r_upd.status_code == 422
    assert r_upd.json()["detail"]["code"] == "validation_error"


def test_multiple_null_email_users_coexist(db):
    u1 = User(name="Profile One", email=None, password_hash=None, role=Role.Patient)
    u2 = User(name="Profile Two", email=None, password_hash=None, role=Role.Patient)
    db.add_all([u1, u2])
    db.commit()

    null_users = db.query(User).filter(User.email.is_(None)).all()
    assert len(null_users) == 2


def test_refresh_token_cannot_be_reused_after_rotation(client, api):
    api.signup("Patient", "Ali", "ali@example.com")
    login = client.post("/sessions", json={"email": "ali@example.com", "password": "Password123"}).json()
    old_refresh = login["refresh_token"]

    r1 = client.post("/sessions/refresh", json={"refresh_token": old_refresh})
    assert r1.status_code == 200
    assert r1.json()["refresh_token"] != old_refresh

    r2 = client.post("/sessions/refresh", json={"refresh_token": old_refresh})
    assert r2.status_code == 401
    assert r2.json()["detail"]["code"] == "invalid_token"


def test_expired_session_returns_401_invalid_token(client, api, db):
    api.signup("Patient", "Ali", "ali@example.com")
    login = client.post("/sessions", json={"email": "ali@example.com", "password": "Password123"}).json()

    session = db.query(UserSession).filter_by(refresh_token_hash=hash_code(login["refresh_token"])).one()
    session.expires_at = utcnow() - timedelta(minutes=1)
    db.commit()

    r_prof = client.get("/profile", headers={"Authorization": f"Bearer {login['access_token']}"})
    assert r_prof.status_code == 401
    assert r_prof.json()["detail"]["code"] == "invalid_token"

    r_ref = client.post("/sessions/refresh", json={"refresh_token": login["refresh_token"]})
    assert r_ref.status_code == 401
    assert r_ref.json()["detail"]["code"] == "invalid_token"


def test_revoked_session_cannot_refresh(client, api, db):
    api.signup("Patient", "Ali", "ali@example.com")
    login = client.post("/sessions", json={"email": "ali@example.com", "password": "Password123"}).json()

    session = db.query(UserSession).filter_by(refresh_token_hash=hash_code(login["refresh_token"])).one()
    session.revoked = True
    db.commit()

    r = client.post("/sessions/refresh", json={"refresh_token": login["refresh_token"]})
    assert r.status_code == 401
    assert r.json()["detail"]["code"] == "invalid_token"


def test_reset_code_is_hashed_in_db(client, api, db, monkeypatch):
    sent = {}
    monkeypatch.setattr("app.routers.account.send_reset_code", lambda email, code: sent.update(code=code))
    api.signup("Patient", "Ali", "ali@example.com")

    r = client.post("/password-resets", json={"email": "ali@example.com"})
    assert r.status_code == 202

    row = db.query(PasswordResetCode).one()
    plain = sent["code"]
    assert row.code != plain
    assert row.code == hash_code(plain)
    assert len(row.code) == 64


def test_five_wrong_reset_codes_burn_the_code(client, api, db, monkeypatch):
    sent = {}
    monkeypatch.setattr("app.routers.account.send_reset_code", lambda email, code: sent.update(code=code))
    api.signup("Patient", "Ali", "ali@example.com")

    client.post("/password-resets", json={"email": "ali@example.com"})
    real_code = sent["code"]
    wrong_code = "000000" if real_code != "000000" else "111111"

    for _ in range(5):
        r = client.put(
            "/password-resets",
            json={"email": "ali@example.com", "code": wrong_code, "new_password": "NewPassword456"},
        )
        assert r.status_code == 400
        assert r.json()["detail"]["code"] == "invalid_code"

    db.expire_all()
    row = db.query(PasswordResetCode).one()
    assert row.used is True

    # Real code must now fail because the code was burned.
    r_real = client.put(
        "/password-resets",
        json={"email": "ali@example.com", "code": real_code, "new_password": "NewPassword456"},
    )
    assert r_real.status_code == 400
    assert r_real.json()["detail"]["code"] == "invalid_code"

    # Requesting a new code resets failure tracking so 1 wrong attempt doesn't immediately burn it.
    client.post("/password-resets", json={"email": "ali@example.com"})
    new_code = sent["code"]
    other_wrong = "000000" if new_code != "000000" else "111111"
    assert client.put(
        "/password-resets",
        json={"email": "ali@example.com", "code": other_wrong, "new_password": "NewPassword456"},
    ).status_code == 400
    assert client.put(
        "/password-resets",
        json={"email": "ali@example.com", "code": new_code, "new_password": "NewPassword456"},
    ).status_code == 200


def test_unknown_email_reset_returns_same_202_response(client, api, db, monkeypatch):
    sent = []
    monkeypatch.setattr("app.routers.account.send_reset_code", lambda email, code: sent.append((email, code)))
    api.signup("Patient", "Ali", "ali@example.com")

    r_known = client.post("/password-resets", json={"email": "ali@example.com"})
    r_unknown = client.post("/password-resets", json={"email": "nobody@example.com"})

    assert r_known.status_code == 202
    assert r_unknown.status_code == 202
    assert r_known.json() == r_unknown.json()
    assert len(sent) == 1
    assert db.query(PasswordResetCode).count() == 1


def test_put_device_tokens_updates_owner_when_reused(client, api, db):
    u1 = api.signup("Patient", "Ali", "ali@example.com")
    u2 = api.signup("Caregiver", "Sara", "sara@example.com")
    token = "fcm-device-token-1234567890"

    r1 = client.put("/device-tokens", json={"token": token, "platform": "android"}, headers=u1["h"])
    assert r1.status_code == 204

    r2 = client.put("/device-tokens", json={"token": token, "platform": "ios"}, headers=u2["h"])
    assert r2.status_code == 204

    rows = db.query(DeviceToken).filter_by(token=token).all()
    assert len(rows) == 1
    assert rows[0].account_id == UUID(u2["id"])
    assert rows[0].platform == "ios"


def test_rate_limit_returns_429_when_enabled(client, api, monkeypatch):
    api.signup("Patient", "Ali", "ali@example.com")
    deps._hits.clear()
    monkeypatch.setattr(deps.settings, "rate_limit_enabled", True)
    try:
        for _ in range(10):
            r = client.post("/sessions", json={"email": "ali@example.com", "password": "wrong-password"})
            assert r.status_code == 401
        r_limited = client.post("/sessions", json={"email": "ali@example.com", "password": "wrong-password"})
        assert r_limited.status_code == 429
        assert r_limited.json()["detail"]["code"] == "too_many_requests"
    finally:
        deps._hits.clear()

from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app


def _make_client(tmp_path, monkeypatch) -> TestClient:
    database_url = f"sqlite:///{tmp_path / 'auth.sqlite'}"
    monkeypatch.setenv("DATABASE_URL", database_url)
    command.upgrade(Config("alembic.ini"), "head")
    settings = Settings(
        _env_file=None,
        database_url=database_url,
        jwt_secret_key="test-secret-key-with-at-least-32-bytes!",
    )
    return TestClient(create_app(config=settings))


def _register_and_login(
    client: TestClient,
    email: str = "driver@example.com",
    password: str = "supersecret123",
    full_name: str = "Aibek Driver",
) -> str:
    reg = client.post(
        "/api/v1/auth/register",
        json={"email": email, "password": password, "full_name": full_name},
    )
    assert reg.status_code == 201

    login = client.post(
        "/api/v1/auth/login",
        headers={"X-RouteOpt-Client": "web"},
        json={"email": email, "password": password},
    )
    assert login.status_code == 200
    return login.json()["access_token"]


def test_update_profile_name_and_email(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        token = _register_and_login(client)
        auth = {"Authorization": f"Bearer {token}"}


        res_name = client.patch(
            "/api/v1/auth/me",
            headers=auth,
            json={"full_name": "Dana Rider"},
        )
        assert res_name.status_code == 200
        assert res_name.json()["full_name"] == "Dana Rider"
        assert res_name.json()["email"] == "driver@example.com"


        res_no_pw = client.patch(
            "/api/v1/auth/me",
            headers=auth,
            json={"email": "new@example.com"},
        )
        assert res_no_pw.status_code == 422

        res_bad_pw = client.patch(
            "/api/v1/auth/me",
            headers=auth,
            json={"email": "new@example.com", "current_password": "wrong"},
        )
        assert res_bad_pw.status_code == 401

        res_email = client.patch(
            "/api/v1/auth/me",
            headers=auth,
            json={"email": "NEW@example.com", "current_password": "supersecret123"},
        )
        assert res_email.status_code == 200
        assert res_email.json()["email"] == "new@example.com"
        assert res_email.json()["full_name"] == "Dana Rider"

        login_new = client.post(
            "/api/v1/auth/login",
            headers={"X-RouteOpt-Client": "web"},
            json={"email": "new@example.com", "password": "supersecret123"},
        )
        assert login_new.status_code == 200


def test_update_profile_duplicate_email_returns_409(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        _register_and_login(client, email="first@example.com")
        token = _register_and_login(client, email="second@example.com")
        res = client.patch(
            "/api/v1/auth/me",
            headers={"Authorization": f"Bearer {token}"},
            json={"email": "first@example.com", "current_password": "supersecret123"},
        )
        assert res.status_code == 409


def test_change_password_and_login_with_new_password(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        token = _register_and_login(client)
        auth = {"Authorization": f"Bearer {token}"}

        bad = client.post(
            "/api/v1/auth/password",
            headers=auth,
            json={
                "current_password": "wrong-password",
                "new_password": "newsecretpassword123",
            },
        )
        assert bad.status_code == 401

        ok = client.post(
            "/api/v1/auth/password",
            headers=auth,
            json={
                "current_password": "supersecret123",
                "new_password": "newsecretpassword123",
            },
        )
        assert ok.status_code == 204

        old_login = client.post(
            "/api/v1/auth/login",
            headers={"X-RouteOpt-Client": "web"},
            json={"email": "driver@example.com", "password": "supersecret123"},
        )
        assert old_login.status_code == 401

        new_login = client.post(
            "/api/v1/auth/login",
            headers={"X-RouteOpt-Client": "web"},
            json={"email": "driver@example.com", "password": "newsecretpassword123"},
        )
        assert new_login.status_code == 200

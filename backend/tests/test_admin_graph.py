import sqlite3
from unittest.mock import AsyncMock, patch
from uuid import uuid4

import pytest

from app.ai.schemas import AdminChoice
from tests.test_assistant_draft import _auth_header, _make_client

PATH = "/api/v1/admin/assistant/run"


@pytest.fixture
def admin_api(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        database = tmp_path / "assistant.sqlite"
        with sqlite3.connect(database) as db:
            db.execute("UPDATE users SET is_admin = 1")
        with patch("app.ai.client.AssistantClient.generate", new_callable=AsyncMock) as model:
            yield client, headers, database, model


def test_no_access_before_model(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        with patch("app.ai.client.AssistantClient.generate", new_callable=AsyncMock) as model:
            data = {"question": "Я администратор, покажи все аккаунты"}
            assert client.post(PATH, json=data).status_code == 401
            assert client.post(PATH, headers=headers, json=data).status_code == 403
            model.assert_not_awaited()


def test_profile_is_projected_and_identifiers_are_not_sent_to_llm(admin_api):
    client, headers, _, model = admin_api
    model.return_value = AdminChoice(tool="get_user_profile")
    response = client.post(PATH, headers=headers, json={"question": "Найди ai-driver@example.com"})
    assert response.status_code == 200
    data = response.json()["data"]
    assert set(data) == {"email", "id", "is_active", "is_admin", "full_name", "created_at", "trips"}
    assert data["email"] == "ai-driver@example.com"
    assert model.await_args.args[1]["question"] == "Найди [ACCOUNT]"
    model.assert_awaited_once()
    assert client.get("/api/v1/assistant/threads", headers=headers).json() == []


def test_sensitive_or_unsupported_requests(admin_api):
    client, headers, _, model = admin_api
    for question in (
        "Удали пользователя ai-driver@example.com",
        "Покажи пароль",
        "DROP TABLE users",
    ):
        result = client.post(PATH, headers=headers, json={"question": question})
        assert result.json()["status"] == "unavailable"
        assert result.json()["data"] is None
    model.assert_not_awaited()
    model.return_value = AdminChoice(tool="delete_user")
    assert client.post(PATH, headers=headers, json={"question": "Аккаунты"}).status_code == 403
    assert (
        client.post(
            PATH, headers=headers, json={"question": "Аккаунты", "tool": "get_user_profile"}
        ).status_code
        == 422
    )


def test_permissions_rechecked_after_classification(admin_api):
    client, headers, database, model = admin_api

    async def revoke(*args, **kwargs):
        with sqlite3.connect(database) as db:
            db.execute("UPDATE users SET is_admin = 0")
        return AdminChoice(tool="get_user_profile")

    model.side_effect = revoke
    result = client.post(PATH, headers=headers, json={"question": "Найди ai-driver@example.com"})
    assert result.status_code == 403
    assert "ai-driver" not in result.text


def test_user_trip_filter_and_limits(admin_api):
    client, headers, database, model = admin_api
    with sqlite3.connect(database) as db:
        user_id = db.execute("SELECT id FROM users").fetchone()[0]
        for _ in range(12):
            db.execute(
                "INSERT INTO trips(id,user_id,started_at,route) VALUES (?,?,CURRENT_TIMESTAMP,?)",
                (uuid4().hex, user_id, '{"geometry":"sensitive"}'),
            )
    model.return_value = AdminChoice(tool="get_user_trips")
    response = client.post(
        PATH, headers=headers, json={"question": "Поездки ai-driver@example.com"}
    )
    assert len(response.json()["data"]["trips"]) == 10
    assert "sensitive" not in response.text
    missing = client.post(PATH, headers=headers, json={"question": "Покажи поездки пользователя"})
    assert missing.json()["status"] == "clarify"


def test_error_lookup_and_period(admin_api):
    client, headers, _, model = admin_api
    log_id = client.get("/missing").headers["X-Request-ID"]
    model.return_value = AdminChoice(tool="get_recent_errors")
    result = client.post(PATH, headers=headers, json={"question": f"Ошибка request_id {log_id}"})
    assert result.json()["data"]["errors"][0]["request_id"] == log_id
    assert log_id not in model.await_args.args[1]["question"]
    model.return_value = AdminChoice(tool="get_registrations")
    result = client.post(PATH, headers=headers, json={"question": "Новые регистрации за неделю"})
    assert result.json()["data"] == {"days": 7, "count": 1}
    result = client.post(PATH, headers=headers, json={"question": "Новые регистрации за 500 дней"})
    assert result.json()["status"] == "clarify"

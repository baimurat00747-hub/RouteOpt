import asyncio
import json
import sqlite3
from unittest.mock import AsyncMock, patch

import httpx
import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient

from app.clients.geocoding import GeocodingClient
from app.core.config import Settings
from app.main import create_app


def _make_client(tmp_path, monkeypatch) -> TestClient:
    database_url = f"sqlite:///{tmp_path / 'assistant.sqlite'}"
    monkeypatch.setenv("DATABASE_URL", database_url)
    command.upgrade(Config("alembic.ini"), "head")
    settings = Settings(
        _env_file=None,
        database_url=database_url,
        jwt_secret_key="test-secret-key-with-at-least-32-bytes!",
        ollama_base_url="http://127.0.0.1:11434",
        ollama_model="qwen3:4b",
    )
    return TestClient(create_app(config=settings))


def _auth_header(client: TestClient) -> dict[str, str]:
    reg = client.post(
        "/api/v1/auth/register",
        json={
            "email": "ai-driver@example.com",
            "password": "supersecret123",
            "full_name": "Ai Driver",
        },
    )
    assert reg.status_code == 201
    login = client.post(
        "/api/v1/auth/login",
        headers={"X-RouteOpt-Client": "web"},
        json={"email": "ai-driver@example.com", "password": "supersecret123"},
    )
    assert login.status_code == 200
    return {"Authorization": f"Bearer {login.json()['access_token']}"}


def ollama_reply(request, data):
    return httpx.Response(
        200,
        request=request,
        json={
            "model": "qwen3:4b",
            "message": {"role": "assistant", "content": json.dumps(data)},
            "done": True,
        },
    )


def test_route_draft_sends_almaty_api_prompt_to_ollama(tmp_path, monkeypatch):
    captured: dict = {}

    async def fake_send(request, **kwargs):
        captured["url"] = str(request.url)
        captured["payload"] = json.loads(request.content)
        return ollama_reply(
            request,
            {
                "origin": "Mega Alma-Ata",
                "use_location": False,
                "stops": ["Арбат"],
                "destination": "Медеу",
            },
        )

    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        with patch("httpx.AsyncClient.send", new=AsyncMock(side_effect=fake_send)):
            response = client.post(
                "/api/v1/assistant/route-draft",
                headers=headers,
                json={"text": "от меги до медеу через арбат"},
            )

    assert response.status_code == 200
    assert response.json() == {
        "origin": "Mega Alma-Ata",
        "use_location": False,
        "stops": ["Арбат"],
        "destination": "Медеу",
    }
    assert captured["url"] == "http://127.0.0.1:11434/api/chat"
    assert captured["payload"]["stream"] is False
    assert captured["payload"]["think"] is False
    assert captured["payload"]["format"]["properties"]["stops"]["maxItems"] == 8
    system_prompt = captured["payload"]["messages"][0]["content"]
    assert "Алматы" in system_prompt
    assert "/api/v1/geocoding/search" in system_prompt
    assert "/api/v1/routes" in system_prompt
    assert "[fuel]" in system_prompt


def test_geocoding_poi_tag_uses_viewbox_without_almaty_suffix():
    captured: dict = {}

    class FakeGeoResponse:
        def raise_for_status(self):
            return None

        def json(self):
            return [
                {
                    "place_id": 101,
                    "display_name": "Royal Petrol, проспект Достык, Алматы",
                    "lat": "43.2276",
                    "lon": "76.9603",
                }
            ]

    async def fake_get(url, params=None, **kwargs):
        captured["url"] = url
        captured["params"] = params
        return FakeGeoResponse()

    client = GeocodingClient()
    with patch("httpx.AsyncClient.get", new=AsyncMock(side_effect=fake_get)):
        results = asyncio.run(client.search("[fuel]", viewbox="76.91,43.26,76.99,43.21"))

    assert len(results) == 1
    assert results[0]["name"] == "Royal Petrol, проспект Достык, Алматы"
    assert captured["params"]["q"] == "[fuel]"
    assert captured["params"]["viewbox"] == "76.91,43.26,76.99,43.21"
    assert captured["params"]["bounded"] == 1


@pytest.mark.parametrize(
    ("choice", "confidence", "expected"),
    [("B", "high", 1), ("A", "low", None), ("Z", "high", None)],
)
def test_select_place_only_applies_confident_valid_model_choices(
    tmp_path, monkeypatch, choice, confidence, expected
):
    async def fake_send(request, **kwargs):
        return ollama_reply(request, {"choice": choice, "confidence": confidence})

    model = AsyncMock(side_effect=fake_send)
    with _make_client(tmp_path, monkeypatch) as client:
        with patch("httpx.AsyncClient.send", new=model):
            response = client.post(
                "/api/v1/assistant/select-place",
                headers=_auth_header(client),
                json={
                    "query": "Dostyk Plaza",
                    "candidates": ["Dostyk Plaza, остановка", "Dostyk Plaza, торговый центр"],
                },
            )

    assert response.status_code == 200
    assert response.json() == {
        "index": expected,
        "confidence": "high" if expected is not None else "low",
    }
    payload = json.loads(model.await_args.args[0].content)
    assert payload["format"]["properties"]["choice"]["anyOf"][0]["enum"] == ["A", "B"]
    assert payload["options"]["temperature"] == 0
    messages = payload["messages"]
    assert json.loads(messages[1]["content"]) == {
        "query": "Dostyk Plaza",
        "candidates": [
            {"id": "A", "name": "Dostyk Plaza, остановка"},
            {"id": "B", "name": "Dostyk Plaza, торговый центр"},
        ],
    }


@pytest.mark.parametrize(
    ("failure", "status", "code"),
    [
        (httpx.ReadTimeout("timeout"), 504, "assistant_timeout"),
        (httpx.ConnectError("offline"), 503, "assistant_unavailable"),
        ({"answer": ""}, 502, "assistant_invalid_reply"),
        ({"answer": "Маршрут займёт 10 минут."}, 200, None),
    ],
)
def test_message_contract(tmp_path, monkeypatch, failure, status, code):
    async def fake_send(request, **kwargs):
        payload = json.loads(request.content)
        context = json.loads(payload["messages"][1]["content"])
        assert context["route"]["duration_min"] == 10
        assert context["route"]["distance_km"] == 4.8
        if isinstance(failure, Exception):
            raise failure
        return ollama_reply(request, failure)

    with _make_client(tmp_path, monkeypatch) as client:
        with patch("httpx.AsyncClient.send", new=AsyncMock(side_effect=fake_send)):
            response = client.post(
                "/api/v1/assistant/messages",
                headers=_auth_header(client),
                json={
                    "question": "Сколько ехать?",
                    "route": {"provider": "osrm", "duration_s": 600, "distance_m": 4800},
                },
            )
    assert response.status_code == status
    if code:
        assert response.json()["error"]["code"] == code
    else:
        assert response.json() == {**failure, "model": "qwen3:4b"}


def test_assistant_rejects_client_permissions_and_commands(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        path = "/api/v1/assistant/messages"
        headers = _auth_header(client)
        with patch("app.ai.client.AssistantClient.generate", new_callable=AsyncMock) as generate:
            assert client.post(path, json={"question": "Статистика"}).status_code == 401
            for field in ({"is_admin": True}, {"tool": "get_user_statistics"}, {"model_calls": 0}):
                response = client.post(
                    path, headers=headers, json={"question": "Статистика", **field}
                )
                assert response.status_code == 422
            generate.assert_not_awaited()


@pytest.mark.parametrize(
    ("admin", "tool", "status", "expected"),
    [
        (False, "get_my_trip_statistics", 200, "Активных поездок — 0"),
        (False, "get_user_statistics", 403, "assistant_tool_forbidden"),
        (True, "get_user_statistics", 200, "Всего аккаунтов в RouteOpt — 1"),
        (True, "delete_user", 403, "assistant_tool_forbidden"),
    ],
)
def test_role_filtered_model_tools(tmp_path, monkeypatch, admin, tool, status, expected):
    async def fake_send(request, **kwargs):
        payload = json.loads(request.content)
        names = payload["format"]["properties"]["tool"]["enum"]
        prompt = payload["messages"][0]["content"]
        assert "get_my_trip_statistics" in names
        assert ("get_user_statistics" in names) == admin
        assert ("get_user_statistics" in prompt) == admin
        assert "delete_user" not in names
        return ollama_reply(request, {"tool": tool, "answer": "Fake 999"})

    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        if admin:
            with sqlite3.connect(tmp_path / "assistant.sqlite") as db:
                db.execute("UPDATE users SET is_admin = 1")
        sender = AsyncMock(side_effect=fake_send)
        with patch("httpx.AsyncClient.send", new=sender):
            response = client.post(
                "/api/v1/assistant/messages", headers=headers, json={"question": "Статистика"}
            )
        sender.assert_awaited_once()
        assert response.status_code == status
        if status == 200:
            assert expected in response.json()["answer"]
            assert "Fake 999" not in response.text
        else:
            assert response.json()["error"]["code"] == expected

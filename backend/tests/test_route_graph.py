from unittest.mock import AsyncMock, patch

import pytest

from app.ai.schemas import PlaceSelection, RouteDraft
from app.schemas.routing import RouteResponse
from tests.test_assistant_draft import _auth_header, _make_client

START = {"lat": 43.25, "lon": 76.95}
FINISH = {"lat": 43.21, "lon": 76.95}
RUN = "/api/v1/assistant/run"
RESUME = "/api/v1/assistant/resume"


def place(name, lat, lon):
    return {"name": name, "id": name, "lat": lat, "lon": lon}


def route(body, request):
    def snapped(point):
        return {"location": point, "distance_m": 0}

    duration = 600
    if body.waypoints:
        duration += 30 if body.waypoints[0].lat == 43.22 else 90
    return RouteResponse(
        provider="osrm",
        graph_attribution="test",
        generated_at="2026-01-01T00:00:00Z",
        geometry={
            "type": "LineString",
            "coordinates": [
                (body.origin.lon, body.origin.lat),
                (body.destination.lon, body.destination.lat),
            ],
        },
        distance_m=5000,
        duration_s=duration,
        duration_basis="provider_estimate",
        snapped_origin=snapped(body.origin),
        snapped_destination=snapped(body.destination),
        waypoints=body.waypoints,
        warnings=[],
    )


@pytest.fixture
def api(tmp_path, monkeypatch):
    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        with (
            patch("app.ai.harness.AgentHarness.route_draft", new_callable=AsyncMock) as draft,
            patch("app.api.routes.assistant.geocoder.search", new_callable=AsyncMock) as search,
            patch("app.api.routes.assistant.plan_route", new=AsyncMock(side_effect=route)) as plan,
        ):
            draft.return_value = RouteDraft(
                origin=None, use_location=True, stops=["[fuel]"], destination="Dostyk Plaza"
            )
            yield client, headers, draft, search, plan


def locate(client, headers):
    result = client.post(RUN, headers=headers, json={"text": "От меня до ТЦ через заправку"})
    assert result.status_code == 200, result.text
    assert result.json()["status"] == "need_location"
    return client.post(
        RESUME,
        headers=headers,
        json={"action": "location", "location": START, "token": result.json()["token"]},
    )


def test_fastest_reachable_station_on_corridor(api):
    client, headers, draft, search, plan = api
    search.side_effect = [
        [place("ТЦ", **FINISH)],
        [
            place("Сзади", 43.252, 76.95),
            place("Медленно", 43.24, 76.951),
            place("Быстро", 43.22, 76.952),
            place("Далеко", 43.23, 76.99),
        ],
    ]
    result = locate(client, headers)
    assert result.status_code == 200, result.text
    data = result.json()
    assert data["status"] == "ready"
    assert data["points"][1]["name"] == "Быстро"
    assert data["route"]["duration_s"] == 630
    assert draft.await_count == 1
    assert plan.await_count == 4
    assert all(call.args[0].snap_radius_m == 75 for call in plan.await_args_list)


@pytest.mark.parametrize("action", ["accept", "reject"])
def test_directional_confirmation(api, action):
    client, headers, draft, search, plan = api
    search.side_effect = [
        [place("ТЦ", **FINISH)],
        [],
        [place("Север", 43.251, 76.95), place("Юг", 43.22, 76.967)],
    ]
    result = locate(client, headers).json()
    assert result["status"] == "need_input"
    assert result["points"][1]["point"] is None
    assert result["points"][1]["proposal"]["direction"] == "на юг"
    assert result["route"] is None
    data = client.post(
        RESUME,
        headers=headers,
        json={
            "token": result["token"],
            "index": 1,
            "action": action,
        },
    ).json()
    assert draft.await_count == 1
    assert search.await_count == 3
    if action == "accept":
        assert data["status"] == "ready"
        assert data["points"][1]["name"] == "Юг"
        assert plan.await_count == 3
    else:
        assert data["route"] is None
        assert data["token"] is None
        assert plan.await_count == 2


def test_ambiguous_choice_and_multiple_stops(api):
    client, headers, draft, search, plan = api
    draft.return_value = RouteDraft(
        origin="Старт", use_location=False, stops=["[fuel]", "Аптека"], destination="Финиш"
    )
    search.side_effect = [
        [place("Старт", **START)],
        [place("Финиш", **FINISH), place("Другой", 43.27, 76.91)],
        [place("Аптека", 43.22, 76.95)],
        [place("АЗС", 43.24, 76.952)],
    ]
    with patch(
        "app.ai.harness.AgentHarness.select_place",
        return_value=PlaceSelection(index=None, confidence="low"),
    ):
        result = client.post(RUN, headers=headers, json={"text": "Маршрут"}).json()
    assert result["status"] == "need_input"
    plan.assert_not_awaited()
    choice = {"token": result["token"], "index": 3, "action": "select", "option_id": "Другая точка"}
    assert client.post(RESUME, headers=headers, json=choice).status_code == 422
    choice["option_id"] = "Финиш"
    data = client.post(RESUME, headers=headers, json=choice).json()
    assert data["status"] == "ready"
    assert [point["name"] for point in data["points"]] == ["Старт", "АЗС", "Аптека", "Финиш"]
    assert plan.await_args_list[0].args[0].destination.lat == 43.22
    assert draft.await_count == 1


def test_plan_authorization_and_tampering(api):
    client, headers, draft, search, plan = api
    assert client.post(RUN, json={"text": "Маршрут"}).status_code == 401
    token = client.post(RUN, headers=headers, json={"text": "Маршрут"}).json()["token"]
    action = {"token": "bad." + token, "action": "location", "location": START}
    assert client.post(RESUME, headers=headers, json=action).status_code == 422
    credentials = {"email": "other@example.com", "password": "password-12345"}
    client.post("/api/v1/auth/register", json={**credentials, "full_name": "Other Driver"})
    login = client.post(
        "/api/v1/auth/login", headers={"X-RouteOpt-Client": "web"}, json=credentials
    )
    other = {"Authorization": "Bearer " + login.json()["access_token"]}
    action["token"] = token
    assert client.post(RESUME, headers=other, json=action).status_code == 403
    search.assert_not_awaited()
    plan.assert_not_awaited()


def test_direct_route_without_browser_location(api):
    client, headers, draft, search, plan = api
    draft.return_value = RouteDraft(
        origin="Старт", use_location=False, stops=[], destination="Финиш"
    )
    search.side_effect = [[place("Старт", **START)], [place("Финиш", **FINISH)]]
    response = client.post(RUN, headers=headers, json={"text": "От старта до финиша"})
    assert response.status_code == 200
    assert response.json()["status"] == "ready"
    assert response.json()["token"] is None
    plan.assert_awaited_once()


def test_missing_location_returns_editable_points(api):
    client, headers, draft, search, plan = api
    search.return_value = [place("Финиш", **FINISH)]
    first = client.post(RUN, headers=headers, json={"text": "От меня до финиша"}).json()
    response = client.post(
        RESUME, headers=headers, json={"token": first["token"], "action": "location"}
    )
    assert response.json()["status"] == "need_input"
    assert response.json()["points"][0]["point"] is None
    assert response.json()["points"][-1]["point"] == FINISH
    plan.assert_not_awaited()


def test_dialog_survives_restart_and_stale_actions_are_rejected(tmp_path, monkeypatch):
    draft = RouteDraft(origin=None, use_location=True, stops=["[fuel]"], destination="Dostyk Plaza")
    with _make_client(tmp_path, monkeypatch) as client:
        headers = _auth_header(client)
        with patch("app.ai.harness.AgentHarness.route_draft", return_value=draft):
            result = client.post(RUN, headers=headers, json={"text": "До ТЦ через заправку"}).json()
        path = "/api/v1/assistant/threads/" + result["thread_id"]
        assert client.get(path, headers=headers).json()["plan"]["status"] == "need_location"

    with _make_client(tmp_path, monkeypatch) as client:
        with (
            patch(
                "app.api.routes.assistant.geocoder.search",
                side_effect=[
                    [place("ТЦ", **FINISH)],
                    [],
                    [place("Юг", 43.22, 76.967)],
                ],
            ),
            patch("app.api.routes.assistant.plan_route", new=AsyncMock(side_effect=route)),
        ):
            response = client.post(
                RESUME,
                headers=headers,
                json={
                    "action": "location",
                    "location": START,
                    "token": result["token"],
                },
            )
            assert response.json()["status"] == "need_input"
    with _make_client(tmp_path, monkeypatch) as client:
        dialog = client.get(path, headers=headers).json()
        assert dialog["plan"]["points"][1]["proposal"]["option"]["name"] == "Юг"
        action = {"action": "accept", "index": 1, "token": dialog["plan"]["token"]}
        with patch("app.api.routes.assistant.plan_route", new=AsyncMock(side_effect=route)):
            assert client.post(RESUME, headers=headers, json=action).json()["status"] == "ready"
            assert client.post(RESUME, headers=headers, json=action).status_code == 409
        saved = client.get(path, headers=headers).json()
        assert saved["plan"]["points"][1]["name"] == "Юг"
        assert saved["messages"][0]["text"] == "До ТЦ через заправку"
        assert client.delete(path, headers=headers).status_code == 204
        assert client.get(path, headers=headers).status_code == 404


def test_dialog_scope_and_context(api):
    client, headers, draft, search, plan = api
    draft.return_value = RouteDraft(origin=None, use_location=True, stops=[], destination="ТЦ")
    search.return_value = [place("ТЦ", **FINISH)]
    first = locate(client, headers).json()
    base = "/api/v1/assistant/threads"
    path = base + "/" + first["thread_id"]
    ref = {"thread_id": first["thread_id"], "version": first["version"]}
    assert len(client.get(base, headers=headers).json()) == 1
    credentials = {"email": "private@example.com", "password": "test-password-123"}
    client.post("/api/v1/auth/register", json={**credentials, "full_name": "Other User"})
    login = client.post(
        "/api/v1/auth/login", headers={"X-RouteOpt-Client": "web"}, json=credentials
    )
    other = {"Authorization": "Bearer " + login.json()["access_token"]}
    assert client.get(base, headers=other).json() == []
    assert client.get(path, headers=other).status_code == 404
    assert client.delete(path, headers=other).status_code == 404
    assert client.post(RUN, headers=other, json={**ref, "text": "Измени"}).status_code == 404
    search.return_value = [place("Аптека", 43.22, 76.951)]
    draft.return_value = RouteDraft(
        origin=None, use_location=True, stops=["[pharmacy]"], destination="ТЦ"
    )
    updated = client.post(RUN, headers=headers, json={**ref, "text": "Добавь аптеку"}).json()
    assert draft.await_args.kwargs["previous"].destination == "ТЦ"
    assert updated["points"][0]["point"] == START
    assert updated["points"][1]["name"] == "Аптека"
    assert client.post(RUN, headers=headers, json={**ref, "text": "Снова"}).status_code == 409
    with patch("app.ai.harness.AgentHarness.answer") as answer:
        from app.ai.schemas import AssistantResponse

        answer.return_value = AssistantResponse(answer="Около десяти минут", model="test")
        response = client.post(
            "/api/v1/assistant/ask",
            headers=headers,
            json={
                "question": "Сколько ехать?",
                "thread_id": first["thread_id"],
                "version": updated["version"],
            },
        )
        assert response.status_code == 200
        assert answer.await_args.kwargs["history"][-2]["text"] == "Добавь аптеку"
        assert response.json()["plan"]["status"] == "ready"
        assert response.json()["messages"][-1]["text"] == "Около десяти минут"


def snapshot_for(client, result):
    return client.portal.call(
        client.app.state.dialogs.graph.aget_state,
        {"configurable": {"thread_id": result["thread_id"], "checkpoint_id": result["version"]}},
    )


def test_checkpoint_interrupts_and_no_duplicate_calls(api):
    client, headers, draft, search, plan = api
    search.side_effect = [[place("ТЦ", **FINISH)], [], [place("Юг", 43.22, 76.967)]]
    start = client.post(RUN, headers=headers, json={"text": "От меня до ТЦ через заправку"}).json()
    pending = snapshot_for(client, start)
    assert pending.next == ("wait_for_user",)
    assert pending.interrupts[0].value == {"kind": "location"}
    offer = client.post(
        RESUME,
        headers=headers,
        json={"token": start["token"], "action": "location", "location": START},
    ).json()
    paused = snapshot_for(client, offer)
    assert paused.interrupts[0].value["choices"][0]["kind"] == "fuel"
    assert paused.interrupts[0].id != pending.interrupts[0].id
    invalid = {"action": "select", "index": 1, "option_id": "wrong", "token": offer["token"]}
    assert client.post(RESUME, headers=headers, json=invalid).status_code == 422
    with patch("app.ai.harness.AgentHarness.answer") as answer:
        from app.ai.schemas import AssistantResponse

        answer.return_value = AssistantResponse(answer="Есть объезд", model="test")
        question = client.post(
            "/api/v1/assistant/ask",
            headers=headers,
            json={
                "question": "Есть объезд?",
                "thread_id": offer["thread_id"],
                "version": offer["version"],
            },
        ).json()
    assert snapshot_for(client, question).interrupts[0].value["choices"][0]["kind"] == "fuel"
    action = {"token": question["plan"]["token"], "action": "accept", "index": 1}
    completed = client.post(RESUME, headers=headers, json=action).json()
    assert completed["status"] == "ready"
    assert not snapshot_for(client, completed).interrupts
    assert draft.await_count == 1
    assert search.await_count == 3
    assert plan.await_count == 3


def test_failed_confirmation_can_be_rejected_on_retry(api):
    from app.routing.route_planner import RouteError

    client, headers, draft, search, plan = api
    search.side_effect = [[place("ТЦ", **FINISH)], [], [place("Юг", 43.22, 76.967)]]
    offer = locate(client, headers).json()
    action = {"token": offer["token"], "action": "accept", "index": 1}
    plan.side_effect = RouteError("routing_timeout", "Failed", 504)
    assert client.post(RESUME, headers=headers, json=action).status_code == 504
    action["action"] = "reject"
    rejected = client.post(RESUME, headers=headers, json=action)
    assert rejected.status_code == 200, rejected.text
    assert rejected.json()["points"][1]["point"] is None
    assert rejected.json()["token"] is None

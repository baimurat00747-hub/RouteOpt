from datetime import datetime

import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.routing.route_planner import RoutePlanner
from app.routing.snapshot import graph_from_snapshot, load_graph
from app.schemas.routing import GraphSnapshot, RouteResponse


def body(graph, origin="s", destination="t"):
    return {
        "origin": {"lat": graph.nodes[origin].lat, "lon": graph.nodes[origin].lon},
        "destination": {"lat": graph.nodes[destination].lat, "lon": graph.nodes[destination].lon},
    }


def snapshot(graph):
    return {
        "schema_version": 1,
        "version": graph.version,
        "source": graph.source,
        "source_timestamp": graph.source_timestamp.isoformat(),
        "validation_status": "candidate",
        "attribution": "Synthetic test network; not OSM data",
        "nodes": [
            {"id": key, "lat": point.lat, "lon": point.lon} for key, point in graph.nodes.items()
        ],
        "edges": [vars(edge) for edge in graph.edges.values()],
        "turns": [],
    }


@pytest.mark.parametrize("path", ["/route", "/api/v1/routes"])
def test_route_contract_provenance_and_readiness(graph, path):
    with TestClient(create_app(planner=RoutePlanner(graph))) as client:
        response = client.post(path, json=body(graph))
        assert response.status_code == 200
        result = RouteResponse.model_validate(response.json())
        assert result.edge_ids == ["sa", "at"]
        assert result.geometry.coordinates[0] == (76.944, 43.238)
        assert result.duration_s == 20
        assert result.graph_source == "fixture"
        assert result.traffic_status == "not_connected"
        assert result.forecast_status == "not_requested"
        assert (
            datetime.fromisoformat(response.json()["generated_at"].replace("Z", "+00:00"))
            .utcoffset()
            .total_seconds()
            == 0
        )
        assert client.get("/ready").json()["graph_version"] == graph.version


def test_missing_graph_is_unavailable_but_process_is_alive(graph):
    with TestClient(create_app(config=Settings(_env_file=None))) as client:
        assert client.get("/health").json() == {"status": "ok"}
        for response in [
            client.get("/ready"),
            client.post("/route", json=body(graph)),
            client.post("/api/v1/routes", json=body(graph)),
        ]:
            assert response.status_code == 503
            assert response.json()["error"]["code"] == "graph_unavailable"


@pytest.mark.parametrize(
    "change",
    [
        {"strategy": "forecast"},
        {"strategy": "current_traffic"},
        {"extra": "private"},
        {"origin": {"lat": 91, "lon": 76}},
        {"origin": {"lat": "43", "lon": 76}},
        {"origin": {"lat": True, "lon": 76}},
        {"origin": {"lat": 43}},
    ],
)
def test_invalid_request_is_typed_and_does_not_echo_input(graph, change):
    with TestClient(create_app(planner=RoutePlanner(graph))) as client:
        response = client.post("/route", json={**body(graph), **change})
        assert response.status_code == 422
        assert response.json()["error"]["code"] == "invalid_request"
        assert "private" not in response.text


def test_same_point_no_route_and_off_network(graph):
    with TestClient(create_app(planner=RoutePlanner(graph))) as client:
        assert client.post("/route", json=body(graph, "s", "s")).status_code == 422
        response = client.post("/route", json=body(graph, "t", "s"))
        assert response.status_code == 404
        assert response.json()["error"]["code"] == "no_route"
        response = client.post("/route", json={**body(graph), "origin": {"lat": 44, "lon": 77}})
        assert response.status_code == 422
        assert response.json()["error"]["code"] == "point_not_on_network"


def test_runtime_refuses_fixtures_and_candidates(graph, tmp_path):
    data = snapshot(graph)
    path = tmp_path / "graph.json"
    for source, status in [("fixture", "validated"), ("osm", "candidate")]:
        data.update(source=source, validation_status=status)
        path.write_text(GraphSnapshot.model_validate(data).model_dump_json())
        with pytest.raises(ValueError, match="validated OSM"):
            load_graph(path)


def test_loader_validation_and_configured_startup(graph, tmp_path):
    data = snapshot(graph)
    data.update(source="osm", validation_status="validated")
    path = tmp_path / "graph.json"
    path.write_text(GraphSnapshot.model_validate(data).model_dump_json())
    with TestClient(create_app(config=Settings(_env_file=None, graph_path=path))) as client:
        assert client.post("/route", json=body(graph)).status_code == 200
    data["nodes"].append(data["nodes"][0])
    with pytest.raises(ValueError, match="Duplicate node"):
        graph_from_snapshot(GraphSnapshot.model_validate(data))
    path.write_text("{}")
    with pytest.raises(ValueError):
        with TestClient(create_app(config=Settings(_env_file=None, graph_path=path))):
            pass


def test_openapi_documents_errors_and_strategy(graph):
    with TestClient(create_app(planner=RoutePlanner(graph))) as client:
        spec = client.get("/openapi.json").json()
        responses = spec["paths"]["/route"]["post"]["responses"]
        assert {"200", "404", "422", "503"} <= responses.keys()
        assert spec["components"]["schemas"]["RouteRequest"]["additionalProperties"] is False

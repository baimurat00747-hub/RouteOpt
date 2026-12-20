from datetime import UTC, datetime

import pytest

from app.routing.graph import Edge, Point, RoadGraph


@pytest.fixture
def graph():
    return RoadGraph(
        version="synthetic-test-v1",
        source="fixture",
        source_timestamp=datetime(2026, 10, 14, tzinfo=UTC),
        nodes={
            "s": Point(43.238, 76.944),
            "a": Point(43.238, 76.945),
            "t": Point(43.238, 76.946),
            "b": Point(43.239, 76.944),
            "c": Point(43.239, 76.946),
            "z": Point(43.240, 76.948),
            "q": Point(43.240, 76.949),
        },
        edges=[
            Edge("sa", "s", "a", 10, "w1"),
            Edge("at", "a", "t", 10, "w1"),
            Edge("sb", "s", "b", 10, "w2"),
            Edge("bc", "b", "c", 10, "w3"),
            Edge("ct", "c", "t", 10, "w4"),
            Edge("zq", "z", "q", 10, "w5"),
        ],
    )

@pytest.fixture(autouse=True)
def isolate_runtime_environment(monkeypatch):
    variables = (
        "ROUTING_ENGINE",
        "ROUTING_ENGINE_URL",
        "GRAPH_PATH",
        "PILOT_OSM_PATH",
        "INTERSECTION_GRAPH_PATH",
        "INTERSECTION_AUDIT_PATH",
        "INTERSECTION_SOURCE_PATH",
        "DATABASE_URL",
        "MAX_SNAP_DISTANCE_M",
    )

    for variable in variables:
        monkeypatch.delenv(variable, raising=False)

    monkeypatch.setenv(
        "ROUTING_ENGINE",
        "local_graph",
    )

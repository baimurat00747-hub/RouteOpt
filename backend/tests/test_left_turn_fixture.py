

import json
from pathlib import Path

from app.routing.route_planner import RoutePlanner
from app.routing.snapshot import graph_from_snapshot
from app.schemas.routing import GraphSnapshot, SnapshotTurn

FIXTURE = Path(__file__).resolve().parents[2] / "fixtures/left_turn_detour_v1.json"


def test_left_turn_fixture_routes_and_reference_times():
    fixture = json.loads(FIXTURE.read_text(encoding="utf-8"))
    snapshot = GraphSnapshot.model_validate(fixture["graph"])
    graph = graph_from_snapshot(snapshot)
    origin = graph.nodes[fixture["origin_node"]]
    destination = graph.nodes[fixture["destination_node"]]
    turn = fixture["affected_turn"]
    affected = (turn["incoming"], turn["outgoing"])

    for case in fixture["route_plan_cases"]:
        costs = {}
        for name, path in fixture["paths"].items():
            moves = list(zip(path, path[1:], strict=False))
            assert all(graph.can_turn(*move) for move in moves)
            if case["closed"] and affected in moves:
                continue
            costs[name] = sum(graph.edges[edge].duration_s for edge in path)
            if affected in moves:
                costs[name] += case["delay_s"]

        assert min(costs, key=costs.__getitem__) == case["expected_path"]
        assert costs[case["expected_path"]] == case["expected_duration_s"]

    direct = RoutePlanner(graph).plan(origin, destination)
    assert [item.edge_id for item in direct.traversals] == fixture["paths"]["direct"]
    assert direct.duration_s == 40

    prohibited_turn = SnapshotTurn(**turn, kind="no")
    closed_graph = graph_from_snapshot(
        snapshot.model_copy(update={"turns": [*snapshot.turns, prohibited_turn]})
    )
    detour = RoutePlanner(closed_graph).plan(origin, destination)
    assert [item.edge_id for item in detour.traversals] == fixture["paths"]["detour"]
    assert detour.duration_s == 65

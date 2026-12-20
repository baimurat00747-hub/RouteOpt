from datetime import UTC, datetime
from math import inf, nan
from random import Random

import pytest

from app.routing.graph import Edge, Point, RoadGraph, TurnRule, distance_m
from app.routing.route_planner import RouteError, RoutePlanner


def edge_ids(route):
    return [part.edge_id for part in route.traversals]


def with_turns(graph, turns):
    return RoadGraph(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
        edges=list(graph.edges.values()),
        turns=turns,
    )


def test_static_fastest_and_request_local_costs_change_path(graph):
    planner = RoutePlanner(graph)
    origin, destination = graph.nodes["s"], graph.nodes["t"]
    static = planner.plan(origin, destination)
    congested = planner.plan(origin, destination, {"at": 100})
    assert edge_ids(static) == ["sa", "at"]
    assert static.duration_s == 20
    assert edge_ids(congested) == ["sb", "bc", "ct"]
    assert congested.duration_s == 30
    assert congested.geometry != static.geometry
    assert edge_ids(planner.plan(origin, destination)) == ["sa", "at"]


def test_missing_costs_fall_back_and_closure_excludes_edge(graph):
    planner = RoutePlanner(graph)
    assert edge_ids(planner.plan(graph.nodes["s"], graph.nodes["t"], {})) == ["sa", "at"]
    assert edge_ids(planner.plan(graph.nodes["s"], graph.nodes["t"], {"at": None})) == [
        "sb",
        "bc",
        "ct",
    ]


@pytest.mark.parametrize("cost", [0, -1, nan, inf])
def test_invalid_costs_rejected(graph, cost):
    with pytest.raises(ValueError):
        RoutePlanner(graph).plan(graph.nodes["s"], graph.nodes["t"], {"at": cost})


def test_unknown_cost_edge_rejected(graph):
    with pytest.raises(ValueError):
        RoutePlanner(graph).plan(graph.nodes["s"], graph.nodes["t"], {"missing": 1})


def test_one_way_reverse_and_disconnected_network(graph):
    planner = RoutePlanner(graph)
    for start, end in [("t", "s"), ("s", "z")]:
        with pytest.raises(RouteError, match="No permitted") as exc:
            planner.plan(graph.nodes[start], graph.nodes[end])
        assert exc.value.code == "no_route"


def test_prohibited_turn_requires_alternate_route(graph):
    graph = with_turns(graph, [TurnRule("sa", "at", "no")])
    assert edge_ids(RoutePlanner(graph).plan(graph.nodes["s"], graph.nodes["t"])) == [
        "sb",
        "bc",
        "ct",
    ]


def test_only_turn_and_incoming_edge_state():
    graph = RoadGraph(
        version="turn-state",
        source="fixture",
        source_timestamp=datetime.now(UTC),
        nodes={
            "s": Point(43, 76),
            "v": Point(43, 76.001),
            "b": Point(43.001, 76),
            "t": Point(43, 76.002),
            "x": Point(43.001, 76.001),
        },
        edges=[
            Edge("sv", "s", "v", 1, "1"),
            Edge("sb", "s", "b", 2, "2"),
            Edge("bv", "b", "v", 2, "3"),
            Edge("vt", "v", "t", 1, "4"),
            Edge("vx", "v", "x", 1, "5"),
        ],
        turns=[TurnRule("sv", "vx", "only")],
    )
    route = RoutePlanner(graph).plan(graph.nodes["s"], graph.nodes["t"])
    assert edge_ids(route) == ["sb", "bv", "vt"]
    assert route.duration_s == 5


def test_partial_same_edge_and_proportional_cost(graph):
    origin, destination = Point(43.238, 76.94425), Point(43.238, 76.94475)
    route = RoutePlanner(graph).plan(origin, destination)
    assert edge_ids(route) == ["sa"]
    assert route.duration_s == pytest.approx(5)
    assert route.distance_m == pytest.approx(distance_m(origin, destination), rel=1e-5)
    assert route.geometry == (origin, destination)


def test_partial_edges_and_destination_turn_rule(graph):
    origin, destination = Point(43.238, 76.9445), Point(43.238, 76.9455)
    route = RoutePlanner(graph).plan(origin, destination)
    assert edge_ids(route) == ["sa", "at"]
    assert route.duration_s == pytest.approx(10)
    graph = with_turns(graph, [TurnRule("sa", "at", "no")])
    with pytest.raises(RouteError):
        RoutePlanner(graph).plan(origin, destination)


def test_both_directions_considered_for_mid_edge_origin(graph):
    reverse = Edge("as", "a", "s", 10, "w1")
    graph = RoadGraph(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
        edges=[*graph.edges.values(), reverse],
        turns=[TurnRule("sa", "at", "no")],
    )
    route = RoutePlanner(graph).plan(Point(43.238, 76.9445), graph.nodes["t"])
    assert edge_ids(route) == ["as", "sb", "bc", "ct"]


def test_no_immediate_u_turn(graph):
    graph = RoadGraph(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
        edges=[*graph.edges.values(), Edge("as", "a", "s", 10, "w1")],
    )
    assert not graph.can_turn("sa", "as")


def test_reverse_partial_route_on_two_way_segment(graph):
    graph = RoadGraph(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
        edges=[*graph.edges.values(), Edge("as", "a", "s", 10, "w1")],
    )
    route = RoutePlanner(graph).plan(Point(43.238, 76.94475), Point(43.238, 76.94425))
    assert edge_ids(route) == ["as"]
    assert route.duration_s == pytest.approx(5)


def test_backward_same_one_way_segment_can_take_a_legal_loop(graph):
    graph = RoadGraph(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
        edges=[
            *graph.edges.values(),
            Edge("tc", "t", "c", 10, "w4"),
            Edge("cb", "c", "b", 10, "w3"),
            Edge("bs", "b", "s", 10, "w2"),
        ],
    )
    route = RoutePlanner(graph).plan(Point(43.238, 76.94475), Point(43.238, 76.94425))
    assert edge_ids(route) == ["sa", "at", "tc", "cb", "bs", "sa"]
    assert route.duration_s == pytest.approx(45)


@pytest.mark.parametrize("seed", range(8))
def test_search_matches_independent_bellman_ford_oracle(graph, seed):
    graph = with_turns(graph, [TurnRule("sa", "at", "no")] if seed % 2 else [])
    random = Random(seed)
    costs = {
        edge_id: (None if random.random() < 0.2 else random.randint(1, 100))
        for edge_id in graph.edges
    }
    planner = RoutePlanner(graph)
    for source in graph.nodes:
        expected = {edge_id: inf for edge_id in graph.edges}
        for edge_id in graph.outgoing[source]:
            if costs[edge_id] is not None:
                expected[edge_id] = costs[edge_id]
        for _ in range(len(graph.edges)):
            for incoming, edge in graph.edges.items():
                for outgoing in graph.outgoing[edge.target]:
                    if costs[outgoing] is not None and graph.can_turn(incoming, outgoing):
                        expected[outgoing] = min(
                            expected[outgoing], expected[incoming] + costs[outgoing]
                        )
        for target in graph.nodes:
            if target == source:
                continue
            duration = min(
                (
                    value
                    for edge_id, value in expected.items()
                    if graph.edges[edge_id].target == target
                ),
                default=inf,
            )
            if duration == inf:
                with pytest.raises(RouteError):
                    planner.plan(graph.nodes[source], graph.nodes[target], costs)
            else:
                route = planner.plan(graph.nodes[source], graph.nodes[target], costs)
                assert route.duration_s == pytest.approx(duration)


def test_snap_distance_and_geojson_order(graph):
    planner = RoutePlanner(graph)
    route = planner.plan(Point(43.23801, 76.94425), graph.nodes["t"])
    assert 1 < route.origin.distance_m < 2
    assert route.geometry[0].geojson() == pytest.approx([76.94425, 43.238])
    with pytest.raises(RouteError) as exc:
        planner.plan(Point(44, 77), graph.nodes["t"])
    assert exc.value.code == "point_not_on_network"


def test_snap_does_not_jump_to_a_farther_routable_road(graph):
    with pytest.raises(RouteError):
        RoutePlanner(graph, max_snap_distance_m=200).plan(graph.nodes["q"], graph.nodes["t"])


@pytest.mark.parametrize("lat,lon", [(nan, 76), (43, inf), (91, 76), (43, 181)])
def test_bad_coordinates(lat, lon):
    with pytest.raises(ValueError):
        Point(lat, lon)


def test_graph_rejects_duplicate_edges_dangling_turns_and_bad_costs(graph):
    base = dict(
        version=graph.version,
        source=graph.source,
        source_timestamp=graph.source_timestamp,
        nodes=graph.nodes,
    )
    edges = list(graph.edges.values())
    for invalid in [
        edges + [edges[0]],
        [Edge("bad", "s", "missing", 1, "w")],
        [Edge("bad", "s", "s", 1, "w")],
        [Edge("bad", "s", "a", nan, "w")],
    ]:
        with pytest.raises(ValueError):
            RoadGraph(**base, edges=invalid)
    for turns in [
        [TurnRule("sa", "bc", "no")],
        [TurnRule("sa", "missing", "no")],
        [TurnRule("sa", "at", "only"), TurnRule("sa", "at", "no")],
    ]:
        with pytest.raises(ValueError):
            RoadGraph(**base, edges=edges, turns=turns)

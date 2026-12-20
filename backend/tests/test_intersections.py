
import json
from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.routing.graph import Edge, Point, RoadGraph, TurnRule
from app.routing.intersections import IntersectionInspector, angle, load_inspector
from app.routing.osm_import import import_osm
from app.routing.osm_source import ENDPOINT, Bounds, Pilot, digest, query_for
from app.routing.route_planner import RouteError


def graph(nodes, edges, turns=()):
    return RoadGraph(
        version="synthetic-intersections",
        source="fixture",
        source_timestamp=datetime(2026, 10, 14, tzinfo=UTC),
        nodes={n: Point(43 + y * 0.0001, 76 + x * 0.0001) for n, (x, y) in nodes.items()},
        edges=[Edge(i, a, b, cost, way) for i, a, b, cost, way in edges],
        turns=turns,
    )


def junction_graph():
    return graph(
        {"s": (0, 0), "a": (5, 0), "b": (10, 0), "n": (5, 5), "d": (5, -5)},
        [
            ("sa", "s", "a", 100, "main"),
            ("as", "a", "s", 100, "main"),
            ("ab", "a", "b", 1, "main"),
            ("an", "a", "n", 1, "north"),
            ("ad", "a", "d", 1, "south"),
        ],
    )


def test_circle_includes_all_junctions_and_orients_from_partial_approach():
    g = junction_graph()
    start = Point(43, 76.00025)
    result = IntersectionInspector(g).nearby(start, 90, 250)
    assert len(result) == 1 and result[0].id == "a"
    a = result[0].approach
    assert a.distance_m == pytest.approx(g.lengths["sa"] / 2)
    assert a.incoming_edge_id == "sa"
    assert a.heading_deg == pytest.approx(90, abs=0.01)
    assert a.geometry.coordinates == [tuple(start.geojson()), tuple(g.nodes["a"].geojson())]
    assert sorted(abs(b.relative_bearing_deg) for b in result[0].branches) == pytest.approx(
        [0, 90, 90, 180], abs=0.01
    )
    assert not result[0].signs and result[0].signs_status == "incomplete"


def test_opposite_heading_cannot_reach_forward_junction():
    g = junction_graph()
    result = IntersectionInspector(g).nearby(Point(43, 76.00025), 270, 250)
    assert result[0].approach is None
    assert all(b.relative_bearing_deg is None for b in result[0].branches)


def test_unknown_heading_considers_both_starting_directions():
    g = junction_graph()
    assert IntersectionInspector(g).nearby(Point(43, 76.00025), None, 250)[0].approach is not None


def test_bend_and_spatial_crossing_without_shared_node_are_not_junctions():
    g = graph(
        {"s": (0, 0), "a": (5, 0), "b": (5, 5), "c": (4, -2), "d": (4, 2)},
        [("sa", "s", "a", 1, "m"), ("ab", "a", "b", 1, "m"), ("cd", "c", "d", 1, "bridge")],
    )
    assert IntersectionInspector(g).nearby(g.nodes["s"], 90, 250) == []


def test_radius_is_spatial_not_a_path_length_cap_and_distance_not_duration_wins():
    nodes = {
        "s": (0, 0),
        "a": (2, 0),
        "b": (4, 0),
        "z": (4, 2),
        "n": (4, 4),
        "d": (6, 2),
        "x": (2, 50),
        "y": (4, 50),
    }
    edges = [
        ("sa", "s", "a", 1, "m"),
        ("ab", "a", "b", 1, "m"),
        ("bz", "b", "z", 1000, "m"),
        ("ax", "a", "x", 1, "m"),
        ("xy", "x", "y", 1, "m"),
        ("yz", "y", "z", 1, "m"),
        ("zn", "z", "n", 1, "n"),
        ("zd", "z", "d", 1, "d"),
    ]
    g = graph(nodes, edges)
    short = IntersectionInspector(g).nearby(g.nodes["s"], 90, 250)
    z = next(i for i in short if i.id == "z")
    assert z.approach.incoming_edge_id == "bz"
    restricted = graph(nodes, edges, [TurnRule("sa", "ab", "no")])
    z = next(
        i
        for i in IntersectionInspector(restricted).nearby(restricted.nodes["s"], 90, 250)
        if i.id == "z"
    )
    assert z.straight_distance_m < 250 and z.approach.distance_m > 1000
    assert z.approach.incoming_edge_id == "yz"
    assert "x" not in {i.id for i in short}


def test_exact_node_retains_incoming_turn_restriction():
    g = graph(
        {"s": (-3, 0), "a": (0, 0), "b": (2, 0), "c": (4, 0), "n": (2, 2)},
        [
            ("sa", "s", "a", 1, "m"),
            ("ab", "a", "b", 1, "m"),
            ("bc", "b", "c", 1, "m"),
            ("bn", "b", "n", 1, "n"),
        ],
        [TurnRule("sa", "ab", "no")],
    )
    assert IntersectionInspector(g).nearby(g.nodes["a"], 90, 250)[0].approach is None


def sign_network(tags, other_arm_tags=None):
    nodes = {
        "osm:n:1": (0, 0),
        "osm:n:2": (3, 0),
        "osm:n:3": (6, 0),
        "osm:n:4": (6, 3),
        "osm:n:5": (9, 0),
    }
    edges = [
        ("12", "osm:n:1", "osm:n:2", 1, "osm:w:10"),
        ("23", "osm:n:2", "osm:n:3", 1, "osm:w:10"),
        ("34", "osm:n:3", "osm:n:4", 1, "osm:w:20"),
        ("35", "osm:n:3", "osm:n:5", 1, "osm:w:30"),
    ]
    g = graph(nodes, edges)
    elements = [
        {
            "type": "node",
            "id": int(n.split(":")[-1]),
            "lat": p.lat,
            "lon": p.lon,
            "tags": tags if n == "osm:n:2" else (other_arm_tags or {}) if n == "osm:n:4" else {},
        }
        for n, p in g.nodes.items()
    ]
    elements += [
        {"type": "way", "id": i, "nodes": ns, "tags": {"highway": "residential"}}
        for i, ns in [(10, [1, 2, 3]), (20, [3, 4]), (30, [3, 5])]
    ]
    return g, elements


@pytest.mark.parametrize(
    "tags,expected",
    [
        ({"highway": "give_way", "direction": "forward"}, ["give_way"]),
        ({"highway": "give_way", "direction": "backward"}, []),
        ({"traffic_sign": "KZ:2.1", "traffic_sign:direction": "forward"}, ["KZ:2.1"]),
        ({"traffic_sign:forward": "KZ:2.1"}, ["KZ:2.1"]),
        ({"traffic_sign": "KZ:2.1"}, []),
    ],
)
def test_only_direction_bound_signs_on_selected_approach(tags, expected):
    g, elements = sign_network(tags, {"traffic_sign:forward": "OTHER_ARM"})
    result = IntersectionInspector(g, elements=elements).nearby(g.nodes["osm:n:1"], 90, 250)[0]
    assert [s.code for s in result.signs] == expected
    assert all(s.evidence == "osm_unverified" for s in result.signs)


def test_signs_behind_origin_and_ambiguous_multi_way_node_are_omitted():
    g, elements = sign_network({"traffic_sign:forward": "KZ:2.1"})
    inspector = IntersectionInspector(g, elements=elements)
    result = inspector.nearby(Point(43, 76.00045), 90, 250)[0]
    assert result.signs == []
    elements.append({"type": "way", "id": 99, "nodes": [2, 4], "tags": {"highway": "residential"}})
    assert (
        IntersectionInspector(g, elements=elements).nearby(g.nodes["osm:n:1"], 90, 250)[0].signs
        == []
    )


def test_heading_does_not_switch_to_farther_road():
    g = graph(
        {"s": (0, 0), "a": (5, 0), "x": (0, 1), "y": (0, 4)},
        [("sa", "s", "a", 1, "m"), ("xy", "x", "y", 1, "n")],
    )
    with pytest.raises(RouteError, match="Heading"):
        IntersectionInspector(g).nearby(Point(43, 76.0002), 0, 250)


@pytest.mark.parametrize(
    "changes",
    [
        {"radius_m": 199},
        {"radius_m": 301},
        {"radius_m": "250"},
        {"heading_deg": 360},
        {"heading_deg": "90"},
        {"origin": {"lat": 91, "lon": 76}},
        {"extra": True},
    ],
)
def test_api_strict_boundaries(changes):
    with TestClient(
        create_app(
            inspector=IntersectionInspector(junction_graph()), config=Settings(_env_file=None)
        )
    ) as client:
        body = {"origin": {"lat": 43, "lon": 76}, "heading_deg": 90, **changes}
        response = client.post("/intersections/nearby", json=body)
        assert response.status_code == 422
        assert response.json()["error"]["code"] == "invalid_request"


def test_api_candidate_inspection_does_not_enable_route():
    with TestClient(
        create_app(
            inspector=IntersectionInspector(junction_graph()), config=Settings(_env_file=None)
        )
    ) as client:
        r = client.post("/intersections/nearby", json={"origin": {"lat": 43, "lon": 76}})
        assert r.status_code == 200 and r.json()["coverage"] == "partial"
        assert client.get("/ready").status_code == 503
        assert client.post("/maneuvers/nearest", json={}).status_code == 404
    with TestClient(create_app(config=Settings(_env_file=None))) as client:
        assert (
            client.post(
                "/intersections/nearby", json={"origin": {"lat": 43, "lon": 76}}
            ).status_code
            == 503
        )


def test_loader_binds_candidate_audit_and_sign_source(tmp_path):
    pilot = Pilot(
        id="fixture",
        description="Invented source",
        core=Bounds(south=43, west=76, north=43.01, east=76.01),
        extract=Bounds(south=42.999, west=75.999, north=43.011, east=76.011),
    )
    raw = {
        "osm3s": {"timestamp_osm_base": "2026-10-14T12:00:00Z"},
        "elements": [
            {"type": "node", "id": 1, "lat": 43.001, "lon": 76.001},
            {"type": "node", "id": 2, "lat": 43.001, "lon": 76.002},
            {"type": "way", "id": 10, "nodes": [1, 2], "tags": {"highway": "residential"}},
        ],
    }
    extract = {
        "manifest": {
            "format_version": 1,
            "endpoint": ENDPOINT,
            "source_timestamp": "2026-10-14T12:00:00+00:00",
            "source_sha256": digest(raw),
            "query": query_for(pilot),
            "pilot": pilot.model_dump(),
            "license": "ODbL-1.0",
        },
        "osm": raw,
    }
    snapshot, audit = import_osm(extract, pilot)
    paths = [tmp_path / n for n in ["graph.json", "audit.json", "source.json"]]
    for p, data in zip(paths, [snapshot.model_dump(mode="json"), audit, extract], strict=True):
        p.write_text(json.dumps(data))
    assert load_inspector(*paths).graph.source == "osm"
    audit["source_sha256"] = "wrong"
    paths[1].write_text(json.dumps(audit))
    with pytest.raises(ValueError, match="source"):
        load_inspector(*paths)
    with pytest.raises(ValueError, match="requires"):
        with TestClient(
            create_app(config=Settings(_env_file=None, intersection_graph_path=paths[0]))
        ):
            pass


def test_orientation_wrap():
    assert angle(350, 10) == 20 and angle(10, 350) == -20


def test_missing_road_names_do_not_break_real_candidate_schemes():
    g = junction_graph()
    inspector = IntersectionInspector(g, ways={"main": {"highway": "residential", "name": None}})
    assert inspector.nearby(g.nodes["s"], 90, 250)[0].street_names == []


def test_signs_before_previous_junction_do_not_bleed_into_next_approach():
    g, elements = sign_network({"traffic_sign:forward": "KZ:2.1"})

    nodes = dict(g.nodes)
    nodes["osm:n:6"] = Point(43.0002, 76.0003)
    edges = [*g.edges.values(), Edge("26", "osm:n:2", "osm:n:6", 1, "osm:w:60")]
    changed = RoadGraph(
        version=g.version,
        source=g.source,
        source_timestamp=g.source_timestamp,
        nodes=nodes,
        edges=edges,
    )
    elements.append({"type": "way", "id": 60, "nodes": [2, 6], "tags": {"highway": "residential"}})
    items = IntersectionInspector(changed, elements=elements).nearby(nodes["osm:n:1"], 90, 250)
    assert next(i for i in items if i.id == "osm:n:3").signs == []

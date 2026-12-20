import copy
import hashlib
import json

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.routing.osm_audit import audit_candidate, component_sizes
from app.routing.osm_import import import_osm
from app.routing.osm_source import (
    Bounds,
    Pilot,
    fetch_extract,
    query_for,
    read_extract,
    restore_preview_extract,
    validate_extract,
    write_json,
)
from app.routing.route_planner import RoutePlanner
from app.routing.snapshot import graph_from_snapshot, load_graph


@pytest.fixture
def pilot():
    return Pilot(
        id="invented-fixture",
        description="Synthetic test area, never actual roads",
        core=Bounds(south=43.23, west=76.94, north=43.24, east=76.95),
        extract=Bounds(south=43.229, west=76.939, north=43.241, east=76.951),
    )


def node(node_id, lat, lon, **tags):
    return {"type": "node", "id": node_id, "lat": lat, "lon": lon, "tags": tags}


def way(way_id, refs, **tags):
    return {"type": "way", "id": way_id, "nodes": refs, "tags": {"highway": "residential", **tags}}


def restriction(relation_id, incoming=10, outgoing=20, via=2, value="no_left_turn", **tags):
    return {
        "type": "relation",
        "id": relation_id,
        "members": [
            {"type": "way", "role": "from", "ref": incoming},
            {"type": "node", "role": "via", "ref": via},
            {"type": "way", "role": "to", "ref": outgoing},
        ],
        "tags": {"type": "restriction", "restriction": value, **tags},
    }


def elements():
    return [
        node(1, 43.235, 76.943),
        node(2, 43.235, 76.944),
        node(3, 43.236, 76.944),
        node(4, 43.235, 76.945),
        node(5, 43.237, 76.946),
        node(6, 43.237, 76.947),
        way(10, [1, 2]),
        way(20, [2, 3]),
        way(30, [2, 4]),
        way(40, [5, 6]),
    ]


def extract_for(pilot, items):
    raw = {
        "version": 0.6,
        "generator": "synthetic-test-fixture",
        "osm3s": {"timestamp_osm_base": "2026-10-14T12:00:00Z"},
        "elements": items,
    }
    with httpx.Client(
        transport=httpx.MockTransport(lambda request: httpx.Response(200, json=raw))
    ) as client:
        return fetch_extract(pilot, client)


def build(pilot, items):
    return import_osm(extract_for(pilot, items), pilot)


def test_restore_preview_extract_preserves_source_and_rejects_tampering(pilot, tmp_path):
    original = extract_for(pilot, elements())
    manifest = original["manifest"]
    payload = json.dumps(original["osm"])
    package = {
        "schema_version": 1,
        "id": pilot.id,
        "bounds": pilot.extract.model_dump(),
        "license": manifest["license"],
        "preview_only": True,
        "fetched_at_utc": manifest["retrieved_at"],
        "source_timestamp_utc": manifest["source_timestamp"],
        "osm_json": payload,
        "sha256": hashlib.sha256(payload.encode()).hexdigest(),
    }
    path = tmp_path / "preview.json"
    path.write_text(json.dumps(package), encoding="utf-8")
    restored = restore_preview_extract(pilot, path)
    assert restored == original
    assert validate_extract(restored) == pilot

    path.write_text(json.dumps({**package, "osm_json": payload + " "}), encoding="utf-8")
    with pytest.raises(ValueError, match="checksum"):
        restore_preview_extract(pilot, path)

    path.write_text(json.dumps({**package, "id": "different-pilot"}), encoding="utf-8")
    with pytest.raises(ValueError, match="configured OSM pilot"):
        restore_preview_extract(pilot, path)


def test_deterministic_candidate_preserves_geometry_and_provenance(pilot):
    items = elements()
    items[6]["nodes"] = [1, 2, 4]
    first, audit = build(pilot, items)
    second, second_audit = build(pilot, list(reversed(items)))

    assert first.edges == second.edges
    assert first.nodes == second.nodes
    repeated, repeated_audit = build(pilot, items)
    assert first == repeated and audit == repeated_audit
    assert first.validation_status == "candidate"
    assert {"osm:w:10:0:f", "osm:w:10:1:f"} <= {edge.id for edge in first.edges}
    assert first.source_timestamp.isoformat() == "2026-10-14T12:00:00+00:00"
    assert "OpenStreetMap" in first.attribution
    assert second_audit["source_sha256"] != audit["source_sha256"]


@pytest.mark.parametrize(
    "tags,expected",
    [
        ({"oneway": "yes"}, {"f"}),
        ({"oneway": "-1"}, {"b"}),
        ({"junction": "roundabout"}, {"f"}),
        ({"junction": "roundabout", "oneway": "no"}, {"f", "b"}),
        ({"oneway": "yes", "oneway:motorcar": "no"}, {"f", "b"}),
        ({"oneway": "yes", "oneway:bicycle": "no"}, {"f"}),
        ({"access": "no", "motorcar": "yes"}, {"f", "b"}),
        ({"access": "yes", "motor_vehicle": "private"}, set()),
        ({"access": "destination"}, set()),
        ({"oneway": "reversible"}, set()),
        ({"access:conditional": "yes @ (Mo-Fr)"}, set()),
        ({"turn:lanes": "left|right"}, set()),
        ({"motorcar:backward": "no"}, set()),
        ({"service": "driveway"}, set()),
        ({"highway": "footway"}, set()),
        ({"maxspeed": "RU:urban"}, set()),
    ],
)
def test_conservative_motorcar_profile(pilot, tags, expected):
    items = elements()
    items[6] = way(10, [1, 2], **tags)
    snapshot, _ = build(pilot, items)
    actual = {
        edge.id.rsplit(":", 1)[1] for edge in snapshot.edges if edge.source_way_id == "osm:w:10"
    }
    assert actual == expected


def test_directional_numeric_speeds_units_and_positive_costs(pilot):
    items = elements()
    items[6] = way(10, [1, 2], **{"maxspeed:forward": "10", "maxspeed:backward": "10 mph"})
    snapshot, audit = build(pilot, items)
    assert audit["ways"]["10"]["speeds"]["f"][0] == 10
    assert audit["ways"]["10"]["speeds"]["b"][0] == pytest.approx(16.09344)
    costs = {edge.id: edge.duration_s for edge in snapshot.edges}
    assert costs["osm:w:10:0:f"] > costs["osm:w:10:0:b"] > 0


@pytest.mark.parametrize(
    "tags,blocked",
    [
        ({"barrier": "gate"}, True),
        ({"barrier": "gate", "access": "yes"}, False),
        ({"barrier": "gate", "access": "yes", "motorcar": "no"}, True),
        ({"barrier": "gate", "access": "yes", "locked": "yes"}, True),
        ({"barrier": "gate", "access": "yes", "opening_hours": "Mo-Fr 09:00-18:00"}, True),
        ({"barrier": "gate", "access": "yes", "opening_hours": "24/7"}, False),
        ({"barrier": "bollard", "access": "yes"}, True),
        ({"access": "private"}, True),
        ({"motorcar:conditional": "yes @ (Mo)"}, True),
    ],
)
def test_barriers_and_node_access(pilot, tags, blocked):
    items = elements()
    items[1]["tags"] = tags
    snapshot, _ = build(pilot, items)
    incident = [e for e in snapshot.edges if "osm:n:2" in {e.source, e.target}]
    assert bool(incident) is not blocked


@pytest.mark.parametrize("value", ["no_left_turn", "only_right_turn"])
def test_turn_relations_are_enforced(pilot, value):
    snapshot, _ = build(pilot, [*elements(), restriction(100, value=value)])
    graph = graph_from_snapshot(snapshot)
    incoming = "osm:w:10:0:f"
    assert graph.can_turn(incoming, "osm:w:20:0:f") is value.startswith("only")
    assert graph.can_turn(incoming, "osm:w:30:0:f") is value.startswith("no")


def test_same_way_u_turn_does_not_block_straight_continuation(pilot):
    items = elements()
    items[6] = way(10, [1, 2, 4])
    snapshot, _ = build(pilot, [*items, restriction(100, outgoing=10, value="no_u_turn")])
    graph = graph_from_snapshot(snapshot)
    assert not graph.can_turn("osm:w:10:0:f", "osm:w:10:0:b")
    assert graph.can_turn("osm:w:10:0:f", "osm:w:10:1:f")
    assert not any(
        t.incoming == "osm:w:10:0:f" and t.outgoing == "osm:w:10:1:f" for t in snapshot.turns
    )


def test_only_turn_to_excluded_road_cannot_be_bypassed(pilot):
    items = elements()
    items[7] = way(20, [2, 3], access="private")
    snapshot, _ = build(pilot, [*items, restriction(100, value="only_right_turn")])
    assert "osm:w:10:0:f" not in {edge.id for edge in snapshot.edges}


@pytest.mark.parametrize("ambiguous", ["incoming", "outgoing"])
def test_ambiguous_only_turn_directions_are_excluded(pilot, ambiguous):
    items = elements()
    if ambiguous == "incoming":
        items[6] = way(10, [1, 2, 4])
    else:
        items[7] = way(20, [3, 2, 4])
    snapshot, audit = build(pilot, [*items, restriction(100, value="only_left_turn")])
    assert "osm:w:10:0:f" not in {edge.id for edge in snapshot.edges}
    assert not snapshot.turns
    assert "ambiguous" in audit["restrictions"][0]["status"]


def test_only_target_removed_by_later_restriction_propagates(pilot):
    r = restriction(200, incoming=20, outgoing=30)
    r["members"][1] = {"type": "way", "role": "via", "ref": 10}
    snapshot, _ = build(pilot, [*elements(), restriction(100, value="only_right_turn"), r])
    assert "osm:w:10:0:f" not in {edge.id for edge in snapshot.edges}


@pytest.mark.parametrize("mode", ["via_way", "conditional", "malformed_from"])
def test_unsupported_and_malformed_restrictions_exclude_approaches(pilot, mode):
    r = restriction(100)
    if mode == "via_way":
        r["members"][1] = {"type": "way", "role": "via", "ref": 30}
    elif mode == "conditional":
        r["tags"]["restriction:conditional"] = "no_left_turn @ (Mo-Fr)"
    else:
        r["members"] = r["members"][1:]
    snapshot, audit = build(pilot, [*elements(), r])
    assert "osm:w:10:0:f" not in {edge.id for edge in snapshot.edges}
    assert audit["counts"]["restricted_edges_excluded"] > 0
    if mode == "malformed_from":
        assert not any(edge.target == "osm:n:2" for edge in snapshot.edges)


def test_noncar_restrictions_and_explicit_car_exemption(pilot):
    for tags in [{"except": "motorcar;bicycle"}, {"type": "restriction:bus"}]:
        snapshot, _ = build(pilot, [*elements(), restriction(100, **tags)])
        assert not snapshot.turns


def test_missing_car_restriction_value_is_not_treated_as_exemption(pilot):
    r = restriction(100)
    del r["tags"]["restriction"]
    snapshot, audit = build(pilot, [*elements(), r])
    assert not any(edge.source_way_id == "osm:w:10" for edge in snapshot.edges)
    assert audit["restrictions"][0]["status"] == "from_way_excluded_unsupported_rule"
    r["tags"]["restriction:bus"] = "no_left_turn"
    snapshot, audit = build(pilot, [*elements(), r])
    assert any(edge.source_way_id == "osm:w:10" for edge in snapshot.edges)
    assert audit["restrictions"][0]["status"] == "not_applicable_to_motorcar"


def test_missing_refs_duplicates_zero_length_and_clipping(pilot):
    items = elements()
    items[6]["nodes"] = [1, 999]
    with pytest.raises(ValueError, match="Incomplete geometry"):
        build(pilot, items)
    with pytest.raises(ValueError, match="Duplicate"):
        build(pilot, [*elements(), elements()[0]])
    items = elements()
    items[0]["lat"], items[0]["lon"] = items[1]["lat"], items[1]["lon"]
    snapshot, audit = build(pilot, items)
    assert "zero_length" in audit["exclusion_counts"]
    items = elements()
    items[0]["lat"] = 43.228
    snapshot, _ = build(pilot, items)
    assert not any(edge.source_way_id == "osm:w:10" for edge in snapshot.edges)


def test_manifest_integrity_and_candidate_runtime_gate(pilot, tmp_path):
    extract = extract_for(pilot, elements())
    path = tmp_path / "raw.json"
    write_json(path, extract)
    assert read_extract(path)[1] == pilot
    changed = copy.deepcopy(extract)
    changed["osm"]["elements"][0]["lat"] += 0.001
    with pytest.raises(ValueError, match="manifest"):
        validate_extract(changed)
    changed = copy.deepcopy(extract)
    changed["manifest"]["query"] += "different query"
    with pytest.raises(ValueError, match="manifest"):
        validate_extract(changed)
    snapshot, _ = import_osm(extract, pilot)
    write_json(path, snapshot.model_dump(mode="json"))
    with pytest.raises(ValueError, match="validated OSM"):
        load_graph(path)
    with pytest.raises(ValueError, match="validated OSM"):
        with TestClient(create_app(config=Settings(_env_file=None, graph_path=path))):
            pass


@pytest.mark.parametrize(
    "status,payload",
    [
        (429, {}),
        (200, {"remark": "runtime error"}),
        (200, {"osm3s": {"timestamp_osm_base": "2026-10-14T12:00:00Z"}, "elements": []}),
    ],
)
def test_download_errors_are_not_saved(pilot, status, payload):
    with httpx.Client(
        transport=httpx.MockTransport(lambda request: httpx.Response(status, json=payload))
    ) as client:
        with pytest.raises((ValueError, httpx.HTTPStatusError)):
            fetch_extract(pilot, client)


def test_download_size_limit_and_no_retry(pilot, monkeypatch):
    calls = []

    def handle(request):
        calls.append(request)
        return httpx.Response(200, content=b"x" * 65)

    monkeypatch.setattr("app.routing.osm_source.MAX_BYTES", 64)
    with httpx.Client(transport=httpx.MockTransport(handle)) as client:
        with pytest.raises(ValueError, match="size limit"):
            fetch_extract(pilot, client)
    assert len(calls) == 1


def test_bounds_and_query_preserve_restriction_members(pilot):
    query = query_for(pilot)
    assert "rel(bw.roads)" in query and "way(r.restrictions)" in query
    assert "out body" in query and "out meta" not in query
    with pytest.raises(ValueError):
        Bounds(south=43, west=76, north=44, east=77)
    with pytest.raises(ValueError):
        Bounds(south=44, west=76, north=43, east=77)


def test_audit_source_consistency_components_probes_and_api(pilot):
    extract = extract_for(pilot, elements())
    snapshot, audit = import_osm(extract, pilot)
    probes = {
        "pilot_id": pilot.id,
        "probes": [
            {
                "id": "connected",
                "origin": {"lat": 43.235, "lon": 76.943},
                "destination": {"lat": 43.236, "lon": 76.944},
            },
            {
                "id": "disconnected",
                "origin": {"lat": 43.235, "lon": 76.943},
                "destination": {"lat": 43.237, "lon": 76.947},
            },
        ],
    }
    result = audit_candidate(extract, snapshot, audit, probes)
    assert result["topology"]["weak_components"] == 2
    assert [p["status"] for p in result["probes"]] == ["route", "no_route"]
    graph = graph_from_snapshot(snapshot)
    assert component_sizes(graph) == ([4, 2], [4, 2])

    with TestClient(create_app(planner=RoutePlanner(graph))) as client:
        response = client.post(
            "/route", json={key: probes["probes"][0][key] for key in ["origin", "destination"]}
        )
        assert response.status_code == 200
        assert response.json()["geometry"]["coordinates"][0] == [76.943, 43.235]
    changed = snapshot.model_copy(update={"version": "different"})
    with pytest.raises(ValueError, match="hashes"):
        audit_candidate(extract, changed, audit, probes)

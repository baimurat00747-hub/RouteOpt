import json
from pathlib import Path

import httpx
import pytest

from app.routing.osm_import import import_osm
from app.routing.osm_source import Bounds, Pilot, fetch_extract
from app.routing.snapshot import graph_from_snapshot

CORPUS = json.loads(
    (Path(__file__).resolve().parents[2] / "fixtures/road_semantics_v1.json").read_text()
)


@pytest.mark.parametrize("case", CORPUS["cases"], ids=lambda case: case["id"])
def test_shared_transition_consequences(case):
    pilot = Pilot(
        id="semantic-corpus",
        description="Invented",
        core=Bounds(south=43.23, west=76.94, north=43.24, east=76.95),
        extract=Bounds(south=43.229, west=76.939, north=43.241, east=76.951),
    )
    raw = {
        "version": 0.6,
        "generator": "synthetic-corpus",
        "osm3s": {"timestamp_osm_base": CORPUS["source_timestamp"]},
        "elements": case["elements"],
    }
    with httpx.Client(
        transport=httpx.MockTransport(lambda _: httpx.Response(200, json=raw))
    ) as client:
        extract = fetch_extract(pilot, client)
    snapshot, _ = import_osm(extract, pilot)
    graph = graph_from_snapshot(snapshot)
    edges = {edge.id for edge in snapshot.edges}
    incoming, forward = "osm:w:10:0:f", "osm:w:10:1:f"
    allowed = incoming in edges and forward in edges and graph.can_turn(incoming, forward)
    assert allowed is case["expected"]["forward_transition"]
    incoming_back, onward_back = "osm:w:10:1:b", "osm:w:10:0:b"
    backward = (
        incoming_back in edges
        and onward_back in edges
        and graph.can_turn(incoming_back, onward_back)
    )
    assert backward is case["expected"]["backward_transition"]
    if case["expected"]["reverse_transition"] is not None:
        reverse = "osm:w:10:0:b"
        assert reverse in edges
        assert graph.can_turn(incoming, reverse) is case["expected"]["reverse_transition"]


@pytest.mark.parametrize("case", CORPUS["identity_cases"], ids=lambda case: case["id"])
def test_shared_identity_namespaces(case):
    pilot = Pilot(
        id="semantic-corpus",
        description="Invented",
        core=Bounds(south=43.23, west=76.94, north=43.24, east=76.95),
        extract=Bounds(south=43.229, west=76.939, north=43.241, east=76.951),
    )
    raw = {
        "version": 0.6,
        "generator": "synthetic-corpus",
        "osm3s": {"timestamp_osm_base": CORPUS["source_timestamp"]},
        "elements": case["elements"],
    }
    with httpx.Client(
        transport=httpx.MockTransport(lambda _: httpx.Response(200, json=raw))
    ) as client:
        if case["accepted"]:
            snapshot, _ = import_osm(fetch_extract(pilot, client), pilot)
            assert any(e.source_way_id == "osm:w:10" for e in snapshot.edges)
        else:
            with pytest.raises(ValueError, match="Duplicate"):
                import_osm(fetch_extract(pilot, client), pilot)

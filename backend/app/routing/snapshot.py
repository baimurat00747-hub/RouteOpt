"""Load graph releases; never substitute fixture roads for missing real data."""

from pathlib import Path

from app.routing.graph import Edge, Point, RoadGraph, TurnRule
from app.schemas.routing import GraphSnapshot


def graph_from_snapshot(snapshot: GraphSnapshot) -> RoadGraph:
    nodes = {node.id: Point(node.lat, node.lon) for node in snapshot.nodes}
    if len(nodes) != len(snapshot.nodes):
        raise ValueError("Duplicate node IDs")
    return RoadGraph(
        version=snapshot.version,
        source=snapshot.source,
        source_timestamp=snapshot.source_timestamp,
        attribution=snapshot.attribution,
        nodes=nodes,
        edges=[Edge(**edge.model_dump()) for edge in snapshot.edges],
        turns=[TurnRule(**turn.model_dump()) for turn in snapshot.turns],
    )


def load_graph(path: Path) -> RoadGraph:
    snapshot = GraphSnapshot.model_validate_json(path.read_text(encoding="utf-8"))
    if snapshot.source != "osm" or snapshot.validation_status != "validated":
        raise ValueError("Runtime graph must be a validated OSM release; fixtures are test-only")
    return graph_from_snapshot(snapshot)

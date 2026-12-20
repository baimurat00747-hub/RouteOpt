"""Immutable, versioned directed road graph. No provider or database dependencies."""

from collections.abc import Mapping
from dataclasses import dataclass
from datetime import datetime
from math import asin, cos, hypot, isfinite, radians, sin, sqrt
from types import MappingProxyType


@dataclass(frozen=True)
class Point:
    lat: float
    lon: float

    def __post_init__(self) -> None:
        if not (isfinite(self.lat) and isfinite(self.lon)):
            raise ValueError("Coordinates must be finite")
        if not (-90 <= self.lat <= 90 and -180 <= self.lon <= 180):
            raise ValueError("Coordinates outside WGS84 range")

    def geojson(self) -> list[float]:
        return [self.lon, self.lat]


def distance_m(a: Point, b: Point) -> float:
    """Great-circle distance in meters; WGS84 spherical approximation."""
    h = sin(radians(b.lat - a.lat) / 2) ** 2
    h += cos(radians(a.lat)) * cos(radians(b.lat)) * sin(radians(b.lon - a.lon) / 2) ** 2
    return 2 * 6_371_008.8 * asin(sqrt(min(1.0, h)))


def project(point: Point, a: Point, b: Point) -> tuple[float, Point, float]:
    """Local equirectangular projection, appropriate for the small pilot area."""
    scale = cos(radians(point.lat))
    dx, dy = (b.lon - a.lon) * scale, b.lat - a.lat
    px, py = (point.lon - a.lon) * scale, point.lat - a.lat
    denominator = hypot(dx, dy) ** 2
    fraction = max(0.0, min(1.0, (px * dx + py * dy) / denominator))
    snapped = Point(a.lat + fraction * (b.lat - a.lat), a.lon + fraction * (b.lon - a.lon))
    return fraction, snapped, distance_m(point, snapped)


@dataclass(frozen=True)
class Edge:
    id: str
    source: str
    target: str
    duration_s: float
    source_way_id: str


@dataclass(frozen=True)
class TurnRule:
    incoming: str
    outgoing: str
    kind: str


class RoadGraph:
    def __init__(
        self,
        *,
        version: str,
        source: str,
        source_timestamp: datetime,
        nodes: Mapping[str, Point],
        edges: list[Edge],
        turns: list[TurnRule] = (),
        attribution: str = "Synthetic test network; not real road data",
    ) -> None:
        if not version or source not in {"osm", "fixture"} or not attribution:
            raise ValueError("Graph needs a version and a supported source")
        if source_timestamp.tzinfo is None or source_timestamp.utcoffset() is None:
            raise ValueError("Graph source timestamp must have a timezone")
        if not nodes or not edges or any(not node_id for node_id in nodes):
            raise ValueError("Graph must contain identified nodes and edges")
        edge_map = {}
        outgoing = {node: [] for node in nodes}
        lengths = {}
        for edge in edges:
            if not edge.id or edge.id in edge_map or not edge.source_way_id:
                raise ValueError("Edge identifiers must be unique and source-linked")
            if edge.source not in nodes or edge.target not in nodes:
                raise ValueError("Edge references an unknown node")
            if not isfinite(edge.duration_s) or edge.duration_s <= 0:
                raise ValueError("Edge durations must be positive and finite")
            length = distance_m(nodes[edge.source], nodes[edge.target])
            if length <= 0:
                raise ValueError("Zero-length edges are unsupported")
            edge_map[edge.id] = edge
            outgoing[edge.source].append(edge.id)
            lengths[edge.id] = length
        prohibited = set()
        required = {}
        for turn in turns:
            if turn.incoming not in edge_map or turn.outgoing not in edge_map:
                raise ValueError("Turn references an unknown edge")
            if edge_map[turn.incoming].target != edge_map[turn.outgoing].source:
                raise ValueError("Turn edges must meet at the same node")
            if turn.kind == "no":
                prohibited.add((turn.incoming, turn.outgoing))
            elif turn.kind == "only":
                required.setdefault(turn.incoming, set()).add(turn.outgoing)
            else:
                raise ValueError("Unsupported turn rule")
        for incoming, allowed in required.items():
            if any((incoming, outgoing_id) in prohibited for outgoing_id in allowed):
                raise ValueError("Contradictory turn rules")
        self.version = version
        self.source = source
        self.source_timestamp = source_timestamp
        self.attribution = attribution
        self.nodes = MappingProxyType(dict(nodes))
        self.edges = MappingProxyType(edge_map)
        self.outgoing = MappingProxyType(
            {key: tuple(sorted(value)) for key, value in outgoing.items()}
        )
        self.lengths = MappingProxyType(lengths)
        self.prohibited = frozenset(prohibited)
        self.required = MappingProxyType({key: frozenset(value) for key, value in required.items()})

    def can_turn(self, incoming: str | None, outgoing: str) -> bool:
        if incoming is None:
            return True
        before, after = self.edges[incoming], self.edges[outgoing]

        if before.source == after.target:
            return False
        return (incoming, outgoing) not in self.prohibited and (
            incoming not in self.required or outgoing in self.required[incoming]
        )

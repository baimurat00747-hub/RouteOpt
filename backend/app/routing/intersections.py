"""Directed shortest-distance approach to every mapped junction in a local circle.

Only source-connected signs with explicit direction are attached to an approach.
Candidate coverage/signage is always incomplete, never a navigation authority.
"""

import json
from heapq import heappop, heappush
from itertools import count
from math import atan2, cos, degrees, isfinite, radians, sin
from pathlib import Path

from app.routing.graph import Point, RoadGraph, distance_m, project
from app.routing.osm_source import digest, read_extract
from app.routing.route_planner import RouteError, RoutePlanner, Snap
from app.routing.snapshot import graph_from_snapshot
from app.schemas.intersections import Approach, Branch, Intersection, Sign
from app.schemas.routing import Coordinate, GraphSnapshot, LineString


def bearing(a: Point, b: Point) -> float:
    la, lb, dl = radians(a.lat), radians(b.lat), radians(b.lon - a.lon)
    return degrees(atan2(sin(dl) * cos(lb), cos(la) * sin(lb) - sin(la) * cos(lb) * cos(dl))) % 360


def angle(a: float, b: float) -> float:
    return (b - a + 180) % 360 - 180


class IntersectionInspector:
    def __init__(self, graph: RoadGraph, ways=None, elements=(), max_snap_distance_m=50.0):
        self.graph = graph
        self.ways = ways or {}
        self.planner = RoutePlanner(graph, max_snap_distance_m)
        self.neighbors = {node: {} for node in graph.nodes}
        self.bearings = {}
        for edge in graph.edges.values():
            info = self.ways.get(edge.source_way_id.removeprefix("osm:w:"), {})
            self.neighbors[edge.source][edge.target] = info.get("name") or ""
            self.neighbors[edge.target][edge.source] = info.get("name") or ""
            self.bearings[edge.id] = bearing(graph.nodes[edge.source], graph.nodes[edge.target])
        self.nodes = {str(e["id"]): e for e in elements if e["type"] == "node"}
        self.source_ways = {str(e["id"]): e for e in elements if e["type"] == "way"}
        self.memberships = {}
        for way_id, way in self.source_ways.items():
            if "highway" in way.get("tags", {}):
                for node in way["nodes"]:
                    self.memberships.setdefault(str(node), set()).add(way_id)

    def _starts(self, origin: Point, heading: float | None):
        starts = list(self.planner.snap(origin))
        closest = min(s.distance_m for s in starts)

        if any(s.fraction in (0.0, 1.0) for s in starts):
            for edge in self.graph.edges.values():
                f, p, d = project(
                    origin, self.graph.nodes[edge.source], self.graph.nodes[edge.target]
                )
                if f == 1.0 and abs(d - closest) < 1e-7:
                    starts.append(Snap(edge.id, f, p, d))
        if heading is not None:
            starts = [s for s in starts if abs(angle(heading, self.bearings[s.edge_id])) <= 60]
            if not starts:
                raise RouteError("heading_not_on_network", "Heading does not follow nearest road")
            incoming = [s for s in starts if s.fraction == 1]
            if incoming:
                starts = incoming
        return starts

    def nearby(self, origin: Point, heading: float | None, radius: float):
        if not isfinite(radius) or not 200 <= radius <= 300:
            raise ValueError("Radius must be between 200 and 300 m")
        if heading is not None and (not isfinite(heading) or not 0 <= heading < 360):
            raise ValueError("Invalid heading")
        graph = self.graph
        targets = {
            n
            for n, neighbors in self.neighbors.items()
            if len(neighbors) >= 3 and distance_m(origin, graph.nodes[n]) <= radius
        }
        starts = self._starts(origin, heading)
        serial, queue, best, previous, roots = count(), [], {}, {}, {}
        for start in starts:
            length = graph.lengths[start.edge_id] * (1 - start.fraction)
            if length < best.get(start.edge_id, float("inf")):
                best[start.edge_id], previous[start.edge_id], roots[start.edge_id] = (
                    length,
                    None,
                    start,
                )
                heappush(queue, (length, next(serial), start.edge_id))
        found = {}


        while queue:
            length, _, incoming = heappop(queue)
            if length != best[incoming]:
                continue
            node = graph.edges[incoming].target
            if node in targets and node not in found:
                path, cursor = [], incoming
                while cursor is not None:
                    path.append(cursor)
                    cursor = previous[cursor]
                path.reverse()
                start = roots[incoming]
                geometry = [start.point]
                for edge_id in path:
                    point = graph.nodes[graph.edges[edge_id].target]
                    if point != geometry[-1]:
                        geometry.append(point)

                if len(geometry) == 1:
                    geometry.insert(0, graph.nodes[graph.edges[incoming].source])
                found[node] = (
                    Approach(
                        distance_m=length,
                        heading_deg=self.bearings[incoming],
                        incoming_edge_id=incoming,
                        geometry=LineString(coordinates=[p.geojson() for p in geometry]),
                    ),
                    self._signs(path, start),
                )
            for outgoing in graph.outgoing[node]:
                if not graph.can_turn(incoming, outgoing):
                    continue
                cost = length + graph.lengths[outgoing]
                if cost < best.get(outgoing, float("inf")):
                    best[outgoing], previous[outgoing], roots[outgoing] = (
                        cost,
                        incoming,
                        roots[incoming],
                    )
                    heappush(queue, (cost, next(serial), outgoing))
        results = []
        for node in targets:
            location = graph.nodes[node]
            approach, signs = found.get(node, (None, []))
            neighbors = self.neighbors[node]
            branches = [
                Branch(
                    bearing_deg=bearing(location, graph.nodes[n]),
                    relative_bearing_deg=angle(
                        approach.heading_deg, bearing(location, graph.nodes[n])
                    )
                    if approach
                    else None,
                    name=name,
                )
                for n, name in sorted(neighbors.items())
            ]
            results.append(
                Intersection(
                    id=node,
                    location=Coordinate(**vars(location)),
                    straight_distance_m=distance_m(origin, location),
                    street_names=sorted({name for name in neighbors.values() if name}),
                    branches=branches,
                    approach=approach,
                    signs=signs,
                )
            )
        return sorted(
            results,
            key=lambda i: (
                i.approach is None,
                i.approach.distance_m if i.approach else i.straight_distance_m,
                i.id,
            ),
        )

    def _signs(self, path, start):
        """Read only the last 60 m of the approach and explicitly affected direction.

        Never infer a sign on another arm from proximity or a turn restriction.
        Multi-way nodes are ambiguous and omitted; source tags remain unverified.
        """
        signs, seen, remaining = [], set(), 60.0
        for edge_id in reversed(path):
            edge = self.graph.edges[edge_id]
            if edge_id != path[-1] and len(self.neighbors[edge.target]) >= 3:
                break
            way_id = edge.source_way_id.removeprefix("osm:w:")
            way = self.source_ways.get(way_id)
            if way:
                ids = [str(n) for n in way["nodes"]]
                source_id, target_id = (
                    edge.source.removeprefix("osm:n:"),
                    edge.target.removeprefix("osm:n:"),
                )
                if ids.count(source_id) == 1 and ids.count(target_id) == 1:
                    direction = (
                        "forward" if ids.index(source_id) < ids.index(target_id) else "backward"
                    )
                    for node_id, offset in (
                        (target_id, 0),
                        (source_id, self.graph.lengths[edge_id]),
                    ):
                        if (
                            node_id in seen
                            or offset > remaining
                            or self.memberships.get(node_id) != {way_id}
                        ):
                            continue

                        if edge_id == start.edge_id and node_id == source_id and start.fraction > 0:
                            continue
                        data = self.nodes.get(node_id, {})
                        tags = data.get("tags", {})
                        code = tags.get(f"traffic_sign:{direction}")
                        if (
                            not code
                            and tags.get("traffic_sign:direction", tags.get("direction"))
                            == direction
                        ):
                            code = tags.get("traffic_sign")
                            if not code and tags.get("highway") in {"stop", "give_way"}:
                                code = tags["highway"]
                        if isinstance(code, str) and 0 < len(code) <= 120:
                            seen.add(node_id)
                            signs.append(
                                Sign(
                                    code=code,
                                    label={"stop": "STOP", "give_way": "Уступите дорогу"}.get(
                                        code, code
                                    ),
                                    location=Coordinate(lat=data["lat"], lon=data["lon"]),
                                )
                            )
            remaining -= self.graph.lengths[edge_id] * (
                1 - start.fraction if edge_id == start.edge_id else 1
            )
            if remaining < 0:
                break
        return signs


def load_inspector(graph_path: Path, audit_path: Path, source_path: Path, max_snap_distance_m=50.0):
    snapshot = GraphSnapshot.model_validate_json(graph_path.read_text())
    audit = json.loads(audit_path.read_text())
    extract, _ = read_extract(source_path)
    if (
        snapshot.source != "osm"
        or audit.get("graph_version") != snapshot.version
        or audit.get("graph_sha256") != digest(snapshot.model_dump(mode="json"))
    ):
        raise ValueError("Intersection graph/audit mismatch or unsupported source")
    if audit.get("source_sha256") != extract["manifest"]["source_sha256"]:
        raise ValueError("Intersection signs/source do not match the graph audit")
    ways = audit.get("ways")
    if not isinstance(ways, dict) or any(
        not isinstance(ways.get(e.source_way_id.removeprefix("osm:w:")), dict)
        for e in snapshot.edges
    ):
        raise ValueError("Missing source-way metadata")
    if any(
        not isinstance(info.get("highway"), str)
        or (info.get("name") is not None and not isinstance(info["name"], str))
        for info in ways.values()
    ):
        raise ValueError("Invalid source-way metadata")
    return IntersectionInspector(
        graph_from_snapshot(snapshot), ways, extract["osm"]["elements"], max_snap_distance_m
    )

"""Offline source consistency, topology and public-coordinate route probes."""

import argparse
import json
from pathlib import Path

from app.routing.graph import Point, RoadGraph
from app.routing.osm_import import index_elements
from app.routing.osm_source import digest, read_extract, write_json
from app.routing.route_planner import RouteError, RoutePlanner
from app.routing.snapshot import graph_from_snapshot, load_graph
from app.schemas.routing import GraphSnapshot


def component_sizes(graph: RoadGraph) -> tuple[list[int], list[int]]:
    """Weak and strong node components; these deliberately ignore turn rules."""
    forward = {node: set() for node in graph.nodes}
    reverse = {node: set() for node in graph.nodes}
    for edge in graph.edges.values():
        forward[edge.source].add(edge.target)
        reverse[edge.target].add(edge.source)

    def flood(start, adjacency, visited):
        stack, size = [start], 0
        visited.add(start)
        while stack:
            node = stack.pop()
            size += 1
            for target in adjacency[node]:
                if target not in visited:
                    visited.add(target)
                    stack.append(target)
        return size

    weak, seen = [], set()
    undirected = {node: forward[node] | reverse[node] for node in graph.nodes}
    for node in graph.nodes:
        if node not in seen:
            weak.append(flood(node, undirected, seen))
    order, seen = [], set()
    for start in graph.nodes:
        if start in seen:
            continue
        seen.add(start)
        stack = [(start, iter(forward[start]))]
        while stack:
            node, neighbors = stack[-1]
            target = next(neighbors, None)
            if target is None:
                order.append(node)
                stack.pop()
            elif target not in seen:
                seen.add(target)
                stack.append((target, iter(forward[target])))
    strong, seen = [], set()
    for node in reversed(order):
        if node not in seen:
            strong.append(flood(node, reverse, seen))
    return sorted(weak, reverse=True), sorted(strong, reverse=True)


def audit_candidate(extract: dict, snapshot: GraphSnapshot, audit: dict, probes: dict) -> dict:
    if audit["source_sha256"] != extract["manifest"]["source_sha256"] or audit[
        "graph_sha256"
    ] != digest(snapshot.model_dump(mode="json")):
        raise ValueError("Source/graph/audit hashes do not match")
    if audit["graph_version"] != snapshot.version or probes["pilot_id"] != audit["pilot"]["id"]:
        raise ValueError("Graph or pilot identity mismatch")
    graph = graph_from_snapshot(snapshot)
    source = index_elements(extract["osm"])
    for node_id, point in graph.nodes.items():
        raw = source["node"][int(node_id.removeprefix("osm:n:"))]
        if point != Point(raw["lat"], raw["lon"]):
            raise ValueError("Graph position differs from source node")
    for edge in graph.edges.values():
        _, _, way_id, segment, direction = edge.id.split(":")
        way = source["way"][int(way_id)]
        first, second = way["nodes"][int(segment) : int(segment) + 2]
        if direction == "b":
            first, second = second, first
        if edge.source_way_id != f"osm:w:{way_id}" or (edge.source, edge.target) != (
            f"osm:n:{first}",
            f"osm:n:{second}",
        ):
            raise ValueError("Edge source references are inconsistent")
        if direction not in audit["ways"][way_id]["directions"]:
            raise ValueError("Edge violates imported way direction")
    for before, after in graph.prohibited:
        if graph.can_turn(before, after):
            raise ValueError("Forbidden turn is permitted by search")
    for before, permitted in graph.required.items():
        for after in graph.outgoing[graph.edges[before].target]:
            if after not in permitted and graph.can_turn(before, after):
                raise ValueError("Mandatory turn can be bypassed")
    weak, strong = component_sizes(graph)
    planner, results = RoutePlanner(graph), []
    for probe in probes["probes"]:
        origin, destination = Point(**probe["origin"]), Point(**probe["destination"])
        result = {"id": probe["id"], "origin": probe["origin"], "destination": probe["destination"]}
        try:
            route = planner.plan(origin, destination)
            result.update(
                status="route",
                distance_m=route.distance_m,
                duration_s=route.duration_s,
                edge_count=len(route.traversals),
                origin_snap_m=route.origin.distance_m,
                destination_snap_m=route.destination.distance_m,
                geometry={
                    "type": "LineString",
                    "coordinates": [point.geojson() for point in route.geometry],
                },
            )
        except RouteError as exc:
            result.update(status=exc.code)
        results.append(result)
    return {
        "graph_version": snapshot.version,
        "source_sha256": audit["source_sha256"],
        "checks": {
            "node_positions": "passed",
            "edge_references_and_directions": "passed",
            "turn_enforcement": "passed",
        },
        "topology": {
            "weak_components": len(weak),
            "largest_weak_sizes": weak[:10],
            "strong_components_ignoring_turns": len(strong),
            "largest_strong_sizes": strong[:10],
        },
        "probes": results,
        "acceptance": "candidate_only; source-rule completeness and real-world maneuver checks remain open",
    }


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Audit a candidate without promoting it to a release"
    )
    for name in ("input", "graph", "audit", "probes", "output"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    args = parser.parse_args()
    if args.output in {args.input, args.graph, args.audit, args.probes}:
        parser.error("Output must not overwrite any input")
    extract, _ = read_extract(args.input)
    snapshot = GraphSnapshot.model_validate_json(args.graph.read_text())
    audit = json.loads(args.audit.read_text())
    result = audit_candidate(extract, snapshot, audit, json.loads(args.probes.read_text()))
    if snapshot.validation_status == "candidate":
        try:
            load_graph(args.graph)
        except ValueError:
            result["runtime_release_gate"] = "candidate_rejected"
        else:
            raise ValueError("Runtime unexpectedly accepted candidate data")
    write_json(args.output, result)
    print(
        json.dumps(
            {
                "checks": result["checks"],
                "topology": result["topology"],
                "probes": [
                    {"id": probe["id"], "status": probe["status"]} for probe in result["probes"]
                ],
            }
        )
    )


if __name__ == "__main__":
    main()

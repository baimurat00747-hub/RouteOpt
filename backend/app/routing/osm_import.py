"""Deterministic, conservative motorcar graph import from a bounded OSM extract.

Produces candidates only. Unsupported movement rules are excluded and audited;
import success does not establish current real-world traffic-rule completeness.
"""

import argparse
from collections import Counter, defaultdict
from pathlib import Path

from app.routing.graph import Point, distance_m
from app.routing.osm_source import (
    Pilot,
    digest,
    read_extract,
    source_timestamp,
    validate_extract,
    write_json,
)
from app.routing.snapshot import graph_from_snapshot
from app.schemas.routing import GraphSnapshot, SnapshotEdge, SnapshotNode, SnapshotTurn

PROFILE_VERSION = "motorcar-conservative-v1"
SPEEDS_KMH = {
    "motorway": 70,
    "motorway_link": 35,
    "trunk": 50,
    "trunk_link": 30,
    "primary": 40,
    "primary_link": 25,
    "secondary": 40,
    "secondary_link": 25,
    "tertiary": 35,
    "tertiary_link": 25,
    "unclassified": 25,
    "residential": 25,
    "living_street": 10,
    "service": 10,
}
ACCESS_KEYS = ("motorcar", "motor_vehicle", "vehicle", "access")
ALLOWED_ACCESS = {"yes", "permissive", "designated"}
NO_TURNS = {"no_left_turn", "no_right_turn", "no_straight_on", "no_u_turn"}
ONLY_TURNS = {"only_left_turn", "only_right_turn", "only_straight_on", "only_u_turn"}


def access_allowed(tags: dict) -> bool:
    return next((tags[key] in ALLOWED_ACCESS for key in ACCESS_KEYS if key in tags), True)


def node_blocked(tags: dict) -> bool:
    if not access_allowed(tags) or unsupported_access(tags):
        return True
    if tags.get("locked", "no") not in {"no", "0", "false"}:
        return True
    if "opening_hours" in tags and tags["opening_hours"] != "24/7":
        return True
    barrier = tags.get("barrier")
    if barrier in {None, "no"}:
        return False

    if barrier not in {"gate", "lift_gate", "swing_gate", "toll_booth"}:
        return True
    return not any(tags.get(key) in ALLOWED_ACCESS for key in ACCESS_KEYS)


def unsupported_access(tags: dict) -> bool:
    for key in tags:
        root, *qualifiers = key.split(":")
        if root in ACCESS_KEYS and qualifiers:
            return True
        if root == "turn" and qualifiers:
            return True
        if (
            root == "oneway"
            and qualifiers
            and qualifiers[0] in {"conditional", "motorcar", "motor_vehicle", "vehicle"}
        ):
            if key not in {"oneway:motorcar", "oneway:motor_vehicle"}:
                return True
    return False


def directions(tags: dict) -> tuple[str, ...]:
    default = (
        "yes"
        if tags.get("junction") in {"roundabout", "circular"} or tags.get("highway") == "motorway"
        else "no"
    )
    value = tags.get(
        "oneway:motorcar", tags.get("oneway:motor_vehicle", tags.get("oneway", default))
    )
    if value in {"yes", "1", "true"}:
        return ("f",)
    if value in {"-1", "reverse"}:
        return ("b",)
    if value in {"no", "0", "false"}:
        return ("f", "b")
    raise ValueError("Unsupported one-way value")


def speed_kmh(tags: dict, direction: str) -> tuple[float, str]:
    default = SPEEDS_KMH[tags["highway"]]
    key = f"maxspeed:{'forward' if direction == 'f' else 'backward'}"
    raw = tags.get(key, tags.get("maxspeed"))
    if raw is None:
        return default, "assumed_profile"
    try:

        limit = float(raw.removesuffix(" mph").removesuffix(" km/h"))
        if raw.endswith(" mph"):
            limit *= 1.609344
        if not 0 < limit <= 200:
            raise ValueError
        return min(default, limit), "numeric_maxspeed_capped_profile"
    except (ValueError, AttributeError):

        raise ValueError("Unsupported maxspeed value") from None


def index_elements(data: dict) -> dict[str, dict[int, dict]]:
    result = {"node": {}, "way": {}, "relation": {}}
    for element in data["elements"]:
        kind, element_id = element["type"], element["id"]
        if (
            kind not in result
            or not isinstance(element_id, int)
            or isinstance(element_id, bool)
            or element_id <= 0
        ):
            raise ValueError("Unsupported OSM element identity")
        if element_id in result[kind]:
            raise ValueError("Duplicate OSM element")
        result[kind][element_id] = element
    return result


def restriction_value(tags: dict) -> str | None:
    kind = tags.get("type", "")
    if kind.startswith("restriction:") and kind.split(":", 1)[1] not in {
        "motorcar",
        "motor_vehicle",
        "vehicle",
    }:
        return None
    if {value.strip() for value in tags.get("except", "").split(";")} & {
        "motorcar",
        "motor_vehicle",
        "vehicle",
    }:
        return None
    for key in (
        "restriction:motorcar",
        "restriction:motor_vehicle",
        "restriction:vehicle",
        "restriction",
    ):
        if key in tags:
            return tags[key]
        if f"{key}:conditional" in tags:
            return "unsupported_conditional"
    noncar_modes = {
        "bus",
        "bicycle",
        "foot",
        "hgv",
        "taxi",
        "psv",
        "motorcycle",
        "moped",
        "agricultural",
        "emergency",
        "hazmat",
    }
    if (
        kind == "restriction"
        and any(key.startswith("restriction:") for key in tags)
        and all(key.split(":")[1] in noncar_modes for key in tags if key.startswith("restriction:"))
    ):
        return None
    return "unsupported_missing_value"


def import_osm(extract: dict, pilot: Pilot) -> tuple[GraphSnapshot, dict]:
    if validate_extract(extract) != pilot:
        raise ValueError("Pilot differs from source manifest")
    data, manifest = extract["osm"], extract["manifest"]
    indexed = index_elements(data)
    nodes = {key: Point(node["lat"], node["lon"]) for key, node in indexed["node"].items()}
    blocked_nodes = {
        node_id for node_id, node in indexed["node"].items() if node_blocked(node.get("tags", {}))
    }
    exclusions = []
    edge_map = {}
    way_records = {}

    def node_name(node_id):
        return f"osm:n:{node_id}"

    for way_id, way in sorted(indexed["way"].items()):
        tags, refs = way.get("tags", {}), way.get("nodes", [])
        reason = None
        if tags.get("highway") not in SPEEDS_KMH:
            reason = "non_motorcar_highway"
        elif tags.get("area") == "yes" or tags.get("service") in {
            "driveway",
            "parking_aisle",
            "emergency_access",
        }:
            reason = "non_through_road"
        elif not access_allowed(tags):
            reason = "restricted_access"
        elif (
            ("opening_hours" in tags and tags["opening_hours"] != "24/7")
            or unsupported_access(tags)
            or any(":conditional" in key or key.startswith("maxspeed:lanes") for key in tags)
        ):
            reason = "unsupported_direction_lane_or_conditional_rule"
        if reason is not None:
            exclusions.append({"kind": "way", "id": way_id, "reason": reason})
            continue
        if len(refs) < 2 or any(ref not in nodes for ref in refs):
            raise ValueError(f"Incomplete geometry for OSM way {way_id}")
        try:
            allowed = directions(tags)
            speeds = {direction: speed_kmh(tags, direction) for direction in allowed}
        except ValueError as exc:
            exclusions.append({"kind": "way", "id": way_id, "reason": str(exc)})
            continue
        way_records[way_id] = {
            "name": tags.get("name:ru", tags.get("name")),
            "highway": tags["highway"],
            "directions": list(allowed),
            "speeds": speeds,
        }
        for index, (first, second) in enumerate(zip(refs, refs[1:], strict=False)):
            if not pilot.extract.contains(nodes[first]) or not pilot.extract.contains(
                nodes[second]
            ):
                continue
            if first in blocked_nodes or second in blocked_nodes:
                exclusions.append(
                    {"kind": "segment", "id": f"{way_id}:{index}", "reason": "blocked_node"}
                )
                continue
            length = distance_m(nodes[first], nodes[second])
            if length <= 0:
                exclusions.append(
                    {"kind": "segment", "id": f"{way_id}:{index}", "reason": "zero_length"}
                )
                continue
            for direction in allowed:
                start, end = (first, second) if direction == "f" else (second, first)
                edge_id = f"osm:w:{way_id}:{index}:{direction}"
                edge_map[edge_id] = SnapshotEdge(
                    id=edge_id,
                    source=node_name(start),
                    target=node_name(end),
                    duration_s=length / (speeds[direction][0] / 3.6),
                    source_way_id=f"osm:w:{way_id}",
                )

    turns = []
    turns_by_relation = defaultdict(set)
    restriction_records = []


    removed = set()
    for relation_id, relation in sorted(indexed["relation"].items()):
        tags = relation.get("tags", {})
        if not tags.get("type", "").startswith("restriction"):
            continue
        value = restriction_value(tags)
        if value is None:
            restriction_records.append({"id": relation_id, "status": "not_applicable_to_motorcar"})
            continue
        members = relation.get("members", [])
        from_ids = {m["ref"] for m in members if m["role"] == "from" and m["type"] == "way"}
        to_ids = {m["ref"] for m in members if m["role"] == "to" and m["type"] == "way"}
        vias = [m for m in members if m["role"] == "via"]
        if not from_ids:
            if len(vias) == 1 and vias[0]["type"] == "node" and vias[0]["ref"] in nodes:
                via = node_name(vias[0]["ref"])
                affected = {e.id for e in edge_map.values() if e.target == via}
                removed.update(affected)
                restriction_records.append(
                    {
                        "id": relation_id,
                        "status": "malformed_from_all_via_approaches_excluded",
                        "excluded_edges": len(affected),
                    }
                )
                continue
            raise ValueError(f"Cannot localize malformed restriction {relation_id}")
        incoming_all = [
            e for e in edge_map.values() if e.source_way_id in {f"osm:w:{w}" for w in from_ids}
        ]
        if not incoming_all:
            restriction_records.append(
                {"id": relation_id, "status": "outside_or_excluded_from_way"}
            )
            continue
        conditional = any(
            ":conditional" in key or key in {"day_on", "day_off", "hour_on", "hour_off"}
            for key in tags
        )
        if (
            len(from_ids) != 1
            or len(to_ids) != 1
            or len(vias) != 1
            or vias[0]["type"] != "node"
            or conditional
            or value not in NO_TURNS | ONLY_TURNS
        ):
            removed.update(e.id for e in incoming_all)
            restriction_records.append(
                {"id": relation_id, "status": "from_way_excluded_unsupported_rule"}
            )
            continue
        via = node_name(vias[0]["ref"])
        if vias[0]["ref"] not in nodes:
            raise ValueError(f"Missing restriction node for relation {relation_id}")
        incoming = [e for e in incoming_all if e.target == via]
        outgoing = [
            e
            for e in edge_map.values()
            if e.source == via and e.source_way_id == f"osm:w:{next(iter(to_ids))}"
        ]
        if not incoming:
            restriction_records.append(
                {"id": relation_id, "status": "outside_or_excluded_incoming"}
            )
            continue
        if value in ONLY_TURNS and len(incoming) != 1:
            removed.update(edge.id for edge in incoming)
            restriction_records.append(
                {"id": relation_id, "status": "ambiguous_only_approaches_excluded"}
            )
            continue
        count = 0
        missing_or_ambiguous_only = False
        for before in incoming:
            relevant = [
                after
                for after in outgoing
                if (
                    before.source == after.target
                    if value.endswith("u_turn")
                    else before.source != after.target
                )
            ]
            if value in ONLY_TURNS and len(relevant) != 1:
                removed.add(before.id)
                missing_or_ambiguous_only = True
                continue
            for after in relevant:
                kind = "no" if value in NO_TURNS else "only"
                turns.append(SnapshotTurn(incoming=before.id, outgoing=after.id, kind=kind))
                turns_by_relation[relation_id].add((before.id, after.id, kind))
                count += 1
        restriction_records.append(
            {
                "id": relation_id,
                "status": "only_target_missing_or_ambiguous_excluded"
                if missing_or_ambiguous_only
                else ("compiled" if count else "target_excluded_or_u_turn_policy"),
                "transitions": count,
            }
        )



    required = defaultdict(set)
    for turn in turns:
        if turn.kind == "only":
            required[turn.incoming].add(turn.outgoing)
    changed = True
    while changed:
        more = {incoming for incoming, targets in required.items() if targets <= removed} - removed
        changed = bool(more)
        removed.update(more)
    edges = [edge for edge_id, edge in sorted(edge_map.items()) if edge_id not in removed]
    surviving = {edge.id for edge in edges}
    turns = sorted(
        {
            (t.incoming, t.outgoing, t.kind)
            for t in turns
            if t.incoming in surviving and t.outgoing in surviving
        }
    )
    used_nodes = {node_id for edge in edges for node_id in (edge.source, edge.target)}
    snapshot_nodes = [
        SnapshotNode(id=node_name(node_id), lat=point.lat, lon=point.lon)
        for node_id, point in sorted(nodes.items())
        if node_name(node_id) in used_nodes
    ]
    snapshot_turns = [SnapshotTurn(incoming=a, outgoing=b, kind=kind) for a, b, kind in turns]
    graph_content = {
        "nodes": [node.model_dump() for node in snapshot_nodes],
        "edges": [edge.model_dump() for edge in edges],
        "turns": [turn.model_dump() for turn in snapshot_turns],
    }
    identity = {
        "source": manifest["source_sha256"],
        "pilot": pilot.model_dump(),
        "profile": PROFILE_VERSION,
        "graph_content_sha256": digest(graph_content),
    }
    snapshot = GraphSnapshot(
        version=f"{pilot.id}-{digest(identity)[:16]}",
        source="osm",
        source_timestamp=source_timestamp(data),
        validation_status="candidate",
        attribution="© OpenStreetMap contributors; https://www.openstreetmap.org/copyright",
        nodes=snapshot_nodes,
        edges=edges,
        turns=snapshot_turns,
    )
    graph = graph_from_snapshot(snapshot)
    final_turns = set(turns)
    for record in restriction_records:
        if record["status"] == "compiled":
            record["surviving_transitions"] = len(turns_by_relation[record["id"]] & final_turns)
            if not record["surviving_transitions"]:
                record["status"] = "compiled_then_excluded"
    audit = {
        "graph_version": snapshot.version,
        "graph_sha256": digest(snapshot.model_dump(mode="json")),
        "source_sha256": manifest["source_sha256"],
        "source_timestamp": snapshot.source_timestamp.isoformat(),
        "profile": PROFILE_VERSION,
        "pilot": pilot.model_dump(),
        "license": "ODbL-1.0",
        "counts": {
            "nodes": len(graph.nodes),
            "directed_edges": len(edges),
            "turn_rules": len(turns),
            "restricted_edges_excluded": len(removed),
            "blocked_source_nodes": len(blocked_nodes),
        },
        "exclusion_counts": dict(sorted(Counter(item["reason"] for item in exclusions).items())),
        "exclusions": exclusions,
        "restrictions": restriction_records,
        "ways": {
            str(way_id): info
            for way_id, info in way_records.items()
            if any(e.source_way_id == f"osm:w:{way_id}" for e in edges)
        },
        "limitations": [
            "Candidate only: no field-verified road-rule acceptance.",
            "Static assumed profile speeds are not measured traffic or authoritative legal defaults.",
            "Unsupported lane/conditional/via-way rules conservatively exclude affected roads.",
            "Segments crossing the extraction boundary are omitted; no invented boundary nodes.",
            "Immediate U-turns disabled; no signal delays, GPS/heading or lane guidance.",
        ],
    }
    return snapshot, audit


def main() -> None:
    parser = argparse.ArgumentParser(description="Build a deterministic candidate graph (offline)")
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--audit", type=Path, required=True)
    args = parser.parse_args()
    if args.output == args.audit or args.input in {args.output, args.audit}:
        parser.error("Input, graph and audit paths must differ")
    extract, pilot = read_extract(args.input)
    snapshot, audit = import_osm(extract, pilot)
    write_json(args.output, snapshot.model_dump(mode="json"))
    write_json(args.audit, audit)
    print(
        f"Candidate {snapshot.version}: {len(snapshot.nodes)} nodes, {len(snapshot.edges)} directed edges, {len(snapshot.turns)} turn rules"
    )


if __name__ == "__main__":
    main()

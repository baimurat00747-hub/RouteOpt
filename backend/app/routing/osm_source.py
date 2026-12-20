"""Bounded OSM acquisition and offline restoration of a dated preview."""

import argparse
import hashlib
import json
import os
from datetime import UTC, datetime
from pathlib import Path
from tempfile import NamedTemporaryFile

import httpx
from pydantic import Field, model_validator

from app.routing.graph import Point, distance_m
from app.schemas.routing import Contract

ENDPOINT = "https://overpass-api.de/api/interpreter"
MAX_BYTES = 8 * 1024 * 1024


class Bounds(Contract):
    south: float = Field(ge=-90, le=90)
    west: float = Field(ge=-180, le=180)
    north: float = Field(ge=-90, le=90)
    east: float = Field(ge=-180, le=180)

    @model_validator(mode="after")
    def small_area(self):
        if self.south >= self.north or self.west >= self.east:
            raise ValueError("Invalid bounding box")
        if distance_m(Point(self.south, self.west), Point(self.north, self.east)) > 5_000:
            raise ValueError("Pilot extraction must fit within a 5 km diagonal")
        return self

    def contains(self, point: Point) -> bool:
        return self.south <= point.lat <= self.north and self.west <= point.lon <= self.east


class Pilot(Contract):
    id: str = Field(min_length=1)
    description: str
    core: Bounds
    extract: Bounds

    @model_validator(mode="after")
    def contained(self):
        if not self.extract.contains(
            Point(self.core.south, self.core.west)
        ) or not self.extract.contains(Point(self.core.north, self.core.east)):
            raise ValueError("Core must be inside the extraction boundary")
        return self


def canonical(data: dict) -> bytes:
    return json.dumps(
        data, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False
    ).encode()


def digest(data: dict) -> str:
    return hashlib.sha256(canonical(data)).hexdigest()


def query_for(pilot: Pilot) -> str:
    b = pilot.extract


    return (
        "[out:json][timeout:40][maxsize:16777216];\n"
        f'way["highway"]({b.south},{b.west},{b.north},{b.east})->.roads;\n'
        'rel(bw.roads)["type"~"^restriction(:.*)?$"]->.restrictions;\n'
        "(.roads; .restrictions; way(r.restrictions););\n"
        "(._;>;);\n"
        "out body;\n"
    )


def source_timestamp(data: dict) -> datetime:
    timestamp = datetime.fromisoformat(data["osm3s"]["timestamp_osm_base"])
    if timestamp.tzinfo is None or timestamp.utcoffset() is None:
        raise ValueError("OSM snapshot timestamp needs a timezone")
    return timestamp.astimezone(UTC)


def validate_response(data: dict) -> None:
    if data.get("remark"):
        raise ValueError("Overpass returned an incomplete/error response")
    source_timestamp(data)
    if not isinstance(data.get("elements"), list) or not data["elements"]:
        raise ValueError("OSM response contains no elements")


def _wrap_extract(pilot: Pilot, data: dict, retrieved_at: datetime) -> dict:
    validate_response(data)
    return {
        "manifest": {
            "format_version": 1,
            "endpoint": ENDPOINT,
            "retrieved_at": retrieved_at.astimezone(UTC).isoformat(),
            "source_timestamp": source_timestamp(data).isoformat(),
            "source_sha256": digest(data),
            "query": query_for(pilot),
            "pilot": pilot.model_dump(),
            "license": "ODbL-1.0",
            "attribution": "© OpenStreetMap contributors; https://www.openstreetmap.org/copyright",
        },
        "osm": data,
    }


def fetch_extract(pilot: Pilot, client: httpx.Client) -> dict:
    with client.stream("GET", ENDPOINT, params={"data": query_for(pilot)}) as response:
        response.raise_for_status()
        payload = bytearray()
        for chunk in response.iter_bytes():
            payload.extend(chunk)
            if len(payload) > MAX_BYTES:
                raise ValueError("Pilot response exceeds the 8 MiB size limit")
    return _wrap_extract(pilot, json.loads(payload), datetime.now(UTC))


def restore_preview_extract(pilot: Pilot, path: Path) -> dict:
    """Restore the dated extract embedded in a mobile preview package, offline."""
    if path.stat().st_size > MAX_BYTES * 2:
        raise ValueError("Preview package exceeds the size limit")
    package = json.loads(path.read_text(encoding="utf-8"))
    if (
        package["schema_version"] != 1
        or package["preview_only"] is not True
        or package["license"] != "ODbL-1.0"
        or package["id"] != pilot.id
        or Bounds.model_validate(package["bounds"]) != pilot.extract
    ):
        raise ValueError("Preview package does not match the configured OSM pilot")
    payload = package["osm_json"].encode("utf-8")
    if len(payload) > MAX_BYTES or hashlib.sha256(payload).hexdigest() != package["sha256"]:
        raise ValueError("Preview payload exceeds the size limit or has a different checksum")
    retrieved_at = datetime.fromisoformat(package["fetched_at_utc"])
    if retrieved_at.tzinfo is None:
        raise ValueError("Preview package timestamp needs a timezone")
    extract = _wrap_extract(pilot, json.loads(payload), retrieved_at)
    declared_timestamp = datetime.fromisoformat(package["source_timestamp_utc"])
    if declared_timestamp != datetime.fromisoformat(extract["manifest"]["source_timestamp"]):
        raise ValueError("Preview package timestamps do not match its provenance")
    return extract


def validate_extract(extract: dict) -> Pilot:
    manifest, data = extract["manifest"], extract["osm"]
    validate_response(data)
    pilot = Pilot.model_validate(manifest["pilot"])
    if manifest["format_version"] != 1 or manifest["endpoint"] != ENDPOINT:
        raise ValueError("Unsupported source manifest")
    if manifest["source_sha256"] != digest(data) or manifest["query"] != query_for(pilot):
        raise ValueError("Extract or query does not match its manifest")
    if datetime.fromisoformat(manifest["source_timestamp"]) != source_timestamp(data):
        raise ValueError("Manifest source timestamp does not match OSM data")
    if manifest["license"] != "ODbL-1.0":
        raise ValueError("Unexpected source license")
    return pilot


def read_extract(path: Path) -> tuple[dict, Pilot]:
    if path.stat().st_size > MAX_BYTES * 2:
        raise ValueError("Local extract exceeds the size limit")
    extract = json.loads(path.read_text(encoding="utf-8"))
    return extract, validate_extract(extract)


def write_json(path: Path, data: dict) -> None:
    """Atomic file replacement; callers explicitly control overwrite policy."""
    payload = canonical(data) + b"\n"
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(mode="wb", dir=path.parent, delete=False) as temporary:
        temporary.write(payload)
        temporary_path = Path(temporary.name)
    try:
        os.replace(temporary_path, path)
    finally:
        temporary_path.unlink(missing_ok=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Fetch or restore one bounded OSM pilot extract")
    parser.add_argument("--pilot", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument(
        "--preview-package", type=Path, help="Restore from a local OSM preview asset"
    )
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Output already exists; use a new filename for a new snapshot")
    pilot = Pilot.model_validate_json(args.pilot.read_text())
    if args.preview_package is not None:
        extract = restore_preview_extract(pilot, args.preview_package)
    else:
        with httpx.Client(
            timeout=60, headers={"User-Agent": "RouteOpt/0.1 (OSM pilot)"}
        ) as client:
            extract = fetch_extract(pilot, client)
    write_json(args.output, extract)
    print(
        f"Saved {len(extract['osm']['elements'])} OSM elements; sha256={extract['manifest']['source_sha256']}"
    )


if __name__ == "__main__":
    main()

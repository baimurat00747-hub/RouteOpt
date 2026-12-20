

import argparse
import hashlib
import json
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--name", default="Алматы · Сатпаева — Республика")
    args = parser.parse_args()
    if args.input.stat().st_size > 16 * 1024 * 1024:
        parser.error("Source exceeds the mobile size bound")
    source = json.loads(args.input.read_text(encoding="utf-8"))
    manifest, osm = source["manifest"], source["osm"]
    canonical = json.dumps(osm, ensure_ascii=False, sort_keys=True,
                           separators=(",", ":"), allow_nan=False).encode()
    if (manifest["license"] != "ODbL-1.0" or "remark" in osm
            or manifest["source_sha256"] != hashlib.sha256(canonical).hexdigest()
            or len(osm["elements"]) > 100_000):
        parser.error("Unlicensed, incomplete, changed or oversized OSM source")
    if any("user" in e or "uid" in e or "changeset" in e for e in osm["elements"]):
        parser.error("Contributor identity metadata must not be packaged")
    payload = json.dumps(osm, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    package = {
        "schema_version": 1,
        "id": manifest["pilot"]["id"],
        "name": args.name,
        "bounds": manifest["pilot"]["extract"],
        "fetched_at_utc": manifest["retrieved_at"],
        "source_timestamp_utc": manifest["source_timestamp"],
        "license": "ODbL-1.0",
        "attribution": "© OpenStreetMap contributors",
        "preview_only": True,
        "sha256": hashlib.sha256(payload.encode()).hexdigest(),
        "osm_json": payload,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("x", encoding="utf-8") as output:
        output.write(json.dumps(package, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(f"Created offline preview package ({args.output.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

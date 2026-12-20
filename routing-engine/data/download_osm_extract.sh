#!/usr/bin/env bash
set -euo pipefail

DATA_DIR="$(cd "$(dirname "$0")" && pwd)"
EXTRACT_URL="https://download.geofabrik.de/asia/kazakhstan-latest.osm.pbf"

if ! command -v osmium >/dev/null 2>&1; then
  echo "Install osmium-tool before downloading: full PBF validation is required." >&2
  exit 1
fi

STAGED_EXTRACT="$(mktemp "$DATA_DIR/.kazakhstan-download.XXXXXX")"
trap 'rm -f -- "$STAGED_EXTRACT"' EXIT
curl --fail --location --show-error --connect-timeout 15 --max-time 1800 \
  --output "$STAGED_EXTRACT" "$EXTRACT_URL"
test -s "$STAGED_EXTRACT"
osmium fileinfo --input-format=pbf --extended "$STAGED_EXTRACT" >/dev/null
mv -- "$STAGED_EXTRACT" "$DATA_DIR/kazakhstan-latest.osm.pbf"

echo "Downloaded Kazakhstan extract to $DATA_DIR."
echo "Next: clip_to_arterials.py, then osrm-extract/osrm-partition/osrm-customize to produce almaty.osrm."

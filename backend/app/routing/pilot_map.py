"""Offline map and place search from a bounded, dated OSM pilot."""

from pathlib import Path
from unicodedata import normalize

from app.routing.graph import Point
from app.routing.osm_source import read_extract


def _words(text: str) -> str:
    return " ".join(normalize("NFKC", text).casefold().replace("ё", "е").split())


def load_pilot_map(path: Path) -> tuple[dict, list[tuple[dict, str]]]:
    extract, pilot = read_extract(path)
    elements = extract["osm"]["elements"]
    points = {
        item["id"]: Point(item["lat"], item["lon"]) for item in elements if item["type"] == "node"
    }
    features = []
    places = []
    seen = set()
    for item in elements:
        tags = item.get("tags", {})
        kind = item["type"]
        if kind == "way" and "highway" in tags:
            parts = [
                [points[a].geojson(), points[b].geojson()]
                for a, b in zip(item["nodes"], item["nodes"][1:], strict=False)
                if a in points
                and b in points
                and pilot.extract.contains(points[a])
                and pilot.extract.contains(points[b])
            ]
            if not parts:
                continue
            features.append(
                {
                    "type": "Feature",
                    "geometry": {"type": "MultiLineString", "coordinates": parts},
                    "properties": {"highway": tags["highway"]},
                }
            )
            point = Point(parts[len(parts) // 2][0][1], parts[len(parts) // 2][0][0])
            category = "street"
        elif kind == "node" and pilot.extract.contains(points[item["id"]]):
            point = points[item["id"]]
            category = "place"
        else:
            continue
        names = [tags[key] for key in ("name:ru", "name", "name:kk", "name:en") if tags.get(key)]
        if tags.get("addr:street") and tags.get("addr:housenumber"):
            names.insert(0, f"{tags['addr:street']} {tags['addr:housenumber']}")
        if not names:
            continue
        key = (category, _words(names[0]))
        if category == "street" and key in seen:
            continue
        seen.add(key)
        places.append(
            (
                {
                    "name": names[0],
                    "kind": category,
                    "location": {"lat": point.lat, "lon": point.lon},
                },
                _words(" ".join(names)),
            )
        )
    manifest = extract["manifest"]
    return {
        "type": "FeatureCollection",
        "features": features,
        "bounds": pilot.extract.model_dump(),
        "source_timestamp": manifest["source_timestamp"],
        "attribution": manifest["attribution"],
    }, places


def search_pilot_places(places: list[tuple[dict, str]], query: str, limit: int) -> list[dict]:
    terms = _words(query).split()
    if not terms:
        return []
    return [row for row, text in places if all(term in text for term in terms)][:limit]

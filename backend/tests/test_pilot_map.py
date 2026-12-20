import json
from pathlib import Path

from fastapi.testclient import TestClient

from app.core.config import Settings
from app.main import create_app
from app.routing.osm_source import Pilot, restore_preview_extract, write_json

ROOT = Path(__file__).resolve().parents[2]


def test_local_pilot_map_and_search_keep_the_routing_release_gate(tmp_path):
    pilot = Pilot.model_validate_json((ROOT / "config/routing-pilot.json").read_text())
    preview = ROOT / "app/assets/offline/almaty-pilot.roads.json"
    source = tmp_path / "pilot.json"
    write_json(source, restore_preview_extract(pilot, preview))
    with TestClient(create_app(config=Settings(_env_file=None, pilot_osm_path=source))) as client:
        assert client.get("/pilot").status_code == 200
        data = client.get("/api/v1/pilot/map").json()
        assert data["type"] == "FeatureCollection" and data["features"]
        assert data["bounds"] == pilot.extract.model_dump()
        for feature in data["features"]:
            for segment in feature["geometry"]["coordinates"]:
                for lon, lat in segment:
                    assert pilot.extract.west <= lon <= pilot.extract.east
                    assert pilot.extract.south <= lat <= pilot.extract.north
        results = client.get("/api/v1/pilot/places", params={"q": " САТПАЕВА "}).json()
        assert results["results"]
        assert results["source_timestamp"] == data["source_timestamp"]
        payload = json.loads((ROOT / "config/routing-pilot-probes.json").read_text())["probes"][0]
        route = client.post(
            "/api/v1/routes", json={k: payload[k] for k in ("origin", "destination")}
        )
        assert route.status_code == 503
        assert route.json()["error"]["code"] == "graph_unavailable"


def test_pilot_configuration_is_optional():
    with TestClient(create_app(config=Settings(_env_file=None))) as client:
        assert client.get("/health").status_code == 200
        assert client.get("/api/v1/pilot/map").status_code == 503

from uuid import uuid4

from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient

from app.core.config import Settings
from app.core.security import create_access_token
from app.main import create_app
from app.routing.route_planner import RoutePlanner

TEST_SECRET = "test-secret-key-with-at-least-32-bytes!"
POINTS = {"origin": {"lat": 43.238, "lon": 76.944}, "destination": {"lat": 43.238, "lon": 76.946}}


def test_trip_survives_restart_and_finish_is_idempotent(graph, tmp_path, monkeypatch):
    database_url = f"sqlite:///{tmp_path / 'trips.sqlite'}"
    monkeypatch.setenv("DATABASE_URL", database_url)
    command.upgrade(Config("alembic.ini"), "head")
    settings = Settings(_env_file=None, database_url=database_url, jwt_secret_key=TEST_SECRET)

    key = str(uuid4())
    headers = {"Idempotency-Key": key}
    with TestClient(create_app(planner=RoutePlanner(graph), config=settings)) as client:
        credentials = {"email": "trip-driver@example.com", "password": "test-password-123"}
        registered = client.post(
            "/api/v1/auth/register", json={**credentials, "full_name": "Trip Driver"}
        )
        assert registered.status_code == 201
        login = client.post(
            "/api/v1/auth/login", json=credentials, headers={"X-RouteOpt-Client": "web"}
        )
        assert login.status_code == 200
        auth = {"Authorization": f"Bearer {login.json()['access_token']}"}
        headers.update(auth)
        response = client.post("/api/v1/trips", json=POINTS, headers=headers)
        assert response.status_code == 201
        trip = response.json()
        assert trip["status"] == "active" and trip["id"] == key
        assert trip["route"]["duration_s"] == 20

    with TestClient(create_app(config=settings), headers=auth) as client:
        path = f"/api/v1/trips/{trip['id']}"
        assert client.get(path).json() == trip
        assert client.post("/api/v1/trips", json=POINTS, headers=headers).json() == trip
        finished = client.post(f"{path}/finish")
        assert finished.status_code == 200
        assert finished.json()["status"] == "finished"
        assert finished.json()["finished_at"]
        assert client.post(f"{path}/finish").json() == finished.json()
        assert client.get(path).json() == finished.json()
        assert client.get(f"/api/v1/trips/{uuid4()}").status_code == 404


def test_trip_storage_is_optional(tmp_path):
    for url in (None, f"sqlite:///{tmp_path / 'unmigrated.sqlite'}"):
        settings = Settings(_env_file=None, database_url=url, jwt_secret_key=TEST_SECRET)
        token = create_access_token(uuid4(), TEST_SECRET)
        with TestClient(create_app(config=settings)) as client:
            response = client.get(
                f"/api/v1/trips/{uuid4()}", headers={"Authorization": f"Bearer {token}"}
            )
            assert response.status_code == 503
            assert response.json()["error"]["code"] == "storage_unavailable"
            assert client.get("/health").status_code == 200

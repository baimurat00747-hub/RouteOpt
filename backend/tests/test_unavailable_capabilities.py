import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from app.main import create_app


def test_rerouting_closes_predictably_without_events():
    with TestClient(create_app()) as client:
        with client.websocket_connect("/ws/reroute") as websocket:
            with pytest.raises(WebSocketDisconnect) as closed:
                websocket.receive_json()
            assert closed.value.code == 1013
            assert closed.value.reason == "rerouting_unavailable"

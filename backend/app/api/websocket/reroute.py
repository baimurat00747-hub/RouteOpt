from fastapi import APIRouter, WebSocket

router = APIRouter()


@router.websocket("/ws/reroute")
async def reroute_socket(websocket: WebSocket) -> None:
    await websocket.accept()
    await websocket.close(code=1013, reason="rerouting_unavailable")

from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Query, Request
from fastapi.responses import FileResponse

from app.routing.pilot_map import search_pilot_places
from app.routing.route_planner import RouteError

router = APIRouter()
WEB = Path(__file__).resolve().parents[2] / "pilot_web"


def pilot_data(request: Request) -> tuple[dict, list]:
    data = request.app.state.pilot_map
    if data is None:
        raise RouteError("pilot_unavailable", "Local pilot data is not configured", 503)
    return data


@router.get("/api/v1/pilot/map")
def map_data(request: Request) -> dict:
    return pilot_data(request)[0]


@router.get("/api/v1/pilot/places")
def places(
    request: Request,
    q: Annotated[str, Query(min_length=2, max_length=100)],
    limit: Annotated[int, Query(ge=1, le=30)] = 10,
) -> dict:
    data, index = pilot_data(request)
    return {
        "source_timestamp": data["source_timestamp"],
        "attribution": data["attribution"],
        "results": search_pilot_places(index, q, limit),
    }


@router.get("/pilot", include_in_schema=False)
def preview() -> FileResponse:
    return FileResponse(WEB / "index.html")

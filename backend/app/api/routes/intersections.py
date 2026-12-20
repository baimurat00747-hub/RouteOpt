from fastapi import APIRouter, Request

from app.routing.graph import Point
from app.routing.route_planner import RouteError
from app.schemas.intersections import IntersectionRequest, IntersectionResponse
from app.schemas.routing import ErrorResponse

router = APIRouter()


@router.post(
    "/intersections/nearby",
    response_model=IntersectionResponse,
    responses={422: {"model": ErrorResponse}, 503: {"model": ErrorResponse}},
)
def nearby(body: IntersectionRequest, request: Request):
    inspector = request.app.state.intersection_inspector
    if inspector is None:
        raise RouteError("inspection_unavailable", "Intersection data not configured", 503)
    return IntersectionResponse(
        origin=body.origin,
        heading_deg=body.heading_deg,
        radius_m=body.radius_m,
        graph_version=inspector.graph.version,
        attribution=inspector.graph.attribution,
        intersections=inspector.nearby(
            Point(**body.origin.model_dump()), body.heading_deg, body.radius_m
        ),
        warnings=[
            "Partial pilot road coverage; signage is incomplete and unverified.",
            "Approach minimizes mapped distance and respects known turns only.",
            "No heading: both starting directions are considered.",
        ],
    )

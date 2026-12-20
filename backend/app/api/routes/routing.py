from datetime import UTC, datetime
import logging

logger = logging.getLogger(__name__)
from fastapi import APIRouter, Request
from starlette.concurrency import run_in_threadpool

from app.clients.osrm import OSRMClient
from app.routing.graph import Point
from app.routing.guidance import alternatives, parse_leg
from app.routing.route_planner import RouteError, RoutePlanner
from app.schemas.routing import (
    Coordinate,
    ErrorResponse,
    LineString,
    RouteRequest,
    RouteResponse,
    SnappedPoint,
)

router = APIRouter()
ROUTE_ERRORS = {
    404: {"model": ErrorResponse},
    422: {"model": ErrorResponse},
    502: {"model": ErrorResponse},
    503: {"model": ErrorResponse},
    504: {"model": ErrorResponse},
}


@router.post("/route", response_model=RouteResponse, responses=ROUTE_ERRORS)
@router.post("/api/v1/routes", response_model=RouteResponse, responses=ROUTE_ERRORS)
async def plan_route(
    body: RouteRequest,
    request: Request,
) -> RouteResponse:

    client = request.app.state.osrm_client

    if client is not None:
        return await build_osrm_route(client, body)

    return await run_in_threadpool(
        build_route,
        request.app.state.route_planner,
        body,
    )


def build_route(planner: RoutePlanner | None, body: RouteRequest) -> RouteResponse:
    if planner is None:
        raise RouteError("graph_unavailable", "No validated road graph is configured", 503)
    if body.waypoints:
        raise RouteError("waypoints_unsupported", "Intermediate stops require OSRM", 422)
    route = planner.plan(Point(**body.origin.model_dump()), Point(**body.destination.model_dump()))
    graph = planner.graph
    return RouteResponse(
        graph_version=graph.version,
        graph_source=graph.source,
        graph_source_timestamp=graph.source_timestamp,
        graph_attribution=graph.attribution,
        generated_at=datetime.now(UTC),
        geometry=LineString(coordinates=[point.geojson() for point in route.geometry]),
        distance_m=route.distance_m,
        duration_s=route.duration_s,
        edge_ids=[traversal.edge_id for traversal in route.traversals],
        snapped_origin=SnappedPoint(
            location=Coordinate(lat=route.origin.point.lat, lon=route.origin.point.lon),
            distance_m=route.origin.distance_m,
        ),
        snapped_destination=SnappedPoint(
            location=Coordinate(lat=route.destination.point.lat, lon=route.destination.point.lon),
            distance_m=route.destination.distance_m,
        ),
        warnings=[
            "Static profile estimate; no live traffic or forecast is connected.",
            "Pilot graph: immediate U-turns are disabled; lane guidance is unsupported.",
        ],
    )


def snapped(point: dict) -> SnappedPoint:
    lon, lat = point["location"]
    return SnappedPoint(
        location=Coordinate(lat=lat, lon=lon),
        distance_m=point["distance"],
        street=point.get("name", ""),
    )


async def build_osrm_route(
    client: OSRMClient,
    body: RouteRequest,
) -> RouteResponse:

    data = await client.route(
        origin=Point(**body.origin.model_dump()),
        destination=Point(**body.destination.model_dump()),
        waypoints=tuple(Point(**stop.model_dump()) for stop in body.waypoints),
        snap_radius_m=body.snap_radius_m,
    )

    try:
        route = data["routes"][0]
        waypoints = data["waypoints"]
        if len(waypoints) != len(body.waypoints) + 2:
            raise ValueError("OSRM returned an unexpected number of waypoints")
        origin, *stops, destination = waypoints

        return RouteResponse(
            provider="osrm",
            graph_version=None,
            graph_source=None,
            graph_source_timestamp=None,
            graph_attribution="© OpenStreetMap contributors; routing by OSRM",
            generated_at=datetime.now(UTC),

            geometry=LineString(
                coordinates=route["geometry"]["coordinates"],
            ),

            waypoints=[
                Coordinate(lat=stop["location"][1], lon=stop["location"][0]) for stop in stops
            ] or None,
            distance_m=route["distance"],
            duration_s=route["duration"],
            duration_basis="provider_estimate",

            edge_ids=[],

            snapped_origin=snapped(origin),
            snapped_destination=snapped(destination),
            snapped_stops=[snapped(point) for point in stops],
            legs=[parse_leg(leg) for leg in route.get("legs", [])],
            alternatives=alternatives(data["routes"]),
            data_version=data.get("data_version"),
            warnings=[
                "Route calculated by external OSRM provider.",
                "Live traffic is not connected.",
            ],
        )


    except (KeyError, IndexError, TypeError, ValueError, AttributeError) as exc:

        logger.exception("Failed to convert OSRM route response")

        raise RouteError(

            "routing_provider_error",

            "Invalid OSRM route response",

            502,

        ) from exc

@router.get("/ready", responses={503: {"model": ErrorResponse}})
def readiness(request: Request) -> dict:

    if request.app.state.osrm_client is not None:
        return {
            "status": "ready",
            "provider": "osrm",
        }

    planner = request.app.state.route_planner

    if planner is None:
        raise RouteError(
            "graph_unavailable",
            "No validated road graph is configured",
            503,
        )

    return {
        "status": "ready",
        "graph_version": planner.graph.version,
    }

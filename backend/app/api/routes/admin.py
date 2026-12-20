from typing import Annotated

from fastapi import APIRouter, Query, Request
from sqlalchemy import func, select

from app.ai.admin_graph import AdminAnswer, AdminQuestion, admin_graph
from app.ai.harness import AgentHarness
from app.api.dependencies.auth import CurrentUser, DatabaseSession
from app.core.diagnostics import require_admin
from app.db.models import Trip, TripGPSPoint

router = APIRouter(prefix="/api/v1/admin", tags=["Administration"])


@router.get("/overview")
async def overview(request: Request, user: CurrentUser, session: DatabaseSession) -> dict:
    require_admin(user)
    diagnostics = request.app.state.diagnostics
    active = await session.scalar(
        select(func.count()).select_from(Trip).where(Trip.finished_at.is_(None))
    )
    finished = await session.scalar(
        select(func.count()).select_from(Trip).where(Trip.finished_at.is_not(None))
    )
    points = await session.scalar(select(func.count()).select_from(TripGPSPoint))
    return {
        "system": {
            "api": "ok",
            "postgresql": "ok",
            "routing_provider": "osrm"
            if request.app.state.osrm_client is not None
            else "local_graph",
            "routing": diagnostics.providers.get("routing"),
            "geocoding": diagnostics.providers.get("geocoding"),
        },
        "trips": {"active": active, "finished": finished, "gps_points": points},
        "gps": {
            "accepted_batches": diagnostics.gps_accepted,
            "failed_batches": diagnostics.gps_errors,
            "updated_at": diagnostics.gps_updated_at,
        },
    }


@router.get("/logs")
async def errors(
    request: Request,
    user: CurrentUser,
    request_id: Annotated[str | None, Query(max_length=32)] = None,
    limit: Annotated[int, Query(ge=1, le=100)] = 50,
) -> list[dict]:
    require_admin(user)
    return [
        entry
        for entry in request.app.state.diagnostics.errors
        if not request_id or entry["request_id"] == request_id.strip()
    ][:limit]


@router.post("/assistant/run")
async def admin_assistant(
    body: AdminQuestion, request: Request, user: CurrentUser, session: DatabaseSession
) -> AdminAnswer:
    require_admin(user)
    harness = AgentHarness(
        client=request.app.state.assistant,
        sessions=request.app.state.trip_sessions,
        actor=user,
        request_id=request.state.request_id,
        admin_diagnostics=request.app.state.diagnostics,
    )
    await session.rollback()
    result = await admin_graph.ainvoke({"question": body.question}, context=harness)
    return result["response"]

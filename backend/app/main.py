from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.concurrency import run_in_threadpool
from app.ai.client import AssistantClient
from app.ai.memory import Dialogs, checkpointer
from app.api.routes import admin, assistant, auth
from app.core.diagnostics import Diagnostics, observe_request
from sqlalchemy.ext.asyncio import (
    create_async_engine,
    async_sessionmaker,
)

from app.api.routes import (
    health,
    intersections,
    pilot,
    routing,
    trips,
    geocoding,
)

from app.api.websocket import reroute
from app.clients.osrm import OSRMClient
from app.core.config import Settings

from app.db.session import async_storage_url

from app.routing.intersections import (
    IntersectionInspector,
    load_inspector,
)

from app.routing.pilot_map import load_pilot_map
from app.routing.route_planner import RouteError, RoutePlanner
from app.routing.snapshot import load_graph
from app.schemas.routing import ErrorDetail, ErrorResponse


def create_app(
    *,
    planner: RoutePlanner | None = None,
    inspector: IntersectionInspector | None = None,
    config: Settings | None = None,
) -> FastAPI:

    @asynccontextmanager
    async def lifespan(application: FastAPI):

        configured = (
            config if config is not None else Settings()
        )
        application.state.settings = configured

        if configured.routing_engine == "osrm":

            if not configured.routing_engine_url:
                raise ValueError(
                    "ROUTING_ENGINE_URL is required"
                )

            application.state.osrm_client = OSRMClient(
                base_url=configured.routing_engine_url,
                max_snap_distance_m=(
                    configured.max_snap_distance_m
                ),
            )

        elif configured.routing_engine == "local_graph":

            if planner is None and configured.graph_path is not None:
                application.state.route_planner = RoutePlanner(
                    await run_in_threadpool(load_graph, configured.graph_path),
                    configured.max_snap_distance_m,
                )

        else:
            raise ValueError(
                f"Unsupported routing engine: "
                f"{configured.routing_engine}"
            )


        if configured.pilot_osm_path is not None:
            application.state.pilot_map = await run_in_threadpool(
                load_pilot_map, configured.pilot_osm_path
            )


        if inspector is None:
            paths = (
                configured.intersection_graph_path,
                configured.intersection_audit_path,
                configured.intersection_source_path,
            )

            if any(paths) and not all(paths):
                raise ValueError(
                    "Intersection inspection requires "
                    "graph, audit and source paths"
                )

            if all(paths):
                application.state.intersection_inspector = (
                    await run_in_threadpool(
                        load_inspector,
                        *paths,
                        configured.max_snap_distance_m,
                    )
                )


        engine = (
            create_async_engine(
                async_storage_url(configured.database_url),
                pool_pre_ping=True,
            )
            if configured.database_url
            else None
        )


        application.state.trip_sessions = (
            async_sessionmaker(
                bind=engine,
                expire_on_commit=False,
                autoflush=False,
            )
            if engine is not None
            else None
        )

        application.state.assistant = AssistantClient(configured)
        try:
            if configured.database_url:
                async with checkpointer(configured.database_url) as saver:
                    application.state.dialogs = Dialogs(saver)
                    yield
            else:
                yield
        finally:
            await application.state.assistant.close()
            application.state.osrm_client = None
            application.state.trip_sessions = None

            if engine is not None:
                await engine.dispose()

    application = FastAPI(
        title="Traffic Routing Backend",
        version="0.1.0",
        lifespan=lifespan,
    )

    application.state.diagnostics = Diagnostics()
    application.middleware("http")(observe_request)
    application.state.pilot_map = None
    application.state.route_planner = planner
    application.state.osrm_client = None
    application.state.intersection_inspector = inspector
    application.state.trip_sessions = None

    @application.exception_handler(RouteError)
    async def routing_error(
        request: Request,
        exc: RouteError,
    ):
        request.state.error_code = exc.code
        body = ErrorResponse(
            error=ErrorDetail(
                code=exc.code,
                message=exc.message,
            )
        )

        return JSONResponse(
            status_code=exc.status,
            content=body.model_dump(),
        )

    @application.exception_handler(RequestValidationError)
    async def validation_error(
        request: Request,
        exc: RequestValidationError,
    ):
        body = ErrorResponse(
            error=ErrorDetail(
                code="invalid_request",
                message="Request does not match the API contract",
            )
        )

        return JSONResponse(
            status_code=422,
            content=body.model_dump(),
        )

    application.include_router(health.router)
    application.include_router(routing.router)
    application.include_router(trips.router)
    application.include_router(pilot.router)
    application.include_router(intersections.router)
    application.include_router(reroute.router)
    application.include_router(geocoding.router)
    application.include_router(auth.router)
    application.include_router(admin.router)
    application.include_router(assistant.router)
    return application


app = create_app()
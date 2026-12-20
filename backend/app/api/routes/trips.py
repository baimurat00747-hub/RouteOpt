from datetime import UTC, datetime
from typing import Annotated, Literal
from uuid import UUID, uuid4

from fastapi import (
    APIRouter,
    Depends,
    Header,
    Request,
    Query,
)

from pydantic import AwareDatetime

from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import CurrentUser
from app.api.routes.routing import plan_route

from app.db.models import Trip
from app.db.session import trip_session

from app.routing.route_planner import RouteError

from app.schemas.routing import (
    Contract,
    ErrorResponse,
    RouteRequest,
    RouteResponse,
)

from app.schemas.trips import (
    GPSBatchRequest,
    GPSBatchResponse,
    GPSPointResponse,
)

from app.services.trip_points import (
    save_gps_points,
    get_gps_points,
)


class TripResponse(Contract):
    id: UUID
    status: Literal["active", "finished"]
    started_at: AwareDatetime
    finished_at: AwareDatetime | None
    route: RouteResponse


router = APIRouter(
    prefix="/api/v1/trips",
    tags=["Trips"],
    responses={
        401: {"model": ErrorResponse},
        404: {"model": ErrorResponse},
        503: {"model": ErrorResponse},
    },
)


TripSession = Annotated[
    AsyncSession,
    Depends(trip_session),
]


async def find_trip(
    session: AsyncSession,
    trip_id: UUID,
    user_id: UUID,
) -> Trip:

    trip = await session.scalar(
        select(Trip).where(
            Trip.id == trip_id,
            Trip.user_id == user_id,
        )
    )

    if trip is None:
        raise RouteError(
            "trip_not_found",
            "Trip not found",
            404,
        )

    return trip


def snapshot(trip: Trip) -> TripResponse:

    started_at = trip.started_at

    if started_at.tzinfo is None:
        started_at = started_at.replace(tzinfo=UTC)

    finished_at = trip.finished_at

    if (
        finished_at is not None
        and finished_at.tzinfo is None
    ):
        finished_at = finished_at.replace(tzinfo=UTC)

    return TripResponse(
        id=trip.id,
        status=(
            "finished"
            if finished_at
            else "active"
        ),
        started_at=started_at,
        finished_at=finished_at,
        route=RouteResponse.model_validate(
            trip.route
        ),
    )


@router.post(
    "",
    status_code=201,
    responses={
        409: {"model": ErrorResponse},
        422: {"model": ErrorResponse},
    },
)
async def start_trip(
    body: RouteRequest,
    request: Request,
    session: TripSession,
    current_user: CurrentUser,
    idempotency_key: Annotated[
        UUID | None, Header()
    ] = None,
) -> TripResponse:


    user_id = current_user.id

    if idempotency_key is not None:

        existing = await session.scalar(
            select(Trip).where(
                Trip.id == idempotency_key,
                Trip.user_id == user_id,
            )
        )

        if existing is not None:
            return snapshot(existing)


    await session.rollback()

    route = await plan_route(
        body=body,
        request=request,
    )

    trip = Trip(
        id=idempotency_key or uuid4(),
        user_id=user_id,
        started_at=datetime.now(UTC),
        route=route.model_dump(mode="json"),
    )

    session.add(trip)

    try:
        await session.commit()

    except IntegrityError as exc:
        await session.rollback()

        if idempotency_key is not None:

            existing = await session.scalar(
                select(Trip).where(
                    Trip.id == idempotency_key,
                    Trip.user_id == user_id,
                )
            )

            if existing is not None:
                return snapshot(existing)

            raise RouteError(
                "trip_creation_conflict",
                "Unable to create trip with this identifier",
                409,
            ) from exc

        raise

    return snapshot(trip)


@router.get("")
async def list_trips(
    session: TripSession,
    current_user: CurrentUser,
    limit: int = Query(
        default=20,
        ge=1,
        le=100,
    ),
    offset: int = Query(
        default=0,
        ge=0,
    ),
) -> list[TripResponse]:

    statement = (
        select(Trip)
        .where(
            Trip.user_id == current_user.id
        )
        .order_by(
            Trip.started_at.desc(),
            Trip.id.desc(),
        )
        .limit(limit)
        .offset(offset)
    )

    result = await session.scalars(statement)

    return [
        snapshot(trip)
        for trip in result.all()
    ]


@router.get("/{trip_id}")
async def get_trip(
    trip_id: UUID,
    session: TripSession,
    current_user: CurrentUser,
) -> TripResponse:

    trip = await find_trip(
        session=session,
        trip_id=trip_id,
        user_id=current_user.id,
    )

    return snapshot(trip)


@router.post("/{trip_id}/finish")
async def finish_trip(
    trip_id: UUID,
    session: TripSession,
    current_user: CurrentUser,
) -> TripResponse:

    user_id = current_user.id

    await session.execute(
        update(Trip)
        .where(
            Trip.id == trip_id,
            Trip.user_id == user_id,
            Trip.finished_at.is_(None),
        )
        .values(
            finished_at=datetime.now(UTC)
        )
    )

    await session.commit()

    trip = await find_trip(
        session=session,
        trip_id=trip_id,
        user_id=user_id,
    )

    return snapshot(trip)


@router.post(
    "/{trip_id}/points",
    response_model=GPSBatchResponse,
    responses={
        409: {"model": ErrorResponse},
        422: {"model": ErrorResponse},
    },
)
async def upload_trip_points(
    trip_id: UUID,
    body: GPSBatchRequest,
    session: TripSession,
    current_user: CurrentUser,
) -> GPSBatchResponse:

    return await save_gps_points(
        session=session,
        trip_id=trip_id,
        user_id=current_user.id,
        body=body,
    )


@router.get(
    "/{trip_id}/points",
    response_model=list[GPSPointResponse],
)
async def list_trip_points(
    trip_id: UUID,
    session: TripSession,
    current_user: CurrentUser,
    limit: int = Query(
        default=500,
        ge=1,
        le=2000,
    ),
    offset: int = Query(
        default=0,
        ge=0,
    ),
) -> list[GPSPointResponse]:

    points = await get_gps_points(
        session=session,
        trip_id=trip_id,
        user_id=current_user.id,
        limit=limit,
        offset=offset,
    )

    return [
        GPSPointResponse.model_validate({
            "id": point.id,
            "latitude": point.latitude,
            "longitude": point.longitude,
            "accuracy_m": point.accuracy_m,
            "speed_mps": point.speed_mps,
            "heading": point.heading,
            "recorded_at": (
                point.recorded_at.replace(tzinfo=UTC)
                if point.recorded_at.tzinfo is None
                else point.recorded_at
            ),
        })
        for point in points
    ]
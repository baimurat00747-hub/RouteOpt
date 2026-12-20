from datetime import UTC
from uuid import UUID

from sqlalchemy import select

from sqlalchemy.dialects.postgresql import (
    insert as pg_insert,
)

from sqlalchemy.dialects.sqlite import (
    insert as sqlite_insert,
)

from sqlalchemy.ext.asyncio import AsyncSession

from app.db.models import Trip, TripGPSPoint
from app.routing.route_planner import RouteError

from app.schemas.trips import (
    GPSBatchRequest,
    GPSBatchResponse,
)


async def save_gps_points(
    session: AsyncSession,
    trip_id: UUID,
    user_id: UUID,
    body: GPSBatchRequest,
) -> GPSBatchResponse:

    statement = (
        select(Trip)
        .where(
            Trip.id == trip_id,
            Trip.user_id == user_id,
        )
        .with_for_update()
    )

    trip = await session.scalar(statement)

    if trip is None:
        raise RouteError(
            "trip_not_found",
            "Trip not found",
            404,
        )

    if trip.finished_at is not None:
        raise RouteError(
            "trip_finished",
            "Trip is already finished",
            409,
        )

    rows = [
        {
            "trip_id": trip_id,
            "latitude": point.latitude,
            "longitude": point.longitude,
            "accuracy_m": point.accuracy_m,
            "speed_mps": point.speed_mps,
            "heading": point.heading,
            "recorded_at": (
                point.recorded_at.astimezone(UTC)
            ),
        }
        for point in body.points
    ]

    dialect = session.get_bind().dialect.name

    if dialect == "postgresql":
        insert = pg_insert(TripGPSPoint)

    elif dialect == "sqlite":
        insert = sqlite_insert(TripGPSPoint)

    else:
        raise RuntimeError(
            f"Unsupported database: {dialect}"
        )

    statement = (
        insert
        .values(rows)
        .on_conflict_do_nothing(
            index_elements=[
                "trip_id",
                "recorded_at",
            ],
        )
        .returning(TripGPSPoint.id)
    )

    result = await session.execute(statement)

    inserted = len(result.scalars().all())

    await session.commit()

    return GPSBatchResponse(
        received=len(rows),
        inserted=inserted,
        duplicates=len(rows) - inserted,
    )


async def get_gps_points(
    session: AsyncSession,
    trip_id: UUID,
    user_id: UUID,
    limit: int,
    offset: int,
) -> list[TripGPSPoint]:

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

    statement = (
        select(TripGPSPoint)
        .join(
            Trip,
            Trip.id == TripGPSPoint.trip_id,
        )
        .where(
            TripGPSPoint.trip_id == trip_id,
            Trip.user_id == user_id,
        )
        .order_by(
            TripGPSPoint.recorded_at.asc(),
            TripGPSPoint.id.asc(),
        )
        .limit(limit)
        .offset(offset)
    )

    result = await session.scalars(statement)

    return list(result.all())
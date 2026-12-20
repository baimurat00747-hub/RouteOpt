from collections.abc import AsyncIterator

from fastapi import Request

from sqlalchemy.engine import URL, make_url
from sqlalchemy.exc import DBAPIError
from sqlalchemy.exc import TimeoutError as DatabaseTimeout
from sqlalchemy.ext.asyncio import AsyncSession

from app.routing.route_planner import RouteError


def storage_url(database_url: str) -> URL:

    url = make_url(database_url)

    if url.drivername == "postgresql":
        return url.set(
            drivername="postgresql+psycopg2"
        )

    return url


def async_storage_url(database_url: str) -> URL:

    url = make_url(database_url)

    if url.get_backend_name() == "postgresql":
        return url.set(
            drivername="postgresql+asyncpg"
        )

    if url.get_backend_name() == "sqlite":
        return url.set(
            drivername="sqlite+aiosqlite"
        )

    return url


async def trip_session(
    request: Request,
) -> AsyncIterator[AsyncSession]:

    sessions = request.app.state.trip_sessions

    if sessions is None:
        raise RouteError(
            "storage_unavailable",
            "Trip storage is not configured",
            503,
        )

    try:
        async with sessions() as session:
            yield session

    except (DBAPIError, DatabaseTimeout) as error:
        raise RouteError(
            "storage_unavailable",
            "Trip storage is unavailable",
            503,
        ) from error
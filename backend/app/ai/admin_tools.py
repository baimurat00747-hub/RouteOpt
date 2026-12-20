from datetime import UTC, datetime, timedelta
from functools import partial
from uuid import UUID

from pydantic import Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.registry import REGISTRY, Role, Tool, build_registry
from app.ai.tools import NoArguments, ToolResult, TripCounts, load_actor
from app.core.diagnostics import Diagnostics, require_admin
from app.db.models import Trip, User
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract


class AccountQuery(Contract):
    identifier: str = Field(min_length=1, max_length=254)


class Profile(ToolResult):
    id: UUID
    email: str
    full_name: str
    is_active: bool
    is_admin: bool
    created_at: datetime
    trips: int

    def summary(self) -> str:
        status = "активен" if self.is_active else "отключён"
        role = "администратор" if self.is_admin else "пользователь"
        return f"{self.full_name} ({self.email}), {role}. Аккаунт {status}. Поездок — {self.trips}."


class TripItem(Contract):
    id: UUID
    started_at: datetime
    finished_at: datetime | None


class RecentTrips(ToolResult):
    trips: list[TripItem]

    def summary(self) -> str:
        return f"Последние поездки пользователя, показано — {len(self.trips)}."


class Period(Contract):
    days: int = Field(ge=1, le=365)


class Registrations(ToolResult):
    days: int
    count: int

    def summary(self) -> str:
        return f"Регистраций за последние {self.days} дн. — {self.count}."


class ErrorQuery(Contract):
    request_id: str | None = Field(default=None, pattern=r"^[a-f0-9]{32}$")


class ErrorItem(Contract):
    time: str
    request_id: str
    component: str
    code: str
    status: int


class Errors(ToolResult):
    errors: list[ErrorItem]

    def summary(self) -> str:
        if not self.errors:
            return "В буфере нет подходящих ошибок."
        first = self.errors[0]
        return f"Последняя ошибка — {first.component}, {first.code} (HTTP {first.status})."


class Provider(Contract):
    status: str
    checked_at: str
    http_status: int


class Health(ToolResult):
    routing: Provider | None
    geocoding: Provider | None
    accepted_batches: int
    failed_batches: int

    def summary(self) -> str:
        routing = self.routing.status if self.routing else "нет данных"
        geocoding = self.geocoding.status if self.geocoding else "нет данных"
        return (
            f"API и PostgreSQL отвечают. Последние обращения к маршрутизатору — {routing}, "
            f"к поиску адресов — {geocoding}. Пакетов GPS принято — {self.accepted_batches}, "
            f"ошибок — {self.failed_batches}."
        )


async def account(session: AsyncSession, actor_id: UUID, identifier: str):
    require_admin(await load_actor(session, actor_id))
    if "@" in identifier:
        condition = User.email == identifier.lower()
    else:
        try:
            condition = User.id == UUID(identifier)
        except ValueError as error:
            raise RouteError("invalid_tool_arguments", "Укажите email или UUID.", 422) from error
    row = (
        (
            await session.execute(
                select(
                    User.id,
                    User.email,
                    User.full_name,
                    User.is_active,
                    User.is_admin,
                    User.created_at,
                ).where(condition)
            )
        )
        .mappings()
        .one_or_none()
    )
    if not row:
        raise RouteError("user_not_found", "Пользователь не найден.", 404)
    return row


async def profile(session: AsyncSession, actor_id: UUID, identifier: str) -> Profile:
    user = await account(session, actor_id, identifier)
    count = await session.scalar(select(func.count(Trip.id)).where(Trip.user_id == user["id"]))
    return Profile(**user, trips=count)


async def recent_trips(session: AsyncSession, actor_id: UUID, identifier: str) -> RecentTrips:
    user = await account(session, actor_id, identifier)
    rows = await session.execute(
        select(Trip.id, Trip.started_at, Trip.finished_at)
        .where(Trip.user_id == user["id"])
        .order_by(Trip.started_at.desc(), Trip.id.desc())
        .limit(10)
    )
    return RecentTrips(trips=[TripItem(**row) for row in rows.mappings()])


async def trip_counts(session: AsyncSession, actor_id: UUID) -> TripCounts:
    require_admin(await load_actor(session, actor_id))
    total, finished = (
        await session.execute(select(func.count(Trip.id), func.count(Trip.finished_at)))
    ).one()
    return TripCounts(active=total - finished, finished=finished)


async def registrations(session: AsyncSession, actor_id: UUID, days: int) -> Registrations:
    require_admin(await load_actor(session, actor_id))
    since = datetime.now(UTC) - timedelta(days=days)
    count = await session.scalar(select(func.count(User.id)).where(User.created_at >= since))
    return Registrations(days=days, count=count)


async def health(session: AsyncSession, actor_id: UUID, *, diagnostics: Diagnostics) -> Health:
    require_admin(await load_actor(session, actor_id))
    return Health(
        routing=diagnostics.providers.get("routing"),
        geocoding=diagnostics.providers.get("geocoding"),
        accepted_batches=diagnostics.gps_accepted,
        failed_batches=diagnostics.gps_errors,
    )


async def errors(
    session: AsyncSession, actor_id: UUID, request_id: str | None, *, diagnostics: Diagnostics
) -> Errors:
    require_admin(await load_actor(session, actor_id))
    entries = [
        item for item in diagnostics.errors if not request_id or item["request_id"] == request_id
    ]
    return Errors(errors=entries[:10])


def admin_registry(diagnostics: Diagnostics):
    roles = frozenset({Role.ADMIN})
    return build_registry(
        REGISTRY["get_user_statistics"],
        Tool(
            "get_user_profile",
            "Найти аккаунт по email или UUID, показать профиль и число поездок.",
            roles,
            AccountQuery,
            Profile,
            profile,
        ),
        Tool(
            "get_user_trips",
            "Последние поездки конкретного пользователя по email или UUID.",
            roles,
            AccountQuery,
            RecentTrips,
            recent_trips,
        ),
        Tool(
            "get_trip_statistics",
            "Количество активных и завершённых поездок всех пользователей.",
            roles,
            NoArguments,
            TripCounts,
            trip_counts,
        ),
        Tool(
            "get_registrations",
            "Количество новых регистраций за период в днях.",
            roles,
            Period,
            Registrations,
            registrations,
        ),
        Tool(
            "get_system_health",
            "Состояние API, PostgreSQL, маршрутизации, геокодера, пакетов GPS.",
            roles,
            NoArguments,
            Health,
            partial(health, diagnostics=diagnostics),
        ),
        Tool(
            "get_recent_errors",
            "Последние ошибки и логи, поиск конкретной ошибки по request_id.",
            roles,
            ErrorQuery,
            Errors,
            partial(errors, diagnostics=diagnostics),
        ),
    )

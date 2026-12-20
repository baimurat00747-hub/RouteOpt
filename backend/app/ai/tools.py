from abc import ABC, abstractmethod
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.diagnostics import require_admin
from app.db.models import Trip, User
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract


class NoArguments(Contract):
    pass


class ToolResult(Contract, ABC):
    @abstractmethod
    def summary(self) -> str: ...


class TripCounts(ToolResult):
    active: int
    finished: int

    def summary(self) -> str:
        return f"Активных поездок — {self.active}, завершённых — {self.finished}."


class UserCounts(ToolResult):
    total: int
    active: int

    def summary(self) -> str:
        return f"Всего аккаунтов в RouteOpt — {self.total}, из них активных — {self.active}."


async def load_actor(session: AsyncSession, actor_id: UUID) -> User:
    actor = await session.get(User, actor_id, populate_existing=True)
    if actor is None or not actor.is_active:
        raise RouteError("invalid_user", "User is unavailable", 401)
    return actor


async def my_trip_statistics(session: AsyncSession, actor_id: UUID) -> TripCounts:
    actor = await load_actor(session, actor_id)
    total, finished = (
        await session.execute(
            select(func.count(Trip.id), func.count(Trip.finished_at)).where(
                Trip.user_id == actor.id
            )
        )
    ).one()
    return TripCounts(active=total - finished, finished=finished)


async def user_statistics(session: AsyncSession, actor_id: UUID) -> UserCounts:
    actor = await load_actor(session, actor_id)
    require_admin(actor)
    total, active = (
        await session.execute(
            select(func.count(User.id), func.count(User.id).filter(User.is_active.is_(True)))
        )
    ).one()
    return UserCounts(total=total, active=active)

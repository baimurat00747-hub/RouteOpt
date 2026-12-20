from collections.abc import Awaitable, Callable, Mapping
from dataclasses import dataclass
from enum import StrEnum
from types import MappingProxyType
from uuid import UUID

from pydantic import ValidationError
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai import tools
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract


class Role(StrEnum):
    USER = "user"
    ADMIN = "admin"


@dataclass(frozen=True)
class Tool:
    name: str
    description: str
    roles: frozenset[Role]
    arguments: type[Contract]
    result: type[tools.ToolResult]
    handler: Callable[..., Awaitable[tools.ToolResult]]

    async def run(self, session: AsyncSession, actor_id: UUID, arguments: dict) -> tools.ToolResult:
        try:
            params = self.arguments.model_validate(arguments, strict=True)
        except ValidationError as error:
            raise RouteError("invalid_tool_arguments", "Invalid tool arguments", 422) from error
        value = await self.handler(session, actor_id, **params.model_dump())
        try:
            return self.result.model_validate(value, strict=True)
        except ValidationError as error:
            raise RouteError("invalid_tool_result", "Invalid tool result", 502) from error


def build_registry(*definitions: Tool) -> Mapping[str, Tool]:
    registry = {}
    for tool in definitions:
        if tool.name in registry or tool.name in {"answer", "unavailable"}:
            raise ValueError(f"Duplicate or reserved tool name: {tool.name}")
        registry[tool.name] = tool
    return MappingProxyType(registry)


REGISTRY = build_registry(
    Tool(
        name="get_my_trip_statistics",
        description="Количество моих активных и завершённых поездок за всё время.",
        roles=frozenset({Role.USER, Role.ADMIN}),
        arguments=tools.NoArguments,
        result=tools.TripCounts,
        handler=tools.my_trip_statistics,
    ),
    Tool(
        name="get_user_statistics",
        description="Общее количество зарегистрированных и активных аккаунтов RouteOpt.",
        roles=frozenset({Role.ADMIN}),
        arguments=tools.NoArguments,
        result=tools.UserCounts,
        handler=tools.user_statistics,
    ),
)


def tools_for(role: Role) -> Mapping[str, Tool]:
    return MappingProxyType({name: tool for name, tool in REGISTRY.items() if role in tool.roles})

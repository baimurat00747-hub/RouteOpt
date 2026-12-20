import asyncio
import logging
from contextlib import asynccontextmanager
from dataclasses import dataclass
from string import ascii_uppercase
from time import monotonic
from typing import Literal

from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from app.ai.admin_tools import admin_registry
from app.ai.client import AssistantClient
from app.ai.navigation import navigation_facts
from app.ai.registry import Role, tools_for
from app.ai.schemas import (
    AdminChoice,
    AssistantRequest,
    AssistantResponse,
    AssistantText,
    DraftRequest,
    ModelPlaceSelection,
    PlaceSelection,
    PlaceSelectionRequest,
    RouteDraft,
)
from app.ai.tools import ToolResult
from app.core.assistant_prompts import (
    ADMIN_SYSTEM_PROMPT,
    ANSWER_SYSTEM_PROMPT,
    PLACE_SELECTION_PROMPT,
    ROUTE_DRAFT_SYSTEM_PROMPT,
)
from app.core.diagnostics import Diagnostics, require_admin
from app.db.models import User
from app.routing.route_planner import RouteError

logger = logging.getLogger("uvicorn.error.routeopt.assistant")


@dataclass(frozen=True)
class Limits:
    model_calls: int
    tool_calls: int
    model_timeout: float = 60
    tool_timeout: float = 10


USER_LIMITS = Limits(model_calls=5, tool_calls=10)
ADMIN_LIMITS = Limits(model_calls=8, tool_calls=15)


class AgentHarness:
    def __init__(
        self,
        *,
        client: AssistantClient,
        sessions: async_sessionmaker[AsyncSession],
        actor: User,
        request_id: str,
        admin_diagnostics: Diagnostics | None = None,
    ):
        if not actor.is_active:
            raise RouteError("invalid_user", "User is unavailable", 401)
        if admin_diagnostics is not None:
            require_admin(actor)
        self.actor_id = actor.id
        self.request_id = request_id
        self._client = client
        self._sessions = sessions
        self.limits = ADMIN_LIMITS if actor.is_admin else USER_LIMITS
        self.admin_mode = admin_diagnostics is not None
        self.allowed_tools = (
            admin_registry(admin_diagnostics)
            if self.admin_mode
            else tools_for(Role.ADMIN if actor.is_admin else Role.USER)
        )
        self.model_calls = 0
        self.tool_calls = 0

    @asynccontextmanager
    async def _operation(self, kind: Literal["model", "tool"], name: str):
        started = monotonic()
        status = "error"
        try:
            if kind == "model":
                if self.model_calls >= self.limits.model_calls:
                    raise RouteError("assistant_model_limit", "Model call budget exhausted", 429)
                self.model_calls += 1
                timeout = self.limits.model_timeout
            else:
                if name not in self.allowed_tools:
                    raise RouteError("assistant_tool_forbidden", "Tool is not allowed", 403)
                if self.tool_calls >= self.limits.tool_calls:
                    raise RouteError("assistant_tool_limit", "Tool call budget exhausted", 429)
                self.tool_calls += 1
                timeout = self.limits.tool_timeout

            async with asyncio.timeout(timeout):
                yield
            status = "ok"
        except TimeoutError as error:
            status = "assistant_timeout"
            raise RouteError(status, "Assistant operation timed out", 504) from error
        except RouteError as error:
            status = error.code
            raise
        except asyncio.CancelledError:
            status = "cancelled"
            raise
        finally:
            safe_name = name if kind == "model" or name in self.allowed_tools else "unknown"
            logger.info(
                "assistant request_id=%s actor_id=%s kind=%s operation=%s status=%s duration_ms=%d",
                self.request_id,
                self.actor_id,
                kind,
                safe_name,
                status,
                round((monotonic() - started) * 1000),
            )

    async def admin_choice(self, question: str) -> str:
        if not self.admin_mode:
            raise RouteError("admin_required", "Administrator access required", 403)
        schema = AdminChoice.model_json_schema()
        schema["properties"]["tool"]["enum"] = ["unavailable", *self.allowed_tools]
        descriptions = "\n".join(
            f"{key} — {tool.description}" for key, tool in self.allowed_tools.items()
        )
        async with self._operation("model", "admin_choice"):
            reply = await self._client.generate(
                ADMIN_SYSTEM_PROMPT + descriptions,
                {"question": question},
                AdminChoice,
                schema=schema,
                temperature=0,
            )
        return reply.tool

    async def answer(
        self, body: AssistantRequest, *, history: list[dict] | None = None
    ) -> AssistantResponse:
        question = body.question.strip()
        if not question:
            raise RouteError("invalid_request", "Enter a question", 422)
        payload = body.model_dump()
        payload["question"] = question
        if history:
            payload["history"] = history
        if body.route:
            payload["route"] = navigation_facts(body.route, question)
            payload["route"]["duration_min"] = round(body.route.duration_s / 60, 1)
            payload["route"]["distance_km"] = round(body.route.distance_m / 1000, 2)
        descriptions = "\n".join(
            f"{name} — {tool.description}" for name, tool in self.allowed_tools.items()
        )
        schema = AssistantText.model_json_schema()
        schema["properties"]["tool"]["enum"] = ["answer", "unavailable", *self.allowed_tools]
        schema["required"] = ["tool", "answer"]
        async with self._operation("model", "answer"):
            reply = await self._client.generate(
                ANSWER_SYSTEM_PROMPT + descriptions, payload, AssistantText, schema=schema
            )
        if reply.tool == "answer":
            answer = reply.answer
        elif reply.tool == "unavailable":
            answer = "Эти данные или действия недоступны в ассистенте."
        else:
            result = await self.execute_tool(reply.tool, {})
            answer = result.summary()
        return AssistantResponse(answer=answer, model=self._client.model)

    async def route_draft(
        self, body: DraftRequest, *, previous: RouteDraft | None = None
    ) -> RouteDraft:
        payload = body.model_dump()
        if previous:
            payload["previous_route"] = previous.model_dump()
        async with self._operation("model", "route_draft"):
            return await self._client.generate(ROUTE_DRAFT_SYSTEM_PROMPT, payload, RouteDraft)

    async def select_place(self, body: PlaceSelectionRequest) -> PlaceSelection:
        labels = list(ascii_uppercase[: len(body.candidates)])
        candidates = [
            {"id": label, "name": name} for label, name in zip(labels, body.candidates, strict=True)
        ]
        schema = ModelPlaceSelection.model_json_schema()
        schema["properties"]["choice"]["anyOf"][0]["enum"] = labels
        async with self._operation("model", "select_place"):
            selection = await self._client.generate(
                PLACE_SELECTION_PROMPT,
                {"query": body.query, "candidates": candidates},
                ModelPlaceSelection,
                schema=schema,
                temperature=0,
            )
        if selection.confidence == "high" and selection.choice in labels:
            return PlaceSelection(index=labels.index(selection.choice), confidence="high")
        return PlaceSelection(index=None, confidence="low")

    async def execute_tool(self, name: str, arguments: dict) -> ToolResult:
        async with self._operation("tool", name):
            tool = self.allowed_tools[name]
            async with self._sessions() as session:
                return await tool.run(session, self.actor_id, arguments)

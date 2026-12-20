import asyncio
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Literal, TypedDict
from uuid import UUID, uuid4

import aiosqlite
import jwt
from langgraph.checkpoint.postgres.aio import AsyncPostgresSaver
from langgraph.checkpoint.serde.jsonplus import JsonPlusSerializer
from langgraph.checkpoint.sqlite.aio import AsyncSqliteSaver
from langgraph.graph import END, START, StateGraph
from langgraph.runtime import Runtime
from langgraph.types import Command, interrupt
from psycopg.rows import dict_row
from psycopg_pool import AsyncConnectionPool
from pydantic import Field
from sqlalchemy import select
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import AsyncSession

from app.ai.route_graph import Context, ContinueRoute, RoutePlan, graph, resume_state
from app.ai.schemas import AssistantRequest, DraftRequest, RouteDraft, SelectedStop
from app.db.models import AssistantThread
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract


class RunRequest(DraftRequest):
    thread_id: UUID | None = None
    version: str | None = Field(default=None, max_length=64)


class Question(AssistantRequest):
    thread_id: UUID | None = None
    version: str | None = Field(default=None, max_length=64)


class Message(Contract):
    role: Literal["user", "assistant"]
    text: str


class Conversation(Contract):
    thread_id: UUID
    version: str
    title: str
    messages: list[Message]
    plan: RoutePlan | None


class ThreadInfo(Contract):
    thread_id: UUID
    title: str
    updated_at: datetime


class DialogState(TypedDict, total=False):
    turn_id: str
    decision: dict | None
    draft: dict | None
    plan: dict | None
    messages: list[dict]
    model_calls: int


@dataclass
class Turn:
    routing: Context
    body: RunRequest | ContinueRoute | Question


def describe(plan: RoutePlan) -> str:
    if plan.status == "need_location":
        return "Нужна геопозиция для старта."
    if plan.route:
        names = " → ".join(p.name.split(",")[0] for p in plan.points)
        return f"{names} · {plan.route.distance_m / 1000:.1f} км · {round(plan.route.duration_s / 60)} мин"
    for point in plan.points:
        if point.proposal:
            return f"Добавить АЗС {point.proposal.option.name}?"
        if point.notice:
            return point.notice
    return "Уточните точки маршрута."


def pending_action(plan: RoutePlan | None) -> dict | None:
    if plan is None or plan.status == "ready":
        return None
    if plan.status == "need_location":
        return {"kind": "location"}
    choices = []
    for index, point in enumerate(plan.points):
        if point.proposal:
            choices.append({"index": index, "kind": "fuel", "actions": ["accept", "reject"]})
        if point.options:
            choices.append(
                {"index": index, "kind": "select", "options": [p.id for p in point.options]}
            )
    return {"kind": "choice", "choices": choices} if choices else None


def after_turn(state: DialogState):
    plan = RoutePlan.model_validate(state["plan"]) if state.get("plan") else None
    return "wait_for_user" if pending_action(plan) else END


def wait_for_user(state: DialogState):
    plan = RoutePlan.model_validate(state["plan"])
    decision = interrupt(pending_action(plan))
    return {"decision": decision}


async def turn(state: DialogState, runtime: Runtime[Turn]) -> DialogState:
    ctx = runtime.context.routing
    body = runtime.context.body
    messages = list(state.get("messages", []))
    if isinstance(body, Question):
        history = [
            {"role": m["role"], "text": m["text"][:350]}
            for m in messages[-6:]
            if not m.get("private")
        ]
        question = AssistantRequest.model_validate(
            body.model_dump(exclude={"thread_id", "version"})
        )
        if question.route and state.get("plan"):
            saved = RoutePlan.model_validate(state["plan"])
            route = question.route
            if (
                saved.route
                and saved.route.duration_s == route.duration_s
                and saved.route.distance_m == route.distance_m
                and saved.route.provider == route.provider
            ):
                if state.get("draft") and len(route.labels) == len(saved.points):
                    for index, stop in enumerate(state["draft"]["stops"], 1):
                        if stop.startswith("[") and stop.endswith("]"):
                            route.labels[index] = f"{route.labels[index]} {stop}"
                route.stop_comparisons = [
                    SelectedStop(index=index, **point.comparison.model_dump())
                    for index, point in enumerate(saved.points[1:-1], 1)
                    if point.comparison
                ]
        reply = await ctx.harness.answer(question, history=history)
        messages.extend(
            [
                {"role": "user", "text": body.question},
                {
                    "role": "assistant",
                    "text": reply.answer,
                    "private": bool(ctx.harness.tool_calls),
                },
            ]
        )
        return {"messages": messages[-100:]}

    previous = RouteDraft.model_validate(state["draft"]) if state.get("draft") else None
    points = RoutePlan.model_validate(state["plan"]).points if state.get("plan") else []
    if isinstance(body, ContinueRoute):
        if previous is None:
            raise RouteError("invalid_choice", "Нет маршрута для продолжения.", 422)
        decision = state.get("decision")
        if decision is not None:
            if decision != body.model_dump(mode="json", exclude={"token"}):
                raise RouteError("thread_conflict", "Подтверждение устарело. Обновите диалог.", 409)
        ctx.harness.model_calls = state["model_calls"]
        inputs = resume_state(body, previous, points)
        if body.action != "location":
            messages.append(
                {
                    "role": "user",
                    "text": {
                        "select": "Выбрано место",
                        "accept": "Добавить АЗС",
                        "reject": "Отклонить АЗС",
                    }[body.action],
                }
            )
    else:
        ctx.previous = previous
        ctx.previous_points = points
        inputs = {"text": body.text}
        messages.append({"role": "user", "text": body.text})

    result = await graph.ainvoke(inputs, context=ctx, config={"recursion_limit": 40})
    draft = result.get("draft", previous)
    resolved = result.get("points", [])
    plan = RoutePlan(
        status="ready" if result.get("route") else "need_input" if resolved else "need_location",
        points=resolved,
        route=result.get("route"),
    )
    messages.append({"role": "assistant", "text": describe(plan)})
    return {
        "messages": messages[-100:],
        "plan": plan.model_dump(mode="json"),
        "draft": draft.model_dump(mode="json"),
        "model_calls": ctx.harness.model_calls,
        "decision": None,
    }


@asynccontextmanager
async def checkpointer(url: str):
    parsed = make_url(url)
    serde = JsonPlusSerializer(allowed_msgpack_modules=None)
    if parsed.get_backend_name() == "sqlite":
        async with aiosqlite.connect(parsed.database or ":memory:") as conn:
            saver = AsyncSqliteSaver(conn, serde=serde)
            await saver.setup()
            yield saver
    else:
        dsn = parsed.set(drivername="postgresql").render_as_string(hide_password=False)
        async with AsyncConnectionPool(
            dsn,
            min_size=1,
            max_size=4,
            open=False,
            timeout=5,
            kwargs={"autocommit": True, "row_factory": dict_row, "prepare_threshold": 0},
        ) as pool:
            saver = AsyncPostgresSaver(pool, serde=serde)
            async with pool.connection() as conn:
                await conn.execute("SELECT pg_advisory_lock(83477102)")
                try:
                    await AsyncPostgresSaver(conn).setup()
                finally:
                    await conn.execute("SELECT pg_advisory_unlock(83477102)")
            yield saver


AUDIENCE = "routeopt-conversation"


def decode_token(token: str, actor_id: UUID, secret: str) -> tuple[UUID, str]:
    try:
        claims = jwt.decode(
            token,
            secret,
            algorithms=["HS256"],
            audience=AUDIENCE,
            options={"require": ["exp", "sub", "thread", "version"]},
        )
        thread_id = UUID(claims["thread"])
    except (ValueError, jwt.InvalidTokenError) as error:
        raise RouteError("invalid_plan", "Откройте диалог заново.", 422) from error
    if claims["sub"] != str(actor_id):
        raise RouteError("plan_forbidden", "Нет доступа к маршруту.", 403)
    return thread_id, claims["version"]


def conversation(row: AssistantThread, values: DialogState, secret: str) -> Conversation:
    plan = RoutePlan.model_validate(values["plan"]) if values.get("plan") else None
    if plan is not None and pending_action(plan):
        plan.token = jwt.encode(
            {
                "aud": AUDIENCE,
                "sub": str(row.user_id),
                "thread": str(row.id),
                "version": row.checkpoint_id,
                "exp": datetime.now(UTC) + timedelta(hours=24),
            },
            secret,
            algorithm="HS256",
        )
    return Conversation(
        thread_id=row.id,
        version=row.checkpoint_id,
        title=row.title,
        messages=[Message(role=m["role"], text=m["text"]) for m in values["messages"]],
        plan=plan,
    )


async def owned(session: AsyncSession, actor_id: UUID, thread_id: UUID, *, lock=False):
    query = select(AssistantThread).where(
        AssistantThread.id == thread_id, AssistantThread.user_id == actor_id
    )
    if lock:
        query = query.with_for_update()
    row = await session.scalar(query)
    if row is None:
        raise RouteError("thread_not_found", "Диалог не найден.", 404)
    return row


def config(row: AssistantThread):
    keys = {"thread_id": str(row.id), "checkpoint_ns": ""}
    if row.checkpoint_id:
        keys["checkpoint_id"] = row.checkpoint_id
    return {"configurable": keys}


class Dialogs:
    def __init__(self, saver):
        self.saver = saver
        builder = StateGraph(DialogState, context_schema=Turn)
        builder.add_node("turn", turn)
        builder.add_edge(START, "turn")
        builder.add_node("wait_for_user", wait_for_user)
        builder.add_conditional_edges("turn", after_turn)
        builder.add_edge("wait_for_user", "turn")
        self.graph = builder.compile(checkpointer=saver)

    async def read(self, row: AssistantThread, secret: str) -> Conversation:
        snapshot = await self.graph.aget_state(config(row))
        if not snapshot.values:
            raise RouteError("thread_not_found", "Диалог не найден.", 404)
        return conversation(row, snapshot.values, secret)

    async def run(
        self,
        session: AsyncSession,
        ctx: Context,
        body: RunRequest | ContinueRoute | Question,
        secret: str,
    ) -> Conversation:
        actor_id = ctx.harness.actor_id
        if isinstance(body, ContinueRoute):
            thread_id, version = decode_token(body.token, actor_id, secret)
        else:
            thread_id, version = body.thread_id, body.version
        if thread_id:
            row = await owned(session, actor_id, thread_id, lock=True)
            if row.checkpoint_id != version:
                raise RouteError("thread_conflict", "Диалог обновился. Откройте его заново.", 409)
        else:
            title = body.text if isinstance(body, RunRequest) else body.question
            row = AssistantThread(id=uuid4(), user_id=actor_id, title=title.strip()[:120])
        completed = False
        new_id = str(row.id)
        try:
            async with asyncio.timeout(68):
                inputs: DialogState | Command = {"turn_id": str(uuid4()), "decision": None}
                if isinstance(body, ContinueRoute):
                    current = await self.graph.aget_state(config(row))
                    plan = RoutePlan.model_validate(current.values["plan"])
                    draft = RouteDraft.model_validate(current.values["draft"])
                    resume_state(body, draft, plan.points)
                    if current.interrupts:
                        inputs = Command(resume=body.model_dump(mode="json", exclude={"token"}))
                await self.graph.ainvoke(
                    inputs,
                    config=config(row),
                    context=Turn(ctx, body),
                    durability="exit",
                )
                snapshot = await self.graph.aget_state({"configurable": {"thread_id": str(row.id)}})
                row.checkpoint_id = snapshot.config["configurable"]["checkpoint_id"]
                row.updated_at = datetime.now(UTC)
                session.add(row)
                result = conversation(row, snapshot.values, secret)
                await session.commit()
                completed = True
                return result
        except TimeoutError as error:
            raise RouteError(
                "assistant_timeout", "Расчёт занял слишком много времени.", 504
            ) from error
        finally:
            if not thread_id and not completed:
                await self.saver.adelete_thread(new_id)

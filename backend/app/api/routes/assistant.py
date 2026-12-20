from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, Request
from sqlalchemy import select

from app.ai.harness import AgentHarness
from app.ai.memory import Conversation, Message, Question, RunRequest, ThreadInfo, owned
from app.ai.route_graph import Context, ContinueRoute, RoutePlan
from app.ai.route_points import Place
from app.ai.schemas import (
    AssistantRequest,
    AssistantResponse,
    DraftRequest,
    PlaceSelection,
    PlaceSelectionRequest,
    RouteDraft,
)
from app.api.dependencies.auth import CurrentUser, DatabaseSession
from app.api.routes.geocoding import client as geocoder
from app.api.routes.routing import plan_route
from app.db.models import AssistantThread
from app.schemas.routing import RouteRequest, RouteResponse
from app.services.auth import require_secret

router = APIRouter(prefix="/api/v1/assistant", tags=["Assistant"])


async def get_harness(
    request: Request, user: CurrentUser, session: DatabaseSession
) -> AgentHarness:
    harness = AgentHarness(
        client=request.app.state.assistant,
        sessions=request.app.state.trip_sessions,
        actor=user,
        request_id=request.state.request_id,
    )
    await session.rollback()
    return harness


Harness = Annotated[AgentHarness, Depends(get_harness)]


@router.post("/messages")
async def answer(body: AssistantRequest, harness: Harness) -> AssistantResponse:
    return await harness.answer(body)


@router.post("/route-draft")
async def route_draft(body: DraftRequest, harness: Harness) -> RouteDraft:
    return await harness.route_draft(body)


@router.post("/select-place")
async def select_place(body: PlaceSelectionRequest, harness: Harness) -> PlaceSelection:
    return await harness.select_place(body)


def route_context(request: Request, harness: Harness) -> Context:
    async def search(query: str, bounds: str | None) -> list[Place]:
        results = await geocoder.search(query, viewbox=bounds)
        return [Place.model_validate(item) for item in results[:15]]

    async def calculate(body: RouteRequest) -> RouteResponse:
        return await plan_route(body, request)

    return Context(harness, search, calculate)


class PlanWithMemory(RoutePlan):
    thread_id: UUID
    title: str
    version: str
    messages: list[Message]


async def execute_turn(body, request, harness, session) -> Conversation:
    return await request.app.state.dialogs.run(
        session, route_context(request, harness), body, require_secret(request.app.state.settings)
    )


def as_plan(dialog: Conversation) -> PlanWithMemory:
    return PlanWithMemory(**dialog.plan.model_dump(), **dialog.model_dump(exclude={"plan"}))


@router.post("/run")
async def start_plan(
    body: RunRequest, request: Request, harness: Harness, session: DatabaseSession
) -> PlanWithMemory:
    return as_plan(await execute_turn(body, request, harness, session))


@router.post("/resume")
async def continue_plan(
    body: ContinueRoute, request: Request, harness: Harness, session: DatabaseSession
) -> PlanWithMemory:
    return as_plan(await execute_turn(body, request, harness, session))


@router.post("/ask")
async def ask(
    body: Question, request: Request, harness: Harness, session: DatabaseSession
) -> Conversation:
    return await execute_turn(body, request, harness, session)


@router.get("/threads")
async def threads(harness: Harness, session: DatabaseSession) -> list[ThreadInfo]:
    rows = await session.scalars(
        select(AssistantThread)
        .where(AssistantThread.user_id == harness.actor_id)
        .order_by(AssistantThread.updated_at.desc())
        .limit(100)
    )
    return [
        ThreadInfo(thread_id=row.id, title=row.title, updated_at=row.updated_at) for row in rows
    ]


@router.get("/threads/{thread_id}")
async def get_thread(
    thread_id: UUID, request: Request, harness: Harness, session: DatabaseSession
) -> Conversation:
    row = await owned(session, harness.actor_id, thread_id)
    return await request.app.state.dialogs.read(row, require_secret(request.app.state.settings))


@router.delete("/threads/{thread_id}", status_code=204)
async def delete_thread(
    thread_id: UUID, request: Request, harness: Harness, session: DatabaseSession
):
    row = await owned(session, harness.actor_id, thread_id, lock=True)
    await request.app.state.dialogs.saver.adelete_thread(str(row.id))
    await session.delete(row)
    await session.commit()

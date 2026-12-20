from dataclasses import dataclass
from typing import Literal, TypedDict

from langgraph.graph import END, START, StateGraph
from langgraph.runtime import Runtime
from pydantic import Field, ValidationError

from app.ai.harness import AgentHarness
from app.ai.route_points import Calculate, Candidate, Search, StopComparison, find_stop, viewbox
from app.ai.schemas import DraftRequest, PlaceSelectionRequest, RouteDraft
from app.clients.geocoding import POI_TAG_RE
from app.routing.route_planner import RouteError
from app.schemas.routing import Contract, Coordinate, RouteRequest, RouteResponse


class ContinueRoute(Contract):
    token: str = Field(min_length=1, max_length=150000)
    action: Literal["location", "select", "accept", "reject"]
    location: Coordinate | None = None
    index: int | None = Field(default=None, ge=0, le=9, strict=True)
    option_id: str | None = Field(default=None, max_length=100)


class RoutePlan(Contract):
    status: Literal["need_location", "need_input", "ready"]
    points: list[Candidate]
    token: str | None = None
    route: RouteResponse | None = None


class State(TypedDict, total=False):
    text: str
    draft: RouteDraft
    points: list[Candidate]
    route: RouteResponse


@dataclass
class Context:
    harness: AgentHarness
    search: Search
    calculate: Calculate
    previous: RouteDraft | None = None
    previous_points: list[Candidate] | None = None


async def parse(state: State, runtime: Runtime[Context]):
    ctx = runtime.context
    draft = await ctx.harness.route_draft(DraftRequest(text=state["text"]), previous=ctx.previous)
    if not (draft.origin or draft.destination or draft.stops):
        raise RouteError("invalid_request", "Укажите адреса или известные места Алматы.", 422)
    if draft.use_location and not draft.origin and ctx.previous and ctx.previous.use_location:
        if ctx.previous_points and ctx.previous_points[0].point:
            return {"draft": draft, "points": [ctx.previous_points[0]]}
    return {"draft": draft}


async def named_place(name: str | None, anchors: list[Coordinate], ctx: Context) -> Candidate:
    if not name:
        return Candidate(notice="Укажите точку маршрута.")
    try:
        options = await ctx.search(name, viewbox(anchors))
    except RouteError:
        return Candidate(name=name, notice="Поиск адреса недоступен. Задайте точку вручную.")
    if not options:
        return Candidate(name=name, notice=f"«{name}» не найдено. Уточните название.")
    if len(options) == 1:
        return Candidate.selected(options[0])
    if ctx.harness.model_calls < ctx.harness.limits.model_calls:
        try:
            choice = await ctx.harness.select_place(
                PlaceSelectionRequest(
                    query=name, candidates=[place.name[:500] for place in options]
                )
            )
            if choice.index is not None:
                return Candidate.selected(options[choice.index])
        except RouteError as error:
            if error.status < 500:
                raise
    return Candidate(name=name, options=options, notice="Уточните, какое место вы имели в виду.")


async def resolve_names(state: State, runtime: Runtime[Context]):
    ctx = runtime.context
    draft = state["draft"]
    if draft.use_location and not draft.origin:
        start = state["points"][0]
    else:
        start = await named_place(draft.origin, [], ctx)
    anchors = [start.point] if start.point else []
    if (
        ctx.previous
        and ctx.previous_points
        and ctx.previous.destination == draft.destination
        and ctx.previous_points[-1].point
    ):
        finish = ctx.previous_points[-1]
    else:
        finish = await named_place(draft.destination, anchors, ctx)
    if finish.point:
        anchors.append(finish.point)
    points = [start]
    for name in draft.stops:
        if POI_TAG_RE.fullmatch(name):
            points.append(Candidate(category=name))
        else:
            points.append(await named_place(name, anchors, ctx))
    return {"points": [*points, finish]}


def next_step(state: State):
    points = state["points"]
    if any(p.point is None and not p.category for p in points):
        return END
    if any(p.category for p in points):
        return "stop"
    return "finish"


async def resolve_stop(state: State, runtime: Runtime[Context]):
    ctx = runtime.context
    points = state["points"].copy()
    index = next(i for i, point in enumerate(points) if point.category)
    start = points[index - 1].point
    finish = next(p.point for p in points[index + 1 :] if p.point)
    if start == finish:
        raise RouteError("invalid_request", "Соседние точки маршрута совпадают.", 422)
    points[index] = await find_stop(
        points[index].category,
        start,
        finish,
        [p.point for p in points if p.point],
        ctx.search,
        ctx.calculate,
    )
    return {"points": points}


async def finish_route(state: State, runtime: Runtime[Context]):
    points = state["points"]
    try:
        body = RouteRequest(
            origin=points[0].point,
            destination=points[-1].point,
            waypoints=[p.point for p in points[1:-1]],
            snap_radius_m=75,
        )
    except ValidationError as error:
        raise RouteError("invalid_request", "Проверьте соседние точки маршрута.", 422) from error
    return {"route": await runtime.context.calculate(body)}


def entry(state: State):
    if state.get("text"):
        return "parse"
    if state.get("draft") and len(state.get("points", [])) == 1:
        return "names"
    return next_step(state)


def after_parse(state: State):
    draft = state["draft"]
    return END if draft.use_location and not draft.origin and not state.get("points") else "names"


def build_graph():
    builder = StateGraph(State, context_schema=Context)
    builder.add_node("parse", parse)
    builder.add_node("names", resolve_names)
    builder.add_node("stop", resolve_stop)
    builder.add_node("finish", finish_route)
    builder.add_conditional_edges(START, entry)
    builder.add_conditional_edges("parse", after_parse)
    builder.add_conditional_edges("names", next_step)
    builder.add_conditional_edges("stop", next_step)
    builder.add_edge("finish", END)
    return builder.compile(checkpointer=False)


graph = build_graph()


def resume_state(body: ContinueRoute, draft: RouteDraft, points: list[Candidate]) -> State:
    if not points and body.action == "location":
        start = (
            Candidate(name="Моё местоположение", point=body.location)
            if body.location
            else Candidate(notice="Разрешите геолокацию или укажите старт вручную.")
        )
        return {"draft": draft, "points": [start]}
    points = points.copy()
    if body.index is not None and body.index < len(points):
        point = points[body.index]
        if body.action == "select":
            for option in point.options:
                if option.id == body.option_id:
                    points[body.index] = Candidate.selected(option)
                    return {"points": points}
        if point.proposal and body.action in {"accept", "reject"}:
            if body.action == "accept":
                selected = Candidate.selected(point.proposal.option)
                selected.comparison = StopComparison(
                    extra_seconds=point.proposal.extra_seconds, checked=1, method="confirmed_fuel"
                )
                points[body.index] = selected
            else:
                points[body.index] = Candidate(notice="Укажите остановку вручную.")
            return {"points": points}
    raise RouteError("invalid_choice", "Этот вариант недоступен.", 422)

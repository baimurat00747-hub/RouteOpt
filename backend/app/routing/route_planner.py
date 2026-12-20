"""Turn-aware Dijkstra with partial-edge endpoints and request-local costs."""

from collections.abc import Mapping
from dataclasses import dataclass
from heapq import heappop, heappush
from itertools import count
from math import isfinite

from app.routing.graph import Point, RoadGraph, project


class RouteError(Exception):
    def __init__(self, code: str, message: str, status: int = 422):
        self.code, self.message, self.status = code, message, status
        super().__init__(message)


@dataclass(frozen=True)
class Snap:
    edge_id: str
    fraction: float
    point: Point
    distance_m: float


@dataclass(frozen=True)
class Traversal:
    edge_id: str
    start: float = 0.0
    end: float = 1.0


@dataclass(frozen=True)
class PlannedRoute:
    traversals: tuple[Traversal, ...]
    geometry: tuple[Point, ...]
    distance_m: float
    duration_s: float
    origin: Snap
    destination: Snap


class RoutePlanner:
    def __init__(self, graph: RoadGraph, max_snap_distance_m: float = 50.0):
        if not isfinite(max_snap_distance_m) or max_snap_distance_m <= 0:
            raise ValueError("Snap distance must be positive and finite")
        self.graph = graph
        self.max_snap_distance_m = max_snap_distance_m

    def snap(self, point: Point) -> tuple[Snap, ...]:
        graph = self.graph
        candidates = []
        for edge in graph.edges.values():
            fraction, location, distance = project(
                point, graph.nodes[edge.source], graph.nodes[edge.target]
            )
            candidates.append(Snap(edge.id, fraction, location, distance))
        closest = min(candidates, key=lambda candidate: (candidate.distance_m, candidate.edge_id))
        if closest.distance_m > self.max_snap_distance_m:
            raise RouteError(
                "point_not_on_network", "Point is outside the graph's snapping distance"
            )
        edge = graph.edges[closest.edge_id]
        endpoints = {edge.source, edge.target}


        return tuple(
            candidate
            for candidate in candidates
            if {graph.edges[candidate.edge_id].source, graph.edges[candidate.edge_id].target}
            == endpoints
        )

    def plan(
        self,
        origin: Point,
        destination: Point,
        durations: Mapping[str, float | None] | None = None,
    ) -> PlannedRoute:
        """Overrides are internal fixture/adapter inputs, never public traffic data.

        Missing keys use static durations; None explicitly closes an edge.
        Values are constant throughout one search. Arrival-time costs are deferred.
        """
        graph = self.graph
        costs = {edge.id: edge.duration_s for edge in graph.edges.values()}
        for edge_id, duration in (durations or {}).items():
            if edge_id not in costs:
                raise ValueError("Cost references an unknown edge")
            if duration is not None and (not isfinite(duration) or duration <= 0):
                raise ValueError("Costs must be positive and finite or an explicit closure")
            costs[edge_id] = duration
        starts, ends = self.snap(origin), self.snap(destination)
        serial = count()
        queue = []
        best = {}
        previous = {}
        roots = {}


        def offer(state, cost, parent, traversal, root):
            if cost < best.get(state, float("inf")):
                best[state] = cost
                previous[state] = (parent, traversal)
                roots[state] = root
                heappush(queue, (cost, next(serial), state))

        winner = None
        winning_cost = float("inf")
        for start in starts:
            edge = graph.edges[start.edge_id]
            if start.fraction <= 1e-9:
                offer((edge.source, None), 0.0, None, None, start)
            elif start.fraction >= 1 - 1e-9:
                offer((edge.target, None), 0.0, None, None, start)
            elif costs[edge.id] is not None:
                traversal = Traversal(edge.id, start.fraction)
                offer(
                    (edge.target, edge.id),
                    costs[edge.id] * (1 - start.fraction),
                    None,
                    traversal,
                    start,
                )
            for end in ends:
                if start.edge_id == end.edge_id and end.fraction >= start.fraction:
                    cost = costs[start.edge_id]
                    if cost is not None:
                        cost *= end.fraction - start.fraction
                        if cost < winning_cost:
                            winning_cost = cost
                            winner = (
                                None,
                                Traversal(start.edge_id, start.fraction, end.fraction),
                                start,
                                end,
                            )

        while queue:
            cost, _, state = heappop(queue)
            if cost != best[state] or cost > winning_cost:
                continue
            node, incoming = state
            for end in ends:
                edge = graph.edges[end.edge_id]
                final = None
                extra = None
                if (end.fraction <= 1e-9 and node == edge.source) or (
                    end.fraction >= 1 - 1e-9 and node == edge.target
                ):
                    extra = 0.0
                elif (
                    node == edge.source
                    and costs[edge.id] is not None
                    and graph.can_turn(incoming, edge.id)
                ):
                    extra = costs[edge.id] * end.fraction
                    final = Traversal(edge.id, 0.0, end.fraction)
                if extra is not None and cost + extra < winning_cost:
                    winning_cost = cost + extra
                    winner = (state, final, roots[state], end)
            for edge_id in graph.outgoing[node]:
                edge_cost = costs[edge_id]
                if edge_cost is None or not graph.can_turn(incoming, edge_id):
                    continue
                edge = graph.edges[edge_id]
                offer(
                    (edge.target, edge_id),
                    cost + edge_cost,
                    state,
                    Traversal(edge_id),
                    roots[state],
                )

        if winner is None:
            raise RouteError("no_route", "No permitted directed path joins the snapped points", 404)
        state, final, start, end = winner
        traversals = [] if final is None else [final]
        while state is not None:
            state, traversal = previous[state]
            if traversal is not None:
                traversals.append(traversal)
        traversals.reverse()
        geometry = [start.point]
        total_distance = 0.0
        for traversal in traversals:
            edge = graph.edges[traversal.edge_id]
            a, b = graph.nodes[edge.source], graph.nodes[edge.target]
            point = Point(
                a.lat + traversal.end * (b.lat - a.lat), a.lon + traversal.end * (b.lon - a.lon)
            )
            if point != geometry[-1]:
                geometry.append(point)
            total_distance += graph.lengths[edge.id] * (traversal.end - traversal.start)
        if len(geometry) == 1:
            geometry.append(end.point)
        return PlannedRoute(
            tuple(traversals), tuple(geometry), total_distance, winning_cost, start, end
        )

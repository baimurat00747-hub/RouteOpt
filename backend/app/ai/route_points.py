import math
from collections.abc import Awaitable, Callable

from pydantic import Field

from app.routing.route_planner import RouteError
from app.schemas.routing import Contract, Coordinate, RouteRequest, RouteResponse


class Place(Coordinate):
    id: str
    name: str

    def coordinates(self) -> Coordinate:
        return Coordinate(lat=self.lat, lon=self.lon)


class Proposal(Contract):
    option: Place
    direction: str
    extra_seconds: float


class StopComparison(Contract):
    extra_seconds: float
    checked: int
    method: str


class Candidate(Contract):
    comparison: StopComparison | None = None
    name: str = ""
    point: Coordinate | None = None
    category: str | None = None
    options: list[Place] = Field(default_factory=list)
    proposal: Proposal | None = None
    notice: str | None = None

    @classmethod
    def selected(cls, place: Place):
        return cls(name=place.name, point=place.coordinates())


Search = Callable[[str, str | None], Awaitable[list[Place]]]
Calculate = Callable[[RouteRequest], Awaitable[RouteResponse]]


def viewbox(points: list[Coordinate], dx: float = 0.03, dy: float = 0.02) -> str | None:
    if not points:
        return None
    xs = [point.lon for point in points]
    ys = [point.lat for point in points]
    return format_bounds(min(xs) - dx, max(ys) + dy, max(xs) + dx, min(ys) - dy)


def format_bounds(west: float, north: float, east: float, south: float) -> str:
    return f"{max(-180, west):.6f},{min(90, north):.6f},{min(180, east):.6f},{max(-90, south):.6f}"


def route_distance(place: Place, geometry: list[tuple[float, float]], lon_km: float) -> float:
    nearest = math.inf
    inside = False
    for i, ((lon, lat), (next_lon, next_lat)) in enumerate(zip(geometry, geometry[1:])):
        dx, dy = (next_lon - lon) * lon_km, (next_lat - lat) * 111
        squared = dx * dx + dy * dy
        if not squared:
            continue
        x, y = (place.lon - lon) * lon_km, (place.lat - lat) * 111
        projection = (x * dx + y * dy) / squared
        fraction = min(1.0, max(0.0, projection))
        distance = math.hypot(x - fraction * dx, y - fraction * dy)
        if distance < nearest:
            nearest = distance
            inside = (i > 0 or projection > 0) and (i < len(geometry) - 2 or projection < 1)
    return nearest if inside else math.inf


def direction(origin: Coordinate, point: Coordinate, lon_km: float) -> str:
    east = (point.lon - origin.lon) * lon_km
    north = (point.lat - origin.lat) * 111
    if abs(east) > abs(north):
        return "на восток" if east > 0 else "на запад"
    return "на север" if north > 0 else "на юг"


async def find_stop(
    tag: str,
    start: Coordinate,
    finish: Coordinate,
    used: list[Coordinate],
    search: Search,
    calculate: Calculate,
) -> Candidate:
    direct = RouteRequest(origin=start, destination=finish, snap_radius_m=75)
    baseline = await calculate(direct)
    if baseline.provider != "osrm":
        raise RouteError("waypoints_unsupported", "Для остановок нужен OSRM.", 422)
    lon_km = max(0.01, 111 * math.cos(math.radians(start.lat)))
    xs, ys = zip(*baseline.geometry.coordinates)
    bounds = format_bounds(
        min(xs) - 1 / lon_km, max(ys) + 1 / 111, max(xs) + 1 / lon_km, min(ys) - 1 / 111
    )

    def distance(a: Coordinate, b: Coordinate) -> float:
        return math.hypot((a.lon - b.lon) * lon_km, (a.lat - b.lat) * 111)

    def unused(place: Place) -> bool:
        return all(distance(other, place) >= 0.02 for other in used)

    async def via(place: Place) -> float | None:
        try:
            route = await calculate(
                RouteRequest(
                    origin=start,
                    destination=finish,
                    waypoints=[place.coordinates()],
                    snap_radius_m=75,
                )
            )
            return route.duration_s
        except RouteError as error:
            if error.code in {"no_route", "point_not_on_network"}:
                return None
            raise

    nearby = await search(tag, bounds)
    ranked = [
        (route_distance(place, baseline.geometry.coordinates, lon_km), place)
        for place in nearby
        if unused(place)
    ]
    ranked.sort(key=lambda item: item[0])
    options = [place for km, place in ranked if km <= 1][:3]
    if not options and tag == "[fuel]":
        side = direction(start, finish, lon_km)
        bounds = format_bounds(
            start.lon if side == "на восток" else min(start.lon, finish.lon) - 5 / lon_km,
            start.lat if side == "на юг" else max(start.lat, finish.lat) + 5 / 111,
            start.lon if side == "на запад" else max(start.lon, finish.lon) + 5 / lon_km,
            start.lat if side == "на север" else min(start.lat, finish.lat) - 5 / 111,
        )
        stations = await search(tag, bounds)
        forward = [p for p in stations if unused(p) and direction(start, p, lon_km) == side]
        for place in sorted(forward, key=lambda p: distance(start, p))[:3]:
            duration = await via(place)
            if duration is not None:
                return Candidate(
                    proposal=Proposal(
                        option=place,
                        direction=side,
                        extra_seconds=max(0, duration - baseline.duration_s),
                    )
                )

    checked = []
    for place in options:
        duration = await via(place)
        if duration is not None:
            checked.append((duration, place))
    if not checked:
        return Candidate(notice="По пути подходящих мест не найдено. Укажите остановку вручную.")
    checked.sort(key=lambda item: item[0])
    detour = checked[0][0] - baseline.duration_s
    if detour <= max(180, min(480, baseline.duration_s * 0.4)):
        selected = Candidate.selected(checked[0][1])
        selected.comparison = StopComparison(
            extra_seconds=round(detour, 1), checked=len(checked), method="fastest_checked"
        )
        return selected
    return Candidate(
        options=[place for _, place in checked],
        notice="Для остановки нужен объезд. Уточните место.",
    )

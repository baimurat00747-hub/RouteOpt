import asyncio
from urllib.parse import urlsplit

import httpx

from app.routing.graph import Point
from app.routing.route_planner import RouteError


class OSRMClient:
    def __init__(
        self,
        base_url: str,
        timeout: float = 10.0,
        max_snap_distance_m: float = 50.0,
    ):
        self.base_url = base_url.rstrip("/")
        self.timeout = timeout
        self.max_snap_distance_m = max_snap_distance_m
        self._public_demo = urlsplit(self.base_url).hostname == "router.project-osrm.org"
        self._request_lock = asyncio.Lock()
        self._next_request = 0.0

    async def _wait_for_demo_slot(self) -> None:
        loop = asyncio.get_running_loop()
        async with self._request_lock:
            delay = self._next_request - loop.time()
            if delay > 0:
                await asyncio.sleep(delay)
            self._next_request = loop.time() + 1.0

    async def route(
        self,
        origin: Point,
        destination: Point,
        waypoints: tuple[Point, ...] = (),
        *,
        snap_radius_m: float | None = None,
    ) -> dict:
        points = (origin, *waypoints, destination)
        coordinates = ";".join(f"{point.lon},{point.lat}" for point in points)

        url = (
            f"{self.base_url}/route/v1/driving/"
            f"{coordinates}"
        )

        radius = snap_radius_m if snap_radius_m is not None else self.max_snap_distance_m
        params = {
            "overview": "full",
            "geometries": "geojson",
            "steps": "true",
            "alternatives": "true",
            "annotations": "duration",
            "radiuses": ";".join([str(radius)] * len(points)),
        }

        if self._public_demo:
            await self._wait_for_demo_slot()

        try:
            async with httpx.AsyncClient(
                timeout=self.timeout
            ) as client:
                response = await client.get(
                    url, params=params
                )

        except httpx.TimeoutException as exc:
            raise RouteError(
                "routing_timeout",
                "Routing provider timeout",
                504,
            ) from exc

        except httpx.RequestError as exc:
            raise RouteError(
                "routing_unavailable",
                "Routing provider unavailable",
                503,
            ) from exc

        try:
            data = response.json()
            code = data.get("code")
        except (ValueError, AttributeError) as exc:
            raise RouteError(
                "routing_provider_error",
                "Invalid provider response",
                502,
            ) from exc

        if code == "NoRoute":
            raise RouteError(
                "no_route",
                "No route found",
                404,
            )

        if code == "NoSegment":
            raise RouteError(
                "point_not_on_network",
                "Point is outside routing network",
                422,
            )

        if response.is_error or code != "Ok":
            raise RouteError(
                "routing_provider_error",
                "Routing provider returned an error",
                502,
            )

        if not data.get("routes"):
            raise RouteError(
                "routing_provider_error",
                "Missing route in provider response",
                502,
            )

        return data
import asyncio
import re

import httpx

from app.routing.route_planner import RouteError

POI_TAG_RE = re.compile(r"^\[[a-z_]+\]$")
ALMATY_VIEWBOX = "76.75,43.38,77.12,43.14"


class GeocodingClient:
    BASE_URL = "https://nominatim.openstreetmap.org"

    def __init__(self):
        self._lock = asyncio.Lock()
        self._next_search = 0.0

    async def _wait_for_slot(self):
        loop = asyncio.get_running_loop()
        async with self._lock:
            delay = self._next_search - loop.time()
            if delay > 0:
                await asyncio.sleep(delay)
            self._next_search = loop.time() + 1.0

    async def search(
        self,
        query: str,
        viewbox: str | None = None,
    ) -> list[dict]:
        cleaned = query.strip()
        is_poi_tag = bool(POI_TAG_RE.match(cleaned))

        if is_poi_tag:
            params: dict[str, str | int] = {
                "q": cleaned,
                "format": "jsonv2",
                "limit": 15,
                "viewbox": viewbox or ALMATY_VIEWBOX,
                "bounded": 1,
                "countrycodes": "kz",
                "accept-language": "ru",
            }
        else:
            params = {
                "q": f"{cleaned}, Алматы, Казахстан",
                "format": "jsonv2",
                "limit": 5,
                "countrycodes": "kz",
                "accept-language": "ru",
            }
            if viewbox:
                params["viewbox"] = viewbox

        async with httpx.AsyncClient(
            timeout=10,
            headers={
                "User-Agent": "RouteOpt/0.1 (local development)"
            },
        ) as client:
            try:
                await self._wait_for_slot()
                response = await client.get(
                    f"{self.BASE_URL}/search",
                    params=params,
                )
                response.raise_for_status()

                return [
                    {
                        "id": str(item["place_id"]),
                        "name": item["display_name"],
                        "lat": float(item["lat"]),
                        "lon": float(item["lon"]),
                    }
                    for item in response.json()
                ]

            except (httpx.HTTPError, ValueError, KeyError) as exc:
                raise RouteError(
                    "geocoding_unavailable",
                    "Address search unavailable",
                    502,
                ) from exc

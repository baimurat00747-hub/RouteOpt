import asyncio
from unittest.mock import AsyncMock, patch

import httpx

from app.ai.navigation import navigation_facts
from app.ai.schemas import RouteContext
from app.api.routes.routing import build_osrm_route
from app.clients.osrm import OSRMClient
from app.schemas.routing import RouteRequest, RouteResponse


def test_osrm_guidance_and_alternative_survive_trip_serialization():
    start = {"lon": 76.95, "lat": 43.25}
    end = {"lon": 76.96, "lat": 43.22}
    origin, destination = [76.95, 43.25], [76.96, 43.22]
    waypoints = [
        {"location": origin, "name": "А", "distance": 3},
        {"location": destination, "name": "Б", "distance": 10},
    ]
    route = {
        "geometry": {"coordinates": [origin, destination]},
        "distance": 1200,
        "duration": 150,
        "legs": [
            {
                "distance": 1200,
                "duration": 150,
                "summary": "Абая, Достык",
                "annotation": {"duration": [20, 110]},
                "steps": [
                    {
                        "name": "Абая",
                        "distance": 300,
                        "duration": 40,
                        "maneuver": {"type": "depart", "location": origin},
                    },
                    {
                        "name": "Достык",
                        "distance": 900,
                        "duration": 110,
                        "maneuver": {"type": "roundabout", "exit": 2, "location": [76.956, 43.23]},
                        "intersections": [
                            {
                                "location": [76.956, 43.23],
                                "lanes": [
                                    {"indications": ["left"], "valid": False},
                                    {"indications": ["straight"], "valid": True},
                                ],
                            }
                        ],
                    },
                ],
            }
        ],
    }
    raw = {
        "code": "Ok",
        "data_version": "2026-12-01T00:00:00Z",
        "waypoints": waypoints,
        "routes": [
            route,
            {"distance": 1600, "duration": 170, "legs": [{"summary": "Альтернатива"}]},
        ],
    }
    provider = OSRMClient("http://osrm")
    get = AsyncMock(return_value=httpx.Response(200, json=raw))
    with patch("httpx.AsyncClient.get", new=get):
        result = asyncio.run(
            build_osrm_route(provider, RouteRequest(origin=start, destination=end))
        )
    params = get.await_args.kwargs["params"]
    assert params["steps"] == "true" and params["annotations"] == "duration"
    assert params["alternatives"] == "true"
    saved = RouteResponse.model_validate(result.model_dump(mode="json"))
    assert saved.legs[0].segment_duration_s == 130
    step = saved.legs[0].steps[1]
    assert step.offset_m == 300 and step.exit_number == 2
    assert step.instruction.endswith("№2")
    assert step.lane_groups[0].lanes[1].valid
    assert saved.snapped_destination.street == "Б"
    assert saved.alternatives[0].duration_s == 170
    assert saved.data_version == raw["data_version"]
    old = result.model_dump(exclude={"legs", "alternatives", "snapped_stops", "data_version"})
    assert not RouteResponse.model_validate(old).legs


def test_route_context_separates_legs_and_does_not_pass_coordinates():
    route = RouteContext.model_validate(
        {
            "provider": "osrm",
            "distance_m": 7000,
            "duration_s": 900,
            "labels": ["43.24567, 76.95674", "Helios", "Магазин", "Финиш"],
            "legs": [
                {"distance_m": 2400, "duration_s": 300, "summary": "А"},
                {
                    "distance_m": 1500,
                    "duration_s": 180,
                    "summary": "Б",
                    "maneuvers": [
                        {
                            "instruction": "Поверните направо",
                            "street": "Абая",
                            "offset_m": 250,
                            "lanes_from_left": [2, 3],
                        }
                    ],
                },
                {"distance_m": 3100, "duration_s": 420, "summary": "В"},
            ],
            "stop_comparisons": [
                {"index": 1, "checked": 3, "extra_seconds": 120, "method": "fastest_checked"}
            ],
        }
    )
    facts = navigation_facts(route, "Сколько ехать от Helios до магазина?")
    assert facts["legs"][1]["duration_min"] == 3
    assert facts["legs"][1]["maneuvers"][0]["street"] == "Абая"
    assert facts["stop_comparisons"][0]["extra_minutes"] == 2
    assert "43.24567" not in str(facts)

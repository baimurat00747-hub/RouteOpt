import re

from app.ai.schemas import RouteContext

COORDINATES = re.compile(r"[-+]?\d{1,3}\.\d+\s*[,; ]\s*[-+]?\d{1,3}\.\d+")


def navigation_facts(route: RouteContext, question: str) -> dict:
    labels = ["" if COORDINATES.search(name) else name for name in route.labels]
    if len(labels) != len(route.legs) + 1:
        labels = [f"Точка {i + 1}" for i in range(len(route.legs) + 1)]
    labels = [name or f"Точка {i + 1}" for i, name in enumerate(labels)]
    focus = 0
    for i, label in enumerate(labels[:-1]):
        if label.split(" [", 1)[0].casefold() in question.casefold():
            focus = i
            break
    legs = []
    for i, leg in enumerate(route.legs):
        legs.append(
            {
                "from": labels[i],
                "to": labels[i + 1],
                "distance_km": round(leg.distance_m / 1000, 2),
                "duration_min": round(leg.duration_s / 60, 1),
                "summary": leg.summary[:100],
            }
        )
    if legs:
        maneuvers = []
        for step in route.legs[focus].maneuvers[:8]:
            item = step.model_dump()
            item["street"] = step.street[:80]
            if not step.lanes_from_left:
                item.pop("lanes_from_left")
            maneuvers.append(item)
        legs[focus]["maneuvers"] = maneuvers
    return {
        "provider": route.provider,
        "distance_m": route.distance_m,
        "duration_s": route.duration_s,
        "legs": legs,
        "stop_comparisons": [
            {
                "stop": labels[record.index],
                "checked": record.checked,
                "extra_minutes": round(record.extra_seconds / 60, 1),
                "selection": record.method,
            }
            for record in route.stop_comparisons
            if record.index < len(labels) - 1
        ],
        "alternatives": [
            {
                "summary": alt.summary[:100],
                "duration_min": round(alt.duration_s / 60, 1),
                "distance_km": round(alt.distance_m / 1000, 2),
            }
            for alt in route.alternatives
        ],
    }

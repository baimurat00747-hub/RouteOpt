from app.schemas.routing import Alternative, LaneGroup, RouteLeg, RouteStep

DIRECTIONS = {
    "left": "налево",
    "right": "направо",
    "slight left": "плавно налево",
    "slight right": "плавно направо",
    "sharp left": "резко налево",
    "sharp right": "резко направо",
    "straight": "прямо",
}


def instruction(maneuver: dict) -> str:
    kind = maneuver["type"]
    modifier = maneuver.get("modifier")
    direction = DIRECTIONS.get(modifier, "")
    if kind == "depart":
        return "Начните движение"
    if kind == "arrive":
        return "Прибытие"
    if kind in {"roundabout", "rotary"}:
        number = maneuver.get("exit")
        return f"На круге выберите съезд №{number}" if number else "Въезжайте на круг"
    if kind in {"exit roundabout", "exit rotary"}:
        return "Съезжайте с круга"
    if modifier == "uturn":
        return "Развернитесь"
    if kind == "new name":
        return "Продолжайте движение"
    if kind == "fork":
        return {"left": "На развилке держитесь левее", "right": "На развилке держитесь правее"}.get(
            (modifier or "").split(" ")[-1], "На развилке продолжайте прямо"
        )
    if kind in {"on ramp", "off ramp"}:
        return f"На съезде двигайтесь {direction}".strip()
    if kind == "merge":
        return "Перестройтесь для слияния с потоком"
    if not direction or modifier == "straight":
        return "Продолжайте движение прямо" if direction else "Продолжайте движение"
    return f"Поверните {direction}"


def parse_leg(leg: dict) -> RouteLeg:
    steps = []
    offset = 0.0
    for step in leg.get("steps", []):
        maneuver = step["maneuver"]
        lanes = [
            LaneGroup(
                location=item["location"],
                at_maneuver=index == 0,
                lanes=[
                    {"valid": lane["valid"], "indications": lane["indications"]}
                    for lane in item["lanes"]
                ],
            )
            for index, item in enumerate(step.get("intersections", []))
            if item.get("lanes")
        ]
        steps.append(
            RouteStep(
                kind=maneuver["type"],
                modifier=maneuver.get("modifier"),
                instruction=instruction(maneuver),
                street=step.get("name") or step.get("ref") or "",
                distance_m=step["distance"],
                duration_s=step["duration"],
                offset_m=round(offset, 1),
                location=maneuver["location"],
                bearing_before=maneuver.get("bearing_before"),
                bearing_after=maneuver.get("bearing_after"),
                exit_number=maneuver.get("exit"),
                destinations=step.get("destinations"),
                exits=step.get("exits"),
                lane_groups=lanes,
            )
        )
        offset += step["distance"]
    times = leg.get("annotation", {}).get("duration", [])
    return RouteLeg(
        summary=leg.get("summary", ""),
        distance_m=leg["distance"],
        duration_s=leg["duration"],
        segment_duration_s=round(sum(times), 1) if times and None not in times else None,
        steps=steps,
    )


def alternatives(routes: list[dict]) -> list[Alternative]:
    return [
        Alternative(
            distance_m=route["distance"],
            duration_s=route["duration"],
            summary=" → ".join(
                leg["summary"] for leg in route.get("legs", []) if leg.get("summary")
            ),
        )
        for route in routes[1:]
    ]

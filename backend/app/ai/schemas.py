from typing import Annotated, Literal

from pydantic import Field, StringConstraints

from app.schemas.routing import Alternative, Contract

PlaceName = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)]


class ManeuverContext(Contract):
    instruction: str = Field(max_length=160)
    street: str = Field(max_length=180)
    offset_m: float = Field(ge=0)
    lanes_from_left: list[int] = Field(default_factory=list, max_length=32)


class LegContext(Contract):
    summary: str = Field(max_length=180)
    distance_m: float = Field(ge=0)
    duration_s: float = Field(ge=0)
    maneuvers: list[ManeuverContext] = Field(default_factory=list, max_length=12)


class SelectedStop(Contract):
    index: int = Field(ge=1, le=8)
    checked: int = Field(ge=1, le=3)
    extra_seconds: float
    method: Literal["fastest_checked", "confirmed_fuel"]


class RouteContext(Contract):
    stop_comparisons: list[SelectedStop] = Field(default_factory=list, max_length=8)
    provider: Literal["osrm", "local_graph"]
    labels: list[Annotated[str, StringConstraints(max_length=80)]] = Field(
        default_factory=list, max_length=10
    )
    legs: list[LegContext] = Field(default_factory=list, max_length=9)
    alternatives: list[Alternative] = Field(default_factory=list, max_length=3)
    distance_m: float = Field(ge=0)
    duration_s: float = Field(ge=0)


class AssistantRequest(Contract):
    question: str = Field(min_length=1, max_length=1000)
    route: RouteContext | None = None
    has_location: bool = False


class AssistantResponse(Contract):
    answer: str
    model: str


class AssistantText(Contract):
    tool: Annotated[str, StringConstraints(min_length=1, max_length=80)] = "answer"
    answer: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]


class DraftRequest(Contract):
    text: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=1000)]


class RouteDraft(Contract):
    origin: PlaceName | None
    use_location: bool
    stops: list[PlaceName] = Field(max_length=8)
    destination: PlaceName | None


class PlaceSelectionRequest(Contract):
    query: PlaceName
    candidates: list[Annotated[str, StringConstraints(min_length=1, max_length=500)]] = Field(
        min_length=2, max_length=15
    )


class PlaceSelection(Contract):
    index: int | None
    confidence: Literal["high", "low"]


class ModelPlaceSelection(Contract):
    choice: str | None
    confidence: Literal["high", "low"]


class AdminChoice(Contract):
    tool: str = Field(min_length=1, max_length=80)

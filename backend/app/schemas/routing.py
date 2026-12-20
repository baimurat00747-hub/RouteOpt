"""Version 1 geographic API and graph snapshot contracts."""

from typing import Literal

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field, model_validator


class Contract(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)


class Coordinate(Contract):
    lat: float = Field(ge=-90, le=90, strict=True)
    lon: float = Field(ge=-180, le=180, strict=True)


class RouteRequest(Contract):
    origin: Coordinate
    destination: Coordinate
    waypoints: list[Coordinate] = Field(default_factory=list, max_length=8)
    strategy: Literal["static_fastest"] = "static_fastest"
    snap_radius_m: float | None = Field(default=None, gt=0, le=200, strict=True)

    @model_validator(mode="after")
    def distinct_points(self):
        points = [self.origin, *self.waypoints, self.destination]
        if any(a == b for a, b in zip(points, points[1:], strict=False)):
            raise ValueError("Consecutive route points must differ")
        return self


class LineString(Contract):
    type: Literal["LineString"] = "LineString"
    coordinates: list[tuple[float, float]] = Field(min_length=2)


class Lane(Contract):
    valid: bool
    indications: list[str]


class LaneGroup(Contract):
    location: tuple[float, float]
    at_maneuver: bool
    lanes: list[Lane]


class RouteStep(Contract):
    kind: str
    modifier: str | None = None
    instruction: str
    street: str
    distance_m: float = Field(ge=0)
    duration_s: float = Field(ge=0)
    offset_m: float = Field(ge=0)
    location: tuple[float, float]
    bearing_before: int | None = None
    bearing_after: int | None = None
    exit_number: int | None = None
    destinations: str | None = None
    exits: str | None = None
    lane_groups: list[LaneGroup] = Field(default_factory=list)


class Alternative(Contract):
    summary: str
    distance_m: float = Field(ge=0)
    duration_s: float = Field(ge=0)


class RouteLeg(Alternative):
    segment_duration_s: float | None = Field(default=None, ge=0)
    steps: list[RouteStep] = Field(default_factory=list)


class SnappedPoint(Contract):
    street: str = ""
    location: Coordinate
    distance_m: float


class RouteResponse(Contract):
    api_version: Literal[1] = 1
    provider: Literal["local_graph", "osrm"] = "local_graph"
    strategy: Literal["static_fastest"] = "static_fastest"

    graph_version: str | None = None
    graph_source: Literal["osm", "fixture"] | None = None
    graph_source_timestamp: AwareDatetime | None = None
    graph_attribution: str

    generated_at: AwareDatetime
    geometry: LineString
    distance_m: float
    duration_s: float

    duration_basis: Literal[
        "static_profile",
        "provider_estimate",
    ] = "static_profile"

    edge_ids: list[str] = Field(default_factory=list)

    legs: list[RouteLeg] = Field(default_factory=list)
    alternatives: list[Alternative] = Field(default_factory=list)
    snapped_stops: list[SnappedPoint] = Field(default_factory=list)
    data_version: str | None = None
    snapped_origin: SnappedPoint
    snapped_destination: SnappedPoint
    waypoints: list[Coordinate] | None = Field(default=None, exclude_if=lambda value: value is None)

    traffic_status: Literal["not_connected"] = "not_connected"
    forecast_status: Literal["not_requested"] = "not_requested"

    warnings: list[str]

    @model_validator(mode="after")
    def validate_provider_metadata(self):
        if self.provider == "local_graph":
            if (
                self.graph_version is None
                or self.graph_source is None
                or self.graph_source_timestamp is None
            ):
                raise ValueError("Local graph metadata is required")

            if self.duration_basis != "static_profile":
                raise ValueError("Invalid local duration basis")

        elif self.provider == "osrm":
            if self.duration_basis != "provider_estimate":
                raise ValueError("Invalid OSRM duration basis")

        return self


class ErrorDetail(Contract):
    code: str
    message: str


class ErrorResponse(Contract):
    api_version: Literal[1] = 1
    error: ErrorDetail


class SnapshotNode(Coordinate):
    id: str = Field(min_length=1)


class SnapshotEdge(Contract):
    id: str = Field(min_length=1)
    source: str
    target: str
    duration_s: float = Field(gt=0, strict=True)
    source_way_id: str = Field(min_length=1)


class SnapshotTurn(Contract):
    incoming: str
    outgoing: str
    kind: Literal["no", "only"]


class GraphSnapshot(Contract):
    schema_version: Literal[1] = 1
    version: str = Field(min_length=1)
    source: Literal["osm", "fixture"]
    source_timestamp: AwareDatetime

    validation_status: Literal["candidate", "validated"]
    attribution: str = Field(min_length=1)
    nodes: list[SnapshotNode] = Field(min_length=2)
    edges: list[SnapshotEdge] = Field(min_length=1)
    turns: list[SnapshotTurn] = Field(default_factory=list)

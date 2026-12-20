"""Nearby geometric junctions, oriented by the shortest mapped approach."""

from typing import Literal

from pydantic import Field

from app.schemas.routing import Contract, Coordinate, LineString


class IntersectionRequest(Contract):
    origin: Coordinate
    heading_deg: float | None = Field(default=None, ge=0, lt=360, strict=True)
    radius_m: float = Field(default=250.0, ge=200, le=300, strict=True)


class Branch(Contract):
    bearing_deg: float
    relative_bearing_deg: float | None
    name: str


class Approach(Contract):
    distance_m: float
    heading_deg: float
    incoming_edge_id: str
    geometry: LineString


class Sign(Contract):
    code: str
    label: str
    location: Coordinate
    evidence: Literal["osm_unverified"] = "osm_unverified"


class Intersection(Contract):
    id: str
    location: Coordinate
    straight_distance_m: float
    street_names: list[str]
    branches: list[Branch]
    approach: Approach | None
    signs: list[Sign]
    signs_status: Literal["incomplete"] = "incomplete"


class IntersectionResponse(Contract):
    api_version: Literal[1] = 1
    origin: Coordinate
    heading_deg: float | None
    radius_m: float
    graph_version: str
    attribution: str
    coverage: Literal["partial"] = "partial"
    intersections: list[Intersection]
    warnings: list[str]

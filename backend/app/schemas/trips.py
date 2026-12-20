from typing import Annotated

from pydantic import BaseModel, AwareDatetime, Field, ConfigDict


class GPSPointCreate(BaseModel):
    model_config = ConfigDict(
        extra="forbid",
        allow_inf_nan=False,
    )

    latitude: float = Field(ge=-90, le=90)
    longitude: float = Field(ge=-180, le=180)

    accuracy_m: float = Field(ge=0)

    speed_mps: float | None = Field(
        default=None,
        ge=0,
    )

    heading: float | None = Field(
        default=None,
        ge=0,
        lt=360,
    )

    recorded_at: AwareDatetime


class GPSBatchRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    points: Annotated[
        list[GPSPointCreate],
        Field(min_length=1, max_length=500),
    ]


class GPSBatchResponse(BaseModel):
    received: int
    inserted: int
    duplicates: int


class GPSPointResponse(GPSPointCreate):
    model_config = ConfigDict(
        from_attributes=True,
        allow_inf_nan=False,
    )

    id: int
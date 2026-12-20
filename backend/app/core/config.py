from pathlib import Path

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    pilot_osm_path: Path | None = None
    graph_path: Path | None = None
    intersection_graph_path: Path | None = None
    intersection_audit_path: Path | None = None
    intersection_source_path: Path | None = None
    max_snap_distance_m: float = Field(default=50.0, gt=0, le=200, allow_inf_nan=False)
    database_url: str | None = None
    ollama_base_url: str | None = None
    ollama_model: str = "qwen3:4b"
    routing_engine: str = "local_graph"
    routing_engine_url: str | None = None
    traffic_api_provider: str | None = None
    traffic_api_key: str | None = Field(default=None, repr=False)
    ml_service_url: str | None = None
    jwt_secret_key: str | None = Field(
        default=None,
        repr=False,
    )

    jwt_access_token_expire_minutes: int = Field(
        default=15,
        gt=0,
    )

    jwt_refresh_token_expire_days: int = Field(
        default=7,
        gt=0,
    )

    auth_cookie_secure: bool = True



settings = Settings()

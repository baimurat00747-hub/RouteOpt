from collections import deque
from datetime import UTC, datetime
from uuid import uuid4

from fastapi import Request
from fastapi.responses import JSONResponse

from app.db.models import User

from app.routing.route_planner import RouteError


class Diagnostics:
    def __init__(self) -> None:
        self.errors: deque[dict] = deque(maxlen=500)
        self.providers: dict[str, dict] = {}
        self.gps_accepted = 0
        self.gps_errors = 0
        self.gps_updated_at: str | None = None

    def record(self, request: Request, status: int, request_id: str) -> None:
        route = getattr(request.scope.get("route"), "path", "")
        if route.startswith("/api/v1/admin"):
            return
        now = datetime.now(UTC).isoformat()
        component = "api"
        if request.method == "POST" and route == "/api/v1/trips/{trip_id}/points":
            component = "gps"
            if status < 400:
                self.gps_accepted += 1
            else:
                self.gps_errors += 1
            self.gps_updated_at = now
        elif route in {"/route", "/api/v1/routes"}:
            component = "routing"
        elif route.startswith("/api/v1/geocoding/"):
            component = "geocoding"
        elif route.startswith("/api/v1/trips"):
            component = "trips"
        if component in {"routing", "geocoding"}:
            self.providers[component] = {
                "status": "ok" if status < 400 else "error",
                "checked_at": now,
                "http_status": status,
            }
        if status >= 400:
            self.errors.appendleft({
                "time": now,
                "component": component,
                "code": getattr(request.state, "error_code", f"http_{status}"),
                "request_id": request_id,
                "status": status,
            })


async def observe_request(request: Request, call_next):
    request_id = uuid4().hex
    request.state.request_id = request_id
    diagnostics: Diagnostics = request.app.state.diagnostics
    try:
        response = await call_next(request)
    except Exception:
        response = JSONResponse(
            status_code=500,
            content={"api_version": 1, "error": {
                "code": "internal_error", "message": "Internal server error",
            }},
        )
        request.state.error_code = "internal_error"
    diagnostics.record(request, response.status_code, request_id)
    response.headers["X-Request-ID"] = request_id
    return response


def require_admin(user: User) -> None:
    if not user.is_admin:
        raise RouteError("admin_required", "Administrator access required", 403)

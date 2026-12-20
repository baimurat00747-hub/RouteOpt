from typing import Annotated

import jwt

from fastapi import Depends, Request
from fastapi.security import (
    HTTPBearer,
    HTTPAuthorizationCredentials,
)

from sqlalchemy.ext.asyncio import AsyncSession

from app.core.security import decode_access_token
from app.db.models import User
from app.db.session import trip_session
from app.routing.route_planner import RouteError
from app.services.auth import require_secret


bearer_scheme = HTTPBearer(
    auto_error=False,
)

DatabaseSession = Annotated[
    AsyncSession,
    Depends(trip_session),
]


async def get_current_user(
    request: Request,
    session: DatabaseSession,
    credentials: Annotated[
        HTTPAuthorizationCredentials | None,
        Depends(bearer_scheme),
    ],
) -> User:

    if credentials is None:
        raise RouteError(
            "authentication_required",
            "Authentication required",
            401,
        )

    settings = request.app.state.settings
    secret = require_secret(settings)

    try:
        user_id = decode_access_token(
            credentials.credentials,
            secret,
        )

    except jwt.InvalidTokenError as exc:
        raise RouteError(
            "invalid_access_token",
            "Invalid or expired access token",
            401,
        ) from exc

    user = await session.get(User, user_id)

    if user is None or not user.is_active:
        raise RouteError(
            "invalid_user",
            "User is unavailable",
            401,
        )

    return user


CurrentUser = Annotated[
    User,
    Depends(get_current_user),
]
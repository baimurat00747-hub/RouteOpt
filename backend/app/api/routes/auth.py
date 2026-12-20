from typing import Annotated

from fastapi import (
    APIRouter,
    Cookie,
    Depends,
    Header,
    Request,
    Response,
)
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.dependencies.auth import CurrentUser
from app.core.config import Settings
from app.db.session import trip_session
from app.routing.route_planner import RouteError
from app.schemas.auth import (
    LoginRequest,
    PasswordChangeRequest,
    ProfileUpdateRequest,
    RegisterRequest,
    TokenResponse,
    UserResponse,
)
from app.services.auth import (
    change_user_password,
    login_user,
    logout_user,
    refresh_tokens,
    register_user,
    require_secret,
    update_user_profile,
    user_snapshot,
)

router = APIRouter(
    prefix="/api/v1/auth",
    tags=["Authentication"],
)

DatabaseSession = Annotated[
    AsyncSession,
    Depends(trip_session),
]

COOKIE_NAME = "refresh_token"
COOKIE_PATH = "/api/v1/auth"


def set_refresh_cookie(
    response: Response,
    token: str,
    settings: Settings,
) -> None:

    response.set_cookie(
        key=COOKIE_NAME,
        value=token,
        httponly=True,
        secure=settings.auth_cookie_secure,
        samesite="strict",
        max_age=(
            settings.jwt_refresh_token_expire_days
            * 86400
        ),
        path=COOKIE_PATH,
    )


def require_browser_header(
    x_routeopt_client: Annotated[
        str | None, Header()
    ] = None,
) -> None:

    if x_routeopt_client != "web":
        raise RouteError(
            "invalid_client",
            "Client header is required",
            403,
        )


@router.post(
    "/register",
    status_code=201,
    response_model=UserResponse,
)
async def register(
    body: RegisterRequest,
    request: Request,
    session: DatabaseSession,
) -> UserResponse:

    require_secret(request.app.state.settings)

    return await register_user(
        session,
        body,
    )


@router.post(
    "/login",
    response_model=TokenResponse,
    dependencies=[Depends(require_browser_header)],
)
async def login(
    body: LoginRequest,
    request: Request,
    response: Response,
    session: DatabaseSession,
) -> TokenResponse:

    settings = request.app.state.settings

    tokens, refresh_token = await login_user(
        session,
        body,
        settings,
    )

    set_refresh_cookie(
        response,
        refresh_token,
        settings,
    )

    response.headers["Cache-Control"] = "no-store"

    return tokens


@router.post(
    "/refresh",
    response_model=TokenResponse,
    dependencies=[Depends(require_browser_header)],
)
async def refresh(
    request: Request,
    response: Response,
    session: DatabaseSession,
    refresh_token: Annotated[
        str | None, Cookie()
    ] = None,
) -> TokenResponse:

    if not refresh_token:
        raise RouteError(
            "refresh_token_required",
            "Refresh token is required",
            401,
        )

    settings = request.app.state.settings

    tokens, new_refresh_token = await refresh_tokens(
        session,
        refresh_token,
        settings,
    )

    set_refresh_cookie(
        response,
        new_refresh_token,
        settings,
    )

    response.headers["Cache-Control"] = "no-store"

    return tokens


@router.post(
    "/logout",
    status_code=204,
    dependencies=[Depends(require_browser_header)],
)
async def logout(
    request: Request,
    session: DatabaseSession,
    refresh_token: Annotated[
        str | None, Cookie()
    ] = None,
) -> Response:

    settings = request.app.state.settings

    if refresh_token:
        await logout_user(
            session,
            refresh_token,
        )

    response = Response(status_code=204)

    response.delete_cookie(
        key=COOKIE_NAME,
        path=COOKIE_PATH,
        secure=settings.auth_cookie_secure,
        httponly=True,
        samesite="strict",
    )

    return response


@router.get(
    "/me",
    response_model=UserResponse,
)
async def me(
    current_user: CurrentUser,
) -> UserResponse:

    return user_snapshot(current_user)


@router.patch(
    "/me",
    response_model=UserResponse,
)
async def update_me(
    body: ProfileUpdateRequest,
    current_user: CurrentUser,
    session: DatabaseSession,
) -> UserResponse:

    return await update_user_profile(
        session,
        current_user,
        body,
    )


@router.post(
    "/password",
    status_code=204,
)
async def update_password(
    body: PasswordChangeRequest,
    current_user: CurrentUser,
    session: DatabaseSession,
    refresh_token: Annotated[
        str | None, Cookie()
    ] = None,
) -> Response:

    await change_user_password(
        session,
        current_user,
        body,
        current_refresh_token=refresh_token,
    )

    return Response(status_code=204)
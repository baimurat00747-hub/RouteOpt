from datetime import UTC, datetime, timedelta

from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.concurrency import run_in_threadpool

from app.core.config import Settings
from app.core.security import (
    create_access_token,
    create_refresh_token,
    hash_password,
    hash_refresh_token,
    verify_password,
)
from app.db.models import RefreshSession, User
from app.routing.route_planner import RouteError
from app.schemas.auth import (
    LoginRequest,
    PasswordChangeRequest,
    ProfileUpdateRequest,
    RegisterRequest,
    TokenResponse,
    UserResponse,
)


def require_secret(settings: Settings) -> str:
    secret = settings.jwt_secret_key

    if not secret or len(secret.encode()) < 32:
        raise RouteError(
            "auth_unavailable",
            "Authentication is not configured",
            503,
        )

    return secret


def as_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)

    return value.astimezone(UTC)


def user_snapshot(user: User) -> UserResponse:
    return UserResponse(
        id=user.id,
        email=user.email,
        full_name=user.full_name,
        is_active=user.is_active,
        is_admin=user.is_admin,
        created_at=as_utc(user.created_at),
    )


async def register_user(
    session: AsyncSession,
    body: RegisterRequest,
) -> UserResponse:

    email = str(body.email).strip().lower()
    full_name = body.full_name.strip()

    if len(full_name) < 2:
        raise RouteError(
            "invalid_name",
            "Invalid full name",
            422,
        )

    password_hash = await run_in_threadpool(
        hash_password,
        body.password,
    )

    user = User(
        email=email,
        full_name=full_name,
        password_hash=password_hash,
        is_active=True,
        created_at=datetime.now(UTC),
    )

    session.add(user)

    try:
        await session.commit()

    except IntegrityError as exc:
        await session.rollback()

        raise RouteError(
            "email_already_registered",
            "Email is already registered",
            409,
        ) from exc

    return user_snapshot(user)


async def issue_tokens(
    session: AsyncSession,
    user: User,
    settings: Settings,
) -> tuple[TokenResponse, str]:

    secret = require_secret(settings)
    now = datetime.now(UTC)

    access_token = create_access_token(
        user_id=user.id,
        secret_key=secret,
        expires_minutes=(
            settings.jwt_access_token_expire_minutes
        ),
    )

    refresh_token = create_refresh_token()

    refresh_session = RefreshSession(
        user_id=user.id,
        token_hash=hash_refresh_token(
            refresh_token
        ),
        created_at=now,
        expires_at=now + timedelta(
            days=settings.jwt_refresh_token_expire_days
        ),
    )

    session.add(refresh_session)

    response = TokenResponse(
        access_token=access_token,
        expires_in=(
            settings.jwt_access_token_expire_minutes * 60
        ),
        user=user_snapshot(user),
    )

    return response, refresh_token


async def login_user(
    session: AsyncSession,
    body: LoginRequest,
    settings: Settings,
) -> tuple[TokenResponse, str]:

    require_secret(settings)

    email = str(body.email).strip().lower()

    user = await session.scalar(
        select(User).where(User.email == email)
    )

    if user is None:


        await run_in_threadpool(
            hash_password,
            body.password,
        )

        raise RouteError(
            "invalid_credentials",
            "Invalid email or password",
            401,
        )

    valid = await run_in_threadpool(
        verify_password,
        body.password,
        user.password_hash,
    )

    if not valid or not user.is_active:
        raise RouteError(
            "invalid_credentials",
            "Invalid email or password",
            401,
        )

    response, refresh_token = await issue_tokens(
        session,
        user,
        settings,
    )

    await session.commit()

    return response, refresh_token


async def refresh_tokens(
    session: AsyncSession,
    raw_token: str,
    settings: Settings,
) -> tuple[TokenResponse, str]:

    require_secret(settings)

    token_hash = hash_refresh_token(raw_token)

    refresh_session = await session.scalar(
        select(RefreshSession)
        .where(
            RefreshSession.token_hash == token_hash
        )
        .with_for_update()
    )

    now = datetime.now(UTC)

    if (
        refresh_session is None
        or refresh_session.revoked_at is not None
        or as_utc(refresh_session.expires_at) <= now
    ):
        raise RouteError(
            "invalid_refresh_token",
            "Invalid or expired session",
            401,
        )

    user = await session.get(
        User,
        refresh_session.user_id,
    )

    if user is None or not user.is_active:
        raise RouteError(
            "invalid_refresh_token",
            "Invalid or expired session",
            401,
        )


    refresh_session.revoked_at = now


    response, new_refresh_token = await issue_tokens(
        session,
        user,
        settings,
    )

    await session.commit()

    return response, new_refresh_token


async def logout_user(
    session: AsyncSession,
    raw_token: str,
) -> None:

    refresh_session = await session.scalar(
        select(RefreshSession)
        .where(
            RefreshSession.token_hash
            == hash_refresh_token(raw_token)
        )
        .with_for_update()
    )

    if (
        refresh_session is not None
        and refresh_session.revoked_at is None
    ):
        refresh_session.revoked_at = datetime.now(UTC)

    await session.commit()


async def update_user_profile(
    session: AsyncSession,
    user: User,
    body: ProfileUpdateRequest,
) -> UserResponse:

    if body.full_name is None and body.email is None:
        raise RouteError(
            "invalid_request",
            "At least one field must be provided",
            422,
        )

    if body.full_name is not None:
        full_name = body.full_name.strip()
        if len(full_name) < 2:
            raise RouteError(
                "invalid_name",
                "Invalid full name",
                422,
            )
        user.full_name = full_name

    if body.email is not None:
        email = str(body.email).strip().lower()
        if email != user.email:
            if not body.current_password:
                raise RouteError(
                    "password_required",
                    "Current password is required to change email",
                    422,
                )

            valid = await run_in_threadpool(
                verify_password,
                body.current_password,
                user.password_hash,
            )
            if not valid:
                raise RouteError(
                    "invalid_credentials",
                    "Current password is incorrect",
                    401,
                )

            user.email = email

    try:
        await session.commit()
    except IntegrityError as exc:
        await session.rollback()
        raise RouteError(
            "email_already_registered",
            "Email is already registered",
            409,
        ) from exc

    await session.refresh(user)
    return user_snapshot(user)


async def change_user_password(
    session: AsyncSession,
    user: User,
    body: PasswordChangeRequest,
    current_refresh_token: str | None = None,
) -> None:

    valid = await run_in_threadpool(
        verify_password,
        body.current_password,
        user.password_hash,
    )
    if not valid:
        raise RouteError(
            "invalid_credentials",
            "Current password is incorrect",
            401,
        )

    user.password_hash = await run_in_threadpool(
        hash_password,
        body.new_password,
    )

    now = datetime.now(UTC)
    stmt = (
        update(RefreshSession)
        .where(
            RefreshSession.user_id == user.id,
            RefreshSession.revoked_at.is_(None),
        )
        .values(revoked_at=now)
    )
    if current_refresh_token:
        stmt = stmt.where(
            RefreshSession.token_hash
            != hash_refresh_token(current_refresh_token),
        )

    await session.execute(stmt)
    await session.commit()
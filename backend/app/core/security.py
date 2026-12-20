import hashlib
import secrets

from datetime import UTC, datetime, timedelta
from uuid import UUID, uuid4

import jwt

from pwdlib import PasswordHash
from pwdlib.hashers.argon2 import Argon2Hasher


password_hasher = PasswordHash(
    (Argon2Hasher(),)
)

ALGORITHM = "HS256"


def hash_password(password: str) -> str:
    return password_hasher.hash(password)


def verify_password(
    password: str,
    password_hash: str,
) -> bool:
    return password_hasher.verify(
        password,
        password_hash,
    )


def create_access_token(
    user_id: UUID,
    secret_key: str,
    expires_minutes: int = 15,
) -> str:

    now = datetime.now(UTC)

    payload = {
        "sub": str(user_id),
        "iat": now,
        "exp": now + timedelta(
            minutes=expires_minutes,
        ),
        "jti": str(uuid4()),
        "type": "access",
        "iss": "routeopt",
        "aud": "routeopt-api",
    }

    return jwt.encode(
        payload,
        secret_key,
        algorithm=ALGORITHM,
    )


def decode_access_token(
    token: str,
    secret_key: str,
) -> UUID:

    payload = jwt.decode(
        token,
        secret_key,
        algorithms=[ALGORITHM],
        issuer="routeopt",
        audience="routeopt-api",
        options={
            "require": [
                "sub",
                "exp",
                "iat",
                "jti",
                "type",
            ],
        },
    )

    if payload["type"] != "access":
        raise jwt.InvalidTokenError(
            "Invalid token type"
        )

    try:
        return UUID(payload["sub"])
    except (ValueError, TypeError) as exc:
        raise jwt.InvalidTokenError(
            "Invalid subject"
        ) from exc


def create_refresh_token() -> str:
    return secrets.token_urlsafe(64)


def hash_refresh_token(token: str) -> str:
    return hashlib.sha256(
        token.encode("utf-8")
    ).hexdigest()
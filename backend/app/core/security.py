"""Supabase JWT verification (RSW3 Section 4.4.1, "Backend Request Verification").

The Flutter app sends `Authorization: Bearer <access_token>` on every request.
We verify the token *locally* (no network call per request):

* Asymmetric keys (ES256/RS256, default for new Supabase projects): verified
  against the project's public JWKS, cached in memory by PyJWKClient.
* Legacy HS256: verified with SUPABASE_JWT_SECRET, only if that is configured.

The verified raw token is kept so that database/storage calls are made *as the
user*, which keeps Row Level Security in force.
"""

from dataclasses import dataclass
from typing import Annotated

import jwt
from fastapi import Depends
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.core.config import Settings, get_settings
from app.core.errors import AppError, ErrorCode

_bearer = HTTPBearer(auto_error=False)
_jwks_clients: dict[str, jwt.PyJWKClient] = {}


@dataclass(frozen=True)
class CurrentUser:
    id: str
    email: str | None
    access_token: str


def _jwks_client(url: str) -> jwt.PyJWKClient:
    client = _jwks_clients.get(url)
    if client is None:
        client = jwt.PyJWKClient(url, cache_keys=True, lifespan=600)
        _jwks_clients[url] = client
    return client


def decode_supabase_token(token: str, settings: Settings) -> dict:
    unauthorized = AppError(ErrorCode.UNAUTHORIZED, 401)
    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise unauthorized from exc

    alg = header.get("alg")
    options = {"require": ["exp", "sub", "aud"]}
    common = {"audience": "authenticated", "issuer": settings.supabase_issuer, "options": options}

    try:
        if alg == "HS256":
            if not settings.supabase_jwt_secret:
                raise unauthorized
            return jwt.decode(token, settings.supabase_jwt_secret, algorithms=["HS256"], **common)
        if alg in ("ES256", "RS256"):
            signing_key = _jwks_client(settings.supabase_jwks_url).get_signing_key_from_jwt(token)
            return jwt.decode(token, signing_key.key, algorithms=[alg], **common)
    except jwt.PyJWTError as exc:
        raise unauthorized from exc
    raise unauthorized


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    settings: Annotated[Settings, Depends(get_settings)],
) -> CurrentUser:
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise AppError(ErrorCode.UNAUTHORIZED, 401)
    claims = decode_supabase_token(credentials.credentials, settings)
    if claims.get("role") != "authenticated":
        raise AppError(ErrorCode.UNAUTHORIZED, 401)
    return CurrentUser(id=claims["sub"], email=claims.get("email"), access_token=credentials.credentials)


CurrentUserDep = Annotated[CurrentUser, Depends(get_current_user)]

"""Thin async client for Supabase PostgREST + Storage.

Every request is sent with the *end user's* access token, never a service-role
key, so Postgres Row Level Security decides what the request may touch. The
backend therefore cannot read or delete another user's data even if it had a
bug (RSW3 Section 4.4.2).
"""

import logging
from typing import Any

import httpx

from app.core.config import Settings
from app.core.errors import AppError, ErrorCode

logger = logging.getLogger(__name__)

TIMEOUT = httpx.Timeout(15.0, connect=5.0)


def create_http_client() -> httpx.AsyncClient:
    return httpx.AsyncClient(timeout=TIMEOUT, limits=httpx.Limits(max_connections=20))


class SupabaseRest:
    def __init__(self, http: httpx.AsyncClient, settings: Settings, access_token: str) -> None:
        self._http = http
        self._base = settings.supabase_url
        self._bucket = settings.supabase_storage_bucket
        self._headers = {
            "apikey": settings.supabase_publishable_key,
            "Authorization": f"Bearer {access_token}",
        }

    # ------------------------------------------------------------------ core

    async def _request(self, method: str, url: str, *, error_code: ErrorCode, **kwargs: Any) -> httpx.Response:
        headers = {**self._headers, **kwargs.pop("headers", {})}
        try:
            response = await self._http.request(method, url, headers=headers, **kwargs)
        except httpx.HTTPError as exc:
            logger.warning("Supabase request failed: %s %s (%s)", method, url, exc.__class__.__name__)
            raise AppError(error_code, 502) from exc

        if response.status_code < 400:
            return response
        if response.status_code in (401, 403) and "JWT" in response.text:
            raise AppError(ErrorCode.UNAUTHORIZED, 401)
        if response.status_code in (404, 406):
            raise AppError(ErrorCode.NOT_FOUND, 404)
        logger.error("Supabase error %s on %s %s: %s", response.status_code, method, url, response.text[:500])
        raise AppError(error_code, 502)

    # -------------------------------------------------------------- database

    async def rpc(self, function: str, args: dict[str, Any]) -> Any:
        response = await self._request(
            "POST", f"{self._base}/rest/v1/rpc/{function}", json=args, error_code=ErrorCode.DATABASE_ERROR
        )
        return response.json() if response.content else None

    async def select(self, table: str, params: dict[str, str], *, single: bool = False) -> Any:
        headers = {"Accept": "application/vnd.pgrst.object+json"} if single else {}
        response = await self._request(
            "GET", f"{self._base}/rest/v1/{table}", params=params, headers=headers,
            error_code=ErrorCode.DATABASE_ERROR,
        )
        return response.json()

    async def insert(self, table: str, row: dict[str, Any]) -> dict[str, Any]:
        response = await self._request(
            "POST", f"{self._base}/rest/v1/{table}", json=row,
            headers={"Prefer": "return=representation", "Accept": "application/vnd.pgrst.object+json"},
            error_code=ErrorCode.DATABASE_ERROR,
        )
        return response.json()

    async def update(self, table: str, filters: dict[str, str], values: dict[str, Any]) -> list[dict[str, Any]]:
        response = await self._request(
            "PATCH", f"{self._base}/rest/v1/{table}", params=filters, json=values,
            headers={"Prefer": "return=representation"}, error_code=ErrorCode.DATABASE_ERROR,
        )
        return response.json()

    async def delete(self, table: str, filters: dict[str, str]) -> list[dict[str, Any]]:
        response = await self._request(
            "DELETE", f"{self._base}/rest/v1/{table}", params=filters,
            headers={"Prefer": "return=representation"}, error_code=ErrorCode.DATABASE_ERROR,
        )
        return response.json()

    async def upsert(self, table: str, row: dict[str, Any]) -> dict[str, Any]:
        response = await self._request(
            "POST", f"{self._base}/rest/v1/{table}", json=row,
            headers={"Prefer": "return=representation,resolution=merge-duplicates",
                     "Accept": "application/vnd.pgrst.object+json"},
            error_code=ErrorCode.DATABASE_ERROR,
        )
        return response.json()

    # --------------------------------------------------------------- storage
    # `bucket` defaults to the main image bucket; the avatar bucket is passed explicitly.

    async def upload(self, path: str, data: bytes, content_type: str = "image/jpeg", *,
                     bucket: str | None = None, upsert: bool = False) -> None:
        await self._request(
            "POST", f"{self._base}/storage/v1/object/{bucket or self._bucket}/{path}", content=data,
            headers={"Content-Type": content_type, "x-upsert": "true" if upsert else "false",
                     "Cache-Control": "max-age=60" if upsert else "max-age=3600"},
            error_code=ErrorCode.STORAGE_ERROR,
        )

    async def download(self, path: str, *, bucket: str | None = None) -> bytes:
        response = await self._request(
            "GET", f"{self._base}/storage/v1/object/authenticated/{bucket or self._bucket}/{path}",
            error_code=ErrorCode.STORAGE_ERROR,
        )
        return response.content

    async def signed_urls(self, paths: list[str], expires_in: int, *, bucket: str | None = None) -> dict[str, str]:
        """Return {path: absolute signed URL}. Missing files are simply left out."""
        if not paths:
            return {}
        response = await self._request(
            "POST", f"{self._base}/storage/v1/object/sign/{bucket or self._bucket}",
            json={"expiresIn": expires_in, "paths": paths}, error_code=ErrorCode.STORAGE_ERROR,
        )
        result: dict[str, str] = {}
        for item in response.json():
            signed = item.get("signedURL") or item.get("signedUrl")
            if signed and not item.get("error"):
                result[item["path"]] = f"{self._base}/storage/v1{signed}"
        return result

    async def remove(self, paths: list[str], *, bucket: str | None = None) -> None:
        """Best effort: a failed file delete must not undo a successful DB delete."""
        if not paths:
            return
        # The Storage API caps one delete call at 1000 objects.
        for start in range(0, len(paths), 1000):
            chunk = paths[start:start + 1000]
            try:
                await self._request(
                    "DELETE", f"{self._base}/storage/v1/object/{bucket or self._bucket}",
                    json={"prefixes": chunk}, error_code=ErrorCode.STORAGE_ERROR,
                )
            except AppError:
                logger.warning("Could not remove %d storage object(s); they are now orphaned", len(chunk))

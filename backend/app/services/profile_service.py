"""Profile page and account deletion."""

import asyncio
import io

from fastapi import UploadFile
from PIL import Image, ImageOps

from app.ai.image_utils import decode_image
from app.core.config import Settings
from app.core.security import CurrentUser
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import ProfileResponse
from app.services.room_service import read_upload

AVATAR_SIZE = 256
AVATAR_MAX_BYTES = 5 * 1024 * 1024


async def _response(db: SupabaseRest, settings: Settings, user: CurrentUser,
                    row: dict | None) -> ProfileResponse:
    avatar_url = None
    path = (row or {}).get("avatar_path")
    if path:
        urls = await db.signed_urls([path], settings.signed_url_ttl_seconds, bucket=settings.supabase_avatar_bucket)
        avatar_url = urls.get(path)
    return ProfileResponse(email=user.email, display_name=(row or {}).get("display_name"), avatar_url=avatar_url)


async def get(db: SupabaseRest, settings: Settings, user: CurrentUser) -> ProfileResponse:
    return await _response(db, settings, user, await repository.get_profile(db))


async def update_name(db: SupabaseRest, settings: Settings, user: CurrentUser, name: str) -> ProfileResponse:
    cleaned = name.strip() or None
    row = await repository.upsert_profile(db, user.id, {"display_name": cleaned})
    return await _response(db, settings, user, row)


def _square_avatar(data: bytes) -> bytes:
    decoded = decode_image(data, AVATAR_MAX_BYTES)
    img = ImageOps.fit(decoded.image, (AVATAR_SIZE, AVATAR_SIZE), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=88)
    return buf.getvalue()


async def update_avatar(db: SupabaseRest, settings: Settings, user: CurrentUser,
                        file: UploadFile) -> ProfileResponse:
    data = await read_upload(file, AVATAR_MAX_BYTES)
    jpeg = await asyncio.to_thread(_square_avatar, data)
    path = f"{user.id}/avatar.jpg"
    await db.upload(path, jpeg, bucket=settings.supabase_avatar_bucket, upsert=True)
    row = await repository.upsert_profile(db, user.id, {"avatar_path": path})
    return await _response(db, settings, user, row)


async def delete_account(db: SupabaseRest, settings: Settings, user: CurrentUser) -> None:
    """Remove the user's files first (while the JWT still works), then the account.
    Database rows cascade from auth.users."""
    paths = await repository.all_user_storage_paths(db)
    await db.remove(paths)
    await db.remove([f"{user.id}/avatar.jpg"], bucket=settings.supabase_avatar_bucket)
    await repository.delete_my_account(db)

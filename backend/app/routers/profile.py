"""Profile page (display name, avatar) and account deletion."""

from typing import Annotated

from fastapi import APIRouter, File, Response, UploadFile

from app.core.security import CurrentUserDep
from app.deps import DbDep, SettingsDep
from app.schemas import ProfileResponse, ProfileUpdateRequest
from app.services import profile_service

router = APIRouter(prefix="/v1/profile", tags=["Profile"])


@router.get("", response_model=ProfileResponse)
async def get_profile(user: CurrentUserDep, db: DbDep, settings: SettingsDep) -> ProfileResponse:
    return await profile_service.get(db, settings, user)


@router.patch("", response_model=ProfileResponse)
async def update_profile(body: ProfileUpdateRequest, user: CurrentUserDep, db: DbDep,
                         settings: SettingsDep) -> ProfileResponse:
    return await profile_service.update_name(db, settings, user, body.display_name)


@router.post("/avatar", response_model=ProfileResponse)
async def upload_avatar(user: CurrentUserDep, db: DbDep, settings: SettingsDep,
                        image: Annotated[UploadFile, File(description="JPG or PNG")]) -> ProfileResponse:
    return await profile_service.update_avatar(db, settings, user, image)


@router.delete("/account", status_code=204)
async def delete_account(user: CurrentUserDep, db: DbDep, settings: SettingsDep) -> Response:
    """Permanently delete the account, all analyses and all images."""
    await profile_service.delete_account(db, settings, user)
    return Response(status_code=204)

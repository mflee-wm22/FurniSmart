"""Compatibility Check (UD3) endpoint."""

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, File, Form, UploadFile

from app.core.security import CurrentUserDep
from app.deps import AiSlotsDep, DbDep, SettingsDep
from app.schemas import CompatibilityResponse
from app.services import compatibility_service

router = APIRouter(prefix="/v1/compatibility", tags=["Compatibility Check"])


@router.post("", response_model=CompatibilityResponse, status_code=201)
async def check(
    user: CurrentUserDep,
    db: DbDep,
    ai_slots: AiSlotsDep,
    settings: SettingsDep,
    analysis_id: Annotated[UUID, Form(description="Room analysis whose palette to compare against")],
    image: Annotated[UploadFile, File(description="Product photo or screenshot, JPG or PNG")],
) -> CompatibilityResponse:
    """FR7: percentage colour compatibility of a product against a room palette."""
    return await compatibility_service.check_compatibility(
        analysis_id=analysis_id, file=image, user=user, db=db, ai_slots=ai_slots, settings=settings,
    )

"""Room Analysis (UD1) and Recommendations (UD2) endpoints."""

from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, File, Form, UploadFile

from app.core.security import CurrentUserDep
from app.deps import AiSlotsDep, DbDep, DetectorDep, SettingsDep
from app.schemas import RecommendationRequest, RecommendationResponse, RoomAnalysisResponse
from app.services import room_service

router = APIRouter(prefix="/v1/rooms", tags=["Room Analysis & Recommendations"])


@router.post("/analyze", response_model=RoomAnalysisResponse, status_code=201)
async def analyze_room(
    user: CurrentUserDep,
    db: DbDep,
    detector: DetectorDep,
    ai_slots: AiSlotsDep,
    settings: SettingsDep,
    background: BackgroundTasks,
    image: Annotated[UploadFile, File(description="Room photo, JPG or PNG")],
    title: Annotated[str | None, Form(max_length=100)] = None,
) -> RoomAnalysisResponse:
    """FR1, FR2, FR4: extract dominant colours and detect furniture (stored as a draft)."""
    result = await room_service.analyse_room(
        file=image, title=title, user=user, db=db, detector=detector, ai_slots=ai_slots, settings=settings,
    )
    background.add_task(room_service.cleanup_stale_drafts, db)
    return result


@router.post("/{analysis_id}/recommendations", response_model=RecommendationResponse)
async def recommendations(
    analysis_id: UUID, body: RecommendationRequest, db: DbDep, settings: SettingsDep,
) -> RecommendationResponse:
    """FR3, FR5, FR6: colour, arrangement and size suggestions for an analysed room."""
    return await room_service.generate_recommendations(
        analysis_id=analysis_id, length_m=body.room_length_m, width_m=body.room_width_m,
        db=db, settings=settings,
    )

"""Room Analysis (UD1), Recommendations (UD2) and colour preview endpoints."""

from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, BackgroundTasks, File, Form, Response, UploadFile

from app.core.security import CurrentUserDep
from app.deps import AiSlotsDep, DbDep, DetectorDep, InpainterDep, SegmenterDep, SettingsDep
from app.schemas import (
    PieceColours,
    RecolourRequest, RecommendationRequest, RecommendationResponse, RoomAnalysisResponse, RoomSceneRequest,
    RoomViewRequest, StagedPhotoRequest, StyleKey, StyleOverview, StyleRecommendation,
)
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
    empty_room: Annotated[bool, Form(description="The room has no furniture: skip furniture detection")] = False,
    lighting: Annotated[Literal["auto", "off"], Form(description="auto: correct a clear colour cast")] = "auto",
    white_x: Annotated[float | None, Form(ge=0, le=1, description="Tapped white spot, fraction of width")] = None,
    white_y: Annotated[float | None, Form(ge=0, le=1, description="Tapped white spot, fraction of height")] = None,
) -> RoomAnalysisResponse:
    """FR1, FR2, FR4: extract dominant colours and detect furniture (stored as a draft)."""
    result = await room_service.analyse_room(
        file=image, title=title, user=user, db=db, detector=detector, ai_slots=ai_slots, settings=settings,
        empty_room=empty_room, lighting=lighting,
        white_point=(white_x, white_y) if white_x is not None and white_y is not None else None,
    )
    background.add_task(room_service.cleanup_stale_drafts, db)
    return result


@router.put("/{analysis_id}/photos/{wall}", response_model=RoomAnalysisResponse)
async def add_wall_photo(
    analysis_id: UUID,
    wall: Literal["left", "right", "bottom"],
    user: CurrentUserDep,
    db: DbDep,
    detector: DetectorDep,
    ai_slots: AiSlotsDep,
    settings: SettingsDep,
    image: Annotated[UploadFile, File(description="Photo of that wall, JPG or PNG")],
) -> RoomAnalysisResponse:
    """Optional extra photo of another wall (bottom = the wall behind you in the main photo).
    Its furniture, doors and windows go on that wall of the 2D plan."""
    return await room_service.add_wall_photo(
        analysis_id=analysis_id, wall=wall, file=image, user=user, db=db, detector=detector,
        ai_slots=ai_slots, settings=settings,
    )


@router.delete("/{analysis_id}/photos/{wall}", response_model=RoomAnalysisResponse)
async def remove_wall_photo(analysis_id: UUID, wall: Literal["left", "right", "bottom"], db: DbDep,
                            settings: SettingsDep) -> RoomAnalysisResponse:
    return await room_service.remove_wall_photo(analysis_id=analysis_id, wall=wall, db=db, settings=settings)


@router.post("/{analysis_id}/recommendations", response_model=RecommendationResponse)
async def recommendations(
    analysis_id: UUID, body: RecommendationRequest, db: DbDep, settings: SettingsDep,
) -> RecommendationResponse:
    """FR3, FR5, FR6 and the 2D layout plan. Room size is optional (estimated if missing)."""
    return await room_service.generate_recommendations(
        analysis_id=analysis_id, length_m=body.room_length_m, width_m=body.room_width_m,
        db=db, settings=settings, keep_edits=body.keep_edits,
        reference_furniture_id=body.reference_furniture_id, reference_width_m=body.reference_width_m,
    )


@router.post("/{analysis_id}/recolour", response_class=Response,
             responses={200: {"content": {"image/jpeg": {}}}})
async def recolour(analysis_id: UUID, body: RecolourRequest, db: DbDep, ai_slots: AiSlotsDep,
                   segmenter: SegmenterDep) -> Response:
    """Preview: the room photo with one or more detected items repainted, each in its own colour."""
    jpeg, cutout = await room_service.recolour_preview(
        analysis_id=analysis_id, items=[(i.furniture_id, i.target_hex) for i in body.items],
        db=db, ai_slots=ai_slots, segmenter=segmenter,
    )
    return Response(content=jpeg, media_type="image/jpeg",
                    headers={"Cache-Control": "private, max-age=300", "X-Cutout": cutout})


@router.post("/{analysis_id}/staged-photo", response_class=Response,
             responses={200: {"content": {"image/jpeg": {}}}})
async def staged_photo(analysis_id: UUID, body: StagedPhotoRequest, db: DbDep, ai_slots: AiSlotsDep,
                       detector: DetectorDep, segmenter: SegmenterDep, inpainter: InpainterDep) -> Response:
    """The room photo showing the plan: kept, moved, removed and new pieces (3D models).
    X-Staging tells how many of each, and how many the photo cannot show.
    Only app versions before v1.27 ask for this (the app now shows the 3D view instead)."""
    from app.ai.inpainting import RemoteInpainter

    if isinstance(inpainter, RemoteInpainter):
        inpainter.wake()        # for the next one: this call falls back to the local fill if it sleeps
    jpeg, result = await room_service.staged_photo(
        analysis_id=analysis_id, layout=body.layout, db=db, ai_slots=ai_slots, detector=detector,
        segmenter=segmenter, inpainter=inpainter, moves=body.moves,
    )
    counts = (f"kept={result.kept};moved={result.moved};drawn={result.drawn};"
              f"removed={result.removed};hidden={result.hidden};blocked={result.blocked}")
    return Response(content=jpeg, media_type="image/jpeg",
                    headers={"Cache-Control": "private, max-age=300", "X-Staging": counts})


@router.post("/{analysis_id}/room-view", response_class=Response,
             responses={200: {"content": {"image/jpeg": {}}}})
async def room_view(analysis_id: UUID, body: RoomViewRequest, db: DbDep) -> Response:
    """The plan as a 3D room (front / left / right), in the photo's wall and floor colours."""
    jpeg = await room_service.room_view(analysis_id=analysis_id, layout=body.layout, view=body.view, db=db)
    return Response(content=jpeg, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=300"})


@router.get("/{analysis_id}/piece-colours", response_model=PieceColours)
async def piece_colours(analysis_id: UUID, db: DbDep) -> PieceColours:
    """The colours the 3D view gives pieces without one of their own (photo colour, style colour,
    default), so the 2D plan and the report show every piece in the same colour as the 3D view."""
    return await room_service.piece_colours(analysis_id=analysis_id, db=db)


@router.post("/{analysis_id}/room-scene")
async def room_scene(analysis_id: UUID, body: RoomSceneRequest, db: DbDep) -> dict:
    """The plan as a 3D scene for the app to draw: room size, wall and floor colours, doors and
    windows, and every piece as coloured parts placed in the room (room_scene.py)."""
    return await room_service.room_scene(analysis_id=analysis_id, layout=body.layout, db=db)


@router.get("/{analysis_id}/styles", response_model=StyleOverview)
async def styles(analysis_id: UUID, db: DbDep) -> StyleOverview:
    """How close the room already is to each style preset, plus wall/floor colours."""
    return await room_service.style_overview(analysis_id=analysis_id, db=db)


@router.get("/{analysis_id}/styles/{style}", response_model=StyleRecommendation)
async def style_detail(analysis_id: UUID, style: StyleKey, db: DbDep) -> StyleRecommendation:
    """Recommended colour per furniture type for one style, checked against wall and floor."""
    return await room_service.style_recommendation(analysis_id=analysis_id, style=style, db=db)

"""Editing endpoints: 2D layout, style choice, and detection corrections."""

from uuid import UUID

from fastapi import APIRouter, Response

from app.deps import DbDep, SettingsDep
from app.schemas import (
    ColourSets, DetectedFurniture, FurnitureAddRequest, FurnitureRelabelRequest, LayoutSaveRequest, LayoutSaveResponse,
    RoomTypeRequest, SavedPlansRequest, StyleChoiceRequest,
)
from app.services import editing_service

router = APIRouter(prefix="/v1/rooms", tags=["Editing"])


@router.put("/{analysis_id}/layout", response_model=LayoutSaveResponse)
async def save_layout(analysis_id: UUID, body: LayoutSaveRequest, db: DbDep,
                      settings: SettingsDep) -> LayoutSaveResponse:
    """Store the 2D layout as edited by the user; returns it with the recomputed floor usage."""
    return await editing_service.save_layout(analysis_id=analysis_id, layout=body.layout, db=db, settings=settings)


@router.put("/{analysis_id}/saved-plans", response_model=SavedPlansRequest)
async def save_saved_plans(analysis_id: UUID, body: SavedPlansRequest, db: DbDep) -> SavedPlansRequest:
    """Replace the room's saved 2D plans (at most 3), used to compare arrangements."""
    return SavedPlansRequest(plans=await editing_service.save_saved_plans(analysis_id=analysis_id, plans=body.plans, db=db))


@router.put("/{analysis_id}/colour-sets", response_model=ColourSets)
async def save_colour_sets(analysis_id: UUID, body: ColourSets, db: DbDep) -> ColourSets:
    """Replace the room's named colour sets (at most 3) and which one is in use."""
    return await editing_service.save_colour_sets(analysis_id=analysis_id, sets=body, db=db)


@router.put("/{analysis_id}/style", status_code=204)
async def choose_style(analysis_id: UUID, body: StyleChoiceRequest, db: DbDep) -> Response:
    """Remember the style the user picked (null clears it)."""
    await editing_service.set_style(analysis_id=analysis_id, style=body.style, db=db)
    return Response(status_code=204)


@router.put("/{analysis_id}/room-type", status_code=204)
async def choose_room_type(analysis_id: UUID, body: RoomTypeRequest, db: DbDep) -> Response:
    """The user says what kind of room this is (null goes back to the automatic guess)."""
    await editing_service.set_room_type(analysis_id=analysis_id, room_type=body.room_type, db=db)
    return Response(status_code=204)


@router.post("/{analysis_id}/furniture", response_model=DetectedFurniture, status_code=201)
async def add_furniture(analysis_id: UUID, body: FurnitureAddRequest, db: DbDep) -> DetectedFurniture:
    """Add an item the detector missed (the user drew its box on the photo)."""
    return await editing_service.add_furniture(analysis_id=analysis_id, body=body, db=db)


@router.patch("/{analysis_id}/furniture/{furniture_id}", response_model=DetectedFurniture)
async def relabel_furniture(analysis_id: UUID, furniture_id: UUID, body: FurnitureRelabelRequest,
                            db: DbDep) -> DetectedFurniture:
    """Correct the type of a detected item."""
    return await editing_service.relabel_furniture(
        analysis_id=analysis_id, furniture_id=furniture_id, class_name=body.class_name, db=db)


@router.post("/{analysis_id}/furniture/{furniture_id}/confirm", status_code=204)
async def confirm_furniture(analysis_id: UUID, furniture_id: UUID, db: DbDep) -> Response:
    """The user checked an item the app was unsure about and says it is right."""
    await editing_service.confirm_furniture(analysis_id=analysis_id, furniture_id=furniture_id, db=db)
    return Response(status_code=204)


@router.delete("/{analysis_id}/furniture", status_code=204)
async def delete_all_furniture(analysis_id: UUID, db: DbDep) -> Response:
    """The room is empty: remove every detected piece of furniture (doors and windows stay)."""
    await editing_service.delete_all_furniture(analysis_id=analysis_id, db=db)
    return Response(status_code=204)


@router.delete("/{analysis_id}/furniture/{furniture_id}", status_code=204)
async def delete_furniture(analysis_id: UUID, furniture_id: UUID, db: DbDep) -> Response:
    """Remove a wrong detection."""
    await editing_service.delete_furniture(analysis_id=analysis_id, furniture_id=furniture_id, db=db)
    return Response(status_code=204)

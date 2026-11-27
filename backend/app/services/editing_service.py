"""Let users correct the result: edit the 2D layout, choose a style, fix detections.

The AI is never perfect (RSW3 NFR4), so every automatic result can be changed
by the user. Edits are validated here, because the client cannot be trusted
to send sane numbers.
"""

from uuid import UUID

from app.ai.furniture_classes import FURNITURE, OPENINGS
from app.ai.space_planning import summarise_area
from app.core.config import Settings
from app.core.errors import AppError, ErrorCode
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import (
    ColourSets, DetectedFurniture, FurnitureAddRequest, LayoutPlan, LayoutSaveResponse, SavedPlan, SpaceSummary,
)
from app.services import mappers

MAX_LAYOUT_ITEMS = 40
MAX_FURNITURE_PER_PHOTO = 60
TOLERANCE_M = 0.02          # rounding slack for coordinates sent by the app
MIN_BOX_PX = 12
MAX_OPENINGS = 12
OPENING_WIDTH_LIMITS_M = (0.4, 4.0)
MIN_PIECE_M = 0.1
VALID_TYPES = frozenset(FURNITURE) | OPENINGS


def _invalid(message: str) -> AppError:
    return AppError(ErrorCode.VALIDATION_ERROR, 422, message)


def _check_class(name: str) -> None:
    if name not in VALID_TYPES:
        raise _invalid(f"Unknown furniture type: {name}")


async def save_layout(*, analysis_id: UUID, layout: LayoutPlan, db: SupabaseRest,
                      settings: Settings) -> LayoutSaveResponse:
    row = await repository.get_analysis(db, analysis_id)
    if row.get("room_length_m") is None:
        raise _invalid("Generate recommendations first.")
    if (abs(layout.room_length_m - float(row["room_length_m"])) > TOLERANCE_M
            or abs(layout.room_width_m - float(row["room_width_m"])) > TOLERANCE_M):
        raise _invalid("The layout does not match the room size.")
    check_layout(layout)

    # Resizing or removing pieces changes how full the room is, so keep that in step.
    occupied = sum(i.width_m * i.depth_m for i in layout.items if i.furniture_type != "rug")
    summary = summarise_area(occupied, layout.room_length_m, layout.room_width_m, settings.high_occupancy_threshold)
    summary_payload = SpaceSummary(**summary.__dict__)
    if not await repository.save_layout(db, analysis_id, layout.model_dump(mode="json"), summary_payload.model_dump()):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    return LayoutSaveResponse(layout=layout, space_summary=summary_payload)


async def save_saved_plans(*, analysis_id: UUID, plans: list[SavedPlan], db: SupabaseRest) -> list[SavedPlan]:
    """Replace the room's saved plans (at most 3). Each must be a valid plan of its own size."""
    for p in plans:
        check_layout(p.layout)
    if not await repository.save_saved_plans(db, analysis_id, [p.model_dump(mode="json") for p in plans]):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    return plans


async def save_colour_sets(*, analysis_id: UUID, sets: ColourSets, db: SupabaseRest) -> ColourSets:
    """Replace the room's colour sets (at most 3) and the one in use."""
    if sets.active is not None and all(s.id != sets.active for s in sets.sets):
        sets = sets.model_copy(update={"active": None})
    if not await repository.save_colour_sets(db, analysis_id, sets.model_dump(mode="json")):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    return sets


def check_layout(layout: LayoutPlan) -> None:
    """Shape checks shared by the live layout and the saved ones."""
    if len(layout.items) > MAX_LAYOUT_ITEMS:
        raise _invalid("Too many pieces in the layout.")

    for item in layout.items:
        if item.furniture_type not in FURNITURE:
            raise _invalid(f"Unknown furniture type: {item.furniture_type}")
        if item.width_m < MIN_PIECE_M or item.depth_m < MIN_PIECE_M:
            raise _invalid("A piece is too small.")
        if item.x_m < -TOLERANCE_M or item.y_m < -TOLERANCE_M:
            raise _invalid("A piece is outside the room.")
        if (item.x_m + item.width_m > layout.room_length_m + TOLERANCE_M
                or item.y_m + item.depth_m > layout.room_width_m + TOLERANCE_M):
            raise _invalid("A piece is outside the room.")

    if len(layout.openings) > MAX_OPENINGS:
        raise _invalid("Too many doors and windows.")
    for o in layout.openings:
        wall_length = layout.room_length_m if o.wall in ("top", "bottom") else layout.room_width_m
        if not OPENING_WIDTH_LIMITS_M[0] <= o.width_m <= OPENING_WIDTH_LIMITS_M[1]:
            raise _invalid("A door or window has an unrealistic width.")
        if o.offset_m + o.width_m > wall_length + TOLERANCE_M:
            raise _invalid("A door or window is longer than its wall.")


async def set_style(*, analysis_id: UUID, style: str | None, db: SupabaseRest) -> None:
    if not await repository.save_selected_style(db, analysis_id, style):
        raise AppError(ErrorCode.NOT_FOUND, 404)


async def set_room_type(*, analysis_id: UUID, room_type: str | None, db: SupabaseRest) -> None:
    if not await repository.save_room_type(db, analysis_id, room_type):
        raise AppError(ErrorCode.NOT_FOUND, 404)


async def add_furniture(*, analysis_id: UUID, body: FurnitureAddRequest, db: SupabaseRest) -> DetectedFurniture:
    _check_class(body.class_name)
    row = await repository.get_analysis(db, analysis_id)
    if len(row.get("detected_furniture") or []) >= MAX_FURNITURE_PER_PHOTO:
        raise _invalid("Too many items in this photo.")
    width, height = row["image_width"], row["image_height"]
    if (body.bbox_width < MIN_BOX_PX or body.bbox_height < MIN_BOX_PX
            or body.bbox_x + body.bbox_width > width + 1 or body.bbox_y + body.bbox_height > height + 1):
        raise _invalid("The box is outside the photo or too small.")

    created = await repository.insert_furniture(db, analysis_id, {
        "class_name": body.class_name,
        "bbox_x": body.bbox_x,
        "bbox_y": body.bbox_y,
        "bbox_width": body.bbox_width,
        "bbox_height": body.bbox_height,
        "confidence_score": 1.0,
    })
    await repository.refresh_after_furniture_change(db, analysis_id)
    return mappers.detection_schema(created)


async def relabel_furniture(*, analysis_id: UUID, furniture_id: UUID, class_name: str,
                            db: SupabaseRest) -> DetectedFurniture:
    _check_class(class_name)
    updated = await repository.relabel_furniture(db, analysis_id, furniture_id, class_name)
    if updated is None:
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await repository.refresh_after_furniture_change(db, analysis_id)
    return mappers.detection_schema(updated)


async def confirm_furniture(*, analysis_id: UUID, furniture_id: UUID, db: SupabaseRest) -> None:
    """The user says "yes, that is right": stop asking about it. Nothing else changes."""
    if not await repository.confirm_furniture(db, analysis_id, furniture_id):
        raise AppError(ErrorCode.NOT_FOUND, 404)


async def delete_all_furniture(*, analysis_id: UUID, db: SupabaseRest) -> None:
    """\"This room is empty\": the user clears every detection at once."""
    await repository.get_analysis(db, analysis_id)  # NOT_FOUND if it is not theirs
    await repository.delete_all_furniture(db, analysis_id)
    await repository.refresh_after_furniture_change(db, analysis_id)


async def delete_furniture(*, analysis_id: UUID, furniture_id: UUID, db: SupabaseRest) -> None:
    if not await repository.delete_furniture(db, analysis_id, furniture_id):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await repository.refresh_after_furniture_change(db, analysis_id)

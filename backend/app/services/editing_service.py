"""Let users correct the result: edit the 2D layout, choose a style, fix detections.

The AI is never perfect (RSW3 NFR4), so every automatic result can be changed
by the user. Edits are validated here, because the client cannot be trusted
to send sane numbers.
"""

from uuid import UUID

from app.ai.furniture_classes import CLASS_NAMES, FURNITURE
from app.core.errors import AppError, ErrorCode
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import DetectedFurniture, FurnitureAddRequest, LayoutPlan
from app.services import mappers

MAX_LAYOUT_ITEMS = 40
MAX_FURNITURE_PER_PHOTO = 60
TOLERANCE_M = 0.02          # rounding slack for coordinates sent by the app
MIN_BOX_PX = 12


def _invalid(message: str) -> AppError:
    return AppError(ErrorCode.VALIDATION_ERROR, 422, message)


def _check_class(name: str) -> None:
    if name not in CLASS_NAMES:
        raise _invalid(f"Unknown furniture type: {name}")


async def save_layout(*, analysis_id: UUID, layout: LayoutPlan, db: SupabaseRest) -> LayoutPlan:
    row = await repository.get_analysis(db, analysis_id)
    if row.get("room_length_m") is None:
        raise _invalid("Generate recommendations first.")
    if (abs(layout.room_length_m - float(row["room_length_m"])) > TOLERANCE_M
            or abs(layout.room_width_m - float(row["room_width_m"])) > TOLERANCE_M):
        raise _invalid("The layout does not match the room size.")
    if len(layout.items) > MAX_LAYOUT_ITEMS:
        raise _invalid("Too many pieces in the layout.")

    for item in layout.items:
        if item.furniture_type not in FURNITURE:
            raise _invalid(f"Unknown furniture type: {item.furniture_type}")
        if item.x_m < -TOLERANCE_M or item.y_m < -TOLERANCE_M:
            raise _invalid("A piece is outside the room.")
        if (item.x_m + item.width_m > layout.room_length_m + TOLERANCE_M
                or item.y_m + item.depth_m > layout.room_width_m + TOLERANCE_M):
            raise _invalid("A piece is outside the room.")

    if not await repository.save_layout(db, analysis_id, layout.model_dump(mode="json")):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    return layout


async def set_style(*, analysis_id: UUID, style: str | None, db: SupabaseRest) -> None:
    if not await repository.save_selected_style(db, analysis_id, style):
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


async def delete_furniture(*, analysis_id: UUID, furniture_id: UUID, db: SupabaseRest) -> None:
    if not await repository.delete_furniture(db, analysis_id, furniture_id):
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await repository.refresh_after_furniture_change(db, analysis_id)

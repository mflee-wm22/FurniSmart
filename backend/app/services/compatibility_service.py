"""Compatibility Check Module (UD3) business logic."""

import asyncio
import hashlib
import logging
from uuid import UUID, uuid4

from fastapi import UploadFile

from app.ai import colour_extraction
from app.ai.compatibility import RoomColours, assess_product
from app.ai.furniture_detection import FurnitureDetector
from app.ai.segmenter import ItemSegmenter
from app.ai.image_utils import decode_image
from app.core.config import Settings
from app.core.errors import AppError, ErrorCode
from app.core.security import CurrentUser
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import CompatibilityResponse
from app.services import mappers
from app.services.room_service import read_upload

logger = logging.getLogger(__name__)


async def delete_check(*, check_id: UUID, db: SupabaseRest) -> None:
    path = await repository.delete_compatibility_check(db, check_id)
    if path is None:
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await db.remove([path])


async def check_compatibility(
    *, analysis_id: UUID, file: UploadFile, user: CurrentUser, db: SupabaseRest,
    ai_slots: asyncio.Semaphore, settings: Settings,
    segmenter: ItemSegmenter | None = None, detector: FurnitureDetector | None = None,
) -> CompatibilityResponse:
    data = await read_upload(file, settings.max_upload_bytes)

    # Load the room palette first: fail fast (404) before doing any AI work.
    row = await repository.get_analysis(db, analysis_id)
    room_colours = [mappers.colour_from_row(c) for c in row.get("dominant_colours") or []]
    wall, floor = mappers.surfaces_from_row(row)
    if not room_colours:
        raise AppError(ErrorCode.NOT_FOUND, 404, "This room has no colour palette yet. Analyse a room first.")

    async with ai_slots:
        decoded = await asyncio.to_thread(decode_image, data, settings.max_upload_bytes)
        segment = None
        if segmenter is not None and segmenter.available:
            key = "product:" + hashlib.sha1(data).hexdigest()
            segment = lambda img, box: segmenter.mask(img, box, photo_key=key)  # noqa: E731
        products, method = await asyncio.to_thread(
            colour_extraction.extract_product_colours_cut, decoded.image, segment,
            detector.detect if detector is not None else None)
    logger.info("Product colours via %s%s", method,
                f" (cut-out skipped: {segmenter.last_reason})" if segmenter and method != "model" and segmenter.last_reason else "")

    product = products[0]
    result = assess_product(products, RoomColours(wall, floor, room_colours), settings.colour_clash_threshold)
    effect = result.room_effect

    path = f"{user.id}/products/{uuid4()}.jpg"
    await db.upload(path, decoded.jpeg_bytes)
    try:
        saved = await repository.insert_compatibility_check(db, {
            "user_id": user.id,
            "analysis_id": str(analysis_id),
            "product_image_path": path,
            "product_hex": product.hex_code,
            "product_hue": product.hue,
            "product_saturation_pct": product.saturation_pct,
            "product_value_pct": product.value_pct,
            "product_colours": [
                {"hex_code": m.hex_code, "proportion_pct": m.proportion_pct,
                 "score_pct": m.score_pct, "matched_room_hex": m.matched_room_hex,
                 "reason": m.reason, "against": m.against}
                for m in result.colours
            ],
            "matched_room_hex": result.matched_room_hex,
            "compatibility_score_pct": result.compatibility_score_pct,
            "room_effect": None if effect is None else {
                "harmony_before": effect.harmony_before, "harmony_after": effect.harmony_after,
                "main_colours_before": effect.main_colours_before,
                "main_colours_after": effect.main_colours_after,
            },
            "has_colour_clash": result.has_colour_clash,
        })
    except AppError:
        await db.remove([path])
        raise

    urls = await db.signed_urls([path], settings.signed_url_ttl_seconds)
    return mappers.compatibility_schema(saved, urls.get(path, ""))

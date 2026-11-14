"""Room Analysis Module (UD1) and Recommendations Module (UD2) business logic."""

import asyncio
import logging
from datetime import timedelta
from uuid import UUID, uuid4

from fastapi import UploadFile

from app.ai import colour_extraction, colour_harmony, space_planning
from app.ai.furniture_detection import FurnitureDetector
from app.ai.image_utils import decode_image
from app.core.config import Settings
from app.core.errors import AppError, ErrorCode
from app.core.security import CurrentUser
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import (
    ArrangementSuggestion, ColourRecommendation, RecommendationResponse, RoomAnalysisResponse,
    SizeSuggestion, SpaceSummary,
)
from app.services import mappers

logger = logging.getLogger(__name__)

DRAFT_TTL = timedelta(hours=24)


async def read_upload(file: UploadFile, max_bytes: int) -> bytes:
    """Read at most max_bytes + 1 so an oversized upload never sits fully in memory."""
    data = await file.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise AppError(ErrorCode.IMAGE_TOO_LARGE, 413)
    return data


async def analyse_room(
    *, file: UploadFile, title: str | None, user: CurrentUser, db: SupabaseRest,
    detector: FurnitureDetector, ai_slots: asyncio.Semaphore, settings: Settings,
) -> RoomAnalysisResponse:
    data = await read_upload(file, settings.max_upload_bytes)

    async with ai_slots:
        decoded = await asyncio.to_thread(decode_image, data, settings.max_upload_bytes)
        # UD1 steps 5 and 6 run concurrently.
        colours, detections = await asyncio.gather(
            asyncio.to_thread(colour_extraction.extract_dominant_colours, decoded.image),
            asyncio.to_thread(detector.detect, decoded.image),
        )

    path = f"{user.id}/rooms/{uuid4()}.jpg"
    await db.upload(path, decoded.jpeg_bytes)
    try:
        analysis_id = await repository.create_room_analysis(
            db, title=title, image_path=path, width=decoded.width, height=decoded.height,
            colours=colours, detections=detections,
        )
    except AppError:
        await db.remove([path])  # compensating cleanup: no orphan file
        raise

    row = await repository.get_analysis(db, analysis_id)
    urls = await db.signed_urls([path], settings.signed_url_ttl_seconds)
    return mappers.analysis_schema(row, urls.get(path, ""))


async def cleanup_stale_drafts(db: SupabaseRest) -> None:
    """Background task: unsaved analyses older than 24 h are removed with their images."""
    try:
        paths = await repository.delete_stale_drafts(db, DRAFT_TTL)
        await db.remove(paths)
    except AppError:
        logger.warning("Draft cleanup skipped")


async def generate_recommendations(
    *, analysis_id: UUID, length_m: float, width_m: float, db: SupabaseRest, settings: Settings,
) -> RecommendationResponse:
    row = await repository.get_analysis(db, analysis_id)
    colours = [mappers.colour_from_row(c) for c in row.get("dominant_colours") or []]
    detections = [mappers.detection_from_row(d) for d in row.get("detected_furniture") or []]

    summary = space_planning.summarise_space(length_m, width_m, detections, settings.high_occupancy_threshold)
    sizes = space_planning.suggest_sizes(length_m, width_m, detections, summary)
    arrangement = space_planning.suggest_arrangement(detections, row["image_width"], summary)
    recs = colour_harmony.recommend_colours(colours)

    response = RecommendationResponse(
        analysis_id=str(analysis_id),
        room_length_m=length_m,
        room_width_m=width_m,
        space_summary=SpaceSummary(**summary.__dict__),
        colour_recommendations=[ColourRecommendation(**r.__dict__) for r in recs],
        arrangement_suggestions=[ArrangementSuggestion(**a.__dict__) for a in arrangement],
        size_suggestions=[SizeSuggestion(**s.__dict__) for s in sizes],
    )
    await repository.save_recommendations(db, analysis_id, response.model_dump(mode="json"))
    return response

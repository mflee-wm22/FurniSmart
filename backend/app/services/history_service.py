"""User Account & History Module (UD4): save, list, view, delete."""

from uuid import UUID

from app.core.config import Settings
from app.core.errors import AppError, ErrorCode
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import AnalysisDetail, HistoryItem, HistoryPage
from app.services import mappers


def _count(rel: object) -> int:
    # PostgREST returns embedded counts as [{"count": n}]
    if isinstance(rel, list) and rel:
        return int(rel[0].get("count", 0))
    return 0


async def save(db: SupabaseRest, analysis_id: UUID, title: str | None) -> None:
    if not await repository.mark_saved(db, analysis_id, title):
        raise AppError(ErrorCode.NOT_FOUND, 404)


async def list_page(db: SupabaseRest, settings: Settings, limit: int, offset: int) -> HistoryPage:
    rows = await repository.list_history(db, limit + 1, offset)  # +1 tells us if another page exists
    has_more = len(rows) > limit
    rows = rows[:limit]
    urls = await db.signed_urls([r["image_path"] for r in rows], settings.signed_url_ttl_seconds)
    items = [
        HistoryItem(
            id=r["id"],
            title=r["title"],
            image_url=urls.get(r["image_path"], ""),
            is_empty_room=r["is_empty_room"],
            created_at=r["created_at"],
            palette=[c["hex_code"] for c in r.get("dominant_colours") or []],
            selected_style=r.get("selected_style"),
            layout_edited=bool(r.get("layout_edited")),
            furniture_count=_count(r.get("detected_furniture")),
            has_recommendations=r.get("room_length_m") is not None,
            compatibility_check_count=_count(r.get("compatibility_checks")),
        )
        for r in rows
    ]
    return HistoryPage(items=items, next_offset=offset + limit if has_more else None)


async def detail(db: SupabaseRest, settings: Settings, analysis_id: UUID) -> AnalysisDetail:
    row = await repository.get_analysis(db, analysis_id)
    checks = row.get("compatibility_checks") or []
    photos = [p["image_path"] for p in row.get("room_photos") or []]
    paths = [row["image_path"], *(c["product_image_path"] for c in checks), *photos]
    urls = await db.signed_urls(paths, settings.signed_url_ttl_seconds)
    return AnalysisDetail(
        analysis=mappers.analysis_schema(row, urls.get(row["image_path"], ""), urls),
        recommendations=mappers.recommendations_schema(row),
        compatibility_checks=[
            mappers.compatibility_schema(c, urls.get(c["product_image_path"], "")) for c in checks
        ],
    )


async def delete(db: SupabaseRest, analysis_id: UUID) -> None:
    paths = await repository.delete_analysis(db, analysis_id)
    if not paths:
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await db.remove(paths)

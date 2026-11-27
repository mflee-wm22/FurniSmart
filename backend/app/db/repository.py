"""All database reads/writes for FurniSmart, in one place.

Routers and services never build PostgREST queries themselves; they call
these functions. If the schema changes, this is the only Python file to edit.
"""

from datetime import datetime, timedelta, timezone
from typing import Any
from uuid import UUID

from app.ai.colour_extraction import ColourResult
from app.ai.furniture_classes import OPENINGS
from app.ai.furniture_detection import Detection
from app.db.supabase_rest import SupabaseRest

ANALYSIS_DETAIL_SELECT = (
    "id,title,image_path,image_width,image_height,is_empty_room,is_saved,created_at,"
    "selected_style,room_type,layout_edited,recommendations_stale,"
    "wall_colour,floor_colour,room_length_m,room_width_m,dimensions_estimated,occupied_area_m2,occupancy_pct,high_occupancy,layout,"
    "saved_plans,colour_sets,"
    "dominant_colours(rank,hex_code,proportion_pct,hue,saturation_pct,value_pct),"
    "detected_furniture(id,class_name,bbox_x,bbox_y,bbox_width,bbox_height,confidence_score,user_added,"
    "alt_class_name,alt_confidence,confirmed),"
    "colour_recommendations(rule_type,recommended_hex,source_hex,harmony_score,sort_order),"
    "suggestions(kind,scenario,message_code,message_params,furniture_type,size_label,"
    "max_length_m,max_width_m,fits,sort_order),"
    "compatibility_checks(id,analysis_id,product_image_path,product_hex,product_hue,"
    "product_saturation_pct,product_value_pct,product_colours,room_effect,matched_room_hex,compatibility_score_pct,"
    "has_colour_clash,created_at),"
    "room_photos(id,wall,image_path,image_width,image_height,detections,created_at)"
)

HISTORY_SELECT = (
    "id,title,image_path,is_empty_room,created_at,room_length_m,selected_style,layout_edited,"
    "dominant_colours(rank,hex_code),detected_furniture(count),compatibility_checks(count)"
)


def colour_payload(c: ColourResult) -> dict[str, Any]:
    return {
        "hex_code": c.hex_code,
        "proportion_pct": c.proportion_pct,
        "hue": c.hue,
        "saturation_pct": c.saturation_pct,
        "value_pct": c.value_pct,
    }


def detection_payload(d: Detection) -> dict[str, Any]:
    return {
        "class_name": d.class_name,
        "bbox_x": d.bbox_x,
        "bbox_y": d.bbox_y,
        "bbox_width": d.bbox_width,
        "bbox_height": d.bbox_height,
        "confidence_score": d.confidence_score,
        "alt_class_name": d.alt_class_name,
        "alt_confidence": d.alt_confidence,
    }


async def create_room_analysis(
    db: SupabaseRest, *, title: str | None, image_path: str, width: int, height: int,
    colours: list[ColourResult], detections: list[Detection],
    wall: ColourResult | None = None, floor: ColourResult | None = None,
) -> UUID:
    analysis_id = await db.rpc("save_room_analysis", {"p_payload": {
        "title": title,
        "image_path": image_path,
        "image_width": width,
        "image_height": height,
        "is_empty_room": all(d.class_name in OPENINGS for d in detections),  # doors/windows are not furniture
        "dominant_colours": [colour_payload(c) for c in colours],
        "detected_furniture": [detection_payload(d) for d in detections],
        "wall_colour": colour_payload(wall) if wall else None,
        "floor_colour": colour_payload(floor) if floor else None,
    }})
    return UUID(str(analysis_id))


async def get_analysis(db: SupabaseRest, analysis_id: UUID) -> dict[str, Any]:
    """Raises AppError(NOT_FOUND) if missing *or* owned by someone else (RLS)."""
    return await db.select("room_analyses", {
        "select": ANALYSIS_DETAIL_SELECT,
        "id": f"eq.{analysis_id}",
        "dominant_colours.order": "rank.asc",
        "colour_recommendations.order": "sort_order.asc",
        "suggestions.order": "sort_order.asc",
        "compatibility_checks.order": "created_at.desc",
    }, single=True)


async def save_recommendations(db: SupabaseRest, analysis_id: UUID, payload: dict[str, Any]) -> None:
    await db.rpc("save_recommendations", {"p_analysis_id": str(analysis_id), "p_payload": payload})


async def insert_compatibility_check(db: SupabaseRest, row: dict[str, Any]) -> dict[str, Any]:
    return await db.insert("compatibility_checks", row)


async def delete_compatibility_check(db: SupabaseRest, check_id: UUID) -> str | None:
    """Remove one check. Returns its product image path (to delete from storage), or None if not found."""
    rows = await db.delete("compatibility_checks", {"id": f"eq.{check_id}", "select": "product_image_path"})
    return rows[0]["product_image_path"] if rows else None


async def mark_saved(db: SupabaseRest, analysis_id: UUID, title: str | None) -> bool:
    values: dict[str, Any] = {"is_saved": True}
    if title:
        values["title"] = title.strip()
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"}, values)
    return bool(rows)


async def list_history(db: SupabaseRest, limit: int, offset: int) -> list[dict[str, Any]]:
    return await db.select("room_analyses", {
        "select": HISTORY_SELECT,
        "is_saved": "eq.true",
        "order": "created_at.desc",
        "dominant_colours.order": "rank.asc",
        "detected_furniture.class_name": f"not.in.({','.join(sorted(OPENINGS))})",  # count furniture only
        "limit": str(limit),
        "offset": str(offset),
    })


async def delete_analysis(db: SupabaseRest, analysis_id: UUID) -> list[str]:
    """Delete one analysis (children cascade). Returns storage paths to remove."""
    checks = await db.select("compatibility_checks", {
        "select": "product_image_path", "analysis_id": f"eq.{analysis_id}",
    })
    photos = await db.select("room_photos", {"select": "image_path", "analysis_id": f"eq.{analysis_id}"})
    deleted = await db.delete("room_analyses", {"id": f"eq.{analysis_id}", "select": "image_path"})
    if not deleted:
        return []
    return [deleted[0]["image_path"], *(c["product_image_path"] for c in checks),
            *(p["image_path"] for p in photos)]


async def insert_room_photo(db: SupabaseRest, row: dict[str, Any]) -> dict[str, Any]:
    return await db.insert("room_photos", row)


async def delete_room_photo(db: SupabaseRest, analysis_id: UUID, wall: str) -> str | None:
    """Remove the extra photo of one wall; returns its storage path (None if there was none)."""
    deleted = await db.delete("room_photos", {"analysis_id": f"eq.{analysis_id}", "wall": f"eq.{wall}",
                                              "select": "image_path"})
    return deleted[0]["image_path"] if deleted else None


async def get_furniture_item(db: SupabaseRest, analysis_id: UUID, furniture_id: UUID) -> dict[str, Any]:
    """One detected item plus its room photo path. NOT_FOUND if not the caller's."""
    return await db.select("detected_furniture", {
        "select": "class_name,bbox_x,bbox_y,bbox_width,bbox_height,room_analyses(image_path)",
        "id": f"eq.{furniture_id}",
        "analysis_id": f"eq.{analysis_id}",
    }, single=True)


async def list_furniture(db: SupabaseRest, analysis_id: UUID) -> list[dict[str, Any]]:
    """Every detected item (and door/window) of one analysis: id and box."""
    return await db.select("detected_furniture", {
        "select": "id,class_name,bbox_x,bbox_y,bbox_width,bbox_height",
        "analysis_id": f"eq.{analysis_id}",
    })


async def all_user_storage_paths(db: SupabaseRest) -> list[str]:
    """Every image the caller owns in the main bucket (for account deletion)."""
    rooms = await db.select("room_analyses", {"select": "image_path"})
    checks = await db.select("compatibility_checks", {"select": "product_image_path"})
    photos = await db.select("room_photos", {"select": "image_path"})
    return ([r["image_path"] for r in rooms] + [c["product_image_path"] for c in checks]
            + [p["image_path"] for p in photos])


# --- Profile ----------------------------------------------------------------

async def get_profile(db: SupabaseRest) -> dict[str, Any] | None:
    rows = await db.select("profiles", {"select": "display_name,avatar_path"})
    return rows[0] if rows else None


async def upsert_profile(db: SupabaseRest, user_id: str, values: dict[str, Any]) -> dict[str, Any]:
    return await db.upsert("profiles", {"id": user_id, **values})


async def delete_my_account(db: SupabaseRest) -> None:
    await db.rpc("delete_my_account", {})


async def delete_stale_drafts(db: SupabaseRest, older_than: timedelta) -> list[str]:
    """Remove unsaved analyses older than `older_than`. Returns storage paths to remove."""
    cutoff = (datetime.now(timezone.utc) - older_than).isoformat()
    drafts = await db.select("room_analyses", {
        "select": "id,image_path,compatibility_checks(product_image_path),room_photos(image_path)",
        "is_saved": "eq.false",
        "created_at": f"lt.{cutoff}",
        "limit": "50",
    })
    if not drafts:
        return []
    ids = ",".join(d["id"] for d in drafts)
    await db.delete("room_analyses", {"id": f"in.({ids})"})
    paths: list[str] = []
    for d in drafts:
        paths.append(d["image_path"])
        paths.extend(c["product_image_path"] for c in d.get("compatibility_checks") or [])
        paths.extend(p["image_path"] for p in d.get("room_photos") or [])
    return paths


# --- Editing (v1.2) ---------------------------------------------------------

async def save_colour_sets(db: SupabaseRest, analysis_id: UUID, sets: dict[str, Any]) -> bool:
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"}, {"colour_sets": sets})
    return bool(rows)


async def save_saved_plans(db: SupabaseRest, analysis_id: UUID, plans: list[dict[str, Any]]) -> bool:
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"}, {"saved_plans": plans})
    return bool(rows)


async def save_layout(db: SupabaseRest, analysis_id: UUID, layout: dict[str, Any],
                      summary: dict[str, Any]) -> bool:
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"}, {
        "layout": layout,
        "layout_edited": True,
        # Resizing a piece changes how much floor is used.
        "occupied_area_m2": summary["occupied_area_m2"],
        "occupancy_pct": summary["occupancy_pct"],
        "high_occupancy": summary["high_occupancy"],
    })
    return bool(rows)


async def save_selected_style(db: SupabaseRest, analysis_id: UUID, style: str | None) -> bool:
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"}, {"selected_style": style})
    return bool(rows)


async def save_room_type(db: SupabaseRest, analysis_id: UUID, room_type: str | None) -> bool:
    """The room type changes the advice, so the saved recommendations are now out of date."""
    rows = await db.update("room_analyses", {"id": f"eq.{analysis_id}"},
                           {"room_type": room_type, "recommendations_stale": True})
    return bool(rows)


async def insert_furniture(db: SupabaseRest, analysis_id: UUID, row: dict[str, Any]) -> dict[str, Any]:
    return await db.insert("detected_furniture", {**row, "analysis_id": str(analysis_id), "user_added": True})


async def relabel_furniture(db: SupabaseRest, analysis_id: UUID, furniture_id: UUID,
                            class_name: str) -> dict[str, Any] | None:
    rows = await db.update("detected_furniture",
                           {"id": f"eq.{furniture_id}", "analysis_id": f"eq.{analysis_id}"},
                           {"class_name": class_name, "confirmed": True})
    return rows[0] if rows else None


async def confirm_furniture(db: SupabaseRest, analysis_id: UUID, furniture_id: UUID) -> bool:
    rows = await db.update("detected_furniture",
                           {"id": f"eq.{furniture_id}", "analysis_id": f"eq.{analysis_id}"},
                           {"confirmed": True})
    return bool(rows)


async def delete_furniture(db: SupabaseRest, analysis_id: UUID, furniture_id: UUID) -> bool:
    rows = await db.delete("detected_furniture",
                           {"id": f"eq.{furniture_id}", "analysis_id": f"eq.{analysis_id}"})
    return bool(rows)


async def delete_all_furniture(db: SupabaseRest, analysis_id: UUID) -> None:
    """Remove every detected piece of furniture; doors and windows stay."""
    await db.delete("detected_furniture", {
        "analysis_id": f"eq.{analysis_id}",
        "class_name": f"not.in.({','.join(sorted(OPENINGS))})",
    })


async def count_furniture(db: SupabaseRest, analysis_id: UUID) -> int:
    rows = await db.select("detected_furniture", {
        "select": "id", "analysis_id": f"eq.{analysis_id}",
        "class_name": f"not.in.({','.join(sorted(OPENINGS))})",  # doors and windows are not furniture
    })
    return len(rows)


async def refresh_after_furniture_change(db: SupabaseRest, analysis_id: UUID) -> None:
    """Keep is_empty_room correct and flag the recommendations as out of date."""
    empty = await count_furniture(db, analysis_id) == 0
    await db.update("room_analyses", {"id": f"eq.{analysis_id}"},
                    {"is_empty_room": empty, "recommendations_stale": True})

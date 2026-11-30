"""Room Analysis Module (UD1) and Recommendations Module (UD2) business logic."""

import asyncio
import io
import logging
from dataclasses import asdict, replace
from datetime import timedelta
from uuid import UUID, uuid4

import numpy as np
from fastapi import UploadFile
from PIL import Image

from app.ai import colour_extraction, colour_harmony, recolour, space_planning, staging, styles
from app.ai import lighting as lighting_mod
from app.ai.scene_check import DIFFERENT_WALL_DELTA_E, looks_like_room
from app.ai.scene_rules import apply_scene_rules
from app.ai.segmenter import ItemSegmenter
from app.ai.furniture_classes import FURNITURE, OPENINGS, RECOLORABLE
from app.ai.furniture_detection import FurnitureDetector
from app.ai.inpainting import Inpainter
from app.ai.image_utils import decode_image
from app.core.config import Settings
from app.core.errors import AppError, ErrorCode
from app.core.security import CurrentUser
from app.db import repository
from app.db.supabase_rest import SupabaseRest
from app.schemas import (
    ArrangementSuggestion, ColourRecommendation, LayoutPlan, LightingFixInfo, RecommendationResponse,
    PieceColours, RoomAnalysisResponse, SizeSuggestion, SpaceSummary, StyleMatch, StyleOverview, StylePick,
    StyleRecommendation,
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
    empty_room: bool = False, lighting: str = "auto", white_point: tuple[float, float] | None = None,
) -> RoomAnalysisResponse:
    data = await read_upload(file, settings.max_upload_bytes)

    async with ai_slots:
        decoded = await asyncio.to_thread(decode_image, data, settings.max_upload_bytes)
        # Colours are measured on a white-balanced copy; detection and the stored photo use the original.
        fix = (lighting_mod.from_white_point(decoded.image, *white_point) if white_point
               else lighting_mod.estimate_auto(decoded.image) if lighting == "auto" else None)
        colour_image = await asyncio.to_thread(lighting_mod.apply, decoded.image, fix)
        # UD1 steps 5 and 6 run concurrently.
        colours, (detections, surface) = await asyncio.gather(
            asyncio.to_thread(colour_extraction.extract_dominant_colours, colour_image),
            asyncio.to_thread(detector.detect_scene, decoded.image),
        )
        if not looks_like_room(detections, surface):
            raise AppError(ErrorCode.NOT_A_ROOM, 422)
        detections = apply_scene_rules(detections)
        if empty_room:
            # The user says the room is empty: keep doors and windows, drop any furniture claim.
            detections = [d for d in detections if d.class_name in OPENINGS]
        boxes = [(d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height) for d in detections]
        wall, floor = await asyncio.to_thread(colour_extraction.extract_surface_colours, colour_image, boxes)

    path = f"{user.id}/rooms/{uuid4()}.jpg"
    await db.upload(path, decoded.jpeg_bytes)
    try:
        analysis_id = await repository.create_room_analysis(
            db, title=title, image_path=path, width=decoded.width, height=decoded.height,
            colours=colours, detections=detections, wall=wall, floor=floor,
        )
    except AppError:
        await db.remove([path])  # compensating cleanup: no orphan file
        raise

    row = await repository.get_analysis(db, analysis_id)
    urls = await db.signed_urls([path], settings.signed_url_ttl_seconds)
    result = mappers.analysis_schema(row, urls.get(path, ""))
    if fix is not None:
        result.lighting_fix = LightingFixInfo(method=fix.method, warm=fix.warm)
    return result


async def add_wall_photo(
    *, analysis_id: UUID, wall: str, file: UploadFile, user: CurrentUser, db: SupabaseRest,
    detector: FurnitureDetector, ai_slots: asyncio.Semaphore, settings: Settings,
) -> RoomAnalysisResponse:
    """An extra photo of the left, right or bottom wall: furniture, doors and windows only (the
    room's colours come from the main photo). Replaces an earlier photo of the same wall."""
    data = await read_upload(file, settings.max_upload_bytes)
    main = await repository.get_analysis(db, analysis_id)   # 404 before any AI work if not the user's
    async with ai_slots:
        decoded = await asyncio.to_thread(decode_image, data, settings.max_upload_bytes)
        found, surface = await asyncio.to_thread(detector.detect_scene, decoded.image)
        if not looks_like_room(found, surface):
            raise AppError(ErrorCode.NOT_A_ROOM, 422)
        detections = apply_scene_rules(found)
        # Not called `wall`: that is the wall's name ("left", ...) and is stored below.
        photo_wall_colour, _ = await asyncio.to_thread(
            colour_extraction.extract_surface_colours, decoded.image,
            [(d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height) for d in detections])
    main_wall_colour, _ = mappers.surfaces_from_row(main)
    different = bool(photo_wall_colour and main_wall_colour
                     and _delta_e(photo_wall_colour.rgb, main_wall_colour.rgb) > DIFFERENT_WALL_DELTA_E)

    old = await repository.delete_room_photo(db, analysis_id, wall)
    if old:
        await db.remove([old])
    path = f"{user.id}/rooms/{uuid4()}.jpg"
    await db.upload(path, decoded.jpeg_bytes)
    try:
        await repository.insert_room_photo(db, {
            "analysis_id": str(analysis_id), "wall": wall, "image_path": path,
            "image_width": decoded.width, "image_height": decoded.height,
            "detections": [{"class_name": d.class_name, "bbox_x": round(d.bbox_x, 1), "bbox_y": round(d.bbox_y, 1),
                            "bbox_width": round(d.bbox_width, 1), "bbox_height": round(d.bbox_height, 1),
                            "confidence_score": round(d.confidence_score, 4)} for d in detections],
        })
    except AppError:
        await db.remove([path])
        raise
    result = await _analysis_with_urls(db, settings, analysis_id)
    if different:
        result.photo_warning = "different_room"
    return result


def _delta_e(a: tuple[int, int, int], b: tuple[int, int, int]) -> float:
    lab = recolour._to_lab(np.array([[a, b]], np.float32))[0]
    return float(np.linalg.norm(lab[0] - lab[1]))


async def remove_wall_photo(*, analysis_id: UUID, wall: str, db: SupabaseRest,
                            settings: Settings) -> RoomAnalysisResponse:
    old = await repository.delete_room_photo(db, analysis_id, wall)
    if old is None:
        raise AppError(ErrorCode.NOT_FOUND, 404)
    await db.remove([old])
    return await _analysis_with_urls(db, settings, analysis_id)


async def _analysis_with_urls(db: SupabaseRest, settings: Settings, analysis_id: UUID) -> RoomAnalysisResponse:
    row = await repository.get_analysis(db, analysis_id)
    paths = [row["image_path"], *(p["image_path"] for p in row.get("room_photos") or [])]
    urls = await db.signed_urls(paths, settings.signed_url_ttl_seconds)
    return mappers.analysis_schema(row, urls.get(row["image_path"], ""), urls)


async def cleanup_stale_drafts(db: SupabaseRest) -> None:
    """Background task: unsaved analyses older than 24 h are removed with their images."""
    try:
        paths = await repository.delete_stale_drafts(db, DRAFT_TTL)
        await db.remove(paths)
    except AppError:
        logger.warning("Draft cleanup skipped")


def _saved_plan(raw: dict) -> space_planning.LayoutPlan:
    """The layout stored on the analysis, as the planner's own type."""
    return space_planning.LayoutPlan(
        float(raw["room_length_m"]), float(raw["room_width_m"]),
        [space_planning.LayoutItem(i["furniture_type"], i["x_m"], i["y_m"], i["width_m"], i["depth_m"],
                                   i["status"], i.get("colour_hex"), i.get("photo_id"), i.get("photo_x_m"),
                                   i.get("photo_y_m")) for i in raw.get("items") or []],
        [space_planning.Opening(o["kind"], o["wall"], o["offset_m"], o["width_m"])
         for o in raw.get("openings") or []],
    )


def apply_active_colour_set(layout: space_planning.LayoutPlan, raw: object) -> space_planning.LayoutPlan:
    """The room's colour set in use (room_analyses.colour_sets), on the pieces of a new plan that
    have no colour yet: a plan made again keeps the colours the app says are in use. Same rules as
    the app's ColourScheme.applyTo: a photo piece by its detection, an older piece by its type, a
    new piece by the style's colour for its type."""
    if not isinstance(raw, dict):
        return layout
    active = next((s for s in raw.get("sets") or [] if isinstance(s, dict) and s.get("id") == raw.get("active")), None)
    if active is None:
        return layout

    def table(key: str) -> dict[str, str]:
        value = active.get(key)
        return {str(k): v for k, v in value.items() if isinstance(v, str)} if isinstance(value, dict) else {}

    by_photo, by_type, style = table("colours"), table("by_type"), table("style_colours")

    def colour(item: space_planning.LayoutItem) -> str | None:
        if item.colour_hex:
            return item.colour_hex
        if item.photo_id:
            return by_photo.get(item.photo_id)
        if item.status == "suggested":
            return style.get(item.furniture_type)
        return by_type.get(item.furniture_type)

    return replace(layout, items=[replace(i, colour_hex=colour(i)) for i in layout.items])


async def generate_recommendations(
    *, analysis_id: UUID, length_m: float | None, width_m: float | None,
    db: SupabaseRest, settings: Settings, keep_edits: bool = False,
    reference_furniture_id: UUID | None = None, reference_width_m: float | None = None,
) -> RecommendationResponse:
    row = await repository.get_analysis(db, analysis_id)
    saved_layout = row.get("layout") if keep_edits else None
    if saved_layout:
        # The user's layout fixes the room size: its coordinates only make sense in that room.
        length_m, width_m = float(saved_layout["room_length_m"]), float(saved_layout["room_width_m"])
    colours = [mappers.colour_from_row(c) for c in row.get("dominant_colours") or []]
    seen = [mappers.detection_from_row(d) for d in row.get("detected_furniture") or []]
    detections = [d for d in seen if d.class_name in FURNITURE]      # furniture only
    opening_boxes = [d for d in seen if d.class_name in OPENINGS]    # doors and windows
    image_width = row["image_width"]

    # A door is a scale reference too, so the estimate looks at both.
    if length_m is None and reference_furniture_id is not None and reference_width_m is not None:
        # The user measured one piece: that beats the typical width the estimate assumes.
        ref_row = next((d for d in row.get("detected_furniture") or []
                        if str(d["id"]) == str(reference_furniture_id)), None)
        if ref_row is None:
            raise AppError(ErrorCode.NOT_FOUND, 404, "That piece is not in this room.")
        room = space_planning.calibrate_room_size(mappers.detection_from_row(ref_row), reference_width_m,
                                                  image_width)
    else:
        room = space_planning.resolve_room_size(length_m, width_m, seen, image_width)
    views = mappers.wall_views(row)
    room = space_planning.refine_room_size(room, seen, image_width, views)
    if views:
        # Pieces seen only in the extra photos count for the space summary and the size advice too.
        probe = space_planning.LayoutPlan(room.length_m, room.width_m, space_planning.build_layout(
            room, detections, image_width, [], [], image_height=row.get("image_height")).items)
        for v in views:
            probe, new = space_planning.add_wall_view(probe, v)
            detections = detections + new
    summary = space_planning.summarise_space(room.length_m, room.width_m, detections,
                                             settings.high_occupancy_threshold)
    room_type, _, _ = mappers.room_type_of(row)
    known_type = room_type if room_type != "other" else None  # "other": keep the generic advice
    sizes = space_planning.suggest_sizes(room.length_m, room.width_m, detections, summary, known_type)
    openings = space_planning.build_openings(opening_boxes, image_width, room)
    main_furniture = [d for d in seen if d.class_name in FURNITURE]
    layout = space_planning.build_layout(room, main_furniture, image_width, sizes, openings,
                                         image_height=row.get("image_height"))
    for v in views:
        layout, _ = space_planning.add_wall_view(layout, v)
    # What the plan found no free place for: an extra is not offered, a basic piece says "no space".
    planned = {i.furniture_type for i in layout.items if i.status == "suggested"}
    sizes = [x for x in sizes if x.message.code != "size.extra" or x.furniture_type in planned]
    sizes = [x if not x.fits or x.furniture_type in planned else space_planning.no_space(x.furniture_type)
             for x in sizes]
    if saved_layout:
        # Keep the user's own plan; only add or remove what the corrected detections changed.
        room = space_planning.RoomSize(room.length_m, room.width_m, bool(row.get("dimensions_estimated")))
        layout = space_planning.reconcile_layout(_saved_plan(saved_layout), layout)
        occupied = sum(i.width_m * i.depth_m for i in layout.items if i.furniture_type != "rug")
        summary = space_planning.summarise_area(occupied, room.length_m, room.width_m,
                                                settings.high_occupancy_threshold)
    layout = apply_active_colour_set(layout, row.get("colour_sets"))
    arrangement = space_planning.suggest_arrangement(detections, image_width, summary, known_type)
    recs = colour_harmony.recommend_colours(colours)

    response = RecommendationResponse(
        analysis_id=str(analysis_id),
        room_length_m=room.length_m,
        room_width_m=room.width_m,
        dimensions_estimated=room.is_estimated,
        space_summary=SpaceSummary(**asdict(summary)),
        colour_recommendations=[ColourRecommendation(**asdict(r)) for r in recs],
        arrangement_suggestions=[ArrangementSuggestion(**asdict(a)) for a in arrangement],
        size_suggestions=[SizeSuggestion(**asdict(x)) for x in sizes],
        layout=LayoutPlan(**asdict(layout)),
    )
    await repository.save_recommendations(db, analysis_id, response.model_dump(mode="json"))
    if saved_layout:
        # Storing recommendations marks the layout "not edited"; it is still the user's.
        await repository.save_layout(db, analysis_id, response.layout.model_dump(mode="json"),
                                     response.space_summary.model_dump())
        response.layout_edited = True
    return response


async def recolour_preview(
    *, analysis_id: UUID, items: list[tuple[UUID, str]], db: SupabaseRest,
    ai_slots: asyncio.Semaphore, segmenter: ItemSegmenter | None = None,
) -> tuple[bytes, str]:
    """JPEG of the room photo with every listed item repainted in its own colour (e.g. the TV
    stand red AND the bed white), and the cut-outs used ("model" or "grabcut", one per item).
    Not stored: generated on demand."""
    rows = {o["id"]: o for o in await repository.list_furniture(db, analysis_id)}
    wanted = []
    for furniture_id, hex_code in items:
        row = rows.get(str(furniture_id))
        if row is None:
            raise AppError(ErrorCode.NOT_FOUND, 404)
        if row["class_name"] not in RECOLORABLE:
            raise AppError(ErrorCode.VALIDATION_ERROR, 422, "This item cannot be recoloured.")
        wanted.append((row, hex_code.upper()))
    analysis = await repository.get_analysis(db, analysis_id)
    photo = await db.download(analysis["image_path"])

    def box_of(o: dict) -> recolour.Box:
        return recolour.Box(float(o["bbox_x"]), float(o["bbox_y"]), float(o["bbox_width"]), float(o["bbox_height"]))

    def work() -> tuple[bytes, str]:
        with Image.open(io.BytesIO(photo)) as img:
            original = img.convert("RGB")
        out, methods = original, []
        # Bigger items first, so a small item on top of a big one (cushions on a sofa) is painted last.
        for row, hex_code in sorted(wanted, key=lambda w: -float(w[0]["bbox_width"]) * float(w[0]["bbox_height"])):
            box = box_of(row)
            others = [box_of(o) for oid, o in rows.items() if oid != row["id"]]
            # Cut-outs come from the untouched photo: a colour already changed must not confuse them.
            mask = segmenter.mask(original, (box.x, box.y, box.x + box.width, box.y + box.height),
                                  photo_key=str(analysis_id)) if segmenter else None
            out = recolour.recolour_item(out, box, hex_code, others, object_mask=mask)
            method = out.info.get("cutout", "grabcut")
            if method == "grabcut" and segmenter and segmenter.last_reason:
                method += f" ({segmenter.last_reason})"
            methods.append(method)
        buf = io.BytesIO()
        out.save(buf, format="JPEG", quality=85)
        return buf.getvalue(), ", ".join(methods)

    async with ai_slots:
        return await asyncio.to_thread(work)


# Where the floor starts in each photo (the detector's floor box), so it is found only once.
_FLOOR_TOPS: dict[str, float | None] = {}
_FLOOR_TOPS_MAX = 32


async def staged_photo(
    *, analysis_id: UUID, layout: LayoutPlan, db: SupabaseRest, ai_slots: asyncio.Semaphore,
    detector: FurnitureDetector, segmenter: ItemSegmenter | None, inpainter: Inpainter | None,
    moves: bool = True,
) -> tuple[bytes, staging.StagingResult]:
    """JPEG of the room photo showing the plan: pieces that stay keep their pixels, moved ones
    are cut out and put at their new place, removed ones are erased, new ones are drawn as 3D
    models (staging.py). Not stored: generated on demand from the plan the app sends."""
    from app.services.editing_service import check_layout

    check_layout(layout)
    analysis = await repository.get_analysis(db, analysis_id)
    photo = await db.download(analysis["image_path"])
    seen = [mappers.detection_from_row(d) for d in analysis.get("detected_furniture") or []]
    detections = [d for d in seen if d.class_name in FURNITURE]
    plan = _saved_plan(layout.model_dump(mode="json"))
    key = str(analysis_id)

    def work() -> tuple[bytes, staging.StagingResult]:
        with Image.open(io.BytesIO(photo)) as img:
            img.draft("RGB", (staging.STAGE_MAX_SIDE * 2, staging.STAGE_MAX_SIDE * 2))   # JPEG: decode smaller
            original = img.convert("RGB")
        # Phone photos are stored at full size (12 MP and more). The view is made at most
        # STAGE_MAX_SIDE wide: plenty for a phone screen, and it fits the server's 512 MB.
        scale = min(1.0, staging.STAGE_MAX_SIDE / max(original.size))
        found = detections
        if scale < 1.0:
            original = original.resize((round(original.width * scale), round(original.height * scale)),
                                       Image.LANCZOS)
            found = [replace(d, bbox_x=d.bbox_x * scale, bbox_y=d.bbox_y * scale, bbox_width=d.bbox_width * scale,
                             bbox_height=d.bbox_height * scale) for d in detections]
        if key not in _FLOOR_TOPS:
            try:
                _FLOOR_TOPS[key] = detector.floor_top(original)
            except AppError:
                _FLOOR_TOPS[key] = None          # no detector model: the plan's own rule is used
            while len(_FLOOR_TOPS) > _FLOOR_TOPS_MAX:
                _FLOOR_TOPS.pop(next(iter(_FLOOR_TOPS)))

        def mask_of(d):
            if segmenter is None:
                return None
            return segmenter.mask(original, (d.bbox_x, d.bbox_y, d.bbox_x + d.bbox_width, d.bbox_y + d.bbox_height),
                                  photo_key=f"{key}@{original.width}")

        def fill(rgb, hole):
            if inpainter is None:
                from app.ai.inpainting import opencv_fill
                return opencv_fill(rgb, hole)
            return inpainter.fill(rgb, hole)

        result = staging.stage(original, plan, found, floor_top=_FLOOR_TOPS[key], mask_of=mask_of, fill=fill,
                               moves=moves)
        buf = io.BytesIO()
        result.image.save(buf, format="JPEG", quality=85)
        return buf.getvalue(), result

    async with ai_slots:
        return await asyncio.to_thread(work)


# A piece's own colour in each room's photo (detection id -> #RRGGBB), so the photo is read once.
_PHOTO_COLOURS: dict[str, dict[str, str]] = {}
_PHOTO_COLOURS_MAX = 32
PHOTO_COLOUR_SIDE = 800              # the photo is read this small: enough for a median colour


async def _scene_colours(analysis_id: UUID, analysis: dict, plan: space_planning.LayoutPlan, db: SupabaseRest
                         ) -> tuple[dict[str, str], dict[str, str]]:
    """What the 3D view needs to colour the pieces the plan gives no colour (room_scene.py):
    the photo pieces' own colours, and the colours the room's chosen style gives each type."""
    wanted = {i.photo_id for i in plan.items if i.photo_id and not i.colour_hex}
    known = await _photo_colours(analysis_id, analysis, wanted, db)
    return known, _style_colours(analysis)


async def _photo_colours(analysis_id: UUID, analysis: dict, wanted: set[str], db: SupabaseRest) -> dict[str, str]:
    """Each photo piece's own colour (the middle of its box), by detection id; read from the
    photo once per room and kept (_PHOTO_COLOURS)."""
    from app.ai import room_scene

    key = str(analysis_id)
    known = _PHOTO_COLOURS.get(key, {})
    if wanted - set(known) and analysis.get("image_path"):
        rows = {str(d["id"]): d for d in analysis.get("detected_furniture") or [] if d.get("id") is not None}
        try:
            photo = await db.download(analysis["image_path"])
        except AppError:
            photo = None
        if photo is not None:
            def read() -> dict[str, str]:
                with Image.open(io.BytesIO(photo)) as img:
                    full = img.size
                    img.draft("RGB", (PHOTO_COLOUR_SIDE, PHOTO_COLOUR_SIDE))
                    small = img.convert("RGB")
                k = small.width / full[0]
                if max(small.size) > PHOTO_COLOUR_SIDE * 2:
                    small = small.resize((round(small.width / 2), round(small.height / 2)))
                    k /= 2
                pixels = np.asarray(small)
                return {i: room_scene.photo_colour(pixels, (float(d["bbox_x"]) * k, float(d["bbox_y"]) * k,
                                                            float(d["bbox_width"]) * k, float(d["bbox_height"]) * k))
                        for i, d in rows.items()}
            known = await asyncio.to_thread(read)
            _PHOTO_COLOURS[key] = known
            while len(_PHOTO_COLOURS) > _PHOTO_COLOURS_MAX:
                _PHOTO_COLOURS.pop(next(iter(_PHOTO_COLOURS)))
    return known


def _style_colours(analysis: dict) -> dict[str, str]:
    """The chosen style's first colour per furniture type (new pieces without a colour get it)."""
    style_colours: dict[str, str] = {}
    style = analysis.get("selected_style")
    if style in styles.ALL_STYLES:
        colours = [mappers.colour_from_row(c) for c in analysis.get("dominant_colours") or []]
        wall, floor = mappers.surfaces_from_row(analysis)
        if colours or wall or floor:                 # the picks are scored against the room's colours
            for pick in styles.style_picks(style, colours, wall, floor):
                style_colours.setdefault(pick.furniture_type, pick.hex_code)
    return style_colours


async def piece_colours(*, analysis_id: UUID, db: SupabaseRest) -> PieceColours:
    """What the 3D view colours a piece with when the plan gives it no colour (v1.29), so the 2D
    plan and the report can colour every piece the same way (room_scene.piece_colour):
    the photo piece's own colour, else the style's colour for a new piece, else the type's default."""
    from app.ai import room_scene

    analysis = await repository.get_analysis(db, analysis_id)
    ids = {str(d["id"]) for d in analysis.get("detected_furniture") or [] if d.get("id") is not None}
    photo = await _photo_colours(analysis_id, analysis, ids, db)
    return PieceColours(
        photo={i: h.upper() for i, h in photo.items() if i in ids},
        style={t: h.upper() for t, h in _style_colours(analysis).items()},
        defaults={t: h.upper() for t, h in room_scene.DEFAULT_COLOUR.items()},
        fallback=room_scene.FALLBACK_COLOUR,
    )


async def room_view(*, analysis_id: UUID, layout: LayoutPlan, view: str, db: SupabaseRest) -> bytes:
    """JPEG of the plan as a 3D room (room_view.py), in the photo's wall and floor colours.
    Kept for app versions before v1.26 (they show this picture); newer ones draw room_scene."""
    from app.ai import room_scene
    from app.ai import room_view as rv
    from app.services.editing_service import check_layout

    check_layout(layout)
    analysis = await repository.get_analysis(db, analysis_id)
    wall, floor = mappers.surfaces_from_row(analysis)
    plan = _saved_plan(layout.model_dump(mode="json"))
    photo_colours, style_colours = await _scene_colours(analysis_id, analysis, plan, db)
    plan = room_scene.with_colours(plan, photo_colours, style_colours)

    def work() -> bytes:
        image = rv.render(plan, view, wall_hex=wall.hex_code if wall else None,
                          floor_hex=floor.hex_code if floor else None)
        buf = io.BytesIO()
        image.save(buf, format="JPEG", quality=88)
        return buf.getvalue()

    return await asyncio.to_thread(work)


async def room_scene(*, analysis_id: UUID, layout: LayoutPlan, db: SupabaseRest) -> dict:
    """The plan as a 3D scene the app draws itself (room_scene.py): room, doors and windows, and
    every piece as coloured parts."""
    from app.ai import room_scene as rs
    from app.services.editing_service import check_layout

    check_layout(layout)
    analysis = await repository.get_analysis(db, analysis_id)
    wall, floor = mappers.surfaces_from_row(analysis)
    plan = _saved_plan(layout.model_dump(mode="json"))
    photo_colours, style_colours = await _scene_colours(analysis_id, analysis, plan, db)
    return rs.scene(plan, wall_hex=wall.hex_code if wall else None, floor_hex=floor.hex_code if floor else None,
                    photo_colours=photo_colours, style_colours=style_colours)


async def style_overview(*, analysis_id: UUID, db: SupabaseRest) -> StyleOverview:
    row = await repository.get_analysis(db, analysis_id)
    colours = [mappers.colour_from_row(c) for c in row.get("dominant_colours") or []]
    wall, floor = mappers.surfaces_from_row(row)
    return StyleOverview(
        matches=[StyleMatch(**asdict(m)) for m in styles.style_matches(colours)],
        wall_colour=mappers.dominant_colour_schema(wall) if wall else None,
        floor_colour=mappers.dominant_colour_schema(floor) if floor else None,
    )


async def style_recommendation(*, analysis_id: UUID, style: str, db: SupabaseRest) -> StyleRecommendation:
    row = await repository.get_analysis(db, analysis_id)
    colours = [mappers.colour_from_row(c) for c in row.get("dominant_colours") or []]
    wall, floor = mappers.surfaces_from_row(row)
    return StyleRecommendation(
        style=style,
        palette=styles.palette_hexes(style, colours),
        picks=[StylePick(**asdict(p)) for p in styles.style_picks(style, colours, wall, floor)],
    )

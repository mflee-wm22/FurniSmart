"""Space-aware size suggestion (FR6), arrangement suggestion (FR5) and a 2D
top-down layout plan.

Messages are returned as a stable `code` plus `params`, never as English
sentences, so the Flutter app can show them in the user's language (and old
History records follow a language change). Translations live in lib/l10n/.

Room size
    The user may type length x width. If not, the size is *estimated* from
    furniture whose real width is fairly standard (sofa ~2.1 m, bed ~1.6 m,
    55" TV ~1.2 m, ...): metres-per-pixel = known width / box width, then the
    visible image width is converted to metres. A single photo shows roughly
    one wall and part of the floor, so the estimate is clamped to 2.5-8 m and
    always flagged `is_estimated` so the app can label it.

Space model (unchanged from v1, RSW3 Objective 4)
    occupied_area  = sum(standard footprint of each detected item)
    occupancy_pct  = occupied_area / room_area x 100
    high_occupancy = occupancy_pct > threshold (60, RSW3 UD2 A2)

A new item fits when
    1. footprint <= 50% of the remaining area,
    2. long side  <= longer room side  - 0.6 m walkway,
    3. short side <= shorter room side - 0.6 m walkway.
"""

from dataclasses import dataclass, field, replace
from statistics import median

from app.ai.furniture_classes import (
    FURNITURE, OPENING_SCALE_WIDTH_M, OPENING_WIDTH_RANGE_M, OPENINGS,
)
from app.ai.furniture_detection import Detection

WALKWAY_M = 0.6
FREE_AREA_SHARE = 0.5
MIN_ESTIMATE_M = 2.5
MAX_ESTIMATE_M = 8.0
DEFAULT_ROOM_M = (4.0, 3.5)       # used when nothing in the photo gives a scale
SCALE_MIN_CONFIDENCE = 0.4
DEPTH_RATIO = 0.85                # typical room depth relative to the visible width

# Size ranges (size key, length m, width m), largest first. Size keys are
# translated in the app (e.g. "sofa_3_seater").
SIZE_RANGES: dict[str, list[tuple[str, float, float]]] = {
    "sofa": [("sofa_3_seater", 2.2, 0.95), ("sofa_2_seater", 1.6, 0.9), ("sofa_loveseat", 1.0, 0.85)],
    "bed": [("bed_queen", 2.0, 1.55), ("bed_super_single", 2.0, 1.1), ("bed_single", 1.9, 0.95)],
    "dining table": [("table_6_seater", 1.8, 0.9), ("table_4_seater", 1.2, 0.8), ("table_2_seater", 0.8, 0.8)],
    "coffee table": [("coffee_large", 1.2, 0.6), ("coffee_standard", 1.0, 0.5), ("coffee_side", 0.5, 0.5)],
    "wardrobe": [("wardrobe_3_door", 1.5, 0.6), ("wardrobe_2_door", 1.0, 0.6), ("wardrobe_1_door", 0.5, 0.55)],
    "chair": [("chair_lounge", 0.85, 0.8), ("chair_dining", 0.5, 0.5)],
    "bookshelf": [("bookshelf_wide", 1.2, 0.35), ("bookshelf_standard", 0.8, 0.3), ("bookshelf_narrow", 0.4, 0.3)],
    "desk": [("desk_large", 1.6, 0.75), ("desk_standard", 1.2, 0.6), ("desk_compact", 0.9, 0.5)],
    "tv stand": [("tv_stand_wide", 1.8, 0.45), ("tv_stand_standard", 1.4, 0.4), ("tv_stand_compact", 1.0, 0.35)],
    # Extras (v1.32): only suggested when the room has space to spare.
    "side table": [("side_table", 0.5, 0.5)],
    "armchair": [("armchair_single", 0.85, 0.85)],
    "rug": [("rug_medium", 2.0, 1.4), ("rug_small", 1.6, 1.0)],
    "lamp": [("floor_lamp", 0.4, 0.4)],
    "potted plant": [("plant_floor", 0.4, 0.4)],
}


@dataclass(frozen=True)
class Message:
    """A user-facing message as a translation key plus parameters."""
    code: str
    params: dict[str, str | int | float] = field(default_factory=dict)


@dataclass(frozen=True)
class RoomSize:
    length_m: float
    width_m: float
    is_estimated: bool


@dataclass(frozen=True)
class SpaceSummary:
    room_area_m2: float
    occupied_area_m2: float
    remaining_area_m2: float
    occupancy_pct: float
    high_occupancy: bool


@dataclass(frozen=True)
class SizeSuggestion:
    furniture_type: str
    size_label: str | None     # size key, translated in the app
    max_length_m: float | None
    max_width_m: float | None
    fits: bool
    message: Message


@dataclass(frozen=True)
class ArrangementSuggestion:
    scenario: str              # empty | furnished
    message: Message


@dataclass(frozen=True)
class LayoutItem:
    """One rectangle on the top-down plan. Coordinates in metres; (0, 0) is the
    far-left corner, x runs along the back wall (the wall seen in the photo),
    y runs from that wall towards the camera."""
    furniture_type: str
    x_m: float
    y_m: float
    width_m: float
    depth_m: float
    status: str                # existing | suggested
    colour_hex: str | None = None   # the colour the user gave this piece (#RRGGBB)
    # A piece seen in the main photo: which detection it is, and where the plan first put it.
    # The photo view (staging.py) compares that place with where the piece is now: moved or not.
    photo_id: str | None = None
    photo_x_m: float | None = None
    photo_y_m: float | None = None


@dataclass(frozen=True)
class Opening:
    """A door or window on one of the four walls of the plan.
    top/bottom run along x (top = the wall seen in the photo); left/right run along y.
    offset_m is the distance from the wall's first corner (left for top/bottom, top for left/right)."""
    kind: str                  # door | window
    wall: str                  # top | bottom | left | right
    offset_m: float
    width_m: float


@dataclass(frozen=True)
class LayoutPlan:
    room_length_m: float       # along x
    room_width_m: float        # along y
    items: list[LayoutItem]
    openings: list[Opening] = field(default_factory=list)


# ---------------------------------------------------------------------------
# Room size
# ---------------------------------------------------------------------------

def _reference_width_m(class_name: str) -> float | None:
    """Real-world width of something whose width is fairly standard (a sofa, a door, ...)."""
    if class_name in FURNITURE:
        return FURNITURE[class_name].photo_width_m
    return OPENING_SCALE_WIDTH_M.get(class_name)


def estimate_room_size(detections: list[Detection], image_width: int) -> RoomSize:
    scales = [
        ref / d.bbox_width
        for d in detections
        if (ref := _reference_width_m(d.class_name)) and d.confidence_score >= SCALE_MIN_CONFIDENCE
        and d.bbox_width >= 20
    ]
    if not scales:
        return RoomSize(*DEFAULT_ROOM_M, is_estimated=True)
    visible_width = median(scales) * image_width
    length = min(max(visible_width, MIN_ESTIMATE_M), MAX_ESTIMATE_M)
    width = min(max(length * DEPTH_RATIO, MIN_ESTIMATE_M), MAX_ESTIMATE_M)
    return RoomSize(round(length, 1), round(width, 1), is_estimated=True)


def calibrate_room_size(detection: Detection, real_width_m: float, image_width: int) -> RoomSize:
    """Room size from ONE piece whose real width the user measured.

    The piece is `real_width_m` wide and `bbox_width` pixels wide in a photo `image_width` pixels
    wide, so the photo shows `real_width_m * image_width / bbox_width` metres of the back wall.
    Same maths as the automatic estimate, but with a measured width instead of a typical one."""
    visible_width = real_width_m * image_width / max(detection.bbox_width, 1.0)
    length = min(max(visible_width, MIN_ESTIMATE_M), MAX_ESTIMATE_M)
    width = min(max(length * DEPTH_RATIO, MIN_ESTIMATE_M), MAX_ESTIMATE_M)
    return RoomSize(round(length, 1), round(width, 1), is_estimated=True)


def resolve_room_size(length_m: float | None, width_m: float | None,
                      detections: list[Detection], image_width: int) -> RoomSize:
    if length_m is not None and width_m is not None:
        return RoomSize(length_m, width_m, is_estimated=False)
    return estimate_room_size(detections, image_width)


# ---------------------------------------------------------------------------
# Space summary and sizes
# ---------------------------------------------------------------------------

def summarise_space(length_m: float, width_m: float, detections: list[Detection],
                    high_occupancy_threshold: float = 60.0) -> SpaceSummary:
    occupied = sum(FURNITURE[d.class_name].area_m2 for d in detections if d.class_name in FURNITURE)
    return summarise_area(occupied, length_m, width_m, high_occupancy_threshold)


def summarise_area(occupied_m2: float, length_m: float, width_m: float,
                   high_occupancy_threshold: float = 60.0) -> SpaceSummary:
    """Floor usage for a given occupied area (also used when the user resizes pieces)."""
    area = length_m * width_m
    occupancy = min(occupied_m2 / area * 100, 9999.99)  # capped to fit numeric(7,2)
    return SpaceSummary(
        room_area_m2=round(area, 2),
        occupied_area_m2=round(occupied_m2, 2),
        remaining_area_m2=round(max(area - occupied_m2, 0.0), 2),
        occupancy_pct=round(occupancy, 2),
        high_occupancy=occupancy > high_occupancy_threshold,
    )


def _fits(length: float, width: float, room_long: float, room_short: float, free_area: float) -> bool:
    return (length * width <= free_area * FREE_AREA_SHARE
            and length <= room_long - WALKWAY_M
            and width <= room_short - WALKWAY_M)


# What a room of each type should have, most important first (only types with a size table).
_STARTER_SET: dict[str, list[str]] = {
    "living_room": ["sofa", "coffee table", "tv stand", "bookshelf"],
    "bedroom": ["bed", "wardrobe", "desk", "bookshelf"],
    "study": ["desk", "chair", "bookshelf"],
    "dining_room": ["dining table", "chair"],
    "kitchen": ["dining table", "chair"],
}


# What a room of each type nearly always has. Left out because another tip already says it:
# the bed ("arr.check_bed"), the wardrobe ("arr.add_wardrobe") and dining chairs ("arr.dining_add_chairs").
_ESSENTIALS: dict[str, list[str]] = {
    "living_room": ["sofa"],
    "study": ["desk", "chair"],
    "dining_room": ["dining table"],
    "kitchen": ["refrigerator"],
}


# Nice-to-have pieces that make a room feel finished, most useful first (v1.32). Added after the
# basics, and only while the room stays roomy: everything planned may take at most
# EXTRA_MAX_OCCUPANCY of the floor (a rug lies under other pieces and takes none).
_EXTRAS: dict[str, list[str]] = {
    "living_room": ["side table", "rug", "armchair", "lamp", "potted plant"],
    "bedroom": ["side table", "lamp", "rug"],
    "study": ["lamp", "potted plant"],
    "dining_room": ["potted plant"],
}
EXTRA_MAX_OCCUPANCY = 0.45
MAX_EXTRAS = 4


def _extras_to_suggest(detections: list[Detection], basics: list[str], room_type: str | None) -> list[str]:
    """Which extras make sense here: not already in the room, and with what they go with."""
    present = [d.class_name for d in detections]
    have = set(present) | set(basics)
    out = []
    for t in _EXTRAS.get(room_type or "", []):
        if t in present:
            continue
        if t == "side table" and (not {"sofa", "bed"} & have or present.count("coffee table") >= 2):
            continue        # beside a sofa or bed; a 2nd coffee table already plays that part
        if t == "armchair" and ("sofa" not in have or {"armchair", "chair"} & set(present)):
            continue        # goes with a sofa; a chair already in the room plays that part
        if t == "rug" and not {"sofa", "bed"} & have:
            continue
        out.append(t)
    return out


def _types_to_suggest(detections: list[Detection], room_area: float, room_type: str | None = None) -> list[str]:
    present = {d.class_name for d in detections}
    if room_type in _STARTER_SET:
        return [t for t in _STARTER_SET[room_type] if t not in present][:4]
    if not detections:
        if room_area < 9:
            return ["bed", "wardrobe", "desk"]
        if room_area <= 20:
            return ["sofa", "coffee table", "tv stand"]
        return ["sofa", "coffee table", "tv stand", "dining table"]

    wanted: list[str] = []

    def want(item: str) -> None:
        if item not in present and item not in wanted:
            wanted.append(item)

    if "sofa" in present or "armchair" in present:
        want("coffee table")
        want("tv stand")
    if "bed" in present:
        want("wardrobe")
    if "tv" in present:
        want("tv stand")
    if "desk" in present:
        want("chair")
    if "dining table" in present:
        want("chair")
    if "bed" not in present:
        for item in ("sofa", "coffee table", "bookshelf"):
            want(item)
    else:
        want("desk")
        want("bookshelf")
    return wanted[:4]


def no_space(ftype: str) -> SizeSuggestion:
    return SizeSuggestion(ftype, None, None, None, False, Message("size.no_space", {"furniture": ftype}))


def suggest_sizes(length_m: float, width_m: float, detections: list[Detection],
                  summary: SpaceSummary, room_type: str | None = None) -> list[SizeSuggestion]:
    room_long, room_short = max(length_m, width_m), min(length_m, width_m)
    results: list[SizeSuggestion] = []
    free = summary.remaining_area_m2
    for ftype in _types_to_suggest(detections, summary.room_area_m2, room_type):
        chosen = next((o for o in SIZE_RANGES[ftype]
                       if _fits(o[1], o[2], room_long, room_short, free)), None)
        if chosen:
            key, l, w = chosen
            free -= l * w
            results.append(SizeSuggestion(
                ftype, key, l, w, True,
                Message("size.fits", {"size": key, "length": l, "width": w,
                                      "walkway_cm": int(WALKWAY_M * 100)}),
            ))
        else:
            results.append(no_space(ftype))
    # Extras: only while the floor stays roomy, and never reported as "no space" (they are optional).
    planned = summary.occupied_area_m2 + sum(x.max_length_m * x.max_width_m for x in results if x.fits)
    room_area = max(summary.room_area_m2, 1e-6)
    added = 0
    for ftype in _extras_to_suggest(detections, [x.furniture_type for x in results if x.fits], room_type):
        if added >= MAX_EXTRAS:
            break
        for key, length, width in SIZE_RANGES[ftype]:
            area = 0.0 if ftype == "rug" else length * width
            if (length <= room_long - WALKWAY_M and width <= room_short - WALKWAY_M
                    and (planned + area) / room_area <= EXTRA_MAX_OCCUPANCY):
                planned += area
                added += 1
                results.append(SizeSuggestion(ftype, key, length, width, True, Message(
                    "size.extra", {"size": key, "length": length, "width": width})))
                break
    return results


# ---------------------------------------------------------------------------
# Arrangement tips
# ---------------------------------------------------------------------------

def _horizontal_position(d: Detection, image_width: int) -> str:
    centre = (d.bbox_x + d.bbox_width / 2) / max(image_width, 1)
    if centre < 1 / 3:
        return "left"
    if centre > 2 / 3:
        return "right"
    return "centre"


def suggest_arrangement(detections: list[Detection], image_width: int,
                        summary: SpaceSummary | None,
                        room_type: str | None = None) -> list[ArrangementSuggestion]:
    if not detections:
        return _empty_room(summary, room_type)

    counts: dict[str, int] = {}
    for d in detections:
        counts[d.class_name] = counts.get(d.class_name, 0) + 1
    best = {}
    for d in detections:  # detections are sorted by confidence, keep the first of each class
        best.setdefault(d.class_name, d)

    tips: list[Message] = []
    if summary and summary.high_occupancy:
        tips.append(Message("arr.high_occupancy"))

    seat = "sofa" if "sofa" in counts else ("armchair" if "armchair" in counts else None)
    if room_type == "bedroom" and "bed" not in counts:
        # The most common detector mistake is a bed called a sofa: say so instead of giving living-room advice.
        tips.append(Message("arr.check_bed"))
        seat = None
    if room_type in ("study", "dining_room", "kitchen"):
        seat = None  # no sofa and TV advice for a room that is not a lounge
    if seat:
        tips.append(Message("arr.sofa_coffee_table",
                            {"furniture": seat, "side": _horizontal_position(best[seat], image_width)}))
        if "tv" in counts:
            tips.append(Message("arr.tv_opposite_sofa"))
        else:
            tips.append(Message("arr.add_tv_wall"))
        if "rug" not in counts:
            tips.append(Message("arr.add_rug"))
    if "tv" in counts and "tv stand" not in counts and "cabinet" not in counts:
        tips.append(Message("arr.tv_needs_stand"))
    if "bed" in counts:
        tips.append(Message("arr.bed_clearance"))
        if "wardrobe" not in counts:
            tips.append(Message("arr.add_wardrobe"))
        if "lamp" not in counts and "side table" not in counts:
            tips.append(Message("arr.bedside"))
    if "dining table" in counts:
        chairs = counts.get("chair", 0)
        if chairs < 4:
            tips.append(Message("arr.dining_add_chairs", {"count": chairs}))
        else:
            tips.append(Message("arr.dining_clearance"))
    if "desk" in counts:
        tips.append(Message("arr.desk_light"))
    if counts.get("cabinet", 0) + counts.get("bookshelf", 0) + counts.get("wardrobe", 0) >= 3:
        tips.append(Message("arr.storage_heavy"))
    for needed in _ESSENTIALS.get(room_type or "", []):
        if needed not in counts:
            # A real room of this kind nearly always has it: it was probably missed, or is missing.
            tips.append(Message("arr.missing_essential", {"room": room_type, "furniture": needed}))
    if "lamp" not in counts and seat:
        tips.append(Message("arr.add_lamp"))
    if "potted plant" not in counts:
        tips.append(Message("arr.add_plant"))

    return [ArrangementSuggestion("furnished", t) for t in tips]


def _empty_room(summary: SpaceSummary | None, room_type: str | None = None) -> list[ArrangementSuggestion]:
    tips = [Message("arr.empty_start")]
    area = summary.room_area_m2 if summary else 15.0
    if room_type in ("bedroom", "study"):
        tips += [Message("arr.empty_compact"), Message("arr.empty_storage")]
    elif room_type in ("living_room", "dining_room", "kitchen"):
        tips += [Message("arr.empty_living"), Message("arr.empty_walkway")]
    elif area < 9:
        tips += [Message("arr.empty_compact"), Message("arr.empty_storage")]
    elif area <= 20:
        tips += [Message("arr.empty_living"), Message("arr.empty_walkway")]
    else:
        tips += [Message("arr.empty_two_zones"), Message("arr.empty_rug_zones")]
    return [ArrangementSuggestion("empty", t) for t in tips]


# ---------------------------------------------------------------------------
# 2D top-down layout plan
# ---------------------------------------------------------------------------

def _dims(ftype: str, sizes: dict[str, SizeSuggestion]) -> tuple[float, float]:
    s = sizes.get(ftype)
    if s and s.fits and s.max_length_m and s.max_width_m:
        return s.max_length_m, s.max_width_m
    spec = FURNITURE[ftype]
    return spec.along_wall_m, spec.depth_m


def _overlaps(a: LayoutItem, b: LayoutItem, gap: float = 0.05) -> bool:
    return not (a.x_m + a.width_m + gap <= b.x_m or b.x_m + b.width_m + gap <= a.x_m
                or a.y_m + a.depth_m + gap <= b.y_m or b.y_m + b.depth_m + gap <= a.y_m)


def _clamp_item(item: LayoutItem, length: float, width: float) -> LayoutItem:
    w, d = min(item.width_m, length), min(item.depth_m, width)
    x = min(max(item.x_m, 0.0), length - w)
    y = min(max(item.y_m, 0.0), width - d)
    return LayoutItem(item.furniture_type, round(x, 2), round(y, 2), round(w, 2), round(d, 2), item.status)


def build_openings(detections: list[Detection], image_width: int, room: RoomSize) -> list[Opening]:
    """Doors and windows seen in the photo, placed on the walls of the plan.

    The photo mostly shows the back wall, so a box in the middle of the picture goes on the
    top wall at the same left-right position. A box cut off by the left or right picture edge
    is on the left or right wall. Widths come from the box width relative to the picture,
    clamped to realistic door and window sizes."""
    L, W = room.length_m, room.width_m
    found: list[Opening] = []
    for d in sorted(detections, key=lambda d: -d.confidence_score):
        if d.class_name not in OPENINGS:
            continue
        lo, hi = OPENING_WIDTH_RANGE_M[d.class_name]
        cx = (d.bbox_x + d.bbox_width / 2) / max(image_width, 1)
        if cx < 0.08 or cx > 0.92:
            wall, run = ("left" if cx < 0.08 else "right"), W
            centre = 0.4 * W
        else:
            wall, run = "top", L
            centre = cx * L
        width = min(max(d.bbox_width / max(image_width, 1) * L, lo), min(hi, run))
        offset = min(max(centre - width / 2, 0.0), run - width)
        candidate = Opening(d.class_name, wall, round(offset, 2), round(width, 2))
        overlaps = any(o.wall == wall and o.offset_m < candidate.offset_m + candidate.width_m
                       and candidate.offset_m < o.offset_m + o.width_m for o in found)
        if not overlaps:
            found.append(candidate)
    return found


def door_swing(o: Opening, length_m: float, width_m: float) -> tuple[float, float, float, float]:
    """Floor area (x, y, w, d) that must stay clear in front of a door so it can open."""
    w = o.width_m
    if o.wall == "top":
        return o.offset_m, 0.0, w, w
    if o.wall == "bottom":
        return o.offset_m, width_m - w, w, w
    if o.wall == "left":
        return 0.0, o.offset_m, w, w
    return length_m - w, o.offset_m, w, w


BACK_WALL_FOOT = 0.62      # where the foot of the back wall usually is in a photo (0 = top, 1 = bottom)
WALL_SNAP_M = 0.4          # a piece this close to a wall is put against it


def build_layout(room: RoomSize, detections: list[Detection], image_width: int,
                 sizes: list[SizeSuggestion], openings: list[Opening] | None = None,
                 image_height: int | None = None,
                 origins: list[tuple[Detection, LayoutItem]] | None = None) -> LayoutPlan:
    """Place existing items where the photo shows them and add the suggested items with simple rules.

    Left and right come from where the piece is across the photo. With `image_height`, front and
    back come from where the piece touches the floor: the lower that is in the photo, the closer
    to the camera. The pieces already in the room therefore keep the arrangement the user sees;
    only the ADDED suggestions follow interior rules. (Rearranging everything is "Arrange for me".)
    Without `image_height` every wall piece goes on the back wall.
    `origins`, when given, receives (detection, the plan piece made from it) for every piece
    seen in the photo: the photo view (staging.py) uses it to tell which pieces the user moved."""
    L, W = room.length_m, room.width_m
    foot_of = {id(d): (d.bbox_y + d.bbox_height) / image_height for d in detections} if image_height else {}
    # The farthest piece shows where the back wall's foot is in this particular photo.
    feet = [foot_of[id(d)] for d in detections if d.class_name != "rug" and id(d) in foot_of]
    back_foot = min(min(feet), BACK_WALL_FOOT) if feet else BACK_WALL_FOOT

    def depth_y(d: Detection, dep: float) -> float | None:
        """Where the piece's back edge is, from where its foot is in the photo (None: unknown)."""
        if id(d) not in foot_of:
            return None
        t = min(max((foot_of[id(d)] - back_foot) / max(1 - back_foot, 0.05), 0.0), 1.0)
        y = min(max(t * W - dep, 0.0), max(W - dep, 0.0))
        if y < WALL_SNAP_M:
            return 0.0
        if y > W - dep - WALL_SNAP_M:
            return max(W - dep, 0.0)
        return y
    size_map = {s.furniture_type: s for s in sizes}
    placed: list[LayoutItem] = []
    openings = openings or []
    # The space in front of every door stays free, so nothing is planned where the door swings.
    swings = [LayoutItem("door", *door_swing(o, L, W), "existing") for o in openings if o.kind == "door"]

    def try_place(item: LayoutItem) -> LayoutItem | None:
        item = _clamp_item(item, L, W)
        if item.width_m <= 0 or item.depth_m <= 0:
            return None
        if item.furniture_type in ("rug",):  # rugs lie under other furniture
            placed.append(item)
            return item
        # Slide right, then left, in 10 cm steps until there is no overlap.
        for shift in [0.0] + [s * 0.1 * k for k in range(1, int(L * 10) + 1) for s in (1, -1)]:
            moved = _clamp_item(LayoutItem(item.furniture_type, item.x_m + shift, item.y_m,
                                           item.width_m, item.depth_m, item.status), L, W)
            if (not any(_overlaps(moved, p) for p in placed if p.furniture_type != "rug")
                    and not any(_overlaps(moved, sw, gap=0.0) for sw in swings)):
                placed.append(moved)
                return moved
        # No room along its row: the nearest free spot anywhere. A piece the user can see in the
        # photo (or added by hand) is never dropped from the plan; if the room is really full it
        # goes where it was and the layout check flags the overlap.
        spot = _free_spot(item, placed, L, W, swings)
        if spot is None and item.status == "suggested":
            return None     # a new piece is only an idea: never planned on top of another one
        chosen = spot if spot is not None else item
        placed.append(chosen)
        return chosen

    corner_slots = [(0.0, 0.0), (L, 0.0), (0.0, W), (L, W)]
    corners_used = 0

    for d in sorted(detections, key=lambda d: -FURNITURE[d.class_name].area_m2):
        spec = FURNITURE[d.class_name]
        if spec.placement in ("none", "flat"):
            continue
        w, dep = spec.along_wall_m, spec.depth_m
        centre_ratio = (d.bbox_x + d.bbox_width / 2) / max(image_width, 1)
        x = centre_ratio * L - w / 2
        if spec.placement == "corner":
            cx, cy = corner_slots[corners_used % 4]
            corners_used += 1
            item = LayoutItem(d.class_name, cx - (w if cx else 0), cy - (dep if cy else 0), w, dep, "existing")
        elif spec.placement == "wall":
            y = depth_y(d, dep)
            item = LayoutItem(d.class_name, x, 0.0 if y is None else y, w, dep, "existing")
        elif spec.placement == "under":
            y = depth_y(d, dep)
            item = LayoutItem(d.class_name, x, W / 2 - dep / 2 if y is None else y, w, dep, "existing")
        else:  # free-standing: where the photo puts it, else the middle band of the room
            y = depth_y(d, dep)
            item = LayoutItem(d.class_name, x, W * 0.45 if y is None else y, w, dep, "existing")
        placed_item = try_place(item)
        if placed_item is not None:
            if d.source_id is not None:
                # Remember where the photo put it, for the photo view of the plan.
                marked = replace(placed_item, photo_id=d.source_id, photo_x_m=placed_item.x_m,
                                 photo_y_m=placed_item.y_m)
                placed[next(k for k, p in enumerate(placed) if p is placed_item)] = marked
                placed_item = marked
            if origins is not None:
                origins.append((d, placed_item))

    anchor = next((p for p in placed if p.furniture_type in ("sofa", "armchair", "bed")), None)

    def clear(item: LayoutItem) -> bool:
        if (item.x_m < -1e-6 or item.y_m < -1e-6
                or item.x_m + item.width_m > L + 1e-6 or item.y_m + item.depth_m > W + 1e-6):
            return False
        return (not any(_overlaps(item, p) for p in placed if p.furniture_type != "rug")
                and not any(_overlaps(item, sw, gap=0.0) for sw in swings))

    def first_clear(cands: list[LayoutItem]) -> LayoutItem | None:
        for c in cands:
            c = replace(c, x_m=round(c.x_m, 2), y_m=round(c.y_m, 2))
            if clear(c):
                placed.append(c)
                return c
        return None

    def beside(ref: LayoutItem, ftype: str, w: float, dep: float, gap: float) -> list[LayoutItem]:
        """Spots at both ends of `ref` along its long side, lined up with its back."""
        if ref.width_m >= ref.depth_m:
            y = ref.y_m if ref.y_m < W / 2 else ref.y_m + ref.depth_m - dep
            return [LayoutItem(ftype, ref.x_m + ref.width_m + gap, y, w, dep, "suggested"),
                    LayoutItem(ftype, ref.x_m - gap - w, y, w, dep, "suggested")]
        x = ref.x_m if ref.x_m < L / 2 else ref.x_m + ref.width_m - w
        return [LayoutItem(ftype, x, ref.y_m + ref.depth_m + gap, w, dep, "suggested"),
                LayoutItem(ftype, x, ref.y_m - gap - dep, w, dep, "suggested")]

    def corners(ftype: str, w: float, dep: float) -> list[LayoutItem]:
        return [LayoutItem(ftype, x, y, w, dep, "suggested")
                for x, y in ((0.0, 0.0), (L - w, 0.0), (0.0, W - dep), (L - w, W - dep))]

    def nearest(types: tuple[str, ...], to: LayoutItem | None) -> LayoutItem | None:
        found = [p for p in placed if p.furniture_type in types]
        if not found or to is None:
            return found[0] if found else None
        return min(found, key=lambda p: abs(p.x_m + p.width_m / 2 - to.x_m - to.width_m / 2)
                   + abs(p.y_m + p.depth_m / 2 - to.y_m - to.depth_m / 2))

    for s in sizes:
        if not s.fits:
            continue
        ftype = s.furniture_type
        w, dep = _dims(ftype, size_map)
        if ftype == "coffee table" and anchor:
            x = anchor.x_m + anchor.width_m / 2 - w / 2
            try_place(LayoutItem(ftype, x, anchor.y_m + anchor.depth_m + 0.45, w, dep, "suggested"))
        elif ftype == "tv stand":
            # Opposite the sofa: against the wall nearest the camera.
            x = (anchor.x_m + anchor.width_m / 2 - w / 2) if anchor else L / 2 - w / 2
            try_place(LayoutItem(ftype, x, W - dep, w, dep, "suggested"))
        elif ftype in ("sofa", "bed", "wardrobe", "bookshelf", "desk"):
            y = 0.0 if ftype in ("sofa", "bed") else W - dep if ftype == "wardrobe" else 0.0
            x = L / 2 - w / 2 if ftype in ("sofa", "bed") else 0.0
            item = try_place(LayoutItem(ftype, x, y, w, dep, "suggested"))
            if item and ftype in ("sofa", "bed") and anchor is None:
                anchor = item
        # Extras only go where they belong; with no such place free they are left out (and not offered).
        elif ftype == "side table":   # at an end of the sofa or bed
            ref = nearest(("sofa", "bed"), None)
            first_clear(beside(ref, ftype, w, dep, 0.05) if ref else [])
        elif ftype == "lamp":         # at an end of the sofa, bed or desk, else in a corner
            ref = nearest(("sofa", "bed", "desk"), None)
            first_clear((beside(ref, ftype, w, dep, 0.05) if ref else []) + corners(ftype, w, dep))
        elif ftype == "potted plant":
            first_clear(corners(ftype, w, dep)[::-1])
        elif ftype == "armchair":     # beside the coffee table, facing into the sitting area
            ref = nearest(("coffee table",), anchor) or anchor
            if ref is not None:
                cands = beside(ref, ftype, w, dep, 0.3)
                if ref.width_m >= ref.depth_m:   # line up with the middle of the table, not its back
                    cands = [replace(c, y_m=ref.y_m + ref.depth_m / 2 - dep / 2) for c in cands]
                else:
                    cands = [replace(c, x_m=ref.x_m + ref.width_m / 2 - w / 2) for c in cands]
                first_clear(cands)
        elif ftype == "rug":          # under the coffee table and the front of the sofa, or under the bed
            ref = nearest(("coffee table",), anchor) or anchor
            if ref is not None:
                along_x = (anchor or ref).width_m >= (anchor or ref).depth_m
                rw, rd = (w, dep) if along_x else (dep, w)
                cx, cy = ref.x_m + ref.width_m / 2, ref.y_m + ref.depth_m / 2
                placed.append(_clamp_item(LayoutItem(ftype, cx - rw / 2, cy - rd / 2, rw, rd, "suggested"), L, W))
        else:  # chairs, dining table, etc.
            try_place(LayoutItem(ftype, L / 2 - w / 2, W * 0.55, w, dep, "suggested"))

    return LayoutPlan(round(L, 2), round(W, 2), placed, list(openings))


def _free_spot(item: LayoutItem, others: list[LayoutItem], length: float, width: float,
               swings: list[LayoutItem]) -> LayoutItem | None:
    """The free place nearest to where `item` wants to be, scanning in 10 cm steps."""
    w, d = min(item.width_m, length), min(item.depth_m, width)
    best: tuple[float, LayoutItem] | None = None
    steps_x, steps_y = int((length - w) / 0.1) + 1, int((width - d) / 0.1) + 1
    for ix in range(max(steps_x, 1)):
        for iy in range(max(steps_y, 1)):
            x, y = min(ix * 0.1, length - w), min(iy * 0.1, width - d)
            cand = LayoutItem(item.furniture_type, round(x, 2), round(y, 2), round(w, 2), round(d, 2),
                              item.status, item.colour_hex)
            if any(_overlaps(cand, o) for o in others if o.furniture_type != "rug"):
                continue
            if any(_overlaps(cand, sw, gap=0.0) for sw in swings):
                continue
            distance = (x - item.x_m) ** 2 + (y - item.y_m) ** 2
            if best is None or distance < best[0]:
                best = (distance, cand)
    return best[1] if best else None


def reconcile_layout(old: LayoutPlan, fresh: LayoutPlan) -> LayoutPlan:
    """Bring the user's own layout in line with corrected detections WITHOUT throwing the edits away.

    `fresh` is what the detections would give now. For every furniture type the number of
    pieces that exist in the room is compared:
      * more now  -> the new pieces are added, at the nearest free spot to where the photo puts them;
      * fewer now -> the surplus pieces are removed (the last of that type);
      * a suggested piece of a type that now exists for real is dropped (no longer needed).
    Everything else (positions, sizes, colours, doors, windows, the room size) stays as the user left it."""
    L, W = old.room_length_m, old.room_width_m
    swings = [LayoutItem("door", *door_swing(o, L, W), "existing") for o in old.openings if o.kind == "door"]

    def existing(plan: LayoutPlan, ftype: str) -> list[LayoutItem]:
        return [i for i in plan.items if i.furniture_type == ftype and i.status == "existing"]

    items = list(old.items)
    grown: set[str] = set()
    for ftype in sorted({i.furniture_type for i in old.items + fresh.items if i.status == "existing"}):
        have, want = existing(old, ftype), existing(fresh, ftype)
        if len(want) < len(have):
            for victim in have[len(want):][::-1]:
                items.remove(victim)
        elif len(want) > len(have):
            for wanted in want[len(have):]:
                spot = _free_spot(wanted, items, L, W, swings)
                if spot is not None:
                    items.append(spot)
                    grown.add(ftype)
    items = [i for i in items if not (i.status == "suggested" and i.furniture_type in grown)]
    return LayoutPlan(L, W, items, list(old.openings))


# ---------------------------------------------------------------------------
# Extra photos of the other walls (v1.13)
# ---------------------------------------------------------------------------

DUPLICATE_DISTANCE_M = 1.0   # same type within this distance on the plan = the same piece seen twice


@dataclass(frozen=True)
class WallView:
    """An extra photo of one other wall: left, right or bottom (behind the main photo's camera)."""
    wall: str
    detections: list[Detection]
    image_width: int
    image_height: int


def _visible_width_m(detections: list[Detection], image_width: int) -> float | None:
    """How many metres of wall the photo shows, from pieces of standard width (None: no clue)."""
    scales = [ref / d.bbox_width for d in detections
              if (ref := _reference_width_m(d.class_name)) and d.confidence_score >= SCALE_MIN_CONFIDENCE
              and d.bbox_width >= 20]
    return median(scales) * image_width if scales else None


def refine_room_size(room: RoomSize, main_detections: list[Detection], main_width: int,
                     views: list[WallView]) -> RoomSize:
    """An estimated room size made better by the extra photos: a left or right photo shows the
    room's width (y) directly, instead of guessing it as 85 % of the length; a bottom photo is a
    second look at the length (x)."""
    if not room.is_estimated or not views:
        return room
    length, width = room.length_m, room.width_m
    sides = [w for v in views if v.wall in ("left", "right")
             if (w := _visible_width_m(v.detections, v.image_width))]
    if sides:
        width = median(sides)
    back = [w for v in views if v.wall == "bottom" if (w := _visible_width_m(v.detections, v.image_width))]
    main = _visible_width_m(main_detections, main_width)
    if back:
        length = median(back + ([main] if main else []))
    clamp = lambda m: round(min(max(m, MIN_ESTIMATE_M), MAX_ESTIMATE_M), 1)  # noqa: E731
    return RoomSize(clamp(length), clamp(width), is_estimated=True)


def _from_view(wall: str, L: float, W: float, x: float, y: float, w: float, d: float
               ) -> tuple[float, float, float, float]:
    """A rectangle in the photo's own frame (its wall on top, x from the viewer's left, y away from
    the wall) to the main plan. Facing the left wall, the viewer's left is the plan's bottom;
    facing the right wall, it is the plan's top."""
    if wall == "bottom":
        return L - x - w, W - y - d, w, d
    if wall == "left":
        return y, W - x - w, d, w
    return L - y - d, x, d, w   # right


def add_wall_view(plan: LayoutPlan, view: WallView) -> tuple[LayoutPlan, list[Detection]]:
    """Put the furniture, doors and windows of an extra photo along its wall of the plan.
    A piece that is already on the plan (same type, nearby) is not added twice.
    Returns the new plan and the detections that were new pieces."""
    L, W = plan.room_length_m, plan.room_width_m
    run, depth = (W, L) if view.wall in ("left", "right") else (L, W)
    local_room = RoomSize(run, depth, is_estimated=True)
    furniture = [d for d in view.detections if d.class_name in FURNITURE]
    local = build_layout(local_room, furniture, view.image_width, [], [], image_height=view.image_height)

    items = list(plan.items)
    added: list[Detection] = []
    # build_layout keeps the order of the detections it places (largest first): pair them again.
    order = sorted(furniture, key=lambda d: -FURNITURE[d.class_name].area_m2)
    placeable = [d for d in order if FURNITURE[d.class_name].placement not in ("none", "flat")]
    for det, li in zip(placeable, local.items):
        x, y, w, d = _from_view(view.wall, L, W, li.x_m, li.y_m, li.width_m, li.depth_m)
        cand = LayoutItem(li.furniture_type, round(x, 2), round(y, 2), round(w, 2), round(d, 2), "existing")
        cx, cy = x + w / 2, y + d / 2
        if any(i.furniture_type == cand.furniture_type and i.status == "existing"
               and ((i.x_m + i.width_m / 2 - cx) ** 2 + (i.y_m + i.depth_m / 2 - cy) ** 2) ** 0.5 < DUPLICATE_DISTANCE_M
               for i in items):
            continue   # the same piece, also seen in another photo
        cand = _clamp_item(cand, L, W)
        if cand.furniture_type != "rug" and any(_overlaps(cand, i) for i in items if i.furniture_type != "rug"):
            spot = _free_spot(cand, items, L, W, [])
            cand = spot if spot is not None else cand
        items.append(cand)
        added.append(det)

    openings = list(plan.openings)
    wall_len = W if view.wall in ("left", "right") else L
    for o in build_openings([d for d in view.detections if d.class_name in OPENINGS], view.image_width, local_room):
        if o.wall != "top":
            continue   # cut off at the photo's edge: which wall it is on is unclear
        offset = o.offset_m if view.wall == "right" else wall_len - o.offset_m - o.width_m
        new = Opening(o.kind, view.wall, round(max(offset, 0.0), 2), o.width_m)
        if not any(e.wall == new.wall and e.offset_m < new.offset_m + new.width_m and new.offset_m < e.offset_m + e.width_m
                   for e in openings):
            openings.append(new)
    return LayoutPlan(plan.room_length_m, plan.room_width_m, items, openings), added

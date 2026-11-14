"""Space-aware size suggestion (FR6) and rule-based arrangement suggestion (FR5).

A single photo has no depth information, so the floor area of each detected
item is estimated from a *standard footprint* for its class (RSW3 Objective 4:
"rather than attempting to measure distances from a photograph"). The
bounding boxes are only used for left/centre/right position hints.

Space model
    room_area      = length x width
    occupied_area  = sum(standard footprint of each detected item)
    occupancy_pct  = occupied_area / room_area x 100
    remaining_area = room_area - occupied_area
    high_occupancy = occupancy_pct > 60          (RSW3 UD2 A2, configurable)

A new item "fits" when
    1. its footprint <= 50% of remaining_area  (the other half stays free as
       walking space; interior guidelines keep roughly 40-60% of floor clear),
    2. its long side  <= longer room side  - 0.6 m   (one 60 cm walkway), and
    3. its short side <= shorter room side - 0.6 m.
The largest size (large > medium > small) that fits is suggested.
"""

from dataclasses import dataclass

from app.ai.furniture_detection import Detection

WALKWAY_M = 0.6
FREE_AREA_SHARE = 0.5

# Typical floor footprint (m^2) of each detectable class.
STANDARD_FOOTPRINT_M2: dict[str, float] = {
    "sofa": 1.9,          # 3-seater ~2.1 x 0.9 m
    "chair": 0.36,        # 0.6 x 0.6 m
    "bed": 3.0,           # queen ~2.0 x 1.5 m
    "dining table": 1.4,  # 4-seater ~1.4 x 0.9 m (+ chairs counted separately)
    "tv": 0.6,            # media unit ~1.5 x 0.4 m
    "potted plant": 0.16, # 0.4 x 0.4 m
}

# Size ranges (label, length m, width m), largest first.
SIZE_RANGES: dict[str, list[tuple[str, float, float]]] = {
    "sofa": [("3-seater sofa", 2.2, 0.95), ("2-seater sofa", 1.6, 0.9), ("armchair / loveseat", 1.0, 0.85)],
    "bed": [("queen bed", 2.0, 1.55), ("super single bed", 2.0, 1.1), ("single bed", 1.9, 0.95)],
    "dining table": [("6-seater dining table", 1.8, 0.9), ("4-seater dining table", 1.2, 0.8),
                     ("2-seater round table", 0.8, 0.8)],
    "coffee table": [("large coffee table", 1.2, 0.6), ("standard coffee table", 1.0, 0.5),
                     ("small side table", 0.5, 0.5)],
    "wardrobe": [("3-door wardrobe", 1.5, 0.6), ("2-door wardrobe", 1.0, 0.6), ("1-door wardrobe", 0.5, 0.55)],
    "chair": [("lounge chair", 0.85, 0.8), ("dining / desk chair", 0.5, 0.5)],
}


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
    size_label: str | None
    max_length_m: float | None
    max_width_m: float | None
    fits: bool
    message: str


@dataclass(frozen=True)
class ArrangementSuggestion:
    scenario: str  # empty | furnished
    message: str


def summarise_space(length_m: float, width_m: float, detections: list[Detection],
                    high_occupancy_threshold: float = 60.0) -> SpaceSummary:
    area = length_m * width_m
    occupied = sum(STANDARD_FOOTPRINT_M2.get(d.class_name, 0.0) for d in detections)
    # Capped so absurd inputs still fit the numeric(7,2) column.
    occupancy = min(occupied / area * 100, 9999.99)
    return SpaceSummary(
        room_area_m2=round(area, 2),
        occupied_area_m2=round(occupied, 2),
        remaining_area_m2=round(max(area - occupied, 0.0), 2),
        occupancy_pct=round(occupancy, 2),
        high_occupancy=occupancy > high_occupancy_threshold,
    )


def _fits(length: float, width: float, room_long: float, room_short: float, free_area: float) -> bool:
    return (length * width <= free_area * FREE_AREA_SHARE
            and length <= room_long - WALKWAY_M
            and width <= room_short - WALKWAY_M)


def _types_to_suggest(detections: list[Detection], room_area: float) -> list[str]:
    present = {d.class_name for d in detections}
    if not detections:
        # Empty room: the starter set depends on how big the room is.
        if room_area < 9:
            return ["bed", "wardrobe", "chair"]
        if room_area <= 20:
            return ["sofa", "coffee table", "dining table"]
        return ["sofa", "coffee table", "dining table", "chair"]
    wanted: list[str] = []
    if "sofa" in present:
        wanted.append("coffee table")  # COCO has no coffee-table class, so always relevant
    if "bed" in present:
        wanted.append("wardrobe")
    for item in ("sofa", "dining table", "chair", "bed"):
        if item not in present and item not in wanted:
            wanted.append(item)
    return wanted[:4]


def suggest_sizes(length_m: float, width_m: float, detections: list[Detection],
                  summary: SpaceSummary) -> list[SizeSuggestion]:
    room_long, room_short = max(length_m, width_m), min(length_m, width_m)
    results: list[SizeSuggestion] = []
    for ftype in _types_to_suggest(detections, summary.room_area_m2):
        options = SIZE_RANGES[ftype]
        chosen = next((o for o in options if _fits(o[1], o[2], room_long, room_short,
                                                   summary.remaining_area_m2)), None)
        if chosen:
            label, l, w = chosen
            message = (f"A {label} (up to {l:.2f} m x {w:.2f} m) fits comfortably and still leaves "
                       f"a {int(WALKWAY_M * 100)} cm walkway.")
            results.append(SizeSuggestion(ftype, label, l, w, True, message))
        else:
            results.append(SizeSuggestion(
                ftype, None, None, None, False,
                f"There is not enough free space for a standard {ftype}. "
                "Consider a compact or multifunctional piece, or remove an existing item first.",
            ))
    return results


def _horizontal_position(d: Detection, image_width: int) -> str:
    centre = (d.bbox_x + d.bbox_width / 2) / max(image_width, 1)
    if centre < 1 / 3:
        return "left"
    if centre > 2 / 3:
        return "right"
    return "centre"


def suggest_arrangement(detections: list[Detection], image_width: int,
                        summary: SpaceSummary | None) -> list[ArrangementSuggestion]:
    if not detections:
        return _empty_room(summary)

    s = "furnished"
    tips: list[str] = []
    counts: dict[str, int] = {}
    for d in detections:
        counts[d.class_name] = counts.get(d.class_name, 0) + 1
    first = {d.class_name: d for d in reversed(detections)}

    if summary and summary.high_occupancy:
        tips.append("High space occupancy detected. Compact or multifunctional furniture recommended; "
                    "avoid adding large pieces.")
    if "sofa" in counts:
        side = _horizontal_position(first["sofa"], image_width)
        where = "centre" if side == "centre" else f"{side} side"
        tips.append(f"Your sofa is on the {where} of the photo. Place a coffee table 40-45 cm in front of it "
                    "so it stays within reach.")
        if "tv" not in counts:
            tips.append("Place a TV or media unit on the wall facing the sofa, about 2-3 m away.")
        else:
            tips.append("Keep the TV directly opposite the sofa at roughly 2-3 m for comfortable viewing.")
    if "bed" in counts:
        tips.append("Leave at least 60 cm clear on both sides of the bed and add a bedside table on one side.")
        if counts.get("bed", 0) == 1 and "sofa" not in counts:
            tips.append("Position the wardrobe on the wall opposite or beside the bed, not blocking the door.")
    if "dining table" in counts:
        chairs = counts.get("chair", 0)
        if chairs < 4:
            tips.append(f"Only {chairs} chair(s) detected around the dining area. Add chairs up to 4 and keep "
                        "90 cm behind each chair to pull it out.")
        else:
            tips.append("Keep about 90 cm of clearance behind the dining chairs so people can walk past.")
    elif counts.get("chair", 0) >= 1:
        tips.append("Add a small side table next to the chair for a lamp or drinks.")
    if "potted plant" not in counts:
        tips.append("Add a potted plant in an empty corner near the window to soften the layout.")

    return [ArrangementSuggestion(s, t) for t in tips]


def _empty_room(summary: SpaceSummary | None) -> list[ArrangementSuggestion]:
    s = "empty"
    tips = ["No furniture detected. Start with the largest piece against the longest solid wall, "
            "then arrange smaller items around it."]
    if summary is None:
        tips.append("Enter your room dimensions to get a starter layout sized to your room.")
    elif summary.room_area_m2 < 9:
        tips.append("This is a compact room: a bed or sofa-bed, a slim wardrobe and one chair make a "
                    "practical starter set.")
        tips.append("Use wall shelves and under-bed storage to keep the floor clear.")
    elif summary.room_area_m2 <= 20:
        tips.append("Suggested starter layout: sofa on the longest wall, coffee table in front, "
                    "TV unit on the opposite wall.")
        tips.append("Keep a 60-90 cm walkway from the door to the window.")
    else:
        tips.append("This room is large enough for two zones: a living zone (sofa, coffee table, TV unit) "
                    "and a dining zone (table with 4-6 chairs).")
        tips.append("Use a rug to visually separate the living zone from the dining zone.")
    return [ArrangementSuggestion(s, t) for t in tips]

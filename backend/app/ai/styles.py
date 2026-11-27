"""Interior style presets: style match score + per-furniture colour picks.

Each style is a fixed, hand-made palette (no training, no paid API). Every
palette colour has a role:
    base    large calm surfaces (sofa, rug, curtain)
    wood    timber tone (coffee table, TV stand, shelves)
    accent  small pieces (armchair, cushions, decor)
    dark    metal / contrast pieces

Style match: how close the room's current colours already are to a style,
    score = sum(proportion x (1 - distance to nearest palette colour)) x 100
using the same HSV distance as Algorithm 4 (app.ai.compatibility).

Colour picks: for each furniture role, rank the style's colours of the allowed
roles by compatibility with the wall and floor. Large items that would be
almost the same colour as the wall get a penalty so they don't disappear.
Names, descriptions and tips of each style are translated in the app.
"""

from dataclasses import dataclass

from app.ai.colour_extraction import ColourResult, rgb_to_hsv
from app.ai.compatibility import calculate_compatibility, colour_distance

STYLE_KEYS = ("muji", "nordic", "modern", "industrial", "cream")
SAME_AS_WALL_DISTANCE = 0.08
SAME_AS_WALL_PENALTY = 25.0


def _c(hex_code: str) -> ColourResult:
    rgb = tuple(int(hex_code[i:i + 2], 16) for i in (1, 3, 5))
    h, s, v = rgb_to_hsv(rgb)  # type: ignore[arg-type]
    return ColourResult(hex_code, 0.0, h, s, v, rgb)  # type: ignore[arg-type]


# (hex, role)
PALETTES: dict[str, list[tuple[str, str]]] = {
    "muji": [("#F4F1EA", "base"), ("#E6DED0", "base"), ("#C8A97E", "wood"), ("#A88B64", "wood"),
             ("#8C9A86", "accent"), ("#B7A99A", "accent"), ("#3F3F3F", "dark")],
    "nordic": [("#FAFAF7", "base"), ("#DCDCD7", "base"), ("#D9B98B", "wood"), ("#8FA9B8", "accent"),
               ("#D7A9A0", "accent"), ("#6E8B74", "accent"), ("#2F3A40", "dark")],
    "modern": [("#F2F2F2", "base"), ("#8E8E8E", "base"), ("#6B4F3A", "wood"), ("#1F4E79", "accent"),
               ("#B08D57", "accent"), ("#2B2B2B", "dark")],
    "industrial": [("#7A7A76", "base"), ("#A7A7A2", "base"), ("#5C4033", "wood"), ("#8B5A2B", "accent"),
                   ("#B7472A", "accent"), ("#2B2B2B", "dark")],
    "cream": [("#F6EEDF", "base"), ("#EADBC8", "base"), ("#D8C3A5", "base"), ("#C9A27E", "wood"),
              ("#B98B73", "accent"), ("#E8C9B5", "accent"), ("#FFFFFF", "base")],
}

# furniture role -> allowed palette roles
# Every piece the app can detect or plan has its roles, so a style colours all of them (the app
# only lists the types that are in the room). TV, mirror and fridge keep their own colours.
FURNITURE_ROLES: dict[str, tuple[str, ...]] = {
    "sofa": ("base", "accent"),
    "armchair": ("accent",),
    "ottoman": ("accent", "base"),
    "chair": ("accent", "wood"),
    "bed": ("base",),
    "coffee table": ("wood", "dark"),
    "side table": ("wood", "dark"),
    "dining table": ("wood", "dark"),
    "desk": ("wood", "base"),
    "tv stand": ("wood", "base", "dark"),
    "cabinet": ("wood", "base"),
    "bookshelf": ("wood", "base"),
    "wardrobe": ("base", "wood"),
    "lamp": ("base", "accent"),
    "rug": ("base", "accent"),
    "curtain": ("base",),
    "decor": ("accent",),
}
LARGE_ITEMS = {"sofa", "rug", "curtain", "tv stand", "bed", "wardrobe"}

_PALETTE_COLOURS = {k: [(_c(h), role) for h, role in v] for k, v in PALETTES.items()}


@dataclass(frozen=True)
class StyleMatch:
    style: str
    score: float


@dataclass(frozen=True)
class StylePick:
    furniture_type: str
    hex_code: str
    role: str
    score: float


def style_matches(dominant: list[ColourResult]) -> list[StyleMatch]:
    total = sum(c.proportion_pct for c in dominant) or 1.0
    results = []
    for key in STYLE_KEYS:
        palette = [p for p, _ in _PALETTE_COLOURS[key]]
        fit = sum(c.proportion_pct * max(0.0, 1 - min(colour_distance(c, p) for p in palette))
                  for c in dominant) / total
        results.append(StyleMatch(key, round(fit * 100, 1)))
    return sorted(results, key=lambda m: -m.score)


def style_picks(style: str, dominant: list[ColourResult], wall: ColourResult | None,
                floor: ColourResult | None, per_item: int = 2) -> list[StylePick]:
    references = [c for c in (wall, floor) if c] or dominant[:2]
    picks: list[StylePick] = []
    for ftype, roles in FURNITURE_ROLES.items():
        scored = []
        for colour, role in _PALETTE_COLOURS[style]:
            if role not in roles:
                continue
            score = calculate_compatibility(colour, references).compatibility_score_pct
            if wall and ftype in LARGE_ITEMS and colour_distance(colour, wall) < SAME_AS_WALL_DISTANCE:
                score -= SAME_AS_WALL_PENALTY
            scored.append((max(score, 0.0), colour.hex_code, role))
        scored.sort(key=lambda x: -x[0])
        picks += [StylePick(ftype, h, role, round(s, 1)) for s, h, role in scored[:per_item]]
    return picks

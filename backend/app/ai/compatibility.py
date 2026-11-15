"""Algorithm 4: Colour Distance & Compatibility Score (RSW3 Section 4.5.4, FR7).

Implemented exactly as the pseudocode:
    dH = circular hue distance (0-180)
    dS, dV = |difference| on a 0-1 scale
    distance = sqrt((dH/180)^2 + dS^2 + dV^2)   against every room colour
    score = clamp((1 - best_distance) * 100, 0, 100)
    clash = score < threshold (default 50, configurable business rule)
"""

import math
from dataclasses import dataclass

from app.ai.colour_extraction import ColourResult


@dataclass(frozen=True)
class CompatibilityResult:
    compatibility_score_pct: float
    has_colour_clash: bool
    matched_room_hex: str


def colour_distance(a: ColourResult, b: ColourResult) -> float:
    raw = abs(a.hue - b.hue)
    d_h = min(raw, 360 - raw)
    d_s = abs(a.saturation_pct / 100 - b.saturation_pct / 100)
    d_v = abs(a.value_pct / 100 - b.value_pct / 100)
    return math.sqrt((d_h / 180) ** 2 + d_s ** 2 + d_v ** 2)


@dataclass(frozen=True)
class ProductColourMatch:
    hex_code: str
    proportion_pct: float
    score_pct: float
    matched_room_hex: str


@dataclass(frozen=True)
class ProductCompatibility:
    """A product with several colours: each is scored on its own, and the overall
    score is the average weighted by how much of the product each colour covers."""
    compatibility_score_pct: float
    has_colour_clash: bool
    matched_room_hex: str          # room colour that matches the product's main colour
    colours: list[ProductColourMatch]


def calculate_product_compatibility(
    products: list[ColourResult], room_colours: list[ColourResult], clash_threshold: float = 50.0
) -> ProductCompatibility:
    if not products:
        raise ValueError("products must not be empty")
    matches = []
    for p in products:
        single = calculate_compatibility(p, room_colours, clash_threshold)
        matches.append(ProductColourMatch(p.hex_code, p.proportion_pct,
                                          single.compatibility_score_pct, single.matched_room_hex))
    total = sum(m.proportion_pct for m in matches) or 1.0
    score = round(sum(m.score_pct * m.proportion_pct for m in matches) / total, 2)
    return ProductCompatibility(score, score < clash_threshold, matches[0].matched_room_hex, matches)


def calculate_compatibility(
    product: ColourResult, room_colours: list[ColourResult], clash_threshold: float = 50.0
) -> CompatibilityResult:
    if not room_colours:
        raise ValueError("room_colours must not be empty")
    best = min(room_colours, key=lambda rc: colour_distance(product, rc))
    best_distance = colour_distance(product, best)
    score = round(min(max((1 - best_distance) * 100, 0.0), 100.0), 2)
    return CompatibilityResult(
        compatibility_score_pct=score,
        has_colour_clash=score < clash_threshold,
        matched_room_hex=best.hex_code,
    )

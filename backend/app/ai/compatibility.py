"""Algorithm 4: Colour Distance & Compatibility Score (RSW3 Section 4.5.4, FR7),
extended in v1.7 with colour-wheel and neutral rules (see `assess_product`).

Algorithm 4 as the pseudocode:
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


# --------------------------------------------------------------------------
# v1.7: does a product suit the room?
#
# Algorithm 4 alone only rewards colours CLOSE to a room colour, so a green sofa in a
# white room "may clash" and a black chair scores badly anywhere. Interior design does
# not work that way. Each product colour now gets the best of three readings:
#   close     Algorithm 4 similarity to the wall, the floor or another room colour
#   neutral   white / grey / black go with almost anything
#   harmony   hue relation to the room's coloured surfaces (colour-wheel rules, the same
#             clash zone as Algorithm 3): analogous and complementary are good, 40-150
#             degrees apart is a clash; a room with no strong colour accepts any colour
# Wall and floor weigh most: they stay, while other palette colours may be old furniture.
# Wood tones (floors, tables) count as natural neutrals, as designers treat them.
# --------------------------------------------------------------------------

CLOSE_ENOUGH = 70.0           # Algorithm 4 similarity from which "close to a room colour" counts
NEUTRAL_SCORE = 88.0          # neutral product colours
NEUTRAL_ROOM_SCORE = 82.0     # any colour in a room with no strong colour of its own
LOUD_PENALTY = 10.0           # very bright and saturated: fine as an accent, risky as a sofa
SAME_AS_SURFACE = 0.08        # Algorithm 4 distance under which a palette colour IS the wall/floor
WEIGHTS = {"wall": 0.45, "floor": 0.25, "room": 0.30}
ROOM_EFFECT_SHARE = 0.15      # how much of the view a new piece of furniture typically takes
MAX_MAIN_COLOURS = 3          # the 60-30-10 rule: at most three main colours
SAME_FAMILY_DEG = 30.0


def is_neutral(c: ColourResult) -> bool:
    return c.saturation_pct < 15.0 or c.value_pct < 18.0


def is_natural(c: ColourResult) -> bool:
    """Wood, tan, beige: warm and muted. Treated as neutral for colour-wheel rules."""
    return 15.0 <= c.hue <= 50.0 and c.saturation_pct <= 70.0 and 20.0 <= c.value_pct <= 90.0


def _quiet(c: ColourResult) -> bool:
    return is_neutral(c) or is_natural(c)


def _pair_fit(d: float) -> float:
    """1 = harmonious (analogous <= 40 deg or complementary >= 150 deg), 0 = worst clash (~95 deg)."""
    if d <= 40 or d >= 150:
        return 1.0
    return abs(d - 95.0) / 55.0


def _hue_gap(a: ColourResult, b: ColourResult) -> float:
    d = abs(a.hue - b.hue) % 360
    return min(d, 360 - d)


@dataclass(frozen=True)
class RoomColours:
    wall: ColourResult | None
    floor: ColourResult | None
    palette: list[ColourResult]

    def references(self) -> list[tuple[ColourResult, str, float]]:
        """(colour, where, weight). Palette colours that are the wall or floor again are skipped."""
        refs: list[tuple[ColourResult, str, float]] = []
        if self.wall:
            refs.append((self.wall, "wall", WEIGHTS["wall"]))
        if self.floor:
            refs.append((self.floor, "floor", WEIGHTS["floor"]))
        rest = [c for c in self.palette
                if all(colour_distance(c, s) >= SAME_AS_SURFACE for s in (self.wall, self.floor) if s)]
        share = WEIGHTS["room"] if refs else 1.0
        total = sum(c.proportion_pct for c in rest) or 1.0
        refs += [(c, "room", share * c.proportion_pct / total) for c in rest]
        return refs


@dataclass(frozen=True)
class ProductColourMatch:
    hex_code: str
    proportion_pct: float
    score_pct: float
    matched_room_hex: str
    reason: str = "close"        # close | neutral | analogous | complementary | neutral_room | clash
    against: str = "room"        # wall | floor | room: which room colour the reason is about


@dataclass(frozen=True)
class RoomEffect:
    """The room as a whole, before and after the product is added."""
    harmony_before: float
    harmony_after: float
    main_colours_before: int
    main_colours_after: int


@dataclass(frozen=True)
class ProductCompatibility:
    """A product with several colours: each is scored on its own, and the overall
    score is the average weighted by how much of the product each colour covers."""
    compatibility_score_pct: float
    has_colour_clash: bool
    matched_room_hex: str          # room colour the product's main colour is judged against
    colours: list[ProductColourMatch]
    room_effect: RoomEffect | None = None


def _similarity(a: ColourResult, b: ColourResult) -> float:
    return min(max((1 - colour_distance(a, b)) * 100, 0.0), 100.0)


def assess_colour(p: ColourResult, refs: list[tuple[ColourResult, str, float]]) -> ProductColourMatch:
    close_ref = max(refs, key=lambda r: _similarity(p, r[0]))
    close = _similarity(p, close_ref[0])
    # "Close to your wall" is only a reason when it really is close.
    candidates = [(close, "close", close_ref)] if close >= CLOSE_ENOUGH else []

    if is_neutral(p):
        candidates.append((NEUTRAL_SCORE, "neutral", close_ref))
    else:
        loud = LOUD_PENALTY if p.saturation_pct > 75 and p.value_pct > 75 else 0.0
        coloured = [r for r in refs if not _quiet(r[0])]
        if not coloured:
            candidates.append((NEUTRAL_ROOM_SCORE - loud, "neutral_room", max(refs, key=lambda r: r[2])))
        else:
            total = sum(w for _, _, w in refs)
            fit = sum((1.0 if _quiet(c) else _pair_fit(_hue_gap(p, c))) * w for c, _, w in refs) / total
            main = max(coloured, key=lambda r: r[2])
            gap = _hue_gap(p, main[0])
            relation = "analogous" if gap <= 40 else "complementary" if gap >= 150 else "clash"
            worst = min(coloured, key=lambda r: _pair_fit(_hue_gap(p, r[0])))
            if _pair_fit(_hue_gap(p, worst[0])) < 0.5:
                relation, main = "clash", worst
            candidates.append((30.0 + 55.0 * fit - loud, relation, main))

    score, reason, ref = max(candidates, key=lambda c: c[0]) if candidates else (close, "close", close_ref)
    return ProductColourMatch(p.hex_code, p.proportion_pct, round(score, 2), ref[0].hex_code, reason, ref[1])


def _harmony(colours: list[tuple[ColourResult, float]]) -> float:
    """0-100: how well the coloured (non-neutral) colours of a set get on, weighted by size."""
    coloured = [(c, w) for c, w in colours if not _quiet(c)]
    pairs = [(a, b, wa * wb) for i, (a, wa) in enumerate(coloured) for b, wb in coloured[i + 1:]]
    total = sum(w for *_, w in pairs)
    if not total:
        return 100.0
    return round(100 * sum(_pair_fit(_hue_gap(a, b)) * w for a, b, w in pairs) / total, 1)


def _main_colours(colours: list[tuple[ColourResult, float]]) -> int:
    """Colour families (hue within 30 deg) covering at least 5% of the view, plus one for all
    neutrals together: the count the 60-30-10 rule talks about."""
    families: list[tuple[float, float]] = []   # (hue, weight)
    neutral = 0.0
    for c, w in sorted(colours, key=lambda x: -x[1]):
        if _quiet(c):
            neutral += w
            continue
        for k, (h, fw) in enumerate(families):
            d = abs(h - c.hue) % 360
            if min(d, 360 - d) <= SAME_FAMILY_DEG:
                families[k] = (h, fw + w)
                break
        else:
            families.append((c.hue, w))
    return sum(1 for _, w in families if w >= 0.05) + (1 if neutral >= 0.05 else 0)


def room_effect(products: list[ColourResult], room: RoomColours) -> RoomEffect:
    total = sum(c.proportion_pct for c in room.palette) or 1.0
    before = [(c, c.proportion_pct / total) for c in room.palette]
    after = [(c, w * (1 - ROOM_EFFECT_SHARE)) for c, w in before] + [
        (p, ROOM_EFFECT_SHARE * p.proportion_pct / 100) for p in products]
    return RoomEffect(_harmony(before), _harmony(after), _main_colours(before), _main_colours(after))


def assess_product(products: list[ColourResult], room: RoomColours, clash_threshold: float = 50.0
                   ) -> ProductCompatibility:
    if not products:
        raise ValueError("products must not be empty")
    refs = room.references()
    if not refs:
        raise ValueError("the room has no colours")
    matches = [assess_colour(p, refs) for p in products]
    total = sum(m.proportion_pct for m in matches) or 1.0
    score = round(sum(m.score_pct * m.proportion_pct for m in matches) / total, 2)
    return ProductCompatibility(score, score < clash_threshold, matches[0].matched_room_hex, matches,
                                room_effect(products, room))


def calculate_product_compatibility(
    products: list[ColourResult], room_colours: list[ColourResult], clash_threshold: float = 50.0
) -> ProductCompatibility:
    """Palette only (no wall/floor known)."""
    return assess_product(products, RoomColours(None, None, room_colours), clash_threshold)

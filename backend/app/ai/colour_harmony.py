"""Algorithm 3: Colour Harmony Matching, HSV rule based (RSW3 Section 4.5.3, FR3).

Rules (standard colour theory):
    complementary  target_hue = (h + 180) mod 360
    analogous      target_hue = (h +/- 30) mod 360
    neutral        saturation < 15% (whites, greys, beiges)

Design decisions that the pseudocode leaves open, made explicit here:
* Hue is meaningless for near-grey or very dark colours, so only "chromatic"
  room colours (S >= 15% and V >= 15%) seed the complementary/analogous rules.
  A fully neutral room therefore only gets neutral recommendations.
* Step 2a baseline: proportion-weighted room saturation/value, clamped to a
  furniture-plausible range so we never recommend neon or near-black.
* Step 2b harmony_score (0-100):
      50% prominence  - how large the source colour is in the room
      50% hue_fit     - the candidate must not clash with the *other* room
                        colours (hue gaps of 40-150 deg are the clash zone).
  Neutral candidates score on value contrast with the main room colour, so
  furniture stands out from the wall instead of disappearing into it.
"""

from dataclasses import dataclass

from app.ai.colour_extraction import ColourResult, hsv_to_hex

NEUTRAL_SAT_PCT = 15.0
MIN_CHROMA_VALUE_PCT = 15.0
ANALOGOUS_OFFSET = 30.0
COMPLEMENTARY_OFFSET = 180.0
TOP_N = {"complementary": 2, "analogous": 3, "neutral": 3}
DUPLICATE_HUE_DEG = 12.0

# (hue or None = tint with room hue, saturation %, value %)
NEUTRAL_PALETTE: list[tuple[float | None, float, float]] = [
    (None, 5.0, 95.0),   # warm/cool white
    (35.0, 14.0, 86.0),  # beige
    (30.0, 9.0, 62.0),   # greige / taupe
    (None, 3.0, 78.0),   # light grey
    (None, 6.0, 28.0),   # charcoal
]


@dataclass(frozen=True)
class Recommendation:
    rule_type: str          # complementary | analogous | neutral
    recommended_hex: str
    source_hex: str         # the room colour this recommendation is based on
    harmony_score: float    # 0-100


def hue_distance(a: float, b: float) -> float:
    d = abs(a - b) % 360
    return min(d, 360 - d)


def is_chromatic(c: ColourResult) -> bool:
    return c.saturation_pct >= NEUTRAL_SAT_PCT and c.value_pct >= MIN_CHROMA_VALUE_PCT


def _pair_fit(d: float) -> float:
    """1 = harmonious relation (analogous or complementary), 0 = worst clash (~95 deg)."""
    if d <= 40 or d >= 150:
        return 1.0
    return abs(d - 95.0) / 55.0


def _hue_fit(candidate_hue: float, others: list[ColourResult]) -> float:
    if not others:
        return 1.0
    total = sum(o.proportion_pct for o in others)
    return sum(_pair_fit(hue_distance(candidate_hue, o.hue)) * o.proportion_pct for o in others) / total


def _baseline(colours: list[ColourResult]) -> tuple[float, float]:
    total = sum(c.proportion_pct for c in colours) or 1.0
    sat = sum(c.saturation_pct * c.proportion_pct for c in colours) / total
    val = sum(c.value_pct * c.proportion_pct for c in colours) / total
    return min(max(sat, 25.0), 70.0), min(max(val, 35.0), 85.0)


def _dedupe(items: list[tuple[float, Recommendation]]) -> list[tuple[float, Recommendation]]:
    """Keep the best-scoring candidate when two candidates have almost the same hue."""
    kept: list[tuple[float, Recommendation]] = []
    for hue, rec in sorted(items, key=lambda x: x[1].harmony_score, reverse=True):
        if all(hue_distance(hue, h) >= DUPLICATE_HUE_DEG for h, _ in kept):
            kept.append((hue, rec))
    return kept


def recommend_colours(dominant: list[ColourResult]) -> list[Recommendation]:
    if not dominant:
        return []
    chromatic = [c for c in dominant if is_chromatic(c)]
    base_s, base_v = _baseline(dominant)
    largest = max((c.proportion_pct for c in chromatic), default=1.0)

    buckets: dict[str, list[tuple[float, Recommendation]]] = {"complementary": [], "analogous": []}
    for source in chromatic:
        others = [c for c in chromatic if c is not source]
        prominence = source.proportion_pct / largest
        targets = [("complementary", (source.hue + COMPLEMENTARY_OFFSET) % 360),
                   ("analogous", (source.hue + ANALOGOUS_OFFSET) % 360),
                   ("analogous", (source.hue - ANALOGOUS_OFFSET) % 360)]
        for rule, hue in targets:
            score = 100 * (0.5 * prominence + 0.5 * _hue_fit(hue, others))
            buckets[rule].append((hue, Recommendation(
                rule_type=rule,
                recommended_hex=hsv_to_hex(hue, base_s, base_v),
                source_hex=source.hex_code,
                harmony_score=round(score, 2),
            )))

    results: list[Recommendation] = []
    for rule, items in buckets.items():
        results.extend(rec for _, rec in _dedupe(items)[: TOP_N[rule]])

    # Neutral rule: tint whites/greys slightly towards the main room hue.
    main = dominant[0]
    tint_hue = chromatic[0].hue if chromatic else 0.0
    neutrals: list[Recommendation] = []
    for hue, sat, val in NEUTRAL_PALETTE:
        contrast = abs(val - main.value_pct) / 100
        score = 60 + 40 * min(1.0, contrast / 0.4)
        neutrals.append(Recommendation(
            rule_type="neutral",
            recommended_hex=hsv_to_hex(tint_hue if hue is None else hue, sat if chromatic or hue is not None else 0.0, val),
            source_hex=main.hex_code,
            harmony_score=round(score, 2),
        ))
    neutrals.sort(key=lambda r: r.harmony_score, reverse=True)
    results.extend(neutrals[: TOP_N["neutral"]])
    return results

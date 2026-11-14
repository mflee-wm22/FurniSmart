from app.ai.colour_extraction import ColourResult, rgb_to_hsv
from app.ai.colour_harmony import hue_distance, recommend_colours


def colour(hex_code: str, proportion: float) -> ColourResult:
    rgb = tuple(int(hex_code[i:i + 2], 16) for i in (1, 3, 5))
    h, s, v = rgb_to_hsv(rgb)  # type: ignore[arg-type]
    return ColourResult(hex_code, proportion, h, s, v, rgb)  # type: ignore[arg-type]


def test_all_three_rule_types_for_chromatic_room():
    recs = recommend_colours([colour("#2E5A88", 60), colour("#C8B496", 40)])
    assert {r.rule_type for r in recs} == {"complementary", "analogous", "neutral"}
    assert all(0 <= r.harmony_score <= 100 for r in recs)
    assert all(r.recommended_hex.startswith("#") and len(r.recommended_hex) == 7 for r in recs)


def test_complementary_is_180_degrees_away():
    blue = colour("#2E5A88", 100)
    comp = next(r for r in recommend_colours([blue]) if r.rule_type == "complementary")
    comp_hue = rgb_to_hsv(tuple(int(comp.recommended_hex[i:i + 2], 16) for i in (1, 3, 5)))[0]  # type: ignore[arg-type]
    assert abs(hue_distance(comp_hue, blue.hue) - 180) < 3


def test_grey_room_only_gets_neutrals():
    recs = recommend_colours([colour("#EEEEEE", 70), colour("#555555", 30)])
    assert recs and {r.rule_type for r in recs} == {"neutral"}


def test_empty_input():
    assert recommend_colours([]) == []

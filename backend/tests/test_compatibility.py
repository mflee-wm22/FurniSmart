import math

from app.ai.colour_extraction import ColourResult
from app.ai.compatibility import calculate_compatibility, colour_distance


def c(h: float, s: float, v: float, hex_code: str = "#000000") -> ColourResult:
    return ColourResult(hex_code=hex_code, proportion_pct=0, hue=h, saturation_pct=s, value_pct=v, rgb=(0, 0, 0))


def test_identical_colour_scores_100():
    r = calculate_compatibility(c(30, 40, 70), [c(30, 40, 70)])
    assert r.compatibility_score_pct == 100
    assert r.has_colour_clash is False


def test_hue_is_circular():
    # 5 deg and 355 deg are 10 deg apart, not 350.
    assert math.isclose(colour_distance(c(5, 50, 50), c(355, 50, 50)), 10 / 180)


def test_picks_closest_room_colour():
    room = [c(200, 80, 30, "#FAR000"), c(32, 42, 72, "#NEAR00")]
    r = calculate_compatibility(c(30, 40, 70), room)
    assert r.matched_room_hex == "#NEAR00"


def test_opposite_colour_clashes_and_is_clamped():
    r = calculate_compatibility(c(0, 100, 100), [c(180, 0, 0)])
    assert r.compatibility_score_pct == 0  # distance sqrt(3) > 1 -> clamped
    assert r.has_colour_clash is True


def test_threshold_is_configurable():
    r = calculate_compatibility(c(0, 50, 50), [c(0, 50, 10)], clash_threshold=70)
    assert r.compatibility_score_pct == 60
    assert r.has_colour_clash is True

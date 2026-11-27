from PIL import Image, ImageDraw

from app.ai.colour_extraction import ColourResult, extract_surface_colours, rgb_to_hsv
from app.ai.styles import PALETTES, STYLE_KEYS, style_matches, style_picks


def colour(hex_code: str, proportion: float = 50.0) -> ColourResult:
    rgb = tuple(int(hex_code[i:i + 2], 16) for i in (1, 3, 5))
    h, s, v = rgb_to_hsv(rgb)  # type: ignore[arg-type]
    return ColourResult(hex_code, proportion, h, s, v, rgb)  # type: ignore[arg-type]


def test_every_style_has_palette():
    assert set(PALETTES) == set(STYLE_KEYS)


def test_muji_room_matches_muji_best():
    room = [colour("#F4F1EA", 60), colour("#C8A97E", 40)]  # off-white + light oak
    assert style_matches(room)[0].style in ("muji", "cream")


def test_industrial_room_matches_industrial():
    room = [colour("#7A7A76", 60), colour("#2B2B2B", 40)]  # concrete grey + black
    assert style_matches(room)[0].style == "industrial"


def test_scores_are_in_range_and_sorted():
    matches = style_matches([colour("#2E5A88", 100)])
    assert all(0 <= m.score <= 100 for m in matches)
    assert [m.score for m in matches] == sorted((m.score for m in matches), reverse=True)


def test_picks_only_use_style_colours():
    wall, floor = colour("#F4F1EA"), colour("#A88B64")
    picks = style_picks("nordic", [wall, floor], wall, floor)
    allowed = {h for h, _ in PALETTES["nordic"]}
    assert picks and all(p.hex_code in allowed for p in picks)


def test_sofa_not_same_colour_as_wall():
    wall = colour("#F4F1EA")
    sofa = [p for p in style_picks("muji", [wall], wall, colour("#A88B64")) if p.furniture_type == "sofa"]
    assert sofa[0].hex_code != "#F4F1EA"


def test_surface_colours_ignore_furniture():
    img = Image.new("RGB", (400, 300), (200, 210, 230))                      # light blue wall
    ImageDraw.Draw(img).rectangle([0, 240, 400, 300], fill=(120, 80, 50))     # wood floor
    ImageDraw.Draw(img).rectangle([100, 40, 300, 280], fill=(200, 20, 20))    # red sofa in front
    wall, floor = extract_surface_colours(img, [(100, 40, 200, 240)])
    assert wall and wall.hex_code == "#C8D2E6"
    assert floor and floor.hex_code == "#785032"


def test_every_piece_the_app_plans_gets_style_colours():
    from app.ai.furniture_classes import FURNITURE
    wall, floor = colour("#ECE8E1"), colour("#B08A65")
    typed = {p.furniture_type for p in style_picks("muji", [wall, floor], wall, floor)}
    planned = {k for k, v in FURNITURE.items() if v.placement not in ("none", "flat")}
    missing = planned - typed - {"potted plant", "refrigerator"}
    assert not missing

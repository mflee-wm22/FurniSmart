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


# --- "room" style (v1.29): the colour-harmony advice used like a style ------------------------

def test_room_style_is_made_from_the_harmony_advice():
    from app.ai.colour_harmony import recommend_colours
    from app.ai.styles import ALL_STYLES, FURNITURE_ROLES, ROOM_STYLE, palette_hexes, room_palette

    room = [colour("#D8CFC2", 55), colour("#7A5A3C", 30), colour("#2E5A88", 15)]
    harmony = {r.recommended_hex for r in recommend_colours(room)}
    pal = room_palette(room)
    assert ROOM_STYLE in ALL_STYLES and ROOM_STYLE not in STYLE_KEYS
    assert {h for h, _ in pal} == harmony                        # nothing but the harmony colours
    assert {role for _, role in pal} >= {"base", "wood", "accent", "dark"}
    assert len(palette_hexes(ROOM_STYLE, room)) == len(set(palette_hexes(ROOM_STYLE, room)))

    wall, floor = room[0], room[1]
    picks = style_picks(ROOM_STYLE, room, wall, floor)
    assert {p.furniture_type for p in picks} == set(FURNITURE_ROLES)   # every piece gets a colour
    assert all(p.hex_code in harmony for p in picks)


def test_room_style_without_colours_is_empty_and_has_no_match_score():
    from app.ai.styles import ROOM_STYLE, room_palette

    assert room_palette([]) == []
    assert style_picks(ROOM_STYLE, [], None, None) == []
    assert ROOM_STYLE not in {m.style for m in style_matches([colour("#F4F1EA", 100)])}


def test_room_style_can_be_chosen_and_saved_in_a_colour_set():
    from app.schemas import ColourSet, StyleChoiceRequest

    assert StyleChoiceRequest(style="room").style == "room"
    assert ColourSet(id="1", name="Mine", style="room").style == "room"


def test_room_style_colours_every_piece_in_a_white_or_grey_room():
    """No hue to work from (white walls, grey floor): only neutral colours, but still one for every
    piece - armchairs, chairs and decor used to get none."""
    from app.ai.styles import FURNITURE_ROLES, ROOM_STYLE, room_palette

    room = [colour("#F2F2F2", 60), colour("#9A9A9A", 40)]
    assert {role for _, role in room_palette(room)} == {"base", "wood", "accent", "dark"}
    picks = style_picks(ROOM_STYLE, room, room[0], room[1])
    assert {p.furniture_type for p in picks} == set(FURNITURE_ROLES)

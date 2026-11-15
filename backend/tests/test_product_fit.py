"""Does a product suit the room? (v1.7 extension of Algorithm 4)."""
from app.ai.colour_extraction import ColourResult
from app.ai.compatibility import RoomColours, assess_product
from app.services.mappers import needs_check


def c(h, s, v, share=100.0, hex_code="#000000"):
    return ColourResult(hex_code=hex_code, proportion_pct=share, hue=h, saturation_pct=s, value_pct=v, rgb=(0, 0, 0))


WHITE_WALL, OAK_FLOOR = c(40, 4, 94, 55, "#F0EEE9"), c(32, 45, 70, 30, "#B38A62")
NEUTRAL_ROOM = RoomColours(WHITE_WALL, OAK_FLOOR, [WHITE_WALL, OAK_FLOOR, c(0, 0, 30, 15)])
BLUE_ROOM = RoomColours(c(215, 45, 75, 55, "#6A8FBF"), OAK_FLOOR, [c(215, 45, 75, 55), OAK_FLOOR])


def test_a_green_sofa_in_a_white_room_with_a_wood_floor_is_fine_not_a_clash():
    r = assess_product([c(125, 35, 55)], NEUTRAL_ROOM)
    assert not r.has_colour_clash and r.compatibility_score_pct >= 75
    assert r.colours[0].reason == "neutral_room"


def test_black_grey_and_white_products_go_with_anything():
    for p in (c(0, 0, 10), c(0, 0, 60), c(0, 2, 97)):
        assert assess_product([p], BLUE_ROOM).compatibility_score_pct >= 85


def test_a_colour_close_to_the_wall_matches_it():
    r = assess_product([c(214, 42, 72)], BLUE_ROOM)
    assert r.colours[0].reason == "close" and r.colours[0].against == "wall"


def test_the_opposite_colour_of_the_wall_is_a_complementary_accent():
    r = assess_product([c(35, 75, 80)], RoomColours(c(215, 45, 75, 100), None, [c(215, 45, 75, 100)]))
    assert r.colours[0].reason == "complementary" and not r.has_colour_clash


def test_a_colour_a_quarter_turn_from_the_wall_clashes():
    r = assess_product([c(300, 70, 70)], RoomColours(c(210, 50, 70, 100), None, [c(210, 50, 70, 100)]))
    assert r.colours[0].reason == "clash" and r.has_colour_clash


def test_a_loud_neon_colour_scores_lower_than_a_muted_one():
    loud = assess_product([c(125, 95, 95)], NEUTRAL_ROOM).compatibility_score_pct
    muted = assess_product([c(125, 35, 55)], NEUTRAL_ROOM).compatibility_score_pct
    assert loud < muted


def test_adding_a_fourth_colour_family_shows_in_the_room_effect():
    room = RoomColours(None, None, [c(0, 0, 95, 50), c(210, 50, 60, 25), c(30, 60, 70, 25)])
    effect = assess_product([c(120, 60, 60)], room).room_effect
    assert effect.main_colours_after == effect.main_colours_before + 1


def test_unsure_items_are_flagged_and_sure_ones_are_not():
    assert needs_check({"confidence_score": 0.30})
    assert needs_check({"confidence_score": 0.60, "alt_confidence": 0.50})           # runner-up nearly as likely
    assert not needs_check({"confidence_score": 0.80, "alt_confidence": 0.20})
    assert not needs_check({"confidence_score": 0.30, "confirmed": True})
    assert not needs_check({"confidence_score": 1.0, "user_added": True})

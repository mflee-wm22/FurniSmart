from app.ai.furniture_classes import FURNITURE
from app.ai.furniture_detection import Detection
from app.ai.space_planning import (
    RoomSize, build_layout, estimate_room_size, resolve_room_size, suggest_arrangement,
    suggest_sizes, summarise_space,
)


def det(name: str, x: float = 100, width: float = 200, conf: float = 0.9) -> Detection:
    return Detection(name, x, 50, width, 150, conf)


def codes(tips):
    return [t.message.code for t in tips]


def test_space_summary_uses_standard_footprints():
    s = summarise_space(4, 3, [det("sofa"), det("chair")])
    expected = FURNITURE["sofa"].area_m2 + FURNITURE["chair"].area_m2
    assert s.room_area_m2 == 12
    assert s.occupied_area_m2 == round(expected, 2)
    assert s.high_occupancy is False


def test_rug_and_tv_take_no_floor_space():
    s = summarise_space(4, 3, [det("rug"), det("tv")])
    assert s.occupied_area_m2 == 0


def test_high_occupancy_over_60_percent():
    s = summarise_space(2, 2, [det("bed")])  # 3.28 m2 of 4 m2
    assert s.high_occupancy is True


def test_small_empty_room_gets_bedroom_starter_set():
    s = summarise_space(3, 2.5, [])  # 7.5 m2 < 9 m2
    sizes = {x.furniture_type: x for x in suggest_sizes(3, 2.5, [], s)}
    assert set(sizes) == {"bed", "wardrobe", "desk"}
    assert sizes["bed"].fits is True
    assert sizes["bed"].max_width_m <= 2.5 - 0.6  # leaves a 60 cm walkway
    assert sizes["bed"].message.code == "size.fits"
    assert sizes["bed"].message.params["size"] == sizes["bed"].size_label


def test_full_room_has_no_space_for_more():
    s = summarise_space(1.5, 1.5, [det("bed")])
    sizes = suggest_sizes(1.5, 1.5, [det("bed")], s)
    assert sizes and all(not x.fits and x.message.code == "size.no_space" for x in sizes)


def test_empty_room_scenario():
    tips = suggest_arrangement([], 1000, summarise_space(5, 4, []))
    assert tips and all(t.scenario == "empty" for t in tips)
    assert codes(tips)[0] == "arr.empty_start"


def test_furnished_room_suggests_coffee_table_for_sofa():
    tips = suggest_arrangement([det("sofa", x=50)], 1000, None)
    assert all(t.scenario == "furnished" for t in tips)
    first = next(t for t in tips if t.message.code == "arr.sofa_coffee_table")
    assert first.message.params == {"furniture": "sofa", "side": "left"}


def test_messages_are_codes_not_sentences():
    tips = suggest_arrangement([det("bed"), det("dining table"), det("chair")], 1000, None)
    assert all(t.message.code.startswith("arr.") and " " not in t.message.code for t in tips)


def test_estimate_room_size_from_sofa():
    # Sofa (2.1 m) is 400 px wide in a 1000 px photo -> ~5.25 m visible.
    room = estimate_room_size([det("sofa", width=400)], 1000)
    assert room.is_estimated and 5.0 <= room.length_m <= 5.5


def test_estimate_falls_back_and_clamps():
    assert estimate_room_size([], 1000).is_estimated
    huge = estimate_room_size([det("sofa", width=20)], 4000)  # absurd scale -> clamped
    assert huge.length_m <= 8.0


def test_user_dimensions_win_over_estimate():
    room = resolve_room_size(4.2, 3.1, [det("sofa", width=400)], 1000)
    assert room == RoomSize(4.2, 3.1, is_estimated=False)


def test_layout_items_stay_inside_and_do_not_overlap():
    detections = [det("sofa", x=100), det("armchair", x=600), det("potted plant", x=900, width=60)]
    room = RoomSize(4.5, 3.5, False)
    s = summarise_space(room.length_m, room.width_m, detections)
    layout = build_layout(room, detections, 1000, suggest_sizes(4.5, 3.5, detections, s))
    assert {i.status for i in layout.items} >= {"existing", "suggested"}
    for item in layout.items:
        assert 0 <= item.x_m and item.x_m + item.width_m <= room.length_m + 1e-6
        assert 0 <= item.y_m and item.y_m + item.depth_m <= room.width_m + 1e-6
    solid = [i for i in layout.items if i.furniture_type != "rug"]
    for i, a in enumerate(solid):
        for b in solid[i + 1:]:
            overlap = not (a.x_m + a.width_m <= b.x_m or b.x_m + b.width_m <= a.x_m
                           or a.y_m + a.depth_m <= b.y_m or b.y_m + b.depth_m <= a.y_m)
            assert not overlap, (a, b)


def test_coffee_table_goes_in_front_of_sofa():
    detections = [det("sofa", x=400)]
    room = RoomSize(5, 4, False)
    s = summarise_space(5, 4, detections)
    layout = build_layout(room, detections, 1000, suggest_sizes(5, 4, detections, s))
    sofa = next(i for i in layout.items if i.furniture_type == "sofa")
    table = next(i for i in layout.items if i.furniture_type == "coffee table")
    assert table.y_m >= sofa.y_m + sofa.depth_m

from app.ai.furniture_classes import FURNITURE
from app.ai.furniture_detection import Detection
from app.ai.space_planning import (
    Opening, RoomSize, build_layout, build_openings, door_swing, estimate_room_size, resolve_room_size,
    suggest_arrangement, suggest_sizes, summarise_area, summarise_space,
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


# --- v1.3: doors and windows ----------------------------------------------------------

def test_a_door_is_a_scale_reference_for_the_room_size():
    # A 0.9 m door that is 150 px wide in a 1000 px photo -> about 6 m of wall visible.
    room = estimate_room_size([Detection("door", 400, 50, 150, 400, 0.8)], 1000)
    assert room.is_estimated and 5.5 <= room.length_m <= 6.5


def test_openings_are_placed_on_the_wall_seen_in_the_photo():
    room = RoomSize(5, 4, False)
    found = build_openings([Detection("window", 600, 100, 200, 300, 0.8),
                           Detection("door", 100, 80, 90, 350, 0.7)], 1000, room)
    window = next(o for o in found if o.kind == "window")
    door = next(o for o in found if o.kind == "door")
    assert window.wall == "top" and 3.0 <= window.offset_m and window.offset_m + window.width_m <= 5.0
    assert 0.7 <= door.width_m <= 1.1 and door.wall == "top"


def test_a_box_cut_off_by_the_photo_edge_is_on_a_side_wall():
    found = build_openings([Detection("door", 0, 80, 40, 350, 0.8)], 1000, RoomSize(5, 4, False))
    assert found[0].wall == "left" and found[0].offset_m + found[0].width_m <= 4.0


def test_no_openings_means_none_are_drawn():
    assert build_openings([], 1000, RoomSize(5, 4, False)) == []
    assert build_layout(RoomSize(5, 4, False), [], 1000, []).openings == []


def test_overlapping_openings_on_one_wall_are_merged():
    room = RoomSize(5, 4, False)
    found = build_openings([Detection("window", 400, 50, 200, 200, 0.9), Detection("window", 420, 50, 200, 200, 0.5)], 1000, room)
    assert len(found) == 1


def test_door_swing_is_the_square_in_front_of_the_door():
    assert door_swing(Opening("door", "top", 1.0, 0.9), 5, 4) == (1.0, 0.0, 0.9, 0.9)
    assert door_swing(Opening("door", "bottom", 1.0, 0.9), 5, 4) == (1.0, 3.1, 0.9, 0.9)
    assert door_swing(Opening("door", "left", 2.0, 0.9), 5, 4) == (0.0, 2.0, 0.9, 0.9)
    assert door_swing(Opening("door", "right", 2.0, 0.9), 5, 4) == (4.1, 2.0, 0.9, 0.9)


def test_nothing_is_planned_where_a_door_swings():
    room = RoomSize(5, 4, False)
    door = Opening("door", "top", 1.0, 0.9)
    layout = build_layout(room, [det("sofa", x=250, width=300)], 1000, [], [door])  # photo position: over the door
    sx, sy, sw, sd = door_swing(door, 5, 4)
    for item in layout.items:
        apart = (item.x_m + item.width_m <= sx or sx + sw <= item.x_m
                 or item.y_m + item.depth_m <= sy or sy + sd <= item.y_m)
        assert apart, f"{item.furniture_type} blocks the door"


def test_floor_usage_can_be_recomputed_for_custom_sizes():
    s = summarise_area(6.0, 4, 3)
    assert (s.occupied_area_m2, s.occupancy_pct, s.high_occupancy) == (6.0, 50.0, False)
    assert summarise_area(8.0, 4, 3).high_occupancy is True


# --- v1.32: extra pieces when there is room to spare ------------------------------------

def _plan(length, width, detections, room_type):
    s = summarise_space(length, width, detections)
    sizes = suggest_sizes(length, width, detections, s, room_type)
    return sizes, build_layout(RoomSize(length, width, False), detections, 1000, sizes)


def _overlap(a, b):
    return not (a.x_m + a.width_m <= b.x_m + 1e-6 or b.x_m + b.width_m <= a.x_m + 1e-6
                or a.y_m + a.depth_m <= b.y_m + 1e-6 or b.y_m + b.depth_m <= a.y_m + 1e-6)


def _gap(a, b):
    dx = max(a.x_m - (b.x_m + b.width_m), b.x_m - (a.x_m + a.width_m), 0)
    dy = max(a.y_m - (b.y_m + b.depth_m), b.y_m - (a.y_m + a.depth_m), 0)
    return max(dx, dy)


def test_a_roomy_living_room_gets_extras_after_the_basics():
    sizes, layout = _plan(5, 4, [det("sofa", x=400)], "living_room")
    kinds = [x.furniture_type for x in sizes]
    assert kinds[:3] == ["coffee table", "tv stand", "bookshelf"]
    extras = [x for x in sizes if x.message.code == "size.extra"]
    assert {x.furniture_type for x in extras} >= {"side table", "rug"}
    assert all(x.fits and x.size_label for x in extras)
    planned = [i.furniture_type for i in layout.items if i.status == "suggested"]
    assert "side table" in planned and "rug" in planned


def test_extras_go_where_they_belong_and_never_overlap():
    _, layout = _plan(5, 4, [det("sofa", x=400)], "living_room")
    by = {i.furniture_type: i for i in layout.items}
    sofa = by["sofa"]
    assert _gap(by["side table"], sofa) <= 0.06, "the side table is at the end of the sofa"
    assert _overlap(by["rug"], by["coffee table"]), "the rug lies under the coffee table"
    if "armchair" in by:
        assert _gap(by["armchair"], by["coffee table"]) <= 0.35, "the single sofa is by the coffee table"
    solid = [i for i in layout.items if i.furniture_type != "rug"]
    for k, a in enumerate(solid):
        for b in solid[k + 1:]:
            assert not _overlap(a, b), (a, b)
        assert 0 <= a.x_m and a.x_m + a.width_m <= 5 + 1e-6 and 0 <= a.y_m and a.y_m + a.depth_m <= 4 + 1e-6


def test_no_extras_in_a_full_room():
    sizes, _ = _plan(3, 2.5, [det("sofa"), det("tv stand"), det("coffee table")], "living_room")
    assert not [x for x in sizes if x.message.code == "size.extra"]


def test_extras_skip_what_the_room_already_has():
    found = [det("sofa"), det("chair", x=700, width=80), det("coffee table", x=300), det("coffee table", x=800, width=80),
             det("lamp", x=950, width=30)]
    sizes, _ = _plan(5, 4, found, "living_room")
    extra = {x.furniture_type for x in sizes if x.message.code == "size.extra"}
    assert "lamp" not in extra, "there is a lamp already"
    assert "armchair" not in extra, "a chair already sits with the sofa"
    assert "side table" not in extra, "the second coffee table already is the side table"


def test_a_small_bedroom_gets_no_piece_on_top_of_another():
    sizes, layout = _plan(2.5, 2.5, [det("bed", x=100, width=600)], "bedroom")
    solid = [i for i in layout.items if i.furniture_type != "rug"]
    for k, a in enumerate(solid):
        for b in solid[k + 1:]:
            assert not _overlap(a, b), (a, b)


def test_every_extra_has_a_size_table():
    from app.ai.space_planning import _EXTRAS, SIZE_RANGES
    assert all(t in SIZE_RANGES and t in FURNITURE for ts in _EXTRAS.values() for t in ts)

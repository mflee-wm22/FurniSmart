from app.ai.furniture_detection import Detection
from app.ai.space_planning import suggest_arrangement, suggest_sizes, summarise_space


def det(name: str, x: float = 100) -> Detection:
    return Detection(name, x, 50, 200, 150, 0.9)


def test_space_summary_maths():
    s = summarise_space(4, 3, [det("sofa"), det("chair")])
    assert s.room_area_m2 == 12
    assert s.occupied_area_m2 == 2.26
    assert s.remaining_area_m2 == 9.74
    assert s.high_occupancy is False


def test_high_occupancy_over_60_percent():
    s = summarise_space(2, 2, [det("bed")])  # 3.0 / 4.0 = 75%
    assert s.high_occupancy is True
    assert s.occupancy_pct == 75


def test_small_empty_room_gets_bedroom_starter_set():
    s = summarise_space(3, 2.5, [])  # 7.5 m2 < 9 m2 -> compact room
    sizes = {x.furniture_type: x for x in suggest_sizes(3, 2.5, [], s)}
    assert set(sizes) == {"bed", "wardrobe", "chair"}
    assert sizes["bed"].fits is True
    assert sizes["bed"].max_width_m <= 2.5 - 0.6  # leaves a 60 cm walkway


def test_full_room_has_no_space_for_more():
    s = summarise_space(1.5, 1.5, [det("bed")])  # bed footprint exceeds the room
    assert s.remaining_area_m2 == 0
    assert all(not x.fits for x in suggest_sizes(1.5, 1.5, [det("bed")], s))


def test_empty_room_scenario():
    tips = suggest_arrangement([], 1000, summarise_space(5, 4, []))
    assert tips and all(t.scenario == "empty" for t in tips)


def test_furnished_room_suggests_coffee_table_for_sofa():
    tips = suggest_arrangement([det("sofa", x=50)], 1000, None)
    assert all(t.scenario == "furnished" for t in tips)
    assert any("coffee table" in t.message and "left" in t.message for t in tips)

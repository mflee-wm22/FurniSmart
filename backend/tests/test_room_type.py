from app.ai.furniture_classes import FURNITURE
from app.ai.furniture_detection import Detection
from app.ai.room_type import ROOM_TYPES, infer_room_type
from app.ai.space_planning import suggest_arrangement, suggest_sizes, summarise_space
from app.services.mappers import room_type_of


def det(name: str) -> Detection:
    return Detection(name, 100, 50, 200, 150, 0.9)


def test_a_bed_makes_a_bedroom_even_with_a_sofa():
    assert infer_room_type(["bed", "wardrobe", "sofa"]).room_type == "bedroom"


def test_living_room_study_dining_and_kitchen():
    assert infer_room_type(["sofa", "tv stand", "coffee table"]).room_type == "living_room"
    assert infer_room_type(["desk", "chair", "bookshelf"]).room_type == "study"
    assert infer_room_type(["dining table", "chair", "chair", "chair"]).room_type == "dining_room"
    assert infer_room_type(["refrigerator", "dining table"]).room_type == "kitchen"


def test_screens_on_a_desk_are_monitors_not_a_living_room():
    assert infer_room_type(["desk", "tv", "chair"]).room_type == "study"
    assert infer_room_type(["tv", "tv", "tv", "chair"]).room_type == "study"
    assert infer_room_type(["desk", "tv", "tv", "chair"]).room_type == "study"


def test_one_tv_with_a_sofa_is_still_a_living_room_even_with_a_desk_corner():
    assert infer_room_type(["sofa", "tv", "tv stand", "desk"]).room_type == "living_room"
    assert infer_room_type(["sofa", "tv"]).room_type == "living_room"


def test_too_little_evidence_means_other_not_a_guess():
    assert infer_room_type([]).room_type == "other"
    assert infer_room_type(["chair"]).room_type == "other"
    assert infer_room_type(["lamp", "potted plant", "rug"]).room_type == "other"


def test_confidence_is_the_winners_share():
    assert infer_room_type(["bed"]).confidence == 1.0
    assert 0.5 < infer_room_type(["bed", "sofa"]).confidence < 1.0


def test_every_type_is_known():
    for names in (["bed"], ["sofa"], ["desk"], ["dining table"], ["refrigerator"], []):
        assert infer_room_type(names).room_type in ROOM_TYPES


def test_the_users_choice_beats_the_guess_and_null_goes_back_to_guessing():
    row = {"detected_furniture": [{"class_name": "sofa"}, {"class_name": "tv stand"}, {"class_name": "window"}]}
    assert room_type_of(row) == ("living_room", False, infer_room_type(["sofa", "tv stand"]).confidence)
    assert room_type_of({**row, "room_type": "bedroom"}) == ("bedroom", True, 1.0)
    assert room_type_of({**row, "room_type": None})[1] is False


def test_bedroom_without_a_bed_asks_to_check_the_detection_instead_of_living_room_advice():
    tips = [t.message.code for t in suggest_arrangement([det("sofa")], 1000, None, "bedroom")]
    assert "arr.check_bed" in tips
    assert "arr.sofa_coffee_table" not in tips and "arr.add_tv_wall" not in tips


def test_a_missing_essential_is_named_for_the_room_type():
    tips = suggest_arrangement([det("sofa"), det("tv stand")], 1000, None, "study")
    missing = [(t.message.params["furniture"]) for t in tips if t.message.code == "arr.missing_essential"]
    assert missing == ["desk", "chair"]
    one = next(t for t in tips if t.message.code == "arr.missing_essential")
    assert one.message.params == {"room": "study", "furniture": "desk"}
    assert not [t for t in suggest_arrangement([det("sofa")], 1000, None, "living_room")
                if t.message.code == "arr.missing_essential"]


def test_no_room_type_means_no_missing_essentials():
    assert not [t for t in suggest_arrangement([det("chair")], 1000, None) if t.message.code == "arr.missing_essential"]


def test_calibrating_with_a_measured_piece():
    from app.ai.space_planning import calibrate_room_size
    # A 1.6 m bed that fills 400 of 1000 pixels: the photo shows 4 m of wall.
    room = calibrate_room_size(Detection("bed", 100, 50, 400, 150, 0.9), 1.6, 1000)
    assert room.length_m == 4.0 and room.is_estimated
    # A sofa measured at 2.4 m filling 800 of 1000 pixels: 3 m of wall.
    assert calibrate_room_size(Detection("sofa", 0, 0, 800, 150, 0.9), 2.4, 1000).length_m == 3.0
    # Absurdly small readings are clamped to a believable room.
    assert calibrate_room_size(Detection("sofa", 0, 0, 1000, 150, 0.9), 0.2, 1000).length_m >= 1.5


def test_study_gets_no_sofa_and_tv_advice():
    tips = [t.message.code for t in suggest_arrangement([det("desk"), det("sofa")], 1000, None, "study")]
    assert "arr.desk_light" in tips and "arr.sofa_coffee_table" not in tips


def test_without_a_type_the_old_advice_is_unchanged():
    tips = [t.message.code for t in suggest_arrangement([det("sofa")], 1000, None)]
    assert "arr.sofa_coffee_table" in tips


def test_size_suggestions_follow_the_room_type_and_skip_what_is_already_there():
    summary = summarise_space(5, 4, [det("bed")])
    sizes = [s.furniture_type for s in suggest_sizes(5, 4, [det("bed")], summary, "bedroom")]
    assert sizes[0] == "wardrobe" and "bed" not in sizes
    study = [s.furniture_type for s in suggest_sizes(4, 3, [], summarise_space(4, 3, []), "study")]
    assert study[:3] == ["desk", "chair", "bookshelf"]   # then extras such as a lamp, if there is room


def test_every_suggested_type_has_a_size_table():
    from app.ai.space_planning import _STARTER_SET, SIZE_RANGES
    assert all(t in SIZE_RANGES and t in FURNITURE for ts in _STARTER_SET.values() for t in ts)

import asyncio
from uuid import uuid4

import pytest

from app.core.config import get_settings
from app.core.errors import AppError, ErrorCode
from app.schemas import FurnitureAddRequest, LayoutItem, LayoutOpening, LayoutPlan
from app.services import editing_service


class FakeRepo:
    """Replaces app.db.repository for the calls the editing service makes."""

    def __init__(self, row=None, furniture_count=0):
        self.row = row or {
            "room_length_m": 5.0, "room_width_m": 4.0, "image_width": 1600, "image_height": 1200,
            "detected_furniture": [{}] * furniture_count,
        }
        self.saved_layout = None
        self.saved_summary = None
        self.inserted = None
        self.refreshed = 0

    async def get_analysis(self, db, analysis_id):
        return self.row

    async def save_layout(self, db, analysis_id, layout, summary):
        self.saved_layout = layout
        self.saved_summary = summary
        return True

    async def insert_furniture(self, db, analysis_id, row):
        self.inserted = row
        return {"id": str(uuid4()), **row, "user_added": True}

    async def refresh_after_furniture_change(self, db, analysis_id):
        self.refreshed += 1


@pytest.fixture
def repo(monkeypatch):
    fake = FakeRepo()
    for name in ("get_analysis", "save_layout", "insert_furniture", "refresh_after_furniture_change"):
        monkeypatch.setattr(editing_service.repository, name, getattr(fake, name))
    return fake


def item(type_="sofa", x=1.0, y=0.0, w=2.1, d=0.9, status="existing"):
    return LayoutItem(furniture_type=type_, x_m=x, y_m=y, width_m=w, depth_m=d, status=status)


def plan(items, length=5.0, width=4.0, openings=()):
    return LayoutPlan(room_length_m=length, room_width_m=width, items=items, openings=list(openings))


def save(layout):
    return asyncio.run(editing_service.save_layout(
        analysis_id=uuid4(), layout=layout, db=None, settings=get_settings()))


def code_of(exc: pytest.ExceptionInfo[AppError]) -> ErrorCode:
    return exc.value.code


def test_valid_layout_is_stored_as_given(repo):
    result = save(plan([item(), item("coffee table", 1.5, 1.3, 1.1, 0.6, "suggested")])).layout
    assert len(result.items) == 2
    assert repo.saved_layout["items"][1]["status"] == "suggested"


def test_piece_sticking_out_of_the_room_is_refused(repo):
    with pytest.raises(AppError) as err:
        save(plan([item(x=4.0)]))  # 4.0 + 2.1 > 5.0
    assert code_of(err) == ErrorCode.VALIDATION_ERROR
    assert repo.saved_layout is None


def test_negative_position_is_refused(repo):
    with pytest.raises(AppError):
        save(plan([item(x=-0.5)]))


def test_rounding_slack_is_allowed(repo):
    save(plan([item(x=2.9 + 0.01)]))  # right edge at 5.01 m: within the 2 cm tolerance


def test_layout_for_another_room_size_is_refused(repo):
    with pytest.raises(AppError):
        save(plan([item()], length=9.0))


def test_unknown_furniture_type_is_refused(repo):
    with pytest.raises(AppError):
        save(plan([item("spaceship")]))


def test_too_many_pieces_are_refused(repo):
    with pytest.raises(AppError):
        save(plan([item(w=0.2, d=0.2)] * (editing_service.MAX_LAYOUT_ITEMS + 1)))


def test_layout_needs_recommendations_first(repo):
    repo.row["room_length_m"] = None
    with pytest.raises(AppError):
        save(plan([item()]))


def add(**box):
    body = FurnitureAddRequest(**{"class_name": "sofa", "bbox_x": 20, "bbox_y": 30,
                                  "bbox_width": 120, "bbox_height": 90, **box})
    return asyncio.run(editing_service.add_furniture(analysis_id=uuid4(), body=body, db=None))


def test_added_furniture_is_full_confidence_and_flags_recommendations(repo):
    created = add()
    assert created.user_added is True and created.recolorable is True
    assert repo.inserted["confidence_score"] == 1.0
    assert repo.refreshed == 1


def test_added_furniture_must_be_a_known_type(repo):
    with pytest.raises(AppError):
        add(class_name="spaceship")
    assert repo.inserted is None


@pytest.mark.parametrize("box", [
    {"bbox_x": 1500, "bbox_width": 200},   # sticks out on the right
    {"bbox_y": 1150, "bbox_height": 100},  # sticks out at the bottom
    {"bbox_width": 5},                     # too small to be real
])
def test_added_furniture_box_must_be_inside_the_photo_and_big_enough(repo, box):
    with pytest.raises(AppError):
        add(**box)


def test_photo_cannot_hold_unlimited_items(monkeypatch):
    fake = FakeRepo(furniture_count=editing_service.MAX_FURNITURE_PER_PHOTO)
    monkeypatch.setattr(editing_service.repository, "get_analysis", fake.get_analysis)
    with pytest.raises(AppError):
        add()


def test_floor_usage_is_recomputed_from_the_pieces_sizes(repo):
    small = save(plan([item(w=2.0, d=1.0)]))      # 2 m2 in a 20 m2 room
    assert small.space_summary.occupied_area_m2 == 2.0
    assert small.space_summary.occupancy_pct == 10.0 and not small.space_summary.high_occupancy
    big = save(plan([item(w=2.0, d=1.0), item("bed", 0, 1.5, 3.0, 2.5)]))  # a custom, larger bed
    assert big.space_summary.occupied_area_m2 == 9.5
    assert repo.saved_summary["occupied_area_m2"] == 9.5


def test_rugs_do_not_use_floor_space(repo):
    result = save(plan([item("rug", 0, 0, 2.0, 1.4)]))
    assert result.space_summary.occupied_area_m2 == 0


def test_tiny_pieces_are_refused(repo):
    with pytest.raises(AppError):
        save(plan([item(w=0.05, d=0.9)]))


def opening(kind="door", wall="top", offset=1.0, width=0.9):
    return LayoutOpening(kind=kind, wall=wall, offset_m=offset, width_m=width)


def test_doors_and_windows_are_stored(repo):
    save(plan([item()], openings=[opening(), opening("window", "left", 0.5, 1.5)]))
    assert [o["kind"] for o in repo.saved_layout["openings"]] == ["door", "window"]


@pytest.mark.parametrize("bad", [
    opening(offset=4.5, width=0.9),               # sticks out past the end of a 5 m wall
    opening(wall="left", offset=3.5, width=1.0),  # sticks out past the end of a 4 m wall
    opening(width=0.2),                           # not a real door
    opening(width=5.0),                           # wider than any window
])
def test_unrealistic_openings_are_refused(repo, bad):
    with pytest.raises(AppError):
        save(plan([item()], openings=[bad]))


def test_too_many_openings_are_refused(repo):
    with pytest.raises(AppError):
        save(plan([item()], openings=[opening(offset=0.1 * i) for i in range(editing_service.MAX_OPENINGS + 1)]))


def test_openings_can_be_added_but_surfaces_and_ignored_names_cannot(repo):
    add(class_name="window")
    with pytest.raises(AppError):
        add(class_name="_surface")
    with pytest.raises(AppError):
        add(class_name="_ignore")


def test_saved_plans_round_trip_through_the_response_model():
    """v1.14: saved plans are validated and come back with the room."""
    from datetime import datetime, timezone

    from app.schemas import RoomAnalysisResponse, SavedPlan

    plan = {"room_length_m": 4.0, "room_width_m": 3.0,
            "items": [{"furniture_type": "sofa", "x_m": 1.0, "y_m": 0.0, "width_m": 2.1, "depth_m": 0.9,
                       "status": "existing"}], "openings": []}
    saved = SavedPlan.model_validate({"name": "Plan A", "layout": plan, "saved_at": datetime.now(timezone.utc)})
    room = RoomAnalysisResponse(
        id="a", title="t", image_url="", image_width=1, image_height=1, is_empty_room=False, is_saved=True,
        dominant_colours=[], wall_colour=None, floor_colour=None, detected_furniture=[],
        created_at=datetime.now(timezone.utc), saved_plans=[saved])
    assert room.model_dump(mode="json")["saved_plans"][0]["layout"]["items"][0]["furniture_type"] == "sofa"


def test_a_saved_plan_with_an_unknown_piece_is_refused():
    import pytest

    from app.core.errors import AppError
    from app.schemas import LayoutPlan
    from app.services.editing_service import check_layout

    bad = LayoutPlan.model_validate({"room_length_m": 4.0, "room_width_m": 3.0, "openings": [],
                                     "items": [{"furniture_type": "spaceship", "x_m": 0, "y_m": 0,
                                                "width_m": 1, "depth_m": 1, "status": "existing"}]})
    with pytest.raises(AppError):
        check_layout(bad)


def test_colour_sets_are_stored_and_a_missing_active_set_is_cleared(monkeypatch):
    """v1.25: up to three named colour sets per room, kept on the server."""
    from app.schemas import ColourSet, ColourSets

    stored = {}

    async def save_colour_sets(db, analysis_id, sets):
        stored["sets"] = sets
        return True

    monkeypatch.setattr(editing_service.repository, "save_colour_sets", save_colour_sets)
    sets = ColourSets(sets=[ColourSet(id="1", name="MUJI 1", style="muji", colours={"f1": "#EDE3D1"},
                                      style_colours={"bookshelf": "#A88B64"})], active="gone")
    out = asyncio.run(editing_service.save_colour_sets(analysis_id=uuid4(), sets=sets, db=None))
    assert out.active is None                                    # the set in use no longer exists
    assert stored["sets"]["sets"][0]["colours"] == {"f1": "#EDE3D1"}
    assert stored["sets"]["active"] is None


def test_colour_sets_are_checked():
    from pydantic import ValidationError

    from app.schemas import ColourSet, ColourSets

    with pytest.raises(ValidationError):
        ColourSets(sets=[ColourSet(id=str(k), name="x", style="muji") for k in range(4)])
    with pytest.raises(ValidationError):
        ColourSet(id="1", name="x", style="muji", colours={"f1": "red"})
    with pytest.raises(ValidationError):
        ColourSet(id="1", name="x", style="baroque")


def test_a_room_comes_back_with_its_colour_sets_and_bad_data_is_ignored():
    from app.services import mappers

    good = mappers._colour_sets({"sets": [{"id": "1", "name": "A", "style": "nordic", "colours": {}}], "active": "1"})
    assert good.active == "1" and good.sets[0].name == "A"
    assert mappers._colour_sets(None).sets == []
    assert mappers._colour_sets({"sets": "oops"}).sets == []

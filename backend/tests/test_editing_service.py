import asyncio
from uuid import uuid4

import pytest

from app.core.errors import AppError, ErrorCode
from app.schemas import FurnitureAddRequest, LayoutItem, LayoutPlan
from app.services import editing_service


class FakeRepo:
    """Replaces app.db.repository for the calls the editing service makes."""

    def __init__(self, row=None, furniture_count=0):
        self.row = row or {
            "room_length_m": 5.0, "room_width_m": 4.0, "image_width": 1600, "image_height": 1200,
            "detected_furniture": [{}] * furniture_count,
        }
        self.saved_layout = None
        self.inserted = None
        self.refreshed = 0

    async def get_analysis(self, db, analysis_id):
        return self.row

    async def save_layout(self, db, analysis_id, layout):
        self.saved_layout = layout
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


def plan(items, length=5.0, width=4.0):
    return LayoutPlan(room_length_m=length, room_width_m=width, items=items)


def save(layout):
    return asyncio.run(editing_service.save_layout(analysis_id=uuid4(), layout=layout, db=None))


def code_of(exc: pytest.ExceptionInfo[AppError]) -> ErrorCode:
    return exc.value.code


def test_valid_layout_is_stored_as_given(repo):
    result = save(plan([item(), item("coffee table", 1.5, 1.3, 1.1, 0.6, "suggested")]))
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

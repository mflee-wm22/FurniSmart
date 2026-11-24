"""room_service.staged_photo: the photo view of the plan, end to end with fakes."""

import asyncio
import io
from uuid import uuid4

import pytest
from PIL import Image, ImageDraw

from app.core.errors import AppError
from app.schemas import LayoutItem, LayoutPlan
from app.services import room_service


def _jpeg(w=800, h=600) -> bytes:
    img = Image.new("RGB", (w, h), (225, 220, 210))
    ImageDraw.Draw(img).rectangle([0, round(0.62 * h), w, h], fill=(160, 120, 80))
    buf = io.BytesIO()
    img.save(buf, "JPEG")
    return buf.getvalue()


class FakeDb:
    size = (800, 600)

    async def download(self, path):
        return _jpeg(*self.size)


class FakeDetector:
    calls = 0

    def floor_top(self, image):
        FakeDetector.calls += 1
        return 0.62


@pytest.fixture
def row(monkeypatch):
    data = {"image_path": "u/rooms/x.jpg", "detected_furniture": []}

    async def get_analysis(db, analysis_id):
        return data

    monkeypatch.setattr(room_service.repository, "get_analysis", get_analysis)
    return data


def run(layout, db=None):
    return asyncio.run(room_service.staged_photo(
        analysis_id=uuid4(), layout=layout, db=db or FakeDb(), ai_slots=asyncio.Semaphore(1),
        detector=FakeDetector(), segmenter=None, inpainter=None))


def test_an_empty_room_comes_back_as_a_jpeg_with_the_new_pieces_drawn(row):
    layout = LayoutPlan(room_length_m=4.0, room_width_m=3.5, items=[
        LayoutItem(furniture_type="sofa", x_m=0.95, y_m=0.0, width_m=2.1, depth_m=0.9, status="suggested"),
        LayoutItem(furniture_type="tv stand", x_m=1.2, y_m=3.05, width_m=1.6, depth_m=0.45, status="suggested"),
    ])
    jpeg, result = run(layout)
    assert jpeg[:2] == b"\xff\xd8"
    assert (result.drawn, result.hidden) == (1, 1)            # the TV stand is where the photographer stands


def test_a_plan_with_a_piece_outside_the_room_is_refused(row):
    layout = LayoutPlan(room_length_m=4.0, room_width_m=3.5, items=[
        LayoutItem(furniture_type="sofa", x_m=3.5, y_m=0.0, width_m=2.1, depth_m=0.9, status="suggested"),
    ])
    with pytest.raises(AppError):
        run(layout)


def test_a_full_size_phone_photo_is_made_smaller_first(row):
    # Regression (v1.20.0): a 12 MP photo was drawn at full size and ran the 512 MB server out of memory.
    db = FakeDb()
    db.size = (4032, 3024)
    layout = LayoutPlan(room_length_m=4.0, room_width_m=3.5, items=[
        LayoutItem(furniture_type="sofa", x_m=0.95, y_m=0.0, width_m=2.1, depth_m=0.9, status="suggested"),
    ])
    jpeg, result = run(layout, db)
    assert Image.open(io.BytesIO(jpeg)).size == (1280, 960)
    assert result.drawn == 1

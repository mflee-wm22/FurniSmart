"""Adding a photo of another wall (room_service.add_wall_photo), end to end with fakes for the
database, the storage and the detector."""

import asyncio
import io
from types import SimpleNamespace
from uuid import uuid4

import pytest
from PIL import Image

from app.ai.colour_extraction import ColourResult
from app.ai.furniture_detection import Detection
from app.core.config import get_settings
from app.core.errors import AppError, ErrorCode
from app.services import room_service

BEIGE = ColourResult("#E8DCC8", 60, 38, 14, 91, (232, 220, 200))
DARK_BLUE = ColourResult("#1F3A6B", 60, 219, 71, 42, (31, 58, 107))


class FakeUpload:
    def __init__(self, data: bytes):
        self.data = data

    async def read(self, n: int) -> bytes:
        return self.data[:n]


class FakeDb:
    def __init__(self):
        self.uploaded, self.removed = [], []

    async def upload(self, path, data):
        self.uploaded.append(path)

    async def remove(self, paths):
        self.removed.extend(paths)


class FakeDetector:
    def __init__(self, found, surface):
        self.found, self.surface = found, surface

    def detect_scene(self, image):
        return self.found, self.surface


class Store:
    def __init__(self):
        self.deleted_walls, self.inserted = [], []

    async def get_analysis(self, db, analysis_id):
        return {"wall_colour": {}, "floor_colour": None}

    async def delete_room_photo(self, db, analysis_id, wall):
        self.deleted_walls.append(wall)
        return None

    async def insert_room_photo(self, db, row):
        self.inserted.append(row)


@pytest.fixture
def store(monkeypatch):
    s = Store()
    for name in ("get_analysis", "delete_room_photo", "insert_room_photo"):
        monkeypatch.setattr(room_service.repository, name, getattr(s, name))
    monkeypatch.setattr(room_service.mappers, "surfaces_from_row", lambda row: (BEIGE, None))
    async def answer(db, settings, analysis_id):
        return SimpleNamespace(photo_warning=None)
    monkeypatch.setattr(room_service, "_analysis_with_urls", answer)
    return s


def _jpeg() -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (640, 480), (200, 190, 170)).save(buf, "JPEG")
    return buf.getvalue()


def _upload(monkeypatch, *, wall="left", photo_wall=BEIGE, found=None, surface=0.6, db=None):
    monkeypatch.setattr(room_service.colour_extraction, "extract_surface_colours",
                        lambda image, boxes: (photo_wall, None))
    found = found if found is not None else [Detection("wardrobe", 10, 10, 200, 300, 0.8)]
    return asyncio.run(room_service.add_wall_photo(
        analysis_id=uuid4(), wall=wall, file=FakeUpload(_jpeg()), user=SimpleNamespace(id="u1"),
        db=db or FakeDb(), detector=FakeDetector(found, surface), ai_slots=asyncio.Semaphore(1),
        settings=get_settings()))


def test_the_photo_is_stored_on_the_wall_it_was_taken_of(monkeypatch, store):
    # Regression (v1.18.0): the wall's measured colour overwrote the wall's name, so saving failed.
    result = _upload(monkeypatch, wall="left")
    assert store.deleted_walls == ["left"]
    assert store.inserted[0]["wall"] == "left"
    assert [d["class_name"] for d in store.inserted[0]["detections"]] == ["wardrobe"]
    assert result.photo_warning is None


def test_a_very_different_wall_colour_asks_if_it_is_the_same_room(monkeypatch, store):
    result = _upload(monkeypatch, wall="right", photo_wall=DARK_BLUE)
    assert store.inserted[0]["wall"] == "right"      # still saved; the app asks the user
    assert result.photo_warning == "different_room"


def test_a_photo_that_is_not_a_room_is_refused_and_nothing_is_stored(monkeypatch, store):
    db = FakeDb()
    with pytest.raises(AppError) as e:
        _upload(monkeypatch, found=[], surface=0.02, db=db)
    assert e.value.code == ErrorCode.NOT_A_ROOM
    assert store.inserted == [] and db.uploaded == []

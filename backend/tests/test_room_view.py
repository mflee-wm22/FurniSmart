"""The plan as a 3D room (app/ai/room_view.py) and its endpoint service."""

import asyncio
import io
from uuid import uuid4

import numpy as np
import pytest
from PIL import Image

from app.ai import room_view
from app.ai.space_planning import LayoutItem, LayoutPlan, Opening
from app.schemas import LayoutItem as ApiItem
from app.schemas import LayoutPlan as ApiPlan
from app.services import room_service


def plan(items=(), openings=()) -> LayoutPlan:
    return LayoutPlan(4.0, 3.5, list(items), list(openings))


@pytest.mark.parametrize("view", room_view.VIEWS)
def test_the_whole_room_fits_the_picture(view):
    p = plan()
    cam = room_view.camera_for(p, view, 1280, 900)
    corners = np.array([[x, y, z] for x in (0, 4.0) for y in (0, 3.5) for z in (0, room_view.WALL_HEIGHT_M)], float)
    uv = cam.project(corners)
    assert (uv[:, 0] >= 0).all() and (uv[:, 0] <= 1280).all()
    assert (uv[:, 1] >= 0).all() and (uv[:, 1] <= 900).all()


def test_floor_and_walls_have_the_photo_colours():
    img = np.asarray(room_view.render(plan(), "front", wall_hex="#3366CC", floor_hex="#CC3333"))
    centre_floor = img[int(img.shape[0] * 0.7), img.shape[1] // 2]
    back_wall = img[int(img.shape[0] * 0.25), img.shape[1] // 2]
    assert centre_floor[0] > 150 and centre_floor[2] < 100       # red floor
    assert back_wall[2] > 150 and back_wall[0] < 100              # blue wall


def test_every_piece_is_drawn_where_the_plan_puts_it():
    empty = np.asarray(room_view.render(plan(), "front")).astype(int)
    sofa = LayoutItem("sofa", 0.2, 0.0, 2.0, 0.9, "existing", "#E03030")
    img = np.asarray(room_view.render(plan([sofa]), "front")).astype(int)
    changed = np.abs(img - empty).sum(axis=2) > 40
    ys, xs = np.where(changed)
    assert len(xs) > 2000
    assert xs.mean() < img.shape[1] / 2                           # the sofa is on the left of the room
    red = (img[..., 0] > 170) & (img[..., 1] < 90) & (img[..., 2] < 90)
    assert red.sum() > 1000                                       # in its own colour


@pytest.mark.parametrize("view", room_view.VIEWS)
def test_every_kind_of_piece_and_opening_renders_from_every_side(view):
    kinds = ["sofa", "armchair", "chair", "ottoman", "dining table", "coffee table", "side table", "desk", "bed",
             "wardrobe", "cabinet", "bookshelf", "tv stand", "lamp", "rug", "potted plant", "refrigerator"]
    items = [LayoutItem(k, (i % 6) * 0.65, (i // 6) * 1.1, 0.6, 0.6, "suggested") for i, k in enumerate(kinds)]
    openings = [Opening("window", "top", 1.0, 1.2), Opening("door", "left", 0.5, 0.9),
                Opening("door", "right", 1.0, 0.9), Opening("door", "bottom", 1.0, 0.9)]
    img = room_view.render(LayoutPlan(4.0, 3.5, items, openings), view, width=640, height=450)
    assert img.size == (640, 450)


def test_the_service_answers_a_jpeg_in_the_rooms_colours(monkeypatch):
    async def get_analysis(db, analysis_id):
        return {"wall_colour": None, "floor_colour": None}

    monkeypatch.setattr(room_service.repository, "get_analysis", get_analysis)
    layout = ApiPlan(room_length_m=4.0, room_width_m=3.5, items=[
        ApiItem(furniture_type="sofa", x_m=1.0, y_m=0.0, width_m=2.0, depth_m=0.9, status="suggested")])
    jpeg = asyncio.run(room_service.room_view(analysis_id=uuid4(), layout=layout, view="left", db=None))
    assert jpeg[:2] == b"\xff\xd8"
    assert Image.open(io.BytesIO(jpeg)).size == (1280, 900)

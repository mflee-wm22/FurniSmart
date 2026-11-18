"""Is it a room at all? (app/ai/scene_check.py)"""

import numpy as np

from app.ai.furniture_classes import CLASS_NAMES, SURFACE
from app.ai.furniture_detection import Detection, surface_score
from app.ai.scene_check import looks_like_room


def det(cls, conf):
    return Detection(cls, 0, 0, 10, 10, conf)


def test_walls_or_furniture_make_a_room():
    assert looks_like_room([], 0.2)                       # an empty room: walls and floor
    assert looks_like_room([det("sofa", 0.35)], 0.02)     # walls out of view, a sofa in it
    assert looks_like_room([det("window", 0.6)], 0.0)


def test_a_photo_with_nothing_of_a_room_is_refused():
    assert not looks_like_room([], 0.05)                  # a street, a cat, a plate of food
    assert not looks_like_room([det("chair", 0.2)], 0.05)  # one unsure "chair" is not enough
    assert not looks_like_room([det("door", 0.4)], 0.05)


def test_surface_score_reads_the_wall_floor_ceiling_columns():
    out = np.zeros((1, 4 + len(CLASS_NAMES), 5), np.float32)
    wall = CLASS_NAMES.index(SURFACE)
    out[0, 4 + wall, 3] = 0.42
    out[0, 4 + CLASS_NAMES.index("sofa"), 1] = 0.9      # furniture does not count
    assert abs(surface_score(out) - 0.42) < 1e-6

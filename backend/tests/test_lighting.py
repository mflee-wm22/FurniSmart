"""Lighting correction (app/ai/lighting.py)."""

import numpy as np
from PIL import Image

from app.ai import lighting

WARM = (1.0, 0.82, 0.58)


def _room(gains=(1, 1, 1)) -> Image.Image:
    """White ceiling, light grey wall, brown floor, under light of colour `gains`."""
    arr = np.zeros((300, 400, 3), np.float32)
    arr[:60] = 240
    arr[60:200] = 200
    arr[200:] = (120, 80, 50)
    return Image.fromarray(np.clip(arr * np.array(gains), 0, 255).astype(np.uint8))


def _rgb(img: Image.Image, y: int) -> np.ndarray:
    return np.asarray(img, np.float32)[y, 200]


def test_auto_corrects_a_yellow_bulb_towards_neutral():
    tinted = _room(WARM)
    fix = lighting.estimate_auto(tinted)
    assert fix is not None and fix.method == "auto" and fix.warm
    before = _rgb(tinted, 100)
    after = _rgb(lighting.apply(tinted, fix), 100)
    assert (after.max() - after.min()) < 0.5 * (before.max() - before.min())   # wall much less yellow


def test_auto_leaves_a_neutral_room_alone():
    assert lighting.estimate_auto(_room()) is None


def test_manual_white_point_makes_that_spot_grey():
    tinted = _room(WARM)
    fix = lighting.from_white_point(tinted, 0.5, 0.1)    # tap the ceiling
    assert fix is not None and fix.method == "manual"
    ceiling = _rgb(lighting.apply(tinted, fix), 30)
    assert ceiling.max() - ceiling.min() <= 3


def test_manual_on_a_dark_spot_is_refused():
    arr = np.zeros((100, 100, 3), np.uint8)
    assert lighting.from_white_point(Image.fromarray(arr), 0.5, 0.5) is None


def test_no_fix_returns_the_same_image():
    img = _room()
    assert lighting.apply(img, None) is img

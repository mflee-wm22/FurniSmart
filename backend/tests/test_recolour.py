import numpy as np
import pytest
from PIL import Image, ImageDraw

from app.ai.recolour import Box, recolour_item
from app.core.errors import AppError


def room_with_sofa() -> Image.Image:
    img = Image.new("RGB", (400, 300), (225, 215, 200))
    d = ImageDraw.Draw(img)
    d.rectangle([100, 120, 300, 220], fill=(150, 40, 40))   # red "sofa"
    d.rectangle([100, 180, 300, 220], fill=(110, 30, 30))   # darker seat = shading
    return img


def test_recolours_object_and_keeps_shading():
    out = np.asarray(recolour_item(room_with_sofa(), Box(80, 100, 240, 140), "#2E5A88")).astype(int)
    top, seat = out[140, 200], out[200, 200]
    assert top[2] > top[0]                       # now blue-ish, not red
    assert seat.sum() < top.sum()                # darker part is still darker
    assert tuple(out[20, 20]) == (225, 215, 200)  # outside the box untouched


def test_tiny_box_is_rejected():
    with pytest.raises(AppError):
        recolour_item(room_with_sofa(), Box(10, 10, 5, 5), "#2E5A88")

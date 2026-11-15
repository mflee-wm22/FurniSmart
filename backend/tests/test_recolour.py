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


def test_colour_does_not_leak_onto_the_floor_next_to_the_item():
    img = room_with_sofa()
    out = np.asarray(recolour_item(img, Box(80, 100, 240, 140), "#2E5A88")).astype(int)
    floor = np.asarray(img).astype(int)
    # a few pixels below the sofa (rows 224-230) keep their own colour
    assert np.abs(out[224:231, 120:280] - floor[224:231, 120:280]).max() <= 2


def test_the_average_colour_of_the_item_becomes_the_chosen_colour():
    import cv2
    out = np.asarray(recolour_item(room_with_sofa(), Box(80, 100, 240, 140), "#6B8E5A"))
    item = out[125:215, 110:290].reshape(-1, 1, 3).astype(np.float32) / 255
    mean = cv2.cvtColor(item, cv2.COLOR_RGB2LAB).reshape(-1, 3).mean(axis=0)
    target = cv2.cvtColor(np.float32([[[0x6B / 255, 0x8E / 255, 0x5A / 255]]]), cv2.COLOR_RGB2LAB)[0, 0]
    assert np.abs(mean - target).max() < 6


def test_another_item_in_front_keeps_its_colour():
    img = room_with_sofa()
    d = ImageDraw.Draw(img)
    d.rectangle([170, 190, 230, 220], fill=(60, 60, 60))     # a dark grey stool in front of the sofa
    out = np.asarray(recolour_item(img, Box(80, 100, 240, 140), "#E8C547", others=[Box(170, 190, 60, 30)]))
    assert tuple(out[205, 200]) == (60, 60, 60)

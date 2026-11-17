"""Product cut-out: only the product's pixels are measured (app/ai/product_cutout.py)."""

from dataclasses import dataclass

import numpy as np
from PIL import Image

from app.ai.colour_extraction import extract_product_colours, extract_product_colours_cut
from app.ai.product_cutout import find_product_box

BLUE = (30, 60, 200)


@dataclass
class _Det:
    class_name: str
    bbox_x: float
    bbox_y: float
    bbox_width: float
    bbox_height: float
    confidence_score: float


def _showroom() -> Image.Image:
    """A blue sofa (middle third) in a busy orange/green showroom."""
    rng = np.random.default_rng(1)
    arr = np.where(rng.random((300, 400, 1)) < 0.5, [220, 140, 40], [40, 160, 70]).astype(np.uint8)
    arr[100:200, 130:270] = BLUE
    return Image.fromarray(arr)


def _rect_mask(img: Image.Image, box) -> np.ndarray:
    x0, y0, x1, y1 = (round(v) for v in box)
    m = np.zeros((img.height, img.width), bool)
    m[y0:y1, x0:x1] = True
    return m


def test_busy_background_measures_only_the_product():
    img = _showroom()
    # Old way: the centre crop also takes in the showroom around the sofa.
    old = extract_product_colours(img)
    assert any(abs(c.rgb[0] - BLUE[0]) > 60 for c in old)

    def detect(image):
        s = image.width / 400
        return [_Det("door", 0, 0, 50 * s, 300 * s, 0.9),            # not furniture: ignored
                _Det("sofa", 130 * s, 100 * s, 140 * s, 100 * s, 0.8)]

    colours, method = extract_product_colours_cut(img, segment=_rect_mask, detect=detect)
    assert method == "model"
    assert len(colours) == 1
    assert all(abs(a - b) <= 3 for a, b in zip(colours[0].rgb, BLUE))


def test_plain_background_is_removed_from_the_mask():
    arr = np.full((300, 300, 3), 250, np.uint8)
    arr[80:220, 60:240] = (200, 40, 40)
    img = Image.fromarray(arr)
    seen_boxes = []

    def loose(image, box):     # the model returns a box a bit larger than the product
        seen_boxes.append(box)
        x0, y0, x1, y1 = box
        return _rect_mask(image, (x0 - 20, y0 - 20, x1 + 20, y1 + 20))

    colours, method = extract_product_colours_cut(img, segment=loose)
    assert method == "model"
    assert seen_boxes and seen_boxes[0] == (60.0, 80.0, 240.0, 220.0)   # box around the product
    assert len(colours) == 1 and colours[0].rgb[0] > 180 and colours[0].rgb[1] < 70


def test_falls_back_when_the_model_is_unavailable_or_unsure():
    img = _showroom()
    assert extract_product_colours_cut(img)[1] == "centre"
    assert extract_product_colours_cut(img, segment=lambda i, b: None)[1] == "centre"
    # A mask of almost the whole picture is not trusted.
    everything = lambda i, b: np.ones((i.height, i.width), bool)  # noqa: E731
    assert extract_product_colours_cut(img, segment=everything)[1] == "centre"


def test_no_detection_uses_the_middle_of_the_picture():
    img = _showroom()
    x0, y0, x1, y1 = find_product_box(img, None, lambda i: [])
    assert (x0, y0) == (40, 30) and (x1, y1) == (360, 270)

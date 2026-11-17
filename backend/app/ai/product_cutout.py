"""Find the product in a product photo, so only the product's own pixels are measured.

Before, a plain studio background was removed by colour, but a photo taken in a shop or a
showroom kept the central 60 % of the picture: the wall, floor and other furniture around the
product were measured as if they were the product.

Now:
1. Where is the product? Plain background: the box around everything that is not background.
   Busy background: the furniture detector's best box (large, confident, near the centre).
   Nothing found: the middle of the picture.
2. Cut it out with MobileSAM (the same Segment Anything model as the colour preview), prompted
   with that box. On a plain background the background colour is also removed from the mask
   (gaps between chair legs, holes in a basket).
3. Sanity check: a mask covering almost nothing or almost everything is not trusted.
Falls back to the old behaviour (colour background removal / centre crop) whenever the model
is unavailable, short of memory or unsure.
"""

from collections.abc import Callable
from dataclasses import dataclass

import numpy as np
from PIL import Image

from app.ai.furniture_classes import FURNITURE

MIN_MASK_SHARE = 0.03
MAX_MASK_SHARE = 0.97
CENTRE_BOX = (0.1, 0.1, 0.9, 0.9)       # fallback box, fractions of width/height


@dataclass(frozen=True)
class ProductMask:
    mask: np.ndarray            # bool, image height x width
    method: str                 # model | background | centre


def _box_score(box: tuple[float, float, float, float], conf: float, w: int, h: int) -> float:
    """Big, confident and central wins."""
    x0, y0, x1, y1 = box
    area = (x1 - x0) * (y1 - y0) / (w * h)
    cx, cy = (x0 + x1) / 2 / w, (y0 + y1) / 2 / h
    off_centre = ((cx - 0.5) ** 2 + (cy - 0.5) ** 2) ** 0.5
    return area * conf * (1.2 - off_centre)


def find_product_box(image: Image.Image, background: np.ndarray | None,
                     detect: Callable[[Image.Image], list] | None) -> tuple[float, float, float, float]:
    """(x0, y0, x1, y1) in image pixels. `background` = bool mask (image size) of a plain background."""
    w, h = image.size
    if background is not None:
        ys, xs = np.nonzero(~background)
        if len(xs):
            return float(xs.min()), float(ys.min()), float(xs.max() + 1), float(ys.max() + 1)
    if detect is not None:
        best, best_score = None, 0.0
        for d in detect(image):
            if d.class_name not in FURNITURE:
                continue   # doors, windows, walls are not the product
            box = (d.bbox_x, d.bbox_y, d.bbox_x + d.bbox_width, d.bbox_y + d.bbox_height)
            score = _box_score(box, d.confidence_score, w, h)
            if score > best_score:
                best, best_score = box, score
        if best is not None:
            return best
    fx0, fy0, fx1, fy1 = CENTRE_BOX
    return fx0 * w, fy0 * h, fx1 * w, fy1 * h


def cut_out(image: Image.Image, background: np.ndarray | None,
            segment: Callable[[Image.Image, tuple[float, float, float, float]], np.ndarray | None] | None,
            detect: Callable[[Image.Image], list] | None = None) -> ProductMask | None:
    """The product's pixels, or None when the model could not give a trustworthy mask
    (the caller then uses the old background removal / centre crop)."""
    if segment is None:
        return None
    box = find_product_box(image, background, detect)
    mask = segment(image, box)
    if mask is None:
        return None
    if background is not None:
        mask = mask & ~background
    share = float(mask.mean())
    if not MIN_MASK_SHARE <= share <= MAX_MASK_SHARE:
        return None
    return ProductMask(mask=mask, method="model")

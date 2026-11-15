"""Furniture colour preview: repaint one detected item in a recommended colour,
directly on the user's own room photo.

1. Segment the item inside its bounding box with OpenCV GrabCut (training-free,
   no extra model download, CPU only). The box is shrunk slightly and the
   central area is marked "probable foreground" so the algorithm starts close
   to the object.
2. Recolour in HSV: replace hue and saturation with the target colour and
   shift brightness so the item's average brightness matches the target,
   while keeping each pixel's relative light/shadow. Fabric folds and wood
   grain therefore stay visible.
3. Feather the mask edge so there is no hard cut-out line.
"""

from dataclasses import dataclass

import cv2
import numpy as np
from PIL import Image

from app.core.errors import AppError, ErrorCode

WORK_MAX_SIDE = 512        # GrabCut runs on a downscaled crop for speed
GRABCUT_ITERATIONS = 4
BOX_INSET = 0.04           # shrink box 4% per side before using it as the GrabCut rectangle
MIN_MASK_RATIO = 0.08      # mask must cover at least 8% of the box, else segmentation failed
FEATHER_PX = 5


@dataclass(frozen=True)
class Box:
    x: float
    y: float
    width: float
    height: float


def hex_to_rgb(hex_code: str) -> tuple[int, int, int]:
    h = hex_code.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def _crop_bounds(box: Box, img_w: int, img_h: int) -> tuple[int, int, int, int]:
    x0 = max(int(box.x), 0)
    y0 = max(int(box.y), 0)
    x1 = min(int(box.x + box.width), img_w)
    y1 = min(int(box.y + box.height), img_h)
    if x1 - x0 < 16 or y1 - y0 < 16:
        raise AppError(ErrorCode.VALIDATION_ERROR, 422, "This item is too small to preview.")
    return x0, y0, x1, y1


def segment(crop_rgb: np.ndarray) -> np.ndarray:
    """Return a float mask 0..1 of the object filling most of `crop_rgb`."""
    h, w = crop_rgb.shape[:2]
    scale = min(1.0, WORK_MAX_SIDE / max(h, w))
    small = cv2.resize(crop_rgb, (max(1, round(w * scale)), max(1, round(h * scale))),
                       interpolation=cv2.INTER_AREA) if scale < 1 else crop_rgb
    sh, sw = small.shape[:2]
    bgr = cv2.cvtColor(small, cv2.COLOR_RGB2BGR)

    mask = np.full((sh, sw), cv2.GC_PR_BGD, np.uint8)
    ix, iy = max(1, int(sw * BOX_INSET)), max(1, int(sh * BOX_INSET))
    mask[iy:sh - iy, ix:sw - ix] = cv2.GC_PR_FGD
    mask[:1, :] = mask[-1:, :] = cv2.GC_BGD     # outermost border = definitely background
    mask[:, :1] = mask[:, -1:] = cv2.GC_BGD
    cy0, cy1, cx0, cx1 = int(sh * 0.35), int(sh * 0.65), int(sw * 0.35), int(sw * 0.65)
    mask[cy0:cy1, cx0:cx1] = cv2.GC_FGD          # centre of the box = the object

    bg_model, fg_model = np.zeros((1, 65), np.float64), np.zeros((1, 65), np.float64)
    cv2.grabCut(bgr, mask, None, bg_model, fg_model, GRABCUT_ITERATIONS, cv2.GC_INIT_WITH_MASK)
    binary = np.isin(mask, (cv2.GC_FGD, cv2.GC_PR_FGD)).astype(np.uint8)

    # Keep the largest connected region (drops stray specks), fill small holes.
    count, labels, stats, _ = cv2.connectedComponentsWithStats(binary, connectivity=8)
    if count > 1:
        biggest = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
        binary = (labels == biggest).astype(np.uint8)
    binary = cv2.morphologyEx(binary, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))

    if binary.mean() < MIN_MASK_RATIO:
        raise AppError(ErrorCode.PRODUCT_NOT_DETECTED, 422,
                       "Could not separate this item from the background.")

    if scale < 1:
        binary = cv2.resize(binary, (w, h), interpolation=cv2.INTER_NEAREST)
    soft = cv2.GaussianBlur(binary.astype(np.float32), (0, 0), FEATHER_PX)
    return np.clip(soft, 0.0, 1.0)


def recolour_pixels(crop_rgb: np.ndarray, mask: np.ndarray, target_hex: str) -> np.ndarray:
    """Apply the target colour to `crop_rgb` where `mask` is 1, keeping shading."""
    target = np.uint8([[hex_to_rgb(target_hex)]])
    t_h, t_s, t_v = cv2.cvtColor(target, cv2.COLOR_RGB2HSV_FULL)[0, 0].astype(np.float32)

    hsv = cv2.cvtColor(crop_rgb, cv2.COLOR_RGB2HSV_FULL).astype(np.float32)
    v = hsv[..., 2]
    weights = mask > 0.5
    mean_v = float(v[weights].mean()) if weights.any() else float(v.mean())

    new = hsv.copy()
    new[..., 0] = t_h
    new[..., 1] = t_s
    # Keep relative light and shadow: scale around the item's own mean brightness.
    new[..., 2] = np.clip(v * (t_v / max(mean_v, 1.0)), 0, 255)
    recoloured = cv2.cvtColor(new.astype(np.uint8), cv2.COLOR_HSV2RGB_FULL).astype(np.float32)

    alpha = mask[..., None]
    out = crop_rgb.astype(np.float32) * (1 - alpha) + recoloured * alpha
    return np.clip(out, 0, 255).astype(np.uint8)


def recolour_item(image: Image.Image, box: Box, target_hex: str) -> Image.Image:
    arr = np.asarray(image.convert("RGB")).copy()
    x0, y0, x1, y1 = _crop_bounds(box, arr.shape[1], arr.shape[0])
    crop = arr[y0:y1, x0:x1]
    mask = segment(crop)
    arr[y0:y1, x0:x1] = recolour_pixels(crop, mask, target_hex)
    return Image.fromarray(arr)

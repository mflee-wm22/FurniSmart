"""Furniture colour preview: repaint one detected item in a recommended colour,
directly on the user's own room photo.

1. Cut the item out with MobileSAM (`segmenter.py`), prompted with its detection box.
   Fallback when that model is unavailable or unsure: OpenCV GrabCut inside the box
   (colour-only, training-free). The centre of the box is marked "surely the object";
   other detected items that overlap the box (a coffee table in front of the sofa, a
   lamp beside it) are marked "probably not", so they keep their own colour.
2. Recolour in CIE Lab, the colour space that matches how people see colour:
   the item's average colour becomes exactly the chosen colour, while each
   pixel keeps its own light and shadow (so folds, seams and wood grain stay).
   Shadows get less colour, as real shadows do. Very dark parts far below the
   item's own brightness (metal legs, gaps) and shiny highlights keep most of
   their original look.
3. Soften the mask edge by about one pixel only, so colour never bleeds onto the
   floor or rug next to the item.
"""

from dataclasses import dataclass

import cv2
import numpy as np
from PIL import Image

from app.core.errors import AppError, ErrorCode

WORK_MAX_SIDE = 512        # GrabCut runs on a downscaled crop for speed
GRABCUT_ITERATIONS = 5
BOX_INSET = 0.04           # shrink box 4% per side before using it as the GrabCut rectangle
CROP_PAD = 0.06            # look 6% beyond the box: detection boxes often cut the item's edge
MIN_MASK_RATIO = 0.08      # mask must cover at least 8% of the box, else segmentation failed
EDGE_SIGMA = 1.0           # edge softening, in pixels of the full-size photo
CHROMA_KEEP = 0.35         # share of the item's own colour variation that is kept (texture)
OUTLIER_STD = 2.2          # pixels this many std darker than the item (legs, gaps) keep their look
DARK_GAP = 25.0            # ... or this much darker (Lab L) and near-black: a sofa's dark legs


@dataclass(frozen=True)
class Box:
    x: float
    y: float
    width: float
    height: float


def hex_to_rgb(hex_code: str) -> tuple[int, int, int]:
    h = hex_code.lstrip("#")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


def _crop_bounds(box: Box, img_w: int, img_h: int, pad: float = 0.0) -> tuple[int, int, int, int]:
    px, py = box.width * pad, box.height * pad
    x0 = max(int(box.x - px), 0)
    y0 = max(int(box.y - py), 0)
    x1 = min(int(box.x + box.width + px), img_w)
    y1 = min(int(box.y + box.height + py), img_h)
    if box.width < 16 or box.height < 16 or x1 - x0 < 16 or y1 - y0 < 16:
        raise AppError(ErrorCode.VALIDATION_ERROR, 422, "This item is too small to preview.")
    return x0, y0, x1, y1


def segment(crop_rgb: np.ndarray, others: list[tuple[int, int, int, int]] | None = None,
            box: tuple[int, int, int, int] | None = None) -> np.ndarray:
    """Return a float mask 0..1 of the object filling most of `crop_rgb`.

    `others` are boxes (x0, y0, x1, y1, in crop pixels) of other detected items that
    overlap this one; their area is marked "probably background". `box` is the detection box
    inside the crop when the crop was padded around it; outside it is "probably background"."""
    h, w = crop_rgb.shape[:2]
    scale = min(1.0, WORK_MAX_SIDE / max(h, w))
    small = cv2.resize(crop_rgb, (max(1, round(w * scale)), max(1, round(h * scale))),
                       interpolation=cv2.INTER_AREA) if scale < 1 else crop_rgb
    sh, sw = small.shape[:2]
    bgr = cv2.cvtColor(small, cv2.COLOR_RGB2BGR)

    mask = np.full((sh, sw), cv2.GC_PR_BGD, np.uint8)
    bx0, by0, bx1, by1 = (int(v * scale) for v in box) if box else (0, 0, sw, sh)
    bw, bh = bx1 - bx0, by1 - by0
    ix, iy = max(1, int(bw * BOX_INSET)), max(1, int(bh * BOX_INSET))
    mask[by0 + iy:by1 - iy, bx0 + ix:bx1 - ix] = cv2.GC_PR_FGD
    mask[:1, :] = mask[-1:, :] = cv2.GC_BGD     # outermost border = definitely background
    mask[:, :1] = mask[:, -1:] = cv2.GC_BGD
    other = np.zeros((sh, sw), bool)
    for ox0, oy0, ox1, oy1 in others or []:
        other[int(oy0 * scale):int(oy1 * scale), int(ox0 * scale):int(ox1 * scale)] = True
    mask[other & (mask != cv2.GC_BGD)] = cv2.GC_PR_BGD
    centre = np.zeros((sh, sw), bool)
    centre[by0 + int(bh * 0.35):by0 + int(bh * 0.65), bx0 + int(bw * 0.35):bx0 + int(bw * 0.65)] = True
    # Centre of the box = the object, except where another item sits in front of it.
    mask[centre & ~other] = cv2.GC_FGD

    bg_model, fg_model = np.zeros((1, 65), np.float64), np.zeros((1, 65), np.float64)
    cv2.grabCut(bgr, mask, None, bg_model, fg_model, GRABCUT_ITERATIONS, cv2.GC_INIT_WITH_MASK)
    binary = np.isin(mask, (cv2.GC_FGD, cv2.GC_PR_FGD)).astype(np.uint8)

    # Keep the largest connected region (drops stray specks), close small gaps, fill holes.
    count, labels, stats, _ = cv2.connectedComponentsWithStats(binary, connectivity=8)
    if count > 1:
        biggest = 1 + int(np.argmax(stats[1:, cv2.CC_STAT_AREA]))
        binary = (labels == biggest).astype(np.uint8)
    binary = cv2.morphologyEx(binary, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
    binary = _fill_small_holes(binary, max_hole=0.02 * sh * sw)
    if box:
        # The item may stick out of its detection box a little, never a lot.
        near = np.zeros_like(binary)
        mx, my = max(1, int(bw * 0.03)), max(1, int(bh * 0.03))
        near[max(by0 - my, 0):by1 + my, max(bx0 - mx, 0):bx1 + mx] = 1
        binary = binary & near

    if binary.mean() < MIN_MASK_RATIO:
        raise AppError(ErrorCode.PRODUCT_NOT_DETECTED, 422,
                       "Could not separate this item from the background.")

    if scale < 1:
        # Smooth upscaling, then cut again at 0.5: a clean edge at full resolution.
        binary = (cv2.resize(binary.astype(np.float32), (w, h), interpolation=cv2.INTER_LINEAR) >= 0.5)
        binary = binary.astype(np.uint8)
    return _soften(binary)


def _soften(binary: np.ndarray) -> np.ndarray:
    """Soften inwards only: the edge pixel is partly coloured, nothing outside is."""
    eroded = cv2.erode(binary, np.ones((3, 3), np.uint8))
    soft = cv2.GaussianBlur(eroded.astype(np.float32), (0, 0), EDGE_SIGMA)
    return np.clip(np.minimum(soft * 1.4, binary.astype(np.float32)), 0.0, 1.0)


def clean_model_mask(mask: np.ndarray, box: tuple[int, int, int, int]) -> np.ndarray | None:
    """Tidy a mask from the segmentation model (crop size, bool) and soften its edge.

    Keeps every part at least a tenth the size of the biggest one (a sofa split in two by a
    coffee table in front of it stays whole, a stray speck goes), fills small holes. None when
    the mask covers too little of the detection box `box` (crop pixels) to be this item."""
    binary = mask.astype(np.uint8)
    count, labels, stats, _ = cv2.connectedComponentsWithStats(binary, connectivity=8)
    if count <= 1:
        return None
    areas = stats[1:, cv2.CC_STAT_AREA]
    keep = 1 + np.flatnonzero(areas >= 0.1 * areas.max())
    binary = np.isin(labels, keep).astype(np.uint8)
    binary = _fill_small_holes(binary, max_hole=0.02 * binary.size)
    bx0, by0, bx1, by1 = box
    if binary[max(by0, 0):by1, max(bx0, 0):bx1].mean() < MIN_MASK_RATIO:
        return None
    return _soften(binary)


def _fill_small_holes(binary: np.ndarray, max_hole: float) -> np.ndarray:
    """Fill enclosed holes smaller than `max_hole` pixels (a cushion seam, a highlight)."""
    inverse = (1 - binary).astype(np.uint8)
    count, labels, stats, _ = cv2.connectedComponentsWithStats(inverse, connectivity=4)
    h, w = binary.shape
    out = binary.copy()
    for i in range(1, count):
        x, y, bw, bh, area = stats[i]
        touches_edge = x == 0 or y == 0 or x + bw == w or y + bh == h
        if not touches_edge and area <= max_hole:
            out[labels == i] = 1
    return out


def _to_lab(rgb: np.ndarray) -> np.ndarray:
    return cv2.cvtColor(rgb.astype(np.float32) / 255.0, cv2.COLOR_RGB2LAB)


def recolour_pixels(crop_rgb: np.ndarray, mask: np.ndarray, target_hex: str) -> np.ndarray:
    """Apply the target colour to `crop_rgb` where `mask` is 1, keeping shading."""
    t_l, t_a, t_b = _to_lab(np.array([[hex_to_rgb(target_hex)]], dtype=np.uint8))[0, 0]
    lab = _to_lab(crop_rgb)
    big = mask > 0.5
    if not big.any():
        return crop_rgb.copy()
    pix = lab[big]
    m_l, s_l = float(pix[:, 0].mean()), float(pix[:, 0].std()) + 1e-6
    m_a, m_b = float(pix[:, 1].mean()), float(pix[:, 2].mean())

    # Light and shadow: the same pattern around the new average brightness, squeezed when the
    # new colour is near white or black so highlights and shadows do not clip to flat areas.
    # Going darker scales brightness (a dark fabric under the same light: everything darker by
    # the same factor); going lighter shifts it, so shadows do not blow up into glare.
    if t_l < m_l:
        new_l = lab[..., 0] * (t_l / max(m_l, 1.0))
    else:
        room = min(100.0 - t_l, t_l)
        k = float(np.clip(room / (2.2 * s_l), 0.35, 1.0))
        new_l = np.clip(t_l + (lab[..., 0] - m_l) * k, 0.0, 100.0)

    # Colour: the chosen colour plus a little of the item's own variation (texture), and less
    # colour where the item is in shadow, as in a real photo.
    shade = np.clip((new_l / max(t_l, 1.0)) ** 0.6, 0.35, 1.0)
    new_a = (t_a + (lab[..., 1] - m_a) * CHROMA_KEEP) * shade
    new_b = (t_b + (lab[..., 2] - m_b) * CHROMA_KEEP) * shade
    recoloured = cv2.cvtColor(np.dstack([new_l, new_a, new_b]).astype(np.float32), cv2.COLOR_LAB2RGB)
    recoloured = np.clip(recoloured * 255.0, 0, 255)

    # Parts far darker than the item itself (metal legs, gaps between cushions) keep their look.
    # Far darker = many standard deviations below the item, or simply near-black on a lighter
    # item (on a sofa with deep shadows the std is large, so the legs alone would not count).
    darkness = np.maximum((m_l - lab[..., 0]) / s_l - OUTLIER_STD,
                          (m_l - lab[..., 0] - DARK_GAP) / 10.0)
    keep_dark = np.clip(darkness, 0.0, 1.0) * np.clip((40 - lab[..., 0]) / 8.0, 0.0, 1.0)
    alpha = (mask * (1 - 0.85 * keep_dark))[..., None]
    out = crop_rgb.astype(np.float32) * (1 - alpha) + recoloured * alpha
    return np.clip(out + 0.5, 0, 255).astype(np.uint8)


def recolour_item(image: Image.Image, box: Box, target_hex: str, others: list[Box] | None = None,
                  object_mask: np.ndarray | None = None) -> Image.Image:
    """`others`: boxes of the other detected items in the photo, so overlapping ones are left alone.
    `object_mask`: the item's mask from the segmentation model (photo size, bool). When it is
    missing or unusable, GrabCut cuts the item out instead."""
    arr = np.asarray(image.convert("RGB")).copy()
    x0, y0, x1, y1 = _crop_bounds(box, arr.shape[1], arr.shape[0], CROP_PAD)
    crop = arr[y0:y1, x0:x1]
    inner = (int(box.x) - x0, int(box.y) - y0, int(box.x + box.width) - x0, int(box.y + box.height) - y0)
    mask = None
    if object_mask is not None and object_mask.shape == arr.shape[:2]:
        mask = clean_model_mask(object_mask[y0:y1, x0:x1], inner)
    method = "model"
    if mask is None:
        method = "grabcut"
        mask = segment(crop, _overlapping(box, others or [], x0, y0, x1, y1), inner)
    arr[y0:y1, x0:x1] = recolour_pixels(crop, mask, target_hex)
    out = Image.fromarray(arr)
    out.info["cutout"] = method      # which cut-out was used, for the X-Cutout response header
    return out


def _overlapping(box: Box, others: list[Box], x0: int, y0: int, x1: int, y1: int
                 ) -> list[tuple[int, int, int, int]]:
    """Other items inside this item's box, in crop pixels. An item that contains this one
    (a bed around its pillows) or covers most of it is not an obstacle and is skipped."""
    area = box.width * box.height
    out = []
    for o in others:
        ix0, iy0 = max(o.x, x0), max(o.y, y0)
        ix1, iy1 = min(o.x + o.width, x1), min(o.y + o.height, y1)
        inter = max(ix1 - ix0, 0) * max(iy1 - iy0, 0)
        if inter <= 0 or inter > 0.6 * area or inter < 0.5 * o.width * o.height and inter < 0.15 * area:
            continue
        out.append((int(ix0 - x0), int(iy0 - y0), int(ix1 - x0), int(iy1 - y0)))
    return out

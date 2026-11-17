"""Algorithm 1: Dominant Colour Extraction with K-Means (RSW3 Section 4.5.1, FR2).

Room photos  -> `extract_dominant_colours`  returns 3-5 colours.
Product shots -> `extract_product_colours`  returns the product's 1-3 main colours
                 after removing the plain screenshot/photo background.
"""

import colorsys
from dataclasses import dataclass

import numpy as np
from PIL import Image
from sklearn.cluster import KMeans

from app.core.errors import AppError, ErrorCode

MAX_SIDE = 300              # step 1: resize to max 300x300
K_MAX = 5
K_MIN = 3
MERGE_DISTANCE = 22.0       # RGB distance under which two centroids look like the same colour
MIN_PROPORTION_PCT = 3.0    # clusters smaller than this are noise, unless we would drop below K_MIN
RANDOM_STATE = 42           # deterministic results: same photo -> same palette
FIT_SAMPLE = 20_000         # pixels used to fit K-Means


@dataclass(frozen=True)
class ColourResult:
    hex_code: str
    proportion_pct: float
    hue: float              # 0 <= hue < 360
    saturation_pct: float   # 0-100
    value_pct: float        # 0-100
    rgb: tuple[int, int, int]


def rgb_to_hex(rgb: tuple[int, int, int]) -> str:
    return "#{:02X}{:02X}{:02X}".format(*rgb)


def rgb_to_hsv(rgb: tuple[int, int, int]) -> tuple[float, float, float]:
    h, s, v = colorsys.rgb_to_hsv(rgb[0] / 255, rgb[1] / 255, rgb[2] / 255)
    hue = round(h * 360, 2) % 360  # rounding 359.996 must not produce 360
    return hue, round(s * 100, 2), round(v * 100, 2)


def hsv_to_hex(hue: float, saturation_pct: float, value_pct: float) -> str:
    r, g, b = colorsys.hsv_to_rgb((hue % 360) / 360, saturation_pct / 100, value_pct / 100)
    return rgb_to_hex((round(r * 255), round(g * 255), round(b * 255)))


def _make_result(rgb: np.ndarray, proportion_pct: float) -> ColourResult:
    rgb_t = tuple(int(np.clip(round(c), 0, 255)) for c in rgb)
    hue, sat, val = rgb_to_hsv(rgb_t)  # type: ignore[arg-type]
    return ColourResult(
        hex_code=rgb_to_hex(rgb_t),  # type: ignore[arg-type]
        proportion_pct=round(proportion_pct, 2),
        hue=hue,
        saturation_pct=sat,
        value_pct=val,
        rgb=rgb_t,  # type: ignore[arg-type]
    )


def _pixels(image: Image.Image) -> np.ndarray:
    small = image.copy()
    small.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
    return np.asarray(small, dtype=np.float32).reshape(-1, 3)  # step 2: flatten to [R, G, B]


def _kmeans(pixels: np.ndarray, k: int) -> tuple[np.ndarray, np.ndarray]:
    """Steps 3-4: k-means++ init, iterate until WCSS (inertia) change < tol.

    Fitting uses a fixed random sample of at most FIT_SAMPLE pixels (keeps the
    request fast on Render's 0.1 vCPU free tier); proportions are then counted
    over *all* pixels, so the reported percentages stay exact.
    """
    unique = np.unique(pixels.astype(np.uint8), axis=0)
    k = max(1, min(k, len(unique)))  # a flat-colour image cannot have 5 clusters
    sample = pixels
    if len(pixels) > FIT_SAMPLE:
        rng = np.random.default_rng(RANDOM_STATE)
        sample = pixels[rng.choice(len(pixels), FIT_SAMPLE, replace=False)]
    model = KMeans(n_clusters=k, init="k-means++", n_init=3, max_iter=300, tol=1e-4,
                   random_state=RANDOM_STATE)
    model.fit(sample)
    labels = model.predict(pixels)
    counts = np.bincount(labels, minlength=k).astype(np.float64)
    return model.cluster_centers_, counts


def _merge_similar(centres: np.ndarray, counts: np.ndarray,
                   distance: float = MERGE_DISTANCE) -> tuple[list[np.ndarray], list[float]]:
    """Merge centroids that are visually the same colour (weighted by pixel count)."""
    merged_c: list[np.ndarray] = []
    merged_n: list[float] = []
    for idx in np.argsort(-counts):
        c, n = centres[idx], float(counts[idx])
        for j, existing in enumerate(merged_c):
            if np.linalg.norm(existing - c) < distance:
                total = merged_n[j] + n
                merged_c[j] = (existing * merged_n[j] + c * n) / total
                merged_n[j] = total
                break
        else:
            merged_c.append(c.copy())
            merged_n.append(n)
    return merged_c, merged_n


def extract_dominant_colours(image: Image.Image, k: int = K_MAX) -> list[ColourResult]:
    """Return 3-5 dominant colours sorted by proportion (step 6), largest first.

    Fewer than 3 is only possible for images that genuinely contain fewer
    distinct colours (e.g. a solid-colour test image).
    """
    k = int(np.clip(k, K_MIN, K_MAX))
    pixels = _pixels(image)
    centres, counts = _kmeans(pixels, k)
    merged_c, merged_n = _merge_similar(centres, counts)

    total = sum(merged_n)
    ranked = sorted(zip(merged_c, merged_n), key=lambda item: item[1], reverse=True)
    # Drop noise clusters, but never go below K_MIN when the image has them.
    kept = [item for i, item in enumerate(ranked)
            if i < K_MIN or item[1] / total * 100 >= MIN_PROPORTION_PCT]
    kept_total = sum(n for _, n in kept)
    # Step 5c: proportion over the colours we report, so the palette sums to 100%.
    return [_make_result(c, n / kept_total * 100) for c, n in kept[:K_MAX]]


# --------------------------------------------------------------------------
# Product images (used by Algorithm 4)
# --------------------------------------------------------------------------

BACKGROUND_DISTANCE = 40.0   # pixel within this RGB distance of the border colour = background
MIN_FOREGROUND_RATIO = 0.05  # below this we cannot isolate the product (UD3 A2)


def _border_colour(arr: np.ndarray) -> tuple[np.ndarray, float]:
    """Median colour of a 4% frame around the image, plus how uniform that frame is."""
    h, w, _ = arr.shape
    bh, bw = max(1, h // 25), max(1, w // 25)
    border = np.concatenate([
        arr[:bh].reshape(-1, 3), arr[-bh:].reshape(-1, 3),
        arr[:, :bw].reshape(-1, 3), arr[:, -bw:].reshape(-1, 3),
    ])
    median = np.median(border, axis=0)
    uniform_ratio = float(np.mean(np.linalg.norm(border - median, axis=1) < BACKGROUND_DISTANCE))
    return median, uniform_ratio


PRODUCT_MERGE_DISTANCE = 55.0   # looser than for rooms: shading on one fabric is not a second colour
PRODUCT_MIN_SHARE_PCT = 10.0    # a colour covering less of the product than this is trim, not a colour
PRODUCT_MAX_COLOURS = 3


def extract_product_colour(image: Image.Image) -> ColourResult:
    return extract_product_colours(image)[0]


def extract_product_colours(image: Image.Image) -> list[ColourResult]:
    """The product's main colours, largest first (1 to 3). A plain sofa gives one;
    a two-tone wardrobe or a striped chair gives two or three."""
    small = image.copy()
    small.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
    arr = np.asarray(small, dtype=np.float32)

    bg, uniform_ratio = _border_colour(arr)
    pixels = arr.reshape(-1, 3)
    if uniform_ratio >= 0.6:
        # Plain studio/screenshot background: remove it.
        mask = np.linalg.norm(pixels - bg, axis=1) >= BACKGROUND_DISTANCE
    else:
        # Busy background (photo taken in a shop/room): keep the central 60% only.
        h, w, _ = arr.shape
        yy, xx = np.mgrid[0:h, 0:w]
        mask = ((np.abs(yy - h / 2) <= h * 0.3) & (np.abs(xx - w / 2) <= w * 0.3)).reshape(-1)
    return _product_colours(pixels[mask], len(pixels))


CUTOUT_SIDE = 512   # the cut-out model works at 512 px anyway


def extract_product_colours_cut(image: Image.Image, segment=None, detect=None
                                ) -> tuple[list[ColourResult], str]:
    """Like `extract_product_colours`, but first cuts the product out with the segmentation
    model (app/ai/product_cutout.py). Returns (colours, method): "model" when the cut-out was
    used, otherwise the old way ("background" removal or "centre" crop)."""
    from app.ai.product_cutout import cut_out

    work = image.convert("RGB")
    work.thumbnail((CUTOUT_SIDE, CUTOUT_SIDE), Image.Resampling.LANCZOS)
    arr = np.asarray(work, dtype=np.float32)
    bg, uniform_ratio = _border_colour(arr)
    background = (np.linalg.norm(arr - bg, axis=2) < BACKGROUND_DISTANCE) if uniform_ratio >= 0.6 else None

    found = cut_out(work, background, segment, detect)
    if found is None:
        method = "background" if background is not None else "centre"
        return extract_product_colours(image), method
    pixels = arr.reshape(-1, 3)
    return _product_colours(pixels[found.mask.reshape(-1)], len(pixels)), found.method


def _product_colours(foreground: np.ndarray, total_pixels: int) -> list[ColourResult]:
    if len(foreground) < MIN_FOREGROUND_RATIO * total_pixels or len(foreground) < 50:
        raise AppError(ErrorCode.PRODUCT_NOT_DETECTED, 422)

    centres, counts = _kmeans(foreground, 5)
    merged_c, merged_n = _merge_similar(centres, counts, PRODUCT_MERGE_DISTANCE)
    total = sum(merged_n)
    ranked = sorted(zip(merged_c, merged_n), key=lambda item: item[1], reverse=True)
    kept = [item for i, item in enumerate(ranked)
            if i == 0 or item[1] / total * 100 >= PRODUCT_MIN_SHARE_PCT][:PRODUCT_MAX_COLOURS]
    kept_total = sum(n for _, n in kept)
    return [_make_result(c, n / kept_total * 100) for c, n in kept]


# --------------------------------------------------------------------------
# Wall and floor colours
# --------------------------------------------------------------------------

WALL_BAND = (0.05, 0.45)       # rows (fraction of height) that are usually wall
FLOOR_BAND = (0.78, 1.0)       # rows that are usually floor
MIN_SURFACE_PIXELS = 400


def _surface_colour(arr: np.ndarray, keep: np.ndarray) -> ColourResult | None:
    pixels = arr[keep]
    if len(pixels) < MIN_SURFACE_PIXELS:
        return None
    centres, counts = _kmeans(pixels.astype(np.float32), 3)
    best = int(np.argmax(counts))
    return _make_result(centres[best], counts[best] / counts.sum() * 100)


def extract_surface_colours(image: Image.Image, boxes: list[tuple[float, float, float, float]]
                            ) -> tuple[ColourResult | None, ColourResult | None]:
    """(wall, floor) main colours. Pixels inside detected furniture boxes
    (x, y, w, h in original pixels) are ignored, so a sofa is not mistaken for
    the wall. Either value is None when too little of that surface is visible."""
    small = image.copy()
    small.thumbnail((MAX_SIDE, MAX_SIDE), Image.Resampling.LANCZOS)
    sx, sy = small.width / image.width, small.height / image.height
    arr = np.asarray(small)
    h, w = arr.shape[:2]

    free = np.ones((h, w), dtype=bool)
    for x, y, bw, bh in boxes:
        free[int(y * sy):int((y + bh) * sy) + 1, int(x * sx):int((x + bw) * sx) + 1] = False

    rows = np.arange(h)[:, None] / max(h - 1, 1)
    wall_rows = (rows >= WALL_BAND[0]) & (rows <= WALL_BAND[1])
    floor_rows = (rows >= FLOOR_BAND[0]) & (rows <= FLOOR_BAND[1])
    return _surface_colour(arr, free & wall_rows), _surface_colour(arr, free & floor_rows)

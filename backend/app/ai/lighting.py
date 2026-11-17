"""Lighting correction (white balance) before measuring a room's colours.

Under a yellow bulb a white wall photographs as cream and a grey sofa as beige, so the palette,
the wall/floor colours and every recommendation built on them drift towards yellow.

Two ways to correct:
- Manual: the user taps something that is really white or light grey (ceiling, white wall, door
  frame, a sheet of paper). Whatever colour that spot has in the photo is the light's colour,
  so each channel is scaled to make it neutral. Most accurate.
- Automatic: the brightest near-neutral pixels of a room (ceiling, white walls, frames) are
  usually white in reality, so their average tint is taken as the light's colour (the classic
  "white patch" idea, made robust). Because a room may truly have cream walls, the automatic
  correction is only applied when the tint is clear, and only partly (AUTO_STRENGTH).

The correction is applied to a copy used for colour measurement; the stored photo is unchanged.
"""

from dataclasses import dataclass

import numpy as np
from PIL import Image

WORK_SIDE = 300
AUTO_TOP_SHARE = 0.10        # brightest 10% of pixels ...
AUTO_MAX_SATURATION = 0.55   # ... that are not strongly coloured (a white wall under a bulb is ~0.4)
AUTO_MIN_PIXELS = 0.01       # need at least 1% of the photo to judge
AUTO_MIN_CAST = 1.15         # strongest/weakest channel gain below this = neutral enough, leave it
AUTO_STRENGTH = 0.8          # apply 80% of the estimated correction (cream walls exist)
AUTO_GAIN_RANGE = (0.8, 1.25)
MANUAL_GAIN_RANGE = (0.6, 1.7)
MANUAL_PATCH = 0.03          # radius of the tapped patch, fraction of the longer side
CLIPPED = 254                # pixels this bright in any channel tell nothing about the light


@dataclass(frozen=True)
class LightingFix:
    method: str                          # auto | manual
    gains: tuple[float, float, float]    # multiply R, G, B by these

    @property
    def warm(self) -> bool:
        """The light was yellow/orange (blue had to be raised)."""
        return self.gains[2] > self.gains[0]


def _small(image: Image.Image) -> np.ndarray:
    work = image.convert("RGB")
    work.thumbnail((WORK_SIDE, WORK_SIDE))
    return np.asarray(work, np.float32)


def _gains_to_neutral(rgb: np.ndarray) -> np.ndarray:
    """Per-channel gains that make `rgb` grey, keeping its brightness."""
    rgb = np.maximum(rgb, 1.0)
    return rgb.mean() / rgb


def estimate_auto(image: Image.Image) -> LightingFix | None:
    arr = _small(image).reshape(-1, 3)
    mx, mn = arr.max(axis=1), arr.min(axis=1)
    usable = (mx < CLIPPED) & (mx > 40)
    sat = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1), 0)
    lum = arr.mean(axis=1)
    if usable.sum() < AUTO_MIN_PIXELS * len(arr):
        return None
    bright = lum >= np.quantile(lum[usable], 1 - AUTO_TOP_SHARE)
    pick = usable & bright & (sat <= AUTO_MAX_SATURATION)
    if pick.sum() < AUTO_MIN_PIXELS * len(arr):
        return None
    gains = _gains_to_neutral(np.median(arr[pick], axis=0))
    if gains.max() / gains.min() < AUTO_MIN_CAST:
        return None
    gains = np.clip(gains ** AUTO_STRENGTH, *AUTO_GAIN_RANGE)
    return LightingFix("auto", tuple(round(float(g), 3) for g in gains))  # type: ignore[arg-type]


def from_white_point(image: Image.Image, x: float, y: float) -> LightingFix | None:
    """`x`, `y`: the tapped spot as fractions (0-1) of the photo's width and height."""
    arr = _small(image)
    h, w, _ = arr.shape
    r = max(2, round(MANUAL_PATCH * max(h, w)))
    cx, cy = round(np.clip(x, 0, 1) * (w - 1)), round(np.clip(y, 0, 1) * (h - 1))
    patch = arr[max(0, cy - r):cy + r + 1, max(0, cx - r):cx + r + 1].reshape(-1, 3)
    patch = patch[patch.max(axis=1) < CLIPPED]
    if len(patch) < 4 or patch.mean() < 30:
        return None          # too dark or blown out to tell the light's colour
    gains = np.clip(_gains_to_neutral(np.median(patch, axis=0)), *MANUAL_GAIN_RANGE)
    return LightingFix("manual", tuple(round(float(g), 3) for g in gains))  # type: ignore[arg-type]


def apply(image: Image.Image, fix: LightingFix | None) -> Image.Image:
    if fix is None:
        return image
    arr = np.asarray(image.convert("RGB"), np.float32) * np.array(fix.gains, np.float32)
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))

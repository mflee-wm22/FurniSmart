"""The 2D plan shown in the user's own room photo ("virtual staging", v1.20).

Everything on the plan appears in the photo where the plan puts it, in its colour:
  * a piece still where the photo shows it keeps its real pixels (repainted if the user gave it
    a colour on the plan);
  * a piece the user MOVED is erased from its old place (inpainting.py) and its real cut-out
    (MobileSAM) is put at the new place, smaller or bigger for the new distance. A piece that
    was TURNED cannot be shown by a flat cut-out, so it is drawn as a 3D model instead;
  * a piece REMOVED from the plan is erased;
  * NEW pieces (suggested or added) are drawn as simple 3D models: boxes and cylinders shaped
    like the piece (sofa with back, arms and cushions; bed with headboard, duvet and pillows...),
    shaded by one soft light, with a contact shadow on the floor.

Geometry. A pinhole camera is estimated from the photo: a phone's main camera (focal length
0.75 x the longer side, i.e. ~26 mm), held 1.4 m above the floor, looking at the back wall, so
far away that the back wall fills the photo's width (the same assumption the room-size estimate
makes). Its tilt comes from where the floor meets the back wall in the photo. The plan's
coordinates are then matched to the photo through the pieces that are in both (anchors): the
plan was made with a simpler rule, so each anchor says how far the camera's floor position of a
piece is from its plan position, and every drawn piece is shifted by the weighted average of
those offsets. A coffee table planned in front of the real sofa is therefore drawn in front of
it in the photo.

Limits (shown to the user): drawn pieces are simple models, not photos; pieces where the photo
cannot see (behind the camera, outside the frame) are not shown; the camera is estimated.
"""

from __future__ import annotations

import math
from collections.abc import Callable
from dataclasses import dataclass, replace

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from app.ai import recolour
from app.ai.furniture_classes import FURNITURE
from app.ai.furniture_detection import Detection
from app.ai.space_planning import BACK_WALL_FOOT, LayoutItem, LayoutPlan

FOCAL_RATIO = 0.75          # focal length / the photo's longer side (phone main camera, ~26 mm)
CAMERA_HEIGHT_M = 1.4       # a phone held at chest height
NEAR_M = 0.3                # nothing closer to the camera than this is drawn
MOVED_M = 0.3               # a piece further than this from where the photo shows it was moved
MAX_SHIFT_M = 1.5           # an anchor offset larger than this is not trusted
SUPERSAMPLE = 2             # drawn at 2x and scaled down: smooth edges
STAGE_MAX_SIDE = 1280       # the photo view is made at most this wide (memory, speed)
LIGHT = np.array([-0.35, 0.55, 0.75]) / np.linalg.norm([-0.35, 0.55, 0.75])  # upper left, from the camera side
# Riders: things on top of a piece that are not on the plan (a TV on a TV stand) move with it.
RIDERS = {"tv"}
# A moved piece is shown by its own cut-out only if it stays about as far from the camera
# (a cut-out enlarged 2x is blurred) and is not thin (a lamp or a plant cuts out badly).
MIN_CUT_SCALE, MAX_CUT_SCALE = 0.75, 1.35
DRAW_WHEN_MOVED = {"lamp", "potted plant", "rug"}

# Colour of a piece the user gave no colour: a plain, believable material.
DEFAULT_COLOUR = {
    "sofa": "#8C8A85", "armchair": "#9A8B78", "ottoman": "#8C8A85", "chair": "#A47E58",
    "dining table": "#A47E58", "coffee table": "#A47E58", "side table": "#A47E58", "desk": "#C8B79E",
    "bed": "#E4DED3", "wardrobe": "#D9CDB8", "cabinet": "#C8B79E", "bookshelf": "#A47E58",
    "tv stand": "#6F5A45", "lamp": "#EFE6D2", "rug": "#B9A58C", "potted plant": "#C9C2B6",
    "refrigerator": "#E6E6E4",
}
FIXED_COLOUR = {
    "wood": (122, 92, 67), "dark": (46, 42, 38), "white": (242, 240, 235), "metal": (150, 150, 150),
    "green": (78, 122, 69), "green2": (95, 143, 79), "soil": (70, 55, 45),
}
BOOK_COLOURS = [(139, 58, 58), (58, 90, 139), (201, 166, 107), (91, 127, 91), (232, 225, 213), (68, 68, 68)]


# --------------------------------------------------------------------------- camera

@dataclass(frozen=True)
class Camera:
    """World = plan metres: x along the back wall, y from the back wall towards the camera, z up."""
    width: int
    height: int
    f: float
    x: float
    y: float
    h: float
    pitch: float            # radians, looking down = positive
    yaw: float = 0.0        # radians, turned towards +x (right) = positive

    @property
    def cx(self) -> float:
        return self.width / 2

    @property
    def cy(self) -> float:
        return self.height / 2

    def _axes(self) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        """The camera's right, up and forward directions in the world."""
        c, s = math.cos(self.pitch), math.sin(self.pitch)
        cy, sy = math.cos(self.yaw), math.sin(self.yaw)
        heading = np.array([sy, -cy, 0.0])
        z = np.array([0.0, 0.0, 1.0])
        return np.array([cy, sy, 0.0]), s * heading + c * z, c * heading - s * z

    def to_cam(self, pts: np.ndarray) -> np.ndarray:
        """World points (N, 3) -> camera coordinates (N, 3): right, up, forward."""
        p = np.asarray(pts, float).reshape(-1, 3) - [self.x, self.y, self.h]
        right, up, fwd = self._axes()
        return np.stack([p @ right, p @ up, p @ fwd], axis=1)

    def project_cam(self, cam: np.ndarray) -> np.ndarray:
        """Camera coordinates (forward > 0) -> pixels (N, 2)."""
        return np.stack([self.cx + self.f * cam[:, 0] / cam[:, 2],
                         self.cy - self.f * cam[:, 1] / cam[:, 2]], axis=1)

    def project(self, pts: np.ndarray) -> np.ndarray:
        return self.project_cam(self.to_cam(pts))

    def forward(self, x: float, y: float, z: float = 0.0) -> float:
        """Distance in front of the camera (along its view)."""
        return float(self.to_cam(np.array([[x, y, z]]))[0, 2])

    def floor_point(self, u: float, v: float) -> tuple[float, float] | None:
        """The floor point seen at pixel (u, v); None above the horizon."""
        right, up, fwd = self._axes()
        ray = right * (u - self.cx) / self.f + up * (-(v - self.cy) / self.f) + fwd
        if ray[2] >= -1e-6:
            return None
        t = -self.h / ray[2]
        return self.x + t * ray[0], self.y + t * ray[1]


def estimate_camera(length_m: float, image_width: int, image_height: int, back_foot: float,
                    vanishing: tuple[float, float] | None = None,
                    span: tuple[float, float] | None = None) -> Camera:
    """A camera that sees the plan's room the way the photo shows it.

    `back_foot`: where the floor meets the back wall (0 = top, 1 = bottom of the photo).
    `span`: where the back wall begins and ends across the photo (pixels); None = the whole
    width, which is what the plan assumed when it was made from the photo. The plan's room length
    is laid on that span: this fixes the scale, so a 2.1 m sofa takes 2.1 / length of the wall,
    as on the plan. `vanishing`: the point the room's depth lines run to; it is on the horizon,
    so it gives the camera's tilt and turn. Without it the camera is guessed level-ish at 1.4 m,
    tilted so the back wall's foot is where the photo shows it."""
    f = FOCAL_RATIO * max(image_width, image_height)
    cx, cy = image_width / 2, image_height / 2
    foot_v = back_foot * image_height
    left, right = span or (0.0, float(image_width))
    tilts = []
    if vanishing is not None and vanishing[1] < foot_v - 0.02 * image_height:
        pitch = math.atan((cy - vanishing[1]) / f)
        tilts.append((pitch, -math.atan((vanishing[0] - cx) * math.cos(pitch) / f)))
    guess = f * length_m / max(right - left, 1.0)            # roughly how far away the wall is
    tilts.append((min(max(math.atan(CAMERA_HEIGHT_M / guess) - math.atan((foot_v - cy) / f), -0.15), 0.9), 0.0))
    for pitch, yaw in tilts:
        unit = Camera(image_width, image_height, f, 0.0, 0.0, 1.0, pitch, yaw)   # 1 m high, at (0, 0)
        a, b = unit.floor_point(left, foot_v), unit.floor_point(right, foot_v)
        if a is None or b is None or math.dist(a, b) < 1e-6:
            continue
        height = length_m / math.dist(a, b)                # the scale that makes the wall `length_m` long
        if 0.3 <= height <= 4.0:
            # Put the camera where the wall's left end is plan x = 0 and the wall is plan y = 0.
            return Camera(image_width, image_height, f, -a[0] * height, -a[1] * height, height, pitch, yaw)
    return Camera(image_width, image_height, f, length_m / 2, guess, CAMERA_HEIGHT_M, tilts[-1][0])


def back_wall_span(photo: Image.Image, foot: float, vanishing: tuple[float, float] | None
                   ) -> tuple[float, float] | None:
    """Where the back wall begins and ends across the photo (pixels), from the room's corners.

    A corner is an upright edge from high up the wall down to (near) the back wall's foot.
    Corners are often broken into pieces by soft shadows, so upright pieces at the same place
    across the photo are joined first. Edges that go lower than the foot belong to the nearer side
    walls (a door, a window) and are left out. The outermost corner on each side of the view's
    centre wins (the back wall's own window frames are further in). None if both are not found."""
    import cv2

    scale = 800 / max(photo.size)
    small = photo.convert("L").resize((round(photo.width * scale), round(photo.height * scale)))
    grey = np.asarray(small)
    h, w = grey.shape
    found = cv2.createLineSegmentDetector(cv2.LSD_REFINE_STD).detect(grey)[0]
    if found is None:
        return None
    upright = sorted(((x1 + x2) / 2, min(y1, y2) / h, max(y1, y2) / h)
                     for x1, y1, x2, y2 in found[:, 0]
                     if abs(y2 - y1) >= 0.04 * h and abs(x2 - x1) <= math.tan(math.radians(6)) * abs(y2 - y1))
    groups: list[list[float]] = []                      # x, top, bottom, length
    for x, top, bottom in upright:
        if groups and abs(x - groups[-1][0]) <= 0.012 * w:
            g = groups[-1]
            g[1], g[2], g[3] = min(g[1], top), max(g[2], bottom), g[3] + bottom - top
        else:
            groups.append([x, top, bottom, bottom - top])
    centre = (vanishing[0] * scale) if vanishing is not None else w / 2
    centre = min(max(centre, 0.25 * w), 0.75 * w)
    left, right = None, None
    for x, top, bottom, length in groups:
        if length < 0.15 or not (foot - 0.3 <= bottom <= foot + 0.03) or top > foot - 0.15:
            continue
        if x < centre:
            left = x if left is None else min(left, x)
        else:
            right = x if right is None else max(right, x)
    if left is None or right is None or right - left < 0.2 * w:
        return None
    return left / scale, right / scale


def vanishing_point(photo: Image.Image) -> tuple[float, float] | None:
    """Where the room's depth lines meet (pixels of `photo`), or None if they do not agree.

    Straight edges are found with OpenCV's line segment detector; the slanted ones (12 to 78
    degrees) are the room's depth lines in a photo facing a wall: floorboards, the foot and top
    of the side walls, the ceiling edges. Crossings of two of them are candidates; the one most
    (and the longest) lines point at wins (RANSAC). At least three lines, not all parallel, must
    agree, else there is no trusted answer."""
    import cv2

    scale = 800 / max(photo.size)
    small = photo.convert("L").resize((round(photo.width * scale), round(photo.height * scale)))
    grey = np.asarray(small)
    found = cv2.createLineSegmentDetector(cv2.LSD_REFINE_STD).detect(grey)[0]
    if found is None:
        return None
    arr = found[:, 0].astype(float)
    d = arr[:, 2:] - arr[:, :2]
    lengths = np.hypot(d[:, 0], d[:, 1])
    angles = np.degrees(np.arctan2(np.abs(d[:, 1]), np.abs(d[:, 0])))
    keep = (lengths >= 0.04 * 800) & (angles >= 12) & (angles <= 78)
    arr, d, lengths = arr[keep], d[keep], lengths[keep]
    if len(arr) < 3:
        return None
    direction = np.degrees(np.arctan2(d[:, 1], d[:, 0])) % 180          # 0-180, sign of slope kept
    ones = np.ones(len(arr))
    homo = np.cross(np.column_stack([arr[:, :2], ones]), np.column_stack([arr[:, 2:], ones]))
    mids = (arr[:, :2] + arr[:, 2:]) / 2
    rng = np.random.default_rng(0)
    h_img, w_img = grey.shape
    best, best_score = None, 0.0
    weights = lengths / lengths.sum()
    for _ in range(400):
        i, j = rng.choice(len(arr), 2, replace=False, p=weights)
        if abs(direction[i] - direction[j]) < 6:
            continue
        pt = np.cross(homo[i], homo[j])
        if abs(pt[2]) < 1e-9:
            continue
        vp = pt[:2] / pt[2]
        if not (-0.5 * w_img <= vp[0] <= 1.5 * w_img and 0.05 * h_img <= vp[1] <= 0.85 * h_img):
            continue
        to_vp = vp - mids
        cos = np.abs(np.sum(to_vp * d, axis=1)) / (np.hypot(to_vp[:, 0], to_vp[:, 1]) * lengths + 1e-9)
        agree = cos > math.cos(math.radians(1.5))
        if agree.sum() < 3 or np.ptp(direction[agree]) < 8:
            continue
        score = float(lengths[agree].sum())
        if score > best_score:
            best, best_score = vp, score
    if best is None:
        return None
    return float(best[0] / scale), float(best[1] / scale)


def wall_foot(photo: Image.Image, floor_top: float | None, vanishing: tuple[float, float] | None
              ) -> float | None:
    """Where the back wall meets the floor (0 = top, 1 = bottom), from the skirting line.

    The skirting of the back wall is a long level edge below the horizon in the middle of the
    view (OpenCV line segment detector). Of the long ones (at least 60 % as long as the longest),
    the highest wins: floorboards laid across the room and the fronts of rugs are lower. The
    detector's floor box (`floor_top`, often a bit high) only narrows the search."""
    import cv2

    scale = 800 / max(photo.size)
    small = photo.convert("L").resize((round(photo.width * scale), round(photo.height * scale)))
    grey = np.asarray(small)
    h, w = grey.shape
    found = cv2.createLineSegmentDetector(cv2.LSD_REFINE_STD).detect(grey)[0]
    if found is None:
        return None
    top = (vanishing[1] / photo.height + 0.03) if vanishing is not None else 0.3
    bottom = 0.97
    if floor_top is not None:
        top, bottom = max(top, floor_top - 0.1), min(bottom, floor_top + 0.3)
    centre = (vanishing[0] * scale) if vanishing is not None else w / 2
    centre = min(max(centre, 0.3 * w), 0.7 * w)
    lines = []
    for x1, y1, x2, y2 in found[:, 0]:
        length = math.hypot(x2 - x1, y2 - y1)
        level = abs(y2 - y1) <= math.tan(math.radians(3)) * abs(x2 - x1)
        middle = min(x1, x2) < centre + 0.3 * w and max(x1, x2) > centre - 0.3 * w
        row = (y1 + y2) / 2 / h
        if level and middle and length >= 0.12 * w and top <= row <= bottom:
            lines.append((length, row))
    if not lines:
        return None
    longest = max(length for length, _ in lines)
    return min(row for length, row in lines if length >= 0.6 * longest)


# --------------------------------------------------------------------------- which way a piece faces

def _fits_along(item: LayoutItem, wall: str) -> bool:
    """True if the piece's long side (as the catalogue defines it) lies along `wall`."""
    spec = FURNITURE.get(item.furniture_type)
    if spec is None or abs(spec.along_wall_m - spec.depth_m) < 0.05 or abs(item.width_m - item.depth_m) < 0.05:
        return True
    along_is_x = (item.width_m > item.depth_m) == (spec.along_wall_m > spec.depth_m)
    return (wall in ("top", "bottom")) == along_is_x


def piece_back(items: list[LayoutItem], i: int, length: float, width: float) -> str:
    """The wall the piece turns its back to. Same rules as the app's plan (geometry.dart pieceBack)."""
    item = items[i]
    cx, cy = item.x_m + item.width_m / 2, item.y_m + item.depth_m / 2

    def away_from(o: LayoutItem) -> str:
        dx, dy = o.x_m + o.width_m / 2 - cx, o.y_m + o.depth_m / 2 - cy
        return ("left" if dx > 0 else "right") if abs(dx) > abs(dy) else ("top" if dy > 0 else "bottom")

    def gap(o: LayoutItem) -> float:
        dx = max(o.x_m - (item.x_m + item.width_m), item.x_m - (o.x_m + o.width_m), 0.0)
        dy = max(o.y_m - (item.y_m + item.depth_m), item.y_m - (o.y_m + o.depth_m), 0.0)
        return math.hypot(dx, dy)

    def nearest(types: set[str], within: float) -> LayoutItem | None:
        best, best_gap = None, within
        for o in items:
            if o is item or o.furniture_type not in types:
                continue
            g = gap(o)
            if g <= best_gap:
                best, best_gap = o, g
        return best

    if item.furniture_type == "chair":
        table = nearest({"desk", "dining table"}, 0.6)
        if table is not None:
            return away_from(table)
    if item.furniture_type in ("sofa", "armchair"):
        tv = nearest({"tv stand"}, math.inf)
        if tv is not None and _fits_along(item, away_from(tv)):
            return away_from(tv)
    gaps = {"top": item.y_m, "bottom": width - (item.y_m + item.depth_m),
            "left": item.x_m, "right": length - (item.x_m + item.width_m)}
    pool = [w for w in ("top", "right", "bottom", "left") if _fits_along(item, w)] or list(gaps)
    return min(pool, key=lambda w: gaps[w])


# --------------------------------------------------------------------------- 3D models

@dataclass(frozen=True)
class Part:
    """A box, or a cylinder (`round`), in the piece's own frame: a along its back wall, b from its
    back towards its front, z up. Material: a key of FIXED_COLOUR, or main / soft / shade."""
    a0: float
    a1: float
    b0: float
    b1: float
    z0: float
    z1: float
    material: str = "main"
    round: bool = False


def _legs(a: float, b: float, height: float, size: float = 0.05, inset: float = 0.04,
          material: str = "dark") -> list[Part]:
    return [Part(x, x + size, y, y + size, 0, height, material)
            for x in (inset, a - inset - size) for y in (inset, b - inset - size)]


def model_parts(ftype: str, a: float, b: float) -> list[Part]:
    """The piece as boxes: `a` = size along its back wall, `b` = depth (metres)."""
    if ftype in ("sofa", "armchair"):
        top = 0.85 if ftype == "sofa" else 0.82
        arm = min(0.2, a * (0.14 if ftype == "sofa" else 0.17))
        back = min(0.25, b * 0.26)
        parts = _legs(a, b, 0.1) + [
            Part(0, a, 0, b, 0.1, 0.4),
            Part(0, a, 0, back, 0.4, top),
            Part(0, arm, 0, b, 0.4, 0.62), Part(a - arm, a, 0, b, 0.4, 0.62),
        ]
        seat = a - 2 * arm
        n = 1 if ftype == "armchair" else min(max(round(seat / 0.7), 1), 4)
        for k in range(n):
            x0 = arm + seat * k / n
            parts.append(Part(x0 + 0.01, x0 + seat / n - 0.01, back, b - 0.03, 0.4, 0.5, "soft"))
            parts.append(Part(x0 + 0.02, x0 + seat / n - 0.02, back, back + 0.13, 0.5, top - 0.06, "soft"))
        return parts
    if ftype == "ottoman":
        return _legs(a, b, 0.06, 0.04) + [Part(0.02, a - 0.02, 0.02, b - 0.02, 0.06, 0.42)]
    if ftype == "chair":
        return _legs(a, b, 0.44, 0.035, 0.03, "shade") + [
            Part(0.02, a - 0.02, 0.02, b - 0.02, 0.42, 0.47),
            Part(0.04, a - 0.04, 0.02, 0.07, 0.47, 0.9),
        ]
    if ftype in ("dining table", "coffee table", "side table"):
        top = {"dining table": 0.75, "coffee table": 0.42, "side table": 0.55}[ftype]
        parts = _legs(a, b, top - 0.04, 0.06 if ftype == "dining table" else 0.045, 0.05, "shade")
        parts.append(Part(0, a, 0, b, top - 0.04, top))
        if ftype == "coffee table":
            parts.append(Part(0.05, a - 0.05, 0.05, b - 0.05, 0.1, 0.13))
        return parts
    if ftype == "desk":
        return [
            Part(0, a, 0, b, 0.71, 0.75),
            Part(0, 0.04, 0.02, b - 0.02, 0, 0.71, "shade"),
            Part(a - 0.42, a - 0.02, 0.03, b - 0.03, 0.06, 0.71, "shade"),
            Part(0.04, a - 0.42, 0.02, 0.05, 0.35, 0.71, "shade"),
        ]
    if ftype == "bed":
        pillow = (a - 0.16) / 2
        return _legs(a, b, 0.1, 0.06, 0.03, "wood") + [
            Part(0, a, 0.06, b, 0.1, 0.3, "wood"),
            Part(0, a, 0, 0.07, 0.1, 1.05, "shade"),
            Part(0.02, a - 0.02, 0.08, b - 0.01, 0.3, 0.48, "white"),
            Part(0, a, b * 0.36, b, 0.3, 0.52),
            Part(0.06, 0.06 + pillow, 0.1, 0.42, 0.48, 0.6, "white"),
            Part(a - 0.06 - pillow, a - 0.06, 0.1, 0.42, 0.48, 0.6, "white"),
        ]
    if ftype == "wardrobe":
        n = max(2, round(a / 0.5))
        parts = [Part(0.02, a - 0.02, 0.02, b - 0.02, 0, 0.06, "dark"), Part(0, a, 0, b, 0.06, 2.0)]
        for k in range(1, n):
            parts.append(Part(k * a / n - 0.006, k * a / n + 0.006, b, b + 0.004, 0.1, 1.96, "dark"))
        for k in range(n):
            x = (k + 0.5) * a / n + (0.08 if k % 2 == 0 else -0.08) * min(1.0, a / n / 0.5)
            parts.append(Part(x - 0.01, x + 0.01, b, b + 0.02, 0.95, 1.2, "metal"))
        return parts
    if ftype == "cabinet":
        return [Part(0.02, a - 0.02, 0.02, b - 0.02, 0, 0.06, "dark"), Part(0, a, 0, b, 0.06, 0.85),
                Part(a / 2 - 0.006, a / 2 + 0.006, b, b + 0.004, 0.1, 0.81, "dark"),
                Part(a / 2 - 0.08, a / 2 - 0.06, b, b + 0.02, 0.6, 0.75, "metal"),
                Part(a / 2 + 0.06, a / 2 + 0.08, b, b + 0.02, 0.6, 0.75, "metal")]
    if ftype == "bookshelf":
        top = 1.8
        parts = [Part(0, 0.03, 0, b, 0, top), Part(a - 0.03, a, 0, b, 0, top), Part(0, a, 0, b, top - 0.03, top),
                 Part(0, a, 0, b, 0, 0.06), Part(0.03, a - 0.03, 0, 0.02, 0.06, top - 0.03, "shade")]
        step = (top - 0.09) / 5
        for k in range(1, 5):
            z = 0.06 + k * step
            parts.append(Part(0.03, a - 0.03, 0, b, z - 0.025, z))
        for k in range(5):                                       # books, the same every time
            z, x, n = 0.06 + k * step, 0.05, 0
            while x < a - 0.12 and n < 14:
                w = 0.025 + ((k * 7 + n * 3) % 5) * 0.008
                h = min(step - 0.06, 0.17 + ((k + n * 5) % 4) * 0.025)
                if (k + n) % 6 != 5:                             # a gap now and then
                    parts.append(Part(x, x + w, 0.03, b - 0.04, z, z + h, f"book{(k * 3 + n) % len(BOOK_COLOURS)}"))
                x += w + 0.004
                n += 1
        return parts
    if ftype == "tv stand":
        return _legs(a, b, 0.08, 0.04, 0.05) + [
            Part(0, a, 0, b, 0.08, 0.5),
            Part(a / 2 - 0.006, a / 2 + 0.006, b, b + 0.004, 0.1, 0.48, "dark"),
        ]
    if ftype == "lamp":
        c = (a / 2, b / 2)
        return [Part(c[0] - 0.14, c[0] + 0.14, c[1] - 0.14, c[1] + 0.14, 0, 0.03, "dark", True),
                Part(c[0] - 0.015, c[0] + 0.015, c[1] - 0.015, c[1] + 0.015, 0.03, 1.4, "metal", True),
                Part(c[0] - 0.2, c[0] + 0.2, c[1] - 0.2, c[1] + 0.2, 1.3, 1.62, "main", True)]
    if ftype == "rug":
        return [Part(0, a, 0, b, 0, 0.012)]
    if ftype == "potted plant":
        r = min(a, b) * 0.35
        c = (a / 2, b / 2)
        return [Part(c[0] - r, c[0] + r, c[1] - r, c[1] + r, 0, 0.36, "main", True),
                Part(c[0] - r * 0.9, c[0] + r * 0.9, c[1] - r * 0.9, c[1] + r * 0.9, 0.36, 0.38, "soil", True),
                Part(c[0] - r * 1.5, c[0] + r * 1.5, c[1] - r * 1.5, c[1] + r * 1.5, 0.38, 0.78, "green", True),
                Part(c[0] - r * 1.1, c[0] + r * 1.1, c[1] - r * 1.1, c[1] + r * 1.1, 0.75, 1.05, "green2", True)]
    if ftype == "refrigerator":
        return [Part(0, a, 0, b, 0, 1.8), Part(0.02, a - 0.02, b, b + 0.004, 1.2, 1.21, "dark"),
                Part(a - 0.1, a - 0.08, b, b + 0.03, 1.3, 1.6, "metal"),
                Part(a - 0.1, a - 0.08, b, b + 0.03, 0.8, 1.1, "metal")]
    return [Part(0, a, 0, b, 0, 0.8)]


def _local_to_plan(item: LayoutItem, back: str) -> tuple[float, float, Callable[[np.ndarray, np.ndarray], tuple]]:
    """(along, depth) of the piece and a function mapping its own (a, b) to plan (x, y)."""
    x0, y0, w, d = item.x_m, item.y_m, item.width_m, item.depth_m
    if back == "top":
        return w, d, lambda a, b: (x0 + a, y0 + b)
    if back == "bottom":
        return w, d, lambda a, b: (x0 + w - a, y0 + d - b)
    if back == "left":
        return d, w, lambda a, b: (x0 + b, y0 + d - a)
    return d, w, lambda a, b: (x0 + w - b, y0 + a)


def _part_faces(p: Part) -> list[np.ndarray]:
    """Faces (k, 3) of a part in its own frame."""
    if p.round:
        ca, cb = (p.a0 + p.a1) / 2, (p.b0 + p.b1) / 2
        ra, rb = (p.a1 - p.a0) / 2, (p.b1 - p.b0) / 2
        ang = np.linspace(0, 2 * math.pi, 13)[:-1]
        ring = np.stack([ca + ra * np.cos(ang), cb + rb * np.sin(ang)], axis=1)
        bottom = np.column_stack([ring, np.full(12, p.z0)])
        top = np.column_stack([ring, np.full(12, p.z1)])
        faces = [top, bottom[::-1]]
        for k in range(12):
            j = (k + 1) % 12
            faces.append(np.array([bottom[k], bottom[j], top[j], top[k]]))
        return faces
    a0, a1, b0, b1, z0, z1 = p.a0, p.a1, p.b0, p.b1, p.z0, p.z1
    c = np.array([[a0, b0, z0], [a1, b0, z0], [a1, b1, z0], [a0, b1, z0],
                  [a0, b0, z1], [a1, b0, z1], [a1, b1, z1], [a0, b1, z1]], float)
    return [c[[4, 5, 6, 7]], c[[3, 2, 1, 0]], c[[0, 1, 5, 4]], c[[2, 3, 7, 6]], c[[1, 2, 6, 5]], c[[3, 0, 4, 7]]]


def _rgb(hex_code: str) -> np.ndarray:
    h = hex_code.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float)


@dataclass(frozen=True)
class Look:
    """How the photo is lit, so drawn pieces do not look pasted in."""
    tint: np.ndarray        # per channel, around 1
    brightness: float

    @staticmethod
    def of(photo: np.ndarray) -> Look:
        mean = photo.reshape(-1, 3).mean(axis=0)
        grey = float(mean.mean()) or 1.0
        return Look(1 + 0.35 * (mean / grey - 1), min(max(grey / 255 / 0.5, 0.78), 1.08))


def _material(name: str, main: np.ndarray) -> np.ndarray:
    if name == "main":
        return main
    if name == "soft":
        return main + (255 - main) * 0.1
    if name == "shade":
        return main * 0.72
    if name.startswith("book"):
        return np.array(BOOK_COLOURS[int(name[4:])], float)
    return np.array(FIXED_COLOUR[name], float)


@dataclass
class Drawn:
    image: Image.Image | None   # RGBA, only the part of the photo the piece covers (`box`)
    box: tuple[int, int, int, int] | None   # where that part is (x0, y0, x1, y1); None = not visible


def draw_piece(item: LayoutItem, back: str, camera: Camera, look: Look, shift: tuple[float, float] = (0, 0)
               ) -> Drawn:
    """The piece as a shaded 3D model, on a transparent layer as big as the part of the photo it covers
    (a layer the size of a 12-megapixel photo, drawn at 2x, would not fit in the server's memory)."""
    along, depth, to_plan = _local_to_plan(item, back)
    main = _rgb(item.colour_hex or DEFAULT_COLOUR.get(item.furniture_type, "#A0A0A0"))
    cam_pos = np.array([camera.x, camera.y, camera.h])
    polys: list[tuple[float, np.ndarray, tuple[int, int, int]]] = []
    for part in model_parts(item.furniture_type, along, depth):
        faces = _part_faces(part)
        centre = np.mean([f.mean(axis=0) for f in faces], axis=0)
        colour = _material(part.material, main)
        for face in faces:
            x, y = to_plan(face[:, 0], face[:, 1])
            world = np.column_stack([x + shift[0], y + shift[1], face[:, 2]])
            normal = np.cross(world[1] - world[0], world[-1] - world[0])
            n = np.linalg.norm(normal)
            if n < 1e-9:
                continue
            normal /= n
            wc = np.column_stack([*to_plan(np.array([centre[0]]), np.array([centre[1]])), [centre[2]]])[0]
            wc[:2] += shift
            if np.dot(normal, world.mean(axis=0) - wc) < 0:
                normal = -normal                                   # outward
            if np.dot(normal, cam_pos - world.mean(axis=0)) <= 0:
                continue                                           # facing away
            cam = _clip_near(camera.to_cam(world))
            if len(cam) < 3:
                continue
            light = 0.62 + 0.38 * max(0.0, float(np.dot(normal, LIGHT)))
            rgb = np.clip(colour * look.tint * look.brightness * light, 0, 255)
            polys.append((float(cam[:, 2].mean()), camera.project_cam(cam), tuple(int(v) for v in rgb)))
    if not polys:
        return Drawn(None, None)
    every = np.concatenate([uv for _, uv, _ in polys])
    x0 = max(int(math.floor(every[:, 0].min())) - 2, 0)
    y0 = max(int(math.floor(every[:, 1].min())) - 2, 0)
    x1 = min(int(math.ceil(every[:, 0].max())) + 2, camera.width)
    y1 = min(int(math.ceil(every[:, 1].max())) + 2, camera.height)
    if x1 - x0 < 1 or y1 - y0 < 1:
        return Drawn(None, None)
    layer = Image.new("RGBA", ((x1 - x0) * SUPERSAMPLE, (y1 - y0) * SUPERSAMPLE), (0, 0, 0, 0))
    pen = ImageDraw.Draw(layer)
    for _, uv, rgb in sorted(polys, key=lambda p: -p[0]):     # far faces first
        pts = [((float(u) - x0) * SUPERSAMPLE, (float(v) - y0) * SUPERSAMPLE) for u, v in uv]
        edge = tuple(int(c * 0.8) for c in rgb)
        pen.polygon(pts, fill=(*rgb, 255), outline=(*edge, 255), width=1)
    layer = layer.resize((x1 - x0, y1 - y0), Image.LANCZOS)
    inner = layer.getbbox()
    if inner is None:
        return Drawn(None, None)
    return Drawn(layer, (x0, y0, x1, y1))


def _clip_near(cam: np.ndarray) -> np.ndarray:
    """Cut a polygon (camera coordinates) where it comes closer than NEAR_M (Sutherland-Hodgman)."""
    out = []
    n = len(cam)
    for i in range(n):
        p, q = cam[i], cam[(i + 1) % n]
        pin, qin = p[2] >= NEAR_M, q[2] >= NEAR_M
        if pin:
            out.append(p)
        if pin != qin:
            t = (NEAR_M - p[2]) / (q[2] - p[2])
            out.append(p + t * (q - p))
    return np.array(out) if out else np.zeros((0, 3))


def shadow(base: Image.Image, item: LayoutItem, camera: Camera, shift: tuple[float, float]) -> None:
    """A soft contact shadow on the floor under the piece (in place)."""
    if item.furniture_type == "rug":
        return
    m = 0.05
    corners = np.array([[item.x_m - m, item.y_m - m, 0], [item.x_m + item.width_m + m, item.y_m - m, 0],
                        [item.x_m + item.width_m + m, item.y_m + item.depth_m + m, 0],
                        [item.x_m - m, item.y_m + item.depth_m + m, 0]], float)
    corners[:, 0] += shift[0]
    corners[:, 1] += shift[1]
    cam = _clip_near(camera.to_cam(corners))
    if len(cam) < 3:
        return
    uv = camera.project_cam(cam)
    blur = max(4.0, base.width * 0.012)
    # Only the shadow's own area (with room for the blur) is worked on, not the whole photo.
    x0 = max(int(uv[:, 0].min() - 3 * blur), 0)
    y0 = max(int(uv[:, 1].min() - 3 * blur), 0)
    x1 = min(int(uv[:, 0].max() + 3 * blur) + 1, base.width)
    y1 = min(int(uv[:, 1].max() + 3 * blur) + 1, base.height)
    if x1 - x0 < 2 or y1 - y0 < 2:
        return
    mask = Image.new("L", (x1 - x0, y1 - y0), 0)
    ImageDraw.Draw(mask).polygon([(float(u) - x0, float(v) - y0) for u, v in uv], fill=255)
    if not mask.getbbox():
        return
    soft = mask.filter(ImageFilter.GaussianBlur(blur))
    tight = mask.filter(ImageFilter.GaussianBlur(max(2, base.width * 0.004)))
    dark = (np.asarray(soft, np.float32) * 0.22 + np.asarray(tight, np.float32) * 0.2) / 255
    region = base.crop((x0, y0, x1, y1))
    arr = np.asarray(region, np.float32) * (1 - dark[..., None])
    base.paste(Image.fromarray(arr.astype(np.uint8)), (x0, y0))


# --------------------------------------------------------------------------- matching plan and photo

@dataclass
class Match:
    """A piece in the photo and what the plan does with it."""
    detection: Detection
    origin: LayoutItem                 # where the plan first put it (from the photo)
    now: LayoutItem | None             # where it is on the plan now (None = removed)
    action: str = "keep"               # keep | move | turn | remove
    riders: list[Detection] | None = None


def match_plan(plan: LayoutPlan, detections: list[Detection], image_width: int, image_height: int
               ) -> tuple[list[Match], list[LayoutItem]]:
    """Pair every piece seen in the photo with its piece on the plan, and say what changed.
    Returns the pairs and the plan pieces that are not in the photo (to be drawn).

    Plans made since v1.20 remember, for each piece from the photo, its detection and where it
    was first put (photo_id, photo_x_m, photo_y_m): that is exact. Older plans are matched by
    making the plan from the photo again and pairing the closest pieces of each type."""
    if any(i.photo_id for i in plan.items):
        return _match_by_id(plan, detections)
    return _match_old(plan, detections)


def _match_old(plan: LayoutPlan, detections: list[Detection]) -> tuple[list[Match], list[LayoutItem]]:
    """A plan from before v1.20 does not say which piece is which, and guessing it (by making the
    plan again) went wrong often: real pieces were "moved" that the user never touched. So here
    every real piece stays as it is; the plan's pieces of the same type are paired with them left
    to right, and only the plan's extra pieces are drawn."""
    by_type: dict[str, list[Detection]] = {}
    for d in sorted(detections, key=lambda d: d.bbox_x + d.bbox_width / 2):
        by_type.setdefault(d.class_name, []).append(d)
    matches: list[Match] = []
    to_draw: list[LayoutItem] = []
    for item in sorted((i for i in plan.items if i.status == "existing"), key=lambda i: i.x_m):
        seen = by_type.get(item.furniture_type)
        if seen:
            matches.append(Match(seen.pop(0), item, item, "keep"))
        else:
            to_draw.append(item)
    return matches, to_draw + [i for i in plan.items if i.status != "existing"]


def _match_by_id(plan: LayoutPlan, detections: list[Detection]) -> tuple[list[Match], list[LayoutItem]]:
    by_id = {d.source_id: d for d in detections if d.source_id is not None}
    used: set[str] = set()
    matches: list[Match] = []
    loose: list[LayoutItem] = []
    for item in plan.items:
        if item.status != "existing":
            continue
        d = by_id.get(item.photo_id) if item.photo_id else None
        if d is None or item.photo_id in used or item.photo_x_m is None or item.photo_y_m is None:
            loose.append(item)
            continue
        used.add(item.photo_id)
        spec = FURNITURE.get(item.furniture_type)
        # As first planned: the catalogue's way round (its long side along the back wall).
        along, depth = (spec.along_wall_m, spec.depth_m) if spec else (item.width_m, item.depth_m)
        first = LayoutItem(item.furniture_type, item.photo_x_m, item.photo_y_m, along, depth, "existing")
        turned = _turned(first, item)
        origin = LayoutItem(item.furniture_type, item.photo_x_m, item.photo_y_m,
                            item.depth_m if turned else item.width_m, item.width_m if turned else item.depth_m,
                            "existing")
        action = "turn" if turned else "move" if _centre_gap(origin, item) > MOVED_M else "keep"
        matches.append(Match(d, origin, item, action))
    to_draw = []
    for item in loose:
        # An existing piece without its detection (e.g. added when the detections were corrected):
        # if the photo has an unclaimed piece of that type, it is that one, left where it is.
        d = next((d for d in detections if d.class_name == item.furniture_type and d.source_id not in used), None)
        if d is not None and d.source_id is not None:
            used.add(d.source_id)
            matches.append(Match(d, item, item, "keep"))
        else:
            to_draw.append(item)
    for d in detections:
        if d.source_id is not None and d.source_id not in used:
            matches.append(Match(d, LayoutItem(d.class_name, 0, 0, 0.1, 0.1, "existing"), None, "remove"))
    return matches, to_draw + [i for i in plan.items if i.status != "existing"]


def _centre_gap(a: LayoutItem, b: LayoutItem) -> float:
    return math.hypot(a.x_m + a.width_m / 2 - b.x_m - b.width_m / 2, a.y_m + a.depth_m / 2 - b.y_m - b.depth_m / 2)


def _turned(a: LayoutItem, b: LayoutItem) -> bool:
    """The long side changed direction (a square piece cannot be seen turned)."""
    if abs(a.width_m - a.depth_m) < 0.05 or abs(b.width_m - b.depth_m) < 0.05:
        return False
    return (a.width_m > a.depth_m) != (b.width_m > b.depth_m)


def foot(item: LayoutItem) -> tuple[float, float]:
    """The middle of the piece's edge nearest the camera, on the floor."""
    return item.x_m + item.width_m / 2, item.y_m + item.depth_m


def det_foot(d: Detection) -> tuple[float, float]:
    return d.bbox_x + d.bbox_width / 2, d.bbox_y + d.bbox_height


BEHIND_CAMERA = 0.9     # plan depth share (from the back wall) from which a piece is where the photographer stands


class PlanToPhoto:
    """Where a plan position is in the photo's world (see module doc).

    The plan was made from the photo with a simple rule (space_planning.build_layout): across the
    photo = along the back wall, and lower in the photo = nearer the front, linearly from the back
    wall's foot (`plan_foot`) to the photo's bottom. Here that rule is run backwards to find the
    pixel of a plan position, and the camera turns the pixel into a floor position. Pieces that
    are both in the photo and on the plan (anchors) then correct what the rule got wrong for them
    (snapped to a wall, pushed aside by another piece); every position is corrected by the
    distance-weighted average of the anchors' corrections."""

    def __init__(self, camera: Camera, plan: LayoutPlan, plan_foot: float, matches: list[Match],
                 direct: bool = False):
        """`direct`: the camera was set up on the plan itself (an empty room): no rule to undo."""
        self.camera, self.plan, self.plan_foot, self.direct = camera, plan, plan_foot, direct
        self.anchors: list[tuple[float, float, float, float]] = []
        for m in matches:
            seen = camera.floor_point(*det_foot(m.detection))
            guess = self._by_rule(*foot(m.origin))
            if seen is None or guess is None:
                continue
            sx, sy = seen[0] - guess[0], seen[1] - guess[1]
            if math.hypot(sx, sy) <= MAX_SHIFT_M:
                px, py = foot(m.origin)
                self.anchors.append((px, py, sx, sy))
        if self.anchors:
            self.anchors += [(x, 0.0, 0.0, 0.0) for x in (0.0, plan.room_length_m / 2, plan.room_length_m)]

    def share(self, y: float) -> float:
        """How far towards the front a plan depth is (0 = back wall, 1 = front wall)."""
        return min(max(y / max(self.plan.room_width_m, 0.1), 0.0), 1.0)

    def _by_rule(self, x: float, y: float) -> tuple[float, float] | None:
        cam = self.camera
        u = x / max(self.plan.room_length_m, 0.1) * cam.width
        v = (self.plan_foot + (1 - self.plan_foot) * self.share(y)) * cam.height
        return cam.floor_point(u, v)

    def world(self, x: float, y: float) -> tuple[float, float] | None:
        """The floor position of plan position (x, y); None if the photo cannot show it."""
        if self.direct:
            # The plan's front wall is where the photo was taken from.
            if self.share(y) >= BEHIND_CAMERA:
                return None
            return x, y * self.camera.y / max(self.plan.room_width_m, 0.1)
        if self.share(y) >= BEHIND_CAMERA:
            return None                   # where the photographer stands: not in the photo
        guess = self._by_rule(x, y)
        if guess is None:
            return None
        if not self.anchors:
            return guess
        weights = [(1 / ((x - ax) ** 2 + (y - ay) ** 2 + 0.25), sx, sy) for ax, ay, sx, sy in self.anchors]
        total = sum(w for w, _, _ in weights)
        return (guess[0] + sum(w * sx for w, sx, _ in weights) / total,
                guess[1] + sum(w * sy for w, _, sy in weights) / total)

    def shift(self, item: LayoutItem) -> tuple[float, float] | None:
        """How far to move the piece (as planned, in metres) so it stands where the photo shows
        its plan position: the same move for every corner, so its shape and size stay true."""
        fx, fy = foot(item)
        at = self.world(fx, fy)
        return None if at is None else (at[0] - fx, at[1] - fy)


# --------------------------------------------------------------------------- the picture

@dataclass
class StagingResult:
    image: Image.Image
    kept: int = 0           # real pieces left where they are
    moved: int = 0          # real pieces cut out and put somewhere else
    drawn: int = 0          # pieces drawn as 3D models
    removed: int = 0        # real pieces erased
    hidden: int = 0         # plan pieces the photo cannot show (behind the camera, outside it)
    blocked: int = 0        # new pieces left out: a real piece stands where they would go (moves=False)
    camera: Camera | None = None


MaskFn = Callable[[Detection], "np.ndarray | None"]
FillFn = Callable[[np.ndarray, np.ndarray], np.ndarray]


def plan_foot_of(detections: list[Detection], image_height: int) -> float:
    """The back wall's foot as the plan assumed it (space_planning.build_layout)."""
    feet = [(d.bbox_y + d.bbox_height) / image_height for d in detections if d.class_name != "rug"]
    return min(min(feet), BACK_WALL_FOOT) if feet else BACK_WALL_FOOT


def stage(photo: Image.Image, plan: LayoutPlan, detections: list[Detection], *,
          floor_top: float | None, mask_of: MaskFn, fill: FillFn, moves: bool = True) -> StagingResult:
    """`detections`: everything found in the main photo (furniture and things like the TV).
    `mask_of(d)`: the object's pixels (bool, photo size) or None; `fill(rgb, hole)`: inpainting.
    `moves` False: the real pieces all stay as the photo shows them (nothing is erased or moved);
    only the plan's new pieces are added."""
    W, H = photo.size
    original = np.asarray(photo.convert("RGB"))
    furniture = [d for d in detections if d.class_name in FURNITURE
                 and FURNITURE[d.class_name].placement not in ("none", "flat")]
    vanishing = vanishing_point(photo)
    plan_foot = plan_foot_of(furniture, H)
    seen_foot = wall_foot(photo, floor_top, vanishing)
    if seen_foot is None and floor_top is not None and 0.3 <= floor_top <= 0.9:
        seen_foot = floor_top
    empty = not furniture
    foot_row = seen_foot or plan_foot
    # An empty room is laid on the back wall the photo shows; a furnished one keeps the plan's
    # own assumption (the wall fills the photo), so the real pieces stay where the plan has them.
    span = back_wall_span(photo, foot_row, vanishing) if empty else None
    camera = estimate_camera(plan.room_length_m, W, H, foot_row, vanishing, span)
    look = Look.of(original)
    matches, to_draw = match_plan(plan, furniture, W, H)
    # Only new pieces added: the real ones stay where the photo has them, which is not always
    # where the plan moved them to; a new piece planned in such a spot would stand inside one.
    standing = ([m.origin for m in matches if m.action != "remove" and m.origin.furniture_type != "rug"]
                if not moves else [])
    if not moves:
        for m in matches:
            m.action = "keep"
            m.now = m.now or m.origin
    # The rule is run back from where the back wall really meets the floor; the anchors then
    # correct the real pieces, whose plan places came from the plan's own (rougher) wall line.
    place = PlanToPhoto(camera, plan, foot_row, [m for m in matches if m.action != "remove"], direct=empty)
    result = StagingResult(photo, camera=camera)

    # Things on top of a piece that goes (a TV on its stand) go with it.
    riders = [d for d in detections if d.class_name in RIDERS]
    for m in matches:
        if m.action == "keep":
            continue
        box = m.detection
        m.riders = [r for r in riders
                    if box.bbox_x <= r.bbox_x + r.bbox_width / 2 <= box.bbox_x + box.bbox_width
                    and box.bbox_y - r.bbox_height <= r.bbox_y + r.bbox_height <= box.bbox_y + box.bbox_height * 0.6]

    # 1. Colours the user gave the real pieces (those that stay and those that move).
    others = [recolour.Box(d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height) for d in detections]
    base_img = photo.convert("RGB")
    for m in matches:
        if m.action in ("keep", "move") and m.now is not None and m.now.colour_hex:
            d = m.detection
            box = recolour.Box(d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height)
            base_img = recolour.recolour_item(base_img, box, m.now.colour_hex,
                                              [o for o in others if o != box], object_mask=mask_of(d))
    coloured = np.asarray(base_img)

    # 2. Cut-outs of the pieces that move (from the photo before anything is erased).
    def region(d: Detection) -> np.ndarray:
        mask = mask_of(d)
        if mask is None:
            mask = np.zeros((H, W), bool)
            x0, y0 = max(int(d.bbox_x), 0), max(int(d.bbox_y), 0)
            mask[y0:int(d.bbox_y + d.bbox_height) + 1, x0:int(d.bbox_x + d.bbox_width) + 1] = True
        return mask

    cutouts: dict[int, tuple[Image.Image, tuple[int, int]]] = {}
    for k, m in enumerate(matches):
        if m.action not in ("move", "turn") or m.now is None:
            continue
        mask = mask_of(m.detection)
        if m.now.colour_hex is None:
            # Drawn as a model, a moved piece keeps the colour it has in the photo.
            m.now = replace(m.now, colour_hex=_colour_of(coloured, mask, m.detection))
        if m.action == "turn":
            continue
        d = m.detection
        if (mask is None or d.class_name in DRAW_WHEN_MOVED
                or not 0.2 <= mask.sum() / max(d.bbox_width * d.bbox_height, 1.0) <= 1.3):
            m.action = "turn"          # no clean cut-out: draw it instead
            continue
        for r in m.riders or []:
            rm = mask_of(r)
            if rm is not None:
                mask = mask | rm
        cutouts[k] = _cutout(coloured, mask, det_foot(m.detection))

    # 3. Erase everything that leaves its place.
    hole = np.zeros((H, W), bool)
    for m in matches:
        if m.action == "keep":
            continue
        hole |= region(m.detection)
        for r in m.riders or []:
            hole |= region(r)
    if hole.any():
        grow = max(3, round(max(W, H) * 0.012))
        hole = np.asarray(Image.fromarray(hole.astype(np.uint8) * 255).filter(ImageFilter.MaxFilter(grow | 1))) > 0
        coloured = fill(np.ascontiguousarray(coloured), hole)
    canvas = Image.fromarray(np.ascontiguousarray(coloured)).convert("RGB")

    # 4. Layers, far to near: drawn pieces, moved cut-outs, and the real pieces in front of them.
    layers: list[tuple[float, str, object]] = []
    items = plan.items
    for m_index, m in enumerate(matches):
        if m.action == "keep":
            seen = camera.floor_point(*det_foot(m.detection))
            depth = camera.forward(*seen) if seen else 0.0
            layers.append((depth, "real", m))
        elif m.action in ("move", "turn") and m.now is not None:
            shift = place.shift(m.now)
            if shift is None:
                result.hidden += 1
                continue
            fx, fy = foot(m.now)
            depth = camera.forward(fx + shift[0], fy + shift[1])
            layers.append((depth, "cutout" if m.action == "move" else "draw",
                           (m_index, m, shift) if m.action == "move" else (m.now, shift, True)))
        if m.action == "remove":
            result.removed += 1
    for item in to_draw:
        if any(_clashes(item, o) for o in standing):
            result.blocked += 1
            continue
        shift = place.shift(item)
        if shift is None:
            result.hidden += 1
            continue
        fx, fy = foot(item)
        layers.append((camera.forward(fx + shift[0], fy + shift[1]), "draw", (item, shift, False)))
    # Rugs lie on the floor under everything.
    layers.sort(key=lambda t: (not (t[1] == "draw" and t[2][0].furniture_type == "rug"), -t[0]))

    drawn_boxes: list[tuple[float, tuple[int, int, int, int]]] = []

    def draw(item: LayoutItem, shift: tuple[float, float], depth: float, moved: bool) -> None:
        """A 3D model of the piece (new, turned, or moved too far for its cut-out)."""
        if depth < NEAR_M:
            result.hidden += 1
            return
        back = piece_back(items, items.index(item), plan.room_length_m, plan.room_width_m) \
            if item in items else "top"
        piece = draw_piece(item, back, camera, look, shift)
        if piece.box is None or piece.image is None or not _on_photo(piece.box, W, H):
            result.hidden += 1
            return
        shadow(canvas, item, camera, shift)
        canvas.paste(piece.image, piece.box[:2], piece.image)
        drawn_boxes.append((depth, piece.box))
        if moved:
            result.moved += 1
        else:
            result.drawn += 1

    for depth, kind, what in layers:
        if kind == "draw":
            draw(*what[:2], depth, what[2])
        elif kind == "cutout":
            k, m, shift = what
            fx, fy = foot(m.now)
            old = camera.floor_point(*det_foot(m.detection))
            new_xy = (fx + shift[0], fy + shift[1])
            if depth < NEAR_M or old is None:
                result.hidden += 1
                continue
            scale = camera.forward(*old) / depth
            if not MIN_CUT_SCALE <= scale <= MAX_CUT_SCALE:
                # Much nearer or farther than in the photo: a stretched cut-out looks wrong.
                draw(m.now, shift, depth, True)
                continue
            target = camera.project(np.array([[new_xy[0], new_xy[1], 0.0]]))[0]
            cut, anchor = cutouts[k]
            size = (max(1, round(cut.width * scale)), max(1, round(cut.height * scale)))
            cut = cut.resize(size, Image.LANCZOS)
            x0 = round(target[0] - anchor[0] * scale)
            y0 = round(target[1] - anchor[1] * scale)
            if x0 >= W or y0 >= H or x0 + size[0] <= 0 or y0 + size[1] <= 0:
                result.hidden += 1
                continue
            shadow(canvas, m.now, camera, shift)
            canvas.paste(cut, (x0, y0), cut)
            drawn_boxes.append((depth, (x0, y0, x0 + size[0], y0 + size[1])))
            result.moved += 1
        else:
            m = what
            result.kept += 1
            d = m.detection
            box = (int(d.bbox_x), int(d.bbox_y), int(d.bbox_x + d.bbox_width), int(d.bbox_y + d.bbox_height))
            # Only needed when something drawn earlier (farther away) overlaps this real piece.
            if any(_overlap(box, b) for dd, b in drawn_boxes if dd > depth):
                mask = mask_of(d)
                if mask is not None:
                    alpha = Image.fromarray(mask.astype(np.uint8) * 255).filter(ImageFilter.GaussianBlur(1))
                    canvas.paste(base_img, (0, 0), alpha)
    result.image = canvas
    return result


def _colour_of(pixels: np.ndarray, mask: np.ndarray | None, d: Detection) -> str:
    """The piece's main colour in the photo (#RRGGBB): the median of its pixels."""
    if mask is not None and mask.any():
        values = pixels[mask]
    else:
        x0, y0 = int(d.bbox_x + d.bbox_width * 0.25), int(d.bbox_y + d.bbox_height * 0.25)
        x1, y1 = int(d.bbox_x + d.bbox_width * 0.75), int(d.bbox_y + d.bbox_height * 0.75)
        values = pixels[max(y0, 0):max(y1, y0 + 1), max(x0, 0):max(x1, x0 + 1)].reshape(-1, 3)
    r, g, b = (int(v) for v in np.median(values, axis=0)) if len(values) else (160, 160, 160)
    return f"#{r:02X}{g:02X}{b:02X}"


def _cutout(pixels: np.ndarray, mask: np.ndarray, foot_px: tuple[float, float]
            ) -> tuple[Image.Image, tuple[float, float]]:
    """RGBA crop of the masked object, and its foot (the detection's bottom middle) inside the crop."""
    ys, xs = np.where(mask)
    x0, x1, y0, y1 = xs.min(), xs.max() + 1, ys.min(), ys.max() + 1
    rgba = np.dstack([pixels[y0:y1, x0:x1], mask[y0:y1, x0:x1].astype(np.uint8) * 255])
    img = Image.fromarray(np.ascontiguousarray(rgba), "RGBA")
    alpha = img.getchannel("A").filter(ImageFilter.GaussianBlur(1))
    img.putalpha(alpha)
    return img, (foot_px[0] - x0, foot_px[1] - y0)


def _clashes(a: LayoutItem, b: LayoutItem) -> bool:
    """Two pieces on the plan would stand in each other (more than a little touch). Rugs never do."""
    if "rug" in (a.furniture_type, b.furniture_type):
        return False
    w = min(a.x_m + a.width_m, b.x_m + b.width_m) - max(a.x_m, b.x_m)
    d = min(a.y_m + a.depth_m, b.y_m + b.depth_m) - max(a.y_m, b.y_m)
    if w <= 0 or d <= 0:
        return False
    smaller = min(a.width_m * a.depth_m, b.width_m * b.depth_m)
    return w * d > 0.2 * smaller


def _overlap(a: tuple[int, int, int, int], b: tuple[int, int, int, int]) -> bool:
    return not (a[2] <= b[0] or b[2] <= a[0] or a[3] <= b[1] or b[3] <= a[1])


def _on_photo(box: tuple[int, int, int, int], w: int, h: int) -> bool:
    """At least a little of the piece is inside the photo."""
    x0, y0, x1, y1 = box
    return (min(x1, w) - max(x0, 0)) * (min(y1, h) - max(y0, 0)) > 0.0005 * w * h

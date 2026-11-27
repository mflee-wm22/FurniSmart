"""3D view of the plan (v1.23): the room drawn from the plan alone, as a clean picture.

The photo view (staging.py) cuts real furniture out of the photo and pastes it elsewhere, which
gets messy as soon as pieces move. This view draws every piece of the plan as the same 3D model
the photo view uses, in a room with the photo's own wall and floor colours, so it always shows
the plan exactly: what moved, what was removed and what is new, with nothing overlapping.

Seen from above at an angle, with the wall nearest the viewer left out ("doll's house"):
  front  from the side the photo was taken (the plan's bottom wall), like the photo itself;
  left   from the front-left corner;  right  from the front-right corner.
Only the plan and two colours go in, so it is quick (about a second) and needs no AI model.
"""

import math

import numpy as np
from PIL import Image, ImageDraw

from app.ai.space_planning import LayoutPlan
from app.ai.staging import Camera, Look, _clip_near, draw_piece, piece_back, shadow

VIEWS = ("front", "left", "right")
WALL_HEIGHT_M = 2.6
DEFAULT_WALL = "#ECE8E1"
DEFAULT_FLOOR = "#B08A65"
BACKGROUND = (247, 245, 241)
SUPERSAMPLE = 2
PLANK_M = 0.2
WALL_LIGHT = {"top": 1.0, "left": 0.9, "right": 0.86}


def _rgb(hex_code: str) -> np.ndarray:
    h = hex_code.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float)


def _shade(colour: np.ndarray, k: float) -> tuple[int, int, int]:
    return tuple(int(v) for v in np.clip(colour * k, 0, 255))  # type: ignore[return-value]


def camera_for(plan: LayoutPlan, view: str, width: int, height: int) -> Camera:
    """A camera above the room's front edge (or a front corner), looking at its middle, with the
    focal length chosen so the whole room fits the picture."""
    L, W = plan.room_length_m, plan.room_width_m
    span = max(L, W)
    if view == "left":
        x, y = -span * 0.35, W + span * 0.55
    elif view == "right":
        x, y = L + span * 0.35, W + span * 0.55
    else:
        x, y = L / 2, W + span * 0.75
    z = span * 0.95
    tx, ty = L / 2, W * 0.45
    yaw = math.atan2(tx - x, y - ty)
    pitch = math.atan2(z - 0.3, math.hypot(tx - x, ty - y))
    probe = Camera(width, height, 1.0, x, y, z, pitch, yaw)
    corners = np.array([[a, b, c] for a in (0, L) for b in (0, W) for c in (0, WALL_HEIGHT_M)], float)
    cam = probe.to_cam(corners)
    fx = width / 2 * 0.92 / float(np.max(np.abs(cam[:, 0] / cam[:, 2])))
    fy = height / 2 * 0.92 / float(np.max(np.abs(cam[:, 1] / cam[:, 2])))
    return Camera(width, height, min(fx, fy), x, y, z, pitch, yaw)


def _polygon(pen: ImageDraw.ImageDraw, camera: Camera, pts, fill, outline=None) -> None:
    cam = _clip_near(camera.to_cam(np.asarray(pts, float)))
    if len(cam) < 3:
        return
    uv = camera.project_cam(cam) * SUPERSAMPLE
    pen.polygon([(float(u), float(v)) for u, v in uv], fill=fill, outline=outline)


def _opening_quad(o, L: float, z0: float, z1: float) -> list[list[float]] | None:
    a, b, e = o.offset_m, o.offset_m + o.width_m, 0.006          # just in front of the wall
    if o.wall == "top":
        return [[a, e, z0], [b, e, z0], [b, e, z1], [a, e, z1]]
    if o.wall == "left":
        return [[e, b, z0], [e, a, z0], [e, a, z1], [e, b, z1]]
    if o.wall == "right":
        return [[L - e, a, z0], [L - e, b, z0], [L - e, b, z1], [L - e, a, z1]]
    return None                                                   # the near wall is not drawn


def render(plan: LayoutPlan, view: str = "front", *, wall_hex: str | None = None,
           floor_hex: str | None = None, width: int = 1280, height: int = 900) -> Image.Image:
    L, W = plan.room_length_m, plan.room_width_m
    camera = camera_for(plan, view, width, height)
    wall, floor = _rgb(wall_hex or DEFAULT_WALL), _rgb(floor_hex or DEFAULT_FLOOR)

    # The room itself, drawn at 2x and scaled down for smooth edges.
    room = Image.new("RGB", (width * SUPERSAMPLE, height * SUPERSAMPLE), BACKGROUND)
    pen = ImageDraw.Draw(room)
    _polygon(pen, camera, [[0, 0, 0], [L, 0, 0], [L, W, 0], [0, W, 0]], _shade(floor, 1.0))
    plank = _shade(floor, 0.93)
    for k in range(1, int(L / PLANK_M) + 1):
        x = k * PLANK_M
        if x >= L:
            break
        cam = camera.to_cam(np.array([[x, 0, 0], [x, W, 0]], float))
        if (cam[:, 2] > 0.05).all():
            a, b = camera.project_cam(cam) * SUPERSAMPLE
            pen.line([tuple(a), tuple(b)], fill=plank, width=1)
    H = WALL_HEIGHT_M
    walls = {"top": [[0, 0, 0], [L, 0, 0], [L, 0, H], [0, 0, H]]}
    if camera.x > 0.01:                                           # seen from inside the room
        walls["left"] = [[0, W, 0], [0, 0, 0], [0, 0, H], [0, W, H]]
    if camera.x < L - 0.01:
        walls["right"] = [[L, 0, 0], [L, W, 0], [L, W, H], [L, 0, H]]
    for name, pts in walls.items():
        _polygon(pen, camera, pts, _shade(wall, WALL_LIGHT[name]), outline=_shade(wall, 0.72))
        a, b = np.array(pts[0], float), np.array(pts[1], float)
        _polygon(pen, camera, [a, b, b + [0, 0, 0.08], a + [0, 0, 0.08]], _shade(wall, WALL_LIGHT[name] * 0.9))
    for o in plan.openings:
        if o.wall not in walls:
            continue
        z0, z1 = (0.0, 2.05) if o.kind == "door" else (0.9, 2.2)
        quad = _opening_quad(o, L, z0, z1)
        if quad is None:
            continue
        if o.kind == "window":
            _polygon(pen, camera, quad, (200, 223, 238), outline=(120, 120, 120))
        else:
            _polygon(pen, camera, quad, _shade(_rgb("#9A7B5C"), WALL_LIGHT[o.wall]), outline=(90, 75, 60))
    image = room.resize((width, height), Image.LANCZOS)

    # The pieces: all shadows on the floor first, then rugs, then far to near.
    items = plan.items
    look = Look(np.ones(3), 1.0)
    order = sorted(range(len(items)), key=lambda i: (
        items[i].furniture_type != "rug",
        -camera.forward(items[i].x_m + items[i].width_m / 2, items[i].y_m + items[i].depth_m / 2)))
    for i in order:
        shadow(image, items[i], camera, (0.0, 0.0))
    for i in order:
        piece = draw_piece(items[i], piece_back(items, i, L, W), camera, look)
        if piece.image is not None and piece.box is not None:
            image.paste(piece.image, piece.box[:2], piece.image)
    return image

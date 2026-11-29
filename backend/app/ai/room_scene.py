"""The plan as a 3D scene for the app's 3D view (v1.26).

The app draws the room itself with a real 3D engine (three.js in a web view): light, soft shadows,
rounded pieces, and the user can turn and zoom it with a finger. This module gives it what to draw:
the room (size, wall and floor colours, doors and windows) and every piece of the plan as simple
parts (boxes and cylinders, the same models as the photo view) already placed in the room, each
with its colour and finish.

Colour of a piece (same order everywhere):
  1. the colour kept in the plan (the user's colour set, or a colour picked for it);
  2. a piece seen in the photo: its own colour in the photo;
  3. a new piece: the colour the room's chosen style gives that type;
  4. otherwise a plain default for the type.
"""

from __future__ import annotations

import math
from dataclasses import replace
from typing import Any

import numpy as np

from app.ai.space_planning import LayoutItem, LayoutPlan
from app.ai.staging import (
    BOOK_COLOURS, DEFAULT_COLOUR, FIXED_COLOUR, Part, _local_to_plan, model_parts, piece_back,
)

WALL_HEIGHT_M = 2.6
DEFAULT_WALL = "#ECE8E1"
DEFAULT_FLOOR = "#B08A65"
FALLBACK_COLOUR = "#A0A0A0"            # a type with no default colour
TV_ON_STAND = True                     # a TV stand is drawn with a TV on it: it reads as one at a glance
SOFT_TYPES = {"sofa", "armchair", "ottoman", "bed", "rug", "curtain"}
WOOD_TYPES = {"chair", "dining table", "coffee table", "side table", "desk", "wardrobe", "cabinet",
              "bookshelf", "tv stand"}


def _hex(rgb) -> str:
    r, g, b = (int(v) for v in np.clip(np.asarray(rgb, float), 0, 255))
    return f"#{r:02X}{g:02X}{b:02X}"


def _rgb(hex_code: str) -> np.ndarray:
    h = hex_code.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], float)


def piece_colour(item: LayoutItem, photo_colours: dict[str, str], style_colours: dict[str, str]) -> str:
    if item.colour_hex:
        return item.colour_hex.upper()
    if item.photo_id and item.photo_id in photo_colours:
        return photo_colours[item.photo_id].upper()
    if item.status == "suggested" and item.furniture_type in style_colours:
        return style_colours[item.furniture_type].upper()
    return DEFAULT_COLOUR.get(item.furniture_type, FALLBACK_COLOUR)


def with_colours(plan: LayoutPlan, photo_colours: dict[str, str], style_colours: dict[str, str]) -> LayoutPlan:
    """The plan with every piece's colour filled in (see the module notes)."""
    return replace(plan, items=[replace(i, colour_hex=piece_colour(i, photo_colours, style_colours))
                                for i in plan.items])


def _finish(material: str, ftype: str) -> str:
    """How a part's surface looks: fabric, soft (a cushion), wood, metal, dark, glass, leaf, matte."""
    if material == "soft":
        return "soft"
    if material == "white":
        return "fabric"
    if material == "metal":
        return "metal"
    if material in ("green", "green2"):
        return "leaf"
    if material == "dark":
        return "dark"
    if material == "wood":
        return "wood"
    if material in ("soil",) or material.startswith("book"):
        return "matte"
    if ftype in SOFT_TYPES or (ftype == "lamp" and material == "main"):
        return "fabric"
    if ftype in WOOD_TYPES:
        return "wood"
    return "matte"


def _part_colour(material: str, main: np.ndarray) -> np.ndarray:
    if material == "main":
        return main
    if material == "soft":
        return main + (255 - main) * 0.06
    if material == "shade":
        return main * 0.72
    if material.startswith("book"):
        return np.array(BOOK_COLOURS[int(material[4:])], float)
    return np.array(FIXED_COLOUR[material], float)


def _tv_parts(a: float, b: float, base: float) -> list[Part]:
    """A flat TV standing on a stand of size a x b whose top is at `base`."""
    w = min(a * 0.8, 1.25)
    h = w * 9 / 16
    c = a / 2
    y = min(b * 0.45, 0.2)
    return [Part(c - 0.12, c + 0.12, y - 0.08, y + 0.08, base, base + 0.015, "dark"),
            Part(c - 0.02, c + 0.02, y - 0.015, y + 0.015, base + 0.015, base + 0.08, "dark"),
            Part(c - w / 2, c + w / 2, y - 0.025, y + 0.025, base + 0.08, base + 0.08 + h, "screen")]


def _overlaps(a: LayoutItem, b: LayoutItem) -> bool:
    return (a.x_m < b.x_m + b.width_m and b.x_m < a.x_m + a.width_m
            and a.y_m < b.y_m + b.depth_m and b.y_m < a.y_m + a.depth_m)


def _parts(item: LayoutItem, back: str, colour: str, *, tv_on_top: bool = False,
           on_stand: bool = False) -> list[dict[str, Any]]:
    along, depth, to_plan = _local_to_plan(item, back)
    ftype = item.furniture_type
    if ftype == "tv":
        parts = _tv_parts(along, max(depth, 0.2), 0.5 if on_stand else 0.0)
    else:
        parts = model_parts(ftype, along, depth)
    if tv_on_top:
        parts = parts + _tv_parts(along, depth, 0.5)
    main = _rgb(colour)
    out = []
    for p in parts:
        xa, ya = to_plan(p.a0, p.b0)
        xb, yb = to_plan(p.a1, p.b1)
        if p.material == "screen":
            finish, rgb = "glass", np.array([18, 18, 20], float)
        else:
            finish, rgb = _finish(p.material, ftype), _part_colour(p.material, main)
        out.append({
            "x0": round(min(xa, xb), 4), "x1": round(max(xa, xb), 4),
            "y0": round(min(ya, yb), 4), "y1": round(max(ya, yb), 4),
            "z0": round(p.z0, 4), "z1": round(p.z1, 4),
            "colour": _hex(rgb), "finish": finish, "round": p.round,
        })
    return out


def scene(plan: LayoutPlan, *, wall_hex: str | None, floor_hex: str | None,
          photo_colours: dict[str, str] | None = None, style_colours: dict[str, str] | None = None) -> dict:
    """Everything the app's 3D view draws (JSON-ready). Plan metres: x along the back wall, y from it
    towards the side the photo was taken, z up."""
    plan = with_colours(plan, photo_colours or {}, style_colours or {})
    L, W = plan.room_length_m, plan.room_width_m
    tvs = [i for i in plan.items if i.furniture_type == "tv"]
    stands = [i for i in plan.items if i.furniture_type in ("tv stand", "cabinet")]
    pieces = []
    for i, item in enumerate(plan.items):
        back = piece_back(plan.items, i, L, W)
        tv_on_top = (TV_ON_STAND and item.furniture_type == "tv stand"
                     and not any(_overlaps(item, t) for t in tvs))
        on_stand = item.furniture_type == "tv" and any(_overlaps(item, s) for s in stands)
        pieces.append({
            "type": item.furniture_type,
            "new": item.status == "suggested",
            "colour": item.colour_hex,
            "x_m": item.x_m, "y_m": item.y_m, "width_m": item.width_m, "depth_m": item.depth_m,
            "back": back,
            "parts": _parts(item, back, item.colour_hex or "#A0A0A0", tv_on_top=tv_on_top, on_stand=on_stand),
        })
    return {
        "length_m": L, "width_m": W, "height_m": WALL_HEIGHT_M,
        "wall": (wall_hex or DEFAULT_WALL).upper(), "floor": (floor_hex or DEFAULT_FLOOR).upper(),
        "openings": [{"kind": o.kind, "wall": o.wall, "offset_m": o.offset_m, "width_m": o.width_m}
                     for o in plan.openings],
        "pieces": pieces,
    }


def photo_colour(pixels: np.ndarray, box: tuple[float, float, float, float]) -> str:
    """A piece's own colour in the photo (#RRGGBB): the median of the middle of its box, where the
    piece itself is (the edges of a box are often wall or floor)."""
    x, y, w, h = box
    x0, y0 = int(x + w * 0.3), int(y + h * 0.3)
    x1, y1 = int(math.ceil(x + w * 0.7)), int(math.ceil(y + h * 0.75))
    patch = pixels[max(y0, 0):max(y1, y0 + 1), max(x0, 0):max(x1, x0 + 1)].reshape(-1, 3)
    if not len(patch):
        return "#A0A0A0"
    return _hex(np.median(patch, axis=0))

"""Single source of truth for furniture classes.

WORLD_PROMPTS is the text YOLO-World is exported with (index = model class id).
CLASS_NAMES maps each prompt to the name used everywhere else (database, API,
Flutter translations). Changing the prompt list requires re-running
scripts/export_yolo_world_onnx.py.

FURNITURE holds the typical real-world size of each class, used for space
estimation, size suggestions and the 2D layout plan.
"""

from dataclasses import dataclass

# (prompt given to YOLO-World, app class name). Two prompts may share a name.
_PROMPTS: list[tuple[str, str]] = [
    ("sofa", "sofa"),
    ("armchair", "armchair"),
    ("chair", "chair"),
    ("dining table", "dining table"),
    ("coffee table", "coffee table"),
    ("side table", "side table"),
    ("desk", "desk"),
    ("bed", "bed"),
    ("wardrobe", "wardrobe"),
    ("cabinet", "cabinet"),
    ("bookshelf", "bookshelf"),
    ("tv stand", "tv stand"),
    ("television", "tv"),
    ("floor lamp", "lamp"),
    ("table lamp", "lamp"),
    ("rug", "rug"),
    ("potted plant", "potted plant"),
    ("curtain", "curtain"),
    ("mirror", "mirror"),
    ("refrigerator", "refrigerator"),
    ("ottoman", "ottoman"),
]

WORLD_PROMPTS: list[str] = [prompt for prompt, _ in _PROMPTS]
CLASS_NAMES: list[str] = [name for _, name in _PROMPTS]


@dataclass(frozen=True)
class FurnitureSpec:
    along_wall_m: float     # size along the wall it stands against (or its long side)
    depth_m: float          # size away from the wall
    footprint: bool         # True if it occupies usable floor space
    placement: str          # wall | free | corner | under | flat | none
    # Typical width seen from the front in a photo; None = not a reliable scale reference.
    photo_width_m: float | None = None

    @property
    def area_m2(self) -> float:
        return self.along_wall_m * self.depth_m if self.footprint else 0.0


FURNITURE: dict[str, FurnitureSpec] = {
    "sofa":         FurnitureSpec(2.10, 0.90, True,  "wall",   2.10),
    "armchair":     FurnitureSpec(0.85, 0.85, True,  "free",   0.85),
    "chair":        FurnitureSpec(0.50, 0.50, True,  "free",   0.50),
    "dining table": FurnitureSpec(1.40, 0.90, True,  "free",   1.40),
    "coffee table": FurnitureSpec(1.10, 0.60, True,  "free"),
    "side table":   FurnitureSpec(0.50, 0.50, True,  "free"),
    "desk":         FurnitureSpec(1.20, 0.60, True,  "wall",   1.20),
    "bed":          FurnitureSpec(1.60, 2.05, True,  "wall",   1.60),  # headboard on the wall
    "wardrobe":     FurnitureSpec(1.50, 0.60, True,  "wall",   1.50),
    "cabinet":      FurnitureSpec(1.00, 0.45, True,  "wall"),
    "bookshelf":    FurnitureSpec(0.90, 0.35, True,  "wall"),
    "tv stand":     FurnitureSpec(1.60, 0.45, True,  "wall"),
    "tv":           FurnitureSpec(1.20, 0.10, False, "flat",   1.20),  # 55-inch screen
    "lamp":         FurnitureSpec(0.40, 0.40, True,  "corner"),
    "rug":          FurnitureSpec(2.00, 1.40, False, "under"),
    "potted plant": FurnitureSpec(0.40, 0.40, True,  "corner"),
    "curtain":      FurnitureSpec(0.00, 0.00, False, "none"),
    "mirror":       FurnitureSpec(0.00, 0.00, False, "none"),
    "refrigerator": FurnitureSpec(0.70, 0.70, True,  "corner", 0.70),
    "ottoman":      FurnitureSpec(0.60, 0.60, True,  "free"),
}

assert set(CLASS_NAMES) == set(FURNITURE), "every detectable class needs a FurnitureSpec"

# Items with a large coloured surface that the colour preview can repaint.
RECOLORABLE: frozenset[str] = frozenset({
    "sofa", "armchair", "chair", "dining table", "coffee table", "side table", "desk", "bed",
    "wardrobe", "cabinet", "bookshelf", "tv stand", "rug", "curtain", "ottoman",
})

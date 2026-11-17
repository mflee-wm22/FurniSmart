"""Single source of truth for everything the detector can see.

The model (YOLO-World) is open-vocabulary: it is exported with a list of text
prompts (WORLD_PROMPTS, index = model class id) and CLASS_NAMES maps each
prompt to what the app does with it. Changing the prompt lists requires
re-running scripts/export_yolo_world_onnx.py.

Four groups of prompts:
  furniture   reported to the user, used for space and layout
  openings    doors and windows: reported and drawn on the 2D plan
  surfaces    wall / floor / ceiling: NEVER reported. A "furniture" box that
              matches one of these almost exactly is the surface itself
              (e.g. an empty room's floor labelled "bed"), so it is dropped
  ignored     things that look like furniture to the model but are not
              (radiator, air conditioner, ...): detected so they cannot steal
              a furniture label, then discarded

FURNITURE holds the typical real-world size of each furniture class, used for
space estimation, size suggestions and the 2D layout plan.
"""

from dataclasses import dataclass

SURFACE = "_surface"   # CLASS_NAMES marker for surface prompts
IGNORED = "_ignore"    # CLASS_NAMES marker for ignored prompts

# (prompt given to YOLO-World, app class name). Two prompts may share a name.
_FURNITURE_PROMPTS: list[tuple[str, str]] = [
    ("sofa", "sofa"),
    ("armchair", "armchair"),
    ("chair", "chair"),
    ("dining table", "dining table"),
    ("coffee table", "coffee table"),
    ("side table", "side table"),
    ("nightstand", "side table"),
    ("end table", "side table"),
    ("desk", "desk"),
    ("bed", "bed"),
    ("wardrobe", "wardrobe"),
    ("cabinet", "cabinet"),
    ("chest of drawers", "cabinet"),
    ("sideboard", "cabinet"),
    ("cupboard", "cabinet"),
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

_OPENING_PROMPTS: list[tuple[str, str]] = [
    ("window", "window"),
    ("door", "door"),
    ("doorway", "door"),
    ("sliding glass door", "door"),
]

_SURFACE_PROMPTS: list[str] = ["wall", "floor", "ceiling"]

_IGNORED_PROMPTS: list[str] = ["radiator", "air conditioner", "ceiling fan", "picture frame", "light fixture"]

WORLD_PROMPTS: list[str] = (
    [p for p, _ in _FURNITURE_PROMPTS]
    + [p for p, _ in _OPENING_PROMPTS]
    + _SURFACE_PROMPTS
    + _IGNORED_PROMPTS
)
CLASS_NAMES: list[str] = (
    [n for _, n in _FURNITURE_PROMPTS]
    + [n for _, n in _OPENING_PROMPTS]
    + [SURFACE] * len(_SURFACE_PROMPTS)
    + [IGNORED] * len(_IGNORED_PROMPTS)
)

OPENINGS: frozenset[str] = frozenset(n for _, n in _OPENING_PROMPTS)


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

assert set(CLASS_NAMES) - {SURFACE, IGNORED} - OPENINGS == set(FURNITURE), (
    "every furniture class needs a FurnitureSpec, and every FurnitureSpec needs a prompt"
)

# Door and window sizes (metres): default, and the range a detected box is clamped to.
# A standard interior door is about 0.9 m wide, which also makes it a scale reference
# for estimating the room size from a photo.
OPENING_DEFAULT_WIDTH_M = {"door": 0.9, "window": 1.2}
OPENING_WIDTH_RANGE_M = {"door": (0.7, 1.1), "window": (0.6, 2.4)}
OPENING_SCALE_WIDTH_M = {"door": 0.9}

# Items with a large coloured surface that the colour preview can repaint.
RECOLORABLE: frozenset[str] = frozenset({
    "sofa", "armchair", "chair", "dining table", "coffee table", "side table", "desk", "bed",
    "wardrobe", "cabinet", "bookshelf", "tv stand", "rug", "curtain", "ottoman",
})

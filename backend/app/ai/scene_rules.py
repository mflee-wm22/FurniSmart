"""Scene logic after detection: fix labels the detector often mixes up, using what is
around each item (rule based, no training).

Found with eval/evaluate.py on Open Images photos (the detector's misses, by what it
called the real object instead), and kept only when they also helped on photos that were
not used to write them (Open Images test):
  * a low cabinet called "tv stand"      -> a TV stand with no TV above it is a cabinet
  * a bedside table called "cabinet"     -> a small cabinet right next to a bed is a bedside table

Tried and dropped (no gain on unseen photos): "a wide armchair is a sofa" (sofas are seen
at an angle, so their boxes are not wide) and "a cabinet with a chair at it is a desk".

Each rule only changes the label; the box and confidence stay. Items the user added or
relabelled by hand are never touched (this runs on fresh detections only).
"""

from dataclasses import replace

from app.ai.furniture_detection import Detection

BEDSIDE_MAX_AREA = 0.35      # a bedside table is much smaller than the bed
BEDSIDE_MAX_GAP = 0.6        # horizontal gap to the bed, in widths of the small item


def _x_overlap(a: Detection, b: Detection) -> float:
    return max(0.0, min(a.bbox_x + a.bbox_width, b.bbox_x + b.bbox_width) - max(a.bbox_x, b.bbox_x))


def _tv_stand_without_tv(d: Detection, others: list[Detection]) -> str | None:
    if d.class_name != "tv stand":
        return None
    tvs = [o for o in others if o.class_name == "tv"]
    # A TV on (or on the wall above) the stand: overlapping it left-right, and higher up.
    has_tv = any(_x_overlap(d, t) >= 0.3 * min(d.bbox_width, t.bbox_width) and t.bbox_y < d.bbox_y for t in tvs)
    return None if has_tv else "cabinet"


def _beside_the_bed(d: Detection, others: list[Detection]) -> str | None:
    if d.class_name != "cabinet":
        return None
    for b in others:
        if b.class_name != "bed" or d.bbox_width * d.bbox_height > BEDSIDE_MAX_AREA * b.bbox_width * b.bbox_height:
            continue
        gap = max(b.bbox_x - (d.bbox_x + d.bbox_width), d.bbox_x - (b.bbox_x + b.bbox_width))
        vertical = min(d.bbox_y + d.bbox_height, b.bbox_y + b.bbox_height) - max(d.bbox_y, b.bbox_y)
        if gap <= BEDSIDE_MAX_GAP * d.bbox_width and vertical > 0.3 * d.bbox_height:
            return "side table"
    return None


RULES = (_tv_stand_without_tv, _beside_the_bed)


def apply_scene_rules(detections: list[Detection]) -> list[Detection]:
    out = []
    for d in detections:
        others = [o for o in detections if o is not d]
        for rule in RULES:
            if (new := rule(d, others)) and new != d.class_name:
                d = replace(d, class_name=new)
                break
        out.append(d)
    return out

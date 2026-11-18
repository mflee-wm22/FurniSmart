"""Is this photo of a room at all? (So a photo of a cat, a street or a plate of food is refused
instead of getting furniture advice.)

A room photo shows walls or a floor, or furniture. Measured with eval/room_check_eval.py on 363
room photos (COCO rooms, Open Images homes, the owner's photos incl. 3 empty rooms) and 80 COCO
photos with no room in them (streets, animals, food, sport):

    surface >= 0.15 or furniture >= 0.3 or door/window >= 0.5
    -> 100% of the rooms accepted, 86% of the other photos refused.

Refusing a real room would be worse than letting an odd photo through, so the bar is low.
"""

from app.ai.furniture_classes import FURNITURE, OPENINGS
from app.ai.furniture_detection import Detection

MIN_SURFACE = 0.15
MIN_FURNITURE = 0.3
MIN_OPENING = 0.5

# Two wall colours further apart than this (CIE delta E) suggest two different rooms. Not
# measured (no set of photo pairs yet), so it only asks the user, it never refuses.
DIFFERENT_WALL_DELTA_E = 25.0


def looks_like_room(detections: list[Detection], surface_score: float) -> bool:
    if surface_score >= MIN_SURFACE:
        return True
    return any((d.class_name in FURNITURE and d.confidence_score >= MIN_FURNITURE)
               or (d.class_name in OPENINGS and d.confidence_score >= MIN_OPENING) for d in detections)

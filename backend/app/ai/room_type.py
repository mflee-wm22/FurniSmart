"""What kind of room is this? Decided from the furniture found, never from the room's size.

Every piece of furniture is evidence for a room type (a bed says bedroom, a fridge says
kitchen). The type with the most evidence wins. When there is too little evidence the
answer is "other" and the app asks the user instead of guessing, so a bedroom is not
quietly treated as a living room. The user can always override the result.
"""

from dataclasses import dataclass

ROOM_TYPES: tuple[str, ...] = ("living_room", "bedroom", "study", "dining_room", "kitchen", "other")

# Evidence points per piece. A bed is nearly certain; a chair says very little.
_EVIDENCE: dict[str, dict[str, float]] = {
    "bed":          {"bedroom": 5.0},
    "wardrobe":     {"bedroom": 1.5},
    "sofa":         {"living_room": 3.0},
    "tv":           {"living_room": 2.0},
    "tv stand":     {"living_room": 2.0},
    "coffee table": {"living_room": 2.0},
    "armchair":     {"living_room": 1.0},
    "rug":          {"living_room": 0.5},
    "desk":         {"study": 3.0},
    "bookshelf":    {"study": 1.5, "living_room": 0.5},
    "dining table": {"dining_room": 3.0},
    "refrigerator": {"kitchen": 4.0},
}
_CHAIR_POINTS = 0.7       # a chair helps a dining room or a study, up to four of them
_CHAIR_CAP = 4
_MIN_EVIDENCE = 2.0       # below this we do not claim to know


@dataclass(frozen=True)
class RoomTypeGuess:
    room_type: str
    confidence: float        # 0-1: the winner's share of all the evidence


def infer_room_type(furniture: list[str]) -> RoomTypeGuess:
    """`furniture` is the class name of every detected piece (doors and windows excluded)."""
    scores = dict.fromkeys(ROOM_TYPES[:-1], 0.0)
    for name in furniture:
        for room, points in _EVIDENCE.get(name, {}).items():
            scores[room] += points
    # The detector's "tv" is also what a computer monitor looks like. Several screens, or a
    # screen next to a desk, is a workstation (measured: 9 of 13 study photos were called a
    # living room before this rule). One TV and no desk still points to a living room.
    tvs = furniture.count("tv")
    tv_points = _EVIDENCE["tv"]["living_room"]
    if tvs and ("desk" in furniture or tvs > 2):
        scores["living_room"] -= tv_points * tvs          # they were counted above: take it all back
        scores["study"] += min(tvs, 2) * 1.0
    elif tvs > 1:
        scores["living_room"] -= tv_points * (tvs - 1)    # a second screen is not a second TV
    chairs = min(furniture.count("chair"), _CHAIR_CAP) * _CHAIR_POINTS
    if scores["dining_room"] > 0:
        scores["dining_room"] += chairs
    if scores["study"] > 0:
        scores["study"] += min(chairs, _CHAIR_POINTS)  # one desk chair at most

    best = max(scores, key=lambda k: scores[k])
    total = sum(scores.values())
    if scores[best] < _MIN_EVIDENCE:
        return RoomTypeGuess("other", 0.0)
    return RoomTypeGuess(best, round(scores[best] / total, 2))


def is_valid(room_type: str) -> bool:
    return room_type in ROOM_TYPES

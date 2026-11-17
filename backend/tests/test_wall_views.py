"""Extra photos of other walls (app/ai/space_planning.py: add_wall_view, refine_room_size)."""

from app.ai.furniture_detection import Detection
from app.ai.space_planning import (
    LayoutItem, LayoutPlan, RoomSize, WallView, _from_view, add_wall_view, refine_room_size,
)

L, W = 5.0, 4.0


def det(cls, x, y, w, h, conf=0.8):
    return Detection(cls, x, y, w, h, conf)


def test_rectangles_turn_onto_the_right_wall():
    # A 2 m x 0.5 m piece against the photographed wall, at the viewer's far left.
    assert _from_view("bottom", L, W, 0.0, 0.0, 2.0, 0.5) == (3.0, 3.5, 2.0, 0.5)   # plan's right end of the bottom wall
    assert _from_view("left", L, W, 0.0, 0.0, 2.0, 0.5) == (0.0, 2.0, 0.5, 2.0)     # facing left, the viewer's left is the bottom
    assert _from_view("right", L, W, 0.0, 0.0, 2.0, 0.5) == (4.5, 0.0, 0.5, 2.0)    # facing right, the viewer's left is the top


def test_a_wardrobe_on_the_left_wall_photo_stands_against_the_left_wall():
    plan = LayoutPlan(L, W, [LayoutItem("sofa", 1.5, 0.0, 2.1, 0.9, "existing")])
    view = WallView("left", [det("wardrobe", 400, 100, 300, 500), det("window", 100, 100, 150, 200)], 1000, 1000)
    new_plan, added = add_wall_view(plan, view)
    wardrobe = next(i for i in new_plan.items if i.furniture_type == "wardrobe")
    assert wardrobe.x_m == 0.0                        # against the left wall
    assert wardrobe.width_m < wardrobe.depth_m        # its long side runs along that wall
    assert [d.class_name for d in added] == ["wardrobe"]
    assert [(o.kind, o.wall) for o in new_plan.openings] == [("window", "left")]


def test_a_piece_seen_in_both_photos_is_not_drawn_twice():
    # Main photo: a sofa against the bottom-right corner area. The bottom photo sees it again.
    plan = LayoutPlan(L, W, [LayoutItem("sofa", 0.4, 3.1, 2.1, 0.9, "existing")])
    view = WallView("bottom", [det("sofa", 600, 400, 300, 200)], 1000, 1000)
    new_plan, added = add_wall_view(plan, view)
    assert [i.furniture_type for i in new_plan.items].count("sofa") == 1
    assert added == []


def test_side_photos_measure_the_room_width():
    guess = RoomSize(5.0, 4.2, is_estimated=True)       # 85 % of the length: a guess
    # The right-wall photo shows a 2.1 m sofa taking half of the picture: about 4.2 m... make it 1/3.
    view = WallView("right", [det("sofa", 300, 400, 333, 200)], 1000, 1000)
    refined = refine_room_size(guess, [], 1000, [view])
    assert refined.length_m == 5.0 and abs(refined.width_m - 6.3) < 0.1
    # A size the user typed is never changed.
    typed = RoomSize(5.0, 4.2, is_estimated=False)
    assert refine_room_size(typed, [], 1000, [view]) is typed

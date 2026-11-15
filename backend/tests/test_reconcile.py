from app.ai.space_planning import LayoutItem, LayoutPlan, Opening, reconcile_layout


def item(t, x, y, w=1.0, d=0.6, status="existing", colour=None):
    return LayoutItem(t, x, y, w, d, status, colour)


def plan(items, openings=None, length=5.0, width=4.0):
    return LayoutPlan(length, width, items, openings or [])


def types(p):
    return sorted(i.furniture_type for i in p.items)


def overlaps(a, b):
    return not (a.x_m + a.width_m <= b.x_m or b.x_m + b.width_m <= a.x_m
                or a.y_m + a.depth_m <= b.y_m or b.y_m + b.depth_m <= a.y_m)


def test_a_piece_the_user_added_appears_and_nothing_else_moves():
    mine = plan([item("sofa", 1.0, 0.2, 2.1, 0.9, colour="#88AA66"), item("tv stand", 2.0, 3.4, 1.6, 0.45)])
    fresh = plan([item("sofa", 0.5, 0.0, 2.1, 0.9), item("tv stand", 1.0, 3.5, 1.6, 0.45),
                  item("bookshelf", 4.0, 0.0, 0.9, 0.35)])
    out = reconcile_layout(mine, fresh)
    assert types(out) == ["bookshelf", "sofa", "tv stand"]
    sofa = next(i for i in out.items if i.furniture_type == "sofa")
    assert (sofa.x_m, sofa.y_m, sofa.colour_hex) == (1.0, 0.2, "#88AA66")      # untouched, colour kept


def test_a_new_piece_never_lands_on_another_one_or_in_a_door_swing():
    mine = plan([item("sofa", 0.0, 0.0, 2.1, 0.9)], [Opening("door", "top", 2.5, 0.9)])
    fresh = plan([item("sofa", 0.0, 0.0, 2.1, 0.9), item("bookshelf", 0.0, 0.0, 0.9, 0.35)])
    out = reconcile_layout(mine, fresh)
    new = next(i for i in out.items if i.furniture_type == "bookshelf")
    assert not overlaps(new, out.items[0])
    swing = (2.5, 0.0, 0.9, 0.9)
    assert not (new.x_m < swing[0] + swing[2] and swing[0] < new.x_m + new.width_m
                and new.y_m < swing[1] + swing[3] and swing[1] < new.y_m + new.depth_m)


def test_a_removed_detection_removes_the_piece_but_keeps_the_others():
    mine = plan([item("chair", 1, 1, 0.5, 0.5), item("chair", 2, 1, 0.5, 0.5), item("sofa", 0, 0, 2.1, 0.9)])
    fresh = plan([item("chair", 1, 1, 0.5, 0.5), item("sofa", 0, 0, 2.1, 0.9)])
    out = reconcile_layout(mine, fresh)
    assert types(out) == ["chair", "sofa"]
    assert next(i for i in out.items if i.furniture_type == "chair").x_m == 1      # the first chair stays


def test_a_suggestion_is_dropped_once_the_real_piece_exists():
    mine = plan([item("sofa", 0, 0, 2.1, 0.9), item("coffee table", 1, 1.3, 1.1, 0.6, "suggested")])
    fresh = plan([item("sofa", 0, 0, 2.1, 0.9), item("coffee table", 1, 1.3, 1.1, 0.6)])
    out = reconcile_layout(mine, fresh)
    assert [(i.furniture_type, i.status) for i in out.items if i.furniture_type == "coffee table"] == [
        ("coffee table", "existing")]


def test_the_users_suggestions_and_openings_are_kept():
    mine = plan([item("sofa", 0, 0, 2.1, 0.9), item("rug", 1, 1, 2.0, 1.4, "suggested")],
                [Opening("window", "top", 1.0, 1.5)])
    out = reconcile_layout(mine, plan([item("sofa", 0, 0, 2.1, 0.9)]))
    assert types(out) == ["rug", "sofa"] and out.openings == mine.openings
    assert (out.room_length_m, out.room_width_m) == (5.0, 4.0)


def photo(name, cx, foot, width=0.2, height=0.3, image=1000):
    """A detection whose centre is at `cx` across the photo and whose foot is at `foot` down it."""
    from app.ai.furniture_detection import Detection
    h = image
    return Detection(name, (cx - width / 2) * image, (foot - height) * h, width * image, height * h, 0.9)


def build(detections, length=5.0, width=4.0, openings=None):
    from app.ai.space_planning import RoomSize, build_layout
    return build_layout(RoomSize(length, width, False), detections, 1000, [], openings, image_height=1000)


def test_pieces_nearer_the_camera_in_the_photo_are_nearer_the_front_of_the_plan():
    out = build([photo("sofa", 0.3, 0.62), photo("armchair", 0.7, 0.95)])
    sofa = next(i for i in out.items if i.furniture_type == "sofa")
    chair = next(i for i in out.items if i.furniture_type == "armchair")
    assert sofa.y_m == 0.0                         # its foot is at the back wall
    assert chair.y_m > 2.0                         # its foot is low in the photo: close to the camera


def test_left_and_right_follow_the_photo():
    out = build([photo("armchair", 0.15, 0.8), photo("side table", 0.85, 0.8)])
    left = next(i for i in out.items if i.furniture_type == "armchair")
    right = next(i for i in out.items if i.furniture_type == "side table")
    assert left.x_m < 1.0 and right.x_m >= 3.9


def test_the_same_photo_without_its_height_still_puts_wall_pieces_on_the_back_wall():
    from app.ai.space_planning import RoomSize, build_layout
    out = build_layout(RoomSize(5, 4, False), [photo("sofa", 0.5, 0.95)], 1000, [])
    assert out.items[0].y_m == 0.0


def test_a_piece_the_user_added_is_never_dropped_even_in_a_crowded_room():
    # Four big pieces filling the same row, then a hand-added cabinet at the same spot.
    crowd = [photo("sofa", 0.25, 0.9, 0.4), photo("bed", 0.75, 0.9, 0.4), photo("wardrobe", 0.5, 0.9, 0.4),
             photo("cabinet", 0.5, 0.9, 0.2)]
    out = build(crowd)
    assert sorted(i.furniture_type for i in out.items) == ["bed", "cabinet", "sofa", "wardrobe"]
    assert all(0 <= i.x_m and i.x_m + i.width_m <= 5.0001 and 0 <= i.y_m and i.y_m + i.depth_m <= 4.0001
               for i in out.items)


def test_nothing_is_planned_in_a_door_swing_even_when_the_photo_says_so():
    out = build([photo("sofa", 0.3, 0.62, 0.4)], openings=[Opening("door", "top", 1.0, 0.9)])
    sofa = out.items[0]
    assert not (sofa.x_m < 1.9 and 1.0 < sofa.x_m + sofa.width_m and sofa.y_m < 0.9)


def test_a_room_with_no_space_left_just_skips_the_piece():
    mine = plan([item("bed", 0, 0, 2.0, 2.0)], length=2.0, width=2.0)
    out = reconcile_layout(mine, plan([item("bed", 0, 0, 2.0, 2.0), item("wardrobe", 0, 0, 1.5, 0.6)],
                                      length=2.0, width=2.0))
    assert types(out) == ["bed"]

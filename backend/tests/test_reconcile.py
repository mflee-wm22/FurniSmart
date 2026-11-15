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


def test_a_room_with_no_space_left_just_skips_the_piece():
    mine = plan([item("bed", 0, 0, 2.0, 2.0)], length=2.0, width=2.0)
    out = reconcile_layout(mine, plan([item("bed", 0, 0, 2.0, 2.0), item("wardrobe", 0, 0, 1.5, 0.6)],
                                      length=2.0, width=2.0))
    assert types(out) == ["bed"]

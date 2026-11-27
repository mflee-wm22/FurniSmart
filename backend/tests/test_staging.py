"""The plan shown in the room photo (app/ai/staging.py)."""

import math

import numpy as np
import pytest
from PIL import Image, ImageDraw

from app.ai import staging
from app.ai.furniture_detection import Detection
from app.ai.space_planning import LayoutItem, LayoutPlan, RoomSize, build_layout


def room_photo(w=800, h=600, foot=0.62, box=None) -> Image.Image:
    """A plain room: wall above the back wall's foot line, floor below; optionally a red piece."""
    img = Image.new("RGB", (w, h), (225, 220, 210))
    draw = ImageDraw.Draw(img)
    draw.rectangle([0, foot * h, w, h], fill=(160, 120, 80))
    if box:
        draw.rectangle(box, fill=(200, 30, 30))
    return img


def item(t, x, y, w, d, status="existing", **kw):
    return LayoutItem(t, x, y, w, d, status, **kw)


# --------------------------------------------------------------------------- camera

def test_a_floor_point_projects_back_to_its_pixel():
    cam = staging.Camera(800, 600, 600, 2.0, 4.0, 1.4, math.radians(15), math.radians(5))
    for u, v in [(400, 500), (100, 450), (700, 590)]:
        x, y = cam.floor_point(u, v)
        pu, pv = cam.project(np.array([[x, y, 0.0]]))[0]
        assert pu == pytest.approx(u, abs=1e-6) and pv == pytest.approx(v, abs=1e-6)


def test_nothing_on_the_floor_is_seen_above_the_horizon():
    cam = staging.Camera(800, 600, 600, 2.0, 4.0, 1.4, 0.0)
    assert cam.floor_point(400, 250) is None


def test_the_back_wall_lies_on_the_span_the_photo_shows():
    # Vanishing point in the middle; back wall from x=200 to x=600 at row 372: plan x 0..4 m there.
    cam = staging.estimate_camera(4.0, 800, 600, 0.62, vanishing=(400, 300), span=(200, 600))
    left = cam.floor_point(200, 0.62 * 600)
    right = cam.floor_point(600, 0.62 * 600)
    assert left == pytest.approx((0.0, 0.0), abs=1e-6)
    assert right[0] == pytest.approx(4.0, abs=1e-6) and right[1] == pytest.approx(0.0, abs=1e-6)


def test_without_a_vanishing_point_the_back_wall_fills_the_photo():
    cam = staging.estimate_camera(4.0, 800, 600, 0.62)
    left, right = cam.floor_point(0, 0.62 * 600), cam.floor_point(800, 0.62 * 600)
    assert left[0] == pytest.approx(0.0, abs=0.05) and right[0] == pytest.approx(4.0, abs=0.05)
    assert left[1] == pytest.approx(0.0, abs=0.05)


def test_the_vanishing_point_of_a_drawn_room_is_found():
    img = Image.new("L", (800, 600), 200)
    d = ImageDraw.Draw(img)
    vp = (420, 260)
    for end in [(0, 600), (150, 600), (650, 600), (800, 600), (0, 0), (800, 0), (0, 450), (800, 520)]:
        d.line([vp, end], fill=40, width=3)
    found = staging.vanishing_point(img.convert("RGB"))
    assert found is not None
    assert math.dist(found, vp) < 15


# --------------------------------------------------------------------------- the plan remembers the photo

def test_the_plan_remembers_which_detection_each_piece_is_and_where_it_started():
    d = Detection("sofa", 300, 300, 300, 120, 0.9, source_id="f1")
    plan = build_layout(RoomSize(5, 4, False), [d], 1000, [], image_height=600)
    sofa = plan.items[0]
    assert sofa.photo_id == "f1"
    assert (sofa.photo_x_m, sofa.photo_y_m) == (sofa.x_m, sofa.y_m)


def plan_with(items, length=4.0, width=3.5):
    return LayoutPlan(length, width, items, [])


def test_pieces_are_kept_moved_turned_or_removed_by_what_the_user_did():
    dets = [Detection("sofa", 0, 0, 10, 10, 0.9, source_id="s"), Detection("chair", 0, 0, 10, 10, 0.9, source_id="c"),
            Detection("bed", 0, 0, 10, 10, 0.9, source_id="b"), Detection("desk", 0, 0, 10, 10, 0.9, source_id="d")]
    plan = plan_with([
        item("sofa", 1.0, 0.0, 2.1, 0.9, photo_id="s", photo_x_m=1.0, photo_y_m=0.0),         # untouched
        item("chair", 2.5, 2.0, 0.5, 0.5, photo_id="c", photo_x_m=0.5, photo_y_m=2.0),        # moved 2 m
        item("bed", 0.0, 0.0, 2.05, 1.6, photo_id="b", photo_x_m=0.0, photo_y_m=0.0),          # turned
        item("coffee table", 1.4, 1.4, 1.1, 0.6, "suggested"),                                  # new
    ])                                                                                          # desk: removed
    matches, to_draw = staging.match_plan(plan, dets, 800, 600)
    actions = {m.detection.class_name: m.action for m in matches}
    assert actions == {"sofa": "keep", "chair": "move", "bed": "turn", "desk": "remove"}
    assert [i.furniture_type for i in to_draw] == ["coffee table"]


# --------------------------------------------------------------------------- the picture

def no_mask(_d):
    return None


def test_an_empty_room_shows_the_planned_sofa_against_the_back_wall():
    photo = room_photo()
    plan = plan_with([item("sofa", 0.95, 0.0, 2.1, 0.9, "suggested", colour_hex="#2244AA")])
    result = staging.stage(photo, plan, [], floor_top=0.62, mask_of=no_mask, fill=lambda rgb, hole: rgb)
    assert result.drawn == 1 and result.hidden == 0
    out = np.asarray(result.image).astype(int)
    changed = np.abs(out - np.asarray(photo).astype(int)).sum(axis=2) > 30
    ys, xs = np.where(changed)
    assert len(ys) > 2000
    # Standing on the floor at the back wall: its feet near the wall's foot line, in the middle.
    assert 0.55 * 600 < ys.max() < 0.8 * 600
    assert 250 < xs.mean() < 550
    # In its colour (blue), shaded.
    assert out[changed][:, 2].mean() > out[changed][:, 0].mean()


def test_a_piece_where_the_photographer_stands_is_not_shown():
    plan = plan_with([item("tv stand", 1.2, 3.05, 1.6, 0.45, "suggested")])
    result = staging.stage(room_photo(), plan, [], floor_top=0.62, mask_of=no_mask, fill=lambda rgb, hole: rgb)
    assert result.drawn == 0 and result.hidden == 1


def test_a_moved_piece_is_erased_and_put_at_its_new_place():
    box = (100, 300, 300, 420)                                 # red piece, feet on the floor
    photo = room_photo(box=box)
    d = Detection("armchair", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="a")
    mask = np.zeros((600, 800), bool)
    mask[box[1]:box[3] + 1, box[0]:box[2] + 1] = True
    first = build_layout(RoomSize(4.0, 3.5, False), [d], 800, [], image_height=600).items[0]
    moved = item("armchair", 2.8, first.y_m, first.width_m, first.depth_m, photo_id="a",
                 photo_x_m=first.photo_x_m, photo_y_m=first.photo_y_m)
    filled = []

    def fill(rgb, hole):
        filled.append(hole.sum())
        out = rgb.copy()
        out[hole] = (225, 220, 210)                            # "erase" with the wall colour
        return out

    result = staging.stage(photo, plan_with([moved]), [d], floor_top=0.62, mask_of=lambda _: mask, fill=fill)
    assert result.moved == 1 and filled and filled[0] >= mask.sum()
    out = np.asarray(result.image).astype(int)
    red = (out[..., 0] > 150) & (out[..., 1] < 80)
    ys, xs = np.where(red)
    assert len(xs) > 1000
    assert xs.mean() > 400                                     # now on the right
    assert not red[350, 150]                                   # gone from the old place


def test_a_piece_left_alone_is_left_alone():
    box = (300, 300, 500, 420)
    photo = room_photo(box=box)
    d = Detection("armchair", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="a")
    plan = build_layout(RoomSize(4.0, 3.5, False), [d], 800, [], image_height=600)
    result = staging.stage(photo, plan, [d], floor_top=0.62, mask_of=no_mask,
                           fill=lambda rgb, hole: pytest.fail("nothing should be erased"))
    assert (result.kept, result.moved, result.drawn) == (1, 0, 0)
    assert np.array_equal(np.asarray(result.image), np.asarray(photo))


@pytest.mark.parametrize("ftype", ["sofa", "armchair", "chair", "ottoman", "dining table", "coffee table",
                                   "side table", "desk", "bed", "wardrobe", "cabinet", "bookshelf", "tv stand",
                                   "lamp", "rug", "potted plant", "refrigerator"])
def test_every_plan_piece_has_a_model(ftype):
    parts = staging.model_parts(ftype, 1.2, 0.6)
    assert parts and all(p.a1 > p.a0 and p.b1 > p.b0 and p.z1 > p.z0 for p in parts)


@pytest.mark.parametrize("back", ["top", "bottom", "left", "right"])
def test_a_turned_piece_stays_inside_its_plan_rectangle(back):
    it = item("desk", 1.0, 1.0, 1.2, 0.6) if back in ("top", "bottom") else item("desk", 1.0, 1.0, 0.6, 1.2)
    along, depth, to_plan = staging._local_to_plan(it, back)
    xs, ys = to_plan(np.array([0.0, along]), np.array([0.0, depth]))
    assert min(xs) == pytest.approx(it.x_m) and max(xs) == pytest.approx(it.x_m + it.width_m)
    assert min(ys) == pytest.approx(it.y_m) and max(ys) == pytest.approx(it.y_m + it.depth_m)


def test_without_the_model_a_hole_is_filled_from_its_left_and_right():
    from app.ai.inpainting import opencv_fill
    rgb = np.zeros((50, 60, 3), np.uint8)
    rgb[:, :30] = (200, 0, 0)
    rgb[:, 30:] = (0, 0, 200)
    hole = np.zeros((50, 60), bool)
    hole[10:40, 20:40] = True
    out = opencv_fill(rgb, hole)
    assert out[25, 21, 0] > 150 and out[25, 38, 2] > 150        # each side continues its own colour
    assert 60 < out[25, 30, 0] < 140                              # blended in between
    assert np.array_equal(out[~hole], rgb[~hole])                 # nothing outside the hole changes


def test_a_plan_from_before_v1_20_never_guesses_that_a_piece_moved():
    box = (300, 300, 500, 420)
    photo = room_photo(box=box)
    d = Detection("armchair", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="a")
    # No photo_id: an old plan. Its armchair is far from where the photo shows it.
    plan = plan_with([item("armchair", 3.0, 2.0, 0.85, 0.85), item("coffee table", 1.4, 1.4, 1.1, 0.6, "suggested")])
    result = staging.stage(photo, plan, [d], floor_top=0.62, mask_of=no_mask,
                           fill=lambda rgb, hole: pytest.fail("nothing should be erased"))
    assert (result.kept, result.moved, result.removed) == (1, 0, 0)
    assert result.drawn == 1


def test_only_new_pieces_leaves_every_real_piece_alone():
    box = (100, 300, 300, 420)
    photo = room_photo(box=box)
    d = Detection("armchair", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="a")
    first = build_layout(RoomSize(4.0, 3.5, False), [d], 800, [], image_height=600).items[0]
    moved = item("armchair", 2.8, first.y_m, first.width_m, first.depth_m, photo_id="a",
                 photo_x_m=first.photo_x_m, photo_y_m=first.photo_y_m)
    result = staging.stage(photo, plan_with([moved]), [d], floor_top=0.62, mask_of=no_mask,
                           fill=lambda rgb, hole: pytest.fail("nothing should be erased"), moves=False)
    assert (result.kept, result.moved) == (1, 0)
    assert np.array_equal(np.asarray(result.image), np.asarray(photo))


def test_a_thin_piece_that_moved_is_drawn_in_its_own_colour():
    box = (100, 200, 160, 420)                                  # a tall, thin red lamp
    photo = room_photo(box=box)
    d = Detection("lamp", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="l")
    mask = np.zeros((600, 800), bool)
    mask[box[1]:box[3] + 1, box[0]:box[2] + 1] = True
    first = build_layout(RoomSize(4.0, 3.5, False), [d], 800, [], image_height=600).items[0]
    moved = item("lamp", 2.0, 0.5, first.width_m, first.depth_m, photo_id="l",
                 photo_x_m=first.photo_x_m, photo_y_m=first.photo_y_m)
    result = staging.stage(photo, plan_with([moved]), [d], floor_top=0.62, mask_of=lambda _: mask,
                           fill=lambda rgb, hole: rgb)
    assert result.moved == 1 and result.drawn == 0
    out = np.asarray(result.image).astype(int)
    red = (out[..., 0] > 120) & (out[..., 1] < 70) & (out[..., 2] < 70)
    assert red[:, 300:].sum() > 50                                # a red model at its new place


def test_only_new_pieces_leaves_out_a_new_piece_that_would_stand_in_a_real_one():
    box = (100, 300, 300, 420)
    photo = room_photo(box=box)
    d = Detection("armchair", box[0], box[1], box[2] - box[0], box[3] - box[1], 0.9, source_id="a")
    first = build_layout(RoomSize(4.0, 3.5, False), [d], 800, [], image_height=600).items[0]
    # The user moved the armchair away and planned a side table where it stood in the photo.
    moved = item("armchair", 2.8, first.y_m, first.width_m, first.depth_m, photo_id="a",
                 photo_x_m=first.photo_x_m, photo_y_m=first.photo_y_m)
    table = item("side table", first.photo_x_m + 0.1, first.photo_y_m + 0.1, 0.5, 0.5, "suggested")
    free = item("side table", 3.3, 0.2, 0.5, 0.5, "suggested")
    result = staging.stage(photo, plan_with([moved, table, free]), [d], floor_top=0.62, mask_of=no_mask,
                           fill=lambda rgb, hole: pytest.fail("nothing should be erased"), moves=False)
    assert result.blocked == 1
    assert result.drawn + result.hidden == 1                    # the free one is still drawn (if in view)

import numpy as np

from app.ai.furniture_detection import nms, postprocess

NAMES = ["sofa", "chair", "bed", "lamp", "lamp", "rug", "window", "door", "_surface", "_surface", "_ignore"]
SOFA, CHAIR, BED, LAMP_A, LAMP_B, RUG, WINDOW, DOOR, FLOOR, WALL, RADIATOR = range(11)  # two prompts share "lamp"


def fake_output(boxes: list[tuple[float, float, float, float, int, float]], n: int = len(NAMES)) -> np.ndarray:
    """Build a (1, 4+n, N) YOLO output from (cx, cy, w, h, class_id, score) rows."""
    out = np.zeros((1, 4 + n, len(boxes)), dtype=np.float32)
    for i, (cx, cy, w, h, cls, score) in enumerate(boxes):
        out[0, :4, i] = [cx, cy, w, h]
        out[0, 4 + cls, i] = score
    return out


def run(boxes, scale=1.0, pad_x=0, pad_y=0, w=640, h=640, conf=0.25):
    return postprocess(fake_output(boxes), scale, pad_x, pad_y, w, h, conf, 0.45, class_names=NAMES)


def test_filters_below_threshold():
    dets = run([(320, 320, 100, 100, 0, 0.9), (500, 500, 60, 60, 1, 0.1)])
    assert [d.class_name for d in dets] == ["sofa"]
    assert dets[0].bbox_x == 270 and dets[0].bbox_width == 100


def test_a_class_can_have_a_stricter_bar_than_the_rest():
    boxes = [(100, 320, 100, 100, 0, 0.35), (400, 320, 100, 100, 1, 0.35)]    # same score
    strict = postprocess(fake_output(boxes), 1.0, 0, 0, 640, 640, 0.25, 0.45, class_names=NAMES,
                         class_bars={"sofa": 0.40})
    assert [d.class_name for d in strict] == ["chair"]
    assert sorted(d.class_name for d in run(boxes)) == ["chair", "sofa"]       # without the extra bar


def test_keeps_many_separate_items():
    boxes = [(80 + i * 110, 320, 80, 80, 1, 0.6) for i in range(5)]  # 5 chairs side by side
    assert [d.class_name for d in run(boxes)] == ["chair"] * 5


def test_prompts_sharing_a_name_are_merged():
    # "floor lamp" and "table lamp" fire on the same object: report one lamp.
    dets = run([(320, 320, 50, 120, 3, 0.6), (322, 321, 50, 118, 4, 0.5)])
    assert [d.class_name for d in dets] == ["lamp"]


def test_contained_box_of_same_class_is_dropped():
    dets = run([(320, 320, 300, 200, 0, 0.7), (300, 320, 100, 80, 0, 0.6)])  # small sofa inside big sofa
    assert len(dets) == 1 and dets[0].bbox_width == 300


def test_same_object_two_classes_keeps_best():
    dets = run([(320, 320, 200, 120, 0, 0.8), (321, 320, 198, 121, 2, 0.4)])
    assert [d.class_name for d in dets] == ["sofa"]


def test_rug_under_sofa_is_kept():
    # Different classes that only partly overlap are both real.
    dets = run([(320, 300, 200, 100, 0, 0.8), (320, 360, 300, 80, 5, 0.5)])
    assert sorted(d.class_name for d in dets) == ["rug", "sofa"]


def test_nms_removes_overlap():
    boxes = np.array([[0, 0, 100, 100], [5, 5, 105, 105], [300, 300, 400, 400]], dtype=np.float32)
    assert nms(boxes, np.array([0.9, 0.8, 0.7]), 0.45) == [0, 2]


def test_maps_back_to_original_image_coordinates():
    # 1280x960 image -> scale 0.5, padded 80 px top/bottom.
    det = run([(320, 320, 100, 100, 2, 0.8)], scale=0.5, pad_y=80, w=1280, h=960)[0]
    assert det.class_name == "bed"
    assert (det.bbox_x, det.bbox_y, det.bbox_width, det.bbox_height) == (540, 380, 200, 200)


def test_empty_room_returns_empty_list():
    assert run([(1, 1, 1, 1, 0, 0.1)]) == []


# --- v1.3: surfaces, ignored objects, openings -------------------------------------

def test_a_bed_that_is_really_the_floor_is_dropped():
    # Empty room: the "bed" box has the same extent as the "floor" box (bed scores higher).
    dets = run([(320, 480, 640, 320, BED, 0.5), (320, 480, 640, 318, FLOOR, 0.38)])
    assert dets == []


def test_furniture_standing_on_the_floor_is_kept():
    # A sofa on the floor: the floor box is much bigger, so the IoU is small.
    dets = run([(320, 400, 200, 100, SOFA, 0.8), (320, 480, 640, 320, FLOOR, 0.4)])
    assert [d.class_name for d in dets] == ["sofa"]


def test_ignored_objects_are_never_reported_and_cannot_steal_a_label():
    # The radiator scores higher than "sofa" for the same box: it wins and is discarded.
    boxes = [(320, 320, 100, 100, RADIATOR, 0.7)]
    out = fake_output(boxes)
    out[0, 4 + SOFA, 0] = 0.4
    assert postprocess(out, 1.0, 0, 0, 640, 640, 0.25, 0.45, class_names=NAMES) == []


def test_surfaces_are_never_reported():
    assert run([(320, 480, 640, 320, FLOOR, 0.9), (320, 60, 640, 120, WALL, 0.9)]) == []


def test_windows_and_doors_are_reported_as_openings_with_their_own_bars():
    kept = run([(100, 200, 80, 200, WINDOW, 0.35), (500, 300, 90, 280, DOOR, 0.31)])
    assert sorted(d.class_name for d in kept) == ["door", "window"]
    # 0.27 is fine for furniture but not enough for a door.
    assert run([(100, 200, 80, 200, DOOR, 0.27), (400, 400, 100, 100, CHAIR, 0.27)])[0].class_name == "chair"
    assert [d.class_name for d in run([(100, 200, 80, 200, DOOR, 0.27)])] == []
    # Windows are kept from 0.15: on unseen test photos that doubled window recall at the same
    # precision (F1 0.32 -> 0.51, eval/REPORT.md), but nothing weaker than that.
    assert [d.class_name for d in run([(100, 200, 80, 200, WINDOW, 0.17)])] == ["window"]
    assert [d.class_name for d in run([(100, 200, 80, 200, WINDOW, 0.12)])] == []


def test_a_big_window_is_not_vetoed_by_the_wall_behind_it():
    dets = run([(320, 200, 400, 300, WINDOW, 0.6), (320, 200, 402, 300, WALL, 0.4)])
    assert [d.class_name for d in dets] == ["window"]


def test_the_runner_up_class_is_reported_with_its_score():
    out = fake_output([(320, 320, 120, 80, 0, 0.40)])
    out[0, 4 + CHAIR, 0] = 0.33                     # "chair" nearly as likely as "sofa"
    out[0, 4 + WINDOW, 0] = 0.39                    # not furniture: never offered as the runner-up
    d = postprocess(out, 1.0, 0, 0, 640, 640, 0.25, 0.45, class_names=NAMES)[0]
    assert (d.class_name, d.alt_class_name, d.alt_confidence) == ("sofa", "chair", 0.33)


def test_a_class_can_have_a_lower_bar_than_the_default():
    boxes = [(100, 320, 100, 100, 0, 0.20), (400, 320, 100, 100, 1, 0.20)]
    out = postprocess(fake_output(boxes), 1.0, 0, 0, 640, 640, 0.25, 0.45, class_names=NAMES,
                      class_bars={"sofa": 0.15})
    assert [d.class_name for d in out] == ["sofa"]

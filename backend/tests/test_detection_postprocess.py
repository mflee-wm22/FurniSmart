import numpy as np

from app.ai.furniture_detection import nms, postprocess

NAMES = ["sofa", "chair", "bed", "lamp", "lamp", "rug"]  # two prompts share "lamp"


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

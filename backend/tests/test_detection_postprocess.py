import numpy as np

from app.ai.furniture_detection import nms, postprocess


def fake_output(boxes: list[tuple[float, float, float, float, int, float]]) -> np.ndarray:
    """Build a (1, 84, N) YOLOv8 output from (cx, cy, w, h, class_id, score) rows."""
    out = np.zeros((1, 84, len(boxes)), dtype=np.float32)
    for i, (cx, cy, w, h, cls, score) in enumerate(boxes):
        out[0, :4, i] = [cx, cy, w, h]
        out[0, 4 + cls, i] = score
    return out


def test_filters_threshold_and_non_furniture():
    out = fake_output([
        (320, 320, 100, 100, 57, 0.9),   # couch -> sofa, kept
        (100, 100, 50, 50, 0, 0.95),     # person, not furniture
        (500, 500, 60, 60, 56, 0.3),     # chair below threshold
    ])
    dets = postprocess(out, 1.0, 0, 0, 640, 640, 0.5, 0.45)
    assert [d.class_name for d in dets] == ["sofa"]
    assert dets[0].bbox_x == 270 and dets[0].bbox_width == 100


def test_nms_removes_overlap():
    boxes = np.array([[0, 0, 100, 100], [5, 5, 105, 105], [300, 300, 400, 400]], dtype=np.float32)
    keep = nms(boxes, np.array([0.9, 0.8, 0.7]), 0.45)
    assert keep == [0, 2]


def test_maps_back_to_original_image_coordinates():
    # 1280x960 image -> scale 0.5, padded 80 px top/bottom.
    out = fake_output([(320, 320, 100, 100, 59, 0.8)])
    det = postprocess(out, 0.5, 0, 80, 1280, 960, 0.5, 0.45)[0]
    assert det.class_name == "bed"
    assert (det.bbox_x, det.bbox_y, det.bbox_width, det.bbox_height) == (540, 380, 200, 200)


def test_empty_room_returns_empty_list():
    assert postprocess(fake_output([(1, 1, 1, 1, 0, 0.1)]), 1, 0, 0, 640, 640, 0.5, 0.45) == []

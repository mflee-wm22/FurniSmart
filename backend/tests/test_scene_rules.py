from app.ai.furniture_detection import Detection
from app.ai.scene_rules import apply_scene_rules


def det(name, x, y, w, h, conf=0.6):
    return Detection(name, x, y, w, h, conf)


def names(ds):
    return [d.class_name for d in ds]


def test_a_tv_stand_with_no_tv_above_it_is_a_cabinet():
    assert names(apply_scene_rules([det("tv stand", 100, 300, 200, 80)])) == ["cabinet"]


def test_a_tv_stand_under_a_tv_stays_a_tv_stand():
    out = apply_scene_rules([det("tv stand", 100, 300, 200, 80), det("tv", 130, 150, 140, 90)])
    assert names(out) == ["tv stand", "tv"]


def test_a_small_cabinet_beside_the_bed_is_a_bedside_table():
    bed = det("bed", 200, 250, 400, 250)
    out = apply_scene_rules([bed, det("cabinet", 130, 300, 60, 70)])
    assert names(out) == ["bed", "side table"]


def test_a_big_cabinet_or_one_far_from_the_bed_stays_a_cabinet():
    bed = det("bed", 200, 250, 400, 250)
    wardrobe_like = det("cabinet", 20, 50, 170, 450)          # as big as half the bed
    far = det("cabinet", 900, 300, 60, 70)
    assert names(apply_scene_rules([bed, wardrobe_like, far])) == ["bed", "cabinet", "cabinet"]


def test_boxes_and_scores_are_untouched():
    d = det("tv stand", 100, 300, 200, 80, 0.42)
    out = apply_scene_rules([d])[0]
    assert (out.bbox_x, out.bbox_y, out.bbox_width, out.bbox_height, out.confidence_score) == (100, 300, 200, 80, 0.42)

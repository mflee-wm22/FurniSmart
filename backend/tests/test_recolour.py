import numpy as np
import pytest
from PIL import Image, ImageDraw

from app.ai.recolour import Box, recolour_item
from app.core.errors import AppError


def room_with_sofa() -> Image.Image:
    img = Image.new("RGB", (400, 300), (225, 215, 200))
    d = ImageDraw.Draw(img)
    d.rectangle([100, 120, 300, 220], fill=(150, 40, 40))   # red "sofa"
    d.rectangle([100, 180, 300, 220], fill=(110, 30, 30))   # darker seat = shading
    return img


def test_recolours_object_and_keeps_shading():
    out = np.asarray(recolour_item(room_with_sofa(), Box(80, 100, 240, 140), "#2E5A88")).astype(int)
    top, seat = out[140, 200], out[200, 200]
    assert top[2] > top[0]                       # now blue-ish, not red
    assert seat.sum() < top.sum()                # darker part is still darker
    assert tuple(out[20, 20]) == (225, 215, 200)  # outside the box untouched


def test_tiny_box_is_rejected():
    with pytest.raises(AppError):
        recolour_item(room_with_sofa(), Box(10, 10, 5, 5), "#2E5A88")


def test_colour_does_not_leak_onto_the_floor_next_to_the_item():
    img = room_with_sofa()
    out = np.asarray(recolour_item(img, Box(80, 100, 240, 140), "#2E5A88")).astype(int)
    floor = np.asarray(img).astype(int)
    # a few pixels below the sofa (rows 224-230) keep their own colour
    assert np.abs(out[224:231, 120:280] - floor[224:231, 120:280]).max() <= 2


def test_the_average_colour_of_the_item_becomes_the_chosen_colour():
    import cv2
    out = np.asarray(recolour_item(room_with_sofa(), Box(80, 100, 240, 140), "#6B8E5A"))
    item = out[125:215, 110:290].reshape(-1, 1, 3).astype(np.float32) / 255
    mean = cv2.cvtColor(item, cv2.COLOR_RGB2LAB).reshape(-1, 3).mean(axis=0)
    target = cv2.cvtColor(np.float32([[[0x6B / 255, 0x8E / 255, 0x5A / 255]]]), cv2.COLOR_RGB2LAB)[0, 0]
    assert np.abs(mean - target).max() < 6


def test_another_item_in_front_keeps_its_colour():
    img = room_with_sofa()
    d = ImageDraw.Draw(img)
    d.rectangle([170, 190, 230, 220], fill=(60, 60, 60))     # a dark grey stool in front of the sofa
    out = np.asarray(recolour_item(img, Box(80, 100, 240, 140), "#E8C547", others=[Box(170, 190, 60, 30)]))
    assert tuple(out[205, 200]) == (60, 60, 60)


def test_a_model_mask_is_used_whole():
    """The segmentation model's mask decides what is painted, even parts GrabCut would miss
    (here the top band is the same colour as the wall, as on a beige sofa against a beige wall)."""
    img = Image.new("RGB", (400, 300), (225, 215, 200))
    d = ImageDraw.Draw(img)
    d.rectangle([100, 120, 300, 160], fill=(222, 212, 198))   # sofa back: almost the wall colour
    d.rectangle([100, 160, 300, 220], fill=(160, 150, 135))   # seat
    mask = np.zeros((300, 400), bool)
    mask[120:221, 100:301] = True
    out = np.asarray(recolour_item(img, Box(95, 115, 210, 110), "#2E5A88", object_mask=mask)).astype(int)
    assert out[130, 200][2] > out[130, 200][0] + 20          # the back is blue too
    assert tuple(out[20, 20]) == (225, 215, 200)              # the wall is not


def test_an_unusable_model_mask_falls_back_to_grabcut():
    mask = np.zeros((300, 400), bool)                          # model found nothing
    out = np.asarray(recolour_item(room_with_sofa(), Box(80, 100, 240, 140), "#2E5A88", object_mask=mask))
    assert out[140, 200][2] > out[140, 200][0]                 # still recoloured, by GrabCut


def test_dark_legs_keep_their_colour_on_a_light_target():
    img = room_with_sofa()
    d = ImageDraw.Draw(img)
    d.rectangle([110, 210, 120, 220], fill=(25, 22, 20))      # a black leg
    mask = np.zeros((300, 400), bool)
    mask[120:221, 100:301] = True
    out = np.asarray(recolour_item(img, Box(80, 100, 240, 140), "#F2F0E6", object_mask=mask)).astype(int)
    assert out[215, 115].sum() < 200                           # leg still dark
    assert out[150, 200].sum() > 600                           # sofa now near-white


def test_segmenter_without_model_files_returns_none(tmp_path):
    from app.ai.segmenter import ItemSegmenter
    seg = ItemSegmenter(str(tmp_path / "enc.onnx"), str(tmp_path / "dec.onnx"))
    assert seg.mask(room_with_sofa(), (100, 120, 300, 220), photo_key="x") is None


def test_segmenter_skips_when_memory_is_short(monkeypatch):
    from pathlib import Path

    from app.ai import segmenter
    models = Path(__file__).resolve().parents[1] / "models"
    seg = segmenter.ItemSegmenter(str(models / "mobile_sam_image_encoder.onnx"),
                                  str(models / "sam_mask_decoder_single.onnx"))
    if not seg.available:
        pytest.skip("MobileSAM model files not present")
    monkeypatch.setattr(segmenter, "free_memory_mb", lambda: 100.0)
    monkeypatch.setattr(seg, "_load", lambda: None)
    assert seg.mask(room_with_sofa(), (100, 120, 300, 220), photo_key="y") is None
    assert seg.last_reason == "memory 100 MB"


def test_segmenter_asks_to_make_room_before_giving_up(monkeypatch):
    from app.ai import segmenter
    free = {"mb": 150.0}
    calls = []

    def make_room():
        calls.append(1)
        free["mb"] = 400.0

    seg = segmenter.ItemSegmenter("enc.onnx", "dec.onnx", make_room=make_room)
    monkeypatch.setattr(segmenter.ItemSegmenter, "available", property(lambda self: True))
    monkeypatch.setattr(segmenter, "free_memory_mb", lambda: free["mb"])
    monkeypatch.setattr(seg, "_load", lambda: None)
    monkeypatch.setattr(seg, "_encode", lambda image: np.zeros(1))
    monkeypatch.setattr(seg, "_decode", lambda size, box: np.ones((300, 400), bool))
    assert seg.mask(room_with_sofa(), (100, 120, 300, 220), photo_key="z") is not None
    assert calls == [1]


def test_detector_unload_frees_the_session():
    from app.ai.furniture_detection import FurnitureDetector
    det = FurnitureDetector("missing.onnx")
    det._session = object()
    det.unload()
    assert not det.is_loaded

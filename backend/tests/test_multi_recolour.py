"""Several items recoloured in one picture (v1.17): the TV stand stays red when the bed turns white."""

import asyncio
import io
from uuid import UUID

import numpy as np
import pytest
from PIL import Image
from pydantic import ValidationError

from app.schemas import RecolourRequest
from app.services import room_service

TV = "00000000-0000-0000-0000-0000000000a1"
BED = "00000000-0000-0000-0000-0000000000b2"


def _photo() -> bytes:
    """Grey wall, a brown TV stand on the left, a blue bed on the right."""
    arr = np.full((300, 400, 3), 180, np.uint8)
    arr[150:250, 30:150] = (110, 75, 45)
    arr[120:280, 220:380] = (60, 80, 150)
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, format="JPEG", quality=95)
    return buf.getvalue()


class _Db:
    async def select(self, table, params, single=False):
        if table == "detected_furniture":
            return [
                {"id": TV, "class_name": "tv stand", "bbox_x": 30, "bbox_y": 150, "bbox_width": 120, "bbox_height": 100},
                {"id": BED, "class_name": "bed", "bbox_x": 220, "bbox_y": 120, "bbox_width": 160, "bbox_height": 160},
            ]
        assert table == "room_analyses" and single
        return {"image_path": "u/rooms/x.jpg"}

    async def download(self, path):
        return _photo()


class _Segmenter:
    """Stand-in for MobileSAM: the exact box is the item."""
    last_reason = ""

    def mask(self, image, box, photo_key):
        x0, y0, x1, y1 = (round(v) for v in box)
        m = np.zeros((image.height, image.width), bool)
        m[y0:y1, x0:x1] = True
        return m


def _mean(img: Image.Image, x0, y0, x1, y1) -> np.ndarray:
    return np.asarray(img, np.float32)[y0:y1, x0:x1].reshape(-1, 3).mean(axis=0)


def test_two_items_keep_their_own_colours():
    jpeg, methods = asyncio.run(room_service.recolour_preview(
        analysis_id=UUID(int=1), items=[(UUID(TV), "#C0392B"), (UUID(BED), "#F2F2F2")],
        db=_Db(), ai_slots=asyncio.Semaphore(1), segmenter=_Segmenter(),
    ))
    out = Image.open(io.BytesIO(jpeg)).convert("RGB")
    tv, bed, wall = _mean(out, 60, 180, 120, 230), _mean(out, 250, 160, 350, 260), _mean(out, 170, 20, 210, 80)
    assert tv[0] > tv[1] + 40 and tv[0] > tv[2] + 40          # red
    assert bed.min() > 200                                      # white
    assert abs(wall - 180).max() < 12                           # the wall is untouched
    assert methods == "model, model"


def test_the_request_takes_one_item_or_several_but_not_twice_the_same():
    one = RecolourRequest.model_validate({"furniture_id": TV, "target_hex": "#FFFFFF"})
    assert [str(i.furniture_id) for i in one.items] == [TV]
    many = RecolourRequest.model_validate({"items": [{"furniture_id": TV, "target_hex": "#FFFFFF"},
                                                     {"furniture_id": BED, "target_hex": "#000000"}]})
    assert len(many.items) == 2
    with pytest.raises(ValidationError):
        RecolourRequest.model_validate({"items": []})
    with pytest.raises(ValidationError):
        RecolourRequest.model_validate({"items": [{"furniture_id": TV, "target_hex": "#FFFFFF"},
                                                  {"furniture_id": TV, "target_hex": "#000000"}]})

"""The plan as a 3D scene for the app's 3D view (app/ai/room_scene.py) and its endpoint service."""

import asyncio
import io
from uuid import uuid4

import numpy as np
import pytest
from PIL import Image

from app.ai import room_scene
from app.ai.space_planning import LayoutItem, LayoutPlan, Opening
from app.ai.staging import DEFAULT_COLOUR
from app.schemas import LayoutItem as ApiItem
from app.schemas import LayoutPlan as ApiPlan
from app.services import room_service

TYPES = ["sofa", "armchair", "ottoman", "chair", "dining table", "coffee table", "side table", "desk", "bed",
         "wardrobe", "cabinet", "bookshelf", "tv stand", "lamp", "rug", "potted plant", "refrigerator"]


def plan(items=(), openings=()) -> LayoutPlan:
    return LayoutPlan(4.0, 3.5, list(items), list(openings))


def test_a_piece_has_the_users_colour_then_its_photo_colour_then_the_styles():
    kept = LayoutItem("sofa", 0, 0, 2.1, 0.9, "existing", colour_hex="#112233", photo_id="a")
    seen = LayoutItem("sofa", 0, 1, 2.1, 0.9, "existing", photo_id="a")
    new = LayoutItem("chair", 3, 3, 0.5, 0.5, "suggested")
    old = LayoutItem("chair", 3, 2, 0.5, 0.5, "existing")       # not in the photo: never the style's
    s = room_scene.scene(plan([kept, seen, new, old]), wall_hex=None, floor_hex=None,
                         photo_colours={"a": "#445566"}, style_colours={"chair": "#8C9A86"})
    assert [p["colour"] for p in s["pieces"]] == ["#112233", "#445566", "#8C9A86", DEFAULT_COLOUR["chair"]]
    assert [p["new"] for p in s["pieces"]] == [False, False, True, False]


def test_the_room_has_the_photos_wall_and_floor_and_its_doors_and_windows():
    s = room_scene.scene(plan(openings=[Opening("window", "top", 1.0, 1.2), Opening("door", "left", 0.5, 0.9)]),
                         wall_hex="#3366cc", floor_hex="#cc3333")
    assert (s["length_m"], s["width_m"], s["wall"], s["floor"]) == (4.0, 3.5, "#3366CC", "#CC3333")
    assert s["openings"] == [{"kind": "window", "wall": "top", "offset_m": 1.0, "width_m": 1.2},
                             {"kind": "door", "wall": "left", "offset_m": 0.5, "width_m": 0.9}]
    assert room_scene.scene(plan(), wall_hex=None, floor_hex=None)["wall"] == room_scene.DEFAULT_WALL


@pytest.mark.parametrize("ftype", TYPES)
@pytest.mark.parametrize("where", [(0.0, 0.0), (3.3, 1.5), (1.5, 2.8)])  # against the top, right and bottom wall
def test_every_part_stands_on_the_pieces_place(ftype, where):
    item = LayoutItem(ftype, where[0], where[1], 0.7, 0.6, "suggested")
    piece = room_scene.scene(plan([item]), wall_hex=None, floor_hex=None)["pieces"][0]
    assert piece["parts"]
    for p in piece["parts"]:
        assert item.x_m - 0.05 <= p["x0"] < p["x1"] <= item.x_m + item.width_m + 0.05
        assert item.y_m - 0.05 <= p["y0"] < p["y1"] <= item.y_m + item.depth_m + 0.05
        assert 0 <= p["z0"] < p["z1"] <= 2.1
        assert p["finish"] in {"soft", "fabric", "wood", "metal", "dark", "glass", "leaf", "matte"}
        assert p["colour"].startswith("#") and len(p["colour"]) == 7


def test_a_tv_stand_carries_a_tv_unless_the_plan_has_one_on_it():
    stand = LayoutItem("tv stand", 1.0, 0.0, 1.6, 0.45, "suggested")
    alone = room_scene.scene(plan([stand]), wall_hex=None, floor_hex=None)["pieces"][0]
    assert any(p["finish"] == "glass" for p in alone["parts"])
    tv = LayoutItem("tv", 1.2, 0.1, 1.2, 0.1, "existing")
    both = room_scene.scene(plan([stand, tv]), wall_hex=None, floor_hex=None)["pieces"]
    assert not any(p["finish"] == "glass" for p in both[0]["parts"])
    screen = [p for p in both[1]["parts"] if p["finish"] == "glass"]
    assert len(screen) == 1 and screen[0]["z0"] >= 0.5            # on the stand, not on the floor


def test_a_pieces_photo_colour_is_the_middle_of_its_box():
    pixels = np.zeros((100, 100, 3), np.uint8)
    pixels[:, :] = (200, 200, 200)                                  # wall round the piece
    pixels[25:80, 20:80] = (40, 90, 160)
    assert room_scene.photo_colour(pixels, (10, 10, 80, 80)) == "#285AA0"


WALL = {"hex_code": "#E8E2D6", "proportion_pct": 40.0, "hue": 40.0, "saturation_pct": 8.0, "value_pct": 91.0}


def test_the_service_answers_the_scene_with_photo_and_style_colours(monkeypatch):
    photo = Image.new("RGB", (400, 300), (230, 230, 230))
    photo.paste((150, 60, 40), (100, 100, 300, 250))
    buf = io.BytesIO()
    photo.save(buf, format="JPEG", quality=95)

    async def get_analysis(db, analysis_id):
        return {"image_path": "p.jpg", "selected_style": "muji", "dominant_colours": [],
                "wall_colour": WALL, "floor_colour": None,
                "detected_furniture": [{"id": 7, "class_name": "sofa", "bbox_x": 100, "bbox_y": 100,
                                        "bbox_width": 200, "bbox_height": 150, "confidence_score": 0.9}]}

    class Db:
        downloads = 0

        async def download(self, path):
            Db.downloads += 1
            return buf.getvalue()

    monkeypatch.setattr(room_service.repository, "get_analysis", get_analysis)
    layout = ApiPlan(room_length_m=4.0, room_width_m=3.5, items=[
        ApiItem(furniture_type="sofa", x_m=1.0, y_m=0.0, width_m=2.0, depth_m=0.9, status="existing", photo_id="7"),
        ApiItem(furniture_type="chair", x_m=3.0, y_m=2.5, width_m=0.5, depth_m=0.5, status="suggested")])
    rid = uuid4()
    s = asyncio.run(room_service.room_scene(analysis_id=rid, layout=layout, db=Db()))
    sofa, chair = s["pieces"]
    r, g, b = (int(sofa["colour"][i:i + 2], 16) for i in (1, 3, 5))
    assert abs(r - 150) < 12 and abs(g - 60) < 12 and abs(b - 40) < 12
    from app.ai import styles
    from app.services import mappers
    muji = {p.furniture_type: p.hex_code
            for p in reversed(styles.style_picks("muji", [], mappers.colour_from_row(WALL), None))}
    assert chair["colour"] == muji["chair"].upper()
    asyncio.run(room_service.room_scene(analysis_id=rid, layout=layout, db=Db()))
    assert Db.downloads == 1                                        # the photo is read once


def test_without_any_room_colour_new_pieces_keep_the_plain_colour(monkeypatch):
    async def get_analysis(db, analysis_id):
        return {"selected_style": "nordic", "dominant_colours": [], "wall_colour": None, "floor_colour": None}

    monkeypatch.setattr(room_service.repository, "get_analysis", get_analysis)
    layout = ApiPlan(room_length_m=4.0, room_width_m=3.5, items=[
        ApiItem(furniture_type="chair", x_m=3.0, y_m=2.5, width_m=0.5, depth_m=0.5, status="suggested")])
    s = asyncio.run(room_service.room_scene(analysis_id=uuid4(), layout=layout, db=None))
    assert s["pieces"][0]["colour"] == DEFAULT_COLOUR["chair"]


def test_a_plan_made_again_gets_the_colours_of_the_set_in_use():
    plan = LayoutPlan(4.0, 3.5, [
        LayoutItem("sofa", 0, 0, 2.1, 0.9, "existing", photo_id="7"),
        LayoutItem("chair", 3, 2, 0.5, 0.5, "existing"),
        LayoutItem("rug", 1, 1, 2, 1.4, "suggested"),
        LayoutItem("lamp", 0, 3, 0.4, 0.4, "suggested", colour_hex="#010203"),   # the user's own: kept
    ])
    sets = {"active": "b", "sets": [
        {"id": "a", "colours": {"7": "#FFFFFF"}},
        {"id": "b", "colours": {"7": "#112233"}, "by_type": {"chair": "#445566"},
         "style_colours": {"rug": "#778899", "lamp": "#AAAAAA"}},
    ]}
    out = room_service.apply_active_colour_set(plan, sets)
    assert [i.colour_hex for i in out.items] == ["#112233", "#445566", "#778899", "#010203"]
    assert room_service.apply_active_colour_set(plan, {"active": None, "sets": sets["sets"]}) == plan
    assert room_service.apply_active_colour_set(plan, None) == plan
    assert room_service.apply_active_colour_set(plan, {"active": "b", "sets": "broken"}) == plan


def test_piece_colours_give_the_app_the_same_colours_as_the_3d_view(monkeypatch):
    """v1.29: the 2D plan and the report colour every piece as the 3D view does."""
    photo = Image.new("RGB", (400, 300), (230, 230, 230))
    photo.paste((40, 70, 140), (100, 100, 300, 250))
    buf = io.BytesIO()
    photo.save(buf, format="JPEG", quality=95)

    async def get_analysis(db, analysis_id):
        return {"image_path": "p.jpg", "selected_style": "nordic", "dominant_colours": [],
                "wall_colour": WALL, "floor_colour": None,
                "detected_furniture": [{"id": 9, "class_name": "sofa", "bbox_x": 100, "bbox_y": 100,
                                        "bbox_width": 200, "bbox_height": 150, "confidence_score": 0.9}]}

    class Db:
        async def download(self, path):
            return buf.getvalue()

    monkeypatch.setattr(room_service.repository, "get_analysis", get_analysis)
    rid = uuid4()
    colours = asyncio.run(room_service.piece_colours(analysis_id=rid, db=Db()))
    layout = ApiPlan(room_length_m=4.0, room_width_m=3.5, items=[
        ApiItem(furniture_type="sofa", x_m=1.0, y_m=0.0, width_m=2.0, depth_m=0.9, status="existing", photo_id="9"),
        ApiItem(furniture_type="chair", x_m=3.0, y_m=2.5, width_m=0.5, depth_m=0.5, status="suggested"),
        ApiItem(furniture_type="lamp", x_m=0.1, y_m=2.5, width_m=0.4, depth_m=0.4, status="existing")])
    scene = asyncio.run(room_service.room_scene(analysis_id=rid, layout=layout, db=Db()))
    sofa, chair, lamp = scene["pieces"]
    assert colours.photo["9"] == sofa["colour"]                     # photo piece: its own colour
    assert colours.style["chair"] == chair["colour"]                # new piece: the style's
    assert colours.defaults["lamp"] == lamp["colour"]               # neither: the type's default
    assert colours.fallback == room_scene.FALLBACK_COLOUR

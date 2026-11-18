"""Can the app tell a room photo from something else? (used to refuse a silly extra-wall photo)

Room photos: the test sets (COCO rooms, Open Images homes, the owner's photos).
Not rooms: COCO val2017 photos with no furniture or appliance at all (streets, animals, food,
sport), downloaded into eval/cache/notroom (git-ignored).

    cd backend
    .venv\\Scripts\\python eval/room_check_eval.py
"""

import io
import json
import sys
import zipfile
from pathlib import Path

import httpx
import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from app.ai.furniture_detection import FurnitureDetector  # noqa: E402

CACHE = ROOT / "eval" / "cache"
NOT_ROOM = CACHE / "notroom"
INDOOR = {"chair", "couch", "bed", "dining table", "toilet", "tv", "potted plant", "refrigerator", "oven", "sink",
          "microwave", "book", "clock", "vase", "laptop", "keyboard", "remote", "toaster", "hair drier",
          "teddy bear", "cup", "bottle", "wine glass", "bowl", "cell phone", "mouse", "scissors", "toothbrush"}
COUNT = 80


def prepare() -> list[Path]:
    NOT_ROOM.mkdir(parents=True, exist_ok=True)
    have = sorted(NOT_ROOM.glob("*.jpg"))
    if len(have) >= COUNT:
        return have[:COUNT]
    with zipfile.ZipFile(CACHE / "annotations.zip") as z:
        data = json.loads(z.read("annotations/instances_val2017.json"))
    cats = {c["id"]: c["name"] for c in data["categories"]}
    per_image: dict[int, set[str]] = {}
    for a in data["annotations"]:
        per_image.setdefault(a["image_id"], set()).add(cats[a["category_id"]])
    images = {i["id"]: i for i in data["images"]}
    picked = [i for i, names in sorted(per_image.items()) if not names & INDOOR][: COUNT * 3: 3]
    for image_id in picked[:COUNT]:
        target = NOT_ROOM / images[image_id]["file_name"]
        if not target.exists():
            target.write_bytes(httpx.get(images[image_id]["coco_url"], timeout=60).content)
    return sorted(NOT_ROOM.glob("*.jpg"))[:COUNT]


def rooms() -> list[Path]:
    out = []
    for name in ("testset", "testset_oi", "testset_mine"):
        folder = ROOT / "eval" / name
        if (folder / "labels.json").exists():
            out += [folder / "images" / i["file"] for i in json.loads((folder / "labels.json").read_text("utf-8"))
                    if (folder / "images" / i["file"]).exists()]
    return out


def score(detector: FurnitureDetector, path: Path) -> tuple[float, int]:
    with Image.open(path) as im:
        dets, surface = detector.detect_scene(im.convert("RGB"))
    return surface, len(dets)


def main() -> None:
    detector = FurnitureDetector(str(ROOT / "models" / "yolo_world_furniture.onnx"))
    room_scores = [score(detector, p) for p in rooms()]
    other_scores = [score(detector, p) for p in prepare()]
    print(f"{len(room_scores)} room photos, {len(other_scores)} other photos")
    print("surface score percentiles (5/25/50/75/95)")
    print("  rooms :", np.percentile([s for s, _ in room_scores], [5, 25, 50, 75, 95]).round(2))
    print("  others:", np.percentile([s for s, _ in other_scores], [5, 25, 50, 75, 95]).round(2))
    print("| bar | rooms accepted | other photos refused |")
    print("|---|---|---|")
    for bar in (0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5):
        ok = sum(s >= bar for s, _ in room_scores) / len(room_scores)
        refused = sum(s < bar for s, _ in other_scores) / len(other_scores)
        print(f"| {bar} | {ok:.0%} | {refused:.0%} |")


if __name__ == "__main__":
    main()

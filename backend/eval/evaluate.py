"""Measure how accurate FurniSmart's detection and room-type guess really are.

Three test sets, none labelled by the model, so the numbers are an honest outside check:

  coco  COCO val2017. People drew the boxes and wrote captions that say what room it is
        (used for the room-type score). Only 7 furniture classes are labelled.
  oi    Open Images V7 validation + test. People drew the boxes and checked which objects
        are (and are not) in each photo. Adds lamp, desk, bookshelf, cabinet/wardrobe,
        bedside table, coffee table, curtain, mirror, rug, door and window.
  mine  The project owner's own photos, labelled by hand: which objects are in each photo
        (no boxes) and what room it is.

    python eval/evaluate.py prepare                 # COCO (250 MB annotations, once)
    python eval/evaluate.py prepare-oi [--max 300]  # Open Images (~170 MB of CSVs, once)
    python eval/evaluate.py run [--reuse]           # detect, score, write eval/REPORT.md

Photos are not committed (see .gitignore); the prepare steps fetch them again. The `mine`
photos are private: put them in eval/testset_mine/images/ by hand.
"""

import argparse
import csv
import io
import json
import re
import sys
import zipfile
from collections import Counter, defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import httpx
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT))

CACHE = HERE / "cache"
SETS = {"coco": HERE / "testset", "oi": HERE / "testset_oi", "mine": HERE / "testset_mine"}
REPORT = HERE / "REPORT.md"
ANNOTATIONS_URL = "http://images.cocodataset.org/annotations/annotations_trainval2017.zip"

MIN_GT_AREA = 0.015     # boxes under 1.5% of the photo are too small to matter for a room plan
IOU_MATCH = 0.5
SHIP_BAR = 0.25

# Our class -> the class it is scored as. COCO's and Open Images' "chair" include armchairs;
# a built-in cupboard, a chest of drawers and a wardrobe are all one "storage" class there.
SCORED_AS = {"armchair": "chair", "cabinet": "storage", "wardrobe": "storage"}


def scored(cls: str) -> str:
    return SCORED_AS.get(cls, cls)


# --------------------------------------------------------------------------- COCO

COCO_TO_OURS = {"couch": "sofa", "bed": "bed", "chair": "chair", "dining table": "dining table",
                "tv": "tv", "refrigerator": "refrigerator", "potted plant": "potted plant"}
ROOM_WORDS = {
    "bedroom": r"\bbed ?room\b",
    "living_room": r"\bliving ?room\b",
    "kitchen": r"\bkitchen\b",
    "dining_room": r"\bdining ?room\b",
    "study": r"\b(office|study)\b",
}


def prepare_coco(per_type: int) -> None:
    out = SETS["coco"]
    CACHE.mkdir(exist_ok=True)
    (out / "images").mkdir(parents=True, exist_ok=True)
    archive = CACHE / "annotations.zip"
    if not archive.exists():
        print("downloading COCO annotations (250 MB, once) ...")
        with httpx.stream("GET", ANNOTATIONS_URL, follow_redirects=True, timeout=300) as r, archive.open("wb") as f:
            for chunk in r.iter_bytes():
                f.write(chunk)
    with zipfile.ZipFile(archive) as z:
        inst = json.loads(z.read("annotations/instances_val2017.json"))
        caps = json.loads(z.read("annotations/captions_val2017.json"))

    texts: dict[int, list[str]] = defaultdict(list)
    for c in caps["annotations"]:
        texts[c["image_id"]].append(c["caption"].lower())
    cat_name = {c["id"]: c["name"] for c in inst["categories"]}
    images = {i["id"]: i for i in inst["images"]}
    boxes: dict[int, list[dict]] = defaultdict(list)
    for a in inst["annotations"]:
        name = cat_name[a["category_id"]]
        if name in COCO_TO_OURS and not a.get("iscrowd"):
            boxes[a["image_id"]].append({"class": COCO_TO_OURS[name], "bbox": a["bbox"]})

    chosen: dict[str, list[int]] = defaultdict(list)
    for image_id in sorted(texts):
        kinds = {k for k, rx in ROOM_WORDS.items() if sum(bool(re.search(rx, t)) for t in texts[image_id]) >= 2}
        if len(kinds) == 1:
            kind = kinds.pop()
            if len(chosen[kind]) < per_type:
                chosen[kind].append(image_id)

    labels = []
    with httpx.Client(timeout=60, follow_redirects=True) as client:
        for kind, ids in chosen.items():
            for image_id in ids:
                info = images[image_id]
                path = out / "images" / info["file_name"]
                if not path.exists():
                    path.write_bytes(client.get(info["coco_url"]).content)
                labels.append({"file": info["file_name"], "width": info["width"], "height": info["height"],
                               "room_type": kind, "caption": texts[image_id][0],
                               "source": info["flickr_url"], "furniture": boxes.get(image_id, []),
                               "evaluated": sorted(set(COCO_TO_OURS.values()))})
    (out / "labels.json").write_text(json.dumps(labels, indent=1), "utf-8")
    print(f"{len(labels)} photos:", {k: len(v) for k, v in chosen.items()})


# --------------------------------------------------------------------------- Open Images

OI_BASE = "https://storage.googleapis.com/openimages/"
OI_FILES = {
    "classes": "v7/oidv7-class-descriptions.csv",
    "validation-bbox": "v5/validation-annotations-bbox.csv",
    "validation-labels": "v7/oidv7-val-annotations-human-imagelabels.csv",
    "validation-images": "2018_04/validation/validation-images-with-rotation.csv",
    "test-bbox": "v5/test-annotations-bbox.csv",
    "test-labels": "v7/oidv7-test-annotations-human-imagelabels.csv",
    "test-images": "2018_04/test/test-images-with-rotation.csv",
}
OI_IMAGE_URL = "https://open-images-dataset.s3.amazonaws.com/{split}/{id}.jpg"

# Open Images class -> the class we score it as.
OI_TO_OURS = {
    "Couch": "sofa", "Studio couch": "sofa", "Sofa bed": "sofa", "Bed": "bed", "Chair": "chair",
    "Coffee table": "coffee table", "Kitchen & dining room table": "dining table", "Desk": "desk",
    "Television": "tv", "Refrigerator": "refrigerator", "Bookcase": "bookshelf",
    "Cabinetry": "storage", "Cupboard": "storage", "Chest of drawers": "storage", "Wardrobe": "storage",
    "Closet": "storage", "Nightstand": "side table", "Lamp": "lamp", "Houseplant": "potted plant",
    "Flowerpot": "potted plant", "Curtain": "curtain", "Mirror": "mirror", "Ottoman": "ottoman",
    "Carpet": "rug", "Rug": "rug", "Window": "window", "Door": "door",
}
# Boxes of these say "something like X is here" without being exactly our class: a detection
# on one is neither right nor wrong (a "Table" may be a coffee table or a desk).
OI_NEUTRAL = {"Table": ("coffee table", "dining table", "desk", "side table"), "Shelf": ("bookshelf", "storage"),
              "Stool": ("ottoman", "chair"), "Window blind": ("curtain", "window"), "Bench": ("sofa",),
              "Drawer": ("storage", "side table"), "Furniture": tuple(set(OI_TO_OURS.values()))}
OI_ANCHORS = {"sofa", "bed", "coffee table", "dining table", "desk", "tv", "bookshelf", "storage", "side table",
              "refrigerator"}
OI_MAX_SIDE = 1280


def _oi_file(key: str) -> Path:
    path = CACHE / "oi" / Path(OI_FILES[key]).name
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        print("downloading", path.name, "...")
        with httpx.stream("GET", OI_BASE + OI_FILES[key], timeout=600) as r, path.open("wb") as f:
            for chunk in r.iter_bytes():
                f.write(chunk)
    return path


def prepare_oi(limit: int) -> None:
    out = SETS["oi"]
    (out / "images").mkdir(parents=True, exist_ok=True)
    name = {r[0]: r[1] for r in csv.reader(_oi_file("classes").open(encoding="utf-8"))}
    wanted = set(OI_TO_OURS) | set(OI_NEUTRAL)

    picked: list[dict] = []
    for split in ("validation", "test"):
        boxes: dict[str, list[dict]] = defaultdict(list)
        neutral: dict[str, list[dict]] = defaultdict(list)
        for r in csv.DictReader(_oi_file(f"{split}-bbox").open(encoding="utf-8")):
            n = name.get(r["LabelName"])
            if n not in wanted:
                continue
            box = [float(r["XMin"]), float(r["YMin"]), float(r["XMax"]) - float(r["XMin"]),
                   float(r["YMax"]) - float(r["YMin"])]   # fractions of the photo for now
            if n in OI_TO_OURS:
                boxes[r["ImageID"]].append({"class": OI_TO_OURS[n], "bbox": box, "group": r["IsGroupOf"] == "1"})
            else:
                neutral[r["ImageID"]].append({"classes": list(OI_NEUTRAL[n]), "bbox": box})

        def homely(b: list[dict]) -> bool:
            kinds = Counter(x["class"] for x in b)
            # Restaurants, cafes and offices are not what the app is for: many chairs or tables.
            return (bool(set(kinds) & OI_ANCHORS) and len(kinds) >= 3 and kinds["chair"] <= 6
                    and kinds["dining table"] <= 2 and not any(x["group"] and x["class"] == "chair" for x in b))

        candidates = sorted(i for i, b in boxes.items() if homely(b))
        keep = set(candidates)
        # Which of our classes did people check in each photo (present or absent)?
        verdicts: dict[str, dict[str, list[bool]]] = defaultdict(lambda: defaultdict(list))
        for r in csv.DictReader(_oi_file(f"{split}-labels").open(encoding="utf-8")):
            if r["ImageID"] in keep and (n := name.get(r["LabelName"])) in OI_TO_OURS:
                verdicts[r["ImageID"]][OI_TO_OURS[n]].append(r["Confidence"] == "1")
        rotation = {r["ImageID"]: r["Rotation"] for r in csv.DictReader(_oi_file(f"{split}-images").open(encoding="utf-8"))
                    if r["ImageID"] in keep}
        for image_id in candidates:
            if rotation.get(image_id, "") not in ("", "0", "0.0"):
                continue   # photos stored sideways: skip rather than guess
            # A class is scored only where people checked it (said it is there or not there) or boxed it.
            evaluated = sorted({c for c, v in verdicts[image_id].items() if v}
                               | {b["class"] for b in boxes[image_id]})
            picked.append({"id": image_id, "split": split, "boxes": boxes[image_id],
                           "neutral": neutral.get(image_id, []), "evaluated": evaluated})

    picked = picked[:limit]

    def fetch(item: dict) -> dict | None:
        file = f"{item['id']}.jpg"
        path = out / "images" / file
        try:
            if not path.exists():
                data = httpx.get(OI_IMAGE_URL.format(split=item["split"], id=item["id"]), timeout=60).content
                img = Image.open(io.BytesIO(data)).convert("RGB")
                img.thumbnail((OI_MAX_SIDE, OI_MAX_SIDE), Image.Resampling.LANCZOS)
                img.save(path, quality=92)
            with Image.open(path) as img:
                w, h = img.size
        except (httpx.HTTPError, OSError):
            return None

        def px(b: list[float]) -> list[float]:
            return [round(b[0] * w, 1), round(b[1] * h, 1), round(b[2] * w, 1), round(b[3] * h, 1)]

        return {"file": file, "width": w, "height": h, "room_type": None,
                "source": f"Open Images V7 {item['split']} {item['id']} (CC BY 2.0)",
                "furniture": [{"class": b["class"], "bbox": px(b["bbox"]), "group": b["group"]} for b in item["boxes"]],
                "neutral": [{"classes": n["classes"], "bbox": px(n["bbox"])} for n in item["neutral"]],
                "evaluated": item["evaluated"]}

    with ThreadPoolExecutor(8) as pool:
        labels = [x for x in pool.map(fetch, picked) if x]
    (out / "labels.json").write_text(json.dumps(labels, indent=1), "utf-8")
    print(f"{len(labels)} Open Images photos")


# --------------------------------------------------------------------------- scoring

def _iou(a: list[float], b: list[float]) -> float:
    ax2, ay2, bx2, by2 = a[0] + a[2], a[1] + a[3], b[0] + b[2], b[1] + b[3]
    iw, ih = min(ax2, bx2) - max(a[0], b[0]), min(ay2, by2) - max(a[1], b[1])
    inter = max(iw, 0) * max(ih, 0)
    union = a[2] * a[3] + b[2] * b[3] - inter
    return inter / union if union else 0.0


def _inside(d: list[float], g: list[float]) -> float:
    """Share of detection `d` that lies inside box `g` (for "group of" boxes)."""
    iw = min(d[0] + d[2], g[0] + g[2]) - max(d[0], g[0])
    ih = min(d[1] + d[3], g[1] + g[3]) - max(d[1], g[1])
    return max(iw, 0) * max(ih, 0) / (d[2] * d[3] or 1)


def _kept(preds: list[dict], threshold: float, class_bars: dict[str, float]) -> list[dict]:
    """Detections the app would show: each class's own bar, else `threshold`."""
    return [d for d in preds if d["confidence"] >= class_bars.get(d["class"], threshold)]


def score_detections(labels: list[dict], preds: dict[str, list[dict]], threshold: float,
                     class_bars: dict[str, float] | None = None, by_confidence: Counter | None = None
                     ) -> dict[str, Counter]:
    """Per class: true positives, false positives, false negatives at one confidence bar.

    `class_bars` are the app's per-class bars (classes not in it use `threshold`).
    Only classes in a photo's "evaluated" list are scored there. `by_confidence`, when given,
    collects (bucket, "tp"/"fp") counts to show how reliable low-confidence detections are."""
    class_bars = class_bars or {}
    tally: dict[str, Counter] = defaultdict(Counter)
    for item in labels:
        area = item["width"] * item["height"]
        evaluated = set(item.get("evaluated") or COCO_TO_OURS.values())
        gt = [g for g in item["furniture"] if not g.get("group")]
        groups = [g for g in item["furniture"] if g.get("group")]
        big = [g for g in gt if g["bbox"][2] * g["bbox"][3] >= MIN_GT_AREA * area]
        small = [g for g in gt if g not in big]
        dets = [d for d in _kept(preds.get(item["file"], []), threshold, class_bars) if scored(d["class"]) in evaluated]
        used: set[int] = set()
        for d in sorted(dets, key=lambda d: -d["confidence"]):
            cls = scored(d["class"])
            best, best_iou = None, IOU_MATCH
            for i, g in enumerate(big):
                if i not in used and g["class"] == cls and (v := _iou(d["bbox"], g["bbox"])) >= best_iou:
                    best, best_iou = i, v
            if best is not None:
                used.add(best)
                outcome = "tp"
            elif (any(g["class"] == cls and _iou(d["bbox"], g["bbox"]) >= IOU_MATCH for g in small)
                  or any(g["class"] == cls and _inside(d["bbox"], g["bbox"]) >= 0.7 for g in groups)
                  or any(cls in n["classes"] and _iou(d["bbox"], n["bbox"]) >= IOU_MATCH
                         for n in item.get("neutral", []))):
                continue   # a tiny, grouped or loosely named object: neither right nor wrong
            else:
                outcome = "fp"
            tally[cls][outcome] += 1
            if by_confidence is not None:
                by_confidence[(_bucket(d["confidence"]), outcome)] += 1
        for i, g in enumerate(big):
            if i not in used:
                tally[g["class"]]["fn"] += 1
    return tally


def score_presence(labels: list[dict], preds: dict[str, list[dict]], threshold: float,
                   class_bars: dict[str, float]) -> dict[str, Counter]:
    """For photos labelled without boxes: is each object found at least once, and is
    anything reported that is not there?"""
    tally: dict[str, Counter] = defaultdict(Counter)
    for item in labels:
        present, maybe = set(item["present"]), set(item.get("maybe", []))
        found = {scored(d["class"]) for d in _kept(preds.get(item["file"], []), threshold, class_bars)}
        for cls in present:
            tally[cls]["tp" if cls in found else "fn"] += 1
        for cls in found - present - maybe:
            tally[cls]["fp"] += 1
    return tally


CONF_BUCKETS = [(0.25, 0.35), (0.35, 0.45), (0.45, 0.60), (0.60, 1.01)]


def _bucket(c: float) -> str:
    for lo, hi in CONF_BUCKETS:
        if lo <= c < hi:
            return f"{lo:.2f}-{min(hi, 1):.2f}"
    return "below"


def prf(t: Counter | dict) -> tuple[float, float, float]:
    tp, fp, fn = t.get("tp", 0), t.get("fp", 0), t.get("fn", 0)
    p = tp / (tp + fp) if tp + fp else 0.0
    r = tp / (tp + fn) if tp + fn else 0.0
    return p, r, (2 * p * r / (p + r) if p + r else 0.0)


def _table(tally: dict[str, Counter], header: str = "real objects") -> list[str]:
    lines = [f"| class | {header} | found | wrong | missed | precision | recall | F1 |",
             "|---|---|---|---|---|---|---|---|"]
    total: Counter = Counter()
    for cls in sorted(tally):
        t = tally[cls]
        total.update(t)
        p, r, f = prf(t)
        lines.append(f"| {cls} | {t['tp'] + t['fn']} | {t['tp']} | {t['fp']} | {t['fn']} | "
                     f"{p:.0%} | {r:.0%} | {f:.2f} |")
    p, r, f = prf(total)
    lines.append(f"| **all** | {total['tp'] + total['fn']} | {total['tp']} | {total['fp']} | {total['fn']} | "
                 f"**{p:.0%}** | **{r:.0%}** | **{f:.2f}** |")
    return lines


# --------------------------------------------------------------------------- run

def _detect(name: str, labels: list[dict], reuse: bool) -> dict[str, list[dict]]:
    from app.ai.furniture_detection import FurnitureDetector

    path = SETS[name] / "predictions.json"
    if reuse and path.exists():   # only the scoring rules changed: skip the slow detection
        return json.loads(path.read_text("utf-8"))
    detector = FurnitureDetector(str(ROOT / "models" / "yolo_world_furniture.onnx"), confidence_threshold=0.10)
    detector.class_bars = {}   # detect with no per-class bars: scoring applies the shipped ones, the sweep does not
    preds = {}
    for n, item in enumerate(labels, 1):
        with Image.open(SETS[name] / "images" / item["file"]) as img:
            dets = detector.detect(img.convert("RGB"))
        preds[item["file"]] = [{"class": d.class_name, "confidence": d.confidence_score,
                                "bbox": [d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height],
                                "alt": d.alt_class_name, "alt_confidence": d.alt_confidence} for d in dets]
        print(f"\r{name} {n}/{len(labels)}", end="")
    print()
    path.write_text(json.dumps(preds), "utf-8")
    return preds


def _room_type_section(sets: dict[str, tuple[list[dict], dict]], bars: dict[str, float]) -> list[str]:
    from app.ai.furniture_classes import FURNITURE
    from app.ai.room_type import infer_room_type

    lines: list[str] = []
    for name, (labels, preds) in sets.items():
        rows = [i for i in labels if i.get("room_type")]
        if not rows:
            continue
        right, confusion = 0, Counter()
        for item in rows:
            names = [d["class"] for d in _kept(preds[item["file"]], 0.0, bars) if d["class"] in FURNITURE]
            guess = infer_room_type(names).room_type
            confusion[(item["room_type"], guess)] += 1
            right += guess == item["room_type"]
        kinds = sorted({i["room_type"] for i in rows})
        baseline = max(Counter(i["room_type"] for i in rows).values()) / len(rows)
        lines += [f"### {name}", "",
                  f"Correct: {right}/{len(rows)} = {right / len(rows):.0%} "
                  f"(always answering the most common type would score {baseline:.0%}).", "",
                  "| truth \\ guess | " + " | ".join(kinds + ["other"]) + " |", "|---|" + "---|" * (len(kinds) + 1)]
        for k in kinds:
            lines.append(f"| {k} | " + " | ".join(str(confusion[(k, g)]) for g in kinds + ["other"]) + " |")
        lines.append("")
    return lines


def as_shipped(preds: dict[str, list[dict]], bars: dict[str, float]) -> dict[str, list[dict]]:
    """What the app keeps: its confidence bars, then the scene rules."""
    from app.ai.furniture_detection import Detection
    from app.ai.scene_rules import apply_scene_rules

    out = {}
    for file, dets in preds.items():
        kept = [Detection(d["class"], *d["bbox"], d["confidence"], d.get("alt"), d.get("alt_confidence"))
                for d in _kept(dets, SHIP_BAR, bars)]
        out[file] = [{"class": d.class_name, "confidence": d.confidence_score,
                      "bbox": [d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height],
                      "alt": d.alt_class_name, "alt_confidence": d.alt_confidence}
                     for d in apply_scene_rules(kept)]
    return out


def _ask_section(box_sets: dict[str, tuple[list[dict], dict]]) -> list[str]:
    """How well "please check this item" targets the wrong detections (app/services/mappers.py)."""
    from app.services.mappers import CLOSE_RUNNER_UP, UNSURE_BELOW, needs_check

    right = wrong = right_asked = wrong_asked = runner_up_fixes = 0
    for labels, preds in box_sets.values():
        for item in labels:
            evaluated = set(item.get("evaluated") or COCO_TO_OURS.values())
            truth = [g for g in item["furniture"] if not g.get("group")]
            for d in preds[item["file"]]:
                if scored(d["class"]) not in evaluated:
                    continue
                best = max(truth, key=lambda g: _iou(d["bbox"], g["bbox"]), default=None)
                hit = best is not None and _iou(d["bbox"], best["bbox"]) >= IOU_MATCH
                ok = hit and best["class"] == scored(d["class"])
                asked = needs_check({"confidence_score": d["confidence"], "alt_confidence": d.get("alt_confidence")})
                if ok:
                    right, right_asked = right + 1, right_asked + asked
                else:
                    wrong, wrong_asked = wrong + 1, wrong_asked + asked
                    runner_up_fixes += bool(asked and hit and d.get("alt") and scored(d["alt"]) == best["class"])
    photos = sum(len(labels) for labels, _ in box_sets.values())
    return ["## Asking the user to check unsure items", "",
            f"An item is shown as \"please check\" when its confidence is under {UNSURE_BELOW}, or the detector's "
            f"second choice for the same box scores at least {CLOSE_RUNNER_UP:.0%} of its first choice.", "",
            "| | count |", "|---|---|",
            f"| wrong detections that get asked about | {wrong_asked}/{wrong} = {wrong_asked / max(wrong, 1):.0%} |",
            f"| right detections that get asked about (one extra tap) | {right_asked}/{right} = "
            f"{right_asked / max(right, 1):.0%} |",
            f"| questions per photo | {(wrong_asked + right_asked) / max(photos, 1):.1f} |",
            f"| wrong type where the offered second choice is the right one | {runner_up_fixes} |", ""]


def run(reuse: bool = False) -> None:
    from app.ai.furniture_detection import CLASS_MIN_CONFIDENCE as BARS

    sets: dict[str, tuple[list[dict], dict]] = {}
    for name, folder in SETS.items():
        if (folder / "labels.json").exists() and (folder / "images").exists():
            labels = json.loads((folder / "labels.json").read_text("utf-8"))
            labels = [i for i in labels if (folder / "images" / i["file"]).exists()]
            if labels:
                sets[name] = (labels, _detect(name, labels, reuse))

    raw = sets   # every detection down to 0.10, for the bar sweep
    sets = {n: (labels, as_shipped(preds, BARS)) for n, (labels, preds) in sets.items()}

    lines = ["# FurniSmart accuracy report", "",
             f"Match rule: IoU >= {IOU_MATCH}; objects smaller than {MIN_GT_AREA:.1%} of the photo are ignored. "
             f"Scored exactly as the app ships: confidence bar {SHIP_BAR}, the app's own bars {BARS}, "
             "then the scene rules (app/ai/scene_rules.py). "
             "Cabinet and wardrobe are scored together as \"storage\"; armchair counts as chair.", ""]
    box_sets = {n: s for n, s in sets.items() if n != "mine"}
    combined: dict[str, Counter] = defaultdict(Counter)
    by_conf: Counter = Counter()
    for name, (labels, preds) in box_sets.items():
        tally = score_detections(labels, preds, 0.0, {}, by_conf)
        for c, t in tally.items():
            combined[c].update(t)
        what = {"coco": "COCO val2017 (7 classes labelled)",
                "oi": "Open Images V7 validation + test (people checked which objects are in each photo)"}[name]
        lines += [f"## Detection: {what} - {len(labels)} photos", "", *_table(tally), ""]
    if len(box_sets) > 1:
        lines += [f"## Detection: both sets together - {sum(len(s[0]) for s in box_sets.values())} photos", "",
                  *_table(combined), ""]

    if box_sets:
        lines += ["## How reliable is a detection, by its confidence", "",
                  "Share of detections that were right, in each confidence band (both box sets). "
                  "The app asks the user to confirm items below the band where this drops.", "",
                  "| confidence | right | wrong | right share |", "|---|---|---|---|"]
        for lo, hi in CONF_BUCKETS:
            key = f"{lo:.2f}-{min(hi, 1):.2f}"
            tp, fp = by_conf[(key, "tp")], by_conf[(key, "fp")]
            lines.append(f"| {key} | {tp} | {fp} | {tp / (tp + fp):.0%} |" if tp + fp else f"| {key} | 0 | 0 | - |")
        lines.append("")

        lines += ["## Which confidence bar is best for each class", "",
                  "Best F1 over bars 0.10 to 0.60 on both box sets (a tuning hint).", "",
                  "| class | F1 as shipped | best bar | best F1 |", "|---|---|---|---|"]
        sweep = {}
        for b in np.arange(0.10, 0.61, 0.05):
            merged: dict[str, Counter] = defaultdict(Counter)
            for name in box_sets:
                labels, preds = raw[name]
                for c, t in score_detections(labels, preds, float(b)).items():
                    merged[c].update(t)
            sweep[float(b)] = merged
        for cls in sorted(combined):
            bar, best = max(((b, prf(s[cls])[2]) for b, s in sweep.items()), key=lambda x: (x[1], -x[0]))
            lines.append(f"| {cls} | {prf(combined[cls])[2]:.2f} | {bar:.2f} | {best:.2f} |")
        lines.append("")
        lines += _ask_section(box_sets)

    if "mine" in sets:
        labels, preds = sets["mine"]
        lines += [f"## Detection: the owner's own photos - {len(labels)} photos", "",
                  "Labelled by hand without boxes: an object counts as found if the app reports it at least once.",
                  "", *_table(score_presence(labels, preds, 0.0, {}), "photos with it"), ""]
        lines += ["| photo | truth | the app found |", "|---|---|---|"]
        for item in labels:
            found = sorted({scored(d["class"]) for d in preds[item["file"]]})
            lines.append(f"| {item['file']} | {', '.join(sorted(item['present'])) or '(empty room)'} | "
                         f"{', '.join(found) or '(nothing)'} |")
        lines.append("")

    lines += ["## Room type guess", "", "Rows = the truth (COCO: the human captions), columns = the app's guess.", "",
              *_room_type_section(sets, {})]
    REPORT.write_text("\n".join(lines) + "\n", "utf-8")
    print("\n".join(lines))


def _split(labels: list[dict]) -> tuple[list[dict], list[dict]]:
    """Open Images: (validation photos for tuning, test photos for checking)."""
    return ([i for i in labels if " validation " in i["source"]], [i for i in labels if " test " in i["source"]])


def tune() -> None:
    """Pick each class's confidence bar on tuning photos, then check it on unseen photos.

    Tuning: COCO + Open Images validation. Checking: Open Images test, never used to choose.
    A class keeps the default bar unless another bar is clearly better (F1 +0.02 on tuning)."""
    from app.ai.furniture_detection import CLASS_MIN_CONFIDENCE as SHIPPED

    sets = {n: json.loads((SETS[n] / "labels.json").read_text("utf-8")) for n in ("coco", "oi")}
    preds = {**json.loads((SETS["coco"] / "predictions.json").read_text("utf-8")),
             **json.loads((SETS["oi"] / "predictions.json").read_text("utf-8"))}
    oi_tune, oi_check = _split(sets["oi"])
    tune_set = sets["coco"] + oi_tune
    bars_to_try = [round(float(b), 2) for b in np.arange(0.10, 0.61, 0.05)]
    sweep = {b: score_detections(tune_set, preds, b) for b in bars_to_try}
    default = sweep[SHIP_BAR]
    chosen: dict[str, float] = {}
    for cls in sorted(set().union(*sweep.values())):
        bar, best = max(((b, prf(s[cls])[2]) for b, s in sweep.items()), key=lambda x: (round(x[1], 3), -abs(x[0] - SHIP_BAR)))
        if best >= prf(default[cls])[2] + 0.02:
            chosen[cls] = bar
    # Scored classes back to the app's class names.
    from app.ai.furniture_classes import CLASS_NAMES
    app_bars = {}
    for cls, bar in chosen.items():
        for name in [k for k, v in SCORED_AS.items() if v == cls] + ([cls] if cls in CLASS_NAMES else []):
            app_bars[name] = bar
    print("tuned bars:", app_bars)
    before = score_detections(oi_check, preds, SHIP_BAR, SHIPPED)
    after = score_detections(oi_check, preds, SHIP_BAR, app_bars)
    print(f"checked on {len(oi_check)} unseen Open Images test photos")
    for title, tally in (("shipped", before), ("tuned", after)):
        print(title)
        for line in _table(tally):
            print(line)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("prepare")
    p.add_argument("--per-type", type=int, default=12)
    o = sub.add_parser("prepare-oi")
    o.add_argument("--max", type=int, default=300)
    r = sub.add_parser("run")
    r.add_argument("--reuse", action="store_true", help="score the saved predictions instead of detecting again")
    sub.add_parser("tune")
    args = ap.parse_args()
    if args.cmd == "prepare":
        prepare_coco(args.per_type)
    elif args.cmd == "prepare-oi":
        prepare_oi(args.max)
    elif args.cmd == "tune":
        tune()
    else:
        run(args.reuse)

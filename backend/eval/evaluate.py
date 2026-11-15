"""Measure how accurate FurniSmart's detection and room-type guess really are.

The test set is built from COCO val2017: real photos whose furniture boxes were drawn by
people, and whose captions (written by people) say what kind of room it is. Nothing here
is labelled by the model, so the numbers are an honest outside check.

    python eval/evaluate.py prepare [--per-type 12]   # download annotations + photos (once)
    python eval/evaluate.py run                       # detect, score, write eval/REPORT.md

Photos are not committed (see .gitignore); `prepare` fetches them again.
"""

import argparse
import json
import re
import sys
import zipfile
from collections import Counter, defaultdict
from pathlib import Path

import httpx
import numpy as np
from PIL import Image

HERE = Path(__file__).parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT))

CACHE = HERE / "cache"
SET_DIR = HERE / "testset"
IMAGES = SET_DIR / "images"
LABELS = SET_DIR / "labels.json"
PREDICTIONS = SET_DIR / "predictions.json"
REPORT = HERE / "REPORT.md"
ANNOTATIONS_URL = "http://images.cocodataset.org/annotations/annotations_trainval2017.zip"

# COCO category -> our class. COCO's "chair" includes armchairs, so we count both as chair.
COCO_TO_OURS = {"couch": "sofa", "bed": "bed", "chair": "chair", "dining table": "dining table",
                "tv": "tv", "refrigerator": "refrigerator", "potted plant": "potted plant"}
OURS_ALIAS = {"armchair": "chair"}
EVALUATED = sorted(set(COCO_TO_OURS.values()))
MIN_GT_AREA = 0.015     # boxes under 1.5% of the photo are too small to matter for a room plan
IOU_MATCH = 0.5

ROOM_WORDS = {
    "bedroom": r"\bbed ?room\b",
    "living_room": r"\bliving ?room\b",
    "kitchen": r"\bkitchen\b",
    "dining_room": r"\bdining ?room\b",
    "study": r"\b(office|study)\b",
}


# --------------------------------------------------------------------------- prepare

def prepare(per_type: int) -> None:
    CACHE.mkdir(exist_ok=True)
    IMAGES.mkdir(parents=True, exist_ok=True)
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
                path = IMAGES / info["file_name"]
                if not path.exists():
                    path.write_bytes(client.get(info["coco_url"]).content)
                labels.append({"file": info["file_name"], "width": info["width"], "height": info["height"],
                               "room_type": kind, "caption": texts[image_id][0],
                               "source": info["flickr_url"], "furniture": boxes.get(image_id, [])})
    LABELS.write_text(json.dumps(labels, indent=1), "utf-8")
    print(f"{len(labels)} photos:", {k: len(v) for k, v in chosen.items()})


# --------------------------------------------------------------------------- scoring

def _iou(a: list[float], b: list[float]) -> float:
    ax2, ay2, bx2, by2 = a[0] + a[2], a[1] + a[3], b[0] + b[2], b[1] + b[3]
    iw, ih = min(ax2, bx2) - max(a[0], b[0]), min(ay2, by2) - max(a[1], b[1])
    inter = max(iw, 0) * max(ih, 0)
    union = a[2] * a[3] + b[2] * b[3] - inter
    return inter / union if union else 0.0


def score_detections(labels: list[dict], preds: dict[str, list[dict]], threshold: float,
                     class_bars: dict[str, float] | None = None) -> dict[str, dict]:
    """Per class: true positives, false positives, false negatives at one confidence bar.
    `class_bars` are the app's stricter per-class bars (a class never goes below `threshold`)."""
    class_bars = class_bars or {}
    tally = {c: Counter() for c in EVALUATED}
    for item in labels:
        area = item["width"] * item["height"]
        gt_all = item["furniture"]
        big = [g for g in gt_all if g["bbox"][2] * g["bbox"][3] >= MIN_GT_AREA * area]
        small = [g for g in gt_all if g not in big]
        dets = [d for d in preds.get(item["file"], [])
                if d["confidence"] >= max(threshold, class_bars.get(d["class"], 0.0))
                and OURS_ALIAS.get(d["class"], d["class"]) in tally]
        used: set[int] = set()
        for d in sorted(dets, key=lambda d: -d["confidence"]):
            cls = OURS_ALIAS.get(d["class"], d["class"])
            best, best_iou = None, IOU_MATCH
            for i, g in enumerate(big):
                if i not in used and g["class"] == cls and (v := _iou(d["bbox"], g["bbox"])) >= best_iou:
                    best, best_iou = i, v
            if best is not None:
                used.add(best)
                tally[cls]["tp"] += 1
            elif any(g["class"] == cls and _iou(d["bbox"], g["bbox"]) >= IOU_MATCH for g in small):
                pass   # matches a tiny labelled object: neither right nor wrong
            else:
                tally[cls]["fp"] += 1
        for i, g in enumerate(big):
            if i not in used:
                tally[g["class"]]["fn"] += 1
    return {c: dict(t) for c, t in tally.items()}


def prf(t: dict) -> tuple[float, float, float]:
    tp, fp, fn = t.get("tp", 0), t.get("fp", 0), t.get("fn", 0)
    p = tp / (tp + fp) if tp + fp else 0.0
    r = tp / (tp + fn) if tp + fn else 0.0
    return p, r, (2 * p * r / (p + r) if p + r else 0.0)


# --------------------------------------------------------------------------- run

def run(reuse: bool = False) -> None:
    from app.ai.furniture_classes import FURNITURE
    from app.ai.furniture_detection import FurnitureDetector
    from app.ai.room_type import infer_room_type

    labels = json.loads(LABELS.read_text("utf-8"))
    if reuse and PREDICTIONS.exists():   # only the scoring rules changed: skip the slow detection
        preds = json.loads(PREDICTIONS.read_text("utf-8"))
    else:
        detector = FurnitureDetector(str(ROOT / "models" / "yolo_world_furniture.onnx"), confidence_threshold=0.10)
        detector.class_bars = {}   # detect with no per-class bars: scoring applies the shipped ones, the sweep does not
        preds = {}
        for n, item in enumerate(labels, 1):
            with Image.open(IMAGES / item["file"]) as img:
                dets = detector.detect(img.convert("RGB"))
            preds[item["file"]] = [{"class": d.class_name, "confidence": d.confidence_score,
                                    "bbox": [d.bbox_x, d.bbox_y, d.bbox_width, d.bbox_height]} for d in dets]
            print(f"\r{n}/{len(labels)}", end="")
        PREDICTIONS.write_text(json.dumps(preds), "utf-8")
        print()

    from app.ai.furniture_detection import CLASS_MIN_CONFIDENCE
    at = score_detections(labels, preds, 0.25, CLASS_MIN_CONFIDENCE)
    lines = ["# FurniSmart accuracy report", "",
             f"Test set: {len(labels)} real photos from COCO val2017 (boxes and captions drawn by people).",
             f"Match rule: IoU >= {IOU_MATCH}; objects smaller than {MIN_GT_AREA:.1%} of the photo are ignored.",
             "COCO has no label for lamp, wardrobe, desk etc., so only the classes below can be scored.", "",
             f"## Detection as the app ships it (confidence 0.25, stricter for {sorted(CLASS_MIN_CONFIDENCE)})", "",
             "| class | real objects | found | wrong | missed | precision | recall | F1 |", "|---|---|---|---|---|---|---|---|"]
    total: Counter = Counter()
    for cls in EVALUATED:
        t = at[cls]
        total.update(t)
        p, r, f = prf(t)
        lines.append(f"| {cls} | {t.get('tp', 0) + t.get('fn', 0)} | {t.get('tp', 0)} | {t.get('fp', 0)} | "
                     f"{t.get('fn', 0)} | {p:.0%} | {r:.0%} | {f:.2f} |")
    p, r, f = prf(dict(total))
    lines += [f"| **all** | {total['tp'] + total['fn']} | {total['tp']} | {total['fp']} | {total['fn']} | "
              f"**{p:.0%}** | **{r:.0%}** | **{f:.2f}** |", ""]

    lines += ["## Which confidence bar is best for each class", "",
              "Best F1 over bars 0.10 to 0.60 (a hint for tuning, measured on this set only).", "",
              "| class | F1 as shipped | best bar | best F1 |", "|---|---|---|---|"]
    sweep = {b: score_detections(labels, preds, b) for b in np.arange(0.10, 0.61, 0.05)}
    suggestions = {}
    for cls in EVALUATED:
        cur = prf(at[cls])[2]
        bar, best = max(((float(b), prf(s[cls])[2]) for b, s in sweep.items()), key=lambda x: (x[1], -x[0]))
        suggestions[cls] = bar
        lines.append(f"| {cls} | {cur:.2f} | {bar:.2f} | {best:.2f} |")
    lines.append("")

    # Room type from the furniture that was found, against the human caption.
    right, confusion = 0, Counter()
    for item in labels:
        names = [d["class"] for d in preds[item["file"]]
                 if d["confidence"] >= max(0.25, CLASS_MIN_CONFIDENCE.get(d["class"], 0.0)) and d["class"] in FURNITURE]
        guess = infer_room_type(names).room_type
        confusion[(item["room_type"], guess)] += 1
        right += guess == item["room_type"]
    kinds = sorted({i["room_type"] for i in labels})
    baseline = max(Counter(i["room_type"] for i in labels).values()) / len(labels)
    lines += ["## Room type guess", "",
              f"Correct: {right}/{len(labels)} = {right / len(labels):.0%} "
              f"(always answering the most common type would score {baseline:.0%}).", "",
              "Rows = what the caption says, columns = what the app guessed.", "",
              "| caption \\ guess | " + " | ".join(kinds + ["other"]) + " |", "|---|" + "---|" * (len(kinds) + 1)]
    for k in kinds:
        lines.append(f"| {k} | " + " | ".join(str(confusion[(k, g)]) for g in kinds + ["other"]) + " |")
    REPORT.write_text("\n".join(lines) + "\n", "utf-8")
    print("\n".join(lines))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("prepare")
    p.add_argument("--per-type", type=int, default=12)
    r = sub.add_parser("run")
    r.add_argument("--reuse", action="store_true", help="score the saved predictions instead of detecting again")
    args = ap.parse_args()
    prepare(args.per_type) if args.cmd == "prepare" else run(args.reuse)

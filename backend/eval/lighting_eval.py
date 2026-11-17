"""How much does the automatic lighting correction help? (app/ai/lighting.py)

For each test photo: measure its colours (palette + wall colour), then put a known colour cast
on the photo (warm bulb / cool daylight), measure again with and without the correction, and
report the colour error against the untouched photo in CIE ΔE (about 2 = just noticeable,
10 = clearly different colour). The untouched photos are also corrected, to show the cost of a
correction that was not needed.

    cd backend
    .venv\\Scripts\\python eval/lighting_eval.py
"""

import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from app.ai import colour_extraction, lighting  # noqa: E402
from app.ai.recolour import _to_lab  # noqa: E402

SETS = [ROOT / "eval" / "testset", ROOT / "eval" / "testset_oi"]
CASTS = {"warm bulb": (1.0, 0.82, 0.58), "cool daylight": (0.85, 0.95, 1.12)}
LIMIT = 150
# The settings in app/ai/lighting.py were chosen on photos 0-79; 80-149 were not used to choose.
SKIP = int(sys.argv[1]) if len(sys.argv) > 1 else 0


def lab(rgb) -> np.ndarray:
    return _to_lab(np.array([[rgb]], np.float32))[0, 0]


def palette_error(ref, got) -> float:
    """Each reference colour to its closest measured colour, weighted by the reference share."""
    total = sum(c.proportion_pct for c in ref)
    return sum(c.proportion_pct * min(float(np.linalg.norm(lab(c.rgb) - lab(g.rgb))) for g in got)
               for c in ref) / total


def wall(image):
    w, _ = colour_extraction.extract_surface_colours(image, [])
    return w


def cast(image: Image.Image, gains) -> Image.Image:
    return lighting.apply(image, lighting.LightingFix("manual", gains))


def measure(image):
    return colour_extraction.extract_dominant_colours(image), wall(image)


def main() -> None:
    files = []
    for folder in SETS:
        labels = json.loads((folder / "labels.json").read_text("utf-8"))
        files += [folder / "images" / i["file"] for i in labels if (folder / "images" / i["file"]).exists()]
    files = files[SKIP:LIMIT]
    rows = {name: {"none": [], "auto": [], "wall_none": [], "wall_auto": [], "fixed": 0} for name in CASTS}
    clean = {"palette": [], "wall": [], "fixed": 0}
    for n, path in enumerate(files, 1):
        with Image.open(path) as im:
            img = im.convert("RGB")
        img.thumbnail((600, 600))
        ref_pal, ref_wall = measure(img)
        # Untouched photo: what does the correction cost when it was not needed?
        fix = lighting.estimate_auto(img)
        if fix:
            clean["fixed"] += 1
            pal, w = measure(lighting.apply(img, fix))
            clean["palette"].append(palette_error(ref_pal, pal))
            if ref_wall and w:
                clean["wall"].append(float(np.linalg.norm(lab(ref_wall.rgb) - lab(w.rgb))))
        else:
            clean["palette"].append(0.0)
            clean["wall"].append(0.0)
        for name, gains in CASTS.items():
            tinted = cast(img, gains)
            pal, w = measure(tinted)
            rows[name]["none"].append(palette_error(ref_pal, pal))
            fix = lighting.estimate_auto(tinted)
            rows[name]["fixed"] += bool(fix)
            pal2, w2 = measure(lighting.apply(tinted, fix)) if fix else (pal, w)
            rows[name]["auto"].append(palette_error(ref_pal, pal2))
            if ref_wall and w and w2:
                rows[name]["wall_none"].append(float(np.linalg.norm(lab(ref_wall.rgb) - lab(w.rgb))))
                rows[name]["wall_auto"].append(float(np.linalg.norm(lab(ref_wall.rgb) - lab(w2.rgb))))
        print(f"\r{n}/{len(files)}", end="")
    print()
    print(f"{len(files)} photos. Colour error in CIE delta E (lower is better).")
    print("| light | corrected photos | palette: no correction | palette: auto | wall: no correction | wall: auto |")
    print("|---|---|---|---|---|---|")
    for name, r in rows.items():
        print(f"| {name} | {r['fixed']}/{len(files)} | {np.mean(r['none']):.1f} | {np.mean(r['auto']):.1f} "
              f"| {np.mean(r['wall_none']):.1f} | {np.mean(r['wall_auto']):.1f} |")
    print(f"| normal (no cast) | {clean['fixed']}/{len(files)} | 0 | {np.mean(clean['palette']):.1f} | 0 "
          f"| {np.mean(clean['wall']):.1f} |")


if __name__ == "__main__":
    main()

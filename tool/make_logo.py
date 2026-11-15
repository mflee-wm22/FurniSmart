"""Generate the FurniSmart app icon (run again to change the design).

    cd backend && .venv\\Scripts\\python ..\\tool\\make_logo.py

Writes assets/logo/app_icon.png (full icon), app_icon_foreground.png (Android adaptive
icon foreground on transparent) and logo.png (shown on the login screen).
Then run:  dart run flutter_launcher_icons
Needs Pillow only (already in backend/requirements.txt).
"""

import math
from pathlib import Path

from PIL import Image, ImageDraw

OUT = Path(__file__).resolve().parent.parent / "assets" / "logo"
SIZE = 1024
SCALE = 2  # draw at 2x and shrink, for smooth edges

BROWN_TOP = (160, 112, 74)
BROWN_BOTTOM = (104, 67, 40)
CREAM = (255, 248, 238)
CREAM_SHADE = (236, 220, 200)
DOTS = [(242, 201, 138), (143, 179, 154), (134, 183, 224)]  # sand, sage, sky


def gradient(size: int) -> Image.Image:
    img = Image.new("RGB", (size, size))
    px = img.load()
    for y in range(size):
        t = y / (size - 1)
        colour = tuple(round(a + (b - a) * t) for a, b in zip(BROWN_TOP, BROWN_BOTTOM))
        for x in range(size):
            px[x, y] = colour
    return img


def rrect(d: ImageDraw.ImageDraw, box, radius, fill):
    d.rounded_rectangle([v * SCALE for v in box], radius=radius * SCALE, fill=fill)


def star(d: ImageDraw.ImageDraw, cx, cy, r, fill):
    """Four-pointed sparkle."""
    pts = []
    for i in range(8):
        angle = math.pi / 4 * i - math.pi / 2
        radius = r if i % 2 == 0 else r * 0.28
        pts.append(((cx + radius * math.cos(angle)) * SCALE, (cy + radius * math.sin(angle)) * SCALE))
    d.polygon(pts, fill=fill)


def draw_motif(d: ImageDraw.ImageDraw) -> None:
    # palette swatches
    for x, colour in zip((392, 512, 632), DOTS):
        d.ellipse([(x - 52) * SCALE, (335 - 52) * SCALE, (x + 52) * SCALE, (335 + 52) * SCALE], fill=CREAM)
        d.ellipse([(x - 40) * SCALE, (335 - 40) * SCALE, (x + 40) * SCALE, (335 + 40) * SCALE], fill=colour)
    star(d, 782, 262, 62, CREAM)
    # sofa
    rrect(d, (262, 470, 762, 650), 74, CREAM)          # backrest
    rrect(d, (150, 540, 262, 740), 56, CREAM)          # left arm
    rrect(d, (762, 540, 874, 740), 56, CREAM)          # right arm
    rrect(d, (214, 612, 810, 736), 52, CREAM_SHADE)    # seat cushion (a shade darker: depth)
    rrect(d, (232, 742, 292, 806), 14, CREAM)          # legs
    rrect(d, (732, 742, 792, 806), 14, CREAM)


def render(background: bool, motif_scale: float, rounded: bool) -> Image.Image:
    big = SIZE * SCALE
    if background:
        base = gradient(big).convert("RGBA")
    else:
        base = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    layer = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    draw_motif(ImageDraw.Draw(layer))
    if motif_scale != 1.0:
        side = round(big * motif_scale)
        layer = layer.resize((side, side), Image.Resampling.LANCZOS)
        framed = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        framed.paste(layer, ((big - side) // 2, (big - side) // 2), layer)
        layer = framed
    base.alpha_composite(layer)
    if rounded:
        mask = Image.new("L", (big, big), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, big - 1, big - 1], radius=int(big * 0.22), fill=255)
        base.putalpha(mask)
    return base.resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    full = render(background=True, motif_scale=1.0, rounded=False)
    full.convert("RGB").save(OUT / "app_icon.png")                       # square: the OS rounds it
    render(background=False, motif_scale=0.66, rounded=False).save(OUT / "app_icon_foreground.png")
    render(background=True, motif_scale=1.0, rounded=True).resize((512, 512), Image.Resampling.LANCZOS).save(OUT / "logo.png")
    print("wrote", [p.name for p in sorted(OUT.iterdir())])


if __name__ == "__main__":
    main()

import pytest
from PIL import Image

from app.ai.colour_extraction import (
    extract_dominant_colours, extract_product_colour, hsv_to_hex, rgb_to_hex, rgb_to_hsv,
)
from app.core.errors import AppError


def striped(colours: list[tuple[tuple[int, int, int], int]], height: int = 100) -> Image.Image:
    """Vertical stripes; each (rgb, width) pair is one stripe."""
    width = sum(w for _, w in colours)
    img = Image.new("RGB", (width, height))
    x = 0
    for rgb, w in colours:
        img.paste(rgb, (x, 0, x + w, height))
        x += w
    return img


def test_conversions_round_trip():
    assert rgb_to_hex((255, 0, 128)) == "#FF0080"
    h, s, v = rgb_to_hsv((255, 0, 0))
    assert (h, s, v) == (0.0, 100.0, 100.0)
    assert hsv_to_hex(120, 100, 100) == "#00FF00"
    assert 0 <= rgb_to_hsv((255, 0, 1))[0] < 360


def test_extracts_colours_sorted_by_proportion():
    img = striped([((240, 240, 235), 150), ((120, 80, 40), 100), ((30, 60, 120), 50)])
    colours = extract_dominant_colours(img)
    assert len(colours) == 3
    assert [round(c.proportion_pct) for c in colours] == [50, 33, 17]
    assert colours[0].hex_code == "#F0F0EB"
    assert abs(sum(c.proportion_pct for c in colours) - 100) < 0.1


def test_returns_at_most_five():
    img = striped([((i * 40, 255 - i * 30, (i * 70) % 255), 20) for i in range(7)])
    assert 3 <= len(extract_dominant_colours(img)) <= 5


def test_is_deterministic():
    img = striped([((200, 30, 30), 60), ((30, 200, 30), 40), ((30, 30, 200), 30)])
    assert extract_dominant_colours(img) == extract_dominant_colours(img)


def test_product_colour_ignores_white_background():
    img = Image.new("RGB", (200, 200), (255, 255, 255))
    img.paste((150, 30, 30), (50, 50, 150, 150))
    product = extract_product_colour(img)
    assert product.hex_code == "#961E1E"


def test_product_without_subject_raises():
    with pytest.raises(AppError) as err:
        extract_product_colour(Image.new("RGB", (200, 200), (255, 255, 255)))
    assert err.value.code.value == "PRODUCT_NOT_DETECTED"

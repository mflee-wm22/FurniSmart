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


def test_a_plain_product_with_shading_is_one_colour():
    import numpy as np
    from app.ai.colour_extraction import extract_product_colours
    arr = np.full((200, 200, 3), 255, dtype=np.uint8)
    for x in range(50, 150):                      # a sofa that is darker towards the right
        arr[50:150, x] = (190 - (x - 50) // 3, 40, 40)
    assert len(extract_product_colours(Image.fromarray(arr))) == 1


def test_a_two_tone_product_gives_both_colours_with_their_share():
    from app.ai.colour_extraction import extract_product_colours
    img = Image.new("RGB", (200, 200), (255, 255, 255))
    img.paste((150, 30, 30), (50, 50, 130, 150))    # 80 wide: red
    img.paste((30, 60, 160), (130, 50, 150, 150))   # 20 wide: blue
    colours = extract_product_colours(img)
    assert [c.hex_code for c in colours] == ["#961E1E", "#1E3CA0"]
    assert round(colours[0].proportion_pct) == 80


def test_the_overall_score_is_weighted_by_how_much_of_the_product_each_colour_covers():
    import numpy as np
    from app.ai.colour_extraction import _make_result
    from app.ai.compatibility import calculate_product_compatibility
    room = [_make_result(np.array([200, 200, 200]), 100)]
    grey, red = _make_result(np.array([200, 200, 200]), 90), _make_result(np.array([220, 0, 0]), 10)
    out = calculate_product_compatibility([grey, red], room)
    assert out.colours[0].score_pct == 100 and out.colours[1].score_pct < 100
    expected = (100 * 90 + out.colours[1].score_pct * 10) / 100
    assert abs(out.compatibility_score_pct - expected) < 0.01 and not out.has_colour_clash


def test_product_without_subject_raises():
    with pytest.raises(AppError) as err:
        extract_product_colour(Image.new("RGB", (200, 200), (255, 255, 255)))
    assert err.value.code.value == "PRODUCT_NOT_DETECTED"

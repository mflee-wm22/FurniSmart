"""The AI helper (ai_helper/app.py, a second Render service) and the server's client for it."""

import importlib.util
import io
import sys
import time
from pathlib import Path

import httpx
import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.ai import inpainting


def _png(arr: np.ndarray) -> bytes:
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, format="PNG")
    return buf.getvalue()


# --------------------------------------------------------------------------- the server's client

class FakeLocal:
    last_method = "simple"

    def __init__(self):
        self.calls = 0

    def fill(self, rgb, hole):
        self.calls += 1
        out = rgb.copy()
        out[hole] = (1, 2, 3)
        return out


def _use_transport(monkeypatch, handler):
    real = httpx.Client
    monkeypatch.setattr(httpx, "Client", lambda **kw: real(transport=httpx.MockTransport(handler), **kw))


def test_a_fresh_machine_uses_the_helper_at_once(monkeypatch):
    """monotonic() starts near 0 on a just-booted machine: that is not 'failed a moment ago'."""
    calls = []
    _use_transport(monkeypatch, _filling_handler(calls))
    monkeypatch.setattr(time, "monotonic", lambda: 5.0)
    remote = inpainting.RemoteInpainter("https://helper.example", "k", fallback=FakeLocal())
    rgb, hole = _room()
    remote.fill(rgb, hole)
    assert len(calls) == 1 and remote.last_method == "lama"


def _room():
    rgb = np.full((600, 800, 3), 200, np.uint8)
    hole = np.zeros((600, 800), bool)
    hole[200:300, 300:450] = True
    return rgb, hole


def test_the_helper_fills_each_hole_and_nothing_else(monkeypatch):
    seen = []

    def handler(request: httpx.Request) -> httpx.Response:
        assert request.headers["X-Key"] == "k"
        body = request.content
        start = body.index(b"\x89PNG")
        end = body.index(b"IEND", start) + 8
        with Image.open(io.BytesIO(body[start:end])) as img:
            crop = np.asarray(img.convert("RGB")).copy()
        seen.append(crop.shape)
        crop[:] = (90, 60, 30)                                   # "filled"
        return httpx.Response(200, content=_png(crop))

    _use_transport(monkeypatch, handler)
    local = FakeLocal()
    remote = inpainting.RemoteInpainter("https://helper.example", "k", fallback=local)
    rgb, hole = _room()
    out = remote.fill(rgb, hole)
    assert remote.last_method == "lama" and local.calls == 0
    assert seen and min(seen[0][:2]) >= 512                    # a crop with room around the hole
    assert (out[hole] == (90, 60, 30)).all()
    assert (out[~hole] == 200).all()


def test_a_helper_that_does_not_answer_falls_back_and_is_skipped_for_a_while(monkeypatch):
    calls = []

    def handler(request: httpx.Request) -> httpx.Response:
        calls.append(request.url.path)
        return httpx.Response(503, text="Space is starting")

    _use_transport(monkeypatch, handler)
    monkeypatch.setattr(inpainting.RemoteInpainter, "wake", lambda self: None)
    local = FakeLocal()
    remote = inpainting.RemoteInpainter("https://helper.example", "k", fallback=local)
    rgb, hole = _room()
    out = remote.fill(rgb, hole)
    assert local.calls == 1 and remote.last_method == "simple"
    assert (out[hole] == (1, 2, 3)).all()
    remote.fill(rgb, hole)
    assert calls == ["/inpaint"] and local.calls == 2           # not asked again so soon


def _filling_handler(calls):
    def handler(request: httpx.Request) -> httpx.Response:
        body = request.content
        start = body.index(b"\x89PNG")
        end = body.index(b"IEND", start) + 8
        with Image.open(io.BytesIO(body[start:end])) as img:
            crop = np.asarray(img.convert("RGB")).copy()
        calls.append(crop.shape)
        crop[:] = (90, 60, 30)
        return httpx.Response(200, content=_png(crop))
    return handler


def test_areas_close_together_share_one_call(monkeypatch):
    calls = []
    _use_transport(monkeypatch, _filling_handler(calls))
    remote = inpainting.RemoteInpainter("https://helper.example", "k", fallback=FakeLocal())
    rgb = np.full((960, 1280, 3), 200, np.uint8)
    hole = np.zeros((960, 1280), bool)
    hole[500:650, 300:450] = True                                # a chair
    hole[520:640, 480:600] = True                                # the chair beside it
    out = remote.fill(rgb, hole)
    assert len(calls) == 1 and remote.last_method == "lama"
    assert (out[hole] == (90, 60, 30)).all() and (out[~hole] == 200).all()


def test_when_time_runs_out_the_rest_gets_the_local_fill(monkeypatch):
    calls = []
    _use_transport(monkeypatch, _filling_handler(calls))
    local = FakeLocal()
    remote = inpainting.RemoteInpainter("https://helper.example", "k", fallback=local, budget_s=0)
    rgb = np.full((960, 1280, 3), 200, np.uint8)
    hole = np.zeros((960, 1280), bool)
    hole[100:300, 50:300] = True                                 # biggest: goes to the helper
    hole[700:800, 1100:1200] = True                              # far away, no time left
    hole[5:9, 1270:1274] = True                                        # a speck: left to the soft blend
    out = remote.fill(rgb, hole)
    assert len(calls) == 1 and local.calls == 1
    assert remote.last_method == "lama+simple"
    assert (out[150, 100] == (90, 60, 30)).all()
    assert (out[750, 1150] == (1, 2, 3)).all()
    assert (out[6, 1271] == 200).all()


# --------------------------------------------------------------------------- the helper itself

@pytest.fixture
def helper(monkeypatch):
    monkeypatch.setenv("FURNISMART_KEY", "secret")
    path = Path(__file__).resolve().parents[2] / "ai_helper" / "app.py"
    spec = importlib.util.spec_from_file_location("ai_helper_app", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules["ai_helper_app"] = module
    spec.loader.exec_module(module)

    class FakeLama:
        def run(self, _, feed):
            img = feed["image"].copy()
            img[:, :] = 0.5                                      # grey everywhere
            return [img]

    monkeypatch.setattr(module, "lama", lambda: FakeLama())
    return TestClient(module.app)


def test_the_helper_needs_its_key(helper):
    rgb = np.full((300, 400, 3), 200, np.uint8)
    mask = np.zeros((300, 400), np.uint8)
    files = {"image": ("a.png", _png(rgb), "image/png"), "mask": ("m.png", _png(mask), "image/png")}
    assert helper.post("/inpaint", files=files).status_code == 401
    assert helper.post("/inpaint", files=files, headers={"X-Key": "wrong"}).status_code == 401


def test_the_helper_changes_only_the_masked_area(helper):
    rgb = np.full((300, 400, 3), 200, np.uint8)
    mask = np.zeros((300, 400), np.uint8)
    mask[100:200, 150:250] = 255
    files = {"image": ("a.png", _png(rgb), "image/png"), "mask": ("m.png", _png(mask), "image/png")}
    r = helper.post("/inpaint", files=files, headers={"X-Key": "secret"})
    assert r.status_code == 200
    out = np.asarray(Image.open(io.BytesIO(r.content)).convert("RGB"))
    assert out.shape == rgb.shape
    assert abs(int(out[150, 200, 0]) - 127) <= 2                 # filled by the model
    assert (out[mask == 0] == 200).all()                         # the rest untouched

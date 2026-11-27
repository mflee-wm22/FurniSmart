"""Erase objects from a photo: fill the masked area with what is probably behind it (wall, floor).

Used by the photo view of the plan (staging.py) where a piece the user moved or removed must
disappear from its old place. Model: MI-GAN (Picsart AI Research, ICCV 2023, MIT licence), a
pretrained inpainting network made for phones, as its 28 MB ONNX "pipeline" (it crops around the
hole, fills it at 512 px and blends it back). About 1-3 s per photo on a PC CPU.

Memory: a run needs ~270 MB, whatever the photo size, so on the 512 MB server
  * the photo is first scaled down to 1024 px (only the filled area is put back at full size);
  * `make_room` frees the other models (detector, segmenter) before every run;
  * the model is loaded for the run and released straight after;
  * if memory is still short, or the model is missing, OpenCV's Telea inpainting is used
    instead (blurrier on big areas, but it never fails).
"""

import logging
import threading
from collections.abc import Callable
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageFilter

from app.ai.furniture_detection import release_memory
from app.ai.segmenter import free_memory_mb

logger = logging.getLogger(__name__)

# Measured on Linux (WSL, VmHWM): loading the model and one run need ~357 MB on top of the process.
# Render's free 512 MB instance has less than that free even with the other models unloaded, so
# there the OpenCV fill is used; with more memory (a paid instance) the model is used by itself.
NEEDED_MB = 400
MIN_AREA = 30             # erased areas smaller than this (pixels) are left to the soft blend
MAX_SIDE = 1024


class Inpainter:
    def __init__(self, model_path: str, make_room: Callable[[], None] | None = None):
        self.model_path = Path(model_path)
        self.make_room = make_room
        self._lock = threading.Lock()
        self.last_method = ""

    @property
    def available(self) -> bool:
        return self.model_path.is_file()

    def fill(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        """`rgb`: HxWx3 uint8; `hole`: HxW bool, True = erase. Returns HxWx3 uint8."""
        if not hole.any():
            return rgb
        with self._lock:
            if self.available:
                # Always free the other models first: they come back by themselves (~1-2 s) and
                # the 512 MB server has no room for all of them plus this one.
                if self.make_room is not None:
                    self.make_room()
                free = free_memory_mb()
                if free is None or free >= NEEDED_MB:
                    try:
                        out = self._model(rgb, hole)
                        self.last_method = "model"
                        return out
                    except Exception:  # noqa: BLE001 - the photo view must never fail because of it
                        logger.exception("Inpainting model failed; using OpenCV")
                    finally:
                        release_memory()
                else:
                    logger.warning("Inpainting model skipped: %.0f MB free, need %d", free, NEEDED_MB)
            self.last_method = "opencv"
            return opencv_fill(rgb, hole)

    def _model(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        import onnxruntime as ort

        h, w = hole.shape
        scale = min(1.0, MAX_SIDE / max(h, w))
        small_rgb, small_hole = rgb, hole
        if scale < 1.0:
            size = (round(w * scale), round(h * scale))
            small_rgb = np.asarray(Image.fromarray(rgb).resize(size, Image.LANCZOS))
            small_hole = np.asarray(Image.fromarray(hole.astype(np.uint8) * 255).resize(size, Image.BILINEAR)) > 0
        options = ort.SessionOptions()
        options.intra_op_num_threads = 1
        options.enable_cpu_mem_arena = False
        options.enable_mem_pattern = False
        session = ort.InferenceSession(str(self.model_path), options, providers=["CPUExecutionProvider"])
        keep = np.where(small_hole, 0, 255).astype(np.uint8)          # MI-GAN: 0 = fill, 255 = keep
        filled = session.run(None, {"image": np.ascontiguousarray(small_rgb.transpose(2, 0, 1))[None],
                                    "mask": keep[None, None]})[0][0].transpose(1, 2, 0)
        del session
        if scale < 1.0:
            filled = np.asarray(Image.fromarray(np.ascontiguousarray(filled)).resize((w, h), Image.LANCZOS))
        # Only the hole changes; a soft edge hides the seam.
        alpha = np.asarray(Image.fromarray(hole.astype(np.uint8) * 255).filter(ImageFilter.GaussianBlur(2)),
                           np.float32)[..., None] / 255
        alpha = np.maximum(alpha, hole[..., None].astype(np.float32))
        return (rgb * (1 - alpha) + filled * alpha).astype(np.uint8)


def opencv_fill(rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
    """Fill without the model: each row of the hole goes smoothly from the colour just left of it
    to the colour just right of it, then the rows are softened together.

    What is behind furniture is nearly always wall or floor, which change little along a row; this
    continues them cleanly, where OpenCV's own inpainting smears blotches into a big hole."""
    out = rgb.astype(np.float32)
    h, w = hole.shape
    for y in np.where(hole.any(axis=1))[0]:
        xs = np.where(hole[y])[0]
        cuts = np.where(np.diff(xs) > 1)[0]
        for a, b in zip(np.r_[xs[0], xs[cuts + 1]], np.r_[xs[cuts], xs[-1]]):
            left, right = rgb[y, max(a - 6, 0):a], rgb[y, b + 1:min(b + 7, w)]
            lc = np.median(left, axis=0) if len(left) else None
            rc = np.median(right, axis=0) if len(right) else None
            if lc is None and rc is None:
                continue
            lc, rc = (rc if lc is None else lc), (lc if rc is None else rc)
            t = np.linspace(0, 1, b - a + 3)[1:-1, None]
            out[y, a:b + 1] = lc * (1 - t) + rc * t
    soft = cv2.GaussianBlur(out, (0, 0), sigmaX=1.0, sigmaY=6.0)
    out[hole] = soft[hole]
    return np.clip(out, 0, 255).astype(np.uint8)


class RemoteInpainter:
    """LaMa on the FurniSmart AI helper (ai_helper/, a second free 512 MB Render service that runs
    only this model), which erases furniture far better than the local fill.

    Each erased area is sent on its own: a crop with room around it (at least 512 px, LaMa's own
    size) and its mask; the helper returns the filled crop. If the helper does not answer (it
    sleeps after 15 minutes without use and needs about a minute to start) or fails, `fallback` is
    used, and the helper is skipped for a while so one sleeping helper does not slow every photo view. `wake()`
    pings it without waiting, e.g. when the app wakes this server."""

    RETRY_AFTER_S = 120

    def __init__(self, url: str, key: str, fallback: "Inpainter", timeout_s: float = 45.0):
        self.url, self.key, self.fallback, self.timeout_s = url.rstrip("/"), key, fallback, timeout_s
        self.last_method = ""
        self._failed_at = 0.0
        self._woken_at = 0.0

    def wake(self) -> None:
        import time

        if time.monotonic() - self._woken_at < 600:
            return
        self._woken_at = time.monotonic()

        def ping() -> None:
            import httpx
            try:
                httpx.get(self.url + "/", timeout=120)
            except Exception:  # noqa: BLE001 - only a wake-up call
                pass

        threading.Thread(target=ping, daemon=True).start()

    def fill(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        import time

        if not hole.any():
            return rgb
        if time.monotonic() - self._failed_at > self.RETRY_AFTER_S:
            try:
                out = self._remote(rgb, hole)
                self.last_method = "lama"
                return out
            except Exception:  # noqa: BLE001 - the photo view must never fail because of it
                logger.warning("AI helper unavailable; using the local fill", exc_info=True)
                self._failed_at = time.monotonic()
                self.wake()
        out = self.fallback.fill(rgb, hole)
        self.last_method = self.fallback.last_method
        return out

    def _remote(self, rgb: np.ndarray, hole: np.ndarray) -> np.ndarray:
        import io

        import httpx

        out = rgb.copy()
        H, W = hole.shape
        count, _, stats, _ = cv2.connectedComponentsWithStats(hole.astype(np.uint8), connectivity=8)
        with httpx.Client(timeout=self.timeout_s) as client:
            for k in range(1, count):
                x, y, w, h, area = stats[k]
                if area < MIN_AREA:
                    continue
                side = min(max(max(w, h) + 2 * round(0.5 * max(w, h)), 512), max(H, W))
                cx, cy = x + w / 2, y + h / 2
                x0 = int(min(max(cx - side / 2, 0), max(W - side, 0)))
                y0 = int(min(max(cy - side / 2, 0), max(H - side, 0)))
                x1, y1 = min(x0 + side, W), min(y0 + side, H)
                crop, crop_hole = out[y0:y1, x0:x1], hole[y0:y1, x0:x1]
                img_buf, mask_buf = io.BytesIO(), io.BytesIO()
                Image.fromarray(np.ascontiguousarray(crop)).save(img_buf, format="PNG")
                Image.fromarray(crop_hole.astype(np.uint8) * 255).save(mask_buf, format="PNG")
                r = client.post(self.url + "/inpaint", headers={"X-Key": self.key},
                                files={"image": ("crop.png", img_buf.getvalue(), "image/png"),
                                       "mask": ("mask.png", mask_buf.getvalue(), "image/png")})
                r.raise_for_status()
                with Image.open(io.BytesIO(r.content)) as got:
                    filled = np.asarray(got.convert("RGB"))
                if filled.shape != crop.shape:
                    raise ValueError("The helper answered with another size")
                out[y0:y1, x0:x1] = np.where(crop_hole[..., None], filled, crop)
        return out

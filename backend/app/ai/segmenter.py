"""Cut one detected item out of the room photo with MobileSAM (Segment Anything, mobile
version, MIT licence), prompted with the item's detection box.

Why: GrabCut, used before, only knows colours. On a beige sofa against a beige wall it
called the back cushions "wall", so the colour preview painted only part of the sofa.
Segment Anything was trained on 11 million photos to find whole objects, so it returns the
complete sofa, cushions and arms included.

Runs on CPU through onnxruntime: an image encoder (28 MB, about 0.4 s per photo on a PC) and a
mask decoder (16 MB, 0.1 s per box). The encoder needs about 85 MB of working memory, so:
- the models load only on the first colour preview, not at start-up;
- onnxruntime's memory arena is off, so that memory is given back after each run;
- if the server does not have that much free memory, `mask` returns None and the caller
  falls back to GrabCut instead of crashing the free 512 MB instance.
The last photo's encoding and the last masks are cached: trying a second colour on the same
item is instant.
"""

import logging
import threading
from collections import OrderedDict
from collections.abc import Callable
from pathlib import Path

import numpy as np
from PIL import Image

from app.ai.furniture_detection import release_memory

logger = logging.getLogger(__name__)

# The original MobileSAM works at 1024 px and needs ~185 MB while running: that crashed the
# 512 MB server. Re-exported at 512 px (scripts/export_mobile_sam_onnx.py, same weights) it
# needs ~85 MB, runs 4x faster and gave the same whole-item masks on the test photos.
SAM_SIZE = 512                  # the encoder works on the photo scaled so its longer side is 512
PIXEL_MEAN = np.array([123.675, 116.28, 103.53], np.float32)
PIXEL_STD = np.array([58.395, 57.12, 57.375], np.float32)
BOX_PAD = 0.02                  # detection boxes often cut the item's edge; prompt a little wider
MIN_PREDICTED_IOU = 0.6         # the decoder's own quality estimate; below this, use GrabCut
NEEDED_MB = 160                 # free memory needed to run the encoder (peak ~85 MB, plus margin)
MASK_CACHE = 12


def _read_int(path: str) -> int | None:
    try:
        text = Path(path).read_text().strip()
    except OSError:
        return None
    return int(text) if text.isdigit() else None


def _file_cache(stat_path: str) -> int:
    """Bytes of file cache in the cgroup's memory.stat: the kernel frees it when memory is
    needed (it is mostly the model files just read), so it does not count as used."""
    try:
        for line in Path(stat_path).read_text().splitlines():
            key, _, value = line.partition(" ")
            if key in ("file", "total_cache") and value.strip().isdigit():
                return int(value)
    except OSError:
        pass
    return 0


def free_memory_mb() -> float | None:
    """Memory this container may still use, from the Linux cgroup (Render). None = unknown."""
    for base, limit_name, used_name in (("/sys/fs/cgroup/", "memory.max", "memory.current"),
                                        ("/sys/fs/cgroup/memory/", "memory.limit_in_bytes",
                                         "memory.usage_in_bytes")):
        limit, used = _read_int(base + limit_name), _read_int(base + used_name)
        if limit and used and limit < 1 << 50:
            return (limit - used + _file_cache(base + "memory.stat")) / 2**20
    return None


class ItemSegmenter:
    def __init__(self, encoder_path: str, decoder_path: str, make_room: Callable[[], None] | None = None):
        """`make_room` is called when memory is short, before giving up (frees other models)."""
        self.encoder_path, self.decoder_path = Path(encoder_path), Path(decoder_path)
        self.make_room = make_room
        self._encoder = self._decoder = None
        self._lock = threading.Lock()
        self._embedding_key: str | None = None
        self._embedding: np.ndarray | None = None
        self._masks: OrderedDict[tuple, np.ndarray] = OrderedDict()
        # Why the last call returned None: "missing", "memory <n> MB", "unsure", "error".
        self.last_reason = ""

    @property
    def available(self) -> bool:
        return self.encoder_path.is_file() and self.decoder_path.is_file()

    def _load(self) -> None:
        if self._encoder is not None:
            return
        import onnxruntime as ort

        def session(path: Path):
            options = ort.SessionOptions()
            options.intra_op_num_threads = 1
            options.enable_cpu_mem_arena = False   # give the encoder's 180 MB back after each run
            options.enable_mem_pattern = False
            return ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])

        self._encoder, self._decoder = session(self.encoder_path), session(self.decoder_path)
        logger.info("Segmenter loaded from %s", self.encoder_path.parent)

    def mask(self, image: Image.Image, box: tuple[float, float, float, float], photo_key: str
             ) -> np.ndarray | None:
        """Bool mask (image size) of the object in `box` = (x0, y0, x1, y1), or None when the
        model is missing, memory is short or the model is unsure."""
        cache_key = (photo_key, tuple(round(v) for v in box))
        self.last_reason = ""
        with self._lock:
            if cache_key in self._masks:
                self._masks.move_to_end(cache_key)
                return self._masks[cache_key]
            if not self.available:
                self.last_reason = "missing"
                return None
            try:
                self._load()
                if self._embedding_key != photo_key:
                    free = free_memory_mb()
                    if free is not None and free < NEEDED_MB and self.make_room is not None:
                        self.make_room()          # e.g. unload the detector for a moment
                        free = free_memory_mb()
                    if free is not None and free < NEEDED_MB:
                        logger.warning("Segmenter skipped: %.0f MB free, need %d", free, NEEDED_MB)
                        self.last_reason = f"memory {free:.0f} MB"
                        return None
                    self._embedding = self._encode(image)
                    self._embedding_key = photo_key
                result = self._decode(image.size, box)
            except Exception:  # noqa: BLE001 - a preview must never fail because of the model
                logger.exception("Segmenter failed; falling back to GrabCut")
                self.last_reason = "error"
                return None
            if result is None:
                self.last_reason = "unsure"
            else:
                self._masks[cache_key] = result
                while len(self._masks) > MASK_CACHE:
                    self._masks.popitem(last=False)
            return result

    def unload(self) -> None:
        """Free the models for a moment (they load again on the next cut-out, ~0.5 s); the masks
        already made stay cached. Used to make room for the inpainting model."""
        with self._lock:
            self._encoder = self._decoder = None
            self._embedding = None
            self._embedding_key = None
        release_memory()

    def _scale(self, size: tuple[int, int]) -> float:
        return SAM_SIZE / max(size)

    def _encode(self, image: Image.Image) -> np.ndarray:
        s = self._scale(image.size)
        resized = image.convert("RGB").resize((round(image.width * s), round(image.height * s)),
                                              Image.BILINEAR)
        # Normalise like SAM's training, pad to a square (bottom and right), channels first.
        pixels = (np.asarray(resized, np.float32) - PIXEL_MEAN) / PIXEL_STD
        square = np.zeros((SAM_SIZE, SAM_SIZE, 3), np.float32)
        square[:pixels.shape[0], :pixels.shape[1]] = pixels
        embedding = self._encoder.run(None, {"image": square.transpose(2, 0, 1)[None]})[0]
        release_memory()
        return embedding

    def _decode(self, size: tuple[int, int], box: tuple[float, float, float, float]) -> np.ndarray | None:
        w, h = size
        s = self._scale(size)
        x0, y0, x1, y1 = box
        px, py = (x1 - x0) * BOX_PAD, (y1 - y0) * BOX_PAD
        x0, y0, x1, y1 = max(x0 - px, 0), max(y0 - py, 0), min(x1 + px, w), min(y1 + py, h)
        masks, iou, _ = self._decoder.run(None, {
            "image_embeddings": self._embedding,
            "point_coords": np.array([[[x0 * s, y0 * s], [x1 * s, y1 * s]]], np.float32),
            "point_labels": np.array([[2, 3]], np.float32),        # 2, 3 = box corners
            "mask_input": np.zeros((1, 1, SAM_SIZE // 4, SAM_SIZE // 4), np.float32),
            "has_mask_input": np.zeros(1, np.float32),
            "orig_im_size": np.array([h, w], np.float32),
        })
        quality = float(iou.reshape(-1)[0])
        if quality < MIN_PREDICTED_IOU:
            logger.info("Segmenter unsure (%.2f); falling back to GrabCut", quality)
            return None
        return masks[0, 0] > 0

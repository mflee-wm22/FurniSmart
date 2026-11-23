"""Algorithm 2: Furniture Detection (RSW3 Section 4.5.2, FR4).

Model: YOLO-World v2 (small), an open-vocabulary YOLOv8 variant from
Ultralytics. It is still pre-trained and training-free, but unlike the COCO
YOLOv8n it can detect furniture COCO does not have (wardrobe, cabinet,
bookshelf, coffee table, lamp, rug, ...). The class prompts are baked into
the ONNX file by scripts/export_yolo_world_onnx.py, so the server runs it with
onnxruntime only (no PyTorch).

Pipeline (same as the RSW3 pseudocode, plus two de-duplication steps):
    1. letterbox to 640x640, normalise
    2. inference -> (1, 4 + n_classes, 8400)
    3. confidence filter
    4. class-aware NMS (prompts that share an app name, e.g. "floor lamp" and
       "table lamp", count as one class)
    5. drop boxes mostly contained in a bigger box of the same class
    6. surface veto: a furniture box matching a floor/wall/ceiling box is that surface
       (this is what stops an empty room's floor being reported as a "bed")
    7. class-agnostic NMS at a high IoU, so one object is not reported as two
       different furniture types
Objects the model confuses with furniture (radiator, air conditioner, ...) have their
own prompts and are discarded in step 3.
"""

import logging
import threading
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image

from app.ai.furniture_classes import CLASS_NAMES, FURNITURE, IGNORED, OPENINGS, SURFACE, WORLD_PROMPTS
from app.core.errors import AppError, ErrorCode

logger = logging.getLogger(__name__)

INPUT_SIZE = 640
LETTERBOX_FILL = 114
CONTAINED_RATIO = 0.8    # step 5: share of the smaller box inside the bigger one
CROSS_CLASS_IOU = 0.7    # step 6
MAX_DETECTIONS = 30
FLOOR_MIN_CONFIDENCE = 0.15   # below this the model does not really see a floor
SURFACE_MIN_CONFIDENCE = 0.2   # surfaces only exist to veto look-alike furniture boxes
ALT_MIN_CONFIDENCE = 0.10      # a runner-up class below this is not worth mentioning
SURFACE_VETO_IOU = 0.6         # a furniture box this close to a floor/wall/ceiling box is the surface
# Per-class confidence bars (classes not listed use the detector's default, 0.25).
# Chosen with `python eval/evaluate.py tune`: best F1 on the tuning photos (COCO + Open Images
# validation), then checked on photos the tuning never saw (Open Images test). See eval/REPORT.md.
CLASS_MIN_CONFIDENCE: dict[str, float] = {"tv": 0.40, "window": 0.15, "door": 0.30, "bookshelf": 0.20}


@dataclass(frozen=True)
class Detection:
    class_name: str
    bbox_x: float       # pixels in the original image, top-left origin
    bbox_y: float
    bbox_width: float
    bbox_height: float
    confidence_score: float
    # The runner-up: the most likely OTHER furniture class for the same box. When it is close
    # to the winner, the app asks the user which one it is (e.g. armchair or sofa?).
    alt_class_name: str | None = None
    alt_confidence: float | None = None
    # The stored row's id (detected_furniture.id) once the detection is saved; None before.
    source_id: str | None = None


class FurnitureDetector:
    """Loads the ONNX model lazily and once per process (thread-safe)."""

    def __init__(self, model_path: str, confidence_threshold: float = 0.25, iou_threshold: float = 0.45):
        self.model_path = Path(model_path)
        self.confidence_threshold = confidence_threshold
        self.iou_threshold = iou_threshold
        self.class_bars = CLASS_MIN_CONFIDENCE
        self._session = None
        self._input_name: str | None = None
        self._lock = threading.Lock()

    def _load(self):
        if self._session is not None:
            return self._session
        with self._lock:
            if self._session is None:
                if not self.model_path.is_file():
                    logger.error("Detector model not found at %s", self.model_path)
                    raise AppError(ErrorCode.MODEL_UNAVAILABLE, 503)
                import onnxruntime as ort  # lazy: keeps unit tests and startup light

                options = ort.SessionOptions()
                options.intra_op_num_threads = 1  # free tier has a fraction of one vCPU
                options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                # No memory arena: the working memory of a run is given back afterwards instead
                # of being kept for the next run, leaving room for the colour preview model.
                options.enable_cpu_mem_arena = False
                options.enable_mem_pattern = False
                session = ort.InferenceSession(str(self.model_path), options,
                                               providers=["CPUExecutionProvider"])
                channels = session.get_outputs()[0].shape[1]
                if channels != 4 + len(CLASS_NAMES):
                    # Wrong model file for this class list: refuse instead of mislabelling.
                    logger.error("Model %s has %s output channels, expected %s. Re-run "
                                 "scripts/export_yolo_world_onnx.py.",
                                 self.model_path, channels, 4 + len(CLASS_NAMES))
                    raise AppError(ErrorCode.MODEL_UNAVAILABLE, 503)
                self._input_name = session.get_inputs()[0].name
                self._session = session
                logger.info("Detector loaded from %s (%d classes)", self.model_path, len(CLASS_NAMES))
        return self._session

    def unload(self) -> None:
        """Free the model's memory (it loads again on the next detection, about a second).
        Used to make room for the colour preview model on the 512 MB server; AI jobs run one
        at a time, so no detection is running when this is called."""
        with self._lock:
            self._session = None
        import gc

        gc.collect()
        release_memory()
        logger.info("Detector unloaded to make room")

    @property
    def is_loaded(self) -> bool:
        return self._session is not None

    def warm_up(self) -> None:
        try:
            self.detect(Image.new("RGB", (INPUT_SIZE, INPUT_SIZE), (128, 128, 128)))
        except AppError:
            logger.warning("Detector warm-up skipped: model unavailable")

    def detect(self, image: Image.Image) -> list[Detection]:
        return self.detect_scene(image)[0]

    def floor_top(self, image: Image.Image) -> float | None:
        """See the module function `floor_top`."""
        session = self._load()
        tensor, scale, _, pad_y = letterbox(image)
        output = session.run(None, {self._input_name: tensor})[0]
        release_memory()
        return floor_top(output, scale, pad_y, image.height)

    def detect_scene(self, image: Image.Image) -> tuple[list[Detection], float]:
        """The detections and how sure the model is that it sees a wall, floor or ceiling
        (0-1, the best surface score of any box). Used to tell a room photo from anything else."""
        session = self._load()
        tensor, scale, pad_x, pad_y = letterbox(image)
        output = session.run(None, {self._input_name: tensor})[0]
        release_memory()
        return postprocess(
            output, scale, pad_x, pad_y, image.width, image.height,
            self.confidence_threshold, self.iou_threshold, class_bars=self.class_bars,
        ), surface_score(output)


def floor_top(output: np.ndarray, scale: float, pad_y: float, orig_h: int,
              prompts: list[str] = WORLD_PROMPTS) -> float | None:
    """Where the floor starts in the photo (0 = top, 1 = bottom): the top of the "floor" box,
    which is about where the back wall meets the floor. Among the boxes the model is fairly sure
    about, the biggest wins (a small one may be only a patch of floor). None: no floor seen."""
    if "floor" not in prompts:
        return None
    preds = output[0].T
    scores = preds[:, 4 + prompts.index("floor")]
    best = float(scores.max())
    if best < FLOOR_MIN_CONFIDENCE:
        return None
    sure = np.where(scores >= max(FLOOR_MIN_CONFIDENCE, 0.6 * best))[0]
    i = int(sure[np.argmax(preds[sure, 2] * preds[sure, 3])])
    top = (float(preds[i, 1] - preds[i, 3] / 2) - pad_y) / scale
    return min(max(top / orig_h, 0.0), 1.0)


def surface_score(output: np.ndarray, class_names: list[str] = CLASS_NAMES) -> float:
    """Highest wall / floor / ceiling score over all candidate boxes of one model output."""
    cols = [i for i, n in enumerate(class_names) if n == SURFACE]
    if not cols:
        return 0.0
    return float(output[0][[4 + c for c in cols], :].max())


def release_memory() -> None:
    """Hand memory freed by a model run back to the operating system (Linux glibc only).
    Without this the C allocator keeps it for later, and the 512 MB server looks full."""
    try:
        import ctypes

        ctypes.CDLL("libc.so.6").malloc_trim(0)
    except (OSError, AttributeError):
        pass


def letterbox(image: Image.Image) -> tuple[np.ndarray, float, float, float]:
    """Step 1: resize keeping aspect ratio, pad to 640x640, normalise to 0-1, NCHW."""
    scale = min(INPUT_SIZE / image.width, INPUT_SIZE / image.height)
    new_w, new_h = round(image.width * scale), round(image.height * scale)
    resized = image.resize((new_w, new_h), Image.Resampling.BILINEAR)
    canvas = Image.new("RGB", (INPUT_SIZE, INPUT_SIZE), (LETTERBOX_FILL,) * 3)
    pad_x, pad_y = (INPUT_SIZE - new_w) / 2, (INPUT_SIZE - new_h) / 2
    canvas.paste(resized, (int(pad_x), int(pad_y)))
    arr = np.asarray(canvas, dtype=np.float32) / 255.0
    return arr.transpose(2, 0, 1)[None, ...], scale, float(int(pad_x)), float(int(pad_y))


def _intersection(box: np.ndarray, others: np.ndarray) -> np.ndarray:
    x1 = np.maximum(box[0], others[:, 0])
    y1 = np.maximum(box[1], others[:, 1])
    x2 = np.minimum(box[2], others[:, 2])
    y2 = np.minimum(box[3], others[:, 3])
    return np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)


def _area(boxes: np.ndarray) -> np.ndarray:
    return (boxes[..., 2] - boxes[..., 0]) * (boxes[..., 3] - boxes[..., 1])


def iou(box: np.ndarray, others: np.ndarray) -> np.ndarray:
    """IoU between one [x1,y1,x2,y2] box and an (N,4) array."""
    inter = _intersection(box, others)
    return inter / np.maximum(_area(box) + _area(others) - inter, 1e-9)


def nms(boxes: np.ndarray, scores: np.ndarray, iou_threshold: float) -> list[int]:
    """Greedy Non-Maximum Suppression. Returns kept indices, best first."""
    order = np.argsort(-scores)
    keep: list[int] = []
    while order.size:
        best = int(order[0])
        keep.append(best)
        if order.size == 1:
            break
        overlaps = iou(boxes[best], boxes[order[1:]])
        order = order[1:][overlaps <= iou_threshold]
    return keep


def _drop_contained(boxes: np.ndarray, scores: np.ndarray) -> list[int]:
    """Step 5: within one class, drop a box that lies mostly inside a bigger one."""
    areas = _area(boxes)
    keep: list[int] = []
    for i in np.argsort(-areas):
        inside = [_intersection(boxes[i], boxes[j:j + 1])[0] / max(areas[i], 1e-9) for j in keep]
        if not any(r >= CONTAINED_RATIO for r in inside):
            keep.append(int(i))
    return sorted(keep, key=lambda i: -scores[i])


def postprocess(
    output: np.ndarray, scale: float, pad_x: float, pad_y: float,
    orig_w: int, orig_h: int, conf_threshold: float, iou_threshold: float,
    class_names: list[str] = CLASS_NAMES,
    class_bars: dict[str, float] = CLASS_MIN_CONFIDENCE,
) -> list[Detection]:
    preds = output[0].T                      # (8400, 4 + n): cx, cy, w, h, class scores
    class_scores = preds[:, 4:]
    prompt_ids = np.argmax(class_scores, axis=1)
    confidences = class_scores[np.arange(len(prompt_ids)), prompt_ids]
    prompt_names = np.array(class_names)
    all_names = prompt_names[prompt_ids]

    # Runner-up furniture class of each box (a different app class than the winner).
    other = np.where(np.isin(prompt_names, list(FURNITURE))[None, :]
                     & (prompt_names[None, :] != all_names[:, None]), class_scores, -1.0)
    alt_ids = np.argmax(other, axis=1)
    alt_scores = other[np.arange(len(alt_ids)), alt_ids]
    alt_names = prompt_names[alt_ids]

    # Step 3: confidence, with each class's own bar (higher or lower than the default) and a
    # low one for surfaces, which only veto look-alike furniture.
    minimum = np.full(len(confidences), conf_threshold, dtype=np.float64)
    minimum[all_names == SURFACE] = min(SURFACE_MIN_CONFIDENCE, conf_threshold)
    for name, bar in class_bars.items():
        minimum[all_names == name] = bar
    mask = (confidences >= minimum) & (all_names != IGNORED)
    if not mask.any():
        return []                            # empty room

    boxes_cxcywh = preds[mask, :4]
    confidences = confidences[mask]
    names = all_names[mask]
    alt_names, alt_scores = alt_names[mask], alt_scores[mask]

    # Back to original-image pixel coordinates.
    xy1 = (boxes_cxcywh[:, :2] - boxes_cxcywh[:, 2:] / 2 - [pad_x, pad_y]) / scale
    xy2 = (boxes_cxcywh[:, :2] + boxes_cxcywh[:, 2:] / 2 - [pad_x, pad_y]) / scale
    boxes = np.concatenate([xy1, xy2], axis=1)
    boxes[:, [0, 2]] = boxes[:, [0, 2]].clip(0, orig_w)
    boxes[:, [1, 3]] = boxes[:, [1, 3]].clip(0, orig_h)
    valid = (boxes[:, 2] - boxes[:, 0] >= 1) & (boxes[:, 3] - boxes[:, 1] >= 1)
    boxes, confidences, names = boxes[valid], confidences[valid], names[valid]
    alt_names, alt_scores = alt_names[valid], alt_scores[valid]
    if not len(names):
        return []

    kept: list[int] = []
    for name in np.unique(names):            # steps 4-5, per app class
        idx = np.where(names == name)[0]
        after_nms = idx[nms(boxes[idx], confidences[idx], iou_threshold)]
        kept.extend(after_nms[_drop_contained(boxes[after_nms], confidences[after_nms])])
    kept_arr = np.array(kept, dtype=int)

    # Step 6: surface veto (before the cross-class NMS, which would let the higher score win).
    is_surface = names[kept_arr] == SURFACE
    surfaces, candidates = kept_arr[is_surface], kept_arr[~is_surface]
    if surfaces.size and candidates.size:
        keep = np.ones(candidates.size, dtype=bool)
        for k, c in enumerate(candidates):
            if names[c] in OPENINGS:
                continue                      # a window may be as big as a wall section
            if iou(boxes[c], boxes[surfaces]).max() >= SURFACE_VETO_IOU:
                keep[k] = False
        candidates = candidates[keep]
    if not candidates.size:
        return []
    final = candidates[nms(boxes[candidates], confidences[candidates], CROSS_CLASS_IOU)]  # step 7

    detections = [
        Detection(
            class_name=str(names[i]),
            bbox_x=round(float(boxes[i, 0]), 1),
            bbox_y=round(float(boxes[i, 1]), 1),
            bbox_width=round(float(boxes[i, 2] - boxes[i, 0]), 1),
            bbox_height=round(float(boxes[i, 3] - boxes[i, 1]), 1),
            confidence_score=round(float(confidences[i]), 3),
            alt_class_name=str(alt_names[i]) if alt_scores[i] >= ALT_MIN_CONFIDENCE else None,
            alt_confidence=round(float(alt_scores[i]), 3) if alt_scores[i] >= ALT_MIN_CONFIDENCE else None,
        )
        for i in final
    ]
    detections.sort(key=lambda d: d.confidence_score, reverse=True)
    return detections[:MAX_DETECTIONS]

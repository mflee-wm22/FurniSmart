"""Algorithm 2: Furniture Detection with YOLOv8n (RSW3 Section 4.5.2, FR4).

The COCO-pretrained YOLOv8n weights from Ultralytics are exported once to ONNX
(`scripts/export_yolo_onnx.py`) and run here with onnxruntime. This keeps the
same model and accuracy, but the server no longer needs PyTorch (~2 GB), which
does not fit Render's free tier (512 MB RAM).
"""

import logging
import threading
from dataclasses import dataclass
from pathlib import Path

import numpy as np
from PIL import Image

from app.core.errors import AppError, ErrorCode

logger = logging.getLogger(__name__)

INPUT_SIZE = 640
LETTERBOX_FILL = 114

# COCO class id -> name used across the app. Only furniture-relevant classes
# are kept (step 5b). "couch" is renamed "sofa" to match the RSW3 wording.
FURNITURE_CLASSES: dict[int, str] = {
    56: "chair",
    57: "sofa",
    58: "potted plant",
    59: "bed",
    60: "dining table",
    62: "tv",
}


@dataclass(frozen=True)
class Detection:
    class_name: str
    bbox_x: float       # pixels in the original image, top-left origin
    bbox_y: float
    bbox_width: float
    bbox_height: float
    confidence_score: float


class FurnitureDetector:
    """Loads the ONNX model lazily and once per process (thread-safe)."""

    def __init__(self, model_path: str, confidence_threshold: float = 0.5, iou_threshold: float = 0.45):
        self.model_path = Path(model_path)
        self.confidence_threshold = confidence_threshold
        self.iou_threshold = iou_threshold
        self._session = None
        self._input_name: str | None = None
        self._lock = threading.Lock()

    def _load(self):
        if self._session is not None:
            return self._session
        with self._lock:
            if self._session is None:
                if not self.model_path.is_file():
                    logger.error("YOLO model not found at %s", self.model_path)
                    raise AppError(ErrorCode.MODEL_UNAVAILABLE, 503)
                import onnxruntime as ort  # imported lazily: keeps unit tests and startup light

                options = ort.SessionOptions()
                options.intra_op_num_threads = 1  # free tier = 0.1 vCPU; more threads only adds contention
                options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                session = ort.InferenceSession(str(self.model_path), options,
                                               providers=["CPUExecutionProvider"])
                self._input_name = session.get_inputs()[0].name
                self._session = session
                logger.info("YOLO model loaded from %s", self.model_path)
        return self._session

    @property
    def is_loaded(self) -> bool:
        return self._session is not None

    def warm_up(self) -> None:
        try:
            self.detect(Image.new("RGB", (INPUT_SIZE, INPUT_SIZE), (128, 128, 128)))
        except AppError:
            logger.warning("YOLO warm-up skipped: model unavailable")

    def detect(self, image: Image.Image) -> list[Detection]:
        session = self._load()
        tensor, scale, pad_x, pad_y = letterbox(image)
        output = session.run(None, {self._input_name: tensor})[0]  # (1, 84, 8400)
        return postprocess(
            output, scale, pad_x, pad_y, image.width, image.height,
            self.confidence_threshold, self.iou_threshold,
        )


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


def iou(box: np.ndarray, others: np.ndarray) -> np.ndarray:
    """IoU between one [x1,y1,x2,y2] box and an (N,4) array."""
    x1 = np.maximum(box[0], others[:, 0])
    y1 = np.maximum(box[1], others[:, 1])
    x2 = np.minimum(box[2], others[:, 2])
    y2 = np.minimum(box[3], others[:, 3])
    inter = np.clip(x2 - x1, 0, None) * np.clip(y2 - y1, 0, None)
    area = (box[2] - box[0]) * (box[3] - box[1])
    areas = (others[:, 2] - others[:, 0]) * (others[:, 3] - others[:, 1])
    return inter / np.maximum(area + areas - inter, 1e-9)


def nms(boxes: np.ndarray, scores: np.ndarray, iou_threshold: float) -> list[int]:
    """Step 4: greedy Non-Maximum Suppression."""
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


def postprocess(
    output: np.ndarray, scale: float, pad_x: float, pad_y: float,
    orig_w: int, orig_h: int, conf_threshold: float, iou_threshold: float,
) -> list[Detection]:
    preds = output[0].T                      # (8400, 84): cx, cy, w, h, 80 class scores
    class_scores = preds[:, 4:]
    class_ids = np.argmax(class_scores, axis=1)
    confidences = class_scores[np.arange(len(class_ids)), class_ids]

    furniture_ids = np.array(list(FURNITURE_CLASSES))
    mask = (confidences >= conf_threshold) & np.isin(class_ids, furniture_ids)  # step 5
    if not mask.any():
        return []  # step 6: empty room

    boxes_cxcywh = preds[mask, :4]
    confidences = confidences[mask]
    class_ids = class_ids[mask]

    # Back to original-image pixel coordinates.
    xy1 = (boxes_cxcywh[:, :2] - boxes_cxcywh[:, 2:] / 2 - [pad_x, pad_y]) / scale
    xy2 = (boxes_cxcywh[:, :2] + boxes_cxcywh[:, 2:] / 2 - [pad_x, pad_y]) / scale
    boxes = np.concatenate([xy1, xy2], axis=1)
    boxes[:, [0, 2]] = boxes[:, [0, 2]].clip(0, orig_w)
    boxes[:, [1, 3]] = boxes[:, [1, 3]].clip(0, orig_h)

    detections: list[Detection] = []
    for cid in np.unique(class_ids):          # class-aware NMS, like Ultralytics
        idx = np.where(class_ids == cid)[0]
        for k in nms(boxes[idx], confidences[idx], iou_threshold):
            x1, y1, x2, y2 = boxes[idx[k]]
            if x2 - x1 < 1 or y2 - y1 < 1:
                continue
            detections.append(Detection(
                class_name=FURNITURE_CLASSES[int(cid)],
                bbox_x=round(float(x1), 1),
                bbox_y=round(float(y1), 1),
                bbox_width=round(float(x2 - x1), 1),
                bbox_height=round(float(y2 - y1), 1),
                confidence_score=round(float(confidences[idx[k]]), 3),
            ))
    detections.sort(key=lambda d: d.confidence_score, reverse=True)
    return detections

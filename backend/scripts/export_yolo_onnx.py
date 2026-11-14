"""One-time step: download the COCO-pretrained YOLOv8n and export it to ONNX.

Run this on your own computer (NOT on Render):

    cd backend
    python -m venv .venv-export
    .venv-export\\Scripts\\activate          (Windows)   |   source .venv-export/bin/activate
    pip install ultralytics onnx
    python scripts/export_yolo_onnx.py

It writes backend/models/yolov8n.onnx (~12 MB). Commit that file; Render then
serves it with onnxruntime without needing PyTorch.

Licence note: Ultralytics YOLOv8 code and weights are AGPL-3.0. That is fine
for an academic project; a commercial release needs an Ultralytics licence.
"""

import shutil
from pathlib import Path

from ultralytics import YOLO

MODELS_DIR = Path(__file__).resolve().parent.parent / "models"


def main() -> None:
    MODELS_DIR.mkdir(exist_ok=True)
    model = YOLO("yolov8n.pt")  # downloads COCO weights on first run
    exported = Path(model.export(format="onnx", imgsz=640, opset=12, dynamic=False, simplify=False))
    target = MODELS_DIR / "yolov8n.onnx"
    shutil.move(str(exported), target)
    print(f"Saved {target} ({target.stat().st_size / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()

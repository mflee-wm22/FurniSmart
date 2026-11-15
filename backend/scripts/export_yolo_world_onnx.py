"""One-time step: export YOLO-World (open-vocabulary) with FurniSmart's furniture
classes baked in, as ONNX.

YOLO-World detects classes described by text. The text is encoded once here
with CLIP, so the exported ONNX model only needs the image at runtime and the
server still needs no PyTorch.

Run on your own computer (NOT on Render):

    cd backend
    .venv-export\\Scripts\\activate
    pip install ultralytics onnx
    python scripts/export_yolo_world_onnx.py

Writes backend/models/yolo_world_furniture.onnx and prints the class list.
The class order MUST match WORLD_CLASSES in app/ai/furniture_detection.py.
"""

import shutil
import sys
from pathlib import Path

from ultralytics import YOLO

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from app.ai.furniture_classes import WORLD_PROMPTS  # noqa: E402

MODELS_DIR = ROOT / "models"
WEIGHTS = "yolov8s-worldv2.pt"


def main() -> None:
    MODELS_DIR.mkdir(exist_ok=True)
    model = YOLO(WEIGHTS)
    model.set_classes(WORLD_PROMPTS)
    exported = Path(model.export(format="onnx", imgsz=640, opset=12, dynamic=False, simplify=True))
    target = MODELS_DIR / "yolo_world_furniture.onnx"
    shutil.move(str(exported), target)
    print(f"Saved {target} ({target.stat().st_size / 1e6:.1f} MB) with {len(WORLD_PROMPTS)} classes")


if __name__ == "__main__":
    main()

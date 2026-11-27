"""FurniSmart AI helper: a second free Render web service (512 MB) next to the main API.

The main API already holds the detector and the cut-out model, which leaves too little memory
for a good inpainting model. This service runs only that one:

  POST /inpaint   LaMa (big-lama, Apache-2.0, ONNX port by Carve) erases furniture: send a crop of
                  the photo (PNG/JPEG) and a mask (PNG, white = erase); get the filled crop (PNG).

Memory: the model is prepared at build time (prepare_model.py) so its weights stay in a file that
is memory-mapped, and it runs at 256 px (LaMa's training size). Measured on Linux: ~250 MB of the
service's own memory, plus the 200 MB weight file that the system can drop and re-read.

Every call except GET / needs the shared key in the X-Key header (FURNISMART_KEY here, the same
value as STAGING_AI_KEY on the main API). Nothing is stored: photos are only held in memory.
"""

import ctypes
import hmac
import io
import os
import threading
from pathlib import Path

import numpy as np
import onnxruntime as ort
from fastapi import FastAPI, File, Header, HTTPException, UploadFile
from fastapi.responses import Response
from PIL import Image

KEY = os.environ.get("FURNISMART_KEY", "")
SIZE = int(os.environ.get("LAMA_SIZE", "256"))
MODEL = Path(os.environ.get("LAMA_MODEL", Path(__file__).with_name("model") / "lama_lean.onnx"))
MAX_BYTES = 8 * 1024 * 1024

app = FastAPI(title="FurniSmart AI helper", docs_url=None, redoc_url=None)
_lama: ort.InferenceSession | None = None
_lock = threading.Lock()


def lama() -> ort.InferenceSession:
    global _lama
    if _lama is None:
        options = ort.SessionOptions()
        options.intra_op_num_threads = 1
        options.enable_cpu_mem_arena = False      # give memory back after each photo
        options.enable_mem_pattern = False
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL  # done at build
        _lama = ort.InferenceSession(str(MODEL), options, providers=["CPUExecutionProvider"])
    return _lama


def _trim() -> None:
    try:
        ctypes.CDLL("libc.so.6").malloc_trim(0)
    except OSError:
        pass


def check(key: str | None) -> None:
    if not KEY or not key or not hmac.compare_digest(key, KEY):
        raise HTTPException(status_code=401, detail="Wrong key")


async def read_image(file: UploadFile, mode: str) -> Image.Image:
    data = await file.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise HTTPException(status_code=413, detail="Too large")
    try:
        with Image.open(io.BytesIO(data)) as img:
            return img.convert(mode)
    except Exception as e:  # noqa: BLE001
        raise HTTPException(status_code=400, detail="Not an image") from e


@app.get("/")
def health() -> dict:
    return {"status": "ok", "model": _lama is not None, "size": SIZE}


@app.post("/inpaint")
async def inpaint(image: UploadFile = File(...), mask: UploadFile = File(...),
                  x_key: str | None = Header(default=None)) -> Response:
    check(x_key)
    img = await read_image(image, "RGB")
    hole = await read_image(mask, "L")
    if hole.size != img.size:
        hole = hole.resize(img.size, Image.NEAREST)
    w, h = img.size
    x = np.asarray(img.resize((SIZE, SIZE), Image.LANCZOS), np.float32) / 255
    m = (np.asarray(hole.resize((SIZE, SIZE), Image.NEAREST)) > 127).astype(np.float32)
    with _lock:
        out = lama().run(None, {"image": x.transpose(2, 0, 1)[None], "mask": m[None, None]})[0][0]
    _trim()
    out = out.transpose(1, 2, 0)
    if out.max() <= 1.5:
        out = out * 255
    filled = Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).resize((w, h), Image.BICUBIC)
    # Only the hole changes.
    result = Image.composite(filled, img, hole.point(lambda v: 255 if v > 127 else 0))
    buf = io.BytesIO()
    result.save(buf, format="PNG")
    return Response(content=buf.getvalue(), media_type="image/png")


@app.on_event("startup")
def warm() -> None:
    if MODEL.is_file():
        lama()          # load once at start (fast: the weights are only mapped)

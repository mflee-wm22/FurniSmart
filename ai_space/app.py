"""FurniSmart AI helper (Hugging Face Space, free CPU, 16 GB).

The main API on Render has 512 MB of memory: enough for detection and the colour tools, not for
the big pretrained models that make the photo view of the plan look right. This small service
runs them:

  POST /inpaint   LaMa (big-lama, Apache-2.0, ONNX port by Carve) erases furniture: send a crop of
                  the photo (PNG/JPEG) and a mask (PNG, white = erase); get the filled crop (PNG).

Every call except GET / needs the shared key in the X-Key header (the Space secret FURNISMART_KEY;
the same value is set on Render). Nothing is stored: photos are only held in memory for the call.
"""

import hmac
import io
import os

import numpy as np
import onnxruntime as ort
from fastapi import FastAPI, File, Header, HTTPException, UploadFile
from fastapi.responses import Response
from PIL import Image

KEY = os.environ.get("FURNISMART_KEY", "")
SIZE = 512
MAX_BYTES = 8 * 1024 * 1024

app = FastAPI(title="FurniSmart AI helper", docs_url=None, redoc_url=None)
_lama: ort.InferenceSession | None = None


def lama() -> ort.InferenceSession:
    global _lama
    if _lama is None:
        from huggingface_hub import hf_hub_download

        path = hf_hub_download("Carve/LaMa-ONNX", "lama_fp32.onnx")
        _lama = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
    return _lama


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
    return {"status": "ok", "models": {"lama": _lama is not None}}


@app.post("/inpaint")
async def inpaint(image: UploadFile = File(...), mask: UploadFile = File(...),
                  x_key: str | None = Header(default=None)) -> Response:
    check(x_key)
    img = await read_image(image, "RGB")
    hole = await read_image(mask, "L")
    if hole.size != img.size:
        hole = hole.resize(img.size, Image.NEAREST)
    w, h = img.size
    x = np.asarray(img.resize((SIZE, SIZE), Image.BICUBIC), np.float32) / 255
    m = (np.asarray(hole.resize((SIZE, SIZE), Image.NEAREST)) > 127).astype(np.float32)
    out = lama().run(None, {"image": x.transpose(2, 0, 1)[None], "mask": m[None, None]})[0][0].transpose(1, 2, 0)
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
    lama()          # download and load once at start, so the first photo is not slow

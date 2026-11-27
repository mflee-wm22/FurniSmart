# FurniSmart AI helper

A small service next to the main API. The main API (Render free, 512 MB) already holds the
detector and the cut-out model, so it calls this service for the inpainting model it has no room
for:

* `POST /inpaint` — [LaMa](https://github.com/advimman/lama) (Apache-2.0; ONNX port
  [Carve/LaMa-ONNX](https://huggingface.co/Carve/LaMa-ONNX)) erases furniture that the user moved
  or removed on the plan. Form fields `image` (crop of the photo) and `mask` (white = erase);
  answers the filled crop as PNG.
* `GET /` — health check.

Calls need the shared key in the `X-Key` header. Nothing is stored.

## Memory

`prepare_model.py` runs while the Docker image is built: it downloads LaMa, makes its input size
free and saves an optimised copy whose weights sit in a separate file. At run time that file is
memory-mapped and the model runs at 256 px (LaMa's training size). Measured on Linux: the build
step peaks at ~360 MB; the service uses ~120 MB idle and ~300 MB of its own memory while filling,
plus the 204 MB weight file, which the system can drop and read again.

## Deploy on Render (free)

Dashboard → **New → Web Service** → this GitHub repository, then:

| Setting | Value |
|---|---|
| Name | `furnismart-ai` |
| Language | Docker |
| Root Directory | `ai_helper` |
| Region | Singapore |
| Instance Type | Free |
| Health Check Path | `/` (Advanced) |
| Environment | `FURNISMART_KEY` = a long random string |

Then on the main API service (`furnismart-api`) add `STAGING_AI_URL` = this service's URL (e.g.
`https://furnismart-ai.onrender.com`) and `STAGING_AI_KEY` = the same random string. Without them
the main API simply uses its own simpler fill.

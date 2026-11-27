---
title: FurniSmart AI helper
emoji: 🛋️
colorFrom: yellow
colorTo: gray
sdk: docker
app_port: 7860
pinned: false
license: apache-2.0
short_description: Inpainting (LaMa) for the FurniSmart app's photo view
---

# FurniSmart AI helper

A small service for the FurniSmart final-year-project app. The main API (Render, 512 MB) calls it
for the heavy pretrained models it cannot hold in memory:

* `POST /inpaint` — [LaMa](https://github.com/advimman/lama) (Apache-2.0; ONNX port
  [Carve/LaMa-ONNX](https://huggingface.co/Carve/LaMa-ONNX)) erases furniture that the user moved
  or removed on the plan.

Calls need the shared key in the `X-Key` header (Space secret `FURNISMART_KEY`). Nothing is stored.
The source lives in the app's repository under `ai_space/`; deploy with `scripts/deploy_ai_space.py`.

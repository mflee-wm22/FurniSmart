# models/

`yolov8n.onnx` goes here. Create it once with:

```
python scripts/export_yolo_onnx.py
```

and commit it (about 12 MB).

The colour preview also uses MobileSAM (MIT licence, https://github.com/ChaoningZhang/MobileSAM),
re-exported at 512 px input (the original 1024 px needs too much memory for the 512 MB server):
`mobile_sam_encoder_512.onnx` (28 MB) and `mobile_sam_decoder_512.onnx` (16 MB). Re-create with
`python scripts/export_mobile_sam_onnx.py mobile_sam.pt 512 models` in an environment with
torch, timm and https://github.com/ChaoningZhang/MobileSAM installed (weights: weights/mobile_sam.pt there).
Without them the preview falls back to GrabCut. Without this file the API still starts, but
`/v1/rooms/analyze` returns `MODEL_UNAVAILABLE` (HTTP 503).

The photo view of the plan (app/ai/staging.py) erases moved or removed furniture with MI-GAN
(Picsart AI Research, ICCV 2023, MIT licence): `migan_pipeline_v2.onnx` (28 MB), the ONNX pipeline
published at https://huggingface.co/andraniksargsyan/migan. Without it OpenCV's Telea
inpainting is used instead.

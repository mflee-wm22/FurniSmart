# models/

`yolov8n.onnx` goes here. Create it once with:

```
python scripts/export_yolo_onnx.py
```

and commit it (about 12 MB).

The colour preview also uses MobileSAM (MIT licence, https://github.com/ChaoningZhang/MobileSAM),
ONNX export from https://huggingface.co/Acly/MobileSAM:
`mobile_sam_image_encoder.onnx` (28 MB) and `sam_mask_decoder_single.onnx` (16 MB).
Without them the preview falls back to GrabCut. Without this file the API still starts, but
`/v1/rooms/analyze` returns `MODEL_UNAVAILABLE` (HTTP 503).

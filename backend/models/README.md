# models/

`yolov8n.onnx` goes here. Create it once with:

```
python scripts/export_yolo_onnx.py
```

and commit it (about 12 MB). Without this file the API still starts, but
`/v1/rooms/analyze` returns `MODEL_UNAVAILABLE` (HTTP 503).

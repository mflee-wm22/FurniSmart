"""Build step (run once while the image is built): download LaMa and make the lean copy the helper runs.

1. Download big-lama as ONNX (Carve/LaMa-ONNX, Apache-2.0); its input is fixed at 512 x 512.
2. Write it out unchanged with the weights in a separate file (ONNX Runtime, no optimisation).
3. Make the input size free (only the small graph file is edited), so it can run at 256 px.
4. Let ONNX Runtime do its basic, hardware-independent optimisation once and save the result,
   weights again in a separate file. At run time that file is memory-mapped: the weights do not
   take the server's memory, the system reads them from disk as needed.

Every step stays well under 512 MB, so it also builds on small build machines.

    python prepare_model.py [out_dir] [--source lama_fp32.onnx]
"""

import gc
import shutil
import sys
from pathlib import Path

import onnx
import onnxruntime as ort


def _save_with_external_weights(src: Path, dst: Path, level: ort.GraphOptimizationLevel) -> None:
    options = ort.SessionOptions()
    options.graph_optimization_level = level
    options.optimized_model_filepath = str(dst)
    options.add_session_config_entry("session.optimized_model_external_initializers_file_name",
                                     dst.stem + ".data")
    options.add_session_config_entry("session.optimized_model_external_initializers_min_size_in_bytes",
                                     "1024")
    ort.InferenceSession(str(src), options, providers=["CPUExecutionProvider"])
    gc.collect()


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    out = Path(args[0] if args else "model").resolve()
    if "--source" in sys.argv:
        source = Path(sys.argv[sys.argv.index("--source") + 1])
    else:
        from huggingface_hub import hf_hub_download

        source = Path(hf_hub_download("Carve/LaMa-ONNX", "lama_fp32.onnx"))
    work = out / "work"
    work.mkdir(parents=True, exist_ok=True)

    split = work / "lama_split.onnx"
    _save_with_external_weights(source, split, ort.GraphOptimizationLevel.ORT_DISABLE_ALL)

    graph = onnx.load(str(split), load_external_data=False)
    for value in list(graph.graph.input) + list(graph.graph.output):
        dims = value.type.tensor_type.shape.dim
        dims[2].dim_param, dims[3].dim_param = "height", "width"
    del graph.graph.value_info[:]           # sizes worked out for 512 px no longer hold
    free = work / "lama_free.onnx"
    onnx.save(graph, str(free))
    del graph                               # it still reads its weights from lama_split.data

    _save_with_external_weights(free, out / "lama_lean.onnx", ort.GraphOptimizationLevel.ORT_ENABLE_BASIC)
    shutil.rmtree(work)
    for p in sorted(out.iterdir()):
        print(f"{p.name}: {p.stat().st_size / 1e6:.1f} MB")


if __name__ == "__main__":
    main()

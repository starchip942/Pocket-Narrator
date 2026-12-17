#!/usr/bin/env python3
"""Download Kokoro and make the FP16 copy that gets bundled inside the app.

    python3 scripts/fetch_kokoro.py            # -> BundledModels/Kokoro-FP16/

Needs the `onnx` and `numpy` Python packages for the FP16 step (pip install onnx numpy).

What goes in the folder:
  - Kokoro v1.0, the full model as ONNX, from csukuangfj/kokoro-multi-lang-v1_0 (sherpa-onnx's export of
    hexgrad/Kokoro-82M, Apache-2.0): model, voices.bin (54 voices), tokens.txt, LICENSE.
    Its big weights are stored as FP16 (model.fp16.onnx, about 163 MB instead of 326 MB). A Cast node turns each
    one back into FP32 when the model loads, so the math, and the sound, stay the same as the original.
  - Kokoro's word guesser from aufklarer/Kokoro-82M-CoreML (Apache-2.0): the misaki dictionaries and a small
    neural model (Core ML, CPU) for words they don't have. Only these files; not that repo's speech model.

Both repos are pinned to one revision, so every build bundles the exact same files. Already-complete files are
skipped; sizes are verified.
"""
import fnmatch
import json
import os
import shutil
import sys
import urllib.request

SOURCES = [
    ("csukuangfj/kokoro-multi-lang-v1_0", "f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b",
     ["model.onnx", "voices.bin", "tokens.txt", "LICENSE"]),
    ("aufklarer/Kokoro-82M-CoreML", "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4",
     ["G2PEncoder.mlmodelc/*", "G2PDecoder.mlmodelc/*", "vocab_index.json", "g2p_vocab.json",
      "us_gold.json", "us_silver.json"]),
]
# Files from the older Core ML build that aren't used any more.
OLD = ["kokoro_5s.mlmodelc", "voices", "config.json", "README.md", "dict_de.json"]

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(ROOT, "BundledModels", "Kokoro-FP16")
FP32 = os.path.join(DEST, "model.onnx")
FP16 = os.path.join(DEST, "model.fp16.onnx")


def download(repo, revision, patterns):
    api = f"https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true"
    with urllib.request.urlopen(api, timeout=60) as r:
        info = json.load(r)
    # fnmatch's "*" also matches "/", so "x.mlmodelc/*" covers nested files.
    files = [(s["rfilename"], s.get("size")) for s in info["siblings"]
             if any(fnmatch.fnmatch(s["rfilename"], p) for p in patterns)]
    missing = [p for p in patterns if not any(fnmatch.fnmatch(n, p) for n, _ in files)]
    if missing:
        raise SystemExit(f"error: {repo} is missing {missing}")
    total = sum(sz or 0 for _, sz in files)
    print(f"{repo}@{revision[:12]}: {len(files)} files, {total / 1e6:.0f} MB")
    for name, size in files:
        path = os.path.join(DEST, *name.split("/"))
        if name == "model.onnx" and os.path.exists(FP16):
            continue  # already converted
        if size is not None and os.path.exists(path) and os.path.getsize(path) == size:
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        url = f"https://huggingface.co/{repo}/resolve/{revision}/{name}"
        tmp = path + ".part"
        with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        if size is not None and os.path.getsize(tmp) != size:
            raise SystemExit(f"error: size mismatch for {name}")
        os.replace(tmp, path)
        print(f"  {name} ({os.path.getsize(path) / 1e6:.1f} MB)")


def weights_to_fp16(src, dst):
    """Store float32 weights with 1024+ values as float16, each followed by a Cast back to float32."""
    try:
        import numpy as np
        import onnx
        from onnx import TensorProto, helper, numpy_helper
    except ImportError:
        raise SystemExit("error: the FP16 step needs: pip install onnx numpy")
    model = onnx.load(src)
    graph = model.graph
    inits, casts = [], []
    for init in graph.initializer:
        if init.data_type == TensorProto.FLOAT and int(np.prod(init.dims)) >= 1024:
            values = numpy_helper.to_array(init)
            if np.abs(values).max() < 65000:  # fits FP16
                half = numpy_helper.from_array(values.astype(np.float16), init.name + "_fp16")
                inits.append(half)
                casts.append(helper.make_node("Cast", [half.name], [init.name], to=TensorProto.FLOAT,
                                              name=init.name + "_cast"))
                continue
        inits.append(init)
    del graph.initializer[:]
    graph.initializer.extend(inits)
    nodes = list(graph.node)
    del graph.node[:]
    graph.node.extend(casts + nodes)
    onnx.checker.check_model(model)
    tmp = dst + ".part"
    onnx.save(model, tmp)
    os.replace(tmp, dst)
    print(f"  model.fp16.onnx ({os.path.getsize(dst) / 1e6:.1f} MB, {len(casts)} weights as FP16)")


def main() -> int:
    os.makedirs(DEST, exist_ok=True)
    for name in OLD:
        path = os.path.join(DEST, name)
        if os.path.isdir(path):
            shutil.rmtree(path)
        elif os.path.exists(path):
            os.remove(path)
    for repo, revision, patterns in SOURCES:
        download(repo, revision, patterns)
    if not os.path.exists(FP16):
        weights_to_fp16(FP32, FP16)
    if os.path.exists(FP32):
        os.remove(FP32)
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())

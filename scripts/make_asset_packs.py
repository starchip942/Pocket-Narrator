#!/usr/bin/env python3
"""Build Kokoro's three Apple-hosted asset packs (Background Assets, iOS/macOS 26).

    python3 scripts/make_asset_packs.py            # -> build/asset-packs/*.aar  (macOS with Xcode 26: needs ba-package)
    python3 scripts/make_asset_packs.py --no-pack  # only the folders and manifests (any OS)

Needs `onnx` and `numpy` for the FP16 copy (pip install onnx numpy).

Packs (IDs and paths must match ModelCatalog in TTSCore):
  KokoroFP16  essential: installs with the app (first install only)  KokoroFP16/model.fp16.onnx  163 MB
  KokoroFP32  on demand                                               KokoroFP32/model.onnx       326 MB
  KokoroINT8  on demand                                               KokoroINT8/model.int8.onnx  114 MB

FP32 and 8-bit are sherpa-onnx's files (csukuangfj, Apache-2.0), pinned. FP16 is made here from FP32: the big
weights are stored as FP16 and a Cast turns each back into FP32 when the model loads, so it sounds the same at half
the size. Voices and the word guesser are bundled in the app instead (scripts/fetch_kokoro.py).
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = os.path.join(ROOT, "build", "asset-packs")
SRC = os.path.join(WORK, "src")  # the packs' shared folder (paths in the manifests are relative to it)

FP32_REPO = ("csukuangfj/kokoro-multi-lang-v1_0", "f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b", "model.onnx", 325_560_556,
             "b40f62b166ac8164b0627ef48a0b358eda0985e272fb03ef5252e7206305da11")
INT8_REPO = ("csukuangfj/kokoro-int8-multi-lang-v1_0", "57adb37fc0e8d4bd430cfc1b8f8c2294945b9af2", "model.int8.onnx",
             114_202_993, "75635ea3b85a32d00094dcdd61a258aba87c160f7c264c304a7b3ae9d734195e")

PACKS = [
    ("KokoroFP32", "KokoroFP32/model.onnx", {"onDemand": {}}),
    ("KokoroFP16", "KokoroFP16/model.fp16.onnx", {"essential": {"installationEventTypes": ["firstInstallation"]}}),
    ("KokoroINT8", "KokoroINT8/model.int8.onnx", {"onDemand": {}}),
]


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            digest.update(chunk)
    return digest.hexdigest()


def fetch(repo, revision, name, size, expected, dest):
    if os.path.exists(dest) and os.path.getsize(dest) == size and sha256(dest) == expected:
        return
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    url = f"https://huggingface.co/{repo}/resolve/{revision}/{name}"
    tmp = dest + ".part"
    with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
        shutil.copyfileobj(r, f, 1 << 20)
    if os.path.getsize(tmp) != size or sha256(tmp) != expected:
        raise SystemExit(f"error: {repo}/{name} isn't the file it should be (size or SHA-256)")
    os.replace(tmp, dest)
    print(f"  {repo}/{name} ({size / 1e6:.0f} MB)")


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
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    tmp = dst + ".part"
    onnx.save(model, tmp)
    os.replace(tmp, dst)
    print(f"  KokoroFP16/model.fp16.onnx ({os.path.getsize(dst) / 1e6:.0f} MB, {len(casts)} weights as FP16)")


def main() -> int:
    pack = "--no-pack" not in sys.argv
    fp32 = os.path.join(SRC, "KokoroFP32", "model.onnx")
    fp16 = os.path.join(SRC, "KokoroFP16", "model.fp16.onnx")
    int8 = os.path.join(SRC, "KokoroINT8", "model.int8.onnx")
    fetch(*FP32_REPO, fp32)
    fetch(*INT8_REPO, int8)
    if not os.path.exists(fp16):
        weights_to_fp16(fp32, fp16)
    for pack_id, path, policy in PACKS:
        manifest = {"assetPackID": pack_id, "downloadPolicy": policy, "fileSelectors": [{"file": path}],
                    "platforms": ["iOS", "macOS"]}
        manifest_path = os.path.join(WORK, f"{pack_id}.json")
        with open(manifest_path, "w") as f:
            json.dump(manifest, f, indent=2)
        if pack:
            out = os.path.join(WORK, f"{pack_id}.aar")
            subprocess.run(["xcrun", "ba-package", manifest_path, "-o", out], cwd=SRC, check=True)
            print(f"  {pack_id}.aar ({os.path.getsize(out) / 1e6:.0f} MB)")
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())

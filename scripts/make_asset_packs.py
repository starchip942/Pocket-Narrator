#!/usr/bin/env python3
"""Build the Apple-hosted asset packs for Kokoro's two optional versions (Background Assets, iOS 26).

    python3 scripts/make_asset_packs.py            # -> build/asset-packs/*.aar  (macOS with Xcode 26: needs ba-package)
    python3 scripts/make_asset_packs.py --no-pack  # only the folders and manifests (any OS)

Packs (IDs and paths must match ModelCatalog in TTSCore):
  KokoroFP32  on demand  KokoroFP32/model.onnx       326 MB
  KokoroINT8  on demand  KokoroINT8/model.int8.onnx  114 MB

Both are sherpa-onnx's files (csukuangfj, Apache-2.0), pinned. The default version, FP16, is inside the app with the
voices and the word guesser (scripts/fetch_kokoro.py). Until build 21 it was a pack too, KokoroFP16.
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


def main() -> int:
    pack = "--no-pack" not in sys.argv
    fp32 = os.path.join(SRC, "KokoroFP32", "model.onnx")
    int8 = os.path.join(SRC, "KokoroINT8", "model.int8.onnx")
    fetch(*FP32_REPO, fp32)
    fetch(*INT8_REPO, int8)
    for pack_id, path, policy in PACKS:
        manifest = {"assetPackID": pack_id, "downloadPolicy": policy, "fileSelectors": [{"file": path}],
                    "platforms": ["iOS"]}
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

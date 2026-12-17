#!/usr/bin/env python3
"""Download the Kokoro files bundled inside the app: voices, sound list and the word guesser.

    python3 scripts/fetch_kokoro.py            # -> BundledModels/Kokoro/

Standard library only, so it runs on macOS, Linux and Windows. The model itself isn't bundled: each version
(FP32, FP16, 8-bit) is an Apple-hosted asset pack (scripts/make_asset_packs.py), and FP32 installs with the app.

What goes in the folder:
  - From csukuangfj/kokoro-multi-lang-v1_0 (sherpa-onnx's export of hexgrad/Kokoro-82M, Apache-2.0):
    voices.bin (54 voices), tokens.txt, LICENSE.
  - Kokoro's word guesser from aufklarer/Kokoro-82M-CoreML (Apache-2.0): the misaki dictionaries and a small
    neural model (Core ML, CPU) for words they don't have.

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
     ["voices.bin", "tokens.txt", "LICENSE"]),
    ("aufklarer/Kokoro-82M-CoreML", "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4",
     ["G2PEncoder.mlmodelc/*", "G2PDecoder.mlmodelc/*", "vocab_index.json", "g2p_vocab.json",
      "us_gold.json", "us_silver.json"]),
]
# Files from the older Core ML build that aren't used any more.
OLD = ["kokoro_5s.mlmodelc", "voices", "config.json", "README.md", "dict_de.json", "model.fp16.onnx", "model.onnx"]

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(ROOT, "BundledModels", "Kokoro")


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
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())

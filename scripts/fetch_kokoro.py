#!/usr/bin/env python3
"""Download the Kokoro FP16 Core ML files that get bundled inside the app.

    python3 scripts/fetch_kokoro.py            # -> BundledModels/Kokoro-FP16/

Source: https://huggingface.co/aufklarer/Kokoro-82M-CoreML (Apache-2.0), pinned to one revision
so every build bundles the exact same model. Standard library only, so it runs on macOS, Linux
and Windows. Already-complete files are skipped; sizes are verified.
"""
import fnmatch
import json
import os
import sys
import urllib.request

REPO = "aufklarer/Kokoro-82M-CoreML"
REVISION = "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4"  # pinned: same model in every build
PATTERNS = [
    "kokoro_5s.mlmodelc/*",
    "G2PEncoder.mlmodelc/*",
    "G2PDecoder.mlmodelc/*",
    "vocab_index.json",
    "g2p_vocab.json",
    "us_gold.json",
    "us_silver.json",
    "dict_de.json",
    "voices/*.json",
    "config.json",
    "README.md",  # model card + license notice travel with the files
]

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(ROOT, "BundledModels", "Kokoro-FP16")


def wanted(name: str) -> bool:
    # fnmatch's "*" also matches "/", so "x.mlmodelc/*" covers nested files.
    return any(fnmatch.fnmatch(name, p) for p in PATTERNS)


def main() -> int:
    api = f"https://huggingface.co/api/models/{REPO}/revision/{REVISION}?blobs=true"
    with urllib.request.urlopen(api, timeout=60) as r:
        info = json.load(r)
    files = [(s["rfilename"], s.get("size")) for s in info["siblings"] if wanted(s["rfilename"])]
    if not any(n.startswith("kokoro_5s.mlmodelc/") for n, _ in files):
        print("error: model files not found in repo listing", file=sys.stderr)
        return 1

    total = sum(sz or 0 for _, sz in files)
    print(f"{REPO}@{info.get('sha', REVISION)[:12]}: {len(files)} files, {total / 1e6:.0f} MB -> {DEST}")
    for name, size in files:
        path = os.path.join(DEST, *name.split("/"))
        if size is not None and os.path.exists(path) and os.path.getsize(path) == size:
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        url = f"https://huggingface.co/{REPO}/resolve/{REVISION}/{name}"
        tmp = path + ".part"
        with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
            while True:
                block = r.read(1 << 20)
                if not block:
                    break
                f.write(block)
        if size is not None and os.path.getsize(tmp) != size:
            print(f"error: size mismatch for {name}", file=sys.stderr)
            return 1
        os.replace(tmp, path)
        print(f"  {name} ({os.path.getsize(path) / 1e6:.1f} MB)")
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())

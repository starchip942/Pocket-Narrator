#!/usr/bin/env python3
"""Download the Kokoro files bundled inside the app: voices, sound list, the word guesser and the upscaler.

    python3 scripts/fetch_kokoro.py            # -> BundledModels/Kokoro/
    python3 scripts/fetch_kokoro.py --lavasr   # only LavaSR (the tests and make_samples.py)

Standard library only, so it runs on macOS, Linux and Windows. The model itself isn't bundled: each version
(FP32, FP16, 8-bit) is an Apple-hosted asset pack (scripts/make_asset_packs.py), and FP16 installs with the app.

What goes in the folder:
  - From csukuangfj/kokoro-multi-lang-v1_0 (sherpa-onnx's export of hexgrad/Kokoro-82M, Apache-2.0):
    voices.bin (54 voices), tokens.txt, LICENSE.
  - Kokoro's word guesser from aufklarer/Kokoro-82M-CoreML (Apache-2.0): the misaki dictionaries and a small
    neural model (Core ML, CPU) for words they don't have.
  - misaki's British dictionaries from hexgrad/misaki (Apache-2.0), for the British voices.
  - LavaSR v2 from YatharthS/LavaSR (Apache-2.0): adds the high sounds Kokoro lacks (TTSCore/VoiceUpscaler.swift).
    Stored here as FP16 in a safetensors file, 28 MB.

Everything is pinned to one revision, so every build bundles the exact same files. Already-complete files are
skipped; sizes are verified.
"""
import collections
import fnmatch
import hashlib
import io
import json
import os
import pickle
import shutil
import struct
import sys
import urllib.request
import zipfile

SOURCES = [
    ("csukuangfj/kokoro-multi-lang-v1_0", "f7b96bb6bef5c5da4d3aa4f4e0498fbbf62dc78b",
     ["voices.bin", "tokens.txt", "LICENSE"]),
    ("aufklarer/Kokoro-82M-CoreML", "d21aa979562ed8c0f4ff6b9e64807cef8e7a38e4",
     ["G2PEncoder.mlmodelc/*", "G2PDecoder.mlmodelc/*", "vocab_index.json", "g2p_vocab.json",
      "us_gold.json", "us_silver.json"]),
]
# Files from the older Core ML build that aren't used any more.
OLD = ["kokoro_5s.mlmodelc", "voices", "config.json", "README.md", "dict_de.json", "model.fp16.onnx", "model.onnx"]

LAVASR = ("https://huggingface.co/YatharthS/LavaSR/resolve/b98dc8be472da45ab7b6346ad7997e1dfeb5911d/enhancer_v2/pytorch_model.bin",
          "d100db961b2c125d77a52a12215c689e44cd9926a72f117513395b7e25e6de12", "0a2f71ab073b9c92e67b29e4dcc05a02f47eff7bc543f7d4ab856f3aceb8ffd7")

MISAKI = "https://raw.githubusercontent.com/hexgrad/misaki/fba1236595f2d2bf21d414ba6e57d25256afada3/misaki/data/"
BRITISH = {"gb_gold.json": "29e62f4b60261c88f7f3c2c7811ca3825978948090b72d2b27d565b729282f71",
           "gb_silver.json": "48131e2d92ccc41655f4543e87e0f938e71463eb5a54be7f0693bb712ebb6bce"}

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEST = os.path.join(ROOT, "BundledModels", "Kokoro")


def intact(path, sha256, blob):
    """Checks a file against Hugging Face's checksum: SHA-256 for large files, git's own SHA-1 for small ones."""
    with open(path, "rb") as f:
        data = f.read()
    if sha256:
        return hashlib.sha256(data).hexdigest() == sha256
    return not blob or hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest() == blob


def download(repo, revision, patterns):
    api = f"https://huggingface.co/api/models/{repo}/revision/{revision}?blobs=true"
    with urllib.request.urlopen(api, timeout=60) as r:
        info = json.load(r)
    # fnmatch's "*" also matches "/", so "x.mlmodelc/*" covers nested files.
    files = [(s["rfilename"], s.get("size"), (s.get("lfs") or {}).get("sha256"), s.get("blobId")) for s in info["siblings"]
             if any(fnmatch.fnmatch(s["rfilename"], p) for p in patterns)]
    missing = [p for p in patterns if not any(fnmatch.fnmatch(f[0], p) for f in files)]
    if missing:
        raise SystemExit(f"error: {repo} is missing {missing}")
    total = sum(f[1] or 0 for f in files)
    print(f"{repo}@{revision[:12]}: {len(files)} files, {total / 1e6:.0f} MB")
    for name, size, sha, blob in files:
        path = os.path.join(DEST, *name.split("/"))
        if size is not None and os.path.exists(path) and os.path.getsize(path) == size and intact(path, sha, blob):
            continue
        os.makedirs(os.path.dirname(path), exist_ok=True)
        url = f"https://huggingface.co/{repo}/resolve/{revision}/{name}"
        tmp = path + ".part"
        with urllib.request.urlopen(url, timeout=300) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        if size is not None and os.path.getsize(tmp) != size:
            raise SystemExit(f"error: size mismatch for {name}")
        if not intact(tmp, sha, blob):
            raise SystemExit(f"error: {name} was damaged on the way (checksum)")
        os.replace(tmp, path)
        print(f"  {name} ({os.path.getsize(path) / 1e6:.1f} MB)")


def british():
    for name, sha in BRITISH.items():
        path = os.path.join(DEST, name)
        if os.path.exists(path) and intact(path, sha, None):
            continue
        with urllib.request.urlopen(MISAKI + name, timeout=300) as r, open(path + ".part", "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        if not intact(path + ".part", sha, None):
            raise SystemExit(f"error: {name} was damaged on the way (checksum)")
        os.replace(path + ".part", path)
        print(f"  {name} ({os.path.getsize(path) / 1e6:.1f} MB)")


class Tensors(pickle.Unpickler):
    """Reads the list of tensors in a PyTorch file, and refuses anything else (a pickle could run code)."""

    def find_class(self, module, name):
        if (module, name) == ("collections", "OrderedDict"):
            return collections.OrderedDict
        if (module, name) == ("torch._utils", "_rebuild_tensor_v2"):
            return lambda storage, offset, shape, stride, *rest: (storage, offset, shape, stride)
        if (module, name) == ("torch", "FloatStorage"):
            return "float32"
        raise pickle.UnpicklingError(f"unexpected {module}.{name}")

    def persistent_load(self, pid):
        kind, dtype, key, _, count = pid
        if (kind, dtype) != ("storage", "float32"):
            raise pickle.UnpicklingError(f"unexpected {pid}")
        return key, count


def upscaler():
    """LavaSR's weights as FP16 safetensors, without needing PyTorch."""
    url, source_sha, result_sha = LAVASR
    dest = os.path.join(DEST, "lavasr.safetensors")
    if os.path.exists(dest) and intact(dest, result_sha, None):
        return
    with urllib.request.urlopen(url, timeout=300) as r:
        data = r.read()
    if hashlib.sha256(data).hexdigest() != source_sha:
        raise SystemExit("error: LavaSR was damaged on the way (checksum)")
    archive = zipfile.ZipFile(io.BytesIO(data))
    index = next(n for n in archive.namelist() if n.endswith("/data.pkl"))
    header, body = {}, bytearray()
    for name, ((key, _), offset, shape, stride) in sorted(Tensors(io.BytesIO(archive.read(index))).load().items()):
        if name.endswith(".window"):
            continue  # a plain Hann window; the app works it out
        name = "mel" if name.endswith("mel_scale.fb") else name
        count, expected = 1, []
        for n in reversed(shape):
            expected.insert(0, count)
            count *= n
        if list(stride) != expected:
            raise SystemExit(f"error: {name} is stored in an unexpected order")
        raw = archive.read(index[:-len("data.pkl")] + "data/" + key)[offset * 4:(offset + count) * 4]
        start = len(body)
        body += struct.pack(f"<{count}e", *struct.unpack(f"<{count}f", raw))
        header[name] = {"dtype": "F16", "shape": list(shape), "data_offsets": [start, len(body)]}
    text = json.dumps(header, separators=(",", ":"), sort_keys=True).encode()
    text += b" " * (-len(text) % 8)
    with open(dest + ".part", "wb") as f:
        f.write(struct.pack("<Q", len(text)) + text + body)
    if not intact(dest + ".part", result_sha, None):
        raise SystemExit("error: the converted LavaSR file isn't what it should be (checksum)")
    os.replace(dest + ".part", dest)
    print(f"  lavasr.safetensors ({os.path.getsize(dest) / 1e6:.1f} MB)")


def main() -> int:
    os.makedirs(DEST, exist_ok=True)
    if "--lavasr" in sys.argv:
        upscaler()
        return 0
    for name in OLD:
        path = os.path.join(DEST, name)
        if os.path.isdir(path):
            shutil.rmtree(path)
        elif os.path.exists(path):
            os.remove(path)
    for repo, revision, patterns in SOURCES:
        download(repo, revision, patterns)
    british()
    upscaler()
    print("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())

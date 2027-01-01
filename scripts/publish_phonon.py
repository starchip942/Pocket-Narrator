#!/usr/bin/env python3
"""Put Gradium's Core ML files for Phonon on the HydroLabs Hugging Face page, unchanged.

The app downloads files one by one and can't open a zip, and Gradium only publishes a zip.
Needs HF_TOKEN with write access to upload. Without it, this only checks the zip.
Prints the commit to pin in Packages/TTSCore/Sources/TTSCore/RemoteFiles.swift.

    pip install huggingface_hub==2.8.0
    HF_TOKEN=... python3 scripts/publish_phonon.py
"""
import hashlib
import os
import tempfile
import urllib.request
import zipfile
from pathlib import Path

REPO = "HydroLabs/phonon-31m-en-coreml"
MODEL_REVISION = "92741c5b07d085ff840e26fea8ce43110b87852f"
LICENSE_REVISION = "8f7a37c94a4c58b04c8287300c53f11d2e208eae"  # the model was Apache-2.0 before, but had no LICENSE file
ZIP_URL = "https://github.com/gradium-ai/xn-ptts/releases/download/v0.10.1/phonon-31m-en-coreml.zip"
ZIP_SHA256 = "4019f3cda8e9922872243e5fdbcf33b359ff47f09b66050d7715f993450a4d14"
FILE_COUNT = 53
TOTAL_BYTES = 116_990_034

README = f"""---
license: apache-2.0
language:
  - en
pipeline_tag: text-to-speech
library_name: coreml
base_model: gradium/phonon-31m-en
tags:
  - text-to-speech
  - coreml
  - on-device
  - phonon
---

# Phonon 31M English, Core ML files

An unofficial, unchanged copy of the Core ML files that [Gradium](https://gradium.ai/phonon) publishes for its
[Phonon 31M English](https://huggingface.co/gradium/phonon-31m-en) text-to-speech model, unpacked so that an app can
download them one by one. Gradium made the model and the voices, and has not endorsed this copy.

- Source: `phonon-31m-en-coreml.zip` from [xn-ptts 0.10.1](https://github.com/gradium-ai/xn-ptts/releases/tag/v0.10.1),
  SHA-256 `{ZIP_SHA256}`
- Model: `gradium/phonon-31m-en` at `{MODEL_REVISION}`
- Voices: [`gradium/phonon-voices`](https://huggingface.co/gradium/phonon-voices) at `48cc4f312168a83651a71485b58640f09ad4bc36`
- Added here: only this README and `LICENSE`, which comes from the model's own page
- License: [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0), for the model and the voices

To run it, use Gradium's [xn-ptts](https://github.com/gradium-ai/xn-ptts).
"""


def fetch(url: str) -> bytes:
    with urllib.request.urlopen(url, timeout=300) as response:
        return response.read()


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        archive = Path(tmp) / "phonon.zip"
        archive.write_bytes(fetch(ZIP_URL))
        found = hashlib.sha256(archive.read_bytes()).hexdigest()
        if found != ZIP_SHA256:
            raise SystemExit(f"The zip changed: SHA-256 is {found}")
        with zipfile.ZipFile(archive) as z:
            z.extractall(tmp)

        root = Path(tmp) / "phonon-31m-en"
        files = [p for p in root.rglob("*") if p.is_file()]
        total = sum(p.stat().st_size for p in files)
        if (len(files), total) != (FILE_COUNT, TOTAL_BYTES):
            raise SystemExit(f"Unexpected contents: {len(files)} files, {total} bytes")
        print(f"Zip checked: {len(files)} files, {total} bytes")

        (root / "LICENSE").write_bytes(
            fetch(f"https://huggingface.co/gradium/phonon-31m-en/resolve/{LICENSE_REVISION}/LICENSE"))
        (root / "README.md").write_text(README, encoding="utf-8")

        token = os.environ.get("HF_TOKEN")
        if not token:
            print("::warning::No HF_TOKEN, so nothing was uploaded.")
            return

        from huggingface_hub import HfApi

        api = HfApi(token=token)
        api.create_repo(REPO, repo_type="model", private=False, exist_ok=True)
        api.upload_folder(repo_id=REPO, folder_path=root,
                          commit_message="Add Gradium's Core ML files for Phonon 31M (xn-ptts 0.10.1), unchanged")
        print(f"Uploaded. Pin this commit: {api.model_info(REPO).sha}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Print what Google's ad SDKs declare in their own privacy manifests, for App Store Connect's App Privacy answers.

Reads the versions from project.yml, downloads the same binaries SwiftPM does, and only reads them. Changes nothing.
"""
import io
import pathlib
import plistlib
import re
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent


def get(url):
    with urllib.request.urlopen(url, timeout=300) as r:
        return r.read()


def main():
    project = (ROOT / "project.yml").read_text()
    for repo, version in re.findall(r"url: https://github\.com/(googleads/\S+)\s+exactVersion: \"([\d.]+)\"", project):
        package = get(f"https://raw.githubusercontent.com/{repo}/{version}/Package.swift").decode()
        for url in re.findall(r'"(https://[^"]+\.zip)"', package):
            print(f"\n== {repo} {version}\n{url}")
            seen = set()
            archive = zipfile.ZipFile(io.BytesIO(get(url)))
            for name in archive.namelist():
                if not name.endswith(".xcprivacy"):
                    continue
                data = archive.read(name)
                if data in seen:
                    continue
                seen.add(data)
                manifest = plistlib.loads(data)
                print(name)
                print("  tracking:", manifest.get("NSPrivacyTracking"), manifest.get("NSPrivacyTrackingDomains"))
                for d in manifest.get("NSPrivacyCollectedDataTypes", []):
                    short = {k.replace("NSPrivacyCollectedDataType", "") or "Type": v for k, v in d.items()}
                    print("  ", short)


if __name__ == "__main__":
    main()

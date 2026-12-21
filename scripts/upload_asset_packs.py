#!/usr/bin/env python3
"""Upload Kokoro's asset packs (build/asset-packs/*.aar) to App Store Connect as Apple-hosted background assets.

Runs in GitHub Actions (.github/workflows/asset-packs.yml) with the same API key as the TestFlight upload.
For each pack: create its record once, add a new version, reserve the upload, send the parts, commit, then wait
until App Store Connect has processed it. TestFlight's internal testers then get the newest processed version.
"""
import hashlib
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com"
WORK = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "build", "asset-packs")
PACKS = ["KokoroFP32", "KokoroFP16", "KokoroINT8"]


def token():
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"],
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method, path, body=None, **params):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path}: HTTP {e.code}\n{e.read().decode(errors='replace')[:2000]}")


def put_parts(operations, path):
    with open(path, "rb") as f:
        for op in operations:
            f.seek(op["offset"])
            chunk = f.read(op["length"])
            headers = {h["name"]: h["value"] for h in op.get("requestHeaders", [])}
            req = urllib.request.Request(op["url"], data=chunk, method=op.get("method", "PUT"), headers=headers)
            for attempt in range(4):
                try:
                    with urllib.request.urlopen(req, timeout=600):
                        break
                except (urllib.error.URLError, TimeoutError) as e:
                    if attempt == 3:
                        raise
                    print(f"    part at {op['offset']} failed ({e}), retrying")
                    time.sleep(5 * (attempt + 1))


def upload(app_id, pack):
    archive = os.path.join(WORK, f"{pack}.aar")
    size = os.path.getsize(archive)
    print(f"{pack}: {size / 1e6:.0f} MB")

    existing = call("GET", f"/v1/apps/{app_id}/backgroundAssets", **{"filter[assetPackIdentifier]": pack})
    if existing.get("data"):
        asset_id = existing["data"][0]["id"]
    else:
        asset_id = call("POST", "/v1/backgroundAssets", {"data": {
            "type": "backgroundAssets", "attributes": {"assetPackIdentifier": pack},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]["id"]

    version = call("POST", "/v1/backgroundAssetVersions", {"data": {
        "type": "backgroundAssetVersions",
        "relationships": {"backgroundAsset": {"data": {"type": "backgroundAssets", "id": asset_id}}}}})["data"]
    version_id = version["id"]
    print(f"  version {version['attributes'].get('version')} ({version_id})")

    # Manifest first: App Store Connect checks it before the big upload.
    manifest = os.path.join(WORK, f"{pack}.json")
    for path, kind, name in [(manifest, "MANIFEST", "Manifest.json"), (archive, "ASSET", f"{pack}.aar")]:
        reservation = call("POST", "/v1/backgroundAssetUploadFiles", {"data": {
            "type": "backgroundAssetUploadFiles",
            "attributes": {"assetType": kind, "fileName": name, "fileSize": os.path.getsize(path)},
            "relationships": {"backgroundAssetVersion": {"data": {
                "type": "backgroundAssetVersions", "id": version_id}}}}})["data"]
        put_parts(reservation["attributes"].get("uploadOperations") or [], path)
        md5 = hashlib.md5(open(path, "rb").read()).hexdigest()
        call("PATCH", f"/v1/backgroundAssetUploadFiles/{reservation['id']}", {"data": {
            "type": "backgroundAssetUploadFiles", "id": reservation["id"],
            "attributes": {"uploaded": True, "sourceFileChecksum": md5}}})
        print(f"  {kind.lower()} uploaded")

    for _ in range(120):  # up to an hour
        state = call("GET", f"/v1/backgroundAssetVersions/{version_id}")["data"]["attributes"]
        status = str(state.get("state") or state.get("processingState") or json.dumps(state)).upper()
        # Failures first: "INVALID" also contains "VALID".
        if any(s in status for s in ("FAIL", "INVALID", "ERROR", "REJECT")):
            sys.exit(f"  processing failed: {json.dumps(state)}")
        if any(s in status for s in ("COMPLETE", "READY", "VALID", "PROCESSED")) and "NOT_READY" not in status and "INCOMPLETE" not in status:
            print(f"  processed: {status}")
            return
        time.sleep(30)
    print("  still processing after an hour; it will finish on its own")


def main():
    apps = call("GET", "/v1/apps", **{"filter[bundleId]": os.environ["APP_IDENTIFIER"]})
    if not apps.get("data"):
        sys.exit("App not found in App Store Connect")
    app_id = apps["data"][0]["id"]
    only = sys.argv[1:] or PACKS
    for pack in only:
        upload(app_id, pack)


if __name__ == "__main__":
    main()

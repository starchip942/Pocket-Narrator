#!/usr/bin/env python3
"""Download TestFlight crash reports (the ones testers shared) and recent build status from App Store Connect.

Runs in GitHub Actions (.github/workflows/crashes.yml) with the same API key as the TestFlight upload.
Writes every crash log to crashes/<date>-<id>.txt and a short summary to crashes/SUMMARY.txt.
"""
import json
import os
import pathlib
import sys
import time
import urllib.parse
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com"
OUT = pathlib.Path("crashes")


def token():
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"],
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def get(path, **params):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + token()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print(f"{path}: HTTP {e.code} {e.read()[:500]!r}")
        return None


def post(path, body):
    req = urllib.request.Request(API + path, data=json.dumps(body).encode(), method="POST",
                                 headers={"Authorization": "Bearer " + token(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return f"HTTP {r.status}"
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code} {e.read()[:300]!r}"


def main():
    OUT.mkdir(exist_ok=True)
    summary = []
    apps = get("/v1/apps", **{"filter[bundleId]": os.environ["APP_IDENTIFIER"]})
    if not apps or not apps["data"]:
        sys.exit("App not found in App Store Connect")
    app_id = apps["data"][0]["id"]
    summary.append(f"App {app_id}")

    builds = get("/v1/builds", **{"filter[app]": app_id, "sort": "-uploadedDate", "limit": "10",
                                  "include": "preReleaseVersion,buildBetaDetail,betaGroups"})
    included = {(i["type"], i["id"]): i for i in (builds or {}).get("included", [])}
    for b in (builds or {}).get("data", []):
        a = b["attributes"]
        rel = b.get("relationships", {})
        def inc(name):
            d = (rel.get(name) or {}).get("data")
            return included.get((d["type"], d["id"]), {}).get("attributes", {}) if isinstance(d, dict) else {}
        platform = inc("preReleaseVersion").get("platform")
        beta = inc("buildBetaDetail")
        groups = [included.get((g["type"], g["id"]), {}).get("attributes", {}).get("name")
                  for g in ((rel.get("betaGroups") or {}).get("data") or [])]
        summary.append(f"Build {a.get('version')} {platform}: {a.get('processingState')} uploaded {a.get('uploadedDate')}"
                       f" expired={a.get('expired')} internal={beta.get('internalBuildState')}"
                       f" external={beta.get('externalBuildState')} groups={groups}")
    for b in (builds or {}).get("data", [])[:1]:
        detail = get(f"/v1/builds/{b['id']}/buildBetaDetail")
        summary.append(f"Newest build beta detail: {json.dumps((detail or {}).get('data', {}).get('attributes'))}")
        summary.append(f"Newest build attributes: {json.dumps(b['attributes'])[:600]}")
    groups = get(f"/v1/apps/{app_id}/betaGroups")
    internal = [g for g in (groups or {}).get("data", []) if g["attributes"].get("isInternalGroup")]
    # Put any valid build that isn't in the internal group into it (TestFlight sometimes skips one).
    for b in (builds or {}).get("data", []):
        in_groups = ((b.get("relationships", {}).get("betaGroups") or {}).get("data")) or []
        if internal and b["attributes"].get("processingState") == "VALID" and not in_groups:
            result = post(f"/v1/betaGroups/{internal[0]['id']}/relationships/builds",
                          {"data": [{"type": "builds", "id": b["id"]}]})
            summary.append(f"Added build {b['attributes'].get('version')} to {internal[0]['attributes'].get('name')}: {result}")
    for g in (groups or {}).get("data", []):
        ga = g["attributes"]
        summary.append(f"Group {ga.get('name')}: internal={ga.get('isInternalGroup')} "
                       f"auto={ga.get('hasAccessToAllBuilds')}")

    subs = get(f"/v1/apps/{app_id}/betaFeedbackCrashSubmissions", limit="50")
    items = (subs or {}).get("data", [])
    summary.append(f"Shared crash reports: {len(items)}")
    for s in items:
        a = s["attributes"]
        summary.append(f"- {a.get('createdDate')} {a.get('deviceModel')} iOS {a.get('osVersion')}: {a.get('comment')!r}")
        log = get(f"/v1/betaFeedbackCrashSubmissions/{s['id']}/crashLog")
        text = ((log or {}).get("data") or {}).get("attributes", {}).get("logText")
        if text:
            name = f"{(a.get('createdDate') or 'unknown')[:19].replace(':', '-')}-{s['id'][:8]}.txt"
            (OUT / name).write_text(text)
    (OUT / "SUMMARY.txt").write_text("\n".join(summary) + "\n")
    print("\n".join(summary))


if __name__ == "__main__":
    main()

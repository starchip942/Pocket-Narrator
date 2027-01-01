#!/usr/bin/env python3
"""Puts the store text in listing.json into App Store Connect for iOS 1.0.0: subtitle, promotional text, keywords,
description and the notes for Apple's reviewers. Leaves everything else there alone, and reads the text back to check it. Safe to run again.

Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
from asc import all_pages, app_id, call
from setup_listing import TEXT, VERSION, editable_app_info

LIMITS = {"subtitle": 30, "promotionalText": 170, "keywords": 100, "description": 4000, "reviewNotes": 4000}


def english(path):
    rows, _ = all_pages(path)
    return next(r for r in rows if r["attributes"]["locale"] == "en-US")


def put(path, kind, fields):
    row = english(path)
    call("PATCH", f"/v1/{kind}/{row['id']}", {"data": {
        "type": kind, "id": row["id"], "attributes": {f: TEXT[f] for f in fields}}})
    live = english(path)["attributes"]
    for f in fields:
        if (live.get(f) or "").strip() != TEXT[f].strip():
            raise SystemExit(f"{f} in App Store Connect isn't the text in listing.json")
        print(f"{f}: set and read back, {len(TEXT[f])} of {LIMITS[f]} characters")


def main():
    for name, limit in LIMITS.items():
        assert len(TEXT[name]) <= limit, f"{name} is {len(TEXT[name])} characters (max {limit})"
    app = app_id()
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    version = next(v["id"] for v in versions if v["attributes"]["versionString"] == VERSION)
    put(f"/v1/appInfos/{editable_app_info(app)}/appInfoLocalizations", "appInfoLocalizations", ["subtitle"])
    put(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations", "appStoreVersionLocalizations",
        ["promotionalText", "keywords", "description"])
    detail = call("GET", f"/v1/appStoreVersions/{version}/appStoreReviewDetail")["data"]["id"]
    call("PATCH", f"/v1/appStoreReviewDetails/{detail}", {"data": {
        "type": "appStoreReviewDetails", "id": detail, "attributes": {"notes": TEXT["reviewNotes"]}}})
    live = call("GET", f"/v1/appStoreVersions/{version}/appStoreReviewDetail")["data"]["attributes"]["notes"]
    if live.strip() != TEXT["reviewNotes"].strip():
        raise SystemExit("The review notes in App Store Connect aren't the text in listing.json")
    print("reviewNotes: set and read back")


if __name__ == "__main__":
    main()

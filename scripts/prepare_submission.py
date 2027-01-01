#!/usr/bin/env python3
"""Get iOS 1.0.0 ready for Submit: attach the newest build, then gather everything Apple reviews in one draft.

It never submits: the owner presses Submit for Review. Run it only once the final, approved photos are uploaded: it can
only see that there are photos, not that they're the right ones. empty_submission.py takes the draft apart again.
Safe to run again. Before running it, the newest build must be one made with the Pro test switch off.
Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import sys

from asc import APIError, all_pages, app_id, call, rel

VERSION = "1.0.0"
# Kokoro's optional versions. KokoroFP16 is inside the app and stays out.
PACKS = ("KokoroFP32", "KokoroINT8")


def newest_version(path):
    found, _ = all_pages(path)
    if not found:
        raise LookupError("no version")
    return max(found, key=lambda v: int(v["attributes"].get("version") or 0))


def main():
    app = app_id()
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions")
    version = next(v["id"] for v in versions
                   if v["attributes"]["versionString"] == VERSION and v["attributes"]["platform"] == "IOS")

    build = call("GET", "/v1/builds", **{"filter[app]": app, "filter[preReleaseVersion.version]": VERSION,
                                         "filter[preReleaseVersion.platform]": "IOS", "sort": "-uploadedDate", "limit": "1"})["data"][0]
    number, state = build["attributes"]["version"], build["attributes"]["processingState"]
    if state != "VALID":
        sys.exit(f"Build {number} isn't ready: {state}")
    call("PATCH", f"/v1/appStoreVersions/{version}/relationships/build", rel("builds", build["id"]))
    print(f"Build {number} attached to {VERSION}")

    photos = 0
    for l in all_pages(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations")[0]:
        for s in all_pages(f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets")[0]:
            photos += len(all_pages(f"/v1/appScreenshotSets/{s['id']}/appScreenshots")[0])
    if not photos:
        print("No photos yet, so no draft. Run this again once they're uploaded.")
        return

    submissions, _ = all_pages(f"/v1/apps/{app}/reviewSubmissions", **{"filter[platform]": "IOS"})
    draft = next((s for s in submissions if s["attributes"]["state"] == "READY_FOR_REVIEW"), None)
    if not draft:
        draft = call("POST", "/v1/reviewSubmissions", {"data": {
            "type": "reviewSubmissions", "attributes": {"platform": "IOS"}, "relationships": {"app": rel("apps", app)}}})["data"]

    def add(name, relation, type_, find):
        try:
            call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": rel("reviewSubmissions", draft["id"]), relation: rel(type_, find())}}})
            print(f"  {name}: in the draft")
        except (APIError, LookupError) as e:
            print(f"  {name}: NOT added (or already in it). {str(e)[:500]}")

    print("Draft:")
    add(f"version {VERSION}", "appStoreVersion", "appStoreVersions", lambda: version)
    for pack in all_pages(f"/v1/apps/{app}/backgroundAssets")[0]:
        name = pack["attributes"].get("assetPackIdentifier")
        if name in PACKS:
            add(name, "backgroundAssetVersion", "backgroundAssetVersions",
                lambda p=pack: newest_version(f"/v1/backgroundAssets/{p['id']}/versions")["id"])
    # Apple's documentation says the first subscriptions go in through the App Store Connect site, so these may be refused.
    for group in all_pages(f"/v1/apps/{app}/subscriptionGroups")[0]:
        add("subscription group", "subscriptionGroupVersion", "subscriptionGroupVersions",
            lambda g=group: newest_version(f"/v1/subscriptionGroups/{g['id']}/versions")["id"])
        for sub in all_pages(f"/v1/subscriptionGroups/{group['id']}/subscriptions")[0]:
            add(sub["attributes"]["productId"], "subscriptionVersion", "subscriptionVersions",
                lambda s=sub: newest_version(f"/v1/subscriptions/{s['id']}/versions")["id"])
    print("Not submitted.")


if __name__ == "__main__":
    main()

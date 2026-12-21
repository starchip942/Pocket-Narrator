#!/usr/bin/env python3
"""Upload the App Store screenshots and the subscription review screenshot (App Store Connect API).

Reads docs/store/screenshots/iphone/*.png (6.9", 1320 x 2868), docs/store/screenshots/ipad/*.png (13", 2064 x 2752)
and docs/store/review-pro.png (the Pro page, for both subscriptions). Old screenshots in those sets are replaced,
once the new ones are in, so running it again is safe. Ends with an error if App Store Connect refuses an image.
"""
import hashlib
import pathlib
import sys
import time
import urllib.request

from asc import all_pages, app_id, call, rel

ROOT = pathlib.Path(__file__).resolve().parent.parent / "docs" / "store"
SETS = {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129"}
VERSION = "1.0.0"
PRODUCTS = ["com.metesahin.pocketnarrator.pro.monthly", "com.metesahin.pocketnarrator.pro.yearly"]


def send(operations, data):
    for op in operations:
        start, length = op["offset"], op["length"]
        req = urllib.request.Request(op["url"], data=data[start:start + length], method=op["method"],
                                     headers={h["name"]: h["value"] for h in op.get("requestHeaders", [])})
        with urllib.request.urlopen(req, timeout=300) as r:
            r.read()


def upload(kind, parent_rel, path):
    """kind is appScreenshots or subscriptionAppStoreReviewScreenshots."""
    data = path.read_bytes()
    made = call("POST", f"/v1/{kind}", {"data": {"type": kind,
        "attributes": {"fileName": path.name, "fileSize": len(data)}, "relationships": parent_rel}})["data"]
    send(made["attributes"]["uploadOperations"], data)
    call("PATCH", f"/v1/{kind}/{made['id']}", {"data": {"type": kind, "id": made["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}})
    return made["id"]


def wait(kind, ids):
    for _ in range(40):
        states = {i: call("GET", f"/v1/{kind}/{i}")["data"]["attributes"]["assetDeliveryState"]["state"] for i in ids}
        if all(s in ("COMPLETE", "FAILED") for s in states.values()):
            for i, s in states.items():
                print(f"  {kind} {i}: {s}")
            if "FAILED" in states.values():
                sys.exit("App Store Connect refused an image (see above). The old ones were kept.")
            return
        time.sleep(6)
    sys.exit("Still processing after 4 minutes. The old images were kept; check App Store Connect and run this again.")


def main():
    app = app_id()
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    version = next(v for v in versions if v["attributes"]["versionString"] == VERSION)
    locs, _ = all_pages(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
    loc = next(l for l in locs if l["attributes"]["locale"] == "en-US")
    sets, _ = all_pages(f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")
    by_type = {s["attributes"]["screenshotDisplayType"]: s["id"] for s in sets}

    for folder, display in SETS.items():
        files = sorted((ROOT / "screenshots" / folder).glob("*.png"))
        if not files:
            print("no files for", folder)
            continue
        sid = by_type.get(display)
        if not sid:
            sid = call("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets",
                "attributes": {"screenshotDisplayType": display},
                "relationships": {"appStoreVersionLocalization": rel("appStoreVersionLocalizations", loc["id"])}}})["data"]["id"]
        old, _ = all_pages(f"/v1/appScreenshotSets/{sid}/appScreenshots")
        for o in old[:max(0, len(old) + len(files) - 10)]:  # a set holds at most 10
            call("DELETE", f"/v1/appScreenshots/{o['id']}")
            old = [x for x in old if x["id"] != o["id"]]
        print(f"{display}: uploading {len(files)}, then removing {len(old)} old ones")
        ids = [upload("appScreenshots", {"appScreenshotSet": rel("appScreenshotSets", sid)}, f) for f in files]
        wait("appScreenshots", ids)
        for o in old:
            call("DELETE", f"/v1/appScreenshots/{o['id']}")

    review = ROOT / "review-pro.png"
    groups, _ = all_pages(f"/v1/apps/{app}/subscriptionGroups")
    for g in groups:
        subs, _ = all_pages(f"/v1/subscriptionGroups/{g['id']}/subscriptions")
        for s in subs:
            if s["attributes"]["productId"] not in PRODUCTS:
                continue
            try:
                old = call("GET", f"/v1/subscriptions/{s['id']}/appStoreReviewScreenshot").get("data")
            except Exception:
                old = None
            if old:
                call("DELETE", f"/v1/subscriptionAppStoreReviewScreenshots/{old['id']}")
            rid = upload("subscriptionAppStoreReviewScreenshots", {"subscription": rel("subscriptions", s["id"])}, review)
            print(f"review screenshot for {s['attributes']['productId']}")
            wait("subscriptionAppStoreReviewScreenshots", [rid])
            print("  state:", call("GET", f"/v1/subscriptions/{s['id']}")["data"]["attributes"].get("state"))


if __name__ == "__main__":
    main()

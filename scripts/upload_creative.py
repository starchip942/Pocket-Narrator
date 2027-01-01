#!/usr/bin/env python3
"""Put docs/store/creative/header.png and search.png (scripts/store_creative.py) in App Store Connect.

Uploads them to the app's asset library, then places them on the version's product page and search results, in place of
the ones there. Placing needs the version to be open for changes (run empty_submission.py first if it's in a draft,
prepare_submission.py afterwards); if it isn't, the images only wait in the library. Safe to run again.
"""
import hashlib
import pathlib
import sys
import time

from asc import all_pages, app_id, call, rel
from upload_screenshots import VERSION, send

ROOT = pathlib.Path(__file__).resolve().parent.parent / "docs" / "store" / "creative"
IMAGES = "/v1/appAssetLibraryImages"


def library_image(library, path):
    data = path.read_bytes()
    name = f"{path.stem}-{hashlib.md5(data).hexdigest()[:8]}.png"
    have, _ = all_pages(f"/v1/appAssetLibraries/{library}/images")
    for i in have:
        if i["attributes"]["fileName"] == name and i["attributes"]["state"] not in ("AWAITING_UPLOAD", "FAILED", "ARCHIVED"):
            print(name, "is already in the library")
            return i["id"]
    made = call("POST", IMAGES, {"data": {"type": "appAssetLibraryImages",
        "attributes": {"fileName": name, "fileSize": len(data), "category": "CREATIVE_ASSETS",
                       "referenceName": f"Pocket Narrator {path.stem}"},
        "relationships": {"assetLibrary": rel("appAssetLibraries", library)}}})["data"]
    send(made["attributes"]["uploadOperations"], data)
    call("PATCH", f"{IMAGES}/{made['id']}", {"data": {"type": "appAssetLibraryImages", "id": made["id"],
                                                      "attributes": {"uploaded": True}}})
    return made["id"]


def ready(image):
    for _ in range(40):
        a = call("GET", f"{IMAGES}/{image}")["data"]["attributes"]
        if a["state"] == "FAILED":
            sys.exit(f"App Store Connect refused {a['fileName']}: {a.get('stateDetails')}")
        if a["state"] not in ("AWAITING_UPLOAD", "UPLOAD_COMPLETE"):
            print(a["fileName"], a["state"], "spec", a.get("specId"), (a.get("imageAsset") or {}).get("width"),
                  "x", (a.get("imageAsset") or {}).get("height"))
            return a["specId"]
        time.sleep(6)
    sys.exit("Still processing after 4 minutes. Nothing was placed; run this again.")


def main():
    app = app_id()
    library = call("GET", f"/v1/apps/{app}/assetLibrary")["data"]["id"]
    ref = call("GET", "/v1/appAssetLibraryRefData")["data"]
    ref = (ref[0] if isinstance(ref, list) else ref)["attributes"]
    policies = next(f for f in ref["features"] if "APP_STORE_VERSIONS" in f.values())["placementPolicies"]
    print("version placements:", policies)
    types = [t for t in ref["placementTypes"] if "CREATIVE_ASSETS" in t["acceptsAssetCategories"]]
    print("creative placement types:", types)

    images = {}
    for stem in ("header", "search"):
        image = library_image(library, ROOT / f"{stem}.png")
        images[stem] = (image, ready(image))

    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    version = next(v for v in versions if v["attributes"]["versionString"] == VERSION)
    state = version["attributes"].get("appVersionState") or version["attributes"].get("appStoreState")
    print("version", VERSION, state)
    if state not in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"):
        print("The version is not open for changes, so the images were not placed. They are in the library.")
        return
    locs, _ = all_pages(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
    loc = next(l for l in locs if l["attributes"]["locale"] == "en-US")["id"]
    allowed = str(policies)
    for stem, word in (("header", "HEADER"), ("search", "SEARCH")):
        image, spec = images[stem]
        kinds = [t for t in types if word in str(t) and any(spec in m["specs"] for m in t["specMappings"])]
        for t in kinds:
            kind = next(v for k, v in t.items() if isinstance(v, str) and word in v)
            if kind not in allowed:
                continue
            for m in t["specMappings"]:
                group = next(v for v in m.values() if isinstance(v, str))
                if spec not in m["specs"] or group not in allowed:
                    continue
                old, _ = all_pages(f"/v1/appStoreVersionLocalizations/{loc}/placements",
                                   **{"filter[placementType]": kind, "filter[placementGroup]": group})
                for o in old:
                    call("DELETE", f"/v1/appAssetLibraryPlacements/{o['id']}")
                made = call("POST", "/v1/appAssetLibraryPlacements", {"data": {"type": "appAssetLibraryPlacements",
                    "attributes": {"placementType": kind, "placementGroup": group},
                    "relationships": {"image": rel("appAssetLibraryImages", image),
                                      "appStoreVersionLocalization": rel("appStoreVersionLocalizations", loc)}}})["data"]
                print("placed", stem, kind, group, made["attributes"]["state"], "replacing", len(old))
    now, _ = all_pages(f"/v1/appStoreVersionLocalizations/{loc}/placements")
    print("on the version now:", [(p["attributes"]["placementType"], p["attributes"]["placementGroup"],
                                   p["attributes"]["state"]) for p in now])
    if not any("SEARCH" in p["attributes"]["placementType"] for p in now) or \
            not any("HEADER" in p["attributes"]["placementType"] for p in now):
        sys.exit("One of the two images is not placed (see above).")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Two small changes to the listing already in App Store Connect, leaving everything else there alone:

  - the app isn't sold in mainland China (NOT_SOLD_IN in setup_listing.py),
  - "No filters" is gone from the 1.0.0 description and promotional text.

Safe to run again. Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import re

from asc import all_pages, app_id, call
from setup_listing import VERSION, stop_selling


def without_no_filters(text):
    text = re.sub(r"No filters\.[^\n]*\n*", "", text)  # its own paragraph in the description
    return re.sub(r",? (?:and )?no filters", "", text, flags=re.I)


def main():
    app = app_id()
    stop_selling(app)
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    version = next(v["id"] for v in versions if v["attributes"]["versionString"] == VERSION)
    locs, _ = all_pages(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations")
    for loc in locs:
        changed = {}
        for field in ("description", "promotionalText"):
            old = loc["attributes"].get(field) or ""
            new = without_no_filters(old)
            if "no filters" in new.lower():
                raise SystemExit(f"{field} still says it: {new}")
            if new != old:
                changed[field] = new
        if changed:
            call("PATCH", f"/v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
                "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": changed}})
        print(f"{loc['attributes']['locale']}: removed from {sorted(changed) or 'nothing (already gone)'}")
        print("  promotional text now:", changed.get("promotionalText", loc["attributes"].get("promotionalText")))


if __name__ == "__main__":
    main()

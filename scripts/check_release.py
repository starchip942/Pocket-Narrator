#!/usr/bin/env python3
"""Read-only: what App Store Connect has for iOS 1.0.0, and what is still missing before Submit. Changes nothing.

The logs are public when the repo is, so it says only whether the review contact is filled in, never what it is.
Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import json
import pathlib

from asc import APIError, all_pages, app_id, call

VERSION = "1.0.0"
TEXT = json.loads((pathlib.Path(__file__).parent / "listing.json").read_text())


def show(title, fn):
    print(f"\n== {title}")
    try:
        fn()
    except (APIError, KeyError, IndexError, StopIteration, TypeError) as e:
        print(f"  couldn't read: {type(e).__name__} {str(e)[:300]}")


def compare(where, live, field):
    live, ours = (live or "").strip(), TEXT[field].strip()
    if live == ours:
        print(f"  {where} {field}: same as listing.json")
        return
    print(f"  {where} {field}: DIFFERENT from listing.json ({len(live)} against {len(ours)} characters)")
    for line in live.split("\n"):
        print(f"    live: {line}")


def main():
    app = app_id()
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions")
    version = next((v for v in versions if v["attributes"]["versionString"] == VERSION), None)

    def version_info():
        for v in versions:
            a = v["attributes"]
            print(f"  {a['platform']} {a['versionString']}: {a.get('appStoreState')}, release {a.get('releaseType')}, {a.get('copyright')}")
        build = call("GET", f"/v1/appStoreVersions/{version['id']}/build").get("data")
        print("  attached build:", build["attributes"]["version"] if build else "NONE")
    show("Versions", version_info)

    def text():
        locs, _ = all_pages(f"/v1/appStoreVersions/{version['id']}/appStoreVersionLocalizations")
        for l in locs:
            a = l["attributes"]
            for field in ("description", "promotionalText", "keywords"):
                compare(a["locale"], a.get(field), field)
            print(f"  support {a.get('supportUrl')}, marketing {a.get('marketingUrl')}")
            sets, _ = all_pages(f"/v1/appStoreVersionLocalizations/{l['id']}/appScreenshotSets")
            for s in sets:
                shots, _ = all_pages(f"/v1/appScreenshotSets/{s['id']}/appScreenshots")
                states = [(x["attributes"].get("assetDeliveryState") or {}).get("state") for x in shots]
                print(f"  photos {s['attributes']['screenshotDisplayType']}: {len(shots)} {states}")
    show("Text and photos", text)

    def info():
        infos, _ = all_pages(f"/v1/apps/{app}/appInfos")
        for i in infos:
            a = i["attributes"]
            print(f"  state {a.get('state') or a.get('appStoreState')}, age rating {a.get('appStoreAgeRating')}")
            locs, _ = all_pages(f"/v1/appInfos/{i['id']}/appInfoLocalizations")
            for l in locs:
                b = l["attributes"]
                print(f"  {b['locale']}: {b.get('name')!r}, {b.get('subtitle')!r}, privacy {b.get('privacyPolicyUrl')}")
            rating = call("GET", f"/v1/appInfos/{i['id']}/ageRatingDeclaration")["data"]["attributes"]
            print("  rating answers:", {k: v for k, v in rating.items() if v not in ("NONE", False)})
        a = call("GET", f"/v1/apps/{app}")["data"]["attributes"]
        print(f"  content rights {a.get('contentRightsDeclaration')}")
    show("App information", info)

    def review():
        d = call("GET", f"/v1/appStoreVersions/{version['id']}/appStoreReviewDetail").get("data")
        if not d:
            print("  NOT FILLED IN (contact, phone, notes)")
            return
        a = d["attributes"]
        for k in ("contactFirstName", "contactLastName", "contactEmail", "contactPhone"):
            print(f"  {k}: {'filled in' if a.get(k) else 'MISSING'}")
        compare("review", a.get("notes"), "reviewNotes")
    show("App Review contact", review)

    def subscriptions():
        groups, _ = all_pages(f"/v1/apps/{app}/subscriptionGroups")
        for g in groups:
            subs, _ = all_pages(f"/v1/subscriptionGroups/{g['id']}/subscriptions")
            for s in subs:
                a = s["attributes"]
                offers, _ = all_pages(f"/v1/subscriptions/{s['id']}/introductoryOffers", limit="200")
                print(f"  {a['productId']}: {a['state']}, {a.get('subscriptionPeriod')}, trial in {len(offers)} territories")
    show("Subscriptions", subscriptions)

    def availability():
        found = call("GET", f"/v1/apps/{app}/appAvailabilityV2")["data"]
        rows, _ = all_pages(f"/v2/appAvailabilities/{found['id']}/territoryAvailabilities", include="territory", limit="50")
        on = [r for r in rows if r["attributes"]["available"]]
        print(f"  on sale in {len(on)} of {len(rows)}; off: "
              f"{sorted(r['relationships']['territory']['data']['id'] for r in rows if not r['attributes']['available'])}")
        # E.g. TRADER_STATUS_NOT_PROVIDED in the EU.
        statuses = {}
        for r in rows:
            for s in r["attributes"].get("contentStatuses") or []:
                statuses.setdefault(s, []).append(r["relationships"]["territory"]["data"]["id"])
        for s, where in sorted(statuses.items()):
            print(f"  {s}: {len(where)} {sorted(where) if len(where) < 40 else ''}")
    show("Where it's sold", availability)

    def builds():
        found = call("GET", "/v1/builds", **{"filter[app]": app, "sort": "-uploadedDate", "limit": "4"})["data"]
        for b in found:
            a = b["attributes"]
            print(f"  {a['version']}: {a['processingState']}, expired {a['expired']}, encryption {a.get('usesNonExemptEncryption')}")
    show("Newest builds", builds)

    def packs():
        found, _ = all_pages(f"/v1/apps/{app}/backgroundAssets")
        for p in found:
            print(f"  {p['attributes'].get('assetPackIdentifier')}: {p['attributes']}")
            vs, _ = all_pages(f"/v1/backgroundAssets/{p['id']}/versions")
            for v in vs:
                print(f"    version {v['attributes'].get('version')}: {v['attributes'].get('state')}")
    show("Asset packs", packs)

    def submissions():
        found, _ = all_pages(f"/v1/apps/{app}/reviewSubmissions")
        for s in found:
            items, _ = all_pages(f"/v1/reviewSubmissions/{s['id']}/items")
            states = [i["attributes"].get("state") for i in items]
            print(f"  {s['attributes'].get('platform')} {s['attributes'].get('state')}: {len(items)} items {states}")
        if not found:
            print("  none")
    show("Submissions", submissions)


if __name__ == "__main__":
    main()

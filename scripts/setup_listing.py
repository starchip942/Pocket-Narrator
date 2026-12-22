#!/usr/bin/env python3
"""Fill in Pocket Narrator's App Store listing for iOS 1.0.0. Safe to run again (it overwrites the text fields).

Sets: categories, subtitle, privacy policy link, age rating answers, content rights, free price, sale in every
territory except mainland China, the 1.0.0 version's description / keywords / promo text / support link / copyright, and the App
Review contact and notes (the phone number is left for the owner to type in App Store Connect).
Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import json
import pathlib

from asc import APIError, all_pages, app_id, call, rel

VERSION = "1.0.0"
# Mainland China wants a filing for apps with AI-made content, so the app isn't sold there for now (owner, Dec 22, 2026).
NOT_SOLD_IN = {"CHN"}
SITE = "https://hydrolabs-pocket-narrator.static.hf.space"
TEXT = json.loads((pathlib.Path(__file__).parent / "listing.json").read_text())


def editable_app_info(app):
    infos, _ = all_pages(f"/v1/apps/{app}/appInfos")
    for state in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "WAITING_FOR_REVIEW"):
        for i in infos:
            if i["attributes"].get("appStoreState") == state or i["attributes"].get("state") == state:
                return i["id"]
    return infos[0]["id"]


def set_app_info(info):
    call("PATCH", f"/v1/appInfos/{info}", {"data": {"type": "appInfos", "id": info, "relationships": {
        "primaryCategory": rel("appCategories", "PRODUCTIVITY"),
        "secondaryCategory": rel("appCategories", "UTILITIES")}}})
    print("Categories: Productivity, Utilities")
    locs, _ = all_pages(f"/v1/appInfos/{info}/appInfoLocalizations")
    for l in locs:
        if l["attributes"]["locale"] == "en-US":
            call("PATCH", f"/v1/appInfoLocalizations/{l['id']}", {"data": {
                "type": "appInfoLocalizations", "id": l["id"],
                "attributes": {"subtitle": TEXT["subtitle"], "privacyPolicyUrl": f"{SITE}/privacy.html"}}})
            print(f"Subtitle and privacy link set (name stays {l['attributes'].get('name')!r})")


def set_age_rating(info):
    """Every content question NONE / false, except optional ads. Types come from the API's own error replies."""
    import re
    current = call("GET", f"/v1/appInfos/{info}/ageRatingDeclaration")["data"]
    skip = {"kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
            "developerAgeRatingInfoUrl", "gracRatingClassificationNumber"}
    answers = {k: ("NONE" if isinstance(v, str) else False) for k, v in current["attributes"].items() if k not in skip}
    booleans = {"advertising", "gambling", "unrestrictedWebAccess", "lootBox", "messagingAndChat", "parentalControls",
                "ageAssurance", "userGeneratedContent", "healthOrWellnessTopics", "datingAndRelationships",
                "sharedLocation", "socialMedia", "socialMediaAgeRestricted"}
    for k in answers:
        answers[k] = False if k in booleans else "NONE"
    answers["advertising"] = True  # optional rewarded ads
    for _ in range(6):
        try:
            call("PATCH", f"/v1/ageRatingDeclarations/{current['id']}", {"data": {
                "type": "ageRatingDeclarations", "id": current["id"], "attributes": answers}})
            print(f"Age rating: no mature content, ads yes ({len(answers)} answers)")
            return
        except APIError as e:
            fixed = False
            for name, want in re.findall(r"attribute '(\w+)'\. Expected an? (\w+)", e.body):
                answers[name] = (name == "advertising") if want == "BOOLEAN" else "NONE"
                fixed = True
            if not fixed:
                print("Age rating not set automatically:", e)
                return
    print("Age rating: gave up after several tries")


def set_content_rights(app):
    call("PATCH", f"/v1/apps/{app}", {"data": {"type": "apps", "id": app,
                                                "attributes": {"contentRightsDeclaration": "USES_THIRD_PARTY_CONTENT"}}})
    print("Content rights: uses third-party content (open-licence voice models), with the rights to it")


def set_free_everywhere(app):
    points, _ = all_pages(f"/v1/apps/{app}/appPricePoints", **{"filter[territory]": "USA", "limit": "200"})
    free = next(p["id"] for p in points if float(p["attributes"]["customerPrice"]) == 0)
    try:
        call("POST", "/v1/appPriceSchedules", {
            "data": {"type": "appPriceSchedules", "relationships": {
                "app": rel("apps", app), "baseTerritory": rel("territories", "USA"),
                "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
            "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None},
                          "relationships": {"appPricePoint": rel("appPricePoints", free)}}]})
        print("Price: free")
    except APIError as e:
        print("Price not changed:", str(e)[:300])
    territories, _ = all_pages("/v1/territories", limit="200")
    included = [{"type": "territoryAvailabilities", "id": f"${{{t['id']}}}", "attributes": {"available": t["id"] not in NOT_SOLD_IN},
                 "relationships": {"territory": rel("territories", t["id"])}} for t in territories]
    try:
        call("POST", "/v2/appAvailabilities", {
            "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True},
                     "relationships": {"app": rel("apps", app), "territoryAvailabilities": {
                         "data": [{"type": "territoryAvailabilities", "id": i["id"]} for i in included]}}},
            "included": included})
        print(f"Available in {len(territories) - len(NOT_SOLD_IN)} territories and new ones, not in {sorted(NOT_SOLD_IN)}")
    except APIError as e:
        print("Availability already set, updating it:", str(e)[:300])
        stop_selling(app)


def stop_selling(app):
    """Turns off the NOT_SOLD_IN territories on an app whose availability is already set. Others stay as they are."""
    availability = call("GET", f"/v1/apps/{app}/appAvailabilityV2")["data"]["id"]
    path = f"/v2/appAvailabilities/{availability}/territoryAvailabilities"

    def rows():
        found, _ = all_pages(path, include="territory", limit="50")
        return {r["relationships"]["territory"]["data"]["id"]: r for r in found}

    before = rows()
    for code in sorted(NOT_SOLD_IN):
        if before[code]["attributes"]["available"]:
            call("PATCH", f"/v1/territoryAvailabilities/{before[code]['id']}", {"data": {
                "type": "territoryAvailabilities", "id": before[code]["id"], "attributes": {"available": False}}})
    after = rows()
    on = {c for c, r in after.items() if r["attributes"]["available"]}
    if on & NOT_SOLD_IN:
        raise SystemExit(f"Still sold in {sorted(on & NOT_SOLD_IN)}")
    print(f"Available in {len(on)} of {len(after)} territories, not in {sorted(set(after) - on)}")


def ios_version(app):
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    for v in versions:
        print(f"iOS version {v['attributes']['versionString']}: {v['attributes'].get('appStoreState')}")
    for v in versions:
        if v["attributes"]["versionString"] == VERSION:
            return v["id"]
    for v in versions:  # the first version App Store Connect made ("1.0"): rename it
        if v["attributes"].get("appStoreState") in ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED"):
            call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {
                "type": "appStoreVersions", "id": v["id"], "attributes": {"versionString": VERSION}}})
            print(f"Renamed iOS version to {VERSION}")
            return v["id"]
    return call("POST", "/v1/appStoreVersions", {"data": {
        "type": "appStoreVersions", "attributes": {"platform": "IOS", "versionString": VERSION},
        "relationships": {"app": rel("apps", app)}}})["data"]["id"]


def set_version(vid):
    call("PATCH", f"/v1/appStoreVersions/{vid}", {"data": {"type": "appStoreVersions", "id": vid,
                                                           "attributes": {"copyright": "2026 ETHEM SAHIN",
                                                                          "releaseType": "AFTER_APPROVAL"}}})
    locs, _ = all_pages(f"/v1/appStoreVersions/{vid}/appStoreVersionLocalizations")
    fields = {"description": TEXT["description"], "keywords": TEXT["keywords"],
              "promotionalText": TEXT["promotionalText"], "supportUrl": f"{SITE}/index.html",
              "marketingUrl": f"{SITE}/index.html"}
    en = [l for l in locs if l["attributes"]["locale"] == "en-US"]
    if en:
        call("PATCH", f"/v1/appStoreVersionLocalizations/{en[0]['id']}", {"data": {
            "type": "appStoreVersionLocalizations", "id": en[0]["id"], "attributes": fields}})
    else:
        call("POST", "/v1/appStoreVersionLocalizations", {"data": {
            "type": "appStoreVersionLocalizations", "attributes": {"locale": "en-US", **fields},
            "relationships": {"appStoreVersion": rel("appStoreVersions", vid)}}})
    print(f"Version {VERSION}: description, keywords, promo text, support link, copyright, release after approval")


def set_review(vid):
    attrs = {"contactFirstName": "ETHEM", "contactLastName": "SAHIN", "contactEmail": "tamamdirsutuck@gmail.com",
             "demoAccountRequired": False, "notes": TEXT["reviewNotes"]}
    try:
        detail = call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail").get("data")
    except APIError as e:
        if e.status != 404:
            raise
        detail = None
    if detail:
        call("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}", {"data": {
            "type": "appStoreReviewDetails", "id": detail["id"], "attributes": attrs}})
    else:
        call("POST", "/v1/appStoreReviewDetails", {"data": {
            "type": "appStoreReviewDetails", "attributes": attrs,
            "relationships": {"appStoreVersion": rel("appStoreVersions", vid)}}})
    print("App Review contact and notes set (add the phone number in App Store Connect)")


def main():
    for name, limit in (("subtitle", 30), ("promotionalText", 170), ("description", 4000), ("keywords", 100),
                        ("reviewNotes", 4000)):
        assert len(TEXT[name]) <= limit, f"{name} is {len(TEXT[name])} characters (max {limit})"
    app = app_id()
    info = editable_app_info(app)
    set_app_info(info)
    set_age_rating(info)
    set_content_rights(app)
    set_free_everywhere(app)
    vid = ios_version(app)
    set_version(vid)
    set_review(vid)
    print("done")


if __name__ == "__main__":
    main()

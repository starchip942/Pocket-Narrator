#!/usr/bin/env python3
"""Fill in Pocket Narrator's App Store listing for iOS 1.0.0. Safe to run again (it overwrites the text fields).

Sets: categories, subtitle, privacy policy link, age rating answers, content rights, free price in every
territory, the 1.0.0 version's description / keywords / promo text / support link / copyright, and the App
Review contact and notes (the phone number is left for the owner to type in App Store Connect).
Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import json
import pathlib

from asc import APIError, all_pages, app_id, call, rel

VERSION = "1.0.0"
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
    current = call("GET", f"/v1/appInfos/{info}/ageRatingDeclaration")["data"]
    attrs = current["attributes"]
    answers = {}
    for key, value in attrs.items():
        if key == "advertising":
            answers[key] = True                      # optional rewarded ads
        elif key in ("kidsAgeBand", "ageRatingOverride", "ageRatingOverrideV2", "koreaAgeRatingOverride",
                     "developerAgeRatingInfoUrl"):
            continue
        elif isinstance(value, bool) or key in ("gambling", "unrestrictedWebAccess", "lootBox", "messagingAndChat",
                                                "parentalControls", "ageAssurance", "userGeneratedContent",
                                                "healthOrWellnessTopics", "seventeenPlus", "gamblingAndContests"):
            answers[key] = False
        elif isinstance(value, str) or value is None:
            answers[key] = "NONE"
    try:
        call("PATCH", f"/v1/ageRatingDeclarations/{current['id']}", {"data": {
            "type": "ageRatingDeclarations", "id": current["id"], "attributes": answers}})
        print(f"Age rating: no mature content, ads yes ({len(answers)} answers)")
    except APIError as e:
        print("Age rating not set automatically:", e)
        print("Fields:", json.dumps(attrs))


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
    included = [{"type": "territoryAvailabilities", "id": f"${{{t['id']}}}", "attributes": {"available": True},
                 "relationships": {"territory": rel("territories", t["id"])}} for t in territories]
    try:
        call("POST", "/v2/appAvailabilities", {
            "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True},
                     "relationships": {"app": rel("apps", app), "territoryAvailabilities": {
                         "data": [{"type": "territoryAvailabilities", "id": i["id"]} for i in included]}}},
            "included": included})
        print(f"Available in all {len(territories)} territories and new ones")
    except APIError as e:
        print("Availability not changed (may already be set):", str(e)[:300])


def ios_version(app):
    versions, _ = all_pages(f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS"})
    for v in versions:
        if v["attributes"]["versionString"] == VERSION:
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
        detail = call("GET", f"/v1/appStoreVersions/{vid}/appStoreReviewDetail")["data"]
        call("PATCH", f"/v1/appStoreReviewDetails/{detail['id']}", {"data": {
            "type": "appStoreReviewDetails", "id": detail["id"], "attributes": attrs}})
    except APIError as e:
        if e.status != 404:
            raise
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

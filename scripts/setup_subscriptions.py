#!/usr/bin/env python3
"""Create Pocket Narrator's Pro subscriptions in App Store Connect. Safe to run again: it fills in what's missing.

    Group "Pro" (shown as "Pocket Narrator Pro")
      com.metesahin.pocketnarrator.pro.yearly   $29.99 / year   level 1
      com.metesahin.pocketnarrator.pro.monthly  $4.99 / month   level 2
    Both: every territory (prices equalized from the US price by Apple), new territories too,
          a 1-week free trial (Apple's introductory offer), no Family Sharing.

Runs in GitHub Actions (.github/workflows/app-store-setup.yml).
"""
import sys

from asc import APIError, all_pages, app_id, call, rel

GROUP = "Pro"
GROUP_DISPLAY = "Pocket Narrator Pro"
PLANS = [
    # product ID, reference name, period, US price, level, display name, description (45 characters max)
    ("com.metesahin.pocketnarrator.pro.yearly", "Pro Yearly", "ONE_YEAR", "29.99", 1,
     "Pro (Yearly)", "Every voice, no length limit, imports, no ads"),
    ("com.metesahin.pocketnarrator.pro.monthly", "Pro Monthly", "ONE_MONTH", "4.99", 2,
     "Pro (Monthly)", "Every voice, no length limit, imports, no ads"),
]
REVIEW_NOTE = (
    "Pro unlocks the Caramel 2, Phonon and VoxCPM2 voices, readings longer than 5,000 characters, the reading queue, voice cloning "
    "from a short recording, importing voice models, and removes the rewarded ad. The paywall opens from the "
    "gold gem button at the top right of every tab. Both plans start with a 1-week free trial.")


def find_group(app):
    groups, _ = all_pages(f"/v1/apps/{app}/subscriptionGroups")
    for g in groups:
        if g["attributes"]["referenceName"] == GROUP:
            return g["id"]
    gid = call("POST", "/v1/subscriptionGroups", {"data": {
        "type": "subscriptionGroups", "attributes": {"referenceName": GROUP},
        "relationships": {"app": rel("apps", app)}}})["data"]["id"]
    print(f"Created group {GROUP}")
    return gid


def ensure_group_localization(gid):
    locs, _ = all_pages(f"/v1/subscriptionGroups/{gid}/subscriptionGroupLocalizations")
    if any(l["attributes"]["locale"] == "en-US" for l in locs):
        return
    call("POST", "/v1/subscriptionGroupLocalizations", {"data": {
        "type": "subscriptionGroupLocalizations",
        "attributes": {"locale": "en-US", "name": GROUP_DISPLAY},
        "relationships": {"subscriptionGroup": rel("subscriptionGroups", gid)}}})
    print("Added the group's English name")


def ensure_subscription(gid, product, name, period, level):
    subs, _ = all_pages(f"/v1/subscriptionGroups/{gid}/subscriptions")
    for s in subs:
        if s["attributes"]["productId"] == product:
            return s["id"]
    sid = call("POST", "/v1/subscriptions", {"data": {
        "type": "subscriptions",
        "attributes": {"name": name, "productId": product, "subscriptionPeriod": period, "groupLevel": level,
                       "familySharable": False, "reviewNote": REVIEW_NOTE},
        "relationships": {"group": rel("subscriptionGroups", gid)}}})["data"]["id"]
    print(f"Created {product}")
    return sid


def ensure_localization(sid, display, description):
    locs, _ = all_pages(f"/v1/subscriptions/{sid}/subscriptionLocalizations")
    if any(l["attributes"]["locale"] == "en-US" for l in locs):
        return
    call("POST", "/v1/subscriptionLocalizations", {"data": {
        "type": "subscriptionLocalizations",
        "attributes": {"locale": "en-US", "name": display, "description": description},
        "relationships": {"subscription": rel("subscriptions", sid)}}})
    print(f"  English name: {display}")


def us_price_point(sid, price):
    points, _ = all_pages(f"/v1/subscriptions/{sid}/pricePoints", **{"filter[territory]": "USA", "limit": "200"})
    for p in points:
        if p["attributes"]["customerPrice"] == price:
            return p["id"]
    sys.exit(f"No US price point of ${price}")


def price_points(sid, price):
    """The US point for `price` and Apple's matching point in every other territory."""
    usa = us_price_point(sid, price)
    points, _ = all_pages(f"/v1/subscriptionPricePoints/{usa}/equalizations", include="territory", limit="200")
    return [("USA", usa)] + [(p["relationships"]["territory"]["data"]["id"], p["id"]) for p in points]


def ensure_prices(sid, todo):
    existing, inc = all_pages(f"/v1/subscriptions/{sid}/prices", include="territory", limit="200")
    have = {e["relationships"]["territory"]["data"]["id"] for e in existing
            if e.get("relationships", {}).get("territory", {}).get("data")}
    added = 0
    for territory, point in todo:
        if territory in have:
            continue
        call("POST", "/v1/subscriptionPrices", {"data": {
            "type": "subscriptionPrices", "attributes": {"preserveCurrentPrice": False},
            "relationships": {"subscription": rel("subscriptions", sid),
                              "subscriptionPricePoint": rel("subscriptionPricePoints", point),
                              "territory": rel("territories", territory)}}})
        have.add(territory)
        added += 1
    print(f"  prices: {added} added, {len(have)} territories")
    return sorted(have)


def ensure_availability(sid, territories):
    try:
        call("GET", f"/v1/subscriptions/{sid}/subscriptionAvailability")
        print("  availability already set")
        return
    except APIError as e:
        if e.status != 404:
            raise
    call("POST", "/v1/subscriptionAvailabilities", {"data": {
        "type": "subscriptionAvailabilities", "attributes": {"availableInNewTerritories": True},
        "relationships": {"subscription": rel("subscriptions", sid),
                          "availableTerritories": {"data": [{"type": "territories", "id": t} for t in territories]}}}})
    print(f"  available in {len(territories)} territories and new ones")


def ensure_free_trial(sid, territories):
    offers, _ = all_pages(f"/v1/subscriptions/{sid}/introductoryOffers", include="territory", limit="200")
    have = {o["relationships"]["territory"]["data"]["id"] for o in offers
            if o.get("relationships", {}).get("territory", {}).get("data")}
    added = 0
    for t in territories:
        if t in have:
            continue
        call("POST", "/v1/subscriptionIntroductoryOffers", {"data": {
            "type": "subscriptionIntroductoryOffers",
            "attributes": {"duration": "ONE_WEEK", "offerMode": "FREE_TRIAL", "numberOfPeriods": 1},
            "relationships": {"subscription": rel("subscriptions", sid), "territory": rel("territories", t)}}})
        added += 1
    print(f"  1-week free trial: {added} added, {len(have) + added} territories")


def main():
    app = app_id()
    gid = find_group(app)
    ensure_group_localization(gid)
    for product, name, period, price, level, display, description in PLANS:
        sid = ensure_subscription(gid, product, name, period, level)
        print(f"{product} ({sid})")
        ensure_localization(sid, display, description)
        todo = price_points(sid, price)
        # Territories first: a price can only be set where the subscription is available.
        ensure_availability(sid, sorted({t for t, _ in todo}))
        territories = ensure_prices(sid, todo)
        ensure_free_trial(sid, territories)
    print("done")


if __name__ == "__main__":
    main()

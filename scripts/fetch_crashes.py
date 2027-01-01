#!/usr/bin/env python3
"""Collect what users and testers tell Apple about the app, for choosing what the next version should fix.

From App Store Connect: crash reports and written feedback shared through TestFlight, App Store reviews, Apple's daily
crash counts, and hang / launch / disk-write signatures. Apple's API gives no crash logs from App Store users.
(Messages from the form in Settings don't pass through here: they are in the feedback server's own database.)

Runs in GitHub Actions (.github/workflows/crashes.yml) with the same API key as the TestFlight upload. The repository is
public, so the run's log shows only build status and counts, and everything people wrote goes into reports/, which the
workflow encrypts for scripts/reports-cert.pem before uploading it.
"""
import csv
import gzip
import io
import json
import os
import pathlib
import urllib.request

import asc

OUT = pathlib.Path("reports")
DEVICE = ("createdDate", "comment", "deviceModel", "osVersion", "locale", "appUptimeInMilliseconds",
          "diskBytesAvailable", "batteryPercentage")  # not the tester's name or email: nothing here needs them
failed = []


def source(name, collect):
    """Runs one source. A failure is reported and fails the run at the end, but doesn't stop the other sources."""
    try:
        items = collect()
    except Exception as e:  # noqa: BLE001 - network, API and format errors alike
        status = e.status if isinstance(e, asc.APIError) else ""
        failed.append(name)
        print(f"{name}: FAILED {type(e).__name__} {status}")
        (OUT / f"{name}-error.txt").write_text(str(e))
        return
    print(f"{name}: {len(items)}")
    (OUT / f"{name}.json").write_text(json.dumps(items, indent=1, ensure_ascii=False))


def builds(app):
    found, included = asc.all_pages("/v1/builds", **{
        "filter[app]": app, "sort": "-uploadedDate", "limit": "200", "include": "preReleaseVersion,buildBetaDetail"})
    included = {(i["type"], i["id"]): i["attributes"] for i in included}

    def inc(build, name):
        data = (build["relationships"].get(name) or {}).get("data")
        return included.get((data["type"], data["id"]), {}) if data else {}

    out = []
    for b in found:
        a, pre, beta = b["attributes"], inc(b, "preReleaseVersion"), inc(b, "buildBetaDetail")
        out.append({"id": b["id"], "build": a["version"], "version": pre.get("version"), "platform": pre.get("platform"),
                    "state": a["processingState"], "uploaded": a["uploadedDate"], "expired": a["expired"],
                    "internal": beta.get("internalBuildState"), "external": beta.get("externalBuildState")})
    return out


def testflight(app, kind, known):
    """Crash or screenshot feedback, with the build each one came from."""
    found, _ = asc.all_pages(f"/v1/apps/{app}/{kind}", limit="200", include="build", sort="-createdDate")
    items = []
    for s in found:
        build = ((s["relationships"].get("build") or {}).get("data") or {}).get("id")
        item = {"id": s["id"], "build": known.get(build), **{k: s["attributes"].get(k) for k in DEVICE}}
        stem = f"{(item['createdDate'] or 'unknown')[:19].replace(':', '-')}-{s['id'][:8]}"
        if kind == "betaFeedbackCrashSubmissions":
            try:
                log = asc.call("GET", f"/v1/betaFeedbackCrashSubmissions/{s['id']}/crashLog")
                text = (log.get("data") or {}).get("attributes", {}).get("logText")
            except asc.APIError as e:
                if e.status != 404:
                    raise
                text = None
            if text:
                (OUT / f"{stem}.txt").write_text(text)
                item["log"] = f"{stem}.txt"
        else:
            item["screenshots"] = []
            for n, shot in enumerate(s["attributes"].get("screenshots") or []):
                name = f"{stem}-{n}.jpg"
                with urllib.request.urlopen(shot["url"], timeout=120) as r:
                    (OUT / name).write_bytes(r.read())
                item["screenshots"].append(name)
        items.append(item)
    return items


def reviews(app):
    found, _ = asc.all_pages(f"/v1/apps/{app}/customerReviews", limit="200", sort="-createdDate")
    keep = ("rating", "title", "body", "createdDate", "territory")
    return [{"id": r["id"], **{k: r["attributes"].get(k) for k in keep}} for r in found]


def signatures(known):
    """Where the newest builds hang, launch slowly or write too much. Empty until enough people use a build."""
    out = []
    for build_id, number in list(known.items())[:5]:
        try:
            found, _ = asc.all_pages(f"/v1/builds/{build_id}/diagnosticSignatures", limit="50")
        except asc.APIError as e:
            if e.status == 404:  # Apple has nothing for this build
                continue
            raise
        for s in found:
            logs = asc.call("GET", f"/v1/diagnosticSignatures/{s['id']}/logs", limit="2")
            out.append({"id": s["id"], "build": number, **s["attributes"], "logs": logs.get("productData")})
    return out


def crash_counts(app):
    """Apple's "App Crashes" report. Apple starts making reports once asked, and leaves out fewer than five people."""
    requests, _ = asc.all_pages(f"/v1/apps/{app}/analyticsReportRequests", **{"filter[accessType]": "ONGOING"})
    active = [r for r in requests if not r["attributes"].get("stoppedDueToInactivity")]
    if not active:
        active = [asc.call("POST", "/v1/analyticsReportRequests", {"data": {
            "type": "analyticsReportRequests", "attributes": {"accessType": "ONGOING"},
            "relationships": {"app": asc.rel("apps", app)}}})["data"]]
        print("Asked Apple to start making daily reports")
    rows = []
    reports, _ = asc.all_pages(f"/v1/analyticsReportRequests/{active[0]['id']}/reports", **{"filter[name]": "App Crashes"})
    for report in reports:
        days, _ = asc.all_pages(f"/v1/analyticsReports/{report['id']}/instances", **{"filter[granularity]": "DAILY"})
        days.sort(key=lambda d: d["attributes"]["processingDate"])
        for day in days[-30:]:
            segments, _ = asc.all_pages(f"/v1/analyticsReportInstances/{day['id']}/segments")
            for segment in segments:
                with urllib.request.urlopen(segment["attributes"]["url"], timeout=120) as r:
                    text = gzip.decompress(r.read()).decode("utf-8")
                rows += [{"processed": day["attributes"]["processingDate"], **row}
                         for row in csv.DictReader(io.StringIO(text), delimiter="\t")]
    return rows


def main():
    OUT.mkdir(exist_ok=True)
    app = asc.app_id()
    all_builds = []

    def list_builds():
        all_builds.extend(builds(app))
        return all_builds

    source("builds", list_builds)
    for b in all_builds[:10]:
        print(f"  Build {b['build']} {b['platform']}: {b['state']} uploaded {b['uploaded']} expired={b['expired']} "
              f"internal={b['internal']} external={b['external']}")
    known = {b["id"]: b["build"] for b in all_builds if b["platform"] == "IOS"}
    numbers = {b["id"]: f"{b['build']} {b['platform']}" for b in all_builds}
    source("testflight-crashes", lambda: testflight(app, "betaFeedbackCrashSubmissions", numbers))
    source("testflight-feedback", lambda: testflight(app, "betaFeedbackScreenshotSubmissions", numbers))
    source("reviews", lambda: reviews(app))
    source("signatures", lambda: signatures(known))
    source("crash-counts", lambda: crash_counts(app))
    # Read by the workflow's last step: the reports that did arrive are uploaded first.
    (OUT / "FAILED").write_text("\n".join(failed))


if __name__ == "__main__":
    main()

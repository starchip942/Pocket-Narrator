"""Small App Store Connect API client shared by the setup scripts (JWT from the ASC_* environment values)."""
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com"


def token():
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000, "aud": "appstoreconnect-v1"},
        os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"})


class APIError(Exception):
    def __init__(self, status, body):
        super().__init__(f"HTTP {status}: {body[:1500]}")
        self.status = status
        self.body = body


def call(method, path, body=None, **params):
    url = (path if path.startswith("http") else API + path)
    if params:
        url += ("&" if "?" in url else "?") + urllib.parse.urlencode(params)
    data = json.dumps(body).encode() if body is not None else None
    for attempt in range(5):
        req = urllib.request.Request(url, data=data, method=method, headers={
            "Authorization": "Bearer " + token(), "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            text = e.read().decode(errors="replace")
            if e.code in (429, 500, 502, 503) and attempt < 4:
                time.sleep(5 * (attempt + 1))
                continue
            raise APIError(e.code, text)


def all_pages(path, **params):
    out, included = [], []
    page = call("GET", path, **params)
    while True:
        out += page.get("data", [])
        included += page.get("included", [])
        nxt = page.get("links", {}).get("next")
        if not nxt:
            return out, included
        page = call("GET", nxt)


def app_id():
    apps = call("GET", "/v1/apps", **{"filter[bundleId]": os.environ["APP_IDENTIFIER"]})
    if not apps.get("data"):
        sys.exit("App not found in App Store Connect")
    return apps["data"][0]["id"]


def rel(type_, id_):
    return {"data": {"type": type_, "id": id_}}

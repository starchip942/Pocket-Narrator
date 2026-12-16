#!/usr/bin/env python3
"""Put the owner's real details into the project in one go (launch day, docs/LAUNCH-DAY.md).

    python3 scripts/set_identity.py --bundle-id com.yourname.pocketnarrator --team-id ABCDE12345 \
        --admob-app-id ca-app-pub-1234~5678 --admob-rewarded ca-app-pub-1234/9999 \
        --privacy-url https://yourname.github.io/pocket-narrator/privacy --name "Your Name" --email you@example.org

Every option is optional: pass only what you have; run it again later for the rest. It prints each change and
checks afterwards that no placeholder it was given a value for is left.
"""
import argparse
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PLACEHOLDER_BUNDLE = "com.example.pocketnarrator"
TEST_ADMOB_APP = "ca-app-pub-3940256099942544~1458002511"
TEST_ADMOB_REWARDED = "ca-app-pub-3940256099942544/1712485313"
PLACEHOLDER_PRIVACY = "https://example.com/pocket-narrator/privacy"


def edit(path, pairs, regex=False):
    p = ROOT / path
    text = p.read_text(encoding="utf-8")
    new = text
    for old, rep in pairs:
        new = re.sub(old, rep, new) if regex else new.replace(old, rep)
    if new != text:
        p.write_text(new, encoding="utf-8")
        print(f"  updated {path}")
    return new != text


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--bundle-id", help="e.g. com.yourname.pocketnarrator (lowercase, dots, no spaces)")
    ap.add_argument("--team-id", help="10-character Apple Team ID")
    ap.add_argument("--admob-app-id", help="ca-app-pub-...~...")
    ap.add_argument("--admob-rewarded", help="ca-app-pub-.../... (the Rewarded ad unit)")
    ap.add_argument("--privacy-url", help="public https link to the privacy policy")
    ap.add_argument("--name", help="your name or company, for the privacy policy")
    ap.add_argument("--email", help="contact email for the privacy policy and App Store")
    a = ap.parse_args()

    problems = []
    if a.bundle_id and not re.fullmatch(r"[a-z0-9]+(\.[a-z0-9-]+){2,}", a.bundle_id):
        problems.append("--bundle-id should look like com.yourname.pocketnarrator (lowercase)")
    if a.team_id and not re.fullmatch(r"[A-Z0-9]{10}", a.team_id):
        problems.append("--team-id is 10 capital letters/digits")
    if a.admob_app_id and "~" not in a.admob_app_id:
        problems.append("--admob-app-id contains a ~ (the rewarded unit ID has a / instead)")
    if a.admob_rewarded and "/" not in a.admob_rewarded:
        problems.append("--admob-rewarded contains a /")
    if a.privacy_url and not a.privacy_url.startswith("https://"):
        problems.append("--privacy-url must start with https://")
    if problems:
        sys.exit("\n".join(problems))

    if a.bundle_id:
        b = a.bundle_id
        prefix = b.rsplit(".", 1)[0]
        print(f"Bundle ID -> {b}")
        edit("project.yml", [(PLACEHOLDER_BUNDLE, b)])
        edit("project.yml", [(r"(PRODUCT_BUNDLE_IDENTIFIER: \S+) +# TODO\(owner\)[^\n]*", r"\1")], regex=True)
        edit("project.yml", [(r"bundleIdPrefix: com\.example[^\n]*", f"bundleIdPrefix: {prefix}")], regex=True)
        edit("fastlane/Appfile", [(PLACEHOLDER_BUNDLE, b)])
        edit("App/Support/AppConfig.swift", [(PLACEHOLDER_BUNDLE, b)])
        edit("StoreKit/Products.storekit", [(PLACEHOLDER_BUNDLE, b)])
        edit("docs/SETUP-GUIDE.md", [("<bundle id>", b)])
    if a.team_id:
        print(f"Team ID -> {a.team_id}")
        edit("project.yml", [(r'DEVELOPMENT_TEAM: "[A-Z0-9]*"[^\n]*', f'DEVELOPMENT_TEAM: "{a.team_id}"')], regex=True)
    if a.admob_app_id:
        print("AdMob app ID set")
        edit("project.yml", [(TEST_ADMOB_APP, a.admob_app_id)])
    if a.admob_rewarded:
        print("AdMob rewarded unit set")
        edit("App/Support/AppConfig.swift", [(TEST_ADMOB_REWARDED, a.admob_rewarded),
                                             ("This is Google's public TEST unit: it always shows test ads.",
                                              "The live rewarded unit.")])
    if a.privacy_url:
        print(f"Privacy policy URL -> {a.privacy_url}")
        edit("App/Support/AppConfig.swift", [(PLACEHOLDER_PRIVACY, a.privacy_url)])
    if a.name:
        edit("docs/privacy-policy.md", [("[YOUR NAME]", a.name)])
    if a.email:
        edit("docs/privacy-policy.md", [("[CONTACT EMAIL]", a.email)])

    # Report what's still a placeholder anywhere.
    left = []
    checks = [("project.yml", PLACEHOLDER_BUNDLE, "bundle ID"), ("project.yml", 'DEVELOPMENT_TEAM: ""', "Team ID"),
              ("project.yml", TEST_ADMOB_APP, "AdMob app ID (test ads until set)"),
              ("App/Support/AppConfig.swift", TEST_ADMOB_REWARDED, "AdMob rewarded unit (test ads until set)"),
              ("App/Support/AppConfig.swift", PLACEHOLDER_PRIVACY, "privacy policy URL"),
              ("docs/privacy-policy.md", "[YOUR NAME]", "your name in the privacy policy"),
              ("docs/privacy-policy.md", "[CONTACT EMAIL]", "contact email in the privacy policy")]
    for path, needle, label in checks:
        if needle in (ROOT / path).read_text(encoding="utf-8"):
            left.append(label)
    print("\nStill to fill in: " + (", ".join(left) if left else "nothing. All set."))


if __name__ == "__main__":
    main()

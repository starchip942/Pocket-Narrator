#!/bin/bash
# App Store screenshots from the real app: iPhone 6.9" and iPad 13" simulators, Debug build with -StoreDemo YES
# (StoreDemo.swift), a sample text and a few Library items. Raw captures go to build/store-shots/<device>/.
# scripts/frame_store_shots.py then adds the captions.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/store-shots
mkdir -p "$OUT"

xcodebuild -project OfflineVoices.xcodeproj -scheme OfflineVoices -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build \
  -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO -skipPackagePluginValidation -skipMacroValidation \
  build > build/store-xcodebuild.log 2>&1 || { tail -50 build/store-xcodebuild.log; exit 1; }
APP=$(find build/Build/Products -name "OfflineVoices.app" -path "*iphonesimulator*" | head -1)
BUNDLE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")

# Newest simulator whose name starts with the given text.
pick() {
  xcrun simctl list devices available -j | python3 -c '
import json, sys
want = sys.argv[1]
for runtime, items in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    if "iOS" in runtime:
        for d in items:
            if d["name"].startswith(want):
                print(d["udid"], d["name"], sep="|"); sys.exit(0)
sys.exit("no simulator named " + want)' "$1"
}

TEXT="The fog lifted slowly over the harbour as the first boats slipped out past the old lighthouse. Gulls called over the water, and somewhere in town a bakery opened its doors. Mara pulled her coat tighter, checked the map one more time, and started walking toward the cliffs."

for spec in "iphone|iPhone 17 Pro Max" "ipad|iPad Pro 13-inch"; do
  key=${spec%%|*}; want=${spec#*|}
  found=$(pick "$want"); UDID=${found%%|*}; echo "$key: ${found#*|} ($UDID)"
  mkdir -p "$OUT/$key"
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
  xcrun simctl install "$UDID" "$APP"
  DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
  mkdir -p "$DATA/Library/Application Support" "$DATA/Library/Generations"
  printf '%s' "$TEXT" > "$DATA/Library/Application Support/Draft.txt"
  python3 - "$DATA/Library/Generations" <<'PY'
import json, sys, uuid, datetime, pathlib
folder = pathlib.Path(sys.argv[1])
now = datetime.datetime.now(datetime.timezone.utc)
items = [("Chapter 3: The road out of Haven", "am_adam", 412, 3, 6100),
         ("Welcome to the channel. Today we're building", "af_heart", 95, 40, 1310),
         ("Notes for Thursday: start with the budget", "bm_george", 63, 180, 880),
         ("The history of the printing press began", "af_bella", 248, 1500, 3600),
         ("Recipe: lemon bars. You'll need four eggs", "am_michael", 71, 4000, 990)]
records = []
for title, voice, seconds, minutes_ago, chars in items:
    rid = str(uuid.uuid4()).upper()
    (folder / f"{rid}.caf").write_bytes(bytes(int(seconds * 48_000)))  # about the size of 24 kHz 16-bit audio
    records.append({"id": rid, "createdAt": (now - datetime.timedelta(minutes=minutes_ago)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "model": "kokoro", "voice": voice, "precision": "fp32", "fileName": f"{rid}.caf",
                    "characterCount": chars, "durationSeconds": float(seconds), "title": title, "isComplete": True})
(folder / "index.json").write_text(json.dumps({"records": records}, indent=1))
PY
  shoot() { # name, extra launch arguments...
    local name=$1; shift
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$UDID" "$BUNDLE" -hasSeenOnboarding YES -StoreDemo YES "$@"
    sleep 14
    xcrun simctl io "$UDID" screenshot "$OUT/$key/$name.png"
  }
  shoot 1-create -ScreenshotTab speak
  shoot 2-voices -ScreenshotTab voices
  shoot 3-library -ScreenshotTab library
  shoot 4-settings -ScreenshotTab settings
  shoot 5-pro -ScreenshotTab speak -ShowPro YES
  xcrun simctl shutdown "$UDID" || true
done
ls -R "$OUT"

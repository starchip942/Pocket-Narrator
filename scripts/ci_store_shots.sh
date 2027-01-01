#!/bin/bash
# App Store screenshots from the real app: iPhone 6.9" and iPad 13" simulators, Debug build with -StoreDemo YES
# (StoreDemo.swift), a real reading and a few Library items. Raw captures go to build/store-shots/<device>/.
# scripts/frame_store_shots.py then adds the captions.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/store-shots
mkdir -p "$OUT"

xcodebuild -project OfflineVoices.xcodeproj -scheme OfflineVoices -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build \
  -clonedSourcePackagesDirPath build/SourcePackages \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO -skipPackagePluginValidation -skipMacroValidation \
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

# The reading on Create: the start of Moby-Dick (public domain), really read by Kokoro before the screenshots.
TEXT="Call me Ishmael. Some years ago, never mind how long precisely, having little or no money in my purse, and nothing particular to interest me on shore, I thought I would sail about a little and see the watery part of the world. It is a way I have of driving off the spleen and regulating the circulation. Whenever I find myself growing grim about the mouth; whenever it is a damp, drizzly November in my soul; whenever I find myself involuntarily pausing before coffin warehouses, and bringing up the rear of every funeral I meet, then, I account it high time to get to sea as soon as I can."
TOAST="Good evening, everyone. For those who don't know me, I'm Anna's older brother, which means I've had thirty-one years to collect stories about her. She asked me to keep it short, and she asked me not to mention the canoe. I can promise her one of those."

for spec in "iphone|iPhone 17 Pro Max" "ipad|iPad Pro 13-inch"; do
  key=${spec%%|*}; want=${spec#*|}
  found=$(pick "$want"); UDID=${found%%|*}; echo "$key: ${found#*|} ($UDID)"
  mkdir -p "$OUT/$key"
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100 || true
  xcrun simctl install "$UDID" "$APP"
  DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
  mkdir -p "$DATA/Library/Application Support" "$DATA/Library/Generations"
  printf '%s' "$TEXT" > "$DATA/Library/Application Support/Draft.txt"
  python3 - "$DATA/Library/Generations" <<'PY'
import datetime, json, pathlib, sys, uuid
folder = pathlib.Path(sys.argv[1])
now = datetime.datetime.now(datetime.timezone.utc)
# title, model, voice, seconds, minutes ago. Titles are cut the way the app cuts them (GenerationRecord.makeTitle).
items = [("Episode 12. Why do old bridges hum? If you've ever stood…", "kokoro", "af_heart", 754, 95),
         ("Alice was beginning to get very tired of sitting by her…", "kokoro", "bf_emma", 1268, 300),
         ("Biology, week 4: photosynthesis and the Calvin cycle", "kokoro", "am_michael", 402, 1500),
         ("Good evening, everyone. For those who don't know me, I'm…", "kokoro", "am_adam", 96, 1560),
         ("Once upon a midnight dreary, while I pondered, weak and…", "kokoro", "bm_george", 431, 2960),
         ("Lentil soup. Start with two onions, and take your time…", "kokoro", "af_bella", 83, 4500),
         ("Meeting notes, Tuesday. The new shelves arrive on the 14th", "kokoro", "am_eric", 127, 5900),
         ("It is a truth universally acknowledged, that a single man…", "kokoro", "bf_isabella", 1985, 7400),
         ("Museum guide, room 3. The clock on your left still runs", "kokoro", "bm_fable", 214, 8900),
         ("Practice interview: tell me about a time you changed your…", "kokoro", "af_sarah", 168, 11600),
         ("You don't know about me without you have read a book by…", "kokoro", "am_puck", 903, 13200)]
records = []
for title, model, voice, seconds, minutes_ago in items:
    rid = str(uuid.uuid4()).upper()
    with open(folder / f"{rid}.caf", "wb") as f:
        f.truncate(seconds * 96_000)  # the size of 48 kHz 16-bit audio, without writing it
    records.append({"id": rid, "createdAt": (now - datetime.timedelta(minutes=minutes_ago)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "model": model, "voice": voice, "precision": "fp16", "fileName": f"{rid}.caf",
                    "characterCount": seconds * 15, "durationSeconds": float(seconds), "title": title, "isComplete": True})
(folder / "index.json").write_text(json.dumps({"records": records}, indent=1))
PY
  start() { # extra launch arguments...
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
    xcrun simctl launch "$UDID" "$BUNDLE" -hasSeenOnboarding YES -StoreDemo YES -voice.kokoro bm_george "$@"
  }
  shoot() { # name, extra launch arguments...
    local name=$1; shift
    start "$@"
    sleep 14
    xcrun simctl io "$UDID" screenshot "$OUT/$key/$name.png"
  }
  # Make the reading once. The same text, voice and speed again plays it back right away, so the shots after this one
  # show a real recording being played.
  start -ReadAtLaunch "$TEXT"
  for _ in $(seq 100); do
    sleep 3
    if grep -q '"recipe"' "$DATA/Library/Generations/index.json"; then break; fi
  done
  grep -q '"recipe"' "$DATA/Library/Generations/index.json" || { xcrun simctl io "$UDID" screenshot "$OUT/$key/no-reading.png"; echo "::error::Kokoro made no reading"; exit 1; }

  shoot 1-create -ScreenshotTab speak -ReadAtLaunch "$TEXT"
  shoot 2-voices -ScreenshotTab voices -BrowseVoices kokoro \
    -favoriteVoices '("kokoro:bm_george", "kokoro:af_heart", "kokoro:bf_emma", "kokoro:am_michael")'
  shoot 3-characters -ScreenshotTab voices -BrowseVoices phonon -selectedModel phonon -voice.phonon captain-silas-blackwater \
    -favoriteVoices '("phonon:captain-silas-blackwater", "phonon:vyrmathrax-the-ancient", "phonon:the-snow-queen", "phonon:grub-the-ogre", "phonon:fairy-godmother", "phonon:sir-bramwell", "phonon:old-mortlake", "phonon:master-aldric", "phonon:fennick-the-young-elf")'
  shoot 4-library -ScreenshotTab library -ReadAtLaunch "$TEXT"
  shoot 5-export -ScreenshotTab library -ExportFirst YES
  shoot review-pro -ScreenshotTab speak -ShowPro YES
  xcrun simctl terminate "$UDID" "$BUNDLE" || true
  printf '%s' "$TOAST" > "$DATA/Library/Application Support/Draft.txt"
  shoot 6-private -ScreenshotTab speak -TypeAtLaunch YES -voice.kokoro am_adam
  xcrun simctl shutdown "$UDID" || true
done
ls -R "$OUT"

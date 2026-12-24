#!/bin/bash
# Build the app for an iPhone simulator, launch it, and save screenshots to build/screenshots.
# Used by CI; also works on any Mac with Xcode and XcodeGen.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/screenshots
rm -f build/screenshots/app-status.txt

# Pick the first available iPhone simulator (names change with every Xcode release).
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
for runtime, items in sorted(devices.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for d in items:
        if d["name"].startswith("iPhone"):
            print(d["udid"]); sys.exit(0)
sys.exit("no iPhone simulator found")
')
echo "Simulator: $UDID"

xcodebuild \
  -project OfflineVoices.xcodeproj \
  -scheme OfflineVoices \
  -configuration Debug \
  -destination "id=$UDID" \
  -derivedDataPath build \
  -clonedSourcePackagesDirPath build/SourcePackages \
  CODE_SIGNING_ALLOWED=NO -skipPackagePluginValidation -skipMacroValidation \
  build | tee build/xcodebuild.log | grep -E "error:|warning: .*(OfflineVoices|App/)|BUILD (SUCCEEDED|FAILED)" || true

if ! grep -q "BUILD SUCCEEDED" build/xcodebuild.log; then
  echo "Build failed — see build/xcodebuild.log"
  cp build/xcodebuild.log build/screenshots/ || true
  exit 1
fi

APP=$(find build/Build/Products -name "OfflineVoices.app" -path "*iphonesimulator*" | head -1)
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$APP"
xcrun simctl launch "$UDID" "$BUNDLE_ID"

sleep 8
xcrun simctl io "$UDID" screenshot build/screenshots/01-launch.png
# Kokoro loads and warms up in the background; give it time, then capture again.
sleep 40
xcrun simctl io "$UDID" screenshot build/screenshots/02-model-loaded.png
# Each tab, past the welcome screen (debug builds read these launch arguments).
for tab in speak voices library settings; do
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ScreenshotTab $tab
  sleep 20
  xcrun simctl io "$UDID" screenshot "build/screenshots/tab-$tab.png"
  # Note whether the app is still running (a black screen without the tab bar means it crashed or hung).
  # Not grep -q: it stops at the first match, and pipefail then counts the cut-off list as "not running".
  if xcrun simctl spawn "$UDID" launchctl list | grep "$BUNDLE_ID" > /dev/null; then echo "$tab: running"; else echo "$tab: NOT RUNNING"; fi \
    | tee -a build/screenshots/app-status.txt
done
# Waits up to 3 minutes for a finished reading by a model ($1) in the Library's index ($DATA), and describes it.
wait_for_reading() {
  local reading
  for _ in $(seq 60); do
    sleep 3
    reading=$(python3 - "$DATA/Library/Generations" "$1" <<'PY'
import json, os, sys
folder, model = sys.argv[1:]
try:
    records = json.load(open(os.path.join(folder, "index.json")))["records"]
except (OSError, ValueError):
    sys.exit()
for r in records:
    if r["model"] == model and r["isComplete"] and r["durationSeconds"] > 1:
        size = os.path.getsize(os.path.join(folder, r["fileName"]))
        print(f'{r["model"]} {r["precision"]} {r["voice"]}: {r["durationSeconds"]:.1f} s, {size} bytes')
PY
)
    [ -n "$reading" ] && break
  done
  echo "$reading"
}

# Kokoro has to read right after installing, with nothing downloaded: Apple's reviewers get no asset packs, and neither
# does the simulator. A finished reading shows up in the Library's index.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl uninstall "$UDID" "$BUNDLE_ID"
xcrun simctl install "$UDID" "$APP"
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ReadAtLaunch "Hello from a phone that has downloaded nothing at all."
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)
READING=$(wait_for_reading kokoro)
xcrun simctl io "$UDID" screenshot build/screenshots/first-reading.png
echo "First reading without a download: ${READING:-NONE}" | tee -a build/screenshots/app-status.txt

# Phonon (Pro) has to read too. Its files are put where the app downloads them, from Gradium's own release.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
curl -sSfL --retry 3 -o build/phonon.zip https://github.com/gradium-ai/xn-ptts/releases/download/v0.10.1/phonon-31m-en-coreml.zip
echo "4019f3cda8e9922872243e5fdbcf33b359ff47f09b66050d7715f993450a4d14  build/phonon.zip" | shasum -a 256 -c -
rm -rf build/phonon && unzip -q build/phonon.zip -d build/phonon
PHONON="$DATA/Library/Application Support/Models/phonon-fp16"
rm -rf "$PHONON" && mkdir -p "$(dirname "$PHONON")"
cp -R build/phonon/phonon-31m-en "$PHONON"
touch "$PHONON/.complete"
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -UnlockPro YES -selectedModel phonon \
  -ReadAtLaunch "Hello from the small voice. It costs \$5, and it reads on phones the big ones don't fit on."
PHONON_READING=$(wait_for_reading phonon)
xcrun simctl io "$UDID" screenshot build/screenshots/phonon-reading.png
echo "Phonon: ${PHONON_READING:-NONE}" | tee -a build/screenshots/app-status.txt
cp "$DATA"/Library/Generations/*.caf build/screenshots/ 2>/dev/null || true

# Crash reports and the app's own log, for anything that went wrong above.
cp ~/Library/Logs/DiagnosticReports/*OfflineVoices* build/screenshots/ 2>/dev/null || true
cp ~/Library/Logs/DiagnosticReports/*Pocket* build/screenshots/ 2>/dev/null || true
xcrun simctl spawn "$UDID" log show --last 6m --style compact \
  --predicate "process == \"OfflineVoices\" AND (messageType == error OR messageType == fault)" \
  > build/screenshots/app-errors.log 2>&1 || true
cp build/xcodebuild.log build/screenshots/ || true
echo "Screenshots saved to build/screenshots"
if grep -q "NOT RUNNING" build/screenshots/app-status.txt; then
  echo "::error::The app crashed or closed by itself (see app-status.txt and the crash reports)"
  exit 1
fi
if [ -z "$READING" ]; then
  echo "::error::Kokoro made no audio in a fresh install (see first-reading.png and app-errors.log)"
  exit 1
fi
if [ -z "$PHONON_READING" ]; then
  echo "::error::Phonon made no audio (see phonon-reading.png and app-errors.log)"
  exit 1
fi

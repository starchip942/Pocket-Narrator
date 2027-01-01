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
# Waits for a finished reading by a model ($1), up to 3 minutes or $2 tries of 3 seconds, in the Library's index ($DATA), and describes it.
wait_for_reading() {
  local reading
  for _ in $(seq "${2:-60}"); do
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

# The bug report form, empty and after sending a test message to the real server (which doesn't keep it).
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ScreenshotTab settings -ShowFeedback YES
sleep 10
xcrun simctl io "$UDID" screenshot build/screenshots/feedback-form.png
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ScreenshotTab settings -ShowFeedback YES -SendFeedback "Simulator check"
sleep 15
xcrun simctl io "$UDID" screenshot build/screenshots/feedback-sent.png

# The question after a crash.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ShowCrashReport YES
sleep 10
xcrun simctl io "$UDID" screenshot build/screenshots/crash-question.png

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
# Apple's own audio tools have to be able to open the file the app wrote.
AUDIO=$(afinfo "$(ls "$DATA"/Library/Generations/*.caf | head -1)" | grep "estimated duration" || true)
echo "Apple's reader: ${AUDIO:-NONE}" | tee -a build/screenshots/app-status.txt

# The app closed in the middle of a reading: what was made has to be in the Library when it opens again.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ReadAtLaunch "$(python3 -c 'print("The harbor was quiet, and nobody saw the boat leave. " * 90)')"
for i in $(seq 150); do
  sleep 1
  [ $((i % 10)) = 0 ] && ls -l "$DATA/Library/Generations" | grep "caf$" || true
  [ -n "$(find "$DATA/Library/Generations" -name "*.caf" -newer build/screenshots/first-reading.png -size +600k)" ] && break
done
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
ls -la "$DATA/Library/Generations"
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ScreenshotTab library
sleep 8
xcrun simctl io "$UDID" screenshot build/screenshots/recovered-reading.png
RECOVERED=$(python3 - "$DATA/Library/Generations/index.json" <<'PY'
import json, sys
for r in json.load(open(sys.argv[1]))["records"]:
    if not r["isComplete"] and r["durationSeconds"] > 1:
        print(f'{r["title"]!r}, {r["durationSeconds"]:.1f} s')
PY
)
echo "Kept from a reading cut short: ${RECOVERED:-NONE}" | tee -a build/screenshots/app-status.txt

# The Pro page on a device too small for the big voices says so above the prices.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -StoreDemo YES -ShowPro YES -MemoryGB 6
sleep 12
xcrun simctl io "$UDID" screenshot build/screenshots/pro-small-device.png

# A text over the free limit has to bring up the offer: Pro, or one ad.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -ReadAtLaunch "$(python3 -c 'print("The fog lifted slowly. " * 250)')"
sleep 15
xcrun simctl io "$UDID" screenshot build/screenshots/long-text-offer.png

# Phonon (Pro) has to read too, after the app downloads it (117 MB) from Hugging Face like it does for everyone.
xcrun simctl terminate "$UDID" "$BUNDLE_ID" || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -hasSeenOnboarding YES -UnlockPro YES -selectedModel phonon -DownloadAtLaunch YES \
  -ReadAtLaunch "Hello from the small voice. It costs \$5, and it reads on phones the big ones don't fit on."
PHONON_READING=$(wait_for_reading phonon 160)
xcrun simctl io "$UDID" screenshot build/screenshots/phonon-reading.png
echo "Phonon: ${PHONON_READING:-NONE}" | tee -a build/screenshots/app-status.txt
du -sh "$DATA/Library/Application Support/Models/phonon-fp16" | tee -a build/screenshots/app-status.txt || true
cp "$DATA"/Library/Generations/*.caf build/screenshots/ 2>/dev/null || true

# Crash reports and the app's own log, for anything that went wrong above.
cp ~/Library/Logs/DiagnosticReports/*OfflineVoices* build/screenshots/ 2>/dev/null || true
cp ~/Library/Logs/DiagnosticReports/*Pocket* build/screenshots/ 2>/dev/null || true
xcrun simctl spawn "$UDID" log show --last 12m --style compact \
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
if [ -z "$AUDIO" ]; then
  echo "::error::Apple's audio tools can't open the reading the app saved"
  exit 1
fi
if [ -z "$RECOVERED" ]; then
  echo "::error::A reading cut short by the app closing wasn't kept (see recovered-reading.png)"
  exit 1
fi
if [ -z "$PHONON_READING" ]; then
  echo "::error::Phonon made no audio (see phonon-reading.png and app-errors.log)"
  exit 1
fi

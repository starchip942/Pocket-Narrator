#!/bin/bash
# Runs as the app's last build step. Some prebuilt frameworks from Swift packages (onnxruntime, from sherpa-onnx)
# ship an Info.plist without the minimum OS version, and the App Store refuses the upload (ITMS-90208).
# The value has to match what the framework's binary was built for, so it is read from the binary itself
# (vtool) and written into the Info.plist only where it is missing or different. Then that framework is signed again.
set -euo pipefail
DIR="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH:-}"
[ -d "$DIR" ] || exit 0
if [ "${PLATFORM_NAME}" = "macosx" ]; then KEY=LSMinimumSystemVersion; else KEY=MinimumOSVersion; fi
for FW in "$DIR"/*.framework; do
  [ -d "$FW" ] || continue
  PLIST="$FW/Info.plist"; [ -f "$PLIST" ] || PLIST="$FW/Resources/Info.plist"; [ -f "$PLIST" ] || continue
  EXE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST" 2>/dev/null || basename "$FW" .framework)
  BIN="$FW/$EXE"; [ -f "$BIN" ] || continue
  BUILT_FOR=$(xcrun vtool -show-build "$BIN" 2>/dev/null | awk '/minos/ {print $2; exit}')
  [ -n "$BUILT_FOR" ] || continue
  CURRENT=$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$PLIST" 2>/dev/null || true)
  [ "$CURRENT" = "$BUILT_FOR" ] && continue
  echo "Setting $KEY of $(basename "$FW") from '${CURRENT:-none}' to $BUILT_FOR (what its binary was built for)"
  /usr/libexec/PlistBuddy -c "Delete :$KEY" "$PLIST" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :$KEY string $BUILT_FOR" "$PLIST"
  if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,flags --timestamp=none "$FW"
  fi
done

#!/bin/bash
# Runs as the app's last build step. Some prebuilt frameworks from Swift packages (onnxruntime, from sherpa-onnx)
# ship an Info.plist without the minimum OS version the App Store checks, so the upload is refused
# ("does not support the minimum OS Version", error 90208). This writes the app's own minimum into each
# embedded framework that lacks a matching one, then signs that framework again.
set -euo pipefail
DIR="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH:-}"
[ -d "$DIR" ] || exit 0
if [ "${PLATFORM_NAME}" = "macosx" ]; then KEY=LSMinimumSystemVersion; MIN="${MACOSX_DEPLOYMENT_TARGET}"; else KEY=MinimumOSVersion; MIN="${IPHONEOS_DEPLOYMENT_TARGET}"; fi
for FW in "$DIR"/*.framework; do
  [ -d "$FW" ] || continue
  PLIST="$FW/Info.plist"; [ -f "$PLIST" ] || PLIST="$FW/Resources/Info.plist"; [ -f "$PLIST" ] || continue
  CURRENT=$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$PLIST" 2>/dev/null || true)
  if [ "$CURRENT" != "$MIN" ]; then
    echo "Setting $KEY of $(basename "$FW") from '${CURRENT:-none}' to $MIN"
    /usr/libexec/PlistBuddy -c "Delete :$KEY" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :$KEY string $MIN" "$PLIST"
    if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
      codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --preserve-metadata=identifier,flags --timestamp=none "$FW"
    fi
  fi
done

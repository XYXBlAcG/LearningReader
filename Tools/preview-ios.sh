#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEVICE="${1:-}"
if [ -z "$DEVICE" ]; then
  DEVICE=$(xcrun simctl list devices available -j | python3 -c 'import json,sys
devices=json.load(sys.stdin)["devices"]
for items in devices.values():
    for item in items:
        if item["name"]=="iPhone 18 Pro":
            print(item["udid"]); raise SystemExit
for items in devices.values():
    for item in items:
        if item["name"].startswith("iPhone"):
            print(item["udid"]); raise SystemExit')
fi
if [ -z "$DEVICE" ]; then
  echo "No available iPhone simulator." >&2
  exit 1
fi
python3 Tools/prepare_integral_cas.py
xcodegen generate --spec Apps/iOS/project.yml >/dev/null
xcodebuild -project Apps/iOS/LearningReader.xcodeproj -scheme LearningReader -configuration Debug -sdk iphonesimulator -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath build/iOS-Sim CODE_SIGNING_ALLOWED=NO build > build/ios-sim-build.log 2>&1 || { tail -80 build/ios-sim-build.log; exit 1; }
APP="build/iOS-Sim/Build/Products/Debug-iphonesimulator/LearningReader.app"
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl launch "$DEVICE" "$BUNDLE_ID"
open /Applications/Xcode.app/Contents/Applications/DeviceHub.app 2>/dev/null || true
echo "Simulator $DEVICE is running ($BUNDLE_ID); review the UI manually."

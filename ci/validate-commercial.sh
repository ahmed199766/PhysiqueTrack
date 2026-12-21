#!/bin/bash
set -euo pipefail
mkdir -p qa-output/screenshots
if ! command -v xcodegen >/dev/null; then brew install xcodegen; fi
xcodegen generate
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; candidates=[x for v in reversed(list(d.values())) for x in v]; names=("iPhone 17 Pro","iPhone 16 Pro","iPhone 15 Pro","iPhone 17","iPhone 16"); print(next((x["udid"] for n in names for x in candidates if x["name"]==n), ""))')"
[[ -n "$device" ]] || { xcrun simctl list devices available; exit 1; }
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100 || true
result=0
xcodebuild -project PhysiqueTrack.xcodeproj -scheme PhysiqueTrack \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  -resultBundlePath qa-output/PhysiqueTrack.xcresult CODE_SIGNING_ALLOWED=NO test \
  2>&1 | tee qa-output/xcodebuild.log || result=$?
if [[ -d qa-output/PhysiqueTrack.xcresult ]]; then
  xcrun xcresulttool export attachments --path qa-output/PhysiqueTrack.xcresult \
    --output-path qa-output/screenshots || true
fi
exit "$result"

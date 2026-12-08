#!/bin/bash
set -euo pipefail
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; groups=json.load(sys.stdin)["devices"]; devices=[d for group in reversed(list(groups.values())) for d in group]; names=["iPhone 17 Pro Max","iPhone 16 Pro Max","iPhone 15 Pro Max","iPhone 15 Plus","iPhone 14 Pro Max"]; print(next((d["udid"] for name in names for d in devices if d["name"]==name), ""))')"
[[ -n "$device" ]] || { echo 'No supported large iPhone simulator installed'; xcrun simctl list devices available; exit 1; }
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time '9:41' --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState unplugged --batteryLevel 100
app="$CM_BUILD_DIR/screenshot-build/Build/Products/Debug-iphonesimulator/PhysiqueTrack.app"
id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
xcrun simctl install "$device" "$app"
out="$CM_BUILD_DIR/screenshot-artifacts"
mkdir -p "$out"/{en,ar}
printf 'Simulator: %s\nCommit: %s\nFictional data and illustrated sample images only.\n' "$device" "$(git rev-parse HEAD)" > "$out/verification.txt"
for lang in en ar; do
    locale=en_US
    [[ "$lang" != ar ]] || locale=ar_IQ
    for spec in '0:01-Progress-Log:NO' '1:02-Photo-Comparison:NO' '2:03-Weight-Trends:NO' '0:04-New-Entry:YES'; do
        IFS=: read -r tab file form <<< "$spec"
        xcrun simctl terminate "$device" "$id" || true
        xcrun simctl launch "$device" "$id" -AppleLanguages "($lang)" -AppleLocale "$locale" -ScreenshotSeed YES -ScreenshotTab "$tab" -ScreenshotNewEntry "$form"
        sleep 3
        raw="$out/capture.png"
        jpeg="$out/$lang/$file.jpg"
        xcrun simctl io "$device" screenshot "$raw"
        sips -s format jpeg -s formatOptions best "$raw" --out "$jpeg" >/dev/null
        rm "$raw"
        dims="$(sips -g pixelWidth -g pixelHeight "$jpeg" | awk '/pixelWidth:/{w=$2}/pixelHeight:/{print w"x"$2}')"
        case "$dims" in 1320x2868|1290x2796|1260x2736) : ;; *) echo "Unexpected required screenshot dimensions: $dims"; exit 1 ;; esac
        printf '%s/%s.jpg: %s\n' "$lang" "$file" "$dims" | tee -a "$out/verification.txt"
    done
done
(cd "$out" && zip -q -r PhysiqueTrack-App-Store-Screenshots.zip en ar verification.txt)

#!/usr/bin/env bash
set -euo pipefail
umask 077

bundle_id="com.physiquetrack.app"
plist=/usr/libexec/PlistBuddy
: "${DISTRIBUTION_P12_BASE64:?Set the distribution certificate secret}"
: "${DISTRIBUTION_P12_PASSWORD:?Set the distribution certificate password secret}"
: "${APP_STORE_PROFILE_BASE64:?Set the App Store profile secret}"
: "${ASC_PRIVATE_KEY:?Set the App Store Connect API private key secret}"
[[ "$ASC_KEY_ID" =~ ^[A-Z0-9]{10}$ ]]
[[ "$ASC_ISSUER_ID" =~ ^[0-9a-fA-F-]{36}$ ]]

sign_dir="$(mktemp -d "$RUNNER_TEMP/physiquetrack-sign.XXXXXX")"
keychain="$sign_dir/release.keychain-db"
profile_dest=""
asc_key_dest=""
cleanup() {
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    if [[ -n "$profile_dest" ]]; then rm -f -- "$profile_dest"; fi
    if [[ -n "$asc_key_dest" ]]; then rm -f -- "$asc_key_dest"; fi
    rm -f -- "$sign_dir/cert.p12" "$sign_dir/profile.mobileprovision" "$sign_dir/profile.plist" "$sign_dir/export.plist"
    rmdir "$sign_dir" || true
}
trap cleanup EXIT

printf '%s' "$DISTRIBUTION_P12_BASE64" | base64 -D > "$sign_dir/cert.p12"
printf '%s' "$APP_STORE_PROFILE_BASE64" | base64 -D > "$sign_dir/profile.mobileprovision"
security cms -D -i "$sign_dir/profile.mobileprovision" > "$sign_dir/profile.plist"
profile_uuid="$("$plist" -c 'Print :UUID' "$sign_dir/profile.plist")"
profile_name="$("$plist" -c 'Print :Name' "$sign_dir/profile.plist")"
[[ "$profile_uuid" =~ ^[0-9A-Fa-f-]{36}$ ]]
[[ "$("$plist" -c 'Print :Entitlements:application-identifier' "$sign_dir/profile.plist")" == "$APPLE_TEAM_ID.$bundle_id" ]]
[[ "$("$plist" -c 'Print :Entitlements:get-task-allow' "$sign_dir/profile.plist")" == false ]]
if "$plist" -c 'Print :ProvisionedDevices' "$sign_dir/profile.plist" >/dev/null 2>&1; then
    echo 'Use an App Store distribution profile, not a device-limited profile.'
    exit 1
fi
profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_dir"
profile_dest="$profile_dir/$profile_uuid.mobileprovision"
cp "$sign_dir/profile.mobileprovision" "$profile_dest"

keychain_password="$(openssl rand -hex 24)"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$sign_dir/cert.p12" -k "$keychain" -P "$DISTRIBUTION_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain"
security list-keychains -d user -s "$keychain"
unset DISTRIBUTION_P12_BASE64 DISTRIBUTION_P12_PASSWORD APP_STORE_PROFILE_BASE64

archive_path="$RUNNER_TEMP/PhysiqueTrack.xcarchive"
xcodebuild -project PhysiqueTrack.xcodeproj -scheme PhysiqueTrack -configuration Release \
    -destination 'generic/platform=iOS' -archivePath "$archive_path" \
    "DEVELOPMENT_TEAM=$APPLE_TEAM_ID" "CURRENT_PROJECT_VERSION=$BUILD_NUMBER" \
    CODE_SIGN_STYLE=Manual 'CODE_SIGN_IDENTITY=Apple Distribution' \
    "PROVISIONING_PROFILE_SPECIFIER=$profile_name" archive

app="$archive_path/Products/Applications/PhysiqueTrack.app"
codesign --verify --deep --strict "$app"
[[ "$("$plist" -c 'Print :CFBundleVersion' "$app/Info.plist")" == "$BUILD_NUMBER" ]]
plutil -lint "$app/PrivacyInfo.xcprivacy"

python3 - "$sign_dir/export.plist" "$profile_name" "$bundle_id" <<'PY'
import os, plistlib, sys

with open(sys.argv[1], "wb") as handle:
    plistlib.dump({
        "method": "app-store-connect",
        "destination": "export",
        "teamID": os.environ["APPLE_TEAM_ID"],
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "manageAppVersionAndBuildNumber": False,
        "provisioningProfiles": {sys.argv[3]: sys.argv[2]},
    }, handle)
PY
xcodebuild -exportArchive -archivePath "$archive_path" \
    -exportPath "$RUNNER_TEMP/physiquetrack-export" -exportOptionsPlist "$sign_dir/export.plist"

ipa="$RUNNER_TEMP/physiquetrack-export/PhysiqueTrack.ipa"
test -f "$ipa"
asc_dir="$HOME/.appstoreconnect/private_keys"
mkdir -p "$asc_dir"
asc_key_dest="$asc_dir/AuthKey_$ASC_KEY_ID.p8"
printf '%s\n' "$ASC_PRIVATE_KEY" > "$asc_key_dest"
unset ASC_PRIVATE_KEY
xcrun altool --validate-app --type ios --file "$ipa" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"
xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID"

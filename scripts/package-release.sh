#!/bin/bash
# Notarize the release bundle and sign the final, stapled archive for Sparkle.
set -euo pipefail
cd "$(dirname "$0")/.."

build_dir="${CONTROL_HAND_BUILD_DIR:?Missing release build directory}"
output="${CONTROL_HAND_RELEASE_DIR:?Missing release output directory}"
tools="${SPARKLE_TOOLS:?Missing verified Sparkle tools}"
key_file="${SPARKLE_KEY_FILE:?Missing updater key file}"
keychain="${NOTARY_KEYCHAIN:?Missing temporary notarization keychain}"
profile="${NOTARY_PROFILE:?Missing notarization profile}"
app="$build_dir/Control Hand.app"
plist="$app/Contents/Info.plist"
read_plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist"; }
version="$(read_plist CFBundleShortVersionString)"
build="$(read_plist CFBundleVersion)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$(read_plist CFBundleIdentifier)" == "com.ethansk.MagicFinger" ]]
[[ "$(read_plist SUPublicEDKey)" == "$("$tools/generate_keys" --account "$SPARKLE_ACCOUNT" -p)" ]]
[[ "$(lipo -archs "$app/Contents/MacOS/ControlHand")" == arm64 ]]
codesign --verify --deep --strict "$app"
codesign -dv --verbose=4 "$app" 2>&1 | grep -Fxq 'TeamIdentifier=T34G959ZG8'

mkdir -p "$output"
notary_dir="$(mktemp -d "$output/notary.XXXXXXXX")"
upload="$notary_dir/ControlHand.zip"
trap 'rm -f -- "$upload"; rmdir "$notary_dir"' EXIT
ditto -c -k --keepParent "$app" "$upload"
xcrun notarytool submit "$upload" --keychain "$keychain" --keychain-profile "$profile" --wait \
  --output-format json > "$output/notary-receipt.json"
jq -e '.status == "Accepted" and (.id | type == "string")' "$output/notary-receipt.json" >/dev/null
submission="$(jq -r '.id' "$output/notary-receipt.json")"
xcrun notarytool log "$submission" --keychain "$keychain" --keychain-profile "$profile" "$output/notary-log.json"
jq -e '.status == "Accepted" and ((.issues // []) | length == 0)' "$output/notary-log.json" >/dev/null
printf 'Apple notarization accepted. Submission ID %s\n' "$submission"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
codesign --verify --deep --strict "$app"

archive="$output/ControlHand-macOS-arm64.zip"
ditto -c -k --keepParent "$app" "$archive"
"$tools/sign_update" --ed-key-file "$key_file" "$archive" > "$output/enclosure-signature.txt"
python3 scripts/write-appcast.py "$version" "$build" "$output"
signature="$(sed -nE 's/.*sparkle:edSignature="([A-Za-z0-9+/=]+)".*/\1/p' "$output/enclosure-signature.txt")"
"$tools/sign_update" --verify --ed-key-file "$key_file" "$archive" "$signature"
"$tools/sign_update" --ed-key-file "$key_file" "$output/appcast.xml"
"$tools/sign_update" --verify --ed-key-file "$key_file" "$output/appcast.xml"
(cd "$output" && shasum -a 256 ControlHand-macOS-arm64.zip > SHA256SUMS)

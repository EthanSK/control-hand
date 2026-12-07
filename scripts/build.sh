#!/bin/zsh
# Builds build.noindex/Control Hand.app: compiles the release binary, renders the icon, copies
# Info.plist and signs the bundle. Safe to rerun; it replaces only its own output bundle. It
# never installs, launches or touches permissions.
# Usage: zsh scripts/build.sh   (prints the app path on success) — Claude Opus 5.5
set -euo pipefail
cd "${0:A:h:h}"

scratch="${CONTROL_HAND_SWIFT_BUILD_DIR:-$PWD/.build.noindex}"
output="${CONTROL_HAND_BUILD_DIR:-$PWD/build.noindex}"
app="$output/Control Hand.app"

swift build --scratch-path "$scratch" -c release --arch arm64 --product ControlHand
bin_dir="$(swift build --scratch-path "$scratch" -c release --arch arm64 --show-bin-path)"

# Rebuild the bundle each time so files removed from the source can't linger in it.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$bin_dir/ControlHand" "$app/Contents/MacOS/ControlHand"
cp Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/HandDetected.wav "$app/Contents/Resources/HandDetected.wav"
plutil -lint "$app/Contents/Info.plist" >/dev/null
framework="$scratch/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
ditto "$framework" "$app/Contents/Frameworks/Sparkle.framework"
executable="$app/Contents/MacOS/ControlHand"
rpath='@executable_path/../Frameworks'
if ! otool -l "$executable" | awk '$1 == "path" { print $2 }' | grep -Fxq "$rpath"; then
  install_name_tool -add_rpath "$rpath" "$executable"
fi
install -m 644 "$scratch/checkouts/Sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
if [[ -f LICENSE ]]; then
  install -m 644 LICENSE "$app/Contents/Resources/LICENSE.txt"
fi

icons="$scratch/icons"
iconset="$scratch/ControlHand.iconset"
rm -rf "$iconset"
mkdir -p "$iconset"
swift scripts/make-icon.swift "$icons"
for spec in '16 16' '16@2x 32' '32 32' '32@2x 64' '128 128' '128@2x 256' '256 256' '256@2x 512' '512 512' '512@2x 1024'; do
  parts=(${=spec})
  base="${parts[1]%%@*}"
  scale="${parts[1]#$base}"
  cp "$icons/icon-${parts[2]}.png" "$iconset/icon_${base}x${base}${scale}.png"
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/ControlHand.icns"

# Keep the same identity for camera and Automation consent. Sign nested Sparkle
# code with the same team so hardened runtime library validation can load it.
identity="${CONTROL_HAND_SIGNING_IDENTITY:-${MAGIC_FINGER_SIGNING_IDENTITY:-}}"
if [[ -z "$identity" ]]; then
  identities="$(security find-identity -v -p codesigning)"
  identity="$(print -r -- "$identities" | awk -F'"' '/Developer ID Application:/{print $2; exit}')"
  [[ -n "$identity" ]] || identity="$(print -r -- "$identities" | awk -F'"' '/Apple Development:/{print $2; exit}')"
fi
signing_args=(--force --options runtime --timestamp=none)
if [[ "${CONTROL_HAND_RELEASE:-0}" == 1 ]]; then
  [[ "$identity" == Developer\ ID\ Application:* ]] || { print -u2 "A Developer ID identity is required"; exit 1; }
  [[ -f LICENSE ]] || { print -u2 "The app license is required"; exit 1; }
  [[ -n "$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' Info.plist)" ]] || exit 1
  signing_args=(--force --options runtime --timestamp)
elif [[ -z "$identity" ]]; then
  print -u2 'No signing identity found; signing ad hoc. macOS will ask for Camera and Accessibility again after each rebuild.'
  identity=-
fi
embedded="$app/Contents/Frameworks/Sparkle.framework"
for component in "$embedded/Versions/B/Autoupdate" "$embedded/Versions/B/Updater.app" \
    "$embedded/Versions/B/XPCServices/Downloader.xpc" "$embedded/Versions/B/XPCServices/Installer.xpc" "$embedded"; do
  codesign "${signing_args[@]}" --sign "$identity" "$component"
done
codesign "${signing_args[@]}" --sign "$identity" --entitlements Resources/ControlHand.entitlements "$app"
codesign --verify --deep --strict "$app"
print -r -- "$app"

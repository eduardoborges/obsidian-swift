#!/usr/bin/env bash
# Builds ObsidianSwift.app in Release and packages build/ObsidianSwift.dmg with a shortcut to /Applications.
# The version comes from version.txt.
# SIGN_IDENTITY signs for distribution (Developer ID, hardened runtime). Without it the app is signed ad hoc.
# NOTARY_KEY_ID, NOTARY_ISSUER_ID and NOTARY_KEY_P8 add notarization.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$(cat version.txt)"
xcodegen generate --quiet
xcodebuild -project ObsidianSwift.xcodeproj -scheme ObsidianSwift -configuration Release \
  -derivedDataPath build/DerivedData ARCHS=arm64 \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$version" -quiet build

app=build/DerivedData/Build/Products/Release/ObsidianSwift.app
out=build/ObsidianSwift.dmg

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements App/ObsidianSwift.entitlements \
    --sign "$SIGN_IDENTITY" "$app"
fi

if [[ -n "${SIGN_IDENTITY:-}" && -n "${NOTARY_KEY_ID:-}" ]]; then
  key=$(mktemp)
  trap 'rm -f "$key"' EXIT
  printf '%s' "$NOTARY_KEY_P8" > "$key"
  ditto -c -k --keepParent "$app" build/notarize.zip
  xcrun notarytool submit build/notarize.zip --key "$key" --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" --wait
  xcrun stapler staple "$app"
  rm build/notarize.zip
fi

stage=$(mktemp -d)
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Obsidian Swift" -srcfolder "$stage" -ov -format UDZO "$out"
rm -rf "$stage"
echo "OK: $out ($(du -h "$out" | cut -f1))"

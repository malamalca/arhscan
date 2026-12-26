#!/bin/bash
# Build a signed App Store package. Nothing is uploaded. See docs/release/app-store.md.
set -euo pipefail
cd "$(dirname "$0")"
fail() { echo "error: $*" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || fail "Run this script on your Mac."
command -v flutter >/dev/null || fail "Flutter is missing from PATH."
sdk="$(xcrun --sdk iphoneos --show-sdk-version)" || fail "Select a full Xcode installation first."
# Apple requires the iOS 26 SDK since April 28, 2026 and iOS 27 from April 2027.
min=26
[[ "$(date +%Y%m)" -ge 202704 ]] && min=27
[[ "${sdk%%.*}" -ge "$min" ]] || fail "The App Store requires the iOS $min SDK. This Xcode has iOS $sdk."

flutter pub get
settings="$(xcodebuild -project ios/Runner.xcodeproj -target Runner -configuration Release -showBuildSettings 2>/dev/null)"
team="$(awk '$1 == "DEVELOPMENT_TEAM" { print $3 }' <<<"$settings")"
bundle="$(awk '$1 == "PRODUCT_BUNDLE_IDENTIFIER" { print $3 }' <<<"$settings")"
[[ -n "$team" && "$team" != "ABCDE12345" ]] || fail "No signing team. Copy ios/Flutter/Signing.xcconfig.example to ios/Flutter/Signing.xcconfig and set your Team ID."
echo "Building $(awk '$1 == "version:" { print $2 }' pubspec.yaml) as $bundle for team $team"

flutter analyze --no-pub
flutter test --no-pub
rm -rf build/ios/ipa
flutter build ipa --release --no-pub --export-options-plist=ios/ExportOptions.plist

shopt -s nullglob
packages=(build/ios/ipa/*.ipa)
[[ ${#packages[@]} -eq 1 ]] || fail "No .ipa was exported. Open build/ios/archive/Runner.xcarchive in Xcode for details."
contents="$(unzip -l "${packages[0]}")"
grep -q 'Runner.app/PrivacyInfo.xcprivacy' <<<"$contents" || fail "The privacy manifest is missing from the package."
echo
echo "Ready: ${packages[0]}"
echo "Upload it with Apple's Transporter app, then continue with docs/release/app-store.md."

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Run this script on your Mac in Terminal."
  exit 1
fi
if ! command -v flutter >/dev/null; then
  echo "Flutter is missing from PATH. See the iOS setup section of README.md."
  exit 1
fi
if ! xcodebuild -version || ! xcrun --sdk iphoneos --show-sdk-path; then
  echo "Select a full Xcode installation and install its iOS SDK first."
  exit 1
fi
flutter --version
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build ios --debug --no-codesign --no-pub
echo "Unsigned build complete. In Xcode choose Runner, Signing & Capabilities."
echo "Select a team, enter a unique bundle identifier and run on your LiDAR iPhone."
open ios/Runner.xcworkspace

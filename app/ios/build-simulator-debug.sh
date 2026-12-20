#!/usr/bin/env bash
set -euo pipefail



cd "$(dirname "$0")"
case "$(uname -m)" in
  arm64) simulator_arch=arm64 ;;
  x86_64) simulator_arch=x86_64 ;;
  *) echo "Unsupported simulator host architecture" >&2; exit 1 ;;
esac

xcrun xcodebuild -workspace Runner.xcworkspace -scheme Runner \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ../build/ios-simulator-debug-derived \
  ARCHS="$simulator_arch" ONLY_ACTIVE_ARCH=YES build

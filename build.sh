#!/bin/bash
# Builds build/SnippingTool.app (ad-hoc signed with a stable designated requirement,
# so macOS keeps your granted permissions across rebuilds).
set -euo pipefail
cd "$(dirname "$0")"
APP=build/SnippingTool.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$APP/Contents/MacOS/SnippingTool"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - -r='designated => identifier "local.snippingtool"' "$APP"
echo "Built $APP"

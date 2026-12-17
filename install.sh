#!/bin/bash
# Build, install to /Applications and (re)launch.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
pkill -x SnippingTool 2>/dev/null || true
sleep 0.5
rm -rf ~/Applications/SnippingTool.app /Applications/SnippingTool.app
cp -R build/SnippingTool.app /Applications/
open /Applications/SnippingTool.app
echo "Installed and launched /Applications/SnippingTool.app"

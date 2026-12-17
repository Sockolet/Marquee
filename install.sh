#!/bin/bash
# Build, install to /Applications and (re)launch.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
pkill -x Marquee 2>/dev/null || true
sleep 0.5
rm -rf ~/Applications/Marquee.app /Applications/Marquee.app
cp -R build/Marquee.app /Applications/
open /Applications/Marquee.app
echo "Installed and launched /Applications/Marquee.app"

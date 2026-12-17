#!/bin/bash
# Turn the stock macOS screenshot shortcuts off (so they can't fight with Snipping Tool) or back on.
#   ./scripts/system-shortcuts.sh off
#   ./scripts/system-shortcuts.sh on
set -euo pipefail
case "${1:-}" in off) V="<false/>";; on) V="<true/>";; *) echo "usage: $0 on|off"; exit 1;; esac

set_key() {  # id, key-char-code, virtual-keycode, modifier-mask
  defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add "$1" \
    "<dict><key>enabled</key>$V<key>value</key><dict><key>parameters</key><array><integer>$2</integer><integer>$3</integer><integer>$4</integer></array><key>type</key><string>standard</string></dict></dict>"
}
set_key 28  51 20 1179648   # Cmd+Shift+3        screen -> file
set_key 29  51 20 1441792   # Ctrl+Cmd+Shift+3   screen -> clipboard
set_key 30  52 21 1179648   # Cmd+Shift+4        region -> file
set_key 31  52 21 1441792   # Ctrl+Cmd+Shift+4   region -> clipboard
set_key 184 53 23 1179648   # Cmd+Shift+5        screenshot toolbar

/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u 2>/dev/null || true
echo "Stock screenshot shortcuts: $1. If it doesn't take effect immediately, log out and back in."

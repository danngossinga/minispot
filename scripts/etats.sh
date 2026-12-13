#!/bin/zsh
# Opens minispot in « états » mode: a pretend player and pretend Spotify lists, with a window to pick the
# state. Quits the normal minispot first (they would share the notch); relaunch it afterwards with
#   open build/minispot.app
set -e
cd "$(dirname "$0")/.."
osascript -e 'tell application id "io.github.danngossinga.minispot" to quit' 2>/dev/null || true
for _ in {1..20}; do pgrep -f build/minispot.app/Contents/MacOS >/dev/null || break; sleep 0.25; done
open -n build/minispot.app --args --etats

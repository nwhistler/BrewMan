#!/bin/bash
# Build the release app from this checkout and install it over the running copy.
#   scripts/install.sh [destination]     default: /Applications/BrewMan.app
# Brew Man's "Update" button runs this. Set BREWMAN_NO_RELAUNCH=1 to skip quitting
# and reopening the app (used for testing).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="${1:-/Applications/BrewMan.app}"
LOG="$HOME/Library/Logs/BrewMan-update.log"

echo "==> Building the release app"
"$ROOT/scripts/bundle.sh"

echo "==> Preparing $DEST"
rm -rf "$DEST.new"
ditto "$ROOT/build/BrewMan.app" "$DEST.new"

if [[ -z "${BREWMAN_NO_RELAUNCH:-}" ]]; then
    echo "==> Restarting Brew Man"
    # The app that started this script is about to quit and close our output pipe, so
    # ignore SIGPIPE/SIGHUP and send the rest of the output to a log file.
    trap '' PIPE HUP
    mkdir -p "$(dirname "$LOG")"
    exec >>"$LOG" 2>&1
    echo "--- $(date) ---"
    /usr/bin/osascript -e 'tell application id "com.nate.BrewMan" to quit' || true
    for _ in $(seq 1 40); do
        pgrep -f "$DEST/Contents/MacOS/BrewMan" >/dev/null || break
        sleep 0.25
    done
fi

rm -rf "$DEST"
mv "$DEST.new" "$DEST"
echo "==> Installed $DEST"

if [[ -z "${BREWMAN_NO_RELAUNCH:-}" ]]; then
    open "$DEST"
fi

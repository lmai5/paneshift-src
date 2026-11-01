#!/bin/bash
# Removes Paneshift and everything macOS remembers about it, to test the first-run flow from scratch.
# Usage: Scripts/uninstall.sh            (keeps build/ so you can reinstall without recompiling)
#        Scripts/uninstall.sh --all      (also deletes build/ and .build/)
set -uo pipefail
cd "$(dirname "$0")/.."
BUNDLE_ID=com.paneshift.Paneshift

# Quitting hands Cmd+Tab back to macOS.
if pgrep -x Paneshift >/dev/null; then
    pkill -x Paneshift
    sleep 1
    echo "Quit Paneshift"
fi

# Launch at Login has no per-app command-line reset; turn it off in the app's menu before uninstalling,
# or remove it under System Settings → General → Login Items.

tccutil reset Accessibility "$BUNDLE_ID"
tccutil reset ScreenCapture "$BUNDLE_ID"
# Settings include the trial start date and license key, so this also restarts the trial.
defaults delete "$BUNDLE_ID" 2>/dev/null && echo "Deleted settings"
rm -rf "$HOME/Library/Caches/$BUNDLE_ID" "$HOME/Library/Saved Application State/$BUNDLE_ID.savedState"

if [[ -d /Applications/Paneshift.app ]]; then
    rm -rf /Applications/Paneshift.app
    echo "Removed /Applications/Paneshift.app"
fi

if [[ "${1:-}" == "--all" ]]; then
    rm -rf build .build
    echo "Removed build/ and .build/"
fi

echo "Done. Native Cmd+Tab is restored."

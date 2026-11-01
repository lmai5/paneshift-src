#!/bin/bash
# Usage: ./build.sh            build build/Paneshift.app
#        ./build.sh install    also copy it to /Applications
# Signs with your Apple Development certificate if you have one, so macOS keeps the
# Accessibility / Screen Recording grants across rebuilds. Override with SIGN_ID (use "-" for ad-hoc).
set -euo pipefail
cd "$(dirname "$0")"

if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ { print $2; exit }')
    SIGN_ID=${SIGN_ID:--}
fi

# OWNER_BUILD skips the trial/license for the owner's own copy. Scripts/release.sh never sets it.
swift build -c release -Xswiftc -DOWNER_BUILD
[[ -f Resources/AppIcon.icns ]] || swift Scripts/make-icon.swift

APP=build/Paneshift.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Paneshift "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign "$SIGN_ID" "$APP"
echo "Built $APP (signed with: $SIGN_ID)"

if [[ "${1:-}" == "install" ]]; then
    pkill -x Paneshift || true
    rm -rf /Applications/Paneshift.app
    cp -R "$APP" /Applications/
    echo "Installed to /Applications/Paneshift.app"
fi

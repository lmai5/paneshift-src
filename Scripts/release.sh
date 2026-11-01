#!/bin/bash
# Builds a universal, Developer ID-signed, notarized and stapled release:
#   build/release/Paneshift-<version>.zip
# Uses the Apple account signed in to Xcode (team FK934N379W); no passwords needed.
# Bump CFBundleShortVersionString / CFBundleVersion in Resources/Info.plist before each release.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
OUT=build/release
ARCHIVE=$OUT/Paneshift.xcarchive
rm -rf "$OUT"
mkdir -p "$OUT"

[[ -f Resources/AppIcon.icns ]] || swift Scripts/make-icon.swift
xcodegen generate --quiet

echo "==> Archiving $VERSION (arm64 + x86_64)"
xcodebuild archive -project Paneshift.xcodeproj -scheme Paneshift -configuration Release \
    -destination "generic/platform=macOS" -archivePath "$ARCHIVE" -allowProvisioningUpdates -quiet

echo "==> Signing with Developer ID and uploading to Apple for notarization"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist Scripts/ExportOptions.plist \
    -exportPath "$OUT/upload" -allowProvisioningUpdates -quiet

echo "==> Waiting for notarization (usually a few minutes)"
for attempt in $(seq 1 60); do
    if result=$(xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT/notarized" 2>&1); then
        break
    fi
    if grep -qiE "invalid|rejected" <<<"$result"; then
        echo "$result" >&2
        echo "Notarization was rejected; see the log above." >&2
        exit 1
    fi
    [[ $attempt -eq 60 ]] && { echo "$result" >&2; echo "Timed out waiting for notarization." >&2; exit 1; }
    sleep 30
done

APP=$OUT/notarized/Paneshift.app
echo "==> Verifying"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"
echo "Architectures: $(lipo -archs "$APP/Contents/MacOS/Paneshift")"

ZIP=$OUT/Paneshift-$VERSION.zip
ditto -c -k --keepParent "$APP" "$ZIP"
echo "==> Done: $ZIP"

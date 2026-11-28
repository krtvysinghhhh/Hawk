#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_DIR"
: "${HAWK_DEVELOPMENT_TEAM:?Set HAWK_DEVELOPMENT_TEAM to your Apple Developer Team ID}"
command -v xcodebuild >/dev/null

# Unique output prevents stale IPA members or an older archive being reused.
OUTPUT_DIR="$(mktemp -d "$PROJECT_DIR/HAWK-release.XXXXXX")"
EXPORT_OPTIONS="$OUTPUT_DIR/ExportOptions.plist"
cp "$PROJECT_DIR/Configuration/ExportOptions.plist" "$EXPORT_OPTIONS"
/usr/libexec/PlistBuddy -c "Set :teamID $HAWK_DEVELOPMENT_TEAM" "$EXPORT_OPTIONS"

xcodebuild archive \
    -project HAWK.xcodeproj -scheme HAWK -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$OUTPUT_DIR/HAWK.xcarchive" \
    DEVELOPMENT_TEAM="$HAWK_DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic

xcodebuild -exportArchive \
    -archivePath "$OUTPUT_DIR/HAWK.xcarchive" \
    -exportPath "$OUTPUT_DIR/Export" \
    -exportOptionsPlist "$EXPORT_OPTIONS"

echo "Signed archive and exported distribution files: $OUTPUT_DIR"
echo "Validate the archive in Xcode Organizer before TestFlight submission."

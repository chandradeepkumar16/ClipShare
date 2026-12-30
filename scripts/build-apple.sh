#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$(uname -s)" != Darwin ]]; then echo "macOS with Xcode is required. No Apple installer was built." >&2; exit 1; fi
command -v xcodebuild >/dev/null
OUT="$ROOT/artifacts/apple"
mkdir -p "$OUT"
# Build the existing native macOS application and packaging formats.
bash "$ROOT/macosApp/package_macos.sh"
cp -R "$ROOT/macosApp/dist/." "$OUT/"
# Simulator build proves compilation without inventing signing identities.
xcodebuild -project "$ROOT/ios/ClipShare.xcodeproj" -scheme ClipShare -configuration Release -sdk iphonesimulator -derivedDataPath "$ROOT/.work/ios-simulator" CODE_SIGNING_ALLOWED=NO build
# Device archive/export requires the owner's real Apple team and export profile.
if [[ -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_EXPORT_OPTIONS:-}" ]]; then
 xcodebuild -project "$ROOT/ios/ClipShare.xcodeproj" -scheme ClipShare -configuration Release -destination 'generic/platform=iOS' -archivePath "$ROOT/.work/NearBind.xcarchive" DEVELOPMENT_TEAM="$APPLE_TEAM_ID" archive
 xcodebuild -exportArchive -archivePath "$ROOT/.work/NearBind.xcarchive" -exportPath "$OUT/ios" -exportOptionsPlist "$APPLE_EXPORT_OPTIONS"
else echo "iOS IPA export skipped: set APPLE_TEAM_ID and APPLE_EXPORT_OPTIONS on the Mac."; fi

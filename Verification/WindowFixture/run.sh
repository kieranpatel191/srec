#!/bin/bash
set -euo pipefail
umask 077
fixture_source="$(cd "$(dirname "$0")" && pwd)"
fixture_work="$(mktemp -d "${TMPDIR:-/tmp}/srec-window-qa.XXXXXX")"
fixture_app="$fixture_work/SREC QA.app"
audio=0
build_only=0
for arg in "$@"; do
    case "$arg" in
        --audio) audio=1 ;;
        --build-only) build_only=1 ;;
        *) echo "Usage: $0 [--audio] [--build-only]" >&2; exit 64 ;;
    esac
done
mkdir -p "$fixture_app/Contents/MacOS"
cat > "$fixture_app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.srec.sample</string>
<key>CFBundleName</key><string>SREC QA</string>
<key>CFBundleExecutable</key><string>SRECWindowFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xcrun swiftc -parse-as-library "$fixture_source/main.swift" -o "$fixture_app/Contents/MacOS/SRECWindowFixture"
codesign --force --sign - "$fixture_app" >&2
codesign --verify --strict "$fixture_app"
printf 'Fixture app: %s\n' "$fixture_app"
if [[ $build_only == 1 ]]; then exit 0; fi
if [[ $audio == 1 ]]; then
    exec "$fixture_app/Contents/MacOS/SRECWindowFixture" --audio
else
    exec "$fixture_app/Contents/MacOS/SRECWindowFixture"
fi

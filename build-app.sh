#!/bin/bash
# Build a complete, signed SREC.app from this checkout.
# Apple Development identity -> local development build (local.srec.app.dev).
# Developer ID Application identity -> release build with secure timestamps;
# scripts/release-macos.sh sets SREC_BUNDLE_ID=local.srec.app, notarizes and packages it.
set -euo pipefail

cd "$(dirname "$0")"
project_root="$PWD"
app_output="${SREC_APP_OUTPUT:-$project_root/.build/local/SREC.app}"
signing_identity="${SREC_SIGNING_IDENTITY:-}"
bundle_id="${SREC_BUNDLE_ID:-local.srec.app.dev}"

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "SREC currently requires an Apple Silicon Mac." >&2
  exit 1
fi
if [[ ! "$signing_identity" =~ ^[[:xdigit:]]{40}$ ]]; then
  echo "Set SREC_SIGNING_IDENTITY to the SHA-1 of an Apple Development or Developer ID Application certificate." >&2
  echo "List available identities with: security find-identity -v -p codesigning" >&2
  exit 1
fi
identity_line="$(security find-identity -v -p codesigning | grep -F "$signing_identity" | head -n 1 || true)"
if [[ -z "$identity_line" ]]; then
  echo "The specified signing identity is not available in your keychain." >&2
  exit 1
fi
if [[ "$identity_line" == *'"Developer ID Application:'* ]]; then
  # Notarization requires the hardened runtime plus a secure timestamp on every binary.
  expected_authority='Authority=Developer ID Application:'
  sign_flags=(--force --options runtime --timestamp)
  export SREC_CODESIGN_RELEASE=1
else
  expected_authority='Authority=Apple Development:'
  sign_flags=(--force --options runtime)
  export SREC_CODESIGN_RELEASE=0
fi
if [[ -e "$app_output" ]] && pgrep -x SREC >/dev/null; then
  echo "Save your work and quit SREC before replacing an existing development app." >&2
  exit 1
fi

swift build -c release -j "${SREC_BUILD_JOBS:-10}" --product SREC
swift build -c release -j "${SREC_BUILD_JOBS:-10}" --product srec-mcp
binary_dir="$(swift build -c release --show-bin-path)"
sparkle_source="$project_root/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
mediapipe_source="$project_root/.build/artifacts/mediapipe/MediaPipeTasksVision/MediaPipeTasksVision.xcframework/macos-arm64_x86_64/MediaPipeTasksVision.framework"
mediapipe_resource="$binary_dir/MediaPipe_MediaPipeTasksVisionFaceLandmarker.bundle"
lumina_ort_dylib="$project_root/Resources/LuminaBeauty/lib/libonnxruntime.1.dylib"
lumina_resources="$project_root/Resources/LuminaBeauty"
[[ -f "$binary_dir/SREC" && -d "$sparkle_source" && -d "$mediapipe_source" && -d "$mediapipe_resource" && -f "$lumina_ort_dylib" && -d "$lumina_resources/models" ]]

staging_dir="$(mktemp -d "${TMPDIR:-/tmp/}srec-build.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
app="$staging_dir/SREC.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$binary_dir/SREC" "$app/Contents/MacOS/SREC"
cp "$binary_dir/srec-mcp" "$app/Contents/MacOS/srec-mcp"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app/Contents/Info.plist"
python3 scripts/packaging-runtime.py "$app/Contents/Resources/PackagingRuntime"
python3 scripts/editing-plugins.py "$app" "$signing_identity"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
for resource in en.lproj zh-Hans.lproj Fonts Onboarding Support Agent; do
  ditto "Resources/$resource" "$app/Contents/Resources/$resource"
  diff -qr "Resources/$resource" "$app/Contents/Resources/$resource"
done
# InfoPlist.strings takes precedence over Info.plist, including in permission
# prompts. Check every locale against the built app identity.
for localized_info in "$app/Contents/Resources/"*.lproj/InfoPlist.strings; do
  [[ -f "$localized_info" ]] || continue
  plutil -lint "$localized_info" >/dev/null
  for identity_key in CFBundleName CFBundleDisplayName CFBundleIdentifier; do
    expected_identity="$(/usr/libexec/PlistBuddy -c "Print :$identity_key" "$app/Contents/Info.plist")"
    if localized_identity="$(plutil -extract "$identity_key" raw -o - "$localized_info" 2>/dev/null)"; then
      if [[ "$localized_identity" != "$expected_identity" ]]; then
        echo "Localized $identity_key overrides the development identity in $localized_info." >&2
        exit 1
      fi
    fi
  done
done
(cd "$app/Contents/Resources/Fonts" && shasum -a 256 -c SHA256SUMS)
(cd "$lumina_resources" && shasum -a 256 -c SHA256SUMS)
mkdir -p "$app/Contents/Resources/LuminaBeauty"
for lumina_item in models looks LICENSE-Lumina.txt LICENSE-OnnxRuntime.txt SHA256SUMS THIRD_PARTY_MANIFEST.json; do
  ditto "$lumina_resources/$lumina_item" "$app/Contents/Resources/LuminaBeauty/$lumina_item"
done
cp "$lumina_ort_dylib" "$app/Contents/Frameworks/libonnxruntime.1.dylib"
ln -sf "libonnxruntime.1.dylib" "$app/Contents/Frameworks/libonnxruntime.dylib"
ditto "$sparkle_source" "$app/Contents/Frameworks/Sparkle.framework"
ditto "$mediapipe_source" "$app/Contents/Frameworks/MediaPipeTasksVision.framework"
ditto "$mediapipe_resource" "$app/Contents/Resources/MediaPipe_MediaPipeTasksVisionFaceLandmarker.bundle"
cat > "$app/Contents/Resources/MediaPipe_MediaPipeTasksVisionFaceLandmarker.bundle/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.srec.mediapipe.face-landmarker</string>
    <key>CFBundleName</key>
    <string>MediaPipe Face Landmarker Resources</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.0.16</string>
    <key>CFBundleVersion</key>
    <string>16</string>
</dict>
</plist>
PLIST

framework="$app/Contents/Frameworks/Sparkle.framework"
framework_version="$framework/Versions/B"
codesign "${sign_flags[@]}" --sign "$signing_identity" \
  "$framework_version/XPCServices/Installer.xpc"
codesign "${sign_flags[@]}" --preserve-metadata=entitlements --sign "$signing_identity" \
  "$framework_version/XPCServices/Downloader.xpc"
for component in "$framework_version/Autoupdate" "$framework_version/Updater.app" "$framework"; do
  codesign "${sign_flags[@]}" --sign "$signing_identity" "$component"
done
codesign "${sign_flags[@]}" --sign "$signing_identity" \
  "$app/Contents/Frameworks/MediaPipeTasksVision.framework"
codesign "${sign_flags[@]}" --sign "$signing_identity" \
  "$app/Contents/Frameworks/libonnxruntime.1.dylib"
codesign "${sign_flags[@]}" --sign "$signing_identity" "$app/Contents/MacOS/srec-mcp"
codesign "${sign_flags[@]}" --entitlements Resources/SREC.entitlements \
  --sign "$signing_identity" "$app"
codesign --verify --deep --strict "$app"

signature_details="$(codesign -dvvv "$app" 2>&1)"
grep -F "$expected_authority" <<< "$signature_details" >/dev/null
if [[ "$SREC_CODESIGN_RELEASE" = 1 ]]; then
  grep -E '^Timestamp=' <<< "$signature_details" >/dev/null
fi
grep -F 'flags=0x10000(runtime)' <<< "$signature_details" >/dev/null
[[ "$(lipo -archs "$app/Contents/MacOS/SREC")" = arm64 ]]
otool -l "$app/Contents/MacOS/SREC" | grep -F '@executable_path/../Frameworks' >/dev/null

# Check again after the build; never remove a bundle used by a running app.
if [[ -e "$app_output" ]] && pgrep -x SREC >/dev/null; then
  echo "SREC is running. Quit it and run this command again to install the new build." >&2
  exit 1
fi
mkdir -p "$(dirname "$app_output")"
if [[ -e "$app_output" ]]; then
  mv "$app_output" "$staging_dir/previous.app"
fi
if ! mv "$app" "$app_output"; then
  if [[ -d "$staging_dir/previous.app" ]]; then
    mv "$staging_dir/previous.app" "$app_output"
  fi
  exit 1
fi
printf 'Built: %s\n' "$app_output"

#!/bin/bash
# Build, sign (Developer ID), notarize and staple the public SREC disk image.
#
#   scripts/release-macos.sh            build if needed, then refresh website/release.json
#   scripts/release-macos.sh --verify   only verify the existing disk image
#
# Output: website/downloads/SREC-<version>-arm64.dmg (version from Resources/Info.plist).
# An existing disk image that already passes every Gatekeeper check is reused, so
# AppOps dry-run/submit can call this repeatedly without re-notarizing.
#
# Environment:
#   SREC_RELEASE_IDENTITY   SHA-1 of the Developer ID Application identity (auto-detected)
#   SREC_NOTARY_PROFILE     notarytool keychain profile (default: skyapp)
set -euo pipefail
export LANG="${LANG:-en_US.UTF-8}" LC_ALL="${LC_ALL:-en_US.UTF-8}"

cd "$(dirname "$0")/.."
root="$PWD"
release_bundle_id="local.srec.app"
team_id="42M7GZT4B7"
notary_profile="${SREC_NOTARY_PROFILE:-skyapp}"
info_plist="$root/Resources/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info_plist")"
build_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info_plist")"
public_ed_key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$info_plist")"
sparkle_key_file="${SREC_SPARKLE_KEY_FILE:-$HOME/.config/appops/keys/srec-sparkle-ed25519.key}"
sparkle_sign_bin="$root/.build/artifacts/sparkle/Sparkle/bin/sign_update"
dmg="$root/website/downloads/SREC-$version-arm64.dmg"
updater_zip="$root/website/updater/SREC-$version-arm64.zip"
work="$root/.build/release-macos/$version"
should_publish=0
if [[ "${1:-}" = --publish ]]; then
  should_publish=1
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

log() { printf '[release-macos] %s\n' "$*" >&2; }

# Every check a downloaded copy has to pass on a user's Mac.
verify_dmg() {
  local image="$1" mount_point app details
  [[ -f "$image" ]] || return 1
  xcrun stapler validate "$image" >/dev/null || { log "stapler validate failed: $image"; return 1; }
  spctl -a -t open --context context:primary-signature -vv "$image" 2>&1 \
    | tee /dev/stderr | grep -F 'source=Notarized Developer ID' >/dev/null || return 1
  mount_point="$(mktemp -d "${TMPDIR:-/tmp/}srec-verify.XXXXXX")"
  if ! hdiutil attach -readonly -nobrowse -mountpoint "$mount_point" "$image" >/dev/null; then
    rmdir "$mount_point"; return 1
  fi
  local ok=1
  app="$mount_point/SREC.app"
  if [[ -d "$app" && -L "$mount_point/Applications" ]] \
     && codesign --verify --deep --strict "$app" \
     && xcrun stapler validate "$app" >/dev/null \
     && spctl -a -vvv "$app" 2>&1 | tee /dev/stderr | grep -F 'source=Notarized Developer ID' >/dev/null; then
    details="$(codesign -dvv "$app" 2>&1)"
    if grep -F "Identifier=$release_bundle_id" <<< "$details" >/dev/null \
       && grep -F 'Authority=Developer ID Application:' <<< "$details" >/dev/null \
       && grep -F "TeamIdentifier=$team_id" <<< "$details" >/dev/null \
       && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version" ]] \
       && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")" = "$build_number" ]]; then
      ok=0
    else
      log "signature identity or version mismatch in $image"
    fi
  fi
  hdiutil detach "$mount_point" >/dev/null || hdiutil detach -force "$mount_point" >/dev/null || true
  rmdir "$mount_point" 2>/dev/null || true
  return "$ok"
}

json_field() {
  python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))
except Exception: print("")' "$1" "$2"
}

# notarytool --wait has crashed (Bus error) while polling long submissions, so upload
# once and poll with `notarytool info`, retrying transient failures.
notarize() {
  local file="$1" name result status submission="${2:-}" tries=0
  name="$(basename "$file")"
  result="$work/notary-$name.json"
  if [[ -z "$submission" ]]; then
    log "notarizing $name with profile $notary_profile"
    xcrun notarytool submit "$file" --keychain-profile "$notary_profile" \
      --output-format json > "$result" || true
    submission="$(json_field "$result" id)"
  fi
  if [[ -z "$submission" ]]; then
    log "upload failed for $name"; cat "$result" >&2 || true; return 1
  fi
  log "submitted $name (id=$submission), waiting for Apple"
  while :; do
    if xcrun notarytool info "$submission" --keychain-profile "$notary_profile" \
         --output-format json > "$result.info" 2>/dev/null; then
      status="$(json_field "$result.info" status)"
      [[ "$status" != "In Progress" ]] && break
    else
      tries=$((tries + 1))
      (( tries < 20 )) || { log "cannot query submission $submission"; return 1; }
    fi
    sleep 30
  done
  xcrun notarytool log "$submission" --keychain-profile "$notary_profile" \
    "$work/notary-$name.log.json" >/dev/null 2>&1 || true
  if [[ "$status" != Accepted ]]; then
    log "notarization failed (status=${status:-unknown}, id=$submission); see $work"
    [[ -f "$work/notary-$name.log.json" ]] && cat "$work/notary-$name.log.json" >&2
    return 1
  fi
  log "notarization Accepted (id=$submission)"
}

update_release_json() {
  python3 "$root/scripts/generate-updater-manifests.py" \
    --version "$version" \
    --build "$build_number" \
    --zip "$updater_zip" \
    --dmg "$dmg" \
    --domain "srec.sopc.club" \
    --min-os "14.0" \
    --key-file "$sparkle_key_file" \
    --pub-key "$public_ed_key" \
    --sign-bin "$sparkle_sign_bin" \
    --release-json "$root/website/release.json" \
    --out-dir "$root/website/updater"
}

if [[ "${1:-}" = --verify ]]; then
  verify_dmg "$dmg"
  [[ -f "$updater_zip" ]] || { log "missing updater archive $updater_zip"; exit 1; }
  log "verified $dmg and $updater_zip"
  exit 0
fi

if verify_dmg "$dmg" && [[ -f "$updater_zip" ]]; then
  log "reusing notarized $dmg and $updater_zip"
  update_release_json
  if [[ "$should_publish" = 1 ]]; then
    python3 "$root/.appops/site.py" publish
    python3 "$root/.appops/site.py" verify
  fi
  exit 0
fi
[[ ! -e "$dmg" ]] || { log "$dmg exists but fails verification; move it aside first"; exit 1; }

identity="${SREC_RELEASE_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity="$(security find-identity -v -p codesigning \
    | awk -v team="($team_id)" '/"Developer ID Application:/ && index($0, team) { print $2; exit }')"
fi
[[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || { log "no Developer ID Application identity for team $team_id"; exit 1; }
xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null \
  || { log "notary profile $notary_profile is not usable"; exit 1; }

app="$work/SREC.app"
# SREC_RESUME_APP_SUBMISSION=<id> continues after an interrupted wait: the app in $work
# was already built and uploaded, so only the notarization result is fetched.
if [[ -n "${SREC_RESUME_APP_SUBMISSION:-}" && -d "$app" ]]; then
  log "resuming app notarization $SREC_RESUME_APP_SUBMISSION"
  notarize "$work/SREC.zip" "$SREC_RESUME_APP_SUBMISSION"
else
  rm -rf "$work"
  mkdir -p "$work"
  log "building $release_bundle_id $version ($build_number)"
  SREC_SIGNING_IDENTITY="$identity" SREC_BUNDLE_ID="$release_bundle_id" SREC_APP_OUTPUT="$app" \
    /bin/bash "$root/build-app.sh"
  # Round 1: notarize the app itself so the copy in /Applications carries its own ticket.
  ditto -c -k --keepParent "$app" "$work/SREC.zip"
  notarize "$work/SREC.zip"
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
rm -f "$work/SREC.zip"

# Package the notarized + stapled SREC.app as Sparkle update ZIP archive
mkdir -p "$(dirname "$updater_zip")"
rm -f "$updater_zip"
log "packaging Sparkle update archive: $updater_zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$updater_zip"

# Round 2: disk image with the stapled app, signed, notarized and stapled.
stage="$work/dmg-root"
mkdir -p "$stage"
ditto "$app" "$stage/SREC.app"
ln -s /Applications "$stage/Applications"
candidate="$work/SREC-$version-arm64.dmg"
hdiutil create -volname "SREC $version" -srcfolder "$stage" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov "$candidate" >/dev/null
hdiutil verify "$candidate" >/dev/null
codesign --force --timestamp --sign "$identity" "$candidate"
notarize "$candidate"
xcrun stapler staple "$candidate"
verify_dmg "$candidate"

mkdir -p "$(dirname "$dmg")"
mv "$candidate" "$dmg"
rm -rf "$stage"
update_release_json
if [[ "$should_publish" = 1 ]]; then
  log "publishing website + updater + dmg to srec.sopc.club via appops"
  python3 "$root/.appops/site.py" publish
  python3 "$root/.appops/site.py" verify
fi
log "done: $dmg & $updater_zip"

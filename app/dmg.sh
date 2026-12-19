#!/bin/zsh
# Package a signed OpenSkydive.app into a disk image for direct download (the openskydive.bot home page):
# the app beside an Applications link over a designed background with an arrow between them (fixed window, icon
# spots and size, toolbar hidden), signed with the app's Developer ID, notarized and stapled.
#
#   app/dmg.sh [--app <path to OpenSkydive.app>] [--out <path.dmg>] [--adhoc] [--no-notarize]
#
# Defaults: app/build/OpenSkydive.app and app/build/OpenSkydive-<version>.dmg (version from the app's
# CFBundleShortVersionString). Notarization reads the same credentials as build.sh --notarize: NOTARY_PROFILE,
# or NOTARY_KEY_PATH, NOTARY_KEY_ID and NOTARY_ISSUER_ID. --no-notarize skips it (a local check only; Gatekeeper
# refuses such an image on another Mac). --adhoc packages an ad-hoc signed app (build.sh --adhoc): the image is
# not Developer ID signed or notarized either, so it is for local use and other Macs need the quarantine flag
# cleared once (right-click > Open, or `xattr -dr com.apple.quarantine /Applications/OpenSkydive.app`).
set -euo pipefail

APP_DIR=${0:A:h}
# appdmg writes the window layout (.DS_Store) and the Retina background without driving Finder.
APPDMG=appdmg@0.6.6
APP="$APP_DIR/build/OpenSkydive.app"
OUT=""
NOTARIZE=1
ADHOC=0
while (( $# )); do
  case "$1" in
    --app) APP="${2:A}"; shift ;;
    --out) OUT="${2:A}"; shift ;;
    --adhoc) ADHOC=1; NOTARIZE=0 ;;
    --no-notarize) NOTARIZE=0 ;;
    *) print -u2 "unknown option $1"; exit 2 ;;
  esac
  shift
done
[[ -d "$APP" ]] || { print -u2 "no app at $APP (app/build.sh first)"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
[[ -n "$OUT" ]] || OUT="$APP_DIR/build/OpenSkydive-$VERSION.dmg"

# 1. The app must already carry a Developer ID signature; the image takes the same identity.
#    --adhoc accepts an ad-hoc signed app and leaves the image unsigned.
codesign --verify --deep --strict "$APP"
AUTHORITY=""
if (( ! ADHOC )); then
  AUTHORITY=$(codesign -dv --verbose=2 "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)$/\1/p' | head -1)
  [[ -n "$AUTHORITY" ]] || { print -u2 "$APP is not signed with a Developer ID (app/build.sh without --adhoc)"; exit 1; }
fi

# 2. Lay out the install window with appdmg: the app and an Applications link at fixed spots over the background
#    art (design/dmg, Retina @2x), fixed window and icon size, toolbar hidden, so the user drags the app onto the
#    folder. The layout lives in design/src/dmg-layout.js; app/dmg-spec.js turns it into appdmg's specification.
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/openskydive-dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/OpenSkydive.app"
node "$APP_DIR/dmg-spec.js" "$STAGE/OpenSkydive.app" > "$STAGE/dmg.json"
rm -f "$OUT"
npx --yes "$APPDMG" "$STAGE/dmg.json" "$OUT"
# The copy inside the image must still carry the app's own signature.
mkdir "$STAGE/mnt"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$STAGE/mnt" "$OUT"
SIGNED=1; codesign --verify --deep --strict "$STAGE/mnt/OpenSkydive.app" || SIGNED=0
hdiutil detach -quiet "$STAGE/mnt"
(( SIGNED )) || { print -u2 "the app inside $OUT fails codesign --verify"; exit 1; }
[[ -n "$AUTHORITY" ]] && codesign --force --timestamp --sign "$AUTHORITY" "$OUT"

# 3. Notarize and staple the image itself, so it opens without a network check.
if (( NOTARIZE )); then
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then AUTH=(--keychain-profile "$NOTARY_PROFILE")
  else AUTH=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"); fi
  LOG="${OUT:r}.notarize.log"
  xcrun notarytool submit "$OUT" "${AUTH[@]}" --wait | tee "$LOG"
  grep -q "status: Accepted" "$LOG" || { print -u2 "notarization of the image was not accepted"; exit 1; }
  # A ticket can take a moment to reach the CDN after Accepted (stapler Error 65): retry briefly.
  for i in 1 2 3 4 5 6; do xcrun stapler staple -q "$OUT" && break; (( i == 6 )) && exit 1; sleep 20; done
  spctl --assess --type open --context context:primary-signature -vv "$OUT"
fi
print "built $OUT ($VERSION, signed by ${AUTHORITY:-ad-hoc, not notarized})"

#!/bin/zsh
# Build OpenSkydive.app: compile the Swift app, embed the JS service and a Node runtime, sign.
#
#   app/build.sh [--no-node] [--no-native] [--identity "<codesign identity>" | --adhoc] [--arch arm64|x86_64] [--notarize] [--worktree-service] [--install] [--open]
#
# Output: app/build/OpenSkydive.app. The service is the committed HEAD of bin, src and package.json
# plus the installed node_modules (--worktree-service: the working tree). Node comes from $NODE or
# `command -v node`. With no identity flag the first "Developer ID Application" identity is used,
# else ad-hoc. On a host with cpu-build-gate the compile runs through it.
# --arch builds for that CPU architecture (arm64 or x86_64; default: the host's). On Apple silicon
# --arch x86_64 cross-compiles the Swift app and the native helper; pass an x86_64 node as $NODE so
# the bundled runtime matches. On an Intel Mac the default already is x86_64.
# --notarize also writes app/build/OpenSkydive-<version>.zip, notarized and stapled. It reads
# NOTARY_PROFILE (a notarytool keychain profile) or NOTARY_KEY_PATH, NOTARY_KEY_ID and
# NOTARY_ISSUER_ID (an App Store Connect API key).
# The native executor helper (native/build.sh, OpenSkydiveNative.app) is built with the same identity
# and nested at Contents/Helpers/OpenSkydiveNative.app, where the service looks for it first;
# --no-native leaves it out (the native backend then uses OPENSKYDIVE_NATIVE_APP or another installed copy).
# --install quits a running copy, replaces /Applications/OpenSkydive.app with the build, restarts the
# native helper when one ran from that copy (so the new build serves at once) and, with --open, launches
# that copy (in the background).
set -euo pipefail

APP_DIR=${0:A:h}
ROOT=${APP_DIR:h}
OUT="$APP_DIR/build/OpenSkydive.app"
EMBED_NODE=1
EMBED_NATIVE=1
IDENTITY=""
ARCH=""
OPEN=0
NOTARIZE=0
WORKTREE_SERVICE=0
INSTALL=0
while (( $# )); do
  case "$1" in
    --no-node) EMBED_NODE=0 ;;
    --no-native) EMBED_NATIVE=0 ;;
    --identity) IDENTITY="$2"; shift ;;
    --adhoc) IDENTITY="-" ;;
    --arch) ARCH="$2"; shift ;;
    --open) OPEN=1 ;;
    --notarize) NOTARIZE=1 ;;
    --worktree-service) WORKTREE_SERVICE=1 ;;
    --install) INSTALL=1 ;;
    *) print -u2 "unknown option $1"; exit 2 ;;
  esac
  shift
done
[[ -z "$ARCH" || "$ARCH" == "arm64" || "$ARCH" == "x86_64" ]] || { print -u2 "--arch takes arm64 or x86_64"; exit 2; }

# 1. Compile. The compiler also lists every localizable string (String(localized:), SwiftUI literals) for the
#    l10n check in step 3.
LOC_KEYS="$APP_DIR/build/localized-strings"
rm -rf "$LOC_KEYS"; mkdir -p "$LOC_KEYS"
BUILD=(swift build -c release)
[[ -n "$ARCH" ]] && BUILD+=(--arch "$ARCH")
BUILD+=(--package-path "$APP_DIR"
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$LOC_KEYS")
if command -v cpu-build-gate >/dev/null; then cpu-build-gate run -- "${BUILD[@]}"; else "${BUILD[@]}"; fi
SHOW=(swift build -c release --package-path "$APP_DIR" --show-bin-path)
[[ -n "$ARCH" ]] && SHOW+=(--arch "$ARCH")
BIN="$("${SHOW[@]}")/OpenSkydive"

# 2. Bundle layout.
VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ROOT/package.json" | head -1)
BUILD_NO=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources/service"
cp "$BIN" "$OUT/Contents/MacOS/OpenSkydive"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NO/" "$APP_DIR/Support/Info.plist" > "$OUT/Contents/Info.plist"
# The voice glow's layer shader (vendored VoiceGlowKit). swift build does not compile .metal files,
# so compile it here; without it the glow draws only its band.
xcrun metal -std=metal3.1 -mmacosx-version-min=14.0 -O3 \
  -o "$OUT/Contents/Resources/VoiceGlowKit.metallib" "$APP_DIR/Sources/VoiceGlowKit/VoiceGlowShaders.metal"
# The onboarding backdrop's ASCII glow (OnboardingBackdrop.swift); without it the stage draws a plain glow.
xcrun metal -std=metal3.1 -mmacosx-version-min=14.0 -O3 \
  -o "$OUT/Contents/Resources/OnboardingASCII.metallib" "$APP_DIR/Shaders/OnboardingASCII.metal"

# 3. Interface strings (en, zh-Hans, zh-Hant): app/Resources/<lang>.lproj. l10n.js warns about strings the
#    code uses that a table lacks; it does not stop the build.
cp -R "$APP_DIR"/Resources/*.lproj "$OUT/Contents/Resources/"
# Model makers' marks for the voice model cards (NOTICE.md: trademarks of their owners).
cp -R "$APP_DIR/Resources/Brands" "$OUT/Contents/Resources/"
node "$APP_DIR/l10n.js" "$LOC_KEYS" || print -u2 "note: the l10n check found a broken table (see above)"
#    What's New: the update feed and its screenshots (app/WhatsNew, shots from app/whats-new-shots.js).
[[ -f "$APP_DIR/WhatsNew/whats-new.json" ]] && rsync -a --delete "$APP_DIR/WhatsNew/" "$OUT/Contents/Resources/WhatsNew/"

#    Brand assets from design/ (tab-less companion glyph, menu bar template, app icon); without
#    them the app draws a placeholder itself.
DESIGN="$ROOT/design"
for f in glyph/companion-256.png menubar/MenuBarTemplate.png menubar/MenuBarTemplate@2x.png; do
  [[ -f "$DESIGN/$f" ]] && cp "$DESIGN/$f" "$OUT/Contents/Resources/"
done
if [[ -d "$DESIGN/icon/OpenSkydive.icon" ]] && xcrun --find actool >/dev/null 2>&1; then
  # Icon Composer document (founder 2026-12-16): macOS draws the tile, its Liquid Glass edge and the light
  # and dark looks. actool writes Assets.car (CFBundleIconName) and a flat .icns for CFBundleIconFile.
  ICON_TMP="$APP_DIR/build/icon"
  rm -rf "$ICON_TMP"; mkdir -p "$ICON_TMP"
  xcrun actool "$DESIGN/icon/OpenSkydive.icon" --compile "$ICON_TMP" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon OpenSkydive \
    --output-partial-info-plist "$ICON_TMP/partial.plist" >/dev/null
  cp "$ICON_TMP/Assets.car" "$OUT/Contents/Resources/"
  cp "$ICON_TMP/OpenSkydive.icns" "$OUT/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string OpenSkydive" "$OUT/Contents/Info.plist"
  # The open-state tile per appearance, which DockTile sets while the bar is open.
  for t in light dark; do
    cp "$DESIGN/icon/OpenSkydive-open-$t.png" "$OUT/Contents/Resources/AppIconOpen-$t.png"
    # The tile alone per appearance, for the app's own surfaces (Settings sidebar, What's New).
    [[ -f "$DESIGN/icon/OpenSkydive-tile-$t.png" ]] && cp "$DESIGN/icon/OpenSkydive-tile-$t.png" "$OUT/Contents/Resources/AppTile-$t.png"
  done
elif [[ -f "$DESIGN/icon/OpenSkydive.icns" ]]; then
  cp "$DESIGN/icon/OpenSkydive.icns" "$OUT/Contents/Resources/AppIcon.icns"
  # The open-state tile (check in place of the pointer) the app switches its Dock tile to while the bar is open.
  [[ -f "$DESIGN/icon/OpenSkydive-open.icns" ]] && cp "$DESIGN/icon/OpenSkydive-open.icns" "$OUT/Contents/Resources/AppIconOpen.icns"
else
  ICONSET="$APP_DIR/build/AppIcon.iconset"
  rm -rf "$ICONSET"
  "$OUT/Contents/MacOS/OpenSkydive" --render-iconset "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$OUT/Contents/Resources/AppIcon.icns"
fi

# 4. Service and runtime.
#    The service is the committed HEAD (bin, src, skills, package.json), so uncommitted work in a shared
#    checkout never ships; --worktree-service takes the working tree instead.
SERVICE_SRC="$ROOT"
if (( ! WORKTREE_SERVICE )); then
  SERVICE_SRC="$APP_DIR/build/service-head"
  rm -rf "$SERVICE_SRC"; mkdir -p "$SERVICE_SRC"
  git -C "$ROOT" archive HEAD bin src skills package.json | tar -x -C "$SERVICE_SRC"
fi
rsync -a --delete --exclude test --exclude bench "$SERVICE_SRC/bin" "$SERVICE_SRC/src" "$SERVICE_SRC/skills" "$SERVICE_SRC/package.json" \
  "$ROOT/node_modules" "$OUT/Contents/Resources/service/"
if (( EMBED_NODE )); then
  NODE_BIN=${NODE:-$(command -v node)}
  mkdir -p "$OUT/Contents/Resources/runtime"
  cp "${NODE_BIN:A}" "$OUT/Contents/Resources/runtime/node"
fi

# 5. Sign inside-out. Hardened runtime needs JIT entitlements for Node.
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)
  [[ -z "$IDENTITY" ]] && IDENTITY="-"
fi
# Developer ID signatures carry a secure timestamp (notarization requires it); ad-hoc ones cannot.
STAMP=--timestamp
[[ "$IDENTITY" == "-" ]] && STAMP=--timestamp=none
SIGN=(codesign --force "$STAMP" --options runtime --sign "$IDENTITY")
# The helper signs itself (its own entitlements) with the same identity, so its TCC grants match
# the copy native/build.sh installs; it is nested before the outer app is signed.
if (( EMBED_NATIVE )) && [[ -x "$ROOT/native/build.sh" ]]; then
  NATIVE_ARGS=(--identity "$IDENTITY")
  [[ -n "$ARCH" ]] && NATIVE_ARGS+=(--arch "$ARCH")
  "$ROOT/native/build.sh" "${NATIVE_ARGS[@]}"
  mkdir -p "$OUT/Contents/Helpers"
  ditto "$ROOT/native/build/OpenSkydiveNative.app" "$OUT/Contents/Helpers/OpenSkydiveNative.app"
elif (( EMBED_NATIVE )); then
  print -u2 "note: native/build.sh not found; OpenSkydiveNative.app is not bundled"
fi
if (( EMBED_NODE )); then
  "${SIGN[@]}" --entitlements "$APP_DIR/Support/node.entitlements" "$OUT/Contents/Resources/runtime/node"
fi
"${SIGN[@]}" --entitlements "$APP_DIR/Support/app.entitlements" "$OUT"
codesign --verify --deep --strict "$OUT"
print "built $OUT ($VERSION build $BUILD_NO, signed by ${IDENTITY}${ARCH:+, arch $ARCH})"

# 6. Notarize and staple, then zip for distribution.
if (( NOTARIZE )); then
  ZIP="$APP_DIR/build/OpenSkydive-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$OUT" "$ZIP"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then AUTH=(--keychain-profile "$NOTARY_PROFILE")
  else AUTH=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"); fi
  xcrun notarytool submit "$ZIP" "${AUTH[@]}" --wait | tee "$APP_DIR/build/notarize.log"
  grep -q "status: Accepted" "$APP_DIR/build/notarize.log" || { print -u2 "notarization was not accepted"; exit 1; }
  xcrun stapler staple "$OUT"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$OUT" "$ZIP"
  print "notarized $ZIP"
fi

# 7. Install into /Applications so Finder, Launchpad and the Dock find it.
if (( INSTALL )); then
  DEST=/Applications/OpenSkydive.app
  osascript -e 'quit app id "fun.brezza.openskydive.app"' 2>/dev/null || true
  pkill -x OpenSkydive 2>/dev/null || true
  # The helper is a process of its own: replacing its bundle leaves the old build serving (and its
  # older op set answering "unknown op") until it restarts. The service restarts a helper older than
  # its executable (src/executor/native/fresh.js), but only on its first native request, and clients
  # of the socket that are not the service never check. So stop the helper running from this copy now
  # and start the new one once the copy is in place.
  HELPER="$DEST/Contents/Helpers/OpenSkydiveNative.app"
  HELPER_RAN=0
  if pkill -TERM -f "^$HELPER/Contents/MacOS/OSDNative" 2>/dev/null; then
    HELPER_RAN=1
    for _ in {1..50}; do pgrep -f "^$HELPER/Contents/MacOS/OSDNative" >/dev/null || break; sleep 0.1; done
  fi
  rm -rf "$DEST"
  ditto "$OUT" "$DEST"
  codesign --verify --deep --strict "$DEST"
  print "installed $DEST"
  if (( HELPER_RAN )) && [[ -d "$HELPER" ]]; then
    open -g -j "$HELPER"
    print "restarted the native helper from the new build"
  fi
  OUT=$DEST
fi

(( OPEN )) && open -g "$OUT"
exit 0

#!/bin/zsh
# Build OpenSkydiveNative.app: compile the Swift helper, assemble the LSUIElement bundle, sign.
#
#   native/build.sh [--identity "<codesign identity>" | --adhoc] [--arch arm64|x86_64] [--install] [--open]
#
# Output: native/build/OpenSkydiveNative.app. Uses the first "Developer ID Application" identity
# when none is given, so TCC Accessibility and Screen Recording grants persist across rebuilds.
# --arch builds for that CPU architecture (default: the host's); x86_64 cross-compiles on Apple silicon.
set -euo pipefail

NATIVE_DIR=${0:A:h}
ROOT=${NATIVE_DIR:h}
OUT="$NATIVE_DIR/build/OpenSkydiveNative.app"
IDENTITY=""
ARCH=""
INSTALL=0
OPEN=0

while (( $# )); do
  case "$1" in
    --identity) IDENTITY="$2"; shift ;;
    --adhoc) IDENTITY="-" ;;
    --arch) ARCH="$2"; shift ;;
    --install) INSTALL=1 ;;
    --open) OPEN=1 ;;
    *) print -u2 "unknown option $1"; exit 2 ;;
  esac
  shift
done
[[ -z "$ARCH" || "$ARCH" == "arm64" || "$ARCH" == "x86_64" ]] || { print -u2 "--arch takes arm64 or x86_64"; exit 2; }

# 1. Compile through cpu-build-gate when available.
BUILD=(swift build -c release)
[[ -n "$ARCH" ]] && BUILD+=(--arch "$ARCH")
BUILD+=(--package-path "$NATIVE_DIR")
if command -v cpu-build-gate >/dev/null; then cpu-build-gate run -- "${BUILD[@]}"; else "${BUILD[@]}"; fi
SHOW=(swift build -c release --package-path "$NATIVE_DIR" --show-bin-path)
[[ -n "$ARCH" ]] && SHOW+=(--arch "$ARCH")
BIN="$("${SHOW[@]}")/OSDNative"

# 2. Bundle layout.
VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ROOT/package.json" | head -1)
BUILD_NO=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/OSDNative"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NO/" "$NATIVE_DIR/Support/Info.plist" > "$OUT/Contents/Info.plist"

# 3. Developer ID sign with hardened runtime so TCC grants survive rebuilds.
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application[^"]*\)".*/\1/p' | head -1)
  [[ -z "$IDENTITY" ]] && IDENTITY="-"
fi
STAMP=--timestamp
[[ "$IDENTITY" == "-" ]] && STAMP=--timestamp=none
codesign --force "$STAMP" --options runtime --sign "$IDENTITY" \
  --entitlements "$NATIVE_DIR/Support/helper.entitlements" "$OUT"
codesign --verify --deep --strict "$OUT"
print "built $OUT ($VERSION build $BUILD_NO, signed by ${IDENTITY}${ARCH:+, arch $ARCH})"

# 4. Optional install into /Applications.
if (( INSTALL )); then
  DEST=/Applications/OpenSkydiveNative.app
  pkill -x OSDNative 2>/dev/null || true
  sleep 0.2
  rm -rf "$DEST"
  ditto "$OUT" "$DEST"
  codesign --verify --deep --strict "$DEST"
  print "installed $DEST"
  OUT=$DEST
fi

# 5. Launch through LaunchServices in background so it is its own TCC responsible process.
(( OPEN )) && open -g -j -a "$OUT"
exit 0

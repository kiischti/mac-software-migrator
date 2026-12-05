#!/bin/bash
# Builds a universal, ad-hoc signed "Software Migrator.app" and a zip into ./dist
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Software Migrator"
EXEC="SoftwareMigrator"
DIST="dist"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/swmig.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$APP_NAME.app"     # assembled and signed outside Documents (avoids Finder/iCloud xattrs)
FINAL="$DIST/$APP_NAME.app"
SCRATCH=".build-dist"

if [ ! -f Resources/AppIcon.icns ]; then
  echo "==> Generating AppIcon.icns"
  swift Scripts/make-icon.swift Resources/AppIcon.icns
  rm -f Resources/AppIcon-1024.png
fi

echo "==> Building universal release binary"
swift build -c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH" --product "$EXEC"
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --scratch-path "$SCRATCH" --show-bin-path)"
BIN="$BIN_DIR/$EXEC"
[ -f "$BIN" ] || { echo "error: binary not found at $BIN" >&2; exit 1; }

echo "==> Assembling $APP"
rm -rf "$FINAL" "$DIST/Software-Migrator.zip"; mkdir -p "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/askpass.sh "$APP/Contents/Resources/askpass.sh"
cp ../mac-inventory.command "$APP/Contents/Resources/mac-inventory.command"
chmod +x "$APP/Contents/Resources/askpass.sh" "$APP/Contents/Resources/mac-inventory.command"
printf 'APPL????' > "$APP/Contents/PkgInfo"

xattr -cr "$APP"
echo "==> Signing (ad hoc)"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Zipping"
ditto -c -k --keepParent "$APP" "$DIST/Software-Migrator.zip"
ditto "$APP" "$FINAL"

ARCHS="$(lipo -archs "$APP/Contents/MacOS/$EXEC")"
echo "==> Architectures: $ARCHS"
for a in x86_64 arm64; do
  case " $ARCHS " in *" $a "*) ;; *) echo "error: binary is missing $a" >&2; exit 1;; esac
done
echo "==> Done: $FINAL and $DIST/Software-Migrator.zip"

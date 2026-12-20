#!/usr/bin/env bash
set -euo pipefail

case "${1:-arm64}" in
  arm64|apple-silicon) ;;
  *) echo "Usage: $0 [arm64]" >&2; exit 64 ;;
esac

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
NAME="ESP32 Firmware Cloner"
VERSION="5.7.0"
SHA256="91ed98320f1f591ba9c2895bf3b85bdda1a64542447fc314547dbd67cd43623c"
SOURCE_SHA256="b7899f454d844a22d40488a6f91d6c862d471db2841502c818fb0ed59f6a217e"
DIST="$ROOT/dist"
CACHE="$ROOT/.build"
mkdir -p "$DIST" "$CACHE"
STAGE="$(mktemp -d "$DIST/.stage.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/$NAME.app"
RES="$APP/Contents/Resources"
HELPER="$APP/Contents/Helpers/esptool"
ICONSET="$STAGE/AppIcon.iconset"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$RES" "$ICONSET"

fetch() {
  local file="$1" url="$2" expected="$3"
  if [[ ! -f "$CACHE/$file" ]]; then
    curl --fail --location --proto '=https' --retry 3 --output "$STAGE/$file" "$url"
    mv "$STAGE/$file" "$CACHE/$file"
  fi
  if [[ "$(shasum -a 256 "$CACHE/$file" | awk '{print $1}')" != "$expected" ]]; then
    echo "Checksum mismatch for $CACHE/$file. Check the download before rebuilding." >&2
    exit 1
  fi
}

ARCHIVE="esptool-v$VERSION-macos-arm64.tar.gz"
SOURCE="esptool-v$VERSION-source.tar.gz"
fetch "$ARCHIVE" "https://github.com/espressif/esptool/releases/download/v$VERSION/$ARCHIVE" "$SHA256"
fetch "$SOURCE" "https://codeload.github.com/espressif/esptool/tar.gz/refs/tags/v$VERSION" "$SOURCE_SHA256"
tar -xf "$CACHE/$ARCHIVE" -C "$STAGE" esptool-macos-arm64/esptool esptool-macos-arm64/LICENSE
install -m 755 "$STAGE/esptool-macos-arm64/esptool" "$HELPER"
install -m 644 "$STAGE/esptool-macos-arm64/LICENSE" "$RES/esptool-LICENSE.txt"
cp THIRD_PARTY.md "$RES/"
cp ESP32FirmwareCloner/Info.plist "$APP/Contents/"
plutil -lint "$APP/Contents/Info.plist"
MIN_OS=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")

export CLANG_MODULE_CACHE_PATH="$CACHE/modules"
swiftc -target "arm64-apple-macosx$MIN_OS" -O Sources/ESP32FirmwareCloner/*.swift \
  -o "$APP/Contents/MacOS/$NAME" -framework Cocoa

swift Scripts/prepare-icon.swift Assets/AppIconSource.png "$STAGE/icon.png"
for size in 16 32 128 256 512; do
  base="$ICONSET/icon_${size}x${size}"
  sips -z "$size" "$size" "$STAGE/icon.png" --out "$base.png" >/dev/null
  sips -z "$((size * 2))" "$((size * 2))" "$STAGE/icon.png" --out "$base@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RES/AppIcon.icns"

# Keep Espressif's signature intact when signing the enclosing app.
lipo -verify_arch arm64 "$HELPER"
codesign --verify --strict "$HELPER"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$HELPER" version | grep -F "$VERSION"

# Publish only after all checks pass. Previous builds in the project root are untouched.
ZIP="ESP32-Firmware-Cloner-arm64.zip"
ditto -c -k --keepParent --norsrc "$APP" "$STAGE/$ZIP"
cp "$CACHE/$SOURCE" "$STAGE/"
(cd "$STAGE" && shasum -a 256 "$ZIP" "$SOURCE" > SHA256SUMS)
if [[ -e "$DIST/$NAME.app" ]]; then
  mv "$DIST/$NAME.app" "$STAGE/previous.app"
fi
mv "$APP" "$STAGE/$ZIP" "$STAGE/$SOURCE" "$STAGE/SHA256SUMS" "$DIST/"
echo "Built $DIST/$NAME.app (arm64, macOS $MIN_OS+)"

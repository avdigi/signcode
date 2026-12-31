#!/bin/sh
# Builds build/ASL Code.app with both plugins inside. For this Mac's processor
# only, unless UNIVERSAL=1. Signed for local use unless SIGN_IDENTITY is set.
set -eu
cd "$(dirname "$0")/.."
# Calls the compiler directly: Swift's package tool is often broken after a
# macOS update when only the free command line tools are installed.
OUT="build/obj"; rm -rf "$OUT"; mkdir -p "$OUT"
if [ "${CONFIG:-release}" = debug ]; then OPT="-Onone -DDEBUG"; else OPT="-O"; fi
build() { # one processor type
  t="$1-apple-macos14.0"
  # shellcheck disable=SC2086
  swiftc $OPT -swift-version 5 -wmo -target "$t" -parse-as-library -static -emit-library -emit-module \
    -module-name ASLCodeCore -emit-module-path "$OUT/$1/ASLCodeCore.swiftmodule" -o "$OUT/$1/libASLCodeCore.a" Sources/ASLCodeCore/*.swift >&2
  # shellcheck disable=SC2086
  swiftc $OPT -swift-version 5 -wmo -target "$t" -module-name aslcode -I "$OUT/$1" -L "$OUT/$1" -lASLCodeCore \
    -o "$OUT/$1/aslcode" Sources/aslcode/*.swift >&2
}
if [ "${UNIVERSAL:-0}" = 1 ]; then ARCHS="arm64 x86_64"; else ARCHS="$(uname -m)"; fi
set --
for a in $ARCHS; do mkdir -p "$OUT/$a"; build "$a"; set -- "$@" "$OUT/$a/aslcode"; done
BIN="$OUT/aslcode"; lipo -create "$@" -output "$BIN"
APP="build/ASL Code.app"
rm -rf "$APP"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES/claude-plugin/.claude-plugin" "$RES/claude-plugin/plugins"
cp "$BIN" "$APP/Contents/MacOS/aslcode"
cp assets/AppIcon.icns LICENSE "$RES/"
cp -R codex-plugin "$RES/codex-plugin"
cp -R claude-mod/aslcode "$RES/claude-plugin/plugins/aslcode"
rm -rf "$RES/claude-plugin/plugins/aslcode/tests" "$RES/claude-plugin/plugins/aslcode/.claude-plugin/types"
cat > "$RES/claude-plugin/.claude-plugin/marketplace.json" <<JSON
{ "name": "aslcode", "owner": { "name": "ASL Code" },
  "plugins": [ { "name": "aslcode", "source": "./plugins/aslcode", "description": "Sign to Claude Code in American Sign Language" } ] }
JSON
find "$RES" -name .DS_Store -delete
VERSION="$("$BIN" --version)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.aslcode.agent</string>
  <key>CFBundleName</key><string>ASL Code</string>
  <key>CFBundleDisplayName</key><string>ASL Code</string>
  <key>CFBundleExecutable</key><string>aslcode</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCameraUsageDescription</key><string>ASL Code uses the camera only while you are signing, to turn ASL into text for Claude Code or Codex. Video goes to Sign-Speak to be translated. ASL Code doesn't save it.</string>
</dict></plist>
PLIST
# With an ad-hoc signature, pin the designated requirement to the bundle id so
# the camera permission (TCC) survives rebuilds instead of re-prompting.
if [ "${SIGN_IDENTITY:--}" = "-" ]; then
  codesign --force --sign - --timestamp=none \
    --requirements '=designated => identifier "dev.aslcode.agent"' "$APP" >&2
else
  codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$APP" >&2
fi
rm -rf "$OUT"
echo "$APP"

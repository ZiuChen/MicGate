#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export SWIFT_MODULE_CACHE_PATH="$ROOT/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/clang-cache"

swift build --disable-sandbox -c release
BIN_DIR="$(swift build --disable-sandbox -c release --show-bin-path)"

APP="$ROOT/build/MicGate.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MicGate" "$APP/Contents/MacOS/MicGate"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

codesign --force --sign - --identifier com.ziu.MicGate "$APP" >/dev/null
echo "Built: $APP"

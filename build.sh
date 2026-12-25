#!/bin/bash
# Compila Conectado y lo empaqueta como Conectado.app
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Conectado.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Conectado "$APP/Contents/MacOS/Conectado"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null

echo "Listo: $(pwd)/$APP"

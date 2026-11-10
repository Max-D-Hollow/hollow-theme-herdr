#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/bin/Invocacion.app"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 \
  -o "$APP/Contents/MacOS/invocacion" \
  "$ROOT"/src/*.swift \
  -framework AppKit -framework AVFoundation -framework CoreGraphics -framework ApplicationServices

cp "$ROOT/src/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/assets/avatar.png" "$APP/Contents/Resources/avatar.png"
cp "$ROOT/assets/title.png" "$APP/Contents/Resources/title.png"

# Firma ad-hoc con requisito por identificador: si el requisito fuese el cdhash
# (lo que hace `codesign -s -` por defecto), macOS invalidaría el permiso de
# Grabación de pantalla en cada recompilación y lo volvería a pedir en bucle.
codesign --force --deep --sign - \
  --requirements '=designated => identifier "dev.maxasum.invocacion"' \
  "$APP" >/dev/null 2>&1 || true

echo "built $APP"

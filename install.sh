#!/bin/bash
# Instala HollowTheme en un Herdr existente.
#   ./install.sh          tema, mods, estado y ajustes
#   ./install.sh --app    además compila e instala la app Invocación
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="${HERDR_APP_HOME:-$HOME/.config/herdr-app}"
BACKUP="$DEST.bak-$(date +%Y%m%d-%H%M%S)"

command -v python3 >/dev/null || { echo "Falta python3." >&2; exit 1; }
[ -d "$DEST" ] || { echo "No existe $DEST. Abre Herdr una vez y repite." >&2; exit 1; }

mkdir -p "$BACKUP"
echo "Backup de lo actual: $BACKUP"
for item in mods themes backgrounds layouts sounds category-icons \
            keys.json settings.json shared.json windows.json programs.json; do
  [ -e "$DEST/$item" ] && cp -R "$DEST/$item" "$BACKUP/"
done

mkdir -p "$DEST"/{mods,themes,backgrounds,layouts,sounds,category-icons}
cp -R "$ROOT"/mods/. "$DEST"/mods/
cp -R "$ROOT"/themes/. "$DEST"/themes/
cp -R "$ROOT"/backgrounds/. "$DEST"/backgrounds/
cp -R "$ROOT"/layouts/. "$DEST"/layouts/
cp -R "$ROOT"/sounds/. "$DEST"/sounds/
cp -R "$ROOT"/category-icons/. "$DEST"/category-icons/
cp "$ROOT"/state/settings.json "$ROOT"/state/programs.json \
   "$ROOT"/state/shared.json "$ROOT"/state/windows.json "$DEST"/

# Fusiona la sección layout:HollowTheme sin tocar los atajos globales de nadie.
python3 - "$ROOT/keys.json" "$DEST/keys.json" <<'PY'
import json, sys
src, dst = sys.argv[1], sys.argv[2]
try:
    keys = json.load(open(dst))
except FileNotFoundError:
    keys = {}
keys.update(json.load(open(src)))
with open(dst, "w") as f:
    json.dump(keys, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY

if command -v herdr-app >/dev/null; then
  herdr-app do '{"name":"app.theme","args":{"name":"HollowTheme"}}' >/dev/null 2>&1 || true
  herdr-app do '{"name":"layout.switch","args":{"name":"HollowTheme"}}' >/dev/null 2>&1 || true
  echo "Tema y layout activados."
fi

if [ "${1:-}" = "--app" ]; then
  command -v swiftc >/dev/null || {
    echo "swiftc no está: instala las Xcode Command Line Tools y repite con --app." >&2
    exit 1
  }
  ( cd "$ROOT/invocacion" && ./build.sh )
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Invocacion.app"
  cp -R "$ROOT/invocacion/bin/Invocacion.app" "$HOME/Applications/"
  echo "App instalada en ~/Applications/Invocacion.app"
fi

echo "Listo. Reinicia Herdr si el cambio no aparece solo."

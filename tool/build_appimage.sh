#!/usr/bin/env bash
# Builds the AppImage. Usage: tool/build_appimage.sh [output.AppImage]
# Needs appimagetool (https://github.com/AppImage/appimagetool) in PATH, or its
# path in $APPIMAGETOOL.
set -euo pipefail
racine=$(cd "$(dirname "$0")/.." && pwd)
cd "$racine"
sortie=${1:-$racine/dist/netconfig-x86_64.AppImage}
outil=${APPIMAGETOOL:-$(command -v appimagetool || true)}
[ -n "$outil" ] && [ -x "$outil" ] || {
  echo "appimagetool introuvable : installez-le ou indiquez APPIMAGETOOL=/chemin" >&2
  exit 1
}
flutter build linux --release -t lib/main_production.dart
appdir=build/AppDir
rm -rf "$appdir"
mkdir -p "$appdir/usr/bin" "$(dirname "$sortie")"
cp -r build/linux/x64/release/bundle/. "$appdir/usr/bin/"
cp linux/packaging/netconfig.desktop "$appdir/"
cp docs/logo.svg "$appdir/netconfig.svg"
ln -s netconfig.svg "$appdir/.DirIcon"
cat > "$appdir/AppRun" <<'RUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/netconfig" "$@"
RUN
chmod +x "$appdir/AppRun"
# Extract-and-run: works without FUSE on the build machine.
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$outil" --no-appstream "$appdir" "$sortie"
echo "→ $sortie"

#!/bin/sh
# Builds netconfig-x86_64.AppImage into dist/.
# Needs appimagetool in PATH (https://github.com/AppImage/appimagetool).
set -eu
cd "$(dirname "$0")/.."
command -v appimagetool >/dev/null || {
  echo "appimagetool introuvable : installez-le puis relancez." >&2
  exit 1
}
flutter build linux --release -t lib/main_production.dart
APPDIR=build/AppDir
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" dist
cp -r build/linux/x64/release/bundle/. "$APPDIR/usr/bin/"
cp linux/packaging/netconfig.desktop "$APPDIR/"
cp docs/logo.svg "$APPDIR/netconfig.svg"
cat > "$APPDIR/AppRun" <<'RUN'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/netconfig" "$@"
RUN
chmod +x "$APPDIR/AppRun"
ARCH=x86_64 appimagetool "$APPDIR" dist/netconfig-x86_64.AppImage
echo "→ dist/netconfig-x86_64.AppImage"

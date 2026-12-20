#!/usr/bin/env bash
# Prépare une version dans release-out/ : APK arm64 signé, AppImage, sommes de
# contrôle et notes. Usage : tool/release.sh
# La version est celle de pubspec.yaml ; ses notes sont dans docs/CHANGELOG.md.
# La publication se fait ensuite avec tool/publish.sh (docs/RELEASING.md).
set -euo pipefail
racine=$(cd "$(dirname "$0")/.." && pwd)
cd "$racine"
[ -f android/key.properties ] || { echo "android/key.properties absent (clé de signature)" >&2; exit 1; }
version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
python3 -I tool/notes_release.py docs/CHANGELOG.md "$version" > /dev/null

flutter analyze --no-fatal-infos
out="$racine/release-out"
rm -rf "$out"
mkdir -p "$out"

flutter build apk --release --flavor production -t lib/main_production.dart \
  --split-per-abi --target-platform android-arm64
apk=build/app/outputs/flutter-apk/app-arm64-v8a-production-release.apk
cp "$apk" "$out/netconfig-$version-arm64-v8a.apk"
# Noms stables : releases/latest/download/netconfig-arm64-v8a.apk marche toujours.
cp "$apk" "$out/netconfig-arm64-v8a.apk"

tool/build_appimage.sh "$out/netconfig-$version-x86_64.AppImage"
cp "$out/netconfig-$version-x86_64.AppImage" "$out/netconfig-x86_64.AppImage"

(cd "$out" && sha256sum netconfig-* > SHA256SUMS.txt)
python3 -I tool/notes_release.py docs/CHANGELOG.md "$version" > "$out/notes.md"
echo "Prêt dans $out pour la version $version :"
ls -l "$out"

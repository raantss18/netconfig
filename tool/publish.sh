#!/usr/bin/env bash
# Publie sur GitHub la version préparée par tool/release.sh : tag app-vX.Y.Z,
# release avec l'APK, l'AppImage et les sommes de contrôle.
set -euo pipefail
racine=$(cd "$(dirname "$0")/.." && pwd)
cd "$racine"
version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
tag="app-v$version"
out=release-out
for f in "netconfig-$version-arm64-v8a.apk" netconfig-arm64-v8a.apk \
         "netconfig-$version-x86_64.AppImage" netconfig-x86_64.AppImage SHA256SUMS.txt notes.md \
         release.json release.json.sig; do
  [ -f "$out/$f" ] || { echo "Manque $out/$f : lancer tool/release.sh" >&2; exit 1; }
done
[ -z "$(git status --porcelain)" ] || { echo "Des changements ne sont pas commités" >&2; exit 1; }
if git rev-parse -q --verify "refs/tags/$tag" > /dev/null; then
  echo "Le tag $tag existe déjà : passer à la version suivante (tool/version_suivante.py)" >&2
  exit 1
fi
(cd "$out" && sha256sum -c --quiet SHA256SUMS.txt)
git push origin main
git tag -a "$tag" -m "netconfig $version"
git push origin "$tag"
gh release create "$tag" --title "netconfig $version" --notes-file "$out/notes.md" --latest \
  "$out/netconfig-$version-arm64-v8a.apk" "$out/netconfig-arm64-v8a.apk" \
  "$out/netconfig-$version-x86_64.AppImage" "$out/netconfig-x86_64.AppImage" "$out/SHA256SUMS.txt" \
  "$out/release.json" "$out/release.json.sig"
echo "Version $version publiée."

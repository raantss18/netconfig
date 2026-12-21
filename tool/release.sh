#!/usr/bin/env bash
# Prépare une version dans release-out/ : APK arm64 signé, AppImage, release.json
# signé (lu par la mise à jour intégrée), sommes de contrôle et notes.
# Usage : tool/release.sh "Message en français" "Message in English"
# La version est celle de pubspec.yaml ; ses notes sont dans docs/CHANGELOG.md.
# La publication se fait ensuite avec tool/publish.sh (docs/RELEASING.md).
set -euo pipefail
fr=${1:?message en français (ce que la version permet de faire)}
en=${2:?message in English}
racine=$(cd "$(dirname "$0")/.." && pwd)
cd "$racine"
cle="$racine/release-keys/ed25519.pem"
[ -f "$cle" ] || { echo "Clé absente : $cle" >&2; exit 1; }
# La clé publique de l'app doit être celle de cette clé privée, sinon aucune
# installation n'accepterait la version.
pub=$(openssl pkey -in "$cle" -pubout -outform DER | tail -c 32 | base64)
grep -qF "'$pub'" lib/update/updater.dart || { echo "releasePublicKey ne correspond pas à $cle" >&2; exit 1; }
[ -f android/key.properties ] || { echo "android/key.properties absent (clé de signature)" >&2; exit 1; }
version=$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)
python3 -I tool/notes_release.py docs/CHANGELOG.md "$version" > /dev/null
grep -qF "appVersion = '$version'" lib/core/version.dart || { echo "lib/core/version.dart n'est pas à $version" >&2; exit 1; }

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

base="https://github.com/raantss18/netconfig/releases/download/app-v$version"
python3 -I - "$out" "$version" "$fr" "$en" "$base" <<'PY'
import hashlib, json, os, sys
out, version, fr, en, base = sys.argv[1:]
def paquet(nom):
    chemin = os.path.join(out, nom)
    return {"url": f"{base}/{nom}", "sha256": hashlib.sha256(open(chemin, "rb").read()).hexdigest(),
            "bytes": os.path.getsize(chemin)}
json.dump({"format": 1, "latest": {
    "build": int(version.replace(".", "")), "version": version, "notes": {"fr": fr, "en": en},
    "apk": paquet(f"netconfig-{version}-arm64-v8a.apk"),
    "appimage": paquet(f"netconfig-{version}-x86_64.AppImage")}},
    open(os.path.join(out, "release.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PY
openssl pkeyutl -sign -inkey "$cle" -rawin -in "$out/release.json" | base64 -w0 > "$out/release.json.sig"
(cd "$out" && sha256sum netconfig-* > SHA256SUMS.txt)
python3 -I tool/notes_release.py docs/CHANGELOG.md "$version" > "$out/notes.md"
echo "Prêt dans $out pour la version $version :"
ls -l "$out"

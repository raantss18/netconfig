# Publier une version

## Numéros de version

`X.Y.Z`, chaque chiffre va de 0 à 9, comme un compteur : 0.1.9 → 0.2.0, 1.9.9 → 2.0.0.
Toujours calculer la suivante avec `python3 tool/version_suivante.py <version actuelle>`, jamais à
la main. Dans `pubspec.yaml`, le numéro de build après le `+` est la version sans les points
(`0.1.0+10`, `0.2.3+23`, `1.0.0+100`). Le tag Git est `app-vX.Y.Z`, le titre « netconfig X.Y.Z ».

## Étapes

1. Mettre la version suivante dans `pubspec.yaml` et dans `lib/core/version.dart`.
2. Dans `docs/CHANGELOG.md`, transformer « Non publié » en `## [X.Y.Z] — date` : des phrases qui
   disent ce que la version permet de faire, et ce qui n'est pas encore validé.
3. Contrôles : analyse, tests, relecture de `SECURITY.md` (toute limite nouvelle y est écrite),
   mode démonstration à jour avec les nouveaux écrans.
4. Commit, puis `APPIMAGETOOL=/chemin/appimagetool tool/release.sh "Message en français" "Message
   in English"` : APK arm64 signé, AppImage, `release.json` signé, `SHA256SUMS.txt` et notes dans
   `release-out/`. Les deux messages s'affichent dans le bandeau de mise à jour : ils disent ce que
   la version permet de faire.
5. `tool/publish.sh` : pousse `main`, crée le tag et la release GitHub.

## Téléchargements du site

Chaque release contient les fichiers sous deux noms : avec la version
(`netconfig-X.Y.Z-arm64-v8a.apk`) et sous un nom stable (`netconfig-arm64-v8a.apk`,
`netconfig-x86_64.AppImage`). Le site et les README pointent vers
`releases/latest/download/<nom stable>` : ils donnent toujours la dernière version, sans numéro à
mettre à jour. Ne jamais renommer ces deux fichiers.

## Clé de signature

`release-keys/netconfig.jks` et `android/key.properties` signent l'APK. Ils sont hors de Git et
doivent être sauvegardés ailleurs : sans cette clé, les téléphones refuseront les mises à jour et il
faudra désinstaller l'application pour installer une nouvelle version.

## Mise à jour intégrée

Les applications installées lisent `releases/latest/download/release.json` et sa signature
`release.json.sig` (clé Ed25519 `release-keys/ed25519.pem`, dont la partie publique est dans
`lib/update/updater.dart`). Ce fichier donne l'adresse, la taille et l'empreinte SHA-256 de l'APK et
de l'AppImage. Son format ne change jamais. Perdre `ed25519.pem` empêcherait toutes les
installations existantes de se mettre à jour : il se sauvegarde avec la clé de signature de l'APK.

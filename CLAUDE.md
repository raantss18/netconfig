# netconfig

Application Flutter (Linux + Android) de gestion locale du réseau. Voir `README.fr.md`,
`docs/TODO.md`, `SECURITY.md`, `docs/RELEASING.md`.

## Règles

1. **Local d'abord** : aucune télémétrie, aucun compte, aucun serveur. Appels extérieurs uniquement
   à la demande ou désactivables : recherche de mise à jour, test de débit vers Internet (après
   accord dans l'application).
2. **Sécurité** : aucune commande construite à partir de texte saisi ou reçu du réseau ; arguments
   en liste, entrées validées (`isValidTarget`, `ShaperPlan.isValidIface`, `Cidr`), aperçu avant
   toute écriture sur un équipement. Toute limite nouvelle s'écrit dans `SECURITY.md`. Chaque règle
   de validation a son test.
3. **Honnêteté** : un connecteur non essayé sur du matériel réel est annoncé comme tel (README,
   site, notes de version).
4. **Aucun secret dans Git** : `release-keys/`, `android/key.properties`, `release-out/` sont ignorés.
5. **Versions** : X.Y.Z, chaque chiffre de 0 à 9 (0.1.9 → 0.2.0), via `tool/version_suivante.py` ;
   tag `app-vX.Y.Z`. Le site ne cite jamais de numéro : il pointe vers
   `releases/latest/download/netconfig-arm64-v8a.apk` et `…/netconfig-x86_64.AppImage`.
   La version est écrite à deux endroits, vérifiés par un test : `pubspec.yaml` (`X.Y.Z+XYZ`) et
   `lib/core/version.dart`.
6. **Mise à jour intégrée** (`lib/update/updater.dart`) : le format de `release.json` ne change
   jamais, toute version doit savoir lire la dernière ; rien de non signé n'est installé. Chaque
   release publie `release.json` et `release.json.sig` (clé `release-keys/ed25519.pem`).
7. **Demandes d'Antsa** : les noter dans `docs/TODO.md`, section « Demandes en attente ».
8. Interface en français ; README en anglais, français et malgache.

## Commandes

```bash
flutter analyze
flutter build linux --release -t lib/main_production.dart
tool/build_apk.sh
dart run tool/probe.dart          # couche réseau, au terminal
tool/release.sh "notes fr" "notes en" && tool/publish.sh
```

Les tests et la création de projet passent par les outils MCP very_good_cli (un hook bloque
`flutter test` et `flutter create`). Captures du site : test `test/screenshots/shots_test.dart`
avec `--dart-define=SHOTS=true` et mise à jour des goldens ; il faut la police DejaVu Sans
(`ttf-dejavu` / `fonts-dejavu-core`, ou `SHOTS_FALLBACK_FONT=/chemin/DejaVuSans.ttf`), sinon le
test s'arrête avec un message au lieu de produire des flèches vides.

Code : `lib/core/` (modèles, CIDR, comptabilité, script de limitation, connecteurs),
`lib/net/` (outils réseau, reconnaissance), `lib/app/net_cubit.dart` (état), `lib/ui/` (écrans).

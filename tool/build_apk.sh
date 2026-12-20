#!/bin/sh
# Builds the Android APK into dist/. Release signing uses the debug key
# until a keystore is configured (see docs/TODO.md).
set -eu
cd "$(dirname "$0")/.."
flutter build apk --release --flavor production -t lib/main_production.dart
mkdir -p dist
cp build/app/outputs/flutter-apk/app-production-release.apk dist/netconfig.apk
echo "→ dist/netconfig.apk"

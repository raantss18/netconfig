#!/usr/bin/env bash
# Builds the arm64 Android APK into dist/. Signed with the release key when
# android/key.properties exists, with the debug key otherwise (testing only).
set -euo pipefail
cd "$(dirname "$0")/.."
flutter build apk --release --flavor production -t lib/main_production.dart \
  --split-per-abi --target-platform android-arm64
mkdir -p dist
cp build/app/outputs/flutter-apk/app-arm64-v8a-production-release.apk dist/netconfig-arm64-v8a.apk
echo "→ dist/netconfig-arm64-v8a.apk"

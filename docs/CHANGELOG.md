# Changelog

Les nouveautés à venir s'écrivent sous « Non publié » ; `tool/release.sh` lit la section de la
version indiquée dans `pubspec.yaml`.

## [Non publié]

## [0.1.0] — 2026-12-20

Première version de netconfig, pour Linux (AppImage) et Android (APK arm64).

- Scan du réseau et reconnaissance automatique des appareils : routeurs, antennes, points d'accès
  (MikroTik, Ubiquiti, TP-Link Pharos et Omada, OpenWrt, Starlink), imprimantes, téléphones…
- Arborescence Internet → routeurs → sous-réseaux → antennes / points d'accès → appareils.
- Sous-réseaux : quota mensuel, débits, priorité, bridage au dépassement.
- Consommation par jour et par sous-réseau, coût de l'abonnement réparti entre sous-réseaux.
- Outils : ping, traceroute, ports, nmap. Mode démonstration.
- Connecteurs MikroTik, passerelle Linux / OpenWrt, Omada, airOS et interface web.

À savoir : les connecteurs n'ont pas encore été validés sur du matériel réel, et la consommation
n'est relevée que lorsque l'application est ouverte.

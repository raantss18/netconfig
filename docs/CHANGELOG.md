# Changelog

Les nouveautés à venir s'écrivent sous « Non publié » ; `tool/release.sh` lit la section de la
version indiquée dans `pubspec.yaml`.

## [Non publié]

- Groupes d'appareils (famille, service, pièce, client…) : un appareil peut appartenir à plusieurs
  groupes, sans que sa configuration ni son adresse IP changent. Filtre par groupe et vue « Par
  groupe » dans l'écran Réseau, sélection de plusieurs appareils (appui long ou « Sélectionner ») pour
  les ajouter à un groupe ou les en retirer, section « Groupes » dans la fiche d'un appareil, carte
  « Groupes » dans Consommation (membres et sous-réseaux ; la consommation par appareil n'est pas
  encore mesurée).
- À savoir : si vous revenez à la 0.1.1, vos groupes y sont ignorés et disparaissent au premier
  enregistrement fait par la 0.1.1.

## [0.1.1] — 2026-12-21

netconfig se met à jour tout seul.

- Au démarrage, une fois par jour, l'application regarde si une nouvelle version est publiée et
  l'annonce par un bandeau. Un bouton la télécharge et l'installe : Android ouvre son installateur,
  sous Linux l'AppImage est remplacée puis relancée.
- Rien n'est installé sans vérification : la description de la version est signée, et le fichier
  téléchargé doit correspondre à l'empreinte qu'elle contient.
- « À propos et mises à jour » (bouton ⓘ) : version installée, recherche manuelle, et un interrupteur
  pour désactiver la recherche automatique.

À savoir : la version 0.1.0 ne contient pas cette fonction, il faut installer la 0.1.1 à la main une
dernière fois. L'installation sur Android n'a pas encore été essayée sur un téléphone.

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

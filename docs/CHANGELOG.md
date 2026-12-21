# Changelog

Les nouveautés à venir s'écrivent sous « Non publié » ; `tool/release.sh` lit la section de la
version indiquée dans `pubspec.yaml`.

## [Non publié]

## [0.1.2] — 2026-12-21

- Groupes d'appareils (famille, service, pièce, client…) : un appareil peut appartenir à plusieurs
  groupes, sans que sa configuration ni son adresse IP changent. Filtre par groupe et vue « Par
  groupe » dans l'écran Réseau, sélection de plusieurs appareils (appui long ou « Sélectionner ») pour
  les ajouter à un groupe ou les en retirer, section « Groupes » dans la fiche d'un appareil, carte
  « Groupes » dans Consommation (membres et sous-réseaux ; la consommation par appareil n'est pas
  encore mesurée).
- Carte : l'écran Réseau bascule entre arborescence, vue par groupe et carte. La carte est dessinée
  hors ligne sur un fond schématique (aucune tuile, aucun service en ligne) ; les positions se
  saisissent en coordonnées dans la fiche d'un appareil, les autres appareils sont placés près de
  leur parent (position estimée), et les liaisons entre positions connues montrent leur distance.
  Une position placée à la main sur ce fond est approximative.
- Test de débit (Outils → Débit, fiche appareil, carte de sous-réseau) : latence, gigue et perte
  vers la passerelle ; iperf3 entre deux points du réseau ; page de test locale temporaire, protégée
  par un jeton, pour mesurer depuis le navigateur d'un autre appareil ;
  test de cette machine vers Internet (speed.cloudflare.com et ping 1.1.1.1 par défaut, réglables),
  lancé seulement à la main et après votre accord dans l'application ; historique des mesures.
  Non essayé sur Android : latence, page de test et test Internet.
- Messages vers un appareil, un groupe ou un sous-réseau : notification sur cette machine sous Linux
  (notify-send) et notification de bureau via SSH sur un poste Linux administré (non essayée sur
  matériel réel) ; journal dans Outils → Messages. Un appareil tiers sans netconfig ne peut pas
  recevoir de message : il est marqué « Aucun canal ».
- Robustesse de l'enregistrement : un `state.json` illisible ne fait plus perdre les connecteurs,
  les écritures ne se chevauchent plus, et `state.json` comme `messages.json` sont lisibles par
  vous seul (0600 sous Linux). Les données qu'une version future ajouterait sont conservées.
- À savoir : si vous revenez à la 0.1.1, vos groupes, positions et mesures y sont ignorés et
  disparaissent au premier enregistrement fait par la 0.1.1. Le journal des messages, rangé dans
  un fichier à part, est conservé.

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

# netconfig — todolist

Légende : `[x]` fait · `[ ]` à faire · **(M)** nécessite du matériel pour être validé.

## 0.1 — socle (fait)

- [x] Projet Flutter unique Linux + Android, stockage local JSON, aucune télémétrie
- [x] Découverte : balayage ping, table ARP, DNS inverse, constructeur (base OUI de nmap)
- [x] Reconnaissance automatique du type d'appareil (ports, bannières HTTP/SSH, constructeur) :
      MikroTik, Ubiquiti airOS/UniFi, TP-Link Pharos/Omada, OpenWrt, Starlink, imprimantes, téléphones…
- [x] Arborescence Internet → routeurs → sous-réseaux → antennes/AP → appareils, recherche, rattachement manuel
- [x] Fiche appareil : détails, ping, route, reconnaissance, accès à l'interface web, connecteur suggéré
- [x] Sous-réseaux : CIDR, VLAN, quota mensuel, débit ↓/↑, priorité 1–8, action au dépassement
- [x] Abonnement mensuel fixe : répartition du coût (prorata, parts égales, parts fixes), jour de facturation
- [x] Historique de consommation par jour et par sous-réseau, graphique 30 jours
- [x] Outils : ping, traceroute sans root (TTL), ports, nmap (Linux)
- [x] Connecteur MikroTik RouterOS 7 (REST) : files simples, compteurs, baux DHCP, configuration **(M)**
- [x] Connecteur passerelle Linux / OpenWrt (local ou SSH) : nftables + tc HTB, compteurs, configuration **(M)**
- [x] Connecteur TP-Link Omada (lecture : clients, trafic) **(M)**
- [x] Connecteur Ubiquiti airOS (lecture : signal, CCQ, stations) **(M)**
- [x] Connecteur « interface web » (TP-Link Pharos et autres)
- [x] Mode démonstration, thèmes clair/sombre, mise en page bureau et mobile
- [x] Tests unitaires (CIDR, comptabilité, facturation, script de limitation, reconnaissance, injections)

## 0.2 — validation sur matériel réel

- [ ] Tester chaque connecteur sur un vrai équipement et corriger les écarts d'API **(M)**
- [ ] TP-Link Pharos : lecture du signal, du débit radio et des stations (SNMP ou session web) **(M)**
- [ ] TP-Link Omada : limites de débit par client / par SSID (écriture) **(M)**
- [ ] MikroTik : blocage complet au dépassement de quota (règle de pare-feu), arbres de files (queue tree)
- [ ] OpenWrt : détection automatique des interfaces LAN/WAN, cohabitation avec SQM et mwan3
- [ ] Authentification SSH par clé (en plus du mot de passe)
- [ ] Topologie automatique : rattacher les clients à leur AP/antenne (tables de stations, LLDP, table MAC des switches)

## 0.3 — mesure en continu

- [ ] Agent léger sur la passerelle (service systemd / paquet OpenWrt) : relevés et quotas appliqués même application fermée
- [ ] Android : relevé périodique en arrière-plan (WorkManager) + notification de dépassement
- [ ] Consommation par appareil (et pas seulement par sous-réseau)
- [ ] Alertes : appareil inconnu sur le réseau, équipement hors ligne, quota à 80 %
- [ ] Export CSV / PDF des consommations et des coûts par période

## Demandes en attente

- [ ] **Groupes d'appareils** : ranger les appareils dans des groupes libres (famille, service, salle,
      client…) sans modifier ni leur configuration ni leur adresse IP ; un appareil peut appartenir à
      plusieurs groupes ; filtre et vue par groupe dans l'arborescence ; consommation, messages et
      (plus tard) limites applicables à un groupe.
  - [x] Incrément 1 : groupes, filtre, vue « Par groupe », multi-sélection, section de la fiche,
        carte « Groupes » dans Consommation, message à un groupe
  - [ ] Comptage de consommation par appareil (Omada d'abord : `deviceMac` dans `CounterReading`,
        `UsageLedger.devices` sous une nouvelle clé `devices`), puis consommation et coût par groupe
        avec le taux de couverture (« 3 appareils sur 5 mesurés ») **(M)**
  - [ ] Comptage par appareil sur MikroTik (`/ip accounting` absent de RouterOS 7 ? pistes : simple
        queue par IP ou Traffic Flow) et sur Linux / OpenWrt (ensemble nftables avec compteurs) **(M)**
  - [ ] Limites et quotas par groupe via la passerelle (MikroTik : mangle + address-list,
        packet-mark puis queue tree ; Linux : ensemble nft, marque, classe tc), avec aperçu, IP fixes
        et règle « la limite la plus stricte s'applique » **(M)**
  - [ ] Retrouver un membre par son adresse MAC après suppression puis redécouverte de l'appareil
- [ ] **Vue carte géographique** : un bouton bascule l'écran Réseau entre l'arborescence et une carte
      où chaque appareil (routeurs, antennes, AP, clients) est placé, avec les liaisons tracées.
      Géolocalisation la plus précise possible :
      position saisie à la main sur une carte hors ligne ; coordonnées GPS lues sur les antennes qui en
      exposent (airOS, Starlink) ; estimation par antenne/AP de rattachement et niveau de signal ;
      azimut et distance des liaisons point à point. (La géolocalisation par adresse IP publique ne donne
      que la ville du fournisseur : elle sera indiquée comme approximative.)
  - [x] Incrément 1a : fond schématique hors ligne, coordonnées saisies dans la fiche, positions
        estimées près du parent, distance des liaisons, filtres partagés avec l'arborescence
  - [ ] 1b : glisser-déposer depuis « Non placés », déplacement d'un marqueur avec aperçu en direct
        et « Annuler », « Placer sur la carte » depuis la fiche
  - [ ] 2 : fond hors ligne choisi par l'utilisateur (PMTiles raster par un lecteur maison, ou image
        calée sur 2 points) avec flutter_map ; mémoriser le centre et le zoom
  - [ ] 3 : fond OpenStreetMap en ligne, désactivé par défaut (demande de modifier la règle 1 et
        `SECURITY.md`)
  - [ ] Lecture GPS des antennes airOS (`mca-status`) et MikroTik (`/system/gps`), position Starlink
        par l'API locale de la parabole ; noms de champs non vérifiés **(M)**
  - [ ] « Placer ici où je suis » sur Android (paquet de localisation et permission à évaluer) ;
        ville approximative depuis une base IP hors ligne importée ; déclinaison magnétique
- [ ] **Test de débit et de connexion** entre un appareil et Internet :
      test depuis l'appareil qui exécute netconfig (latence, gigue, perte, débit ↓/↑) ; test depuis un
      routeur/passerelle via son connecteur (iperf3, bandwidth-test MikroTik, speedtest OpenWrt) ;
      test entre deux points du réseau (iperf3) ; pour un appareil tiers, page de test locale à ouvrir
      dans son navigateur ; historique des mesures par sous-réseau.
  - [x] Incrément 5a (sans appel Internet) : latence de la passerelle, iperf3 entre deux points du
        LAN, page de test locale temporaire à jeton, historique (Outils → Débit, fiche appareil,
        carte de sous-réseau)
  - [x] Incrément 5b : test de cette machine vers Internet (speed.cloudflare.com et ping 1.1.1.1
        par défaut, réglables), après accord dans l'application ; latence sous charge, alerte bufferbloat
  - [ ] Essai réel de la page de test et du test local sur Android (ping toybox, mise en veille) **(M)**
  - [ ] Tests depuis un routeur MikroTik (ping REST, `/tool/fetch`, bandwidth-test entre deux
        MikroTik) et OpenWrt / Linux par SSH (script constant) ; parseurs à écrire sur de vraies
        sorties **(M)**
  - [ ] iperf3 lancé depuis un routeur ou entre deux connecteurs **(M)** ; mode « vers Internet »
        dans la page du navigateur (CORS de Cloudflare non vérifié) ; QR code de l'adresse ; tests
        planifiés avec seuil d'alerte
- [ ] **Message affiché sur l'écran d'un appareil, d'un groupe ou d'un sous-réseau** :
      appareils où netconfig est installé (notification locale, Android et Linux) ; portail captif /
      page d'information poussée par la passerelle pour un sous-réseau entier ; notification de bureau
      via SSH pour les postes Linux administrés. (Impossible sur un appareil tiers sans application ni
      portail : ce sera indiqué clairement.)
  - [x] Incrément 1 : cette machine sous Linux (notify-send), notification de bureau via SSH,
        journal dans Outils → Messages, « Aucun canal » indiqué avec la raison
  - [ ] Essayer la notification de bureau via SSH sur un vrai poste Linux **(M)**
  - [ ] 2 : canal chiffré entre deux netconfig appairés sur le LAN (port d'écoute désactivé par
        défaut, appairage par code avec confirmation de clé, AES-256-GCM, adresses autorisées tirées
        du CIDR choisi)
  - [ ] 2 : notification système Android (MethodChannel Kotlin, permission POST_NOTIFICATIONS), puis
        réception application fermée (service au premier plan) **(M)**
  - [ ] 3 : page d'information poussée par une passerelle OpenWrt / Linux (table nft dédiée, uhttpd,
        aperçu complet du script, retrait garanti) ; option MikroTik non essayée **(M)**
  - [ ] Option `wall` pour les serveurs sans interface graphique, accusés de lecture, expiration et rappel

## Sécurité (suite)

- [ ] Chiffrer les identifiants des connecteurs (trousseau système / Android Keystore) au lieu d'un fichier 0600
- [ ] Épinglage du certificat TLS à la première connexion (comme pour les clés SSH) à la place de « accepter l'auto-signé »
- [ ] Verrouillage de l'application (code / biométrie) avant toute action d'écriture
- [x] Signature de l'APK avec une clé de publication, sommes de contrôle des paquets
- [ ] Audit des dépendances à chaque version

## Diffusion

- [ ] Traductions anglais et malgache de l'interface
- [x] Captures du site en démo : vue par groupe, carte, Outils → Débit, dialogue de message
      (`test/screenshots/shots_test.dart`, goldens régénérés avec `SHOTS=true`)
- [ ] Régénérer les captures (goldens) à chaque changement visible de l'interface
- [x] AppImage et APK publiés dans les Releases GitHub, liens « dernière version » sur le site
- [ ] Flatpak, `install.sh`, APK armeabi-v7a pour les anciens téléphones
- [x] Mise à jour automatique intégrée (`release.json` signé, comme les autres projets)
- [ ] Essayer l'installation de la mise à jour sur un téléphone Android **(M)**
- [ ] « Quoi de neuf » affiché après une mise à jour
- [ ] Icône d'application (Linux + Android) à partir de `docs/logo.svg`
- [ ] Intégration continue : analyse, tests, builds

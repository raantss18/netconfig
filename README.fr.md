<p align="center"><img src="docs/logo.svg" width="96" alt="netconfig"></p>

# netconfig

[English](README.md) · **Français** · [Malagasy](README.mg.md)

Gestion locale du réseau pour Linux et Android : découverte des appareils, arborescence,
sous-réseaux avec quotas, limites de débit et priorités, et répartition du coût de l'abonnement
Internet par sous-réseau. Tout reste sur votre appareil : ni télémétrie, ni compte.

![Arborescence](docs/img/arborescence.png)

## Téléchargement

Toujours la dernière version :

- [Linux x86_64 (AppImage)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-x86_64.AppImage)
- [Android arm64 (APK)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-arm64-v8a.apk)

Rendez l'AppImage exécutable (`chmod +x`) puis lancez-la. Sommes de contrôle : [SHA256SUMS.txt](https://github.com/raantss18/netconfig/releases/latest/download/SHA256SUMS.txt).

## Fonctions

- **Découverte et reconnaissance** — balayage ping, ARP, constructeur, puis identification automatique
  des routeurs, antennes et points d'accès (MikroTik, Ubiquiti, TP-Link Pharos/Omada, OpenWrt, Starlink…).
- **Arborescence** — Internet → routeurs → sous-réseaux → antennes / AP → appareils.
- **Sous-réseaux** — CIDR, VLAN, quota mensuel, débits ↓/↑, priorité, action au dépassement.
- **Consommation et coûts** — historique quotidien par sous-réseau ; abonnement mensuel fixe réparti
  au prorata, à parts égales ou par parts fixes.
- **Connecteurs** — MikroTik RouterOS 7 (REST), passerelle Linux / OpenWrt (nftables + tc, en local ou
  par SSH), TP-Link Omada et Ubiquiti airOS (lecture), interface web pour le reste.
- **Groupes d'appareils** — famille, service, pièce, client… : un appareil peut appartenir à
  plusieurs groupes, sans que sa configuration ni son adresse IP changent ; filtre et vue « Par groupe ».
- **Carte** — carte schématique hors ligne des appareils et des liaisons, avec les distances ;
  positions saisies à la main (aucune tuile en ligne). Une position placée à la main sur le fond
  schématique est approximative.
- **Test de débit** — latence de la passerelle, iperf3 entre deux points du réseau, page de test
  locale temporaire pour le navigateur d'un autre appareil et, après votre accord dans
  l'application, test de cette machine vers Internet (speed.cloudflare.com par défaut) ; historique
  des mesures. (**Non essayé sur Android** : latence, page de test, test Internet.)
- **Messages** — message affiché sur un appareil, un groupe ou un sous-réseau : notification sur
  cette machine Linux (notify-send) et notification de bureau via SSH (**non essayée sur matériel
  réel**) ; un appareil tiers sans netconfig ne peut pas en recevoir, et c'est indiqué.
- **Outils** — ping, traceroute sans root, ports, nmap.
- **Mise à jour intégrée** — mises à jour signées et vérifiées pour l'APK et l'AppImage ; désactivable.

## État

L'application, le paquet Linux et les tests fonctionnent ; les connecteurs sont écrits
d'après la documentation des constructeurs et **n'ont pas encore été validés sur du matériel réel**.
La consommation est relevée tant que l'application est ouverte. Revenir à une version antérieure
fait perdre les groupes, les positions et les mesures (le journal des messages est conservé).
Voir [docs/TODO.md](docs/TODO.md) et [SECURITY.md](SECURITY.md).

## Compilation

```bash
flutter pub get
flutter build linux --release -t lib/main_production.dart   # paquet Linux
tool/build_appimage.sh                                      # AppImage (appimagetool requis)
tool/build_apk.sh                                           # APK Android
dart run tool/probe.dart                                    # vérifier la couche réseau au terminal
```

Outils nécessaires sous Linux : `ping` et `ip` (obligatoires), `nmap` (facultatif), `pkexec`, `tc`
et `nft` (seulement pour limiter le trafic sur cette machine).

## Licence

MIT — voir [LICENSE](LICENSE).

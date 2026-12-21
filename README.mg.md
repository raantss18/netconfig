<p align="center"><img src="docs/logo.svg" width="96" alt="netconfig"></p>

# netconfig

[English](README.md) · [Français](README.fr.md) · **Malagasy**

Fitantanana ny tambajotra eo an-toerana ho an'ny Linux sy Android : fitadiavana ireo fitaovana,
fampisehoana azy toy ny rantsan-kazo, zana-tambajotra misy fetra (quota), fetran'ny hafainganam-pandeha
ary laharam-pahamehana, ary fizarana ny vidin'ny famandrihana Internet isaky ny zana-tambajotra.
Mijanona ao amin'ny fitaovanao avokoa ny angona : tsy misy fanaraha-maso, tsy mila kaonty.

![Rantsan-kazo](docs/img/arborescence.png)

## Fampidinana

Ny dika farany foana :

- [Linux x86_64 (AppImage)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-x86_64.AppImage)
- [Android arm64 (APK)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-arm64-v8a.apk)

Ataovy azo alefa ny AppImage (`chmod +x`) dia sokafy. Fanamarinana : [SHA256SUMS.txt](https://github.com/raantss18/netconfig/releases/latest/download/SHA256SUMS.txt).

## Ny azony atao

- **Fitadiavana sy famantarana** — mitady ireo fitaovana mandeha, avy eo mamantatra ho azy ny
  routeur, antenne ary point d'accès (MikroTik, Ubiquiti, TP-Link Pharos/Omada, OpenWrt, Starlink…).
- **Rantsan-kazo** — Internet → routeur → zana-tambajotra → antenne / AP → fitaovana.
- **Zana-tambajotra** — CIDR, VLAN, fetra isam-bolana, hafainganana ↓/↑, laharam-pahamehana.
- **Fandaniana sy vidiny** — tantara isan'andro isaky ny zana-tambajotra ; ny saram-pamandrihana
  isam-bolana dia zaraina araka ny fampiasana, mitovy, na araka ny anjara voafaritra.
- **Mpampifandray** — MikroTik RouterOS 7, Linux / OpenWrt (nftables + tc), TP-Link Omada sy
  Ubiquiti airOS (famakiana ihany), ary pejy web ho an'ny hafa.
- **Fitaovana** — ping, traceroute tsy mila root, ports, nmap.
- **Fanavaozana ho azy** — voasonia sy voamarina ny dika vaovao ho an'ny APK sy AppImage ; azo vonoina.

## Toe-javatra

Mandeha ny application, ny fonosana Linux ary ny fitsapana ; ireo mpampifandray kosa dia
**mbola tsy voatsapa tamin'ny tena fitaovana**. Voarakitra ny fandaniana raha mbola misokatra ny
application. Jereo ny [docs/TODO.md](docs/TODO.md) sy [SECURITY.md](SECURITY.md).

## Fanamboarana

```bash
flutter pub get
flutter build linux --release -t lib/main_production.dart
tool/build_appimage.sh
tool/build_apk.sh
```

## Lisansa

MIT — jereo ny [LICENSE](LICENSE).

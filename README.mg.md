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
- **Vondron'ny fitaovana** — fianakaviana, sampana, efitrano, mpanjifa… : afaka ao anaty vondrona
  maromaro ny fitaovana iray, tsy miova ny fikirakirana na ny adiresy IP-ny ; sivana sy fijery
  « Isaky ny vondrona ».
- **Sarintany** — sarintany tsotra tsy mila Internet mampiseho ny fitaovana sy ny rohy ary ny
  elanelana ; toerana soratana amin'ny tanana (tsy misy sarintany an-tserasera). Tombatombana ihany
  ny toerana apetraka amin'ny tanana eo amin'ny sarintany tsotra.
- **Fitsapana hafainganana** — fahatarana mankany amin'ny passerelle, iperf3 eo anelanelan'ny teboka
  roa ao amin'ny tambajotra, pejy fitsapana vonjimaika ho an'ny navigateur-n'ny fitaovana hafa ary,
  rehefa nanaiky ianao tao amin'ny application, fitsapana avy amin'ity milina ity mankany Internet
  (speed.cloudflare.com raha tsy ovaina) ; tantaran'ny fandrefesana. (**Mbola tsy voatsapa
  tamin'ny Android** : fahatarana, pejy fitsapana, fitsapana Internet.)
- **Hafatra** — hafatra aseho eo amin'ny fitaovana iray, vondrona iray na zana-tambajotra iray :
  fampandrenesana eto amin'ity milina Linux ity (notify-send) sy fampandrenesana amin'ny birao
  amin'ny alalan'ny SSH (**mbola tsy voatsapa tamin'ny tena fitaovana**) ; ny fitaovana hafa tsy
  misy netconfig dia tsy afaka mandray hafatra, ary voalaza izany.
- **Fitaovana** — ping, traceroute tsy mila root, ports, nmap.
- **Fanavaozana ho azy** — voasonia sy voamarina ny dika vaovao ho an'ny APK sy AppImage ; azo vonoina.

## Toe-javatra

Mandeha ny application, ny fonosana Linux ary ny fitsapana ; ireo mpampifandray kosa dia
**mbola tsy voatsapa tamin'ny tena fitaovana**. Voarakitra ny fandaniana raha mbola misokatra ny
application. Raha miverina amin'ny dika taloha ianao dia very ny vondrona, ny toerana ary ny
fandrefesana (tsy voakitika kosa ny tantaran'ny hafatra). Jereo ny [docs/TODO.md](docs/TODO.md) sy [SECURITY.md](SECURITY.md).

## Fanamboarana

```bash
flutter pub get
flutter build linux --release -t lib/main_production.dart
tool/build_appimage.sh
tool/build_apk.sh
```

## Lisansa

MIT — jereo ny [LICENSE](LICENSE).

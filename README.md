<p align="center"><img src="docs/logo.svg" width="96" alt="netconfig"></p>

# netconfig

**English** · [Français](README.fr.md) · [Malagasy](README.mg.md)

Local network management for Linux and Android: device discovery, a topology tree, subnets with
quotas, rate limits and priorities, and the cost of your Internet subscription split per subnet.
Local-first, no telemetry, no account.

![Topology tree](docs/img/arborescence.png)

## Features

- **Discovery and recognition** — ping sweep, ARP, vendor lookup, then automatic identification of
  routers, antennas and access points (MikroTik, Ubiquiti, TP-Link Pharos/Omada, OpenWrt, Starlink…).
- **Tree view** — Internet → routers → subnets → antennas / APs → devices.
- **Subnets** — CIDR, VLAN, monthly quota, download/upload limits, priority, action when over quota.
- **Usage and cost** — daily history per subnet; fixed monthly fee split by usage, equally or by fixed shares.
- **Connectors** — MikroTik RouterOS 7 (REST), Linux / OpenWrt gateway (nftables + tc, local or SSH),
  TP-Link Omada and Ubiquiti airOS (read-only), plain web interface for the rest.
- **Tools** — ping, rootless traceroute, port scan, nmap presets.

## Status

Version 0.1. The app, the Linux bundle and the test suite work; the device connectors are written
from vendor documentation and **have not yet been validated on real hardware**. Usage is recorded
while the app is open. See [docs/TODO.md](docs/TODO.md) and [SECURITY.md](SECURITY.md).

## Build

```bash
flutter pub get
flutter build linux --release -t lib/main_production.dart   # Linux bundle
tool/build_appimage.sh                                      # AppImage (needs appimagetool)
tool/build_apk.sh                                           # Android APK
dart run tool/probe.dart                                    # check the network layer from a terminal
```

Runtime tools on Linux: `ping` and `ip` (required), `nmap` (optional), `pkexec`, `tc` and `nft`
(only to shape traffic on this machine).

## License

MIT — see [LICENSE](LICENSE).

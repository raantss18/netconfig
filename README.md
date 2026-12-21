<p align="center"><img src="docs/logo.svg" width="96" alt="netconfig"></p>

# netconfig

**English** · [Français](README.fr.md) · [Malagasy](README.mg.md)

Local network management for Linux and Android: device discovery, a topology tree, subnets with
quotas, rate limits and priorities, and the cost of your Internet subscription split per subnet.
Local-first, no telemetry, no account.

![Topology tree](docs/img/arborescence.png)

## Download

Always the latest version:

- [Linux x86_64 (AppImage)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-x86_64.AppImage)
- [Android arm64 (APK)](https://github.com/raantss18/netconfig/releases/latest/download/netconfig-arm64-v8a.apk)

Make the AppImage executable (`chmod +x`) and run it. Checksums: [SHA256SUMS.txt](https://github.com/raantss18/netconfig/releases/latest/download/SHA256SUMS.txt).

## Features

- **Discovery and recognition** — ping sweep, ARP, vendor lookup, then automatic identification of
  routers, antennas and access points (MikroTik, Ubiquiti, TP-Link Pharos/Omada, OpenWrt, Starlink…).
- **Tree view** — Internet → routers → subnets → antennas / APs → devices.
- **Subnets** — CIDR, VLAN, monthly quota, download/upload limits, priority, action when over quota.
- **Usage and cost** — daily history per subnet; fixed monthly fee split by usage, equally or by fixed shares.
- **Connectors** — MikroTik RouterOS 7 (REST), Linux / OpenWrt gateway (nftables + tc, local or SSH),
  TP-Link Omada and Ubiquiti airOS (read-only), plain web interface for the rest.
- **Device groups** — family, department, room, customer…: a device can belong to several groups,
  without any change to its configuration or IP address; filter and "by group" view.
- **Map** — offline schematic map of the devices and links, with distances; positions typed in by
  hand (no online map tiles). Positions dropped by hand on the schematic background are approximate.
- **Speed test** — gateway latency, iperf3 between two points of the LAN, a temporary local test page
  for another device's browser, and, after your consent in the app, a test from this machine to the
  Internet (speed.cloudflare.com by default); history of measurements. (**Not tried on Android**:
  latency, test page and Internet test.)
- **Messages** — show a message on a device, a group or a subnet: notification on this Linux machine
  (notify-send) and desktop notification over SSH (**not tried on real hardware**); third-party
  devices without netconfig cannot receive one and are shown as such.
- **Tools** — ping, rootless traceroute, port scan, nmap presets.
- **Updates itself** — signed, verified updates for the APK and the AppImage; can be turned off.

## Status

The app, the Linux bundle and the test suite work; the device connectors are written
from vendor documentation and **have not yet been validated on real hardware**. Usage is recorded
while the app is open. Going back to an older version loses groups, positions and measurements (the
message log is kept). See [docs/TODO.md](docs/TODO.md) and [SECURITY.md](SECURITY.md).

## Build

```bash
flutter pub get
flutter build linux --release -t lib/main_production.dart   # Linux bundle
tool/build_appimage.sh                                      # AppImage (needs appimagetool)
tool/build_apk.sh                                           # Android APK
tool/release.sh "fr" "en" && tool/publish.sh                          # release (docs/RELEASING.md)
dart run tool/probe.dart                                    # check the network layer from a terminal
```

Runtime tools on Linux: `ping` and `ip` (required), `nmap` (optional), `pkexec`, `tc` and `nft`
(only to shape traffic on this machine).

## License

MIT — see [LICENSE](LICENSE).

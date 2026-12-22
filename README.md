# Xiaomi AX3000 CR8808 — OpenWrt firmware project

A complete, GitHub-ready build project for a custom OpenWrt firmware for the **Xiaomi AX3000 CR8808**
(China Mobile; the CR8806 and CR8809 are siblings) covering the two board revisions **M81** and **M79**:
pinned upstream sources, per-revision build profiles, first-boot defaults, GitHub Actions workflows,
validation scripts and documentation. (Arabic quick start: [README.ar.md](README.ar.md).)

| | |
| --- | --- |
| Upstream source | [hzyitc/openwrt-redmi-ax3000](https://github.com/hzyitc/openwrt-redmi-ax3000), branch `ipq50xx-mainline-kernel-5.15-openwrt-23.05`, commit `6faaa1504fd5c5ca34f61b22ab07851907604c59` (pinned) |
| Base system | OpenWrt 23.05.3 (`r23809-234f1a2efa`), Linux 5.15 |
| Target / device profile | `ipq50xx` / `arm` — `redmi_ax3000` |
| Hardware | IPQ5000 (IPQ5018 family), 256 MB RAM, 128 MB SPI-NAND, 2.4 GHz + 5 GHz Wi-Fi 6 |
| Outputs | `OpenWrt-Xiaomi-AX3000-CR8808-<M81\|M79>-factory.ubi` and `-sysupgrade.ubi` (+ `.sha256`, manifest, checksums) |

> **Status — please read.** The configuration was verified against the pinned upstream tree with a real
> `make defconfig` for both revisions, and the first-boot script was exercised with BusyBox `ash` and the real
> `uci` in ten scenarios. **No firmware has been compiled or flashed by the author of this project.**
> Run the first CI build, back up your flash, and test on one unit before deploying. Flashing is at your own risk.

## Read this first — where the facts differ from the original brief

The brief for this project assumed a few names that do not exist in any source tree that supports this router.
Everything below was checked in the pinned tree (details and file paths in [docs/HARDWARE.md](docs/HARDWARE.md)):

| Brief assumed | What the pinned upstream tree actually has |
| --- | --- |
| target `qualcommax/ipq50xx`, device `xiaomi_cr8808` | target **`ipq50xx`**, subtarget **`arm`**, device **`redmi_ax3000`** (covers Redmi AX3000 and Xiaomi CR880x, M81 *and* M79). Official OpenWrt `main` has `qualcommax/ipq50xx` but no CR8808/Redmi AX3000 profile. |
| images `…-factory.ubi` **and** `…-sysupgrade.bin` | **one** image, `openwrt-ipq50xx-arm-redmi_ax3000-squashfs-nand-factory.ubi`. The upstream upgrade code accepts exactly that UBI file, so it serves as factory *and* sysupgrade image. This project labels it `-factory.ubi` and `-sysupgrade.ubi` (identical bytes). |
| two separate firmware builds for M81 / M79 | the Wi-Fi board data is chosen **at run time** from the vendor factory data (`wl_pa_type`: `epa` → M81 / board id `0x24`, otherwise M79 / `0x10`). The project still builds and labels M81 and M79 separately, and **fails the build** if the tree stops handling the revision as expected. |
| 64-bit ARMv8 target | upstream releases the 32-bit `arm` subtarget (an `aarch64` subtarget exists in the tree but is not what upstream ships). |
| QCN6102 firmware | the tree drives the 5 GHz radio with the `qcn6122` firmware set (its device-tree comments call the chip QCN6102). The names are not interchangeable and are not swapped here. |
| FEM parts RTC66266 / MDX7223 / RTC66568, `mtd17` bdata, `mtd20` overlay | not referenced anywhere in the tree. They are kept as documentation only; the code keys on `wl_pa_type` and on the `rootfs` / `rootfs_1` partitions. |
| "preserve the bootloader environment" | `0:ART` is only *read* (calibration extraction). The dual-boot upgrade script rewrites five U-Boot flags (`flag_try_sys1_failed`, `flag_try_sys2_failed`, `flag_last_success`, `flag_ota_reboot`, `flag_boot_success`) — unavoidable for A/B slot switching; nothing else in the environment is touched. |

## Quick start — GitHub Actions

1. Create a repository and upload the **contents** of this folder (the `.github` directory must end up at the repository root).
2. *Actions → Build Firmware → Run workflow*: pick `board_revision` (`M81`, `M79` or `BOTH`), `build_type`, and leave the source overrides empty to build the pinned commit.
3. Wait (about 2–4 hours per revision on a 4-core runner). Download the artifacts `OpenWrt-Xiaomi-AX3000-CR8808-M81` / `-M79`; build logs are uploaded separately.
4. Verify the `.sha256` files and flash following [docs/INSTALLATION.md](docs/INSTALLATION.md).

Pushing to `main` builds both revisions automatically (documentation-only changes are skipped). Pushing a tag
such as `v1.0.0` builds both and publishes a GitHub release ([`release.yml`](.github/workflows/release.yml)).
[`validate-config.yml`](.github/workflows/validate-config.yml) runs the fast checks on every push and pull request.

## Quick start — local build

```bash
make validate                 # static checks, no network
make build REV=M81            # fetch pinned source, feeds, Argon, defconfig, download, compile, package
make build REV=M79
ls release/M81/               # images, .sha256, manifest, SHA256SUMS
```

Details, requirements (Ubuntu 22.04, ≥ 30 GB disk) and every stage: [docs/BUILDING.md](docs/BUILDING.md).

## What the firmware does on first boot

[`files/etc/uci-defaults/99-custom-defaults`](files/etc/uci-defaults/99-custom-defaults) runs once on a fresh
overlay — on first boot and again after every factory reset. After a `sysupgrade` that **keeps settings** it
skips itself (a marker file travels in the backup), so your later changes are not overwritten.

| Area | Default |
| --- | --- |
| LAN | static **192.168.1.20** / 255.255.255.0 — IPv4 DHCP server, DHCPv6, router advertisements and NDP **off** |
| 2.4 GHz Wi-Fi | SSID **AbduRaheem_2G**, channel 6, 20 MHz (HE20), open (no password), visible, country **PA** |
| 5 GHz Wi-Fi | SSID **AbduRaheem_5G**, channel 36, 40 MHz (HE40), open (no password), visible, country **PA** |
| Transmit power | no `txpower` option → the highest level the regulatory domain (PA) and the board data allow (`txpower='max'` is not a valid netifd value) |
| LuCI | Argon theme 2.3.2 + `luci-app-argon-config`, HTTP on port 80 only |
| Radios | found by band at boot (2.4 GHz / 5 GHz), whichever `radioN` they end up as |

Change a default by editing the variables at the top of that script and rebuilding.

## First access — DHCP is off

The router answers only on **192.168.1.20** and serves no addresses. Plug a PC into a **LAN** port (or join the open Wi-Fi) and set the PC's
address by hand: IP `192.168.1.10`, mask `255.255.255.0`, no gateway. Then open `http://192.168.1.20` and log in as `root` with an empty password.
Commands for Windows, macOS, Linux and phones are in [docs/INSTALLATION.md](docs/INSTALLATION.md) (section 7). If another DHCP server is already
on the LAN (for example a MikroTik), clients simply get their addresses from it.

## Only TCP port 80 — what that means

| Port | State | How |
| --- | --- | --- |
| TCP 80 | **open** | `uhttpd` on `0.0.0.0:80` and `[::]:80` |
| TCP 443 | closed | no HTTPS listener, no `luci-ssl` / `uhttpd-mod-tls` / `px5g-*` in the image |
| TCP 22, 23 | closed | `dropbear` installed but disabled; no telnet service |
| TCP/UDP 53 | closed | `dnsmasq` disabled and configured with `port 0` |
| UDP 67/68 (server), 547 | closed | DHCP and DHCPv6 servers off (`dnsmasq`, `odhcpd` disabled) |
| Firewall | | WAN input and forward **DROP**; LAN → router accepts **only** TCP 80 (everything else, including ping, is rejected); LAN → WAN forwarding with masquerading is kept |

`dropbear` stays installed on purpose: OpenWrt's failsafe mode starts it from a preinit hook, so it remains the
network recovery path ([docs/RECOVERY.md](docs/RECOVERY.md)). TLS *libraries* that are still present
(`wpad-basic-wolfssl` for Wi-Fi, `libustream-mbedtls` for outbound HTTPS) never listen on a port.
`make validate` / `scripts/validate.sh --post-config` check all of this on every build.

### Security implications — please read

* **HTTP is cleartext.** The LuCI password and session cookie travel unencrypted.
* **The Wi-Fi is open and the root password is empty on first boot.** Anyone in radio range can open `http://192.168.1.20`
  and log in. Set a root password immediately (*System → Administration*), or switch the Wi-Fi to WPA2/WPA3 (*Network → Wireless*).
* **No DHCP, no DNS on the router.** Clients need a static address (see [docs/INSTALLATION.md](docs/INSTALLATION.md)) or an external DHCP server on the LAN (for example your MikroTik). The router itself resolves names through the DNS servers it learns on WAN — set `network.lan.gateway` / `network.lan.dns` if it is only connected through a LAN port.
* **No SSH / telnet.** Remote shell access exists only in failsafe mode or over UART.
* **Age of the base.** The pinned tree is OpenWrt 23.05.3 from early 2024 with feeds from the same date; it does not receive upstream security fixes. Re-pin only after re-validating (see BUILDING.md, "Updating the pins").

## Board revisions M81 and M79

`configs/M81` and `configs/M79` hold one build profile each (`diffconfig`, `board-settings/board.env`). Both select the same
upstream device profile; they differ in the board id they expect. At configure time `scripts/validate.sh --source` proves that
the upstream tree still maps `wl_pa_type=epa → 0x24` (M81) or `ipa/other → 0x10` (M79), documents the board id in its device tree
and lists the variant in its image recipe — otherwise the build stops. At run time the image logs whether its label matches the
hardware (*LuCI → Status → Kernel Log*, search `custom-defaults`). Caveats and what could not be verified: [docs/HARDWARE.md](docs/HARDWARE.md).

## Flash safety model

* The build system never flashes anything; no script or workflow contains a flashing command (`validate.sh` enforces it).
* `0:ART` (calibration) is read only, by upstream's `caldata_extract`; `bdata` is never referenced. No file in this repository contains a write/erase command aimed at them (enforced by `validate.sh`).
* Images are written only to the inactive `rootfs` / `rootfs_1` slot, by upstream's A/B upgrade code, with automatic rollback by U-Boot flags.
* Always take a read-only backup of every small flash partition before the first flash ([docs/INSTALLATION.md](docs/INSTALLATION.md)).

## Repository layout

```text
.github/workflows/   build-firmware.yml  validate-config.yml  release.yml
configs/common/      packages.txt  firmware.config  source.env (pinned upstream versions)
configs/M81|M79/     diffconfig  board-settings/board.env
files/               overlay copied into the image (99-custom-defaults)
patches/target|packages/   optional *.patch files (none needed for the pinned commit)
scripts/             build  configure  validate  download-source  package-release  generate-manifest  lib/common.sh
docs/                INSTALLATION  BUILDING  HARDWARE  RECOVERY  WIFI  TROUBLESHOOTING
.config.example      reference diff produced by a real `make defconfig` (M81; M79 is identical)
Makefile  VERSION  LICENSE  README.ar.md
```

## Licence and credits

The scripts, workflows and documentation of this repository are MIT-licensed ([LICENSE](LICENSE)). The firmware you build is
OpenWrt and its packages (mostly GPL-2.0; see each package) plus the device support of
[hzyitc/openwrt-redmi-ax3000](https://github.com/hzyitc/openwrt-redmi-ax3000). The Argon theme is
[jerrykuku/luci-theme-argon](https://github.com/jerrykuku/luci-theme-argon) (MIT) with
[luci-app-argon-config](https://github.com/jerrykuku/luci-app-argon-config).

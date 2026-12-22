# Hardware facts and upstream verification

Everything in this document was checked on **2026-12-19** against the pinned upstream tree
(`hzyitc/openwrt-redmi-ax3000`, commit `6faaa1504fd5c5ca34f61b22ab07851907604c59`) unless it is explicitly marked
*from the brief* or *unverified*. File paths are relative to that tree. `scripts/validate.sh --source` re-checks the
machine-checkable items on every build.

## 1. The device

| Item | Value | Source |
| --- | --- | --- |
| Name | Xiaomi AX3000 CR8808 (China Mobile); CR8806 (China Unicom), CR8809 (China Telecom) and Redmi AX3000 (RA81) are family members | brief; upstream README lists CR8806/8808/8809 and RA81 vendor images |
| SoC | Qualcomm IPQ5000 (IPQ5018 family): `SOC := ipq5000`, device tree `ipq5000-ax3000.dts`, compatible `redmi,ax3000` / `qcom,ipq5018` | `target/linux/ipq50xx/image/Makefile`, `dts/ipq5000-ax3000.dts` |
| NAND geometry | `PAGESIZE := 2048`, `BLOCKSIZE := 128k` (matches the brief) | `image/Makefile` |
| Ethernet | swconfig switch; 3 LAN ports + 1 WAN port | `base-files/etc/board.d/02_network` |
| Buttons | `reset` (KEY_RESTART) and `mesh` (KEY_WPS_BUTTON) | `dts/ipq5000-ax3000.dts` |
| LEDs | blue/yellow *system* and blue/yellow *internet*; failsafe and upgrade use the yellow system LED | `dts/ipq5000-ax3000.dts` |
| RAM 256 MB, flash 128 MB, CPU 1 GHz dual Cortex-A53, 12 V supply, 4 antennas | *from the brief, not referenced in the tree* | — |

## 2. Verification log

| # | Question | Result |
| --- | --- | --- |
| 1 | Does the primary repository support the router? | Yes: Redmi AX3000 / Xiaomi CR880x (**M81 and M79**) and CR881x are listed. Upstream README status for both CR880x versions: boot, switch and CPU Ethernet work, **NSS NAT offload does not**, Wi-Fi works without NSS offload (5 GHz needs the country/width/channel note for 160 MHz). |
| 2 | Branch and base | default branch `ipq50xx-mainline-kernel-5.15-openwrt-23.05`; `version` = `r23809-234f1a2efa` (OpenWrt 23.05.3 base), Linux 5.15. The upstream CI release tag `ci-ipq50xx-mainline-kernel-5.15-openwrt-23.05-20240724-153345-UTC` points at the same commit as the branch head, committed 2024-07-24. |
| 3 | Target / subtarget | `target/linux/ipq50xx` with subtargets `arm` (32-bit, `cortex-a7`, `neon-vfpv4`) and `aarch64` (`cortex-a53`). Upstream's CI and its release file name use `arm`. |
| 4 | Device profile name | `redmi_ax3000` (`define Device/redmi_ax3000`, `TARGET_DEVICES += redmi_ax3000`), alternate names *Xiaomi CR880x (M81 version)* and *(M79 version)*. There is **no** `xiaomi_cr8808` profile. |
| 5 | Images | `IMAGES := nand-factory.ubi` — exactly one image: `openwrt-ipq50xx-arm-redmi_ax3000-squashfs-nand-factory.ubi`. No `sysupgrade.bin`. |
| 6 | In-system upgrade | `base-files/lib/upgrade/platform.sh` routes `redmi,ax3000` (and `xiaomi,cr881x`) to `mi_dualboot.sh`, which accepts only a UBI file (type check with `identify`). |
| 7 | Wi-Fi packages | device packages `ath11k-firmware-ipq5018 ath11k-firmware-qcn6122 ipq-wifi-redmi_ax3000`; target default packages `kmod-ath11k kmod-ath11k-ahb kmod-ath11k-pci wpad-basic-wolfssl kmod-qca-nss-dp swconfig uboot-envtools kmod-gpio-button-hotplug`. All of them resolve to `=y` in the real `make defconfig` result. |
| 8 | Official OpenWrt | `openwrt/openwrt` `main` has `target/linux/qualcommax/image/ipq50xx.mk` with other devices (for example `xiaomi_ax6000`, `xiaomi_redmi-ax5400`, `cmcc_rax3000q`) but **no** `redmi_ax3000` / CR880x profile, so it cannot build this router. |
| 9 | LuCI and feeds | the tree pins its four feeds by commit (`feeds.conf.default`); this project fetches the *same commits* from the GitHub mirrors. LuCI at the pinned commit is JavaScript/ucode based, `luci` = `luci-light` + `luci-app-opkg`, **no TLS dependency**. |
| 10 | Argon theme | `luci-theme-argon` **v2.3.2** (`3e58e9f…`) + `luci-app-argon-config` at `f539d96…` (JavaScript version, last functional commit before 2025). Argon 3.x merges the settings page into the theme, depends on `wget-ssl`/newer LuCI and conflicts with the standalone config app, so it is not used. Argon 2.x ships Lua templates; `luci.mk` adds `luci-lua-runtime` automatically (it is in the resolved config). |
| 11 | `make defconfig` | executed for M81 and M79 on the pinned tree with the real feeds: 40 post-config checks pass for each revision (device selected, all 16 listed packages built in, the 7 excluded ones and 9 further HTTPS-server components absent, build-hygiene options survive). `.config.example` is the diff of that result. |
| 12 | First-boot script | run with BusyBox `ash` and the real `uci` in a chroot that mimics the state at boot, in ten scenarios (both radios present, radios appearing one after another, second radio arriving only after the wait window, marker present, anonymous `wifi-iface` sections, minimal config files, run twice, revision consistent / mismatched / unreadable factory data). |
| 13 | Compilation, flashing | **not performed** by the author of this project. |

## 3. Board revisions M81 and M79

The tree does not contain two images or two device profiles. It contains one profile that adapts at run time:

* `base-files/etc/hotplug.d/firmware/10-ath11k-board_id` answers the kernel's request for
  `ath11k/IPQ5018/hw1.0/board_id-ahb-c000000.wifi` (the **2.4 GHz on-chip radio**) by reading the vendor factory string
  `wl_pa_type=` from `/dev/mtdblock15` (read-only):

  | `wl_pa_type` | ath11k board id | Revision |
  | --- | --- | --- |
  | `epa` | `0x24` | M81 |
  | `ipa`, anything else, or unreadable | `0x10` | M79 |

* `dts/ipq5000-ax3000.dts` documents the same ids (`// M79: 0x10`, `// M81: 0x24`; the DTS default is 0x24).
* The 5 GHz radio uses a fixed `qcom,board_id = <0x60>` for both revisions.
* `ipq-wifi-redmi_ax3000` ships the board data files for both radios.

What this project does with that:

* `configs/M81` and `configs/M79` are separate profiles with their own `board.env` (expected `wl_pa_type` and board id).
  `configure.sh` runs `validate.sh --source … --revision <REV>` first, which **stops the build** unless the tree still
  contains the expected mapping, the DTS documents the id and the image recipe lists the variant. A tree that drops M79
  therefore cannot silently produce an "M79" image.
* The image carries `/etc/xiaomi-cr8808-build-info` (revision, expected `wl_pa_type`, board id, source commit). At first boot the
  script compares it with the hardware and writes one line to the kernel log (*LuCI → Status → Kernel Log*, search `custom-defaults`).
  This is informational: the Wi-Fi board data follows the hardware, so a mislabelled image still behaves correctly.
* The FEM part numbers from the brief (RTC66266 for M81, MDX7223 for M79, RTC66568 for 5 GHz) appear **nowhere** in the tree; the
  code keys on `wl_pa_type`. They are kept in `board.env` and the manifest as documentation. Whether `epa` really means the RTC66266
  front-end and `ipa` the MDX7223 board is *unverified*.
* **Upstream fallback:** if the string cannot be read, the tree silently uses the M79 id (`0x10`). On an M81 board that would load the
  wrong 2.4 GHz board data. If 2.4 GHz range or power looks wrong on an M81, check the kernel log line described above.
* Neither revision was tested on hardware by this project; the "supported" status is upstream's own claim (README table).

## 4. Wi-Fi hardware and firmware names

* 2.4 GHz: on-chip IPQ5018 radio, driver `ath11k_ahb`, firmware `ath11k-firmware-ipq5018`, calibration extracted from `0:ART` at offset `0x1000`
  (`0x20000` bytes) into `ath11k/IPQ5018/hw1.0/caldata.bin`.
* 5 GHz: the brief says QCN6102 and the device-tree comments say `// QCN6102` as well, but the tree loads the **`qcn6122`** firmware set
  (`m3_firmware = "qcn6122/m3_fw.mdt"`, package `ath11k-firmware-qcn6122`) with calibration from `0:ART` offset `0x26800` into
  `ath11k/qcn6122/hw1.0/caldata_1.bin`. The two names are not interchangeable and this project keeps exactly what the tree uses.
* `kmod-ath11k-pci` is in the target's default package list, so it is included whether or not the 5 GHz path needs it.
* `wireless-regdb` supplies the regulatory data used for country code `PA` (see [WIFI.md](WIFI.md)).

## 5. Flash, partitions and what touches them

Partition table: provided by the stock U-Boot on the kernel command line (`MTD_CMDLINE_PARTS`), not by the device tree.
Only these facts are visible in the tree and the upstream README:

* `rootfs` = `mtd18`, `rootfs_1` = `mtd19` (the vendor-shell flashing procedure aborts unless that is true).
* `/dev/mtdblock15` is read for the `wl_pa_type` string.
* `0:ART` is found **by name** and read by `caldata_extract`; the name `bdata` and the numbers `mtd17` / `mtd20` (from the brief) are not
  referenced anywhere. The OpenWrt overlay is a UBI volume inside the active `rootfs`/`rootfs_1` slot, not a separate partition.

What writes to flash:

| Actor | Writes |
| --- | --- |
| This project's scripts and workflows | nothing (enforced by `validate.sh`: no flashing or erasing command anywhere) |
| The firmware at run time | the UBI overlay of the active slot (normal OpenWrt behaviour) |
| `sysupgrade` / LuCI "Flash image" (`mi_dualboot_do_upgrade`) | `ubiformat` of the **inactive** slot (`rootfs` or `rootfs_1`) only, plus five U-Boot variables: `flag_try_sys1_failed`, `flag_try_sys2_failed`, `flag_last_success`, `flag_ota_reboot`, `flag_boot_success` |
| `/etc/init.d/uboot_env` (START=99) after the first boot of a new slot | `flag_last_success`, `flag_ota_reboot`, `flag_boot_success` |
| First installation (upstream README) | the chosen slot via `ubiformat` / U-Boot `flash`, and the same flags with `saveenv` / `nvram commit` |

The upgrade flow switches slots with those flags: it flashes the other slot, clears the failed flags, sets `flag_ota_reboot=1`, and U-Boot tries
the new slot once; if it does not come up, U-Boot falls back to `flag_last_success` (comments in `mi_dualboot.sh`). The previous system stays
intact in the other slot until the next upgrade overwrites it.

## 6. Items from the brief that cannot be confirmed from software

FEM part numbers; RAM/flash sizes, CPU clock; `mtd0–mtd10` bootloader partition names; `mtd17 = bdata`; `mtd20 = overlay`; the
meaning of the *Mesh* button in the vendor firmware; whether the CR8806/CR8809 behave identically (the tree treats the CR880x family as one device).

## 7. Known limitations

* No NSS hardware offload: routing/NAT throughput is CPU-bound (bridged AP traffic is not affected).
* Wi-Fi is "working with caveats" upstream; 160 MHz needs a DFS channel and a radar-detection wait (the default 5 GHz setup — channel 36, 40 MHz — is not DFS).
* Base system is OpenWrt 23.05.3 of March 2024 plus upstream's patches; it receives no further upstream security fixes.
* Only the `arm` subtarget is built; `aarch64` exists in the tree but is not what upstream releases.

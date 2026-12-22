# Troubleshooting

## Router access

| Problem | Cause / fix |
| --- | --- |
| `http://192.168.1.20` does not open | PC not in `192.168.1.0/24`: set `192.168.1.10/255.255.255.0` (DHCP is off). Use a LAN port, not WAN. |
| `ping 192.168.1.20` fails but the page opens | by design — the LAN zone accepts TCP 80 only; ICMP is rejected. To allow ping add a rule in *Network → Firewall → Traffic Rules* (protocol ICMP, echo-request, source `lan`, destination device, accept). |
| `https://192.168.1.20` refused | by design — no HTTPS server exists in the image. |
| `ssh` refused | by design — `dropbear` is disabled; see [RECOVERY.md](RECOVERY.md) §4 and §6. |
| Wi-Fi clients connect but get no address | by design — DHCP is off: set a static address, or provide a DHCP server on the LAN. |
| Router cannot resolve names / sync time | the router has no DNS service of its own; it uses DNS servers learned on WAN. Set **Use gateway** and **Use custom DNS servers** on the LAN interface if it is connected only via a LAN port. |
| Defaults were overwritten after an upgrade | you upgraded with *Keep settings* unchecked — expected. With *Keep settings* checked the script skips itself. |
| Defaults did **not** come back after *Keep settings* | expected: the marker `/etc/custom-defaults.applied` travels in the backup. Do a factory reset (hold reset ≥ 5 s) to re-apply them. |

## Wi-Fi

See [WIFI.md](WIFI.md) §8. Quick checks: *Status → Kernel Log* (`custom-defaults`, `ath11k`), *Network → Wireless* (radios enabled?), *Status → Firewall*.

## Flashing and upgrades

| Problem | Cause / fix |
| --- | --- |
| LuCI says *Unsupported file type … Please use ubi file* | only the UBI image is accepted: use `…-sysupgrade.ubi` (or `…-factory.ubi`), not a `.bin`. |
| *Unable to determine UBIPART* | the router did not boot from `rootfs` / `rootfs_1` (for example a RAM boot). Flash with method A/B of [INSTALLATION.md](INSTALLATION.md). |
| *Fail to read U-Boot env* | `fw_printenv` cannot read the environment; do not force the upgrade — use UART/U-Boot. |
| New image not booting | wait for the automatic fallback, see [RECOVERY.md](RECOVERY.md) §2. |

## Build / CI

| Problem | Cause / fix |
| --- | --- |
| `validate.sh --source` fails: device profile / board id | the checked-out upstream tree is not the verified one (source override?). Use the pinned commit, or re-verify and update `configs/common/source.env`. |
| `validate.sh --post-config`: *selected package is built in: …* fails | the package name is not in the feeds at the pinned commits, or a dependency conflict removed it. Compare with `logs/<REV>/defconfig.log` and `.config.example`. |
| `feeds update` fails | transient GitHub error: re-run. The commits are pinned and mirrored; `validate.sh --remote` tells whether they are still fetchable. |
| *No space left on device* | the runner ran out of disk: use a larger runner (`BUILD_RUNNER` variable) or build locally with ≥ 30 GB free. |
| Job stops at 350 minutes | use a larger runner, or run `make download`/compile locally and keep the `dl` cache. |
| `python3-distutils` not found | Ubuntu 24.04 has no such package; `python3-setuptools` is enough. |
| Package download 404 | an upstream source tarball disappeared; check `logs/<REV>/download.log`, re-run (cache) or add a mirror to the OpenWrt tree through a patch. |
| `package-release.sh`: *does not start with the UBI magic* | the build produced something else: look at `build.log` and the file list printed just before the error. |

## Validation script

`./scripts/validate.sh --static` prints `[FAIL]` lines naming the check. Typical ones: a missing documentation file, a changed default in `99-custom-defaults`
(the checks pin the required values), shellcheck errors, or YAML structure changes in a workflow.

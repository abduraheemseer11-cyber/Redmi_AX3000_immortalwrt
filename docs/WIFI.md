# Wi-Fi

## 1. Defaults

| | 2.4 GHz | 5 GHz |
| --- | --- | --- |
| SSID | `AbduRaheem_2G` | `AbduRaheem_5G` |
| Encryption | none (open) | none (open) |
| Visible | yes (`hidden 0`) | yes (`hidden 0`) |
| Channel | 6 | 36 |
| Width | 20 MHz (`HE20`) | 40 MHz (`HE40`) |
| Country | `PA` | `PA` |
| Transmit power | no `txpower` option = maximum allowed | no `txpower` option = maximum allowed |
| Network | `lan` (bridged, AP mode) | `lan` (bridged, AP mode) |

The values live at the top of [`files/etc/uci-defaults/99-custom-defaults`](../files/etc/uci-defaults/99-custom-defaults) (`WIFI_*` variables).

## 2. How the radios are found

OpenWrt creates `/etc/config/wireless` when the Wi-Fi driver registers its radios, and `ath11k` does that asynchronously after the modules load. The first-boot script therefore:

1. runs `wifi config` and looks at every `wifi-device`; the **band** is taken from the `band` option (fallback: `hwmode`, then the channel number) so it does not matter
   which of `radio0` / `radio1` is which;
2. configures the 2.4 GHz and 5 GHz radio and every `wifi-iface` bound to them (creating one if none exists);
3. repeats every 2 seconds for up to 30 s until both bands were handled; if one is still missing it continues in the background for up to 5 minutes and then runs `wifi reload`.

Progress lines are written to the kernel log: *LuCI → Status → Kernel Log*, search `custom-defaults`.

## 3. "Maximum power"

netifd's `txpower` option takes dBm, so a literal `max` is not valid. Removing the option lets the driver use the highest level that both the regulatory domain (`PA`
in `wireless-regdb`) and the board data permit. Look at the result in *LuCI → Network → Wireless* (Tx-Power) or, over UART/failsafe, with `iwinfo`/`iw`. This project does not claim a
specific figure; it is whatever the regulatory database and calibration allow.

## 4. Country code and channels

`PA` (Panama) is applied to both radios. Which channels and powers are legal comes from the `wireless-regdb` package of the pinned feed — check the channel list offered by LuCI before
changing channels. Channel 36 is not a DFS channel, so the 5 GHz network starts immediately; DFS channels (52–64, 100–144) add a radar-detection wait of about a minute
(upstream's note for 160 MHz: set country, `htmode='HE160'` and a suitable channel, and wait).

## 5. The networks are open — protect them

Open Wi-Fi means no encryption and no access control, and the router's web interface (HTTP, empty root password until you set one) is reachable from it. Do at least one of:

* *System → Administration → Router Password* — set a root password;
* *Network → Wireless → Edit → Wireless Security* — WPA2-PSK / WPA3-SAE (`wpad-basic-wolfssl` supports both);
* to make this the default in your own builds, change `encryption`, add a `key` in `wifi_set_iface()` and rebuild.

## 6. Changing defaults

Edit the variables (`WIFI_2G_SSID`, `WIFI_5G_CHANNEL`, `WIFI_COUNTRY`, …) and rebuild; or change them at run time in LuCI (a later *sysupgrade* with *Keep settings* preserves your changes).

## 7. Revision-specific note (M81 / M79)

The 2.4 GHz radio's board data depends on the hardware revision and is chosen automatically at boot (see [HARDWARE.md](HARDWARE.md) §3). If the 2.4 GHz range or power is
unexpectedly low on an M81, check the kernel log for the `revision check` line — upstream falls back to the M79 data when the factory string cannot be read.

## 8. If a radio is missing

* *Status → Kernel Log*: look for `ath11k` firmware or board-data errors, and for the `custom-defaults` lines.
* `ath11k-firmware-ipq5018`, `ath11k-firmware-qcn6122` and `ipq-wifi-redmi_ax3000` must all be in the image (`scripts/validate.sh --post-config` checks this at build time).
* Reboot once; if only one radio appears, the background retry may have configured it late — look for `Wi-Fi:` in the kernel log.

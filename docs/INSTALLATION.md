# Installation and first access

> **Risk.** Flashing can leave a router unusable. These images were not tested on hardware by the author of this project.
> Read [RECOVERY.md](RECOVERY.md) first and keep the vendor firmware and a UART adapter at hand.
> The three methods below are taken from the upstream README (`hzyitc/openwrt-redmi-ax3000`); nothing here invents a vendor exploit.

## 1. What you need

* The image of your build: `OpenWrt-Xiaomi-AX3000-CR8808-<M81|M79>-factory.ubi` (or `-sysupgrade.ubi`, the same bytes) and its `.sha256`.
* A PC with an Ethernet port and a cable. For method A also a 3.3 V UART adapter and a TFTP server.
* The vendor firmware for your model (upstream README lists the download links, for example the CR8808 image `miwifi_cr8808_firmware_9d216_6.2.11.bin`).

Verify the download before using it:

```bash
sha256sum -c OpenWrt-Xiaomi-AX3000-CR8808-M81-factory.ubi.sha256      # Linux
shasum -a 256 -c OpenWrt-Xiaomi-AX3000-CR8808-M81-factory.ubi.sha256  # macOS
```

```powershell
Get-FileHash .\OpenWrt-Xiaomi-AX3000-CR8808-M81-factory.ubi -Algorithm SHA256   # Windows
```

## 2. Which revision do I have? (optional)

One image serves both revisions, so you do not have to choose. To label your unit, run on the vendor shell:

```sh
strings /dev/mtdblock15 | grep wl_pa_type=
```

`wl_pa_type=epa` → M81, anything else → M79 (the rule the firmware itself uses, see [HARDWARE.md](HARDWARE.md)).
After installing, *LuCI → Status → Kernel Log*, search `custom-defaults`, shows whether the image label and the hardware agree.

## 3. Back up the flash (read-only) — do not skip

On the vendor shell (BusyBox), this copies every small partition to RAM. `0:ART` (Wi-Fi calibration) and `bdata` (factory data:
serial, MAC addresses) are the ones you can never regenerate. The loop only reads.

```sh
mkdir -p /tmp/mtd-backup
tail -n +2 /proc/mtd | while read -r dev size erase name; do
  n="${dev%:}"; n="${n#mtd}"; label="$(echo "$name" | tr -d '"' | tr ':/ ' '___')"
  case "$label" in rootfs|rootfs_1|overlay) continue ;; esac
  dd if="/dev/mtd${n}" of="/tmp/mtd-backup/mtd${n}-${label}.bin" conv=noerror,sync 2>/dev/null
done
ls -l /tmp/mtd-backup
```

`/tmp` is RAM: copy the folder to your PC right away (`scp`, or `tar` piped through `nc`) before rebooting. Store the files somewhere safe;
the factory data is specific to this unit.

## 4. Method A — U-Boot over UART and TFTP

Needs UART access, which the upstream README obtains with a TFTP recovery of the vendor firmware (`MIWIFIRepairTool`), then
`setenv boot_wait on`, `setenv uart_en 1`, `saveenv` in U-Boot. Follow the upstream README section **"Get UART access"** exactly.

With the image in the TFTP root (PC = `192.168.1.1`), at the U-Boot prompt:

```text
setenv ipaddr 192.168.1.2
setenv serverip 192.168.1.1
tftpboot OpenWrt-Xiaomi-AX3000-CR8808-M81-factory.ubi

flash rootfs_1
setenv flag_try_sys2_failed 0
setenv flag_boot_rootfs 1
setenv flag_last_success 1
saveenv
reset
```

(`flash rootfs_1` installs it as system 2. To install as system 1 use `flash rootfs`, `flag_try_sys1_failed 0`, `flag_boot_rootfs 0`,
`flag_last_success 0`.) The `192.168.1.2` / `192.168.1.1` addresses are U-Boot's temporary ones, not the router's final address.

## 5. Method B — from the vendor shell

Requires a shell on the vendor firmware (UART or any access you already have). Copy the image to `/tmp` (for example `wget` from your PC), then:

```sh
cd /tmp
IMG=OpenWrt-Xiaomi-AX3000-CR8808-M81-factory.ubi

# the procedure is only valid for this partition layout
[ "$(grep '"rootfs"'   /proc/mtd | cut -d: -f1)" = "mtd18" ] || exit 1
[ "$(grep '"rootfs_1"' /proc/mtd | cut -d: -f1)" = "mtd19" ] || exit 1

mtd="$(grep -oE 'ubi.mtd=[a-zA-Z0-9_-]*' /proc/cmdline | cut -d= -f2)"
if [ "$mtd" = "rootfs" ]; then
  ubiformat /dev/mtd19 -f "$IMG"          # flash system 2
  nvram set flag_try_sys2_failed=0
  nvram set flag_boot_rootfs=1
  nvram set flag_last_success=1
  nvram commit
elif [ "$mtd" = "rootfs_1" ]; then
  ubiformat /dev/mtd18 -f "$IMG"          # flash system 1
  nvram set flag_try_sys1_failed=0
  nvram set flag_boot_rootfs=0
  nvram set flag_last_success=0
  nvram commit
else
  echo "cannot determine the running slot"; exit 1
fi
reboot
```

The script writes into the slot you are *not* running from, so the current system survives a failed attempt.

## 6. Method C — the router already runs OpenWrt (this project's firmware or upstream's)

*LuCI → System → Backup / Flash Firmware → Flash image…*, choose the `-sysupgrade.ubi` file. The upstream check accepts only UBI files and only when
the router booted from `rootfs` or `rootfs_1`.

* **Keep settings unchecked** → fresh overlay: the project defaults (192.168.1.20, SSIDs, lockdown) are applied again.
* **Keep settings checked** → your settings are restored and the defaults script skips itself.

With a shell (failsafe or UART): `sysupgrade -n /tmp/OpenWrt-Xiaomi-AX3000-CR8808-M81-sysupgrade.ubi`.

## 7. First access — DHCP is off, so give your PC a static address

The router no longer hands out addresses and it answers only on **192.168.1.20**. Connect the PC to one of the **LAN** ports (not WAN),
or to the open Wi-Fi `AbduRaheem_2G` / `AbduRaheem_5G`, and set the PC's address by hand:

| Setting | Value |
| --- | --- |
| IP address | `192.168.1.10` |
| Subnet mask | `255.255.255.0` |
| Gateway / DNS | leave empty |

**Windows 10/11** — *Settings → Network & Internet → Ethernet (or Wi-Fi) → IP assignment → Edit → Manual → IPv4 on*, or in an administrator PowerShell/CMD
(adapter name from `netsh interface show interface`):

```bat
netsh interface ip set address name="Ethernet" static 192.168.1.10 255.255.255.0
netsh interface ip set address name="Ethernet" dhcp
```

(the second line returns the adapter to DHCP when you are done).

**macOS** — *System Settings → Network → Ethernet → Details → TCP/IP → Configure IPv4: Manually*, or:

```bash
networksetup -setmanual "Ethernet" 192.168.1.10 255.255.255.0
networksetup -setdhcp "Ethernet"
```

**Linux**

```bash
sudo ip addr add 192.168.1.10/24 dev eth0     # temporary, until reboot or: sudo ip addr del 192.168.1.10/24 dev eth0
# NetworkManager alternative:
nmcli connection modify "Wired connection 1" ipv4.method manual ipv4.addresses 192.168.1.10/24
nmcli connection up "Wired connection 1"
```

**Phone/tablet on the open Wi-Fi** — Wi-Fi settings → the network → *IP settings: Static* → address `192.168.1.11`, prefix 24, gateway/DNS empty.
If your LAN already has a DHCP server (for example a MikroTik) the clients simply receive addresses from it.

Then browse to **http://192.168.1.20** (plain HTTP — there is no HTTPS). Log in as `root` with an **empty password**.

## 8. Right after the first login

1. *System → Administration → Router Password*: set a root password now (the Wi-Fi is open).
2. Optional: *Network → Wireless*: add WPA2/WPA3 to the SSIDs.
3. If the router must reach the Internet itself (NTP, package downloads) while connected only through a LAN port: *Network → Interfaces → LAN → Edit → Advanced/General*
   set **Use gateway** and **Use custom DNS servers** (for example your MikroTik).
4. Check *Status → Kernel Log* for `custom-defaults` lines (radios configured, revision check) and *Status → Firewall* for the rules.

## 9. Verify that only port 80 answers

From the PC (after step 7):

```bash
curl -sS -o /dev/null -w "HTTP %{http_code}\n" http://192.168.1.20/          # expect: HTTP 200 (or 403/redirect to /cgi-bin/luci)
curl -sS --max-time 5 https://192.168.1.20/ ; echo "exit=$?"                   # expect: connection refused / failed (exit 7 or 35)
nmap -Pn -sT -p 22,23,53,80,443,8080 192.168.1.20                              # expect: only 80/tcp open, the rest closed
sudo nmap -Pn -sU -p 53,67,68,547 192.168.1.20                                 # expect: closed (ICMP port unreachable) or open|filtered, never open
ping -c 2 192.168.1.20                                                         # fails by design: the LAN zone accepts TCP 80 only
```

Ports show as *closed* (not filtered) on the LAN side because the LAN zone **rejects**; from the WAN side everything is silently dropped.

## 10. Going back to DHCP on the PC

Undo step 7 (Windows `netsh … dhcp`, macOS `networksetup -setdhcp`, Linux `ip addr del …`) once you are done with the router.

# Recovery

> None of the procedures below were tested on hardware by the author of this project. They combine this firmware's behaviour,
> generic OpenWrt mechanisms and the upstream README of `hzyitc/openwrt-redmi-ax3000`. A UART adapter makes every one of them safer.

## 1. Which situation are you in?

| Symptom | Go to |
| --- | --- |
| New image does not boot after an upgrade | §2 (automatic rollback) |
| Router runs but `http://192.168.1.20` is unreachable | §3 (PC settings) then §4 (failsafe) |
| Forgot the password / broke a setting | §5 (factory reset) |
| Need SSH or DHCP again | §6 |
| Nothing boots, even the other slot | §7 (vendor recovery) |
| Wi-Fi calibration or factory data damaged | §8 |

## 2. Dual-slot design and automatic rollback

The flash holds two systems, `rootfs` (system 1) and `rootfs_1` (system 2). An upgrade (LuCI or `sysupgrade`) writes **only the other slot**,
clears the failed flags, sets `flag_ota_reboot=1` and reboots. U-Boot tries the new slot once; if it does not come up, U-Boot returns to
`flag_last_success`, which still points at the old slot. After a good boot `/etc/init.d/uboot_env` records the new slot as successful.
So a failed upgrade normally ends with the previous system booting again — wait a few minutes before intervening.

## 3. Cannot reach 192.168.1.20

* Use a **LAN** port, not WAN, and give the PC `192.168.1.10/255.255.255.0` (DHCP is off — see [INSTALLATION.md](INSTALLATION.md) §7).
* Ping is rejected by design; test with a browser or `curl http://192.168.1.20/`.
* Only port 80 answers: `https://…`, SSH and DNS will fail by design.
* Wi-Fi: join `AbduRaheem_2G` / `AbduRaheem_5G`, set the static address on the phone/PC as well.

## 4. Failsafe mode (network and console access without the saved configuration)

Failsafe starts OpenWrt with default settings and a password-less root shell. `dropbear` is installed in this firmware for exactly this purpose:
OpenWrt's preinit hook `99_10_failsafe_dropbear` starts it in failsafe mode only, so port 22 stays closed during normal operation.

1. Power-cycle the router. In the first seconds of boot OpenWrt prints *"Please press button now to enter failsafe"* on the serial console; press (or hold) the
   **reset** button during that window. The device tree assigns the failsafe LED to the yellow *system* LED.
2. Set the PC to `192.168.1.2/255.255.255.0` and use a LAN port. Failsafe uses OpenWrt's preinit address, which is **192.168.1.1** on stock OpenWrt
   (not the 192.168.1.20 configured by this firmware); the serial console shows the details.
3. `ssh root@192.168.1.1` (no password in failsafe; the host key is generated on the fly).
4. Inside the failsafe shell:

```sh
mount_root                 # mounts the overlay so /etc/config becomes visible and editable
vi /etc/config/network     # fix what is wrong, or ...
firstboot -y && reboot -f  # ... wipe the overlay: the project defaults come back at the next boot
```

## 5. Factory reset from a running system

* Hold the **reset** button for **5 seconds or more** and release (OpenWrt's `/etc/rc.button/reset` handler runs `jffs2reset -y && reboot`); or
  *LuCI → System → Backup / Flash Firmware → Perform reset*.
* A short press (< 1 s) only reboots.
* After the reset the overlay is empty, so `99-custom-defaults` runs again: LAN 192.168.1.20, open SSIDs, port-80-only firewall, empty root password.

## 6. Re-enabling services (only when you need them)

* **SSH:** *LuCI → System → Startup* → `dropbear` → *Enable*, then *Start*. Port 22 is then reachable from the LAN **only if you also open it in the firewall**
  (*Network → Firewall → Traffic Rules*: accept TCP 22 from `lan`); the default policy rejects it. Disable it again when finished.
* **DHCP server on the LAN:** *Network → Interfaces → LAN → Edit → DHCP Server* (untick *Ignore interface*), *System → Startup*: enable and start `dnsmasq`
  (and `odhcpd` for IPv6), set *Network → DHCP and DNS → Advanced → DNS server port* back to `53` if you also want DNS, and add firewall rules for UDP 67 (and 53).
* **HTTPS** is not available: the image contains no TLS server component by design.

## 7. Vendor recovery (both slots unusable)

Follow the upstream README, "Get UART access": download the vendor firmware for your model from Xiaomi's site and restore it with `MIWIFIRepairTool` (a TFTP recovery:
hold **reset** while powering on until the *system* LED blinks, wait for the flash to finish, power-cycle). That returns the router to the vendor system; then install again
([INSTALLATION.md](INSTALLATION.md)). With UART you can also interrupt U-Boot and flash through TFTP (method A).

## 8. Calibration (`0:ART`) and factory data (`bdata`)

This firmware only **reads** the calibration partition, and nothing here touches `bdata`. If either were ever damaged (for example by other tools), restore it from the backup
you took before the first flash ([INSTALLATION.md](INSTALLATION.md) §3) using the vendor/U-Boot tooling; this project deliberately ships no command that writes those partitions.
Without a backup, the unit's Wi-Fi calibration and factory MAC addresses cannot be regenerated from software.

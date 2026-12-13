# Wi-Fi in 0.7.0-rc.1

Boot **Persistent** from the prepared USB image described in [USB.md](USB.md).
The ISO's Live entry also supports Wi-Fi, but forgets its profile on shutdown.

```sh
cherry-wifi scan
cherry-wifi connect
cherry-wifi status
```

`connect` prompts for SSID and an 8–63 byte WPA2 personal passphrase. Terminal
input is hidden. The command starts connection in the background; `status`
should eventually report `wpa_state=COMPLETED` and an IPv4 address. Check real
connectivity with `wget -O /tmp/check https://example.com/`.

One profile is saved in `/etc/cherry/wifi.conf` with mode `600`, including the
SSID and derived PSK, without a plaintext password comment. The PSK is still a
secret; do not share this file. Persistent mode restores the profile and starts
connection on the next boot. Connecting to another network replaces this profile.
With multiple adapters, specify one: `cherry-wifi connect wlan0`.

The initial frontend supports WPA2 personal, including the WPA2 side of a
WPA2/WPA3 transition network. WPA3-only, enterprise authentication and captive
portal handling are not implemented in the frontend. `wpa_supplicant` and
`wpa_cli` remain available for advanced configuration.

## Hardware and limits

- The supplied target-PC inventory identifies Intel Alder Lake-P CNVi Wi-Fi
  and Realtek RTL8111/8168-family Ethernet. The image contains `iwlwifi`,
  `iwlmvm`, Intel firmware and `r8169`. USB AX201 Bluetooth identification alone
  is not treated as a precise Wi-Fi PCI ID. Bluetooth services are not included.
- Additional upstream PCI/USB drivers cover common Intel, Realtek rtw88/rtw89,
  MediaTek mt76, Qualcomm/Atheros and Broadcom brcmfmac/brcmsmac families.
  This is not a promise that every card, board-specific firmware or vendor-only
  driver is supported. Boot/storage drivers remain built into the kernel.
- Drivers load from hardware aliases after the root filesystem and firmware
  become available. mdev handles hotplug. Network setup runs in the background
  so an unavailable network does not delay the local console.
- **The RC image lacks `wireless-regdb`** because it is absent
  on this builder and downloads are unavailable. Kernel world regulatory
  restrictions remain in force; some channels, especially on 5 GHz, may be
  unavailable. For the first hardware test use a 2.4 GHz WPA2 network on
  channel 1–11 if the normal network is not found. Do not disable regulatory
  checking to work around this. A build with `regulatory.db` and its signature
  supports `cherry-wifi country XX` for the actual country of operation.
- The earlier Intel GPU firmware warning is outside this network change.
  The image still needs testing on the user's physical laptop and USB stick.

If no adapter or connection appears:

```sh
iw dev
rfkill list
rfkill unblock wifi          # clears software blocking; hardware switch may remain
busybox dmesg | grep -Ei 'iwl|firmware|wlan|cfg80211'
cat /run/network.log
cat /run/wpa-wlan0.log /run/dhcp-wlan0.log
```

Use the actual interface name from `iw dev` in log paths. After a reboot, report
`cherry-status`, `cherry-wifi status`, and whether the profile connected without
entering credentials again. Diagnostic logs may contain SSIDs/MAC addresses;
remove those if needed, and never include `/etc/cherry/wifi.conf`.

## Build inputs

The current bootstrap imports host `wpa_supplicant`, `wpa_cli`, `wpa_passphrase`,
`iw`, `rfkill` and `kmod`, along with their validated runtime library closure.
It does not install the host distribution's package manager or init system.
This is an explicit interim build dependency, not a pinned binary repository
or a hermetic source build. Changing these inputs reassembles the image without
compiling the GNU package set again unless its existing cache rules require it.

Install these tools and network firmware on the build host before `make build`.
`FIRMWARE_DIR` defaults to `/usr/lib/firmware`; `NETWORK_LICENSE_DIR` defaults to
`/usr/share/licenses`. Firmware symlinks are dereferenced, compressed blobs are
supported by the kernel, and redistribution notices are copied. On Debian/Ubuntu
the installer also collects package copyright files from `/usr/share/doc`.
`wireless-regdb` supplies `regulatory.db` and `regulatory.db.p7s`.

The image records binary versions, input hashes, firmware/library hashes and
license hashes in `/usr/share/cherry/network-inputs.txt`. The local bootstrap
uses wpa_supplicant 2.12, iw 6.17, kmod 34.2 and linux-firmware 20260916.
For repeatable release builds these inputs still need a pinned build bundle.

`make smoke-wifi` tests two emulated radios with WPA2, DHCP, DNS and HTTPS in
separate guest network namespaces, then reboots the same persistent USB and
reconnects without entering credentials. It checks clean ext4 shutdown after
both boots. This exercises the software path, not the physical Intel radio.

# Changelog

## 0.7.0-rc.1 (release candidate)

- Run a terminal workspace with Git, SSH, Vim, nano and UTF-8. The distributed
  developer image includes C, C++, Python, CMake, Ninja, GDB and strace.
- Install to a blank disk using GRUB and update installed systems with signed
  ISO files, two boot slots and rollback. See [INSTALL.md](INSTALL.md).
- Add BusyBox runit supervision, time synchronization, log rotation, zram,
  timezone and keyboard configuration, and diagnostics.
- Provide a compressed USB image with an ext4 persistence partition. Check
  BIOS and UEFI boots using the same writable copy and a regular user.
- Test the console after it responds to input, including on slow QEMU boots.

## 0.7.0-dev.2 (development)

- Restore private permissions on `/root` after applying the overlay and
  when booting older persistent data. Add `/var/lock` backed by `/run/lock`.
- Restart BusyBox runsvdir after a crash while keeping active services alive.
- Build libbz2 from source and enable POSIX ACLs and xattrs in GNU Tar.
- Install the running kernel's exported API headers in development builds.
  Add `make check-native` and a separate experimental [cross build](TOOLCHAIN.md).
- Modular Wi-Fi stack and common PCI/USB network drivers, firmware, alias-based
  loading, and wpa_supplicant with a `cherry-wifi` WPA2 frontend.
- Saved private network profile, background DHCP and reconnection; network setup
  no longer delays the local console.
- WPA2/DHCP/DNS/HTTPS and persistent reconnection test on one emulated USB.
- Bootstrap uses recorded host binaries/firmware. Local artifact lacks
  wireless-regdb; channel restrictions and hardware acceptance remain open.

## 0.7.0-dev.1 (unreleased)

- Fix persistence on the boot USB: mount ISO9660 through an automatically
  released read-only loop device, allowing an ext4 partition on the same disk.
- Reject ambiguous persistence labels/UUIDs and bound discovery subprocess time.
- Add raw USB image creation with a prepared persistence partition and refusal
  to overwrite existing files/devices. See [USB.md](USB.md).
- Add same-USB regression tests, read-only ext4 checks, and raw USB firmware boot
  tests. Wi-Fi and physical-PC acceptance are still outstanding.

## 0.6.5

Changes since **0.6.1** (`53a8d6d91`). See [release notes](RELEASE_NOTES.md)
for details, compatibility changes and validation coverage.

- UEFI framebuffer configuration and Live/Persistent/Rescue/Debug boot menu.
- Safe PID-1 guards, early-boot emergency shell, bounded hooks and race-free
  shutdown signal handling.
- RAM-resident shutdown helper releases OverlayFS and persistence before reboot.
- Persistence device wait, directory validation, mount-failure fallback and
  prominent runtime persistence status.
- Local getty/root autologin, optional password login, vi, cherry-help/status;
  locked shadow entries are rejected normally instead of producing a crypt error.
- OpenSSL-verified BusyBox HTTPS with unverified fallback disabled; explicit
  host OpenSSL/CA bootstrap inputs and the BusyBox IP verification correction.
- Target-first library resolution; existing target libraries/symlinks preserved.
- Separate package/configuration caches, environment fingerprints, normalized
  paths, build locks, staged outputs and locally compiled Limine host utility.
- Persistent DHCP client, network-independent base applets, defaults-before-overlay.
- Experimental chepm requires trusted SHA256, stages archives, rejects conflicts
  and unsupported entries, and publishes manifests only after installation.
- Unit/regression, persistence/shutdown, local TLS and BIOS/UEFI ISO tests; CI.

The userspace still depends on the host libc/toolchain. General hardware support,
Secure Boot, signed package repositories and reproducible builds remain future
work. A release number does not imply these features are supported.

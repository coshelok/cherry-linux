# Cherry Linux 0.7.0-rc.1

This x86-64 release candidate adds a persistent USB workspace, WPA2
networking and installation on a blank disk. Hardware testing is pending.
Back up important data before testing.

## Choose an image

| Download | Use |
| --- | --- |
| `cherrylinux-v0.7.0-rc.1.iso` | Boot a VM, try Live mode or install on a dedicated blank disk of at least 4 GiB. |
| `cherrylinux-v0.7.0-rc.1-persistent.img.gz` | Decompress and write the whole image to a USB drive of at least 2 GiB. This erases the drive. Select **Persistent** at boot. |
| `SHA256SUMS` | Verify both downloads with `sha256sum -c SHA256SUMS --ignore-missing`. Check for an OK line for each file you downloaded. |

Both images include the developer tools. **Live** keeps changes in RAM.
In **Persistent** mode, check that `cherry-status` reports active persistence
before saving work. The Live console opens as root. Use `su - cherry` for
ordinary work. No SSH server starts by default.

## Changes since 0.6.5

- Fixed the boot-medium conflict that could silently leave a USB session
  without writable storage. Ambiguous labels are rejected.
- Added `cherry-wifi`, firmware, modular network drivers and reconnection
  after a persistent reboot. Network startup runs in the background.
- Added Git, SSH, Vim, nano, UTF-8, manual pages, time synchronization,
  zram and service supervision. PID 1 restarts the manager if it exits.
- Added GCC, G++, Python, CMake, Ninja, GDB and strace in the development
  profile. GNU Tar preserves ACLs and extended attributes when requested.
- Added a GRUB installer, two system slots, signed ISO updates and rollback
  for installed systems. A previous Live USB is not upgraded in place.

## Local test results

All 27 build and regression tests passed. Across 41 QEMU boots we verified
BIOS and UEFI startup, USB persistence, emulated WPA2 reconnection, a fresh
installation, an update from dev.2 using a temporary signing key, rollback
and data recovery after a forced stop following `sync`.

## Known limitations

Physical Wi-Fi, persistence, graphics and suspend still need hardware
validation. The Wi-Fi frontend saves one WPA2 personal profile. The image
lacks wireless-regdb, which can restrict available channels. Secure Boot
is unsupported. Builds still import host tools, libraries and firmware.
The installed updater needs an administrator-provisioned public key and
a detached signature. The download checksums do not serve as signatures.

See the [USB guide](USB.md), [Wi-Fi guide](WIFI.md),
[installation and rollback instructions](INSTALL.md) and
[test results](DEVELOPMENT.md).

---

# Cherry Linux 0.6.5

Changes since **0.6.1**: live usability, boot/shutdown fixes and faster rebuilds.

## Known issues

- **Persistence on the boot USB drive is broken with a raw-written ISO.**
  Even a correctly prepared partition can fail with `Device or resource busy`.
  Cherry falls back to RAM: **changes are lost on shutdown**. Persistence on a
  separate device passed QEMU tests; real-hardware persistence is unverified.
  It requires a prepared ext4 filesystem labelled `cherry-persist`, or an
  explicitly selected store. The menu does not create partitions. Check
  `cherry-status` before relying on saved changes.
- **GPU support is incomplete.** Missing Intel firmware
  (`i915/adlp_guc_70.bin`) and `nvidiafb: unknown NV_ARCH` were reported on real
  hardware. A usable console does not imply working GPU acceleration.

## What's new

- **Boot:** UEFI framebuffer support; Live / Persistent / Rescue / Debug menu;
  emergency shells on initialization failure; safe refusal to run init outside
  PID 1.
- **Console:** getty, optional password login with `cherry.login`, `vi`,
  `cherry-help` and `cherry-status`. Fix locked-password handling, home-directory
  ownership and `/etc/hostname` support.
- **Persistence and shutdown:** retry storage discovery, validate overlay
  directories and warn on RAM fallback. Fix shutdown signal handling and close
  OverlayFS and backing storage through a RAM-resident shutdown helper.
- **Networking:** verify HTTPS certificates and hostnames through OpenSSL;
  disable unverified TLS fallback. Keep DHCP running for lease renewal.
- **Builds:** cache packages separately from configuration; version and overlay
  edits no longer recompile packages. Preserve target libraries, stage outputs,
  lock builds, compile the Limine host tool locally and generate ISO SHA256 files.
- **Profiles:** retain essential console/device/power tools without networking;
  remove translations from minimal images.
- **Packages:** validate and stage `chepm` archives, reject unsafe paths, links
  and overwrite conflicts, and roll back copied files on copy failure.

## Compatibility

- Local root autologin remains the default. For `cherry.login`, first set a
  password in a working persistent session and enable persistence on subsequent
  boots. No remote login service is enabled.
- Hooks now have a **30-second timeout**. Overlay configuration takes precedence
  over generated defaults.
- `chepm` now requires a trusted checksum: `chepm -ins NAME ARCHIVE SHA256`.
  Repository downloads require HTTPS. It remains experimental, without upgrades,
  dependency resolution, signatures or automatic recovery after power loss.
- Network-enabled builds require host OpenSSL and a CA bundle. Builds still
  depend on host libraries and are not fully reproducible. Secure Boot is unsupported.

## Validation

16 unit/regression tests passed. QEMU checks cover BIOS/UEFI boot for both image
profiles, separate-device persistence, clean shutdown, login and TLS. The
same-USB persistence failure was also reproduced. Added `make test`, `make smoke`,
`make smoke-iso` and a GitHub Actions workflow; remote CI has not yet been run.

See [CHANGELOG.md](CHANGELOG.md) and [TESTING.md](TESTING.md) for details.

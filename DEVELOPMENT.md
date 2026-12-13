# Cherry Linux 0.7.0-rc.1

This x86-64 candidate is intended for testing on a physical PC. The
remaining acceptance test is to connect to Wi-Fi, save a project as
`cherry`, power off, reboot the same USB drive, confirm reconnection
and reopen the project. See [USB.md](USB.md) and [WIFI.md](WIFI.md).

## Candidate images

The full development build uses `ROOTFS_PROFILE=full ENABLE_NET=1 CHERRY_DEVEL=1`.
The 474 MiB ISO and 476 MiB compressed USB image have these SHA-256 digests.

```text
244bf093557a48f3858a6454f2e1904cac64b694750322e58bb9ee479d43c4e9  cherrylinux-v0.7.0-rc.1.iso
7e6cf895cc05aa8495b79e93f451f9d7b4a5605df779ab2df7d039aa38dd03de  cherrylinux-v0.7.0-rc.1-persistent.img.gz
```

The decompressed USB image is 2 GiB and has SHA-256
`cb9a557fb77369ee105b98bb9563cf43d75a943a2ab3b3ce258f639fafdcafd4`.
The compressed image was decompressed and compared byte for byte with the
original. The ISO boot manifest, kernel, initramfs and SquashFS checksums
verified. The boot metadata and the live system both reported `0.7.0-rc.1`.

## Candidate validation

The local build directory is `build/rc.1/`. The builder passed 27 tests,
shell syntax checks and strict C compiler checks. In the isolated development
root, `make check-native` rebuilt the three static programs and passed the
bzip2 samples, 1,431 GNU Make tests and 10 GNU Tar metadata checks with
4 skips. The full GNU Tar suite on the builder passed 227 tests with
17 skips (`tar-check.log`). A separate source snapshot without the builder's
`build/` or `kernel/` directories also passed all 27 tests.

The following 41 QEMU boots passed with the candidate image or its
predecessor during update testing.

| Log | Boots | Result |
| --- | ---: | --- |
| `system.log` | 16 | Rescue, persistence, invalid storage, TLS, interactive login and shutdown checks passed. |
| `workstation.log` | 1 | The guest reported the expected version. Service recovery, NTP, UTF-8, GNU Tar metadata, C, C++, Python, Git and debugger checks passed. |
| `workspace.log` | 6 | Files, Git state and SSH settings survived cold boots. Live mode stayed isolated. Ambiguous USB labels were rejected. |
| `wifi.log` | 2 | Emulated WPA2, DHCP, DNS, HTTPS and reconnection on the same USB passed. |
| `firmware.log` | 4 | BIOS and UEFI each booted the ISO and the prepared USB in Live mode. |
| `menu-test.log` | 2 | UID 1000 wrote a file to a disposable USB copy via BIOS and read it back via UEFI. Both ext4 checks passed. |
| `installed.log` | 5 | Installed dev.2, applied a signed RC ISO, booted slot B via UEFI and read `0.7.0-rc.1` from the guest. Rollback and recovery after a power cut following `sync` passed. |
| `current-install/test.log` | 5 | Installed the RC on a fresh virtual disk, reapplied the same signed RC, rolled back and recovered saved data after a forced stop following `sync`. |

The signing key was temporary. Physical hardware and remote CI remain
unverified. The local image lacks wireless-regdb. Its Wi-Fi frontend saves
one WPA2 personal profile. See [Wi-Fi support](WIFI.md) for channel limits.

## Previous development builds

The 2026-12-13 dev.2 build includes a terminal workspace, development tools,
USB persistence, Wi-Fi, installation and signed system updates.

### Archived dev.2 artifacts

The dev.2 images and matching SHA256 files are in `build/foundation/`.
The images in `build/workstation/` (December 12), directly under `build/`
and in `build/verified.MCR54C/` are earlier builds with the same version
string. The new build uses
`ROOTFS_PROFILE=full ENABLE_NET=1 CHERRY_DEVEL=1`.

- `cherrylinux-v0.7.0-dev.2.iso` is a 474 MiB Live/Persistent/Rescue/Debug ISO.
- `cherrylinux-v0.7.0-dev.2-persistent.img` is a 2 GiB raw USB image with
  1,573 MiB of ext4 persistence before filesystem overhead.

```text
1d24d9360dccf108f11b2ea7d6ecef8fc1421d1e63e5693cc842b73419c87146  cherrylinux-v0.7.0-dev.2.iso
1529b19e2d428ecff23bc6c6c090aa8f802248051d4062e85f16344ccc1aed04  cherrylinux-v0.7.0-dev.2-persistent.img
```

From the project directory, use `make run BUILD_DIR=build/foundation MEM=2048`.
The default Live menu entry uses RAM. Select Persistent on the prepared USB
to keep changes.

See [USB.md](USB.md) for writing and booting the image, [WIFI.md](WIFI.md)
for Wi-Fi setup and [INSTALL.md](INSTALL.md) for installation on a blank
disk and updating via signed ISO.

## What changed

The December 13 image applies the final directory modes after copying the
overlay. PID 1 enforces mode 0700 on the root-owned `/root` directory at
boot, including on an older writable layer. `/var/lock` points to `/run/lock`.
PID 1 monitors the service manager separately from the interactive shell.
BusyBox runit still controls individual services.

GNU Tar supports POSIX ACLs and extended attributes. The bzip2 commands,
headers and shared library come from bzip2 1.0.8. The development profile
includes the Linux 7.0.10 userspace headers and Perl core modules needed
by GNU Make's test suite.

The [experimental cross compiler](TOOLCHAIN.md) is separate. Kernel header
export from the verified source archive passed. The source check identified
six missing GNU archives and two Glibc patches. DNS resolution of
`ftp.gnu.org` failed in the build environment. The full compiler build
remains unverified. These images use the host GCC and libc.

The full network image includes Git and the OpenSSH client tools. Device
permissions allow regular users to run HTTPS downloads and generate keys.
Only the single-applet `passwd` binary uses setuid for changing passwords.
`chepm -ls` works as a regular user. The Live and Persistent boot modes
report whether the active overlay will survive shutdown.

Network drivers are modules, loaded by kmod from device aliases after the root
filesystem is available; mdev handles hotplug. Boot/storage drivers stay built
in. Wi-Fi uses wpa_supplicant, wpa_cli and BusyBox DHCP. The C runtime init
launches one service setup hook. BusyBox runit supervises the network,
NTP, logging and extra consoles. Network startup runs in the background.
Logs rotate in RAM. The kernel supports zram swap and suspend. The initramfs
includes early i915 firmware for Alder Lake-P.

The full profile adds Bash history, Git completion, Vim, nano, manual
pages and diagnostics. `cherry-service` controls the supervised processes.
`cherry-config` sets the timezone, keyboard, locale and CPU power profile.
`cherry-doctor` reports current storage, service, network and hardware state.
The development profile adds a native C/C++ toolchain, Python, CMake, Ninja,
GDB, strace and image creation tools.

`cherry-wifi connect` saves one private WPA2 personal profile and prompts for
credentials without displaying the password. Persistent mode restores it on
reboot. The image includes Intel CNVi firmware and common PCI/USB Wi-Fi drivers.
Tools and firmware are explicit host bootstrap inputs with versions and hashes;
the GNU package cache avoids recompilation when assembling these changes.

## December 13 validation of dev.2

The builder passed 27 unit and regression checks, shell syntax and strict
C compiler checks. GNU Tar's upstream suite passed 227 tests and skipped
17 (`tar-check.log`). Both image SHA-256 files verified.

The 1,038 Linux API headers in the image build tree matched those exported
from the verified Linux 7.0.10 archive byte for byte (`header-verification.log`).
With the Cherry filesystem mounted read-only, `make check-native` rebuilt
the three static Cherry programs, passed the bzip2 sample tests and ran
1,431 GNU Make tests in 133 categories without failures. The same test built
GNU Tar and passed 10 metadata checks with 4 skips (`native.log`).
These builds used the host kernel through bubblewrap.

The following 36 QEMU boot scenarios passed. Logs are under `build/foundation/`.

| Log | Boots | Evidence |
| --- | ---: | --- |
| `system.log` | 16 | Ten boot and persistence checks, TLS and five login and console checks. An older writable layer with mode 0755 on `/root` was repaired on boot. UID 1000 could no longer read or enter it. |
| `workstation-logs/workstation.log` | 1 | PID 1 restarted a killed `runsvdir`. Syslog kept its PID and supervision resumed after the old NTP supervisor exited. UID 1000 restored an ACL and an xattr from Tar, linked libbz2, checked the kernel API version and used the C, C++ and Python tools. |
| `workspace.log` | 6 | Git and SSH state survived USB reboots. Live isolation, ambiguous labels, explicit UUID and ext4 checks passed. |
| `wifi.log` | 2 | Emulated WPA2, DHCP, DNS, HTTPS and reconnect on the same USB. |
| `firmware.log` | 4 | ISO and raw USB each booted in Live mode through BIOS and UEFI. The test waits for the shell to respond before reading the framebuffer. |
| `menu-test.log` | 2 | Persistent mode selected in Limine. UID 1000 wrote a file under BIOS and read it under UEFI on the same disposable USB copy. Both filesystem checks passed. |
| `installed.log`, `upgrade-test/installed-logs/` | 5 | Installed the December 12 build, applied a signed December 13 ISO, booted slot B via UEFI and rolled back to A. User data survived rollback and an abrupt stop after `sync`. |

## December 12 validation

These results and logs refer to `build/workstation/`.

| Check | Result |
| --- | --- |
| `make test` | 22 tests, strict C compiler checks and shell syntax passed |
| `make smoke-wifi` | WPA2, DHCP, DNS, HTTPS, private profile, rejected short password and reconnect on the same USB passed |
| `tests/usb_persistence.py --workspace` | 6 USB scenarios passed, including Git project, identity, SSH config and key permissions across boots |
| `make smoke` | 10 boot/persistence, TLS verification and 5 console/login scenarios passed |
| ISO and raw USB firmware boot | BIOS and UEFI passed for both artifacts |
| ext4 after Wi-Fi and USB tests | No recovery/orphan flags; read-only e2fsck passed |

These checks covered 28 QEMU boot scenarios. Both image checksums passed.
The artifact directory contains `unit.log`, `system.log`, `workspace.log`,
`wifi.log` and `firmware.log`. Additional interactive checks as UID 1000
covered editing, saving and reading a file in the console (`editor.log`).
Cherry authenticated by key to a separate disposable VM with a pinned host
key, round-tripped a file over SCP, pushed a Git commit and cloned the
remote repository over SSH. Both file comparisons passed (`ssh-client.log`).
On a writable copy of the 2 GiB image, selecting Persistent in Limine under
BIOS allowed `cherry` to create `~/work.txt`. After poweroff, the same user
read it under UEFI. Read-only `e2fsck` passed after both shutdowns. This
check is now in `tests/iso_boot.py --persistent-image`. See `menu-test.log`
and the screenshots in `persistent-menu-logs/`.
The Wi-Fi AP and client used emulated radios in separate namespaces.

Additional local tests of this build used disposable QEMU guests.

- `tests/workstation.py --devel` verified a local NTP peer, restarting the
  network, automatic supervision after terminating ntpd, syslog, zram,
  Moscow time, Russian and US keymaps, UTF-8 filenames and Git manual pages.
  UID 1000 compiled and ran C and C++ programs, built Cherry's three static
  C components, imported Python modules and used GDB and strace
  (`workstation-logs/workstation.log`).
- `tests/installed.py` installed to a blank virtual disk, refused to reformat
  the occupied disk, booted slot A via BIOS and updated to a second compatible
  dev.2 ISO with a disposable signing key. It exercised interrupted staging,
  a mismatched signature, an override under `/usr/bin`, insufficient space,
  the UEFI boot of B and a verified rollback to A. The test confirmed the
  project, account passwords, a sample Wi-Fi profile checksum, a program
  installed in `/usr/local/bin`, Git and SSH across the transition.
  The five boots include forcibly stopping QEMU after `sync`
  and checking the saved file on restart. The test only requires durability
  for the synchronized writes (`installed-logs/`).
- QEMU reported SUSPEND and WAKEUP and a file on tmpfs survived resume.
  The emulated ATA CD-ROM reported `Check power mode failed (err_mask=0x1)`.
  The VM completed the check and shut down cleanly (`sleep.log`).

## Remaining acceptance

- Physical Wi-Fi and persistence on the user's Intel Alder Lake-P CNVi laptop.
  USB AX201 Bluetooth identification is not a precise Wi-Fi PCI ID.
- The local artifact lacks wireless-regdb, which can limit usable channels.
  Firmware and tool imports must become a pinned build bundle before claiming
  reproducible release inputs. See [WIFI.md](WIFI.md).
- CPU power policy, battery events, GPU firmware and suspend need physical tests.
  WPA3-only and enterprise setup, multiple saved networks and Bluetooth remain open.
- The builder lacked tmux and the general bash-completion bundle. The local
  image uses Git and Cherry completion and the bundled tree fallback.
- A complete rebuild of the distribution inside Cherry remains unverified.
  The development profile currently targets the native Arch x86-64 layout.
- Updates apply to installed GRUB systems. An administrator provisions the
  public key. The test key was temporary. A release signing key and a published
  update channel are still outstanding. Remote CI has not been validated.

## Previous storage milestone: 0.7.0-dev.1

The permanent USB regression test first failed against the unmodified 0.6.5
artifacts at `usb-create`. The dev.1 artifacts passed:

| Check | Result |
| --- | --- |
| `make test` | 21 tests plus C compiler and shell syntax checks passed |
| `make smoke-usb` | 6 boots: create, modify, read, Live isolation, ambiguous label, explicit UUID |
| ext4 validation | No journal recovery/orphan flags; read-only `e2fsck` passed after every USB test |
| `python3 tests/smoke.py` | All 10 existing boot/persistence scenarios passed |
| `python3 tests/console.py` | Emergency shell, locked login, password setup and password login passed |
| `make smoke-iso` | BIOS and UEFI ISO boots passed |
| `python3 tests/iso_boot.py --usb-image build/cherrylinux-v0.7.0-dev.1-persistent.img` | BIOS and UEFI raw USB boots passed in Live mode |

The persistence checks supply the kernel/initramfs directly. The firmware
checks boot through Limine. They are complementary; neither substitutes for
physical-hardware acceptance. The GitHub Actions workflow includes the new USB
checks, but its remote execution has not been verified here.


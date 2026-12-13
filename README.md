# Cherry Linux

<img width="1254" height="1254" alt="cherry" src="https://github.com/user-attachments/assets/417163fa-61ab-406f-936b-364c4043e9d2" />

Cherry Linux is a small, source-built live GNU/Linux distribution. Its
GNU tools and BusyBox are compiled from upstream sources during the build; the
resulting image boots from a CD or USB drive, runs from a RAM-backed
overlay, and can optionally persist changes to a writable partition.

**0.7.0-rc.1** is an x86-64 release candidate for hardware testing.
See the [release notes](RELEASE_NOTES.md) and [validation results](DEVELOPMENT.md).

Use the **ISO** for a Live session or [installation on a blank disk](INSTALL.md).
For a portable workspace, decompress the **persistent.img.gz** download,
[write the image to a USB drive](USB.md) and select **Persistent** at boot.
The default **Live** entry loses changes on shutdown. Check `cherry-status`
before relying on saved work. See [Wi-Fi setup](WIFI.md) for network support.

## Features

- Linux kernel built from Cherry's own config (built-in boot drivers, modular network drivers)
- GNU userland built from source: bash, coreutils, grep, sed, gawk,
  findutils, diffutils, tar, gzip, bzip2, xz, make, patch
- BusyBox for networking (`udhcpc`, `ip`, `wget`), login and device
  management (`mdev`, `syslogd`)
- Static C boot bootstrap (`src/boot_init.c`) and runtime init
  (`src/init.c`) with no external runtime dependencies
- SquashFS live root on an OverlayFS mount, persistent or RAM-backed
- Limine bootloader (BIOS and UEFI) with Live / Persistent / Rescue / Debug entries
- Local getty with explicit root autologin; optional password login
- BusyBox `vi`, `cherry-help`, and `cherry-status`
- Full network image: Git core commands and HTTP(S) transport, SSH, SCP and ssh-keygen
- Full console environment with Vim, nano, manual pages, UTF-8 and Bash completion
- BusyBox runit supervision, time synchronization, bounded RAM logs and zram
- [Installation and signed two-slot updates](INSTALL.md) for a dedicated disk
- Wi-Fi via wpa_supplicant and `cherry-wifi`; see [WIFI.md](WIFI.md) for setup and limits
- Verified HTTPS through BusyBox wget + OpenSSL; no unverified TLS fallback
- RAM-based shutdown helper which closes OverlayFS and persistence before poweroff
- `cherryfetch` system information tool
- `chepm` package manager (experimental)

## Repository layout

| Path | Purpose |
| --- | --- |
| `build.sh` | Full build: kernel, rootfs, initramfs, SquashFS, ISO |
| `rootfs.sh` | Builds the root filesystem from upstream sources |
| `cherry.config` | Kernel configuration |
| `src/` | C sources of the boot and runtime init |
| `overlay/` | Files merged into the rootfs at build time |
| `utils/` | `cherryfetch`, `chepm`, `cherry-help`, `cherry-status` |
| `kernel/` | Kernel source tree (fetched automatically, not tracked by git) |
| `tools/limine-src/` | Vendored Limine bootloader binaries |
| `build/` | Build artifacts (ISO, rootfs, cached sources) |

## Requirements

Build host: x86_64 Linux with `depmod`, a working C toolchain and the usual build
tools (`bash`, `gcc`, `make`, `wget`, `cpio`). `mksquashfs` and `xorriso`
are built automatically if missing. The build does not require root.
Static libc development libraries are required for the init programs and
BusyBox. Kernel compilation also needs flex, bison, bc, and libelf development
files. The build uses GNU tar, binutils (`readelf`), `file`, `realpath`, and
`flock`. GNU Tar needs ACL and extended attribute headers (Arch packages
`acl` and `attr`, Debian packages `libacl1-dev` and `libattr1-dev`). The full
profile ships the `acl` and `attr` command line tools. Network-enabled images
require the host `openssl` executable and a
CA bundle (default `/etc/ssl/certs/ca-certificates.crt`), plus `kmod`, `iw`,
`rfkill`, `wpa_supplicant` tools and firmware. See [WIFI.md](WIFI.md) for the
bootstrap inputs and current regulatory database limitation. Full network builds also require a native Git installation with its HTTP helper and templates, and OpenSSH client tools.

The full profile imports native terminal, disk and GRUB tools. The executable
list is in [image-tools.sh](scripts/image-tools.sh). The builder checks these
commands before compiling the kernel. On Ubuntu 24.04, install `rfkill` for
networking, `util-linux-extra` for `hwclock` and `console-data` for the
keyboard layouts and console font. The [CI workflow](.github/workflows/test.yml)
lists the Ubuntu packages for each profile. The full profile needs
both i386-pc and x86_64-efi GRUB modules. On Arch these tools come from
`grub`, `dosfstools`, `e2fsprogs`, `util-linux`, `procps-ng`, `iproute2`,
`less`, `vim`, `nano`, `htop`, `lsof`, `file`, `rsync`, `unzip`, `zstd`, `jq`,
`ripgrep`, `kbd`, `ncurses`, `groff`, `usbutils`, `pciutils` and `curl`.
The builder includes tmux, tree and bash-completion when available. It
provides a small tree fallback and completions for Git and Cherry commands.

GNU utilities and BusyBox are compiled from pinned source archives. Missing
shared libraries, the dynamic loader, OpenSSL, and CA certificates are explicit
host bootstrap inputs. Existing target libraries take precedence and are never
overwritten. Their identities feed the cache; runtime library hashes are recorded
in the image's `.cherry-runtime-sha256`. This is not yet a hermetic or bit-for-bit
reproducible toolchain. Only native x86_64 Linux builds are supported.

## Building

```sh
make            # equivalent to ./build.sh
```

The kernel source tree is downloaded (and its sha256 verified) into
`kernel/` when missing. All package archives are cached in `build/sources`
and verified against pinned sha256 checksums before extraction. The first
build is slow because it compiles the kernel; later builds reuse it.
The package tree is cached separately from image configuration. Changes to
`VERSION`, utilities, or `overlay/` only reassemble the rootfs. Recipe, toolchain,
runtime library, TLS trust-store, or profile changes rebuild the package tree.
Downloaded archives remain cached. Builders lock their output directories and
publish completed trees and images only after their respective stages succeed.

Useful environment variables:

| Variable | Effect |
| --- | --- |
| `REBUILD_ROOTFS=1` | Rebuild the rootfs from scratch |
| `ROOTFS_PROFILE=minimal` | Skip non-essential packages |
| `CHERRY_DEVEL=1` | Add native C/C++ and Python development tools to the full image |
| `CHERRY_TOOLCHAIN_DIR=...` | Use a completed [experimental cross compiler](TOOLCHAIN.md) for the three static Cherry programs |
| `ENABLE_NET=0` | Skip network tools, firmware and networking setup |
| `KERNEL_VERSION=7.0.10` | Kernel version to build |
| `KERNEL_DIR=...` | Use a custom kernel source tree |
| `CMDLINE_EXTRA="cherry.login"` | Append kernel command line options to all ISO menu entries |
| `BUILD_DIR=...` | Alternate build directory; relative paths are resolved before compilation |
| `THREADS=8` | Maximum parallel make jobs |
| `FIRMWARE_DIR=...` | Network firmware input directory (default `/usr/lib/firmware`) |
| `CA_BUNDLE=...` | CA trust bundle imported into network-enabled images |

Build output: `build/cherrylinux-v<VERSION>.iso`.
To create a raw USB image with persistence already partitioned, see [USB.md](USB.md).

## Testing from an installed GRUB

On a host with a separate mounted `/boot` and a GRUB configuration that
sources `/boot/grub/custom.cfg`, prepare the current build and install its
Live entry. Run the first command as the user who built the ISO.

```sh
./scripts/prepare-grub-live.sh
sudo ./scripts/install-grub-live.sh
```

Select **Cherry Linux (Live)** with the displayed version at reboot. GRUB
loads the kernel and an initramfs containing the compressed root filesystem
into RAM. Check the bundle size with `du -sh build/grub-live/*` before installation. Session changes are
discarded on shutdown. The installer stops if another program owns
`custom.cfg`. To remove the entry, delete the Cherry-managed custom.cfg and
its referenced `cherry-live-…` directory from `/boot/grub`.

## Running in QEMU

```sh
make run        # or ./run.sh
```

`run.sh` boots the ISO matching `VERSION` with a `virtio` network device behind QEMU
user-mode networking (DHCP works out of the box). Extra QEMU arguments can
be passed via `QEMU_EXTRA`, and resources via `MEM`/`CPUS`.

## Boot options

Options are passed on the kernel command line:

| Option | Effect |
| --- | --- |
| `cherry.persist` | Enable persistence; autodetect the store by the `cherry-persist` label |
| `cherry.persist=LABEL=name`, `UUID=...`, `/dev/sdX` | Use an explicit persistence store |
| `single`, `rescue`, `cherry.rescue` | Rescue mode: skip network setup and `rc.local` |
| `cherry.debug` | Verbose logging from the boot and runtime init |
| `cherry.hostname=NAME` | Override `/etc/hostname` |
| `cherry.login` | Require password login instead of local root autologin |

The Live entry uses RAM only. Persistent requests a partition labelled
`cherry-persist`. Rescue skips network setup and `rc.local`. Debug enables verbose
logging. Default console access is **root without a password**, intentionally for
a local live/rescue system. No remote login service is enabled. Accounts start
with locked passwords. In a Persistent session, run `passwd root` and
`passwd cherry` as root before enabling `cherry.login`. Use `su - cherry`
to start work in `/home/cherry`. With password login enabled, log out and
sign in as root for administration. As `cherry`, use `passwd` to change your
own password.

## Terminal workspace

Use Alt+F2 and Alt+F3 for additional password consoles. Alt+F1 returns to the
first console. Bash saves interactive history and shows the current Git
branch for `cherry`. Use `man ls`, `git help commit`, `vim`, `nano` and
`cherry-doctor` to inspect the running system.

Run configuration commands as root. The following settings select Moscow
time, Russian messages and a bilingual keyboard. Ctrl+Shift switches the
Russian and Latin layouts. Use `keyboard us` to restore the US layout.

```sh
cherry-config timezone Europe/Moscow
cherry-config language ru_RU.UTF-8
cherry-config keyboard ru
cherry-config power auto
```

The CPU profiles are `auto`, `balanced`, `save` and `performance`. They
require a compatible CPU frequency driver. Run `cherry-config suspend` to
request sleep. Zram defaults to one quarter of RAM, capped at 2 GiB. Create
`/etc/cherry/no-zram` to opt out at the next boot.

```sh
cherry-service list
cherry-service status ntpd
cherry-service logs network
cherry-service restart network
logread
```

`start` and `stop` act on the current session. `enable` and `disable` also
set the boot policy. To supervise a foreground process, install an executable
`/etc/cherry/services.d/NAME/run` as root and reboot. The supervisor captures
stdout in `/run/log/NAME/current` and rotates the log in RAM. Redirect stderr
to stdout in the runner to capture both. `/etc/ntp.conf` selects time peers.
The SSH client is available in the full network build. A server must be
provisioned separately.

Build the development variant with `CHERRY_DEVEL=1 make build`. It includes
GCC and G++, Binutils, CMake, Ninja, pkg-config, Python, GDB and strace.
The kernel exports its userspace headers with `headers_install` (requires
`rsync`). The bzip2 header and shared library come from the same source
build. Run `make check-native` to test the installed development tools.
This profile uses the native x86-64 glibc toolchain layout. Its file list
is in [install-devel.sh](scripts/install-devel.sh).

## Persistence

The persistence store is a regular filesystem on a disk or partition,
labelled `cherry-persist` or selected via `cherry.persist=...`. OverlayFS
requires extended attribute support on the store. Use **ext4** with the
default kernel config; xfs, btrfs and f2fs require enabling their drivers
in `cherry.config` (vfat/exfat are not suitable). The `upper/` and `work/`
directories are created automatically on first boot. If the store does
not support extended attributes, Cherry warns and continues with a
volatile overlay instead of failing. Invalid `upper`/`work` directories and
OverlayFS mount failures also fall back to RAM. The boot banner warns when
requested persistence is unavailable; `cherry-status` reports the active mode.
Always use `poweroff` or `reboot` to close the writable filesystem cleanly.
Device discovery, including the `blkid` probe, has a ten-second deadline.
Duplicate labels/UUIDs are rejected; select a unique UUID when needed.
The same-USB mount conflict in release 0.6.5 is fixed in this candidate.
The prepared USB image already has a persistence partition. Hardware
validation is still in progress.

## Overlay

Files under `overlay/` are merged into the root filesystem **after** default
configuration is generated. Removed overlay files disappear on the next rootfs
assembly. Runtime init is installed by the image builder after this stage.
Executable hooks have a 30-second timeout; shutdown interrupts a running boot
hook. Common customization paths:

- `overlay/etc/rc.local` — runs at every boot (must be executable)
- `overlay/etc/rc.shutdown` — runs before halt/reboot/poweroff
- `overlay/home/cherry/` — initial home directory of the `cherry` user

## Testing

Run `make test` for compiler/syntax/unit checks, `make smoke` for direct-kernel
boot, persistence, shutdown and TLS tests, and `make smoke-iso` for actual ISO
BIOS/UEFI console tests. See [TESTING.md](TESTING.md) for dependencies, profiles,
log locations and coverage. A GitHub Actions workflow is configured for these
checks on Ubuntu 24.04.

## Experimental packages

`chepm` handles trusted archives containing regular files and directories only:

```sh
chepm -ins example /path/to/example.tar.gz TRUSTED_SHA256
chepm -ls
chepm -del example
```

It rejects overwrite conflicts, unsafe paths, links and special files. A trusted
SHA256 must be supplied separately; the tool does not establish publisher trust.
Set `CHEPM_REPO_URL=https://...` and omit the archive argument to download a
package. Dependencies, upgrades, signatures and install hooks are not supported.
An interrupted operation leaves a lock and a `.pending` list in `/var/lib/chepm`:
inspect and recover the recorded files before removing the stale state. Removing
a package preserves shared directories. Use experimental packages only on a
recoverable live/persistence image.

## Roadmap

- `0.6.x` — live usability, boot/shutdown reliability, verified TLS and automated tests
- `0.7.x` — terminal workspace, persistent Wi-Fi, installation and signed image updates
- `0.8.x` — hardware coverage, firmware and namespaces
- `0.9.x` — reproducible toolchain, release signing and stabilization
- `1.0.0` — stable release with a documented support matrix

See [RELEASE_NOTES.md](RELEASE_NOTES.md) for release instructions and
[CHANGELOG.md](CHANGELOG.md) for the history of changes.

## License

Cherry Linux project code is licensed under the GNU General Public
License, version 2.0 (see [LICENSE](LICENSE)). Bundled components remain
under their own respective licenses.

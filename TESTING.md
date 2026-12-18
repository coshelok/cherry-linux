# Testing Cherry Linux

All VM tests use temporary disk images. They never mount or reboot the host.
Unit tests compile actual init code with the reboot syscall replaced by a trap.

## Dependencies

`make test`: Python 3, GCC, binutils, GNU coreutils/tar/gzip, Bash.

VM tests additionally need QEMU x86_64, e2fsprogs (`mkfs.ext4`, `debugfs`,
`dumpe2fs`), `blkid`, dosfstools (`mkfs.vfat`), and OpenSSL. ISO UEFI tests need
OVMF (`ovmf` on Debian/Ubuntu, `edk2-ovmf` on Arch). No KVM or network downloads
are required for tests. The TLS server runs inside the guest.

## Commands

```sh
make test
make build
make smoke
make smoke-usb
make smoke-iso
make smoke-workstation
make smoke-installed
```

`make smoke` checks rescue, DHCP client lifetime, missing/unknown persistence,
repair of an old persistent `/root` mode, the `/var/lock` link, early-boot
emergency-shell restart, rejection of locked password login,
password changes by `cherry` and login as both `cherry` and root after reboot,
write/read across boots by label/UUID/device, volatile mode, malformed upper,
and unsupported VFAT storage. Every successful VM must report clean shutdown;
ext4 metadata must no longer contain `needs_recovery` or `orphan_present`.

TLS tests require an untrusted certificate and a wrong hostname to fail,
a locally trusted matching certificate to succeed (including the default CA
lookup without environment overrides), and a missing OpenSSL
executable to fail closed. They do not disable verification to obtain a pass.

`make smoke-usb` writes the ISO and an ext4 partition into one disposable raw
image and attaches it as USB mass storage. It checks creation, copy-up,
modification and deletion across cold boots, Live isolation, duplicate-label
refusal, and explicit UUID selection. Each shutdown is followed by ext4 metadata
checks and a read-only `e2fsck`. It uses direct kernel/initramfs boot to isolate
storage behavior; it does not claim to test USB firmware boot.

For a full network image, run `python3 tests/usb_persistence.py --workspace`.
The same six boots exercise Git commit and clone and SSH key generation as
UID 1000. After a cold boot the test reopens the repository and checks Git
identity, SSH host configuration, the public key and private key permissions.

`make smoke-workstation` checks the full network profile, including a local
NTP peer, service restarts, syslog, zram, UTF-8 and Git manuals. It kills
`runsvdir`, checks that syslog survived and verifies that supervision resumes
after an old `runsv` exits. UID 1000 archives and restores a named ACL and a
user attribute with GNU Tar and exercises the bzip2 commands. Build with
`CHERRY_DEVEL=1 make build` and run `make smoke-workstation CHERRY_DEVEL=1`
to compile C and C++ programs, build Cherry's three static init and shutdown
programs, check the Linux header version, link libbz2, run Python, inspect
symbols in GDB and trace a program with strace.

`make check-native` needs the development rootfs, bubblewrap, user namespaces
and the matching Make, bzip2 and Tar archives. It mounts the rootfs read-only
and builds in temporary directories, using the host kernel. It verifies
the archives, recompiles all three Cherry C programs, runs the bzip2 sample
tests, runs GNU Make's regression suite and builds GNU Tar to exercise
its ACL and xattr tests. See [TOOLCHAIN.md](TOOLCHAIN.md)
for the separate cross build and its source checks.

`make smoke-installed` installs to a disposable sparse 5 GiB virtio disk.
It generates temporary credentials and an ephemeral signing key, exercises
refusal of base overrides, mismatched signatures, insufficient space and
interrupted staging. It boots both slots and tests a local executable, Git,
SSH, rollback, forced power loss after sync and reopening the user's data.
It requires OVMF and OpenSSL. Pass `--update-iso PATH` directly to
`tests/installed.py` to exercise a second compatible build. Alternatively use
`--install-iso PATH` to start from a previous build with its adjacent
`init.cpio.gz` and check that slot B runs the current `VERSION`.
Logs live under `installed-logs/` and
`workstation-logs/` in the selected build directory.

To reproduce the dev.2 to RC upgrade using both existing builds, run

```sh
python3 tests/installed.py --build-dir build/rc.1 \
  --install-iso build/foundation/cherrylinux-v0.7.0-dev.2.iso
```

`make smoke-iso` boots the existing ISO through firmware and Limine, saves a
screenshot, types through the graphical console, verifies a registered
framebuffer via serial output, and shuts down. It does not bypass the bootloader
with QEMU `-kernel`. These tests cover emulated standard VGA, not every real GPU
or Secure Boot.

To test firmware boot of the prepared USB artifact in Live mode:

```sh
python3 tests/iso_boot.py --build-dir build/rc.1 \
  --usb-image build/rc.1/cherrylinux-v0.7.0-rc.1-persistent.img
```

This attaches the image read-only, preserving its contents. To select
Persistent through Limine, use the following command on a freshly prepared
raw image. The test boots a temporary copy through BIOS, creates a file
as UID 1000, boots the same copy through UEFI and reads it as UID 1000.
It checks ext4 after each shutdown. Allow space for the copy and one
extracted persistence partition.

```sh
python3 tests/iso_boot.py --build-dir build/rc.1 \
  --persistent-image build/rc.1/cherrylinux-v0.7.0-rc.1-persistent.img
```

See [USB.md](USB.md) for image creation and the physical-PC persistence check.

## Build profiles

Use separate output directories; do not run builds sharing extracted sources
concurrently. The normal builder locks each BUILD_DIR.

```sh
BUILD_DIR=build-minimal ROOTFS_PROFILE=minimal THREADS=4 ./build.sh
python3 tests/smoke.py --build-dir build-minimal
python3 tests/tls.py --build-dir build-minimal
BUILD_DIR=build-offline ENABLE_NET=0 THREADS=4 ./build.sh
python3 tests/smoke.py --build-dir build-offline --no-network
python3 tests/console.py --build-dir build-offline
```

Set `SOURCES_DIR` to an existing cache if downloads are unavailable. Minimal
removes development headers, static archives, documentation and translations;
network-disabled builds retain getty, mdev, mount, vi and power commands.

## Logs and failure diagnosis

- Package build logs: `BUILD_DIR/pkg-*.log`.
- Failed boot cases: `BUILD_DIR/smoke-logs/`.
- TLS guest log: `BUILD_DIR/tls-logs/`.
- Emergency and password-login logs: `BUILD_DIR/console-logs/`.
- Same-device persistence logs: `BUILD_DIR/usb-logs/`.
- Raw USB firmware screenshots and logs: `BUILD_DIR/usb-boot-logs/`.
- Writable USB firmware test screenshots and logs: `BUILD_DIR/persistent-menu-logs/`.
- Firmware screenshots, serial and QEMU logs: `BUILD_DIR/iso-logs/`.

For a manual serial console use `CMDLINE_EXTRA='console=ttyS0 cherry.debug'`
when building, then pass `QEMU_EXTRA='-display none -serial stdio'` to run.sh.
The default ISO uses the graphical/local console. To inspect an early boot
failure, use the emergency BusyBox shell and `busybox dmesg`.

A shutdown helper failure deliberately stops before poweroff and reports the
remaining mount; it must not be reported as a successful clean shutdown.

## Wi-Fi

`make smoke-wifi` requires the network-enabled image and `mac80211_hwsim` module.
QEMU starts without a wired NIC. On both boots the test stops the network
service while it creates the two radios and moves the access point into a
separate network namespace. The service then starts with only the client
radio visible. The first boot saves a temporary WPA2 profile. On the second
boot the service must reconnect using that profile without a new password.

The test checks the DHCP address, DNS, trusted HTTPS, profile permissions
and ext4 integrity on one USB image. Logs are in `build/wifi-logs/`.
Physical Intel CNVi and channel coverage still need hardware testing.
See [WIFI.md](WIFI.md).

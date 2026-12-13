# Testing persistence on a USB drive

Use the release candidate **`cherrylinux-v0.7.0-rc.1-persistent.img`** image for this
test. It contains the boot image and an ext4 filesystem labelled
`cherry-persist` on the same virtual disk. The released 0.6.5 ISO has the
same-device mount bug described in its release notes.

The [development status](DEVELOPMENT.md) identifies the tested build and
its matching checksums. The tested image is in `build/rc.1/` and
includes Git, SSH client tools and the development environment.

## Write and boot

1. Back up the USB drive. Writing a disk image replaces its existing contents.
2. Download `SHA256SUMS` alongside the `.img.gz` file. Run
   `sha256sum --ignore-missing -c SHA256SUMS` and check for an OK line
   for that exact file. Run `gzip -dk cherrylinux-v0.7.0-rc.1-persistent.img.gz`.
3. Select the `.img` in a disk image writer and verify the destination USB's
   model and capacity. Write it as a **whole raw disk image**, not as a file
   copied onto a filesystem. The drive must hold at least 2 GiB (2,147,483,648 bytes).
4. Boot from the drive and select **Persistent** in the Limine menu. The default
   **Live** entry deliberately uses RAM and does not save session changes.

The current 2 GiB image provides 1,573 MiB of persistence before filesystem
overhead. Additional capacity on a larger drive remains unallocated and
automatic expansion is not implemented. No separate formatting step is needed.

## Verify on your PC

Run:

```sh
cherry-status
printf 'Cherry USB persistence works\n' > /root/persistence-check
poweroff
```

`cherry-status` must say **Persistence: active** before you rely on saved work.
Boot **Persistent** again, then check:

```sh
cat /root/persistence-check
```

If it falls back to RAM, collect `cat /proc/cmdline`, `busybox blkid`,
`cat /proc/mounts` and the boot warnings. Do not format a guessed device path.
When two connected filesystems have the same persistence label, auto-detection
refuses to choose. Disconnect the extra store or select the intended store with
`cherry.persist=UUID=...` using its UUID from `busybox blkid`.

Connect with `cherry-wifi connect`, then verify automatic reconnection after
booting Persistent again. See [WIFI.md](WIFI.md) for supported authentication
and the current channel limitation.

## Build an image locally

After building the ISO:

```sh
python3 scripts/usb_image.py \
  --iso build/cherrylinux-v0.7.0-rc.1.iso \
  --output build/cherrylinux-v0.7.0-rc.1-persistent.img \
  --size-mib 2048
```

Requires Python 3 and `mkfs.ext4`. The script creates regular files only and
refuses an existing output, including devices and symlinks. It preserves the
ISO's boot code and existing partition entries, adds an aligned Linux partition
in a free MBR slot, and refuses GPT or a full MBR table. To rebuild, choose a
new output filename or remove only the previous generated image file.

`make smoke-usb` tests disposable images without mounting or writing host
devices. `python3 tests/iso_boot.py --usb-image PATH.img` boots a supplied raw
image read-only through BIOS/UEFI in Live mode; it does not modify that image.
Use `python3 tests/iso_boot.py --persistent-image PATH.img` to test file
survival across BIOS and UEFI boots on a disposable copy instead.

For Wi-Fi setup, profile persistence and current channel limits, see [WIFI.md](WIFI.md).

# Installing and updating Cherry Linux

The full image includes a local installer for a dedicated **blank disk of at
least 4 GiB**. It creates a GPT, a BIOS boot area, a removable-path EFI loader,
a 3 GiB ext4 system partition and an ext4 data partition in the remaining
space. GRUB loads the installed system by UUID. The Live ISO and raw Live USB
use Limine. These instructions target the installed GRUB layout.

## First boot

Boot the full Live image, open a root console, then inspect the devices.

```sh
lsblk -o NAME,PATH,SIZE,MODEL,SERIAL,TYPE,FSTYPE,MOUNTPOINTS
```

Set `target` to the verified blank whole disk. Set `source` to a trusted Cherry
ISO file or the whole Live boot medium. A typical source in a VM booted from
CD is `/dev/sr0`. Keep backups elsewhere. **Confirmation partitions and formats
the target.** The installer refuses partitions, existing signatures, mounted
disks and active holders. Signature detection cannot identify arbitrary raw data.

```sh
cherry-install "$target" "$source"
```

Check the displayed disk identity before typing the exact confirmation phrase.
Choose separate passwords for root and cherry. The installation starts with a
fresh home and configuration. Copy any wanted Live files separately. Power
off, remove the source medium and boot the installed disk. An installation
started from ttyS0 uses a serial login. From the local console the installed
system uses tty0. Log in as `cherry` for daily work. Log out and sign in as
root to administer the system. The GRUB recovery entry starts a local root
shell with a temporary overlay. Limit physical access accordingly.

## Signed whole-image updates

The operator selects a trusted signing key. Keep the private key on the
signing machine. For a private build, create it once and sign each completed
full ISO on that machine.

```sh
umask 077
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:prime256v1 -out signing.pem
openssl pkey -in signing.pem -pubout -out update.pem
openssl dgst -sha256 -sign signing.pem -out cherry.iso.sig cherry.iso
```

Provision the public key from a trusted copy on the installed system as root.
Keep this same key across updates. Transfer the ISO and detached signature
from the chosen source. An external drive works offline.

```sh
install -Dm644 update.pem /etc/cherry/update.pem
cherry-recovery status
cherry-update cherry.iso cherry.iso.sig
reboot
```

The updater locks the transaction, checks the data partition and available
space, verifies the copied ISO signature and checks the boot file hashes.
It stages the kernel, initramfs and SquashFS together, then switches the GRUB
default by replacing its config. The maximum ISO size is 900,000,000 bytes.
An interrupted staging directory is reclaimed on retry. An installed system
needs room for both slots, a temporary ISO and a new copy during replacement.

Both slots share the persistent upper layer. Keep local programs under
`/usr/local` or `/opt`. The updater rejects overrides in base executable and
library directories. Files in `/etc` that were changed locally can hide future
defaults. Review such changes across incompatible releases. Back up home
directories and configuration independently.

## Recovery

```sh
cherry-recovery status
cherry-recovery verify
cherry-rollback
reboot
```

Rollback selects the other verified slot relative to the configured default.
To choose explicitly, run `cherry-recovery select A` or `cherry-recovery select B`.
If the selected kernel fails to boot, choose the previous slot in GRUB and
select it permanently from that session. After the first installation, only
A exists until the first successful update. Recovery changes the bootable
base. User files, passwords, Wi-Fi settings and service preferences remain
shared across slots. Use the RAM recovery entry to diagnose a broken data
overlay. The bootloader and EFI partition are provisioned during installation
and require separate servicing.

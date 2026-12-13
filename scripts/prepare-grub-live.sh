#!/usr/bin/env bash
# Prepare an unprivileged staging directory for the host GRUB.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
[[ $version =~ ^[0-9A-Za-z.-]+$ ]]
iso="build/cherrylinux-v$version.iso"
dest="build/grub-live"
tmp=$(mktemp -d build/grub-stage.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/input" "$tmp/files"
xorriso -osirrox on -indev "$iso" -extract /boot "$tmp/input" >/dev/null 2>&1
mkdir "$tmp/initrd"
gzip -dc "$tmp/input/init.cpio.gz" | (cd "$tmp/initrd" && cpio -idm --quiet --no-absolute-filenames bin/busybox)
gcc -static -std=gnu11 -Os -Wall -Wextra -Werror src/boot_init.c -o "$tmp/initrd/init"
mv "$tmp/input/rootfs.sfs" "$tmp/initrd/"
(cd "$tmp/initrd" && printf '%s\n' init bin bin/busybox rootfs.sfs | cpio -o --quiet -H newc --owner=0:0) > "$tmp/files/initrd.cpio"
mv "$tmp/input/bzImage" "$tmp/files/bzImage"
(cd "$tmp/files" && sha256sum bzImage initrd.cpio > SHA256SUMS)
bundle="cherry-live-$(sha256sum "$tmp/files/SHA256SUMS" | cut -c1-16)"
mkdir -p "$dest"
if [[ -e "$dest/$bundle" ]]; then
    (cd "$dest/$bundle" && sha256sum --check SHA256SUMS)
    cmp "$tmp/files/SHA256SUMS" "$dest/$bundle/SHA256SUMS"
else
    mv "$tmp/files" "$dest/$bundle"
fi
cat > "$tmp/custom.cfg" <<CFG
menuentry 'Cherry Linux $version (Live)' --id cherry-live {
    linux "\${prefix}/$bundle/bzImage" console=tty0 loglevel=4
    initrd "\${prefix}/$bundle/initrd.cpio"
}
CFG
grub-script-check "$tmp/custom.cfg"
mv "$tmp/custom.cfg" "$dest/custom.cfg"
printf 'Prepared %s/%s\n' "$dest" "$bundle"

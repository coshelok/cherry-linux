#!/usr/bin/env bash
# Install a prepared Live entry on a host whose /boot/grub sources custom.cfg.
set -euo pipefail
cd "$(dirname "$0")/../build/grub-live"
grubdir=/boot/grub
fail() { echo "$*" >&2; exit 1; }
(( EUID == 0 )) || fail 'Run this installation with sudo.'
mountpoint -q /boot || fail 'Mount the boot partition on /boot first.'
grep -Eq '^[[:space:]]*source .*custom\.cfg' "$grubdir/grub.cfg" || fail 'GRUB custom.cfg hook missing.'
bundle=$(sed -n 's@.*\${prefix}/\(cherry-live-[0-9a-f]*\)/bzImage.*@\1@p' custom.cfg)
[[ $bundle =~ ^cherry-live-[0-9a-f]{16}$ ]] || fail 'Invalid bundle name.'
exec 9>"$grubdir/.cherry-install.lock"
flock -x 9
cfg="$grubdir/custom.cfg"
marker='# Managed by Cherry Linux install-grub-live.sh'
if [[ -e $cfg ]] && ! grep -Fxq "$marker" "$cfg"; then
    fail "$cfg already contains other GRUB configuration. Installation stopped."
fi
tmp=$(mktemp -d "$grubdir/.cherry-stage.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
if [[ ! -d "$grubdir/$bundle" ]]; then
    mkdir "$tmp/$bundle"
    cp "$bundle/"{bzImage,initrd.cpio,SHA256SUMS} "$tmp/$bundle/"
    (cd "$tmp/$bundle" && sha256sum -c SHA256SUMS)
    mv "$tmp/$bundle" "$grubdir/$bundle"
else
    (cd "$grubdir/$bundle" && sha256sum -c -) < "$bundle/SHA256SUMS"
fi
{ echo "$marker"; cat custom.cfg; } > "$tmp/custom.cfg"
grub-script-check "$tmp/custom.cfg"
mv -f "$tmp/custom.cfg" "$cfg"
sync -f "$grubdir"
echo "Installed Cherry Linux Live in $cfg"

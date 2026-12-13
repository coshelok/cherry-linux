#!/usr/bin/env bash
# Image assembly only: no network access and no package recompilation.
# Uses an explicit, fingerprinted host tool/firmware bundle for this bootstrap.
set -euo pipefail
: "${PROJECT_DIR:?}" "${ROOTFS_DIR:?}"
TARGET_DIR="$ROOTFS_DIR"
firmware_source="${FIRMWARE_DIR:-/usr/lib/firmware}"
license_source="${NETWORK_LICENSE_DIR:-/usr/share/licenses}"
die() { printf '[network] %s\n' "$*" >&2; exit 1; }
manifest="$TARGET_DIR/usr/share/cherry/network-inputs.txt"
mkdir -p "$(dirname "$manifest")" "$TARGET_DIR/usr/lib/cherry" "$TARGET_DIR/etc/cherry"
printf '%s\n' 'Bootstrap binaries from build host; not a hermetic source build.' > "$manifest"
tools=(kmod wpa_supplicant wpa_cli wpa_passphrase iw rfkill)
if [[ "${ROOTFS_PROFILE:-full}" == full ]]; then
    tools+=(git ssh scp ssh-keygen)
fi
for tool in "${tools[@]}"; do
    path="$(command -v "$tool")" || die "Install build input: $tool"
    install -Dm755 "$path" "$TARGET_DIR/usr/bin/$tool"
    sha256sum "$path" >> "$manifest"
done
for tool in modprobe modinfo lsmod; do ln -sfn kmod "$TARGET_DIR/usr/bin/$tool"; done
# request_module() uses CONFIG_MODPROBE_PATH, including crypto algorithms.
ln -sfn ../bin/kmod "$TARGET_DIR/usr/sbin/modprobe"
wpa_supplicant -v >> "$manifest"
iw --version >> "$manifest"
kmod --version >> "$manifest"
if command -v pacman >/dev/null 2>&1; then
    pacman -Q wpa_supplicant iw kmod util-linux linux-firmware-intel linux-firmware-atheros linux-firmware-realtek linux-firmware-mediatek linux-firmware-broadcom >> "$manifest" 2>/dev/null || true
elif command -v dpkg-query >/dev/null 2>&1; then
    dpkg-query -W wpasupplicant iw kmod util-linux linux-firmware wireless-regdb >> "$manifest" 2>/dev/null || true
fi
extra_binaries=()
if [[ "${ROOTFS_PROFILE:-full}" == full ]]; then
    git_exec=$(unset GIT_EXEC_PATH; git --exec-path)
    case "$git_exec" in /usr/*) ;; *) die "Unsupported Git exec path: $git_exec";; esac
    install -Dm755 "$git_exec/git-remote-http" "$TARGET_DIR$git_exec/git-remote-http"
    extra_binaries+=("$TARGET_DIR$git_exec/git-remote-http")
    ln -sfn git-remote-http "$TARGET_DIR$git_exec/git-remote-https"
    for helper in git-upload-pack git-receive-pack; do
        ln -sfn git "$TARGET_DIR/usr/bin/$helper"
    done
    mkdir -p "$TARGET_DIR/usr/share/git-core/templates"
    cp -a /usr/share/git-core/templates/. "$TARGET_DIR/usr/share/git-core/templates/"
    git --version >> "$manifest"
    ssh -V 2>> "$manifest"
    sha256sum "$git_exec/git-remote-http" >> "$manifest"
fi
source "$PROJECT_DIR/scripts/copy-libraries.sh"
copy_runtime_libraries "${extra_binaries[@]}"
# Copy symlink targets as files: firmware packages may use links across directories.
# Select network families, excluding unrelated GPU/audio firmware.
rm -rf "$TARGET_DIR/usr/lib/firmware"
mkdir -p "$TARGET_DIR/usr/lib/firmware"
shopt -s nullglob
inputs=("$firmware_source"/iwlwifi-* "$firmware_source"/regulatory.db*)
[[ ${#inputs[@]} -gt 0 ]] || die "No Intel firmware/regulatory data in $firmware_source"
for family in ath9k_htc ath10k ath11k ath12k brcm mediatek rtw88 rtw89 rtlwifi rtl_nic; do
    [[ ! -d "$firmware_source/$family" ]] || inputs+=("$firmware_source/$family")
done
inputs+=("$firmware_source"/rt2*.bin* "$firmware_source"/rt3*.bin*)
cp -aL "${inputs[@]}" "$TARGET_DIR/usr/lib/firmware/"
for firmware in iwlwifi-so-a0-hr-b0-89.ucode iwlwifi-QuZ-a0-hr-b0-77.ucode; do
    [[ -f "$TARGET_DIR/usr/lib/firmware/$firmware" || -f "$TARGET_DIR/usr/lib/firmware/$firmware.zst" || -f "$TARGET_DIR/usr/lib/firmware/$firmware.xz" ]] || die "Missing target CNVi firmware: $firmware"
done
if [[ ! -f "$TARGET_DIR/usr/lib/firmware/regulatory.db" ]]; then
    printf '%s\n' 'WARNING: wireless-regdb missing; kernel world regulatory restrictions apply.' | tee -a "$manifest" >&2
fi
# Include redistribution notices from split linux-firmware packages or an upstream tree.
mkdir -p "$TARGET_DIR/usr/share/licenses/network"
licenses=("$license_source"/linux-firmware* "$license_source"/wpa_supplicant "$license_source"/iw "$license_source"/kmod "$license_source"/util-linux "$license_source"/common "$license_source"/git "$license_source"/openssh)
for path in "${licenses[@]}"; do
    [[ ! -e "$path" ]] || cp -aL "$path" "$TARGET_DIR/usr/share/licenses/network/"
done
for path in /usr/share/doc/linux-firmware/copyright /usr/share/doc/wpasupplicant/copyright /usr/share/doc/iw/copyright /usr/share/doc/kmod/copyright /usr/share/doc/git/copyright /usr/share/doc/openssh-client/copyright; do
    [[ ! -f "$path" ]] || install -Dm644 "$path" "$TARGET_DIR/usr/share/licenses/network/$(basename "$(dirname "$path")")-copyright"
done
for path in "$firmware_source"/LICEN* "$firmware_source"/WHENCE; do
    [[ ! -e "$path" ]] || cp -aL "$path" "$TARGET_DIR/usr/share/licenses/network/"
done
find "$TARGET_DIR/usr/share/licenses/network" -type f -print -quit | grep -q . || die 'Missing firmware license notices'
(
    cd "$TARGET_DIR"
    find usr/lib/firmware usr/share/licenses/network -type f -print0 | sort -z | xargs -0 sha256sum
    find usr/lib -maxdepth 1 -type f -name '*.so*' -print0 | sort -z | xargs -0 sha256sum
) >> "$manifest"
for name in modules-load wifi-start wifi-event; do
    install -Dm755 "$PROJECT_DIR/scripts/network/$name" "$TARGET_DIR/usr/lib/cherry/$name"
done
install -Dm755 "$PROJECT_DIR/utils/cherry-wifi" "$TARGET_DIR/usr/bin/cherry-wifi"

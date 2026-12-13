#!/usr/bin/env bash
# Shared by the initial dependency check and the image installers.
network_tools=(kmod wpa_supplicant wpa_cli wpa_passphrase iw rfkill)
if [[ ${ROOTFS_PROFILE:-full} == full ]]; then
    network_tools+=(git ssh scp ssh-keygen)
fi

workstation_path=/usr/bin:/usr/sbin:/bin:/sbin
workstation_tools=(less nano vim htop top free watch vmstat lsof lsblk fdisk sfdisk blkid
    findmnt blockdev losetup partx wipefs mountpoint fallocate mkfs.ext4 e2fsck resize2fs
    dumpe2fs fsck mkfs.fat grub-install grub-mkimage grub-script-check flock
    lscpu file rsync unzip zstd jq rg hwclock zramctl mkswap swapon swapoff
    logger sysctl locale loadkeys setfont chvt openvt tput infocmp col
    getfacl setfacl getfattr setfattr
    tbl groff grotty troff nroff preconv soelim lsusb lspci openssl)
if [[ ${ENABLE_NET:-1} == 1 ]]; then
    workstation_tools+=(ip ss curl ssh-add ssh-agent sftp)
fi

check_image_tools() {
    local tool
    local -a missing=()
    if [[ ${ENABLE_NET:-1} == 1 ]]; then
        for tool in "${network_tools[@]}"; do
            type -ap "$tool" >/dev/null || missing+=("$tool")
        done
    fi
    if [[ ${ROOTFS_PROFILE:-full} == full ]]; then
        # Match the installer's restricted search path even on a developer host.
        local PATH=$workstation_path
        for tool in "${workstation_tools[@]}"; do
            type -ap "$tool" >/dev/null || missing+=("$tool")
        done
    fi
    if (( ${#missing[@]} )); then
        printf 'Missing image tools: %s\n' "${missing[*]}" >&2
        return 1
    fi
}

#!/usr/bin/env bash
# Native full-profile tools. Keep these out of the GNU package cache.
set -euo pipefail
: "${ROOTFS_DIR:?}" "${PROJECT_DIR:?}"
TARGET_DIR=$ROOTFS_DIR
die() { echo "[workstation] $*" >&2; exit 1; }
export PATH=/usr/bin:/usr/sbin:/bin:/sbin
bin=$TARGET_DIR/usr/bin
share=$TARGET_DIR/usr/share
lib=$TARGET_DIR/usr/lib
mkdir -p "$share/cherry" "$share/licenses/workstation"
manifest=$share/cherry/workstation-inputs.txt
: > "$manifest"
shopt -s nullglob
tools=(less nano vim htop top free watch vmstat lsof lsblk fdisk sfdisk blkid
    findmnt blockdev losetup partx wipefs mountpoint fallocate mkfs.ext4 e2fsck resize2fs
    dumpe2fs fsck mkfs.fat grub-install grub-mkimage grub-script-check flock
    lscpu file rsync unzip zstd jq rg hwclock zramctl mkswap swapon swapoff
    logger sysctl locale loadkeys setfont chvt openvt tput infocmp col
    getfacl setfacl getfattr setfattr
    tbl groff grotty troff nroff preconv soelim lsusb lspci openssl)
install -Dm644 "$PROJECT_DIR/scripts/system/slots" "$lib/cherry/slots"
install -m755 "$PROJECT_DIR"/scripts/system/cherry-* "$bin/"
if [[ ${ENABLE_NET:-1} == 1 ]]; then
    tools+=(ip ss curl ssh-add ssh-agent sftp)
fi
for extra in tmux tree; do
    if command -v "$extra" >/dev/null; then
        tools+=("$extra")
    else
        echo "Optional tool unavailable: $extra" | tee -a "$manifest"
    fi
done
# Use BusyBox man with groff to avoid a dependency on a host man-db database.
for tool in "${tools[@]}"; do
    path=$(command -v "$tool") || die "Missing input: $tool"
    rm -f "$bin/$tool"
    install -m755 "$path" "$bin/$tool"
    sha256sum "$path" >> "$manifest"
    for page in /usr/share/man/man[158]/"$tool".[158]*; do
        install -Dm644 "$page" "$TARGET_DIR$page"
    done
done
if [[ ! -x "$bin/tree" ]]; then
    install -m755 "$PROJECT_DIR/scripts/tree" "$bin/tree"
fi
ln -sfn busybox "$bin/man"
ln -sfn e2fsck "$bin/fsck.ext4"
ln -sfn mkfs.ext4 "$bin/mke2fs"
ln -sfn zstd "$bin/unzstd"
ln -sfn zstd "$bin/zstdcat"
for path in /usr/share/{terminfo,groff,vim,nano,kbd,zoneinfo} /usr/lib/grub/{i386-pc,x86_64-efi} \
    /usr/lib/gconv/{gconv-modules,gconv-modules.d,IBM850.so,CP1251.so,KOI8-R.so} \
    /usr/share/grub /usr/share/hwdata/{pci,usb}.ids /usr/share/file/misc/magic.mgc \
    /usr/share/misc/magic.mgc /usr/share/git/completion/git-{completion.bash,prompt.sh} \
    /usr/share/bash-completion/{bash_completion,completions/git} \
    /etc/mke2fs.conf /usr/lib/locale/C.utf8 /usr/share/man/man[157]/git*.[157]*; do
    [[ -e $path ]] || continue
    cp -a --parents "$path" "$TARGET_DIR"
done
if [[ -f /usr/share/bash-completion/bash_completion ]]; then
    cp -a /usr/share/bash-completion/completions "$share/bash-completion/"
fi
if [[ -f /usr/share/i18n/locales/ru_RU ]]; then
    mkdir -p "$lib/locale"
    localedef --no-archive -i ru_RU -f UTF-8 "$lib/locale/ru_RU.utf8"
fi
for pkg in bash-completion curl git vim nano procps-ng kbd groff gcc glibc python grub guile perl \
        gdb ninja cmake htop jq ripgrep tmux rsync ncurses zstd strace; do
    if [[ -d /usr/share/licenses/$pkg ]]; then
        cp -aL "/usr/share/licenses/$pkg" "$share/licenses/workstation/"
    elif [[ -f /usr/share/doc/$pkg/copyright ]]; then
        install -Dm644 "/usr/share/doc/$pkg/copyright" "$share/licenses/workstation/$pkg/copyright"
    fi
done
if [[ ${CHERRY_DEVEL:-0} == 1 ]]; then
    source "$PROJECT_DIR/scripts/install-devel.sh"
fi
source "$PROJECT_DIR/scripts/copy-libraries.sh"
copy_runtime_libraries
find "$lib" -maxdepth 1 -type f -name '*.so*' -print0 | sort -z | xargs -0 sha256sum >> "$manifest"

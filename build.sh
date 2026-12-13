#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$PROJECT_DIR/scripts/build-common.sh"
BUILD_DIR="${BUILD_DIR:-$PROJECT_DIR/build}"
ROOTFS_DIR="${ROOTFS_DIR:-$BUILD_DIR/rootfs}"
SOURCES_DIR="${SOURCES_DIR:-$BUILD_DIR/sources}"
HOST_TOOLS_DIR="${HOST_TOOLS_DIR:-$BUILD_DIR/host-tools}"
INITRAMFS="${INITRAMFS:-$BUILD_DIR/init.cpio.gz}"
ROOTFS_SFS="${ROOTFS_SFS:-$BUILD_DIR/rootfs.sfs}"
STAGING_DIR="${STAGING_DIR:-$BUILD_DIR/iso-staging}"

BOOT_INIT_SOURCE="$PROJECT_DIR/src/boot_init.c"
RUNTIME_INIT_SOURCE="$PROJECT_DIR/src/init.c"
ROOTFS_SCRIPT="$PROJECT_DIR/rootfs.sh"
KERNEL_VERSION="${KERNEL_VERSION:-7.0.10}"
KERNEL_DIR_DEFAULT="$PROJECT_DIR/kernel/linux-$KERNEL_VERSION"
KERNEL_DIR="${KERNEL_DIR:-$KERNEL_DIR_DEFAULT}"
KERNEL_TARBALL_URL="${KERNEL_TARBALL_URL:-https://cdn.kernel.org/pub/linux/kernel/v${KERNEL_VERSION%%.*}.x/linux-${KERNEL_VERSION}.tar.xz}"
KERNEL_TARBALL_SHA256="${KERNEL_TARBALL_SHA256:-094977eb62c20e3d1939fe81a92958a1f987f339446e532fa86963b2804e32dc}"
KERNEL_CONFIG="$PROJECT_DIR/cherry.config"
KERNEL_IMAGE="$KERNEL_DIR/arch/x86/boot/bzImage"
LIMINE_DIR="$PROJECT_DIR/tools/limine-src"

SQUASHFS_TOOLS_VERSION="4.6.1"
SQUASHFS_TOOLS_SHA256="9c4974e07c61547dae14af4ed1f358b7d04618ae194e54d6be72ee126f0d2f53"
XORRISO_VERSION="1.5.6.pl02"
XORRISO_SHA256="786f9f5df9865cc5b0c1fecee3d2c0f5e04cab8c9a859bd1c9c7ccd4964fdae1"

ENABLE_BUSYBOX="${ENABLE_BUSYBOX:-0}"
ENABLE_NET="${ENABLE_NET:-1}"
REBUILD_ROOTFS="${REBUILD_ROOTFS:-0}"
CMDLINE_EXTRA="${CMDLINE_EXTRA:-}"

for var in BUILD_DIR ROOTFS_DIR SOURCES_DIR HOST_TOOLS_DIR INITRAMFS ROOTFS_SFS STAGING_DIR KERNEL_DIR; do
    printf -v "$var" '%s' "$(absolute_path "${!var}")"
done
KERNEL_IMAGE="$KERNEL_DIR/arch/x86/boot/bzImage"
THREADS="${THREADS:-$(nproc)}"
export ENABLE_BUSYBOX ENABLE_NET BUILD_DIR ROOTFS_DIR SOURCES_DIR THREADS REBUILD_ROOTFS
export ROOTFS_PROFILE="${ROOTFS_PROFILE:-full}" CHERRY_DEVEL="${CHERRY_DEVEL:-0}"

log()  { printf '\033[1;34m[BUILD]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"; }
[[ $CHERRY_DEVEL == 0 || ( $CHERRY_DEVEL == 1 && $ROOTFS_PROFILE == full ) ]] ||
    die "CHERRY_DEVEL=1 requires the full profile"
init_cc=gcc
if [[ -n ${CHERRY_TOOLCHAIN_DIR:-} ]]; then
    cross_root=$(realpath -e "$CHERRY_TOOLCHAIN_DIR")
    init_cc="$cross_root/tools/bin/x86_64-lfs-linux-gnu-gcc"
    [[ -s $cross_root/.complete && -x $init_cc && $("$init_cc" -print-sysroot) == "$cross_root" ]] ||
        die "Incomplete or relocated cross toolchain at $cross_root"
fi

verify_sha256() {
    local file="$1" expected="$2"

    printf '%s  %s\n' "$expected" "$file" | sha256sum -c --status - \
        || die "Checksum mismatch for $(basename "$file"); remove it and retry"
}

# Download url to dest unless a valid copy is already cached there.
fetch_source() {
    local url="$1" dest="$2" sha="$3"

    if [[ -f "$dest" ]]; then
        verify_sha256 "$dest" "$sha"
        log "Using cached $(basename "$dest")"
        return 0
    fi

    log "Downloading $(basename "$dest")"
    wget -q --tries=3 --timeout=60 -O "$dest.part" "$url" \
        || die "$(basename "$dest"): download failed: $url"
    mv "$dest.part" "$dest"
    verify_sha256 "$dest" "$sha"
}

VERSION_FILE="$PROJECT_DIR/VERSION"
[[ -f "$VERSION_FILE" ]] || die "Missing version file: $VERSION_FILE"
CHERRY_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
[[ "$CHERRY_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]] || \
    die "Invalid Cherry Linux version: $CHERRY_VERSION"
OUTPUT_ISO="$(absolute_path "${OUTPUT_ISO:-$BUILD_DIR/cherrylinux-v${CHERRY_VERSION}.iso}")"

cleanup() {
    rm -rf "$STAGING_DIR"
}

for cmd in depmod gcc cpio make tar wget nproc chmod cp rm find install tr sha256sum cut readelf grep realpath flock gzip; do
    need "$cmd"
done

if [[ "$ENABLE_NET" == 1 ]]; then
    for cmd in kmod iw rfkill wpa_supplicant wpa_cli wpa_passphrase; do need "$cmd"; done
fi

[[ -f "$ROOTFS_SCRIPT" ]] || die "Missing $ROOTFS_SCRIPT"
[[ -f "$BOOT_INIT_SOURCE" ]] || die "Missing $BOOT_INIT_SOURCE"
[[ -f "$RUNTIME_INIT_SOURCE" ]] || die "Missing $RUNTIME_INIT_SOURCE"
[[ -f "$KERNEL_CONFIG" ]] || die "Missing kernel config: $KERNEL_CONFIG"
[[ -f "$LIMINE_DIR/limine.c" ]] || die "Missing Limine host tool source"
[[ -f "$LIMINE_DIR/limine-bios.sys" ]] || die "Missing Limine BIOS binary"
[[ -f "$LIMINE_DIR/limine-bios-cd.bin" ]] || die "Missing Limine BIOS CD binary"
[[ -f "$LIMINE_DIR/limine-uefi-cd.bin" ]] || die "Missing Limine UEFI CD binary"

mkdir -p "$BUILD_DIR" "$HOST_TOOLS_DIR/bin" "$HOST_TOOLS_DIR/src" "$SOURCES_DIR"
exec 9>"$BUILD_DIR/.build.lock"
flock -n 9 || die "Another image build is running"
STAGING_DIR="$(mktemp -d "$BUILD_DIR/iso-staging.XXXXXX")"
trap cleanup EXIT
export PATH="$HOST_TOOLS_DIR/bin:$PATH"
gcc -O2 "$LIMINE_DIR/limine.c" -o "$HOST_TOOLS_DIR/bin/limine"
"$HOST_TOOLS_DIR/bin/limine" --version >/dev/null

build_kernel() {
    if [[ ! -d "$KERNEL_DIR" ]]; then
        [[ "$KERNEL_DIR" == "$KERNEL_DIR_DEFAULT" ]] || \
            die "KERNEL_DIR=$KERNEL_DIR does not exist (auto-download supports only the default path)"

        log "Kernel source tree not found; fetching Linux $KERNEL_VERSION"
        local tarball="$SOURCES_DIR/linux-$KERNEL_VERSION.tar.xz"
        fetch_source "$KERNEL_TARBALL_URL" "$tarball" "$KERNEL_TARBALL_SHA256"
        mkdir -p "$(dirname "$KERNEL_DIR")"
        tar -xf "$tarball" -C "$(dirname "$KERNEL_DIR")"
    fi

    log "Installing Cherry kernel config"
    cp "$KERNEL_CONFIG" "$KERNEL_DIR/.config"

    log "Normalizing kernel config"
    make -C "$KERNEL_DIR" olddefconfig >/dev/null

    log "Building Linux $KERNEL_VERSION"
    make -C "$KERNEL_DIR" -j"${THREADS:-$(nproc)}" bzImage modules

    [[ -f "$KERNEL_IMAGE" ]] || die "Kernel build finished but bzImage was not produced: $KERNEL_IMAGE"
}

build_mksquashfs() {
    if command -v mksquashfs >/dev/null 2>&1; then
        return
    fi

    log "mksquashfs not found; building SquashFS tools $SQUASHFS_TOOLS_VERSION in $HOST_TOOLS_DIR"
    local src_root="$HOST_TOOLS_DIR/src/squashfs-tools-$SQUASHFS_TOOLS_VERSION"
    local archive="$HOST_TOOLS_DIR/src/squashfs-tools-$SQUASHFS_TOOLS_VERSION.tar.gz"

    fetch_source \
        "https://github.com/plougher/squashfs-tools/archive/refs/tags/$SQUASHFS_TOOLS_VERSION.tar.gz" \
        "$archive" "$SQUASHFS_TOOLS_SHA256"

    rm -rf "$src_root"
    tar -xf "$archive" -C "$HOST_TOOLS_DIR/src"

    make -C "$src_root/squashfs-tools" \
        GZIP_SUPPORT=1 XZ_SUPPORT=0 LZO_SUPPORT=0 LZ4_SUPPORT=0 ZSTD_SUPPORT=0 \
        mksquashfs >/dev/null

    install -Dm755 \
        "$src_root/squashfs-tools/mksquashfs" \
        "$HOST_TOOLS_DIR/bin/mksquashfs"
}

build_xorriso() {
    if command -v xorriso >/dev/null 2>&1; then
        return
    fi

    log "xorriso not found; building xorriso $XORRISO_VERSION in $HOST_TOOLS_DIR"
    local src_dir="$HOST_TOOLS_DIR/src/xorriso"
    local archive="$HOST_TOOLS_DIR/src/xorriso-$XORRISO_VERSION.tar.gz"

    fetch_source "https://ftp.gnu.org/gnu/xorriso/xorriso-$XORRISO_VERSION.tar.gz" \
        "$archive" "$XORRISO_SHA256"

    rm -rf "$src_dir"
    mkdir -p "$src_dir"
    tar -xf "$archive" -C "$src_dir" --strip-components=1

    pushd "$src_dir" >/dev/null
    ./configure --prefix="$HOST_TOOLS_DIR" --disable-shared --enable-static >/dev/null
    make -j"${THREADS:-$(nproc)}" >/dev/null
    make install >/dev/null
    popd >/dev/null
}

build_kernel
build_mksquashfs
build_xorriso
need mksquashfs
need xorriso

source "$PROJECT_DIR/scripts/rootfs-cache.sh"
ROOTFS_INPUT_HASH="$(rootfs_input_hash)"
ROOTFS_CACHED_HASH=""
if [[ -f "$ROOTFS_DIR/.cherry-build-inputs" ]]; then
    ROOTFS_CACHED_HASH="$(cat "$ROOTFS_DIR/.cherry-build-inputs")"
fi

if [[ ! -x "$ROOTFS_DIR/bin/sh" || "$REBUILD_ROOTFS" == "1" || $ROOTFS_PROFILE == full || \
      "$ROOTFS_CACHED_HASH" != "$ROOTFS_INPUT_HASH" ]]; then
    log "Building rootfs"
    CHERRY_VERSION="$CHERRY_VERSION" "$ROOTFS_SCRIPT"
else
    log "Using existing rootfs at $ROOTFS_DIR"
    log "Set REBUILD_ROOTFS=1 to rebuild it from scratch"
fi

[[ -x "$ROOTFS_DIR/bin/sh" ]] || die "rootfs/bin/sh is missing or not executable"
[[ -f "$ROOTFS_DIR/etc/os-release" ]] || die "rootfs/etc/os-release is missing"

log "Installing kernel modules"
need depmod
rm -rf "$ROOTFS_DIR/usr/lib/modules"
make -C "$KERNEL_DIR" INSTALL_MOD_PATH="$ROOTFS_DIR" INSTALL_MOD_STRIP=1 modules_install >/dev/null
kernel_release="$(make -s -C "$KERNEL_DIR" kernelrelease)"
rm -f "$ROOTFS_DIR/lib/modules/$kernel_release/build" "$ROOTFS_DIR/lib/modules/$kernel_release/source"
depmod -b "$ROOTFS_DIR" "$kernel_release"
if [[ "$ENABLE_NET" == 1 ]]; then
    PROJECT_DIR="$PROJECT_DIR" ROOTFS_DIR="$ROOTFS_DIR" bash "$PROJECT_DIR/scripts/install-network.sh"
fi
if [[ $ROOTFS_PROFILE == full ]]; then
    PROJECT_DIR="$PROJECT_DIR" ROOTFS_DIR="$ROOTFS_DIR" HOST_TOOLS_DIR="$HOST_TOOLS_DIR" \
        bash "$PROJECT_DIR/scripts/install-workstation.sh"
    if [[ $CHERRY_DEVEL == 1 ]]; then
        log "Installing Linux API headers from the Cherry kernel"
        make -C "$KERNEL_DIR" -j"$THREADS" INSTALL_HDR_PATH="$STAGING_DIR/api" headers_install >/dev/null
        cp -a "$STAGING_DIR/api/include/." "$ROOTFS_DIR/usr/include/"
        rm -rf "$STAGING_DIR/api"
    fi
fi

[[ -x "$ROOTFS_DIR/usr/bin/busybox" ]] || die "rootfs is missing BusyBox"
if readelf -l "$ROOTFS_DIR/usr/bin/busybox" | grep 'INTERP' >/dev/null; then
    die "BusyBox must be statically linked to run in the initramfs"
fi

log "Compiling static Cherry bootstrap init with $init_cc"
BOOT_INIT_BINARY="$BUILD_DIR/boot-init"
"$init_cc" -static -std=gnu11 -Os -Wall -Wextra -Wpedantic \
    "$BOOT_INIT_SOURCE" -o "$BOOT_INIT_BINARY"

log "Compiling static Cherry runtime init"
RUNTIME_INIT_BINARY="$BUILD_DIR/runtime-init"
"$init_cc" -static -std=gnu11 -Os -Wall -Wextra -Wpedantic \
    "$RUNTIME_INIT_SOURCE" -o "$RUNTIME_INIT_BINARY"

log "Compiling static RAM shutdown helper"
"$init_cc" -static -std=gnu11 -Os -Wall -Wextra -Wpedantic \
    "$PROJECT_DIR/src/shutdown.c" -o "$BUILD_DIR/shutdown-helper"
install -Dm755 "$BUILD_DIR/shutdown-helper" "$ROOTFS_DIR/usr/lib/cherry/shutdown"
rm -f "$BUILD_DIR/shutdown-helper"
log "Installing runtime init into rootfs"
install -Dm755 "$RUNTIME_INIT_BINARY" "$ROOTFS_DIR/usr/sbin/init"

log "Building SquashFS image"
rm -f "$ROOTFS_SFS.tmp"
mksquashfs "$ROOTFS_DIR" "$ROOTFS_SFS.tmp" \
    -comp gzip \
    -action 'guid(0,0)@true' \
    -action 'guid(1000,1000)@pathname(/home/cherry)||subpathname(/home/cherry)' \
    -no-xattrs \
    -noappend >/dev/null
mv -f "$ROOTFS_SFS.tmp" "$ROOTFS_SFS"

log "Packing initramfs"
rm -f "$INITRAMFS.tmp"
INITRAMFS_STAGE="$BUILD_DIR/initramfs-stage"
rm -rf "$INITRAMFS_STAGE"
mkdir -p "$INITRAMFS_STAGE/bin"
install -Dm755 "$BOOT_INIT_BINARY" "$INITRAMFS_STAGE/init"
# The bootstrap init needs blkid to resolve the persistence store by
# label/UUID before the rootfs is live (no udev/mdev symlinks exist yet).
install -Dm755 "$ROOTFS_DIR/usr/bin/busybox" "$INITRAMFS_STAGE/bin/busybox"
cpio_files=(init bin bin/busybox)
# The built-in i915 driver can probe before the SquashFS is mounted.
for fw in "${FIRMWARE_DIR:-/usr/lib/firmware}"/i915/{adlp_guc_70,adlp_dmc,tgl_huc}.bin{,.zst,.xz}; do
    [[ -f $fw ]] || continue
    name="lib/firmware/i915/${fw##*/}"
    install -Dm644 "$fw" "$INITRAMFS_STAGE/$name"
    cpio_files+=("$name")
done
(
    cd "$INITRAMFS_STAGE"
    printf '%s\n' "${cpio_files[@]}" | cpio -o -H newc --owner=0:0 --reproducible
) | gzip -9 -n > "$INITRAMFS.tmp"
mv -f "$INITRAMFS.tmp" "$INITRAMFS"
rm -rf "$INITRAMFS_STAGE" "$BOOT_INIT_BINARY" "$RUNTIME_INIT_BINARY"

log "Creating ISO staging directory"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR/boot"

cp "$KERNEL_IMAGE" "$STAGING_DIR/boot/bzImage"
cp "$INITRAMFS" "$STAGING_DIR/boot/init.cpio.gz"
cp "$ROOTFS_SFS" "$STAGING_DIR/boot/rootfs.sfs"
printf 'cherry-x86_64-v1 %s\n' "$CHERRY_VERSION" > "$STAGING_DIR/boot/cherry-release"
(cd "$STAGING_DIR/boot" && sha256sum bzImage init.cpio.gz rootfs.sfs cherry-release > SHA256SUMS)
cp "$LIMINE_DIR/limine-bios.sys" "$STAGING_DIR/"
cp "$LIMINE_DIR/limine-bios-cd.bin" "$STAGING_DIR/"
cp "$LIMINE_DIR/limine-uefi-cd.bin" "$STAGING_DIR/"

KERNEL_CMDLINE="loglevel=4 console=tty0"
if [[ -n "$CMDLINE_EXTRA" ]]; then
    KERNEL_CMDLINE+=" $CMDLINE_EXTRA"
fi
log "Kernel cmdline: $KERNEL_CMDLINE"

{
    printf 'timeout: 5\ndefault_entry: 1\n'
    for mode in Live Persistent Rescue Debug; do
        extra=""
        case "$mode" in
            Persistent) extra="cherry.persist" ;;
            Rescue) extra="cherry.rescue" ;;
            Debug) extra="cherry.debug loglevel=7" ;;
        esac
        printf '\n/Cherry Linux %s - %s\n' "$CHERRY_VERSION" "$mode"
        printf '    protocol: linux\n    kernel_path: boot():/boot/bzImage\n'
        printf '    module_path: boot():/boot/init.cpio.gz\n    cmdline: %s %s\n' "$KERNEL_CMDLINE" "$extra"
    done
} > "$STAGING_DIR/limine.conf"
# Also support tools which extract the ISO onto a FAT USB filesystem.
install -Dm644 "$LIMINE_DIR/BOOTX64.EFI" "$STAGING_DIR/EFI/BOOT/BOOTX64.EFI"

log "Packaging ISO"
rm -f "$OUTPUT_ISO.tmp"
xorriso -as mkisofs \
    -iso-level 3 \
    -R -J -joliet-long \
    -V CHERRYLINUX \
    -b limine-bios-cd.bin \
    -no-emul-boot -boot-load-size 4 -boot-info-table \
    --efi-boot limine-uefi-cd.bin \
    -efi-boot-part --efi-boot-image --protective-msdos-label \
    "$STAGING_DIR" -o "$OUTPUT_ISO.tmp" >/dev/null

log "Installing Limine BIOS boot record"
"$HOST_TOOLS_DIR/bin/limine" bios-install "$OUTPUT_ISO.tmp"
mv -f "$OUTPUT_ISO.tmp" "$OUTPUT_ISO"
(cd "$(dirname "$OUTPUT_ISO")"; sha256sum "$(basename "$OUTPUT_ISO")") > "$OUTPUT_ISO.sha256"

log "ISO ready: $OUTPUT_ISO"
ls -lh "$OUTPUT_ISO"

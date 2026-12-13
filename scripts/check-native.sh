#!/usr/bin/env bash
# Exercise the shipped development tools with only Cherry's filesystem visible.
set -euo pipefail
base=$(cd "$(dirname "$0")/.." && pwd)
out=$(realpath -e "${BUILD_DIR:-$base/build}")
root=$(realpath -e "${ROOTFS_DIR:-$out/rootfs}")
cache=$(realpath -e "${SOURCES_DIR:-$out/sources}")
[[ -x $root/usr/bin/gcc && $root != / ]] || { echo "Build with CHERRY_DEVEL=1 first" >&2; exit 1; }
command -v bwrap >/dev/null || { echo "Install bubblewrap on the builder" >&2; exit 1; }
exec 9>"$out/.build.lock"
flock -n 9 || { echo 'Image build in progress' >&2; exit 1; }
temp=$(mktemp -d "$out/native.XXXXXXXX")
trap 'rm -rf -- "$temp"' EXIT
mkdir "$temp/in" "$temp/work"
for pkg in make bzip2 tar; do
    IFS='|' read -r _ url sha _ < <(grep -F "\"$pkg|" "$base/rootfs.sh")
    file=${url##*/}
    cp "$cache/$file" "$temp/in/$pkg.archive"
    printf '%s  %s\n' "$sha" "$temp/in/$pkg.archive" | sha256sum -c -
done
cp "$base/scripts/tar-acl.sed" "$temp/in/"
cp "$base"/src/{init,boot_init,shutdown}.c "$temp/in/"
# The output tree is read-only, /mnt and /tmp are disposable. No host
# compiler, headers, libraries, or environment are passed into the test.
bwrap --unshare-user --unshare-pid --unshare-ipc --die-with-parent \
    --ro-bind "$root" / --dev /dev --proc /proc --tmpfs /tmp \
    --ro-bind "$temp/in" /tmp/input --bind "$temp/work" /mnt --chdir /mnt \
    --clearenv --setenv PATH /usr/bin:/usr/sbin:/bin:/sbin --setenv LC_ALL C \
    --setenv HOME /tmp --setenv THREADS "${THREADS:-4}" -- /bin/bash -euo pipefail <<'NATIVE'
for program in init boot_init shutdown; do
    gcc -static -std=gnu11 -Wall -Wextra -Werror -Os "/tmp/input/$program.c" -o "$program"
done
echo 'PASS static Cherry programs'
mkdir make bzip2 tar
tar -xf /tmp/input/bzip2.archive -C bzip2 --strip-components=1
make -C bzip2 -j"$THREADS" CFLAGS="-O2 -std=gnu17 -fPIC" all
echo 'PASS bzip2 sample suite'
tar -xf /tmp/input/make.archive -C make --strip-components=1
cd make
./configure --prefix=/usr
make -j"$THREADS"
make check
echo 'PASS GNU Make regression suite'
cd /mnt/tar
tar -xf /tmp/input/tar.archive --strip-components=1
sed -Ei -f /tmp/input/tar-acl.sed src/xattrs.c
CFLAGS="-O2 -std=gnu17" ./configure --prefix=/usr --with-xattrs --with-posix-acls
grep -q '^#define HAVE_POSIX_ACLS ' config.h
grep -q '^#define HAVE_XATTRS ' config.h
make -j"$THREADS"
make check TESTSUITEFLAGS='-k xattrs' | tee check.log
for feature in acls xattrs; do
    grep -Eq "$feature: basic functionality +ok" check.log
done
echo 'PASS GNU Tar ACL and xattr tests'
NATIVE

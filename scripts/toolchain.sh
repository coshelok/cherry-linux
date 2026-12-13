#!/usr/bin/env bash
# First-pass x86_64 cross compiler. Never install to the host or to the live root.
set -euo pipefail
export LC_ALL=C PATH=/usr/bin:/bin
unset CC CXX CFLAGS CXXFLAGS CPPFLAGS LDFLAGS LD_LIBRARY_PATH LIBRARY_PATH \
      C_INCLUDE_PATH CPLUS_INCLUDE_PATH CPATH GCC_EXEC_PREFIX CONFIG_SITE MAKEFLAGS
umask 022
base=$(cd "$(dirname "$0")/.." && pwd)
out=$(realpath -m "${BUILD_DIR:-$base/build}")
cache=$(realpath -m "${SOURCES_DIR:-$out/sources}")
jobs=${THREADS:-4}
action=${1:-build}
case $action in check|fetch|headers|build) ;; *) echo 'Usage: toolchain.sh check|fetch|headers|build' >&2; exit 2 ;; esac
[[ $jobs =~ ^[1-9][0-9]*$ && $(uname -m) == x86_64 ]] || exit 2
mkdir -p "$cache" "$out"
exec 9>"$out/.toolchain.lock"
flock -n 9 || { echo "Toolchain build already running" >&2; exit 1; }
scratch=$(mktemp -d "$out/.bootstrap.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
fail() { echo "toolchain: $*" >&2; exit 1; }
verify() {
    local actual
    actual=$("${1}sum" < "$3")
    [[ ${actual%% *} == "$2" ]]
}
missing=0
while read -r alg digest url; do
    [[ -n $alg && $alg != '#'* ]] || continue
    name=${url##*/}
    if [[ $action == headers && $name != linux-* ]]; then continue; fi
    case $alg in
        sha256|sha512) ;;
        md5) [[ $url == https://www.linuxfromscratch.org/patches/lfs/13.1/glibc-*.patch ]] || exit 2 ;;
        *) fail "Unknown checksum $alg" ;;
    esac
    file="$cache/$name"
    if [[ ! -e $file && ! -L $file && $action != check && ${OFFLINE:-0} != 1 ]]; then
        echo "Fetching $name"
        curl --fail --show-error --silent --location --proto '=https' --proto-redir '=https' \
            --connect-timeout 15 --retry 1 -o "$scratch/$name" "$url"
        verify "$alg" "$digest" "$scratch/$name" || fail "Bad download: $name"
        mv -n "$scratch/$name" "$file"
    fi
    if [[ ! -f $file ]]; then
        echo "Missing: $file" >&2
        missing=1
        continue
    fi
    verify "$alg" "$digest" "$file" || fail "Checksum mismatch: $file"
    echo "Verified $name"
    sha256sum "$file" >> "$scratch/verified"
done < "$base/scripts/toolchain.inputs"
[[ $missing == 0 ]] || fail "Incomplete source cache"
case $action in check|fetch) exit 0 ;; esac

# A separate kernel source tree keeps the running image build untouched.
headers() {
    local dest=$1
    mkdir "$scratch/linux"
    tar -xf "$cache/linux-7.0.10.tar.xz" -C "$scratch/linux" --strip-components=1
    make -s -C "$scratch/linux" -j"$jobs" ARCH=x86 INSTALL_HDR_PATH="$dest/usr" headers_install
    test -s "$dest/usr/include/asm/unistd.h"
    grep -q '^#define LINUX_VERSION_CODE 458762$' "$dest/usr/include/linux/version.h"
}
if [[ $action == headers ]]; then
    headers "$scratch/sysroot"
    source "$base/scripts/build-common.sh"
    PROJECT_DIR=$base
    cp "$scratch/verified" "$scratch/sysroot/.cherry-build-inputs"
    publish_tree "$scratch/sysroot" "$out/kernel-api"
    echo "Linux API installed in $out/kernel-api"
    exit
fi

# Versions and checksums, recipe, and host compiler identify the immutable prefix.
[[ $out != *[[:space:]]* && $out != *:* ]] || fail "Invalid compiler prefix: $out"
identity=$(
    { sha256sum "$0" "$base/scripts/toolchain.inputs" "$(command -v gcc)" "$(command -v ld)"
      gcc -dumpmachine; gcc -dumpfullversion; cat "$scratch/verified"; } | sha256sum | cut -d' ' -f1
)
target=x86_64-lfs-linux-gnu
if [[ -f $out/toolchain/.complete && $(cat "$out/toolchain/.complete") == "$identity" &&
      -x $out/toolchain/tools/bin/$target-gcc ]]; then
    echo "Already built $out/toolchain"
    exit
fi
[[ ! -e $out/toolchain || -L $out/toolchain ]] || fail "Refusing to overwrite $out/toolchain"
# GCC embeds its configured prefix. Keep that real path stable when switching the link.
root=$(mktemp -d "$out/sysroot.XXXXXXXX")
trap 'rm -rf -- "$scratch"; if [[ ! -f $root/.complete ]]; then rm -rf -- "$root"; fi' EXIT
mkdir -p "$root"/{etc,var,lib64,tools,usr/{bin,sbin,lib}}
for d in bin sbin lib; do ln -s "usr/$d" "$root/$d"; done
export PATH="$root/tools/bin:$PATH"
unpack() {
    mkdir "$scratch/$2"
    tar -xf "$cache/$1.tar.xz" -C "$scratch/$2" --strip-components=1
}
compile() {
    local src=$1
    shift
    mkdir "$scratch/$src/build"
    cd "$scratch/$src/build"
    ../configure "$@"
    make -j"$jobs"
    make install
}
echo 'Building Binutils (pass 1)'
unpack binutils-2.47 binutils
compile binutils --prefix="$root/tools" --target="$target" --with-sysroot="$root" \
    --disable-nls --enable-gprofng=no --disable-werror --enable-new-dtags --enable-default-hash-style=gnu
echo 'Building GCC (pass 1)'
unpack gcc-16.2.0 gcc
unpack gmp-6.3.0 gcc/gmp
unpack mpfr-4.2.2 gcc/mpfr
unpack mpc-1.4.1 gcc/mpc
sed -i '/m64=/s/lib64/lib/' "$scratch/gcc/gcc/config/i386/t-linux64"
compile gcc --target="$target" --prefix="$root/tools" --with-sysroot="$root" \
    --with-glibc-version=2.44 --with-newlib --without-headers --enable-default-pie \
    --enable-default-ssp --disable-fixincludes --disable-nls --disable-shared \
    --disable-multilib --disable-threads --disable-libatomic --disable-libgomp \
    --disable-libquadmath --disable-libssp --disable-libvtv --disable-libstdcxx --enable-languages=c,c++
cc="$root/tools/bin/$target-gcc"
include=$("$cc" -print-file-name=include)
[[ $include == "$root/tools/"* ]] || fail "Unexpected GCC include path"
cat "$scratch/gcc/gcc"/{limitx,glimits,limity}.h > "$include/limits.h"
headers "$root"
echo 'Building Glibc'
for link in ld-linux-x86-64.so.2 ld-lsb-x86-64.so.3; do
    ln -s ../lib/ld-linux-x86-64.so.2 "$root/lib64/$link"
done
unpack glibc-2.44 glibc
cd "$scratch/glibc"
for diff in glibc-fhs-1.patch glibc-2.44-upstream_fixes-1.patch; do
    patch --batch --fuzz=0 -Np1 < "$cache/$diff"
done
mkdir build
cd build
echo 'rootsbindir=/usr/sbin' > configparms
../configure --prefix=/usr --host="$target" --build="$(../scripts/config.guess)" \
    --disable-nscd libc_cv_slibdir=/usr/lib --enable-kernel=5.10
make -j"$jobs"
make DESTDIR="$root" install
sed -i '/RTLDLIST=/s@/usr@@g' "$root/usr/bin/ldd"
echo 'Building target libstdc++'
unpack gcc-16.2.0 libstdcpp
cd "$scratch/libstdcpp"
mkdir build
cd build
../libstdc++-v3/configure --host="$target" --build="$(../config.guess)" CXX="$cc" \
    --prefix=/usr --disable-multilib --disable-nls --disable-libstdcxx-pch \
    --with-gxx-include-dir="/tools/$target/include/c++/16.2.0"
make -j"$jobs"
make DESTDIR="$root" install
rm -f "$root"/usr/lib/lib{stdc++{,exp,fs},supc++}.la

# Only expose a toolchain after it can link and run code with its own libc.
cd "$scratch"
[[ $("$cc" -print-sysroot) == "$root" ]] || fail 'Wrong sysroot'
for item in crt1.o libc.a libstdc++.a; do
    path=$("$cc" -print-file-name="$item")
    [[ -s $path && $(realpath -e "$path") == "$root/"* ]] || fail "Missing or foreign library: $item"
done
printf '#include <stdio.h>\nint main(void){puts("Cherry");}\n' | "$cc" -x c - -o probe
"$target-readelf" -l probe | grep -F '/lib64/ld-linux-x86-64.so.2'
"$root/lib64/ld-linux-x86-64.so.2" --inhibit-cache --library-path "$root/usr/lib" ./probe | grep -Fx Cherry
printf '#include <iostream>\nint main(){std::cout << "Cherry C++";}\n' |
    "$target-g++" -static -x c++ - -o probe-cpp
[[ $(./probe-cpp) == 'Cherry C++' ]] || fail 'C++ probe failed'
for name in boot_init init shutdown; do
    "$cc" -static -Os -std=gnu11 "$base/src/$name.c" -o "$scratch/$name"
done
cp verified "$root/source-sha256"
printf '%s\n' "$identity" > "$root/.complete"
ln -s "${root##*/}" "$scratch/current"
mv -Tf "$scratch/current" "$out/toolchain"
echo "Verified $out/toolchain"

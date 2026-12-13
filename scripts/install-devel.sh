#!/usr/bin/env bash
# Sourced by install-workstation.sh on native x86-64 glibc builders.
for tool in gcc g++ cpp ar as ld nm objcopy objdump ranlib readelf strip strings \
            addr2line size c++filt cmake ctest ninja pkg-config gdb strace python3 ldd \
            bc bison flex m4 perl cpio xorriso; do
    path=$(command -v "$tool") || die "Missing development input: $tool"
    install -Dm755 "$path" "$bin/$tool"
    sha256sum "$path" >> "$manifest"
done
ln -sfn gcc "$bin/cc"
ln -sfn g++ "$bin/c++"
ln -sfn python3 "$bin/python"
if [[ -x $bin/kmod ]]; then ln -sfn kmod "$bin/depmod"; fi
if [[ -x ${HOST_TOOLS_DIR:-}/bin/mksquashfs ]]; then
    install -m755 "$HOST_TOOLS_DIR/bin/mksquashfs" "$bin/mksquashfs"
else
    install -m755 "$(command -v mksquashfs)" "$bin/mksquashfs"
fi
gccdir=$(dirname "$(gcc -print-libgcc-file-name)")
[[ $gccdir == /usr/lib/gcc/* ]] || die "Unsupported GCC layout: $gccdir"
mkdir -p "$TARGET_DIR$gccdir"
for item in "$gccdir"/{*.o,*.a,*.so,cc1,cc1plus,collect2,lto1,lto-wrapper,include,include-fixed}; do
    [[ ! -e $item ]] || cp -a "$item" "$TARGET_DIR$gccdir/"
done
# Retain our package headers. build.sh installs kernel UAPI separately.
for item in /usr/include/{*.h,acl,attr,bits,gnu,sys,net,netinet,arpa,netpacket,netipx,scsi,netax25,netrom,protocols,rpc,rpcsvc,c++,openssl,elfutils,x86_64-linux-gnu}; do
    [[ ! -e $item || -e $TARGET_DIR$item ]] || cp -a "$item" "$TARGET_DIR/usr/include/"
done
for name in crt1.o Scrt1.o rcrt1.o crti.o crtn.o libc.so libc_nonshared.a libm.so \
            libmvec.so.1 libstdc++.so.6 libgcc_s.so.1 libpthread.a libdl.a librt.a \
            libatomic.so.1 libgomp.so.1 libz.so.1 libthread_db.so.1 libc.a libm.a \
            libmvec.a libresolv.a libutil.a; do
    path=$(gcc -print-file-name="$name")
    [[ -f $path ]] || die "Missing GCC runtime: $name"
    [[ -e $lib/$name ]] || install -m644 "$path" "$lib/$name"
done
for path in /usr/lib/libm-*.a /usr/lib/{libssl,libcrypto,libelf,libdw}.so; do
    install -m644 "$path" "$lib/"
done
for name in libatomic libgomp libz; do ln -sfn "$name.so.1" "$lib/$name.so"; done
for name in libacl libattr; do ln -sfn "$name.so.1" "$lib/$name.so"; done
ln -sfn libstdc++.so.6 "$lib/libstdc++.so"
ln -sfn libgcc_s.so.1 "$lib/libgcc_s.so"
for name in libstdc++ libatomic libgomp; do
    ln -sfn "../../../$name.so" "$TARGET_DIR$gccdir/$name.so"
done
for path in /usr/share/cmake*/{Modules,Templates} /usr/share/gdb /usr/lib/bfd-plugins \
    /usr/share/guile /usr/lib/guile /usr/share/bison /usr/lib/perl5/*/core_perl /usr/share/perl5/core_perl \
    /usr/lib/pkgconfig/{libelf,openssl,libcrypto,libssl,zlib}.pc; do
    [[ ! -e $path ]] || cp -a --parents "$path" "$TARGET_DIR"
done
py=$(python3 -c 'import sysconfig; print(sysconfig.get_path("stdlib"))')
[[ $py == /usr/lib/python3.* ]] || die "Unsupported Python layout: $py"
mkdir -p "$TARGET_DIR$py"
tar -C "$py" --exclude=site-packages --exclude=dist-packages --exclude=__pycache__ \
    --exclude=test --exclude=tests --exclude=tkinter --exclude='_tkinter*' \
    --exclude=idlelib --exclude=turtledemo -cf - . | tar -C "$TARGET_DIR$py" -xf -
printf 'Development toolchain: %s\n' "$(gcc --version | head -1)" >> "$manifest"

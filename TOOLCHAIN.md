# Building the Cherry toolchain

The regular image build uses the host GCC, libc and runtime dependencies.
`CHERRY_DEVEL=1` also installs native developer tools into the image. Test
those tools in the read-only Cherry filesystem with `make check-native`.

The experimental cross build follows the sequence in
[LFS 13.1 chapter 5](https://www.linuxfromscratch.org/lfs/view/13.1-systemd/chapter05/chapter05.html).
It targets `x86_64-lfs-linux-gnu` on x86-64 Linux. It builds Binutils, GCC
with GMP, MPFR and MPC, installs the Linux API headers, builds Glibc and
then libstdc++. Cherry uses its own Linux 7.0.10 headers and installs under
a private directory. No root privileges or host installation are needed.

## Reproduce the build

Start from the repository root with GNU build tools, C and C++ compilers,
curl, rsync, patch, bison, gawk, Python 3, Perl, Texinfo and the kernel build
dependencies installed. Use a build path without spaces or colons.

```sh
export BUILD_DIR="$PWD/build/rc.1"
make toolchain-fetch
make toolchain-check
make toolchain-headers OFFLINE=1 THREADS=6
make toolchain OFFLINE=1 THREADS=6
```

`toolchain-check` only reads the local inputs. The cache defaults to
`$BUILD_DIR/sources` and can be overridden with `SOURCES_DIR`. The
[input list](scripts/toolchain.inputs) pins HTTPS URLs and SHA-256 or
SHA-512 for archives. The two Glibc patches use the MD5 values from
[LFS chapter 3](https://www.linuxfromscratch.org/lfs/view/13.1-systemd/chapter03/patches.html).
These detect accidental corruption. Obtain patches from a trusted source.
An existing file with the wrong digest stops the build.

`toolchain-headers` needs only the kernel archive. It exports headers to
`$BUILD_DIR/kernel-api/usr/include` from a fresh extraction. The regular
development image exports headers from the tree that built its kernel.

`toolchain` fetches missing files unless `OFFLINE=1` is set. The compiler
embeds the real path of its sysroot. Keep the generated `sysroot.*` directory
in place. The build switches the `toolchain` symlink after checking startup
files, running a C probe with the new dynamic loader, running a static C++
probe and linking all three Cherry programs statically. A failed build
leaves the last link in place.

## Use a completed compiler

```sh
CHERRY_TOOLCHAIN_DIR="$BUILD_DIR/toolchain" CHERRY_DEVEL=1 make build
make smoke
make smoke-workstation CHERRY_DEVEL=1
make check-native
```

Only `boot_init.c`, `init.c` and `shutdown.c` use the optional compiler.
The kernel, GNU userland, BusyBox and native development tools still use
the normal build path. Building temporary tools, entering a clean target
environment and rebuilding the remaining userland are separate stages.
See [DEVELOPMENT.md](DEVELOPMENT.md) for what has actually been exercised.

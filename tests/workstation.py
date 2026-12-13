#!/usr/bin/env python3
"""Exercise the actual service and terminal interfaces in a disposable guest."""
import argparse
from pathlib import Path
import subprocess
import tempfile
from smoke import boot, PROJECT

CHECK = r"""#!/bin/bash
set -euxo pipefail
source /etc/os-release
test "$ID" = cherrylinux
test "$VERSION_ID" = "$(cat /mnt/test/VERSION)"
cherry-doctor
timeout 15 bash -c 'until [ -S /dev/log ] && sv status /run/services/ntpd | grep -q "^run:"; do sleep .3; done'
cherry-service list
supervisor=$(busybox pidof runsvdir)
worker=$(cat /run/services/syslog/supervise/pid)
kill -KILL "$supervisor"
timeout 12 bash -c 'until busybox pidof runsvdir; do sleep .3; done'
test "$(busybox pidof runsvdir)" != "$supervisor"
test "$(cat /run/services/syslog/supervise/pid)" = "$worker"
# A restarted manager must pick up a service when its old runsv exits.
before=$(cat /run/services/ntpd/supervise/pid)
sv exit /run/services/ntpd
timeout 15 bash -c 'until p=$(cat /run/services/ntpd/supervise/pid) && test -n "$p" && test "$p" != "$1" && kill -0 "$p"; do sleep .3; done' test "$before"
if grep -q 'lock supervise/lock' /run/log/supervisor.log; then
    cat /run/log/supervisor.log
    exit 1
fi
cherry-service status network
cherry-service restart network
timeout 20 sh -c 'until ip route | grep -q "^default"; do sleep 1; done'
logger -t test cherry-log-message
sleep .3
logread | grep cherry-log-message
cherry-service disable ntpd
test -e /etc/cherry/disabled/ntpd
# Serve the guest clock over loopback. This exercises the actual NTP client
# and event hook even when the host is offline.
: >/etc/ntp.conf
busybox ntpd -nl -I lo >/run/ntp-test.log 2>&1 &
server=$!
sleep 1
kill -0 "$server"
echo 'server 127.0.0.1' > /etc/ntp.conf
rm -f /run/cherry/time-event
cherry-service enable ntpd
timeout 35 sh -c 'until [ -s /run/cherry/time-event ]; do sleep 1; done'
cat /run/cherry/time-event
kill "$server"
cherry-service restart ntpd
cherry-service status ntpd
old=$(cat /run/services/ntpd/supervise/pid)
kill -KILL "$old"
for i in {1..50}; do
    pid=$(cat /run/services/ntpd/supervise/pid)
    if [ -n "$pid" ] && [ "$pid" != "$old" ] && kill -0 "$pid"; then break; fi
    sleep .2
done
test -n "$pid" && test "$pid" != "$old"
kill -0 "$pid"
grep /dev/zram0 /proc/swaps
cherry-config timezone Europe/Moscow
test "$(date +%z)" = +0300
cherry-config keyboard ru
cherry-config keyboard us
hwclock --version
file /usr/bin/hwclock | grep -q ELF
cherry-config language ru_RU.UTF-8
su - cherry -c 'bash -lc "locale charmap" | grep UTF-8'
cherry-config language C.UTF-8
su - cherry -c 'bash -l /mnt/test/user.sh'
"""
USER = r"""#!/bin/bash
set -euxo pipefail
test "$(id -u)" = 1000
test "$PWD" = /home/cherry
for app in less man vi vim nano htop free top vmstat lsblk rsync curl rg jq ssh-agent tree; do
    command -v "$app"
done
cherry-service list
git help commit > manual
test -s manual
rg -i -m1 'git.commit' manual
tput -T linux cols
printf 'Привет\n' > заметка
test "$(wc -m < заметка)" = 7
printf 'cherry-test\n' > sample
bzip2 -c sample > sample.bz2
bzcat sample.bz2 | cmp - sample
bzcmp sample.bz2 sample.bz2
for link in bzless bzcmp bzegrep bzfgrep; do test -x "/usr/bin/$link"; done
setfacl -m u:2345:r-- sample
setfattr -n user.cherry -v saved sample
tar --acls --xattrs -cf sample.tar sample
mkdir extracted
tar --acls --xattrs -xf sample.tar -C extracted
getfacl -cn extracted/sample | grep -Fx user:2345:r--
test "$(getfattr --only-values -n user.cherry extracted/sample)" = saved
if [ "$1" = devel ]; then
    printf '#include <linux/version.h>\n#if LINUX_VERSION_CODE != KERNEL_VERSION(%s)\n#error UAPI mismatch\n#endif\n' "$(uname -r | cut -d- -f1 | tr . ,)" | cc -E -x c - >/dev/null
    printf '#include <bzlib.h>\n#include <stdio.h>\nint main(void){puts(BZ2_bzlibVersion());}\n' | cc -x c - -lbz2 -o bz-version
    ./bz-version | grep -F '1.0.8'
    printf '#include <stdio.h>\nint main(void){puts("Cherry C");}\n' > hello.c
    cc -o hello hello.c
    ./hello | grep 'Cherry C'
    printf '#include <iostream>\nint main(){std::cout << "Cherry C++";}\n' > hello.cc
    printf 'cmake_minimum_required(VERSION 3.15)\nproject(hello CXX)\nadd_executable(cpp hello.cc)\n' > CMakeLists.txt
    cmake -S . -B build -G Ninja
    cmake --build build
    ./build/cpp | grep -F 'Cherry C++'
    python3 -c 'import ssl, hashlib, ctypes, sqlite3, json; print(ssl.OPENSSL_VERSION)'
    gdb -nx -batch -ex 'file hello' -ex 'info functions main' | grep -E '^0x.*main'
    cc -static -o init-check /mnt/test/init.c
    cc -static -o boot-check /mnt/test/boot_init.c
    cc -static -o shutdown-check /mnt/test/shutdown.c
    mksquashfs -version
    xorriso -version
    strace -o trace /bin/true
    test -s trace
fi
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=PROJECT/'build')
    parser.add_argument('--devel', action='store_true')
    args = parser.parse_args()
    args.build_dir = args.build_dir.resolve()
    args.kernel = PROJECT/'kernel/linux-7.0.10/arch/x86/boot/bzImage'
    args.iso = args.build_dir / f"cherrylinux-v{(PROJECT/'VERSION').read_text().strip()}.iso"
    logs = args.build_dir/'workstation-logs'
    logs.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='cherry-workstation-') as name:
        tmp = Path(name)
        files = tmp/'scripts'
        files.mkdir()
        (files/'check.sh').write_text(CHECK)
        (files/'VERSION').write_bytes((PROJECT/'VERSION').read_bytes())
        if args.devel:
            for source in ('init.c', 'boot_init.c', 'shutdown.c'):
                (files/source).write_bytes((PROJECT/'src'/source).read_bytes())
        profile = 'devel' if args.devel else 'full'
        (files/'user.sh').write_text(f'set -- {profile}\n' + USER)
        disk = tmp/'fixture.img'
        with disk.open('wb') as stream:
            stream.truncate(32 * 1024**2)
        subprocess.run(['mkfs.ext4', '-q', '-d', files, disk], check=True)
        boot('workstation', args, logs, '',
             'mkdir /mnt/test && mount -o ro /dev/vda /mnt/test && bash /mnt/test/check.sh',
             disk, timeout=210)


if __name__ == '__main__':
    main()

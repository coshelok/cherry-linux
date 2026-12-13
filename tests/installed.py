#!/usr/bin/env python3
"""Install to a sparse virtual disk, update with a temporary signing key, roll back."""
import argparse
import os
from pathlib import Path
import secrets
import select
import shutil
import subprocess
import tempfile
import time

from iso_boot import firmware, PROJECT


class Console:
    def __init__(self, process, log):
        self.process = process
        self.log = log
        self.buffer = bytearray()

    def expect(self, marker, seconds=100):
        end = time.monotonic() + seconds
        while marker not in self.buffer and time.monotonic() < end:
            if select.select([self.process.stdout], [], [], .5)[0]:
                data = os.read(self.process.stdout.fileno(), 65536)
                if not data:
                    break
                self.log.write(data)
                self.log.flush()
                self.buffer.extend(data)
        if marker not in self.buffer:
            raise RuntimeError(f'Missing {marker!r}, see {self.log.name}')
        del self.buffer[:self.buffer.index(marker)+len(marker)]

    def send(self, line):
        self.process.stdin.write(line.encode()+b'\n')
        self.process.stdin.flush()

    def login(self, user, password):
        self.expect(b'login: ')
        self.send(user)
        self.expect(b'Password: ')
        self.send(password)
        self.expect(b'# ' if user == 'root' else b'$ ')


def run_guest(case, build, image, tmp, password, expected_update):
    disk = tmp/'disk.img'
    cmd = ['qemu-system-x86_64', '-accel', 'tcg', '-cpu', 'max', '-smp', '2',
           '-m', '1024', '-nic', 'none', '-display', 'none', '-monitor', 'none',
           '-serial', 'stdio', '-no-reboot', '-drive', f'if=virtio,format=raw,file={disk}']
    if case == 'install':
        cmd += ['-kernel', PROJECT/'kernel/linux-7.0.10/arch/x86/boot/bzImage',
                '-initrd', image.parent/'init.cpio.gz', '-append', 'console=ttyS0 loglevel=3',
                '-cdrom', image]
    elif case == 'update':
        cmd += ['-drive', f'if=virtio,format=raw,file={tmp}/fixture.img,readonly=on']
    elif case == 'rollback':
        code, variables = firmware()
        shutil.copyfile(variables, tmp/'vars.fd')
        cmd += ['-drive', f'if=pflash,readonly=on,format=raw,file={code}',
                '-drive', f'if=pflash,format=raw,file={tmp}/vars.fd']
    logs = build/'installed-logs'
    logs.mkdir(exist_ok=True)
    with (logs/f'{case}.log').open('wb') as log, subprocess.Popen(
            cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as vm:
        con = Console(vm, log)
        try:
            if case == 'install':
                con.expect(b'cherry:~# ')
                con.send('cherry-install /dev/vda /dev/sr0')
                con.expect(b' to continue.')
                con.send('INSTALL /dev/vda')
                for account in ('root', 'cherry'):
                    con.expect(f'Password for {account}: '.encode())
                    con.send(password)
                    con.expect(b'Repeat password: ')
                    con.send(password)
                con.expect(b'Cherry installed.', 240)
                con.expect(b'# ')
                con.send('cherry-install /dev/vda /dev/sr0')
                con.expect(b'Disk has partitions')
            else:
                con.login('cherry', password)
                if case == 'update':
                    con.send('echo saved > project.txt')
                con.send('cat project.txt')
                con.expect(b'saved\r\n')
                if case != 'update':
                    con.send('local-check && git --version && ssh -V')
                    con.expect(b'LOCAL-TOOL-OK')
                    con.expect(b'git version ')
                    con.expect(b'OpenSSH_')
                if case == 'crash':
                    con.send("echo durable > durable.txt && sync && echo pending > scratch && printf 'CUT-%s\\n' NOW")
                    con.expect(b'CUT-NOW')
                    vm.kill()
                    vm.wait()
                    print('PASS simulated power loss after sync', flush=True)
                    return
                if case == 'reopen':
                    con.send('cat durable.txt')
                    con.expect(b'durable\r\n')
                con.send('exit')
                con.login('root', password)
                slot = 'B' if case == 'rollback' else 'A'
                con.send('cherry-status')
                con.expect(f'Installed slot: {slot}'.encode())
                con.expect(b'Persistence: active')
                if case == 'update':
                    con.send('mount -o ro /dev/vdb /mnt && bash /mnt/update-test.sh')
                    con.expect(b'UPDATE-PASS', 420)
                elif case == 'rollback':
                    if expected_update:
                        con.send('. /etc/os-release && echo "RUNNING-$VERSION_ID"')
                        con.expect(f'RUNNING-{expected_update}\r\n'.encode())
                    con.send('cherry-recovery verify && cherry-rollback')
                    con.expect(b'Slot A selected', 180)
                else:
                    con.send('sha256sum -c /root/profile.sha256')
                    con.expect(b'wifi.conf: OK')
            con.send('poweroff')
            con.expect(b'Filesystems closed cleanly')
            assert vm.wait(timeout=15) == 0
            print(f'PASS {case}', flush=True)
        finally:
            if vm.poll() is None:
                vm.kill()


UPDATE = r"""set -eu
cd /mnt
install -Dm644 public.pem /etc/cherry/update.pem
printf 'ctrl_interface=/run/wpa\n' > /etc/cherry/wifi.conf
chmod 600 /etc/cherry/wifi.conf
sha256sum /etc/cherry/wifi.conf > /root/profile.sha256
mkdir -p /usr/local/bin
printf '%s\n' '#!/bin/sh' 'echo LOCAL-TOOL-OK' > /usr/local/bin/local-check
chmod 755 /usr/local/bin/local-check
touch /usr/bin/test-override
if cherry-update update.iso good.sig > /run/reject.log 2>&1; then exit 1; fi
grep 'Persistent /usr/bin overrides the base' /run/reject.log
rm /usr/bin/test-override
system=/run/cherry/system
dev=$(awk '$2=="/run/cherry/system" {print $1}' /proc/mounts)
mount -t ext4 -o remount,rw "$dev" "$system"
available=$(df -B1 --output=avail "$system" | tail -1)
fallocate -l "$((available-16777216))" "$system/reserved"
mount -t ext4 -o remount,ro "$dev" "$system"
if cherry-update update.iso good.sig > /run/reject.log 2>&1; then exit 1; fi
grep 'Insufficient space' /run/reject.log
mount -t ext4 -o remount,rw "$dev" "$system"
rm "$system/reserved"
mount -t ext4 -o remount,ro "$dev" "$system"
if cherry-update update.iso bad.sig; then exit 1; fi
cherry-recovery status | grep 'next boot A'
cherry-update update.iso good.sig &
updater=$!
for i in {1..300}; do
    [ ! -s "$system/cherry/.stage/update.iso" ] || break
    sleep .1
done
test -s "$system/cherry/.stage/update.iso"
kill -KILL "$updater"
wait "$updater" || true
# A surviving copy process can still hold the inherited transaction lock.
flock -w 60 /run/cherry/system.lock true
cherry-recovery status | grep 'next boot A'
echo 'PASS interrupted staging'
cherry-update update.iso good.sig
test ! -e "$system/cherry/.stage"
cherry-recovery status | grep 'next boot B'
echo UPDATE-PASS
"""


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=PROJECT/'build')
    parser.add_argument('--install-iso', type=Path,
                        help='Install an earlier ISO with its adjacent init.cpio.gz before updating')
    parser.add_argument('--update-iso', type=Path)
    args = parser.parse_args()
    build = args.build_dir.resolve()
    version = (PROJECT/'VERSION').read_text().strip()
    current = build/f"cherrylinux-v{version}.iso"
    image = (args.install_iso or current).resolve()
    with tempfile.TemporaryDirectory(prefix='cherry-install-') as name:
        tmp = Path(name)
        files = tmp/'files'
        files.mkdir()
        with (tmp/'disk.img').open('wb') as stream:
            stream.truncate(5 * 1024**3)
        shutil.copyfile(args.update_iso or current, files/'update.iso')
        (files/'update-test.sh').write_text(UPDATE)
        key = tmp/'private.pem'
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'EC', '-pkeyopt',
                        'ec_paramgen_curve:prime256v1', '-out', key], check=True)
        subprocess.run(['openssl', 'pkey', '-in', key, '-pubout', '-out', files/'public.pem'], check=True)
        subprocess.run(['openssl', 'dgst', '-sha256', '-sign', key, '-out',
                        files/'good.sig', files/'update.iso'], check=True)
        subprocess.run(['openssl', 'dgst', '-sha256', '-sign', key, '-out',
                        files/'bad.sig', files/'update-test.sh'], check=True)
        with (tmp/'fixture.img').open('wb') as stream:
            stream.truncate((files/'update.iso').stat().st_size + 128 * 1024**2)
        subprocess.run(['mkfs.ext4', '-q', '-d', files, tmp/'fixture.img'], check=True)
        password = secrets.token_hex(12)
        for case in ('install', 'update', 'rollback', 'crash', 'reopen'):
            run_guest(case, build, image, tmp, password, None if args.update_iso else version)


if __name__ == '__main__':
    main()

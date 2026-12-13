#!/usr/bin/env python3
"""Persistence on a raw-written ISO and ext4 partition on ONE emulated USB.

Only disposable regular image files are used; no host mounts or block devices.
Kernel/initramfs are supplied directly. Firmware boot is tested by iso_boot.py.
"""
import argparse
from pathlib import Path
import subprocess
import sys
import tempfile

from smoke import PROJECT, boot

sys.path.insert(0, str(PROJECT/'scripts'))
from usb_image import MIB, append_store


def check_store(disk, offset, size, extracted):
    with disk.open('rb') as source, extracted.open('wb') as dest:
        source.seek(offset)
        left = size
        while left:
            data = source.read(min(left, MIB))
            assert data, 'Partition truncated'
            dest.write(data)
            left -= len(data)
    metadata = subprocess.check_output(['dumpe2fs', '-h', str(extracted)],
                                       text=True, stderr=subprocess.DEVNULL)
    assert 'needs_recovery' not in metadata and 'orphan_present' not in metadata
    result = subprocess.run(['e2fsck', '-fn', str(extracted)], capture_output=True, text=True)
    assert result.returncode == 0, result.stdout + result.stderr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=PROJECT/'build')
    parser.add_argument('--iso', type=Path)
    parser.add_argument('--kernel', type=Path,
                        default=PROJECT/'kernel/linux-7.0.10/arch/x86/boot/bzImage')
    parser.add_argument('--workspace', action='store_true',
                        help='Also test Git and SSH client tools in the full network image')
    args = parser.parse_args()
    args.build_dir = args.build_dir.resolve()
    args.kernel = args.kernel.resolve()
    args.iso = (args.iso or args.build_dir /
                f"cherrylinux-v{(PROJECT/'VERSION').read_text().strip()}.iso").resolve()
    logs = args.build_dir/'usb-logs'
    logs.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='cherry-usb-') as tmp:
        root = Path(tmp)
        store, disk = root/'store.ext4', root/'usb.img'
        with store.open('wb') as stream:
            stream.truncate(128*MIB)
        subprocess.run(['mkfs.ext4', '-q', '-F', '-L', 'cherry-persist', str(store)], check=True)
        # An existing lower-layer file exercises OverlayFS copy-up and whiteouts.
        checks = (
            ('usb-create', 'cherry.persist',
             'test "$CHERRY_PERSIST" = 1 && echo first > /root/usb-test && '
             'echo remove > /root/usb-delete && '
             'echo cherry-usb-host > /etc/hostname && rm /etc/chepm/README'),
            ('usb-modify', 'cherry.persist',
             'test "$CHERRY_PERSIST" = 1 && test "$(cat /root/usb-test)" = first && '
             'test "$(hostname)" = cherry-usb-host && test ! -e /etc/chepm/README && '
             'echo second > /root/usb-test && rm /root/usb-delete'),
            ('usb-read', 'cherry.persist',
             'test "$CHERRY_PERSIST" = 1 && test "$(cat /root/usb-test)" = second && '
             'test ! -e /root/usb-delete && test ! -e /etc/chepm/README'),
            ('usb-live', '',
             'test "$CHERRY_PERSIST" = 0 && test ! -e /root/usb-test && '
             'test -f /etc/chepm/README'),
        )
        offset, size = append_store(args.iso, disk, store)
        for name, cmdline, check in checks:
            if args.workspace and name == 'usb-create':
                check += (" && su - cherry -c 'set -e; test \"$(id -u)\" = 1000; "
                          "git config --global user.name Tester; "
                          "git config --global user.email user@example.invalid; "
                          "git init -q project; cd project; echo cherry > note; git add note; "
                          "git commit -qm initial; "
                          "git clone -q --no-local . ../copy; cd ..; "
                          "mkdir -m 700 .ssh; "
                          "printf \"Host test-peer\\n  HostName example.invalid\\n\" > .ssh/config; "
                          "ssh-keygen -q -t ed25519 -N \"\" -f .ssh/id_ed25519; command -v scp'")
            if args.workspace and name == 'usb-read':
                check += (" && su - cherry -c 'set -e; git -C copy log -1 --format=%s | grep -Fx initial; "
                          "grep -Fx cherry copy/note; git config --global user.name | grep -Fx Tester; "
                          "git config --global user.email | grep -Fx user@example.invalid; "
                          "ssh -G test-peer | grep -Fx \"hostname example.invalid\"; "
                          "test \"$(stat -c %a .ssh/id_ed25519)\" = 600; "
                          "ssh-keygen -lf .ssh/id_ed25519.pub'")
            boot(name, args, logs, cmdline, check, usb=disk)
            check_store(disk, offset, size, store)
        duplicate = root/'duplicate.ext4'
        with duplicate.open('wb') as stream:
            stream.truncate(64*MIB)
        subprocess.run(['mkfs.ext4', '-q', '-F', '-L', 'cherry-persist', str(duplicate)], check=True)
        boot('usb-ambiguous-label', args, logs, 'cherry.persist',
             'test "$CHERRY_PERSIST" = 0 && test ! -e /root/usb-test', duplicate, usb=disk)
        assert b'ambiguous persistence' in (logs/'usb-ambiguous-label.log').read_bytes()
        check_store(disk, offset, size, store)
        uuid = subprocess.check_output(['blkid', '-s', 'UUID', '-o', 'value', str(store)], text=True).strip()
        boot('usb-explicit-uuid', args, logs, 'cherry.persist=UUID='+uuid,
             'test "$CHERRY_PERSIST" = 1 && test "$(cat /root/usb-test)" = second', duplicate, usb=disk)
        check_store(disk, offset, size, store)
        print('PASS USB ext4 checks after every shutdown', flush=True)


if __name__ == '__main__':
    main()

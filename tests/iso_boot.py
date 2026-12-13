#!/usr/bin/env python3
"""Boot the actual ISO via BIOS/UEFI and type into its graphical console."""
import argparse
import json
import os
from pathlib import Path
import re
import selectors
import shutil
import struct
import subprocess
import tempfile
import time

PROJECT = Path(__file__).resolve().parents[1]


def firmware():
    for directory in ('/usr/share/edk2/x64', '/usr/share/OVMF', '/usr/share/edk2/ovmf'):
        for code, variables in (('OVMF_CODE.4m.fd','OVMF_VARS.4m.fd'),
                                ('OVMF_CODE_4M.fd','OVMF_VARS_4M.fd'),
                                ('OVMF_CODE.fd','OVMF_VARS.fd')):
            code, variables = Path(directory)/code, Path(directory)/variables
            if code.is_file() and variables.is_file(): return code, variables
    raise RuntimeError('OVMF firmware not found; install ovmf/edk2-ovmf')


def boot_iso(mode, iso, logs, usb=None, *, persistent=False):
    print(f'Booting {"USB image" if usb else "ISO"} ({mode})',flush=True)
    serial = logs/f'{mode}.serial'
    serial.write_bytes(b'')
    with tempfile.TemporaryDirectory(prefix='cherry-iso-') as tmp:
        command = ['qemu-system-x86_64','-accel','tcg','-m','512','-smp','2',
                   '-display','none','-serial',f'file:{serial}',
                   '-qmp','stdio','-no-reboot','-netdev','user,id=net0',
                   '-device','virtio-net-pci,netdev=net0']
        if usb:
            access = 'off' if persistent else 'on'
            command += ['-device','qemu-xhci,id=xhci',
                        '-drive',f'file={usb},format=raw,if=none,id=usbdrive,readonly={access}',
                        '-device','usb-storage,bus=xhci.0,drive=usbdrive,bootindex=1']
        else:
            command += ['-cdrom',str(iso),'-boot','d']
        if mode == 'uefi':
            code, variables = firmware()
            varcopy = Path(tmp)/'vars.fd'
            shutil.copyfile(variables,varcopy)
            command += ['-drive',f'if=pflash,format=raw,readonly=on,file={code}',
                        '-drive',f'if=pflash,format=raw,file={varcopy}']
        with (logs/f'{mode}.log').open('w') as log:
            proc=subprocess.Popen(command,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=log)
            buffer=bytearray()
            def response():
                deadline=time.monotonic()+10
                with selectors.DefaultSelector() as sel:
                    sel.register(proc.stdout,selectors.EVENT_READ)
                    while time.monotonic()<deadline:
                        if b'\n' in buffer:
                            line,_,rest=buffer.partition(b'\n'); buffer[:]=rest
                            item=json.loads(line)
                            if 'event' not in item: return item
                            continue
                        if sel.select(1):
                            data=os.read(proc.stdout.fileno(),65536)
                            if not data: raise RuntimeError('QMP closed unexpectedly')
                            buffer.extend(data)
                raise RuntimeError('QMP timeout')
            def call(name,arguments=None):
                obj={'execute':name}
                if arguments is not None: obj['arguments']=arguments
                proc.stdin.write((json.dumps(obj)+'\n').encode());proc.stdin.flush()
                result=response()
                if 'error' in result: raise RuntimeError(result['error'])
                return result
            def key(code):
                call('human-monitor-command', {'command-line': 'sendkey '+code+' 15'})
                time.sleep(.045)

            def type_line(line):
                mapping = {' ': 'spc', '/': 'slash', '>': 'shift-dot',
                           'S': 'shift-s', '-': 'minus', '.': 'dot'}
                for char in line:
                    key(mapping.get(char, char))
                key('ret')
                time.sleep(.4)

            def screenshot(suffix):
                call('screendump', {'filename': str(logs/f'{mode}{suffix}.png'), 'format': 'png'})

            def wait_for_console():
                # TCG boot duration varies with host load. A marker from the
                # VGA shell proves it is accepting keystrokes before the tests.
                deadline = time.monotonic() + 75
                while time.monotonic() < deadline:
                    key('ret')
                    type_line('echo cherry-ready > /dev/ttyS0')
                    for _ in range(10):
                        if 'cherry-ready' in serial.read_text(errors='replace').splitlines():
                            return
                        time.sleep(.2)
                screenshot('-timeout')
                raise RuntimeError(f'{mode}: console did not respond; see {logs}')

            try:
                response();call('qmp_capabilities')
                if persistent:
                    time.sleep(3 if mode == 'bios' else 6)
                    screenshot('-menu')
                    key('down')
                    time.sleep(.3)
                    key('ret')
                time.sleep(15)
                wait_for_console()
                screenshot('')
                type_line('cat /proc/fb > /dev/ttyS0')
                if persistent:
                    type_line('cherry-status > /dev/ttyS0')
                    type_line('su - cherry')
                    # The second boot must produce its own evidence even if
                    # a console command was missed while the VM was busy.
                    type_line(f'id -u > account-{mode}')
                    if mode == 'bios':
                        type_line('echo cherry-persisted > work.txt')
                    type_line(f'cat work.txt > result-{mode}')
                    type_line(f'cat result-{mode}')
                    screenshot('-user')
                    type_line('exit')
                    type_line(f'cat /home/cherry/account-{mode} /home/cherry/result-{mode} > /dev/ttyS0')
                type_line('echo cherry-iso-pass > /dev/ttyS0')
                type_line('poweroff')
                proc.wait(timeout=30)
                text=re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', serial.read_text(errors='replace'))
                if proc.returncode != 0 or 'cherry-iso-pass' not in text or not re.search(r'^0 .+',text,re.M):
                    raise RuntimeError(f'{mode}: no usable framebuffer/console or shutdown failed; see {logs}')
                if persistent and ('Persistence: active' not in text or
                                   '1000\ncherry-persisted\n' not in text):
                    raise RuntimeError(f'{mode}: persistent user session failed; see {logs}')
                print(f'PASS {"USB image" if usb else "ISO"} {mode}',flush=True)
            finally:
                if proc.poll() is None:
                    proc.kill();proc.wait()


def persistent_menu(image, logs):
    """Keep the original image untouched. Both firmware modes use one copy."""
    from usb_persistence import check_store
    if not image.is_file():
        raise ValueError('Expected a regular raw image file')
    with tempfile.TemporaryDirectory(prefix='cherry-menu-') as name:
        disk = Path(name)/'working.img'
        shutil.copyfile(image, disk)
        with disk.open('rb') as stream:
            mbr = stream.read(512)
        linux = [struct.unpack_from('<II', mbr, start+8) for start in range(446, 510, 16)
                 if mbr[start+4] == 0x83]
        if mbr[510:] != b'\x55\xaa' or len(linux) != 1:
            raise ValueError('Expected a Cherry USB image with one Linux partition')
        offset, size = linux[0]
        for mode in ('bios', 'uefi'):
            boot_iso(mode, None, logs, disk, persistent=True)
            check_store(disk, offset*512, size*512, Path(name)/'check.ext4')
            print(f'PASS {mode} Persistent menu and e2fsck', flush=True)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir',type=Path,default=PROJECT/'build')
    parser.add_argument('--mode',choices=('bios','uefi','both'),default='both')
    media = parser.add_mutually_exclusive_group()
    media.add_argument('--usb-image',type=Path,help='Boot this raw USB image read-only in Live mode')
    media.add_argument('--persistent-image', type=Path,
                       help='Use Persistent on a disposable USB image copy, first BIOS then UEFI')
    args=parser.parse_args()
    build=args.build_dir.resolve()
    if args.persistent_image:
        if args.mode != 'both':
            parser.error('--persistent-image requires both boot modes')
        logs = build/'persistent-menu-logs'
        logs.mkdir(exist_ok=True)
        persistent_menu(args.persistent_image, logs)
        return
    logs=build/('usb-boot-logs' if args.usb_image else 'iso-logs');logs.mkdir(exist_ok=True)
    iso=build/f"cherrylinux-v{(PROJECT/'VERSION').read_text().strip()}.iso"
    for mode in (('bios','uefi') if args.mode=='both' else (args.mode,)):
        boot_iso(mode,iso,logs,args.usb_image.resolve() if args.usb_image else None)

if __name__=='__main__': main()

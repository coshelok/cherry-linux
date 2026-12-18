#!/usr/bin/env python3
"""WPA2 + DHCP + DNS + HTTPS on hwsim, then reconnect on the same USB.

The AP lives in a separate guest network namespace. No host Wi-Fi or sockets
are used. Test secrets and certificates are generated into temporary files.
"""
import argparse
import base64
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile

from smoke import PROJECT, boot
from usb_persistence import check_store
sys.path.insert(0, str(PROJECT / 'scripts'))
from usb_image import MIB, append_store


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', type=Path, default=PROJECT/'build')
    parser.add_argument('--kernel', type=Path, default=PROJECT/'kernel/linux-7.0.10/arch/x86/boot/bzImage')
    args = parser.parse_args()
    args.build_dir = args.build_dir.resolve()
    args.kernel = args.kernel.resolve()
    args.iso = args.build_dir/f"cherrylinux-v{(PROJECT/'VERSION').read_text().strip()}.iso"
    logs = args.build_dir/'wifi-logs'
    logs.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='cherry-wifi-') as tmp:
        root = Path(tmp)
        password = secrets.token_hex(12)
        subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
            '-keyout', str(root/'key.pem'), '-out', str(root/'cert.pem'), '-days', '1',
            '-subj', '/CN=wifi.test', '-addext', 'subjectAltName=DNS:wifi.test'],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        setup = '#!/bin/sh\nset -eu\n'
        for name in ('key.pem', 'cert.pem'):
            data = base64.b64encode((root/name).read_bytes()).decode()
            setup += f"printf '%s' '{data}' | base64 -d > /run/{name}\n"
        setup += f"password='{password}'\n"
        setup += r'''
# Check the target Intel module closure as well as the simulated radio.
modprobe iwlwifi
modprobe iwlmvm
test -d /sys/module/iwlmvm
rfkill list >/dev/null
# Stop both the boot-time scan and hotplug before creating the AP radio.
# Removing the hotplug flag alone leaves an in-flight net-up scan running.
timeout 10 sh -c 'until test -e /run/cherry/network-enabled; do sleep 1; done'
cherry-service stop network
test ! -e /run/cherry/network-enabled
modprobe mac80211_hwsim radios=2
busybox unshare -n sh -c 'echo $$ > /run/ap-netns.pid; while [ ! -e /run/ap-go ]; do sleep 1; done; exec sh /mnt/fixture/ap.sh' > /run/ap.log 2>&1 &
for n in $(seq 1 10); do [ ! -s /run/ap-netns.pid ] || break; sleep 1; done
iw phy phy0 set netns "$(cat /run/ap-netns.pid)"
cat > /run/ap.conf <<AP
ctrl_interface=/run/ap-control
network={
    ssid="Cherry-Test"
    mode=2
    frequency=2412
    key_mgmt=WPA-PSK
    proto=RSN
    pairwise=CCMP
    group=CCMP
    psk="$password"
}
AP
chmod 600 /run/ap.conf
cat > /run/dhcpd.conf <<DHCP
start 192.0.2.10
end 192.0.2.20
interface wlan0
option subnet 255.255.255.0
option router 192.0.2.1
option dns 192.0.2.1
lease_file /run/udhcpd.leases
pidfile /run/udhcpd.pid
DHCP
echo 'wifi.test 192.0.2.1' > /run/dnsd.conf
touch /run/ap-go
for n in $(seq 1 15); do [ ! -f /run/ap-ready ] || break; sleep 1; done
test -f /run/ap-ready
test ! -e /sys/class/net/wlan0
test -d /sys/class/net/wlan1/wireless
if [ "$1" = reconnect ]; then
    sha256sum -c /root/wifi-profile.sha256
fi
# Use the normal supervised startup with only the client radio visible.
cherry-service start network
if [ "$1" = create ]; then
    printf 'Cherry-Test\n%s\n' "$password" | cherry-wifi connect wlan1
fi
# The DHCP hook installs the address before it writes resolv.conf.
wifi_ready() {
    wpa_cli -i wlan1 status | grep -Fx 'wpa_state=COMPLETED' &&
        ip -4 addr show dev wlan1 | grep -F 'inet 192.0.2.' &&
        grep -Fx 'nameserver 192.0.2.1' /etc/resolv.conf
}
for n in $(seq 1 30); do
    wifi_ready >/dev/null 2>&1 && break
    sleep 1
done
wifi_ready
SSL_CERT_FILE=/run/cert.pem wget -T 10 -O /run/wifi-https https://wifi.test:8443/
test -s /run/wifi-https
test "$(stat -c '%a' /etc/cherry/wifi.conf)" = 600
case "$(cat /etc/cherry/wifi.conf)" in *"$password"*) exit 1;; esac
sha256sum /etc/cherry/wifi.conf > /root/wifi-profile.sha256
# Invalid input must not replace a working saved profile.
if printf 'Cherry-Test\nshort\n' | cherry-wifi connect wlan1; then exit 1; fi
sha256sum -c /root/wifi-profile.sha256
printf 'Wi-Fi authentication, DHCP, DNS, HTTPS and profile permissions passed\n'
'''
        (root/'setup.sh').write_text(setup)
        (root/'ap.sh').write_text('''#!/bin/sh
set -eu
ip link set lo up
ip addr add 192.0.2.1/24 dev wlan0
ip link set wlan0 up
wpa_supplicant -B -D nl80211 -i wlan0 -c /run/ap.conf -f /run/ap-wpa.log
busybox udhcpd /run/dhcpd.conf
busybox dnsd -d -i 192.0.2.1 -c /run/dnsd.conf
openssl s_server -accept 8443 -cert /run/cert.pem -key /run/key.pem -www > /run/ap-tls.log 2>&1 &
touch /run/ap-ready
wait
''')
        fixture = root/'fixture.ext4'
        with fixture.open('wb') as f: f.truncate(32*MIB)
        subprocess.run(['mkfs.ext4', '-q', '-F', str(fixture)], check=True)
        for name in ('setup.sh', 'ap.sh'):
            subprocess.run(['debugfs', '-w', '-R', f'write {root/name} /{name}', str(fixture)],
                           check=True, capture_output=True)
        store, usb = root/'store.ext4', root/'usb.img'
        with store.open('wb') as f: f.truncate(128*MIB)
        subprocess.run(['mkfs.ext4', '-q', '-F', '-L', 'cherry-persist', str(store)], check=True)
        offset, size = append_store(args.iso, usb, store)
        for phase in ('create', 'reconnect'):
            check = ('test "$CHERRY_PERSIST" = 1 && mkdir -p /mnt/fixture && '
                     'mount -o ro /dev/vda /mnt/fixture && '
                     f'(sh /mnt/fixture/setup.sh {phase} || '
                     '{ ip -br addr; wpa_cli -i wlan1 status; '
                     'cat /run/ap.log /run/ap-wpa.log /run/network.log '
                     '/run/wpa-wlan1.log /run/dhcp-wlan1.log; false; })')
            boot('wifi-'+phase, args, logs, 'cherry.persist', check, fixture,
                 usb=usb, wired=False)
            check_store(usb, offset, size, store)
        print('PASS WPA2 reconnect and clean persistence on the same USB', flush=True)


if __name__ == '__main__':
    main()

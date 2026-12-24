import os
import hashlib
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
BASH = r'C:/Program Files/Git/bin/bash.exe' if os.name == 'nt' else shutil.which('bash')


class UdpInstallationTest(unittest.TestCase):
    def test_fresh_install_applies_reboot_guard(self):
        fresh = (ROOT / 'install-frimps.sh').read_text(encoding='utf-8')
        udp = (ROOT / 'udp-custom-install.sh').read_text(encoding='utf-8')
        refresh = (ROOT / 'refresh-menu-v6.sh').read_text(encoding='utf-8')
        guard = (ROOT / 'install-udp-boot-guard.sh').read_text(encoding='utf-8')
        self.assertIn('bash "$script_dir/udp-custom-install.sh"', fresh)
        self.assertIn('bash "$script_dir/install-udp-boot-guard.sh"', udp)
        self.assertIn('bash "$runtime_dir/install-udp-boot-guard.sh"', refresh)
        self.assertIn('CapabilityBoundingSet=~CAP_NET_ADMIN', guard)
        self.assertIn('After=netfilter-persistent.service nftables.service iptables.service ip6tables.service', guard)

    def test_fresh_install_uses_verified_bundled_socksip(self):
        binary = ROOT / 'socksip-prebuilt/udpServer-linux-amd64'
        self.assertEqual(hashlib.sha256(binary.read_bytes()).hexdigest(),
                         'b5d5df81ebfcc331ac523fdaebd18d56b1bb52e40a4ff9f3dbe878cc3c451563')
        installer = (ROOT / 'socksip-install.sh').read_text(encoding='utf-8')
        self.assertIn('cp -- "$bundled" "$download"', installer)
        self.assertIn('sha256sum -c -', installer)
        for script in ('stage-services.sh', 'refresh-menu-v6.sh'):
            self.assertIn('socksip-prebuilt/udpServer-linux-amd64',
                          (ROOT / script).read_text(encoding='utf-8'))

    def test_fresh_gateway_dependency_and_certificate_paths(self):
        hysteria = (ROOT / 'hysteria1-install.sh').read_text(encoding='utf-8')
        self.assertIn('Wants=frimps-badvpn.service', hysteria)
        zivpn = (ROOT / 'zivpn-install.sh').read_text(encoding='utf-8')
        self.assertIn('V6_STORED_CERT_FILE', zivpn)
        self.assertIn('V6_STORED_KEY_FILE', zivpn)
        udp = (ROOT / 'udp-custom-install.sh').read_text(encoding='utf-8')
        self.assertIn('bash "$script_dir/install-badvpn.sh"', udp)
        self.assertNotIn('dropbox.com', udp)

    def audit(self, failure=''):
        source = (ROOT / 'udp-services-audit.sh').read_text(encoding='utf-8')
        source = source.replace("[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }", '')
        harness = r'''
systemctl() { [[ "$*" != *"$failure"* || -z "$failure" ]]; }
journalctl() { :; }
ss() { [[ "$*" != *"$failure"* || -z "$failure" ]] && echo 'LISTEN 0 128 127.0.0.1:7300'; }
ip() { [[ $failure != namespace ]]; }
nft() { [[ "$*" != *"$failure"* || -z "$failure" ]]; }
sleep() { :; }
'''
        return subprocess.run([BASH, '-c', harness + source], env=dict(os.environ, failure=failure),
                              capture_output=True, text=True, timeout=10)

    def test_complete_install_passes(self):
        result = self.audit()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_missing_service_listener_namespace_or_routing_fails(self):
        for failure in ['hysteria1-server', 'zivpn', 'frimps-udp-custom', 'frimps-socksip',
                        '7300', '36712', '5667', '36717', 'namespace', 'frimps_v6_udp']:
            with self.subTest(failure=failure):
                self.assertNotEqual(self.audit(failure).returncode, 0)

    def test_fresh_install_stages_gateway_before_hysteria(self):
        source = (ROOT / 'install-frimps.sh').read_text(encoding='utf-8')
        self.assertLess(source.index('bash "$script_dir/udp-custom-install.sh"'),
                        source.index('bash "$script_dir/hysteria1-install.sh"'))
        self.assertLess(source.index('bash "$script_dir/udp-services-audit.sh"'),
                        source.index("Frimps installation completed"))
        for installer in ('hysteria1', 'zivpn', 'udp-custom', 'socksip'):
            self.assertEqual(source.count('bash "$script_dir/' + installer + '-install.sh"'), 1)


if __name__ == '__main__':
    unittest.main()

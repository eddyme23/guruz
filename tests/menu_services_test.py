import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASH = r"C:/Program Files/Git/bin/bash.exe" if os.name == "nt" else shutil.which("bash")

@unittest.skipUnless(BASH, "bash required")
class MenuServicesTest(unittest.TestCase):
    def run_shell(self, code, data=""):
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / "check.sh"
            script.write_bytes(code.encode("utf-8"))
            result = subprocess.run([BASH, script.as_posix()], input=data.encode("utf-8"),
                                    capture_output=True, timeout=8)
            result.stdout = result.stdout.decode("utf-8")
            result.stderr = result.stderr.decode("utf-8")
            return result

    def menu_functions(self):
        source = (ROOT / "menu-v6.sh").read_text(encoding="utf-8")
        return source[source.index("line() {"):source.rindex("\nwhile true; do")]

    def test_every_submenu_accepts_both_back_choices_and_eof(self):
        functions = self.menu_functions()
        menus = re.findall(r"^(\w+_menu)\(\) \{\n  while true; do", functions, re.M)
        self.assertEqual(len(menus), 8)
        for menu in menus:
            for data in ("0\n", "00\n", ""):
                with self.subTest(menu=menu, data=data):
                    result = self.run_shell("set -u\nRED= GREEN= YELLOW= BLUE= CYAN= WHITE= BOLD= NC=\n"
                        + functions + "\nclear() { :; }; " + menu + "; echo RETURNED", data)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertNotIn("Invalid option", result.stdout)
                    self.assertIn("RETURNED", result.stdout)

    def test_service_controls_dispatch_only_guruz_protocols(self):
        groups = ['hysteria1', 'hysteria2', 'wireguard', 'slowdns',
                  'zivpn', 'udpcustom', 'socksip', 'xray']
        for action in ('start', 'stop', 'status'):
            for number, group in enumerate(groups, 1):
                code = ("set -u\nRED= GREEN= YELLOW= BLUE= CYAN= WHITE= BOLD= NC=\n"
                        + self.menu_functions()
                        + "\nscript_dir=/fixture; state_dir=/state; clear() { :; }; pause() { :; }; "
                        + "python3() { if [[ $* == *menu-status ]]; then printf '1\\tHysteria 1\\tActive\\n'; "
                        + "else printf 'CONTROL %s\\n' \"$*\"; fi; }; service_state_menu " + action)
                result = self.run_shell(code, str(number) + "\n00\n")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn('CONTROL /fixture/service-control.py ' + action + ' ' + group,
                              result.stdout)

    def test_slowdns_key_is_only_in_ssh_output(self):
        source = (ROOT / 'menu-v6.sh').read_text(encoding='utf-8')
        main_port_summary = source[source.index('show_ports() {'):source.index('\nwireguard_menu() {')]
        ssh_start = source.index('ssh_menu() {')
        ssh_menu = source[ssh_start:source.index('\n}\n', ssh_start) + 2]
        ssh_accounts = (ROOT / 'ssh-accounts.sh').read_text(encoding='utf-8')
        self.assertNotIn('/etc/slowdns/server.pub', main_port_summary)
        self.assertNotIn('SlowDNS DNS public key', main_port_summary)
        self.assertIn("item 5 'Show SlowDNS public key'", ssh_menu)
        self.assertIn('show-slowdns-key', ssh_menu)
        self.assertIn("printf '  %bDNS PUB KEY%b", ssh_accounts)

    def test_hysteria1_renew_and_delete_use_the_eng_account_picker_flow(self):
        code = ("set -u\nRED= GREEN= YELLOW= BLUE= CYAN= WHITE= BOLD= NC=\n"
                + self.menu_functions()
                + "\nscript_dir=/fixture; state_dir=/state; clear() { :; }; pause() { :; }; "
                + "pick_account_store() { printf 'PICK %s\\n' \"$*\"; account=alice; }; "
                + "bash() { printf 'CALL %s\\n' \"$*\"; }; hysteria1_menu")
        renew = self.run_shell(code, '2\n30\n\n0\n')
        self.assertEqual(renew.returncode, 0, renew.stderr)
        self.assertIn('PICK /state/hysteria1-users.json name Hysteria 1', renew.stdout)
        self.assertIn('CALL /fixture/hysteria1-accounts.sh renew alice 30', renew.stdout)

        delete = self.run_shell(code, '3\n\n0\n')
        self.assertEqual(delete.returncode, 0, delete.stderr)
        self.assertIn('CALL /fixture/hysteria1-accounts.sh delete alice', delete.stdout)

    def test_padded_choices_are_decimal_and_invalid_input_is_literal(self):
        for value, expected in (("0", "0"), ("00", "0"), ("01", "1"),
                                ("08", "8"), ("09", "9"), ("10", "10"),
                                ("no", "no"), ("999999999999999999999", "999999999999999999999")):
            result = self.run_shell(self.menu_functions() + '\nread_menu_option x ""; printf "%s" "$x"', value + "\n")
            self.assertEqual(result.stdout, expected, result.stderr)

    def enable_script(self):
        source = (ROOT / "enable-frimps-services.sh").read_text(encoding="utf-8")
        return "set -euo pipefail\n" + source[source.index("units='"):]

    def test_enabler_checks_every_fresh_install_required_unit(self):
        fresh = (ROOT / "install-frimps.sh").read_text(encoding="utf-8")
        required = re.search(r"required_units='([^']+)'", fresh).group(1).split()
        enabled = re.search(r"units='([^']+)'", self.enable_script()).group(1).split()
        self.assertFalse(set(required) - set(enabled))
        self.assertNotIn("frimps-account-cleanup.service", enabled)

    def test_start_or_boot_enable_failure_is_not_reported_as_success(self):
        for fail_command in ("enable", "is-enabled", "is-active"):
            mock = 'systemctl() { if [[ $1 == ' + fail_command + ' && $* == *nginx* ]]; then return 1; fi; return 0; };\n'
            result = self.run_shell(mock + self.enable_script())
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("nginx", result.stderr)
            self.assertNotIn("active and enabled for boot", result.stdout)

    def test_enabler_success(self):
        result = self.run_shell('systemctl() { return 0; };\n' + self.enable_script())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("active and enabled for boot", result.stdout)

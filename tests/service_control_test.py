import importlib.util
from pathlib import Path
import subprocess
import tempfile
import types
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location('service_control', ROOT / 'service-control.py')
service_control = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(service_control)


class ServiceControlTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.state = self.root / 'state'
        self.state.mkdir()
        self.unit_dir = self.root / 'systemd'
        self.installed = set()
        self.states = {}
        self.calls = []
        self.addCleanup(patch.stopall)
        patch.object(service_control, 'UNIT_DIR', self.unit_dir).start()
        patch.object(service_control.re, 'fullmatch', return_value=True).start()
        patch.object(service_control, 'run', side_effect=self.fake_run).start()

    def fake_run(self, *args, **kwargs):
        self.calls.append(args)
        code = 0
        output = ''
        if args[:2] == ('systemctl', 'cat'):
            code = 0 if args[2] in self.installed else 1
        elif args[:2] == ('systemctl', 'is-active'):
            unit = args[-1]
            if '--quiet' in args:
                code = 0 if self.states.get(unit, 'active') == 'active' else 3
            else:
                output = self.states.get(unit, 'active')
                code = 0 if output == 'active' else 3
        elif args[:2] == ('systemctl', 'is-enabled'):
            code = 0
        elif args[:2] == ('systemctl', 'stop'):
            self.states[args[2]] = 'inactive'
        elif args[:3] == ('systemctl', 'enable', '--now'):
            self.states[args[3]] = 'active'
        if kwargs.get('check', True) and code:
            raise subprocess.CalledProcessError(code, args)
        return types.SimpleNamespace(returncode=code, stdout=output)

    def test_stop_and_start_each_guruz_protocol_without_touching_other_units(self):
        for group, (_, ordered_units) in service_control.GROUPS.items():
            with self.subTest(group=group):
                self.calls.clear()
                self.installed = set(ordered_units)
                self.states = {unit: 'active' for unit in ordered_units}
                service_control.control('stop', group, self.state)
                stopped = self.state / 'stopped-services'
                for unit in ordered_units:
                    marker = stopped / unit
                    dropin = self.unit_dir / (unit + '.d') / '95-guruz-operator-stop.conf'
                    self.assertTrue(marker.exists())
                    self.assertIn('ConditionPathExists=!', dropin.read_text(encoding='utf-8'))
                stop_calls = [call[2] for call in self.calls if call[:2] == ('systemctl', 'stop')]
                self.assertEqual(stop_calls, list(reversed(ordered_units)))
                self.assertNotIn('ssh.service', str(self.calls))

                self.calls.clear()
                service_control.control('start', group, self.state)
                start_calls = [call[3] for call in self.calls if call[:3] == ('systemctl', 'enable', '--now')]
                self.assertEqual(start_calls, ordered_units)
                for unit in ordered_units:
                    self.assertFalse((stopped / unit).exists())
                    self.assertFalse((self.unit_dir / (unit + '.d') / '95-guruz-operator-stop.conf').exists())

    def test_uninstalled_protocol_and_ssh_are_rejected(self):
        with self.assertRaisesRegex(ValueError, 'not installed'):
            service_control.control('stop', 'xray', self.state)
        with self.assertRaisesRegex(ValueError, 'Unknown managed protocol'):
            service_control.control('stop', 'ssh', self.state)

    def test_foreign_dropin_is_not_overwritten(self):
        unit = 'zivpn.service'
        dropin = self.unit_dir / (unit + '.d') / '95-guruz-operator-stop.conf'
        dropin.parent.mkdir(parents=True)
        dropin.write_text('administrator policy\n', encoding='utf-8')
        self.installed.add(unit)
        with self.assertRaisesRegex(ValueError, 'Unowned'):
            service_control.control('stop', 'zivpn', self.state)
        self.assertFalse(any(call[:2] == ('systemctl', 'stop') for call in self.calls))

    def test_summary_uses_installed_members_and_operator_stop_marker(self):
        unit = 'frimps-udp-custom.service'
        self.installed.add(unit)
        self.states[unit] = 'active'
        self.assertEqual(service_control.summary('udpcustom', self.state), 'Partly installed')
        with self.assertRaisesRegex(ValueError, 'partly installed'):
            service_control.control('start', 'udpcustom', self.state)
        self.installed.add('frimps-badvpn.service')
        self.states['frimps-badvpn.service'] = 'active'
        self.assertEqual(service_control.summary('udpcustom', self.state), 'Active')
        marker = self.state / 'stopped-services' / unit
        marker.parent.mkdir()
        marker.touch()
        self.states[unit] = 'inactive'
        self.states['frimps-badvpn.service'] = 'inactive'
        self.assertEqual(service_control.summary('udpcustom', self.state), 'Stopped by you')

    def test_health_and_boot_enabler_respect_operator_stop_markers(self):
        health = (ROOT / 'service-health-v6.sh').read_text(encoding='utf-8')
        enabler = (ROOT / 'enable-frimps-services.sh').read_text(encoding='utf-8')
        self.assertIn('stopped-services/$unit', health)
        self.assertIn('stopped-services/$stopped_unit', enabler)

    def test_only_guruz_protocol_groups_are_exposed(self):
        keys = set(service_control.GROUPS)
        self.assertEqual(keys, {
            'hysteria1', 'hysteria2', 'wireguard', 'slowdns', 'zivpn',
            'udpcustom', 'socksip', 'xray',
        })
        self.assertNotIn('ssh.service', str(service_control.GROUPS))
        self.assertNotIn('openvpn', str(service_control.GROUPS).lower())
        self.assertNotIn('bhttp', str(service_control.GROUPS).lower())
        self.assertNotIn('vaydns', str(service_control.GROUPS).lower())
        self.assertNotIn('hcr', str(service_control.GROUPS).lower())


if __name__ == '__main__':
    unittest.main()

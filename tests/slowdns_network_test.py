import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / (name + '.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class SlowdnsNetworkTest(unittest.TestCase):
    def setUp(self):
        self.network = load('slowdns-network')
        self.transaction = load('slowdns-network-backup')

    def fake_command(self, sockets):
        def command(*args):
            if args[0] == 'ip':
                return '[{"ifname":"eth0","addr_info":[{"local":"192.0.2.2","scope":"global"},{"local":"2001:db8::2","scope":"global"}]}]'
            if args[0] == 'systemctl':
                return '123\n'
            if args[0] == 'ss':
                return sockets
            self.fail(args)
        return command

    def test_listener_preflight_rejects_foreign_and_unidentified_owners(self):
        for owner in ('users:(("dns",pid=999,fd=1))', ''):
            sockets = 'UNCONN 0 0 0.0.0.0:53 0.0.0.0:* ' + owner
            with patch.object(self.network, 'command', self.fake_command(sockets)):
                with self.assertRaises(ValueError):
                    self.network.inspect('192.0.2.2:53', True)
        with patch.object(self.network, 'command', self.fake_command('UNCONN 0 0 127.0.0.53:53 0.0.0.0:* users:(("dns",pid=999,fd=1))')):
            self.network.inspect('192.0.2.2:53', True)
            with self.assertRaises(ValueError):
                self.network.inspect(':53', True)

    def test_dual_stack_requires_proven_coverage_by_main_pid(self):
        sockets = 'UNCONN 0 0 [::]:53 [::]:* users:(("sldns",pid=123,fd=1)) v6only:1'
        with patch.object(self.network, 'command', self.fake_command(sockets)):
            with self.assertRaises(ValueError):
                self.network.inspect(':53')
        with patch.object(self.network, 'command', self.fake_command(sockets.replace('v6only:1', 'v6only:0'))):
            self.network.inspect(':53')

    def test_first_install_preflight_allows_absent_unit(self):
        normal = self.fake_command('')
        def command(*args):
            if args[0] == 'systemctl':
                raise subprocess.CalledProcessError(1, args)
            return normal(*args)
        with patch.object(self.network, 'command', command):
            self.network.inspect('192.0.2.2:53', True)
            with self.assertRaises(subprocess.CalledProcessError):
                self.network.inspect('192.0.2.2:53')

    def test_notrack_is_scoped_and_has_no_nat_or_firewall_allow_rules(self):
        with patch.object(self.network, 'command', self.fake_command('')):
            rules = self.network.notrack_rules(self.network.selected(':53'))
        self.assertIn('ip daddr 192.0.2.2 udp dport 53 notrack', rules)
        self.assertIn('ip6 saddr 2001:db8::2 udp sport 53 notrack', rules)
        self.assertIn('priority raw', rules)
        self.assertNotIn('dnat', rules)
        self.assertNotIn('iptables', rules)
        self.assertNotIn('flush ruleset', rules)

    def test_rollback_restores_network_files_and_removes_absent_config(self):
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            config = base / 'slowdns-network.json'
            missing = base / '70-frimps-slowdns-network.conf'
            config.write_text('old config')
            with patch.object(self.transaction, 'BACKUPS', base / 'backups'), \
                 patch.object(self.transaction, 'NETWORK_FILES', [str(config), str(missing)]), \
                 patch.object(self.transaction, 'run') as run:
                backup = self.transaction.save_backup([config, missing], ['frimps-slowdns.service'])
                config.write_text('new config')
                missing.write_text('new drop-in')
                self.transaction.restore(backup)
                self.assertEqual(config.read_text(), 'old config')
                self.assertFalse(missing.exists())
                self.assertIn(('systemctl', 'start', 'frimps-slowdns.service'), [call.args for call in run.call_args_list])

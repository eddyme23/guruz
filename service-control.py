#!/usr/bin/env python3
"""Start, stop, and inspect installed Guruz protocol services."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

UNIT_DIR = Path('/etc/systemd/system')

# Units are ordered dependency-first for starting and reverse-ordered for
# stopping. Public SSH (ssh.service) is intentionally not an independently
# stoppable protocol here.
GROUPS = {
    'hysteria1': ('Hysteria 1', ['hysteria1-server.service']),
    'hysteria2': ('Hysteria 2', ['hysteria2-server.service']),
    'wireguard': ('WireGuard', ['frimps-v6-wireguard-nat.service', 'wg-quick@wg0.service']),
    'slowdns': ('SlowDNS', ['frimps-slowdns.service']),
    'zivpn': ('ZiVPN', ['zivpn.service']),
    'udpcustom': ('UDP Custom / BadVPN', ['frimps-badvpn.service', 'frimps-udp-custom.service']),
    'socksip': ('SocksIP', ['frimps-socksip-network.service', 'frimps-socksip.service']),
    'xray': ('Xray', ['frimps-xray.service']),
}

MENU_GROUPS = list(GROUPS)


def run(*args, **kwargs):
    check = kwargs.pop('check', True)
    return subprocess.run(list(args), check=check, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, universal_newlines=True)


def installed_units(group):
    return [unit for unit in GROUPS[group][1]
            if run('systemctl', 'cat', unit, check=False).returncode == 0]


def summary(group, state):
    units = installed_units(group)
    if not units:
        return 'Not installed'
    states = [run('systemctl', 'is-active', unit, check=False).stdout.strip()
              for unit in units]
    active = sum(value == 'active' for value in states)
    if active == len(GROUPS[group][1]):
        return 'Active'
    if len(units) < len(GROUPS[group][1]):
        return 'Partly installed'
    if active:
        return 'Partly active'
    if 'failed' in states:
        return 'Failed'
    if 'activating' in states:
        return 'Starting'
    if 'deactivating' in states:
        return 'Stopping'
    if all(value in ('inactive', 'failed') for value in states):
        stopped = Path(state) / 'stopped-services'
        if any((stopped / unit).exists() for unit in units):
            return 'Stopped by you'
        return 'Stopped'
    return 'Unknown'


def menu_status(state):
    for number, group in enumerate(MENU_GROUPS, 1):
        print('{}\t{}\t{}'.format(number, GROUPS[group][0], summary(group, state)))


def control(action, group, state):
    if action not in ('start', 'stop', 'status'):
        raise ValueError('Unknown service action')
    if group not in GROUPS:
        raise ValueError('Unknown managed protocol')

    state = Path(state).resolve()
    if not re.fullmatch(r'/[A-Za-z0-9_./-]+', state.as_posix()):
        raise ValueError('State path must be an absolute Linux path without whitespace')
    units = installed_units(group)
    if not units:
        raise ValueError('This protocol is not installed')
    if action == 'start' and len(units) != len(GROUPS[group][1]):
        missing = [unit for unit in GROUPS[group][1] if unit not in units]
        raise ValueError('Protocol is partly installed; missing units: {}'.format(', '.join(missing)))

    stopped = state / 'stopped-services'
    if action == 'status':
        for unit in units:
            current = run('systemctl', 'is-active', unit, check=False).stdout.strip()
            note = ' (stopped by you)' if (stopped / unit).exists() else ''
            print('{}: {}{}'.format(unit, current, note))
        return

    # Refuse to replace a drop-in created by another tool or administrator.
    dropins = {}
    for unit in units:
        marker = stopped / unit
        dropin = UNIT_DIR / (unit + '.d') / '95-guruz-operator-stop.conf'
        expected = '# GURUZ-OPERATOR-STOP\n[Unit]\nConditionPathExists=!{}\n'.format(marker.as_posix())
        if dropin.exists() and dropin.read_text(encoding='utf-8') != expected:
            raise ValueError('Unowned stop-policy drop-in: {}'.format(dropin))
        dropins[unit] = (marker, dropin, expected)

    if action == 'stop':
        stopped.mkdir(parents=True, exist_ok=True, mode=0o755)
        # Put every guard in place before stopping a dependency, so systemd
        # cannot immediately pull a deliberately stopped service back in.
        for unit in units:
            marker, dropin, expected = dropins[unit]
            marker.write_text('Stopped by Guruz service controls\n', encoding='utf-8')
            marker.chmod(0o644)
            dropin.parent.mkdir(parents=True, exist_ok=True)
            dropin.write_text(expected, encoding='utf-8')
            dropin.chmod(0o644)
        run('systemctl', 'daemon-reload')
        for unit in reversed(units):
            run('systemctl', 'stop', unit)
        for unit in units:
            if run('systemctl', 'is-active', '--quiet', unit, check=False).returncode == 0:
                raise ValueError('Service is still active: {}'.format(unit))
        print('Stopped {}. Start it here to resume; accounts and settings are retained.'.format(
            GROUPS[group][0]))
        return

    for unit in units:
        marker, dropin, _ = dropins[unit]
        if marker.exists():
            marker.unlink()
        if dropin.exists():
            dropin.unlink()
    run('systemctl', 'daemon-reload')
    for unit in units:
        run('systemctl', 'enable', '--now', unit)
        run('systemctl', 'is-active', '--quiet', unit)
        run('systemctl', 'is-enabled', '--quiet', unit)
    print('Started {}.'.format(GROUPS[group][0]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['start', 'stop', 'status', 'menu-status'])
    parser.add_argument('group', nargs='?', choices=list(GROUPS))
    args = parser.parse_args()
    if sys.platform != 'linux' or os.geteuid() != 0:
        raise ValueError('Run as root on Linux')
    state = os.environ.get('V6_STATE_DIR', '/etc/frimps-v6')
    if args.action == 'menu-status':
        menu_status(state)
        return
    if not args.group:
        raise ValueError('Choose a protocol')
    control(args.action, args.group, state)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        raise SystemExit('Service control failed: {}'.format(error))

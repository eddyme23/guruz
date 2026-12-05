#!/usr/bin/env python3
"""Transactional backups for optional SlowDNS listener network changes."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

BACKUPS = Path('/var/backups/frimps-v6/slowdns-network')
NETWORK_FILES = [
    '/etc/frimps-v6/slowdns-network.json',
    '/etc/systemd/system/frimps-slowdns.service.d/70-frimps-slowdns-network.conf',
]
UNITS = ['frimps-slowdns.service']


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def save_backup(paths, units):
    if not paths or not set(map(str, paths)) <= set(NETWORK_FILES):
        raise ValueError('Backup paths must be SlowDNS network configuration files')
    if not units or not set(units) <= set(UNITS):
        raise ValueError('Backup units must be SlowDNS only')
    BACKUPS.mkdir(parents=True, exist_ok=True, mode=0o700)
    backup = Path(tempfile.mkdtemp(
        prefix=time.strftime('%Y%m%dT%H%M%SZ-', time.gmtime()), dir=BACKUPS
    ))
    os.chmod(backup, 0o700)
    missing = []
    for value in paths:
        path = Path(value)
        if not path.exists():
            missing.append(str(path))
            continue
        destination = backup / path.relative_to(path.anchor)
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, destination)
    manifest = {'paths': list(map(str, paths)), 'units': units, 'missing': missing}
    (backup / 'manifest.json').write_text(json.dumps(manifest))
    return backup


def replace_file(source, destination):
    destination = Path(destination)
    staged = destination.with_name(destination.name + '.slowdns-new')
    shutil.copy2(source, staged)
    os.replace(staged, destination)


def restore(backup):
    backup = Path(backup).resolve()
    base = BACKUPS.resolve()
    if not backup.is_relative_to(base) or backup == base:
        raise ValueError('Rollback directory must be inside ' + str(BACKUPS))
    manifest = json.loads((backup / 'manifest.json').read_text())
    paths = manifest.get('paths', [])
    units = manifest.get('units', [])
    missing = manifest.get('missing', [])
    if not paths or not set(paths) <= set(NETWORK_FILES):
        raise ValueError('Invalid SlowDNS network rollback manifest')
    if not set(missing) <= set(paths) or not units or not set(units) <= set(UNITS):
        raise ValueError('Invalid SlowDNS network rollback manifest')
    for value in paths:
        if value in missing:
            continue
        saved = backup / Path(value).relative_to(Path(value).anchor)
        if not saved.is_file() or saved.is_symlink():
            raise ValueError('Missing or unsafe backup file')
    for unit in units:
        run('systemctl', 'stop', unit)
    for value in paths:
        destination = Path(value)
        if value in missing:
            destination.unlink(missing_ok=True)
        else:
            replace_file(backup / destination.relative_to(destination.anchor), destination)
    run('systemctl', 'daemon-reload')
    for unit in units:
        run('systemctl', 'reset-failed', unit)
        run('systemctl', 'start', unit)
        run('systemctl', 'is-active', '--quiet', unit)
    print('Restored SlowDNS network configuration from ' + str(backup))


def verify_unit(unit):
    run('systemctl', 'is-active', '--quiet', unit)
    run('systemctl', 'is-enabled', '--quiet', unit)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--rollback', type=Path, required=True)
    args = parser.parse_args()
    if sys.platform != 'linux' or os.geteuid() != 0:
        parser.error('Run as root on Linux')
    try:
        restore(args.rollback)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(str(error))

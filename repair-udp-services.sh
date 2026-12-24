#!/usr/bin/env bash
# Complete missing UDP installations and verify the local server foundation.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export V6_STATE_DIR="${V6_STATE_DIR:-/etc/frimps-v6}"
[[ -s "$V6_STATE_DIR/routes.json" ]] || { echo 'Guruz base installation is missing.' >&2; exit 1; }
backup="/var/backups/frimps-v6/udp-repair-$(date -u +%Y%m%dT%H%M%SZ)-$$"
install -d -m 700 "$backup"
paths=()
for path in "$V6_STATE_DIR" /etc/systemd/system /etc/hysteria1 /etc/zivpn /etc/frimps-udp-custom /etc/frimps-socksip; do
  [[ ! -e "$path" ]] || paths+=("$path")
done
tar -czf "$backup/state.tgz" "${paths[@]}" || {
  echo 'Could not complete backup. Check available disk space and existing configuration paths.' >&2
  exit 1
}
echo "Backup: $backup"
echo 'UDP services will restart. Reconnect clients after the repair.'
bash "$script_dir/install-badvpn.sh"
# Missing protocol directories are normal on an interrupted installation.
if ! systemctl cat frimps-badvpn.service >/dev/null 2>&1 || ! systemctl cat frimps-udp-custom.service >/dev/null 2>&1; then
  bash "$script_dir/udp-custom-install.sh"
fi
if ! systemctl cat frimps-socksip.service >/dev/null 2>&1; then
  bash "$script_dir/socksip-install.sh"
fi
if ! systemctl cat hysteria1-server.service >/dev/null 2>&1; then
  bash "$script_dir/hysteria1-install.sh"
fi
if ! systemctl cat zivpn.service >/dev/null 2>&1; then
  bash "$script_dir/zivpn-install.sh"
fi
install -m 700 "$script_dir/udp-routing.sh" /usr/local/libexec/frimps-v6-udp-routing
bash "$script_dir/install-udp-boot-guard.sh"
# Applying the dedicated table directly avoids stopping dependent protocols.
bash "$script_dir/udp-routing.sh" apply
systemctl enable --now frimps-v6-udp-routing.service frimps-socksip-network.service
for unit in frimps-badvpn.service frimps-udp-custom.service frimps-socksip.service hysteria1-server.service zivpn.service; do
  if [[ -f "$V6_STATE_DIR/stopped-services/$unit" ]]; then
    echo "$unit was deliberately stopped. Start it from Service Controls and rerun repair." >&2
    exit 1
  fi
  systemctl enable "$unit"
  systemctl restart "$unit"
  systemctl is-active --quiet "$unit"
done
bash "$script_dir/apply-legacy-udp-fix.sh"
bash "$script_dir/repair-hysteria1-gateway.sh"
bash "$script_dir/refresh-menu-v6.sh"
bash "$script_dir/udp-services-audit.sh"
for pair in 'hysteria1 36712' 'zivpn 5667' 'udp-custom 36717'; do
  read -r label port <<< "$pair"
  ss -H -lun "sport = :$port" | grep -q . || { echo "$label has no UDP listener on $port" >&2; exit 1; }
done
systemctl is-active --quiet frimps-socksip-network.service frimps-socksip.service
nft list table ip frimps_v6_udp
echo 'Local services and listeners passed. Reconnect clients using the direct VPS IPv4.'
echo 'Hysteria 1 UDP 20000-50000; ZiVPN UDP 6000-19999; UDP Custom UDP 50001-65535; SocksIP UDP 1195-3999.'
echo 'If a client still fails, run socksip-audit.sh and udp-routing-audit.sh and collect current-boot logs.'

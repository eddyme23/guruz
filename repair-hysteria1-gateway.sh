#!/usr/bin/env bash
# Repair the local UDP gateway used by clients requesting TCP 127.0.0.1:7300.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
state_dir="${V6_STATE_DIR:-/etc/frimps-v6}"
systemctl cat frimps-badvpn.service >/dev/null 2>&1 || {
  echo 'BadVPN is missing. Run udp-custom-install.sh first, then retry this repair.' >&2
  exit 1
}
[[ ! -f "$state_dir/stopped-services/frimps-badvpn.service" ]] || {
  echo 'BadVPN was stopped from the menu. Start UDP Custom / BadVPN there before retrying.' >&2
  exit 1
}
systemctl enable --now frimps-badvpn.service
if ! ss -H -ltn 'sport = :7300' | grep -q '127.0.0.1:7300'; then
  systemctl restart frimps-badvpn.service
fi
for attempt in {1..20}; do
  if systemctl is-active --quiet frimps-badvpn.service && ss -H -ltn 'sport = :7300' | grep -q '127.0.0.1:7300'; then
    install -d -m 755 /etc/systemd/system/hysteria1-server.service.d
    cat > /etc/systemd/system/hysteria1-server.service.d/90-local-udp-gateway.conf <<'EOF'
[Unit]
Wants=frimps-badvpn.service
After=frimps-badvpn.service
EOF
    systemctl daemon-reload
    bash "$script_dir/install-health-monitor.sh"
    echo 'BadVPN is active and TCP 127.0.0.1:7300 is listening. Retry the Hysteria 1 client.'
    exit 0
  fi
  sleep 1
done
journalctl --no-pager -n 30 -u frimps-badvpn.service
echo 'BadVPN did not open TCP 127.0.0.1:7300. Review the startup error above.' >&2
exit 1

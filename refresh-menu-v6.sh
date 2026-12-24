#!/usr/bin/env bash
# Refresh the interactive Frimps menu, companion scripts, and static helpers.
# It does not render or restart configurations. It does ensure installed
# Frimps services are enabled for future boots and starts only inactive ones.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'run as root' >&2; exit 1; }
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
runtime_dir=/usr/local/lib/frimps-v6
helper_dir=/usr/local/libexec
install -d -m 755 "$runtime_dir/socksip-prebuilt"
if [[ ! "$script_dir/socksip-prebuilt/udpServer-linux-amd64" -ef "$runtime_dir/socksip-prebuilt/udpServer-linux-amd64" ]]; then
  install -m 644 "$script_dir/socksip-prebuilt/udpServer-linux-amd64" "$runtime_dir/socksip-prebuilt/udpServer-linux-amd64"
fi
install -d -m 755 "$runtime_dir"
for source_file in "$script_dir"/*.sh "$script_dir"/*.py; do
  destination="$runtime_dir/${source_file##*/}"
  if [[ ! "$source_file" -ef "$destination" ]]; then install -m 755 "$source_file" "$destination"; fi
done
# The SlowDNS builder validates these pinned inputs relative to its own path.
# Keep the installed menu's installer usable without the original checkout.
install -d -m 755 "$runtime_dir/dnstt-source"
install -m 644 "$script_dir/dnstt-source/pin.json" "$runtime_dir/dnstt-source/pin.json"
install -m 644 "$script_dir/dnstt-source/upstream-20260501.tar.gz" "$runtime_dir/dnstt-source/upstream-20260501.tar.gz"
# The Xray installer builds the gateway with the current Xray route support.
install -d -m 755 "$runtime_dir/tlsmux"
if [[ ! "$script_dir/tlsmux/main.go" -ef "$runtime_dir/tlsmux/main.go" ]]; then
  install -m 644 "$script_dir/tlsmux/main.go" "$runtime_dir/tlsmux/main.go"
fi
install -d -m 755 "$runtime_dir/payloadgate"
if [[ ! "$script_dir/payloadgate/main.go" -ef "$runtime_dir/payloadgate/main.go" ]]; then
  install -m 644 "$script_dir/payloadgate/main.go" "$runtime_dir/payloadgate/main.go"
fi
# Some systemd units execute immutable helper copies from /usr/local/libexec.
# Keep the helpers that are direct script copies in sync during a live refresh;
# otherwise a refreshed menu can still apply obsolete routing or render logic.
install -d -m 755 "$helper_dir"
if [[ -f /etc/systemd/system/frimps-firewall-migration.service ]]; then
  install -m 700 "$script_dir/retire-iptables-rules.sh" "$helper_dir/frimps-retire-iptables-rules"
fi
if [[ -f /etc/systemd/system/frimps-socksip-network.service ]]; then
  install -m 700 "$script_dir/socksip-network.sh" "$helper_dir/frimps-socksip-network"
fi
install -m 700 "$script_dir/udp-routing.sh" "$helper_dir/frimps-v6-udp-routing"
install -m 700 "$script_dir/hysteria1-render.sh" "$helper_dir/frimps-v6-hysteria1-render"
install -m 700 "$script_dir/hysteria2-render.sh" "$helper_dir/frimps-v6-hysteria2-render"
install -m 700 "$script_dir/wireguard-accounts.sh" "$helper_dir/frimps-v6-wireguard-accounts"
if [[ -f /etc/systemd/system/frimps-v6-wireguard-nat.service ]]; then
  install -m 700 "$script_dir/wireguard-nat.sh" "$helper_dir/frimps-v6-wireguard-nat"
fi
if [[ -f /etc/wireguard/wg0.conf ]]; then
  "$helper_dir/frimps-v6-wireguard-accounts" migrate-dns
fi
ln -sfn "$runtime_dir/menu-v6.sh" /usr/local/bin/frimps-v6-menu
ln -sfn "$runtime_dir/menu-v6.sh" /usr/local/bin/menu
bash "$runtime_dir/apply-service-hardening.sh"
bash "$runtime_dir/install-udp-boot-guard.sh"
bash "$runtime_dir/install-maintenance-timer.sh"
bash "$runtime_dir/install-health-monitor.sh"
bash "$runtime_dir/enable-frimps-services.sh"

echo 'Frimps menu refreshed and installed services are boot-persistent.'

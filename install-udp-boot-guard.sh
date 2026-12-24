#!/usr/bin/env bash
# Keep the shared UDP routing under the managed routing service at boot.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
install -d -m 755 /etc/systemd/system/frimps-v6-udp-routing.service.d
cat >/etc/systemd/system/frimps-v6-udp-routing.service.d/60-guruz-boot-order.conf <<'EOF'
[Unit]
After=netfilter-persistent.service nftables.service iptables.service ip6tables.service
Wants=network-online.target
EOF
if systemctl cat frimps-udp-custom.service >/dev/null 2>&1; then
  install -d -m 755 /etc/systemd/system/frimps-udp-custom.service.d
  cat >/etc/systemd/system/frimps-udp-custom.service.d/60-guruz-firewall-owner.conf <<'EOF'
[Unit]
After=netfilter-persistent.service nftables.service frimps-v6-udp-routing.service
[Service]
# Match ENG: the transport must not install a catch-all DNAT at startup.
CapabilityBoundingSet=~CAP_NET_ADMIN
EOF
fi
systemctl daemon-reload
echo 'UDP boot ordering and UDP Custom firewall ownership guard installed.'

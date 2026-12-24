#!/usr/bin/env bash
# Required local checks for a complete fresh UDP installation.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
failed=0
for unit in hysteria1-server zivpn frimps-badvpn frimps-udp-custom frimps-socksip-network frimps-socksip frimps-v6-udp-routing; do
  if systemctl is-enabled --quiet "$unit" && systemctl is-active --quiet "$unit"; then
    echo "[ok] $unit active and enabled"
  else
    echo "[fail] $unit missing, inactive or disabled" >&2
    journalctl --no-pager -n 15 -u "$unit" >&2 || true
    failed=1
  fi
done
for pair in 't 7300' 'u 36712' 'u 5667' 'u 36717'; do
  read -r transport port <<< "$pair"
  found=0
  for attempt in {1..20}; do
    if ss -H -ln"$transport" "sport = :$port" | grep -q .; then found=1; break; fi
    sleep 0.25
  done
  if ((found)); then echo "[ok] $transport listener $port"
  else echo "[fail] missing $transport listener $port" >&2; failed=1
  fi
done
if ! ip netns exec frimps-socksip true; then
  echo '[fail] SocksIP network namespace is missing' >&2
  failed=1
fi
for table in frimps_v6_udp frimps_socksip; do
  if ! nft list table ip "$table" >/dev/null; then
    echo "[fail] missing routing table $table" >&2
    failed=1
  fi
done
((failed == 0)) || exit 1
echo 'UDP installation checks passed. Client authentication and browsing require a client test.'

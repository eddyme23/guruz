#!/usr/bin/env bash
# GF-inspired operational helpers.  Each mutation is explicit; this script
# never overwrites service configuration or restores a backup automatically.
set -euo pipefail
state_dir="${V6_STATE_DIR:-/etc/frimps-v6}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
die() { echo "Frimps maintenance: $*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die 'run as root'

monitor() {
  echo '═══ ACTIVE FRIMPS CONNECTIONS ═══'
  echo
  ss -Hntup 2>/dev/null | awk '$5 !~ /127\.0\.0\.1|\[::1\]/ {print}' || true
  echo
  echo 'WireGuard peers:'
  wg show 2>/dev/null || echo 'WireGuard is not installed or active.'
}
restart() {
  case "${1:-}" in
    ssh)
      units='frimps-v6-dropbear frimps-v6-sshws frimps-v6-payloadgate frimps-v6-tlsmux nginx haproxy'
      # The dedicated OpenSSH backend is optional on older installations.
      # Include it when installed, or report it missing if the gateways select it.
      if systemctl cat frimps-v6-ssh-backend.service >/dev/null 2>&1; then
        units="frimps-v6-ssh-backend $units"
      elif [[ -s "$state_dir/ssh-capacity.env" ]] || grep -Rqs '127.0.0.1:2222' /etc/systemd/system/frimps-v6-{sshws,payloadgate,tlsmux}.service.d 2>/dev/null; then
        die 'SSH gateways select the dedicated backend, but its unit is missing. Inspect ssh-capacity.env and the gateway drop-ins before repairing.'
      fi
      ;;
    xray) units='frimps-xray' ;;
    udp) units='frimps-v6-udp-routing frimps-slowdns hysteria1-server hysteria2-server zivpn frimps-badvpn frimps-udp-custom frimps-socksip-network frimps-socksip' ;;
    wireguard) units='frimps-v6-wireguard-nat wg-quick@wg0' ;;
    all) units='frimps-v6-dropbear frimps-v6-ssh-backend frimps-v6-sshws frimps-v6-payloadgate frimps-v6-tlsmux frimps-v6-udp-routing frimps-v6-wireguard-nat frimps-slowdns hysteria1-server hysteria2-server zivpn frimps-badvpn frimps-udp-custom frimps-socksip-network frimps-socksip frimps-xray wg-quick@wg0 nginx haproxy' ;;
    *) die 'usage: maintenance-v6.sh restart {ssh|xray|udp|wireguard|all}' ;;
  esac
  local failed=0 unit_name
  for unit in $units; do
    unit_name="$unit"; [[ $unit_name == *.service ]] || unit_name+=.service
    if ! systemctl cat "$unit" >/dev/null 2>&1; then
      printf '%-45s not installed\n' "$unit"
      [[ ${1:-} == xray || ${1:-} == ssh ]] && failed=1
      continue
    fi
    if [[ -f "$state_dir/stopped-services/$unit_name" ]]; then
      printf '%-45s stopped by operator; skipped\n' "$unit"
      continue
    fi
    # try-restart succeeds without starting an inactive unit. An explicit
    # restart should recover an installed service unless it was operator-stopped.
    if systemctl restart "$unit" && systemctl is-active --quiet "$unit"; then
      printf '%-45s active\n' "$unit"
    else
      printf '%-45s restart failed (see journalctl -u %s)\n' "$unit" "$unit" >&2
      failed=1
    fi
  done
  if [[ ${1:-} == xray && $failed -ne 0 ]]; then
    echo "For a missing Xray service, run: bash $script_dir/xray-install.sh" >&2
  fi
  return "$failed"
}
backup() {
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"; out="/root/frimps-backup-$stamp.tgz"
  tar -czf "$out" --ignore-failed-read /etc/slowdns /etc/frimps-v6 /etc/frimps-app-auth /etc/ssh /etc/hysteria1 /etc/hysteria2 /etc/zivpn /etc/wireguard /etc/systemd/system 2>/dev/null
  chmod 600 "$out"; echo "Backup created: $out"
}
cleanup_json() {
  local file="$1" key="$2" script="$3" today value
  [[ -f "$file" ]] || return 0
  today="$(date -u +%F)"
  while IFS= read -r value; do
    [[ -n "$value" ]] && V6_DELETE_EXPIRED_ONLY=1 bash "$script_dir/$script" delete "$value"
  done < <(jq -r --arg today "$today" ".[] | select(.expiresAt < \$today) | .$key" "$file")
}
cleanup() {
  bash "$script_dir/ssh-accounts.sh" cleanup || true
  bash "$script_dir/wireguard-accounts.sh" cleanup || true
  cleanup_json "$state_dir/hysteria1-users.json" name hysteria1-accounts.sh
  cleanup_json "$state_dir/hysteria2-users.json" name hysteria2-accounts.sh
  cleanup_json "$state_dir/zivpn-users.json" password zivpn-accounts.sh
  if [[ -s "$state_dir/xray-settings.json" ]]; then bash "$script_dir/xray-accounts.sh" cleanup; fi
  echo 'Expired Frimps-managed accounts were cleaned where configured.'
}
logs() {
  local unit item
  local -a journal_units=()
  case "${1:-}" in
    ssh) unit='frimps-v6-sshws.service frimps-v6-payloadgate.service frimps-v6-tlsmux.service frimps-v6-ssh-backend.service' ;;
    xray) unit='frimps-xray.service' ;;
    socksip)
      unit='frimps-socksip.service frimps-socksip-network.service frimps-v6-udp-routing.service'
      if ! systemctl cat frimps-socksip.service >/dev/null 2>&1; then
        echo 'SocksIP is not installed.'
        echo "Install with: bash $script_dir/socksip-install.sh"
        echo 'Then start SocksIP from Service Controls > Start a protocol.'
      else
        systemctl --no-pager --full status frimps-socksip.service frimps-socksip-network.service || true
        echo 'An empty journal alone does not establish whether SocksIP works.'
        echo "For network diagnostics: bash $script_dir/socksip-audit.sh"
      fi
      ;;
    hysteria1) unit='hysteria1-server.service' ;;
    hysteria2) unit='hysteria2-server.service' ;;
    wireguard) unit='wg-quick@wg0.service' ;;
    zivpn) unit='zivpn.service' ;;
    slowdns) unit='frimps-slowdns.service' ;;
    udpcustom) unit='frimps-udp-custom.service frimps-badvpn.service' ;;
    *) die 'usage: maintenance-v6.sh logs {ssh|xray|hysteria1|hysteria2|wireguard|zivpn|slowdns|udpcustom|socksip}' ;;
  esac
  for item in $unit; do journal_units+=(-u "$item"); done
  journalctl --no-pager -n 100 "${journal_units[@]}"
}
case "${1:-}" in
  monitor) monitor ;;
  restart) restart "${2:-}" ;;
  backup) backup ;;
  cleanup) cleanup ;;
  logs) logs "${2:-}" ;;
  *) die 'usage: maintenance-v6.sh {monitor|restart GROUP|backup|cleanup|logs GROUP}' ;;
esac

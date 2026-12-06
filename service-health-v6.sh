#!/usr/bin/env bash
# Local checks only: never restart a service because an external site is down.
set -euo pipefail
[[ $EUID -eq 0 ]] || exit 1
state=/var/lib/frimps-health
v6_state="${V6_STATE_DIR:-/etc/frimps-v6}"
install -d -m 700 "$state"
exec 9>"$state/run.lock"
flock -n 9 || exit 0
now=$(date +%s)
listener_one() {
  local unit="$1" transport="$2" port="$3" sockets group pid
  sockets=$(ss -H -ln"$transport"p "( sport = :$port )") || return 1
  [[ -n $sockets ]] || return 1
  # WireGuard's socket belongs to the kernel rather than a userspace PID.
  [[ $unit != wg-quick@wg0.service ]] || return 0
  group=$(systemctl show "$unit" -p ControlGroup --value)
  [[ -n $group && $group != / ]] || return 1
  while read -r pid; do
    if grep -Fq -- ":$group" "/proc/$pid/cgroup" 2>/dev/null; then return 0; fi
  done < <(grep -oE 'pid=[0-9]+' <<<"$sockets" | cut -d= -f2)
  return 1
}
listener() { listener_one "$@"; }
check() {
  local unit="$1" transport="$2" port="$3" failures=0 last=0 healthy=0
  # Operator-stopped protocols must not be restarted by automatic recovery.
  [[ ! -f "$v6_state/stopped-services/$unit" ]] || return 0
  # Deliberately disabled/absent services must remain disabled.
  systemctl is-enabled --quiet "$unit" || return 0
  if systemctl is-active --quiet "$unit"; then
    if [[ $transport == state ]] || listener "$unit" "$transport" "$port"; then healthy=1; fi
  fi
  if ((healthy)); then rm -f "$state/$unit.fail"; return 0; fi
  if [[ -f $state/$unit.fail ]]; then read -r failures <"$state/$unit.fail"; fi
  [[ $failures =~ ^[0-9]+$ ]] || failures=0
  failures=$((failures+1)); printf '%s\n' "$failures" >"$state/$unit.fail"
  ((failures >= 3)) || return 0
  if [[ -f $state/$unit.restart ]]; then read -r last <"$state/$unit.restart"; fi
  [[ $last =~ ^[0-9]+$ ]] || last=0
  ((now-last >= 1800)) || return 0
  printf '%s\n' "$now" >"$state/$unit.restart"
  echo "Unhealthy $unit after $failures checks; attempting recovery."
  timeout 30 systemctl restart "$unit" || { echo "Recovery failed: $unit"; return 0; }
  if systemctl is-active --quiet "$unit" && { [[ $transport == state ]] || listener "$unit" "$transport" "$port"; }; then
    rm -f "$state/$unit.fail"; echo "Recovery verified: $unit"
  else
    echo "Recovery not verified: $unit"
  fi
}
# Check the protocol's own listener; UDP services are not probed with fake logins.
while read -r unit transport port; do check "$unit" "$transport" "$port"; done <<'UNITS'
frimps-v6-dropbear.service t 143
frimps-v6-ssh-backend.service t 2222
frimps-v6-sshws.service t 3103
frimps-v6-payloadgate.service t 3102
frimps-xray.service t 13107
frimps-v6-tlsmux.service t 9443
frimps-slowdns.service u 53
hysteria1-server.service u 36712
hysteria2-server.service u 443
zivpn.service u 5667
frimps-udp-custom.service u 36717
frimps-socksip.service state 0
frimps-badvpn.service state 0
wg-quick@wg0.service u 4000
nginx.service state 0
haproxy.service t 443
UNITS
exit 0

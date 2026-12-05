#!/usr/bin/env bash
set -euo pipefail

state_dir="${V6_STATE_DIR:-/etc/frimps-v6}"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
mode="${1:---staged}"

ok=0
bad=0
pass() { printf '[OK] %s\n' "$1"; ok=$((ok + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; bad=$((bad + 1)); }
check_cmd() { if "$@" >/dev/null 2>&1; then pass "$*"; else fail "$*"; fi; }
check_listener() {
  if ss -ltn "( sport = :$1 )" | tail -n +2 | grep -q .; then pass "TCP $1 is listening"; else fail "TCP $1 is listening"; fi
}

[[ "${EUID}" -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
case "$mode" in --staged|--live) ;; *) echo 'Use --staged or --live.' >&2; exit 1 ;; esac

if validation_output="$(bash "$script_dir/validate-v6.sh" 2>&1)"; then
  pass 'v6 generated-state validation'
else
  fail 'v6 generated-state validation'
  printf '%s\n' "$validation_output"
fi
for file in backends.json haproxy-443.cfg nginx-main-tls.conf nginx-plain.conf nginx-ssh-only.conf tlsmux.service payloadgate.service; do
  [[ -s "$state_dir/$file" ]] && pass "$file exists" || fail "$file exists"
done

if [[ "$mode" == '--live' ]]; then
  domain="$(jq -r '.primaryDomain' "$state_dir/routes.json")"
  for unit in nginx haproxy frimps-v6-dropbear frimps-v6-sshws frimps-v6-tlsmux frimps-v6-payloadgate; do
    check_cmd systemctl is-active --quiet "$unit"
  done
  if [[ -s "$state_dir/xray-settings.json" ]]; then
    check_cmd bash "$script_dir/xray-audit.sh"
  fi
  if systemctl cat frimps-slowdns.service >/dev/null 2>&1; then
    if slowdns_output="$(bash "$script_dir/slowdns-audit.sh" --local 2>&1)"; then
      pass 'SlowDNS service, UDP listener, key pair and SSH backend'
    else
      fail 'SlowDNS local health'
      printf '%s\n' "$slowdns_output"
    fi
  fi
  if [[ -s "$state_dir/ssh-capacity.env" ]]; then
    check_cmd systemctl is-active --quiet frimps-v6-ssh-backend
    check_listener 2222
  fi
  for port in 443 80 8080 8880 2082 2086; do
    check_listener "$port"
  done
  check_cmd timeout 10 openssl s_client -connect "127.0.0.1:443" -servername "$domain" -brief </dev/null

fi

printf '\nResult: %s passed, %s failed\n' "$ok" "$bad"
[[ "$bad" -eq 0 ]]

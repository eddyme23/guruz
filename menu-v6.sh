#!/usr/bin/env bash
# This is an interactive UI: a rejected username, missing account, or cancelled
# action must return to the current menu rather than terminate the whole UI.
set -uo pipefail

# The stable command is a symlink in /usr/local/bin, so resolve it before
# locating the companion account-management scripts.
script_path="$(readlink -f -- "${BASH_SOURCE[0]}")"
script_dir="$(cd -- "$(dirname -- "$script_path")" && pwd)"
state_dir="${V6_STATE_DIR:-/etc/frimps-v6}"

# GF visual language, kept terminal-safe: colour is disabled when output is
# redirected so account links and scripts remain clean plain text.
if [[ -t 1 && "${TERM:-dumb}" != dumb ]]; then
  RED=$'\033[1;31m'; GREEN=$'\033[1;32m'; YELLOW=$'\033[1;33m'; BLUE=$'\033[1;34m'; CYAN=$'\033[1;36m'; WHITE=$'\033[1;37m'; BOLD=$'\033[1m'; NC=$'\033[0m'
else
  RED= GREEN= YELLOW= BLUE= CYAN= WHITE= BOLD= NC=
fi

line() { printf '%b══════════════════════════════════════════════════════════════%b\n' "$CYAN" "$NC"; }
menu_title() { line; printf '                 %b%s%b\n' "$BOLD" "$1" "$NC"; line; }
item() { printf '  [%b%02d%b] %s\n' "$YELLOW" "$1" "$NC" "$2"; }
# Normalize displayed two-digit choices without Bash octal interpretation.
read_menu_option() {
  local value
  read -r -p "$2" value || return 1
  if [[ $value =~ ^[0-9]{1,9}$ ]]; then value=$((10#$value)); fi
  printf -v "$1" '%s' "$value"
}
back_item() { printf '  [%b00%b] Back\n' "$YELLOW" "$NC"; }
port_row() { printf '  %b• %-18s%b %-18s  %b• %-14s%b %s\n' "$WHITE" "$1" "$NC" "$2" "$WHITE" "$3" "$NC" "$4"; }
pause() { echo; read -r -p 'Press Enter to continue... ' _; }
ask_account() { read -r -p 'Username: ' account; read -r -p 'Validity (days): ' validity; }
primary_domain() { jq -r '.primaryDomain' "$state_dir/routes.json"; }
load_service_options() { [[ -r "$state_dir/service-options.env" ]] && source "$state_dir/service-options.env"; }
load_runtime() { [[ -r "$state_dir/runtime.env" ]] && source "$state_dir/runtime.env"; export V6_CERT_FILE="${V6_CERT_FILE:-${V6_STORED_CERT_FILE:-}}" V6_KEY_FILE="${V6_KEY_FILE:-${V6_STORED_KEY_FILE:-}}"; }
pick_account_store() { local store="$1" field="${2:-name}" label="${3:-Account}" i; mapfile -t names < <(jq -r ".[] | .$field" "$store" 2>/dev/null); ((${#names[@]})) || { echo "No $label accounts found."; return 1; }; menu_title "SELECT $label ACCOUNT"; for i in "${!names[@]}"; do item "$((i+1))" "${names[$i]}"; done; back_item; read_menu_option i '  ► Select account: ' || return 1; [[ "$i" =~ ^[0-9]{1,9}$ ]] && ((i>0 && i<=${#names[@]})) || return 1; account="${names[$((i-1))]}"; }

show_ports() {
  local server_ip os_name arch cores now ram cpu buffer idle idle2 total total2 work slowdns_pubkey
  server_ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i == "src") {print $(i+1); exit}}')"
  [[ -n "$server_ip" ]] || server_ip="$(ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1 {split($4,a,"/"); print a[1]}')"
  server_ip="${server_ip:-Not detected}"
  os_name="$(. /etc/os-release 2>/dev/null; printf '%s %s' "${ID:-Linux}" "${VERSION_ID:-}")"
  os_name="${os_name^^}"; arch="$(uname -m)"; cores="$(nproc 2>/dev/null || echo '?')"; now="$(date -u '+%H:%M GMT')"
  ram="$(free 2>/dev/null | awk '/^Mem:/ {printf "%.1f%%", ($3/$2)*100}' || echo n/a)"
  buffer="$(free -m 2>/dev/null | awk '/^Mem:/ {print ($6+$7) "M"}' || echo n/a)"
  # A short second sample avoids top-format and locale dependencies.
  read -r total idle < <(awk '/^cpu / {t=0; for(i=2;i<=NF;i++) t+=$i; print t,$5; exit}' /proc/stat)
  sleep 0.16
  read -r total2 idle2 < <(awk '/^cpu / {t=0; for(i=2;i<=NF;i++) t+=$i; print t,$5; exit}' /proc/stat)
  work=$((total2-total)); ((work>0)) && cpu="$(awk -v i="$idle2" -v p="$idle" -v t="$work" 'BEGIN {printf "%.1f%%", 100-(i-p)*100/t}')" || cpu='n/a'
  line
  printf '              %b>>>>  🐉  FRIMPS  ★  PLUS  🐉  <<<<%b\n' "$YELLOW" "$NC"
  line
  printf '  %b%-7s%b %-18s  %b%-6s%b %-12s  %b%-7s%b %s\n' "$WHITE" "OS:" "$NC" "$os_name" "$WHITE" "Arch:" "$NC" "$arch" "$WHITE" "Cores:" "$NC" "$cores"
  printf '  %b%-7s%b %-18s  %b%-6s%b %-12s  %b%-7s%b %bONLINE%b\n' "$WHITE" "IP:" "$NC" "$server_ip" "$WHITE" "Time:" "$NC" "$now" "$WHITE" "Status:" "$NC" "$GREEN" "$NC"
  printf '%b--------------------------- PROTOCOL PORTS --------------------------%b\n' "$RED" "$NC"
  port_row 'SSH:' '22, 143' 'SlowDNS UDP:' '53'
  port_row 'SSL / SSH WS TLS:' '443' 'WireGuard:' '4000 UDP'
  port_row 'SSH Payload:' '80, 8080, 8880' 'Hysteria 2:' '443 UDP'
  port_row 'SSH WS:' '80,8080,8880,2082,2086' 'BadVPN:' '7300'
  port_row 'Hysteria 1:' '20000-50000' 'ZiVPN:' '6000-19999'
  port_row 'UDPCustom:' '50001-65535 UDP' 'SocksIP:' '1195-3999 UDP'
  if [[ -s "$state_dir/xray-settings.json" ]]; then
    local ss_port
    ss_port="$(jq -r '.shadowsocks.port // empty' "$state_dir/xray-settings.json")"
    port_row 'Xray NTLS:' '80 TCP' 'Xray TLS:' '443 TCP'
    port_row 'Xray REALITY:' '443 TCP' 'Shadowsocks:' "${ss_port:-8388} TCP"
  fi
  slowdns_pubkey=''
  if [[ -s /etc/slowdns/server.pub ]]; then
    slowdns_pubkey="$(tr -d '\r\n' </etc/slowdns/server.pub)"
  fi
  if [[ -n "$slowdns_pubkey" ]]; then
    printf '  %bSlowDNS DNS public key:%b\n    %s\n' "$WHITE" "$NC" "$slowdns_pubkey"
  else
    printf '  %bSlowDNS DNS public key:%b %bNot installed%b\n' "$WHITE" "$NC" "$YELLOW" "$NC"
  fi
  printf '%b-------------------------- SYSTEM RESOURCES -------------------------%b\n' "$RED" "$NC"
  printf '  %bRAM Used:%b  %-15s  %bCPU Used:%b  %-13s  %bBuffer:%b  %s\n' "$WHITE" "$NC" "$ram" "$WHITE" "$NC" "$cpu" "$WHITE" "$NC" "$buffer"
  line
}

wireguard_menu() {
  while true; do
    clear; menu_title 'WIREGUARD ACCOUNT MANAGEMENT'
    item 1 'Create WireGuard account'; item 2 'Renew WireGuard account'; item 3 'Delete WireGuard account'; item 4 'List WireGuard accounts'; item 5 'Show WireGuard link'; item 6 'Show WireGuard client config'; item 7 'Remove expired accounts'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) ask_account; bash "$script_dir/wireguard-accounts.sh" create "$account" "$validity"; pause ;;
      2) pick_account_store "$state_dir/wireguard-users.json" name WireGuard && { read -r -p 'Validity (days): ' validity; bash "$script_dir/wireguard-accounts.sh" renew "$account" "$validity"; }; pause ;;
      3) pick_account_store "$state_dir/wireguard-users.json" name WireGuard && bash "$script_dir/wireguard-accounts.sh" delete "$account"; pause ;;
      4) bash "$script_dir/wireguard-accounts.sh" list; pause ;;
      5) pick_account_store "$state_dir/wireguard-users.json" name WireGuard && bash "$script_dir/wireguard-accounts.sh" link "$account"; pause ;;
      6) pick_account_store "$state_dir/wireguard-users.json" name WireGuard && bash "$script_dir/wireguard-accounts.sh" config "$account"; pause ;;
      7) bash "$script_dir/wireguard-accounts.sh" cleanup; pause ;;
      0) return ;; *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

hysteria1_menu() {
  while true; do
    clear; menu_title 'HYSTERIA 1 ACCOUNT MANAGEMENT'
    item 1 'Create Hysteria 1 account'
    item 2 'Renew Hysteria 1 account'
    item 3 'Delete Hysteria 1 account'
    item 4 'List Hysteria 1 accounts'
    item 5 'Edit Hysteria 1 speeds'
    back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) ask_account; load_service_options; read -r -p 'Account password (Enter for generated password): ' password; V6_DOMAIN="$(primary_domain)" bash "$script_dir/hysteria1-accounts.sh" create "$account" "$validity" "${password:-$(openssl rand -hex 12)}"; unset password; pause ;;
      2) ask_account; bash "$script_dir/hysteria1-accounts.sh" renew "$account" "$validity"; pause ;;
      3) read -r -p 'Username: ' account; bash "$script_dir/hysteria1-accounts.sh" delete "$account"; pause ;;
      4) bash "$script_dir/hysteria1-accounts.sh" list; pause ;;
      5) read -r -p 'Upload Mbps: ' up; read -r -p 'Download Mbps: ' down; bash "$script_dir/hysteria1-accounts.sh" speed "$up" "$down"; pause ;;
      0) return ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

hysteria2_menu() {
  while true; do
    clear; menu_title 'HYSTERIA 2 ACCOUNT MANAGEMENT'
    item 1 'Create Hysteria 2 account'; item 2 'Renew Hysteria 2 account'; item 3 'Delete Hysteria 2 account'; item 4 'List Hysteria 2 accounts'; item 5 'Show Hysteria 2 link'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) ask_account; load_service_options; V6_DOMAIN="$(primary_domain)" bash "$script_dir/hysteria2-accounts.sh" create "$account" "$validity"; pause ;;
      2) pick_account_store "$state_dir/hysteria2-users.json" name 'Hysteria 2' && { read -r -p 'Validity (days): ' validity; bash "$script_dir/hysteria2-accounts.sh" renew "$account" "$validity"; }; pause ;;
      3) pick_account_store "$state_dir/hysteria2-users.json" name 'Hysteria 2' && bash "$script_dir/hysteria2-accounts.sh" delete "$account"; pause ;;
      4) bash "$script_dir/hysteria2-accounts.sh" list; pause ;;
      5) pick_account_store "$state_dir/hysteria2-users.json" name 'Hysteria 2' && bash "$script_dir/hysteria2-accounts.sh" uri "$account"; pause ;;
      0) return ;; *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}

settings_menu() {
  clear
  menu_title 'DOMAIN / OBFUSCATION SETTINGS'
  echo
  bash "$script_dir/service-options-v6.sh"
  pause
}

zivpn_menu() {
  while true; do
    clear
    menu_title 'ZIVPN ACCOUNT MANAGEMENT'
    item 1 'Create account'
    item 2 'Renew account'
    item 3 'Delete account'
    item 4 'List accounts'
    back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) read -r -p 'Password / username: ' account; read -r -p 'Validity (days): ' validity; V6_DOMAIN="$(primary_domain)" bash "$script_dir/zivpn-accounts.sh" create "$account" "$validity"; pause ;;
      2) pick_account_store "$state_dir/zivpn-users.json" password ZiVPN && { read -r -p 'Validity (days): ' validity; V6_DOMAIN="$(primary_domain)" bash "$script_dir/zivpn-accounts.sh" renew "$account" "$validity"; }; pause ;;
      3) pick_account_store "$state_dir/zivpn-users.json" password ZiVPN && bash "$script_dir/zivpn-accounts.sh" delete "$account"; pause ;;
      4) bash "$script_dir/zivpn-accounts.sh" list; pause ;;
      0) return ;;
      *) echo 'Invalid option.'; sleep 1 ;;
    esac
  done
}
utilities_menu() {
  while true; do
    clear; menu_title 'SYSTEM UTILITIES'
    item 1 'BBR status'; item 2 'Enable native kernel BBR'; item 3 'Netflix / streaming region check'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in 1) bash "$script_dir/utilities-v6.sh" status; pause;; 2) bash "$script_dir/utilities-v6.sh" enable-bbr; pause;; 3) bash "$script_dir/utilities-v6.sh" netflix; pause;; 0) return;; *) printf '%bInvalid option.%b\n' "$RED" "$NC"; sleep 1;; esac
  done
}
maintenance_menu() {
  while true; do
    clear; menu_title 'SERVICE CONTROLS'
    item 1 'Restart SSH services'; item 2 'Restart Xray'; item 3 'Restart UDP services'; item 4 'Restart WireGuard'; item 5 'Restart all Frimps services'; item 6 'Create managed-state backup'; item 7 'Remove expired managed accounts'; item 8 'View protocol logs'; item 9 'Start a protocol'; item 10 'Stop a protocol'; item 11 'Show protocol status'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) bash "$script_dir/maintenance-v6.sh" restart ssh; pause;;
      2) bash "$script_dir/maintenance-v6.sh" restart xray; pause;;
      3) bash "$script_dir/maintenance-v6.sh" restart udp; pause;;
      4) bash "$script_dir/maintenance-v6.sh" restart wireguard; pause;;
      5) read -r -p 'Restart all managed services? [y/N] ' confirm; [[ "$confirm" =~ ^[Yy]$ ]] && bash "$script_dir/maintenance-v6.sh" restart all; pause;;
      6) bash "$script_dir/maintenance-v6.sh" backup; pause;;
      7) read -r -p 'Remove expired managed accounts? [y/N] ' confirm; [[ "$confirm" =~ ^[Yy]$ ]] && bash "$script_dir/maintenance-v6.sh" cleanup; pause;;
      8) protocol_logs_menu;;
      9) service_state_menu start;;
      10) service_state_menu stop;;
      11) service_state_menu status;;
      0) return;;
      *) printf '%bInvalid option.%b\n' "$RED" "$NC"; sleep 1;;
    esac
  done
}

service_state_menu() {
  local action="$1" rows number label status selected group
  while true; do
    clear
    menu_title "PROTOCOL ${action^^}"
    rows="$(V6_STATE_DIR="$state_dir" python3 "$script_dir/service-control.py" menu-status 2>/dev/null)" || rows=''
    if [[ -z "$rows" ]]; then
      echo 'Could not read protocol status. Check Python 3 and service-control.py.'
      pause
      return
    fi
    while IFS=$'\t' read -r number label status; do
      [[ -n "$number" ]] && item "$number" "$label [$status]"
    done <<<"$rows"
    back_item
    read_menu_option selected '  ► Select protocol: ' || return
    case "$selected" in
      1) group=hysteria1;;
      2) group=hysteria2;;
      3) group=wireguard;;
      4) group=slowdns;;
      5) group=zivpn;;
      6) group=udpcustom;;
      7) group=socksip;;
      8) group=xray;;
      0) return;;
      *) printf '%bInvalid option.%b\n' "$RED" "$NC"; sleep 1; continue;;
    esac
    if [[ $action == stop ]]; then
      echo 'Stopping disconnects this protocol. Accounts and settings are retained.'
    fi
    V6_STATE_DIR="$state_dir" python3 "$script_dir/service-control.py" "$action" "$group"
    pause
  done
}

protocol_logs_menu() {
  while true; do
    clear; menu_title 'PROTOCOL LOGS (LAST 100 LINES)'
    item 1 'SSH bridge'; item 2 'Xray'; item 3 'Hysteria 1'; item 4 'Hysteria 2'; item 5 'WireGuard'; item 6 'ZiVPN'; item 7 'SlowDNS'; item 8 'UDP Custom / BadVPN'; item 9 'SocksIP UDP'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in
      1) bash "$script_dir/maintenance-v6.sh" logs ssh; pause;;
      2) bash "$script_dir/maintenance-v6.sh" logs xray; pause;;
      3) bash "$script_dir/maintenance-v6.sh" logs hysteria1; pause;;
      4) bash "$script_dir/maintenance-v6.sh" logs hysteria2; pause;;
      5) bash "$script_dir/maintenance-v6.sh" logs wireguard; pause;;
      6) bash "$script_dir/maintenance-v6.sh" logs zivpn; pause;;
      7) bash "$script_dir/maintenance-v6.sh" logs slowdns; pause;;
      8) bash "$script_dir/maintenance-v6.sh" logs udpcustom; pause;;
      9) bash "$script_dir/maintenance-v6.sh" logs socksip; pause;;
      0) return;;
      *) printf '%bInvalid option.%b\n' "$RED" "$NC"; sleep 1;;
    esac
  done
}

ssh_menu() {
  while true; do
    clear; menu_title 'SSH ACCOUNT MANAGEMENT'; item 1 'Create SSH account'; item 2 'Renew SSH account'; item 3 'Delete SSH account'; item 4 'List SSH accounts'; item 5 'Show SlowDNS public key'; back_item
    read_menu_option x '  ► Option: ' || return
    case "$x" in 1) ask_account; bash "$script_dir/ssh-accounts.sh" create "$account" "$validity"; pause;; 2) ask_account; bash "$script_dir/ssh-accounts.sh" renew "$account" "$validity"; pause;; 3) bash "$script_dir/ssh-accounts.sh" choose-delete; pause;; 4) bash "$script_dir/ssh-accounts.sh" list; pause;; 5) bash "$script_dir/ssh-accounts.sh" show-slowdns-key; pause;; 0) return;; *) echo 'Invalid option.'; sleep 1;; esac
  done
}

while true; do
  load_runtime
  clear
  show_ports
  echo
  item 1 'SSH Account Management (SSH / SlowDNS / UDP Custom / SocksIP)'
  item 2 'Hysteria 1 Account Management (UDP)'
  item 3 'Hysteria 2 Account Management (UDP)'
  item 4 'WireGuard Account Management (UDP)'
  item 5 'ZiVPN Account Management (UDP)'
  item 6 'Xray Account Management (VLESS / VMess / Trojan / Shadowsocks)'
  item 7 'Monitor Active Connections'
  item 8 'Service Controls (start / stop / restart)'
  item 9 'Create Frimps Backup'
  item 10 'System Utilities (BBR / Netflix)'
  item 11 'Advanced Settings (domain / obfuscation)'
  item 12 'Reboot Server'
  printf '  [%b00%b] %bExit%b\n' "$RED" "$NC" "$BOLD" "$NC"
  echo
  read_menu_option choice '  ► Select an option: ' || exit 0
  case "$choice" in
    1) ssh_menu ;;
    2) hysteria1_menu ;;
    3) hysteria2_menu ;;
    4) wireguard_menu ;;
    5) zivpn_menu ;;
    6) bash "$script_dir/xray-menu.sh" ;;
    7) bash "$script_dir/maintenance-v6.sh" monitor; pause ;;
    8) maintenance_menu ;;
    9) bash "$script_dir/maintenance-v6.sh" backup; pause ;;
    10) utilities_menu ;;
    11) settings_menu ;;
    12) read -r -p 'Reboot server now? [y/N] ' confirm; [[ "$confirm" =~ ^[Yy]$ ]] && reboot ;;
    0) exit 0 ;;
    *) echo 'Invalid option.'; sleep 1 ;;
  esac
done

#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
domain="${V6_DOMAIN:-}"

die() { echo "v6 test installer: $*" >&2; exit 1; }
[[ "${EUID}" -eq 0 ]] || die "run as root"
[[ -n "$domain" ]] || die "set V6_DOMAIN to the primary hostname"

for command in jq haproxy nginx go openssl dropbear; do
  command -v "$command" >/dev/null 2>&1 || die "missing dependency: $command"
done

bash "$script_dir/install-v6.sh"
bash "$script_dir/render-backends.sh"
bash "$script_dir/render-routing.sh"
bash "$script_dir/validate-v6.sh"
bash "$script_dir/stage-services.sh"
bash "$script_dir/protocol-health-v6.sh" --staged

cat <<'EOF'

v6 test-VPS staging is complete.

No public listener has been enabled. Review the migration report and use the
TCP 443 preflight before designing a cutover around the actual legacy owner:

  ./migration-report.sh
  ./preflight-cutover.sh
EOF

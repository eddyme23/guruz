#!/usr/bin/env bash
# Build the UDP gateway from checksum-verified upstream source.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo 'Run as root.' >&2; exit 1; }
destination=/usr/local/bin/badvpn-udpgw
if [[ -x "$destination" ]] && "$destination" --help >/dev/null 2>&1; then
  exit 0
fi
apt-get -o DPkg::Lock::Timeout=1800 update
DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=1800 install -y ca-certificates curl build-essential cmake
work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT
commit=07268f02706e78e282e19641b5d1d41e8e89bf31
curl -fsSL --retry 3 --connect-timeout 15 --max-time 180 \
  "https://codeload.github.com/ambrop72/badvpn/tar.gz/$commit" -o "$work_dir/source.tar.gz"
printf '%s  %s\n' 51123892bb85ae89869c8b962c90881d9fcd37374f7899b27f32be360ee22133 "$work_dir/source.tar.gz" | sha256sum -c -
tar -xzf "$work_dir/source.tar.gz" -C "$work_dir"
cmake -S "$work_dir/badvpn-$commit" -B "$work_dir/build" \
  -DBUILD_NOTHING_BY_DEFAULT=1 -DBUILD_UDPGW=1 -DCMAKE_BUILD_TYPE=Release
cmake --build "$work_dir/build" --target badvpn-udpgw --parallel 2
binary="$work_dir/build/udpgw/badvpn-udpgw"
"$binary" --help >/dev/null
install -d -m 755 /usr/local/bin
install -m 755 "$binary" "$destination.new-$$"
mv -f -- "$destination.new-$$" "$destination"
echo 'Installed verified-source BadVPN UDP gateway.'

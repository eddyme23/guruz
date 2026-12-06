# Multi Script

Debian 12 required; run as root. The installer requests a TLS certificate for the primary domain only, using Cloudflare DNS validation.

Installation:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/eddyme23/guruz/main/install-frimps.sh)
```

For a downloaded archive, extract it and run:

```bash
chmod +x *.sh
bash ./install-frimps.sh
```

## Protocols and ports

| Service | Public ports / path |
|---|---|
| OpenSSH | 22 |
| SSH WebSocket | 80, 8080, 8880, 2082, 2086 |
| SSH SSL and SSH WebSocket TLS | 443 |
| Xray VLESS / VMess WebSocket, HTTPUpgrade and XHTTP | 80 NTLS / 443 TLS |
| Xray Trojan WebSocket | 443 TLS |
| Xray VLESS REALITY + Vision | 443 TCP |
| Xray VLESS / VMess / Trojan gRPC | 443 TLS, HTTP/2 |
| Shadowsocks 2022 | 8388 TCP |
| DNSTT / SlowDNS | UDP 53 to OpenSSH 22 |
| Hysteria 2 | UDP 443 |
| WireGuard | UDP 4000 |
| ZiVPN | UDP 6000-19999 |
| Hysteria 1 | UDP 20000-50000 |
| UDP Custom |UDP 50001-65535 |
| SocksIP | UDP 1195-3999 |
| BadVPN | 7300 |


Menu: `frimps-v6-menu` or `menu`. The SlowDNS DNS public key is shown on the main screen after installation and under SSH Account Management.

Xray account and transport details: [XRAY.md](XRAY.md).

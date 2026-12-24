# Xray and V2Ray transports in Guruz

Guruz installs pinned Xray-core v26.12.22 as `frimps-xray.service`. VLESS,
VMess, Trojan and Shadowsocks accounts are managed by the Guruz menu and stored
under `/etc/frimps-v6`. Xray starts with no default account.

## Transports and ports

| Protocol | Transport | Direct NTLS | TLS / secure | Path or service |
|---|---|---:|---:|---|
| VLESS | WebSocket | — | 443 | `/vless-ws` |
| VLESS | HTTPUpgrade | — | 443 | `/vless-upgrade` |
| VLESS | XHTTP | — | 443 | `/vless-xhttp` |
| VMess | WebSocket | — | 443 | `/vmess-ws` |
| VMess | HTTPUpgrade | — | 443 | `/vmess-upgrade` |
| Trojan | WebSocket | — | 443 | `/trojan-ws` |
| VLESS | TCP + REALITY + Vision | — | 443 | SNI routed |
| VLESS / VMess / Trojan | gRPC over HTTP/2 | — | 443 | `vless-grpc`, `vmess-grpc`, `trojan-grpc` |
| Shadowsocks 2022 | native TCP | configured port (8388 by default) | — | direct hostname |

HTTP transport links now require TLS. Previously exported NTLS HTTP links stop
working after the Xray upgrade. Re-export them from the menu. Native Shadowsocks
and REALITY retain their existing credentials. TLS and HTTP/2 share
Guruz's existing port 443 gateway. Xray binds its internal listeners to loopback;
Shadowsocks listens on its selected public TCP port when it has an active account.

## Installation and updates

Fresh `install-frimps.sh` runs Xray installation after the Guruz gateway and SSH
backend are ready. It verifies the pinned Xray release archive's SHA256 before
installation, then enables the Xray service and account-expiry timer.

To add or update Xray on an already installed Guruz server, run from the updated
checkout after backing up managed state:

```bash
cd /root/guruz &&
git pull --ff-only origin main &&
bash ./xray-install.sh &&
bash ./refresh-menu-v6.sh &&
bash ./xray-audit.sh
```

The installer needs Guruz's existing Go, Python, curl, jq, unzip, HAProxy, nginx
and systemd tools. It preserves the selected SSH backend, Xray identity, REALITY
keys, short ID and existing account credentials during reinstallation. It
updates gateway configuration and restarts the payload gateway, briefly
interrupting active gateway sessions. Future routing renders reapply Xray's
managed gateway routes.

On first install, a different direct hostname or REALITY address can be selected:

```bash
bash ./xray-install.sh --domain direct.example.com --reality-domain reality.example.com
```

Create DNS-only A records (and AAAA records only when IPv6 works on the VPS) for
the direct and REALITY names. TLS uses Guruz's primary domain and certificate.
The REALITY connection address is a DNS name; its SNI is the configured target
(default `www.microsoft.com`). HAProxy routes REALITY by that target SNI. The
installer does not create DNS records or change DNS proxy settings.

To update the REALITY target on an existing installation, run
`bash ./xray-install.sh --reality-sni www.microsoft.com`.
This preserves account credentials and REALITY keys, updates HAProxy routing,
and restarts the gateways. Re-export REALITY profiles so clients use the new SNI.
Verify target reachability from the VPS before using it.

To change the exported REALITY address later without rotating keys or restarting
Xray:

```bash
bash ./xray-accounts.sh reality-address --reality-domain reality.example.com
```

Re-export the VLESS link after changing the address. Keep its SNI, public key,
short ID and Vision flow unchanged.

## Accounts

Open main menu **6 — Xray Account Management**. Use **08 — Install or repair Xray**
when the service is missing. Installing restarts the TLS and payload gateways and
interrupts existing gateway sessions. Choose VLESS, VMess, Trojan or
Shadowsocks to create, renew, delete, list or export accounts. The menu also has
**Combined Xray accounts**, which creates one named account across all four
protocols with separate credentials and a shared expiry. It will not overwrite
an existing account with the same name. SSH accounts use a separate store.

CLI examples:

```bash
bash ./xray-accounts.sh create vless eddy 30
bash ./xray-accounts.sh links vless eddy
bash ./xray-accounts.sh create combined customer 30
bash ./xray-accounts.sh links combined customer
bash ./xray-accounts.sh renew combined customer 60
bash ./xray-accounts.sh list combined
bash ./xray-accounts.sh delete combined customer
```

Renewal preserves credentials. Combined changes are validated and applied as one
update; a failed validation or restart restores the prior account and config.
Account updates restart Xray and disconnect active Xray sessions. Expiry uses
inclusive UTC dates, with cleanup scheduled daily at 00:01 UTC. Exported links
contain private credentials; share them only with the intended user.

Shadowsocks uses `2022-blake3-aes-128-gcm` with a persistent server key and a
separate account key. Allow its configured TCP port through the VPS/provider
firewall and use a direct hostname. The listener is omitted when no active
Shadowsocks account remains.

## Verification

The Xray configuration blocks private, loopback, link-local and other reserved
destinations and enables per-user counters on a loopback-only API.

`xray-audit.sh` checks the Xray config, loopback listeners, HAProxy/nginx syntax,
service boot enablement and expiry timer. `protocol-health-v6.sh --live` also
runs the Xray audit when Xray is installed. These checks do not prove client
login, browsing or carrier compatibility; verify each exported profile and
reconnect behavior from a live client.

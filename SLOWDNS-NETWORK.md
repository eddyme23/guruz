# Optional SlowDNS network settings

Fresh installs keep the configured IPv4 listener and do not enable IPv6 or
NOTRACK automatically. From the repository, run as root:

```bash
# Keep the IPv4 listener and opt into scoped native nftables NOTRACK.
bash ./configure-slowdns-network.sh --dual-stack no --notrack yes

# Use both assigned global IP families without NOTRACK.
bash ./configure-slowdns-network.sh --dual-stack yes --notrack no

# Return to the base IPv4 listener and disable NOTRACK.
bash ./configure-slowdns-network.sh --dual-stack no --notrack no
```

Dual-stack uses `:53`. A conflicting DNS stub or listener aborts the change
without stopping it. Allow UDP 53 through provider and host IPv6 firewalls and
configure delegation and address records separately. A global IPv6 address
alone does not establish external IPv6 reachability.

NOTRACK is limited to assigned VPS addresses, inbound UDP destination 53 and
outbound UDP source 53. It uses only `inet frimps_slowdns_notrack`, with service
start and stop hooks. It does not add firewall allow rules or NAT, and does not
flush another table. Enable it only when the host permits untracked DNS packets
and this listener does not require connection-tracked DNAT or SNAT.

Network changes disconnect SlowDNS sessions. The command prints a backup
location and rollback command. To restore a backup later, run:

```bash
bash ./configure-slowdns-network.sh --rollback /var/backups/frimps-v6/slowdns-network/EXACT-BACKUP
```

Rollback restores only SlowDNS network configuration and restarts the
SlowDNS service.

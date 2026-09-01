# Homelab DNS Infrastructure — taufiq.lab (Pi-hole)
**Author:** Taufiq
**Domain:** `taufiq.lab`
**DNS server:** Pi-hole, CT 120 (`linux-pihole`), Tailscale IP `100.84.5.78`
**VPN mesh:** Tailscale (Split DNS, global override)

---

## Table of Contents

1. [Lab Environment Overview](#1-lab-environment-overview)
2. [Why Pi-hole](#2-why-pi-hole)
3. [Architecture](#3-architecture)
4. [Build Log](#4-build-log)
5. [DNS Records Reference](#5-dns-records-reference)
6. [Testing & Verification](#6-testing--verification)
7. [Troubleshooting Log](#7-troubleshooting-log)
8. [Operations Cheatsheet](#8-operations-cheatsheet)

---

## 1. Lab Environment Overview

### Pi-hole host

| Component | Value |
|---|---|
| Proxmox CT | 120 (`linux-pihole`) |
| Provisioned via | Terraform (`infrastructure/terraform/homelab-infra.tf`) |
| VLAN | 10 (Management) — static IP `10.0.10.10/24` |
| Tailscale IP | `100.84.5.78` |
| Pi-hole version | v6.4.3 |
| DNS bind | `tailscale0` + loopback only (`listeningMode = "SINGLE"`) — invisible to the LAN/VLANs, same as every other Tailscale-only admin surface in this homelab |

### Live fleet with DNS coverage

| Hostname | Tailscale IP | What it is |
|---|---|---|
| `proxmox.taufiq.lab` | 100.97.8.93 | Proxmox host |
| `linux-pihole.taufiq.lab` / `pihole.taufiq.lab` | 100.84.5.78 | This DNS server |
| `linux-mysql.taufiq.lab` / `mysql.taufiq.lab` | 100.78.80.42 | MySQL (CT) |
| `linux-mysql-2.taufiq.lab` / `mysql2.taufiq.lab` | 100.123.221.89 | MySQL #2 (CT) |
| `linux-mariadb.taufiq.lab` / `mariadb.taufiq.lab` | 100.112.107.1 | MariaDB (CT) |
| `linux-mariadb-2.taufiq.lab` / `mariadb2.taufiq.lab` | 100.97.35.29 | MariaDB #2 (CT) |
| `linux-postgres.taufiq.lab` / `postgres.taufiq.lab` | 100.72.187.124 | PostgreSQL (CT) |
| `linux-vault.taufiq.lab` / `vault.taufiq.lab` | 100.112.41.113 | HashiCorp Vault (CT) |
| `linux-gh-runner.taufiq.lab` / `gh-runner.taufiq.lab` | 100.72.6.40 | Self-hosted GitHub Actions runner (CT) |
| `linux-mini-io.taufiq.lab` / `minio.taufiq.lab` | 100.73.172.85 | MinIO S3 storage (VM) |
| `linux-observability.taufiq.lab` / `observability.taufiq.lab` | 100.77.185.81 | Prometheus/Grafana/Loki/Alertmanager (CT) |
| `linux-k3s.taufiq.lab` / `k3s.taufiq.lab` | 100.109.241.125 | k3s control plane (CT) |
| `linux-k3s-2.taufiq.lab` / `k3s2.taufiq.lab` | 100.96.7.52 | k3s agent (CT) |
| `linux-k3s-3.taufiq.lab` / `k3s3.taufiq.lab` | 100.121.97.61 | k3s agent, ArgoCD/observability (CT) |
| `ansible.taufiq.lab` | 100.112.163.39 | WSL Ansible control node (client) |

Stopped/decommissioned VMs (`app-server`, `linux-sql-server`, `spring-boot-app`, `linux-oracle-db`, `linux-mongodb`) intentionally have no DNS record — a name that resolves to a machine that's been off for weeks is worse than no name at all.

---

## 2. Why Pi-hole

Every device on the tailnet needed readable names for the fleet (`linux-mysql.taufiq.lab` instead of memorizing `100.78.80.42`), plus network-wide ad/tracker blocking that follows a device anywhere it has Tailscale connected — not just on the home LAN.

Pi-hole covers both: it's a fork of dnsmasq at its core (the FTL engine), so it does the authoritative/forwarding DNS job just as well, and it adds blocklist filtering plus a query-log dashboard on top. The honest tradeoff, measured directly (see [§6](#6-testing--verification)): Pi-hole is measurably slower per-query than bare dnsmasq — sub-millisecond overhead from the blocklist lookup and SQLite query logging — but that's imperceptible against real-world DNS round-trip times, and the ad-blocking + management UI were always the actual point, not raw speed.

---

## 3. Architecture

**Authoritative + forwarding, same split-horizon model as before:**
- `*.taufiq.lab` — Pi-hole answers directly from its local DNS records (`dns.hosts` in `/etc/pihole/pihole.toml`), instant, no upstream query.
- Everything else — forwarded to `8.8.8.8` / `1.1.1.1`, filtered against blocklists first (ad/tracker domains return `0.0.0.0` instead of being forwarded).

**Delivery — Tailscale Split DNS, global override:**
Tailscale's admin console (`https://login.tailscale.com/admin/dns`) has Pi-hole (`100.84.5.78`) set as a **global nameserver** with **"Override DNS servers"** enabled — not domain-restricted. Every Tailscale-connected device resolves *all* DNS through Pi-hole, wherever that device physically is, as long as Tailscale is connected. This is the one architectural change from how DNS worked before Pi-hole: previously Split DNS was restricted to `taufiq.lab` only, so ad-blocking was never actually in the path.

```
                    DNS Query arrives
                    (from ANY Tailscale-
                     connected device,
                     ANY network)
                           │
                           ▼
              ┌────────────────────────┐
              │  Pi-hole (100.84.5.78) │
              │  tailscale0 + lo only  │
              └────────────────────────┘
                           │
           ┌───────────────┼───────────────┐
           │               │               │
           ▼               ▼               ▼
     *.taufiq.lab    on a blocklist?    everything
           │               │               else
           ▼               ▼               ▼
    Answered from    Returns 0.0.0.0   Forwarded to
    dns.hosts,        (blocked)        8.8.8.8 / 1.1.1.1
    no upstream call
```

**Interface binding** — same reasoning as the DNS server that came before it: bound only to `tailscale0` + loopback, so it's unreachable from the LAN or any VLAN directly, only via the Tailscale mesh.

---

## 4. Build Log

### What I Built

- **CT 120 (`linux-pihole`)** — new LXC, Terraform-managed, Management VLAN (10), static IP `10.0.10.10`, Tailscale IP `100.84.5.78`.
- **Pi-hole v6.4.3**, unattended install, DNS bound to `tailscale0` + loopback only.
- Every `taufiq.lab` record built from **live fleet state** (`tailscale status` + `qm`/`pct list` on Proxmox) — not carried forward from any prior config, to avoid propagating stale entries.
- **Tailscale Split DNS set to global override** — see [§3](#3-architecture).
- Credentials in Vault: `secret/pihole` (`admin_password`, `host`) and `secret/opnsense` (`username`, `password`, `host` — needed mid-build, see below), same pattern as `secret/proxmox`.

### What Broke, How I Found It, and How I Recovered

**1. New CT got no IP on the Management VLAN**

Broke: CT 120 came up with no IPv4 address — `systemd-networkd` stuck waiting on a DHCP lease that never arrived.

Found it: OPNsense's Kea DHCP only has subnets configured for VLANs 20 through 80 — Management (VLAN 10) is static-only by design (Proxmox's own management interface, `10.0.10.2`, is static too). Confirmed directly in the Kea DHCPv4 reservation UI — its subnet dropdown listed only `.20` through `.80`, no `.10`.

![OPNsense's Kea DHCPv4 reservation subnet dropdown — only VLANs 20 through 80 are listed, no 10.0.10.0/24](pihole-migration-vlan10-no-kea-subnet.png)

Recovered: set a static IP directly on the container (`pct set 120 --net0 ...,ip=10.0.10.10/24,gw=10.0.10.1`), the same way Proxmox's own VLAN 10 interface is configured — no DHCP reservation needed for this VLAN.

**2. `tailscaled` wouldn't start inside the new CT**

Broke: `tailscale up` failed with "failed to connect to local tailscaled; it doesn't appear to be running," `systemctl status tailscaled` showed it crash-looping.

Found it: `/dev/net/tun` didn't exist inside the unprivileged LXC — Terraform's `features { nesting = true }` alone doesn't grant tun/tap device access. `linux-observability` (CT 114) already had the fix for this in its raw `pct` config, just never expressed in the Terraform resource itself.

Recovered: appended the same two lines to `/etc/pve/lxc/120.conf` directly (`lxc.cgroup2.devices.allow: c 10:200 rwm` and `lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file`), `pct reboot 120`. `/dev/net/tun` appeared and `tailscaled` started cleanly.

**3. Pi-hole v6's local DNS records don't live where every guide says**

Broke: wrote `/etc/pihole/hosts/custom.list` (the classic Pi-hole local-DNS file) with every record — every `taufiq.lab` lookup still came back `NXDOMAIN`, forwarded all the way to the real root servers.

Found it: Pi-hole v6 moved almost all config into a single `/etc/pihole/pihole.toml`, including local DNS records (`dns.hosts = [...]`) — `custom.list` is a vestige of the old (v5) format and FTL v6 doesn't read it at all, silently.

Recovered: set every record via `pihole-FTL --config dns.hosts '[...]'` instead (a JSON array of `"IP hostname [alias ...]"` strings), which writes correctly into `pihole.toml`. Confirmed via `dig @127.0.0.1` immediately after, and now visible/editable directly in the web UI under **Settings → Local DNS Records**.

![Pi-hole's Local DNS Settings page listing every migrated record, editable directly in the UI](pihole-migration-local-dns-records.png)

**4. OPNsense credentials/API access didn't exist anywhere accessible**

Needed a one-time GUI login to check Kea DHCP (see #1) — no `secret/opnsense` existed in Vault, and OPNsense's REST API needs a separately-generated key/secret pair, not the GUI password, so API automation wasn't an option either.

Recovered: got the credential, stored it in Vault, reached the GUI via an SSH tunnel through Proxmox (`ssh -L 8443:10.0.10.1:443 proxmox`) since OPNsense isn't on the tailnet and its GUI only listens on the Management VLAN.

**5. Tailscale Split DNS change**

![Tailscale admin DNS page mid-migration — Pi-hole added as the nameserver, still tagged "Split DNS" while domain-restriction was on](pihole-migration-tailscale-nameserver-split-dns.png)
![Tailscale admin DNS page after the change — Pi-hole moved to Global nameservers with "Override DNS servers" enabled](pihole-migration-tailscale-override-enabled.png)

**Not a bug, worth recording:** Linux VMs/CTs in this fleet have `CorpDNS: false` on their own Tailscale client — they never apply Tailscale-pushed DNS to their own OS resolver; Proxmox's cloud-init-injected `/etc/resolv.conf` (pointed at `8.8.8.8`) stays in place regardless of Split DNS settings. This is why SSH config (`~/.ssh/config`) uses static Tailscale IPs rather than DNS names, and why every verification in this doc checks resolution from Proxmox and a real client (`msi-laptop`), never from inside a VM/CT's own shell.

---

## 5. DNS Records Reference

Authoritative source is Pi-hole's own config — query it directly rather than trusting this table if they ever disagree:

```bash
ssh proxmox "pct exec 120 -- pihole-FTL --config dns.hosts"
```

See [§1](#1-lab-environment-overview) for the current table.

### Adding a new record

Either via the web UI (**Settings → Local DNS Records**, `http://pihole.taufiq.lab/admin`), or from the CLI:

```bash
ssh proxmox "pct exec 120 -- pihole-FTL --config dns.hosts '[\"<ip> <name>.taufiq.lab\", ...all existing entries...]'"
```

Note this replaces the whole array — always include every existing entry, not just the new one.

---

## 6. Testing & Verification

Full terminal test suite run from Proxmox (reaches Pi-hole over Tailscale) — **36/36 passed**:

```
=== 1. Internal taufiq.lab records (against Pi-hole) ===
  PASS  (all 28 hostnames/aliases — every entry in §1's table)

=== 2. External domain resolution (forwarded upstream) ===
  PASS  google.com                                    resolved to 172.217.25.78
  PASS  github.com                                    resolved to 20.205.243.166
  PASS  cloudflare.com                                resolved to 104.16.133.229

=== 3. Ad/tracker blocking ===
  PASS  doubleclick.net (should be blocked)           got 0.0.0.0
  PASS  googleadservices.com (should be blocked)      got 0.0.0.0
  PASS  googlesyndication.com (should be blocked)     got 0.0.0.0

=== 4. NXDOMAIN handling (genuinely nonexistent domain) ===
  PASS  nonexistent .taufiq.lab name                  got NXDOMAIN

=== 5. Interface binding — Pi-hole invisible on the LAN/Management VLAN ===
  PASS  Pi-hole did not answer on 10.0.10.10 (bound to tailscale0 only, as intended)

=== RESULTS: 36 passed, 0 failed ===
```

![Pi-hole dashboard shortly after cutover — doubleclick.net and speeddials.opera.com already caught and blocked, linux-mysql.taufiq.lab visible in Top Permitted Domains confirming internal resolution works](pihole-migration-dashboard-live.png)

Also confirmed end-to-end from `msi-laptop` with **no explicit DNS server set** — i.e. via the real Tailscale-pushed path every device actually uses, not a direct query to Pi-hole: internal names resolve, `google.com` resolves normally, `doubleclick.net` returns `0.0.0.0`.

### Performance: Pi-hole vs. the dnsmasq it replaced

Benchmarked head-to-head from Proxmox (dnsmasq temporarily restarted for this test only, then stopped again — it stays decommissioned):

| Test | dnsmasq | Pi-hole |
|---|---|---|
| Internal record, avg of 30 queries | 0.10 ms | 0.83 ms |
| External domain (warm cache), avg of 30 queries | 0.20 ms | 1.03 ms |

Pi-hole is measurably **slower**, not faster — roughly 0.7–0.8ms of added overhead from the blocklist gravity-database lookup and SQLite query logging that dnsmasq never did. Recorded here honestly rather than glossed over: the reason to run Pi-hole was always the ad-blocking and management UI ([§2](#2-why-pi-hole)), not raw query latency, and sub-millisecond overhead is not something any real usage would ever notice.

### Real database connections, and a stale hosts file it uncovered

Tested actual connections (not just `dig`) against all 5 configured databases, using the DNS names, from clients real firewall rules actually permit:

| Database | DNS via Pi-hole | Result |
|---|---|---|
| PostgreSQL | ✅ resolved correctly | Reached the real service — genuine `password authentication failed` response (Postgres's own auth, not a network/DNS issue) |
| MySQL | ✅ resolved correctly | Reached the real service — genuine MySQL `Access denied for user 'root'@...` (MySQL's own host-scoped grant, not network/DNS) |
| MariaDB | ✅ resolved correctly | Same — reached the service, genuine access-denied response |

All 5 databases resolve correctly through Pi-hole; every connection that reached a database did so via a Pi-hole-resolved address. The `root`/`postgres` auth failures are pre-existing DB-level access controls (user-to-host grants), unrelated to this migration.

**A real bug this surfaced, not a DNS problem:** `msi-laptop` (this Windows laptop) initially failed to connect to `linux-postgres.taufiq.lab` and `linux-mysql.taufiq.lab` — not from DNS being slow or wrong, but because `C:\Windows\System32\drivers\etc\hosts` had a **stale block from 17 July 2026**, added weeks before the Pi-hole migration, hardcoding 10 `taufiq.lab` hostnames (`mariadb`, `postgres`, `mysql`, `oracle-db`, `sql-server`/`mssql`, `app-server`, `spring-boot-app`, `mini-io`/`minio`, `mongodb`, `vault`) to their **old, now-decommissioned** IPs. The hosts file always wins over DNS, so every real application on this laptop — browsers, the `mysql`/`psql` clients, `Resolve-DnsName`, `Test-NetConnection` — was silently resolving these names to dead machines, regardless of how correct Pi-hole's own records were.

This nearly went unnoticed because `nslookup` on Windows famously **bypasses the hosts file** and queries the DNS server directly — so `nslookup linux-mysql.taufiq.lab` correctly showed Pi-hole's live answer even while every other tool on the same machine was silently getting the stale one. `nslookup` alone is not a trustworthy way to verify "does this app actually reach the right host" on Windows.

Recovered: removed the stale block from the hosts file (required an elevated Notepad session — this session has no admin rights on the host), flushed the DNS cache, re-tested. Clean numbers afterward, isolating DNS lookup from TCP connect:

```
Resolved: 100.72.187.124
DNS lookup: 56 ms
TCP connect: 8 ms
Total (DNS + connect): 112 ms
Connected: True
```

~112ms total for DNS + TCP handshake over the Tailscale tunnel — effectively immediate.

---

## 7. Troubleshooting Log

See [§4](#4-build-log) for the issues hit during the actual build (VLAN 10 DHCP, `/dev/net/tun`, `custom.list` vs `pihole.toml`, OPNsense access), and [§6](#6-testing--verification) for the stale-hosts-file issue found during later connection testing. `pihole-FTL` itself has stayed up continuously since first install with no service-level intervention needed.

---

## 8. Operations Cheatsheet

```bash
# --- Pi-hole management ---
ssh proxmox "pct exec 120 -- pihole-FTL --config dns.hosts"        # list local DNS records
ssh proxmox "pct exec 120 -- systemctl status pihole-FTL"          # service health
ssh proxmox "pct exec 120 -- pihole -up"                            # update Pi-hole + gravity

# --- DNS testing ---
dig @100.84.5.78 linux-mysql.taufiq.lab      # from Linux (any host that has dig)
Resolve-DnsName -Server 100.84.5.78 linux-mysql.taufiq.lab   # PowerShell / Windows

# --- Web UI ---
# http://pihole.taufiq.lab/admin  or  http://100.84.5.78/admin
# password: Vault secret/pihole, field admin_password

# --- Tailscale ---
tailscale status                  # list all tailnet devices and IPs
tailscale dns status              # show DNS config actually in effect on this device

# --- Vault lookups used in this doc ---
ssh linux-vault "VAULT_ADDR=http://127.0.0.1:8200 vault kv get secret/pihole"
ssh linux-vault "VAULT_ADDR=http://127.0.0.1:8200 vault kv get secret/opnsense"
```

---

*Migrated from dnsmasq to Pi-hole: 1 September 2026.*
*Lab domain: taufiq.lab*
*DNS server: Pi-hole on `linux-pihole` CT 120 (100.84.5.78)*
*VPN mesh: Tailscale, Split DNS global override*

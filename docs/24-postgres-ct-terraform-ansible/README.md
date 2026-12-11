# PostgreSQL CT with Terraform and Ansible

**Date:** 2026-12-11

## Why I built this

- I am starting the homelab again from scratch.
- First piece: a PostgreSQL server I can develop apps against.
- I wanted it described in code, so it can be rebuilt without redoing the steps by hand.

## 1. Summary

- PostgreSQL 18.7 runs in an LXC container (CT 100, `postgres`) on Proxmox.
- The database is reachable over Tailscale at `100.77.64.101:5432`.
- The setup is described in code: Terraform for the container, Ansible for everything inside it.
- Two unused virtual networks were removed from the Proxmox host.

## 2. Environment

| Item | Value |
|---|---|
| Proxmox VE | 9.1.1, node name `taufiq` |
| Host resources | 4 CPUs, 15 GiB RAM, `local` directory storage |
| Host LAN address | `192.168.0.10` |
| Host Tailscale address | `100.97.8.93` |
| Router at the Proxmox site | `192.168.0.1` |
| Control machine | WSL Ubuntu on the Windows laptop |

- The host had no containers or VMs before this work.
- The laptop is on a different physical network from Proxmox, although both use `192.168.0.x`.
- Because of this, the laptop cannot reach `192.168.0.x` addresses at the Proxmox site directly. It uses Tailscale.

## 3. The container

| Setting | Value |
|---|---|
| ID and hostname | 100, `postgres` |
| Template | Ubuntu 24.04 |
| Type | Unprivileged, nesting enabled |
| CPU, memory, swap | 2 cores, 2048 MB, 512 MB |
| Disk | 16 GB on `local` |
| LAN address | `192.168.0.50/24`, gateway `192.168.0.1` |
| DNS servers | `192.168.0.1`, `1.1.1.1` |
| Timezone | Asia/Kuala_Lumpur |
| Start on boot | Yes |
| Extra device | `/dev/net/tun`, needed by Tailscale |

- **Why a container:** it uses far less memory than a VM, which is enough for a development database.
- **Why unprivileged:** root inside the container is not root on the host.
- **Why its own DNS servers:** the host's DNS was broken at the time of creation.

## 4. PostgreSQL

### 4.1 Installation

- Installed from the official PostgreSQL repository (PGDG), not the Ubuntu one.
- The `en_US.UTF-8` locale is generated **before** installing, so the database is created as UTF8.

### 4.2 Settings

File: `/etc/postgresql/18/main/conf.d/10-custom.conf`

| Setting | Value |
|---|---|
| `listen_addresses` | `*` |
| `password_encryption` | `scram-sha-256` |
| `shared_buffers` | 512MB |
| `effective_cache_size` | 1536MB |
| `work_mem` | 8MB |
| `maintenance_work_mem` | 128MB |
| `random_page_cost` | 1.1 |
| `shared_preload_libraries` | `pg_stat_statements` |
| `log_min_duration_statement` | 500ms |
| `idle_in_transaction_session_timeout` | 10min |

- Memory values are sized for a 2 GB container.
- Queries slower than 500 ms are written to the log.
- Sessions left idle inside a transaction are closed after 10 minutes.

### 4.3 Users and database

| User | Purpose | Rights |
|---|---|---|
| `dba` | Administration | Superuser |
| `dev` | Migrations and daily development | Owns `appdb`, can create databases |
| `app` | The running application | Read and write rows in `appdb` only |

- **Why three users:** a leaked application password cannot be used to change or drop tables.
- `app` automatically gets access to tables that `dev` creates.
- `app` does **not** get access to tables that `dba` creates, so create tables as `dev`.
- A new database needs its own grants for `app`.
- Public access to `appdb` and to the `postgres` database is revoked.

### 4.4 Access rules (`pg_hba.conf`)

| Source | Result |
|---|---|
| Local socket, `postgres` user | Allowed by operating system identity |
| Local socket, other users | Password |
| Network, `postgres` user | Rejected |
| `127.0.0.1` and `::1` | Password |
| `192.168.0.0/24` | Password |
| Tailscale ranges (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`) | Password |

- The built-in superuser can never log in over the network.
- The Tailscale rule allows any device on the tailnet. A password is still required.

### 4.5 Backups

- A full dump (`pg_dumpall`) runs every night at 02:30.
- Files are stored in `/var/backups/postgresql` and kept for 7 days.
- The backups sit on the same disk as the database. They protect against accidental deletion, not disk failure.
- Restoring a backup has not been tested.

## 5. How to connect

```env
DATABASE_URL=postgresql://app:<app password>@100.77.64.101:5432/appdb
MIGRATION_DATABASE_URL=postgresql://dev:<dev password>@100.77.64.101:5432/appdb
```

- Passwords are **not** written in this document.
- Read them in WSL from `~/homelab-postgres/secrets/` (files `dba`, `dev`, `app`).
- Use the IP address. The name `postgres.taile932d8.ts.net` did not resolve on the laptop.
- An SSH tunnel also works as a fallback:

```bash
ssh -N -L 5433:192.168.0.50:5432 root@100.97.8.93
```

## 6. Network changes

### 6.1 Host DNS

- **Problem:** Tailscale pointed the host at a DNS server (`100.84.5.78`) that it could not reach. Package and template downloads failed.
- **Fix:** Tailscale DNS was turned off on the host. Tailscale itself stays connected.

```bash
tailscale set --accept-dns=false
```

- The host now uses `8.8.8.8`.

### 6.2 Tailscale in the container

- The container was given `/dev/net/tun` and restarted.
- Tailscale was installed and approved through a login link.
- It runs with `--accept-dns=false`, so it keeps its own DNS servers.

### 6.3 Removed virtual networks

| Removed | What it was | Why removed |
|---|---|---|
| `vmbr1` | Bridge with no physical port, noted as "isolated lab network" | No guests used it |
| `vmbr0.10` | VLAN 10, host address `10.0.10.2/24` | No guests used it, and `10.0.10.1` did not answer |

- A copy of the old network file is on the host at `/root/interfaces.bak-2026-12-11`.
- To restore both networks, run this on Proxmox:

```bash
cp /root/interfaces.bak-2026-12-11 /etc/network/interfaces && ifreload -a
```

### 6.4 Current networks

| Interface | Address | Role |
|---|---|---|
| `vmbr0` | `192.168.0.10/24` | Main LAN bridge on `nic0`, VLAN aware |
| `tailscale0` | `100.97.8.93/32` | Remote access |
| `nic0` | none | Wired port carrying `vmbr0` |
| `wlp1s0` | none | Wi-Fi, not used |

- `nic1` is still listed in the network file but does not exist on the machine. It is harmless.

## 7. Infrastructure as code

- Code in this repo: [`infrastructure/postgres-ct/`](../../infrastructure/postgres-ct/)
- Working copy in WSL, which holds `.env`, `secrets/` and the state file: `~/homelab-postgres`

```
postgres-ct/
├── README.md
├── .env                  Proxmox API token (not in git)
├── secrets/              database passwords (not in git)
├── terraform/
│   ├── main.tf           the container
│   └── variables.tf      ID, address, template, SSH key
└── ansible/
    ├── ansible.cfg
    ├── inventory.yml     where to connect
    ├── site.yml          all configuration steps
    ├── files/            PostgreSQL settings, backup script
    └── templates/        access rules
```

### 7.1 Who does what

- **Terraform** creates and manages the container (provider `bpg/proxmox`).
- **Ansible** handles the TUN device, SSH key, PostgreSQL, users, backups and Tailscale.
- The TUN device is in Ansible because Proxmox only lets `root@pam` set it, not an API token.
- Ansible reaches the container by jumping through the Proxmox host.
- The existing CT 100 was **imported** into Terraform, not rebuilt.

### 7.2 Proxmox API token

- User `terraform-pg@pve`, token `tf`.

| Path | Role |
|---|---|
| `/` | PVEAuditor |
| `/vms` | PVEVMAdmin |
| `/storage/local` | PVEDatastoreUser |
| `/sdn/zones` | PVESDNUser |

- The token can administer every VM and container on the host. Keep `.env` private.

### 7.3 Applying changes

Run in WSL:

```bash
cd ~/homelab-postgres
set -a; . ./.env; set +a
terraform -chdir=terraform apply
cd ansible && ansible-playbook site.yml
```

- Make changes in the code, not by hand on the server, so the two stay in step.
- Terraform refuses to destroy the database container (`prevent_destroy`).
- To rotate a password, delete its file in `secrets/` and run the playbook again. This has not been tested.

### 7.4 Rebuilding from nothing

1. Make sure the Ubuntu template exists on Proxmox:
   `pveam download local ubuntu-24.04-standard_24.04-2_amd64.tar.zst`
2. Create a Tailscale auth key and export it as `TS_AUTHKEY`.
3. If it replaces an old container, run `ssh-keygen -R 192.168.0.50` to forget the old SSH key.
4. Run the commands in section 7.3.
5. Restore the data from a backup.

- A rebuilt container may get a different Tailscale IP.

## 8. What was tested

- All three users logged in through the Tailscale address (run from inside the container).
- The laptop reached port 5432 over Tailscale.
- `app` could read and write rows, but could not create or drop tables.
- `postgres` was rejected over the network.
- After importing, Terraform reported no differences and a repeat Ansible run changed nothing.
- A throwaway container (CT 101) was built from the code, checked, then deleted. Tailscale was skipped in that test.
- After removing the two networks, the host, the router, the container and PostgreSQL all responded.

## 9. Problems met along the way

| Problem | Cause | Fix |
|---|---|---|
| Template list update failed | Host DNS server unreachable | Turned off Tailscale DNS |
| Laptop could not reach `192.168.0.50` | Different network using the same address range | SSH tunnel, then Tailscale |
| First backup run failed | Script started in a folder `postgres` cannot read | Script now changes to `/` first |
| Tailscale install failed | `curl` was missing | Installed `curl` |

## 10. Still to do

- [ ] Limit database access to your own Tailscale devices, if others should not connect.
- [ ] Turn off key expiry for `postgres` in the Tailscale admin console, if not already done.
- [ ] Check the DNS server `100.84.5.78` in the Tailscale admin console.
- [ ] Reserve or exclude `192.168.0.50` in the router's DHCP settings.
- [ ] Copy database backups to another machine, and test a restore.
- [ ] Back up `secrets/`, `.env` and `terraform/terraform.tfstate`.
- [ ] Remove `/root/pg-credentials.txt` on CT 100. It is an old copy of the passwords that the code does not update.

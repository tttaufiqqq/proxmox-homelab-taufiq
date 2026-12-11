# HashiCorp Vault with Terraform and Ansible

**Date:** 2026-12-11

## Why I built this

- My database passwords and API tokens were spread across files on my laptop.
- I wanted one place to keep and look up secrets.

## What I built

- HashiCorp Vault 2.2.2 in an LXC container, from the official HashiCorp repository.
- Available at `https://vault.lab.tttaufiqqq.com` through [Caddy](../25-caddy-reverse-proxy/README.md), and listed on the [dashboard](../26-homepage-dashboard/README.md).
- Terraform for the container and Ansible for everything inside it, in [`vault-ct/`](vault-ct/).

![Vault dashboard after logging in](images/01-vault-dashboard.png)

## The container

| Setting | Value |
|---|---|
| ID and hostname | 104, `vault` |
| Template | Ubuntu 24.04 |
| Type | Unprivileged, nesting enabled |
| CPU, memory, swap, disk | 1 core, 1024 MB, 512 MB, 8 GB |
| LAN address | `192.168.0.54/24` |
| Port | `8200` |

- It has no Tailscale of its own. It is reached through Caddy.

## Configuration

| Setting | Value |
|---|---|
| Storage | Integrated storage (Raft), single node |
| TLS | Self-signed certificate on Vault, trusted certificate on Caddy |
| `disable_mlock` | `true`, because memory locking is not available in an unprivileged container |
| Audit log | `/var/log/vault/audit.log` |
| Secrets engine | Key-value version 2 at `secret/` |
| Login | Username and password, with an `admin` policy |

## Initialising and unsealing

- Vault was initialised with 3 unseal keys, any 2 of which open it.
- The keys and the root token are saved only on the control machine, in `secrets/vault-init.json`, which git ignores.
- Losing that file means losing the data.
- Vault is **sealed after every restart**. To open it:

```bash
cd ansible && ansible-playbook unseal.yml
```

- Unsealing is manual on purpose. Automatic unsealing would keep the keys next to the data.

## What is stored

```
secret/databases/postgres/{dba,dev,app}
secret/databases/mysql/{dba,dev,app}
secret/infra/cloudflare
secret/infra/proxmox
```

![One stored secret and the paths used to read it](images/02-vault-secret-path.png)

- The value is on the **Secret** tab. The Overview tab shows the paths used in the API, policies and CLI.
- These are copies. The playbooks for the other services still read their own `secrets/` files.
- Running this playbook again restores these entries from those files, so change a database password there, not in Vault.
- Secrets added by hand under other paths are left alone.

## Running it

Run from WSL, inside a copy of `vault-ct/`:

```bash
set -a; . ~/homelab-postgres/.env; set +a
terraform -chdir=terraform init
terraform -chdir=terraform apply
cd ansible && ansible-playbook site.yml
```

- The playbook expects the projects from docs 24, 25 and 27 in the home directory.

## What was tested

- The health check from the laptop returned initialised and unsealed, with a trusted certificate.
- Logging in as the admin user worked, and all eight secrets were listed.
- A second Ansible run changed nothing.
- Not tested: unsealing after a real restart, backup and restore, or rebuilding in one pass.

## Problems met along the way

| Problem | Cause | Fix |
|---|---|---|
| The step that copies secrets failed with a template syntax error | Escaped quotes were used where plain quotes were needed | Fixed the template and ran the playbook again |

## Still to do

- [ ] Save a copy of the unseal keys somewhere other than the laptop.
- [ ] Back up Vault's data with Raft snapshots, off this machine.
- [ ] Give apps their own read-only access (AppRole) instead of using the admin user.
- [ ] Limit who can reach Vault with Tailscale access rules.
- [ ] Stop using the root token for playbook runs.

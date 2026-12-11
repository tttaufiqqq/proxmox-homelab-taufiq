# MySQL CT with Terraform and Ansible

**Date:** 2026-12-11

## Why I built this

- I wanted MySQL for app development, set up the same way as [PostgreSQL](../24-postgres-ct-terraform-ansible/README.md).
- I wanted to see whether a new service would show up on the [dashboard](../26-homepage-dashboard/README.md) automatically.

## What I built

- MySQL 8.4 LTS (8.4.13) in an LXC container, from the official MySQL repository.
- Three users with different rights, nightly backups and Tailscale.
- Terraform for the container and Ansible for everything inside it, in [`mysql-ct/`](mysql-ct/).

## The container

| Setting | Value |
|---|---|
| ID and hostname | 103, `mysql` |
| Template | Ubuntu 24.04 |
| Type | Unprivileged, nesting enabled |
| CPU, memory, swap, disk | 2 cores, 2048 MB, 512 MB, 16 GB |
| LAN address | `192.168.0.53/24` |
| Tailscale address | `100.82.97.36` |
| Port | `3306` |

## Users and database

| User | Purpose | Rights |
|---|---|---|
| `dba` | Administration | All privileges, can grant |
| `dev` | Migrations and daily development | Everything in `appdb` and `appdb_*` |
| `app` | The running application | Read and write rows in `appdb` |

- Each user exists for `localhost`, `192.168.0.0/24` and `100.64.0.0/10`.
- `root` can only log in from inside the container, without a password.
- Passwords are in `secrets/`, which git ignores.
- Changing a file in `secrets/` does not change an existing password.

```env
DATABASE_URL=mysql://app:<app password>@100.82.97.36:3306/appdb
MIGRATION_DATABASE_URL=mysql://dev:<dev password>@100.82.97.36:3306/appdb
```

## Settings and backups

| Setting | Value |
|---|---|
| `bind-address` | `0.0.0.0` |
| `mysqlx` | Off |
| `innodb_buffer_pool_size` | 512M |
| `slow_query_log`, `long_query_time` | On, 0.5 seconds |

- `mysqldump` of all databases runs every night at 02:30 and keeps 7 days.
- Backups sit on the container's own disk.

## Showing up on the dashboard

- The last play in `site.yml` writes `apps/mysql.yml` in the Caddy project.
- It then runs the Caddy playbook, which regenerates the dashboard.
- It expects that project at `~/homelab-caddy`.
- The tile shows the LAN address until Tailscale is logged in, and the Tailscale address on the next run.

![MySQL listed on the dashboard](images/01-dashboard-with-mysql.png)

## Running it

Run from WSL, inside a copy of `mysql-ct/`:

```bash
set -a; . ~/homelab-postgres/.env; set +a
terraform -chdir=terraform init
terraform -chdir=terraform apply
cd ansible && ansible-playbook site.yml
```

- Tailscale needs a login on a new container. Set `TS_AUTHKEY` first, or run the command the playbook prints.

## What was tested

- All three users logged in through the Tailscale address (run from inside the container).
- The laptop reached port 3306 over Tailscale.
- `app` could read and write rows, but could not create or drop tables.
- All accounts use `caching_sha2_password`.
- The backup script ran, and a second Ansible run changed nothing.
- Not tested: restoring a backup, or rebuilding the container in one pass.

## Problems met along the way

| Problem | Cause | Fix |
|---|---|---|
| Creating users failed with `Plugin 'mysql_native_password' is not loaded` | The Ansible module's `password` option uses the old method, which MySQL 8.4 turns off | Create missing users with `CREATE USER`, then set privileges with the module |

## Still to do

- [ ] Turn off key expiry for `mysql` in the Tailscale admin console, if not already done.
- [ ] Limit Tailscale access to my own devices.
- [ ] Copy backups to another machine and test a restore.
- [ ] Back up `secrets/` and `terraform/terraform.tfstate`.

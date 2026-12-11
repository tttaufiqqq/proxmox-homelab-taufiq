# homelab-mysql

MySQL 8.4 LTS in an LXC container. Terraform owns the container, Ansible owns what is inside it.
Run from WSL.

The full write-up is [doc 27](../README.md).

## Apply

    set -a; . ~/homelab-postgres/.env; set +a      # Proxmox API token
    terraform -chdir=terraform init
    terraform -chdir=terraform apply
    cd ansible && ansible-playbook site.yml

The last play writes `apps/mysql.yml` in `~/homelab-caddy` and runs that playbook,
so MySQL shows up on Homepage by itself.

## Users

`dba` (all privileges), `dev` (everything in `appdb` and `appdb_*`), `app` (rows in `appdb` only).
Passwords are in `secrets/`, not in git. `root` can only log in from inside the container.
Changing a file in `secrets/` does not change an existing password.

# homelab-postgres

PostgreSQL LXC on Proxmox. Terraform owns the container, Ansible owns what is inside it.
Run from WSL.

The full write-up is [doc 24](../../docs/24-postgres-ct-terraform-ansible/README.md).

## Apply

    set -a; . ./.env; set +a                  # Proxmox API token
    terraform -chdir=terraform init
    terraform -chdir=terraform apply
    cd ansible && ansible-playbook site.yml

On a brand new container, set TS_AUTHKEY first (Tailscale admin console, Settings > Keys),
or run the `tailscale up` command the playbook prints.
If it replaces an old container on the same IP, also run `ssh-keygen -R 192.168.0.50`.

## Passwords

`secrets/dba`, `secrets/dev`, `secrets/app`. Not in git, so back them up yourself.
To rotate one, delete its file and run the playbook again.

## Not covered by the code

- The Ubuntu template must exist on Proxmox: `pveam download local ubuntu-24.04-standard_24.04-2_amd64.tar.zst`
- The API token (`terraform-pg@pve!tf`), created once on Proxmox
- Tailscale admin console settings (key expiry, access rules)
- Data: rebuilding the container does not restore it. Copy backups off from /var/backups/postgresql.
- `terraform.tfstate` is local and not in git.

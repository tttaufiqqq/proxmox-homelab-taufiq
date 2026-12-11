# homelab-vault

HashiCorp Vault in an LXC container, served at https://vault.lab.tttaufiqqq.com through Caddy.
Run from WSL.

The full write-up is [doc 28](../README.md).

## Apply

    set -a; . ~/homelab-postgres/.env; set +a      # Proxmox API token
    terraform -chdir=terraform init
    terraform -chdir=terraform apply
    cd ansible && ansible-playbook site.yml

## After a restart

Vault starts sealed. Open it with:

    cd ~/homelab-vault/ansible && ansible-playbook unseal.yml

## Secrets, not in git

- `secrets/vault-init.json`: 3 unseal keys (any 2 open Vault) and the root token. Losing it means losing the data.
- `secrets/ui-password`: password of the `taufiq` user (userpass login).

## Layout

    secret/databases/<postgres|mysql>/<dba|dev|app>
    secret/infra/<cloudflare|proxmox>

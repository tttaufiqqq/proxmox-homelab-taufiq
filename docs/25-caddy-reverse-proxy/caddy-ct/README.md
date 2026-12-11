# homelab-caddy

Caddy reverse proxy in an LXC container, reached over Tailscale.
Terraform owns the container, Ansible owns what is inside it. Run from WSL.

The full write-up is [doc 25](../README.md).

## Apply

    set -a; . ~/homelab-postgres/.env; set +a      # Proxmox API token
    terraform -chdir=terraform init
    terraform -chdir=terraform apply
    cd ansible && ansible-playbook site.yml

## Add an app

Add an entry under `sites` in `ansible/inventory.yml`, then run the playbook.

## Trusted HTTPS

1. Cloudflare: create an API token with Zone / DNS / Edit on the domain.
2. Save it to `secrets/cloudflare_token` and run the playbook. It downloads a Caddy build, which can take 30 minutes.
3. Cloudflare DNS: add an A record `*.lab` pointing at the container's Tailscale IP, DNS only (not proxied).

Without a token, Caddy signs its own certificates and browsers show a warning.

## Notes

- With a token, Caddy is a build with the Cloudflare module, so `apt upgrade` does not update it. Run `caddy upgrade`.
- `terraform.tfstate` is local and not in git.

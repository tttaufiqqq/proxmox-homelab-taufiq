# homelab-caddy

Caddy reverse proxy in an LXC container, reached over Tailscale.
Terraform owns the container, Ansible owns what is inside it. Run from WSL.

## Apply

    set -a; . ~/homelab-postgres/.env; set +a      # Proxmox API token
    terraform -chdir=terraform init
    terraform -chdir=terraform apply
    cd ansible && ansible-playbook site.yml

## Add an app

Add a file in `ansible/apps/` (see the existing ones), then run the playbook.
Caddy routes to it and Homepage (https://home.lab.tttaufiqqq.com, CT 102) lists it.

## Trusted HTTPS

1. Cloudflare: create an API token with Zone / DNS / Edit on the domain.
2. Save it to `secrets/cloudflare_token` and run the playbook. It downloads a Caddy build, which can take 30 minutes.
3. Cloudflare DNS: add an A record `*.lab` pointing at the container's Tailscale IP, DNS only (not proxied).

Without a token, Caddy signs its own certificates and browsers show a warning.

## Notes

- With a token, Caddy is a build with the Cloudflare module, so `apt upgrade` does not update it. Run `caddy upgrade`.
- `terraform.tfstate` is local and not in git.

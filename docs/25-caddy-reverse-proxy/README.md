# Caddy Reverse Proxy over Tailscale with Trusted HTTPS

**Date:** 2026-12-11

## Why I built this

- I wanted to open homelab web pages by name, not by IP address and port.
- I wanted HTTPS without browser warnings.
- I did not want to open anything to the public internet.

## What I built

- A small LXC container running [Caddy](https://caddyserver.com/) as a reverse proxy.
- Tailscale inside that container, so only my tailnet can reach it from outside the LAN.
- A wildcard DNS record and a Let's Encrypt wildcard certificate for `*.lab.tttaufiqqq.com`.
- Terraform for the container and Ansible for everything inside it, in [`caddy-ct/`](caddy-ct/).
- The same code now also builds the [Homepage dashboard](../26-homepage-dashboard/README.md).

```
Laptop
  |  Tailscale
  v
Caddy (CT 101, 100.121.13.79)
  |-- hello.lab.tttaufiqqq.com  ->  test page served by Caddy
  |-- pve.lab.tttaufiqqq.com    ->  https://192.168.0.10:8006 (Proxmox)
  '-- any other name            ->  404 "No such site"
```

## The container

| Setting | Value |
|---|---|
| ID and hostname | 101, `caddy` |
| Template | Ubuntu 24.04 |
| Type | Unprivileged, nesting enabled |
| CPU, memory, swap | 1 core, 512 MB, 512 MB |
| Disk | 4 GB on `local` |
| LAN address | `192.168.0.51/24` |
| Tailscale address | `100.121.13.79` |
| Extra device | `/dev/net/tun`, needed by Tailscale |

## DNS record in Cloudflare

| Type | Name | Content | Proxy status |
|---|---|---|---|
| `A` | `*.lab` | `100.121.13.79` | DNS only |

- One wildcard record covers every app, so a new app needs no DNS change.
- It must be **DNS only**. Cloudflare cannot proxy a Tailscale address.
- Anyone can look up the record, but the address does not work over the public internet.

![Adding the wildcard A record](images/01-cloudflare-add-wildcard-record.png)

![The record in the DNS list](images/02-cloudflare-dns-records.png)

## Trusted certificate

- Let's Encrypt cannot reach a private server, so Caddy proves ownership through DNS (the DNS-01 challenge).
- Caddy creates a temporary TXT record using a Cloudflare API token.
- The packaged Caddy has no Cloudflare support, so the playbook downloads a build that includes `caddy-dns/cloudflare`.

### The API token

| Setting | Value |
|---|---|
| Name | `caddy-lab` |
| Zone | `tttaufiqqq.com` only |
| Permissions | DNS Edit, DNS Read, Zone Read |
| Expiry | None, so renewals keep working |
| IP filter | None, because my home IP can change |

![Token permissions and zone](images/03-cloudflare-token-permissions.png)

![Token summary before creating it](images/04-cloudflare-token-summary.png)

- The token is saved in `secrets/cloudflare_token`, which git ignores.
- To save it without showing it on screen:

```bash
mkdir -p -m 700 secrets
(umask 077; read -rsp "Token: " t; echo "$t" > secrets/cloudflare_token)
```

- The certificate was issued for `*.lab.tttaufiqqq.com` and is valid until 11 March 2027.
- Caddy renews it by itself, as long as the token and the domain stay valid.

## Running it

- Run from WSL, inside a copy of `caddy-ct/`.
- Terraform needs a Proxmox API token in `PROXMOX_VE_API_TOKEN`. It uses the same one as [doc 24](../24-postgres-ct-terraform-ansible/README.md).

```bash
set -a; . ~/homelab-postgres/.env; set +a
terraform -chdir=terraform init
terraform -chdir=terraform apply
cd ansible && ansible-playbook site.yml
```

- On a new container, Tailscale needs a login. Set `TS_AUTHKEY` first, or run the command the playbook prints.
- A new container may get a different Tailscale IP. Update the DNS record if it does.

## Adding an app

Add a file in `ansible/apps/`, then run the playbook:

```yaml
name: myapp
title: My App
group: Projects
upstream: http://192.168.0.60:3000
```

- `myapp.lab.tttaufiqqq.com` then works with the same certificate, and the app is listed on the [dashboard](../26-homepage-dashboard/README.md).
- Add `self_signed: true` if the app uses its own HTTPS certificate, as Proxmox does.
- PostgreSQL and MySQL do not go through Caddy. Connect to them directly.

## Who can reach it

- People outside my tailnet and outside the LAN cannot.
- Any device on the tailnet can, unless Tailscale access rules block it.
- Any device on the Proxmox LAN can, by pointing the name at `192.168.0.51`.
- The Proxmox page still asks for a password.

## What was tested

- `hello` and `pve` loaded from the laptop over Tailscale with the certificate check passing.
- An unknown name returned 404 (tested before the trusted certificate was added).
- A second Ansible run changed nothing.
- Not tested: a rebuild with the final playbook in one pass, certificate renewal, and joining Tailscale with `TS_AUTHKEY`.

## Problems met along the way

### The browser still said "Not secure"

![Chrome showing Not secure](images/05-browser-not-secure.png)

- **Cause:** I had clicked through the warning while Caddy was still signing its own certificate. Chrome remembered that choice.
- **Check:** the server was already sending a valid Let's Encrypt certificate.
- **Fix:** restarting Chrome with `chrome://restart`.

![Trusted connection after restarting Chrome](images/06-browser-secure.png)

### Other problems

| Problem | Cause | Fix |
|---|---|---|
| Caddy download took about 30 minutes | Caddy's build server was sending about 30 KB/s | Download only when a token exists, and wait |
| A stopped download kept running | Stopping the playbook did not stop the process in the container | Checked the processes in the container |
| Playbook downloaded Caddy on every run | `get_url` with `force: false` still fetched the file | Check whether the file exists first |
| Cloudflare rejected the token | It had been pasted several times, 248 characters instead of 53 | Kept a single copy and tested it against the API |

## Still to do

- [ ] Limit Tailscale access to my own devices.
- [ ] Accept only Tailscale addresses in Caddy, to shut out the LAN.
- [ ] Turn off key expiry for `caddy` in the Tailscale admin console, if not already done.
- [ ] Decide what to use if I do not renew the domain, for example DuckDNS.
- [ ] Back up `secrets/` and `terraform/terraform.tfstate`.
- Caddy from the custom build is not updated by `apt upgrade`. Use `caddy upgrade`.

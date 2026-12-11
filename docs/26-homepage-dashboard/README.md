# Homepage Dashboard behind Caddy

**Date:** 2026-12-11

## Why I built this

- I wanted one page that links to everything in the homelab.
- I wanted a new app to show up there without editing the dashboard by hand.

## What I built

- [Homepage](https://gethomepage.dev/) in its own LXC container, running with Docker.
- Available at `https://home.lab.tttaufiqqq.com` through [Caddy](../25-caddy-reverse-proxy/README.md).
- One file per app, which drives both the Caddy route and the dashboard tile.
- The code is part of the Caddy project: [`caddy-ct/`](../25-caddy-reverse-proxy/caddy-ct/).

## The container

| Setting | Value |
|---|---|
| ID and hostname | 102, `homepage` |
| Template | Ubuntu 24.04 |
| Type | Unprivileged, `nesting` and `keyctl` enabled |
| CPU, memory, disk | 1 core, 1024 MB, 8 GB |
| LAN address | `192.168.0.52/24` |
| Image | `ghcr.io/gethomepage/homepage:latest` |

- Docker in an unprivileged container needs `keyctl`.
- Proxmox only lets `root@pam` set `keyctl`, so Ansible sets it, not the Terraform token.
- It has no Tailscale of its own. It is reached through Caddy.

## One file per app

Each file in `ansible/apps/` is one app:

```yaml
name: pve
title: Proxmox
group: Infrastructure
description: Virtualisation host
icon: proxmox.png
upstream: https://192.168.0.10:8006
self_signed: true
ping: 192.168.0.10
```

| Field | Effect |
|---|---|
| `upstream` | Caddy routes `<name>.lab.tttaufiqqq.com` to it, and the tile links there |
| `link` | The tile links to the name, for a page Caddy serves itself |
| `ping` | Shows a status badge on the tile |
| `tile: false` | Routed by Caddy but not listed, used for the dashboard itself |

- After adding a file, run `ansible-playbook site.yml`.
- Homepage does **not** discover containers by itself.
- An app appears automatically when its own playbook writes this file and runs the dashboard playbook. [MySQL](../27-mysql-ct/README.md) does that.

## Result

First version, with PostgreSQL as the only database:

![Dashboard with PostgreSQL](images/01-dashboard-first-version.png)

After deploying MySQL, which registered itself:

![Dashboard with MySQL added](images/02-dashboard-with-mysql.png)

## What was tested

- The page loaded from the laptop with a trusted certificate.
- The pings to Proxmox and PostgreSQL succeeded.
- The MySQL tile appeared after the MySQL playbook ran, with no manual edit.
- Not tested: removing an app, or rebuilding the container in one pass.

## Problems met along the way

| Problem | Cause | Fix |
|---|---|---|
| The playbook stopped partway with no error | WSL restarted during a long run | Waited for the install to finish, then ran it again in the background |
| Setup was slow | Packages and the image download slowly on this connection | Waited |

## Still to do

- [ ] Homepage has no login. Limit Tailscale and LAN access to Caddy.
- [ ] Pin the Homepage image to a version instead of `latest`.

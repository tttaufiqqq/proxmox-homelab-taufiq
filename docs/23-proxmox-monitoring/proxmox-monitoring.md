# Proxmox Monitoring Dashboard

**Date:** 2026-09-01

## Why I built this

- The fleet's own VM/CT-level health (CPU, memory, disk on every host)
  had a Grafana dashboard since Stage 6 (`docs/19-devops-practice/06`),
  but it was 3 bare line graphs and nothing else, all hosts crammed
  onto one chart per metric, no way to tell "is anything actually wrong"
  without reading every line.
- Wanted a dashboard that answers that question in one glance, the
  same design goal as `Cluster Status` (`docs/19-devops-practice/17`),
  but for the physical/VM fleet instead of the k3s cluster.
- Also wanted to fix a real gap: the only disk alert that existed fired
  at 90% with no earlier warning, exactly the gap that let
  `linux-gh-runner` silently hit 98.1% disk before anyone noticed
  (`docs/19-devops-practice/14`).

## What I built

- Renamed the dashboard from `Fleet Overview - CPU / RAM / Disk` to
  `Proxmox Monitoring`, same UID, same URL path preserved.
- New top row, 5 panels, answers "is anything wrong right now":
  - **Critical alerts** / **Warnings**, a live count of anything firing
    fleet-wide, red or orange background the moment either is nonzero.
  - **Peak CPU** / **Peak Memory**, a needle gauge showing the single
    busiest host right now, with that host's name shown under the
    value, not all 10+ hosts' lines at once.
  - **Lowest Disk Free**, the same idea for the most at-risk host's
    free disk space, red under 20% free, green above 30%.
- Kept the three trend graphs below (one line per host), but reframed
  the disk one from "usage %" to "free %" to match the gauge above it,
  and gave all three a table-style legend on the right showing each
  host's current value directly, so the numbers are readable without
  hovering over the lines.
- Replaced the single late-firing disk alert with two tiers, in
  `Animal-Shelter-Workshop`'s `infrastructure/ansible/files/prometheus-alert-rules.yml`:

```yaml
- alert: DiskSpaceWarning
  expr: (1 - (node_filesystem_avail_bytes{...} / node_filesystem_size_bytes{...})) * 100 > 80
  for: 15m
  severity: warning

- alert: DiskSpaceCritical
  expr: (1 - (node_filesystem_avail_bytes{...} / node_filesystem_size_bytes{...})) * 100 > 95
  for: 2m
  severity: critical
```

## What broke, how I found it, how I recovered

- **`topk(1, ...)` returned several mini-gauges instead of one clean
  number.** The gauge queries weren't marked as instant queries, so
  Grafana ran them as range queries across the whole 6-hour window.
  Since the "busiest host" can change from one evaluation step to the
  next, `topk(1)` returned every host that was ever briefly the leader
  somewhere in that window, and Grafana rendered each one as its own
  small gauge, a visibly cluttered result, not the clean single number
  intended. Fixed by adding `instant: true` to those three targets;
  confirmed via a direct API query that it then returned exactly one
  series.
- **The host name didn't show up under the gauge value.** Even after
  the query fix, Grafana didn't automatically display the winning
  host's name on a single-series gauge at this panel size, so the
  gauges just showed a bare percentage with no indication of which
  machine it belonged to. Fixed by explicitly setting
  `displayName: "${__field.labels.instance}"` on each gauge's field
  config, forcing the label to render.

## Verification

- Confirmed the two-tier disk alert loaded and evaluated cleanly via
  Prometheus's own `/api/v1/rules` endpoint.
- Confirmed the `Peak CPU`/`Peak Memory`/`Lowest Disk Free` fix
  directly against Prometheus: the same `topk(1, ...)` query that
  previously produced multiple mini-gauges now returns exactly one
  series with the host's `instance` label attached.
- Used the finished dashboard for real, not just to admire it:
  `linux-mysql` showed up as the fleet's CPU leader at 18.7%, barely
  above several other hosts in the same 13-19% band, nothing alarming
  on its own. Checked directly rather than trusting the number at face
  value: `mysqld` itself was only using 0.6% CPU. The actual cause was
  `linux-mysql`'s swap sitting at 511Mi/512Mi used (essentially maxed
  out) while real RAM usage was tiny (100Mi used, 1.7Gi free), meaning
  the VM hit real memory pressure at some point in the past and has
  been swap-thrashing since. `vmstat` showed active swap-in/swap-out
  and 11,000-26,000 context switches/sec at the time, that churn is
  what was actually costing CPU cycles in kernel time, not query load.
  The dashboard's number was correct, it just wasn't coming from where
  it looked like it was coming from, exactly the kind of thing this
  redesign was meant to surface.

![Proxmox Monitoring dashboard, current state: 0 critical/0 warnings, Peak CPU 18.7% on linux-mysql, Peak Memory 46.0% on linux-k3s, Lowest Disk Free 21.2% on linux-gh-runner, plus the three per-host trend graphs with table legends](images/proxmox-monitoring-dashboard.png)

## How to independently verify each item

| # | Command | Expected |
|---|---|---|
| 1 | `curl -s http://100.77.185.81:9090/api/v1/rules \| grep -E 'DiskSpaceWarning\|DiskSpaceCritical'` | Both rules present, health `ok` |
| 2 | `curl -s -G 'http://100.77.185.81:9090/api/v1/query' --data-urlencode 'query=topk(1, 100 - (avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100))'` | Exactly one result, with an `instance` label |
| 3 | `ssh linux-mysql "free -h; vmstat 1 3"` | Swap near-full (511Mi/512Mi at time of writing), active `si`/`so` in `vmstat` |
| 4 | Open the dashboard, `http://100.77.185.81:3000/d/asw-fleet-overview/proxmox-monitoring` | Gauge panels show one number each, host name underneath |

## Where things live

| Piece | Path |
|---|---|
| Dashboard | Grafana, `Proxmox Monitoring`, `http://100.77.185.81:3000/d/asw-fleet-overview/proxmox-monitoring`, built via Grafana's API, not tracked in git |
| Alert rules | `Animal-Shelter-Workshop` repo, `infrastructure/ansible/templates/prometheus.yml.j2`, `infrastructure/ansible/files/prometheus-alert-rules.yml` |
| Prometheus/Grafana host | `linux-observability` (CT 114) |
| This write-up | `proxmox-homelab-taufiq/docs/23-proxmox-monitoring/proxmox-monitoring.md` |

## What's still open

- The `linux-mysql` swap-thrashing finding above is diagnosed but not
  fixed, the VM still needs more RAM (it's only 2GB now), or the root
  cause of whatever originally pushed it into swap needs tracking down.
- No correlation done yet between the fleet-wide CPU spikes visible in
  the trend graphs (multiple hosts moving together around the same
  timestamps) and any specific shared cause, like a CI run or cron
  job hitting several hosts at once.

# Homelab Backups (vzdump → Google Drive)

**Date:** 2026-08-30

## Why I built this

- I'd been running this homelab for a while without any backups at all. If the
  disk failed, every VM/CT here would just be gone with no way back.
- Proxmox Backup Server (PBS) is the normal answer for this, but it wants
  fast, near-local storage underneath for its chunk-based dedup/GC, which
  rules out Google Drive as its datastore. Plain `vzdump` (Proxmox's older,
  simpler, whole-file backup tool) doesn't have that requirement, so `vzdump`
  → `rclone` → Drive was the actual fit for "off-site storage I already
  have."
- Decided to back up every machine on the host, once a week, rather than
  picking a narrow "stateful only" subset. Weekly cadence keeps total
  upload/storage volume in check even with everything included.

## What I built

- An `rclone` remote (`gdrive`) on the Proxmox host, authenticated via OAuth,
  pointed at a `Proxmox Backup` folder in Drive.
- A vzdump hook script, `/usr/local/bin/vzdump-to-drive.sh`:
  - `backup-end` phase: as soon as one VM/CT's archive is created, `rclone
    move`s it to Drive. `move` only deletes the local copy once the upload is
    confirmed, so the local `local` datastore never holds more than one
    in-flight backup at a time.
  - `job-end` phase: sweeps up the per-VM `.log`/`.notes` files once the
    whole run is done (they aren't finalized yet during `backup-end`, so
    trying to move them there just misses them).
- `/usr/local/bin/weekly-homelab-backup.sh`: the cron entry point. Runs
  `vzdump` (`--mode snapshot --compress zstd`) against the 14 in-scope
  machines, then calls the prune script.
- `/usr/local/bin/prune-drive-backups.sh`: keeps the last 4 weekly folders on
  Drive (`Proxmox Backup/weekly/<ISO-week>/`), deletes anything older.
- `/etc/cron.d/homelab-backup`: `0 2 * * 3 root
  /usr/local/bin/weekly-homelab-backup.sh` (Wednesdays, 02:00).
- A one-time backup of 6 stopped/legacy VMs into `Proxmox Backup/legacy-one-time/`,
  a separate top-level folder the prune script never touches.

**Backup scope:**

| Group | VMIDs | Cadence |
|---|---|---|
| Weekly (recurring) | `100, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 200` | Every Wednesday, 02:00 |
| Legacy (one-time only) | `101, 102, 104, 105, 106, 107` | Backed up once, 2026-08-30, not repeated |
| Excluded entirely | `9000` (base Ubuntu template) | Never — no unique data, just re-download the image |

The legacy group is `101` `app-server`, `102` `linux-sql-server`, and
`104`-`107` (old `linux-mysql`/`linux-mariadb`/`linux-postgres`/`linux-oracle-db`),
all stopped and mostly superseded by the CT migration in
[`docs/21-asw-db-vms-to-ct-migration`](../21-asw-db-vms-to-ct-migration/asw-db-vms-to-ct-migration.md).
Frozen data, not worth re-uploading every week.

## What broke, how I found it, how I recovered

- **`--hookscript` isn't a real vzdump flag.** First attempt failed
  immediately with `Unknown option: hookscript`. `man vzdump` gave the actual
  name: `--script`.
- **vzdump runs hook scripts with a stripped `PATH`/`HOME`.** The fixed
  `--script` run got past the dump phase (3.45GB archive created fine) but
  the hook's `rclone move` call failed:
  ```
  ERROR : Couldn't find configuration directory nor home directory: exec: "getent": executable file not found in $PATH
  ```
  `getent` isn't on the hookscript's `PATH`, so rclone couldn't resolve its
  own config directory. Fixed by pointing rclone at the config file
  explicitly (`rclone --config /root/.config/rclone/rclone.conf ...`) instead
  of letting it auto-discover.
- **A `set -e` + `[ -f "$X" ] && cmd` pattern turned a successful upload into
  a reported failure.** After the config fix, the main 3.45GB archive
  actually uploaded fine (confirmed in `/var/log/vzdump-drive-sync.log`:
  `Copied (new)`, `Deleted`), but the hook script still exited 1, and vzdump
  logged the whole job as failed. Root cause: under `set -e`, a standalone
  `[ -f "$LOGFILE" ] && rclone move ...` line aborts the script the moment
  the test is false, even though that's an expected, harmless case (log file
  didn't exist yet at that point). Fixed by making the main archive move the
  only thing that sets the exit status, with everything else wrapped in
  explicit `if` blocks.
- **The `.log` file genuinely isn't ready during `backup-end`.** Even after
  the `set -e` fix, the per-VM `.log` file kept getting left behind locally.
  It's still being written by vzdump at that point in the job, so checking
  for it during `backup-end` is a real race, not just a scripting bug. Moved
  that cleanup to the `job-end` phase instead, which only fires once after
  the entire run finishes — confirmed fixed by re-running against the two
  stray `.log` files sitting in `/var/lib/vz/dump/`, both moved cleanly.
- **vzdump also strips custom environment variables before invoking hook
  scripts**, not just `PATH`/`HOME`. I'd used `VZDUMP_DRIVE_SUBDIR=legacy-one-time`
  on the outer `vzdump 101 102 104 105 106 107 ...` command line to route the
  one-time legacy batch to its own folder. The job reported success (exit
  code 0), but the env var never reached the hook script, so all 6 archives
  silently fell back to the default `weekly/2026-W35/` folder instead —
  caught only by checking Drive's actual contents afterward
  (`rclone lsf`), not by trusting the exit code. Recovered with `rclone move
  gdrive:"Proxmox Backup/weekly/2026-W35" gdrive:"Proxmox Backup/legacy-one-time"
  --exclude "vzdump-lxc-118*"` (excluding an unrelated leftover test file),
  then purged the now-empty stray folder. No fix needed for the recurring
  weekly job itself, since it never sets that env var, it just uses the
  hook's own default `weekly/$(date +%G-W%V)` naming.

## Verification

- Test backup of VM `104` (qemu, stopped, mode fell back to `stop`) end to
  end: archive uploaded, local copy deleted, confirmed via `rclone lsf`.
- Test backup of LXC `118` (running k3s worker) end to end: `vzdump` reported
  `mode failure - some volumes do not support snapshots` then `trying
  'suspend' mode instead` automatically, a live pause/resume rather than a
  full stop or a failure. Also confirmed the `dir`-storage snapshot
  limitation applies to every LXC in the weekly scope, and that vzdump's own
  fallback handles it without intervention.
- Actual disk usage checked with `du -sh` before running the legacy batch,
  since qcow2 is thin-provisioned: the 75GB-*provisioned* `linux-oracle-db`
  VM was only ~19GB *actually used* on disk, well inside the 59GB free on
  `local` at the time.
- Ran the real one-time legacy batch (`101, 102, 104-107`, ~62GB actual
  data). All 6 archives + logs confirmed present in
  `Proxmox Backup/legacy-one-time/` via `rclone lsf`, `/var/lib/vz/dump/`
  confirmed empty afterward.
- Same thing confirmed visually in Drive itself, not just via `rclone lsf`:

  ![legacy-one-time folder in Google Drive, showing 12 files: an archive and a log for each of the 6 legacy VMs](legacy-one-time-drive-folder.png)

## How to independently verify each item

| # | Command | Expected |
|---|---|---|
| 1 | `cat /etc/cron.d/homelab-backup` | `0 2 * * 3 root /usr/local/bin/weekly-homelab-backup.sh` |
| 2 | `journalctl -u cron --since "<run date> 01:55" --until "<run date> 02:10"` | A line invoking `weekly-homelab-backup.sh` |
| 3 | `cat /var/log/weekly-homelab-backup.log` | `=== Weekly homelab backup started: ... ===` / `finished` pair for the most recent Wednesday |
| 4 | `rclone lsf "gdrive:Proxmox Backup/weekly/" --config /root/.config/rclone/rclone.conf` | One folder per completed week, at most 4 |
| 5 | `rclone lsf "gdrive:Proxmox Backup/legacy-one-time/" --config /root/.config/rclone/rclone.conf` | 12 files (6 archives + 6 logs) for VMs 101,102,104-107 |
| 6 | `ls -la /var/lib/vz/dump/` | Empty between runs — nothing should linger locally |

## Where things live

| Piece | Path |
|---|---|
| Hook script (per-VM upload + log sweep) | `/usr/local/bin/vzdump-to-drive.sh` (Proxmox host) |
| Weekly job entry point | `/usr/local/bin/weekly-homelab-backup.sh` (Proxmox host) |
| Retention/prune script | `/usr/local/bin/prune-drive-backups.sh` (Proxmox host) |
| Cron schedule | `/etc/cron.d/homelab-backup` (Proxmox host) |
| rclone remote config | `/root/.config/rclone/rclone.conf` (Proxmox host, not in git) |
| Job log | `/var/log/weekly-homelab-backup.log` (Proxmox host) |
| Upload log | `/var/log/vzdump-drive-sync.log` (Proxmox host) |
| Prune log | `/var/log/vzdump-drive-prune.log` (Proxmox host) |
| Weekly backups on Drive | `Proxmox Backup/weekly/<ISO-week>/`, last 4 kept |
| Legacy one-time backups on Drive | `Proxmox Backup/legacy-one-time/`, not pruned |
| This write-up | `proxmox-homelab-taufiq/docs/22-homelab-backups/homelab-backup-pipeline.md` |

# Backups & Restore

[← Monitoring](10-monitoring.md) · [Contents](../README.md#docs) · [Updates & Maintenance →](12-updates-and-maintenance.md)

> **A note first:** the backup scripts were written with Claude's help, but they have been tested many times, and they have been running in my setup for months now without letting me down.

Backups are probably the most important part of this whole setup, so I spent a lot of time and care making sure they work properly. How do they work? Every night, the backup goes through several stages:

1. It stops the containers that need to be stopped for a consistent copy.
2. It takes a restic snapshot into the local repository. That repository lives on a different disk than everything that's running.
3. It starts the containers again.
4. It checks part of the local repository for damage (more on that below).
5. It copies the repository to B2 with rclone, together with the device backups from the rest-server (see below).
6. It prunes old snapshots, but only after a good snapshot, so a bad night never deletes anything.

This is the classic 3-2-1: the live data, a local copy on a second disk, and an offsite copy.

```mermaid
flowchart LR
    gh(("GitHub")):::ext
    devs["Other devices<br/>restic over HTTPS"]:::ext
    b2(("Backblaze B2")):::ext

    subgraph NOVA["Nova"]
        gs["homelab-git-sync<br/>right before the backup"]:::host
        data[("service data<br/>backup.yml, repo mirrors, vault")]:::host
        bak["homelab-backup, nightly<br/>stop · snapshot · start · check · B2 · prune"]:::host
        hrepo[("/mnt/backup/homelab")]:::host
        gate{{"Caddy + Authelia<br/>one user per device"}}:::edge
        rest["rest-server :8000"]:::locked
        drepo[("/mnt/backup/rest-server-data<br/>one repo per device")]:::host
    end

    gh -- "mirrors pulled" --> gs --> data
    data --> bak
    bak -- "restic snapshot" --> hrepo
    hrepo -- "rclone sync" --> b2
    devs --> gate --> rest --> drepo
    drepo -- "rclone sync, cloud tier only" --> b2

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef host fill:#f1f3f5,stroke:#495057,color:#212529,stroke-width:2px
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy + Authelia · 🟩 no route out · ⬜ Nova (solid) and everything outside it (dashed)

## What is backed up?

It's not only the containers:

* everything listed in [`backup.yml`](../ansible/group_vars/all/backup.yml);
* mirrors of my GitHub repos (this one, the e-ink display, …);
* the Ansible vault itself (still encrypted).

The server's restic repository is encrypted (AES-256), so B2 never gets any readable data.

## Backups of the other devices

There is also a restic rest-server on Nova, so the other computers on the network can back up to it. Every device's repository lives in one of two places: **local**, which stays on the server's backup disk, and **cloud**, which is synced to B2 as well. I added the split to keep B2 costs down for data that isn't that important. The server itself doesn't have the keys for these repositories: all it does is copy them to B2 as they are. The rest-server sits behind Caddy and Authelia, so every device needs its own user to back up at all.

## Checking the backups

The backup has several ways to check itself and report problems, which was pretty important to me. I want to know when something goes wrong, not find out the day I need a restore.

* **A canary file in every snapshot.** The backup puts a file with the current timestamp into each snapshot. Right after the backup, a verify script fetches that file *directly from B2* and checks the timestamp. If it's recent, we can assume the sync to B2 worked and the copy there is readable.
* **A seventh of the local repository is re-read every night**, a different part each time, so all of it is checked for damage once a week.
* **Once a week, a part of the data is read back directly from B2** and checked too.

Like the other scripts, the backup writes its own Prometheus metrics to a `.prom` file, so if anything goes wrong with the repositories, Grafana alerts about it. There are a lot more metrics too: how long each stage took, the number of snapshots, the size of everything… The backup dashboard tries to show most of it. And the last line of every run's log names each stage and whether it worked, so a failure is visible at a glance.

## B2 safety

This part mostly has to be set up by hand, in B2 itself:

* **The backup's API key has no permission to delete anything for good.** Together with B2's setting to keep old file versions for 30 days, that means even if someone got hold of that key, they couldn't wipe the B2 copy: a "deleted" file just stays hidden for 30 days.
* **The backup refuses to overwrite a different repository.** Every restic repository has a small `config` file that is unique to it. Before syncing, the script compares the one on B2 with the local one, byte for byte. If B2 holds a different repository (for example, after I accidentally created a new local one), the sync stops instead of replacing the good copy.
* **A wiped local repository can't empty B2.** The sync is only allowed to delete a limited share of the repository per night.

## Files that help with restoring

Every snapshot also carries a few files that describe it:

* **`canary.txt`** - the timestamp of that night's run (the canary from above).
* **`versions.txt`** - the containers, images and their versions running at that time, so you know exactly which state you are restoring.
* **`RESTORE.md`** - a simple Markdown file, built automatically from the backup list, with all the commands needed to put each service back.

## Restoring: `homelab-restore`

If there are backups, there needs to be an easy way to restore them. That's `homelab-restore`, a command on the server. It restores into a **new folder** (`/mnt/backup/restore/<time>`) and never writes over live data, so you can't accidentally overwrite anything. The restore itself runs as its own systemd service, so it keeps going even if your SSH session drops.

```bash
homelab-restore --list                          # snapshots, free space, the targets
homelab-restore vaultwarden                     # one target, latest snapshot, local repository
homelab-restore --repo b2 vaultwarden           # the same, read from the B2 copy
homelab-restore --snapshot <id> immich,restic   # a specific snapshot, two targets
homelab-restore --wait vaultwarden              # wait until it's done instead of returning
journalctl --user -u homelab-restore -f         # follow a running restore
```

From the laptop, `make nova_restore` runs the same thing (`make nova_restore targets=vaultwarden repo=b2`).

## Tested in CI

The repo has CI tests for backing up and restoring, which can catch problems early, especially when a new restic or rclone version comes out. They run the real backup scripts with real restic and rclone against a temporary folder, restore the result and compare every file. Those tests were written with Claude's help too. They are just free extra checks and don't run on the homelab itself.

## Useful commands

```bash
make nova_backup                                # (laptop) run the nightly backup now and wait for it
homelab-backup                                  # (server) the same, asks first and doesn't wait
homelab-backup --status                         # how the last run ended, stage by stage, and when the next one is
homelab-backup --log                            # follow a running backup
homelab-restore --list                          # snapshots, free space, the targets
```

To look around in a snapshot like in a folder (copying one file out, say), restic can mount the repository.

```bash
mkdir -p ~/restic-mnt
restic -r /mnt/backup/homelab -p ~/.config/restic/.repo_pass mount --no-lock ~/restic-mnt
ls ~/restic-mnt/snapshots/latest/               # in a second shell; Ctrl+C in the first unmounts
```

All the backup scripts run with my user's permissions, not as root.

## Problems I had

There is one issue with this setup. It's nothing critical, but it can be annoying: stopping services can have side effects, especially when restic has a lot of new data to copy into the repository, because it just takes longer, and the services stay stopped the whole time.

Here's an example from my setup. During a large Immich import, the backup had much more data to copy, and restic took about 100 seconds. During that time, Authelia's database was stopped, so Authelia couldn't log anyone in. The problem: Orion sends its logs to Loki through Authelia, so for those 100 seconds it couldn't send them, and Grafana notified me about missed logs. It's not that important for now. It could probably be fixed by dumping the Postgres databases instead of stopping their containers, but I'm fine with the current solution.

## Not automated

* **The B2 account and bucket** - created once in B2's web UI, together with the setting that keeps old file versions for 30 days and the spending caps.
* **The two B2 keys** - the backup key (without permission to delete for good) goes into the Ansible vault; the read-only restore key is kept somewhere safe *outside* the server, so it survives losing the server.
* **A new device's backup** - its user (in Authelia) is in the vault, but the device's first repository setup and its backup schedule are done on the device itself.
* **The restore drill** - restoring something now and then, just to be sure it really works.

---

[← Monitoring](10-monitoring.md) · [Contents](../README.md#docs) · [Updates & Maintenance →](12-updates-and-maintenance.md)

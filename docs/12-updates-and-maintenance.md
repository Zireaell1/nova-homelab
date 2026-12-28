# Updates & Maintenance

[← Backups & Restore](11-backups-and-restore.md) · [Contents](../README.md#docs) · [Orion & the E-Ink Display →](13-orion-and-eink.md)

Regular updates are pretty important for a server. I don't need to look for them every day: the server isn't exposed to the internet, so most vulnerabilities are much harder to exploit here. Still, I think it's good to check its state at least once a month and update the software, to get the bug fixes and the new features.

There are two kinds of updates:

* **Containers and tools:** every version is pinned in the repo, and Renovate watches for new ones. When an update is available, it opens a PR for it.
* **The OS:** the standard dnf on Nova and apt on Orion, run by hand or through a playbook.

Nothing on the server updates itself automatically.

## Renovate

[Renovate](https://docs.renovatebot.com/) is a GitHub app that manages updates for everything marked in the repo. How does it know what to update? Most of the time it's a `# renovate:` comment that sits right above a version variable in a role's defaults, like this one from [Caddy's role](../ansible/roles/caddy/defaults/main.yml):

```yaml
# renovate: datasource=github-releases depName=docker.io/library/caddy packageName=caddyserver/caddy
caddy_version: "2.11.9"
```

Some things Renovate finds on its own, without any comment: the Python tools in [`pyproject.toml`](../pyproject.toml) and [`uv.lock`](../uv.lock) (ansible-core, ansible-lint, yamllint) and the GitHub Actions in the CI workflow. The Ansible collections in [`requirements.yml`](../ansible/requirements.yml) have the comment too: they are installed straight from their source repos, pinned to a commit. The whole configuration is in [`renovate.json`](../renovate.json).

Renovate keeps the pending updates on its [Dependency Dashboard](https://github.com/Zireaell1/nova-homelab/issues/4) until the 1st of the month. When that day comes, it opens a PR for everything that was waiting for the schedule. The dashboard also has a checkbox for each update, so I can trigger a PR earlier by hand.

For safety, against supply-chain attacks or simply first-day bugs, Renovate only offers versions that were released **at least 21 days ago**. For what runs on my Mac next to the secrets (Ansible, its collections, the linters) and for the GitHub Actions it's 60 days. Images from the GitHub Container Registry (`ghcr.io`) don't publish release dates, so for those Renovate reads the version and its date from the project's GitHub releases instead (that's why their comments say `github-releases`). A release without a matching image happens now and then, so CI checks that the image really exists. Python packages wait too, including the ones that only come along with others: `exclude-newer` in `pyproject.toml` (30 days).

There are a few exceptions to the rules above:

* **The front door** (Caddy, its Cloudflare plugin, Authelia and Vaultwarden): patch releases come any day, after 7 days instead of 21, and minor releases after 14. Security fixes for what guards everything else shouldn't wait a whole month.
* **Postgres major versions** (Authelia, Paperless) need to be approved by hand on the dashboard. A major version needs a data migration (dump and restore), not just a merge.
* **Immich major versions** need the same approval.
* **Immich's Postgres and Valkey** follow Immich's own compose file instead of their own releases, and a CI check makes sure they match.
* **Frigate** gets its beta and RC releases too, not only the stable ones. I like its new features, its pre-releases are rare, and they haven't caused me much trouble so far. I read the release notes before merging one.

Automerge is turned on only for the restic and rclone versions in CI's backup test. Nothing gets deployed from them. Those PRs merge themselves shortly after CI passes. Everything else is merged by hand: merging a PR doesn't change the server, only the next deploy does.

## OS updates

There are two ways to update the OS packages:

* **`make nova_update` / `make orion_update`.** On Nova, the backup guard stops the playbook if the backup is running at that moment. After the upgrade, both playbooks check whether a reboot is needed and refresh the update metrics. Nova never reboots on its own, so that one is up to me. Orion reboots itself at night (04:45) when an update needs it.
* **The `up` command** in the shell, on the server itself. It upgrades the packages and refreshes the metrics, but it has no backup guard and no reboot check.

Every night at 03:00, an update collector runs on both hosts and reports:

* whether a reboot is required;
* config files left over after an upgrade (`.rpmnew`, `.rpmsave`);
* how many updates are available (and how many of them are security updates);
* how old the package metadata is.

The reboot, the leftover files and stale metadata each have an alert in Grafana (so does a collector that stops running), and the counters are on the dashboard.

## The routine

Once a month, after Renovate's PRs come in on the 1st (about half an hour). Two alerts that an upgrade naturally triggers (*Reboot Required*, *Config Files Left Over*) are muted on the 1st between 10:00 and 20:00, so the routine doesn't spam Discord:

1. Check Grafana's alerts: nothing firing that I don't already know about.
2. A look at the backup dashboard and the disks' SMART test results.
3. Merge the Renovate PRs once CI is green.
4. Deploy them: `make nova_services` and `make orion_services`.
5. Update the OS: `make nova_update` and `make orion_update`.
6. Reboot if the playbook asks for it.
7. Quick checks after a reboot: no failed units (`systemctl --user list-units --state=failed`), and the e-ink screen redraws.

Once a year: the UPS battery's age, and a restore drill.

No deploys or reboots during the night jobs (00:15–02:00); see [the night schedule](night-schedule.md).

## Fedora release upgrades

New Fedora releases are simply upgraded by hand. Afterwards, `make nova_system c=1` shows whether Ansible still agrees with the system (a new release sometimes splits or renames packages), and the leftover config files show up in the alert above.

## Useful commands

```bash
make nova_update                    # OS updates on Nova (orion_update for Orion)
make versions                       # watched package versions on both hosts, compared with the last run
dnf needs-restarting -r             # does Nova need a reboot?
sudo find /etc -name '*.rpmnew' -o -name '*.rpmsave'   # config files left over after an upgrade
```

## Not automated

* **Merging the Renovate PRs** (except restic and rclone for CI's backup test), on purpose.
* **Deploying** the merged updates.
* **Fedora release upgrades.**
* **Updates inside Home Assistant** (custom integrations and cards from its Marketplace). Home Assistant itself is a container, so Renovate handles it.

---

[← Backups & Restore](11-backups-and-restore.md) · [Contents](../README.md#docs) · [Orion & the E-Ink Display →](13-orion-and-eink.md)

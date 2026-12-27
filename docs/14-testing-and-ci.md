# Testing & CI

[← Orion & the E-Ink Display](13-orion-and-eink.md) · [Contents](../README.md#docs) · [Security Model →](15-security-model.md)

> [!NOTE]
> The CI scripts were written mostly by Claude, especially the backup test and the Python checks.

At first, CI only linted the Ansible code. I also wanted to learn how GitHub Actions actually works. Later, Claude suggested adding more checks, and that turned out to be pretty nice: they catch a lot of issues early, directly on GitHub, before anything reaches the server. Most of the checks actually started because of an issue that had already happened once.

CI runs on every push and every pull request, Renovate's included. The [workflow](../.github/workflows/ci.yml) has two jobs.

## Checks

* **ansible-lint** (production profile), **yamllint**, and a **syntax check** of every playbook.
* **shellcheck** on the scripts, including the ones Ansible generates from templates: CI renders them first, then checks the result.
* **ruff** for the Python code.
* **The repo's own checks** ([`scripts/ci/`](../scripts/ci/)): about twenty small Python scripts, each one checking a single rule of the repo.

Some examples of those checks, and why they exist:

| Check | It exists because |
|:--|:--|
| Every Jinja template parses | `${#array[@]}` in a bash script contains `{#`, which Jinja reads as the start of a comment. The backup script quietly stopped rendering, and `bash -n` still said it was fine. |
| `vault.yml.example` lists every vault key the code uses | Some variables had drifted out of the example file. |
| Every endpoint has a Caddy route and an Authelia rule | Otherwise a new service could end up reachable without a login, or not reachable at all. |
| Every quadlet's network is declared and used | A deploy once left Prometheus attached to a network that no longer existed. |
| Immich's Postgres and Valkey match Immich's own compose file | So a Renovate PR can't upgrade the database out of step with Immich. |
| Nothing secret is tracked by git | The vault, its password and the inventory can never be committed in plain text. |

Each check's title says what it checks, so running them is also the quickest way to see the whole list.

## Backup end-to-end

The second job tests the backup for real: it downloads real restic and rclone, and a local folder stands in for B2. These are the newest releases (Renovate keeps them current), not the versions Fedora ships to Nova: the test runs ahead of the server on purpose, so a release that breaks the scripts shows up here before Fedora packages it. It renders the real backup and restore scripts from the Ansible role and runs them through 15 scenarios: a normal night, a service that refuses to stop, the run killed halfway, a failed prune, B2 unreachable or holding a different repository, a damaged local repository, and full restores compared file by file. More about it in [chapter 11](11-backups-and-restore.md).

## What CI can't check

CI of course can't check everything. It doesn't run on a real Fedora server: there's no SELinux, no containers, no real network or hardware, so it only catches the specific issues it was written for. A config can also be valid YAML and still be refused by the program that reads it.

Those gaps are mostly filled by Ansible's check mode (`c=1`, see [chapter 03](03-ansible.md)), which shows what would change on the server before it changes, and by the alerts ([chapter 10](10-monitoring.md)), which tell me quickly when something on the server doesn't work after a deploy.

## Useful commands

Run them from the `ansible/` folder:

```bash
make lint                                          # ansible-lint, yamllint, ruff
make check                                         # the repo's own checks, same as CI
uv run python ../scripts/ci/run.py alert_rules     # only one check
```

shellcheck and the backup end-to-end test run only in CI.

---

[← Orion & the E-Ink Display](13-orion-and-eink.md) · [Contents](../README.md#docs) · [Security Model →](15-security-model.md)

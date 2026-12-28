# nova-homelab

[![OS: Fedora Server](https://img.shields.io/badge/OS-Fedora_Server-294172?logo=fedora&logoColor=white)](https://fedoraproject.org/server/)
[![Engine: Podman](https://img.shields.io/badge/Engine-Podman-892CA0?logo=podman&logoColor=white)](https://podman.io/)
[![Automation: Ansible](https://img.shields.io/badge/Automation-Ansible-EE0000?logo=ansible&logoColor=white)](https://docs.ansible.com/)
[![Renovate: Enabled](https://img.shields.io/badge/Renovate-Enabled-31BDC6?logo=renovate&logoColor=white)](https://docs.renovatebot.com/)

[![License](https://img.shields.io/github/license/Zireaell1/nova-homelab?color=blue&label=License)](https://github.com/Zireaell1/nova-homelab/blob/main/LICENSE)
[![Last Commit](https://img.shields.io/github/last-commit/Zireaell1/nova-homelab?label=Last%20Commit)](https://github.com/Zireaell1/nova-homelab/commits/main/)
[![CI](https://img.shields.io/github/actions/workflow/status/Zireaell1/nova-homelab/ci.yml?branch=main&label=CI)](https://github.com/Zireaell1/nova-homelab/actions)

<p align="center">
  <img src="docs/assets/nova-rack.jpg" width="350" alt="Nova Server Rack">
</p>

Hi. This is the repository for my homelab server, Nova. It serves as a home for my Ansible scripts, but also provides documentation for everything related to the server, its installation, and the build process.

Of course, this is specifically tailored for my own use case, but feel free to use it and make changes! I think there is a lot of really useful knowledge here if you are building your own server.

Keep reading below if you want to know more about the hardware, the services I'm running, and the headaches I ran into along the way. :)

> [!NOTE]
> **Project status**
> The project is mostly done: the Ansible code, the configs and all the tools are stable. Changes still come regularly: fixes, adjustments when an update needs them, and sometimes new features. What's still open:
>
> * photos for the docs (the `(image: …)` markers);
> * Cockpit: installed, but closed at the firewall until I decide whether it stays;
>
> The docs are also a website: **[zireaell1.github.io/nova-homelab](https://zireaell1.github.io/nova-homelab/)**.

> [!NOTE]
> **AI Transparency Notice**
> I know this is a sensitive topic for developers right now. I started this project as a beginner to self-hosting, so I used AI as a tutor to learn, improve my code, and help troubleshoot bugs. That being said, I never blindly copy-pasted code. Everything generated was cross-referenced with official documentation and manually fixed whenever the AI decided to hallucinate some "AI slop." :)

## Deployed Services

Everything is deployed by Ansible: the services as rootless Podman Quadlets, plus a few agents running natively on the host (Tailscale, Alloy, NUT). The full map, with logins and what gets backed up, is in [Services Overview](docs/05-services-intro.md#the-map).

* **[Dashboard](docs/05-services-intro.md):** [Homepage](https://gethomepage.dev/)
* **[Security](docs/06-security-services.md):** [Caddy](https://caddyserver.com/) (reverse proxy, certificates via Cloudflare DNS) · [Pi-hole](https://pi-hole.net/) · [Authelia](https://www.authelia.com/) · [Vaultwarden](https://github.com/dani-garcia/vaultwarden/)
* **[Smart home & CCTV](docs/07-smart-home-cctv-services.md):** [Home Assistant](https://www.home-assistant.io/) · [Frigate](https://frigate.video/) · [Zigbee2MQTT](https://www.zigbee2mqtt.io/) · [Mosquitto](https://mosquitto.org/)
* **[Photos & documents](docs/08-photos-and-documents.md):** [Immich](https://immich.app/) · [Paperless-ngx](https://docs.paperless-ngx.com/) (with a small bridge that scans straight from the printer's feeder)
* **Local language model:** [llama.cpp](https://github.com/ggml-org/llama.cpp), on the CPU and without internet
* **[Remote access](docs/09-networking-and-remote-access.md):** [Tailscale](https://tailscale.com/)
* **[Monitoring](docs/10-monitoring.md):** [Grafana](https://grafana.com/) · [Prometheus](https://prometheus.io/) · [Loki](https://grafana.com/oss/loki/) · [Grafana Alloy](https://grafana.com/oss/alloy-opentelemetry-collector/) · [NUT](https://networkupstools.org/) with [NUT Exporter](https://github.com/DRuggeri/nut_exporter)
* **[Backups](docs/11-backups-and-restore.md):** restic every night into a local repository and Backblaze B2, [rest-server](https://github.com/restic/rest-server/) for the other devices, `homelab-restore`, tested in CI
* **[Hardware](docs/01-hardware-and-rack.md):** [OpenRGB](https://openrgb.org/) for the case LEDs, built locally
* **Orion (Raspberry Pi):** [nova-eink-display](https://github.com/Zireaell1/nova-eink-display) (the e-ink screen) · Grafana Alloy

## Quick Start
> [!WARNING]
> **Use as a reference first!**
> Remember that some of these Ansible roles are heavily tailored to my specific hardware and network setup. I do not guarantee they will work out-of-the-box on your machines. I highly suggest using this repo as a reference first, or reading the docs for a detailed explanation. However, if you know what you are doing, here is the quick guide.

**Prerequisites:**
* A control machine with the toolchain: on macOS `brew bundle` (the [`Brewfile`](Brewfile): git, uv, rsync, and restic/rclone for restores). On Linux the same from your package manager. [uv](https://docs.astral.sh/uv/) then installs the pinned Ansible toolchain from `uv.lock`, so you do not need Ansible installed globally.
* SSH keys configured and copied to the target server(s).

**1. Clone the repository and install dependencies:**
```bash
git clone https://github.com/Zireaell1/nova-homelab.git
cd nova-homelab/ansible
make deps    # creates .venv from uv.lock and installs the Ansible collections into .collections
```

**2. Configuration (Inventory, Variables & Secrets):**
Before running anything, you need to configure your environment.
* **Inventory:** Copy `examples/inventory.ini.example` to `ansible/inventory.ini` and update it with your servers' actual IP addresses and SSH usernames. The host names must be `nova` and `orion` - the playbooks target them by name.
* **Variables:** Review the files in `group_vars/all/` (`vars.yml`, `paths.yml`, `podman.yml`, `endpoints.yml`, `backup.yml`, `theme.yml`) and the per-machine facts in `host_vars/`, and change any personal variables.
* **Secrets:** Copy `examples/vault.yml.example` to `ansible/group_vars/all/vault.yml`. Fill in your specific passwords and API keys, then encrypt the file using:
  ```bash
  uv run ansible-vault encrypt group_vars/all/vault.yml
  ```
* **Vault password:** on macOS, store it once in the login Keychain: `security add-generic-password -a "$USER" -s nova-ansible-vault -w` (it prompts). `ansible.cfg` runs `ansible/vault-pass.sh`, which reads it from there. Elsewhere, write it into `ansible/.vault_pass` (gitignored); the script falls back to that file.

**3. The Playbooks:**
The deployment is explicitly split to safely separate root-level host configurations from rootless container deployments across both of my physical machines (Nova and Orion).
* `playbooks/nova_system.yml` - Base system setup for the main server. Requires root access (`-K`).
* `playbooks/nova_services.yml` - Rootless Podman deployment for all of the main server's services.
* `playbooks/orion_system.yml` - Base system setup for the Raspberry Pi e-ink display. Requires root access (`-K`).
* `playbooks/orion_services.yml` - Rootless deployment for the e-ink display services.
* `playbooks/dev_vms.yml` - Development tools on the VMs that `vm_host` creates on Nova (fish, plus `git`, `cpp`, `qt`, `dbus`, `rust`, picked per VM).

**4. Execution:**
I strongly suggest looking inside these playbooks first. From the `ansible/` directory, the `Makefile` wraps them (and adds `-K` for the system playbooks automatically). Use `t=` to deploy only specific parts of the stack and `c=1` for a dry run:
```bash
# Example 1: Running a system-level playbook (prompts for the sudo password)
make nova_system

# Example 2: Deploying specific rootless services
make nova_services t=grafana,prometheus

# Example 3: Dry run
make nova_services t=grafana c=1
```
`make help` lists everything. The raw equivalent is `uv run ansible-playbook playbooks/nova_services.yml --tags grafana`.

## Repository Structure
Currently, the repository is split into these areas:
* **`ansible/`** - The actual playbooks, inventory, and roles.
* **`assets/`** - The logo and the service icons, shared by Homepage, Caddy's own pages and the docs.
* **`docs/`** - The documentation. This is where I explain the services, the problems I faced, and the different choices I made.
* **`examples/`** - Templates for the inventory and the vault, and an example Tailscale policy.
* **`scripts/ci/`** - The repository's own structural checks, run by CI and locally with `make check`.
* **`scripts/test/`** - The end-to-end test of the backup, run by CI.
* **`scripts/docs/`** and **`scripts/dev/`** - Helpers for the docs website and for previewing the colours (`make preview`).

## Docs
If you want to see exactly how this was built, check out the docs:
1. [The Hardware & 3D Printing](docs/01-hardware-and-rack.md)
2. [OS & Installation](docs/02-os-and-installation.md)
3. [Ansible](docs/03-ansible.md)
4. [Podman](docs/04-podman.md)
5. [Services Overview](docs/05-services-intro.md)
6. [Security Services](docs/06-security-services.md)
7. [Smart Home & CCTV Services](docs/07-smart-home-cctv-services.md)
8. [Photos & Documents](docs/08-photos-and-documents.md)
9. [Networking & Remote Access](docs/09-networking-and-remote-access.md)
10. [Monitoring](docs/10-monitoring.md)
11. [Backups & Restore](docs/11-backups-and-restore.md)
12. [Updates & Maintenance](docs/12-updates-and-maintenance.md)
13. [Orion & the E-Ink Display](docs/13-orion-and-eink.md)
14. [Testing & CI](docs/14-testing-and-ci.md)
15. [Security Model](docs/15-security-model.md)
16. [Virtual Machines](docs/16-virtual-machines.md)

Appendices:
* [The night: what runs when](docs/night-schedule.md)
* [Quadlet template](docs/quadlet-systemd-template.md)
* [Nova's look: the colour palette](docs/nova-look.md)

## Credits
Third-party material that lives in or is fetched by this repo (the services themselves are linked under *Deployed Services*):
* `roles/alloy/files/smartmon/homelab-smartmon.sh` — adapted from [prometheus-community/node-exporter-textfile-collector-scripts](https://github.com/prometheus-community/node-exporter-textfile-collector-scripts) (Apache-2.0); the update collectors follow its `apt_info.py` / `yum.sh`.
* Node Exporter Full — [rfmoz/grafana-dashboards](https://github.com/rfmoz/grafana-dashboards) (Apache-2.0), downloaded at deploy time.
* Service icons in `assets/icons/` — [selfh.st/icons](https://github.com/selfhst/icons), licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/); unchanged apart from the file names. The logos are trademarks of their projects, used only to identify each service.
* 3D-printed rack parts — credited in [docs/01-hardware-and-rack.md](docs/01-hardware-and-rack.md).

## Useful resources
Projects and write-ups that shaped how parts of this repo work:
* [eriksjolund/podman-caddy-socket-activation](https://github.com/eriksjolund/podman-caddy-socket-activation) — rootless Caddy started by a systemd `.socket`, which is how `caddy.socket` binds 80/443 without root and keeps the client source IP.

## License

MIT: you can take whatever you want. And if you improve something or find a better way, an issue or a PR is always welcome. That's how the knowledge comes back.

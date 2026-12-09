# Orion & the E-Ink Display

[← Updates & Maintenance](12-updates-and-maintenance.md) · [Contents](../README.md#docs) · [Testing & CI →](14-testing-and-ci.md)

There is a second device in my homelab: **Orion**. It's a simple Raspberry Pi 5 running the official Raspberry Pi OS (which is basically Debian), and its only job is to drive the e-ink screen mounted in the rack. All of its metrics and logs are sent to Nova too, so they show up in Grafana next to everything else.

The hardware and the character on the screen are already explained in [chapter 01](01-hardware-and-rack.md). How the display app itself works is in its own repo, [nova-eink-display](https://github.com/Zireaell1/nova-eink-display).

## Orion in Ansible

Orion has its own playbooks, split the same way as Nova's:

* **`make orion_system`** - the system level: `rpi_base` (SPI for the screen, the Wi-Fi fixes below, a nightly reboot at 04:45 when an update needs one), `shell`, `sshd` and `alloy`.
* **`make orion_services`** - the user level: `dotfiles` and `eink_display`.

Orion and Nova run different operating systems, so every role that both hosts use (`shell`, `sshd`, `alloy`, `dotfiles`) handles the differences inside itself. From the outside it's the same role on both.

The `eink_display` role pulls the app from its repo, installs it with a pinned version of uv (kept up to date by Renovate, see [chapter 12](12-updates-and-maintenance.md)), writes its settings from Ansible and runs it as a user systemd service.

## Metrics and logs

Alloy on Orion pushes its metrics and logs to Prometheus and Loki on Nova. Those endpoints are protected by Authelia like everything else, so Orion has its own two accounts there: one for metrics, one for logs.

## The dashboard

There is a dashboard just for the e-ink display. Most of the time it was useful for debugging, for watching the screen's wear, and simply out of curiosity about which reaction shows up how often.

There are also alerts for when something stops working: the screen not responding, the display loop getting stuck, the app restarting over and over, the refresh rate going above its budget, the wear counters not being saved, and Orion not sending metrics at all.

## Problems I had

### The Wi-Fi that never came back

Orion is connected to the network over Wi-Fi. That's not perfect, but I don't have a better solution for now (more on that in [chapter 09](09-networking-and-remote-access.md)). The side effect: whenever the router restarted for an update, Orion couldn't connect to the Wi-Fi again and stayed disconnected. For a device that I can only reach over SSH through the network, that was pretty annoying. Every time, I had to take the Raspberry Pi out of the rack and press its power button.

I'm not sure whether it was NetworkManager, the hardware itself or some kind of power saving, so `rpi_base` now covers all three: Wi-Fi power saving is off, NetworkManager keeps retrying the connection forever, and a small watchdog pings the router once a minute. If the router doesn't answer for 10 minutes in a row, the watchdog restarts NetworkManager and logs what state the Wi-Fi was stuck in. That fixed it: Orion has come back on its own after every router update since.

### cloud-init and `/etc/hosts`

I wanted a few static entries in Orion's `/etc/hosts` (the names of Nova's Prometheus, Loki and Authelia), so it doesn't have to ask Pi-hole for them every time and keeps working while Pi-hole restarts. The problem: new installs of Raspberry Pi OS come with cloud-init, and it overwrote `/etc/hosts` on every reboot. The fix was to add the same entries to cloud-init's own template too, so it writes them back itself.

### A small gap in the logs at 01:00

There can be a short gap in Orion's logs around 01:00. Orion logs in through Authelia, and Authelia's database is stopped for a moment during the nightly backup. The details are in [chapter 11](11-backups-and-restore.md).

## Useful commands

```bash
make orion_services t=eink_display            # deploy the display app again (from the ansible/ folder)
journalctl -t eink-display -f                 # on Orion: follow the display app's log
systemctl --user status eink-display          # on Orion: is it running?
journalctl -t wifi-watchdog                   # on Orion: when the Wi-Fi was lost and restarted
```

## Backup

There is no backup of Orion. Everything it runs is already in this repo and in the e-ink repo. The only state it keeps is the wear counters, and for me that's not worth setting up a backup for.

## Not automated

* **Installing the OS:** flashing the SD card and the first Wi-Fi setup.
* **The character images:** they are not in git yet (for now I keep a copy outside the repo); they will probably move to the e-ink repo later.
* **The first run of `rpi_base`:** after it turns SPI on, the playbook stops and asks for a reboot; run it again afterwards.

---

[← Updates & Maintenance](12-updates-and-maintenance.md) · [Contents](../README.md#docs) · [Testing & CI →](14-testing-and-ci.md)

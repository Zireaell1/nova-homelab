# Monitoring

[← Networking & Remote Access](09-networking-and-remote-access.md) · [Contents](../README.md#docs) · [Backups & Restore →](11-backups-and-restore.md)

The monitoring setup is actually a big one. It's built mainly on four services:

* **Alloy** - the data collector. It runs directly on the host (on both Nova and Orion).
* **Prometheus** - the metrics database. It gets its data in two ways: it scrapes the services (Caddy, Loki, Grafana and the NUT exporter directly, the others, like Authelia, Frigate or Immich, through Caddy), and Alloy pushes the rest to it (mostly the host itself and the services running on it, plus everything from Orion).
* **Loki** - like Prometheus, but for logs. Alloy reads the systemd journal and sends it to Loki.
* **Grafana** - queries all that stored data and shows it: dashboards, graphs, and the alerts.

```mermaid
flowchart LR
    subgraph NH["Nova · host"]
        tf["textfile collectors<br/>backup, SMART, updates, certs, boot,<br/>modem, GPU, NPU, VMs, device backups, git mirror"]:::host
        pex["podman exporter<br/>127.0.0.1:9882"]:::host
        tsm["tailscaled<br/>100.100.100.100:80"]:::host
        bb["blackbox probes"]:::host
        alloy["Alloy<br/>node, cAdvisor, journal"]:::host
    end

    subgraph NC["Nova · containers"]
        gate{{"Caddy + Authelia<br/>one-factor service accounts"}}:::edge
        prom["Prometheus"]:::pinned
        loki["Loki"]:::locked
        graf["Grafana"]:::open
    end

    subgraph OR["Orion"]
        eink["eink-display<br/>:9110"]:::host
        oalloy["Alloy"]:::host
    end

    probes["router, modem, switch<br/>9.9.9.9, 1.1.1.1, Quad9 :53, gstatic 204<br/>4 cameras: ICMP + RTSP :554"]:::ext
    targets["Frigate, Immich, HA, Authelia, Caddy,<br/>NUT, restic, Loki, Grafana, Prometheus"]:::ext
    discord(("Discord")):::ext

    tf --> alloy
    pex --> alloy
    tsm --> alloy
    bb --> alloy
    bb -. "ICMP, TCP, HTTP, DNS" .-> probes
    alloy -- "remote_write :9080" --> prom
    alloy -- "push :3100" --> loki
    targets -. "scraped every 15 s" .-> prom

    eink --> oalloy
    oalloy -- "HTTPS: metrics + logs" --> gate
    eink -- "HTTPS query, every 60 s" --> gate
    gate --> prom
    gate --> loki

    prom -- "monitoring-backend" --> graf
    loki -- "monitoring-backend" --> graf
    graf -- "alerts" --> discord

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef pinned fill:#fff3bf,stroke:#e67700,color:#5c3c00
    classDef open fill:#ffe3e3,stroke:#c92a2a,color:#5c1010
    classDef host fill:#f1f3f5,stroke:#868e96,color:#212529
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy + Authelia · 🟩 no route out · 🟨 only named addresses · 🟥 can reach the internet · ⬜ host process (dashed: outside Nova)

Grafana also has a lot of alerts configured. It can alert about problems with containers, services, hardware and much more. Everything in Grafana is provisioned from the repo and set up by Ansible: the dashboards, the alert rules and the notification channel. Nothing is clicked together by hand.

There are also some custom collector scripts. They read the data and save it to `.prom` files, and Alloy is configured to read those files and push them to Prometheus. Each file is named `homelab_<something>.prom`, and its first line names the unit and the script that wrote it, so `head -n1 *.prom` in that folder shows where every file comes from.

## What is collected?

* **The host itself** - CPU, RAM, disks, uptime and a lot more. The node exporter alone has countless metrics.
* **Containers** - resource and network usage of every container, their versions, images…
* **The UPS** - there is one more helper container for this: the NUT exporter. It's connected to the host bus interface, so it can reach NUT on the host and nothing else. It reports the battery level, the load, the remaining runtime and so on.
* **Disks** - SMART data, read by a custom script based on the Prometheus community's scripts.
* **GPU and NPU** - their usage, through custom scripts.
* **The modem and LTE** - in my case the modem exposes a lot of data, and with a custom script I managed to collect it: signal, bandwidth, bands and so on.
* **Tailscale** - its client metrics, read from Tailscale's local address.
* **WAN probes** - a blackbox prober pings the router, the modem and two public DNS servers, and also runs an HTTP check and a DNS lookup. Separate pings watch the camera switch and the cameras. That way, when something breaks, you can see where the connection stops.
* **Smaller collectors** - pending updates, boot and shutdown, certificate expiry, backups, device backups and git mirrors.
* **Logs as numbers** - some log lines are also counted as metrics, for example SELinux denials or Zigbee adapter errors, so they can trigger alerts like everything else.

## Notifications

For now, notifications go to a single channel: Discord. Each notification tries to describe what the problem is and how to troubleshoot it.

## Dashboards

* [Node Exporter Full](https://grafana.com/grafana/dashboards/1860) - the well-known community dashboard for the host.

And my custom ones:

* Host status
* Podman containers
* Backups
* SMART drives
* UPS
* Caddy
* Authelia
* Frigate
* Tailscale
* E-ink display
* Home climate and power usage

## Isn't that too much data?

You might wonder whether this is just too much monitoring. My approach is that it's still worth it, as long as it's well automated and alerts at the right time. It costs basically nothing in performance, but when an issue happens, it adds a lot of value: with more data collected, it's much easier to trace back what happened and try to find the cause. Most of the alerts I get are one-off problems that need a fix. Some are quite random and not related to the server's config at all.

For example, at some point the backup's sync to B2 failed. rclone threw an error that it couldn't authenticate, because it couldn't find the host:

```text
Failed to create file system for "<bucket>": failed to authorize account: failed to authenticate:
Get "https://api.backblazeb2.com/b2api/v4/b2_authorize_account": dial tcp: lookup api.backblazeb2.com: no such host
```

A few minutes later I got a notification that the backup's unit had failed. Then I could look into the collected logs, and around the same time there were more signs of DNS trouble, for example from Podman's own DNS for the containers:

```text
aardvark-dns[…]: … dns request got empty response
```

So if the logs suggest DNS issues, let's check the DNS metrics: and indeed, the DNS probe had failed a few times that night too. So it's fair to suspect some kind of network issue with DNS, but outside the server. Sure, it's not confirmed. This kind of issue is difficult to confirm after it has happened, but it's still better to know more, right? (The next night the backup ran normally, and its last log line now names the step that failed, so next time it's even quicker to see.)

## Editing in Grafana

One more note about Grafana itself: remember that everything there is configured through provisioning. That means if you edit an existing dashboard or alert in Grafana, it can't be saved there. It has to be exported, pasted into the repo properly, and then deployed with Ansible.

## Useful commands

```bash
sudo smartctl -a /dev/nvme0                                         # everything SMART knows about a disk
sudo smartctl -l selftest /dev/sdX | head -8                        # the last self-tests: "Completed without error", or why not
sudo smartctl -c /dev/sdX | grep -iA1 'extended self-test'          # HDD: how long the drive says a long test takes
sudo smartctl -c /dev/sdX | grep -iA1 'self-test execution status'  # HDD: a test running now, how much is left
sudo smartctl -l selftest /dev/nvme0 | grep 'Self-test status'      # NVMe: a test running now, % completed
```

## Not automated

If you want Discord notifications, create a webhook in the Discord channel's settings (Integrations → Webhooks) and copy its URL into the Ansible vault.

---

[← Networking & Remote Access](09-networking-and-remote-access.md) · [Contents](../README.md#docs) · [Backups & Restore →](11-backups-and-restore.md)

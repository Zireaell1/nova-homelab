# Podman

[← Ansible](03-ansible.md) · [Contents](../README.md#docs) · [Services Overview →](05-services-intro.md)

Before diving into the specific services, we need to talk about the engine that runs them. If you look through the repository, you won't find a single `docker-compose.yml` file. As mentioned in previous chapters, we don't use Docker. We use **Podman** - specifically, we run every container using **Podman Quadlets** natively integrated with `systemd`.

So why choose Podman over Docker? Let's be honest: Docker is definitely the easier setup. Almost every self-hosted service provides a handy `docker-compose` file in their documentation. It's basically copy, paste, run a single command, and it just works. Previous iterations of this server ran on Docker, and it was totally fine. However, I kept seeing Podman highly recommended online, and since I was building this new version on Fedora, I decided it was the perfect time to experiment.

What are the actual advantages of Podman?
1. **Daemonless & Rootless:** Unlike Docker, Podman doesn't require a background daemon running as root. Every service on this server runs securely under a standard, unprivileged user account.
2. **Native Systemd Integration:** This is the killer feature. Podman Quadlets allow you to define containers using standard `.container` files that the OS (`systemd`) understands natively.

*(Yes, you can configure Docker to run rootless or Podman to run rootful. But the general consensus is: if you want rootless, use Podman. If you want rootful, stick with Docker).*

## The Cons (The Struggles)

So, what are the downsides of Podman? Fighting to build those `.container` files is definitely the main one.

Because we are running them rootless and as systemd services, you often have to manually translate the official Docker Compose files into Quadlet syntax. Sometimes you even have to dig into a project's raw `Dockerfile` just to see what internal user it expects. You *will* fight with permissions, specifically hardware device access (**I hate you, Frigate** - it's running, but still not perfect!) and advanced networking quirks (**I hate you too, Pi-hole** - preserving original client IP addresses for DNS queries is a notoriously difficult task).

**How do rootless permissions actually work?**
A rootless container can never do more than the user running it. Inside, it gets its own range of user IDs, so two settings do most of the work here:
* `UserNS=keep-id` maps my user into the container, so the files it writes in its folders are mine on the host too.
* `GroupAdd=keep-groups` passes my user's extra groups through (like `render` for the GPU or `dialout` for the Zigbee dongle). That's how a container gets a hardware device: if my user can't use it, the container can't either.

On top of that, SELinux has to allow containers to use devices at all (the `container_use_devices` switch, set by the **podman_system** role).

---

## How the Ansible Roles Work

Going back to the repository structure, if you look inside any service role's `templates/` directory, you will usually find:
* `xyz.container.j2` - The systemd definition for the service.
* `xyz.env.j2` - Environment variables the service needs (if it has many).
* `xyz.secrets.env.j2` - Secret environment variables, written with `0600` permissions.

*(They all have the `.j2` suffix because they are Jinja2 templates).*

The networks are not defined per role. All of them are listed in one place, `group_vars/all/podman.yml`, and the **podman_user** role turns each entry into a `.network` quadlet. A `.container` file joins the networks it needs with `Network=<name>.network` and reads its `.env` files with `EnvironmentFile=`.

When you run the Ansible playbook, it isn't magically executing `podman run` commands in the background. The shared **podman_service** role takes those Jinja2 templates, generates the final files, drops them directly into `~/.config/containers/systemd/`, and tells `systemd` to start (or restart) them.

**SELinux note:** the server runs SELinux in enforcing mode, so directories mounted into a container carry the `:Z` flag (`Volume=/path:/path:Z`, or the shared `:z` variant), which relabels them for container use. Without it, the container is denied access even though the file permissions look correct. The exceptions are the folders with the most data: Frigate's recordings, Immich's photos and Paperless' documents. Relabelling terabytes of footage on every start would take forever, so these have no flag and the **podman_system** role labels them once with a permanent SELinux rule instead.

This means containers act exactly like native OS services. They auto-start on boot, perfectly respect dependency startup orders, and pump all of their logs directly into standard Linux `journalctl`.

## The networks

The isolation between the containers is built on three simple rules:

1. **Every service gets its own network.** Whoever needs to talk to it joins that network: Caddy for the web, Prometheus for metrics, Home Assistant for MQTT.
2. **Databases sit on a separate internal network** that only their app joins.
3. **Caddy is the hub.** It joins every service's network and always has the `.2` address there, so "trust the proxy" is one address per service. The service itself is always `.3` on its own network; everything else (sidecars, Prometheus, Immich's ML) gets a dynamic address from `.129` up and is found by name.

Every network also has `isolate=strict`, so two containers can only talk to each other if they share a network. There are only two exceptions to the rules: Prometheus, which joins three (its own, `monitoring-backend` and `nut-exporter`) and reads every other stack's metrics through Caddy, and Home Assistant, which joins four.

```mermaid
flowchart LR
    subgraph S1["Identity"]
        apg["authelia-postgres"]:::locked
        ard["authelia-redis"]:::locked
        authelia["★ authelia"]:::locked
        N_authbe{{"authelia-backend"}}:::net
    end
    subgraph S2["UPS"]
        nutx["nut-exporter"]:::pinned
        N_nut{{"nut-exporter"}}:::net
    end
    subgraph S3["Photos"]
        iml["immich-machine-learning"]:::open
        imm["★ immich"]:::open
        ipg["immich-postgres"]:::locked
        ird["immich-redis"]:::locked
        N_imm{{"immich"}}:::netopen
        N_immbe{{"immich-backend"}}:::net
    end
    subgraph S4["Smart home and CCTV"]
        mosq["mosquitto"]:::locked
        frig["★ frigate"]:::pinned
        z2m["★ zigbee2mqtt"]:::open
        ha["★ homeassistant"]:::open
        orgb["openrgb"]:::locked
        N_mqtt{{"mqtt"}}:::net
        N_hapi{{"home-api"}}:::net
        N_orgb{{"openrgb"}}:::net
    end
    subgraph S5["Monitoring"]
        graf["★ grafana"]:::open
        loki["★ loki"]:::locked
        N_mon{{"monitoring-backend"}}:::net
        prom["★ prometheus"]:::pinned
    end
    subgraph S6["Documents"]
        pap["★ paperless"]:::pinned
        ppg["paperless-postgres"]:::locked
        prd["paperless-redis"]:::locked
        N_papbe{{"paperless-backend"}}:::net
    end

    apg --- N_authbe
    ard --- N_authbe
    authelia --- N_authbe
    nutx --- N_nut
    iml --- N_imm
    imm --- N_imm
    imm --- N_immbe
    ipg --- N_immbe
    ird --- N_immbe
    mosq --- N_mqtt
    frig --- N_mqtt
    z2m --- N_mqtt
    ha --- N_mqtt
    frig --- N_hapi
    ha --- N_hapi
    ha --- N_orgb
    orgb --- N_orgb
    graf --- N_mon
    loki --- N_mon
    pap --- N_papbe
    ppg --- N_papbe
    prd --- N_papbe

    N_mon --- prom
    N_nut === prom

    linkStyle 23 stroke:#c92a2a,stroke-width:3px

    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef pinned fill:#fff3bf,stroke:#e67700,color:#5c3c00
    classDef open fill:#ffe3e3,stroke:#c92a2a,color:#5c1010
    classDef net fill:#f1f3f5,stroke:#495057,color:#212529
    classDef netopen fill:#f1f3f5,stroke:#c92a2a,color:#5c1010,stroke-width:2px
```

Boxes are containers, coloured by what they can reach: 🟩 nothing outside · 🟨 only named addresses · 🟥 the internet. A container can reach as much as its most open network allows. Hexagons are the networks shared by more than one container (Caddy aside); a red outline means that network itself has a way out to the internet, which every container on it gets too. `★` means the container also has its own front-door network, shared only with Caddy. The thick red line is Prometheus reaching into another stack: only `nut-exporter` is left, an exporter and nothing else. Not drawn, because they share a network with nobody but Caddy: Authelia's front door, Homepage, Vaultwarden, restic, llama.cpp, the scanner bridge, and Pi-hole (which uses the host's network stack).

**Metrics through Caddy.** Prometheus reads Authelia, Frigate, Home Assistant, Immich, llama.cpp and restic through Caddy's internal `:9091` site, one fixed path per target (`/frigate/metrics` -> `frigate:5000/api/metrics`, and so on), so it never joins their networks: it can't reach anything of theirs but the metrics, and none of them can reach Prometheus. `via="caddy"` marks these jobs.

<details>
<summary>Every network and who is on it</summary>

| Network | Type | Members |
|:--|:-:|:--|
| `authelia` | 🟩 | caddy, authelia |
| `homepage` | 🟩 | caddy, homepage |
| `frigate` | 🟨 | caddy, frigate |
| `vaultwarden` | 🟥 | caddy, vaultwarden |
| `zigbee2mqtt` | 🟥 | caddy, zigbee2mqtt |
| `restic` | 🟩 | caddy, restic |
| `homeassistant` | 🟥 | caddy, homeassistant |
| `immich` | 🟥 | caddy, immich, immich-machine-learning |
| `prometheus` | 🟩 | caddy, prometheus |
| `loki` | 🟩 | caddy, loki |
| `grafana` | 🟥 | caddy, grafana |
| `paperless` | 🟨 | caddy, paperless |
| `llm` | 🟩 | caddy, llm |
| `authelia-backend` | 🟩 | authelia, authelia-postgres, authelia-redis |
| `immich-backend` | 🟩 | immich, immich-postgres, immich-redis |
| `monitoring-backend` | 🟩 | grafana, loki, prometheus |
| `mqtt` | 🟩 | frigate, homeassistant, mosquitto, zigbee2mqtt |
| `home-api` | 🟩 | frigate, homeassistant |
| `openrgb` | 🟩 | homeassistant, openrgb |
| `nut-exporter` | 🟨 | nut-exporter, prometheus |
| `paperless-backend` | 🟩 | paperless, paperless-postgres, paperless-redis |
| `paperless-scanner` | 🟨 | paperless-scanner |

🟩 internal, or no route out · 🟨 no default route, only pinned `/32` routes · 🟥 has a default route. This is per network: a container gets the most open network it joins, which is why Prometheus is yellow in the diagram (through `nut-exporter`'s one route, to the host) although its own network is green.

</details>

## Useful commands

```bash
systemctl --user status caddy                 # a service: state, restarts, last log lines
journalctl --user -u caddy -f                 # follow its log
systemctl --user list-units --failed          # anything broken among the user services
podman ps --format "{{.Names}}  {{.Status}}"  # every container, with its health
podman healthcheck run caddy && echo healthy  # run one health check now
podman image tree localhost/custom-caddy:<tag>       # what a locally built image is made of
```

Every service is a systemd user unit, so it's `systemctl --user` and `journalctl --user`, without `sudo`.

---

[← Ansible](03-ansible.md) · [Contents](../README.md#docs) · [Services Overview →](05-services-intro.md)

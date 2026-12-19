# Networking & Remote Access

[← Photos & Documents](08-photos-and-documents.md) · [Contents](../README.md#docs) · [Monitoring →](10-monitoring.md)

The networking here is pretty simple and standard; probably a lot of setups use something similar.

## Two networks

As described in the [hardware chapter](01-hardware-and-rack.md), the server has two network cards: the built-in one and an extra one in the M.2 slot. Let's call them **primary** and **secondary**, like in the repo.

* **Primary** is simply the connection to the house network and the internet. Nothing more.
* **Secondary** is the isolated one, with only the switch and the cameras on it. There is no router on it and no way out: only the server itself talks to it.

Each interface has its own firewall zone:

* **public** belongs to the primary interface; SSH is open there only to the home network, not to every VLAN that can reach the server;
* **isolated** belongs to the secondary one;
* **tailscale** belongs to Tailscale's interface, with the same three things the Tailscale policy allows (HTTPS, DNS, Frigate's live video). So even a wrong policy on Tailscale's side can't open more.

The ports open in each zone are listed in [`firewall/defaults/main.yml`](../ansible/roles/firewall/defaults/main.yml).

```mermaid
flowchart TB
    inet(("Internet")):::ext
    cgnat["LTE carrier<br/>CGNAT, no inbound"]:::ext
    modem["Modem<br/>bridge mode"]:::ext
    router["Router + access point<br/>gateway, DHCP, Wi-Fi"]:::ext
    ts(("Tailnet<br/>remote devices")):::ext

    subgraph LAN["LAN (its VLANs drawn as one)"]
        n1["Nova, primary NIC<br/>firewalld zone: public"]:::host
        orion["Orion, Raspberry Pi<br/>e-ink display, Wi-Fi"]:::ext
        other["Other devices<br/>wired + Wi-Fi"]:::ext
    end
    subgraph VC["CCTV segment: no gateway"]
        n2["Nova, secondary NIC, static /24<br/>firewalld zone: isolated<br/>DROP + ntp"]:::locked
        sw["PoE switch"]:::ext
        cams["cameras"]:::ext
    end

    inet --- cgnat --- modem -- "WAN" --- router
    router --- n1
    router -. "Wi-Fi" .- orion
    router --- other
    n1 == "same host" === n2
    n2 --- sw --- cams
    cams -. "NTP" .-> n2
    n1 -. "Tailscale, outbound only<br/>advertises Nova's /32" .- ts

    classDef host fill:#f1f3f5,stroke:#495057,color:#212529,stroke-width:2px
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟩 no route out · ⬜ Nova (solid) and everything outside it (dashed)

## Remote access: Tailscale

Access from outside goes through Tailscale. I know a lot of people prefer a public setup, but I'm currently behind CGNAT (no incoming connections are possible at all), and I don't have that much time to follow every vulnerability and update everything right away. So Tailscale seems like the safer solution: no port forwards, and no public DNS records.

Tailscale has a single subnet route defined: to the server itself. That way the server is reachable over Tailscale at its own LAN address, instead of the address Tailscale would assign. The tailnet's DNS is then set to Pi-hole, at that same address. The Tailscale policy only allows HTTPS, DNS and Frigate's live video (WebRTC) to the server, and nothing else (see the [example policy](../examples/tailscale-policy.hujson)).

## The host bus

Some containers need services that run directly on the host, for example the UPS daemon. For that there is an extra dummy interface (created with `nmcli`) with its own private address. The host services listen on it, the containers that need them know its address, and that way they can reach each other. A firewall rule blocks the LAN from this interface.

Why not just use Podman's built-in `host.containers.internal`? It isn't `127.0.0.1` (inside a container, that address is the container itself). Podman maps it to the host, but a service that listens only on the host's `127.0.0.1` can't be reached through it: the service has to listen on the server's normal address, where every device in the house could reach it too. The bus gives those services their own address that only the containers use.

## DNS

For DNS there is Pi-hole, with a couple of public resolvers as a fallback. systemd-resolved, which Fedora runs by default, has its local DNS listener disabled to free port 53 for Pi-hole. Pi-hole is available on the LAN and over Tailscale (thanks to the subnet route above).

```mermaid
flowchart LR
    lan["LAN devices"]:::ext
    ts["Tailscale devices<br/>tailnet DNS = Pi-hole"]:::ext
    nova["Nova itself<br/>127.0.0.1 first,<br/>Quad9 as fallback"]:::host
    caddy{{"Caddy"}}:::edge
    pih["Pi-hole<br/>:53 on Nova's LAN address + 127.0.0.1<br/>host network (pasta)"]:::open
    rec[("Pi-hole local DNS records<br/>one per subdomain in endpoints.yml,<br/>all pointing to Nova")]:::host
    q9(("Quad9")):::ext
    gw["the home networks' gateways<br/>home, homelab, IoT"]:::ext

    lan -- ":53" --> pih
    ts -- ":53, through the /32 route" --> pih
    nova --> pih
    nova -. "fallback" .-> q9
    caddy -- "web UI: host bus :8080" --> pih
    rec --- pih
    pih -- "public names" --> q9
    pih -. "reverse lookups<br/>(device names)" .-> gw

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef open fill:#ffe3e3,stroke:#c92a2a,color:#5c1010
    classDef host fill:#f1f3f5,stroke:#495057,color:#212529,stroke-width:2px
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy · 🟥 can reach the internet · ⬜ Nova (solid) and everything outside it (dashed). The local records are generated from `endpoints.yml` (`pihole.env.j2` loops over it), so a new subdomain gets its DNS name with no extra step.

## Useful commands

```bash
sudo ss -tulpn                                # what listens on which address and port (and which process)
ip -br addr                                   # interfaces and their addresses
sudo firewall-cmd --get-active-zones          # which interface is in which zone
sudo firewall-cmd --zone=public --list-all    # what a zone allows
tailscale status                              # devices, and "direct" or "relay" for each
resolvectl status                             # which DNS servers the server itself uses
getent hosts <name>                           # resolve a name the way programs do
podman exec pihole pihole -q <domain>         # is this domain on a block list?
```

## The one problem left: Orion

Today the only open problem is Orion, which talks to Nova over Wi-Fi instead of a cable. The reason is simple: there aren't enough ports on the router right now, and the isolated switch would cause problems of its own.

* **Isolated network only:** Orion would have no internet access, for example for updates. SSH would probably still work through Nova, but that's it.
* **Isolated network and Wi-Fi at the same time:** Orion would see Nova on both networks and could answer on the wrong one, and the firewall can't fix that (it only filters what comes in, not which way replies go out). Worse, Orion would become a bridge between the house and the camera network, which is exactly what the isolation is there to prevent.

So Wi-Fi stays for now. The clean fix later is a cable on the house side: a free router port or a small switch.

## Not automated

The router and the Tailscale admin console (the policy, the DNS setting, approving the route) need manual setup. Ansible doesn't touch them.

---

[← Photos & Documents](08-photos-and-documents.md) · [Contents](../README.md#docs) · [Monitoring →](10-monitoring.md)

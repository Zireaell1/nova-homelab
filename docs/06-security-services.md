# Security Services

[← Services Overview](05-services-intro.md) · [Contents](../README.md#docs) · [Smart Home & CCTV Services →](07-smart-home-cctv-services.md)

Let's start our services breakdown with the security stack. This includes Caddy, Pi-hole, Authelia and Vaultwarden.

## Caddy

Caddy is the web server that acts as the reverse proxy - and essentially the front door - to all of our services.

The main advantage of using Caddy is how easily it allows us to build a system where services run in their own isolated Podman networks. Almost nothing publishes a port on the host: only Caddy itself (80/443), Pi-hole (53, for DNS) and Frigate (8555, for live video). Instead, if you enter the domain name for Home Assistant into your browser, Caddy recognizes it, knows it lives on port `8123` in the internal Podman network, and securely proxies the connection.

Beyond just routing traffic, Caddy handles a few other critical jobs:
* **Authentication:** It passes incoming requests through Authelia to check if the user is allowed in.
* **Header Injection:** It can inject specific headers before passing the traffic to the backend service.
* **Automatic SSL:** It manages certificates automatically via the Cloudflare API. This ensures they are always renewed and valid, giving us fully working HTTPS encryption locally.
* **DNS Dependency:** Because Caddy relies on domain names rather than IP addresses to route traffic, it works hand-in-hand with Pi-hole (Pi-hole answers every service's name with the server's address).

---

## Pi-hole

![Pi-hole Dashboard](assets/pihole.png)

Pi-hole is our local DNS server (and currently acts as a DNS proxy). It intercepts all DNS requests from the network, runs them against its blocklists, and either drops the request or passes it upstream to a standard external DNS server.

This allows us to block a massive amount of ads, tracking scripts, and even malware at the network level. Of course, it is not perfect protection, but we treat security as a layered approach, and Pi-hole adds a tremendous amount of value to that stack. It is also just really nice to have a dashboard showing exactly what is happening on the network! :)

Pi-hole also holds our local DNS records: every service's subdomain pointing at the server. I don't type those in by hand anymore: Ansible generates them from the list of services (`group_vars/all/endpoints.yml`), so a new service gets its name automatically, and the Pi-hole UI shows those settings as read-only.

Currently, the blocklists are not managed via Ansible, so for future reference, these are the exact lists I use:
* `https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts`
* `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/pro.txt`
* `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.txt`
* `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/dyndns.txt`
* `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/hoster.txt`
* `https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/spam-tlds-adblock.txt`
* `https://raw.githubusercontent.com/hagezi/nrd/main/adblock/dga7.txt`

At the time of writing this document, that equals **over two million blocked domains**. It's a lot, but the server handles it without breaking a sweat.

---

## Authelia

![Authelia](assets/authelia.png)

Authelia is our main authentication service. There are a few exceptions - like Home Assistant or Vaultwarden - where Authelia has a `bypass` rule instead of a login, simply because intercepting their traffic breaks their native mobile apps. The bypass only applies from the local network and Tailscale, and Vaultwarden's `/admin` page still requires two-factor login.

For the services that *are* behind Authelia, there are three ways authentication gets handled:

1. **Forward Auth (Header Injection):** This is the ideal scenario. When you log into Authelia, it verifies your permissions and adds specific headers (your username, email, etc.) to your traffic. If the backend service supports Forward Auth, it reads those headers, trusts them, and automatically logs you in, completely bypassing its own login screen.
2. **OpenID Connect (Single Sign-On):** Some apps (Paperless, for example) can log in with Authelia directly. You click "Log in with Authelia", and the app gets your identity from it the proper way, no extra password.
3. **The "Double Login":** Not every service supports Forward Auth. In these cases, Authelia still acts as a gatekeeper in the front, but once it lets you through, the service itself ignores the Authelia headers and asks you to log in *again* to its own system. This adds two manual layers of auth. There isn't much we can do about that without heavily modifying the apps, so I just decided to accept it and keep it that way.

All the ACL (Access Control List) rules defining exactly which users can access which subdomains are located in `roles/authelia/templates/configuration.yml.j2`.

```mermaid
flowchart LR
    cli["Browsers and apps<br/>LAN + Tailscale"]:::ext
    svc["Service accounts<br/>Orion, backup clients"]:::ext
    pap["Paperless<br/>OIDC back-channel"]:::pinned
    bus["host bus :443"]:::host
    caddy{{"Caddy :443"}}:::edge
    authelia["Authelia :9091"]:::edge
    apg["Postgres"]:::locked
    ard["Redis"]:::locked
    cf(("Cloudflare API")):::ext
    ups["The services<br/>if the rule allows it"]:::ext

    cli --> caddy
    svc --> caddy
    pap -.-> bus --> caddy
    caddy -- "forward_auth on every subdomain<br/>+ the auth portal and OIDC" --> authelia
    authelia -- "authelia-backend" --> apg
    authelia -- "authelia-backend" --> ard
    caddy -- "ACME DNS-01<br/>wildcard certificate" --> cf
    caddy --> ups

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef pinned fill:#fff3bf,stroke:#e67700,color:#5c3c00
    classDef host fill:#f1f3f5,stroke:#495057,color:#212529,stroke-width:2px
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy + Authelia · 🟩 no route out · 🟨 only named addresses · ⬜ Nova (solid) and everything outside it (dashed)

Which rule a subdomain gets, from the same `configuration.yml.j2`:

```mermaid
flowchart LR
    caddy{{"Caddy → Authelia<br/>no matching rule: deny"}}:::edge
    BY(["bypass<br/>LAN + Tailscale"]):::bypass
    U1(["one factor, users + admins<br/>LAN + Tailscale"]):::one
    A2(["two factor, admins<br/>LAN + Tailscale"]):::two
    L2(["two factor, admins<br/>home LAN only"]):::two
    SV(["service accounts, one factor<br/>home LAN only"]):::svc

    caddy --> BY
    caddy --> U1
    caddy --> A2
    caddy --> L2
    caddy --> SV

    BY --> b["Vaultwarden: own login<br/>(/admin: two factor, home LAN only)<br/>Home Assistant: own login, also the wall tablet<br/>Immich: own login<br/>Paperless: OIDC login, two factor<br/>Mainsail: nothing in front"]:::bypass
    U1 --> u["Frigate (admins: two factor)<br/>e-ink preview<br/>files (also the wall tablet)"]:::one
    A2 --> a["Homepage (the bare domain), Grafana,<br/>Prometheus, go2rtc, Zigbee2MQTT,<br/>Alloy, Pi-hole, Loki (/ready only)"]:::two
    L2 --> l["PoE switch<br/>the 4 cameras"]:::two
    SV --> s["backups → rest-server<br/>Prometheus write: Orion's Alloy<br/>Prometheus query (GET): the e-ink display<br/>Loki push: Orion's Alloy"]:::svc

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef bypass fill:#ffe3e3,stroke:#c92a2a,color:#5c1010
    classDef one fill:#fff3bf,stroke:#e67700,color:#5c3c00
    classDef two fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef svc fill:#e5dbff,stroke:#5f3dc4,color:#2b1a66
```

Here the colour is the Authelia policy, not network access: 🟥 bypass (the app has its own login) · 🟨 one factor · 🟩 two factor · 🟪 service accounts. A few icon and manifest files of the admin apps are bypassed too, so their home-screen shortcuts get an icon.

---

## Vaultwarden

Vaultwarden is an unofficial Rust implementation of the Bitwarden server: the self-hosted version of the Bitwarden password manager. It works just like Bitwarden and even uses the official Bitwarden apps and browser extensions (you only point them at your own server). Everything in the vault is end-to-end encrypted, so the server only ever stores encrypted data and never sees the actual passwords.

In my setup, Vaultwarden is reachable only from the local network and Tailscale, and its traffic goes through Authelia. Most of it is bypassed, so the mobile apps keep working. The only part that is locked down is the `/admin` page, which the Bitwarden apps don't use anyway: it needs Authelia's two-factor login from the admin group, works from the local network only (not even over Tailscale), and then still asks for Vaultwarden's own admin token.

A few more settings worth mentioning:
* **No sign-ups and no invitations.** New accounts are created by me from the `/admin` page, and there is no mail server configured at all.
* **fail2ban watches it.** Wrong passwords, wrong two-factor codes and wrong admin tokens all land in Vaultwarden's log, and after three of them within ten minutes, fail2ban blocks that IP in the firewall for an hour. Because Caddy passes the real client address along, it's the actual device that gets blocked, not Caddy.
* **No requests to private addresses.** Vaultwarden downloads website icons for the vault, and `HTTP_REQUEST_BLOCK_NON_GLOBAL_IPS` makes sure it can never be tricked into fetching something from my own network instead.

Backups work like for most services: Vaultwarden is stopped, its data folder is copied into the restic repository (the icon cache is skipped, it's downloaded again anyway), and it's started again. The backup script then syncs everything to B2.

---

## Not automated

A few things Ansible doesn't set up for this part:

* **Caddy:** the domain itself and its DNS at Cloudflare are set up once in Cloudflare's dashboard, together with the API token Caddy uses to get its certificates (the token then goes into the vault).
* **Pi-hole:** the block lists live in Pi-hole's UI (that's why they are listed above). The local names and all the other settings come from Ansible.
* **Authelia:** the users come from the vault, so that part is automated, but every user sets up their own two-factor app on the first login. Authelia asks for a one-time code before it lets anyone do that, and because there is no mail server, it writes the code to a file instead of sending it: `podman exec authelia cat /tmp/notification.txt` shows it, and it works for 5 minutes. Passwords can't be changed in the portal: a new one goes into the vault, followed by a deploy.
* **Vaultwarden:** the accounts (and an organisation, if you share passwords) are created through its `/admin` page, and everything inside the vaults lives in its database.

---

[← Services Overview](05-services-intro.md) · [Contents](../README.md#docs) · [Smart Home & CCTV Services →](07-smart-home-cctv-services.md)

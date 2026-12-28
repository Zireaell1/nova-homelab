# Services Overview

[← Podman](04-podman.md) · [Contents](../README.md#docs) · [Security Services →](06-security-services.md)

After building the rack, setting up the OS, and configuring all the Ansible automation, we are finally at the services - the stuff we actually get to use.

Let's start with probably the simplest tool here: the dashboard!

I just use it to list all the deployed services, keep shortcuts to frequently used websites, and... to be honest, nothing more. It's simply the visual command center for the whole server.

Generally, almost any dashboard software would work here without problems and do basically the same thing. In my case, I have tried both Homepage and Glance, but currently, I am running **Homepage**.

*(image: Homepage)*

If you look at the screenshot, you will see it mostly just maps out all the available services that actually have a frontend UI.

## The map

Here is everything that runs, in one place. The details are in the chapters linked on the right.

| Service | What it does | Login | Backed up | Chapter |
|:--|:--|:--|:--|:--|
| Homepage | The dashboard | Authelia, two-factor | No (config in the repo) | here |
| Caddy | Reverse proxy, certificates | - | No (config in the repo) | [06](06-security-services.md) |
| Pi-hole | DNS, ad blocking | Authelia, two-factor | Yes | [06](06-security-services.md) |
| Authelia | Login for everything else | - | Yes (its database, stopped) | [06](06-security-services.md) |
| Vaultwarden | Passwords | Its own (admin page: two-factor) | Yes (stopped) | [06](06-security-services.md) |
| Mosquitto | MQTT broker | - | No (config in the repo) | [07](07-smart-home-cctv-services.md) |
| Zigbee2MQTT | Zigbee devices | Authelia, two-factor | Yes (stopped) | [07](07-smart-home-cctv-services.md) |
| Home Assistant | Smart home | Its own | Yes (stopped) | [07](07-smart-home-cctv-services.md) |
| Frigate | Cameras (NVR) | Authelia | Exports only | [07](07-smart-home-cctv-services.md) |
| OpenRGB | Case LEDs | - | No | [01](01-hardware-and-rack.md) |
| Immich | Photos | Its own | Yes (live, plus its own database dump) | [08](08-photos-and-documents.md) |
| Paperless | Documents | OIDC through Authelia | Yes (stopped) | [08](08-photos-and-documents.md) |
| llama.cpp | A language model that runs locally, with a chat page | Authelia, two-factor | No (the model can be downloaded again) | - |
| Grafana, Prometheus, Loki, Alloy | Monitoring | Authelia, two-factor | No (dashboards and rules in the repo, history isn't kept) | [10](10-monitoring.md) |
| NUT | The UPS | - | No (config in the repo) | [10](10-monitoring.md) |
| rest-server | Backups of the other devices | A user per device | It *is* backup data (the cloud tier goes to B2) | [11](11-backups-and-restore.md) |
| Tailscale | Remote access | Tailscale account | - | [09](09-networking-and-remote-access.md) |

Everything with a login is reachable only from the local network and Tailscale.

## How a request reaches a service

When you open a service in the browser, the name goes to Pi-hole, which answers with the server's address. The request then reaches Caddy, which picks the service by its subdomain and asks Authelia whether you are allowed in (some services skip that step, see the table). Only then does it pass the request on to the service, inside the service's own Podman network.

## Adding a new service

A new service is mostly a few lines in shared lists plus its own Ansible role: its subdomain in `group_vars/all/endpoints.yml`, its network in `podman.yml`, what to back up in `backup.yml`, a Caddy route and an Authelia rule. Pi-hole's DNS entry and Caddy's place on the network are generated from those lists, and the CI checks catch a service that is missing from one of them.

## The chapters

I will try to explain these services, how they are grouped, and the headaches of setting them up in the following chapters:

* 06 - [Security Services](06-security-services.md)
* 07 - [Smart Home & CCTV Services](07-smart-home-cctv-services.md)
* 08 - [Photos & Documents](08-photos-and-documents.md)
* 09 - [Networking & Remote Access](09-networking-and-remote-access.md)
* 10 - [Monitoring](10-monitoring.md)
* 11 - [Backups & Restore](11-backups-and-restore.md)

---

[← Podman](04-podman.md) · [Contents](../README.md#docs) · [Security Services →](06-security-services.md)

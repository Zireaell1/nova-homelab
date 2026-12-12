# Photos & Documents

[← Smart Home & CCTV Services](07-smart-home-cctv-services.md) · [Contents](../README.md#docs) · [Networking & Remote Access →](09-networking-and-remote-access.md)

In this chapter, we will take a closer look at Immich and Paperless.

## Immich

Immich is basically a photo library with some cool machine-learning features on top. In practice, both the UI and the way it works really resemble Google Photos. There is a mobile app and, of course, a web UI: when you upload a photo through one of them, it shows up in the other. And that is pretty much it from the user's side.

*(image: Immich web UI)*

Under the hood, Immich runs four containers:
* **Immich** - the app itself.
* **Immich ML** - runs the machine-learning models, for example for face recognition or OCR (reading text in photos).
* **Postgres** - its database.
* **Valkey** - a drop-in alternative to Redis. It mostly handles the job queues.

For these containers I decided on two networks. The first one connects Immich with Postgres and Valkey (basically its backend), and it has no internet access. The second one connects Immich with the ML container, and this one *does* have internet access. You might think the ML container belongs in the backend, and you would be right. The only problem is that it needs the internet to download its models. That only happens the first time, or after you change the model settings, so in theory it could be moved to the backend afterwards. To be honest, I haven't tested that. I'm fine with this level of isolation for now.

```mermaid
flowchart LR
    caddy{{"Caddy"}}:::edge
    imm["Immich :2283"]:::open
    iml["Immich ML :3003<br/>iGPU, OpenVINO"]:::open
    ipg["Postgres"]:::locked
    ird["Valkey"]:::locked
    hf(("Hugging Face")):::ext

    caddy -- "Authelia bypass:<br/>LAN + Tailscale only" --> imm
    imm -- "immich" --> iml
    imm -- "immich-backend" --> ipg
    imm -- "immich-backend" --> ird
    iml -. "models: first use<br/>or a model change" .-> hf

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef open fill:#ffe3e3,stroke:#c92a2a,color:#5c1010
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy + Authelia · 🟩 no route out · 🟥 can reach the internet · ⬜ outside Nova

Like every other service, Immich is reachable through the Caddy reverse proxy, which joins its network. Caddy has a route for its own subdomain, and Pi-hole has the matching DNS entry. Authelia is in the path too, but it bypasses Immich, because the mobile app probably wouldn't handle a login page (I haven't tested that either, of course). Authelia only checks where the request comes from: it lets it through from the local network and Tailscale, and nowhere else.

I know Immich supports OIDC too, but I decided not to use it in my setup for now. It would probably save me one password, though.

The machine-learning container really wants some kind of GPU. In my case, it runs on the iGPU through OpenVINO, and video transcoding uses Quick Sync. Both work really well.

The whole Immich library sits on its own LVM volume. Just remember that its size is managed by Ansible too, so if you ever need more space, that's where you change it (and keep in mind it can only grow, never shrink). The folder has its own permanent SELinux label, so the container doesn't need to relabel every single file on each start.

### Backups

Now let's talk about backups. Immich dumps its own Postgres database every night (the exact time is in the [night schedule](night-schedule.md)). A bit later, the backup script picks up that dump together with the library, packs everything into the restic repository and syncs it to B2. Because the database dump is made by Immich itself, the backup script doesn't even need to stop it. For Immich, the backup is pretty much invisible.

### Problems I had

After the setup, test that the ML features actually work, for example by searching for some text that appears in one of your photos. In my case, the ML container took a bit longer to download its models (my internet isn't that fast sometimes), and when it finally finished, the jobs that were waiting for it never ran. So none of the ML features worked at all. I had to go into the settings and start those jobs again by hand. After that, everything worked fine.

### Not automated

One thing Ansible doesn't set up: Immich's database dump itself. Its schedule and how many dumps to keep live in Immich's own settings (Administration → Settings → Backup), so after a fresh install, turn it on again. Otherwise the backup only gets the photos, not the database. The same goes for the hardware acceleration settings (Quick Sync for video) and the first account, which becomes the admin.

## Paperless-ngx

Paperless is focused on storing files too. Not photos this time, but documents. It has its own web UI, of course. On my phone I use it as a PWA: open it in the browser and choose "Install as app".

*(image: Paperless dashboard)*

Paperless runs OCR on every document, so later you can search them by the text that's on them. To make that work for my language, the Paperless image is built locally during the deploy, with the OCR language packs included. Normally the official image downloads extra languages every time it starts, but Paperless here has no internet access, so they have to be in the image already. If you want different languages, change `paperless_ocr_extra_languages` in the role's `defaults/main.yml` (check the Paperless docs for the exact language codes).

Paperless runs three containers:
* **Paperless** - the app itself.
* **Postgres** - its database.
* **Valkey** - caching.

There is one network for Paperless itself, so Caddy can join it. This network has exactly one route out: to the host bus, which gives Paperless access to Authelia for its OIDC login. The second network is its backend, with Paperless, Postgres and Valkey again. This one has no internet access at all.

For authentication, Paperless only accepts clients from the local network and Tailscale, and it actually uses OIDC. With the current settings, you skip the whole Paperless login and depend entirely on Authelia, to the point that Paperless creates accounts automatically, with permissions based on the user's group in Authelia.

### The scanner bridge

There is one more container that works with Paperless, and this one is my own idea. It runs a single script (the [scanner bridge](../ansible/roles/paperless/files/paperless_scanner.py)) on a plain Python image. Its job is to ask the scanner regularly, over eSCL, whether there is anything in its document feeder. If there is, and nothing else happens for a few seconds, it starts the scan, collects the scanned pages and drops them into Paperless' consume folder, which the two containers share. If you put several documents into the feeder at once, they come out as one PDF. Paperless picks the file up right away, and it shows up in the web UI.

The bridge has its own network, which can reach the printer's IP and nothing else. It also has a very small memory limit (128 MB, which to be honest is already pretty generous).

```mermaid
flowchart LR
    caddy{{"Caddy"}}:::edge
    pap["Paperless :8000"]:::pinned
    ppg["Postgres"]:::locked
    prd["Valkey"]:::locked
    psc["scanner bridge"]:::pinned
    scanner["printer/scanner"]:::ext
    consume[("consume folder<br/>shared")]:::host

    caddy --> pap
    pap -- "paperless-backend" --> ppg
    pap -- "paperless-backend" --> prd
    psc -- "eSCL over HTTPS<br/>its only route" --> scanner
    psc -- "writes PDFs" --> consume
    consume -- "picked up" --> pap
    pap -. "OIDC login, via the host bus:<br/>its only route" .-> caddy

    classDef edge fill:#dbe4ff,stroke:#364fc7,color:#1b2a6b
    classDef locked fill:#d3f9d8,stroke:#2b8a3e,color:#14401f
    classDef pinned fill:#fff3bf,stroke:#e67700,color:#5c3c00
    classDef host fill:#f1f3f5,stroke:#495057,color:#212529,stroke-width:2px
    classDef ext fill:#f1f3f5,stroke:#868e96,color:#212529,stroke-dasharray:4 3
```

🟦 Caddy + Authelia · 🟩 no route out · 🟨 only named addresses · ⬜ Nova (solid) and everything outside it (dashed)

This whole setup makes a really nice workflow for scanning large amounts of documents. Just turn on the scanner, put the documents in, wait a bit, and everything happens on its own. Paperless also understands separator sheets with a barcode ([PATCH T](https://docs.paperless-ngx.com/advanced_usage/#barcodes)), which split a scan into separate documents automatically. For example, put two documents in at the same time with a barcode sheet between them, and Paperless will show two separate documents instead of one.

Double-sided scanning is enabled too (`PAPERLESS_CONSUMER_ENABLE_COLLATE_DOUBLE_SIDED`): scan all the front pages first, then all the back pages, and Paperless should merge them into one document in the right order. I haven't tested it yet, though.

### Problems I had

First, have a look at the scanner bridge's memory in Grafana. It should be fine, and even if it isn't, it can't go past 128 MB. Why do I mention it? Because at first I thought the bridge was leaking memory. It turned out it was just allocating and caching memory over and over, and the reason was simply its healthcheck, which started `python3` every time. So it wasn't a real problem, but it looked bad on the Grafana dashboards. I switched the healthcheck to a plain `sh` command, and memory usage has been stable since.

One thing is still left for the future: using the scanner for anything other than scanning into Paperless, like copying with the document feeder. The bridge waits a few seconds before it starts, and if you start a copy on the printer's panel within that time, it leaves that stack alone. But there is no proper way to pause it yet, and that would probably be nice to have.

### Backups

The backup is simple: Paperless and its Postgres are stopped, their folders are copied into the restic repository, and both are started again. The backup script then syncs everything to B2 (Valkey is only a cache, so it isn't backed up). I know there are tools like Paperless' document exporter and importer, but for now I think they would only complicate the setup. A few seconds of Paperless downtime every night isn't much of a problem either.

### Not automated

Everything you build up inside Paperless (tags, correspondents, document types, saved views) lives in its database, not in Ansible. It's backed up with everything else, but a fresh install starts empty.

---

[← Smart Home & CCTV Services](07-smart-home-cctv-services.md) · [Contents](../README.md#docs) · [Networking & Remote Access →](09-networking-and-remote-access.md)

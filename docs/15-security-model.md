# Security Model

[← Testing & CI](14-testing-and-ci.md) · [Contents](../README.md#docs) · [Virtual Machines →](16-virtual-machines.md)

With more and more attacks on every kind of infrastructure, security is probably the most important topic today.

The main thing that protects Nova is that it's **not exposed to the internet**. That alone removes a lot of risks. It's a little inconvenient, because outside my home I need to turn on Tailscale first. But if you don't want to become the full-time sysadmin of your own server, I think it's the best decision you can make. It's also why updates can follow a calm routine and don't have to be installed the same day.

So what can still go wrong?

* **A compromised install (supply chain attack):** a bad release of something I install myself. This is probably the most likely way to harm the server.
* **Stolen secrets:** a password, a key or a token.
* **A stolen device:** my laptop, a phone or the server itself.

You can never protect a server fully and be sure that nothing happens. Security is made of layers: each one makes an attack less likely, or makes the damage smaller if it does happen. Here is how those layers look on Nova.

## The front door

Most services on Nova have a web UI, and none of them is reachable directly. Every request goes to Caddy first, and Caddy asks Authelia whether to let it through. Authelia holds all the access rules: who can open what, from which network, and whether a second factor is needed. So Caddy + Authelia is the front door ([chapter 06](06-security-services.md)).

Some apps keep their own login: Vaultwarden, Home Assistant and Immich, mainly because their mobile apps can't go through Authelia's login page. Authelia only checks that the request comes from the home network or Tailscale, and the app does the rest.

Only two things don't go through Caddy: DNS (Pi-hole) and Frigate's live video.

## Containers

Most services run in Podman containers. A container isn't a full VM, because it shares the kernel with the host. But from the app's perspective it has its own root, its own files and its own network. That's what every container gives you, and I added some hardening on top:

* **All containers are rootless.** If something escapes the container, it's a normal user on the host, not root.
* **SELinux is in enforcing mode.** Even after an escape, a process can only touch files labelled for its container.
* **Kernel capabilities are dropped.** Caddy and Pi-hole get back only the ones they need. Frigate is the exception: it doesn't want to work that way.
* **Every container has a memory limit,** so one that goes wild can't take all the memory from the host.
* **About half of them are read-only.** They can write only to their volumes and to temporary folders.

In short, containers isolate the apps from the host.

## Networks between services

Services need to talk to each other, and Podman networks decide who can talk to whom. They are designed to connect as little as possible. All the connections are in [chapter 04](04-podman.md#the-networks). Two examples of how that works in practice:

* **MQTT accounts** are limited to what they need. Frigate and Zigbee2MQTT share the broker, but a compromised Frigate can only use its own topics, so it can't switch my Zigbee devices.
* **Prometheus** isn't connected to the services it watches. It reads their metrics through Caddy, one fixed path for each.

Even more important is access to the internet, because that's how a compromised container could send my data somewhere. Some apps really need it, so this can't be fixed everywhere. For those that don't, like Paperless, Frigate or the databases, it's blocked: such an app has no direct way to send anything out.

## The host

* **Firewall zones.** The home network, the cameras, Tailscale and the VMs each have their own zone, with only the ports they need ([chapter 09](09-networking-and-remote-access.md)).
* **SSH only with keys.** Passwords and root login are off, only my user can log in, and only from the home network.
* **fail2ban** reads the logs and blocks addresses that keep failing to log in. It watches SSH and Vaultwarden.
* **Few extra packages.** Most of them come with the OS. I added only a few and removed the ones I don't need.
* **Kernel settings.** A process can't look into the memory of other processes that it didn't start, the running kernel can't be swapped for another one, kernel addresses are hidden, and the kernel's BPF compiler is hardened.

## Software

* **System packages** come from Fedora's own repositories. Only Alloy and Tailscale come from their official ones. Their signatures are checked, and each of those repositories may only deliver that one package.
* **Containers and tools** are updated through Renovate's pull requests, with a delay. Usually it's 21 days, and 60 for Ansible and the other tools on my Mac, which should filter out most broken or malicious releases. Patches for the front door (Caddy, Authelia, Vaultwarden) wait only 7 to 14 days, because there a fix matters more ([chapter 12](12-updates-and-maintenance.md)).
* **Ansible collections** come straight from their source repos, pinned to a commit, so nobody can swap the code behind a version.
* **Downloaded files**, like Zellij, have their checksum written in the repo. Ansible refuses a file that doesn't match, and CI complains if a version changes without its checksum.

## Secrets

Secrets live in Ansible Vault, an encrypted file with variables ([chapter 03](03-ansible.md)). Its password comes from the Mac's Keychain through a small script, or from a `.vault_pass` file that never goes into git. CI also checks that no secret gets committed in plain text, and GitHub scans every push for known kinds of tokens.

## Devices

Everything above helps less if someone has my unlocked laptop. What limits the damage:

* A new device on Tailscale has to be approved by hand, and a stolen one can be removed from any browser.
* The admin pages need a second factor, not only a password.
* Over Tailscale a device can only reach the front door, DNS and the camera video, not SSH.

## Virtual machines

My environments for developing and testing apps are virtual machines ([chapter 16](16-virtual-machines.md)). They have their own kernel and their own network. They can reach the internet, each other and Nova's DNS, but not Nova's services or the home network. If a package I try out there is bad, I delete the VM and create it again.

## Backups

If all of this fails, the backups decide how bad it is. They have their own page ([chapter 11](11-backups-and-restore.md)), but two things matter here:

* **An attacker can't wipe the copy in B2.** The key that Nova uses has no permission to delete anything for good. Deleted and overwritten files stay there for 30 days, so I have that long to notice.
* **All backups are encrypted,** so a stolen copy is useless without the password.

## Noticing

Nova has a lot of alerts that could show that something is wrong ([chapter 10](10-monitoring.md)). For security, the most useful ones are:

* an SSH login that isn't my user with a key,
* `sudo` refused, or used by another account,
* SELinux blocking something.

## If something looks wrong

For a single container: stop it, restore its data from a backup made before the problem, go back to the previous version, and change every secret it had access to. For the whole server: reinstall it from this repo and restore the data.

## Future improvements

There are still things that could be better. None of them is critical, but they would be useful:

* A separate account for running the services. Today it's the same one I use to manage the server.
* Containers with internet access can also reach devices on the home network.
* Disk encryption and Secure Boot, at the next reinstall.
* Faster security updates. Monthly is comfortable, but fixes arrive later too.

---

[← Testing & CI](14-testing-and-ci.md) · [Contents](../README.md#docs) · [Virtual Machines →](16-virtual-machines.md)

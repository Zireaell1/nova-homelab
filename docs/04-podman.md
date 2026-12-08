# Podman

[← Ansible](03-ansible.md) · [Contents](../README.md#docs) · [Services Overview →](05-services-intro.md)

Before diving into the specific services, we need to talk about the engine that runs them. If you look through the repository, you won't find a single `docker-compose.yml` file. As mentioned in previous chapters, we don't use Docker. We use **Podman** - specifically, we run every container using **Podman Quadlets** natively integrated with `systemd`.

So why choose Podman over Docker? Let's be honest: Docker is definitely the easier setup. Almost every self-hosted service provides a handy `docker-compose` file in their documentation. It's basically copy, paste, run a single command, and it just works. Previous iterations of this server ran on Docker, and it was totally fine. However, I kept seeing Podman highly recommended online, and since I was building this new version on Fedora, I decided it was the perfect time to experiment.

What are the actual advantages of Podman?
1. **Daemonless & Rootless:** Unlike Docker, Podman doesn't require a background daemon running as root. Every service on this server runs securely under a standard, unprivileged user account.
2. **Native Systemd Integration:** This is the killer feature. Podman Quadlets allow you to define containers using standard `.container` files that the OS (`systemd`) understands natively.

*(Yes, you can configure Docker to run rootless or Podman to run rootful. But the general consensus is: if you want rootless, use Podman. If you want rootful, stick with Docker).*

### The Cons (The Struggles)

So, what are the downsides of Podman? Fighting to build those `.container` files is definitely the main one.

Because we are running them rootless and as systemd services, you often have to manually translate the official Docker Compose files into Quadlet syntax. Sometimes you even have to dig into a project's raw `Dockerfile` just to see what internal user it expects. You *will* fight with permissions, specifically hardware device access (**I hate you, Frigate** - it's running, but still not perfect!) and advanced networking quirks (**I hate you too, Pi-hole** - preserving original client IP addresses for DNS queries is a notoriously difficult task).

**How do rootless permissions actually work?**
A rootless container can never do more than the user running it. Inside, it gets its own range of user IDs, so two settings do most of the work here:
* `UserNS=keep-id` maps my user into the container, so the files it writes in its folders are mine on the host too.
* `GroupAdd=keep-groups` passes my user's extra groups through (like `render` for the GPU or `dialout` for the Zigbee dongle). That's how a container gets a hardware device: if my user can't use it, the container can't either.

On top of that, SELinux has to allow containers to use devices at all (the `container_use_devices` switch, set by the **podman_system** role).

---

### How the Ansible Roles Work

Going back to the repository structure, if you look inside any service role's `templates/` directory, you will usually find:
* `xyz.container.j2` - The systemd definition for the service.
* `xyz.env.j2` - Environment variables the service needs (if it has many).
* `xyz.secrets.env.j2` - Secret environment variables, written with `0600` permissions.

*(They all have the `.j2` suffix because they are Jinja2 templates).*

The networks are not defined per role. All of them are listed in one place, `group_vars/all/podman.yml`, and the **podman_user** role turns each entry into a `.network` quadlet. A `.container` file joins the networks it needs with `Network=<name>.network` and reads its `.env` files with `EnvironmentFile=`.

When you run the Ansible playbook, it isn't magically executing `podman run` commands in the background. The shared **podman_service** role takes those Jinja2 templates, generates the final files, drops them directly into `~/.config/containers/systemd/`, and tells `systemd` to start (or restart) them.

**SELinux note:** the server runs SELinux in enforcing mode, so directories mounted into a container carry the `:Z` flag (`Volume=/path:/path:Z`, or the shared `:z` variant), which relabels them for container use. Without it, the container is denied access even though the file permissions look correct. The one exception is Frigate's recordings disk: relabelling terabytes of footage on every start would take forever, so it has no flag and the **podman_system** role labels it once with a permanent SELinux rule instead.

This means containers act exactly like native OS services. They auto-start on boot, perfectly respect dependency startup orders, and pump all of their logs directly into standard Linux `journalctl`.

---

[← Ansible](03-ansible.md) · [Contents](../README.md#docs) · [Services Overview →](05-services-intro.md)

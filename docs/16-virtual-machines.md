# Virtual Machines

[← Security Model](15-security-model.md) · [Contents](../README.md#docs)

In this chapter I'll talk about VMs. The idea was to have development environments that are easy to recreate, contain only the tools they need, and run fully away from my Mac.

Currently there are two:

| VM | What it's for |
|:--|:--|
| `dev-vm` | the main development machine: all the tools, terminal only |
| `console-vm` | a smaller VM to run and test the finished apps. It has a screen, but no desktop: an app simply takes the whole screen |

## The `vm_host` role

The [`vm_host`](../ansible/roles/vm_host) role builds the VMs, and only that: it doesn't install any tools in them. It sets up libvirt and QEMU, downloads the Debian 13 cloud image and creates every VM listed in [`host_vars/nova.yml`](../ansible/host_vars/nova.yml):

```yaml
- name: dev-vm
  mac: "52:54:00:77:00:10"
  ip: "10.77.0.10"
  vcpus: 4
  memory_mb: 8192
  disk_gb: 60
  vnc_port: 0      # 0 = no screen
  gpu: false       # true = the app can draw with Nova's iGPU
```

```bash
make nova_system t=vm_host
```

The role only creates VMs that are missing. If I change the memory of an existing one here, nothing happens until I delete and recreate it.

A new VM starts right away. After that, Ansible doesn't start or stop it anymore, and it doesn't start with Nova either. For that there is a small `vm` command on Nova:

```bash
vm                  # list the VMs, running or not
vm start dev        # start dev-vm and wait until SSH answers
vm stop dev         # shut it down cleanly
vm delete dev       # delete it with its whole disk
```

When Nova itself shuts down, running VMs get 60 seconds to shut down cleanly. After that Nova goes on without them.

## Network

The VMs have their own NAT network and their own firewall zone. They can reach:

* each other,
* Nova's DNS (Pi-hole),
* the internet.

Everything else is blocked, so they can't reach Nova's other services, the home network or Tailscale devices.

## Logging in

I connect to the VMs over SSH, with Nova as a jump host. A new VM gets the same public keys that Nova accepts, so if I can log in to Nova, I can log in to the VMs. On the Mac it needs one block per VM in the SSH config:

```text
Host dev-vm
    HostName 10.77.0.10
    ProxyJump nova
    ForwardAgent no
```

Then it's just `ssh dev-vm`. The first connection asks if I trust the VM's fingerprint. For a VM that I just created on my own server, the answer is *yes*.

A recreated VM has a new fingerprint, so SSH will warn that it has changed and refuse to connect. That's expected. `vm delete` prints the two `ssh-keygen -R` commands that make the Mac forget the old one. If this warning shows up **without** recreating the VM, something is wrong.

`console-vm` also has a screen, available over VNC. It only listens on Nova itself, so it needs an SSH tunnel first:

```bash
ssh -N -L 5901:127.0.0.1:5901 nova     # keep it open
open vnc://localhost:5901              # in a second terminal, on the Mac
```

It asks for a password, which comes from the vault (`vault_vm_vnc_password`).

## Tools

The [`dev_environment`](../ansible/roles/dev_environment) role installs the tools inside the VMs, like Git or Rust. Each set is one file in [`tasks/tools/`](../ansible/roles/dev_environment/tasks/tools), and each VM picks its sets in its own file, for example [`host_vars/dev-vm.yml`](../ansible/host_vars/dev-vm.yml).

---

[← Security Model](15-security-model.md) · [Contents](../README.md#docs)

# Quadlet template

The starting point for a new service's `<name>.container.j2`. Every quadlet in the repo follows this layout; CI checks the `[Service]` part (backoff on restarts, `TimeoutStopSec` = `StopTimeout` + 10). Delete the lines a service doesn't need.

```ini
[Unit]
Description=
Documentation=

RequiresMountsFor={{ stacks_path }}/<name>

[Container]
# --- Image / Exec ---
Image={{ <name>_image }}:{{ <name>_version }}
ContainerName=<name>
StopTimeout=20

Notify=healthy

# --- Identity / Namespaces ---
User=1000:1000
UserNS=keep-id:uid=1000,gid=1000

# --- Security / Capabilities ---
DropCapability=all
NoNewPrivileges=true
ReadOnly=true
DNS=none

# --- Resource Limits ---
Memory={{ <name>_memory_limit }}

# --- Devices ---

# --- Storage ---
Volume={{ stacks_path }}/<name>/data:/data:Z

# --- Networking ---
Network=<name>.network

# --- Configuration / Env ---
Timezone={{ timezone }}

Environment=TZ={{ timezone }}

EnvironmentFile={{ stacks_path }}/<name>/<name>.env

HealthCmd=
HealthInterval=60s
HealthTimeout=10s
HealthRetries=3
HealthStartPeriod=60s

HealthStartupCmd=
HealthStartupInterval=5s
HealthStartupTimeout=5s
HealthStartupSuccess=1

[Service]
Restart=always
RestartSec=10
RestartSteps=5
RestartMaxDelaySec=5min
TimeoutStartSec=900
TimeoutStopSec=30

[Install]
WantedBy=default.target
```

A few lines that aren't obvious:

* `User=` and `UserNS=` take the same ID, the one the image runs as. If it only runs as root: `UserNS=keep-id:uid=0,gid=0` and no `User=`.
* `Notify=healthy` is for a service that others wait for, like a database. The `HealthStartup*` lines go with it (`HealthStartupCmd=` is the same command as `HealthCmd=`), so it's ready in seconds and not after the first 60.
* `DNS=none` is only for a container that never looks up a name: with it, it can't find other containers by name either.
* `ReadOnly=true` leaves `/tmp`, `/run` and the volumes writable. If the app writes anywhere else, give it a `Tmpfs=` there.

What else a new service needs (its network, subdomain, backup paths, Caddy route and Authelia rule) is in [chapter 05](05-services-intro.md).

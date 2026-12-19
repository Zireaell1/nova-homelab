import re

from _common import GROUP_VARS, ROLES, load, read

TITLE = (
    "Every quadlet Network= names a declared network, every network is used, ids are valid,"
    " each front door's own service sits at .3"
)

BUILTIN = {"pasta", "slirp4netns", "host", "none", "private", "bridge"}
NETWORK_LINE = re.compile(r"^\s*Network\s*=\s*([^\s:]+)(?::(.*\S))?", re.MULTILINE)
IP_OPTION = re.compile(r"(?:^|,)ip=([^,]+)")


def check() -> list[str]:
    networks = load(GROUP_VARS / "all" / "podman.yml").get("podman_networks") or []
    bad = []

    seen: dict[int, str] = {}
    for n in networks:
        name, net_id = n.get("name", "?"), n.get("id")
        if (
            not isinstance(net_id, int)
            or isinstance(net_id, bool)
            or not 2 <= net_id <= 254
        ):
            bad.append(
                f"podman_networks: '{name}' needs an integer id in 2..254 (got {net_id!r})"
            )
            continue
        if net_id in seen:
            bad.append(
                f"podman_networks: '{name}' and '{seen[net_id]}' share id {net_id}"
            )
        seen[net_id] = name

    bridges: dict[str, str] = {}
    for n in networks:
        name = n.get("name", "?")
        bridge = n.get("ifname") or f"pn-{name}"
        if len(bridge) > 15:
            bad.append(
                f"podman_networks: '{name}' bridge '{bridge}' is over 15 characters; set a shorter ifname:"
            )
        if bridge in bridges:
            bad.append(
                f"podman_networks: '{name}' and '{bridges[bridge]}' share bridge name '{bridge}'"
            )
        bridges[bridge] = name

    declared = {n["name"] for n in networks}
    front_doors = {n["name"] for n in networks if n.get("caddy")}
    used: set[str] = set()
    pinned: set[str] = set()
    for f in sorted(ROLES.glob("*/templates/*.container.j2")):
        container = f.name.removesuffix(".container.j2")
        for ref, options in NETWORK_LINE.findall(read(f)):
            if ref in BUILTIN or ref.startswith("container:") or "{{" in ref:
                continue
            name = ref.removesuffix(".network")
            if not ref.endswith(".network"):
                bad.append(
                    f"{f}: Network={ref} is neither a built-in mode nor a .network quadlet"
                )
                continue
            used.add(name)
            if name not in declared:
                bad.append(f"{f}: Network={ref} is not in podman_networks")

            ip = IP_OPTION.search(options or "")
            own = name in front_doors and container == name
            expected = "{{ podman_service_ips['" + name + "'] }}"
            if own and (not ip or ip.group(1) != expected):
                bad.append(
                    f"{f}: Network={ref} needs :ip={expected} (the service's .3)"
                )
            elif ip and not own:
                bad.append(
                    f"{f}: Network={ref} sets ip={ip.group(1)}; only the container named "
                    f"like a front door has a fixed address there"
                )
            if own:
                pinned.add(name)
    for name in sorted(front_doors - pinned):
        bad.append(
            f"podman_networks: front door '{name}' has no {name}.container.j2 joining it at .3"
        )
    for name in sorted(declared - used):
        bad.append(f"podman_networks: '{name}' is declared but no quadlet joins it")
    return bad

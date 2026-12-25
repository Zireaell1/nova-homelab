from _common import ROLES, load, walk

TITLE = "Every template and file a role deploys exists in that role"

# module -> the folder its relative src: is looked up in
SOURCES = {
    "ansible.builtin.template": "templates",
    "ansible.builtin.copy": "files",
}


def expand(src: str, task: dict) -> list[str]:
    """The names behind `{{ item }}` and `{{ item.src }}` when the loop is written out."""
    loop = task.get("loop")
    if "{{ item" not in src or not isinstance(loop, list):
        return [src]
    out = []
    for it in loop:
        name = src.replace("{{ item }}", str(it))
        if isinstance(it, dict):
            name = src.replace("{{ item.src }}", str(it.get("src")))
        out.append(name)
    return out


def podman_service_sources(task: dict) -> list[str]:
    v = task.get("vars") or {}
    named = [
        *(v.get("podman_service_quadlets") or []),
        *(v.get("podman_service_units") or []),
    ]
    return [
        e["src"]
        for e in (v.get("podman_service_templates") or [])
        if isinstance(e, dict) and "src" in e
    ] + [f"{n}.j2" for n in named]


def check() -> list[str]:
    bad = []
    for f in sorted(ROLES.glob("*/tasks/**/*.yml")):
        role = ROLES / f.parts[2]
        for t in walk(load(f)):
            wanted = [("templates", s) for s in podman_service_sources(t)]
            for module, folder in SOURCES.items():
                args = t.get(module)
                if isinstance(args, dict) and args.get("src"):
                    wanted += [(folder, s) for s in expand(str(args["src"]), t)]
            bad += [
                f"{f}: {folder}/{s} does not exist"
                for folder, s in wanted
                if "{{" not in s and not (role / folder / s).exists()
            ]
    return bad

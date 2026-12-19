import re

from _common import GROUP_VARS, ROLES, load

TITLE = (
    "Themed roles take every colour from theme.yml, and every theme.* they use exists"
)

THEMED_ROLES = ["caddy", "dotfiles", "homepage", "system_base"]
HEX = re.compile(r"#[0-9a-fA-F]{6}\b")
COLOUR = re.compile(r"^#[0-9a-f]{6}$")
REFERENCE = re.compile(r"(?<![\w/])theme((?:\.(?!yml\b)[a-z_]+)+)")
THEME_FILE = GROUP_VARS / "all" / "theme.yml"


def leaves(node: dict, prefix: str = "") -> dict[str, object]:
    out: dict[str, object] = {}
    for key, value in node.items():
        name = f"{prefix}.{key}"
        if isinstance(value, dict):
            out |= leaves(value, name)
        else:
            out[name] = value
    return out


def check() -> list[str]:
    theme = (load(THEME_FILE) or {}).get("theme") or {}
    if not theme:
        return [f"{THEME_FILE}: no theme: mapping"]
    colours = leaves(theme)
    bad = [
        f"{THEME_FILE}: theme{name} is {value!r}, not a lowercase #rrggbb colour"
        for name, value in colours.items()
        if not (isinstance(value, str) and COLOUR.match(value))
    ]
    for role in THEMED_ROLES:
        for f in sorted((ROLES / role).rglob("*")):
            if not f.is_file() or "/icons/" in f.as_posix():
                continue
            for n, line in enumerate(
                f.read_text(encoding="utf-8", errors="replace").splitlines(), 1
            ):
                for m in HEX.finditer(line):
                    bad.append(
                        f"{f}:{n}: {m.group(0)} written in; "
                        "use a theme.* colour from group_vars/all/theme.yml"
                    )
    for f in sorted(GROUP_VARS.parent.rglob("*")):
        if not f.is_file() or f.suffix not in {".j2", ".yml"}:
            continue
        for n, line in enumerate(
            f.read_text(encoding="utf-8", errors="replace").splitlines(), 1
        ):
            for m in REFERENCE.finditer(line):
                if m.group(1) not in colours:
                    bad.append(f"{f}:{n}: theme{m.group(1)} is not in theme.yml")
    return bad

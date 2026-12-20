import os
import sys
from collections.abc import Iterator
from pathlib import Path
from typing import Any

import yaml

GHA = os.environ.get("GITHUB_ACTIONS") == "true"

ROOT = Path(__file__).resolve().parents[2]
ROLES = Path("ansible/roles")
GROUP_VARS = Path("ansible/group_vars")
HOST_VARS = Path("ansible/host_vars")


def load(path: Path) -> Any:
    return yaml.safe_load(path.read_text(encoding="utf-8"))


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def skipped(what: str) -> None:
    """A check that could not run (registry or GitHub unreachable): passes, but visibly.

    In GitHub Actions a warning annotation, so the run and the PR show it."""
    if GHA:
        print(f"::warning title=Not checked::{what}")
    else:
        print(f"       (skipped {what})", file=sys.stderr)


def role_vars(role: Path) -> dict:
    out: dict = {}
    for f in [*sorted(role.glob("defaults/*.yml")), role / "vars" / "main.yml"]:
        data = load(f) if f.exists() else None
        if isinstance(data, dict):
            out |= data
    return out


def inventory_vars_files() -> list[Path]:
    return sorted(GROUP_VARS.rglob("*.yml")) + sorted(HOST_VARS.glob("*.yml"))


def walk(tasks: Any) -> Iterator[dict]:
    for t in tasks or []:
        if not isinstance(t, dict):
            continue
        yield t
        for key in ("block", "rescue", "always"):
            yield from walk(t.get(key))


def as_list(value: Any) -> list:
    if value is None:
        return []
    return [value] if isinstance(value, str) else list(value)

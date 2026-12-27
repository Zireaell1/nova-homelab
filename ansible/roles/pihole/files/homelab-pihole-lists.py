#!/usr/bin/env python3
"""Export when Pi-hole last rebuilt its block lists, and which lists it could not download.

Usage: homelab-pihole-lists.py <gravity.db> <textfile dir>
Reads the database only.
"""

import os
import sqlite3
import sys
from pathlib import Path

HEADER = "# Written by homelab-pihole-lists.service (user unit): ~/.local/bin/homelab-pihole-lists.py, Ansible role pihole\n"
# gravity.sh: 1 = updated, 2 = unchanged, 3 = download failed (old copy used), 4 = failed, no copy
FAILED = (3, 4)


def read(db: Path) -> tuple[int, int, list[tuple[str, int, int]]]:
    con = sqlite3.connect(f"{db.absolute().as_uri()}?mode=ro", uri=True, timeout=30)
    try:
        info = dict(
            con.execute(
                "SELECT property, value FROM info WHERE property IN ('updated', 'gravity_count')"
            )
        )
        lists = con.execute(
            "SELECT address, status, number FROM adlist WHERE enabled = 1 ORDER BY id"
        ).fetchall()
    finally:
        con.close()
    if "updated" not in info:
        raise ValueError("the lists were never built (no 'updated' in the info table)")
    return int(info["updated"]), int(info.get("gravity_count", 0)), lists


def label(value: str) -> str:
    return value.replace("\\", r"\\").replace('"', r"\"").replace("\n", r"\n")


def render(updated: int, domains: int, lists: list[tuple[str, int, int]]) -> str:
    out = [
        "# HELP homelab_pihole_lists_updated_timestamp_seconds Unix time of the last complete rebuild of the block lists",
        "# TYPE homelab_pihole_lists_updated_timestamp_seconds gauge",
        f"homelab_pihole_lists_updated_timestamp_seconds {updated}",
        "# HELP homelab_pihole_domains Domains and patterns on all block lists together, each counted once",
        "# TYPE homelab_pihole_domains gauge",
        f"homelab_pihole_domains {domains}",
        "# HELP homelab_pihole_list_failed Whether the last download of this list failed (1) or not (0)",
        "# TYPE homelab_pihole_list_failed gauge",
        *(
            f'homelab_pihole_list_failed{{list="{label(a)}"}} {int(s in FAILED)}'
            for a, s, _ in lists
        ),
        "# HELP homelab_pihole_list_domains Entries in this list",
        "# TYPE homelab_pihole_list_domains gauge",
        *(f'homelab_pihole_list_domains{{list="{label(a)}"}} {n}' for a, _, n in lists),
    ]
    return "\n".join(out) + "\n"


def main() -> int:
    db, prom_dir = Path(sys.argv[1]), Path(sys.argv[2])
    body, ok = "", 0
    try:
        body, ok = render(*read(db)), 1
    except (sqlite3.Error, ValueError) as e:
        print(f"[ERROR] {db}: {e}", file=sys.stderr)
    tmp = prom_dir / f".homelab_pihole_lists.prom.{os.getpid()}"
    tmp.write_text(
        HEADER
        + body
        + "# HELP homelab_pihole_lists_collector_success Whether the list database could be read (1) or not (0)\n"
        "# TYPE homelab_pihole_lists_collector_success gauge\n"
        f"homelab_pihole_lists_collector_success {ok}\n"
    )
    tmp.chmod(0o644)
    tmp.replace(prom_dir / "homelab_pihole_lists.prom")
    return 0


if __name__ == "__main__":
    sys.exit(main())

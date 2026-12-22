import re

from _common import ROLES, read

TITLE = "Every .prom writer starts its file with '# Written by <unit>', and that unit exists"

# Prints the metrics to stdout only; homelab-smartmon-daemon.sh writes the file and its header.
STDOUT_ONLY = {"homelab-smartmon.sh"}
UNIT = re.compile(r"[\w@.-]+\.(?:service|timer)\b")
HEADER = re.compile(r"# Written by (\S+\.(?:service|timer)) \((?:system|user) unit\): ")


def check() -> list[str]:
    sources = [
        f
        for f in [*ROLES.glob("*/templates/**/*"), *ROLES.glob("*/files/**/*")]
        if f.is_file()
    ]
    # a header may name the source file or the name a task installs it under
    units = {f.name.removesuffix(".j2") for f in sources} | {
        u for f in ROLES.glob("*/tasks/**/*.yml") for u in UNIT.findall(read(f))
    }
    bad = []
    for f in sorted(sources):
        if f.name in STDOUT_ONLY:
            continue
        try:
            body = read(f)
        except UnicodeDecodeError:
            continue
        if "# HELP " not in body:
            continue
        found = HEADER.findall(body)
        if not found:
            bad.append(
                f"{f}: writes metrics but no '# Written by <unit> (... unit): ' line"
            )
        bad += [
            f"{f}: header names {u}, which no role deploys"
            for u in found
            if u not in units
        ]
    return bad

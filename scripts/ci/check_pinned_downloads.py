import hashlib
import re
import urllib.error
import urllib.request

from _common import ROLES, read, role_vars, skipped

TITLE = "Pinned downloads match their sha256 (prints the right one when a pin moved)"

# (role, the get_url url with {var} placeholders, the sha256 variable, what tasks/main.yml must
# fetch). A sha256 variable that is a dict is per architecture: {arch} in the url is each key.
PINS = [
    (
        "grafana",
        "https://raw.githubusercontent.com/rfmoz/grafana-dashboards/"
        "{grafana_node_exporter_full_commit}/prometheus/node-exporter-full.json",
        "grafana_node_exporter_full_sha256",
        None,
    ),
    (
        "homeassistant",
        "https://github.com/home-assistant/android/releases/download/"
        "{homeassistant_android_version}/app-minimal-release.apk",
        "homeassistant_android_sha256",
        None,
    ),
    (
        "shell",
        "https://github.com/zellij-org/zellij/releases/download/"
        "v{shell_zellij_version}/zellij-no-web-{arch}-unknown-linux-musl.tar.gz",
        "shell_zellij_sha256",
        "{{ shell_zellij_link }}",
    ),
]
PLACEHOLDER = re.compile(r"\{(\w+)\}")


def fill(template: str, values: dict) -> str:
    return PLACEHOLDER.sub(lambda m: str(values[m.group(1)]), template)


def check() -> list[str]:
    bad = []
    for role, template, sha_var, fetched in PINS:
        jinja = fetched or PLACEHOLDER.sub(
            lambda m: "{{ " + m.group(1) + " }}", template
        )
        if jinja not in read(ROLES / role / "tasks" / "main.yml"):
            bad.append(f"{role}: tasks/main.yml no longer fetches {jinja}; update PINS")
            continue
        values = role_vars(ROLES / role)
        pinned = values[sha_var]
        per_arch = pinned if isinstance(pinned, dict) else {None: pinned}
        for arch, sha in per_arch.items():
            name = f"{sha_var}[{arch}]" if arch else sha_var
            url = fill(template, values | {"arch": arch})
            try:
                with urllib.request.urlopen(url, timeout=60) as r:
                    digest = hashlib.sha256(r.read()).hexdigest()
            except (urllib.error.URLError, TimeoutError) as e:
                skipped(f"{url}: {e}")
                continue
            if digest != sha:
                bad.append(
                    f"{role}: {name} is {sha}, but {url} hashes to {digest}: "
                    f"put that in roles/{role}/defaults/main.yml"
                )
    return bad

import json
import re
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Iterator
from pathlib import Path

import jinja2

from _common import ROLES, read, role_vars, skipped

TITLE = "Every image a Containerfile builds FROM, and every ghcr.io image, exists in its registry"

# ghcr.io versions come from GitHub releases, and a release can come without its image.
REFS = {
    "Containerfile*.j2": re.compile(r"^FROM\s+(\S+)", re.MULTILINE),
    "*.container.j2": re.compile(r"^Image=(ghcr\.io/\S+)", re.MULTILINE),
}
IMAGE_LINE = re.compile(r"^(?:FROM\s|Image=).*$", re.MULTILINE)
CHALLENGE = re.compile(r'(\w+)="([^"]*)"')
ACCEPT = ", ".join(
    [
        "application/vnd.oci.image.index.v1+json",
        "application/vnd.oci.image.manifest.v1+json",
        "application/vnd.docker.distribution.manifest.list.v2+json",
        "application/vnd.docker.distribution.manifest.v2+json",
    ]
)


def split(ref: str) -> tuple[str, str, str]:
    name, at, tag = ref.partition("@")
    if at:
        name = name.rpartition(":")[0]
    else:
        name, _, tag = ref.rpartition(":")
    host, _, repo = name.partition("/")
    if host == "docker.io":
        host = "registry-1.docker.io"
        if "/" not in repo:
            repo = f"library/{repo}"
    return host, repo, tag


def head(url: str, token: str | None = None) -> int:
    req = urllib.request.Request(url, method="HEAD", headers={"Accept": ACCEPT})
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status
    except urllib.error.HTTPError as e:
        if e.code == 401 and token is None:
            raise
        return e.code


def status(ref: str) -> int:
    host, repo, tag = split(ref)
    url = f"https://{host}/v2/{repo}/manifests/{tag}"
    try:
        return head(url)
    except urllib.error.HTTPError as e:
        params = dict(CHALLENGE.findall(e.headers.get("WWW-Authenticate", "")))
        query = urllib.parse.urlencode(
            {k: v for k, v in params.items() if k in ("service", "scope")}
        )
        with urllib.request.urlopen(f"{params['realm']}?{query}", timeout=20) as r:
            body = json.load(r)
        return head(url, body.get("token") or body.get("access_token"))


def image_refs() -> Iterator[tuple[Path, str]]:
    env = jinja2.Environment(undefined=jinja2.StrictUndefined)
    for pattern, ref in REFS.items():
        for path in sorted(ROLES.glob(f"*/templates/{pattern}")):
            lines = "\n".join(IMAGE_LINE.findall(read(path)))
            text = env.from_string(lines).render(**role_vars(path.parents[1]))
            for found in dict.fromkeys(ref.findall(text)):
                yield path, found


def check() -> list[str]:
    bad = []
    try:
        refs = list(image_refs())
    except jinja2.UndefinedError as e:
        return [f"cannot render the image lines from the role defaults ({e})"]
    for path, ref in refs:
        try:
            code = status(ref)
        except (urllib.error.URLError, TimeoutError, KeyError, ValueError) as e:
            skipped(f"{ref}: {e}")
            continue
        # Only a 404 means "missing"; a rate limit (429) or an outage (5xx) skips.
        if code == 404:
            bad.append(f"{path}: {ref} does not exist (yet) in its registry")
        elif code != 200:
            skipped(f"{ref}: registry answered {code}")
    return bad

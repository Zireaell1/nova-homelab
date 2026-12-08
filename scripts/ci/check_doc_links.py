import re
from pathlib import Path

TITLE = "Docs: every relative link and image in the README and docs/ points to a file that exists, no empty links"

FILES = [Path("README.md"), *sorted(Path("docs").glob("*.md"))]
FENCE = re.compile(r"^\s*(```|~~~)")
# [text](target "title") and ![alt](target); <img src="target">
MD_LINK = re.compile(r"!?\[[^\]]*\]\(\s*([^)\s]*)[^)]*\)")
HTML_SRC = re.compile(r"""<(?:img|a)\b[^>]*\b(?:src|href)=["']([^"']*)["']""", re.I)
EXTERNAL = re.compile(r"^[a-z][a-z0-9+.-]*:", re.I)  # http:, https:, mailto: …


def targets(text: str):
    fenced = False
    for n, line in enumerate(text.splitlines(), 1):
        if FENCE.match(line):
            fenced = not fenced
            continue
        if fenced:
            continue
        prose = re.sub(r"`[^`]*`", "", line)  # inline code is not a link
        for m in [*MD_LINK.finditer(prose), *HTML_SRC.finditer(prose)]:
            yield n, m.group(1)


def check() -> list[str]:
    bad = []
    for f in FILES:
        if not f.exists():
            continue
        for n, target in targets(f.read_text(encoding="utf-8")):
            where = f"{f}:{n}"
            if not target:
                bad.append(
                    f"{where}: empty link (fill it or drop the link and keep the text)"
                )
                continue
            if EXTERNAL.match(target) or target.startswith("#"):
                continue
            path = target.split("#", 1)[0].split("?", 1)[0]
            if not (f.parent / path).exists():
                bad.append(f"{where}: {target} does not exist")
    return bad

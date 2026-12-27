"""Prepare the docs for the website (Zensical): a copy of docs/ with the README as the home page.

    make docs_serve      # from ansible/: this script, then zensical serve → http://localhost:8000
    make docs_build      # this script, then build/site, like the Docs site workflow

The Markdown in docs/ and the README stays the only source and keeps reading well on GitHub.
"""

import html
import re
import shutil
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "docs"
ASSETS = ROOT / "assets"
OUT = ROOT / "build" / "docs"
GITHUB = "https://github.com/Zireaell1/nova-homelab"
THEME = ROOT / "ansible" / "group_vars" / "all" / "theme.yml"
SWATCHES = re.compile(r"^<!-- swatches:.*?^<!-- /swatches -->\n", re.M | re.S)
BRANCH = "main"

# [text](target "title") and ![alt](target); src="target" in HTML
MD_LINK = re.compile(r"(!?\[[^\]]*\]\()(\s*)([^)\s]+)([^)]*\))")
HTML_SRC = re.compile(r"""(\b(?:src|href)=["'])([^"']+)(["'])""")
EXTERNAL = re.compile(r"^(?:[a-z][a-z0-9+.-]*:|#)", re.I)
NAV_LINE = re.compile(r"^\[.*\]\(\.\./README\.md#docs\).*$")
FENCE = re.compile(r"^\s*(```|~~~)")
LIST_ITEM = re.compile(r"^(?:\d+[.)]|[-*+]) ")
DETAILS = re.compile(r"^<details>")
GANTT_CSS = (
    ".taskText,text[class*=taskTextOutside][class*=doneText],[class*=taskTextOutside],"
    ".titleText,.sectionTitle,.tick text"
    "{fill:var(--md-default-fg-color)!important}"
    ".taskText,[class*=taskTextOutside],.sectionTitle,.titleText"
    "{font-size:17px!important}"
    ".tick text{font-size:14px!important}"
    ".taskText[class*=doneText]{fill:#1f2328!important}"
)
GANTT_CONFIG = f"---\nconfig:\n  gantt:\n    barHeight: 26\n    barGap: 8\n    fontSize: 17\n  themeCSS: '{GANTT_CSS}'\n---\n"
SHALLOW_ITEM = re.compile(r"^( {2,3})((?:\d+[.)]|[-*+]) .*)$", re.S)
# lines a list may follow directly: another item, indented text, a quote, a table, a heading
NO_GAP_NEEDED = re.compile(r"^(?:\d+[.)] |[-*+] |\s|>|\||#)")


def on_github(repo_path: str) -> str:
    """A repo-relative path as a GitHub URL: tree/ for folders, blob/ for files."""
    path, _, anchor = repo_path.partition("#")
    path = path.rstrip("/")
    kind = "tree" if (ROOT / path).is_dir() else "blob"
    return f"{GITHUB}/{kind}/{BRANCH}/{path}" + (f"#{anchor}" if anchor else "")


def map_target(target: str, from_readme: bool) -> str:
    if EXTERNAL.match(target):
        return target
    shared = target if from_readme else target.removeprefix("../")
    if shared.startswith("assets/") and (ROOT / shared).is_file():
        return shared
    if from_readme:
        docs_page = target.startswith("docs/")
        return target.removeprefix("docs/") if docs_page else on_github(target)
    if target.startswith("../"):
        rest = target.removeprefix("../")
        if rest.split("#", 1)[0] == "README.md":
            anchor = rest.partition("#")[2]
            return "index.md" + (f"#{anchor}" if anchor else "")
        return on_github(rest)
    return target


def rewrite_line(line: str, from_readme: bool) -> str:
    # A link that starts inside inline code is code, not a link: leave it as written.
    code = [m.span() for m in re.finditer(r"`[^`]*`", line)]

    def in_code(pos: int) -> bool:
        return any(a <= pos < b for a, b in code)

    def md(m: re.Match) -> str:
        if in_code(m.start()):
            return m.group(0)
        return (
            m.group(1) + m.group(2) + map_target(m.group(3), from_readme) + m.group(4)
        )

    def html(m: re.Match) -> str:
        if in_code(m.start()):
            return m.group(0)
        return m.group(1) + map_target(m.group(2), from_readme) + m.group(3)

    return HTML_SRC.sub(html, MD_LINK.sub(md, line))


def rewrite_links(text: str, from_readme: bool) -> str:
    out, fenced = [], False
    for line in text.splitlines(keepends=True):
        if FENCE.match(line):
            fenced = not fenced
        out.append(line if fenced else rewrite_line(line, from_readme))
    return "".join(out)


def separate_lists(text: str) -> str:
    """Blank line before a list under a paragraph; 2-space nesting → 4; <details markdown>."""
    out, fenced, prev = [], False, ""
    for raw in text.splitlines(keepends=True):
        line = raw
        if FENCE.match(line):
            fenced = not fenced
        if (
            not fenced
            and LIST_ITEM.match(line)
            and prev.strip()
            and not NO_GAP_NEEDED.match(prev)
        ):
            out.append("\n")
        if fenced and line.strip() == "gantt" and prev.strip() == "```mermaid":
            out.append(GANTT_CONFIG)
        if not fenced and DETAILS.match(line):
            line = DETAILS.sub("<details markdown>", line)
        if not fenced and (m := SHALLOW_ITEM.match(line)) and prev.strip():
            line = "    " + m.group(2)
        out.append(line)
        prev = line
    return "".join(out)


def drop_nav_lines(text: str) -> str:
    """Remove the hand-written navigation lines, and the --- right above the bottom one."""
    lines = text.splitlines()
    keep = []
    for line in lines:
        if NAV_LINE.match(line.strip()):
            # bottom line: drop the trailing blanks and the --- above it
            while keep and not keep[-1].strip():
                keep.pop()
            if keep and keep[-1].strip() == "---":
                keep.pop()
            continue
        keep.append(line)
    return re.sub(r"\n{3,}", "\n\n", "\n".join(keep)).strip("\n") + "\n"


def swatches() -> str:
    theme = yaml.safe_load(THEME.read_text(encoding="utf-8"))["theme"]
    groups: list[tuple[str, list[tuple[str, str]]]] = []
    for line in THEME.read_text(encoding="utf-8").splitlines():
        comment = re.match(r"^  # (.+)$", line)
        key = re.match(r"^  ([a-z_]+):", line)
        if comment:
            groups.append((comment.group(1), []))
        elif key:
            name = key.group(1)
            value = theme[name]
            items = value.items() if isinstance(value, dict) else [("", value)]
            for sub_name, colour in items:
                label = f"{name}.{sub_name}" if sub_name else name
                groups[-1][1].append((label, str(colour).split()[0]))
    out = []
    for title, items in groups:
        out.append(f"### {html.escape(title[0].upper() + title[1:])}\n")
        out.append(
            '<div style="display:grid;grid-template-columns:repeat(auto-fill,minmax(9rem,1fr));gap:.6rem">'
        )
        for label, colour in items:
            out.append(
                '<div style="border:1px solid var(--md-default-fg-color--lightest);border-radius:6px;overflow:hidden">'
                f'<div style="height:3rem;background:{html.escape(colour)}"></div>'
                f'<div style="padding:.3rem .5rem;font-size:.7rem"><code>{html.escape(label)}</code><br>'
                f"<code>{html.escape(colour)}</code></div></div>"
            )
        out.append("</div>\n")
    return "\n".join(out) + "\n"


def main() -> int:
    if OUT.exists():
        shutil.rmtree(OUT)
    shutil.copytree(SRC, OUT)
    shutil.copytree(ASSETS, OUT / "assets", dirs_exist_ok=True)
    for page in sorted(OUT.glob("*.md")):
        text = SWATCHES.sub(lambda _: swatches(), page.read_text(encoding="utf-8"))
        page.write_text(
            rewrite_links(separate_lists(drop_nav_lines(text)), from_readme=False),
            encoding="utf-8",
        )
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    (OUT / "index.md").write_text(
        rewrite_links(separate_lists(readme), from_readme=True), encoding="utf-8"
    )
    print(f"prepared {OUT.relative_to(ROOT)} ({len(list(OUT.glob('*.md')))} pages)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

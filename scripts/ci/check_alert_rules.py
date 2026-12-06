import re
from collections import Counter
from pathlib import Path

import jinja2
import yaml

from _common import GROUP_VARS, ROLES, load, read, role_vars

TITLE = (
    "Alert rules: unique uids, NoData is healthy, every expr compares, the condition fires on any series A returns, "
    "humanize* is nil-safe, every rule routes to a contact point"
)

TEMPLATE = ROLES / "grafana/templates/alerting.yml.j2"
CONTACT_POINTS = ROLES / "grafana/templates/contact-points.yml.j2"
SEVERITIES = {"critical", "warning"}
ANNOTATIONS = ("summary", "impact", "action")
UNGUARDED = re.compile(r"\{\{-?\s*humanize\w*\s+\$values\.")
COMPARES = re.compile(r"(==|!=|>=|<=|(?<![-=])>|<(?!-))|\babsent(_over_time)?\(")
# The condition step every rule shares (fires_on_every_series in the template). Grafana reads a condition
# value of 0 as Normal, so a query used as the condition never fires when the failing value is 0.
CONDITION = {
    "refId": "B",
    "datasourceUid": "__expr__",
    "type": "math",
    "expression": "is_number($A)",
}


def render(template: Path = TEMPLATE) -> dict:
    ctx: dict = {}
    for role in sorted(p for p in ROLES.iterdir() if p.is_dir()):
        ctx |= role_vars(role)
    for f in sorted(GROUP_VARS.rglob("*.yml")):
        data = load(f)
        if isinstance(data, dict):
            ctx |= data
    env = jinja2.Environment(undefined=jinja2.ChainableUndefined)
    return yaml.safe_load(env.from_string(read(template)).render(**ctx))


def check() -> list[str]:
    try:
        doc = render()
    except (jinja2.TemplateError, yaml.YAMLError) as e:
        return [f"{TEMPLATE}: does not render to YAML: {e}"]
    try:
        cp = render(CONTACT_POINTS)
    except (jinja2.TemplateError, yaml.YAMLError) as e:
        return [f"{CONTACT_POINTS}: does not render to YAML: {e}"]
    receivers = {c.get("name") for c in cp.get("contactPoints", [])}
    mutes = {m.get("name") for m in cp.get("muteTimes", [])}

    bad = []
    rules = [(g["name"], r) for g in doc.get("groups", []) for r in g.get("rules", [])]
    for uid, n in Counter(r.get("uid") for _, r in rules).items():
        if n > 1:
            bad.append(f"uid {uid!r} is used {n} times (provisioning keeps only one)")

    for group, r in rules:
        where = f"{group}/{r.get('uid')}"
        refs = {d.get("refId"): d for d in r.get("data", [])}
        cond = refs.get(r.get("condition"))
        if cond is None:
            bad.append(f"{where}: condition {r.get('condition')!r} matches no refId")
            continue
        got = {
            "refId": cond.get("refId"),
            "datasourceUid": cond.get("datasourceUid"),
            "type": (cond.get("model") or {}).get("type"),
            "expression": (cond.get("model") or {}).get("expression"),
        }
        if got != CONDITION or sorted(refs) != ["A", "B"]:
            bad.append(
                f"{where}: data must be the query A plus the condition B = is_number($A) "
                "({{ fires_on_every_series }}); a query as the condition reads a failing value of 0 as Normal"
            )
            continue
        query = refs["A"]
        if r.get("noDataState") != "OK":
            bad.append(
                f"{where}: noDataState {r.get('noDataState')!r} — every expr is empty when healthy, so NoData must be OK"
            )
        expr = str(query.get("model", {}).get("expr", ""))
        if expr and not COMPARES.search(expr):
            bad.append(
                f"{where}: expr has no comparison, so it returns every series and B fires on all of them: {expr}"
            )
        sev = (r.get("labels") or {}).get("severity")
        if sev not in SEVERITIES:
            bad.append(f"{where}: severity {sev!r} not in {sorted(SEVERITIES)}")
        missing = [a for a in ANNOTATIONS if not (r.get("annotations") or {}).get(a)]
        if missing:
            bad.append(f"{where}: missing annotation(s) {', '.join(missing)}")
        for key, text in (r.get("annotations") or {}).items():
            if UNGUARDED.search(str(text)):
                bad.append(
                    f"{where}: annotation {key} calls humanize* on $values directly; "
                    "use {{ with $values.A.Value }}{{ humanize… . }}{{ end }}"
                )
        ns = r.get("notification_settings") or {}
        if ns.get("receiver") not in receivers:
            bad.append(
                f"{where}: notification_settings.receiver {ns.get('receiver')!r} is not a contact point {sorted(receivers)}"
            )
        for key in ("mute_time_intervals", "active_time_intervals"):
            for m in ns.get(key) or []:
                if m not in mutes:
                    bad.append(
                        f"{where}: {key} {m!r} is not defined in muteTimes {sorted(mutes)}"
                    )
    return bad

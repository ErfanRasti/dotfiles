"""Print Comfy's app.css without its costly parts: comfy-slim.py <app.css>.

- `:root:has(#main.X)`: Comfy's settings are classes on #main, and :has() makes Chromium
  recheck these on DOM changes. Match `:root.comfy-main-X` instead; theme.js mirrors
  #main's classes onto <html> (see theme/mirror-main-classes.js).
- `:not(:has(#stats-app))`: skips the Stats custom app, which isn't installed.
- Any other selector using :has() is dropped (only it, the rest of its list stays).
- Blur filters, backdrop filters, animations, will-change and blend modes are dropped.
- Smooth Progress Bar (a 1s linear transition restarted every second: the bar never
  stops animating while music plays) and the rotating gradient are dropped.
"""

import re
import sys

import tinycss2
from tinycss2.ast import AtRule, Declaration, QualifiedRule

ROOT_HAS = re.compile(r":root:has\(#main\.([A-Za-z0-9_-]+)\)")
DROP_SELECTOR = re.compile(r":has\(|Smooth-Progress-Bar-Snippet|Music-Gradient-Snippet")
DROP_PROPERTY = re.compile(r"(-webkit-)?(backdrop-filter|animation(-.*)?|will-change|mix-blend-mode)")
GROUPING = {"media", "supports", "layer", "container"}
OPTS = {"skip_whitespace": True, "skip_comments": True}
rewritten = 0


def split_selectors(text):
    """Split a selector list on top-level commas."""
    parts, depth, start = [], 0, 0
    for i, ch in enumerate(text):
        if ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        elif ch == "," and not depth:
            parts.append(text[start:i])
            start = i + 1
    parts.append(text[start:])
    return parts


def fix_selector(selector):
    global rewritten
    fixed, n = ROOT_HAS.subn(r":root.comfy-main-\1", selector.strip())
    if ":not(:has(#stats-app))" in fixed:
        fixed, n = fixed.replace(":not(:has(#stats-app))", ""), n + 1
    rewritten += n
    return None if DROP_SELECTOR.search(fixed) else fixed


def keep(decl):
    name = decl.lower_name
    if DROP_PROPERTY.fullmatch(name):
        return False
    return name not in ("filter", "-webkit-filter") or "blur(" not in tinycss2.serialize(decl.value)


def process(rules):
    out = []
    for rule in rules:
        if isinstance(rule, QualifiedRule):
            selectors = [s for s in map(fix_selector, split_selectors(tinycss2.serialize(rule.prelude))) if s]
            body = [d.serialize() for d in tinycss2.parse_declaration_list(rule.content, **OPTS) if isinstance(d, Declaration) and keep(d)]
            if selectors and body:
                out.append(",".join(selectors) + "{" + ";".join(body) + "}")
        elif isinstance(rule, AtRule) and rule.lower_at_keyword in GROUPING and rule.content is not None:
            inner = process(tinycss2.parse_rule_list(rule.content, **OPTS))
            if inner:
                out.append("@" + rule.at_keyword + tinycss2.serialize(rule.prelude) + "{" + "".join(inner) + "}")
        elif not (isinstance(rule, AtRule) and rule.lower_at_keyword.endswith("keyframes")):
            out.append(rule.serialize())  # keyframes go: every animation is dropped above
    return out


with open(sys.argv[1]) as f:
    css = "".join(process(tinycss2.parse_stylesheet(f.read(), **OPTS)))

# Fail the build rather than ship a half-done job if Comfy changes under us
assert rewritten >= 10, rewritten
assert ":has(" not in css and "blur(" not in css and "backdrop-filter" not in css, "leftovers"
sys.stdout.write(css)

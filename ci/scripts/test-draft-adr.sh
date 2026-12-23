#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-draft-adr: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests that the three document templates pass the header check once filled
(skills/triage/scripts/check-adr.sh, rules/adr-check.md; rules/decision-scoping.md
D-06 and templates/draft-adr.md DA-01).

Deterministic and offline. The fenced template in templates/draft-adr.md is
extracted and its placeholders filled with synthetic values; the two plain
templates (templates/adr.md, templates/mini-prd.md) are filled the same way.
Properties under test:

  - the filled draft ADR has zero `fail` lines from the check (kind adr);
  - the DA-01 watermark is present verbatim, as the first body line after
    the title, and the title is `ADR-XXXX (DRAFT): ...`;
  - the filled ADR template and the filled mini-PRD template have zero
    `fail` lines.

Run from the repo root: sh ci/scripts/test-draft-adr.sh
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

SCRIPT = "skills/triage/scripts/check-adr.sh"
checks = 0
failed = 0
VERSION = "9.9.9"
DATE = "2026-12-01"


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def check(path, kind):
    p = subprocess.run(["sh", SCRIPT, path, "--kind", kind], capture_output=True, text=True)
    fails = [l for l in p.stdout.splitlines() if l.startswith("fail ")]
    return p.returncode, fails, p.stdout


def fill(text):
    text = re.sub(r"<!--.*?-->\n?", "", text, flags=re.S)
    text = text.replace("<x.y.z>", VERSION)
    text = text.replace("<YYYY-MM-DD>", DATE)
    return re.sub(r"<[^<>\n]+>", "filled text", text)


def fenced_template(path):
    text = open(path, encoding="utf-8").read()
    m = re.search(r"```markdown\n(.*?)\n```", text, re.S)
    assert m, "no fenced template in %s" % path
    return m.group(1) + "\n"


def write(d, name, text):
    p = os.path.join(d, name)
    open(p, "w", encoding="utf-8").write(text)
    return p


def main():
    print("draft ADR and templates")
    tmp = tempfile.mkdtemp()
    try:
        raw = fenced_template("templates/draft-adr.md")
        lines = raw.splitlines()
        title_i = next(i for i, l in enumerate(lines) if l.startswith("# "))
        # The watermark block: from the first line after the title up to the
        # first blank line, with the version placeholder filled.
        mark = []
        for l in lines[title_i + 1:]:
            if not l.strip() and mark:
                break
            if l.strip():
                mark.append(l)
        watermark = "\n".join(mark).replace("<x.y.z>", VERSION)
        ok(watermark.startswith("DRAFT — drafted by lq-maintainer-agent v"),
           "template: the watermark is the first body line after the title")

        filled = fill(raw)
        p = write(tmp, "ADR-XXXX-draft.md", filled)
        rc, fails, out = check(p, "adr")
        ok(not fails and rc == 0, "filled draft ADR: zero fail lines (%s)" % "; ".join(fails[:2]))
        fl = filled.splitlines()
        ti = next(i for i, l in enumerate(fl) if l.startswith("# "))
        ok(fl[ti].startswith("# ADR-XXXX (DRAFT): "), "filled draft ADR: the title is ADR-XXXX (DRAFT)")
        after = [l for l in fl[ti + 1:] if l.strip()]
        ok("\n".join(after[:len(mark)]) == watermark,
           "filled draft ADR: the watermark is present verbatim, first after the title")
        ok(filled.count(watermark) == 1, "filled draft ADR: the watermark appears once")

        adr = fill(open("templates/adr.md", encoding="utf-8").read())
        adr = re.sub(r"(?m)^- \*\*Owner:\*\*.*$", "- **Owner:** role-a", adr)
        p = write(tmp, "ADR-XXXX-example.md", adr)
        rc, fails, out = check(p, "adr")
        ok(not fails and rc == 0, "filled ADR template: zero fail lines (%s)" % "; ".join(fails[:2]))

        prd = fill(open("templates/mini-prd.md", encoding="utf-8").read())
        p = write(tmp, "example.md", prd)
        rc, fails, out = check(p, "mini-prd")
        ok(not fails and rc == 0, "filled mini-PRD template: zero fail lines (%s)" % "; ".join(fails[:2]))
    finally:
        shutil.rmtree(tmp)
    print("\n%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

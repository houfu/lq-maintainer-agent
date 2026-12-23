#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-check-adr: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/check-adr.sh (rules/adr-check.md AK-01..).

Deterministic and offline. Fixtures are synthetic (ci/fixtures/check-adr/).
The two templates are filled in programmatically, so a template that drifts
from the check is caught here. Properties under test:

  - both templates pass their own check once filled, and fail while unfilled;
  - each missing header field, each bad status, Accepted without a minutes
    link, Superseded without a successor, a bad number, a number that does
    not match the file name;
  - the three legacy shapes: failures strict, warnings under --legacy;
    a bad status word and a number problem still fail under --legacy;
  - number clash via --record, via --open-prs, via --all;
  - record agreement: Accepted without a row, Proposed against an accepting
    row, a minutes entry that records no acceptances does not count;
  - unreadable input exits 2.

Run from the repo root: sh ci/scripts/test-check-adr.sh
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

SCRIPT = "skills/triage/scripts/check-adr.sh"
FIX = "ci/fixtures/check-adr"
checks = 0
failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def run(*args):
    p = subprocess.run(["sh", SCRIPT] + list(args), capture_output=True, text=True)
    lines = [l for l in p.stdout.splitlines() if l and not l.startswith("total:")]
    res = {}
    for l in lines:
        lvl, code, _ = (l.split(" ", 2) + ["", ""])[:3]
        res.setdefault(code, []).append(lvl)
    total = [l for l in p.stdout.splitlines() if l.startswith("total:")]
    return p.returncode, res, p.stdout, total


def level(res, code):
    return res.get(code, [None])[0]


def fill(template, values, keep_title=True):
    text = open(template, encoding="utf-8").read()
    text = re.sub(r"<!--.*?-->\n?", "", text, flags=re.S)
    for field, value in values.items():
        text, n = re.subn(r"(?m)^(- \*\*%s:\*\*).*$" % re.escape(field), lambda m: m.group(1) + " " + value, text)
        assert n == 1, "template has no field %s" % field
    text = re.sub(r"<[^<>\n]+>", "filled text", text)
    return text


def write(d, name, text):
    p = os.path.join(d, name)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    open(p, "w", encoding="utf-8").write(text)
    return p


ADR_OK = {"Status": "Proposed (2026-12-01)", "Proposed on": "2026-12-01", "Owner": "role-a",
          "Pull request": "#900", "Tracking issue": "#901", "Number": "ADR-XXXX"}
ACCEPTED = dict(ADR_OK, **{"Status": "Accepted (2026-12-10)", "Decided on": "2026-12-10",
                           "Decided by": "the committee", "Basis": "vote",
                           "Minutes": "https://example.test/meetings/2026-12-10/notes.md",
                           "Number": "0101"})
PRD_OK = {"Decision": "Proposed (2026-12-01)", "Delivery": "not open", "Owner": "role-a",
          "Linked issue": "#901", "Related ADRs": "0101", "Decision record": "n/a",
          "Effort": "small", "Contributor profile": "a newcomer to the codebase"}


def main():
    print("check-adr.sh")
    tmp = tempfile.mkdtemp()
    try:
        # ---- templates ----
        rc, res, out, _ = run("templates/adr.md")
        ok(rc == 1 and level(res, "field-owner") == "fail", "the unfilled ADR template fails (placeholders)")
        p = write(tmp, "ADR-XXXX-example.md", fill("templates/adr.md", ADR_OK))
        rc, res, out, total = run(p)
        ok(rc == 0 and "0 fail" in total[0], "filled ADR template passes its own check")
        ok(level(res, "body-sections") == "ok", "template body sections are in order")
        p = write(tmp, "0101-accepted.md", fill("templates/adr.md", ACCEPTED))
        rc, res, out, _ = run(p)
        ok(rc == 0, "filled ADR template, Accepted with minutes, number 0101: passes")
        rc, res, out, _ = run("templates/mini-prd.md", "--kind", "mini-prd")
        ok(rc == 1, "the unfilled mini-PRD template fails")
        p = write(tmp, "docs/contribute/mini-prds/example.md", fill("templates/mini-prd.md", PRD_OK))
        rc, res, out, _ = run(p)
        ok(rc == 0, "filled mini-PRD template passes (kind read from the path)")
        pa = write(tmp, "docs/contribute/mini-prds/acc.md", fill(
            "templates/mini-prd.md", dict(PRD_OK, Decision="Accepted (2026-12-10)",
                                          **{"Decision record": "https://example.test/m/notes.md"})))
        rc, res, out, _ = run(pa, "--kind", "mini-prd")
        ok(rc == 0, "mini-PRD Accepted with a decision record passes")
        pb = write(tmp, "docs/contribute/mini-prds/acc2.md", fill(
            "templates/mini-prd.md", dict(PRD_OK, Decision="Accepted (2026-12-10)")))
        rc, res, out, _ = run(pb)
        ok(rc == 1 and level(res, "minutes-link") == "fail", "mini-PRD Accepted without a decision record fails")
        pd = write(tmp, "docs/contribute/mini-prds/dl.md", fill(
            "templates/mini-prd.md", dict(PRD_OK, Delivery="soonish")))
        rc, res, out, _ = run(pd)
        ok(rc == 1 and level(res, "delivery") == "fail", "mini-PRD delivery word outside the four fails")

        # ---- each missing field ----
        base = fill("templates/adr.md", ADR_OK)
        for field in ["Status", "Proposed on", "Decided on", "Decided by", "Basis", "Minutes", "Owner",
                      "Supersedes", "Superseded by", "Pull request", "Tracking issue", "Number"]:
            text = re.sub(r"(?m)^- \*\*%s:\*\*.*\n" % re.escape(field), "", base)
            p = write(tmp, "ADR-XXXX-missing.md", text)
            rc, res, out, _ = run(p)
            code = "field-" + field.lower().replace(" ", "-")
            ok(rc == 1 and level(res, code) == "fail", "missing `%s` is a failure" % field)
        text = re.sub(r"(?m)^(- \*\*Owner:\*\*).*$", r"\1 ", base)
        rc, res, out, _ = run(write(tmp, "ADR-XXXX-empty.md", text))
        ok(rc == 1 and level(res, "field-owner") == "fail", "an empty `Owner` is a failure")
        for field in ["Status", "Number"]:
            text = re.sub(r"(?m)^(- \*\*%s:\*\*).*$" % field, r"\1 <value>", base)
            rc, res, out, _ = run(write(tmp, "ADR-XXXX-ph.md", text))
            ok(rc == 1, "template text left in `%s` is a failure" % field)
        mp = fill("templates/mini-prd.md", PRD_OK)
        for field in ["Decision", "Delivery", "Owner", "Linked issue", "Related ADRs", "Decision record",
                      "Effort", "Contributor profile"]:
            text = re.sub(r"(?m)^- \*\*%s:\*\*.*\n" % re.escape(field), "", mp)
            rc, res, out, _ = run(write(tmp, "docs/contribute/mini-prds/m.md", text))
            ok(rc == 1, "mini-PRD missing `%s` is a failure" % field)

        # ---- bad statuses ----
        for bad in ["Approved (2026-12-01)", "accepted (2026-12-01)", "Open", "Proposed"]:
            p = write(tmp, "ADR-XXXX-s.md", fill("templates/adr.md", dict(ADR_OK, Status=bad)))
            rc, res, out, _ = run(p)
            ok(rc == 1, "status `%s` fails" % bad)
        for good in ["Draft", "Proposed", "Rejected", "Withdrawn"]:
            p = write(tmp, "ADR-XXXX-s.md", fill("templates/adr.md", dict(ADR_OK, Status="%s (2026-12-01)" % good)))
            rc, res, out, _ = run(p)
            ok(rc == 0, "status `%s` passes" % good)

        # ---- Accepted without evidence ----
        for field, label in [("Minutes", "minutes link"), ("Decided by", "deciding body"),
                             ("Decided on", "decided-on date"), ("Basis", "basis")]:
            p = write(tmp, "0101-a.md", fill("templates/adr.md", dict(ACCEPTED, **{field: "n/a"})))
            rc, res, out, _ = run(p)
            ok(rc == 1, "Accepted without a %s fails" % label)
        p = write(tmp, "0101-a.md", fill("templates/adr.md", dict(ACCEPTED, **{"Decided by": "Jordan Example"})))
        rc, res, out, _ = run(p)
        ok(rc == 0 and level(res, "decided-by-body") == "warn", "a person's name as deciding body warns")
        # Superseded
        p = write(tmp, "0101-s.md", fill("templates/adr.md", dict(ACCEPTED, Status="Superseded (2026-12-11)")))
        rc, res, out, _ = run(p)
        ok(rc == 1 and level(res, "superseded-by") == "fail", "Superseded without a successor fails")
        p = write(tmp, "0101-s.md", fill("templates/adr.md", dict(ACCEPTED, Status="Superseded (2026-12-11)",
                                                                 **{"Superseded by": "ADR-0102"})))
        rc, res, out, _ = run(p)
        ok(rc == 0 and level(res, "superseded-by") == "ok", "Superseded naming ADR-0102 passes")

        # ---- number ----
        p = write(tmp, "0101-n.md", fill("templates/adr.md", dict(ADR_OK, Number="12")))
        rc, res, out, _ = run(p)
        ok(rc == 1 and level(res, "number-format") == "fail", "a number that is not four digits fails")
        p = write(tmp, "0102-n.md", fill("templates/adr.md", dict(ADR_OK, Number="0101")))
        rc, res, out, _ = run(p)
        ok(rc == 1 and level(res, "number-filename") == "fail", "number 0101 in file 0102-... fails")
        p = write(tmp, "ADR-XXXX-n.md", fill("templates/adr.md", dict(ADR_OK, Number="ADR-0101")))
        rc, res, out, _ = run(p)
        ok(rc == 1 and level(res, "number-filename") == "fail", "a number with a file name that has no number fails")
        p = write(tmp, "0101-n.md", fill("templates/adr.md", dict(ADR_OK, Number="ADR-0101")))
        rc, res, out, _ = run(p)
        ok(rc == 0, "`ADR-0101` written with the prefix matches file 0101-...")

        # ---- legacy shapes ----
        for name in ["bold-lines", "bullets", "plain"]:
            f = os.path.join(FIX, "legacy-ok", {"bold-lines": "0101-bold-lines", "bullets": "0102-bullets",
                                                "plain": "0103-plain"}[name] + ".md")
            rc, res, out, _ = run(f)
            ok(rc == 1, "%s: strict mode fails on the older shape" % name)
            if name != "bullets":
                ok(level(res, "header-shape") == "fail", "%s: strict mode names the shape" % name)
            rc, res, out, _ = run(f, "--legacy")
            ok(level(res, "status-word") == "ok", "%s: --legacy reads the status word" % name)
        rc, res, out, _ = run(os.path.join(FIX, "legacy-ok", "0101-bold-lines.md"), "--legacy")
        ok(rc == 0 and level(res, "header-shape") == "warn", "legacy: shape problems are warnings, exit 0")
        rc, res, out, total = run("--all", os.path.join(FIX, "legacy-ok"), "--legacy")
        ok(rc == 0 and "0 fail" in total[0], "--all --legacy on four legacy files (and a README): no failures")
        ok(out.count("file-clean") + out.count("warn") >= 4, "--all prints a line per file")
        rc, res, out, _ = run("--all", os.path.join(FIX, "legacy-ok"))
        ok(rc == 1, "--all without --legacy fails on the older shapes")
        rc, res, out, _ = run("--all", os.path.join(FIX, "legacy-badstatus"), "--legacy")
        ok(rc == 1 and level(res, "status-word") == "fail", "--legacy still fails a status word outside the six")
        rc, res, out, _ = run("--all", os.path.join(FIX, "legacy-dup"), "--legacy")
        ok(rc == 1 and level(res, "duplicate-number") == "fail", "--all fails on two files with number 0101")
        lg = write(tmp, "0105-x.md", "# ADR 0107 — wrong\n\n**Status:** Accepted (2026-05-07)\n\n---\n\n## Context\n\nx\n")
        rc, res, out, _ = run(lg, "--legacy")
        ok(rc == 1 and level(res, "number-filename") == "fail", "--legacy: title number against file name still fails")

        # ---- record ----
        rec = os.path.join(FIX, "record.json")
        p = write(tmp, "0101-new.md", fill("templates/adr.md", dict(ADR_OK, Number="0101")))
        rc, res, out, _ = run(p, "--record", rec)
        ok(rc == 1 and level(res, "record-clash") == "fail", "number 0101 clashes with another ADR in the record")
        p = write(tmp, "0101-existing.md", fill("templates/adr.md", dict(ADR_OK, Number="0101")))
        rc, res, out, _ = run(p, "--record", rec)
        ok(level(res, "record-clash") == "ok", "the same file name in the record is the same file, not a clash")
        p = write(tmp, "0150-free.md", fill("templates/adr.md", dict(ADR_OK, Number="0150")))
        rc, res, out, _ = run(p, "--record", rec)
        ok(rc == 0 and level(res, "record-clash") == "ok", "a free number passes the record clash check")
        p = write(tmp, "ADR-XXXX-x.md", fill("templates/adr.md", ADR_OK))
        rc, res, out, _ = run(p, "--record", rec)
        ok(rc == 0 and level(res, "record-number") == "ok", "ADR-XXXX has nothing to clash with")
        acc = lambda n: write(tmp, "%s-acc.md" % n, fill("templates/adr.md", dict(ACCEPTED, Number=n)))
        rc, res, out, _ = run(acc("0120"), "--record", rec)
        ok(rc == 0 and level(res, "record-accepted") == "ok", "Accepted with a decision-log row passes")
        rc, res, out, _ = run(acc("0122"), "--record", rec)
        ok(rc == 0 and level(res, "record-accepted") == "ok", "Accepted with a minutes entry passes")
        rc, res, out, _ = run(acc("0123"), "--record", rec)
        ok(rc == 1 and level(res, "record-accepted") == "fail",
           "a minutes entry that records no acceptances does not count")
        rc, res, out, _ = run(acc("0151"), "--record", rec)
        ok(rc == 1 and level(res, "record-accepted") == "fail", "Accepted with no row and no minutes entry fails")
        pp = lambda n: write(tmp, "%s-prop.md" % n, fill("templates/adr.md", dict(ADR_OK, Number=n)))
        rc, res, out, _ = run(pp("0121"), "--record", rec)
        ok(rc == 1 and level(res, "record-proposed") == "fail", "Proposed against a log row that records acceptance fails")
        rc, res, out, _ = run(pp("0152"), "--record", rec)
        ok(rc == 0 and level(res, "record-proposed") == "ok", "Proposed with no accepting row passes")
        rc, res, out, _ = run("--all", os.path.join(FIX, "legacy-ok"), "--legacy", "--record", rec)
        ok(rc == 1 and "record-clash" in res, "--all with --record applies the record checks to every file")

        # ---- accepted before the decision log began ----
        old = lambda n, dt: write(tmp, "%s-old.md" % n, fill("templates/adr.md", dict(
            ACCEPTED, Number=n, Status="Accepted (%s)" % dt, **{"Decided on": dt})))
        rc, res, out, _ = run(old("0160", "2026-05-01"), "--record", rec)
        ok(rc == 0 and level(res, "record-accepted-predates-log") == "warn" and "record-accepted" not in res,
           "Accepted before the first log row, no row: a warning, exit 0")
        ok("accepted on 2026-05-01, before the decision log began on 2026-09-20; no row is expected" in out,
           "the predates-log sentence names both dates")
        rc, res, out, _ = run(old("0161", "2026-09-20"), "--record", rec)
        ok(rc == 1 and level(res, "record-accepted") == "fail", "Accepted on the first log date, no row: still a failure")
        rc, res, out, _ = run(old("0162", "2026-12-10"), "--record", rec)
        ok(rc == 1 and level(res, "record-accepted") == "fail", "Accepted after the first log date, no row: still a failure")
        nodate = write(tmp, "0163-nodate.md", "# ADR 0163 — x\n\n**Status:** Accepted\n\n---\n\n## Context\n\nx\n")
        rc, res, out, _ = run(nodate, "--legacy", "--record", rec)
        ok(rc == 0 and level(res, "record-accepted-no-date") == "warn", "no date, --legacy: a warning")
        rc, res, out, _ = run(nodate, "--record", rec)
        ok(rc == 1 and level(res, "record-accepted") == "fail", "no date, strict: a failure")
        rc, res, out, _ = run(old("0164", "2026-05-01"), "--record", os.path.join(FIX, "record-undated.json"))
        ok(rc == 1 and level(res, "record-accepted") == "fail", "a record with no dated rows behaves as before")
        # a record carrying the pull step's newer fields, with nulls
        newer = os.path.join(FIX, "record-newer.json")
        rc, res, out, _ = run(acc("0140"), "--record", newer)
        ok(rc == 0 and level(res, "record-accepted") == "ok", "newer record: null fields do not crash, row still found")
        rc, res, out, _ = run(acc("0141"), "--record", newer)
        ok(rc == 1 and level(res, "record-accepted") == "fail", "newer record: no row, dated after the log began, fails")
        rc, res, out, _ = run(pp("0110"), "--record", newer)
        ok(rc == 1 and level(res, "record-clash") == "fail", "newer record: clash found despite null titles")
        rc, res, out, _ = run(pp("0142"), "--record", newer)
        ok(rc == 0 and level(res, "record-proposed") == "ok", "newer record: null status_raw is read as empty")
        rc, res, out, _ = run(pa, "--kind", "mini-prd", "--record", newer)
        ok(rc == 0, "newer record: a mini-PRD runs against it")

        # ---- open pull requests ----
        prs = os.path.join(FIX, "prs.json")
        rc, res, out, _ = run(pp("0130"), "--open-prs", prs)
        ok(rc == 1 and level(res, "prs-clash") == "fail" and "#880" in out, "another open PR claims 0130: fails, names it")
        rc, res, out, _ = run(pp("0130"), "--open-prs", prs, "--pr", "880")
        ok(rc == 0 and level(res, "prs-clash") == "ok", "--pr leaves the file's own pull request out")
        rc, res, out, _ = run(pp("0132"), "--open-prs", prs)
        ok(rc == 1 and level(res, "prs-clash") == "fail", "a PR listing several numbers is matched on each")
        rc, res, out, _ = run(pp("0160"), "--open-prs", prs)
        ok(rc == 0 and level(res, "prs-clash") == "ok", "a free number passes the open-PR check")

        # ---- unreadable input ----
        rc, _, out, _ = run(os.path.join(tmp, "nope.md"))
        ok(rc == 2, "a missing file exits 2")
        rc, _, out, _ = run(pp("0160"), "--record", os.path.join(FIX, "broken.json"))
        ok(rc == 2, "a broken record exits 2")
        rc, _, out, _ = run(pp("0160"), "--open-prs", os.path.join(tmp, "nope.json"))
        ok(rc == 2, "a missing open-PRs file exits 2")
        rc, _, out, _ = run()
        ok(rc == 2, "no arguments exits 2")
        rc, _, out, _ = run("--all", os.path.join(tmp, "no-such-dir"))
        ok(rc == 2, "a missing directory exits 2")
        rc, _, out, _ = run(pp("0160"), "--bogus")
        ok(rc == 2, "an unknown option exits 2")
        bad = write(tmp, "0161-nohead.md", "just text\n")
        rc, _, out, _ = run(bad)
        ok(rc == 1, "a file with no header fails, not passes")

        # ---- output shape ----
        rc, res, out, total = run(write(tmp, "ADR-XXXX-q.md", fill("templates/adr.md", ADR_OK)))
        ok(all(re.match(r"^(ok|warn|fail) [a-z0-9-]+ \S", l) for l in out.splitlines() if not l.startswith("total:")),
           "every line is `ok|warn|fail <code> <sentence>`")
        ok(len(total) == 1 and re.match(r"^total: \d+ checks, \d+ fail, \d+ warn$", total[0]), "one total line")

        # ---- the CI bundle ----
        wf = "templates/lq-ai-ci/adr-check.yml"
        if os.path.exists(wf):
            text = open(wf, encoding="utf-8").read()
            ok(re.search(r"(?m)^permissions:\s*\n\s+contents:\s*read\s*$", text) is not None,
               "workflow: read-only permissions")
            ok(not re.search(r"(?m)^\s*-?\s*uses:", text), "workflow: no third-party action")
            ok("--all docs/adr --legacy" in text, "workflow: runs --all docs/adr --legacy")
            ok("pull_request_target" not in text.replace("not pull_request_target", ""),
               "workflow: does not use pull_request_target")
            ok('git show "HEAD^1:${CHECK_ADR}"' in text and text.index('git show "HEAD^1:${CHECK_ADR}"') < text.index("--all docs/adr --legacy"),
               "workflow: the base branch's copy of the check is taken before anything is checked")
            ok(os.path.exists("templates/lq-ai-ci/README.md"), "bundle: README present")
            ok(not os.path.exists("templates/lq-ai-ci/.github"), "bundle: nothing placed under .github/")
    finally:
        shutil.rmtree(tmp)
    print("\n%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0



if __name__ == "__main__":
    sys.exit(main())

#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-docket: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/docket.sh (the committee's weekly docket).

Offline and deterministic. Fixtures in ci/fixtures/docket/ are synthetic.
The gh path runs against a stub `gh` placed first on PATH; the stub records
every call so the test can assert that only read verbs were used.

Run from the repo root: sh ci/scripts/test-docket.sh
"""

import copy
import html
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile

SCRIPT = "skills/triage/scripts/docket.sh"
FIX = "ci/fixtures/docket"
checks = 0
failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def sh(*args, env=None):
    e = dict(os.environ)
    e.update(env or {})
    return subprocess.run(["sh", SCRIPT] + list(args), capture_output=True, text=True, env=e)


def jl(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def jw(path, data):
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=1)
    return path


def rd(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def build(tmp, name, items=None, call="2026-12-23", today="2026-12-21", prev=None, prev_out=None,
          reconcile=None, extra=()):
    out = os.path.join(tmp, name)
    args = ["build", "--items", items or os.path.join(FIX, "items-week1.json"),
            "--reconcile", reconcile or os.path.join(FIX, "reconcile.json"),
            "--call-date", call, "--today", today, "--out", out]
    if prev:
        args += ["--previous", prev]
    if prev_out:
        args += ["--previous-outcomes", prev_out]
    args += list(extra)
    p = sh(*args)
    return p, out


def rows_by_ref(out):
    return {r["ref"]: r for r in jl(os.path.join(out, "docket.json"))["rows"]}


def main():
    tmp = tempfile.mkdtemp(prefix="test-docket-")
    try:
        run(tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


def run(tmp):
    print("docket.sh build")
    p, w1 = build(tmp, "w1")
    ok(p.returncode == 0, "build exits 0 (%s)" % p.stderr.strip())
    d = jl(os.path.join(w1, "docket.json"))
    ok(d["schema"] == "lq-maintainer-agent:docket:v1" and d["call_date"] == "2026-12-23", "docket.json schema and call date")
    ok(all(os.path.exists(os.path.join(w1, f)) for f in ("docket.json", "docket.md", "docket.html")), "three files written")
    refs = [r["ref"] for r in d["rows"]]
    ok(refs == ["PR 102", "Issue 104", "PR 103", "PR 106", "PR 101", "PR 108", "PR 107", "Issue 105"],
       "oldest label date first, ties by kind then number: %s" % refs)
    rows = rows_by_ref(w1)
    ok(rows["PR 101"]["waiting_days"] == 11 and rows["PR 102"]["waiting_days"] == 148, "waiting days from the label date to --today")
    ok(rows["PR 101"]["state"] == "ready" and rows["PR 101"]["tabled"] is True, "state ready is tabled")
    ok(rows["PR 103"]["state"] == "not-ready" and rows["PR 103"]["state_detail"] == ["no owner named"]
       and rows["PR 103"]["tabled"] is False, "state not-ready names why and is not tabled")
    ok(rows["PR 106"]["state"] == "on-hold" and rows["PR 106"]["state_detail"] == "a security reviewer's clearance"
       and rows["PR 106"]["tabled"] is False, "state on-hold names what it waits for")
    ok(rows["Issue 105"]["state"] == "not-ready" and rows["Issue 105"]["decision_asked"] is None
       and "no decision sentence yet" in rows["Issue 105"]["state_detail"], "no decision sentence: Not ready")
    ok(d["reconcile"]["accepted-without-log-row"] == 7, "reconcile counts carried into docket.json")
    ok(all(r["raised_by"] in ("contributor", "maintainer", "committee-member", "agent") for r in d["rows"]), "raised by is a role")
    md, page = rd(os.path.join(w1, "docket.md")), rd(os.path.join(w1, "docket.html"))
    ok("7 ADRs marked accepted with no row in the decision log" in md and "1 ADR number used twice" in md,
       "reconcile counts in plain words, singular and plural")
    ok("No decision sentence yet" in md and "No decision sentence yet" in page, "missing sentence shown as such")
    ok("marked as not ready for this call" in md and "Not ready for this call" in page, "not-ready items marked not ready for this call")
    ok(not re.search(r"\btabl(ed|ing)\b", md + page, re.I), "the word tabled is not on the page")
    ok("The chair decides which ready items the call takes." in md and "The chair decides which ready items the call takes." in page,
       "the chair decides which ready items the call takes")
    ok("the exact versions of the code repository (canon) and of the committee's record (community)" in md
       and "the exact versions of the code repository (canon) and of the committee's record (community)" in html.unescape(page),
       "the two commits are explained in one plain sentence")
    ok("148 days" in page and "11 days" in page and "1 day<" in page, "days waiting on the page")
    ok(page.index("PR 102") < page.index("PR 101") < page.index("PR 107"), "page order follows docket order")
    ok(page.index("Where the record disagrees with itself") < page.index("PR 102"), "the record's disagreements open the page")
    ok("reconcile" not in re.sub(r"<style>.*?</style>", "", page, flags=re.S).lower(), "the page uses no tool name for the check")
    ok("prefers-color-scheme:dark" in page and "max-width:480px" in page and "@media print" in page
       and 'name="viewport"' in page, "light and dark, narrow screens, print, viewport")
    ok("recommend" not in re.sub(r"<footer>.*</footer>", "", page, flags=re.S).lower(), "page recommends nothing")
    ok('href="pre-reads' not in page and "<a " not in page, "a relative pre-read path is never a link")
    ok("pre-reads/pr-101.md (not included on this page)" in md and "pre-reads/pr-101.md (not included on this page)" in page,
       "an unreadable pre-read shows its path as plain text")

    print("accepted with no log row, split by date")
    p, ws = build(tmp, "split", reconcile=os.path.join(FIX, "reconcile-split.json"))
    md = rd(os.path.join(ws, "docket.md"))
    ok(p.returncode == 0 and "7 ADRs marked accepted with no row in the decision log (2 accepted since the log began, "
       "4 accepted before the log began, 1 with no acceptance date in the file)" in md,
       "the split is stated beside the total when it adds up")
    p, ws = build(tmp, "split-short", reconcile=os.path.join(FIX, "reconcile-split-short.json"))
    md = rd(os.path.join(ws, "docket.md"))
    ok(p.returncode == 0 and "7 ADRs marked accepted with no row in the decision log\n" in md
       and "accepted since the log began" not in md, "a split that does not add up to the total is left out")
    ok("accepted since the log began" not in rd(os.path.join(w1, "docket.md")), "no split given, none shown")

    print("waiting days and dates")
    base = jl(os.path.join(FIX, "items-week1.json"))
    one = {"items": [dict(base["items"][0], labelled_on="2026-12-20"),
                     dict(base["items"][1], labelled_on="2026-12-21"),
                     dict(base["items"][3], labelled_on=None),
                     dict(base["items"][4], labelled_on="not-a-date")]}
    p, o = build(tmp, "days", items=jw(os.path.join(tmp, "days.json"), one))
    r = rows_by_ref(o)
    ok(r["PR 101"]["waiting_days"] == 1 and r["PR 102"]["waiting_days"] == 0, "1 day and 0 days")
    ok(r["Issue 104"]["waiting_days"] is None and r["Issue 105"]["waiting_days"] is None, "unknown label date is null, not guessed")
    ok("1 day" in rd(os.path.join(o, "docket.md")) and "New" in rd(os.path.join(o, "docket.md")), "0 days reads New")
    ok([x["ref"] for x in jl(os.path.join(o, "docket.json"))["rows"]][-2:] == ["Issue 104", "Issue 105"], "undated items sort last")

    print("states and the readiness check")
    cases = {}
    it = base["items"][0]
    for k in ("header", "status", "owner", "decision_sentence"):
        x = copy.deepcopy(it)
        x["ready"][k] = False
        cases["f-" + k] = x
    x = copy.deepcopy(it); x["ready"] = {}; cases["unchecked"] = x
    x = copy.deepcopy(it); x["ready"].pop("owner"); cases["missing-owner"] = x
    x = copy.deepcopy(it); x["draft"] = True; cases["draft"] = x
    x = copy.deepcopy(it); x["decision_asked"] = "   "; cases["blank"] = x
    x = copy.deepcopy(it); x["on_hold_for"] = "the architecture review"; x["ready"]["owner"] = False; cases["hold-and-gap"] = x
    items = []
    for n, (k, v) in enumerate(sorted(cases.items())):
        v["ref"] = "PR %d" % (500 + n); v["number"] = 500 + n
        items.append(v)
    p, o = build(tmp, "states", items=jw(os.path.join(tmp, "states.json"), {"items": items}))
    r = {k: rows_by_ref(o)["PR %d" % (500 + n)] for n, k in enumerate(sorted(cases))}
    ok(all(r["f-" + k]["state"] == "not-ready" for k in ("header", "status", "owner", "decision_sentence")), "each failed check makes Not ready")
    ok(r["f-header"]["state_detail"] == ["no fixed header"] and r["f-status"]["state_detail"] == ["no status line"],
       "reason words for header and status")
    ok(r["unchecked"]["state"] == "not-ready" and "not checked: owner" in r["unchecked"]["state_detail"], "an unchecked check is Not ready, said so")
    ok(r["missing-owner"]["state_detail"] == ["not checked: owner"], "a missing key is not checked")
    ok(r["draft"]["state"] == "not-ready" and r["draft"]["state_detail"] == ["draft"], "a draft is Not ready")
    ok(r["blank"]["decision_asked"] is None and r["blank"]["state"] == "not-ready", "a blank sentence counts as none")
    ok(r["hold-and-gap"]["state"] == "on-hold", "on hold wins over a readiness gap")

    print("carry-over across two weeks")
    p, _ = build(tmp, "x")
    rc = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"),
            "--out", os.path.join(tmp, "rec1"))
    ok(rc.returncode == 0, "record week 1 exits 0 (%s)" % rc.stderr.strip())
    p2, w2 = build(tmp, "w2", items=os.path.join(FIX, "items-week2.json"), call="2026-12-30", today="2026-12-28",
                   prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"))
    ok(p2.returncode == 0, "week 2 build exits 0 (%s)" % p2.stderr.strip())
    r2 = rows_by_ref(w2)
    ok("PR 101" not in r2 and "PR 108" not in r2, "accepted and declined items leave the docket")
    dj2 = jl(os.path.join(w2, "docket.json"))
    ok(dj2["left"] == [] and {x["ref"]: x["outcome"] for x in dj2["decided"]} == {"PR 101": "accepted", "PR 108": "declined"}
       and all(x["missing"] == ["the decision-log row", "the status line"] for x in dj2["decided"]),
       "accepted and declined with no record written stay in docket.json under decided, with what is missing")
    pg2, md2 = rd(os.path.join(w2, "docket.html")), rd(os.path.join(w2, "docket.md"))
    ok("Decided, record not yet written" in pg2 and "Decided, record not yet written" in md2
       and "Accepted at the call of 23 December 2026. Still to write: the decision-log row and the status line." in md2
       and "Declined at the call of 23 December 2026" in pg2, "the page has its own short section with what is missing")
    ok("Left the docket since last time" not in pg2, "nothing has left until the record is written")
    pr_, wr = build(tmp, "w2-rec", items=os.path.join(FIX, "items-week2.json"), call="2026-12-30", today="2026-12-28",
                    prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"), extra=("--recorded", "PR 101"))
    djr = jl(os.path.join(wr, "docket.json"))
    ok(pr_.returncode == 0 and {x["ref"]: x["outcome"] for x in djr["left"]} == {"PR 101": "accepted"}
       and [x["ref"] for x in djr["decided"]] == ["PR 108"], "--recorded: the item leaves; the other stays until its record is written")
    ok("Left the docket since last time" in rd(os.path.join(wr, "docket.html")), "page says who left")
    pr_, wr2 = build(tmp, "w2-rec2", items=os.path.join(FIX, "items-week2.json"), call="2026-12-30", today="2026-12-28",
                     prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"), extra=("--recorded", "PR 101, PR 108"))
    djr2 = jl(os.path.join(wr2, "docket.json"))
    ok(djr2["decided"] == [] and len(djr2["left"]) == 2 and "Decided, record not yet written" not in rd(os.path.join(wr2, "docket.html")),
       "both recorded: no section on the page")
    pr_, _ = build(tmp, "w2-badrec", items=os.path.join(FIX, "items-week2.json"), call="2026-12-30", today="2026-12-28",
                   prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"), extra=("--recorded", "PR 999"))
    ok(pr_.returncode == 1 and "PR 999" in pr_.stderr and "not waiting for its record" in pr_.stderr, "--recorded with a name that is not waiting: exit 1")
    gone = [x for x in jl(os.path.join(FIX, "items-week2.json"))["items"] if x["ref"] != "PR 101"]
    pr_, wg = build(tmp, "w2-gone", items=jw(os.path.join(tmp, "gone.json"), {"items": gone}), call="2026-12-30", today="2026-12-28",
                    prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"))
    ok(pr_.returncode == 0 and "PR 101" in [x["ref"] for x in jl(os.path.join(wg, "docket.json"))["decided"]],
       "an accepted item whose label was removed still shows until its record is written")
    # a third week: last week's outcomes do not mention the item, so only the docket carries it
    o2 = jw(os.path.join(tmp, "o2w.json"), {"call_date": "2026-12-30", "present": 4, "outcomes": []})
    p3w, w3 = build(tmp, "w3-carry", items=os.path.join(FIX, "items-week2.json"), call="2027-01-06", today="2027-01-04",
                    prev=os.path.join(w2, "docket.json"), prev_out=o2)
    d3 = jl(os.path.join(w3, "docket.json"))
    r3 = {r["ref"] for r in d3["rows"]}
    ok(p3w.returncode == 0 and [x["ref"] for x in d3["decided"]] == ["PR 101", "PR 108"] and "PR 101" not in r3 and "PR 108" not in r3
       and d3["decided"][0]["call_date"] == "2026-12-23", "week 3: still decided and unrecorded, carried from the week 2 docket, original call date kept")
    p3w, w3b = build(tmp, "w3-carry2", items=os.path.join(FIX, "items-week2.json"), call="2027-01-06", today="2027-01-04",
                     prev=os.path.join(w2, "docket.json"), prev_out=o2, extra=("--recorded", "PR 108"))
    d3b = jl(os.path.join(w3b, "docket.json"))
    ok([x["ref"] for x in d3b["decided"]] == ["PR 101"] and [x["ref"] for x in d3b["left"]] == ["PR 108"], "week 3: --recorded works on a carried item")
    p3w, w4 = build(tmp, "w4-carry", items=os.path.join(FIX, "items-week2.json"), call="2027-01-13", today="2027-01-11",
                    prev=os.path.join(w3b, "docket.json"), prev_out=o2)
    d4 = jl(os.path.join(w4, "docket.json"))
    ok([x["ref"] for x in d4["decided"]] == ["PR 101"] and d4["left"] == [], "week 4: what has left is not brought back by a stale outcomes file")
    p3w, w3c = build(tmp, "w3-stale", items=os.path.join(FIX, "items-week2.json"), call="2027-01-13", today="2027-01-11",
                     prev=os.path.join(w3b, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"))
    ok("PR 108" not in [x["ref"] for x in jl(os.path.join(w3c, "docket.json"))["decided"]], "a recorded item is not brought back when old outcomes are passed again")
    ok(r2["Issue 104"]["carried_from"] == "2026-12-23" and r2["Issue 104"]["previous_outcome"]["outcome"] == "agreed-in-direction"
       and r2["Issue 104"]["state"] == "ready", "agreed in direction stays, carried, with its last outcome")
    ok(r2["PR 107"]["previous_outcome"]["outcome"] is None and r2["PR 107"]["carried_from"] == "2026-12-23",
       "tabled with no outcome recorded is carried and says so")
    ok("no outcome recorded" in rd(os.path.join(w2, "docket.md")), "markdown says no outcome recorded")
    ok(r2["PR 109"]["carried_from"] is None and r2["PR 109"]["previous_outcome"] is None, "a new item is not carried")
    ok(r2["PR 103"]["carried_from"] == "2026-12-23", "a not-ready item is carried from the first docket")
    ok(r2["PR 102"]["state"] == "on-hold" and "deferred until 20 January 2027" in r2["PR 102"]["state_detail"]
       and r2["PR 102"]["previous_outcome"]["return_date"] == "2027-01-20", "deferred with a future return date is on hold until then")
    ok("On hold: deferred until 20 January 2027" in rd(os.path.join(w2, "docket.md"))
       and "waiting for deferred" not in rd(os.path.join(w2, "docket.md"))
       and "waiting for deferred" not in rd(os.path.join(w2, "docket.html")), "a deferral reads as a deferral, not as something waited for")
    ok("returns 20 January 2027" in rd(os.path.join(w2, "docket.md")) and "Author to name the deciding body" in rd(os.path.join(w2, "docket.html")),
       "carried item shows last outcome, next step and return date")
    # week 3: the deferral falls due; carried_from persists from the first docket
    rc2 = sh("record", "--docket", os.path.join(w2, "docket.json"),
             "--outcomes", jw(os.path.join(tmp, "o2.json"), {"call_date": "2026-12-30", "present": 4, "outcomes": []}),
             "--out", os.path.join(tmp, "rec2"))
    ok(rc2.returncode == 0, "an outcomes file with no outcomes is valid")
    p3, w3 = build(tmp, "w3", items=os.path.join(FIX, "items-week2.json"), call="2027-01-20", today="2027-01-18",
                   prev=os.path.join(w2, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"))
    r3 = rows_by_ref(w3)
    ok(r3["PR 102"]["state"] == "ready" and r3["PR 102"]["due_back"] is True and r3["PR 102"]["carried_from"] == "2026-12-23",
       "deferred item is back and Ready on its return date; carried_from keeps the first docket")
    ok("was due back" in rd(os.path.join(w3, "docket.md")) or "returns 20 January" in rd(os.path.join(w3, "docket.md")), "return date shown")

    print("hostile text")
    ph, oh = build(tmp, "hostile", items=os.path.join(FIX, "items-hostile.json"))
    ok(ph.returncode == 0, "hostile items build")
    page = rd(os.path.join(oh, "docket.html"))
    ok("<script" not in page.lower() and "<img" not in page.lower() and "<b>" not in page and "<i>" not in page and "<u>" not in page and "<link" not in page.lower(),
       "no injected tag survives")
    ok("&lt;script&gt;alert(1)&lt;/script&gt;" in page and "&quot;ADR&quot; &amp;" in page, "item text is escaped, not dropped")
    ok("javascript:" not in re.sub(r"&lt;|&gt;", "", "".join(re.findall(r'href="[^"]*"', page))), "javascript: never becomes a link")
    ok(not re.search(r"onerror=\S*[^;]", re.sub(r"&[a-z]+;|onerror=alert\(2\)", "", "".join(re.findall(r"<[^>]*>", page)))), "no attribute injection in real tags")
    ok(len(re.findall(r"<script", page, re.I)) == 0 and "<span class=\"chip\">&lt;b&gt;ADR&lt;/b&gt;</span>" in page, "type text escaped")
    ok(rows_by_ref(oh)["PR 301"]["raised_by"] is None, "an unknown role is dropped, not echoed")
    md = rd(os.path.join(oh, "docket.md"))
    ok("<script>" not in md and "\\<script\\>" in md, "markdown escapes markup too")
    ok(all(l.count("|") - l.count("\\|") == 8 for l in md.splitlines() if l.startswith("| PR 30")), "markdown table rows keep seven columns")

    print("no external requests; self-contained")
    page = rd(os.path.join(w1, "docket.html"))
    ok(not re.search(r"<script", page, re.I), "no script element")
    ok(not re.search(r"<link\b", page, re.I), "no link element")
    ok(not re.search(r"<img\b", page, re.I) and not re.search(r"@import|url\(", page), "no image, import or url()")
    ok(not re.search(r"(src|href)\s*=\s*[\"']?https?:", page, re.I), "no external src or href in a normal docket")
    ok(not re.search(r"<iframe|<form|<object|<embed", page, re.I), "no iframe, form, object or embed")
    ok(page.count("<style>") == 1 and "<!DOCTYPE html>" in page, "one file, inline CSS")

    print("determinism")
    p, a = build(tmp, "det-a"); p, b = build(tmp, "det-b")
    ok(all(rd(os.path.join(a, f)) == rd(os.path.join(b, f)) for f in ("docket.json", "docket.md", "docket.html")),
       "same inputs and --today, same bytes")
    p, c = build(tmp, "det-c", today="2026-12-22")
    ok(rd(os.path.join(a, "docket.html")) != rd(os.path.join(c, "docket.html")), "a different --today changes the page")

    print("build failures are closed")
    bad = os.path.join(tmp, "bad.json"); open(bad, "w").write("{not json")
    p, o = build(tmp, "bad1", items=bad)
    ok(p.returncode == 1 and "not valid JSON" in p.stderr and not os.path.exists(o), "bad items.json: exit 1, nothing written")
    p, o = build(tmp, "bad2", items=os.path.join(tmp, "missing.json"))
    ok(p.returncode == 1 and "cannot read" in p.stderr, "missing items.json: exit 1")
    p, o = build(tmp, "bad3", reconcile=os.path.join(tmp, "missing.json"))
    ok(p.returncode == 1 and "cannot read" in p.stderr, "missing reconcile.json: exit 1")
    wrong = jw(os.path.join(tmp, "wrong.json"), {"schema": "other"})
    p, o = build(tmp, "bad4", reconcile=wrong)
    ok(p.returncode == 1 and "reconcile.json" in p.stderr, "wrong reconcile schema: exit 1")
    p, o = build(tmp, "bad5", call="23-12-2026")
    ok(p.returncode == 1 and "--call-date" in p.stderr, "bad call date: exit 1")
    dup = jw(os.path.join(tmp, "dup.json"), {"items": [base["items"][0], base["items"][0]]})
    p, o = build(tmp, "bad6", items=dup)
    ok(p.returncode == 1 and "twice" in p.stderr, "duplicate ref: exit 1")
    p = sh("build", "--reconcile", "x", "--call-date", "2026-12-23", "--out", tmp)
    ok(p.returncode == 2, "no items source: usage error, exit 2")
    empty = jw(os.path.join(tmp, "empty.json"), {"items": []})
    p, o = build(tmp, "empty", items=empty)
    ok(p.returncode == 0 and "No items carry the committee label" in rd(os.path.join(o, "docket.html")), "an empty queue still builds")
    zero = jw(os.path.join(tmp, "zero.json"), {"schema": "lq-maintainer-agent:reconcile:v1", "counts": {}, "findings": []})
    p, o = build(tmp, "zero", reconcile=zero)
    ok("Nothing to report" in rd(os.path.join(o, "docket.html")), "an empty reconcile says nothing to report")

    print("the gh path (stub gh)")
    bindir = os.path.join(tmp, "bin"); os.makedirs(bindir)
    log = os.path.join(tmp, "gh.log")
    stub = os.path.join(bindir, "gh")
    with open(stub, "w") as fh:
        fh.write("""#!/bin/sh
echo "$*" >> "%s"
case "$1 $2" in
  "pr list") echo '[{"number":11,"title":"A pull request","isDraft":true},{"number":12,"title":"Another","isDraft":false}]' ;;
  "issue list") echo '[{"number":21,"title":"An issue"}]' ;;
  "api repos/example/lq/issues/11/events?per_page=100") echo '[{"event":"labeled","label":{"name":"committee"},"created_at":"2026-12-01T09:00:00Z"},{"event":"labeled","label":{"name":"other"},"created_at":"2026-12-05T09:00:00Z"}]' ;;
  "api repos/example/lq/issues/12/events?per_page=100") echo '[{"event":"labeled","label":{"name":"committee"},"created_at":"2026-12-10T09:00:00Z"}]'; echo '[{"event":"labeled","label":{"name":"committee"},"created_at":"2026-12-11T09:00:00Z"}]' ;;
  "api repos/example/lq/issues/21/events?per_page=100") echo '[]' ;;
  *) echo "unexpected: $*" >&2; exit 9 ;;
esac
""" % log)
    os.chmod(stub, os.stat(stub).st_mode | stat.S_IXUSR)
    env = {"PATH": bindir + os.pathsep + os.environ["PATH"]}
    og = os.path.join(tmp, "gh-out")
    p = sh("build", "--items-from-gh", "example/lq", "--label", "committee", "--reconcile", os.path.join(FIX, "reconcile.json"),
           "--call-date", "2026-12-23", "--today", "2026-12-21", "--out", og, env=env)
    ok(p.returncode == 0, "gh path builds (%s)" % p.stderr.strip())
    g = rows_by_ref(og)
    ok(set(g) == {"PR 11", "PR 12", "Issue 21"}, "reads pull requests and issues carrying the label")
    ok(g["PR 11"]["labelled_on"] == "2026-12-01" and g["PR 11"]["waiting_days"] == 20, "date the label was applied, not another label's")
    ok(g["PR 12"]["labelled_on"] == "2026-12-11", "the latest labelling across paged output")
    ok(g["Issue 21"]["labelled_on"] is None and g["Issue 21"]["waiting_days"] is None, "no label event: date missing, not invented")
    ok(all(r["decision_asked"] is None and r["state"] == "not-ready" for r in g.values()), "decision sentence and readiness missing, so Not ready")
    ok("draft" in g["PR 11"]["state_detail"] and "not checked: header" in g["PR 12"]["state_detail"], "draft known; checks marked not checked")
    ok(all(r["raised_by"] is None and r["type"] is None for r in g.values()), "role and type missing, not guessed")
    calls = rd(log).splitlines()
    readonly = all((c.split()[0] in ("pr", "issue") and c.split()[1] == "list")
                   or (c.split()[0] == "api" and not re.search(r"(^| )(-X|--method|-f|-F|--field|--raw-field|--input)( |$)", c))
                   for c in calls)
    ok(calls and readonly, "only read-only gh calls: pr list, issue list, GET api (%d made)" % len(calls))
    ok("--repo example/lq" in calls[0] and "--label committee" in calls[0], "repo and label passed to gh")
    pf = sh("build", "--items-from-gh", "example/lq", "--reconcile", os.path.join(FIX, "reconcile.json"), "--call-date", "2026-12-23",
            "--today", "2026-12-21", "--out", os.path.join(tmp, "gh-fail"), env={"PATH": "/nonexistent" + os.pathsep + "/usr/bin" + os.pathsep + "/bin"})
    ok(pf.returncode == 1 and "gh" in pf.stderr and not os.path.exists(os.path.join(tmp, "gh-fail")), "gh missing or failing: exit 1, nothing written")

    print("docket.sh record")
    rec = os.path.join(tmp, "rec1")
    ok(all(os.path.exists(os.path.join(rec, f)) for f in ("minutes-outcomes.md", "decision-log-rows.md", "status-lines.md", "carry-over.json")),
       "four draft files written")
    mo = rd(os.path.join(rec, "minutes-outcomes.md"))
    ok("Present: 5." in mo and "Basis: a vote" in mo and "Owner: minutes-taker" in mo and "Due: 2026-12-30" in mo
       and "Returns to the docket: 2027-01-20" in mo, "minutes block: outcome, basis, present, next step, owner, due, return")
    ok("PR 107" in mo and "no outcome recorded" in mo, "tabled item with no outcome listed as no outcome recorded")
    ok("Not ready for this call: PR 103; PR 106; Issue 105." in mo, "items not ready for the call named, no outcome demanded")
    dl = rd(os.path.join(rec, "decision-log-rows.md"))
    rowsd = [l for l in dl.splitlines() if l.startswith("| 2026")]
    ok(len(rowsd) == 2 and all(l.count("|") == 6 for l in rowsd), "one five-column row each for accepted and declined")
    ok("Accepted at the call by vote; objection window open until 2026-12-30" in rowsd[0].split("|")[5]
       and "Declined at the call by vote" in rowsd[1].split("|")[5] and "PR 102" not in dl, "status cell is outcome and basis plus window; deferred and agreed get no row")
    ok("[2026-12-23-weekly](../meetings/2026-12-23-weekly/notes.md)" in rowsd[0].split("|")[4], "Minutes (fourth column) is a relative link built from the call date")
    ok("ADR 0201 (PR 101)" in rowsd[0].split("|")[3], "canonical record names the ADR and its pull request")
    ok(dl.index("drafts for a person to add in the same pull request that posts the minutes") < dl.index("| Date |"), "draft line at the top")
    ok("| Date | Decision | Canonical record | Minutes | Status |" in dl, "header order Minutes before Status")
    nonum = jl(os.path.join(w1, "docket.json"))
    for r in nonum["rows"]:
        if r["ref"] == "PR 101":
            r["document"] = "docs/adr/new-one.md"; r["decision_asked"] = "Accept the new ADR"
        if r["ref"] == "PR 108":
            r["type"] = "Governance"; r["document"] = "GOVERNANCE.md"
    jw(os.path.join(tmp, "nonum.json"), nonum)
    sh("record", "--docket", os.path.join(tmp, "nonum.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"), "--out", os.path.join(tmp, "rec-nonum"))
    nl = rd(os.path.join(tmp, "rec-nonum", "decision-log-rows.md"))
    ok("ADR-XXXX" in nl, "ADR-XXXX left where the number is not final")
    ok("These minutes (canonical operational record)" in nl, "a non-ADR item cites these minutes")
    sl = rd(os.path.join(rec, "status-lines.md"))
    ok("Status: Accepted, 2026-12-23" in sl and "Status: Rejected, 2026-12-23" in sl and sl.count("Status: Proposed, 2026-12-23") == 2,
       "status lines: accepted, declined to Rejected, deferred and agreed stay Proposed")
    ok("no outcome recorded, so no status change" in sl, "no outcome: no status change")
    co = jl(os.path.join(rec, "carry-over.json"))
    st = {x["ref"]: x["state"] for x in co["items"]}
    ok(st == {"PR 102": "deferred", "Issue 104": "agreed-in-direction", "PR 107": "no-outcome-recorded", "PR 103": "not-ready",
              "PR 106": "on-hold", "Issue 105": "not-ready"}, "carry-over states: %s" % st)
    ok({x["ref"] for x in co["leaving"]} == {"PR 101", "PR 108"}, "accepted and declined are leaving, not carried")
    gov = jl(os.path.join(w1, "docket.json"))
    for r in gov["rows"]:
        if r["ref"] == "PR 103":
            r["state"] = "ready"; r["tabled"] = True
    jw(os.path.join(tmp, "gov.json"), gov)
    og2 = jw(os.path.join(tmp, "og2.json"), {"call_date": "2026-12-23", "present": 3, "outcomes": [
        {"ref": "PR 103", "outcome": "accepted", "basis": "async", "next_step": "x", "owner_role": "chair", "due": "2026-12-30", "return_date": None}]})
    sh("record", "--docket", os.path.join(tmp, "gov.json"), "--outcomes", og2, "--out", os.path.join(tmp, "rec-gov"))
    ok("no ADR or mini-PRD status line" in rd(os.path.join(tmp, "rec-gov", "status-lines.md")), "a governance item has no ADR status line")
    ok(rd(os.path.join(rec, "minutes-outcomes.md")) == rd(os.path.join(tmp, "rec1", "minutes-outcomes.md")), "record is stable")

    print("record validation errors")
    dj = os.path.join(w1, "docket.json")
    good = jl(os.path.join(FIX, "outcomes-week1.json"))

    def bad_record(label, mutate, expect):
        o = copy.deepcopy(good)
        mutate(o)
        out = os.path.join(tmp, "rv-" + re.sub(r"\W", "", label))
        p = sh("record", "--docket", dj, "--outcomes", jw(out + ".json", o), "--out", out)
        ok(p.returncode == 1 and expect in p.stderr and not os.path.exists(out), "%s -> exit 1, %r, nothing written" % (label, expect))

    bad_record("outcome not from the list", lambda o: o["outcomes"][0].update(outcome="approved"), "is not one of accepted")
    bad_record("no outcome", lambda o: o["outcomes"][0].pop("outcome"), "is not one of accepted")
    bad_record("basis not from the list", lambda o: o["outcomes"][0].update(basis="gut feeling"), "basis")
    bad_record("no basis", lambda o: o["outcomes"][0].pop("basis"), "basis")
    bad_record("no next step", lambda o: o["outcomes"][0].update(next_step=""), "no next step")
    bad_record("no owner role", lambda o: o["outcomes"][0].pop("owner_role"), "no owner role")
    bad_record("no due date", lambda o: o["outcomes"][0].pop("due"), "due date missing")
    bad_record("bad due date", lambda o: o["outcomes"][0].update(due="30/12/2026"), "due date missing or not")
    bad_record("deferred without return date", lambda o: o["outcomes"][1].update(return_date=None), "needs a return date")
    bad_record("return date not a date", lambda o: o["outcomes"][1].update(return_date="soon"), "return date is not")
    bad_record("return date before the call", lambda o: o["outcomes"][1].update(return_date="2026-12-01"), "before the call")
    bad_record("not on the docket", lambda o: o["outcomes"].append(dict(o["outcomes"][0], ref="PR 999")), "PR 999: not on the docket")
    bad_record("duplicate outcome", lambda o: o["outcomes"].append(dict(o["outcomes"][0])), "more than one outcome")
    bad_record("present missing", lambda o: o.pop("present"), "present")
    bad_record("present not whole", lambda o: o.update(present=4.5), "present")
    bad_record("present boolean", lambda o: o.update(present=True), "present")
    bad_record("present negative", lambda o: o.update(present=-1), "present")
    bad_record("wrong call date", lambda o: o.update(call_date="2026-12-24"), "does not match")
    bad_record("outcomes not a list", lambda o: o.update(outcomes="none"), "must be a list")
    o = copy.deepcopy(good); o["outcomes"][0]["outcome"] = "nope"; o["outcomes"][1].pop("owner_role")
    p = sh("record", "--docket", dj, "--outcomes", jw(os.path.join(tmp, "multi.json"), o), "--out", os.path.join(tmp, "rv-multi"))
    ok(p.stderr.count("docket: PR") >= 2 and "2 problems" in p.stderr, "all errors are listed, not just the first")
    p = sh("record", "--docket", os.path.join(tmp, "missing.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"), "--out", os.path.join(tmp, "rv-x"))
    ok(p.returncode == 1 and "cannot read" in p.stderr, "missing docket.json: exit 1")
    p = sh("record", "--docket", wrong, "--outcomes", os.path.join(FIX, "outcomes-week1.json"), "--out", os.path.join(tmp, "rv-y"))
    ok(p.returncode == 1 and "not a lq-maintainer-agent:docket:v1" in p.stderr, "wrong docket schema: exit 1")
    p = sh("record", "--docket", dj)
    ok(p.returncode == 2, "missing arguments: usage error, exit 2")
    p = sh("nonsense")
    ok(p.returncode == 2, "unknown subcommand: exit 2")
    more(tmp, w1)


# ------------------------------------------------------------ added checks

def leaf_strings(obj, out):
    if isinstance(obj, str):
        out.add(obj)
    elif isinstance(obj, dict):
        for v in obj.values():
            leaf_strings(v, out)
    elif isinstance(obj, list):
        for v in obj:
            leaf_strings(v, out)
    return out


def html_nodes(page):
    page = re.sub(r"<style>.*?</style>", "", page, flags=re.S)
    return [html.unescape(n).strip() for n in re.findall(r">([^<>]+)<", page) if n.strip()]


def md_nodes(text):
    return [re.sub(r"\\(.)", r"\1", l) for l in text.splitlines() if l.strip()]


PLACEHOLDER = re.compile(r"\{([a-z_]+)\}")
SPLIT = re.compile(r"\{[a-z_]+\}")
BASE = [re.compile(x) for x in (r"\d+", r"\d{4}-\d{2}-\d{2}", r"\d{1,2} [A-Z][a-z]+ \d{4}",
                                r"[A-Z][a-z]+ \d{1,2} [A-Z][a-z]+ \d{4}", r"[0-9a-f]{9}")]
PREFIXES = ("html_", "md_", "min_", "log_", "st_")


class Grammar:
    """What the script says by itself, taken from the script (docket.sh --strings):
    its whole templates, with their slots, and its closed word lists. A line of
    a page is accepted only if it is a whole template whose slots are filled by
    text from an item, a number or date, a word from its list, or another
    template. Words and sentences that are not in the script are refused."""

    def __init__(self, values, own):
        d = json.loads(sh("--strings").stdout)
        self.words = set(d["words"])
        self.slots = {k: set(v) for k, v in d["slots"].items()}
        self.values = set(values)
        self.t = [(k, SPLIT.split(v), PLACEHOLDER.findall(v)) for k, v in d["templates"].items()
                  if k.startswith(own) or not k.startswith(PREFIXES)]
        self.memo = {}

    def parses(self, s, lits):
        """Every way to cut s into the literals around the slots."""
        n = len(lits) - 1
        if n == 0:
            if s == lits[0]:
                yield []
            return
        if not (s.startswith(lits[0]) and s.endswith(lits[-1]) and len(s) > len(lits[0]) + len(lits[-1])):
            return
        body = s[len(lits[0]):len(s) - len(lits[-1])]

        def rec(b, k):
            if k == n:
                if b:
                    yield [b]
                return
            lit = lits[k]
            for m in re.finditer(re.escape(lit), b):
                if m.start() == 0:
                    continue
                for tail in rec(b[m.end():], k + 1):
                    yield [b[:m.start()]] + tail

        yield from rec(body, 1)

    def from_template(self, s, keyprefix=""):
        for k, lits, names in self.t:
            if not k.startswith(keyprefix):
                continue
            for caps in self.parses(s, lits):
                if len(caps) == len(names) and all(self.slot(n, c) for n, c in zip(names, caps)):
                    return True
        return False

    def slot(self, name, c):
        if name in self.slots:
            return c in self.slots[name]
        if name in ("n", "r", "h", "num"):
            return c.isdigit()
        if name == "date":
            return any(b.fullmatch(c) for b in BASE[1:4])
        if name.endswith("_t"):
            return self.template_list(c, name[:-2] + "_")
        return self.derivable(c, False)

    def template_list(self, c, keyprefix):
        return self.from_template(c, keyprefix) or any(
            self.template_list(c[:m.start()], keyprefix) and self.template_list(c[m.end():], keyprefix)
            for m in re.finditer("; ", c))

    def derivable(self, s, top):
        key = (s, top)
        if key not in self.memo:
            self.memo[key] = False
            self.memo[key] = self._derivable(s, top)
        return self.memo[key]

    def _derivable(self, s, top):
        s = s.strip()
        if not s:
            return True
        if s in self.values or self.from_template(s):
            return True
        if not top and (s in self.words or any(b.fullmatch(s) for b in BASE)):
            return True
        for m in re.finditer(r"\. ", s):
            if self.derivable(s[:m.start() + 1], True) and self.derivable(s[m.end():], True):
                return True
        if not top:
            for m in re.finditer(r"; |, ", s):
                if self.derivable(s[:m.start()], False) and self.derivable(s[m.end():], False):
                    return True
        return False


def lines_of(path):
    text = rd(path)
    if path.endswith(".html"):
        text = re.sub(r"<style>.*?</style>", "", text, flags=re.S)
        return [html.unescape(n).strip() for n in re.findall(r">([^<>]+)<", text) if n.strip()]
    return [re.sub(r"\\(.)", r"\1", l) for l in text.splitlines() if l.strip()]


def strays(path, grammar):
    return [l for l in lines_of(path) if not grammar.derivable(l, True)]


def more(tmp, w1):
    print("every line of a page is a whole template of the script, filled with item text, numbers, dates or listed words")
    d = json.loads(sh("--strings").stdout)
    ok(len(d["templates"]) > 80 and d["templates"]["nothing"] == "Nothing to report." and "Accepted" in d["words"],
       "--strings lists the templates and the word lists")
    values = set()
    for f in ("items-week1.json", "items-week2.json", "items-hostile.json", "outcomes-week1.json"):
        leaf_strings(jl(os.path.join(FIX, f)), values)
    p, hostile = build(tmp, "h2", items=os.path.join(FIX, "items-hostile.json"))
    pw2, w2 = build(tmp, "m-w2", items=os.path.join(FIX, "items-week2.json"), call="2026-12-30", today="2026-12-28",
                    prev=os.path.join(w1, "docket.json"), prev_out=os.path.join(FIX, "outcomes-week1.json"))
    recs = os.path.join(tmp, "rec-strays")
    sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"), "--out", recs)
    gm, gh = Grammar(values, "md_"), Grammar(values, "html_")
    cases = [(os.path.join(w1, "docket.md"), gm), (os.path.join(w1, "docket.html"), gh), (os.path.join(w2, "docket.md"), gm),
             (os.path.join(w2, "docket.html"), gh), (os.path.join(hostile, "docket.md"), gm), (os.path.join(hostile, "docket.html"), gh),
             (os.path.join(recs, "minutes-outcomes.md"), Grammar(values, "min_")),
             (os.path.join(recs, "decision-log-rows.md"), Grammar(values, "log_")),
             (os.path.join(recs, "status-lines.md"), Grammar(values, "st_"))]
    for f, g in cases:
        left = strays(f, g)
        ok(not left, "every line is the script's own or an item's: %s %s" % (os.path.basename(os.path.dirname(f)) + "/" + os.path.basename(f), left[:2]))
    # the check can fail: the reviewer's sentence, and shorter ones that use only words the script knows
    inject = ["We suggest the committee accepts the oldest ready item first; it should be approved.",
              "PR 101: Accepted.", "PR 101 Accepted", "Accepted.", "Recommended: PR 101", "The committee should accept PR 101."]
    for f, g in cases[:2] + cases[6:]:
        text = rd(f)
        for n, line in enumerate(inject):
            if f.endswith(".html"):
                mutated = text.replace("</main>", "<p>%s</p></main>" % html.escape(line))
            else:
                mutated = text + "\n%s\n" % line
            mp = os.path.join(tmp, "mut%d-%s" % (n, os.path.basename(f)))
            with open(mp, "w", encoding="utf-8") as fh:
                fh.write(mutated)
            ok(strays(mp, g), "an added line is caught in %s: %s" % (os.path.basename(f), line[:40]))
    # and an added sentence inside a line the script wrote
    text = rd(os.path.join(w1, "docket.md")).replace("The chair decides which ready items the call takes.",
                                                       "The chair decides which ready items the call takes. It should be approved.")
    mp = os.path.join(tmp, "mut-tail.md")
    open(mp, "w").write(text)
    ok(strays(mp, gm), "a sentence added to a line the script wrote is caught")
    ok(not strays(os.path.join(hostile, "docket.md"), gm) and not strays(os.path.join(hostile, "docket.html"), gh),
       "hostile item text adds no wording of its own")

    print("pre-reads go into the page")
    base = os.path.join(tmp, "prb")
    os.makedirs(os.path.join(base, "pre-reads"))
    body = "# PR 101: a synthetic ADR\n\n## What happens today\n\nText with <b>markup</b>, a | pipe and ```a fence```.\n"
    with open(os.path.join(base, "pre-reads", "pr-101.md"), "w", encoding="utf-8") as fh:
        fh.write(body)
    with open(os.path.join(base, "pre-reads", "pr-102.md"), "wb") as fh:
        fh.write(b"\xff\xfe not utf-8")
    shutil.copy(os.path.join(FIX, "items-week1.json"), os.path.join(base, "items.json"))
    p, o = build(tmp, "pre-in", items=os.path.join(base, "items.json"))
    pg, md = rd(os.path.join(o, "docket.html")), rd(os.path.join(o, "docket.md"))
    ok(p.returncode == 0 and "<details" in pg and "&lt;b&gt;markup&lt;/b&gt;" in pg and "<b>markup</b>" not in pg,
       "a readable pre-read is in the page, escaped, in a collapsed section (default folder: the one holding items.json)")
    ok("## Pre-read for PR 101" in md and "markup</b>, a | pipe" in md and "Included below" in md, "the same in the Markdown, as a section")
    ok("````\n" + body.strip() + "\n````" in md, "markdown puts it in a fence longer than any run of backticks in it")
    ok("pre-reads/pr-102.md (not included on this page)" in md and md.count("## Pre-read for") == 1,
       "a file that is not text is not included and its path is plain text")
    ok(rows_by_ref(o)["PR 101"]["pre_read_included"] is True and rows_by_ref(o)["PR 102"]["pre_read_included"] is False
       and rows_by_ref(o)["PR 103"]["pre_read_included"] is None, "docket.json says which were included")
    p2, o2 = build(tmp, "pre-in2", items=os.path.join(FIX, "items-week1.json"), extra=("--pre-reads", base))
    ok(p2.returncode == 0 and "## Pre-read for PR 101" in rd(os.path.join(o2, "docket.md")), "--pre-reads says where paths resolve")
    p3, o3 = build(tmp, "pre-in3", items=os.path.join(base, "items.json"))
    ok(rd(os.path.join(o, "docket.html")) == rd(os.path.join(o3, "docket.html")), "same inputs, same bytes with a pre-read")
    for label, val in (("up", "../x.md"), ("deep up", "pre-reads/../../x.md"), ("absolute", "/etc/hosts")):
        its = {"items": [dict(jl(os.path.join(FIX, "items-week1.json"))["items"][0], pre_read=val)]}
        p4, o4 = build(tmp, "pre-out-" + label.replace(" ", ""), items=jw(os.path.join(tmp, "po.json"), its), extra=("--pre-reads", base))
        ok(p4.returncode == 1 and "leaves the pre-read folder" in p4.stderr and not os.path.exists(o4), "%s path is refused, nothing written" % label)
    os.symlink("/etc", os.path.join(base, "pre-reads", "link"))
    its = {"items": [dict(jl(os.path.join(FIX, "items-week1.json"))["items"][0], pre_read="pre-reads/link/hosts")]}
    p4, o4 = build(tmp, "pre-sym", items=jw(os.path.join(tmp, "ps.json"), its), extra=("--pre-reads", base))
    ok(p4.returncode == 1 and "leaves the pre-read folder" in p4.stderr, "a symlink out of the folder is refused")
    p5 = sh("build", "--items", os.path.join(base, "items.json"), "--reconcile", os.path.join(FIX, "reconcile.json"),
            "--call-date", "2026-12-23", "--today", "2026-12-21", "--pre-reads", os.path.join(tmp, "nope"), "--out", os.path.join(tmp, "po5"))
    ok(p5.returncode == 1 and "not a folder" in p5.stderr, "--pre-reads that is not a folder: exit 1")
    its = {"items": [dict(jl(os.path.join(FIX, "items-week1.json"))["items"][0], pre_read="https://example.org/pre-read")]}
    p6, o6 = build(tmp, "pre-url", items=jw(os.path.join(tmp, "pu.json"), its))
    ok('<a href="https://example.org/pre-read"' in rd(os.path.join(o6, "docket.html")), "an https address still works as a link")

    print("record: the drafts say what they are")
    mo = rd(os.path.join(recs, "minutes-outcomes.md"))
    dl = rd(os.path.join(recs, "decision-log-rows.md"))
    ok("decision asked first and then the outcome" in mo and "Outcome: Declined" in mo, "minutes block: the asked comes first, the outcome is its own line")
    ok("Decision column is the decision that was asked at the call" in dl and "asked and not taken" in dl
       and "Do not hand it over as a file" in dl, "decision-log draft: Decision is the decision asked, Status the outcome, and it is not a file")
    ok("Do not hand it over" not in mo and "not a file to hand over at a path that exists" in mo
       and "not a file to hand over at a path that exists" in rd(os.path.join(recs, "status-lines.md")),
       "the minutes block and status lines say they are fragments")
    ok(not re.search(r"\btabl(ed|ing)\b", mo + dl + rd(os.path.join(recs, "status-lines.md")), re.I), "no tabled in the drafts")
    ok(not os.path.exists(os.path.join(recs, "decisions-README.merged.md")), "no merged log unless --log-file is given")

    print("record: --log-file")
    log = os.path.join(FIX, "decisions-README.md")
    orig = open(log, "rb").read()
    out = os.path.join(tmp, "rec-log")
    p = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"),
           "--out", out, "--log-file", log)
    mp = os.path.join(out, "decisions-README.merged.md")
    ok(p.returncode == 0 and os.path.exists(mp), "merged log written (%s)" % p.stderr.strip())
    merged = open(mp, "rb").read()
    new_rows = [l for l in rd(os.path.join(out, "decision-log-rows.md")).splitlines() if l.startswith("| 2026")]
    ml = merged.decode("utf-8").split("\n")
    ol = orig.decode("utf-8").split("\n")
    last_row = max(i for i, l in enumerate(ol) if l.startswith("| 2026"))
    ok(len(new_rows) == 2 and ml[last_row + 1:last_row + 3] == new_rows, "the new rows come directly after the last row of the table")
    rest = ml[:last_row + 1] + ml[last_row + 3:]
    ok(rest == ol and "\n".join(rest).encode("utf-8") == orig, "the merged file minus the inserted lines is the input, byte for byte")
    ok(orig.decode("utf-8").count("Text after the table, kept exactly as it is.") == 1 and ml[-3:] == ol[-3:], "text after the table is untouched")
    ok(os.path.exists(os.path.join(out, "decision-log-rows.md")) and not any(
        rd(os.path.join(out, f)) == merged.decode("utf-8") for f in ("decision-log-rows.md", "status-lines.md", "minutes-outcomes.md")),
       "the fragments stay fragments; the merged file is the only whole file")
    p = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"),
           "--out", os.path.join(tmp, "rec-log2"), "--log-file", log)
    ok(open(os.path.join(tmp, "rec-log2", "decisions-README.merged.md"), "rb").read() == merged, "same inputs, same merged bytes")

    def merged_with(label, data, expect=None):
        src = os.path.join(tmp, "log-" + re.sub(r"\W", "", label))
        with open(src, "wb") as fh:
            fh.write(data)
        o = os.path.join(tmp, "rec-" + re.sub(r"\W", "", label))
        pp = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"),
                "--out", o, "--log-file", src)
        if expect:
            ok(pp.returncode == 1 and expect in pp.stderr and not os.path.exists(o), "%s: exit 1, %r, nothing written" % (label, expect))
            return None
        ok(pp.returncode == 0, "%s: merged (%s)" % (label, pp.stderr.strip()))
        return open(os.path.join(o, "decisions-README.merged.md"), "rb").read()

    crlf = orig.replace(b"\n", b"\r\n")
    m = merged_with("CRLF file", crlf)
    ok(m is not None and m.replace(b"\r\n", b"\n") == merged and m.count(b"\r\n") == m.count(b"\n"), "CRLF file: rows use the file's line endings")
    last = orig.rstrip(b"\n")
    tbl_only = orig[:orig.index(b"\n## Notes")].rstrip(b"\n")
    m = merged_with("table is last, no final newline", tbl_only)
    ok(m is not None and m.startswith(tbl_only + b"\n| 2026-12-23 |") and not m.endswith(b"\n"),
       "no final newline: the file's end is kept and the rows follow the last row")
    swapped = orig.replace(b"| Date | Decision | Canonical record | Minutes | Status |", b"| Date | Decision | Minutes | Canonical record | Status |")
    swapped = re.sub(rb"(?m)^\| (\S+) \| (.*?) \| (ADR .*?|These minutes .*?) \| (\[.*?\]\(.*?\)|\S+) \| (\w+) \|$", rb"| \1 | \2 | \4 | \3 | \5 |", swapped)
    m = merged_with("minutes before canonical record", swapped)
    nl = [l for l in (m or b"").decode("utf-8").split("\n") if l.startswith("| 2026-12-23")]
    ok(len(nl) == 2 and nl[0].split(" | ")[2].startswith("[2026-12-23-weekly]") and nl[0].split(" | ")[3].startswith("ADR 0201"),
       "the table's own column order is used")
    two = open(os.path.join(FIX, "decisions-README-two-tables.md"), "rb").read()
    m = merged_with("a second table follows the log", two)
    tl = two.decode("utf-8").split("\n")
    ml = (m or b"").decode("utf-8").split("\n")
    first_last = max(i for i, l in enumerate(tl) if l.startswith("| 2026-09-27"))
    ok(m is not None and ml[first_last + 1].startswith("| 2026-12-23 |") and ml[first_last + 2].startswith("| 2026-12-23 |")
       and ml[:first_last + 1] + ml[first_last + 3:] == tl and "| Name | Count |" in ml[first_last + 3:first_last + 6],
       "the rows go after the log's last row, not into the second table that follows it")
    merged_with("four columns", b"| Date | Decision | Canonical record | Status |\n|---|---|---|---|\n| 2026-01-01 | x | y | z |\n", "do not fit")
    merged_with("six columns", b"| Date | Decision | Canonical record | Minutes | Status | Extra |\n|---|---|---|---|---|---|\n", "do not fit")
    merged_with("no table", b"# Decision log\n\nNo table here.\n| a | b |\n|---|---|\n", "no table whose header names the decision columns")
    merged_with("not UTF-8", orig + b"\xff\xfe\n", "not valid UTF-8")
    merged_with("no separator", b"| Date | Decision | Canonical record | Minutes | Status |\n| 2026-01-01 | x | y | z | w |\n", "no separator line")
    pp = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", os.path.join(FIX, "outcomes-week1.json"),
            "--out", os.path.join(tmp, "rec-nolog"), "--log-file", os.path.join(tmp, "missing-log.md"))
    ok(pp.returncode == 1 and "cannot read the decision log" in pp.stderr, "an unreadable log file: exit 1")
    only_def = jw(os.path.join(tmp, "o-def.json"), {"call_date": "2026-12-23", "present": 4, "outcomes": [
        {"ref": "PR 102", "outcome": "deferred", "basis": "vote", "next_step": "x", "owner_role": "chair", "due": "2026-12-30", "return_date": "2027-01-20"}]})
    pp = sh("record", "--docket", os.path.join(w1, "docket.json"), "--outcomes", only_def, "--out", os.path.join(tmp, "rec-nonew"), "--log-file", log)
    ok(pp.returncode == 0 and not os.path.exists(os.path.join(tmp, "rec-nonew", "decisions-README.merged.md")),
       "nothing accepted or declined: no rows to add, no merged file")

    print("help, rules and the skill agree")
    h = sh("--help").stdout
    ok(not re.search(r"\btabl(ed|ing)\b", h, re.I) and "contract 2" not in h, "help: no tabled, no contract numbers")
    ok("Inputs: items.json, reconcile.json (from reconcile-record.sh), and optionally" in h, "help names the inputs plainly")
    ok("--log-file PATH" in h and "--pre-reads DIR" in h and "--strings" in h and "--recorded REF,REF" in h, "help shows the new flags")
    ok("agreed-in-direction (Agreed in direction)" in h, "help shows the outcome token beside its plain words")
    ok("contract 2.2" not in rd(os.path.join(FIX, "README.md")) and "as `reconcile-record.sh` writes it" in rd(os.path.join(FIX, "README.md")),
       "fixture README: no internal contract number")
    rules = rd("rules/committee.md")
    skill = rd("skills/committee-prep/SKILL.md")
    pre = rd("templates/pre-read.md")
    ok(not re.search(r"\btabl(ed|ing)\b|\bto table\b|\btable it\b", rules + skill + pre, re.I), "no tabled, tabling or to table in rules, skill or pre-read template")
    cm06 = re.sub(r"\s+", " ", re.search(r"\*\*CM-06.*?(?=\n- \*\*CM-07)", rules, re.S).group(0))
    cm12 = re.sub(r"\s+", " ", re.search(r"\*\*CM-12.*?(?=\n- \*\*CM-13)", rules, re.S).group(0))
    ok("written by the author in the header" not in cm06 and "Summary section" in cm06 and "mini-PRD" in cm06
       and "header" not in cm12 and "CM-06 says it is" in cm12,
       "CM-06 and CM-12 say where the decision sentence is in an ADR and a mini-PRD")
    ok("--kind adr" in skill and "--kind mini-prd" in skill, "the skill always passes the kind to the ADR check")
    step11 = re.search(r"## Step 11.*?(?=\n## Step 12)", skill, re.S).group(0)
    ok("for each record draft" not in step11.lower() and "--replace <log path>" in step11 and "community:decision-log" in skill
       and "decisions-README.merged.md" in step11 and "--log-file" in skill, "step 11 hands over only the merged log, with --replace")
    step7 = re.search(r"## Step 7.*?(?=\n## Step 8)", skill, re.S).group(0)
    ok("--recorded" in step7 and "--previous" in step7 and '"recorded": true' not in skill, "step 7 passes --recorded, set only by the person")
    ok("Step 11" in skill and re.search(r"fragment", step11) and "never" in step11.lower(), "step 11 says a fragment is never handed over as a file")
    step9 = re.search(r"## Step 9.*?(?=\n## Step 10)", skill, re.S).group(0)
    ok("Never map a phrase" in step9 and "is asked back" in step9 and "agreed-in-direction" in step9,
       "step 9: outcomes are taken only as one of the four words, anything else is asked back, never mapped")
    ok("the right word is" not in step9, "step 9 no longer maps a phrase to an outcome")
    cm24 = re.search(r"\*\*CM-24.*?(?=\n- \*\*CM-25)", rules, re.S).group(0)
    ok("fragment" in cm24 and "never" in cm24, "CM-24 says a fragment is never handed over as a file")
    cm02 = re.sub(r"\s+", " ", re.search(r"\*\*CM-02.*?(?=\n- \*\*CM-03)", rules, re.S).group(0))
    ok("a status line or a minutes block as a draft" in cm02 and "status line" not in cm24.split("The status lines")[0].split("link.")[-1],
       "CM-02 and CM-24 agree: only the log goes as a bundle, status lines and minutes are drafts")
    ok("hand-over command, and the status lines and minutes block as drafts" in re.sub(r"\s+", " ", skill),
       "the skill's own description says the same")
    ok("Decided, record not yet written" in rules, "CM-22 names the section for a decided item whose record is not written")


if __name__ == "__main__":
    sys.exit(main())

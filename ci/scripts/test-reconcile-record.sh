#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-reconcile-record: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/reconcile-record.sh.

Deterministic and offline. Reads synthetic record.json fixtures from
ci/fixtures/reconcile-record/ (invented ADR numbers 0101 to 0120).
Covers: one fixture per finding kind, a clean record with zero findings,
the seven-accepted pattern, --text, --index determinism, --next-number,
--fail-on, and every fail-closed mode.

Run from the repo root: sh ci/scripts/test-reconcile-record.sh
"""
import json
import os
import subprocess
import sys
import tempfile

SCRIPT = "skills/triage/scripts/reconcile-record.sh"
FIX = "ci/fixtures/reconcile-record"
checks = failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def run(*args):
    p = subprocess.run(["sh", SCRIPT] + list(args), capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def findings(name, tmp):
    out = os.path.join(tmp, name + ".out.json")
    rc, _, err = run("--record", "%s/%s.json" % (FIX, name), "--out", out)
    assert rc == 0, (name, rc, err)
    return json.load(open(out))


def main():
    print("reconcile-record.sh")
    tmp = tempfile.mkdtemp()

    d = findings("clean", tmp)
    ok(d["findings"] == [] and d["counts"] == {}, "clean record: zero findings")
    ok(d["schema"] == "lq-maintainer-agent:reconcile:v1", "output schema")
    ok(d["record"] == {"canon_commit": "a" * 40, "community_commit": "b" * 40}, "output names both pinned commits")
    rc, out, _ = run("--record", FIX + "/clean.json", "--text")
    ok(rc == 0 and "No findings." in out and "a" * 40 in out and "b" * 40 in out, "clean --text states commits and no findings")
    ok(out.index("a" * 40) < out.index("No findings."), "--text states commits first")

    def kinds(name):
        return [(f["kind"], f["adr"], f["detail_code"]) for f in findings(name, tmp)["findings"]]

    ok(kinds("accepted-without-log-row") == [("accepted-without-log-row", "0103", "no-date")], "accepted-without-log-row (undated ADR -> no-date)")
    ok(kinds("accepted-date-not-in-minutes") == [
        ("accepted-date-not-in-minutes", "0104", "minutes-do-not-mention"),
        ("accepted-date-not-in-minutes", "0105", "minutes-record-no-acceptances")], "accepted-date-not-in-minutes: both codes")
    f = findings("accepted-date-not-in-minutes", tmp)["findings"][0]
    ok(f["refs"] == ["docs/adr/0104-topic-0104.md", "meetings/2026-09-10-weekly/notes.md"], "date finding refs: ADR path and meeting path")
    ok(kinds("log-row-without-merged-adr") == [("log-row-without-merged-adr", "0106", "no-adr-file")], "log-row-without-merged-adr")
    f = findings("log-row-without-merged-adr", tmp)["findings"][0]
    ok(f["refs"][0] == "decisions:row:1", "log row ref form decisions:row:N")
    ok(kinds("duplicate-number") == [("duplicate-number", "0107", "same-number")], "duplicate-number: one finding per number")
    ok(len(findings("duplicate-number", tmp)["findings"][0]["refs"]) == 2, "duplicate-number refs both paths")
    ok(kinds("provisional-number") == [
        ("provisional-number", None, "row-marked-provisional"),
        ("provisional-number", "0108", "row-marked-provisional")], "provisional-number, with and without a named number")
    ok(sorted(kinds("proposed-but-cited")) == [
        ("proposed-but-cited", "0109", "log-row-accepted"),
        ("proposed-but-cited", "0110", "cited-by-accepted-adr")], "proposed-but-cited: log row and accepted ADR")
    ok(kinds("status-unknown") == [("status-unknown", "0112", "unnormalised")], "status-unknown")
    ok(kinds("no-deciding-body") == [("no-deciding-body", "0113", "no-body")], "no-deciding-body")

    # seven ADRs accepted on one date; minutes record none; no later row
    d = findings("seven-accepted", tmp)
    ok(d["counts"].get("accepted-without-log-row") == 7, "seven-accepted: 7 without log row")
    ok(d["counts"].get("accepted-date-not-in-minutes") == 7, "seven-accepted: 7 date not in minutes")
    ok(all(f["detail_code"] == "minutes-record-no-acceptances" for f in d["findings"] if f["kind"] == "accepted-date-not-in-minutes"),
       "seven-accepted: minutes record no acceptances")
    rc, out, _ = run("--record", FIX + "/seven-accepted.json", "--text")
    ok("ADR 0114: header says Accepted 2026-10-04; minutes of 2026-10-04 record no acceptances; no log row" in out,
       "--text states what each source says")
    ok("accepted-without-log-row (7)" in out and "accepted-date-not-in-minutes (7)" in out, "--text groups by kind with counts")
    ok("?" not in out and "should" not in out.lower() and "recommend" not in out.lower(), "--text words no question or recommendation")

    # findings carry no prose from the record
    raw = open(os.path.join(tmp, "seven-accepted.out.json")).read()
    ok("Topic 0114" not in raw and "Accepted" not in raw, "reconcile.json copies no prose from the record")
    ok(raw == open(os.path.join(tmp, "seven-accepted.out.json")).read(), "stable read")

    # accepted-without-log-row split by detail_code
    def codes(name):
        return [(f["adr"], f["detail_code"]) for f in findings(name, tmp)["findings"] if f["kind"] == "accepted-without-log-row"]
    ok(codes("awlr-predates-log") == [("0102", "predates-log")], "split: predates-log")
    ok(codes("awlr-no-date") == [("0102", "no-date")], "split: no-date")
    ok(codes("awlr-no-row") == [("0102", "no-row"), ("0103", "no-row")], "split: no-row (on the first row date, and after it)")
    ok(("0102", "no-row") in codes("awlr-no-dated-rows"), "split: dated ADR with no dated rows is no-row")
    d = findings("awlr-mixed", tmp)
    ok(d["counts"]["accepted-without-log-row"] == 3, "counts stay keyed by kind")
    ok(d["detail_counts"].get("accepted-without-log-row:no-row") == 1 and d["detail_counts"].get("accepted-without-log-row:predates-log") == 1
       and d["detail_counts"].get("accepted-without-log-row:no-date") == 1 and "log-row-without-merged-adr:no-adr-file" not in d["detail_counts"],
       "detail_counts keyed kind:detail_code, non-zero only")
    rc, out, _ = run("--record", FIX + "/awlr-mixed.json", "--text")
    L = out.splitlines()
    i = L.index("accepted-without-log-row (3)")
    ok(L[i + 1] == "accepted since the log began, with no row (1)" and L[i + 2].startswith("- ADR 0104"), "--text: no-row listed first, with its count")
    ok("accepted before the log began on 2026-09-10 (1)" in L and "no acceptance date in the file (1)" in L, "--text: plain-word sub-counts")
    ok(L.index("accepted before the log began on 2026-09-10 (1)") > L.index("accepted since the log began, with no row (1)"), "--text: predates after no-row")
    rc, out, _ = run("--record", FIX + "/awlr-no-dated-rows.json", "--text")
    ok("the record has no dated log rows" in out and "?" not in out, "--text: no dated rows wording")

    # --index
    rc, a, _ = run("--record", FIX + "/index.json", "--index")
    rc2, b, _ = run("--record", FIX + "/index.json", "--index")
    ok(rc == 0 and a == b, "--index is deterministic (same bytes)")
    lines = a.splitlines()
    ok(lines[0].startswith("| Number | Title | Status | Decided on | Decision record |"), "--index header row")
    nums = [l.split("|")[1].strip()[1:5] for l in lines[2:]]
    ok(nums == ["0101", "0102", "0103", "0103"], "--index sorted by number, duplicates both shown")
    ok(sum("(duplicate number)" in l for l in lines) == 2, "--index marks both duplicates")
    ok("none recorded" in a and "[minutes](https://example.invalid/m/1)" in a, "--index decision record: link or none recorded")
    ok("Superseded by 0103" in a and "Supersedes 0102" in a, "--index supersession cell")
    ok("Pipe \\| title" in a, "--index escapes pipes in titles")

    # --next-number
    rc, out, _ = run("--record", FIX + "/seven-accepted.json", "--next-number")
    ok(rc == 0 and out == "0121\n", "--next-number is max + 1, four digits")
    rc, out, _ = run("--record", FIX + "/log-row-without-merged-adr.json", "--next-number")
    ok(out == "0107\n", "--next-number counts numbers named only in log rows")

    for name, want, src in (("next-max-in-file", "0111", "file"), ("next-max-in-log-row", "0126", "log row 7"),
                            ("next-max-in-provisional-row", "0132", "log row 9")):
        rc, out, err = run("--record", "%s/%s.json" % (FIX, name), "--next-number")
        ok(rc == 0 and out == want + "\n" and err.strip().endswith("held by " + src) and len(err.strip().splitlines()) == 1,
           "--next-number %s -> %s (stderr: %s)" % (name, want, src))

    # newer pull shapes: null cells, new keys, unknown keys
    rc, out, err = run("--record", FIX + "/newer-shapes.json", "--out", os.path.join(tmp, "newer.json"), "--text")
    ok(rc == 0 and "Traceback" not in err, "newer-shapes record: --text runs without raising")
    rc, out, err = run("--record", FIX + "/newer-shapes.json", "--index")
    ok(rc == 0 and "untitled" in out, "newer-shapes record: --index tolerates null title and supersedes")
    rc, out, err = run("--record", FIX + "/newer-shapes.json", "--next-number")
    ok(rc == 0 and out == "0103\n", "newer-shapes record: --next-number tolerates null cells")
    nd = json.load(open(os.path.join(tmp, "newer.json")))
    ok(any(f["kind"] == "provisional-number" and f["adr"] == "0102" for f in nd["findings"]), "newer-shapes: provisional row with null cells still found")

    # --fail-on
    rc, _, _ = run("--record", FIX + "/duplicate-number.json", "--fail-on", "duplicate-number", "--text")
    ok(rc == 3, "--fail-on matching kind exits 3")
    rc, _, _ = run("--record", FIX + "/duplicate-number.json", "--fail-on", "status-unknown,no-deciding-body", "--text")
    ok(rc == 0, "--fail-on other kinds exits 0")
    rc, _, _ = run("--record", FIX + "/clean.json", "--fail-on", "duplicate-number", "--text")
    ok(rc == 0, "--fail-on with a clean record exits 0")
    rc, _, _ = run("--record", FIX + "/clean.json", "--fail-on", "not-a-kind", "--text")
    ok(rc == 2, "--fail-on unknown kind is a usage error")
    rc, _, _ = run("--record", FIX + "/duplicate-number.json")
    ok(rc == 2, "no output mode is a usage error")
    rc, _, _ = run("--record", FIX + "/clean.json", "--text", "--index")
    ok(rc == 2, "two stdout modes is a usage error")
    rc, _, _ = run("--text")
    ok(rc == 2, "missing --record is a usage error")
    rc, _, _ = run("--record", FIX + "/clean.json", "--bogus")
    ok(rc == 2, "unknown flag is a usage error")

    # fail closed: exit 1, one-line reason, nothing written, nothing on stdout
    for name in ("wrong-schema", "missing-key", "missing-adr-status", "missing-commit", "not-json"):
        out = os.path.join(tmp, "x-" + name + ".json")
        rc, so, se = run("--record", "%s/%s.json" % (FIX, name), "--out", out, "--text")
        ok(rc == 1 and so == "" and not os.path.exists(out) and len(se.strip().splitlines()) == 1,
           "fail closed: %s (exit 1, one line, nothing written)" % name)
    out = os.path.join(tmp, "x-missing.json")
    rc, so, se = run("--record", FIX + "/nope.json", "--out", out)
    ok(rc == 1 and not os.path.exists(out), "fail closed: record file missing")
    rc, so, se = run("--record", FIX + "/clean.json", "--out", os.path.join(tmp, "no-dir", "o.json"))
    ok(rc == 1, "fail closed: unwritable --out")

    h = subprocess.run(["sh", SCRIPT, "--help"], capture_output=True, text=True)
    ok(h.returncode == 0 and "reconcile-record.sh" in h.stdout, "--help works")

    print("%d checks, %d failed" % (checks, failed))
    if failed:
        print("reconcile-record tests FAILED")
        return 1
    print("all reconcile-record tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

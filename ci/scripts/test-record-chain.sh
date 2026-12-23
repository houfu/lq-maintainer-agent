#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-record-chain: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""The record tools, chained: pull -> reconcile -> ADR check -> docket.

Each tool has its own test against a hand-written stand-in for the tool
before it. This test runs the real output of each into the next, so a
change to one tool's output that its neighbour cannot read fails here.

Offline and deterministic. It builds two throwaway git repositories from
the synthetic fixtures under ci/fixtures/pull-record/ and runs:

  pull-record.sh        -> record.json
  reconcile-record.sh   -> reconcile.json, the plain list, the index, the
                           next free number
  check-adr.sh --record -> one total line, no crash on the pulled record
  docket.sh build       -> a docket whose counts and pins are the ones the
                           earlier steps produced
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPTS = os.path.join(ROOT, "skills", "triage", "scripts")
FIX = os.path.join(ROOT, "ci", "fixtures")
checks = failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def git(d, *a):
    env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null",
               GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.org",
               GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.org")
    return subprocess.run(["git", "-C", d, "-c", "commit.gpgsign=false"] + list(a),
                          capture_output=True, text=True, check=True, env=env).stdout.strip()


def make_repo(tmp, name, src):
    d = os.path.join(tmp, name)
    shutil.copytree(src, d)
    git(d, "init", "-q", "-b", "main")
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "one")
    return d, git(d, "rev-parse", "HEAD")


def run(script, *args):
    return subprocess.run(["sh", os.path.join(SCRIPTS, script)] + list(args),
                          capture_output=True, text=True)


def main():
    tmp = tempfile.mkdtemp(prefix="test-record-chain-")
    try:
        chain(tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


def chain(tmp):
    canon, canon_sha = make_repo(tmp, "canon", os.path.join(FIX, "pull-record", "canon"))
    community, community_sha = make_repo(tmp, "community", os.path.join(FIX, "pull-record", "community"))
    record = os.path.join(tmp, "record.json")

    print("pull")
    p = run("pull-record.sh", "--canon-dir", canon, "--canon-ref", "main",
            "--community-dir", community, "--community-ref", "main", "--out", record)
    ok(p.returncode == 0 and os.path.exists(record), "pull exits 0 and writes record.json (%s)" % p.stderr.strip()[-200:])
    if not os.path.exists(record):
        return
    rec = json.load(open(record))
    ok(rec["canon"]["commit"] == canon_sha and rec["community"]["commit"] == community_sha,
       "both pins are the commits that were read")

    print("reconcile reads the pulled record")
    recon = os.path.join(tmp, "reconcile.json")
    p = run("reconcile-record.sh", "--record", record, "--out", recon)
    ok(p.returncode == 0 and os.path.exists(recon), "reconcile exits 0 (%s)" % p.stderr.strip()[-200:])
    if not os.path.exists(recon):
        return
    rc = json.load(open(recon))
    ok(rc.get("schema") == "lq-maintainer-agent:reconcile:v1" and isinstance(rc.get("counts"), dict)
       and sum(rc["counts"].values()) == len(rc["findings"]), "counts add up to the findings")
    ok(all(re.match(r"^[a-z-]+:[a-z-]+$", k) for k in rc.get("detail_counts", {})), "detail counts are keyed kind:detail")
    ok(len(rc["findings"]) > 0, "the fixture record has disagreements to find")
    for flag in ("--text", "--index"):
        p = run("reconcile-record.sh", "--record", record, flag)
        ok(p.returncode == 0 and p.stdout.strip() and "Traceback" not in p.stderr, "reconcile %s prints" % flag)
    p = run("reconcile-record.sh", "--record", record, "--next-number")
    ok(p.returncode == 0 and re.match(r"^\d{4}$", p.stdout.strip() or ""), "next free number is four digits")
    highest = max(int(a["number"]) for a in rec["adrs"] if str(a.get("number") or "").isdigit())
    ok(int(p.stdout.strip() or 0) > highest, "next free number is above every ADR file's number")

    print("the ADR check reads the pulled record")
    adr_dir = os.path.join(canon, "docs", "adr")
    p = run("check-adr.sh", "--all", adr_dir, "--legacy", "--record", record)
    last = (p.stdout.strip().splitlines() or [""])[-1]
    ok(p.returncode == 1 and last == "total: 28 checks, 5 fail, 23 warn" and "Traceback" not in p.stderr,
       "check-adr --all --record: exit 1 and the total line the fixture gives (exit %d, %r)" % (p.returncode, last))
    ok(sum(1 for l in p.stdout.splitlines() if l.startswith("fail ")) == 5, "the five failures are the five the fixture has")
    ok(any(l.startswith(("ok record-", "warn record-", "fail record-")) for l in p.stdout.splitlines()),
       "the record checks ran")

    print("the ADR check, told the kind, on a file read without a checkout")
    mini = ("# A synthetic proposal\n\n- **Decision:** Proposed (2026-12-01)\n- **Delivery:** not open\n- **Owner:** maintainer\n"
            "- **Linked issue:** n/a\n- **Related ADRs:** n/a\n- **Decision record:** n/a\n- **Effort:** small\n"
            "- **Contributor profile:** anyone\n\n## Problem\n\nA.\n")
    tmpfile = os.path.join(tmp, "read-without-checkout.md")
    open(tmpfile, "w").write(mini)
    p = run("check-adr.sh", tmpfile)
    ok(p.returncode == 1 and "field-status" in p.stdout, "without --kind a mini-PRD at a temporary path is checked as an ADR and fails (exit %d)" % p.returncode)
    p = run("check-adr.sh", tmpfile, "--kind", "mini-prd")
    ok(p.returncode == 0 and p.stdout.strip().splitlines()[-1] == "total: 12 checks, 0 fail, 0 warn",
       "with --kind mini-prd the same file passes: exit 0 and 12 checks, 0 fail, 0 warn (%r)" % p.stdout.strip().splitlines()[-1])
    p = run("check-adr.sh", tmpfile, "--kind", "adr")
    ok(p.returncode == 1, "with --kind adr the same file fails")

    print("the docket reads the reconcile output")
    out = os.path.join(tmp, "docket")
    p = run("docket.sh", "build", "--items", os.path.join(FIX, "docket", "items-week1.json"),
            "--reconcile", recon, "--call-date", "2026-12-23", "--today", "2026-12-23", "--out", out)
    ok(p.returncode == 0, "docket build exits 0 on the real reconcile output (%s)" % p.stderr.strip()[-200:])
    if p.returncode != 0:
        return
    d = json.load(open(os.path.join(out, "docket.json")))
    ok(d["reconcile"] == {k: v for k, v in rc["counts"].items() if v}, "the docket carries the reconcile counts unchanged")
    md = open(os.path.join(out, "docket.md")).read()
    ok(canon_sha[:9] in md and community_sha[:9] in md, "the docket states both pins")
    ok(" of kind \u201c" not in md, "every finding kind has plain words on the docket")

    print("the merged decision log is read back by the pull step")
    outcomes = os.path.join(FIX, "docket", "outcomes-week1.json")
    clog = os.path.join(community, "decisions", "README.md")
    rec_out = os.path.join(tmp, "rec-chain")
    p = run("docket.sh", "record", "--docket", os.path.join(out, "docket.json"), "--outcomes", outcomes, "--out", rec_out,
            "--log-file", clog)
    ok(p.returncode == 1 and "do not fit" in p.stderr and not os.path.exists(rec_out),
       "the pull-record fixture log ends in a four-column table: refused, nothing written (%s)" % p.stderr.strip()[-120:])
    # a log whose one table has the five columns: add the rows, then pull it again
    comm2, _ = make_repo(tmp, "community2", os.path.join(FIX, "pull-record", "community"))
    good = open(os.path.join(FIX, "docket", "decisions-README.md")).read()
    open(os.path.join(comm2, "decisions", "README.md"), "w").write(good)
    git(comm2, "add", "-A")
    git(comm2, "commit", "-q", "-m", "two")
    rec_a = os.path.join(tmp, "record-a.json")
    p = run("pull-record.sh", "--canon-dir", canon, "--canon-ref", "main", "--community-dir", comm2, "--community-ref", "main", "--out", rec_a)
    ok(p.returncode == 0, "pull reads the five-column log (%s)" % p.stderr.strip()[-120:])
    before = len(json.load(open(rec_a))["decisions"])
    p = run("docket.sh", "record", "--docket", os.path.join(out, "docket.json"), "--outcomes", outcomes, "--out", rec_out,
            "--log-file", os.path.join(comm2, "decisions", "README.md"))
    ok(p.returncode == 0 and os.path.exists(os.path.join(rec_out, "decisions-README.merged.md")), "merged log written (%s)" % p.stderr.strip()[-120:])
    open(os.path.join(comm2, "decisions", "README.md"), "wb").write(open(os.path.join(rec_out, "decisions-README.merged.md"), "rb").read())
    git(comm2, "add", "-A")
    git(comm2, "commit", "-q", "-m", "three")
    rec_b = os.path.join(tmp, "record-b.json")
    p = run("pull-record.sh", "--canon-dir", canon, "--canon-ref", "main", "--community-dir", comm2, "--community-ref", "main", "--out", rec_b)
    after = json.load(open(rec_b))["decisions"]
    ok(p.returncode == 0 and len(after) == before + 2 and [r["date"] for r in after[-2:]] == ["2026-12-23", "2026-12-23"]
       and all(r["minutes_path"] and r["status_raw"] for r in after[-2:]),
       "the pull step reads the two new rows with their minutes link and status (%d rows before, %d after)" % (before, len(after)))



if __name__ == "__main__":
    sys.exit(main())

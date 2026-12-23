#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-pull-record: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/pull-record.sh (rules/pull.md PL-01..PL-09).

Offline and deterministic. The fixtures under ci/fixtures/pull-record/ are
plain files; this test copies them into throwaway git repositories in a
temp directory, commits them, and runs the script against those. The `gh`
path is tested with a stub `gh` on PATH that answers from the same repos
and logs every call, so the test can prove the calls are read-only.

Properties under test: the three ADR header shapes, shared numbers,
number ranges, provisional and minutes-only rows, minutes that record no
acceptances, folder mini-PRDs (annex files are not mini-PRDs), pin
correctness (a later commit is not read), the gh path, and every
fail-closed mode (no output file on failure).

Run from the repo root: sh ci/scripts/test-pull-record.sh
"""

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile

SCRIPT = os.path.abspath("skills/triage/scripts/pull-record.sh")
FIX = os.path.abspath("ci/fixtures/pull-record")
checks = 0
failed = 0

GH_STUB = r'''#!/usr/bin/env python3
import base64, json, os, subprocess, sys
args = sys.argv[1:]
with open(os.environ["GH_STUB_LOG"], "a") as f:
    f.write(" ".join(args) + "\n")
if os.environ.get("GH_STUB_FAIL"):
    sys.stderr.write("stub failure\n"); sys.exit(1)
repos = json.loads(os.environ["GH_STUB_REPOS"])
if len(args) != 2 or args[0] != "api":
    sys.stderr.write("stub: unexpected gh invocation\n"); sys.exit(1)
ep = args[1].split("?")[0].split("/")
d = repos[ep[1] + "/" + ep[2]]
def git(*a):
    return subprocess.run(["git", "-C", d] + list(a), capture_output=True, text=True, check=True).stdout
if ep[3] == "commits":
    ref = "/".join(ep[4:])
    sha = git("rev-parse", "--verify", ref + "^{commit}").strip()
    print(json.dumps({"sha": sha}))
elif ep[3] == "git" and ep[4] == "trees":
    out = git("ls-tree", "-r", ep[5])
    tree = []
    for line in out.splitlines():
        meta, path = line.split("\t", 1)
        tree.append({"path": path, "type": meta.split()[1], "sha": meta.split()[2]})
    print(json.dumps({"tree": tree, "truncated": bool(os.environ.get("GH_STUB_TRUNCATED"))}))
elif ep[3] == "git" and ep[4] == "blobs":
    raw = subprocess.run(["git", "-C", d, "cat-file", "blob", ep[5]], capture_output=True, check=True).stdout
    print(json.dumps({"encoding": "base64", "content": base64.b64encode(raw).decode()}))
else:
    sys.exit(1)
'''


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def git(d, *a):
    return subprocess.run(
        ["git", "-C", d, "-c", "commit.gpgsign=false", "-c", "tag.gpgsign=false"] + list(a),
        capture_output=True, text=True, check=True,
        env=dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null", GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.org",
                 GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.org"),
    ).stdout.strip()


def make_repo(tmp, name, src, remote_url):
    d = os.path.join(tmp, name)
    shutil.copytree(src, d)
    git(d, "init", "-q", "-b", "main")
    git(d, "add", "-A")
    git(d, "commit", "-q", "-m", "one")
    git(d, "remote", "add", "legalquants", remote_url)
    git(d, "remote", "add", "origin", "https://example.org/fork-owner/fork.git")
    sha = git(d, "rev-parse", "HEAD")
    git(d, "update-ref", "refs/remotes/legalquants/main", sha)
    return d, sha


def run(args, env=None, cwd=None):
    e = dict(os.environ, PULL_RECORD_NOW="2026-12-23T08:00:00Z")
    e.update(env or {})
    return subprocess.run(["sh", SCRIPT] + args, capture_output=True, text=True, env=e, cwd=cwd)


def main():
    tmp = tempfile.mkdtemp(prefix="pull-record-test-")
    try:
        canon, canon_sha = make_repo(tmp, "canon", os.path.join(FIX, "canon"),
                                     "https://github.com/LegalQuants/lq-ai.git")
        comm, comm_sha = make_repo(tmp, "community", os.path.join(FIX, "community"),
                                   "git@github.com:LegalQuants/lq-ai-community.git")
        out = os.path.join(tmp, "out", "record.json")

        # ---- default remote discovery (RT-10): origin is a fork, `legalquants` is canon
        p = run(["--canon-dir", canon, "--community-dir", comm, "--out", out])
        ok(p.returncode == 0, "default refs resolve through the remote whose URL names the repo")
        rec = json.load(open(out))
        ok(rec["schema"] == "lq-maintainer-agent:record:v1", "schema marker")
        ok(rec["canon"]["commit"] == canon_sha and rec["canon"]["ref"] == "legalquants/main",
           "canon pin is the 40-hex commit read, ref recorded")
        ok(rec["community"]["commit"] == comm_sha and len(rec["community"]["commit"]) == 40,
           "community pin recorded (lq-ai-community is not mistaken for lq-ai)")
        ok(rec["generated_at"] == "2026-12-23T08:00:00Z", "generated_at")
        ok("ADRs 8" in p.stderr and "decision rows 11" in p.stderr and "meetings 3" in p.stderr, "stderr summary")

        adrs = {}
        for a in rec["adrs"]:
            adrs.setdefault(a["number"], []).append(a)

        # ---- the three header shapes
        a = adrs["0101"][0]
        ok(a["header_shape"] == "bold-lines" and a["status"] == "Accepted", "bold-lines shape, Accepted")
        ok(a["status_date"] == "2026-09-20" and a["decided_on"] == "2026-09-20", "status date and decided_on")
        ok(a["minutes_link"] == "meetings/2026-09-20-weekly/notes.md", "minutes link extracted")
        ok(a["owner_present"] is True and a["deciding_body_present"] is True, "owner and deciding body present")
        ok(a["title"] == "Synthetic bold-lines record", "title without ADR prefix")
        ok(a["status_raw"].startswith("Accepted (2026-09-20)"), "status_raw kept")
        b = adrs["0102"][0]
        ok(b["header_shape"] == "bullet-list" and b["status"] == "Proposed" and b["decided_on"] is None,
           "bullet-list shape, Proposed has no decided_on")
        ok(b["status_date"] == "2026-10-18" and b["deciding_body_present"] is False, "bullet: date, no body")
        c = adrs["0103"][0]
        ok(c["header_shape"] == "plain" and c["status"] == "Accepted" and c["status_date"] == "2026-09-21",
           "plain shape, date from 'on <date>'")
        ok(c["deciding_body_present"] is True and c["owner_present"] is False, "plain: maintainer is the body; no owner")

        # ---- duplicates, unknowns, supersession
        ok(len(adrs["0104"]) == 2 and {x["path"] for x in adrs["0104"]} ==
           {"docs/adr/0104-first.md", "docs/adr/0104-second.md"}, "two files with one number: both emitted")
        second = [x for x in adrs["0104"] if x["path"].endswith("second.md")][0]
        ok(second["status"] == "Superseded" and second["superseded_by"] == ["0105"], "Superseded by ADR 0105")
        u = adrs["0105"][0]
        ok(u["status"] == "Unknown" and u["status_raw"].startswith("Scope question settled"),
           "unparseable status is Unknown, raw kept (continuation line joined)")
        ok("implementation awaits review" in u["status_raw"], "status paragraph joined")
        n = adrs["0106"][0]
        ok(n["status"] == "Unknown" and n["status_raw"] is None and n["header_shape"] is None, "no status line")
        s = adrs["0107"][0]
        ok(s["supersedes"] == ["0099", "0101"], "supersedes list")
        ok(s["deciding_body_present"] is True, "named body (Steering Board)")
        ok(not any(x["path"].endswith("README.md") for x in rec["adrs"]), "adr README is not an ADR")
        ok(len(rec["adrs"]) == 8, "eight ADR files")
        ok([x["number"] for x in rec["adrs"]] == sorted(x["number"] for x in rec["adrs"]), "ADRs sorted")

        # ---- mini-PRDs
        prds = {m["path"]: m for m in rec["mini_prds"]}
        base = "docs/contribute/mini-prds/"
        ok(set(prds) == {base + "alpha.md", base + "beta/README.md", base + "delta.md", base + "epsilon/README.md"},
           "single file and folder README are mini-PRDs; annex, folder without README, index are not")
        al = prds[base + "alpha.md"]
        ok(al["status"] == "Accepted" and al["owner_present"] and al["linked_issue_present"], "alpha fields")
        be = prds[base + "beta/README.md"]
        ok(be["status"] == "Proposed" and not be["owner_present"] and not be["linked_issue_present"], "beta fields")

        de = prds[base + "delta.md"]
        ok(de["header_shape"] == "blockquote" and de["status"] == "Proposed" and "continue the status line" in de["status_raw"],
           "blockquote mini-PRD header: bold value normalised, continuation joined")
        ok(de["mentor_present"] is True and de["owner_present"] is False, "Mentor is not an owner")
        ep = prds[base + "epsilon/README.md"]
        ok(ep["header_shape"] == "table" and ep["status"] == "Accepted" and ep["owner_present"] and ep["mentor_present"]
           and ep["linked_issue_present"], "table mini-PRD header")
        ok(al["mentor_present"] is False, "no mentor field, mentor_present false")

        # ---- decision log
        d = {r["row"]: r for r in rec["decisions"]}
        ok(len(d) == 11 and sorted(d) == list(range(1, 12)), "eleven rows across blocks, repeated headers and a four-column block, in file order")
        ok(d[1]["date"] == "2026-09-20" and d[1]["adr_numbers"] == ["0101"] and d[1]["pr_numbers"] == [501],
           "row 1: date, ADR, PR")
        ok(d[1]["minutes_path"] == "meetings/2026-09-20-weekly/notes.md", "minutes path normalised from ../")
        ok(d[2]["adr_numbers"] == ["0102", "0103", "0104"], "range 0102-0104 expanded")
        ok(d[2]["pr_numbers"] == [502, 503], "PR numbers, issue link excluded")
        ok(d[3]["provisional"] is True and d[3]["adr_numbers"] == ["0105"], "provisional row")
        ok(d[1]["provisional"] is False, "confirmed row is not provisional")
        ok(d[4]["minutes_only"] is True and d[4]["adr_numbers"] == [], "minutes-only row")
        ok(d[1]["minutes_only"] is False, "ADR row is not minutes-only")
        ok(d[5]["date"] == "2026-10-02" and d[5]["minutes_path"] is None and "pipe | inside" in d[5]["decision"],
           "escaped pipe kept in the cell")
        ok(d[7]["adr_numbers"] == ["0108"] and d[8]["minutes_only"] is True, "rows after a blank line are read")
        ok(d[9]["adr_numbers"] == ["0109"] and not any("Not a decision row" in (r["decision"] or "") for r in rec["decisions"]),
           "row after a repeated header read; a non-date row is skipped")
        ok(d[10]["decision"] == "Four-column row" and d[10]["minutes_path"] is None and d[10]["status_raw"] == "Confirmed"
           and d[10]["canonical_raw"] == "ADR 0111", "four-column row: columns by header, missing cell null")
        ok(d[11]["provisional"] is True and d[11]["adr_numbers"] == ["0112"], "provisional row in the four-column block")
        ok(d[6]["adr_numbers"] == ["0107"] and d[6]["status_raw"] == "Confirmed"
           and d[6]["decision"] == "Row with an unescaped | pipe in the decision"
           and d[6]["minutes_path"] == "meetings/2026-10-04-weekly/notes.md",
           "six-cell row: ends kept, extra pipe merged into the decision")
        ok(d[1]["canonical_raw"].startswith("ADR 0101") and d[1]["status_raw"] == "Confirmed", "raw cells kept")

        # ---- minutes
        m = {x["date"]: x for x in rec["meetings"]}
        ok(len(m) == 3 and "meetings/README.md" not in [x["path"] for x in rec["meetings"]], "three meetings, index ignored")
        ok(m["2026-09-20"]["decisions_section_present"] and m["2026-09-20"]["adr_numbers"] == ["0101", "0102", "0103", "0104"]
           and not m["2026-09-20"]["records_no_acceptances"], "meeting with decisions and a range")
        ok(m["2026-09-27"]["records_no_acceptances"] is True and m["2026-09-27"]["adr_numbers"] == ["0105"],
           "meeting that records no acceptances")
        ok(m["2026-10-04"]["decisions_section_present"] is False and m["2026-10-04"]["adr_numbers"] == ["0107"],
           "no decisions section; ADR number from a docs/adr path")

        # ---- warnings
        w = rec["warnings"]
        ok("adr-status-unknown:0105" in w and "adr-status-missing:0106" in w, "ADR warnings")
        ok("mini-prd-folder-no-readme:gamma" in w, "folder without README warned")
        ok("decision-row-columns:6" in w and "decision-row-columns:10" in w and "decision-row-columns:11" in w
           and "decision-row-columns:9" not in w and "decision-table-header" in w, "decision row warnings (extra cells, short rows, odd header)")
        ok(rec["warning_counts"]["adr-status-unknown"] == 1 and rec["counts"]["adrs"] == 8, "counts")
        ok(isinstance(w, list) and all(isinstance(x, str) for x in w), "warnings are a list of strings")

        # ---- pin correctness: commit a change after the ref, prove it is not read
        pinned = git(canon, "rev-parse", "HEAD")
        with open(os.path.join(canon, "docs/adr/0102-bullet-list.md"), "w") as f:
            f.write("# ADR 0102: Changed\n\n**Status:** Accepted (2026-12-20)\n")
        with open(os.path.join(canon, "docs/adr/0108-new.md"), "w") as f:
            f.write("# ADR 0108: New\n\n**Status:** Accepted (2026-12-21)\n")
        git(canon, "add", "-A")
        git(canon, "commit", "-q", "-m", "two")
        newer = git(canon, "rev-parse", "HEAD")
        out2 = os.path.join(tmp, "out", "pinned.json")
        p = run(["--canon-dir", canon, "--canon-ref", pinned, "--community-dir", comm,
                 "--community-ref", "main", "--out", out2])
        r2 = json.load(open(out2))
        ok(p.returncode == 0 and r2["canon"]["commit"] == pinned, "explicit ref resolved to the pinned commit")
        ok("0108" not in {x["number"] for x in r2["adrs"]}, "later ADR not read")
        ok([x for x in r2["adrs"] if x["number"] == "0102"][0]["status"] == "Proposed", "later status change not read")
        git(canon, "update-ref", "refs/remotes/legalquants/main", newer)
        p = run(["--canon-dir", canon, "--community-dir", comm, "--out", out2])
        r3 = json.load(open(out2))
        ok(r3["canon"]["commit"] == newer and "0108" in {x["number"] for x in r3["adrs"]},
           "moving the remote ref moves the pin and what is read")
        # dirty working tree is never read
        with open(os.path.join(canon, "docs/adr/0101-bold-lines.md"), "a") as f:
            f.write("\n**Status:** Rejected\n")
        p = run(["--canon-dir", canon, "--canon-ref", pinned, "--community-dir", comm,
                 "--community-ref", "main", "--out", out2])
        r4 = json.load(open(out2))
        ok([x for x in r4["adrs"] if x["number"] == "0101"][0]["status"] == "Accepted", "working tree edits are not read")
        git(canon, "checkout", "-q", "--", ".")

        # ---- --fetch is a named-remote fetch only (remotes point at local bare clones here)
        bare = os.path.join(tmp, "bare.git")
        git(tmp, "clone", "-q", "--bare", canon, bare)
        git(canon, "remote", "set-url", "legalquants", bare)
        git(canon, "update-ref", "-d", "refs/remotes/legalquants/main")
        bare2 = os.path.join(tmp, "bare2.git")
        git(tmp, "clone", "-q", "--bare", comm, bare2)
        git(comm, "remote", "set-url", "legalquants", bare2)
        git(comm, "update-ref", "-d", "refs/remotes/legalquants/main")
        p = run(["--canon-dir", canon, "--canon-ref", "legalquants/main", "--community-dir", comm,
                 "--community-ref", "legalquants/main", "--fetch", "--out", out2])
        ok(p.returncode == 0, "--fetch of a named remote then resolve")
        ok(json.load(open(out2))["canon"]["commit"] == newer, "fetched ref resolved to the fetched commit")
        p = run(["--canon-dir", canon, "--canon-ref", "main", "--community-dir", comm,
                 "--community-ref", "main", "--fetch", "--out", out2])
        ok(p.returncode == 2 and "named remote" in p.stderr, "--fetch with a plain branch ref fails closed")
        git(canon, "remote", "set-url", "legalquants", "https://github.com/LegalQuants/lq-ai.git")
        git(comm, "remote", "set-url", "legalquants", "git@github.com:LegalQuants/lq-ai-community.git")

        # ---- gh path through a stub
        stubdir = os.path.join(tmp, "stub")
        os.makedirs(stubdir)
        stub = os.path.join(stubdir, "gh")
        with open(stub, "w") as f:
            f.write(GH_STUB)
        os.chmod(stub, os.stat(stub).st_mode | stat.S_IXUSR)
        log = os.path.join(tmp, "gh.log")
        env = {"PATH": stubdir + os.pathsep + os.environ["PATH"], "GH_STUB_LOG": log,
               "GH_STUB_REPOS": json.dumps({"LegalQuants/lq-ai": canon, "LegalQuants/lq-ai-community": comm})}
        outg = os.path.join(tmp, "out", "gh.json")
        p = run(["--via", "gh", "--canon-ref", pinned, "--community-ref", "main", "--out", outg], env=env)
        ok(p.returncode == 0, "gh path runs")
        rg = json.load(open(outg))
        ok(rg["canon"]["commit"] == pinned and rg["canon"]["ref"] == pinned, "gh: commit resolved first")
        for k in ("adrs", "mini_prds", "decisions", "meetings", "warnings", "counts"):
            ok(rg[k] == r2[k], "gh output equals local output: %s" % k)
        calls = [l.split() for l in open(log).read().splitlines()]
        ok(calls and all(c[0] == "api" and len(c) == 2 for c in calls), "gh: only `gh api <endpoint>` calls")
        ok(not any(t in " ".join(sum(calls, [])) for t in ("-X", "--method", "-f", "-F", "--field", "--input")),
           "gh: no write flags (GET only)")
        ok(calls[0][1].startswith("repos/LegalQuants/lq-ai/commits/"), "gh: first call resolves the commit")
        p = run(["--via", "gh", "--out", os.path.join(tmp, "out", "gh2.json")], env=dict(env, GH_STUB_FAIL="1"))
        ok(p.returncode == 2 and "gh api failed" in p.stderr and not os.path.exists(os.path.join(tmp, "out", "gh2.json")),
           "gh failure fails closed, no file")
        p = run(["--via", "gh", "--out", os.path.join(tmp, "out", "gh3.json")], env=dict(env, GH_STUB_TRUNCATED="1"))
        ok(p.returncode == 2 and "truncated" in p.stderr and not os.path.exists(os.path.join(tmp, "out", "gh3.json")),
           "truncated tree fails closed")
        p = run(["--via", "gh", "--canon-ref", "no-such-ref", "--out", os.path.join(tmp, "out", "gh4.json")], env=env)
        ok(p.returncode == 2 and not os.path.exists(os.path.join(tmp, "out", "gh4.json")), "gh unknown ref fails closed")

        # ---- failure modes: one-line reason, non-zero, no file
        def fails(label, args, needle, env=None):
            target = os.path.join(tmp, "out", "never-%d.json" % checks)
            p = run(args + ["--out", target], env=env)
            lines = [l for l in p.stderr.splitlines() if l.strip()]
            ok(p.returncode != 0 and not os.path.exists(target) and len(lines) == 1
               and lines[0].startswith("pull-record: ") and needle in lines[0],
               "%s -> %s" % (label, lines[0] if lines else "(no stderr)"))

        fails("missing canon dir", ["--canon-dir", os.path.join(tmp, "nope"), "--community-dir", comm], "directory not found")
        fails("not a repository", ["--canon-dir", tmp, "--community-dir", comm], "not a git repository")
        fails("unknown ref", ["--canon-dir", canon, "--canon-ref", "no-such-ref", "--community-dir", comm], "unknown ref")
        fails("URL as directory", ["--canon-dir", "https://github.com/LegalQuants/lq-ai", "--community-dir", comm], "never a URL")
        fails("option-looking ref", ["--canon-dir", canon, "--canon-ref", "--upload-pack=x", "--community-dir", comm], "refusing ref")
        fails("missing argument", ["--canon-dir", canon], "required")
        fails("unknown argument", ["--bogus"], "unknown argument")
        noremote = os.path.join(tmp, "noremote")
        shutil.copytree(canon, noremote)
        git(noremote, "remote", "remove", "legalquants")
        fails("no remote names the repository", ["--canon-dir", noremote, "--community-dir", comm], "no remote names")
        nolog = os.path.join(tmp, "nolog")
        shutil.copytree(comm, nolog)
        git(nolog, "rm", "-q", "decisions/README.md")
        git(nolog, "commit", "-q", "-m", "remove log")
        fails("missing decisions/README.md", ["--canon-dir", canon, "--community-dir", nolog, "--community-ref", "main"],
              "decisions/README.md not found")
        notable = os.path.join(tmp, "notable")
        shutil.copytree(comm, notable)
        with open(os.path.join(notable, "decisions/README.md"), "w") as f:
            f.write("# Decision log\n\nNo table here.\n")
        git(notable, "add", "-A")
        git(notable, "commit", "-q", "-m", "no table")
        fails("no decision table", ["--canon-dir", canon, "--community-dir", notable, "--community-ref", "main"],
              "no decision table")

        # ---- default output name is ./record.json in the cwd
        cwd = os.path.join(tmp, "cwd")
        os.makedirs(cwd)
        p = run(["--canon-dir", canon, "--community-dir", comm], cwd=cwd)
        ok(p.returncode == 0 and os.path.exists(os.path.join(cwd, "record.json")), "default output is ./record.json")

        # ---- self test and help
        p = run(["--self-test"])
        ok(p.returncode == 0 and "ok" in p.stdout, "--self-test")
        p = run(["--help"])
        ok(p.returncode == 0 and "PL-01" in p.stdout, "--help")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print("\n%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

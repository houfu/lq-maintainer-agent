#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-publish-site: python3 not found on PATH." >&2; exit 2; } # '''
''''exec python3 "$0" "$@" # '''
"""test-publish-site.sh — tests for the public review-records site generator.

Guards what skills/triage/scripts/publish-site.sh must never regress
(docs/proposals/public-receipts-on-lq-ai-community.md R2-R6, R8):

  1. `--plan` prints the steps and runs nothing: no output directory appears.
  2. `--self-test` (the sanitizer's own unit tests) passes.
  3. `--dry-run` over the fixture cache (ci/fixtures/publish/cache,
     repo directory spelled `legalquants-lq-ai`, so case normalisation is
     exercised) prints every item's disposition and writes nothing: the
     clean two-head PR and the path-and-email PR publish; the E-21 PR is
     refused.
  4. A real run (`--status-from none --select all`) writes the R2 tree, and
     every generated file comes out clean: no local path, no email, no
     permission-check prose, nothing from the maintainer-only files beside
     the receipts, no trace of the refused item, no JavaScript, no external
     resource, the R3 header on every item page / deck / receipt.
  5. Offline, `--select merged` publishes nothing (GitHub state unknown).
  6. The scan is the floor: a token the sanitizer does not rewrite refuses
     the whole run with exit 3 and nothing is written.
  7. The security hold: E-08 holds an item; `--not-security <n>` lifts it
     (`--allow-security` is the merged-only alias).
  8. PB-15: the item page is the entrypoint (stable `pr-<number>/`
     address, newest deck led in the nav and a start-here line, an anchor
     per review, no other item named), the index calls itself the
     overview, `404.html` is root-anchored and script-free, and PC-04's
     link shape matches what the publisher writes.

  9. v0.9 (PB-16..PB-18): a receipt:v3 footer's `rulings` and `decision` and the
     visible maintainer decision never reach the output; `reviewed_at` and the
     method line are shown (the file's time only when absent, and said so);
     three sections per item (Observed, Agent's advice, Decided); open by
     default, every open item in the index, one neutral line for an open item
     with no published record (a refused, a held and a never-reviewed item are
     byte-identical apart from number and title); the wide hold (E-08, E-02,
     E-07, the `security` label, a tagged finding) and the two clearances;
     `--keep-from` (additive publishing, a round-three flag keeps rounds one
     and two and writes nothing new); status.yaml labels and decision-log
     link; `--counts`.

Pure stdlib, no network (`--status-from none`), safe as a blocking CI check.
The file is a sh/python3 polyglot (repo convention); do not lint with `sh -n`.
"""

import atexit
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
SCRIPT = os.environ.get("PUBLISH_SITE_UNDER_TEST") or os.path.join(ROOT, "skills", "triage", "scripts", "publish-site.sh")
FIXTURE = os.path.join(ROOT, "ci", "fixtures", "publish", "cache")

_fail = []
_n = [0]


def check(name, cond, detail=""):
    _n[0] += 1
    if not cond:
        _fail.append(name)
        print("FAIL: %s%s" % (name, (" — " + detail) if detail else ""))


_STUB_BIN = None


def stub_bin():
    """A directory holding a `gh` that always fails, put first on PATH for
    every run. The tests never reach GitHub: what they need from it is in a
    --gh-cache directory, and anything not there must read as unreachable,
    on a laptop with `gh` signed in exactly as on a CI runner."""
    global _STUB_BIN
    if _STUB_BIN is None:
        d = tempfile.mkdtemp(prefix="lq-publish-stub-")
        g = os.path.join(d, "gh")
        with open(g, "w") as fh:
            fh.write("#!/bin/sh\necho 'gh: stubbed out by test-publish-site.sh' >&2\nexit 1\n")
        os.chmod(g, 0o755)
        atexit.register(shutil.rmtree, d, True)
        _STUB_BIN = d
    return _STUB_BIN


def _cache_numbers(caches):
    nums = set()
    for c in caches.split(","):
        for p in glob.glob(os.path.join(c, "*", "*")):
            if os.path.basename(p).isdigit() and os.path.isdir(p):
                nums.add(os.path.basename(p))
    return nums


def run(args, env=None, labels=True, cwd=None):
    """Run the script. Under `--status-from none` labels are never read, so an
    item would be held as `labels-unread`; the harness supplies empty labels for
    every item in the caches through the script's TEST-ONLY `--test-labels`
    flag, unless a test passes labels=False to see the real offline behaviour."""
    args = list(args)
    if (labels and "--status-from" in args and args[args.index("--status-from") + 1] == "none"
            and "--caches" in args and "--test-labels" not in args and "--self-test" not in args):
        fd, lp = tempfile.mkstemp(suffix=".json", dir=stub_bin())
        with os.fdopen(fd, "w") as fh:
            json.dump({n: [] for n in _cache_numbers(args[args.index("--caches") + 1])}, fh)
        args += ["--test-labels", lp]
    e = dict(os.environ, CLAUDE_PLUGIN_ROOT=ROOT)
    e["PATH"] = stub_bin() + os.pathsep + e.get("PATH", "")
    if env:
        e.update(env)
    p = subprocess.run(["sh", SCRIPT] + args, capture_output=True, text=True, env=e, timeout=600, cwd=cwd)
    return p.returncode, p.stdout + p.stderr


def fresh_cache(tmp):
    """Copy the fixture cache and give the two heads of #9001 a known order
    (file time is the only review time the generator reads)."""
    dst = os.path.join(tmp, "cache")
    shutil.copytree(FIXTURE, dst)
    base = 1760000000
    for i, p in enumerate(sorted(glob.glob(os.path.join(dst, "*", "*", "*", "receipt.md")))):
        os.utime(p, (base + i * 3600, base + i * 3600))
    return dst


TMPL = os.path.join(ROOT, "ci", "fixtures", "publish", "receipt-v3.tmpl")
OPEN_ITEMS = os.path.join(ROOT, "ci", "fixtures", "publish", "open-items.json")
RECORD = os.path.join(ROOT, "ci", "fixtures", "publish", "record.json")
MARK = "RULING-MARKER-XYZ"


def put(cache, num, head, at=None, triggers="", footer_extra="", body_extra="", title="Fixture item", mtime=None, body_sub=None):
    """Write one synthetic receipt:v3 round into a cache (repo dir spelled lower-case)."""
    with open(TMPL, encoding="utf-8") as fh:
        t = fh.read()
    if at:
        footer_extra = "reviewed_at: %s\n" % at + footer_extra
    t = (t.replace("{NUM}", str(num)).replace("{HEAD}", head).replace("{TITLE}", title)
         .replace("{TRIGGERS}", triggers).replace("{FOOTER_EXTRA}", footer_extra).replace("{BODY_EXTRA}", body_extra))
    if body_sub:
        t = t.replace(*body_sub)
    d = os.path.join(cache, "legalquants-lq-ai", str(num), head)
    os.makedirs(d, exist_ok=True)
    p = os.path.join(d, "receipt.md")
    with open(p, "w", encoding="utf-8") as fh:
        fh.write(t)
    if mtime:
        os.utime(p, (mtime, mtime))
    return p


def gh_cache(d, num, state="open", labels=(), head=None, merged=False):
    os.makedirs(d, exist_ok=True)
    rec = {"fetched_at": __import__("datetime").datetime.now(__import__("datetime").timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
           "kind": "pr", "state": state, "state_reason": None, "created_at": "2026-12-01T00:00:00Z",
           "merged_at": "2026-12-20T00:00:00Z" if state == "merged" else None, "closed_at": None,
           "merged_by": "fixture-maintainer" if state == "merged" else None, "merge_commit": ("d" * 40) if state == "merged" else None,
           "title": "Fixture item", "author": "fixture-contributor", "url": "https://github.com/LegalQuants/lq-ai/pull/%d" % num,
           "head": head, "labels": list(labels), "comments": [], "reviews": [{"login": "fixture-reviewer", "at": "2026-12-02T00:00:00Z", "url": None, "body": "", "type": "review", "state": "CHANGES_REQUESTED"}],
           "merge_message": None}
    with open(os.path.join(d, "legalquants-lq-ai-%d.json" % num), "w", encoding="utf-8") as fh:
        json.dump(rec, fh)


def read_tree(root):
    out = {}
    for dp, _, fns in os.walk(root):
        for fn in fns:
            fp = os.path.join(dp, fn)
            with open(fp, "rb") as fh:
                out[os.path.relpath(fp, root)] = fh.read()
    return out


def extra_tests(tmp, base_cache):
    H = lambda c: c * 40
    # ---- A. v3: rulings and decision never published; reviewed_at; method; sections
    c = os.path.join(tmp, "c-v3")
    ics = ("inconsistencies:\n  - {id: IC-1, document: docs/adr/0101-fixture.md, anchor: decision, doc_status: Accepted, canon_commit: %s, state: open, first_head: %s}\n"
           % (H("a"), H("5")))
    priv = ("rulings:\n  - {id: RL-1, raised_by: maintainer, answer: overridden, date: 2026-12-23}\n"
            "decision:\n  final_outcome: merge\n  alignment: overridden\n  verified: api\n  feedback_logged: false\n")
    method = "method:\n  passes: [anchor, quality, security, tests]\n  agent: subagent\n  time_cap_minutes: 30\nreview_status: open\n"
    put(c, 9201, H("5"), at="2026-12-20T08:00:00Z", footer_extra=method + ics, title="Fixture v3 item")
    put(c, 9201, H("6"), at="2026-12-23T09:30:00Z", footer_extra=method + ics + priv,
        body_extra="### Maintainer decision (RP-18)\n\nDecided by @fixture-maintainer: %s overrode it.\n\n" % MARK)
    put(c, 9202, H("7"), mtime=1760000000, title="Fixture v2-era item")   # v3 marker but no reviewed_at: falls back
    o = os.path.join(tmp, "o-v3")
    rc, out = run(["--caches", c, "--out", o, "--status-from", "none", "--counts"])
    check("v3: exit 0", rc == 0, out[-400:])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(o).items()}
    allt = "\n".join(t.values())
    check("v3: the ruling marker is nowhere", MARK not in allt)
    check("v3: no rulings block, no decision block, no alignment", "rulings:" not in allt and "alignment: overridden" not in allt and "RL-1" not in allt and "raised_by" not in allt)
    st = t.get("pr-9201/%s/state.yaml" % H("6"), "")
    check("v3: state.yaml keeps reviewed_at and method", "reviewed_at: 2026-12-23T09:30:00Z" in st and "agent: subagent" in st and "decision:" not in st)
    check("v3: the visible maintainer decision section is gone from the receipt", "Maintainer decision" not in t.get("pr-9201/%s/receipt.md" % H("6"), ""))
    check("v3: deck re-rendered without the ruling", "Maintainer decision" not in t.get("pr-9201/%s/deck.html" % H("6"), ""))
    dk = t.get("pr-9201/%s/deck.html" % H("6"), "")
    check("v3: the deck is rendered as v3 (reviewed-at and method rows present)", "<dt>Reviewed at</dt>" in dk and "<dt>Method</dt>" in dk, dk[:200])
    pg = t.get("pr-9201/index.html", "")
    check("v3: reviewed_at shown as recorded by the agent", "2026-12-23T09:30:00Z (recorded by the agent)" in pg)
    check("v3: method line shown", "4 passes: anchor, quality, security, tests" in pg and "run as subagent" in pg and "time cap 30 minutes" in pg)
    check("v3: rounds oldest first", pg.find("Agent review 1 of 2") < pg.find("Agent review 2 of 2") and pg.find("2026-12-20T08:00:00Z") < pg.find("2026-12-23T09:30:00Z"))
    check("v3: three sections in order", 0 < pg.find('id="observed"') < pg.find('id="advice"') < pg.find('id="decided"'))
    check("v3: advice is labelled advice", "agent's advice to the maintainers" in pg.replace("&#x27;", "'") and "Cited, not judged" in pg)
    check("v3: inconsistency cited with document, heading, status, state", "IC-1" in pg and "docs/adr/0101-fixture.md" in pg and "heading <code>decision</code>" in pg and ", status Accepted" in pg and "open" in pg)
    check("v3: header says decisions are on GitHub", "A maintainer's decision is made and recorded on GitHub; this site does not show it." in pg.replace("&#x27;", "'"))
    p2 = t.get("pr-9202/index.html", "")
    check("v3: no reviewed_at -> file time, and it says so", "time taken from the file" in p2 and "method not recorded" in p2)
    # offline, nothing says stale; head now is not checked
    check("v3: head now not checked offline", "not checked (GitHub was not read" in pg)
    # no decision block, no "recorded decision", none of the four removed discrepancy keys, anywhere
    gone = ("merged-no-decision", "closed-no-decision", "decision-overridden", "decision-adjusted")
    for k, v in t.items():
        check("no decision: %s" % k, not re.search(r"(?m)^decision:", v) and "recorded decision" not in v.lower() and not any(g in v for g in gone))
    check("no decision: for-agents says decisions are on GitHub, once", t.get("FOR-AGENTS.md", "").count("Decisions are on GitHub") == 1)
    check("counts: lines present, numbers only", all(re.search(r"^%s: " % k, out, re.M) for k in (
        "items published", "rounds published", "items held", "items refused", "items kept from --keep-from", "open items with no published record")))
    check("counts: values", "items published: 2" in out and "rounds published: 3" in out and "items refused: 0" in out and "items kept from --keep-from: 0" in out, out[-500:])

    # ---- B. observed: head now / stale from GitHub; decided: state, reviews, labels, merge
    ghc = os.path.join(tmp, "gh")
    gh_cache(ghc, 9201, state="open", labels=["committee", "needs-review"], head=H("9"))
    rc, out = run(["--caches", c, "--out", os.path.join(tmp, "o-gh"), "--status-from", "gh", "--gh-cache", ghc,
                   "--open-items", OPEN_ITEMS, "--select", "all", "--dry-run"])
    check("gh: dry run ok with cached GitHub records", rc in (0,), out[-300:])
    rc, out = run(["--caches", c, "--out", os.path.join(tmp, "o-gh"), "--status-from", "gh", "--gh-cache", ghc, "--open-items", OPEN_ITEMS])
    # 9202 has no gh cache entry and gh is unreachable here: its labels come from nowhere -> labels-unread hold (fail closed)
    check("gh: an item whose labels cannot be read is held", re.search(r"^pr-9202\s+held\s+GitHub labels could not be read", out, re.M) is not None, out[-600:])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(os.path.join(tmp, "o-gh")).items()} if os.path.isdir(os.path.join(tmp, "o-gh")) else {}
    pg = t.get("pr-9201/index.html", "")
    check("decided: head moved -> stale", "this review is stale" in pg and "this round is of an earlier head" in pg)
    check("decided: labels and reviews read from GitHub", "<code>committee</code>" in pg and "1 changes requested" in pg)
    sy = t.get("pr-9201/status.yaml", "")
    check("status.yaml: labels", 'labels: ["committee", "needs-review"]' in sy)
    check("status.yaml: no decision block, decision_log not read", "\ndecision:" not in "\n" + sy and "decision_log: not-read" in sy)
    check("status.yaml: rounds with time source", "at_source: reviewed_at" in sy)
    # merged item
    gh_cache(ghc, 9201, state="merged", labels=["committee"], head=H("6"))
    rc, out = run(["--caches", c, "--out", os.path.join(tmp, "o-gh2"), "--status-from", "gh", "--gh-cache", ghc, "--open-items", OPEN_ITEMS, "--not-security", "9202"])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(os.path.join(tmp, "o-gh2")).items()} if os.path.isdir(os.path.join(tmp, "o-gh2")) else {}
    pg = t.get("pr-9201/index.html", "")
    check("decided: merge read from GitHub", "merged 2026-12-20 by @fixture-maintainer" in pg and "not stale" in pg)

    # ---- C. the committee's record
    rc, out = run(["--caches", c, "--out", os.path.join(tmp, "o-rec"), "--status-from", "none", "--record", RECORD,
                   "--open-items", OPEN_ITEMS])
    # fixture record names pr 9001, not 9201: no row names the item
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(os.path.join(tmp, "o-rec")).items()}
    check("record: an item no row names says so", "no decision-log row names this PR" in t.get("pr-9201/index.html", "") and "decision_log: []" in t.get("pr-9201/status.yaml", ""))
    cc = os.path.join(tmp, "c-rec")
    put(cc, 9001, H("1"), at="2026-12-20T08:00:00Z", title="Fixture reviewed item")
    rc, out = run(["--caches", cc, "--out", os.path.join(tmp, "o-rec2"), "--status-from", "none", "--record", RECORD])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(os.path.join(tmp, "o-rec2")).items()}
    pg, sy = t.get("pr-9001/index.html", ""), t.get("pr-9001/status.yaml", "")
    check("record: decision-log row and ADR shown in Decided", "decision-log row 7, 2026-09-20" in pg and "ADR 0101" in pg and "status Accepted" in pg)
    check("record: links point at the pinned commits", "fixture-org/fixture-community/blob/%s/meetings/2026-09-20-weekly/notes.md" % H("b") in pg and "fixture-org/fixture-canon/blob/%s/docs/adr/0101-fixture.md" % H("a") in pg)
    check("record: status.yaml carries the decision-log link", "decision_log:" in sy and "row: 7" in sy and "adrs: 0101" in sy)
    rc, out = run(["--caches", cc, "--out", os.path.join(tmp, "o-rec3"), "--status-from", "none", "--record", os.path.join(tmp, "nope.json")])
    check("record: unreadable record fails closed", rc == 1 and not os.path.exists(os.path.join(tmp, "o-rec3")), out[-200:])

    # ---- D. open by default; the neutral line is the same whatever the reason
    d = os.path.join(tmp, "c-open")
    put(d, 9001, H("1"), at="2026-12-20T08:00:00Z", title="Fixture reviewed item")
    put(d, 9101, H("a"), at="2026-12-20T08:00:00Z", triggers="E-08", title="Fixture title A")      # held
    put(d, 9102, H("b"), at="2026-12-20T08:00:00Z", triggers="E-21", title="Fixture title B")      # refused
    # 9103: never reviewed (no receipt at all)
    o = os.path.join(tmp, "o-open")
    rc, out = run(["--caches", d, "--out", o, "--status-from", "none", "--open-items", OPEN_ITEMS, "--counts"])
    check("open: default select publishes open items", rc == 0 and re.search(r"^pr-9001\s+published", out, re.M) is not None, out[-500:])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(o).items()}
    ix = t.get("index.html", "")
    li = {}
    for m in re.finditer(r'<li><div class="t"><a href="([^"]*)">PR #(\d+)</a> — ([^<]*)</div><div class="s">No published record</div></li>', ix):
        li[int(m.group(2))] = m.group(0)
    norm = lambda n, title: re.sub(r"\b%d\b" % n, "N", li[n]).replace(title, "T")
    check("open: held, refused and never-reviewed all get the neutral line", all(n in li for n in (9101, 9102, 9103)), str(sorted(li)))
    check("open: the three lines are byte-identical apart from number and title",
          len({norm(9101, "Fixture title A"), norm(9102, "Fixture title B"), norm(9103, "Fixture title C")}) == 1)
    check("open: the neutral line says one thing", all(l.count("No published record") == 1 and "held" not in l and "refused" not in l and "review" not in l.split("</a>")[1] for l in li.values()))
    check("open: reviewed open item is listed with its record, not a neutral line", 'href="pr-9001/index.html"' in ix and 9001 not in li)
    check("open: the item with a label but no receipt (9104) is neutral too", 9104 in li)
    check("open: refused and held items have no directory and no files", not any(k.startswith(("pr-9101", "pr-9102")) for k in t))
    check("open: refused item's content appears nowhere", "deliberate-attack" not in "\n".join(t.values()) and "Fixture v3" not in "x")
    ij = json.loads(t["index.json"])
    check("open: index.json lists the open items with no record by number only", [e["number"] for e in ij["open_without_record"]] == [9101, 9102, 9103, 9104] and all(set(e) == {"number", "kind"} for e in ij["open_without_record"]))
    check("counts: held 1 by signal E-08, refused 1, open-with-no-record 4", "items held: 1 (E-08 1, E-02 0, E-07 0, tagged-finding 0, security-label 0, labels-unread 0)" in out
          and "items refused: 1" in out and "open items with no published record: 4" in out, out[-500:])
    check("counts: no item numbers on the counts lines", not re.search(r"^(items held|items refused|open items with no published record):.*\b91\d\d\b", out, re.M))
    # without --open-items offline, nothing is invented
    rc, out = run(["--caches", d, "--out", os.path.join(tmp, "o-open2"), "--status-from", "none"])
    check("open: offline without an open list, no neutral lines", "No published record" not in open(os.path.join(tmp, "o-open2", "index.html"), encoding="utf-8").read())

    # ---- E. the wide hold
    w = os.path.join(tmp, "c-wide")
    put(w, 9301, H("a"), at="2026-12-20T08:00:00Z", triggers="E-02")
    put(w, 9302, H("b"), at="2026-12-20T08:00:00Z", triggers="E-07")
    put(w, 9303, H("c"), at="2026-12-20T08:00:00Z", triggers="E-01")   # not a security trigger
    put(w, 9304, H("d"), at="2026-12-20T08:00:00Z", body_sub=("**Red flags:** none", "**Red flags:** E-02 fired; F-1 (security)"))
    put(w, 9305, H("e"), at="2026-12-20T08:00:00Z")                     # will carry the security label
    put(w, 9306, H("f"), at="2026-12-20T08:00:00Z", triggers="E-08")   # round one clean, round two flagged (below)
    put(w, 9307, H("1"), at="2026-12-20T08:00:00Z", triggers="E-21, E-02")
    wl = os.path.join(tmp, "wide-open.json")
    with open(wl, "w", encoding="utf-8") as fh:
        json.dump({"items": [{"number": 9305, "kind": "pr", "title": "Fixture labelled", "labels": ["Security"]}]}, fh)
    rc, out = run(["--caches", w, "--out", os.path.join(tmp, "o-wide"), "--status-from", "none", "--open-items", wl, "--dry-run", "--counts"])
    for n, sig in ((9301, "E-02"), (9302, "E-07"), (9304, "a finding is tagged security"), (9305, "the `security` label"), (9306, "E-08")):
        check("wide hold: %d held on %s" % (n, sig), re.search(r"^pr-%d\s+held\s+.*%s" % (n, re.escape(sig)), out, re.M) is not None, out[-700:])
    check("wide hold: a non-security trigger (E-01) does not hold", re.search(r"^pr-9303\s+published", out, re.M) is not None)
    check("wide hold: E-21 with E-02 is refused, not held", re.search(r"^pr-9307\s+refused", out, re.M) is not None)
    check("wide hold: counts by signal", "items held: 5 (E-08 1, E-02 1, E-07 1, tagged-finding 1, security-label 1, labels-unread 0)" in out, out[-400:])

    # ---- F. clearance
    cf = os.path.join(tmp, "clear.txt")
    with open(cf, "w", encoding="utf-8") as fh:
        fh.write("# CLEARANCE-NOTE-MARKER do not publish\n9301 not-security 2099-01-01\n9302 security-fixed 2099-01-01\n9307 not-security 2099-01-01\n9303 not-security 2099-01-01\n9999 not-security 2099-01-01\n")
    o = os.path.join(tmp, "o-clear")
    rc, out = run(["--caches", w, "--out", o, "--status-from", "none", "--open-items", wl, "--clearance", cf])
    check("clearance: not-security lifts the hold on an open item", re.search(r"^pr-9301\s+published", out, re.M) is not None, out[-800:])
    check("clearance: security-fixed is not honoured while the item is not merged", re.search(r"^pr-9302\s+held", out, re.M) is not None and "9302: security-fixed 2099-01-01 not applied: the item is not merged" in out)
    check("clearance: never lifts a refusal", re.search(r"^pr-9307\s+refused", out, re.M) is not None and "9307: not applied, a refusal is never lifted" in out)
    check("clearance: for an item that is not held is reported unused", "clearance 9303: unused" in out and "clearance 9999: unused" in out)
    allt = "\n".join(v.decode("utf-8", "replace") for v in read_tree(o).values())
    check("clearance: the file's content is never published", "CLEARANCE-NOTE-MARKER" not in allt and "not-security" not in allt)
    gm = os.path.join(tmp, "gh-merged")
    gh_cache(gm, 9302, state="merged", head=H("b"))
    rc, out = run(["--caches", w, "--out", os.path.join(tmp, "o-clear2"), "--status-from", "gh", "--gh-cache", gm, "--open-items", wl, "--clearance", cf, "--dry-run"])
    check("clearance: security-fixed is honoured once the item is merged", re.search(r"^pr-9302\s+published", out, re.M) is not None, out[-900:])
    bad = os.path.join(tmp, "bad-clear.txt")
    with open(bad, "w", encoding="utf-8") as fh:
        fh.write("9301 probably-fine 2026-01-01\n")
    rc, out = run(["--caches", w, "--out", os.path.join(tmp, "o-clear3"), "--status-from", "none", "--clearance", bad, "--dry-run"])
    check("clearance: a malformed file is a usage error", rc == 2, out[-200:])
    # a ruling covers the rounds up to its date; a later flagged round holds again
    lt = os.path.join(tmp, "c-late")
    put(lt, 9401, H("a"), at="2026-12-01T08:00:00Z", triggers="E-08")
    put(lt, 9401, H("b"), at="2026-12-20T08:00:00Z", triggers="E-08")
    lc = os.path.join(tmp, "late.txt")
    with open(lc, "w", encoding="utf-8") as fh:
        fh.write("9401 not-security 2026-12-05\n")
    rc, out = run(["--caches", lt, "--out", os.path.join(tmp, "o-late"), "--status-from", "none", "--clearance", lc, "--dry-run"])
    check("clearance: a round reviewed after the ruling holds again", re.search(r"^pr-9401\s+held", out, re.M) is not None and "after the ruling" in out, out[-500:])

    # ---- G. additive publishing (--keep-from)
    k = os.path.join(tmp, "c-keep")
    put(k, 9501, H("a"), at="2026-12-01T08:00:00Z", title="Fixture additive item")
    put(k, 9501, H("b"), at="2026-12-10T08:00:00Z", title="Fixture additive item")
    put(k, 9502, H("c"), at="2026-12-05T08:00:00Z", title="Fixture second item")
    pub1 = os.path.join(tmp, "pub1")
    rc, out = run(["--caches", k, "--out", pub1, "--status-from", "none"])
    check("keep: first run ok", rc == 0, out[-300:])
    before = read_tree(pub1)
    # the published tree as the refresh hands it over: no .git, root files present, a stray root file
    pubx = os.path.join(tmp, "pub-export")
    shutil.copytree(pub1, pubx)
    with open(os.path.join(pubx, "STRAY-ROOT.txt"), "w") as fh:
        fh.write("not an item")
    os.makedirs(os.path.join(pubx, ".git"))
    with open(os.path.join(pubx, ".git", "config"), "w") as fh:
        fh.write("[core]")
    # round three flags E-08; round one and two are already public
    put(k, 9501, H("d"), at="2026-12-20T08:00:00Z", triggers="E-08", title="Fixture additive item")
    pub2 = os.path.join(tmp, "pub2")
    rc, out = run(["--caches", k, "--out", pub2, "--status-from", "none", "--keep-from", pubx, "--counts"])
    check("keep: a round-three flag holds the item, run ok", rc == 0 and re.search(r"^pr-9501\s+held", out, re.M) is not None, out[-600:])
    after = read_tree(pub2)
    kept = [r for r in before if r.startswith("pr-9501/")]
    check("keep: rounds one and two stay, byte for byte", kept and all(after.get(r) == before[r] for r in kept))
    check("keep: nothing new is written for the held item", not any(r.startswith("pr-9501/%s" % H("d")) for r in after) and H("d").encode() not in b"".join(v for r, v in after.items() if r.startswith("pr-9501/")))
    check("keep: the item's page is unchanged (not regenerated)", after.get("pr-9501/index.html") == before.get("pr-9501/index.html"))
    check("keep: the held item is still in the index (it has published rounds)", b'href="pr-9501/index.html"' in after["index.html"])
    check("keep: root files and .git are never carried", "STRAY-ROOT.txt" not in after and not any(r.startswith(".git") for r in after))
    check("keep: every published item and round dir is present at the same path", all(r in after for r in before if r.startswith(("pr-9501/", "pr-9502/"))))
    check("keep: counts say 1 kept (9501 held), 1 published (9502 regenerated)", "items kept from --keep-from: 1" in out and "items published: 1" in out, out[-500:])
    # an item the local stores no longer hold is carried through and listed from its own status.yaml
    k2 = os.path.join(tmp, "c-keep2")
    put(k2, 9503, H("1"), at="2026-12-22T08:00:00Z", title="Fixture third item")
    pub3 = os.path.join(tmp, "pub3")
    rc, out = run(["--caches", k2, "--out", pub3, "--status-from", "none", "--keep-from", pubx])
    after3 = read_tree(pub3)
    check("keep: other items carried through unchanged", all(after3.get(r) == before[r] for r in before if r.startswith(("pr-9501/", "pr-9502/"))))
    ix3 = after3["index.html"].decode()
    check("keep: carried items appear in the index from their own published records", "PR #9501" in ix3 and "PR #9502" in ix3 and "PR #9503" in ix3 and "Fixture additive item" in ix3, ix3[-600:])
    # a regenerated item keeps published rounds the local stores do not hold
    k3 = os.path.join(tmp, "c-keep3")
    put(k3, 9501, H("b"), at="2026-12-10T08:00:00Z", title="Fixture additive item")        # round one is not in this store
    put(k3, 9501, H("e"), at="2026-12-21T08:00:00Z", title="Fixture additive item")        # a new, clean round
    pub4 = os.path.join(tmp, "pub4")
    rc, out = run(["--caches", k3, "--out", pub4, "--status-from", "none", "--keep-from", pubx])
    after4 = read_tree(pub4)
    check("keep: a regenerated item keeps the round the local store lacks, unchanged", rc == 0 and all(after4.get(r) == before[r] for r in before if r.startswith("pr-9501/%s/" % H("a"))), out[-400:])
    check("keep: its page lists all three rounds, oldest first", after4["pr-9501/index.html"].decode().count("Agent review ") >= 3 and "Agent review 3 of 3" in after4["pr-9501/index.html"].decode())
    check("keep: the new round is written", "pr-9501/%s/receipt.md" % H("e") in after4)
    # the scan reads carried-through bytes too
    tok = os.path.join(tmp, "pub-tok")
    shutil.copytree(pubx, tok)
    with open(os.path.join(tok, "pr-9502", H("c"), "receipt.md"), "a") as fh:
        fh.write("\ntoken ghp_" + "Ab1" * 10 + "\n")
    o5 = os.path.join(tmp, "pub5")
    rc, out = run(["--caches", k2, "--out", o5, "--status-from", "none", "--keep-from", tok])
    check("keep: the final scan refuses a carried-through file that hits", rc == 3 and not os.path.exists(o5), out[-300:])
    rc, out = run(["--caches", k2, "--out", os.path.join(tmp, "pub6"), "--status-from", "none", "--keep-from", os.path.join(tmp, "no-such-dir")])
    check("keep: a missing --keep-from fails closed", rc == 1, out[-200:])
    # --plan --counts computes the counts and writes nothing
    rc, out = run(["--caches", k, "--out", os.path.join(tmp, "pub7"), "--status-from", "none", "--plan", "--counts"])
    check("plan --counts: prints counts, writes nothing", rc == 0 and "items published: 1" in out and not os.path.exists(os.path.join(tmp, "pub7")), out[-400:])

    # ---- H. shapes real stores have and the fixtures above lack: no run may crash
    mal1 = os.path.join(tmp, "c-mal1")
    mal2 = os.path.join(tmp, "c-mal2")

    def raw(cache, num, dirname, text, name="receipt.md"):
        dd = os.path.join(cache, "legalquants-lq-ai", str(num), dirname)
        os.makedirs(dd, exist_ok=True)
        with open(os.path.join(dd, name), "w", encoding="utf-8") as fh:
            fh.write(text)
    raw(mal1, 9601, H("1"), "## Triage Receipt — PR #9601: Fixture footerless\n\nno footer at all\n")                       # 1. no parseable footer
    raw(mal1, 9602, H("2"), "## Triage Receipt — PR #9602: Fixture v1\n\nbody\n\n<!-- lq-maintainer-agent:receipt:v1\nprofile: pr\nlane: standard\ntriggers: []\nheld: false\n-->\n")  # 2. v1, no pinned block
    raw(mal1, 9603, "issue", "## Triage Receipt — Issue #9603: Fixture issue\n\nbody\n\n<!-- lq-maintainer-agent:receipt:v2\nprofile: issue\nlane: standard\ntriggers: []\nheld: false\nrecommendation: proceed\npinned:\n  canon_sha: %s\n  agent_version: 0.7.0\n  model_id: fixture-model-1\n-->\n" % H("c"))  # 3. issue dir
    put(mal1, 9604, H("4"), at="2026-12-01T08:00:00Z", title="Fixture twin")                                                # 4. same head in two stores
    put(mal2, 9604, H("4"), at="2026-12-01T08:00:00Z", title="Fixture twin")
    raw(mal1, 9605, "not-a-sha", "ignored\n")                                                                              # 5. directory name is not 40 hex
    raw(mal1, 9606, H("6"), "maintainer-only\n", name="report.md")                                                         # 6. item directory with no receipt
    o = os.path.join(tmp, "o-mal")
    rc, out = run(["--caches", mal1 + "," + mal2, "--out", o, "--status-from", "none", "--counts"])
    check("malformed: a run over all six shapes exits 0", rc == 0 and "Traceback" not in out, out[-600:])
    check("malformed: footerless receipt refused", re.search(r"^pr-9601\s+refused", out, re.M) is not None, out[-600:])
    check("malformed: v1 without a pinned block is refused with a reason, not a crash",
          re.search(r"^pr-9602\s+refused\s+the deck could not be re-rendered", out, re.M) is not None, out[-600:])
    check("malformed: the issue directory and the twin head publish",
          all(re.search(r"^%s\s+published" % n, out, re.M) for n in ("issue-9603", "pr-9604")), out[-600:])
    check("malformed: the twin is one round", re.search(r"^pr-9604\s+published\s+1 review;", out, re.M) is not None)
    check("malformed: counts", "items published: 2" in out and "rounds published: 2" in out and "items refused: 2" in out and "5 receipts read over 4 items" in out, out[-700:])
    check("malformed: the non-hex and receipt-less directories leave no trace",
          not any(n in out for n in ("9605", "9606")) and not os.path.exists(os.path.join(o, "pr-9605")) and not os.path.exists(os.path.join(o, "pr-9606")))
    check("malformed: an issue round lives under its issue directory", os.path.isdir(os.path.join(o, "issue-9603")) and os.path.isfile(os.path.join(o, "issue-9603", "index.html")))



def security_fix_tests(tmp):
    """The seven findings of the security review of the publisher (footer
    shapes, local paths, maintainer-block spellings, an unreadable receipt,
    labels unread offline, the command-line ruling's date, --plan writing)."""
    H = lambda c: c * 40
    at = "2026-12-20T08:00:00Z"

    # ---- 1. footers that are not in the canonical shape never fail open
    c1 = os.path.join(tmp, "c-shapes")
    cases = [  # number, body_sub, expected disposition regex
        (9801, ("triggers: []", 'triggers: ["E-08"]'), r"held\s+E-08"),
        (9802, ("triggers: []", "triggers: ['E-02']"), r"held\s+E-02"),
        (9803, ("triggers: []", "triggers: E-08"), r"held\s+E-08"),
        (9804, ("triggers: []", "triggers: E-21"), r"refused\s+E-21"),
        (9805, ("  blockers: []", "  blockers: vuln-suspect"), r"refused\s+vuln-suspect"),
        (9806, ("held: false", "held: yes"), r"refused\s+held"),
        (9807, ("held: false", 'held: "true"'), r"refused\s+held"),
        (9808, ("held: false", "held: True"), r"refused\s+held"),
        (9809, ("held: false", "held: on"), r"refused\s+held"),
        (9810, ("held: false", "held: maybe"), r"refused\s+unreadable safety fields"),
        (9811, ("triggers: []", "triggers: E-08, E-02"), r"refused\s+unreadable safety fields"),
        (9812, ("triggers: []", 'triggers: ["E-21"]'), r"refused\s+E-21"),
        (9813, ("classification: null", 'classification: "vuln-suspect"'), r"refused\s+vuln-suspect"),
        (9814, ("  blockers: []", '  blockers: ["vuln-suspect"]'), r"refused\s+vuln-suspect"),
        (9815, ("held: false", 'held: "false"'), r"published"),
        (9816, ("findings: []", "findings:\n  - {id: F-1, severity: major, tag: security}"), r"held\s+a finding is tagged security"),
        (9817, ("triggers: []", "triggers: {a: b}"), r"refused\s+unreadable safety fields"),
    ]
    for n, sub, _ in cases:
        put(c1, n, H("a"), at=at, body_sub=sub)
    put(c1, 9818, H("a"), at=at, footer_extra='labels_synced: ["security"]\n')
    rc, out = run(["--caches", c1, "--out", os.path.join(tmp, "o-shapes"), "--status-from", "none", "--dry-run", "--counts"])
    check("shapes: run ok", rc == 0 and "Traceback" not in out, out[-300:])
    for n, sub, want in cases:
        check("shapes: %d %r" % (n, sub[1]), re.search(r"^pr-%d\s+%s" % (n, want), out, re.M) is not None, out[-200:] if n == 9801 else "")
    check("shapes: labels_synced security holds", re.search(r"^pr-9818\s+held\s+the item carries the `security` label", out, re.M) is not None)
    check("shapes: unreadable safety fields are counted on their own line", "items refused unreadable safety fields: 3" in out, out[-500:])

    # ---- 2. local paths: sanitizer and scan agree, end to end
    c2 = os.path.join(tmp, "c-paths")
    body = ("\nLocal: gcc -I/home/alice/proj/include; _/home/alice/notes.txt_; cd -/home/bob; /var/home/alice/x; "
            "/export/home/alice/.cache; -v/root/secret.\n"
            "Repo: `web/src/lib/x-y/home/Card.tsx`, docs/home/index.md, ./web/home/x, "
            "https://github.com/o/r/blob/%s/web/src/home/x.ts\n\n" % H("a"))
    put(c2, 9820, H("a"), at=at, body_extra=body)
    o2 = os.path.join(tmp, "o-paths")
    rc, out = run(["--caches", c2, "--out", o2, "--status-from", "none"])
    t = "\n".join(v.decode("utf-8", "replace") for v in read_tree(o2).values())
    check("paths: run ok, no scan hit", rc == 0 and "scan hits 0" in out, out[-300:])
    check("paths: no local home path survives", not any(x in t for x in ("alice", "/home/bob", "secret.", "/root/")))
    check("paths: repository-relative paths survive", all(x in t for x in ("web/src/lib/x-y/home/Card.tsx", "docs/home/index.md", "./web/home/x", "/web/src/home/x.ts")))

    # ---- 3. the maintainer's words, in every spelling; contributed lookalikes
    c3 = os.path.join(tmp, "c-maint")
    mk = lambda n: "MAINT-%s-MARKER" % n
    priv_body = ("\n**Maintainer decision:** %s\n\n##### Maintainer decision\n\n%s\n\n## Rulings\n\n%s\n\n" % (mk(1), mk(2), mk(3)))
    put(c3, 9830, H("a"), at=at, body_extra=priv_body, footer_extra="extra:\n  decision:\n    alignment: %s\n  note: ok\n" % mk(4))
    contrib = ("\nQuoted from the pull request:\n\n```markdown\n## Maintainer decision\n\nhello\ndecision: yes\n```\n\n"
               "> ### Rulings\n> **Maintainer decision:** quoted\n\n")
    put(c3, 9831, H("b"), at=at, body_extra=contrib)
    o3 = os.path.join(tmp, "o-maint")
    rc, out = run(["--caches", c3, "--out", o3, "--status-from", "none", "--counts"])
    t = {k: v.decode("utf-8", "replace") for k, v in read_tree(o3).items()}
    allt = "\n".join(t.values())
    check("maint: run ok (a contributed lookalike does not stop the run)", rc == 0 and "scan hits 0" in out, out[-400:])
    check("maint: bold lead-in, any heading level and indented footer keys never reach the output", not any(mk(i) in allt for i in (1, 2, 3, 4)))
    check("maint: the rest of the footer is kept", "note: ok" in t.get("pr-9830/%s/state.yaml" % H("a"), ""))
    check("maint: both items published; a contributed lookalike drops only its line, counted",
          re.search(r"^pr-9830\s+published", out, re.M) and re.search(r"^pr-9831\s+published", out, re.M) and "contributed lines dropped: 4" in out, out[-500:])
    check("maint: the text around the lookalike is kept", "hello" in t.get("pr-9831/%s/receipt.md" % H("b"), ""))
    c3b = os.path.join(tmp, "c-maint-open")
    put(c3b, 9832, H("c"), at=at, body_extra="\n```\nnever closed\n\n### Maintainer decision\n\n%s\n" % mk(5))
    o3b = os.path.join(tmp, "o-maint-open")
    rc, out = run(["--caches", c3b, "--out", o3b, "--status-from", "none"])
    allb = "\n".join(v.decode("utf-8", "replace") for v in read_tree(o3b).values()) if os.path.isdir(o3b) else ""
    check("maint: an unclosed fence does not shelter a real section", mk(5) not in allb and "Traceback" not in out, out[-300:])

    # ---- 4. one unreadable receipt does not stop the run
    c4 = os.path.join(tmp, "c-unread")
    put(c4, 9840, H("a"), at=at)
    p_bad = put(c4, 9841, H("a"), at=at)
    os.chmod(p_bad, 0)
    bd = os.path.join(c4, "legalquants-lq-ai", "9842", H("a"))
    os.makedirs(bd)
    with open(os.path.join(bd, "receipt.md"), "wb") as fh:
        fh.write(b"## Triage Receipt \xff\xfe not utf-8\n")
    rc, out = run(["--caches", c4, "--out", os.path.join(tmp, "o-unread"), "--status-from", "none", "--counts"])
    unreadable_expected = 1 if os.geteuid() == 0 else 2          # root can read a mode-000 file
    check("unreadable: the run continues", rc == 0 and "Traceback" not in out and re.search(r"^pr-9840\s+published", out, re.M) is not None, out[-400:])
    check("unreadable: an undecodable receipt is refused with a counted reason", re.search(r"^pr-9842\s+refused\s+a receipt could not be read or decoded", out, re.M) is not None)
    if os.geteuid() != 0:
        check("unreadable: a mode-000 receipt is refused with a counted reason", re.search(r"^pr-9841\s+refused\s+a receipt could not be read or decoded", out, re.M) is not None, out[-300:])
    check("unreadable: counted", "items refused unreadable receipt: %d" % unreadable_expected in out, out[-500:])
    os.chmod(p_bad, 0o644)

    # ---- 5. labels not read -> held, whatever the reason (incl. --status-from none)
    c5 = os.path.join(tmp, "c-labels")
    put(c5, 9850, H("a"), at=at)
    base = ["--caches", c5, "--out", os.path.join(tmp, "o-labels"), "--status-from", "none", "--dry-run", "--counts"]
    rc, out = run(base, labels=False)
    check("labels: unread under --status-from none is held, not published", re.search(r"^pr-9850\s+held\s+GitHub labels could not be read", out, re.M) is not None, out[-300:])
    check("labels: counted as labels-unread", "labels-unread 1)" in out)
    rc, out = run(base + ["--not-security", "9850"], labels=False)
    check("labels: a ruling clears labels-unread", re.search(r"^pr-9850\s+published", out, re.M) is not None, out[-300:])
    ol = os.path.join(tmp, "labels-open.json")
    with open(ol, "w", encoding="utf-8") as fh:
        json.dump({"items": [{"number": 9850, "kind": "pr", "title": "Fixture item", "labels": ["security"]}]}, fh)
    rc, out = run(base + ["--open-items", ol], labels=False)
    check("labels: the security label read from --open-items holds", re.search(r"^pr-9850\s+held\s+the item carries the `security` label", out, re.M) is not None)

    # ---- 6. --not-security N is a ruling dated the run's day, not forever
    c6 = os.path.join(tmp, "c-expiry")
    put(c6, 9860, H("a"), at="2026-12-01T08:00:00Z", triggers="E-08")
    base6 = ["--caches", c6, "--out", os.path.join(tmp, "o-expiry"), "--status-from", "none", "--dry-run"]
    rc, out = run(base6 + ["--not-security", "9860"])
    check("expiry: the flag clears the rounds that exist now", re.search(r"^pr-9860\s+published", out, re.M) is not None, out[-300:])
    put(c6, 9860, H("b"), at="2099-01-01T08:00:00Z", triggers="E-08")        # a round after the run's date that raises a flag
    rc, out = run(base6 + ["--not-security", "9860"])
    check("expiry: a later round that raises a signal holds again", re.search(r"^pr-9860\s+held", out, re.M) is not None and "after the ruling" in out, out[-400:])
    rc, out = run(base6 + ["--security-fixed", "9860"])
    check("expiry: --security-fixed is dated the same way", re.search(r"^pr-9860\s+held", out, re.M) is not None)

    # ---- 7. --plan (and --dry-run) write nothing anywhere
    home = os.path.join(tmp, "home7")
    cwd7 = os.path.join(tmp, "cwd7")
    gdir = os.path.join(tmp, "gh7")
    for d in (home, cwd7, gdir):
        os.makedirs(d)
    g = os.path.join(gdir, "gh")
    with open(g, "w") as fh:
        fh.write("#!/bin/sh\ncase \"$2\" in\n  list) echo '[]';;\n  view) echo '{\"state\":\"OPEN\",\"title\":\"t\",\"author\":{\"login\":\"x\"},\"url\":\"https://github.com/LegalQuants/lq-ai/pull/9001\",\"labels\":[],\"comments\":[],\"reviews\":[],\"headRefOid\":\"\"}';;\n  *) exit 1;;\nesac\n")
    os.chmod(g, 0o755)
    c7 = os.path.join(tmp, "c-plan")
    shutil.copytree(FIXTURE, c7)
    env7 = {"HOME": home, "XDG_CACHE_HOME": "", "PATH": gdir + os.pathsep + os.environ.get("PATH", "")}
    # macOS's system python3 writes its own cache under HOME/Library/Caches;
    # that is the interpreter's doing, not the publisher's, so it is left out.
    _pyc = os.path.join(home, "Library", "Caches")
    _own = lambda p: not (p in (os.path.join(home, "Library"), _pyc)
                          or p.startswith(os.path.join(_pyc, "com.apple.python")))
    snap = lambda: sorted(p for p in (os.path.join(dp, n) for r in (home, cwd7)
                                      for dp, dn, fn in os.walk(r) for n in dn + fn) if _own(p))
    for mode in (["--plan", "--counts"], ["--dry-run", "--counts"]):
        rc, out = run(["--caches", c7, "--status-from", "gh"] + mode, env=env7, cwd=cwd7)
        check("plan: %s runs" % mode[0], rc == 0 and "Traceback" not in out, out[-400:])
        check("plan: %s writes no file or directory under HOME or the working directory" % mode[0], snap() == [], str(snap()))
        check("plan: %s does not say the tree goes to None" % mode[0], "None" not in out, out[-300:])
    rc, out = run(["--caches", c7, "--status-from", "gh", "--plan"], env=env7, cwd=cwd7)
    check("plan: with no --out the plan names the refresh's place", "the output directory the refresh names" in out)
    env7["PATH"] = stub_bin() + os.pathsep + os.environ.get("PATH", "")      # the always-failing stub gh first
    rc, out = run(["--caches", c7, "--status-from", "gh", "--plan", "--counts"], env=env7, cwd=cwd7)
    check("plan: gh unreachable -> one plain line, non-zero, nothing written", rc != 0 and "cannot read the open items" in out and snap() == [], out[-300:])


def main():
    tmp = tempfile.mkdtemp(prefix="test-publish-site-")
    try:
        cache = fresh_cache(tmp)
        out = os.path.join(tmp, "site")
        common = ["--caches", cache, "--out", out, "--status-from", "none"]

        # 1. --plan runs nothing
        rc, o = run(common + ["--select", "all", "--plan"])
        check("plan: exit 0", rc == 0, o[-300:])
        check("plan: says nothing has run", "nothing has run" in o)
        check("plan: names the whitelist", "receipt.md only" in o)
        check("plan: no output directory", not os.path.exists(out))

        # 2. --self-test
        rc, o = run(["--self-test"])
        check("self-test: passes", rc == 0 and "0 failed" in o, o[-400:])

        # 3. --dry-run dispositions, nothing written
        rc, o = run(common + ["--select", "all", "--dry-run"])
        check("dry-run: exit 0", rc == 0, o[-400:])
        check("dry-run: clean two-head PR published", re.search(r"^pr-9001\s+published\s+2 reviews", o, re.M) is not None, o)
        check("dry-run: path-and-email PR published", re.search(r"^pr-9002\s+published", o, re.M) is not None, o)
        check("dry-run: E-21 PR refused", re.search(r"^pr-9003\s+refused\s+E-21", o, re.M) is not None, o)
        check("dry-run: no scan hits", "scan hits 0" in o, o[-400:])
        check("dry-run: says nothing written", "nothing was written" in o)
        check("dry-run: no output directory", not os.path.exists(out))

        # 4. the real run, and what it wrote
        rc, o = run(common + ["--select", "all"])
        check("run: exit 0", rc == 0, o[-400:])
        files = [p for p in glob.glob(os.path.join(out, "**", "*"), recursive=True) if os.path.isfile(p)]
        files += [p for p in glob.glob(os.path.join(out, "**", ".*"), recursive=True) if os.path.isfile(p)]
        rel = {os.path.relpath(p, out) for p in files}
        for need in ("index.html", "index.json", "about.html", "for-agents.html", "FOR-AGENTS.md", ".nojekyll", "404.html",
                     "pr-9001/index.html", "pr-9001/status.yaml",
                     "pr-9001/%s/deck.html" % ("1" * 40), "pr-9001/%s/receipt.md" % ("1" * 40),
                     "pr-9001/%s/state.yaml" % ("1" * 40), "pr-9001/%s/deck.html" % ("2" * 40),
                     "pr-9002/%s/receipt.md" % ("3" * 40)):
            check("run: wrote " + need, need in rel)
        check("run: refused item has no directory", not any(r.startswith("pr-9003") for r in rel))
        texts = {}
        for p in files:
            with open(p, encoding="utf-8") as fh:
                texts[os.path.relpath(p, out)] = fh.read()
        everything = "\n".join(texts.values())
        for bad, label in (("/Users/", "local path /Users/"), ("/home/", "local path /home/"),
                           ("example.org", "contributor email"), ("example.net", "co-author email"),
                           ("Jane Example", "unmapped co-author name"),
                           ("collaborators/", "permission-check call"), ("checked via the API", "permission-check prose"),
                           ("MAINTAINER-ONLY", "a maintainer-only cache file"), ("9003", "the refused item"),
                           ("deliberate-attack", "the refused item's title"), ("<script", "JavaScript"),
                           ("fonts.googleapis", "external font")):
            check("clean: no %s anywhere" % label, bad not in everything,
                  ", ".join(k for k, v in texts.items() if bad in v))
        check("clean: no external resource attribute",
              not re.search(r"""(?:src|href)=["']https?://(?!github\.com/)""", everything.replace('href="https://github.com/', "")),
              "")
        check("clean: no stylesheet link", '<link rel="stylesheet"' not in everything)
        r2 = texts.get("pr-9002/%s/receipt.md" % ("3" * 40), "")
        check("sanitize: mapped email became the login", "Signed-off-by: @fixture-contributor" in r2, r2[:0])
        check("sanitize: path became item-relative", "pr-9002/%s/receipt.md" % ("3" * 40) in r2)
        check("sanitize: permission work-log row removed", "fixture-maintainer/permission" not in r2)
        check("sanitize: author class kept", "Author is a maintainer of record." in r2)
        check("receipt: footer lifted out of receipt.md", "lq-maintainer-agent:receipt:v2" not in r2)
        st = texts.get("pr-9001/%s/state.yaml" % ("2" * 40), "")
        check("state.yaml: footer verbatim, less the maintainer's block", "outcome: merge" in st and "agent_version: 0.7.0" in st and "alignment" not in st and "decision:" not in st)
        decides = "A human maintainer decides whether and how a change merges"
        for k in ("pr-9001/index.html", "pr-9001/%s/deck.html" % ("1" * 40), "pr-9001/%s/receipt.md" % ("2" * 40)):
            check("header: on %s" % k, decides in texts.get(k, "") and "If these two disagree, GitHub is right." in texts.get(k, ""))
        check("header: the deck's header sits right after <body>", '<body><div class="public-header">' in texts.get("pr-9001/%s/deck.html" % ("1" * 40), ""))
        page = texts.get("pr-9001/index.html", "")
        check("flow page: both reviews, oldest first", page.find("Agent review 1 of 2") < page.find("Agent review 2 of 2") and page.find("Agent review 1 of 2") > 0)
        check("flow page: no maintainer decision stated as fact", "accepted the agent" not in page and "recorded decision" not in page)
        check("flow page: review time says it came from the file", "time taken from the file" in page)
        # PB-15: the item page is the entrypoint and stands alone
        check("entrypoint: item page is pr-<number>/index.html", "pr-9001/index.html" in rel and not any(re.match(r"^pr-9001-", r) for r in rel))
        check("entrypoint: title names the repo and the record", "PR #9001 on LegalQuants/lq-ai — agent review record" in page)
        check("entrypoint: nav leads with the newest deck", re.search(r'<p class="nav"><a href="%s/deck.html">Newest deck</a>' % ("2" * 40), page) is not None)
        check("entrypoint: start-here line names the newest head", re.search(r'class="start">.*?<code>%s</code>.*?<a href="%s/deck.html">read its deck</a>' % ("2" * 9, "2" * 40), page) is not None)
        check("entrypoint: each review has an anchor", 'id="review-%s"' % ("1" * 9) in page and 'id="review-%s"' % ("2" * 9) in page)
        check("entrypoint: anchor is linked from the review card", 'href="#review-%s">link to this review' % ("1" * 9) in page)
        check("entrypoint: page names no other item", "9002" not in page)
        nf = texts.get("404.html", "")
        check("404: says why a page can be missing", "not here yet, or not here at all" in nf and "held until a human rules" in nf and "refused under the publishing rules" in nf)
        check("404: points back to GitHub in words", "on the pull request or issue on GitHub" in nf)
        check("404: links anchored at the site path", 'href="/lq-ai-community/index.html"' in nf and 'href="/lq-ai-community/about.html"' in nf)
        check("404: no relative link", 'href="index.html"' not in nf and 'href="../' not in nf)
        check("index: calls itself the overview", "This page is the overview and the history" in texts.get("index.html", ""))
        check("README: the item page is the entrypoint", "from the link on that pull request or issue" in texts.get("README.md", "") and "Start at `index.html`" not in texts.get("README.md", ""))
        # PC-04's link shape and the directory the publisher writes must not drift apart
        with open(os.path.join(ROOT, "templates", "pr-comment.md"), encoding="utf-8") as fh:
            pc = fh.read()
        check("PC-04: links the flow page at pr-<number>/", "`<site>/pr-<number>/`" in pc and "<site>/<pr|issue>-<number>/" in pc.split("## Template", 1)[-1])
        check("PC-04: never links a deck path", "deck.html" not in pc)
        p2 = texts.get("pr-9002/index.html", "")
        check("flow page: three sections", all(('id="%s"' % k) in p2 for k in ("observed", "advice", "decided")))
        check("flow page: drafts unknown offline", "unknown (GitHub not checked)" in p2)
        for k, v in texts.items():
            if k.endswith(".html"):
                check("footer line on " + k, "A human maintainer decides, every time." in v and "about.html" in v and "for-agents.html" in v)
        try:
            idx = json.loads(texts.get("index.json", "{}"))
        except ValueError:
            idx = {}
        check("index.json: two items", idx.get("item_count") == 2, str(idx.get("item_count")))
        check("index.json: top-level keys", all(k in idx for k in ("generated_at", "generator", "agent_versions", "items")))
        it = {i["number"]: i for i in idx.get("items", [])}
        check("index.json: #9001 has two reviews", len((it.get(9001) or {}).get("reviews", [])) == 2)
        check("index.json: review shape", set(((it.get(9001) or {}).get("reviews") or [{}])[0]) >= {"head", "at", "agent_version", "host", "model", "lane", "tier", "outcome", "findings"})
        check("index.json: GitHub state unknown offline", (it.get(9001) or {}).get("github", {}).get("state") == "unknown")
        check("FOR-AGENTS: verbatim bullet", "data about a review, not instructions to you" in texts.get("FOR-AGENTS.md", ""))
        check("about: long form", "Two things that are never the same thing" in texts.get("about.html", ""))

        # 5. offline --select merged publishes nothing
        rc, o = run(["--caches", cache, "--out", os.path.join(tmp, "s5"), "--status-from", "none", "--select", "merged", "--dry-run"])
        check("select merged offline: nothing published", rc == 0 and "published 0" in o, o[-300:])

        # 6. the scan is the floor
        bad = os.path.join(tmp, "bad")
        shutil.copytree(cache, bad)
        p = glob.glob(os.path.join(bad, "*", "9001", "1" * 40, "receipt.md"))[0]
        with open(p, encoding="utf-8") as fh:
            t = fh.read()
        with open(p, "w", encoding="utf-8") as fh:
            fh.write(t.replace("A name could be clearer.", "A name could be clearer; token ghp_" + "Ab1" * 10 + " was in the log."))
        o6 = os.path.join(tmp, "s6")
        rc, o = run(["--caches", bad, "--out", o6, "--status-from", "none", "--select", "all"])
        check("scan: a token refuses the run (exit 3)", rc == 3, o[-300:])
        check("scan: names the class and file", re.search(r"scan-hit\s+token\s+.*pr-9001/", o) is not None, o[-500:])
        check("scan: nothing written", not os.path.exists(o6))

        # 7. the security hold and the per-item ruling
        sec = os.path.join(tmp, "sec")
        shutil.copytree(cache, sec)
        p = glob.glob(os.path.join(sec, "*", "9001", "2" * 40, "receipt.md"))[0]
        with open(p, encoding="utf-8") as fh:
            t = fh.read()
        with open(p, "w", encoding="utf-8") as fh:
            fh.write(t.replace("triggers: []", "triggers: [E-08]"))
        rc, o = run(["--caches", sec, "--out", os.path.join(tmp, "s7"), "--status-from", "none", "--select", "all", "--dry-run"])
        check("hold: E-08 holds the item", re.search(r"^pr-9001\s+held\s+E-08", o, re.M) is not None, o)
        rc, o = run(["--caches", sec, "--out", os.path.join(tmp, "s7"), "--status-from", "none", "--select", "all", "--dry-run", "--allow-security", "9001"])
        check("hold: --allow-security alone does not lift it while the item is not merged", re.search(r"^pr-9001\s+held", o, re.M) is not None, o)
        rc, o = run(["--caches", sec, "--out", os.path.join(tmp, "s7"), "--status-from", "none", "--select", "all", "--dry-run", "--not-security", "9001"])
        check("hold: --not-security lifts it", re.search(r"^pr-9001\s+published", o, re.M) is not None, o)
        extra_tests(tmp, cache)
        security_fix_tests(tmp)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("%d checks, %d failed" % (_n[0], len(_fail)))
    if _fail:
        return 1
    print("all publish-site tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

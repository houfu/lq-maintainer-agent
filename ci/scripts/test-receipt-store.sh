#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-receipt-store: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/receipt-store.sh (v0.9 component 2).

Offline and read-only. Every run uses a temporary HOME holding a copy of
ci/fixtures/receipt-store/ laid out as the three real stores; the real
directories are never read. Properties under test:

  - root: env beats site.conf beats the host data directory; none -> exit 3;
    the second line names the rule;
  - stores: only stores that exist, de-duplicated by real path, site.conf
    CACHES added, archive root included;
  - rounds: oldest first across stores; one round for a head found in two
    stores; differing copies said so; footer v1, v2, v3 parse; file time is
    marked as such; a receipt with no footer (or an unknown version) is
    listed as such; another repo's receipts never appear;
  - prior: exact head (and pin) or exit 4; no-footer receipts are never
    prior state; --latest finds the newest earlier round; --json;
  - an unreadable store fails closed, naming it;
  - nothing under the stores changes.

Run from the repo root: sh ci/scripts/test-receipt-store.sh
"""

import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile

SCRIPT = os.path.abspath("skills/triage/scripts/receipt-store.sh")
FIX = os.path.abspath("ci/fixtures/receipt-store")
A, B, C, D, E = "a" * 40, "b" * 40, "c" * 40, "d" * 40, "e" * 40
PIN1, PIN2 = "1" * 40, "2" * 40
REPO = "LegalQuants/lq-ai"
NOW = "2026-12-23T10:00:00Z"
checks = 0
failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def make_home():
    home = tempfile.mkdtemp(prefix="rs-home-")
    dest = {
        "codex": ".codex/plugins/data/lq-maintainer-lq-maintainer-agent",
        "claude": ".claude/plugins/data/lq-maintainer-lq-maintainer-agent",
        "inline": ".claude/plugins/data/lq-maintainer-inline",
    }
    for src, rel in dest.items():
        shutil.copytree(os.path.join(FIX, src), os.path.join(home, rel))

    def touch(path, iso):
        t = __import__("datetime").datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
        os.utime(path, (t, t))
    base = os.path.join(home, dest["codex"], "legalquants-lq-ai", "101")
    touch(os.path.join(base, A, "receipt.md"), "2026-11-20T09:00:00Z")
    touch(os.path.join(base, C, "receipt.md"), "2026-12-10T09:00:00Z")
    touch(os.path.join(home, dest["claude"], "LegalQuants-lq-ai", "101", C, "receipt.md"), "2026-12-09T09:00:00Z")
    touch(os.path.join(home, dest["inline"], "legalquants-lq-ai", "101", D, "receipt.md"), "2026-12-15T09:00:00Z")
    return home, {k: os.path.join(home, v) for k, v in dest.items()}


def run(home, args, env=None):
    e = {k: v for k, v in os.environ.items()
         if not (k.startswith("CLAUDE") or k.startswith("PLUGIN") or k.startswith("CODEX") or k.startswith("LQ_"))}
    e["HOME"] = home
    e["LQ_RECEIPT_STORE_NOW"] = NOW
    if env:
        e.update(env)
    p = subprocess.run(["sh", SCRIPT] + args, capture_output=True, text=True, env=e)
    return p.returncode, p.stdout, p.stderr


def tree_hash(stores):
    """Hash the receipt stores only. The rest of the fake home is not the
    script's to keep still: macOS's system python3 writes a cache there."""
    h = hashlib.sha256()
    for root in sorted(stores.values()):
        for d, _, fs in sorted(os.walk(root)):
            for f in sorted(fs):
                p = os.path.join(d, f)
                h.update(p.encode())
                with open(p, "rb") as fh:
                    h.update(fh.read())
    return h.hexdigest()


def main():
    home, st = make_home()
    before = tree_hash(st)
    item = ["--repo", REPO, "--number", "101"]

    print("root")
    rc, out, err = run(home, ["root"])
    ok(rc == 3 and "no archive root" in err, "no env, no conf, no host data dir -> exit 3 with a reason")
    data = os.path.join(home, "host-data")
    rc, out, err = run(home, ["root"], {"CLAUDE_PLUGIN_DATA": data})
    ok(rc == 0 and out.splitlines()[0] == data and "CLAUDE_PLUGIN_DATA" in out.splitlines()[1], "host data dir used as today; rule named on line 2")
    rc, out, err = run(home, ["root"], {"CLAUDE_PLUGIN_DATA": "/x/claude", "PLUGIN_DATA": data})
    ok(out.splitlines()[0] == data, "PLUGIN_DATA is read before CLAUDE_PLUGIN_DATA (as the hook's canary does)")
    os.makedirs(os.path.join(home, ".lq-maintainer"))
    with open(os.path.join(home, ".lq-maintainer", "site.conf"), "w") as fh:
        fh.write('PLUGIN_ROOT="/x"\nPUBLISH="no"\nARCHIVE_ROOT="${HOME}/archive"\n')
    rc, out, err = run(home, ["root"], {"CLAUDE_PLUGIN_DATA": data})
    ok(out.splitlines()[0] == os.path.join(home, "archive") and "site.conf" in out.splitlines()[1], "site.conf ARCHIVE_ROOT beats the host data dir; ${HOME} expanded")
    envroot = os.path.join(home, "from-env")
    rc, out, err = run(home, ["root"], {"LQ_MAINTAINER_ARCHIVE_ROOT": envroot, "CLAUDE_PLUGIN_DATA": data})
    ok(out.splitlines()[0] == envroot and "LQ_MAINTAINER_ARCHIVE_ROOT" in out.splitlines()[1], "env beats site.conf")
    rc, out, err = run(home, ["root"], {"LQ_MAINTAINER_ARCHIVE_ROOT": "relative/dir"})
    ok(rc == 1 and "absolute" in err, "a relative archive root is refused")
    rc, out, err = run(home, ["root", "--json"], {"LQ_MAINTAINER_ARCHIVE_ROOT": envroot})
    ok(rc == 0 and json.loads(out)["root"] == envroot, "root --json")
    ok(not os.path.exists(envroot) and not os.path.exists(os.path.join(home, "archive")), "root never creates the directory")

    print("stores")
    os.remove(os.path.join(home, ".lq-maintainer", "site.conf"))
    rc, out, err = run(home, ["stores"])
    ok(rc == 0 and out.splitlines() == [st["codex"], st["claude"], st["inline"]], "the three known stores, in order, when no archive root")
    arch = os.path.join(home, "archive")
    os.makedirs(arch)
    rc, out, err = run(home, ["stores"], {"LQ_MAINTAINER_ARCHIVE_ROOT": arch})
    ok(out.splitlines()[0] == arch and len(out.splitlines()) == 4, "an existing archive root is listed first")
    link = os.path.join(home, "link-to-claude")
    os.symlink(st["claude"], link)
    extra = os.path.join(home, "extra-cache")
    os.makedirs(extra)
    with open(os.path.join(home, ".lq-maintainer", "site.conf"), "w") as fh:
        fh.write('CACHES="%s,%s,%s/nope"\n' % (link, extra, home))
    rc, out, err = run(home, ["stores"])
    ok(out.splitlines() == [st["codex"], st["claude"], st["inline"], extra], "CACHES added; symlink to a known store de-duplicated; missing path skipped")
    rc, out, err = run(home, ["stores", "--json"])
    ok(json.loads(out)["stores"][-1] == extra, "stores --json")
    os.remove(os.path.join(home, ".lq-maintainer", "site.conf"))
    os.remove(link)
    os.rmdir(extra)
    os.rmdir(arch)

    print("rounds")
    rc, out, err = run(home, ["rounds"] + item + ["--json"])
    rs = json.loads(out)["rounds"]
    ok(rc == 0 and [r["head"] for r in rs] == [A, B, C, D], "four rounds, oldest first, other repo excluded")
    ra, rb, rc_, rd = rs
    ok(ra["footer_version"] == "v1" and ra["reviewed_at_source"] == "file-modified-time" and ra["reviewed_at"] == "2026-11-20T09:00:00Z",
       "v1 footer, no reviewed_at: file modified time, marked")
    ok(rb["footer_version"] == "v3" and rb["reviewed_at_source"] == "footer" and rb["reviewed_at"] == "2026-12-01T10:00:00Z",
       "v3 footer: its own reviewed_at")
    ok(len(rb["stores"]) == 2 and not rb["copies_differ"] and rb["canon_pin"] == PIN1, "same head in two stores is one round naming both; identical")
    ok(rc_["footer_version"] == "v2" and rc_["copies_differ"] and len(rc_["stores"]) == 2 and rc_["canon_pin"] == PIN2,
       "v2 footer; the two copies differ and it says so")
    ok(not rd["usable"] and rd["footer_version"] is None and rd["note"] == "no footer", "no footer is listed as such")
    rc, out, err = run(home, ["rounds"] + item)
    lines = out.splitlines()
    ok(len(lines) == 4 and "(file modified time)" in lines[0] and "(file modified time)" not in lines[1] and "COPIES DIFFER" in lines[2]
       and "footer=none (no footer)" in lines[3], "text form carries the same facts")
    rc, out, err = run(home, ["rounds", "--repo", REPO, "--number", "55", "--json"])
    r55 = json.loads(out)["rounds"]
    ok(len(r55) == 1 and r55[0]["head"] == "issue" and r55[0]["kind"] == "issue" and r55[0]["canon_pin"] == PIN1, "an issue round (head `issue`) is found")
    rc, out, err = run(home, ["rounds", "--repo", REPO, "--number", "102", "--json"])
    r102 = json.loads(out)["rounds"]
    ok(len(r102) == 1 and not r102[0]["usable"] and "v4" in r102[0]["note"], "an unknown footer version is not usable")
    rc, out, err = run(home, ["rounds", "--repo", REPO, "--number", "999"])
    ok(rc == 0 and "no rounds found" in out, "no rounds is not an error")
    rc, out, err = run(home, ["rounds", "--repo", "nonsense", "--number", "1"])
    ok(rc == 2, "bad --repo is a usage error")

    print("prior")
    rc, out, err = run(home, ["prior"] + item + ["--head", B])
    ok(rc == 0 and out.splitlines()[0].endswith(os.path.join(B, "receipt.md")) and "reviewed 3 weeks ago" in out, "exact head: path and age in plain words")
    rc, out, err = run(home, ["prior"] + item + ["--head", A])
    ok(rc == 0 and "file modified 4 weeks ago" in out and "no reviewed_at" in out, "age from file time says so")
    rc, out, err = run(home, ["prior"] + item + ["--head", B, "--canon-pin", PIN1[:12]])
    ok(rc == 0, "canon pin matches by prefix")
    rc, out, err = run(home, ["prior"] + item + ["--head", B, "--canon-pin", PIN2])
    ok(rc == 4 and "pin" in err, "wrong canon pin -> exit 4")
    rc, out, err = run(home, ["prior"] + item + ["--head", "f" * 40])
    ok(rc == 4 and "no receipt for this head" in err, "unknown head -> exit 4, plain message")
    rc, out, err = run(home, ["prior"] + item + ["--head", D])
    ok(rc == 4, "a receipt with no footer is never prior state")
    rc, out, err = run(home, ["prior"] + item + ["--head", C, "--json"])
    j = json.loads(out)
    ok(rc == 0 and j["copies_differ"] and j["age"] == "1 week ago" and j["path"].endswith(os.path.join(C, "receipt.md")), "--json; differing copies flagged; newest copy chosen")
    ok("codex" in j["path"], "the newer of two differing copies (by file time) is the path given")
    new = "9" * 40
    rc, out, err = run(home, ["prior"] + item + ["--head", new, "--latest"])
    ok(rc == 0 and out.splitlines()[0].endswith(os.path.join(C, "receipt.md")), "--latest: newest usable earlier round (the no-footer round is skipped)")
    rc, out, err = run(home, ["prior"] + item + ["--head", B, "--latest"])
    ok(rc == 0 and out.splitlines()[0].endswith(os.path.join(A, "receipt.md")), "--latest for a head that has its own round: the round before it")
    rc, out, err = run(home, ["prior"] + item + ["--head", A, "--latest"])
    ok(rc == 4 and "no earlier round" in err, "--latest with nothing earlier -> exit 4")
    rc, out, err = run(home, ["prior"] + item + ["--head", "short"])
    ok(rc == 2, "a short head is a usage error")

    print("fail closed")
    ok(tree_hash(st) == before, "nothing under the stores changed")
    if os.geteuid() != 0:
        os.chmod(st["claude"], 0)
        rc, out, err = run(home, ["rounds"] + item)
        ok(rc == 1 and st["claude"] in err and out == "", "unreadable store: named, non-zero, nothing printed")
        rc, out, err = run(home, ["stores"])
        ok(rc == 1 and st["claude"] in err, "stores also fails closed")
        os.chmod(st["claude"], stat.S_IRWXU)
    else:
        print("  skip unreadable-store test (running as root)")
    bad = os.path.join(home, ".codex/plugins/data/lq-maintainer-lq-maintainer-agent")
    shutil.rmtree(bad)
    open(bad, "w").close()
    rc, out, err = run(home, ["stores"])
    ok(rc == 1 and "not a directory" in err, "a store that is a file fails closed")

    rc, out, err = run(home, ["--help"])
    ok(rc == 0 and out.startswith("lq-maintainer-agent -- skills/triage/scripts/receipt-store.sh")
       and "prior" in out and "Exit:" in out, "--help prints the usage text, not the launcher line")

    shutil.rmtree(home, ignore_errors=True)
    print("\n%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

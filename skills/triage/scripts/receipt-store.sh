#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "receipt-store: python3 not found on PATH" >&2; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """lq-maintainer-agent -- skills/triage/scripts/receipt-store.sh

One archive root for new receipts, and one way to find earlier rounds of an
item across every store on this machine. READ-ONLY: it never writes, moves
or deletes a receipt, a store or a configuration file.

Why: the agent writes a receipt after each review at
  <store>/<repo-dir>/<number>/<40-hex head SHA | issue>/receipt.md
(<repo-dir> is `owner-name`, matched case-insensitively). A maintainer's
machine has several stores (one per host), and a session in one host does
not see the other's. This script gives every host the same answer to "where
do I write?" and "what did earlier rounds say?".

Usage
  sh receipt-store.sh root   [--json]
  sh receipt-store.sh stores [--json]
  sh receipt-store.sh rounds --repo <owner/name> --number <n> [--json]
  sh receipt-store.sh prior  --repo <owner/name> --number <n> --head <sha>
                             [--canon-pin <sha>] [--latest] [--json]

root     Prints the ONE archive root new receipts are written to, then, on a
         second line, the rule that chose it. Order:
           1. env LQ_MAINTAINER_ARCHIVE_ROOT
           2. key ARCHIVE_ROOT in ~/.lq-maintainer/site.conf (same file and
              same KEY="value" shape as publish/site-refresh.sh; read, never
              executed; ~, $HOME and ${HOME} are expanded)
           3. the data directory the host supplies: PLUGIN_DATA, else
              CLAUDE_PLUGIN_DATA (the same variables the hook's canary
              reports as `data=`; rules/runtime.md RT-02)
         If none is set it exits 3: ask the maintainer, never invent a path.
stores   Every store that exists, one path per line: the archive root, the
         three known stores (~/.codex/plugins/data/lq-maintainer-lq-
         maintainer-agent, ~/.claude/plugins/data/lq-maintainer-lq-
         maintainer-agent, ~/.claude/plugins/data/lq-maintainer-inline), the
         host's data directory, and each entry of CACHES in site.conf.
         De-duplicated by real path.
rounds   Every reviewed round of the item across all stores, oldest first:
         head (or `issue`), reviewed_at (the footer's, else the file's
         modified time, marked), footer version, the stores holding it, the
         canon pin. The same head in two stores is one round naming both;
         if the two files differ it says so. A receipt with no usable footer
         is listed as "no footer".
prior    The receipt path for that exact head (and canon pin when given),
         with its age in plain words. Exit 4, "no receipt for this head", if
         there is none. With --latest: the newest round of a DIFFERENT head
         (earlier than this head's own round, if it has one). A receipt with
         no usable footer is never used as prior state.

Footer: the HTML comment whose first line is lq-maintainer-agent:receipt:v1,
v2 or v3. Read: reviewed_at (v3), and the `pinned` block (pr_head_sha,
canon_sha, agent_version). Anything else is ignored. Python stdlib only; no
import from other scripts.

Environment
  LQ_MAINTAINER_ARCHIVE_ROOT   rule 1 above
  LQ_RECEIPT_STORE_NOW         ISO 8601 UTC time to use as "now" (tests only)
  HOME                         where ~/.lq-maintainer/site.conf and the known
                               stores are looked for

Exit: 0 ok; 1 a store, the configuration or a receipt could not be read
(the path is named; nothing partial is printed); 2 usage; 3 no archive root
could be resolved; 4 no receipt for this head.
"""

import datetime as dt
import hashlib
import json
import os
import re
import sys

KNOWN_STORES = (
    ".codex/plugins/data/lq-maintainer-lq-maintainer-agent",
    ".claude/plugins/data/lq-maintainer-lq-maintainer-agent",
    ".claude/plugins/data/lq-maintainer-inline",
)
HEX40 = re.compile(r"^[0-9a-f]{40}$")
FOOTER = re.compile(r"<!--\s*lq-maintainer-agent:receipt:v(\d+)\b(.*?)-->", re.S)
USABLE_VERSIONS = ("1", "2", "3")


class Fail(Exception):
    def __init__(self, msg, code=1):
        Exception.__init__(self, msg)
        self.code = code


def home():
    return os.environ.get("HOME") or os.path.expanduser("~")


def expand(value):
    h = home()
    v = value.strip()
    if v == "~" or v.startswith("~/"):
        v = h + v[1:]
    v = v.replace("${HOME}", h).replace("$HOME", h)
    return v


def read_conf():
    """KEY="value" assignments from site.conf, read as text, never executed."""
    path = os.path.join(home(), ".lq-maintainer", "site.conf")
    out = {}
    if not os.path.exists(path):
        return out
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines()
    except OSError as e:
        raise Fail("cannot read %s: %s" % (path, e.strerror or e))
    for line in lines:
        m = re.match(r"^\s*([A-Z_][A-Z0-9_]*)=(.*)$", line)
        if not m:
            continue
        val = m.group(2).strip()
        if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
            val = val[1:-1]
        else:
            val = val.split("#")[0].strip()
        out[m.group(1)] = val
    return out


def resolve_root():
    """-> (path, rule) or raises Fail(code 3)."""
    env = os.environ.get("LQ_MAINTAINER_ARCHIVE_ROOT", "").strip()
    if env:
        return absolute(expand(env), "LQ_MAINTAINER_ARCHIVE_ROOT"), "env LQ_MAINTAINER_ARCHIVE_ROOT"
    conf = read_conf().get("ARCHIVE_ROOT", "").strip()
    if conf:
        return absolute(expand(conf), "ARCHIVE_ROOT in site.conf"), "ARCHIVE_ROOT in ~/.lq-maintainer/site.conf"
    for var in ("PLUGIN_DATA", "CLAUDE_PLUGIN_DATA"):
        d = os.environ.get(var, "").strip()
        if d:
            return absolute(d, var), "host data directory (%s)" % var
    raise Fail("no archive root: set LQ_MAINTAINER_ARCHIVE_ROOT or ARCHIVE_ROOT in ~/.lq-maintainer/site.conf, "
               "or run inside a host that reports its data directory; ask the maintainer, never invent a path", 3)


def absolute(path, source):
    if not os.path.isabs(path):
        raise Fail("%s must be an absolute path, got %r" % (source, path))
    return os.path.normpath(path)


def candidate_stores():
    """Ordered candidate paths (may not exist). Root first if resolvable."""
    cands = []
    try:
        cands.append(resolve_root()[0])
    except Fail as e:
        if e.code != 3:
            raise
    for rel in KNOWN_STORES:
        cands.append(os.path.join(home(), rel))
    for var in ("PLUGIN_DATA", "CLAUDE_PLUGIN_DATA"):
        d = os.environ.get(var, "").strip()
        if d and os.path.isabs(d):
            cands.append(d)
    for c in read_conf().get("CACHES", "").split(","):
        c = c.strip()
        if c:
            cands.append(absolute(expand(c), "CACHES in site.conf"))
    return cands


def existing_stores():
    seen, out = set(), []
    for c in candidate_stores():
        if not os.path.lexists(c):
            continue
        real = os.path.realpath(c)
        if real in seen:
            continue
        seen.add(real)
        if not os.path.isdir(real):
            raise Fail("store %s is not a directory" % c)
        if not os.access(real, os.R_OK | os.X_OK):
            raise Fail("cannot read store %s: permission denied" % c)
        out.append(c)
    return out


# --- footer -----------------------------------------------------------------

def parse_iso(s):
    s = (s or "").strip().strip("\"'")
    if not re.match(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-]\d{2}:?\d{2})$", s):
        return None
    try:
        t = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
    except ValueError:
        return None
    if t.tzinfo is None:
        t = t.replace(tzinfo=dt.timezone.utc)
    return t.astimezone(dt.timezone.utc)


def parse_footer(text):
    """-> dict(version, reviewed_at, head, canon, agent_version, note) or None.
    None means: no usable footer. note says why when a marker was present."""
    ms = list(FOOTER.finditer(text))
    if not ms:
        return None
    m = ms[-1]
    ver = m.group(1)
    if ver not in USABLE_VERSIONS:
        return {"unusable": "unrecognised footer version v%s" % ver}
    body = m.group(2)
    info = {"version": "v" + ver, "reviewed_at": None, "head": None, "canon": None, "agent_version": None}
    in_pinned = False
    for line in body.splitlines():
        if not line.strip():
            continue
        top = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$", line)
        if top:
            in_pinned = top.group(1) == "pinned"
            if top.group(1) == "reviewed_at":
                t = parse_iso(top.group(2).split("#")[0])
                info["reviewed_at"] = t
            continue
        if in_pinned:
            sub = re.match(r"^\s+([A-Za-z_][A-Za-z0-9_]*):\s*(\S+)", line)
            if sub:
                k, v = sub.group(1), sub.group(2).strip("\"'")
                if k == "pr_head_sha":
                    info["head"] = v
                elif k == "canon_sha":
                    info["canon"] = v
                elif k == "agent_version":
                    info["agent_version"] = v
    return info


# --- scanning ---------------------------------------------------------------

def repo_dir(repo):
    if not re.match(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", repo or ""):
        raise Fail("--repo must be owner/name", 2)
    return repo.replace("/", "-").lower()


def listdir(path):
    try:
        return sorted(os.listdir(path))
    except OSError as e:
        raise Fail("cannot read %s: %s" % (path, e.strerror or e))


def scan(repo, number):
    """All copies of the item's receipts across stores."""
    want = repo_dir(repo)
    num = str(int(number))
    copies = []
    for store in existing_stores():
        for entry in listdir(store):
            if entry.lower() != want:
                continue
            item = os.path.join(store, entry, num)
            if not os.path.isdir(item):
                continue
            for head in listdir(item):
                if not (HEX40.match(head) or head == "issue"):
                    continue
                rp = os.path.join(item, head, "receipt.md")
                if not os.path.isfile(rp):
                    continue
                try:
                    with open(rp, "rb") as fh:
                        raw = fh.read()
                    mtime = dt.datetime.fromtimestamp(os.path.getmtime(rp), dt.timezone.utc)
                except OSError as e:
                    raise Fail("cannot read %s: %s" % (rp, e.strerror or e))
                text = raw.decode("utf-8", "replace")
                foot = parse_footer(text)
                copies.append({"store": store, "path": rp, "head": head, "mtime": mtime,
                               "sha256": hashlib.sha256(raw).hexdigest(), "footer": foot})
    return copies


def copy_usable(c):
    f = c["footer"]
    if not f or "unusable" in f:
        return False
    if c["head"] != "issue" and f.get("head") and f["head"] != c["head"]:
        return False  # footer names a different head than its folder
    return True


def copy_time(c):
    f = c["footer"]
    if copy_usable(c) and f.get("reviewed_at"):
        return f["reviewed_at"], "footer"
    return c["mtime"], "mtime"


def build_rounds(repo, number):
    by_head = {}
    for c in scan(repo, number):
        by_head.setdefault(c["head"], []).append(c)
    rounds = []
    for head, cs in by_head.items():
        usable = [c for c in cs if copy_usable(c)]
        pool = usable or cs
        pool = sorted(pool, key=lambda c: (copy_time(c)[0], c["store"]), reverse=True)
        primary = pool[0]
        when, src = copy_time(primary)
        f = primary["footer"] if usable else None
        if usable:
            note = None
        elif any(c["footer"] and "unusable" in c["footer"] for c in cs):
            note = [c["footer"]["unusable"] for c in cs if c["footer"] and "unusable" in c["footer"]][0]
        elif any(c["footer"] and c["head"] != "issue" and c["footer"].get("head") not in (None, c["head"]) for c in cs):
            note = "footer names a different head than its folder"
        else:
            note = "no footer"
        rounds.append({
            "head": head,
            "kind": "issue" if head == "issue" else "pr",
            "usable": bool(usable),
            "note": note,
            "time": when,
            "time_source": src,
            "footer_version": f["version"] if f else None,
            "agent_version": f.get("agent_version") if f else None,
            "canon_pin": f.get("canon") if f else None,
            "path": primary["path"],
            "stores": sorted(set(c["store"] for c in cs)),
            "copies": [{"store": c["store"], "path": c["path"]} for c in cs],
            "differ": len(set(c["sha256"] for c in cs)) > 1,
        })
    rounds.sort(key=lambda r: (r["time"], r["head"]))
    return rounds


# --- output -----------------------------------------------------------------

def now():
    env = os.environ.get("LQ_RECEIPT_STORE_NOW")
    if env:
        t = parse_iso(env)
        if t is None:
            raise Fail("LQ_RECEIPT_STORE_NOW is not an ISO 8601 UTC time", 2)
        return t
    return dt.datetime.now(dt.timezone.utc)


def plain_age(t):
    secs = int((now() - t).total_seconds())
    if secs < 0:
        return "in the future (clock skew)"
    if secs < 60:
        return "just now"
    for unit, size in (("week", 604800), ("day", 86400), ("hour", 3600), ("minute", 60)):
        if secs >= size:
            n = secs // size
            return "%d %s%s ago" % (n, unit, "" if n == 1 else "s")
    return "just now"


def iso(t):
    return t.strftime("%Y-%m-%dT%H:%M:%SZ")


def round_json(r):
    return {"head": r["head"], "kind": r["kind"], "usable": r["usable"], "note": r["note"],
            "reviewed_at": iso(r["time"]), "reviewed_at_source": "footer" if r["time_source"] == "footer" else "file-modified-time",
            "footer_version": r["footer_version"], "agent_version": r["agent_version"],
            "canon_pin": r["canon_pin"], "path": r["path"], "stores": r["stores"],
            "copies": r["copies"], "copies_differ": r["differ"]}


def round_line(r):
    t = iso(r["time"]) + ("" if r["time_source"] == "footer" else " (file modified time)")
    ver = r["footer_version"] or ("none (%s)" % r["note"])
    parts = ["head=%s" % r["head"], "reviewed_at=%s" % t, "footer=%s" % ver]
    parts.append("canon=%s" % (r["canon_pin"] or "-"))
    parts.append("stores=%s" % ",".join(r["stores"]))
    if r["differ"]:
        parts.append("COPIES DIFFER")
    return " ".join(parts)


def emit(obj, as_json, lines):
    if as_json:
        sys.stdout.write(json.dumps(obj, indent=2, sort_keys=True) + "\n")
    else:
        for ln in lines:
            sys.stdout.write(ln + "\n")


# --- commands ---------------------------------------------------------------

def parse_args(argv, allowed, flags=()):
    out = {}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--json":
            out["json"] = True
        elif a in flags:
            out[a[2:].replace("-", "_")] = True
        elif a in allowed:
            if i + 1 >= len(argv):
                raise Fail("%s needs a value" % a, 2)
            out[a[2:].replace("-", "_")] = argv[i + 1]
            i += 1
        else:
            raise Fail("unknown argument %s" % a, 2)
        i += 1
    return out


def need(opts, *keys):
    for k in keys:
        if not opts.get(k):
            raise Fail("--%s is required" % k.replace("_", "-"), 2)
    if "number" in keys and not re.match(r"^\d+$", opts["number"]):
        raise Fail("--number must be an integer", 2)


def cmd_root(argv):
    opts = parse_args(argv, ())
    path, rule = resolve_root()
    emit({"root": path, "rule": rule}, opts.get("json"), [path, rule])


def cmd_stores(argv):
    opts = parse_args(argv, ())
    st = existing_stores()
    emit({"stores": st}, opts.get("json"), st)


def cmd_rounds(argv):
    opts = parse_args(argv, ("--repo", "--number"))
    need(opts, "repo", "number")
    rs = build_rounds(opts["repo"], opts["number"])
    emit({"repo": opts["repo"], "number": int(opts["number"]), "rounds": [round_json(r) for r in rs]},
         opts.get("json"), [round_line(r) for r in rs] or ["no rounds found for %s#%s" % (opts["repo"], opts["number"])])


def pin_matches(have, want):
    if not have or not want:
        return False
    have, want = have.lower(), want.lower()
    return have == want or (len(want) >= 7 and have.startswith(want)) or (len(have) >= 7 and want.startswith(have))


def cmd_prior(argv):
    opts = parse_args(argv, ("--repo", "--number", "--head", "--canon-pin"), flags=("--latest",))
    need(opts, "repo", "number", "head")
    head = opts["head"].lower()
    if not (HEX40.match(head) or head == "issue"):
        raise Fail("--head must be 40 hex characters or `issue`", 2)
    rs = build_rounds(opts["repo"], opts["number"])
    as_json = opts.get("json")
    if opts.get("latest"):
        own = next((r for r in rs if r["head"] == head), None)
        cands = [r for r in rs if r["usable"] and r["head"] != head and (own is None or r["time"] < own["time"])]
        if not cands:
            raise Fail("no earlier round for %s#%s" % (opts["repo"], opts["number"]), 4)
        r = cands[-1]
    else:
        r = next((r for r in rs if r["head"] == head and r["usable"]), None)
        if r is None:
            raise Fail("no receipt for this head", 4)
        pin = opts.get("canon_pin")
        if pin and not pin_matches(r["canon_pin"], pin):
            raise Fail("no receipt for this head at canon pin %s (the receipt for this head is at pin %s)"
                       % (pin, r["canon_pin"] or "unknown"), 4)
    age = plain_age(r["time"])
    when = "reviewed %s" % age if r["time_source"] == "footer" else "file modified %s (no reviewed_at in the footer)" % age
    j = round_json(r)
    j["age"] = age
    emit(j, as_json, [r["path"], when + ("; copies in other stores differ" if r["differ"] else "")])


def main(argv):
    if not argv or argv[0] in ("-h", "--help", "help"):
        sys.stdout.write(HELP)
        return 0 if argv else 2
    cmds = {"root": cmd_root, "stores": cmd_stores, "rounds": cmd_rounds, "prior": cmd_prior}
    if argv[0] not in cmds:
        sys.stderr.write("receipt-store: unknown command %s (root|stores|rounds|prior)\n" % argv[0])
        return 2
    try:
        cmds[argv[0]](argv[1:])
    except Fail as e:
        sys.stderr.write("receipt-store: %s\n" % e)
        return e.code
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

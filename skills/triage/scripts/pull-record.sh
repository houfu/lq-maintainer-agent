#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "pull-record: python3 missing (fail-closed: nothing written)" >&2; exit 2; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """lq-maintainer-agent -- skills/triage/scripts/pull-record.sh

The pull step (rules/pull.md PL-01..PL-09): read the committee's record at
pinned commits and write record.json (schema lq-maintainer-agent:record:v1).
It reads ADR statuses and mini-PRDs from the canon repository
(LegalQuants/lq-ai) and the decision log and minutes from the community
repository (LegalQuants/lq-ai-community). It never writes to either, never
clones, never fetches by URL, never executes anything it reads, and uses
python3 standard library only.

Two ways to read, same output:

  Local clones (default; tests use this)
    --canon-dir DIR  [--canon-ref REF]  --community-dir DIR  [--community-ref REF]
    Reads with `git rev-parse`, `ls-tree`, `show <commit>:<path>` only.
    The ref is resolved to a 40-hex commit FIRST and everything is read at
    that commit, so the pin in the output is what was read. When a ref is
    omitted, the remote whose URL names the repository is found
    (`git remote -v`, RT-10) and `<remote>/main` is used.
    --fetch   run `git fetch <named-remote>` before resolving (the remote is
              the ref's prefix, or the one found by URL match). Never a URL.

  Read-only GitHub
    --via gh [--canon-repo OWNER/NAME] [--community-repo OWNER/NAME]
             [--canon-ref REF] [--community-ref REF]      (REF defaults to main)
    Resolves the commit with `gh api repos/R/commits/REF`, then reads the
    git tree and blobs at that commit with GET calls only. A truncated tree
    is a failure.

Common:
  --out PATH   where to write record.json (default ./record.json). The file
               is written only after everything was read, atomically.
  --self-test  run the built-in parser checks and exit
  --help

Output: record.json (schema lq-maintainer-agent:record:v1), plus additive
fields: top-level `warnings` (list of strings, `code` or `code:subject`),
`warning_counts`, `counts`; ADR `decided_on`. Anything that cannot be
parsed is kept as Unknown / null with its raw text and counted in
`warnings`; nothing is guessed. Stderr gets a short human summary.

Exit codes: 0 written; 2 anything that stops the pull (missing directory,
not a repository, unknown ref, no remote names the repository, missing
decisions/README.md or decision table, gh failure, bad arguments). A
failure prints one line `pull-record: <reason>` to stderr and writes no
output file.
"""
import base64
import datetime
import json
import os
import re
import subprocess
import sys
import tempfile
from urllib.parse import quote

SCHEMA = "lq-maintainer-agent:record:v1"
CANON_REPO = "LegalQuants/lq-ai"
COMMUNITY_REPO = "LegalQuants/lq-ai-community"
STATUSES = ("Draft", "Proposed", "Accepted", "Rejected", "Superseded", "Withdrawn")
HEADER_LINES = 40


class Fail(Exception):
    pass


# --------------------------------------------------------------------- readers


class GitReader:
    """Reads one repository at one commit with plumbing only."""

    def __init__(self, repo, directory, ref, fetch=False):
        self.repo = repo
        self.dir = directory
        if "://" in directory or directory.startswith("git@"):
            raise Fail("%s: a directory is required, never a URL" % repo)
        if not os.path.isdir(directory):
            raise Fail("%s: directory not found: %s" % (repo, directory))
        if self._git("rev-parse", "--git-dir", check=False)[0] != 0:
            raise Fail("%s: not a git repository: %s" % (repo, directory))
        remotes = self._remotes()
        ref_given = ref is not None
        remote = None
        if not ref_given:
            remote = self._remote_for(repo)
            if remote is None:
                raise Fail("%s: no remote names this repository; pass its --*-ref" % repo)
            ref = remote + "/main"
        else:
            if ref.startswith("-") or "://" in ref:
                raise Fail("%s: refusing ref %r" % (repo, ref))
            head = ref.split("/", 1)[0]
            if "/" in ref and head in remotes:
                remote = head
        if fetch:
            if remote is None:
                remote = self._remote_for(repo) if not ref_given else None
            if remote is None:
                raise Fail("%s: --fetch needs a named remote (ref prefix or URL match)" % repo)
            code, _, err = self._git("fetch", "--quiet", remote, check=False)
            if code != 0:
                raise Fail("%s: git fetch %s failed" % (repo, remote))
        code, out, _ = self._git("rev-parse", "--verify", "--quiet", ref + "^{commit}", check=False)
        sha = out.strip()
        if code != 0 or not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise Fail("%s: unknown ref %r in %s" % (repo, ref, directory))
        self.ref = ref
        self.commit = sha
        self._tree = None

    def _git(self, *args, check=True):
        p = subprocess.run(["git", "-C", self.dir] + list(args), capture_output=True)
        if check and p.returncode != 0:
            raise Fail("%s: git %s failed" % (self.repo, args[0]))
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")

    def _remotes(self):
        return [r for r in self._git("remote", check=False)[1].split()]

    def _remote_for(self, repo):
        pat = re.compile(r"[:/]" + re.escape(repo) + r"(?:\.git)?/?$", re.I)
        for line in self._git("remote", "-v", check=False)[1].splitlines():
            parts = line.split()
            if len(parts) >= 2 and pat.search(parts[1]):
                return parts[0]
        return None

    def paths(self):
        if self._tree is None:
            raw = self._git("ls-tree", "-r", "--name-only", "-z", self.commit)[1]
            self._tree = [p for p in raw.split("\0") if p]
        return self._tree

    def read(self, path):
        code, out, _ = self._git("show", "%s:%s" % (self.commit, path), check=False)
        if code != 0:
            raise Fail("%s: cannot read %s at %s" % (self.repo, path, self.commit[:12]))
        return out


class GhReader:
    """Reads one repository at one commit with read-only `gh api` GET calls."""

    def __init__(self, repo, ref):
        self.repo = repo
        self.ref = ref or "main"
        data = self._api("repos/%s/commits/%s" % (repo, quote(self.ref, safe="/")))
        sha = (data or {}).get("sha", "") if isinstance(data, dict) else ""
        if not re.fullmatch(r"[0-9a-f]{40}", sha):
            raise Fail("%s: gh did not resolve ref %r to a commit" % (repo, self.ref))
        self.commit = sha
        tree = self._api("repos/%s/git/trees/%s?recursive=1" % (repo, sha))
        if not isinstance(tree, dict) or "tree" not in tree:
            raise Fail("%s: gh returned no tree for %s" % (repo, sha[:12]))
        if tree.get("truncated"):
            raise Fail("%s: tree truncated by GitHub (fail-closed)" % repo)
        self._blobs = {e["path"]: e["sha"] for e in tree["tree"] if e.get("type") == "blob"}

    def _api(self, endpoint):
        try:
            p = subprocess.run(["gh", "api", endpoint], capture_output=True)
        except OSError:
            raise Fail("%s: gh not available" % self.repo)
        if p.returncode != 0:
            raise Fail("%s: gh api failed for %s" % (self.repo, endpoint.split("?")[0]))
        try:
            return json.loads(p.stdout.decode("utf-8", "replace"))
        except ValueError:
            raise Fail("%s: gh returned non-JSON for %s" % (self.repo, endpoint.split("?")[0]))

    def paths(self):
        return sorted(self._blobs)

    def read(self, path):
        sha = self._blobs.get(path)
        if sha is None:
            raise Fail("%s: cannot read %s at %s" % (self.repo, path, self.commit[:12]))
        blob = self._api("repos/%s/git/blobs/%s" % (self.repo, sha))
        try:
            if blob.get("encoding") == "base64":
                return base64.b64decode(blob["content"]).decode("utf-8", "replace")
            return blob["content"]
        except (KeyError, ValueError, AttributeError):
            raise Fail("%s: unreadable blob for %s" % (self.repo, path))


# --------------------------------------------------------------------- parsing

DATE = re.compile(r"\b(\d{4}-\d{2}-\d{2})\b")
STATUS_LINE = re.compile(
    r"^(?P<bullet>[-*]\s+)?(?P<lead>\*\*Status:\*\*|\*\*Status\*\*:|Status:)\s*(?P<value>.*)$"
)
LEAD = r"^\s*(?:>\s*)?(?:\|\s*)?(?:[-*]\s+)?\*{0,2}"
OWNER_LINE = re.compile(LEAD + r"(?:Decision\s+)?Owners?\b[^:|\n]{0,20}[:|]", re.I | re.M)
MENTOR_LINE = re.compile(LEAD + r"Mentors?\b[^:|\n]{0,20}[:|]", re.I | re.M)
ISSUE_LINE = re.compile(
    LEAD + r"(?:Linked\s+|Tracking\s+)?Issues?\b[^:|\n]{0,20}[:|].*(?:#\d+|/issues/\d+)", re.I | re.M
)
TABLE_STATUS = re.compile(r"^\|\s*\*\*Status\*\*\s*\|\s*(?P<value>.*?)\s*\|?\s*$")
BODY_WORDS = re.compile(
    r"\b(committee|maintainers?|steering|board|council|panel|working group|TSC)\b", re.I
)
DECIDER_LINE = re.compile(
    r"^\W*(?:decided by|deciders?|decision[- ]makers?|approval record|approved by|accepted by|ratified by)\b",
    re.I,
)
MINUTES_LINK = re.compile(r"meetings/\d{4}-\d{2}-\d{2}[^\s)\]>]*?notes\.md")
ADR_ITEM = r"\d{4}(?:\s*(?:–|—|-|\s+to\s+)\s*\d{4})?"
ADR_EXPR = re.compile(
    r"\bADRs?[\s\-]*#?(" + ADR_ITEM + r"(?:\s*(?:,|and|&|/|\+)\s*(?:ADRs?[\s\-]*)?" + ADR_ITEM + r")*)",
    re.I,
)
ADR_PATH = re.compile(r"docs/adr/(\d{4})[a-z]?-")
# "No formal votes or ADR acceptances were recorded" says nothing was accepted.
# "No formal vote tally was recorded" does not: it says nobody counted hands.
# So the noun must be followed directly by the verb, and (parse_meeting) the
# sentence must sit in the minutes' decisions section, not in a topic's notes.
_NO_NOUN = r"(?:formal\s+|adr\s+)*(?:votes?|acceptances?|decisions?)"
NO_ACCEPT = re.compile(
    r"\bno\s+" + _NO_NOUN + r"(?:\s+or\s+" + _NO_NOUN + r")*"
    r"\s+(?:(?:were|was)\s+)?(?:recorded|taken|made)\b",
    re.I,
)
_HEADING = re.compile(r"#{1,6}\s+(.*)")
PROVISIONAL = re.compile(r"provisional|to be confirmed|\btbc\b", re.I)
PROV_NEAR = re.compile(
    r"(?:provisional|to be confirmed)[^|]{0,30}(?:number|ADR|\d{4})|(?:number|ADR|\d{4})[^|]{0,30}(?:provisional|to be confirmed)",
    re.I,
)


def expand_adr_numbers(text, warn=None, subject=""):
    found = set()
    for m in ADR_EXPR.finditer(text):
        for item in re.finditer(ADR_ITEM, m.group(1)):
            nums = re.findall(r"\d{4}", item.group(0))
            if len(nums) == 2:
                a, b = int(nums[0]), int(nums[1])
                if a <= b and b - a <= 60:
                    found.update("%04d" % n for n in range(a, b + 1))
                else:
                    found.update(nums)
                    if warn:
                        warn("adr-range-invalid", subject)
            else:
                found.add(nums[0])
    for m in ADR_PATH.finditer(text):
        found.add(m.group(1))
    return sorted(found)


def header_block(lines):
    return lines[:HEADER_LINES]


def parse_status(lines):
    """Return (shape, raw_paragraph) or (None, None).

    Shapes: bold-lines, bullet-list, plain, blockquote (`> **Status:** X`),
    table (`| **Status** | X |`)."""
    head = header_block(lines)
    for i, line in enumerate(head):
        t = line.strip()
        quoted = t.startswith(">")
        if quoted:
            t = t.lstrip(">").strip()
        tm = TABLE_STATUS.match(t) if not quoted else None
        if tm:
            return "table", re.sub(r"\s+", " ", tm.group("value")).strip()
        m = STATUS_LINE.match(t)
        if not m:
            continue
        if quoted:
            shape = "blockquote"
        elif m.group("bullet"):
            shape = "bullet-list"
        elif m.group("lead").startswith("**"):
            shape = "bold-lines"
        else:
            shape = "plain"
        parts = [m.group("value").strip()]
        for nxt in lines[i + 1:i + 8]:
            s2 = nxt.strip()
            if quoted:
                if not s2.startswith(">"):
                    break
                s2 = s2.lstrip(">").strip()
            if not s2 or s2.startswith(("**", "- **", "#", ">", "---", "|")):
                break
            parts.append(s2)
        return shape, re.sub(r"\s+", " ", " ".join(parts)).strip()
    return None, None


def normalise_status(raw):
    if raw is None:
        return "Unknown"
    cleaned = re.sub(r"^[\s*_`\[(]+", "", raw)
    m = re.match(r"([A-Za-z]+)", cleaned)
    word = m.group(1).lower() if m else ""
    for s in STATUSES:
        if word == s.lower():
            return s
    return "Unknown"


def title_of(lines):
    for line in lines:
        if line.startswith("# "):
            t = line[2:].strip()
            t = re.sub(r"^ADR[\s\-]*\d+\s*[:—–-]\s*", "", t, flags=re.I)
            return t or None
    return None


def field_numbers(lines, label):
    out = set()
    pat = re.compile(r"^\W*" + label + r"\b[^\n]*", re.I)
    for line in header_block(lines):
        if pat.match(line.strip()):
            out.update(expand_adr_numbers(line))
            out.update(re.findall(r"\b(\d{4})\b", line))
    return sorted(out)


def parse_adr(path, text, warn):
    lines = text.splitlines()
    num = re.match(r"(?:.*/)?(\d{4})[a-z]?-", path).group(1)
    shape, raw = parse_status(lines)
    status = normalise_status(raw)
    if raw is None:
        warn("adr-status-missing", num)
    elif status == "Unknown":
        warn("adr-status-unknown", num)
    title = title_of(lines)
    if title is None:
        warn("adr-title-missing", num)
    status_date = None
    minutes = None
    body = False
    if raw:
        d = DATE.search(raw)
        status_date = d.group(1) if d else None
        m = MINUTES_LINK.search(raw)
        minutes = m.group(0) if m else None
        body = bool(BODY_WORDS.search(raw))
    # The deciding body may be named on its own header line, not in the status:
    # `- **Decided by:** The committee` (templates/adr.md) or an older
    # "Approval record:" / "Approved by:" line.
    for line in header_block(lines):
        if DECIDER_LINE.match(line.strip()) and BODY_WORDS.search(line):
            body = True
    supersedes = field_numbers(lines, "Supersedes")
    sup_by = set(field_numbers(lines, "Superseded by"))
    if status == "Superseded" and raw:
        sup_by.update(expand_adr_numbers(raw))
    sup_by.discard(num)
    head_text = "\n".join(header_block(lines))
    return {
        "number": num,
        "path": path,
        "title": title,
        "status": status,
        "status_raw": raw,
        "status_date": status_date,
        "decided_on": status_date if status in ("Accepted", "Rejected", "Superseded", "Withdrawn") else None,
        "minutes_link": minutes,
        "owner_present": bool(OWNER_LINE.search(head_text)),
        "deciding_body_present": body,
        "header_shape": shape,
        "supersedes": supersedes,
        "superseded_by": sorted(sup_by),
    }


def parse_mini_prd(path, text, warn):
    lines = text.splitlines()
    shape, raw = parse_status(lines)
    status = normalise_status(raw)
    if raw is None:
        warn("mini-prd-status-missing", path)
    elif status == "Unknown":
        warn("mini-prd-status-unknown", path)
    head_text = "\n".join(header_block(lines))
    return {
        "path": path,
        "title": title_of(lines),
        "status": status,
        "status_raw": raw,
        "header_shape": shape,
        "owner_present": bool(OWNER_LINE.search(head_text)),
        "mentor_present": bool(MENTOR_LINE.search(head_text)),
        "linked_issue_present": bool(ISSUE_LINE.search(head_text)),
    }


def split_row(line):
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|") and not s.endswith("\\|"):
        s = s[:-1]
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", s)]


def pr_numbers(*cells):
    text = " ".join(cells)
    text = re.sub(r"\[[^\]]*\]\([^)]*/issues/\d+[^)]*\)", " ", text)
    found = set()
    for pat in (r"/pull/(\d+)", r"\bPRs?\s*#?(\d+)", r"(?<![\w&])#(\d+)\b"):
        found.update(int(n) for n in re.findall(pat, text))
    return sorted(found)


FIELD_KEYS = ("date", "decision", "canonical", "minutes", "status")


def header_map(cells):
    """Column index to field name, from a header row's cell names."""
    low = [c.lower().strip("* ") for c in cells]
    m = {}
    for i, c in enumerate(low):
        for k in FIELD_KEYS:
            if c.startswith(k) and k not in m.values():
                m[i] = k
                break
    return m


def is_header_row(cells):
    low = [c.lower().strip("* ") for c in cells]
    return bool(low) and low[0].startswith("date") and any(c.startswith("decision") for c in low)


def parse_decision_log(text, warn):
    """Every table row whose first cell is a YYYY-MM-DD date, wherever it sits
    (across blank lines and repeated headers), numbered in file order. Columns
    come from the nearest header above the row, so a four-column block keeps
    what it has and the missing cells are null."""
    cur = None
    seen_header = False
    rows = []
    for line in text.splitlines():
        if not line.lstrip().startswith("|"):
            continue
        cells = split_row(line)
        if is_header_row(cells):
            cur = header_map(cells)
            seen_header = True
            if len(cells) != 5 or [cur.get(i) for i in range(5)] != list(FIELD_KEYS):
                warn("decision-table-header", "")
            continue
        if not cells or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", cells[0]):
            continue
        n = len(rows) + 1
        ncells = len(cells)
        f = {k: None for k in FIELD_KEYS}
        mapping = cur if cur and len(cells) == len(cur) else None
        if mapping is not None:
            for i, c in enumerate(cells):
                if i in mapping:
                    f[mapping[i]] = c
        else:
            if len(cells) > 5:
                cells = [cells[0], " | ".join(cells[1:-3]), cells[-3], cells[-2], cells[-1]]
            for k, c in zip(FIELD_KEYS, cells):
                f[k] = c
        if ncells != 5:
            warn("decision-row-columns", str(n))
        dec, canon, mins, stat = f["decision"], f["canonical"], f["minutes"], f["status"]
        ml = MINUTES_LINK.search(mins) if mins else None
        if mins and ml is None and mins.strip(" -—–") and not re.search(r"n/?a", mins, re.I):
            warn("decision-row-minutes-unlinked", str(n))
        cj = canon or ""
        adrs = set(expand_adr_numbers(" ".join((dec or "", cj, stat or "")), warn, str(n)))
        prov = bool(PROVISIONAL.search(cj + " " + (stat or ""))) or bool(PROV_NEAR.search(dec or ""))
        flat = re.sub(r"[*_`\[\]()]", "", cj).strip().lower()
        rows.append({
            "row": n,
            "date": f["date"],
            "decision": dec,
            "canonical_raw": canon,
            "minutes_path": ml.group(0) if ml else None,
            "status_raw": stat,
            "adr_numbers": sorted(adrs),
            "pr_numbers": pr_numbers(dec or "", cj, stat or ""),
            "provisional": prov,
            "minutes_only": flat.startswith("these minutes"),
        })
    if not seen_header:
        raise Fail("decisions/README.md has no decision table (fail-closed)")
    if not rows:
        raise Fail("decisions/README.md decision table has no rows (fail-closed)")
    return rows


def parse_meeting(path, text, warn):
    m = re.match(r"meetings/(\d{4}-\d{2}-\d{2})-", path)
    lines = text.splitlines()
    dec_section = any(re.match(r"#{1,6}\s+.*\bdecisions?\b", l, re.I) for l in lines)
    in_dec, none_recorded = False, False
    for l in lines:
        h = _HEADING.match(l)
        if h:
            in_dec = bool(re.search(r"\bdecisions?\b", h.group(1), re.I))
        elif in_dec and NO_ACCEPT.search(l):
            none_recorded = True
    return {
        "date": m.group(1),
        "path": path,
        "decisions_section_present": dec_section,
        "adr_numbers": expand_adr_numbers(text, warn, path),
        "records_no_acceptances": none_recorded,
    }


# ------------------------------------------------------------------- the build


def build(canon, community, now):
    warnings = []

    def warn(code, subject=""):
        warnings.append("%s:%s" % (code, subject) if subject else code)

    adrs, prds = [], []
    cpaths = canon.paths()
    for p in cpaths:
        if re.fullmatch(r"docs/adr/\d{4}[a-z]?-[^/]+\.md", p):
            adrs.append(parse_adr(p, canon.read(p), warn))
    adrs.sort(key=lambda a: (a["number"], a["path"]))
    base = "docs/contribute/mini-prds/"
    folders = {}
    for p in cpaths:
        if not p.startswith(base):
            continue
        rest = p[len(base):]
        if "/" not in rest:
            name = rest
            if name.endswith(".md") and name.lower() != "readme.md" and not name.lower().startswith("template"):
                prds.append(parse_mini_prd(p, canon.read(p), warn))
        else:
            folders.setdefault(rest.split("/", 1)[0], []).append(rest)
    for folder, files in sorted(folders.items()):
        readme = "%s%s/README.md" % (base, folder)
        if "%s/README.md" % folder in files:
            prds.append(parse_mini_prd(readme, canon.read(readme), warn))
        else:
            warn("mini-prd-folder-no-readme", folder)
    prds.sort(key=lambda x: x["path"])

    if "decisions/README.md" not in community.paths():
        raise Fail("community: decisions/README.md not found at %s (fail-closed)" % community.commit[:12])
    decisions = parse_decision_log(community.read("decisions/README.md"), warn)
    meetings = []
    for p in community.paths():
        if re.fullmatch(r"meetings/\d{4}-\d{2}-\d{2}-[^/]+/notes\.md", p):
            meetings.append(parse_meeting(p, community.read(p), warn))
    meetings.sort(key=lambda x: (x["date"], x["path"]))

    wc = {}
    for w in warnings:
        c = w.split(":", 1)[0]
        wc[c] = wc.get(c, 0) + 1
    by_status = {}
    for a in adrs:
        by_status[a["status"]] = by_status.get(a["status"], 0) + 1
    return {
        "schema": SCHEMA,
        "generated_at": now,
        "canon": {"repo": canon.repo, "ref": canon.ref, "commit": canon.commit},
        "community": {"repo": community.repo, "ref": community.ref, "commit": community.commit},
        "adrs": adrs,
        "mini_prds": prds,
        "decisions": decisions,
        "meetings": meetings,
        "warnings": warnings,
        "warning_counts": wc,
        "counts": {
            "adrs": len(adrs), "adrs_by_status": by_status, "mini_prds": len(prds),
            "decisions": len(decisions), "meetings": len(meetings),
        },
    }


def summary(rec):
    c = rec["counts"]
    st = ", ".join("%s %d" % (k, v) for k, v in sorted(c["adrs_by_status"].items())) or "none"
    sys.stderr.write(
        "pull-record: canon %s@%s\n"
        "pull-record: community %s@%s\n"
        "pull-record: ADRs %d (%s); mini-PRDs %d; decision rows %d; meetings %d\n"
        "pull-record: warnings %d%s\n"
        % (
            rec["canon"]["ref"], rec["canon"]["commit"][:12],
            rec["community"]["ref"], rec["community"]["commit"][:12],
            c["adrs"], st, c["mini_prds"], c["decisions"], c["meetings"],
            len(rec["warnings"]),
            (" (" + ", ".join("%s %d" % kv for kv in sorted(rec["warning_counts"].items())) + ")")
            if rec["warnings"] else "",
        )
    )


def self_test():
    w = []
    warn = lambda c, s="": w.append(c)
    assert expand_adr_numbers("ADRs 0036–0037 and ADR 0042, provisional") == ["0036", "0037", "0042"]
    assert expand_adr_numbers("ADR 0010 to 0012") == ["0010", "0011", "0012"]
    assert normalise_status("Accepted by the maintainer on 2026-09-21.") == "Accepted"
    assert normalise_status("Draft v2") == "Draft"
    assert normalise_status("Deprecated") == "Unknown"
    for line, shape in (("**Status:** Proposed", "bold-lines"), ("- **Status:** Proposed", "bullet-list"), ("Status: Proposed", "plain")):
        assert parse_status(["# T", line])[0] == shape, line
    assert NO_ACCEPT.search("No formal votes or ADR acceptances were recorded.")
    assert NO_ACCEPT.search("No formal decisions were recorded and no vote was taken.")
    assert not NO_ACCEPT.search("No formal vote tally was recorded. Agreed directions:")
    _a = lambda head: parse_adr("docs/adr/0001-x.md", "# ADR 0001: x\n\n" + head + "\n\n## Context\n", w.append)["deciding_body_present"]
    assert _a("- **Status:** Accepted (2026-01-01)\n- **Decided by:** The committee") is True
    assert _a("**Status:** Accepted (2026-01-01)\n**Approval record:** The weekly committee call approved it.") is True
    assert _a("- **Status:** Accepted (2026-01-01)\n- **Decided by:** n/a") is False
    assert _a("**Status:** Accepted (2026-01-01)\n**Affected components:** the committee page") is False
    _m = lambda body: parse_meeting("meetings/2026-01-01-weekly/notes.md", body, w.append)["records_no_acceptances"]
    assert _m("## Decisions\n\nNo decisions were taken.\n") is True
    assert _m("## Decisions\n\nNo formal vote tally was recorded.\n- Accept ADR 0001.\n") is False
    assert _m("## A topic\n\nNo decision was taken.\n\n## Decisions\n\n- Accept ADR 0001.\n") is False
    assert pr_numbers("[#9](https://x/issues/9) PR #10 and #11 /pull/12") == [10, 11, 12]
    assert not w
    print("pull-record self-test: ok")


def main(argv):
    opts = {"--canon-dir": None, "--canon-ref": None, "--community-dir": None,
            "--community-ref": None, "--canon-repo": CANON_REPO,
            "--community-repo": COMMUNITY_REPO, "--via": "git", "--out": "record.json"}
    fetch = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--help", "-h"):
            print(HELP)
            return 0
        if a == "--self-test":
            self_test()
            return 0
        if a == "--fetch":
            fetch = True
        elif a in opts:
            if i + 1 >= len(argv):
                raise Fail("%s needs a value" % a)
            opts[a] = argv[i + 1]
            i += 1
        else:
            raise Fail("unknown argument %r (see --help)" % a)
        i += 1
    now = os.environ.get("PULL_RECORD_NOW") or datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    if opts["--via"] == "gh":
        if fetch:
            raise Fail("--fetch is for local clones; not with --via gh")
        canon = GhReader(opts["--canon-repo"], opts["--canon-ref"])
        community = GhReader(opts["--community-repo"], opts["--community-ref"])
    elif opts["--via"] == "git":
        if not opts["--canon-dir"] or not opts["--community-dir"]:
            raise Fail("--canon-dir and --community-dir are required (or --via gh)")
        canon = GitReader(opts["--canon-repo"], opts["--canon-dir"], opts["--canon-ref"], fetch)
        community = GitReader(opts["--community-repo"], opts["--community-dir"], opts["--community-ref"], fetch)
    else:
        raise Fail("--via must be git or gh")
    rec = build(canon, community, now)
    out = opts["--out"]
    d = os.path.dirname(os.path.abspath(out))
    try:
        os.makedirs(d, exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix=".record-", suffix=".tmp", dir=d)
        with os.fdopen(fd, "w") as f:
            json.dump(rec, f, indent=2, ensure_ascii=False)
            f.write("\n")
        os.replace(tmp, out)
    except OSError as e:
        raise Fail("cannot write %s: %s" % (out, e.strerror))
    summary(rec)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Fail as e:
        sys.stderr.write("pull-record: %s\n" % e)
        sys.exit(2)

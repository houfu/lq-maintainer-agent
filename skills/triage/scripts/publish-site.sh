#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "lq-maintainer-agent publish-site: python3 not found on PATH; nothing was generated." >&2; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""lq-maintainer-agent -- skills/triage/scripts/publish-site.sh

Generate the static, read-only website of the agent's review records that
GitHub Pages serves from the committee's repository (LegalQuants/
lq-ai-community), so that contributors who are not maintainers -- and their
agents -- can read what the agent did on a PR or issue, and see the flow from
triage through review to merge. Adopted from
docs/proposals/public-receipts-on-lq-ai-community.md (R2 layout, R3 header,
R4 status.yaml, R5 sanitization gate, R6 FOR-AGENTS, R8 generated index).

This script only reads and writes local files and makes READ-ONLY `gh`
calls. It never posts, pushes, labels or writes to GitHub, and never runs
contributed code. Publishing what it writes is a human's act, elsewhere.

The file is a sh/python3 polyglot (repo convention, like render-deck.sh);
run it as `sh publish-site.sh ...`. Stdlib only.

Usage
  sh publish-site.sh --caches <dir>[,<dir>...] --out <dir>
                     [--repo LegalQuants/lq-ai] [--status-from gh|none]
                     [--select all|merged|closed] [--since YYYY-MM-DD]
                     [--open-items <file>] [--record <record.json>]
                     [--clearance <file>] [--not-security <n>[,<n>...]]
                     [--security-fixed <n>[,<n>...]] [--allow-security <n>[,<n>...]]
                     [--keep-from <dir>] [--counts]
                     [--agent-version-tag <v>] [--gh-cache <dir>]
                     [--gh-max-age-hours <h>] [--dry-run] [--plan]
  sh publish-site.sh --self-test

Open by default (PB-16). `--select` defaults to `all`: every reviewed item is
published, open ones included, every round, oldest first. The index lists
every OPEN item on the repository (the read-only `gh pr list` / `gh issue list`
this script makes, cached; or `--open-items <file>` offline, JSON
`{"items": [{"number": 9, "kind": "pr", "title": "...", "labels": ["..."]}]}`);
an open item with no published record shows exactly one neutral line, "No
published record", whatever the reason (not reviewed, not refreshed, held,
refused), so the lines cannot be told apart.

Three sections per item (PB-17): Observed (written by this script from the
record's own fields and GitHub), Agent's advice (the receipt, labelled as
advice), Decided (read from GitHub at each refresh and, with `--record`, the
decision-log row and ADR that name the item; typed by nobody).

The whitelist (R5, PB-01). From each cache the generator accepts ONLY
  <cache>/<repo-dir>/<number>/<40-hex head SHA | issue>/receipt.md
at exactly that depth (<repo-dir> matched case-insensitively against the
repo, so `legalquants-lq-ai` and `LegalQuants-lq-ai` are one repo). It reads
that file's text and its modification time and nothing else: not the cached
deck.html (the published deck is re-rendered from the sanitized receipt by
render-deck.sh --public-header, so it is reproducible from what is
published), not meta.json, final.json, work-log*, diff*, committee-packet.md,
report.md, findings-*.md, permission-*.json, feedback logs, history/ or
review-*/ subdirectories, nor anything else. Those are maintainer-only.

The gate, in order (R5), run on EVERY round of an item before anything is
written for it:
  1. refuse an item if any of its receipts has no receipt:v1/v2/v3 footer
     (its carve-outs cannot be checked), E-21 in `triggers`, `vuln-suspect`
     in burden.blockers, or `held: true`. A refusal is absolute; no clearance
     lifts it. A refused item gets no page and no files; as an open item on
     GitHub it shows the one neutral line like any other.
  2. hold an item when any round's footer carries E-08, E-02 or E-07, or the
     item carries the `security` label on GitHub, or any finding's visible text
     is tagged security. A held item gets no new files; what the --keep-from
     tree already holds for it stays, unchanged.
  2b. clearance (PB-03): `--clearance <file>` lines `<number> not-security
     <YYYY-MM-DD>` or `<number> security-fixed <YYYY-MM-DD>` (also
     --not-security / --security-fixed / --allow-security, the last an alias
     of --security-fixed). not-security lifts the hold; security-fixed lifts
     it only once the item is merged. A ruling covers the rounds reviewed on
     or before its date; a later round that raises a signal holds again. A
     clearance for an item that is not held is reported as unused. The
     clearance file's content is never published.
  3. strip local paths to item-relative site paths.
  4. replace `Name <email>` with @login when the name is a login the record
     itself (or the item's GitHub record) names; otherwise remove the whole
     token. GitHub no-reply addresses, and the noreply@anthropic.com
     co-author address, may stay.
  5. remove permission-check prose; keep only the author-class words.
  6. label every drafted comment / merge message with what GitHub shows.
  6b. never publish the maintainer's words to the agent: the footer's
     `decision` and `rulings` blocks and the visible `### Maintainer
     decision` / `### Rulings` sections are dropped.
  7. scan EVERY generated file (local paths, emails, meeting links,
     token-shaped strings, permission-check prose, maintainer-to-agent
     blocks) and refuse the whole run -- exit 3, nothing written -- on any hit.
     The scan is the floor.

Additive publishing (PB-18). With `--keep-from <dir>` (a checkout of the
already-published site) every item directory this run does not regenerate is
copied through unchanged and re-scanned; and an item this run regenerates
keeps every already-published round that the local stores do not hold.

`--counts` prints, one line each and numbers only: items published, rounds
published, items held (by signal), items refused, items kept, open items
with no published record. With --plan it computes them like --dry-run
(nothing is written).

Exit: 0 ok; 1 error; 2 usage; 3 the scan refused the run.
"""

import argparse
import datetime as _dt
import difflib
import html
import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True      # --plan / --dry-run write nothing, not even bytecode

HERE = os.path.dirname(os.path.abspath(__file__))
GENERATOR = "lq-maintainer-agent publish-site.sh"


def plugin_root():
    root = os.environ.get("CLAUDE_PLUGIN_ROOT") or os.environ.get("PLUGIN_ROOT")
    if root and os.path.isfile(os.path.join(root, "templates", "public-header.md")):
        return root
    return os.path.abspath(os.path.join(HERE, "..", "..", ".."))


ROOT = plugin_root()
RENDER_DECK = os.path.join(ROOT, "skills", "triage", "scripts", "render-deck.sh")


def _load_render_deck():
    """Import render-deck.sh as a module so the site parses footers and
    escapes text exactly as the deck does (one parser, one sanitizer)."""
    loader = importlib.machinery.SourceFileLoader("lq_render_deck", RENDER_DECK)
    spec = importlib.util.spec_from_loader("lq_render_deck", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


RD = _load_render_deck()

# ===========================================================================
# Sanitization -- pure functions (R5 steps 3-5, 7). Tested by --self-test.
# ===========================================================================

HEX40 = re.compile(r"^[0-9a-f]{40}$")

# --- step 3: local paths ---------------------------------------------------
_PATH_STOP = r"\s`'\"<>|)\]}*,;"
PATH_RE = re.compile(
    r"(?<![\w/.:-])(?:"
    r"\$\{?(?:CLAUDE_PLUGIN_DATA|CLAUDE_PLUGIN_ROOT|PLUGIN_DATA|PLUGIN_ROOT|CODEX_HOME|HOME|TMPDIR)\}?"
    r"(?:/[^" + _PATH_STOP + r"]*)?"
    r"|~/[^" + _PATH_STOP + r"]*"
    r"|/(?:Users|private|var/folders|tmp|opt/homebrew)/[^" + _PATH_STOP + r"]*"
    r")")

# `/home/<letter>` and `/root/<letter-or-dot>` are decided by ONE function,
# used by the sanitizer and by the scan (PB-04): whether the occurrence is a
# local path depends on what precedes it in its token, because real reviews
# quote repository-relative paths that merely contain a `home` folder.
_HOME_OCC = re.compile(r"/(?:home/[A-Za-z]|root/[A-Za-z.])")
_TOKEN_BREAK = " \t\r\n\f\v\"'`<>()[]{}|,;="
_URL_SCHEME = re.compile(r"^([A-Za-z][A-Za-z0-9+.-]*)://")
_PATH_RUN = re.compile(r"[^" + _PATH_STOP + r"]*")


def _home_path_start(pre, ts, i):
    """Where the local path starts, or None when the occurrence at `i` (in a
    token that begins at `ts` and has text `pre` before the occurrence) is a
    repository-relative path or a URL that is not file://."""
    sm = _URL_SCHEME.match(pre)
    if sm:
        return i if sm.group(1).lower() == "file" else None
    cut = pre.rfind(":") + 1
    p = pre[cut:]
    q = p.lstrip("*_~")
    off = ts + cut + (len(p) - len(q))
    if q == "":
        return i
    if q[0] == "/":
        return off
    if q[0] == "-":
        return i                      # an option glued to its value: -I/home/x
    if not re.search(r"[A-Za-z0-9]", q):
        return off                    # ., .., ../..
    if re.match(r"[A-Za-z0-9]", q) or re.match(r"\./[A-Za-z0-9]", q):
        return None                   # web/src/home/x, ./web/home/x
    return off                        # any other shape: fail closed


def home_path_spans(text):
    """[(start, end)] of every local `/home/..` or `/root/..` path in text."""
    spans, last = [], 0
    for m in _HOME_OCC.finditer(text):
        i = m.start()
        if i < last:
            continue
        ts = i
        while ts > 0 and text[ts - 1] not in _TOKEN_BREAK:
            ts -= 1
        st = _home_path_start(text[ts:i], ts, i)
        if st is None:
            continue
        end = _PATH_RUN.match(text, i).end()
        spans.append((st, end))
        last = end
    return spans


def strip_paths(text, repo_dir):
    """Replace every local filesystem path with an item-relative site path
    (`pr-<n>/<head>/<file>`) when it points into a receipt cache for this
    repo, else with a neutral placeholder. `repo_dir` is the cache's repo
    directory spelling (e.g. `LegalQuants-lq-ai`), matched case-insensitively."""
    item_re = re.compile(r"/" + re.escape(repo_dir) + r"/(\d+)(?:/([^/\s]+))?(/[^\s]*)?$", re.I)

    def repl(m):
        return rewrite(m.group(0))

    def rewrite(p):
        trail = ""
        while p and p[-1] in ".:":
            trail = p[-1] + trail
            p = p[:-1]
        im = item_re.search(p)
        if im:
            num, seg, rest = im.group(1), im.group(2) or "", im.group(3) or ""
            if seg == "issue":
                return "issue-%s/%s" % (num, rest.lstrip("/")) + trail if rest else "issue-%s/" % num + trail
            if seg and re.match(r"^[0-9a-f]{7,39}$", seg, re.I) and not rest:
                seg = seg[:12] + "…"      # a SHA cut short in the source text
            out = "pr-%s" % num + ("/" + seg if seg else "") + rest
            return out + trail
        if "/plugins/cache/" in p or "PLUGIN_ROOT" in p:
            return "<plugin install>" + trail
        if "plugins/data" in p or "PLUGIN_DATA" in p:
            return "<agent record store>" + trail
        return "<local path>" + trail
    text = PATH_RE.sub(repl, text)
    spans = home_path_spans(text)
    if not spans:
        return text
    out, pos = [], 0
    for a, b in spans:
        out.append(text[pos:a])
        out.append(rewrite(text[a:b]))
        pos = b
    out.append(text[pos:])
    return "".join(out)


# --- step 4: email addresses -----------------------------------------------
EMAIL_PAT = r"[A-Za-z0-9._%+\[\]-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"
EMAIL_RE = re.compile(r"(?<![\w.%+\]-])" + EMAIL_PAT)
ANGLE_EMAIL_RE = re.compile(r"<(" + EMAIL_PAT + r")>|&lt;(" + EMAIL_PAT + r")&gt;")
_ALLOWED_EMAIL = re.compile(
    r"(?:@users\.noreply\.github\.com|^noreply@github\.com|^noreply@anthropic\.com)$", re.I)


def email_allowed(addr):
    return bool(_ALLOWED_EMAIL.search(addr))


def known_logins(text, extra=()):
    """Logins the record itself names: @handles, `author <login>`,
    `posted by @<login>`, plus any passed in from the item's GitHub record."""
    out = {x.lower() for x in extra if x}
    for m in re.finditer(r"(?<![\w.@/-])@([A-Za-z0-9](?:[A-Za-z0-9-]{0,38}))\b", text):
        out.add(m.group(1).lower())
    for m in re.finditer(r"\bauthor[: ]+@?([A-Za-z0-9][A-Za-z0-9-]{0,38})\b", text, re.I):
        out.add(m.group(1).lower())
    return out


_STOP = {"as", "by", "is", "of", "to", "and", "the", "a", "an", "carry", "carries", "signed", "names",
         "under", "with", "from", "off", "on", "in", "sign-off", "trailer", "trailers", "identity", "author"}


def _replace_identity(prefix, logins):
    """Rewrite the end of `prefix` (the text just before an address) and
    return (new_prefix, replacement). The name is the trailer value after
    `<Key>-by:` / `Author:`, else the trailing Capitalized words, else one
    trailing lowercase word that is not a common word."""
    tj = re.search(r"([`\"'\s]*)$", prefix).group(1)
    core = prefix[:len(prefix) - len(tj)] if tj else prefix
    tm = re.search(r"((?:[A-Z][\w-]*-[Bb]y|[Aa]uthor|[Cc]ommitter)\s*:\s*)([^:|`<>]*)$", core)
    if tm:
        name = tm.group(2).strip()
        keep = core[:tm.start(2)]
    else:
        words = re.findall(r"\S+", core)
        take = []
        for w in reversed(words):
            bare = w.strip("*_()\"'`")
            if len(take) < 4 and re.match(r"^[A-Z][\w.'-]*$", bare):
                take.insert(0, w)
                continue
            break
        if not take and words:
            bare = words[-1].strip("*_()\"'`").lstrip("@")
            if bare.lower() not in _STOP and re.match(r"^[\w.-]+$", bare):
                take = [words[-1]]
        name = " ".join(take)
        keep = core[:core.rstrip().rfind(take[0])] if take else core
        if take and take[0][:1] in "`\"'":
            keep += take[0][0]
    nb = name.strip("*_()\"'` ").lstrip("@")
    lw = nb.split()[-1].lower() if nb.split() else ""
    if keep and not keep[-1].isspace() and keep[-1] not in "`\"'(":
        keep += " "
    if len(nb.split()) == 1 and (lw in logins or re.match(r"^[a-z0-9-]+\[bot\]$", lw)):
        return keep, "@" + nb.split()[-1]       # a login the record names, or a GitHub App bot account
    return keep, "[identity removed]"


def scrub_emails(text, logins):
    """`Name <email>` -> `@login` when the name is a known login, else the
    whole `Name <email>` token -> `[identity removed]`. A bare address ->
    `[email removed]`. Allowed no-reply addresses stay."""
    logins = {x.lower() for x in logins}
    out_lines = []
    for line in text.split("\n"):
        res, pos = [], 0
        for m in ANGLE_EMAIL_RE.finditer(line):
            addr = m.group(1) or m.group(2)
            if email_allowed(addr):
                continue
            prefix = "".join(res) + line[pos:m.start()]
            keep, rep = _replace_identity(prefix, logins)
            pos = m.end()
            after = line[pos:]
            if keep[-1:] in ("`", '"', "'") and after[:1] == keep[-1:]:
                keep, pos = keep[:-1], pos + 1
            res = [keep + rep]
        line2 = "".join(res) + line[pos:]

        def bare(m):
            return m.group(0) if email_allowed(m.group(0)) else "[email removed]"
        out_lines.append(EMAIL_RE.sub(bare, line2))
    return "\n".join(out_lines)


# --- step 5: permission-check prose ----------------------------------------
PERM_ROW = re.compile(
    r"collaborators/[^/\s|`]+/permission|permission GETs?\b|collaborator[- ]permission"
    r"|operator-permission|identity/permissions|permission-[\w.-]+\.json"
    r"|identity and permission|permissions/membership"
    r"|\b(?:operator|maintainer) permission\b|\bpermission\.json\b"
    r"|operator identity|identity and role|authenticated reviewer"
    r"|orgs/[^/\s|`]+/members|check-organization-membership|membership\.json"
    r"|\bmember(?:ship)? GET\b|identity and membership|identity, membership|\band membership API\b"
    r"|^\s*\|\s*\w+\s*\|\s*Membership\b|membership HTTP", re.I)
PERM_CLAUSE = re.compile(
    r"checked (?:via|through|with) the (?:GitHub )?API|API[- ]verified|API GETs?"
    r"|verified (?:via|through|by|with) (?:the )?(?:GitHub |parent )?API"
    r"|\b(?:admin|maintain|write|triage) permission\b"
    r"|permission on `?[\w-]+/[\w.-]+"
    r"|\bverified (?:admin|maintain|write)\b"
    r"|`(?:admin|maintain|write|read|triage)`\s*(?:⇒|=>|->|,)"
    r"|collaborators/[^/\s|`]+/permission|permission GETs?\b|permissions? (?:cached|verified)"
    r"|\b(?:operator|maintainer|repository|repo|collaborator) permission\b"
    r"|\bpermission `?(?:admin|maintain|write|read|triage)`?(?![\w-])"
    r"|`(?:admin|maintain|write|read|triage)`(?:/`(?:admin|maintain|write|read|triage)`)? permission\b"
    r"|\borg membership\b|\bnon-member\b|\bverified admin\b|\b\w+ admin and org member\b"
    r"|\badmin via collaborator\b"
    r"|membership (?:API|HTTP|GET)\b|\bmembership (?:HTTP )?(?:204|404)\b|is not a member of t|\bUser/MEMBER\b"
    r"|organizational membership|orgs/[^/\s|`]+/members", re.I)
_AUTHOR_CLASS = re.compile(r"maintainer of record|external(?: contributor| author)?\b|non-member|org member", re.I)


def _author_class_words(s):
    m = _AUTHOR_CLASS.search(s)
    if not m:
        return ""
    w = m.group(0).lower()
    return "maintainer of record" if w in ("maintainer of record", "org member") else "external contributor"


def _drop_clauses(s):
    """Drop the sentences / clauses of `s` that state a permission check.
    Returns (text, author_class_word_or_empty)."""
    s = re.sub(r"\s*\([^()]*\)", lambda m: "" if PERM_CLAUSE.search(m.group(0)) else m.group(0), s)
    if not PERM_CLAUSE.search(s):
        return s, ""
    parts = re.split(r"(?<=[.;!?])\s+|\s+[—–]\s+(?=[A-Za-z@`])", s)
    kept, cls = [], ""
    for p in parts:
        if PERM_CLAUSE.search(p):
            cls = cls or _author_class_words(p)
            continue
        kept.append(p)
    return " ".join(kept).strip(), cls


def scrub_permission_prose(text):
    out = []
    for line in text.split("\n"):
        is_row = bool(re.match(r"^\s*\|", line))
        if is_row and PERM_ROW.search(line):
            continue
        if not (PERM_CLAUSE.search(line) or PERM_ROW.search(line)):
            out.append(line)
            continue
        m = re.match(r"^(\s*[-*]\s+)(\*\*)?Identity(\*\*)?\s*:?\s*(\*\*)?", line)
        if m:
            out.append(m.group(1) + "Identity: maintainer of record.")
            continue
        if is_row:
            cells = line.strip().strip("|").split("|")
            new = []
            for c in cells:
                t, cls = _drop_clauses(c.strip())
                if not t:
                    t = ("author class: " + cls) if cls else "—"
                new.append(" " + t + " ")
            out.append("|" + "|".join(new) + "|")
            continue
        lead = re.match(r"^(\s*(?:[-*>]\s+|\d+\.\s+)?)", line).group(1)
        body = line[len(lead):]
        t, cls = _drop_clauses(body)
        if PERM_ROW.search(t):
            t, _ = _drop_clauses(PERM_ROW.sub("API check", t))
            if PERM_ROW.search(t) or PERM_CLAUSE.search(t):
                t = ""
        if not t.strip():
            if cls:
                out.append(lead + "Author class: " + cls + ".")
            continue
        out.append(lead + t)
    return "\n".join(out)


# The maintainer's words to the agent are never published (PB-09). ONE matcher
# says what such a line looks like -- used by the sanitizer and, as the same
# compiled pattern, by the scan -- so the two cannot disagree:
#   a heading of any level 1-6 (`## Maintainer decision`, `### Rulings`),
#   a bold lead-in (`**Maintainer decision:** ...`), or a footer key at any
#   indentation (`decision:`, `rulings:`, `alignment:` ...), each optionally
#   inside a blockquote prefix. `decision_log` and `decision_scoping` are
#   different keys and are not matched.
_MAINT_NAME = r"(?i:Maintainer decision|Rulings?)\b"
_MAINT_KEYS = ("decision", "rulings", "ruling", "alignment", "decided_by", "final_outcome",
               "maintainer_decision", "maintainer-decision")
MAINT_RE = re.compile(
    r"^[ \t]*(?:>[ \t]*)*(?:"
    r"(?P<h>\#{1,6})[ \t]+" + _MAINT_NAME +
    r"|(?:[-*+][ \t]+)?(?P<b>\*\*|__)[ \t]*" + _MAINT_NAME +
    r"|(?:-[ \t]+)?(?P<k>" + "|".join(re.escape(k) for k in _MAINT_KEYS) + r")[ \t]*:"
    r")", re.M)
_QUOTED = re.compile(r"^[ \t]{0,3}>")
_FENCE = re.compile(r"^[ ]{0,3}(`{3,}|~{3,})(.*)$")


def _fence_flags(lines):
    """True for every line inside a CLOSED fenced code block. A fence that is
    never closed does not count: what follows it is treated as plain text, so
    a contributed stray fence cannot shelter a real maintainer section."""
    flags = [False] * len(lines)
    ch, ln_, start = None, 0, 0
    for idx, ln in enumerate(lines):
        m = _FENCE.match(ln)
        if ch is None:
            if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
                ch, ln_, start = m.group(1)[0], len(m.group(1)), idx
        elif m and m.group(1)[0] == ch and len(m.group(1)) >= ln_ and not m.group(2).strip():
            for k in range(start, idx + 1):
                flags[k] = True
            ch = None
    return flags


def drop_maintainer_blocks(text):
    """(text, n). Drops every maintainer-authored block: a heading section
    (to the next heading of the same or a higher level, or a `---` rule, fences
    respected), a bold lead-in paragraph, a footer key with its children.
    A matching line inside a closed code fence or a blockquote is contributed
    content (it quotes a pull request): only that line is dropped, and it is
    counted in `n`; it never stops the run."""
    lines = text.split("\n")
    fenced = _fence_flags(lines)
    out, dropped, i, n = [], 0, 0, len(lines)
    while i < n:
        ln = lines[i]
        m = MAINT_RE.match(ln)
        if not m:
            out.append(ln)
            i += 1
            continue
        if fenced[i] or _QUOTED.match(ln):
            dropped += 1
            i += 1
            continue
        i += 1
        if m.group("h"):
            level = len(m.group("h"))
            while i < n:
                if not fenced[i]:
                    hm = re.match(r"^[ ]{0,3}(#{1,6})\s", lines[i])
                    if (hm and len(hm.group(1)) <= level) or re.match(r"^---\s*$", lines[i]):
                        break
                i += 1
        elif m.group("b"):
            while i < n and lines[i].strip() and not fenced[i] and not re.match(r"^[ ]{0,3}#{1,6}\s", lines[i]):
                i += 1
        else:
            body = ln[:m.start("k")]
            indent = len(body) - len(body.lstrip(" \t")) if body.strip() == "" else len(ln) - len(ln.lstrip(" \t"))
            valueless = ln.rstrip().endswith(":")
            while i < n:
                c = lines[i]
                if not c.strip():
                    i += 1
                    continue
                ci = len(c) - len(c.lstrip(" \t"))
                if ci > indent or (valueless and ci == indent and c.lstrip().startswith("- ")):
                    i += 1
                    continue
                break
    return "\n".join(out), dropped


def sanitize_footer(raw):
    """state.yaml is the footer verbatim, except: the maintainer's words to
    the agent -- the `decision` and `rulings` blocks and the other
    maintainer-authored keys, at any indentation -- are never published
    (PB-09), and a non-schema `permission:` key (a permission-check result,
    seen in one older decision block) is dropped; paths/emails get the same
    treatment as the body. Returns (text, list_of_changes). The removal of the
    private blocks is not listed in `changes`: whether a maintainer ruled is
    not itself published."""
    changes, lines = [], []
    text, _ = drop_maintainer_blocks(raw)
    for ln in text.split("\n"):
        if re.match(r"^\s*permission\s*:", ln):
            changes.append("dropped non-schema key `permission`")
            continue
        lines.append(ln)
    return "\n".join(lines), changes


def drop_private_sections(md):
    return drop_maintainer_blocks(md)[0]


INTERNAL_ID_RE = re.compile(r"\b(?:libfile|file|asset|upload)_[0-9a-f]{24,}\b")


def strip_internal_ids(text):
    """Opaque IDs of the maintainer's private file store (Codex `libfile_<hex>`)
    name nothing a reader can open; they become a placeholder."""
    return INTERNAL_ID_RE.sub("<internal file id>", text)


def sanitize_text(text, repo_dir, logins):
    t = strip_internal_ids(text)
    t = strip_paths(t, repo_dir)
    t = scrub_emails(t, logins)
    t = scrub_permission_prose(t)
    return t


# --- step 7: the output scan (the floor) -----------------------------------
# `/home/` counts only where it starts a path. Preceded by a name character
# it is a directory called `home` inside a longer, repository-relative path
# (`web/src/app/home/page.tsx`), which is not a local path. Anything else
# before it (a space, a quote, `=`, `:`, another `/` as in `file:///home/x`)
# is still a hit.
SCAN_CLASSES = [
    ("local-path", re.compile(r"/Users/|\$\{?CLAUDE_PLUGIN_DATA|~/\.(?:codex|claude)\b|/private/var/|/var/folders/")),
    ("email", re.compile(r"(?<![\w.%+-])" + EMAIL_PAT)),
    ("meeting-url", re.compile(r"(?:[\w-]+\.)?zoom\.us/|meet\.google\.com/|teams\.(?:microsoft|live)\.com/|[\w-]+\.webex\.com/|whereby\.com/", re.I)),
    ("token", re.compile(
        r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{20,}"
        r"|(?<![\w-])sk-[A-Za-z0-9_-]{20,}|\bxox[abprs]-[A-Za-z0-9-]{10,}|\bAKIA[0-9A-Z]{16}\b"
        r"|-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("hex-secret", re.compile(r"(?<![0-9A-Za-z])[0-9A-Fa-f]{32,}(?![0-9A-Za-z])")),
    ("permission-prose", re.compile(
        r"collaborators/[^/\s|`]+/permission|checked (?:via|through) the (?:GitHub )?API"
        r"|\b(?:admin|maintain|write) permission on\b|API[- ]verified (?:admin|maintain|write)"
        r"|\b(?:operator|repository|repo|collaborator) permission\b|\bpermission `?(?:admin|maintain|write|triage)`?(?![\w-])"
        r"|`(?:admin|maintain|write|read|triage)` permission\b|\borg membership (?:404|200|verified|check)"
        r"|orgs/[^/\s|`]+/members|\bmembership (?:HTTP |API )?(?:204|404)\b|check-organization-membership", re.I)),
    # the maintainer's words to the agent are never published (PB-09)
    ("maintainer-words", MAINT_RE),
]


# A hex run that is a path segment of a public package-registry download URL
# (e.g. files.pythonhosted.org/packages/05/8e/<60 hex>/pyyaml-6.0...) is the
# registry's content address, published by the registry itself.
_PUBLIC_REGISTRY_PATH = re.compile(
    r"https://(?:files\.pythonhosted\.org/packages|registry\.npmjs\.org)/[^\s)>\]]*/[0-9a-f]{32,}/[^\s/]*$", re.I)


def scan_text(text):
    """List of (class, masked excerpt). SHAs (40 hex) and SHA-256 digests
    (64 hex) are not secrets; every other 32+ hex run is a hit.
    The local-path class also reports everything the sanitizer rewrites
    (PATH_RE: the plugin-data variables, `~/`, `/private/`, `/tmp/`,
    `/opt/homebrew/` ...) and every `/home/` or `/root/` path the shared
    `home_path_spans` finds. Nothing the sanitizer covers is left out of the
    scan; the scan's own broader lines (`/Users/` anywhere, `/var/folders/`
    anywhere) stay."""
    hits = []
    for m in PATH_RE.finditer(text):
        hits.append(("local-path", _mask(m.group(0))))
    for a, b in home_path_spans(text):
        hits.append(("local-path", _mask(text[a:b])))
    for cls, rx in SCAN_CLASSES:
        for m in rx.finditer(text):
            s = m.group(0)
            if cls == "email" and email_allowed(s):
                continue
            if cls == "hex-secret" and len(s) in (40, 64):
                continue
            if cls == "hex-secret" and _PUBLIC_REGISTRY_PATH.search(text[max(0, m.start() - 120):m.end() + 1]):
                continue
            hits.append((cls, _mask(s)))
    return hits


def _mask(s):
    s = s.replace("\n", " ")
    return (s[:6] + "…(%d chars)" % len(s)) if len(s) > 8 else s[:2] + "…"


# ===========================================================================
# Gate -- refuse / hold (R5 steps 1-2). Pure.
# ===========================================================================

_RED_FLAGS = re.compile(r"\*\*Red flags:\*\*([^\n]*)")


def security_tagged(md):
    """True when any finding's visible text is tagged security: the RP-00
    red-flags line names `F-<i> (security)` or `security finding(s) F-…`, or
    a finding header in ### Findings carries the word security. Over-holds
    rather than under-holds."""
    for m in _RED_FLAGS.finditer(md):
        line = m.group(1)
        if re.search(r"F-?\d+[^;,.]{0,20}\(\s*security\b", line, re.I):
            return True
        if re.search(r"(?<!no )(?<!No )security findings?\s+(?:F-?\d|\()", line):
            return True
    sec = RD.extract_section(md, r"Findings")
    for ln in sec.splitlines():
        if re.match(r"^\s*\*\*F-?\d+", ln) and re.search(r"\bsecurity\b", ln, re.I):
            return True
    return False


# The hold signals (PB-03). Order is the order they are named in a reason.
SIGNALS = ("E-08", "E-02", "E-07", "tagged-finding", "security-label", "labels-unread")
SIGNAL_WORDS = {
    "E-08": "E-08 (vulnerability content) in triggers",
    "E-02": "E-02 (auth, authorisation, audit or crypto change) in triggers",
    "E-07": "E-07 (outside author on a sensitive change) in triggers",
    "tagged-finding": "a finding is tagged security",
    "security-label": "the item carries the `security` label on GitHub",
    "labels-unread": "GitHub labels could not be read",
}


_TOKEN = re.compile(r"^[A-Za-z][A-Za-z0-9-]{0,40}$")
R_UNREADABLE_SAFETY = "unreadable safety fields in a receipt footer (triggers, blockers, classification or held)"
R_UNREADABLE_FILE = "a receipt could not be read or decoded"
_TRUE = ("true", "yes", "on", "1")
_FALSE = ("false", "no", "off", "0", "", "null")


def _unquote(s):
    s = str(s).strip()
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "\"'":
        s = s[1:-1].strip()
    return s


def norm_tokens(v):
    """A footer value that should be a list of bare tokens, normalised: quotes
    stripped from the scalar or from each member, a scalar becomes a
    one-member list, empty members dropped. None when it is not that shape
    (a map, a number, a member that is not a bare token): the caller fails
    closed."""
    if v is None:
        return []
    if isinstance(v, bool) or isinstance(v, dict):
        return None
    items = v if isinstance(v, list) else [v]
    out = []
    for m in items:
        if not isinstance(m, str):
            return None
        t = _unquote(m)
        if t == "":
            continue
        if not _TOKEN.match(t):
            return None
        out.append(t)
    return out


def norm_bool(v):
    """True / False, or None when the value is not a recognised boolean.
    An absent or null key is False."""
    if v is None:
        return False
    if isinstance(v, bool):
        return v
    if not isinstance(v, str):
        return None
    t = _unquote(v).lower()
    if t in _TRUE:
        return True
    if t in _FALSE:
        return False
    return None


def safety_fields(r):
    """The footer fields that decide a refusal or a hold, normalised, or None
    when any of them has a shape that cannot be read (fail closed)."""
    burden = r.get("burden")
    if burden is not None and not isinstance(burden, dict):
        return None
    trig = norm_tokens(r.get("triggers"))
    blk = norm_tokens((burden or {}).get("blockers"))
    held = norm_bool(r.get("held"))
    cls = r.get("classification")
    if isinstance(cls, dict) or isinstance(cls, bool):
        return None
    cls_l = [_unquote(x).lower() for x in (cls if isinstance(cls, list) else [cls]) if x is not None]
    if trig is None or blk is None or held is None or any(not isinstance(x, str) for x in (cls if isinstance(cls, list) else [])):
        return None
    return {"triggers": [t.upper() for t in trig], "blockers": [b.lower() for b in blk], "held": held, "classification": cls_l}


def refusal(review):
    """Why this round is refused (PB-02), or ''. Absolute: nothing lifts it."""
    if review.get("unreadable"):
        return R_UNREADABLE_FILE
    if review.get("footer") is None:
        return "a receipt has no receipt:v1/v2/v3 footer, so its carve-outs cannot be checked"
    sf = safety_fields(review["footer"])
    if sf is None:
        return R_UNREADABLE_SAFETY
    if "E-21" in sf["triggers"]:
        return "E-21 (deliberate-attack) in triggers"
    if "vuln-suspect" in sf["blockers"] or any("vuln-suspect" in c for c in sf["classification"]):
        return "vuln-suspect (C-40) in blockers"
    if sf["held"]:
        return "held at contributor request"
    return ""


def refusal_kind(why):
    if why == R_UNREADABLE_SAFETY:
        return "unreadable safety fields"
    if why == R_UNREADABLE_FILE:
        return "unreadable receipt"
    return "other"


def _footer_findings_tagged(r):
    """A footer finding that carries the word security in any key or value."""
    f = r.get("findings")
    items = f if isinstance(f, list) else ([f] if f is not None else [])
    for x in items:
        txt = " ".join([str(k) + " " + str(v) for k, v in x.items()]) if isinstance(x, dict) else str(x)
        if "security" in txt.lower():
            return True
    return False


def _labels_synced_signal(r):
    """'security-label' when the footer records the security label, or
    'labels-unread' when the recorded list has a shape that cannot be read."""
    v = r.get("labels_synced")
    if v is None:
        return None
    if isinstance(v, dict) or isinstance(v, bool):
        return "labels-unread"
    items = v if isinstance(v, list) else [v]
    for m in items:
        if not isinstance(m, str):
            return "labels-unread"
        if _unquote(m).lower() == "security":
            return "security-label"
    return None


def hold_signals(review):
    """The security signals one round carries (a list, in SIGNALS order)."""
    r = review.get("footer") or {}
    sf = safety_fields(r)
    trig = set(sf["triggers"]) if sf else set()
    out = [s for s in ("E-08", "E-02", "E-07") if s in trig]
    if security_tagged(review.get("body", "")) or _footer_findings_tagged(r):
        out.append("tagged-finding")
    ls = _labels_synced_signal(r)
    if ls:
        out.append(ls)
    return [s for s in SIGNALS if s in out]


def gate(review, allow_security=False):
    """('refuse'|'hold'|'ok', reason) for one parsed review (labels are an
    item-level signal, added by the caller)."""
    why = refusal(review)
    if why:
        return "refuse", why
    sig = hold_signals(review)
    if sig and not allow_security:
        return "hold", "; ".join(SIGNAL_WORDS[s] for s in sig)
    return "ok", ""


# --- clearance (PB-03) -----------------------------------------------------
_CLEAR_KINDS = ("not-security", "security-fixed")


def parse_clearance_file(path):
    """{number: [(kind, YYYY-MM-DD)]} from a clearance file. One line per
    ruling, `<number> not-security|security-fixed <YYYY-MM-DD>`; blank lines
    and `#` comments allowed; anything else is an error (fail closed)."""
    out = {}
    try:
        with open(os.path.expanduser(path), encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except OSError as exc:
        raise ValueError("cannot read the clearance file: %s" % exc)
    for i, ln in enumerate(lines, 1):
        t = ln.strip()
        if not t or t.startswith("#"):
            continue
        m = re.match(r"^(\d+)\s+(not-security|security-fixed)\s+(\d{4}-\d{2}-\d{2})$", t)
        if not m:
            raise ValueError("clearance file line %d is not `<number> not-security|security-fixed <YYYY-MM-DD>`" % i)
        try:
            _dt.datetime.strptime(m.group(3), "%Y-%m-%d")
        except ValueError:
            raise ValueError("clearance file line %d has an impossible date" % i)
        out.setdefault(int(m.group(1)), []).append((m.group(2), m.group(3)))
    return out


def merge_clearances(file_map, not_security, security_fixed, run_day):
    """A command-line ruling is a clearance-file line made on the run's date:
    it covers the rounds reviewed on or before `run_day`, so a round that
    appears later and raises a signal holds the item again."""
    out = {k: list(v) for k, v in (file_map or {}).items()}
    for n in not_security or []:
        out.setdefault(n, []).append(("not-security", run_day))
    for n in security_fixed or []:
        out.setdefault(n, []).append(("security-fixed", run_day))
    return out


def apply_clearance(rounds, merged, rulings):
    """(cleared, note). `rounds` is [(round_day, signals)] for every round; a
    ruling covers the rounds reviewed on or before its date (the item-level
    `security` label is covered by any applicable ruling)."""
    if not rulings:
        return False, ""
    notes = []
    for kind, cdate in rulings:
        if kind == "security-fixed" and not merged:
            notes.append("%s %s not applied: the item is not merged" % (kind, cdate))
            continue
        later = [d for d, sig in rounds if sig and d > cdate]
        if later:
            notes.append("%s %s not applied: a round reviewed %s raised a signal after the ruling" % (kind, cdate, max(later)))
            continue
        return True, "%s %s applied" % (kind, cdate)
    return False, "; ".join(notes)


# ===========================================================================
# Drafts vs GitHub (R5 step 6). Pure.
# ===========================================================================

def _norm(s):
    s = re.sub(r"\s+", " ", (s or "")).strip()
    return s


def draft_match(draft, candidates):
    """Best label for a draft against posted texts: 'posted as drafted'
    (whitespace-normalised equal), 'posted with edits' (similar), or None."""
    d = _norm(draft)
    if not d:
        return None, None
    best, best_i = 0.0, None
    for i, c in enumerate(candidates):
        cn = _norm(c)
        if not cn:
            continue
        if cn == d:
            return "posted as drafted", i
        sm = difflib.SequenceMatcher(None, d, cn, autojunk=False)
        if sm.real_quick_ratio() < 0.45 or sm.quick_ratio() < 0.45:
            continue
        r = sm.ratio()
        if r > best:
            best, best_i = r, i
    if best >= 0.55:
        return "posted with edits", best_i
    return None, None


# ===========================================================================
# Template reading (templates/public-header.md, templates/for-agents.md)
# ===========================================================================

def read_blocks(path, prefix):
    """{name: text} for every `<!-- <prefix>:<name> -->` marker, the text
    being the first fenced block after it."""
    with open(path, encoding="utf-8") as fh:
        t = fh.read()
    out = {}
    for m in re.finditer(r"<!--\s*" + re.escape(prefix) + r":([\w-]+)\s*-->\s*\n```[a-z]*\n(.*?)\n```", t, re.S):
        out[m.group(1)] = m.group(2)
    return out


def fill(tpl, values):
    return re.sub(r"\{\{(\w+)\}\}", lambda m: str(values.get(m.group(1), "")), tpl)


def md_inline(s):
    """Trusted mini-markdown inline: escape, then **bold**, `code`, links
    (https or site-relative targets only)."""
    s = html.escape(s, quote=False)
    s = re.sub(r"`([^`]+)`", r"<code>\1</code>", s)
    s = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", s)

    def link(m):
        label, url = m.group(1), m.group(2)
        if re.match(r"^(https://|[\w./#-]+$)", url) and not url.startswith("javascript"):
            return '<a href="%s">%s</a>' % (html.escape(url, quote=True), label)
        return label
    s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, s)
    return s


def md_to_html(md):
    out, para, ul = [], [], []

    def flush():
        if para:
            out.append("<p>%s</p>" % md_inline(" ".join(para)))
            para.clear()
        if ul:
            out.append("<ul>%s</ul>" % "".join("<li>%s</li>" % md_inline(x) for x in ul))
            ul.clear()
    for ln in md.split("\n"):
        s = ln.strip()
        if not s:
            flush()
            continue
        h = re.match(r"^(#{1,4})\s+(.*)$", s)
        if h:
            flush()
            n = len(h.group(1))
            out.append("<h%d>%s</h%d>" % (n, md_inline(h.group(2)), n))
        elif s.startswith("- "):
            if para:
                flush()
            ul.append(s[2:])
        elif ul and ln.startswith("  "):
            ul[-1] += " " + s
        else:
            para.append(s)
    flush()
    return "\n".join(out)


# ===========================================================================
# Discovery and parsing (the whitelist, PB-01)
# ===========================================================================

FOOTER_SPAN = re.compile(r"<!--\s*lq-maintainer-agent:receipt:v[123]\s*\n(.*?)-->", re.S)


def _ls(d):
    """Sorted directory listing; a directory that cannot be listed has nothing
    to publish (no receipt of it can be read), and one bad directory must not
    stop the run."""
    try:
        return sorted(os.listdir(d))
    except OSError:
        return []


def discover(caches, repo):
    want = repo.lower().replace("/", "-")
    found = []
    for c in caches:
        c = os.path.expanduser(c)
        if not os.path.isdir(c):
            continue
        for rd in _ls(c):
            if rd.lower() != want or not os.path.isdir(os.path.join(c, rd)):
                continue
            for num in _ls(os.path.join(c, rd)):
                if not num.isdigit():
                    continue
                nd = os.path.join(c, rd, num)
                if not os.path.isdir(nd):
                    continue
                for h in _ls(nd):
                    if not (HEX40.match(h) or h == "issue"):
                        continue
                    p = os.path.join(nd, h, "receipt.md")
                    if os.path.isfile(p):
                        found.append({"cache": c, "repo_dir": rd, "num": int(num), "dir": h, "path": p})
    return found


def _footer_get(r, *keys):
    v = r
    for k in keys:
        if not isinstance(v, dict):
            return None
        v = v.get(k)
    return v


def _clean_enum(v):
    if v is None or isinstance(v, (bool, list, dict)):
        return None
    s = str(v).strip()
    return None if s.lower() in ("", "null", "n-a", "none") else s


_ISO_Z = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
_SLUG = re.compile(r"^[a-z0-9][a-z0-9-]{0,40}$")
_DOCPATH = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_./-]{0,200}$")
_IC_STATES = ("open", "closed-by-push", "closed-by-decision")
_METHOD_AGENTS = ("inline", "subagent", "codex-subagent", "mixed")
_REVIEW_STATUS = ("open", "parked", "design-pending", "decided", "merged")


def valid_iso_z(v):
    if not v or not _ISO_Z.match(str(v)):
        return None
    try:
        _dt.datetime.strptime(str(v), "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return None
    return str(v)


def read_method(r):
    """The v3 `method` block as enumerated fields only, or None."""
    m = r.get("method")
    if not isinstance(m, dict):
        return None
    passes = [str(x).strip() for x in (m.get("passes") if isinstance(m.get("passes"), list) else [])
              if _SLUG.match(str(x).strip())]
    agent = _clean_enum(m.get("agent"))
    cap = _clean_enum(m.get("time_cap_minutes"))
    return {"passes": passes, "agent": agent if agent in _METHOD_AGENTS else None,
            "time_cap_minutes": int(cap) if cap and cap.isdigit() else None}


def read_inconsistencies(r):
    """The v3 `inconsistencies` list as validated, enumerated fields. A value
    that is not in its closed shape is dropped, never shown."""
    out = []
    for ic in r.get("inconsistencies") or []:
        if not isinstance(ic, dict):
            continue
        iid = str(ic.get("id") or "")
        doc = str(ic.get("document") or "")
        anc = str(ic.get("anchor") or "")
        if not (re.match(r"^IC-\d{1,3}$", iid) and _DOCPATH.match(doc) and ".." not in doc and _SLUG.match(anc)):
            continue
        st = str(ic.get("state") or "")
        canon = str(ic.get("canon_commit") or "")
        first = str(ic.get("first_head") or "")
        dstat = _clean_enum(ic.get("doc_status"))
        out.append({"id": iid, "document": doc, "anchor": anc,
                    "doc_status": dstat if dstat and re.match(r"^[A-Za-z]{3,20}$", dstat) else None,
                    "canon_commit": canon if HEX40.match(canon) else None,
                    "state": st if st in _IC_STATES else None,
                    "first_head": first if HEX40.match(first) else None})
    return out


def fill_round(rev, footer):
    """Everything about one round that comes from its footer's enumerated
    fields. Shared by local receipts and by rounds read back from a published
    state.yaml (--keep-from), so the two read the same way."""
    r = footer
    rev["footer"] = r
    prof = _clean_enum(r.get("profile")) or ("issue" if rev.get("dir") == "issue" else "pr")
    rev["kind"] = "issue" if prof == "issue" else "pr"
    pin = r.get("pinned") or {}
    rev["agent_version"] = _clean_enum(pin.get("agent_version")) or "unknown"
    rev["model"] = _clean_enum(pin.get("model_id")) or "not recorded"
    rev["canon_sha"] = _clean_enum(pin.get("canon_sha")) or ""
    head = _clean_enum(pin.get("pr_head_sha"))
    if rev["kind"] == "pr":
        rev["head"] = head if head and HEX40.match(head) else rev.get("dir")
    else:
        rev["head"] = rev["canon_sha"] if HEX40.match(rev["canon_sha"] or "") else "issue"
    rev["lane"] = _clean_enum(r.get("lane")) or "not recorded"
    rev["tier"] = _clean_enum(r.get("tier"))
    if rev["kind"] == "issue":
        rev["outcome"] = _clean_enum(r.get("recommendation"))
    else:
        o = _clean_enum(r.get("outcome"))
        if o:
            for p in ("merge-after", "discuss"):
                if o.lower().startswith(p):
                    o = p
        rev["outcome"] = o
    counts = {"blocking": 0, "major": 0, "minor": 0}
    for f in r.get("findings") or []:
        sev = str((f or {}).get("severity") or "").lower() if isinstance(f, dict) else ""
        if sev in ("blocking", "blocker"):
            counts["blocking"] += 1
        elif sev in ("minor", "nit"):
            counts["minor"] += 1
        else:
            counts["major"] += 1
    rev["findings"] = counts
    rev["method"] = read_method(r)
    rs = _clean_enum(r.get("review_status"))
    rev["review_status"] = rs if rs in _REVIEW_STATUS else None
    rev["inconsistencies"] = read_inconsistencies(r)
    rev["reviewed_at"] = valid_iso_z(_clean_enum(r.get("reviewed_at")))
    return rev


def parse_review(entry):
    try:
        with open(entry["path"], encoding="utf-8") as fh:      # strict: an undecodable receipt is not guessed at
            text = fh.read()
        mtime = os.path.getmtime(entry["path"])
        unreadable = ""
    except (OSError, UnicodeError) as exc:
        text, mtime, unreadable = "", 0.0, type(exc).__name__
    m = FOOTER_SPAN.search(text)
    rev = dict(entry)
    rev["unreadable"] = unreadable
    rev["mtime"] = mtime
    rev["file_at"] = _dt.datetime.fromtimestamp(mtime, _dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") if mtime else ""
    rev["at"] = rev["file_at"]
    rev["at_source"] = "file-mtime"
    rev["raw"] = text
    rev["kept"] = False
    # every review gets its address from its directory before anything reads it
    rev["head"] = entry["dir"]
    rev["kind"] = "issue" if entry["dir"] == "issue" else "pr"
    rev["lane"], rev["tier"], rev["outcome"] = "not recorded", None, None
    rev["agent_version"], rev["model"], rev["canon_sha"] = "unknown", "not recorded", ""
    rev["findings"] = {"blocking": 0, "major": 0, "minor": 0}
    rev["host"], rev["attributed_to"], rev["draft_comment"], rev["draft_merge"], rev["title"] = "claude-code", None, "", "", ""
    rev["method"], rev["review_status"], rev["inconsistencies"], rev["reviewed_at"] = None, None, [], None
    if not m or unreadable:
        rev["footer"] = None
        rev["footer_raw"] = None
        rev["body"] = text
        return rev
    rev["footer_raw"] = m.group(1).rstrip("\n")
    rev["body"] = (text[:m.start()].rstrip() + "\n" + text[m.end():].strip()).rstrip() + "\n"
    try:
        fill_round(rev, RD.parse_footer(m.group(1)))
    except Exception:
        rev["footer"] = None          # an unparseable footer is a refusal (its carve-outs cannot be checked)
        rev["body"] = text
        return rev
    if rev["reviewed_at"]:
        rev["at"], rev["at_source"] = rev["reviewed_at"], "reviewed_at"
    hm = re.search(r"runtime[=:]\s*`?(codex|claude-code)\b", text, re.I) or \
        re.search(r"\bRuntime:\s*`?(codex|claude-code)\b", text, re.I)
    rev["host"] = hm.group(1).lower() if hm else ("codex" if "/.codex/" in entry["cache"] + "/" else "claude-code")
    am = re.search(r"reviewed and posted by @([A-Za-z0-9-]+)", text)
    rev["attributed_to"] = am.group(1) if am else None
    rev["draft_comment"] = RD.extract_draft_block(rev["body"], r"Drafted public comment") if hasattr(RD, "extract_draft_block") else ""
    rev["draft_merge"] = RD.extract_draft_block(rev["body"], r"Drafted merge message") if hasattr(RD, "extract_draft_block") else ""
    tm = re.search(r"^##\s+Triage Receipt\s+—\s+(?:PR|Issue)\s+#\d+:\s*(.+)$", text, re.M)
    rev["title"] = tm.group(1).strip() if tm else ""
    return rev


# ===========================================================================
# GitHub state (R4) -- read-only gh, cached
# ===========================================================================

def _run(cmd):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return 1, "", str(exc)
    return p.returncode, p.stdout, p.stderr


def _login(x):
    return (x or {}).get("login") if isinstance(x, dict) else None


NO_WRITE = [False]       # --plan / --dry-run: nothing is created anywhere, the gh cache included


def fetch_github(num, kind_hint, repo, cache_dir, max_age_h):
    """Trimmed GitHub record for one item (logins only, never display
    names), from the cache when fresh, else from read-only gh calls."""
    if not NO_WRITE[0]:
        os.makedirs(cache_dir, exist_ok=True)
    cf = os.path.join(cache_dir, "%s-%d.json" % (repo.replace("/", "-").lower(), num))
    if os.path.isfile(cf):
        try:
            with open(cf, encoding="utf-8") as fh:
                d = json.load(fh)
            age = (_dt.datetime.now(_dt.timezone.utc) - _dt.datetime.strptime(d["fetched_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=_dt.timezone.utc)).total_seconds() / 3600
            if age <= max_age_h:
                return d
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            pass
    order = ["pr", "issue"] if kind_hint != "issue" else ["issue", "pr"]
    raw, kind = None, None
    for k in order:
        if k == "pr":
            rc, out, _ = _run(["gh", "pr", "view", str(num), "--repo", repo, "--json",
                               "state,createdAt,mergedAt,mergedBy,mergeCommit,closedAt,title,author,url,comments,reviews,labels,headRefOid"])
        else:
            rc, out, _ = _run(["gh", "issue", "view", str(num), "--repo", repo, "--json",
                               "state,stateReason,createdAt,closedAt,title,author,url,comments,labels"])
        if rc == 0:
            try:
                raw, kind = json.loads(out), k
                break
            except ValueError:
                pass
    if raw is None:
        return None
    d = {
        "fetched_at": _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "kind": kind, "state": str(raw.get("state") or "").lower(),
        "state_reason": str(raw.get("stateReason") or "").lower() or None,
        "created_at": raw.get("createdAt"), "merged_at": raw.get("mergedAt"),
        "closed_at": raw.get("closedAt"), "merged_by": _login(raw.get("mergedBy")),
        "merge_commit": (raw.get("mergeCommit") or {}).get("oid") if isinstance(raw.get("mergeCommit"), dict) else None,
        "title": raw.get("title"), "author": _login(raw.get("author")), "url": raw.get("url"),
        "head": raw.get("headRefOid"),
        "labels": [l.get("name") for l in raw.get("labels") or [] if isinstance(l, dict)],
        "comments": [{"login": _login(c.get("author")), "at": c.get("createdAt"), "url": c.get("url"),
                      "body": c.get("body") or "", "type": "comment"} for c in raw.get("comments") or []],
        "reviews": [{"login": _login(c.get("author")), "at": c.get("submittedAt"), "url": None,
                     "body": c.get("body") or "", "type": "review", "state": c.get("state")}
                    for c in raw.get("reviews") or []],
        "merge_message": None,
    }
    if d["merge_commit"]:
        rc, out, _ = _run(["gh", "api", "repos/%s/commits/%s" % (repo, d["merge_commit"]), "--jq", ".commit.message"])
        if rc == 0:
            d["merge_message"] = out.rstrip("\n")
    if not NO_WRITE[0]:
        try:
            with open(cf, "w", encoding="utf-8") as fh:
                json.dump(d, fh, indent=1)
        except OSError:
            pass
    return d


_OPEN_LIMIT = 1000


def _open_entry(raw, kind):
    labels = [l.get("name") if isinstance(l, dict) else l for l in raw.get("labels") or []]
    return {"number": int(raw["number"]), "kind": kind, "title": str(raw.get("title") or ""),
            "labels": [str(x) for x in labels if x]}


def fetch_open_items(repo, cache_dir, max_age_h):
    """Every open pull request and issue on the repository, as
    {number: {number, kind, title, labels}}, through read-only `gh pr list` /
    `gh issue list` (cached like the per-item records). None when it cannot
    be read: the caller fails closed."""
    if not NO_WRITE[0]:
        os.makedirs(cache_dir, exist_ok=True)
    cf = os.path.join(cache_dir, "%s-open.json" % repo.replace("/", "-").lower())
    if os.path.isfile(cf):
        try:
            with open(cf, encoding="utf-8") as fh:
                d = json.load(fh)
            age = (_dt.datetime.now(_dt.timezone.utc) - _dt.datetime.strptime(d["fetched_at"], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=_dt.timezone.utc)).total_seconds() / 3600
            if age <= max_age_h:
                return {e["number"]: e for e in d["items"]}
        except (OSError, ValueError, KeyError, TypeError):
            pass
    items = {}
    for kind, sub in (("pr", "pr"), ("issue", "issue")):
        rc, out, _ = _run(["gh", sub, "list", "--repo", repo, "--state", "open", "--limit", str(_OPEN_LIMIT),
                           "--json", "number,title,labels"])
        if rc != 0:
            return None
        try:
            rows = json.loads(out)
            if len(rows) >= _OPEN_LIMIT:
                return None            # possibly truncated: not a complete list
            for r in rows:
                e = _open_entry(r, kind)
                items[e["number"]] = e
        except (ValueError, KeyError, TypeError):
            return None
    if not NO_WRITE[0]:
        try:
            with open(cf, "w", encoding="utf-8") as fh:
                json.dump({"fetched_at": _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                           "items": list(items.values())}, fh, indent=1)
        except OSError:
            pass
    return items


def load_open_items_file(path):
    """--open-items <file>: JSON {"items": [{number, kind, title, labels}]}
    (or the bare list). The offline stand-in for the gh list."""
    with open(os.path.expanduser(path), encoding="utf-8") as fh:
        d = json.load(fh)
    rows = d.get("items") if isinstance(d, dict) else d
    out = {}
    for r in rows:
        kind = "issue" if str(r.get("kind")) == "issue" else "pr"
        e = _open_entry(r, kind)
        out[e["number"]] = e
    return out


def load_test_labels(path):
    """--test-labels <file> (TEST ONLY): JSON {"<number>": ["label", ...]},
    the labels of items when GitHub is not read (`--status-from none`)."""
    with open(os.path.expanduser(path), encoding="utf-8") as fh:
        d = json.load(fh)
    if not isinstance(d, dict):
        raise ValueError("--test-labels must be a JSON object of number -> list of labels")
    return {int(k): [str(x) for x in v] for k, v in d.items()}


# ===========================================================================
# Words (plain language) -- glossary-backed
# ===========================================================================

G = RD.Gloss(RD.load_glossary(os.path.join(ROOT, "templates", "deck", "glossary.md")))
HOST_WORD = {"codex": "Codex", "claude-code": "Claude Code"}


def outcome_words(rev):
    o = rev.get("outcome")
    if not o:
        return "no action outcome recorded (older record; lane: %s)" % rev.get("lane", "not recorded")
    key = ("recommendation:" if rev["kind"] == "issue" else "outcome:") + o.lower()
    cap = G.cap(key, "")
    return cap if cap else o


ADR_STATUSES = ("Draft", "Proposed", "Accepted", "Rejected", "Superseded", "Withdrawn", "Unknown")


def method_words(r):
    """The method line for one round: tier, passes, how it ran, time cap."""
    parts = []
    if r.get("tier"):
        parts.append("tier %s" % r["tier"])
    m = r.get("method")
    if not m:
        parts.append("method not recorded (an older record)")
    else:
        if m["passes"]:
            parts.append("%d pass%s: %s" % (len(m["passes"]), "" if len(m["passes"]) == 1 else "es", ", ".join(m["passes"])))
        if m["agent"]:
            parts.append("run as %s" % m["agent"])
        if m["time_cap_minutes"]:
            parts.append("time cap %d minutes" % m["time_cap_minutes"])
        if not m["passes"] and not m["agent"]:
            parts.append("method block empty")
    return " · ".join(parts)


def when_words(r):
    """When a round was reviewed. reviewed_at is the agent's own UTC stamp;
    without it the file's modified time stands in and the text says so."""
    if not r.get("at"):
        return "time not recorded"
    if r.get("at_source") == "reviewed_at":
        return "%s (recorded by the agent)" % r["at"]
    return "about %s (time taken from the file)" % day(r["at"])


def load_record(path):
    """record.json (schema lq-maintainer-agent:record:v1), validated. Raises
    ValueError with a one-line reason: a record that cannot be read is never
    published as if it had been."""
    try:
        with open(os.path.expanduser(path), encoding="utf-8") as fh:
            d = json.load(fh)
    except (OSError, ValueError) as exc:
        raise ValueError("cannot read --record %s: %s" % (path, exc))
    if not isinstance(d, dict) or d.get("schema") != "lq-maintainer-agent:record:v1":
        raise ValueError("--record %s is not a lq-maintainer-agent:record:v1 file" % path)
    for k in ("canon", "community"):
        v = d.get(k)
        if not (isinstance(v, dict) and re.match(r"^[\w.-]+/[\w.-]+$", str(v.get("repo") or "")) and HEX40.match(str(v.get("commit") or ""))):
            raise ValueError("--record %s: `%s` needs a repo and a 40-hex commit" % (path, k))
    adrs = [a for a in d.get("adrs") or [] if isinstance(a, dict) and re.match(r"^\d{4}$", str(a.get("number") or ""))]
    decs = []
    for x in d.get("decisions") or []:
        if not isinstance(x, dict) or not isinstance(x.get("row"), int):
            continue
        decs.append({"row": x["row"], "date": x["date"] if re.match(r"^\d{4}-\d{2}-\d{2}$", str(x.get("date") or "")) else None,
                     "decision": str(x.get("decision") or ""), "minutes_path": x.get("minutes_path"),
                     "adr_numbers": [n for n in x.get("adr_numbers") or [] if re.match(r"^\d{4}$", str(n))],
                     "pr_numbers": [n for n in x.get("pr_numbers") or [] if isinstance(n, int)],
                     "provisional": bool(x.get("provisional")), "minutes_only": bool(x.get("minutes_only"))})
    return {"canon": d["canon"], "community": d["community"], "adrs": adrs, "decisions": decs}


def short(sha, n=9):
    return (sha or "")[:n]


def day(ts):
    return (ts or "")[:10]


def github_words(gh, kind):
    if gh is None:
        return "not checked — this build ran offline"
    st = gh.get("state")
    if st == "merged":
        s = "merged %s" % day(gh.get("merged_at"))
        if gh.get("merged_by"):
            s += " by @%s" % gh["merged_by"]
        if gh.get("merge_commit"):
            s += " (merge commit `%s`)" % short(gh["merge_commit"])
        return s
    if st == "closed":
        if kind == "issue":
            why = " as %s" % gh["state_reason"].replace("_", " ") if gh.get("state_reason") else ""
            return "closed %s%s" % (day(gh.get("closed_at")), why)
        return "closed %s without merging" % day(gh.get("closed_at"))
    return "open"


# ===========================================================================
# Building the site (in memory; written only after the scan is clean)
# ===========================================================================

SITE_CSS_EXTRA = """
.site{max-width:860px;margin:0 auto;padding:20px 16px 64px}
.nav{font-size:14px;color:var(--ink-faint);margin:0 0 18px}
.nav a{color:var(--accent-ink)}
h1{font-family:var(--serif);font-weight:600;font-size:30px;line-height:1.2;margin:.2em 0 .3em;overflow-wrap:anywhere}
h2{font-family:var(--serif);font-weight:600;font-size:22px;margin:28px 0 10px}
a{color:var(--accent-ink)}
code{font-family:var(--mono);font-size:.88em;overflow-wrap:anywhere}
.ph{padding:18px 20px;border-left:6px solid var(--accent);font-size:15.5px;margin:0 0 22px}
.ph p{margin:0 0 10px}.ph p:last-child{margin-bottom:0}
.meta{color:var(--ink-soft);font-size:15px;margin:0 0 18px}
.start{font-size:15px;margin:0 0 22px;padding:10px 14px;border-left:3px solid var(--accent);background:var(--surface-2);border-radius:0 8px 8px 0}
.legend{color:var(--ink-soft);font-size:14.5px;background:var(--surface-2);border:1px solid var(--line-soft);border-radius:10px;padding:10px 14px}
.timeline{list-style:none;margin:0;padding:0;border-left:2px solid var(--line);margin-left:8px}
.ev{position:relative;padding:0 0 18px 22px}
.ev::before{content:"";position:absolute;left:-7px;top:6px;width:12px;height:12px;border-radius:50%;background:var(--surface);border:2px solid var(--ink-faint)}
.ev.k-review::before{border-color:var(--accent);background:var(--accent)}
.ev.k-merged::before{border-color:var(--ok);background:var(--ok)}
.ev.k-closed::before{border-color:var(--bad);background:var(--bad)}
.ev.k-decision::before{border-color:var(--warn);background:var(--warn)}
.ev.k-nodecision::before{border-color:var(--warn)}
.ev .when{font-size:13px;color:var(--ink-faint);letter-spacing:.02em}
.ev .what{margin:2px 0 0}
.ev .card{padding:12px 16px;margin-top:6px}
.ev dl{display:grid;grid-template-columns:max-content 1fr;gap:2px 14px;margin:6px 0 0;font-size:15px}
.ev dt{color:var(--ink-faint)}.ev dd{margin:0;overflow-wrap:anywhere}
.ev .note{font-size:14px;color:var(--ink-soft);margin:6px 0 0}
.items{list-style:none;margin:0;padding:0}
.items li{padding:12px 0;border-bottom:1px solid var(--line-soft)}
.items .t{font-weight:600;overflow-wrap:anywhere}
.items .s{font-size:14.5px;color:var(--ink-soft);margin-top:2px}
.chip{display:inline-block;font-size:12.5px;padding:1px 8px;border-radius:999px;border:1px solid var(--line);background:var(--surface-2);color:var(--ink-soft);margin:2px 4px 2px 0}
.chip.ok{color:var(--ok);background:var(--ok-bg);border-color:var(--ok-line)}
.chip.warn{color:var(--warn);background:var(--warn-bg);border-color:var(--warn-line)}
.chip.bad{color:var(--bad);background:var(--bad-bg);border-color:var(--bad-line)}
.prose{max-width:70ch}
.foot{margin-top:40px;padding-top:14px;border-top:1px solid var(--line-soft);font-size:13px;color:var(--ink-faint)}
.foot a{color:var(--accent-ink)}
@media (max-width:560px){h1{font-size:25px}.ev dl{grid-template-columns:1fr}.ev dt{margin-top:4px}}
"""


def site_css():
    """The deck's own tokens (light + dark + explicit theme overrides) and
    base type, so the site and the decks read as one thing."""
    css = RD.CSS
    cut = css.find(".wrap{")
    base = css[:cut] if cut > 0 else css
    return base + SITE_CSS_EXTRA


def page(title, body, rel, footer_line, lead=""):
    """One page. `rel` is the path back to the site root ("" at the root,
    "../" one level down, or the absolute site path for 404.html, which
    GitHub Pages serves at any depth). `lead` is HTML for links that come
    before the site-wide ones in the nav — an item page leads with the
    item on GitHub and its newest deck (PB-15), the index with nothing."""
    return ('<!doctype html><html lang="en"><head><meta charset="utf-8">'
            '<meta name="viewport" content="width=device-width,initial-scale=1">'
            ''  # v0.8: no robots block — the site exists to be found; a committee may ask for one (R11)
            '<title>%s</title><style>%s</style></head><body><main class="site">'
            '<p class="nav">%s<a href="%sindex.html">All reviews</a> · <a href="%sabout.html">About this site</a> · '
            '<a href="%sfor-agents.html">For agents</a></p>%s'
            '<footer class="foot">%s <a href="%sabout.html">About</a> · <a href="%sfor-agents.html">For agents</a></footer>'
            '</main></body></html>') % (html.escape(title), site_css(), lead, rel, rel, rel, body,
                                        html.escape(footer_line), rel, rel)


class Site:
    def __init__(self, args):
        self.args = args
        self.repo = args.repo
        self.site_path = args.site_path if args.site_path.endswith("/") else args.site_path + "/"
        self.files = {}           # relpath -> str | bytes (bytes: carried through from --keep-from)
        self.now = _dt.datetime.now(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        self.ph = read_blocks(os.path.join(ROOT, "templates", "public-header.md"), "public-header")
        self.fa = read_blocks(os.path.join(ROOT, "templates", "for-agents.md"), "for-agents")
        for need in ("short", "if-self-review", "if-older-rules", "if-escalate", "if-drafts", "discrepancy", "long"):
            if need not in self.ph:
                raise SystemExit("publish-site: templates/public-header.md lacks the `%s` block." % need)
        if "page" not in self.fa:
            raise SystemExit("publish-site: templates/for-agents.md lacks the `page` block.")
        self.disc = {}
        for ln in self.ph["discrepancy"].splitlines():
            m = re.match(r"^- ([\w-]+):\s*(.*)$", ln.strip())
            if m:
                self.disc[m.group(1)] = m.group(2)
        self.current = args.agent_version_tag or RD.renderer_version()
        self.agent_repo = "https://github.com/houfu/lq-maintainer-agent"
        self.versions = []
        self.open_items = {}      # number -> {number, kind, title, labels}; empty when unknown
        self.open_known = False   # True when the open list was read (gh or --open-items)
        self.test_labels = {}     # number -> labels (--test-labels, TEST ONLY)
        self.record = None        # parsed record.json (--record)
        self.keep_dir = None      # --keep-from directory
        self.keep_index = {}      # number -> (item dir name, absolute path)
        self.keep_json = {}       # number -> that item's entry in the kept index.json

    # -- the record (--record) ---------------------------------------------
    def decision_rows(self, item):
        """The decision-log rows (and the ADRs they cite) that name this item,
        read from record.json; None when no record was given. Enumerated
        fields only; nothing is typed in."""
        rec = self.record
        if rec is None:
            return None
        rows = []
        for d in rec["decisions"]:
            if item["num"] not in (d.get("pr_numbers") or []):
                continue
            adrs = []
            for n in d.get("adr_numbers") or []:
                hit = [a for a in rec["adrs"] if a.get("number") == n] or [{"number": n}]
                for a in hit:
                    path = a.get("path") or ""
                    adrs.append({"number": n, "status": a.get("status") if a.get("status") in ADR_STATUSES else "Unknown",
                                 "title": a.get("title") or "",
                                 "link": ("https://github.com/%s/blob/%s/%s" % (rec["canon"]["repo"], rec["canon"]["commit"], path))
                                 if _DOCPATH.match(path) and ".." not in path else None})
            mp = d.get("minutes_path") or ""
            rows.append({"row": d.get("row"), "date": d.get("date"),
                         "minutes": ("https://github.com/%s/blob/%s/%s" % (rec["community"]["repo"], rec["community"]["commit"], mp))
                         if _DOCPATH.match(mp) and ".." not in mp else None,
                         "adrs": adrs, "provisional": bool(d.get("provisional")), "minutes_only": bool(d.get("minutes_only")),
                         "decision": d.get("decision") or ""})
        rows.sort(key=lambda r: (r["date"] or "", r["row"] or 0))
        return rows

    # -- header ------------------------------------------------------------
    def header_md(self, item, rev, rel):
        gh = item["gh"]
        kind_label = "issue" if item["kind"] == "issue" else "PR"
        newest = item["reviews"][-1]
        vals = {
            "repo": self.repo, "repo_name": self.repo.split("/")[-1], "kind_label": kind_label,
            "number": item["num"], "agent_version": rev["agent_version"],
            "host": HOST_WORD.get(rev["host"], "not recorded"), "model": rev["model"],
            "head_phrase": ("at head `%s`" % short(rev["head"])) if item["kind"] == "pr" else "on the issue as it then stood",
            "canon_short": short(rev["canon_sha"]) or "not recorded",
            "reviewed_on": day(rev["at"]),
            "rules_url": "%s/tree/v%s/rules" % (self.agent_repo, rev["agent_version"]),
            "governance_url": "https://github.com/%s/blob/main/GOVERNANCE.md" % self.repo,
            "recommendation": "%s (`%s`)" % (outcome_words(newest), newest.get("outcome") or "none") if newest.get("outcome") else outcome_words(newest),
            "checked_on": day(gh["fetched_at"]) if gh else "n/a",
            "github": github_words(gh, item["kind"]),
            "item_url": (gh or {}).get("url") or "https://github.com/%s/%s/%d" % (self.repo, "issues" if item["kind"] == "issue" else "pull", item["num"]),
            "for_agents_url": rel + "for-agents.html",
            "current_version": self.current,
            "compare_url": "%s/compare/v%s...v%s" % (self.agent_repo, rev["agent_version"], self.current),
            "github_head_short": short((gh or {}).get("head")),
        }
        if rev is not newest:
            vals["recommendation"] = vals["recommendation"] + " (newest review; this page shows an earlier one)"
        discs = []
        for key in item["discrepancies"]:
            if key in self.disc:
                discs.append(fill(self.disc[key], vals))
        vals["discrepancy"] = (" " + " ".join(discs)) if discs else ""
        parts = [fill(self.ph["short"], vals)]
        if item["self_review"]:
            parts.append(fill(self.ph["if-self-review"], vals))
        if rev["agent_version"] != self.current:
            parts.append(fill(self.ph["if-older-rules"], vals))
        if rev["lane"] == "escalate":
            parts.append(fill(self.ph["if-escalate"], vals))
        if rev.get("draft_labels"):
            vals["drafts"] = " ".join("%s: %s." % (k, v) for k, v in rev["draft_labels"])
            parts.append(fill(self.ph["if-drafts"], vals))
        return "\n\n".join(parts)

    def footer_line(self):
        return ("Generated by %s at %s from records produced by agent versions %s. "
                "A human maintainer decides, every time." % (GENERATOR, self.now, ", ".join(self.versions)))

    # -- --keep-from: what is already published (PB-18) --------------------
    def load_keep(self, keep_dir):
        """Index the already-published site: ITEM directories only
        (`pr-<n>`, `issue-<n>`), by number, plus the item entries of its
        index.json (times, titles) when present. Root files and `.git` are
        never read into the new tree: this run regenerates the root."""
        self.keep_dir = os.path.abspath(os.path.expanduser(keep_dir))
        if not os.path.isdir(self.keep_dir):
            raise ValueError("--keep-from %s is not a directory" % keep_dir)
        try:
            names = sorted(os.listdir(self.keep_dir))
        except OSError as exc:
            raise ValueError("--keep-from %s cannot be read: %s" % (keep_dir, exc))
        for name in names:
            m = re.match(r"^(pr|issue)-(\d+)$", name)
            p = os.path.join(self.keep_dir, name)
            if m and os.path.isdir(p) and not os.path.islink(p):
                self.keep_index[int(m.group(2))] = (name, p)
        ij = os.path.join(self.keep_dir, "index.json")
        if os.path.isfile(ij):
            try:
                with open(ij, encoding="utf-8") as fh:
                    for e in json.load(fh).get("items", []):
                        self.keep_json[int(e["number"])] = e
            except (OSError, ValueError, KeyError, TypeError, AttributeError):
                self.keep_json = {}

    def _keep_files(self, round_dir):
        """{relative name: bytes} for every regular file under a published
        round directory (symlinks are not followed or carried)."""
        out = {}
        for dp, dns, fns in os.walk(round_dir, followlinks=False):
            dns[:] = [d for d in dns if not os.path.islink(os.path.join(dp, d))]
            for fn in fns:
                fp = os.path.join(dp, fn)
                if os.path.islink(fp) or not os.path.isfile(fp):
                    continue
                with open(fp, "rb") as fh:
                    out[os.path.relpath(fp, round_dir)] = fh.read()
        return out

    def load_kept_round(self, num, idir, head):
        """A published round, read back from its state.yaml (the footer as
        published) and receipt.md. None when it cannot be read."""
        rd = os.path.join(self.keep_dir, idir, head)
        try:
            with open(os.path.join(rd, "state.yaml"), encoding="utf-8") as fh:
                raw = fh.read()
        except OSError:
            return None
        foot = RD.parse_footer("\n".join(l for l in raw.splitlines() if not l.lstrip().startswith("#")))
        if not isinstance(foot, dict) or not (foot.get("pinned") or foot.get("lane")):
            return None
        body = ""
        try:
            with open(os.path.join(rd, "receipt.md"), encoding="utf-8", errors="replace") as fh:
                body = fh.read()
        except OSError:
            pass
        rev = {"dir": head, "cache": "", "repo_dir": "", "num": num, "path": None, "mtime": None,
               "raw": "", "body": body, "kept": True, "footer_raw": None, "draft_comment": "", "draft_merge": "",
               "attributed_to": None, "draft_labels": [], "title": "", "idir": idir}
        fill_round(rev, foot)
        hm = re.search(r"\bRuntime:\s*`?(codex|claude-code)\b", body, re.I)
        rev["host"] = hm.group(1).lower() if hm else "unknown"
        rev["at"], rev["at_source"] = None, "unknown"
        if rev["reviewed_at"]:
            rev["at"], rev["at_source"] = rev["reviewed_at"], "reviewed_at"
        else:
            for r in (self.keep_json.get(num) or {}).get("reviews") or []:
                if r.get("head") == rev["head"] and valid_iso_z(r.get("at")):
                    rev["at"], rev["at_source"] = r["at"], r.get("at_source") or "file-mtime"
        rev["head"] = head           # the directory is the address; it wins over the footer
        try:
            rev["files"] = self._keep_files(rd)
        except OSError:
            return None
        return rev

    def kept_rounds(self, num):
        """Every readable published round of item `num`, and the count of
        round directories that could not be read."""
        if num not in self.keep_index:
            return [], 0
        idir, p = self.keep_index[num]
        out, bad = [], 0
        for h in _ls(p):
            hp = os.path.join(p, h)
            if not (HEX40.match(h) or h == "issue") or not os.path.isdir(hp) or os.path.islink(hp):
                continue
            r = self.load_kept_round(num, idir, h)
            if r is None:
                bad += 1
            else:
                out.append(r)
        return out, bad

    def kept_item(self, num):
        """An item this run does not regenerate, as an item the index can
        list: read from its own published status.yaml and state.yaml. Its
        directory is carried through unchanged. None if nothing readable."""
        idir, p = self.keep_index[num]
        revs, bad = self.kept_rounds(num)
        if not revs:
            return None
        revs.sort(key=lambda r: (r["at"] or "", r["head"]))
        kind = "issue" if idir.startswith("issue-") else "pr"
        st = {}
        try:
            with open(os.path.join(p, "status.yaml"), encoding="utf-8") as fh:
                lines = [l for l in fh.read().splitlines() if not l.lstrip().startswith("#")]
            st = RD.parse_footer("\n".join(l if l.startswith("title:") else re.sub(r"\s+#\s.*$", "", l) for l in lines))
        except OSError:
            pass
        g = st.get("github") if isinstance(st.get("github"), dict) else {}
        state = _clean_enum(g.get("state"))
        title = ""
        t = st.get("title")
        if isinstance(t, str) and t.startswith('"'):
            try:
                title = json.loads(t)
            except ValueError:
                title = ""
        if not title:
            title = (self.keep_json.get(num) or {}).get("title") or ""
        gh = None
        if state in ("open", "merged", "closed"):
            at = _clean_enum(g.get("at"))
            gh = {"fetched_at": _clean_enum(st.get("checked_at")), "kind": kind, "state": state,
                  "state_reason": None, "created_at": None,
                  "merged_at": at if state == "merged" else None, "closed_at": at if state == "closed" else None,
                  "merged_by": _clean_enum(g.get("by")), "merge_commit": _clean_enum(g.get("merge_commit")),
                  "title": title, "author": _clean_enum(g.get("author")),
                  "url": None, "head": None, "labels": [], "comments": [], "reviews": [], "merge_message": None}
        labels = st.get("labels") if isinstance(st.get("labels"), list) else None
        disc = st.get("discrepancies") if isinstance(st.get("discrepancies"), list) else []
        acts = [r["at"] for r in revs if r["at"]]
        if gh:
            acts += [x for x in (gh.get("merged_at"), gh.get("closed_at")) if x]
        return {"num": num, "kind": kind, "title": title, "gh": gh, "reviews": revs, "discrepancies": disc,
                "labels": [json.loads(x) if str(x).startswith('"') else str(x) for x in labels] if labels is not None else None,
                "decision_log": None, "self_review": False, "agent_comments": [], "kept_through": True,
                "unreadable_rounds": bad, "last_activity": max(acts) if acts else "", "first_review": acts[0] if acts else "",
                "paths": {"page": idir + "/index.html", "status": idir + "/status.yaml",
                          "heads": {r["head"]: {"deck": "%s/%s/deck.html" % (idir, r["head"]),
                                                "receipt": "%s/%s/receipt.md" % (idir, r["head"]),
                                                "state": "%s/%s/state.yaml" % (idir, r["head"])} for r in revs}}}

    def carry_through(self, num):
        """Copy a published item's directory into the new tree unchanged, at
        the same relative paths. The final scan reads these bytes like
        everything else."""
        idir, p = self.keep_index[num]
        for dp, dns, fns in os.walk(p, followlinks=False):
            dns[:] = [d for d in dns if not os.path.islink(os.path.join(dp, d))]
            for fn in fns:
                fp = os.path.join(dp, fn)
                if os.path.islink(fp) or not os.path.isfile(fp):
                    continue
                try:
                    with open(fp, "rb") as fh:
                        self.files[idir + "/" + os.path.relpath(fp, p).replace(os.sep, "/")] = fh.read()
                except OSError as exc:
                    raise RunError("cannot read a published file under %s (%s); nothing was generated" % (idir, type(exc).__name__), 1)

    # -- item assembly -----------------------------------------------------
    def assemble(self, entries):
        by = {}
        for e in entries:
            rev = parse_review(e)
            key = (rev["num"], rev.get("head") or e["dir"])
            if rev.get("unreadable"):
                key = key + ("unreadable", e["path"])      # never merged away by a readable twin
            by.setdefault(rev["num"], {})
            prev = by[rev["num"]].get(key)
            if prev is None or rev["mtime"] > prev["mtime"]:
                by[rev["num"]][key] = rev
        items = []
        for num in sorted(by):
            revs = sorted(by[num].values(), key=lambda r: (r["at"], r["mtime"]))
            kind = "issue" if any(r.get("kind") == "issue" for r in revs) else "pr"
            items.append({"num": num, "kind": kind, "reviews": revs})
        return items

    def add_kept_rounds(self, item):
        """Add the already-published rounds the local stores do not hold, so
        the page lists every round. Returns the number of unreadable round
        directories (carried through untouched, not described)."""
        if not self.keep_index:
            return 0
        have = {r["head"] for r in item["reviews"]}
        revs, bad = self.kept_rounds(item["num"])
        for r in revs:
            if r["head"] not in have:
                item["reviews"].append(r)
        item["reviews"].sort(key=lambda r: (r["at"] or "", r.get("mtime") or 0, r["head"]))
        return bad

    def attach_gh(self, item):
        a = self.args
        gh = None
        if a.status_from == "gh":
            gh = fetch_github(item["num"], item["kind"], self.repo, a.gh_cache, a.gh_max_age_hours)
        item["gh"] = gh
        if gh and gh.get("kind"):
            item["kind"] = gh["kind"]
        revs = item["reviews"]
        newest = revs[-1]
        oi = self.open_items.get(item["num"]) or {}
        item["title"] = (gh or {}).get("title") or oi.get("title") or newest.get("title") or ""
        # labels: GitHub's own record when read, plus the open list's
        labs = None
        if gh is not None and isinstance(gh.get("labels"), list):
            labs = list(gh["labels"])
        if oi.get("labels") is not None:
            labs = sorted(set(labs or []) | set(oi["labels"]))
        if item["num"] in self.test_labels:
            labs = sorted(set(labs or []) | set(self.test_labels[item["num"]]))
        item["labels"] = labs
        item["title"] = sanitize_text(item["title"], "", set())

    def label_signals(self, item):
        if item["labels"] is None:
            # labels were not read, for any reason (gh failed, `--status-from none`,
            # no open-items entry): fail closed
            return ["labels-unread"]
        return ["security-label"] if any(str(l).lower() == "security" for l in item["labels"]) else []

    def enrich(self, item):
        gh = item["gh"]
        revs = item["reviews"]
        newest = revs[-1]
        st = (gh or {}).get("state")
        out = (newest.get("outcome") or "").lower()
        d = []
        if gh:
            # PB-09: nothing here reads a maintainer decision; the discrepancies
            # are between the agent's advice and what GitHub shows.
            if item["kind"] == "pr" and st == "merged" and out and not out.startswith("merge"):
                d.append("merged-not-recommended")
            if item["kind"] == "pr" and st == "closed" and out == "merge":
                d.append("closed-merge-recommended")
            if item["kind"] == "pr" and st == "open" and out == "merge":
                d.append("open-merge-recommended")
        if gh and item["kind"] == "pr" and gh.get("head") and gh["head"] != newest.get("head"):
            d.append("head-moved")
        item["discrepancies"] = d
        attributed = newest.get("attributed_to") or next((r.get("attributed_to") for r in revs[::-1] if r.get("attributed_to")), None)
        item["self_review"] = bool(gh and gh.get("author") and attributed and gh["author"].lower() == attributed.lower())
        # drafts vs GitHub
        posted = []
        if gh:
            posted = [c for c in gh["comments"] + gh["reviews"] if "lq-maintainer-agent" in (c.get("body") or "")]
        item["agent_comments"] = []
        matched = {}
        for c in posted:
            label, idx = None, None
            cands = [r.get("draft_comment") or "" for r in revs]
            label, idx = draft_match(c["body"], cands)
            if label is None and re.search(r"^#{1,3}\s*Triage Receipt", c["body"], re.M):
                label = "the full receipt, posted (the pre-v0.7 format)"
            if label is None:
                label = "unknown — agent-attributed, but it matches no draft in the published records"
            if idx is not None:
                matched.setdefault(idx, label)
            item["agent_comments"].append({"at": c.get("at"), "login": c.get("login"), "url": c.get("url"),
                                           "type": c.get("type"), "label": label,
                                           "head": revs[idx]["head"] if idx is not None else None})
        merge_best = None
        if gh and gh.get("merge_message"):
            drafts = [r.get("draft_merge") or "" for r in revs]
            # the newest draft that matches wins; earlier drafts read "not used"
            for i in range(len(drafts) - 1, -1, -1):
                lab, _ = draft_match(drafts[i], [gh["merge_message"]])
                if lab:
                    merge_best = (i, {"posted as drafted": "used as drafted", "posted with edits": "used with edits"}[lab])
                    break
        for i, r in enumerate(revs):
            if r.get("kept"):
                r["draft_labels"] = []          # a published round's drafts are not re-read
                continue
            labels = []
            if (r.get("draft_comment") or "").strip():
                if not gh:
                    labels.append(("Drafted public comment", "unknown (GitHub not checked)"))
                else:
                    labels.append(("Drafted public comment", matched.get(i, "not posted")))
            if (r.get("draft_merge") or "").strip():
                if not gh:
                    labels.append(("Drafted merge message", "unknown (GitHub not checked)"))
                elif gh.get("merge_message"):
                    if merge_best and merge_best[0] == i:
                        labels.append(("Drafted merge message", merge_best[1]))
                    elif merge_best:
                        labels.append(("Drafted merge message", "not used (a later draft was)"))
                    else:
                        labels.append(("Drafted merge message", "not used"))
                elif st == "merged":
                    labels.append(("Drafted merge message", "unknown (merge commit message not read)"))
                else:
                    labels.append(("Drafted merge message", "not used"))
            r["draft_labels"] = labels
        acts = [r["at"] for r in revs if r.get("at")] + [c["at"] for c in item["agent_comments"] if c.get("at")]
        if gh:
            acts += [x for x in (gh.get("merged_at"), gh.get("closed_at"), gh.get("created_at")) if x]
        item["last_activity"] = max(acts) if acts else ""
        item["first_review"] = next((r["at"] for r in revs if r.get("at")), "")
        item["decision_log"] = self.decision_rows(item)
        item["kept_through"] = False

    def item_state(self, item):
        """open | merged | closed | unknown, for grouping. For an item carried
        through unchanged: what it published, unless the open list now shows
        it gone. Otherwise GitHub's own record wins; else the open list."""
        st = (item.get("gh") or {}).get("state")
        if item.get("kept_through") and self.open_known:
            if item["num"] in self.open_items:
                return "open"
            return "unknown" if st in (None, "open") else st
        if st:
            return st
        return "open" if item["num"] in self.open_items else "unknown"

    def selected(self, item):
        sel = self.args.select
        if self.args.since and day(item["last_activity"]) < self.args.since:
            return False, "older than --since %s" % self.args.since
        if sel == "all":
            return True, ""
        st = (item["gh"] or {}).get("state")
        if st is None:
            return False, "not selected (--select %s, GitHub state unknown offline)" % sel
        if st != sel:
            return False, "not selected (GitHub: %s)" % st
        return True, ""

    # -- per-item output ---------------------------------------------------
    def item_dir(self, item):
        return "%s-%d" % (item["kind"], item["num"])

    def build_item(self, item):
        idir = self.item_dir(item)
        gh = item["gh"]
        extra_logins = []
        if gh:
            extra_logins = [gh.get("author"), gh.get("merged_by")] + [c.get("login") for c in gh["comments"] + gh["reviews"]]
        paths = {"page": idir + "/index.html", "status": idir + "/status.yaml", "heads": {}}
        for rev in item["reviews"]:
            hdir = "%s/%s" % (idir, rev["head"])
            paths["heads"][rev["head"]] = {"deck": hdir + "/deck.html", "receipt": hdir + "/receipt.md", "state": hdir + "/state.yaml"}
            if rev.get("kept"):
                # an already-published round the local stores do not hold: carried
                # through unchanged (PB-18), never rewritten (PB-05)
                for rel, data in rev["files"].items():
                    self.files[hdir + "/" + rel.replace(os.sep, "/")] = data
                continue
            logins = known_logins(rev["raw"], extra_logins)
            body, ndrop = drop_maintainer_blocks(rev["body"])
            item["contrib_dropped"] = item.get("contrib_dropped", 0) + ndrop
            body = sanitize_text(body, rev["repo_dir"], logins)
            body = self.label_drafts(body, rev)
            foot, changes = sanitize_footer(rev["footer_raw"])
            foot = sanitize_text(foot, rev["repo_dir"], logins)
            rev["footer_changes"] = changes
            hmd = self.header_md(item, rev, "../../")
            nav = "[Flow page for this %s](../index.html) · [All reviews](../../index.html) · [About](../../about.html) · [For agents](../../for-agents.html)" % ("issue" if item["kind"] == "issue" else "PR")
            receipt_md = ("> " + hmd.replace("\n", "\n> ") + "\n>\n> " + nav + "\n>\n> *" + self.footer_line() + "*\n\n"
                          + body)
            self.files[hdir + "/receipt.md"] = receipt_md
            self.files[hdir + "/state.yaml"] = (
                "# lq-maintainer-agent:receipt footer, verbatim from the record, less the decision and rulings blocks, which are never published%s\n" % (
                    " (" + "; ".join(changes) + ")" if changes else "") + foot.strip("\n") + "\n")
            header_html = ('<div class="public-header"><p class="ph-nav"><a href="../index.html">← Flow page for this %s</a> · '
                           '<a href="../../index.html">All reviews</a> · <a href="../../about.html">About</a> · '
                           '<a href="../../for-agents.html">For agents</a></p><section class="card ph">%s'
                           '<p class="ph-gen">%s</p></section></div>') % (
                "issue" if item["kind"] == "issue" else "PR", md_to_html(hmd), html.escape(self.footer_line()))
            # A v3 record keeps its v3 marker, so its deck keeps the since-last-review
            # card and the inconsistencies panel. v1 and v2 render as v2, as before.
            marker = "v3" if re.search(r"<!--\s*lq-maintainer-agent:receipt:v3\s*\n", rev["raw"]) else "v2"
            deck, err = self.render_deck(body + "\n<!-- lq-maintainer-agent:receipt:" + marker + "\n" + foot.strip("\n") + "\n-->\n", header_html)
            if deck is None:
                return "refuse", "the deck could not be re-rendered from the sanitized receipt (head %s): %s" % (short(rev["head"]), err)
            self.files[hdir + "/deck.html"] = deck
        item["paths"] = paths
        self.files[idir + "/status.yaml"] = self.status_yaml(item)
        self.files[idir + "/index.html"] = self.item_page(item)
        return "ok", ""

    def label_drafts(self, body, rev):
        labels = dict(rev.get("draft_labels") or [])

        def ins(m, key):
            lab = labels.get(key)
            if not lab:
                return m.group(0)
            return m.group(0) + "\n> **Draft status on GitHub: %s.** A draft is text prepared for a maintainer; only what GitHub shows was said.\n" % lab
        body = re.sub(r"^###\s+Drafted public comment[^\n]*\n", lambda m: ins(m, "Drafted public comment"), body, count=1, flags=re.M)
        body = re.sub(r"^###\s+Drafted merge message[^\n]*\n", lambda m: ins(m, "Drafted merge message"), body, count=1, flags=re.M)
        return body

    def render_deck(self, receipt, header_html):
        with tempfile.NamedTemporaryFile("w", suffix=".html", delete=False, encoding="utf-8") as fh:
            fh.write(header_html)
            hp = fh.name
        try:
            env = dict(os.environ, CLAUDE_PLUGIN_ROOT=ROOT)
            p = subprocess.run(["python3", RENDER_DECK, "--public-header", hp], input=receipt,
                               capture_output=True, text=True, env=env, timeout=120)
        finally:
            os.unlink(hp)
        if p.returncode != 0:
            return None, (p.stderr.strip().splitlines() or ["exit %d" % p.returncode])[-1][:160]
        return p.stdout, ""

    def status_yaml(self, item):
        gh = item["gh"] or {}
        newest = item["reviews"][-1]
        st = self.item_state(item)
        at = gh.get("merged_at") if st == "merged" else (gh.get("closed_at") if st == "closed" else gh.get("created_at"))
        method = "n-a"
        labels = item.get("labels")
        lines = [
            "# What GitHub showed when this site was generated (R4). If this and a record disagree, GitHub is right.",
            "# Decisions are read from GitHub and the committee's record; this file never carries a maintainer's words to the agent.",
            "checked_at: %s" % (gh.get("fetched_at") or "null"),
            "title: %s" % json.dumps(RD.sanitize(item["title"])[0] if item.get("title") else "", ensure_ascii=False),
            "github:",
            "  state: %s            # open | merged | closed | unknown" % st,
            "  at: %s" % (at or "null"),
            "  by: %s" % (gh.get("merged_by") or "null"),
            "  merge_commit: %s" % (gh.get("merge_commit") or "null"),
            "  method: %s" % method,
            "  author: %s" % (gh.get("author") or "null"),
            "labels: %s" % ("unknown" if labels is None else "[" + ", ".join(
                json.dumps(sanitize_text(str(l), "", set()), ensure_ascii=False) for l in labels) + "]"),
            "recommendation:",
            "  outcome: %s" % (newest.get("outcome") or "null"),
            "  at_head: %s" % newest["head"],
            "rounds:",
        ]
        for r in item["reviews"]:
            lines.append("  - {head: %s, at: %s, at_source: %s}" % (r["head"], r.get("at") or "null", r.get("at_source") or "unknown"))
        lines += [
            "head_moved_since_review: %s" % ("true" if "head-moved" in item["discrepancies"] else ("false" if gh else "unknown")),
            "discrepancies: [%s]" % ", ".join(item["discrepancies"]),
        ]
        rows = item.get("decision_log")
        if rows is None:
            lines.append("decision_log: not-read")
        elif not rows:
            lines.append("decision_log: []")
        else:
            lines.append("decision_log:")
            for d in rows:
                lines.append("  - {row: %s, date: %s, minutes: %s, adrs: %s}" % (
                    d["row"], d["date"] or "null", d["minutes"] or "null",
                    "+".join(a["number"] for a in d["adrs"]) or "none"))
        lines.append("drafts:")
        any_d = False
        for r in item["reviews"]:
            for k, v in r.get("draft_labels") or []:
                any_d = True
                lines.append("  - {head: %s, draft: %s, status: %s}" % (
                    r["head"], "public-comment" if "comment" in k else "merge-message",
                    {"posted as drafted": "posted-as-drafted", "posted with edits": "posted-with-edits",
                     "used as drafted": "posted-as-drafted", "used with edits": "posted-with-edits",
                     "not posted": "not-posted", "not used": "not-posted",
                     "not used (a later draft was)": "not-posted"}.get(v, "unknown")))
        if not any_d:
            lines[-1] = "drafts: []"
        return "\n".join(lines) + "\n"

    # -- the item page: Observed, Agent's advice, Decided (PB-17) -----------
    def observed_html(self, item):
        gh = item["gh"]
        newest = item["reviews"][-1]
        n = len(item["reviews"])
        cards = []
        for i, r in enumerate(item["reviews"]):
            is_new = r is newest
            if item["kind"] != "pr":
                head_now = "not applicable (an issue has no head)"
            elif not gh or not gh.get("head"):
                head_now = "not checked (GitHub was not read on this run)"
            elif gh["head"] == r["head"]:
                head_now = "<code>%s</code> — the head this round reviewed; not stale" % short(gh["head"])
            else:
                head_now = "<code>%s</code> — the head has moved since this round; %s" % (
                    short(gh["head"]), "this review is stale" if is_new else "this round is of an earlier head")
            dl = [("Head reviewed" if item["kind"] == "pr" else "Read against", "<code>%s</code>" % short(r["head"] if item["kind"] == "pr" else r["canon_sha"])),
                  ("Head now", head_now),
                  ("When", html.escape(when_words(r))),
                  ("Method", html.escape(method_words(r))),
                  ("Agent", "lq-maintainer-agent v%s, running under %s" % (html.escape(r["agent_version"]), HOST_WORD.get(r["host"], "not recorded"))),
                  ("Model", "<code>%s</code>" % html.escape(r["model"]))]
            anchor = "review-%s" % short(r["head"])
            note = ""
            if gh and (gh.get("merged_at") or gh.get("closed_at")) and r.get("at") and r["at"] > (gh.get("merged_at") or gh.get("closed_at")):
                note = '<p class="note">This record was last written after the %s closed on GitHub (a closing update).</p>' % ("issue" if item["kind"] == "issue" else "PR")
            title = "Agent review %d of %d%s" % (i + 1, n, " · newest" if is_new else "")
            cards.append('<li class="ev k-review" id="%s"><div class="when">%s</div><div class="card"><dl>%s</dl>%s'
                         '<p class="note"><a href="#%s">link to this review</a></p></div></li>' % (
                             anchor, html.escape(title), "".join("<dt>%s</dt><dd>%s</dd>" % (k, v) for k, v in dl), note, anchor))
        return ('<h2 id="observed">Observed</h2><p class="meta">Written by the publish script from the record\'s own fields and from GitHub. '
                'Rounds are listed oldest first; a published round is never rewritten.</p><ol class="timeline">%s</ol>') % "".join(cards)

    def advice_html(self, item):
        newest = item["reviews"][-1]
        n = len(item["reviews"])
        cards = []
        for i, r in enumerate(item["reviews"]):
            f = r["findings"]
            hd = "%s/" % r["head"]
            dl = [("Recommendation", html.escape(outcome_words(r)) + (" (<code>%s</code>)" % html.escape(r["outcome"]) if r.get("outcome") else "")),
                  ("Findings", "%d blocking · %d major · %d minor" % (f["blocking"], f["major"], f["minor"])),
                  ("Lane", html.escape(r["lane"]) + (" — a security-sensitive path was touched, so a human reviewer was required; routing, not a finding" if r["lane"] == "escalate" else "")),
                  ("Tier", html.escape(r["tier"]) if r.get("tier") else "not recorded")]
            if r.get("review_status"):
                dl.append(("The agent's own status", html.escape(r["review_status"])))
            for k, v in r.get("draft_labels") or []:
                dl.append((k, html.escape(v)))
            ics = r.get("inconsistencies") or []
            if ics:
                li = []
                for ic in ics:
                    li.append("<li><strong>%s</strong> · <code>%s</code>, heading <code>%s</code>%s%s · %s%s</li>" % (
                        html.escape(ic["id"]), html.escape(ic["document"]), html.escape(ic["anchor"]),
                        (", status %s" % html.escape(ic["doc_status"])) if ic.get("doc_status") else "",
                        (" at canon <code>%s</code>" % short(ic["canon_commit"])) if ic.get("canon_commit") else "",
                        html.escape(ic["state"]) if ic.get("state") else "state not recorded",
                        (" · first seen at head <code>%s</code>" % short(ic["first_head"])) if ic.get("first_head") else ""))
                dl.append(("Inconsistent with a stated position", '<ul>%s</ul><span class="note">Cited, not judged: where this change differs from accepted text. Whether it matters is for the maintainers.</span>' % "".join(li)))
            links = ('<a href="%sdeck.html">Read the deck</a> · <a href="%sreceipt.md">receipt.md</a> · <a href="%sstate.yaml">state.yaml</a>') % (hd, hd, hd)
            title = "Advice from review %d of %d%s" % (i + 1, n, " · newest" if r is newest else "")
            cards.append('<li class="ev k-review"><div class="when">%s</div><div class="card"><dl>%s</dl><p class="note">%s</p></div></li>' % (
                html.escape(title), "".join("<dt>%s</dt><dd>%s</dd>" % (k, v) for k, v in dl), links))
        return ('<h2 id="advice">Agent\'s advice</h2><p class="meta">Everything in this section is the agent\'s advice to the maintainers. '
                'It is not a decision, and it does not change when someone disagrees with it: a later round is added beside it.</p>'
                '<ol class="timeline">%s</ol>') % "".join(cards)

    def decided_html(self, item):
        gh = item["gh"]
        kl = "Issue" if item["kind"] == "issue" else "PR"
        if gh is None:
            state_line = "not checked — this build ran offline" if self.item_state(item) == "unknown" else "open (from the open-items list); GitHub's own record was not read"
        else:
            state_line = github_words(gh, item["kind"]).replace("`", "")
        dl = [("GitHub state", html.escape(state_line))]
        rv = {}
        for c in (gh or {}).get("reviews") or []:
            k = str(c.get("state") or "").upper()
            k = k if k in ("APPROVED", "CHANGES_REQUESTED", "COMMENTED", "DISMISSED", "PENDING") else "OTHER"
            rv[k] = rv.get(k, 0) + 1
        if gh is not None:
            dl.append(("Reviews on GitHub", html.escape(", ".join("%d %s" % (v, k.lower().replace("_", " ")) for k, v in sorted(rv.items())) or "none")))
        labels = item.get("labels")
        dl.append(("Labels", "not read" if labels is None else (" ".join("<code>%s</code>" % html.escape(sanitize_text(str(l), "", set()))
                                                                          for l in labels) or "none")))
        if gh and gh.get("state") == "merged":
            dl.append(("Merge", html.escape("merged %s by @%s%s" % (day(gh.get("merged_at")), gh.get("merged_by") or "unknown",
                                                                  (", merge commit " + short(gh["merge_commit"])) if gh.get("merge_commit") else ""))))
        rows = item.get("decision_log")
        if rows is None:
            dl.append(("Committee record", "not read on this run"))
        elif not rows:
            dl.append(("Committee record", "no decision-log row names this %s" % kl))
        else:
            for d in rows:
                bits = ["decision-log row %s, %s" % (d["row"], d["date"] or "no date")]
                if d["provisional"]:
                    bits.append("provisional")
                if d["minutes_only"]:
                    bits.append("recorded only in the minutes")
                txt = html.escape("; ".join(bits))
                if d["minutes"]:
                    txt += ' · <a href="%s">minutes</a>' % html.escape(d["minutes"], quote=True)
                if d.get("decision"):
                    txt += "<br>%s" % html.escape(RD.sanitize(sanitize_text(d["decision"][:300], "", set()))[0])
                for a in d["adrs"]:
                    ttl = RD.sanitize(sanitize_text(a["title"], "", set()))[0] if a.get("title") else ""
                    txt += "<br>ADR %s%s, status %s%s" % (
                        html.escape(a["number"]), (" — " + html.escape(ttl)) if ttl else "", html.escape(a["status"]),
                        (' · <a href="%s">the ADR</a>' % html.escape(a["link"], quote=True)) if a.get("link") else "")
                dl.append(("Committee record", txt))
        # what happened on GitHub, oldest first
        evs = []
        if gh and gh.get("created_at"):
            evs.append((gh["created_at"], 0, "k-open", "Opened on GitHub · %s" % day(gh["created_at"]),
                        "Opened by @%s — “%s”" % (html.escape(gh.get("author") or "unknown"), RD.sanitize(item["title"])[0])))
        for c in item["agent_comments"]:
            where = ('<a href="%s">%s</a>' % (html.escape(c["url"], quote=True), "comment") if c.get("url") and c["url"].startswith("https://github.com/")
                     else ("review" if c.get("type") == "review" else "comment"))
            evs.append((c.get("at") or "", 4, "k-comment", "Agent-attributed %s on GitHub · %s" % ("review" if c.get("type") == "review" else "comment", day(c.get("at"))),
                        "Posted by @%s — %s%s. (%s)" % (html.escape(c.get("login") or "unknown"), html.escape(c["label"]),
                                                       (" (draft from the review of head <code>%s</code>)" % short(c["head"])) if c.get("head") else "", where)))
        if gh and gh.get("state") == "merged":
            evs.append((gh["merged_at"], 5, "k-merged", "Merged on GitHub · %s" % day(gh["merged_at"]),
                        "Merged by @%s%s." % (html.escape(gh.get("merged_by") or "unknown"),
                                             (", merge commit <code>%s</code>" % short(gh["merge_commit"])) if gh.get("merge_commit") else "")))
        elif gh and gh.get("state") == "closed":
            evs.append((gh.get("closed_at") or "", 5, "k-closed", "Closed on GitHub · %s" % day(gh.get("closed_at")),
                        "Closed%s." % (" as " + html.escape(gh["state_reason"].replace("_", " ")) if gh.get("state_reason") else " without merging" if item["kind"] == "pr" else "")))
        elif gh:
            evs.append((self.now, 6, "k-open", "Still open on GitHub · checked %s" % day(gh["fetched_at"]), "No merge or close yet."))
        else:
            evs.append((self.now, 6, "k-open", "GitHub state not checked", "This site was generated offline; see the item on GitHub."))
        evs.sort(key=lambda e: (e[0], e[1]))
        tl = "".join('<li class="ev %s"><div class="when">%s</div><div class="what">%s</div></li>' % (e[2], html.escape(e[3]), e[4]) for e in evs)
        return ('<h2 id="decided">Decided</h2><p class="meta">Read from GitHub at each refresh, and from the committee\'s record when one was given. '
                'Nobody types anything into this section; if it is missing, nothing was found.</p>'
                '<div class="card"><dl>%s</dl></div><h3>What happened on GitHub</h3><ol class="timeline">%s</ol>') % (
            "".join("<dt>%s</dt><dd>%s</dd>" % (k, v) for k, v in dl), tl)

    def item_page(self, item):
        rel = "../"
        gh = item["gh"]
        newest = item["reviews"][-1]
        kl = "Issue" if item["kind"] == "issue" else "PR"
        hmd = self.header_md(item, newest, rel)
        url = (gh or {}).get("url") or ""
        gh_ok = url.startswith("https://github.com/")
        nh = "%s/" % newest["head"]
        # PB-15: the reader arrives from the link on the PR or issue, so the
        # page stands alone — the item on GitHub and the newest deck lead the
        # nav, and a "start here" line names them again under the title.
        lead = (('<a href="%s">This %s on GitHub</a> · ' % (html.escape(url, quote=True), kl)) if gh_ok else "") + \
               '<a href="%sdeck.html">Newest deck</a> · ' % nh
        start = ('<p class="start"><b>Start here.</b> The newest review (%s, %s <code>%s</code>): '
                 '<a href="%sdeck.html">read its deck</a> · <a href="%sreceipt.md">receipt.md</a> · <a href="%sstate.yaml">state.yaml</a>. '
                 '%s This page is the record of what the agent did, oldest first, in three sections: what was observed, what the agent advised, '
                 'and what was decided (read from GitHub). It is not where the decision was made.</p>') % (
            day(newest["at"]) or "time not recorded", "head" if item["kind"] == "pr" else "canon", short(newest["head"] if item["kind"] == "pr" else newest["canon_sha"]),
            nh, nh, nh,
            ('The review itself was posted on <a href="%s">the %s on GitHub</a>, where a maintainer answers.' % (html.escape(url, quote=True), kl))
            if gh_ok else "The review itself was posted on the %s on GitHub, where a maintainer answers." % kl)
        body = ('<section class="card ph">%s</section>'
                '<h1>%s #%d — %s</h1>'
                '<p class="meta">%s · GitHub: %s · %d review%s · <a href="status.yaml">status.yaml</a>%s</p>%s%s%s%s') % (
            md_to_html(hmd), kl, item["num"], RD.sanitize(item["title"])[0],
            "Issue" if item["kind"] == "issue" else "Pull request",
            html.escape((github_words(gh, item["kind"]) if gh else ("open" if self.item_state(item) == "open" else "not checked")).replace("`", "")),
            len(item["reviews"]), "" if len(item["reviews"]) == 1 else "s",
            (' · <a href="%s">on GitHub</a>' % html.escape(url, quote=True)) if gh_ok else "", start,
            self.observed_html(item), self.advice_html(item), self.decided_html(item))
        return page("%s #%d on %s — agent review record" % (kl, item["num"], self.repo), body, rel, self.footer_line(), lead)

    # -- site-level pages --------------------------------------------------
    def neutral_entry(self, e):
        """The one line an open item with no published record gets (PB-16).
        It says nothing about why; it carries only the number and the title,
        so a held item cannot be told from an unreviewed one."""
        kl = "Issue" if e["kind"] == "issue" else "PR"
        url = "https://github.com/%s/%s/%d" % (self.repo, "issues" if e["kind"] == "issue" else "pull", e["number"])
        return ('<li><div class="t"><a href="%s">%s #%d</a> — %s</div><div class="s">No published record</div></li>' % (
            html.escape(url, quote=True), kl, e["number"], html.escape(RD.sanitize(sanitize_text(e["title"], "", set()))[0])))

    def index_pages(self, items, neutral):
        groups = [("open", "Open"), ("merged", "Merged"), ("closed", "Closed"), ("unknown", "GitHub state not checked")]
        secs = []
        for key, label in groups:
            its = [i for i in items if self.item_state(i) == key]
            neu = sorted(neutral, key=lambda e: -e["number"]) if key == "open" else []
            if not its and not neu:
                continue
            lis = []
            for it in sorted(its, key=lambda i: i["last_activity"], reverse=True):
                newest = it["reviews"][-1]
                kl = "Issue" if it["kind"] == "issue" else "PR"
                o = newest.get("outcome") or ""
                ocls = "ok" if o == "merge" or o == "proceed" else ("bad" if o == "security-escalate" else "warn")
                lis.append('<li><div class="t"><a href="%s/index.html">%s #%d</a> — %s</div><div class="s">'
                           '<span class="chip %s">Agent: %s</span>'
                           '<span class="chip">GitHub: %s</span><span class="chip">%d review%s</span>'
                           '<span class="chip">reviewed %s → last activity %s</span></div></li>' % (
                    self.item_dir(it), kl, it["num"], RD.sanitize(it["title"])[0], ocls, html.escape(outcome_words(newest)),
                    html.escape(github_words(it["gh"], it["kind"]).replace("`", "") if it["gh"] else ("open" if key == "open" else "not checked")),
                    len(it["reviews"]), "" if len(it["reviews"]) == 1 else "s",
                    day(it["first_review"]) or "time not recorded", day(it["last_activity"]) or "n/a"))
            lis += [self.neutral_entry(e) for e in neu]
            secs.append((key, label, len(its) + len(neu), '<ul class="items">%s</ul>' % "".join(lis)))
        legend = ('<p class="legend">Each line is one pull request or issue. <b>Agent</b> is what its newest review recommended; '
                  '<b>GitHub</b> is what GitHub showed when this site was generated, and it is right when the two disagree. '
                  'An open item with no published record shows one line that says so, and does not say why. '
                  'A human maintainer decides, every time.</p>'
                  '<p class="legend">This page is the overview and the history. Each item\'s own page is the entrypoint: '
                  'the link on the pull request or issue on GitHub leads straight to it, at <code>pr-&lt;number&gt;/</code> '
                  'or <code>issue-&lt;number&gt;/</code>.</p>')
        toc = " · ".join('<a href="index-%s.html">%s (%d)</a>' % (k, l, n) for k, l, n, _ in secs)
        intro = ('<h1>Reviews by lq-maintainer-agent on %s</h1>%s<p class="meta">%d item%s with a published record · %d open with none · %s</p>' % (
            html.escape(self.repo), legend, len(items), "" if len(items) == 1 else "s", len(neutral), toc))
        body = intro + "".join('<h2 id="%s">%s (%d)</h2>%s' % (k, l, n, h) for k, l, n, h in secs)
        self.files["index.html"] = page("Agent reviews — %s" % self.repo, body, "", self.footer_line())
        for k, l, n, h in secs:
            self.files["index-%s.html" % k] = page("%s — agent reviews" % l, '<h1>%s (%d)</h1>%s<p class="meta"><a href="index.html">All items</a></p>%s' % (l, n, legend, h), "", self.footer_line())

    def index_json(self, items, neutral):
        out = []
        for it in sorted(items, key=lambda i: i["last_activity"], reverse=True):
            gh = it["gh"] or {}
            newest = it["reviews"][-1]
            st = self.item_state(it)
            rows = it.get("decision_log")
            out.append({
                "number": it["num"], "kind": it["kind"], "title": it["title"],
                "url": gh.get("url") or "https://github.com/%s/%s/%d" % (self.repo, "issues" if it["kind"] == "issue" else "pull", it["num"]),
                "newest_head": newest["head"], "newest_outcome": newest.get("outcome"),
                "github": {"state": st, "at": gh.get("merged_at") if st == "merged" else gh.get("closed_at"),
                           "by": gh.get("merged_by"), "merge_commit": gh.get("merge_commit"), "checked_at": gh.get("fetched_at")},
                "labels": it.get("labels"),
                "decision_log": None if rows is None else [{"row": d["row"], "date": d["date"], "minutes": d["minutes"],
                                                            "adrs": [a["number"] for a in d["adrs"]]} for d in rows],
                "discrepancies": it["discrepancies"],
                "reviews": [{"head": r["head"], "at": r.get("at"), "at_source": r.get("at_source") or "unknown",
                             "agent_version": r["agent_version"], "host": r["host"], "model": r["model"], "lane": r["lane"],
                             "tier": r.get("tier"), "outcome": r.get("outcome"), "findings": r["findings"],
                             "method": r.get("method"), "review_status": r.get("review_status"),
                             "inconsistencies": r.get("inconsistencies") or []} for r in it["reviews"]],
                "paths": it["paths"],
            })
        return json.dumps({"generated_at": self.now, "generator": GENERATOR, "repo": self.repo,
                           "agent_versions": self.versions, "item_count": len(out), "items": out,
                           "open_without_record": [{"number": e["number"], "kind": e["kind"]} for e in sorted(neutral, key=lambda e: e["number"])]},
                          indent=1) + "\n"

    def static_pages(self):
        vals = {"repo": self.repo, "site_repo": "LegalQuants/lq-ai-community", "agent_repo_url": self.agent_repo,
                "governance_url": "https://github.com/%s/blob/main/GOVERNANCE.md" % self.repo,
                "for_agents_url": "for-agents.html",
                "injection_posture_url": "%s/blob/v%s/rules/injection-posture.md" % (self.agent_repo, self.current)}
        about = fill(self.ph["long"], vals)
        self.files["about.html"] = page("About this site", '<div class="prose">%s</div>' % md_to_html(about), "", self.footer_line())
        fa = fill(self.fa["page"], vals)
        self.files["FOR-AGENTS.md"] = fa + "\n\n*" + self.footer_line() + "*\n"
        self.files["for-agents.html"] = page("For agents", '<div class="prose">%s</div>' % md_to_html(fa), "", self.footer_line())
        self.files[".nojekyll"] = ""
        # PB-15 (iv): GitHub Pages serves 404.html for any missing path, at
        # any depth, so its links are anchored at the site path, and it
        # carries no script — it cannot know which item was asked for, and
        # says so.
        sp = self.site_path
        nf = ('<h1>No published record at this address</h1>'
              '<p class="meta">%s · one page per pull request or issue, at <code>pr-&lt;number&gt;/</code> or <code>issue-&lt;number&gt;/</code></p>'
              '<div class="prose">'
              '<p>If you followed the link from a pull request or issue, the record is not here yet, or not here at all. '
              'That can mean any of four things, and this page cannot tell you which: the site has not been refreshed since '
              'the review was posted (it refreshes on a maintainer\'s schedule, not when a review happens); the item is not in '
              'the selection the maintainers currently publish; the item is held until a human rules on it; or the record was '
              'refused under the publishing rules and will not appear here.</p>'
              '<p>The review itself is on the pull request or issue on GitHub, where a maintainer answers. Nothing on this site '
              'is a decision: <b>a human maintainer decides whether and how a change merges</b>, and GitHub shows what was decided.</p>'
              '<p><a href="%sindex.html">Everything published here</a> · <a href="%sabout.html">About this site</a></p>'
              '</div>') % (html.escape(self.repo), sp, sp)
        self.files["404.html"] = page("Not published here", nf, sp, self.footer_line())
        self.files["README.md"] = ("# Generated site — do not edit\n\nEverything here is generated by %s from lq-maintainer-agent's "
                                   "review records. A refresh adds rounds and never removes a published one. A reader arrives at an item's own page, "
                                   "`pr-<number>/` or `issue-<number>/`, from the link on that pull request or issue; `index.html` is the "
                                   "overview of everything published, and `404.html` answers a link whose page is not here. Machine readers "
                                   "start at `FOR-AGENTS.md` and `index.json`.\n\n*%s*\n" % (GENERATOR, self.footer_line()))


# ===========================================================================
# Plan, run, self-test
# ===========================================================================

class RunError(Exception):
    def __init__(self, msg, code=1):
        Exception.__init__(self, msg)
        self.code = code


def _vkey(v):
    return [int(x) if x.isdigit() else 0 for x in re.split(r"[.-]", v)]


def plan(args):
    caches = ", ".join(args.caches) if args.caches else "<none given>"
    steps = [
        "1. Discover receipts: <cache>/<repo-dir>/<number>/<40-hex|issue>/receipt.md only, in %s (repo %s; repo-dir matched case-insensitively). Read each receipt's text and file time; open nothing else." % (caches, args.repo),
        "2. Parse each receipt's lq-maintainer-agent:receipt:v1/v2/v3 footer with render-deck.sh's parser; key items by GitHub number, reviews by head SHA (canon SHA for issues). A round's time is its `reviewed_at`, else the file's modified time (said so on the page).",
        "3. Gate each item on every round before anything is written: refuse on a missing footer, E-21, vuln-suspect or held (no clearance lifts it); hold on E-08, E-02, E-07, the `security` label on GitHub, or a security-tagged finding; clearance only by a per-item ruling (--clearance / --not-security / --security-fixed / --allow-security; a flag counts as a clearance-file line dated the run's day).",
        ("4. GitHub state: read-only `gh pr view` / `gh issue view` per item and `gh pr list` / `gh issue list` for the open items (and `gh api repos/<repo>/commits/<sha>` for merged PRs), cached in %s for %s h. Under --plan and --dry-run nothing is written, the cache included: an existing cache is read, a missing one is not created." % (args.gh_cache, args.gh_max_age_hours))
        if args.status_from == "gh" else "4. GitHub state: not checked (--status-from none); every item's state is `unknown` unless --open-items names it open, so --select merged|closed selects nothing, and an item whose labels were not read (no --open-items entry) is held as labels-unread until a ruling clears it.",
        "5. Select: --select %s%s." % (args.select, (", --since %s" % args.since) if args.since else ""),
        "6. Sanitize each selected receipt body and footer: the maintainer's `decision` / `rulings` dropped; local paths -> item-relative; Name <email> -> @login or removed; permission-check prose removed; drafts labelled with their GitHub status.",
        "7. Render in memory: item pages (Observed, Agent's advice, Decided), status.yaml, per-head receipt.md / state.yaml / deck.html (render-deck.sh --public-header), index.html + index-<state>.html (every open item; one neutral line for an open item with no published record), index.json, about.html, for-agents.html, 404.html (links anchored at %s), FOR-AGENTS.md, README.md, .nojekyll." % args.site_path,
        ("8. --keep-from %s: item directories this run does not regenerate are carried through unchanged; a regenerated item keeps the published rounds the local stores do not hold. Root files and .git are never carried." % args.keep_from) if args.keep_from else "8. No --keep-from: nothing already published is carried through.",
        "9. Scan every generated file (including carried-through ones) for local paths, emails, meeting links, token-shaped strings, permission-check prose and maintainer-to-agent blocks; any hit refuses the whole run (exit 3) and nothing is written.",
        ("10. --dry-run: print every item's disposition and the scan result; write nothing%s." % ((" to %s" % args.out) if args.out else "")) if args.dry_run else
        ("10. Write the tree to %s (replacing a previous generated tree; refusing a non-empty directory that is not one)." % (args.out or "the output directory the refresh names (site-refresh.sh passes --out); no --out was given, and --plan writes nothing")),
    ]
    print("publish-site plan (nothing has run):")
    for s in steps:
        print("  " + s)
    return 0


def evaluate(args):
    """Everything up to and including the scan; writes nothing. Returns a
    dict, or raises RunError."""
    NO_WRITE[0] = bool(args.plan or args.dry_run)
    site = Site(args)
    if args.test_labels:
        try:
            site.test_labels = load_test_labels(args.test_labels)
        except (OSError, ValueError, TypeError, AttributeError) as exc:
            raise RunError("cannot read --test-labels %s: %s" % (args.test_labels, exc), 1)
    if args.record:
        try:
            site.record = load_record(args.record)
        except ValueError as exc:
            raise RunError(str(exc), 1)
    if args.open_items:
        try:
            site.open_items = load_open_items_file(args.open_items)
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
            raise RunError("cannot read --open-items %s: %s" % (args.open_items, exc), 1)
        site.open_known = True
    elif args.status_from == "gh":
        got = fetch_open_items(args.repo, args.gh_cache, args.gh_max_age_hours)
        if got is None:
            raise RunError("cannot read the open items with read-only gh (needed so the index lists every open item); nothing was generated", 1)
        site.open_items, site.open_known = got, True
    try:
        clear = merge_clearances(parse_clearance_file(args.clearance) if args.clearance else {},
                                 args.not_security, (args.security_fixed or []) + (args.allow_security or []), site.now[:10])
    except ValueError as exc:
        raise RunError(str(exc), 2)
    if args.keep_from:
        try:
            site.load_keep(args.keep_from)
        except ValueError as exc:
            raise RunError(str(exc), 1)
    entries = discover(args.caches, args.repo)
    items = site.assemble(entries)
    published, disp, notes = [], [], []
    tallies = {"published": 0, "refused": 0, "held": 0, "skipped": 0, "dropped_lines": 0}
    refused_by = {"unreadable safety fields": 0, "unreadable receipt": 0}
    held_by = {s: 0 for s in SIGNALS}
    refused_nums, seen = set(), set()
    for it in items:
        try:
            num = it["num"]
            seen.add(num)
            name = "%s-%d" % (it["kind"], num)
            site.add_kept_rounds(it)
            why = next((w for w in (refusal(r) for r in it["reviews"]) if w), "")
            if why:
                tallies["refused"] += 1
                if refusal_kind(why) in refused_by:
                    refused_by[refusal_kind(why)] += 1
                refused_nums.add(num)
                disp.append((name, "refused", why))
                if num in clear:
                    notes.append("clearance %d: not applied, a refusal is never lifted" % num)
                continue
            site.attach_gh(it)
            name = "%s-%d" % (it["kind"], num)
            round_sig = [(day(r["at"]) or "", hold_signals(r)) for r in it["reviews"]]
            sigs = [s for s in SIGNALS if any(s in sg for _, sg in round_sig) or s in site.label_signals(it)]
            if sigs:
                merged = (it["gh"] or {}).get("state") == "merged"
                cleared, note = apply_clearance(round_sig, merged, clear.get(num))
                if note:
                    notes.append("clearance %d: %s" % (num, note))
                if not cleared:
                    tallies["held"] += 1
                    for s in sigs:
                        held_by[s] += 1
                    disp.append((name, "held", "; ".join(SIGNAL_WORDS[s] for s in sigs) +
                                 "; nothing new is written until a maintainer rules (--clearance)"))
                    continue
            elif num in clear:
                notes.append("clearance %d: unused, the item is not held" % num)
            site.enrich(it)
            ok, why = site.selected(it)
            if not ok:
                tallies["skipped"] += 1
                disp.append((name, "skipped", why))
                continue
            published.append(it)
        except Exception as exc:     # no single malformed receipt may crash the run
            tallies["skipped"] += 1
            disp.append(("%s-%d" % (it.get("kind", "pr"), it["num"]), "skipped", "could not process this item (%s); nothing was written for it" % type(exc).__name__))
    if site.test_labels:
        notes.append("--test-labels: labels were supplied from a file (test only), not read from GitHub")
    for num in sorted(set(clear) - seen):
        notes.append("clearance %d: unused, the item is not held" % num)
    site.versions = sorted({r["agent_version"] for it in published for r in it["reviews"]}, key=_vkey)
    final = []
    for it in published:
        name = "%s-%d" % (it["kind"], it["num"])
        try:
            g, why = site.build_item(it)
        except Exception as exc:
            g, why = "refuse", "could not build the page (%s)" % type(exc).__name__
        if g != "ok":
            tallies["refused"] += 1
            disp.append((name, "refused", why))
            for k in [k for k in site.files if k.startswith(name + "/")]:
                del site.files[k]
            continue
        final.append(it)
        tallies["published"] += 1
        if it.get("contrib_dropped"):
            tallies["dropped_lines"] += it["contrib_dropped"]
            notes.append("%s: dropped %d line(s) of contributed text shaped like a maintainer block (inside a code fence or a quote); the rest was published" % (name, it["contrib_dropped"]))
        newest = it["reviews"][-1]
        disp.append((name, "published", "%d review%s; newest head %s, outcome %s; GitHub %s" % (
            len(it["reviews"]), "" if len(it["reviews"]) == 1 else "s", short(newest["head"]),
            newest.get("outcome") or "none", (it["gh"] or {}).get("state") or "unknown")))
    regenerated = {it["num"] for it in final}
    kept_items, kept_n = [], 0
    for num in sorted(site.keep_index):
        if num in regenerated:
            continue
        site.carry_through(num)
        kept_n += 1
        ki = site.kept_item(num)
        if ki is None:
            notes.append("kept %s unchanged but could not read its records for the index" % site.keep_index[num][0])
        else:
            kept_items.append(ki)
        if num in refused_nums:
            notes.append("%s is refused now but already published: carried through unchanged (no recall); removing it is for a person" % site.keep_index[num][0])
    all_items = final + kept_items
    site.versions = sorted({r["agent_version"] for it in all_items for r in it["reviews"]}, key=_vkey)
    have = {it["num"] for it in all_items}
    neutral = [e for n, e in sorted(site.open_items.items()) if n not in have]
    site.static_pages()
    site.index_pages(all_items, neutral)
    site.files["index.json"] = site.index_json(all_items, neutral)
    hits = []
    for path, data in sorted(site.files.items()):
        text = data.decode("utf-8", "replace") if isinstance(data, bytes) else data
        for cls, ex in scan_text(text):
            hits.append((cls, ex, path))
    counts = [
        ("items published", str(len(final))),
        ("rounds published", str(sum(1 for it in final for r in it["reviews"] if not r.get("kept")))),
        ("items held", "%d (%s)" % (tallies["held"], ", ".join("%s %d" % (s, held_by[s]) for s in SIGNALS))),
        ("items refused", str(tallies["refused"])),
        ("items refused unreadable safety fields", str(refused_by["unreadable safety fields"])),
        ("items refused unreadable receipt", str(refused_by["unreadable receipt"])),
        ("contributed lines dropped", str(tallies["dropped_lines"])),
        ("items kept from --keep-from", str(kept_n)),
        ("open items with no published record", str(len(neutral))),
    ]
    return {"site": site, "entries": entries, "items": items, "disp": disp, "notes": notes,
            "tallies": tallies, "hits": hits, "counts": counts}


def print_counts(counts):
    for k, v in counts:
        print("%s: %s" % (k, v))


def run(args):
    if not args.caches or (not args.out and not args.dry_run):
        sys.stderr.write("publish-site: --caches and --out are required (see --plan).\n")
        return 2
    try:
        r = evaluate(args)
    except RunError as exc:
        sys.stderr.write("publish-site: %s\n" % exc)
        return exc.code
    site, disp, notes, tallies, hits = r["site"], r["disp"], r["notes"], r["tallies"], r["hits"]
    for name, d, why in sorted(disp, key=lambda x: (x[0].split("-")[0], int(x[0].split("-")[1]))):
        print("%-11s %-10s %s" % (name, d, why))
    for n in notes:
        print("note        %s" % n)
    by_cls = {}
    for cls, ex, path in hits:
        by_cls[cls] = by_cls.get(cls, 0) + 1
        print("scan-hit    %-17s %-24s in %s" % (cls, ex, path))
    print("summary: %d receipts read over %d items; published %d, refused %d, held %d, skipped %d; files %d; scan hits %d%s" % (
        len(r["entries"]), len(r["items"]), tallies["published"], tallies["refused"], tallies["held"], tallies["skipped"],
        len(site.files), len(hits), (" (" + ", ".join("%s %d" % kv for kv in sorted(by_cls.items())) + ")") if hits else ""))
    if args.counts:
        print_counts(r["counts"])
    if hits:
        print("publish-site: the output scan found %d hit(s); the whole run is refused and nothing was written." % len(hits))
        return 3
    if args.dry_run:
        print("publish-site: dry run; nothing was written.")
        return 0
    out = os.path.abspath(os.path.expanduser(args.out))
    if os.path.isdir(out) and os.listdir(out) and not (os.path.isfile(os.path.join(out, ".nojekyll")) and os.path.isfile(os.path.join(out, "index.json"))):
        sys.stderr.write("publish-site: %s is not empty and is not a generated site; refusing to replace it.\n" % out)
        return 1
    tmp = out + ".tmp-publish-site"
    if os.path.exists(tmp):
        shutil.rmtree(tmp)
    for path, data in site.files.items():
        p = os.path.join(tmp, path)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        if isinstance(data, bytes):
            with open(p, "wb") as fh:
                fh.write(data)
        else:
            with open(p, "w", encoding="utf-8") as fh:
                fh.write(data)
    if os.path.exists(out):
        shutil.rmtree(out)
    os.rename(tmp, out)
    print("publish-site: wrote %d files to %s" % (len(site.files), out))
    return 0


def self_test():
    fails = []

    def check(name, cond):
        if not cond:
            fails.append(name)

    rd = "LegalQuants-lq-ai"
    t = strip_paths("receipt at /Users/houfu/.codex/plugins/data/lq-maintainer-lq-maintainer-agent/LegalQuants-lq-ai/752/" + "a" * 40 + "/receipt.md.", rd)
    check("path: codex receipt -> item-relative", t == "receipt at pr-752/" + "a" * 40 + "/receipt.md.")
    t = strip_paths("at ${CLAUDE_PLUGIN_DATA}/legalquants-lq-ai/663/" + "b" * 40 + "/receipt.md", rd)
    check("path: ${CLAUDE_PLUGIN_DATA}, lowercase repo dir", t == "at pr-663/" + "b" * 40 + "/receipt.md")
    check("path: plugin cache root", strip_paths("root=/Users/x/.codex/plugins/cache/lq/0.7.0 ok", rd) == "root=<plugin install> ok")
    check("path: home dir", strip_paths("see /home/alice/notes.txt", rd) == "see <local path>")
    check("path: tilde dot-dir", strip_paths("in ~/.claude/plugins/data/foo", rd) == "in <agent record store>")
    check("path: '~5 minutes' untouched", strip_paths("~5 minutes", rd) == "~5 minutes")
    check("path: URL untouched", strip_paths("https://github.com/a/b/tree/main/home/x", rd) == "https://github.com/a/b/tree/main/home/x")
    check("path: issue dir", strip_paths("/Users/h/.codex/plugins/data/x/LegalQuants-lq-ai/498/issue/receipt.md", rd) == "issue-498/receipt.md")

    lg = {"houfu"}
    check("email: trailer mapped to login", scrub_emails("Signed-off-by: houfu <houfu@outlook.sg>", lg) == "Signed-off-by: @houfu")
    check("email: unmapped trailer removed whole", scrub_emails("Signed-off-by: SAD LIFE <x.y@gmail.com>", lg) == "Signed-off-by: [identity removed]")
    check("email: identity prose mapped", scrub_emails("git identity houfu <houfu@outlook.sg>; ok", lg) == "git identity @houfu; ok")
    check("email: in backticks", scrub_emails("`Signed-off-by: houfu <houfu@outlook.sg>` on each", lg) == "`Signed-off-by: @houfu` on each")
    check("email: github noreply stays", scrub_emails("Co-authored-by: bot <1+bot@users.noreply.github.com>", lg) == "Co-authored-by: bot <1+bot@users.noreply.github.com>")
    check("email: anthropic noreply stays", "noreply@anthropic.com" in scrub_emails("Co-Authored-By: Claude <noreply@anthropic.com>", lg))
    check("email: bare removed", scrub_emails("mail alice@example.org now", lg) == "mail [email removed] now")
    check("email: version pins untouched", scrub_emails("pkg@1.2.3 and @scope/pkg", lg) == "pkg@1.2.3 and @scope/pkg")
    check("email: capitalized name in prose", scrub_emails("bodies carry Joel Kaufmann <j.k@gmail.com>; DCO pass", lg) == "bodies carry [identity removed]; DCO pass")
    check("email: backticked token", scrub_emails("signed off as `Alexios Kirillov <a.k@gmail.com>`, which", lg) == "signed off as [identity removed], which")
    check("email: quoted token", scrub_emails('names "Alexios Kirillov <a.k@gmail.com>", not', lg) == 'names [identity removed], not')
    check("email: dependabot noreply stays", "dependabot[bot]@users.noreply.github.com" in scrub_emails("Signed-off-by: dependabot[bot] <49699333+dependabot[bot]@users.noreply.github.com>", lg))
    check("email: lowercase login after 'sign-off'", scrub_emails("DCO sign-off houfu <houfu@outlook.sg>; two", lg) == "DCO sign-off @houfu; two")
    check("logins: from record", known_logins("by @houfu; author Hitesh-XS") >= {"houfu", "hitesh-xs"})

    t = scrub_permission_prose("| query | `gh api repos/LegalQuants/lq-ai/collaborators/houfu/permission` | admin | done |\n| read | x | y | done |")
    check("perm: work-log row dropped", t == "| read | x | y | done |")
    t = scrub_permission_prose("Author is a maintainer of record (org member; `admin`, checked via the API on 2026-10-14). The external full checklist (E-07) does not apply.")
    check("perm: parenthetical removed, class kept", t == "Author is a maintainer of record. The external full checklist (E-07) does not apply.")
    t = scrub_permission_prose("- Identity: verified via GitHub API — admin permission on LegalQuants/lq-ai.")
    check("perm: identity bullet -> class word", t == "- Identity: maintainer of record.")
    check("perm: unrelated row untouched", scrub_permission_prose("| Workflow secrets/permissions | pass |") == "| Workflow secrets/permissions | pass |")
    t = scrub_permission_prose("| E-07 | Not fired. Clear: author houfu org membership and repo admin permission verified by parent API GETs; trust itself remains human-only. |")
    check("perm: checklist cell clause dropped", "permission" not in t and "E-07" in t and "human-only" in t)
    t = scrub_permission_prose("| Author class | **external** — org membership 404, repo permission `read`; cross-repository fork. Playbook run. |")
    check("perm: membership lookup dropped, class kept", "404" not in t and "read" not in t and "external" in t and "Playbook run" in t)
    t = scrub_permission_prose("Class (L-07): `houfu`, type `User`, permission `admin`/`write` on the repo — a maintainer of record, not a bot.")
    check("perm: 'permission `admin`' dropped", "admin" not in t)
    check("perm: membership lookup row dropped", scrub_permission_prose("| query | gh api orgs/LegalQuants/memberships/Someone | membership.json | pass |\n| a | b |") == "| a | b |")
    t = scrub_permission_prose("| Author | external conservatively (membership API 404/scope limitation); safeguards retained. |")
    check("perm: membership 404 clause dropped", "404" not in t and "safeguards retained" in t)
    check("email: bot account kept as handle", scrub_emails("Signed-off-by: dependabot[bot] <support@github.com>", lg) == "Signed-off-by: @dependabot[bot]")
    check("perm: 'network permission' untouched", scrub_permission_prose("retried with network permission: PASS") == "retried with network permission: PASS")
    check("perm: workflow permissions block untouched", scrub_permission_prose("runs under `permissions: contents: read` with no secrets") == "runs under `permissions: contents: read` with no secrets")
    f, ch = sanitize_footer("outcome: merge\npermission: write\ntier: 1")
    check("footer: non-schema permission key dropped", "permission" not in f and "tier: 1" in f and ch)
    f, ch = sanitize_footer("outcome: merge\ndecision:\n  alignment: adjusted\n  decided_by: x\nrulings:\n  - {id: RL-1, answer: accepted}\ntier: 1")
    check("footer: decision and rulings blocks dropped, rest kept", f == "outcome: merge\ntier: 1" and not ch)
    check("body: maintainer decision section dropped", "ruled" not in drop_private_sections("### Findings\n\nx\n\n### Maintainer decision (RP-18)\n\nDecided: ruled.\n- a\n\n### Next\n\ny\n") and "### Next" in drop_private_sections("### Maintainer decision\nz\n\n### Next\n"))
    check("body: rulings section dropped", "RL-1" not in drop_private_sections("### Rulings\nRL-1 text\n---\nfoot\n"))
    check("iso: valid", valid_iso_z("2026-12-23T08:00:00Z") and not valid_iso_z("2026-12-23") and not valid_iso_z("2026-13-40T00:00:00Z"))
    check("method: read", read_method({"method": {"passes": ["anchor", "Bad Slug"], "agent": "inline", "time_cap_minutes": "30"}}) == {"passes": ["anchor"], "agent": "inline", "time_cap_minutes": 30})
    check("method: absent", read_method({}) is None)
    ics = read_inconsistencies({"inconsistencies": [{"id": "IC-1", "document": "docs/adr/0016-x.md", "anchor": "decision", "doc_status": "Accepted", "canon_commit": "a" * 40, "state": "open", "first_head": "b" * 40},
                                                    {"id": "IC-2", "document": "../etc/passwd", "anchor": "x"}, {"id": "bad", "document": "a", "anchor": "b"}]})
    check("inconsistencies: closed shape only", len(ics) == 1 and ics[0]["state"] == "open")
    check("scan: maintainer-words", any(c == "maintainer-words" for c, _ in scan_text("a: 1\nrulings:\n  - x")) and any(c == "maintainer-words" for c, _ in scan_text("decision:\n  x: 1")) and any(c == "maintainer-words" for c, _ in scan_text("### Maintainer decision\n")))
    check("scan: decision_log is not a maintainer block", not scan_text("decision_log: not-read"))
    check("when: mtime says so", "time taken from the file" in when_words({"at": "2025-01-02T00:00:00Z", "at_source": "file-mtime"}) and "recorded by the agent" in when_words({"at": "2025-01-02T00:00:00Z", "at_source": "reviewed_at"}))
    rh = {"footer": {"triggers": ["E-02"]}, "body": ""}
    check("gate: E-02 held", gate(rh)[0] == "hold" and gate({"footer": {"triggers": ["E-07"]}, "body": ""})[0] == "hold")
    check("gate: E-21 with E-02 still refused", gate({"footer": {"triggers": ["E-02", "E-21"]}, "body": ""})[0] == "refuse")
    rl = [("2026-01-01", ["E-08"]), ("2026-02-01", [])]
    check("clear: not-security lifts", apply_clearance(rl, False, [("not-security", "2026-01-05")])[0])
    check("clear: security-fixed needs merge", not apply_clearance(rl, False, [("security-fixed", "2026-01-05")])[0] and apply_clearance(rl, True, [("security-fixed", "2026-01-05")])[0])
    check("clear: later flagged round holds again", not apply_clearance([("2026-03-01", ["E-08"])], False, [("not-security", "2026-01-05")])[0])
    check("clear: none given", not apply_clearance(rl, True, None)[0])

    base = {"footer": {"triggers": [], "held": False, "burden": {"blockers": []}}, "body": ""}
    check("gate: clean ok", gate(base)[0] == "ok")
    check("gate: no footer refused", gate({"footer": None, "body": ""})[0] == "refuse")
    check("gate: E-21 refused", gate(dict(base, footer={"triggers": ["E-21"]}))[0] == "refuse")
    check("gate: vuln-suspect refused", gate(dict(base, footer={"burden": {"blockers": ["vuln-suspect"]}}))[0] == "refuse")
    check("gate: known-vuln is not vuln-suspect", gate(dict(base, footer={"burden": {"blockers": ["known-vuln"]}}))[0] == "ok")
    check("gate: held refused", gate(dict(base, footer={"held": True}))[0] == "refuse")
    check("gate: E-08 held", gate(dict(base, footer={"triggers": ["E-02", "E-08"]}))[0] == "hold")
    check("gate: E-08 allowed by ruling", gate(dict(base, footer={"triggers": ["E-08"]}), allow_security=True)[0] == "ok")
    check("gate: E-21 not lifted by ruling", gate(dict(base, footer={"triggers": ["E-21"]}), allow_security=True)[0] == "refuse")
    check("gate: security-tagged finding held", gate(dict(base, body="> **Red flags:** E-02 fired; F-1 (security)\n"))[0] == "hold")
    check("gate: 'no security finding' not held", gate(dict(base, body="> **Red flags:** none — no security finding\n"))[0] == "ok")
    check("gate: finding header tagged security", security_tagged("### Findings\n\n**F-2 — major — security** — `a.py:1`\n"))

    check("scan: SHA-1 not a hit", not scan_text("a" * 40))
    check("scan: SHA-256 not a hit", not scan_text("b" * 64))
    check("scan: 36 hex is a hit", [c for c, _ in scan_text("c" * 36)] == ["hex-secret"])
    check("scan: /Users/ hit", any(c == "local-path" for c, _ in scan_text("/Users/x")))
    for probe in ("/home/alice/x", "see /home/alice", "root=/home/alice", '"/home/alice"', "file:///home/alice/x",
                  "path:/home/alice", "`/home/alice`", "(/home/alice)", "a\n/home/alice"):
        check("scan: local /home hit: %r" % probe, any(c == "local-path" for c, _ in scan_text(probe)))
    for probe in ("web/src/app/home/page.tsx", "`web/src/lib/x-y/home/Card.tsx`",
                  "https://github.com/a/b/tree/main/home/x", "pr-12/" + "a" * 12 + "/web/home/index.ts"):
        check("scan: a directory named home inside a repository path is not a hit: %r" % probe,
              not any(c == "local-path" for c, _ in scan_text(probe)))
    check("scan: email hit", any(c == "email" for c, _ in scan_text("a@b.co")))
    check("scan: noreply allowed", not scan_text("1+x@users.noreply.github.com noreply@anthropic.com"))
    check("scan: handle not email", not scan_text("thanks @houfu."))
    check("scan: zoom hit", any(c == "meeting-url" for c, _ in scan_text("https://us02web.zoom.us/j/123")))
    check("scan: ghp token hit", any(c == "token" for c, _ in scan_text("ghp_" + "A1" * 15)))
    check("scan: sk- token hit", any(c == "token" for c, _ in scan_text("key sk-" + "x" * 24)))
    check("scan: 'task-' is not sk-", not scan_text("risk-" + "x" * 24))
    check("scan: hex glued to a word is not a run", not scan_text("tree" + "a" * 40 + " head" + "b" * 40))
    check("scan: registry content address allowed", not scan_text("https://files.pythonhosted.org/packages/05/8e/" + "c" * 60 + "/pyyaml-6.0.tar.gz"))
    check("scan: hex after '=' still a hit", any(c == "hex-secret" for c, _ in scan_text("key=" + "d" * 36)))
    check("sanitize: libfile id removed", strip_internal_ids("ID libfile_" + "e" * 32 + " x") == "ID <internal file id> x")
    check("path: truncated SHA shortened", strip_paths("/Users/h/x/LegalQuants-lq-ai/717/" + "f" * 35 + " ok", rd) == "pr-717/ffffffffffff… ok")
    check("scan: permission prose hit", any(c == "permission-prose" for c, _ in scan_text("checked via the API")))

    check("draft: exact", draft_match("Hi  there\nthanks", ["Hi there thanks"])[0] == "posted as drafted")
    check("draft: edited", draft_match("Hi @a — this looks ready to merge, CI is green and the rows match.",
                                       ["Hi @a — this looks ready to merge: CI is green, and the rows now match main."])[0] == "posted with edits")
    check("draft: unrelated", draft_match("Hi there, thanks for the fix.", ["Completely different text about another subject entirely."])[0] is None)

    blocks = read_blocks(os.path.join(ROOT, "templates", "public-header.md"), "public-header")
    check("template: header blocks present", all(k in blocks for k in ("short", "if-self-review", "if-older-rules", "if-escalate", "if-drafts", "discrepancy", "long")))
    check("template: header carries the decides line", "A human maintainer decides whether and how a change merges" in blocks.get("short", ""))
    check("template: header carries GitHub-is-right", "If these two disagree, GitHub is right." in blocks.get("short", ""))
    check("template: for-agents page present", "page" in read_blocks(os.path.join(ROOT, "templates", "for-agents.md"), "for-agents"))
    # --- the shared /home and /root rule (PB-04): sanitizer and scan agree
    for probe in ("gcc -I/home/alice/proj/include", "_/home/alice/notes.txt_", "cd -/home/bob", "/var/home/alice/x",
                  "/export/home/alice/.cache", "-v/root/secret", "root=/home/alice", '"/home/alice"', "file:///home/alice/x",
                  "host:/home/alice", "<td>/home/alice</td>", "--prefix=/home/alice", "see ../../home/alice/x", "ls /root/.ssh"):
        check("home: scan hits %r" % probe, any(c == "local-path" for c, _ in scan_text(probe)))
        t2 = strip_paths(probe, rd)
        check("home: sanitizer rewrites %r -> %r" % (probe, t2), "alice" not in t2 and "bob" not in t2 and "secret" not in t2 and ".ssh" not in t2 and "<local path>" in t2)
        check("home: after the sanitizer the scan is clean for %r" % probe, not any(c == "local-path" for c, _ in scan_text(t2)))
    for probe in ("web/src/lib/x-y/home/Card.tsx", "docs/home/index.md", "./web/home/x", "<code>web/home/x</code>",
                  "https://github.com/o/r/blob/" + "a" * 40 + "/web/src/home/x.ts", "pr-12/abcdef123456/web/home/index.ts",
                  "http://example.org/home/page", "[x](docs/home/y.md)"):
        check("home: scan does not hit %r" % probe, not any(c == "local-path" for c, _ in scan_text(probe)))
        check("home: sanitizer leaves %r alone" % probe, strip_paths(probe, rd) == probe)
    check("home: only the path is replaced", strip_paths("gcc -I/home/alice/inc -O2", rd) == "gcc -I<local path> -O2")
    # --- footer shapes fail closed (PB-02, PB-03)
    def foot(**kw):
        return dict(base, footer=dict(base["footer"], **kw))
    for label, ft, want in (
            ("quoted E-08 in a list", {"triggers": ['"E-08"']}, "hold"), ("single-quoted E-02", {"triggers": ["'E-02'"]}, "hold"),
            ("scalar E-08", {"triggers": "E-08"}, "hold"), ("scalar E-21", {"triggers": "E-21"}, "refuse"),
            ("quoted scalar E-21", {"triggers": '"E-21"'}, "refuse"), ("lower-case e-21", {"triggers": ["e-21"]}, "refuse"),
            ("scalar vuln-suspect blocker", {"burden": {"blockers": "vuln-suspect"}}, "refuse"),
            ("quoted vuln-suspect blocker", {"burden": {"blockers": ['"vuln-suspect"']}}, "refuse"),
            ("quoted classification", {"classification": '"vuln-suspect"'}, "refuse"),
            ("held yes", {"held": "yes"}, "refuse"), ('held "true"', {"held": '"true"'}, "refuse"), ("held True", {"held": "True"}, "refuse"),
            ("held on", {"held": "on"}, "refuse"), ("held 1", {"held": "1"}, "refuse"), ("held maybe", {"held": "maybe"}, "refuse"),
            ("triggers sentence", {"triggers": "E-08, E-02"}, "refuse"), ("triggers map", {"triggers": {"a": "b"}}, "refuse"),
            ("triggers number-ish member", {"triggers": ["E-08", "{x"]}, "refuse"), ("burden scalar", {"burden": "low"}, "refuse"),
            ("held quoted false", {"held": '"false"'}, "ok"), ("held no", {"held": "no"}, "ok"), ("empty triggers", {"triggers": []}, "ok"),
            ("E-01 is not a hold", {"triggers": ['"E-01"']}, "ok"),
            ("footer finding tagged security", {"findings": [{"id": "F-1", "tag": "security"}]}, "hold"),
            ("labels_synced security", {"labels_synced": ['"security"']}, "hold")):
        check("footer: %s -> %s" % (label, want), gate(foot(**ft))[0] == want)
    check("footer: unreadable fields have their own reason", refusal(foot(held="maybe")) == R_UNREADABLE_SAFETY and refusal_kind(R_UNREADABLE_SAFETY) == "unreadable safety fields")
    # --- one matcher for the maintainer's words (PB-09)
    for probe in ("## Maintainer decision\nZ9", "##### Maintainer decision\nZ9", "# Rulings\nZ9", "**Maintainer decision:** Z9", "- **Maintainer decision** Z9",
                  "  decision: Z9\n    a: Z9", "x:\n  rulings:\n    - Z9", "  alignment: Z9", "- decision: Z9"):
        check("maint: scan matches %r" % probe, any(c == "maintainer-words" for c, _ in scan_text(probe)))
        t2, n2 = drop_maintainer_blocks("keep\n" + probe + "\n\n---\nafter")
        check("maint: sanitizer drops %r" % probe, "Z9" not in t2 and "keep" in t2 and "after" in t2 and n2 == 0)
        check("maint: after the sanitizer the scan is clean for %r" % probe, not any(c == "maintainer-words" for c, _ in scan_text(t2)))
    for probe in ("```\n## Maintainer decision\ndecision: x\n```", "> ### Rulings", "> **Maintainer decision:** q"):
        t2, n2 = drop_maintainer_blocks("keep\n" + probe + "\nafter")
        check("maint: contributed %r drops the line, counts it, keeps the rest" % probe, n2 >= 1 and "keep" in t2 and "after" in t2 and not any(c == "maintainer-words" for c, _ in scan_text(t2)))
    t2, _ = drop_maintainer_blocks("a\n```\nstray, never closed\n### Maintainer decision\nSECRET\n")
    check("maint: an unclosed fence does not shelter a real section", "SECRET" not in t2)
    t2, _ = drop_maintainer_blocks("a\n## Maintainer decision\n```\n# a comment in code\n```\nSECRET\n## Next\nb")
    check("maint: a heading inside a fence does not end a dropped section", "SECRET" not in t2 and "## Next" in t2)
    check("maint: decision_log and decision_scoping are not maintainer keys", not scan_text("decision_log: not-read\ndecision_scoping:\n  applied: n-a"))
    check("clear: a command-line ruling is dated the run's day", merge_clearances({}, [5], [6], "2026-12-23") == {5: [("not-security", "2026-12-23")], 6: [("security-fixed", "2026-12-23")]})
    check("clear: a command-line ruling does not cover a later round", not apply_clearance([("2026-12-24", ["E-08"])], False, [("not-security", "2026-12-23")])[0])
    check("md: link + bold + code", md_to_html("**a** `b` [c](https://x.y/z)") == '<p><strong>a</strong> <code>b</code> <a href="https://x.y/z">c</a></p>')
    check("md: javascript link dropped", "href" not in md_to_html("[c](javascript:alert(1))"))

    for f in fails:
        print("FAIL: " + f)
    print("publish-site self-test: %d failed" % len(fails))
    return 1 if fails else 0


def main(argv):
    ap = argparse.ArgumentParser(prog="publish-site.sh", description="Generate the static review-records site (no JS, no external resources).")
    ap.add_argument("--caches", type=lambda s: [x for x in s.split(",") if x])
    ap.add_argument("--out")
    ap.add_argument("--repo", default="LegalQuants/lq-ai")
    ap.add_argument("--site-path", default="/lq-ai-community/",
                    help="the path GitHub Pages serves the site under (a project site lives at /<repo-name>/); used only for the root-anchored links in 404.html")
    ap.add_argument("--status-from", choices=("gh", "none"), default="gh")
    ap.add_argument("--select", choices=("merged", "closed", "all"), default="all")
    ap.add_argument("--since")
    nums = lambda s: [int(x) for x in s.split(",") if x.strip()]
    ap.add_argument("--allow-security", type=nums, default=[], help="alias of --security-fixed")
    ap.add_argument("--not-security", type=nums, default=[], help="per-item ruling: not a security matter; lifts a hold")
    ap.add_argument("--security-fixed", type=nums, default=[], help="per-item ruling: it was security and the fix is merged; honoured only once the item is merged")
    ap.add_argument("--clearance", help="file of rulings, one per line: <number> not-security|security-fixed <YYYY-MM-DD>")
    ap.add_argument("--test-labels", help="TEST ONLY: JSON {\"<number>\": [labels]}, labels of items when GitHub is not read; never use for a real run")
    ap.add_argument("--open-items", help="JSON list of the open items (offline stand-in for the gh list)")
    ap.add_argument("--record", help="record.json (lq-maintainer-agent:record:v1) for the Decided section")
    ap.add_argument("--keep-from", help="directory of the already-published site; its item directories are carried through (additive publishing)")
    ap.add_argument("--counts", action="store_true", help="print the counts, numbers only")
    ap.add_argument("--agent-version-tag")
    ap.add_argument("--gh-cache", default=os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "lq-maintainer-agent", "publish-site-gh"))
    ap.add_argument("--gh-max-age-hours", type=float, default=12.0)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--plan", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args(argv)
    if args.since and not re.match(r"^\d{4}-\d{2}-\d{2}$", args.since):
        ap.error("--since must be YYYY-MM-DD")
    if args.self_test:
        return self_test()
    if args.plan:
        rc = plan(args)
        if args.counts and args.caches and rc == 0:
            try:
                print_counts(evaluate(args)["counts"])
            except RunError as exc:
                sys.stderr.write("publish-site: %s\n" % exc)
                return exc.code
        return rc
    return run(args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "lq-maintainer-agent render-deck: python3 not found on PATH; cannot render the deck (the receipt itself is unaffected)." >&2; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""lq-maintainer-agent -- skills/triage/scripts/render-deck.sh

Render an internal evidence record (the "receipt") into a self-contained HTML
"reading deck": a plain-language, action-first view of the same facts the
record already carries, written for the contributor as much as the maintainer.
From design v0.7 §8 the deck is the PRIMARY artifact and the receipt is
internal evidence; the deck stays a local view until the community repo exists
(docs/community-repo.md), and publishing it there -- like every write -- is a
human's decision, never this script's. This script only reformats data that
already exists; it never fetches, never runs contributed code, and never
writes to GitHub.

The file is a sh/python3 polyglot (design doc convention): the two quoted
lines above run under /bin/sh and exec python3 on this same file; if python3
is missing it exits 1 (the receipt is unaffected). Run it as
`sh render-deck.sh` or directly.

Input  : the rendered receipt markdown on stdin (the exact text Step 9 of
         skills/triage/SKILL.md produces -- it contains the versioned
         `lq-maintainer-agent:receipt:v1`/`v2`/`v3` footer, which is the
         single source of truth for the structured facts). A v1 or v2 footer
         renders byte-for-byte as it always did; the v3 blocks (reviewed_at,
         method, review_status, supersedes, since_last, inconsistencies,
         rulings) are additive and optional, and a v3 footer is validated
         strictly -- a value outside its closed vocabulary, a tuple that is
         not on one line, or any free text fails closed (exit 1, error page)
         rather than rendering. `rulings` is never rendered (the maintainer's
         words to the agent, kept for resume, never published).
         Optional receipt sections, rendered when present (decided
         2026-07-26 -- the deck carries the drafts, so they are not
         separate deliverables): `### Drafted public comment` and
         `### Drafted merge message` (each a fenced block; shown as the
         two paste-ready blocks of ONE visible card, the merge message
         PR-profile-only) and `### Maintainer decision` (the human's
         recorded ruling; leads the single decision card).
         Optional argv[1]: the path of the deep-dive cache report
         (skills/review-pr/SKILL.md Step 4). Only its `### Below threshold`
         section is read -- the low-confidence findings the Step 5 filter
         kept out of the public receipt -- and rendered as a deck-only
         collapsed card. Missing/unreadable file or absent section: the deck
         simply has no such card (fail-open; this input is a maintainer-only
         enrichment, never the record).
         Optional `--public-header <html-file>` (v0.8, for
         skills/triage/scripts/publish-site.sh): a trusted HTML block --
         the public header rendered from templates/public-header.md --
         inserted right after <body>, ahead of the deck, with its small
         stylesheet. The flag may come before or after the positional
         report path. An unreadable header file fails closed (exit 1, the
         error page): a public deck is never emitted without its header.
         Without the flag the output is byte-identical to before.
Output : a complete, self-contained HTML document on stdout (inline CSS,
         native <details> disclosure, NO JavaScript, NO external resource,
         NO network) -- open it in a browser or drop it on a static host.
Exit   : 0 on success; 1 fail-closed (missing/unparseable footer, or a
         schema this script does not understand) -- it emits a minimal
         "could not render, read the receipt" page rather than a
         confidently-wrong one, and logs the reason to stderr.

Design contract honoured (see docs/design v0.6, v0.7 §7/§8, and rules/):
  - The four pinned fields (PR head SHA, canon SHA, agent version, model)
    always appear.
  - Coverage items that are "never checked by design" (runtime behaviour
    always; package contents for dependency bumps) and the permanently-open
    human-only judgments are shown prominently and can NEVER render as
    resolved. The cheerful layout must not imply "checks passed = safe".
  - Only the recommendation is shown; the decision is the human's. The deck
    never implies a merge/approve/close/post happened.
  - v0.7, additive (decided 2026-07-26): when the footer carries `outcome`
    (rules/tiers.md TR-05) the hero leads with that ACTION OUTCOME and its
    undo path (rules/reversibility.md RV-05), and the five burden axes demote
    to the auditor section as internal evidence (rules/burden.md B-09). A
    footer without those fields renders the v0.6 burden-led hero unchanged.
  - v0.7.2 §4 (deck leanness), adopting docs/proposals/deck-leanness.md: the
    VISIBLE SPINE is hero · not-checked alert · the decision (one card) ·
    findings · the drafts (one card, two paste-ready blocks) · references ·
    [v0.7.3: what I checked · what was NOT checked] · next steps · glance
    tiles + gate meter · "How to read this page" (closed) · the folded detail ·
    provenance footer. Findings and the drafts are never
    behind a click; the runtime caveat is stated once where it is visible; the
    per-card intros, standing disclaimers, and footer boilerplate consolidate
    into the one closed how-to-read card. No fact is deleted and nothing moves
    more than one disclosure level down -- the v0.6 §8 constraint above is met
    by visibility of the ITEM (badge + title), never of its gloss.
  - v0.7.3 §2, adopting docs/proposals/deck-findings-and-work-log.md: the
    INSIDE of two cards is normative too. A finding renders as its L-33
    structure -- chips, then labelled where/change/why slots, then the L-33a
    drafted replacement VERBATIM in a click-to-select block with its apply
    path -- above a scan strip listing every finding, folded ones included.
    The run's own evidence (the RP-21/RI-15 work log, the RP-02 anchor, the
    checks that applied, the RP-04 vetting checklist and the RP-04a
    self-attestation cross-check) renders as a visible "What I checked" card,
    directly above what was NOT checked. The seven-point deterministic gate is
    the DEPENDENCY gate: its tile, meter and explainer render only on items it
    judged, never as a clearance figure on a code change.
  - v0.7.6, additive (rules/uat.md, templates/receipt-pr.md RP-22): a
    footer carrying the optional `uat:` block with a gate other than `n-a`
    grows a "Seen running?" card under the decision card. While a REQUIRED
    UAT is not `passed` at the reviewed head SHA (a pass at any other SHA is
    stale, UA-03) the decision card carries one hold line, a `merge` outcome
    reads "merge -- after it has been seen running", and the drafted merge
    message is labelled not ready to paste and loses its one-click select. A
    UAT that looked at named screens at this head qualifies the runtime line
    ("except the screens the UAT card lists") -- the item keeps its "Never
    checked" badge and can never render as resolved. An absent block, or
    `gate: n-a`, renders exactly as before.
  - All contributor-derived free text (PR title, findings) is NFKC-normalised,
    stripped of invisible/bidi/tag characters (visibly flagged if any were
    present -- rules/injection-posture.md I-10), then HTML-escaped. It is
    shown as data, never interpreted as markup or instructions.

Plain-language captions come from `templates/deck/glossary.md` (resolved via
${CLAUDE_PLUGIN_ROOT}); a missing glossary degrades to the raw enum values
rather than hiding a fact. No dependencies beyond the python3 stdlib.
"""

import html
import json
import os
import re
import sys
import unicodedata

CHECK_ORDER = [
    "author_identity", "manifest_only", "semver_delta",
    "no_new_packages", "osv_lookup", "release_age", "ci_green",
]

# --------------------------------------------------------------------------
# The v0.7 enumerated footer fields (receipt:v2, optional and additive --
# templates/receipt-pr.md, rules/burden.md B-10). Absent on every pre-v0.7
# footer, which is why every read of them degrades instead of failing.
# --------------------------------------------------------------------------
CATEGORIES = ("1", "2", "3", "4")                       # rules/change-categories.md G-NN
TIERS = ("0", "1", "2", "3")                            # rules/tiers.md TR-NN
OUTCOMES = ("merge", "merge-after", "discuss",          # rules/tiers.md TR-05
            "route-to-design", "hold", "security-escalate")
UNDOS = ("revert-clean", "residue", "irreversible-class")   # RV-04/RV-05
ISSUE_RECOS = ("proceed", "design", "needs-info", "decompose", "escalate")  # IV-01

# --------------------------------------------------------------------------
# The v0.7.6 optional `uat:` footer block (templates/receipt-pr.md RP-22,
# rules/uat.md UA-10). Enumerated only; absent on every earlier footer, and an
# absent block renders the deck exactly as before. Every read of it ratchets:
# an unrecognised gate counts as `required`, an unrecognised status as not
# passed, and a pass satisfies the gate only at the reviewed head SHA (UA-03).
# --------------------------------------------------------------------------
UAT_GATES = ("required", "recommended", "n-a")
UAT_STATUSES = ("pending", "passed", "failed", "not-reached", "n-a")
UAT_BY = ("agent", "maintainer")

# The v0.8 optional `docs:` footer block (templates/receipt-pr.md RP-23,
# rules/docs-surface.md DS-05). Enumerated only; absent on every earlier
# footer. `none` and an absent block render nothing.
DOCS_SURFACES = ("page-changed", "source-listed", "reference-source", "described",
                 "none", "unknown")
_SHA40 = re.compile(r"^[0-9a-f]{40}$")
# The never-checked rail's runtime line when a UAT looked at named screens at
# the reviewed head (RP-07, UA-10). A qualifier, never a resolution: the item
# keeps its "Never checked" badge.
UAT_RUNTIME_QUALIFIER = " — except the screens the UAT card lists"

# Findings severity split (rules/lanes.md L-33): blocking/major read inline
# and auto-open the disclosure; minor/nit fold into a nested sub-disclosure.
# Fail-loud: an unrecognised severity word is never a member of this set, so
# it renders -- and keeps the disclosure open -- as if it were high.
LOW_SEVERITIES = frozenset({"minor", "nit"})

# TR-05 writes the two open-ended outcomes as `merge-after-<fix>` and
# `discuss-<question>` in prose. The named fix / specific question is FREE TEXT
# and belongs in the body, never the footer -- so a footer value carrying one
# is classified by its prefix and the trailing text is dropped, not rendered.
OUTCOME_PREFIXES = ("merge-after", "discuss")

# Hero accent per outcome. Unknown values fall back to the neutral "needs a
# person" warn state -- never to the reassuring one.
OSTATE = {
    "merge": "s-ok", "merge-after": "s-warn", "discuss": "s-warn",
    "route-to-design": "s-info", "hold": "s-warn", "security-escalate": "s-bad",
}
UNDO_TILE = {"revert-clean": "t-ok", "residue": "t-warn",
             "irreversible-class": "t-bad"}
UNDO_ACCENT = {"revert-clean": "", "residue": " u-warn",
               "irreversible-class": " u-bad"}

# Invisible / direction-controlling code points that can hide a payload in
# rendered output (rules/injection-posture.md I-10). Stripped and flagged.
_ZERO_WIDTH = {0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF}
_BIDI = set(range(0x202A, 0x2030)) | set(range(0x2066, 0x206A))
_TAGS = set(range(0xE0000, 0xE0080))


def sanitize(s):
    """(escaped_text, had_hidden_chars). Strip invisible/bidi/tag chars,
    NFKC-normalise, then HTML-escape. Safe to drop straight into HTML text."""
    if s is None:
        return "", False
    hidden = False
    kept = []
    for ch in s:
        cp = ord(ch)
        if cp in _ZERO_WIDTH or cp in _BIDI or cp in _TAGS:
            hidden = True
            continue
        kept.append(ch)
    norm = unicodedata.normalize("NFKC", "".join(kept))
    return html.escape(norm), hidden


# --------------------------------------------------------------------------
# Footer parsing -- the enumerated lq-maintainer-agent:receipt:v1/v2 schema only.
# --------------------------------------------------------------------------

def _scalar(v):
    v = v.strip()
    if v in ("", "null"):
        return None
    if v == "true":
        return True
    if v == "false":
        return False
    if v == "[]":
        return []
    if v.startswith("[") and v.endswith("]"):
        inner = v[1:-1].strip()
        return [x.strip() for x in inner.split(",")] if inner else []
    return v


def _inline_dict(s):
    s = s.strip()
    if s.startswith("{"):
        s = s[1:]
    if s.endswith("}"):
        s = s[:-1]
    d = {}
    for part in s.split(","):
        if ":" in part:
            k, val = part.split(":", 1)
            d[k.strip()] = _scalar(val)
    return d


def extract_footer(md):
    """Return the raw text lines inside the receipt:v1/v2/v3 HTML comment, or None."""
    m = re.search(
        r"<!--\s*lq-maintainer-agent:receipt:v[123]\s*\n(.*?)-->",
        md, re.DOTALL,
    )
    return m.group(1) if m else None


def extract_findings_text(md):
    """Map finding id -> its human-readable text from the visible ### Findings
    section (contributor-adjacent free text; sanitised at render time)."""
    m = re.search(r"^###\s+Findings\s*$(.*?)(?=^###\s|^---\s*$|\Z)",
                  md, re.MULTILINE | re.DOTALL)
    if not m:
        return {}
    out = {}
    for part in re.split(r"\n(?=\*\*F-?\d)", m.group(1)):
        mid = re.match(r"\*\*(F-?\d+)", part.strip())
        if not mid:
            continue
        text = re.sub(r"^\*\*F-?\d+\s*[—-]\s*[\w-]+\*\*\s*[—-]?\s*", "", part.strip())
        out[mid.group(1).replace(" ", "").upper()] = text.strip()
    return out


def render_inline(s):
    """Sanitise + escape, then re-mark `code` spans (backticks survive escaping)."""
    txt, hidden = sanitize(s)
    txt = re.sub(r"`([^`]+)`", r"<code>\1</code>", txt)
    return txt, hidden


# --------------------------------------------------------------------------
# Click-through links -- agent-authored citations, allow-listed at render.
# --------------------------------------------------------------------------
# The receipt body carries References and citations as markdown links the
# agent constructed from rules/canon-map.md's `canon:repo` base + validated
# item numbers (design doc §8.6a, canon-map link rule). We re-validate the
# SHAPE of every link target here so a URL that somehow reached the body from
# contributor text is never emitted as a live href -- defence in depth on top
# of the agent-side rule. Nothing here fetches; links are inert markup.

def repo_base():
    """The `canon:repo` web base from rules/canon-map.md (the single place the
    base URL lives). Falls back to the github host if canon-map is unreadable
    -- links then still must match the github blob/tree/issues/pull shape."""
    try:
        with open(os.path.join(_plugin_root(), "rules", "canon-map.md"), encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        return "https://github.com/"
    m = re.search(r"`canon:repo`.*?web base `(https://[^\s`]+)`", text, re.DOTALL)
    return (m.group(1).rstrip("/") + "/") if m else "https://github.com/"


def _invoke(args):
    """A skill command in the running host's spelling (rules/runtime.md
    RT-05): `/lq-maintainer:<skill>` on Claude Code, `$lq-maintainer:<skill>`
    on Codex. The skill passes the canary's runtime as LQ_RUNTIME; unset
    means Claude Code, the spelling the rest of this repo's text uses."""
    sigil = "$" if os.environ.get("LQ_RUNTIME") == "codex" else "/"
    return sigil + "lq-maintainer:" + args


def _plugin_root():
    """${CLAUDE_PLUGIN_ROOT}, falling back to a path relative to this file (same
    resolution main() uses for the glossary) -- so every reader of the plugin
    manifest agrees on where it lives."""
    root = os.environ.get("CLAUDE_PLUGIN_ROOT") or os.environ.get("PLUGIN_ROOT")
    if root:
        return root
    return os.path.abspath(
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))


def renderer_version():
    """The renderer's own version, read fresh from the installed plugin
    manifest at render time -- so a stale installed plugin is visible on the
    artifact itself, not just in the receipt's pinned agent_version (sessions
    have seen decks claiming agent 0.2.0 with no way to tell which renderer
    actually drew them). Fails open to '?': the manifest is convenience
    metadata about this render, never a fact the deck depends on."""
    try:
        with open(os.path.join(_plugin_root(), ".claude-plugin", "plugin.json"),
                  encoding="utf-8") as fh:
            return str(json.load(fh).get("version") or "?")
    except (OSError, ValueError, TypeError):
        return "?"


_URL_OK = re.compile(r"^https://[^\s\"'<>]+$")
_GH_ITEM = re.compile(r"^https://github\.com/[^/\s]+/[^/\s]+/(issues|pull|blob|tree)/")


def _url_allowed(url, base):
    """Emit a link only for agent-constructable targets: under the canon:repo
    base, or a github.com blob/tree/issues/pull URL. Anything else (other host,
    javascript:/data:, a bare contributor URL) is dropped to inert text."""
    u = (url or "").strip()
    if not _URL_OK.match(u):
        return False
    return u.startswith(base) or bool(_GH_ITEM.match(u))


_MDLINK = re.compile(r"\[([^\]]+)\]\((\S+?)\)")


def render_linked(raw, base):
    """Render agent-authored reference/citation text: sanitise EVERYTHING as
    data, and turn only allow-listed markdown links into anchors -- a
    disallowed link collapses to its (sanitised) label, never a live href.
    Returns (html, had_hidden_chars)."""
    out, hidden, pos = [], False, 0
    for m in _MDLINK.finditer(raw):
        pre, h = sanitize(raw[pos:m.start()])
        out.append(pre); hidden = hidden or h
        label, h2 = sanitize(m.group(1)); hidden = hidden or h2
        url = m.group(2).strip()
        if _url_allowed(url, base):
            out.append('<a href="%s">%s</a>' % (html.escape(url, quote=True), label))
        else:
            out.append(label)
        pos = m.end()
    tail, h3 = sanitize(raw[pos:]); hidden = hidden or h3
    out.append(tail)
    txt = re.sub(r"`([^`]+)`", r"<code>\1</code>", "".join(out))
    txt = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", txt)
    return txt, hidden


def extract_section(md, header_re):
    """Raw markdown body of a '### <header_re>...' section (to the next ### /
    --- / EOF), or '' if absent. header_re is a regex fragment."""
    m = re.search(r"^###\s+" + header_re + r"[^\n]*\n(.*?)(?=^###\s|^---\s*$|\Z)",
                  md, re.MULTILINE | re.DOTALL)
    return m.group(1).strip() if m else ""


_FENCE = re.compile(r"^(?:```|~~~)")


def extract_draft_block(md, header_re):
    """The verbatim text inside the FIRST fenced code block under a
    '### <header_re>' heading, or '' if the section or its fence is absent.
    Fence-delimited on purpose: a pasteable draft legitimately contains
    `---` divider lines (the comment's attribution rule), which
    extract_section's boundary regex would misread as the end of the
    section."""
    m = re.search(r"^###\s+" + header_re + r"[^\n]*\n", md, re.MULTILINE)
    if not m:
        return ""
    buf, in_fence = [], False
    for line in md[m.end():].splitlines():
        if not in_fence:
            if _FENCE.match(line.strip()):
                in_fence = True
                continue
            if re.match(r"^###\s", line) or line.lstrip().startswith("<!--"):
                return ""        # next section / footer reached before any fence
            continue
        if _FENCE.match(line.strip()):
            break                # closing fence
        buf.append(line)
    return "\n".join(buf).strip("\n") if in_fence else ""


def build_drafts_card(md, merge_message=True, merge_hold=""):
    """'What you'd tell the contributor' -- ONE visible card carrying both
    paste-ready blocks (v0.7.2 §4, deck-leanness change 2): the drafted public
    comment and, for merge candidates, the drafted merge message. They are one
    act -- what you say to the contributor and what goes in the squash box --
    and the maintainer reads them together, against the findings.

    The merge-message block is PR-profile-only (`merge_message=False` on the
    issue profile, which has no merge to make) and absent whenever the receipt
    carries no `### Drafted merge message` section. Returns '' when neither
    block is present, so a discussion-stage receipt grows no empty card.

    Each draft is agent-authored but quotes contributor content, so it is
    sanitised and shown verbatim as escaped text inside a `user-select:all`
    block -- paste fidelity over pretty rendering, unchanged.

    `merge_hold` (v0.7.6, UA-03): the one-line reason the merge message is
    NOT ready to paste -- a required UAT not passed at the reviewed head. The
    draft still renders (it is evidence, and it will be needed), but labelled
    not ready and without the one-click select affordance, so it cannot be
    lifted into the squash box by reflex."""
    blocks = [("The drafted comment", extract_draft_block(md, r"Drafted public comment"), "")]
    if merge_message:
        blocks.append(("The drafted merge message",
                       extract_draft_block(md, r"Drafted merge message"), merge_hold))
    if not any(raw for _, raw, _ in blocks):
        return ""
    out = ['<section class="card vcard drafts"><h2>What you’d tell the contributor'
           '<span class="tag g-mute">paste-ready</span></h2>']
    for label, raw, hold in blocks:
        if not raw:
            continue
        txt, hidden = sanitize(raw)
        out.append('<h3>%s%s</h3>' % (esc(label), " — not ready to paste" if hold else ""))
        if hold:
            out.append('<p class="decnote">%s</p>' % esc(hold))
        if hidden:
            out.append('<div class="flagline">⚠ Hidden characters were found in this '
                       'draft and removed before display. Treat the receipt copy '
                       'with suspicion.</div>')
        out.append('<pre class="receipt%s">%s</pre>' % ("" if hold else " paste", txt))
    out.append('</section>')
    return "".join(out)


def maintainer_ruling_html(md, base):
    """The maintainer's recorded ruling (RP-18) as decision-card paragraphs,
    rendered if and only if the receipt carries a `### Maintainer decision`
    section -- the human ruling recorded at finalize (Step 10 of
    skills/triage/SKILL.md). Absent on the discussion-stage render and on every
    receipt written before the section existed. The ruling is the maintainer's
    words; sanitised and link-rendered like every body section. Returns '' when
    there is no ruling to show."""
    raw = extract_section(md, r"Maintainer decision")
    if not raw:
        return ""
    paras, hidden = [], False
    for line in raw.splitlines():
        s = line.strip()
        if not s:
            continue
        if s.startswith("- "):
            s = s[2:].strip()
        h, hd = render_linked(s, base)
        hidden = hidden or hd
        paras.append('<p>%s</p>' % h)
    if not paras:
        return ""
    flag = ('<div class="flagline">⚠ Hidden characters were found in this section '
            'and removed before display.</div>' if hidden else "")
    return ('%s<p class="ruled-k">What the maintainer decided</p>%s'
            % (flag, "".join(paras)))


def build_decision_card(md, base, agent_line, undo_note="", undo_bad=False,
                        uat_note="", uat_bad=False, docs_note=""):
    """The decision card -- ONE card, never two (v0.7.2 §4): the maintainer's
    recorded ruling (RP-18) leads where it exists, and the agent's
    recommendation-shaped line rides under it, labelled, so the two can never
    be read as each other. With no ruling recorded the recommendation line is
    the card, exactly as before.

    `uat_note` (v0.7.6, UA-03): the one line saying a required UAT has not
    passed at the reviewed head, so the merge waits. It rides in this card
    whatever the ruling says -- a recorded `merge` does not make an unseen
    change seen -- and it is absent whenever the footer carries no `uat:`
    block or the gate is satisfied.

    The standing 'a human decides, every time' disclaimer moves into the
    'How to read this page' card -- consolidated, not deleted (change 4)."""
    out = ['<section class="card decision">', '<h2>The decision</h2>']
    ruling = maintainer_ruling_html(md, base)
    if ruling:
        out.append(ruling)
        out.append('<p class="agentline"><b>The agent had recommended:</b> %s</p>'
                   % esc(agent_line))
    else:
        out.append('<p>%s</p>' % esc(agent_line))
    if uat_note:
        out.append('<p class="decnote uathold%s">%s</p>'
                   % (" d-bad" if uat_bad else "", esc(uat_note)))
    if undo_note:
        out.append('<p class="decnote%s">%s</p>'
                   % (" d-bad" if undo_bad else "", esc(undo_note)))
    if docs_note:
        # v0.8 (DS-05): one plain line, never a hold -- the documentation
        # surface is a surface, not a verdict (DS-04).
        out.append('<p class="decnote docsnote">%s</p>' % esc(docs_note))
    out.append('</section>')
    return "".join(out)


def build_not_checked_card(coverage, g, human_rows, why_intro, title_suffix="",
                           uat_seen=False):
    """'What was not checked' -- badge + item title VISIBLE, the per-item gloss
    folded one level into a nested sub-disclosure (v0.7.2 §4, change 5).

    The v0.6 §8 constraint is met exactly: every never-checked coverage item and
    every permanently-open human-only judgment RENDERS, carries its
    non-resolvable badge, and can never read as done. Only its explanation
    moves -- one disclosure level, never out of the page (nothing is deleted).
    The card itself stays `open`: the honesty rail is not something a reader
    has to find.

    `uat_seen` (v0.7.6, RP-07/UA-10): a UAT looked at named screens at the
    reviewed head, so the runtime line gains the "except the screens the UAT
    card lists" qualifier and its qualified gloss. The badge is untouched --
    still "Never checked" -- because the UAT narrows the caveat and never
    resolves it (UA-11)."""
    rows, glosses = [], []
    for c in coverage:
        st = _cov_status(c)
        if st not in ("never-by-design", "not-covered"):
            continue
        it = _cov_item(c)
        badge = ('<span class="never">Never checked</span>' if st == "never-by-design"
                 else '<span class="open">Not yet — resumable</span>')
        title = _cov_title(it)
        gkey = "coverage:" + it
        if uat_seen and it == "runtime-behavior":
            title += UAT_RUNTIME_QUALIFIER
            gkey = "coverage:runtime-behavior:uat"
        rows.append('<li>%s <span class="h">%s</span></li>' % (badge, esc(title)))
        d = g.dec(gkey) or g.cap(gkey, "") or g.dec("coverage:" + it) \
            or g.cap("coverage:" + it, "")
        if d:
            glosses.append('<li><span class="h">%s</span><div class="d">%s</div></li>'
                           % (esc(title), esc(d)))
    for hk, htitle in human_rows:
        rows.append('<li><span class="open">Human-only</span> <span class="h">%s</span></li>'
                    % esc(htitle))
        d = g.cap(hk, "")
        if d:
            glosses.append('<li><span class="h">%s</span><div class="d">%s</div></li>'
                           % (esc(htitle), esc(d)))
    sub = ""
    if glosses:
        sub = ('<details class="dd sub"><summary>Why each of these is not checked'
               '<span class="tag g-mute">%d</span></summary><div class="body">'
               '<p class="intro">%s</p><ul class="cov">%s</ul></div></details>'
               % (len(glosses), esc(why_intro), "".join(glosses)))
    return ('<details class="dd" open><summary>What was <em>not</em> checked%s'
            '<span class="tag g-bad">read this</span></summary><div class="body">'
            '<ul class="cov">%s</ul>%s</div></details>'
            % (esc(title_suffix), "".join(rows), sub))


# The one closed 'How to read this page' card (v0.7.2 §4, change 4). It absorbs
# the per-card intros, the standing disclaimers, and the footer boilerplate that
# used to be repeated across the page: a first-time reader clicks once and gets
# MORE context than the scattered prose gave them, a repeat reader never opens
# it. The deck is JS-free by contract, so this is a native <details> and nothing
# else -- no state, no script. Nothing here is deleted from the page; it is the
# same standing text, said once.
_HOWTO_COMMON = (
    ("A human decides, every time",
     "The agent has not merged, approved, closed, labelled, filed, or posted "
     "anything. Every GitHub action named on this page is a maintainer’s to "
     "take, and each one is a separate, individually approved act."),
    ("The decision card",
     "Where a maintainer has already ruled, their ruling leads it, recorded as "
     "they gave it — the ruling is theirs; the agent only wrote it down. The "
     "agent’s own recommendation sits underneath, labelled, and is a reading of "
     "the change, never an action taken on it."),
    ("The paste-ready drafts",
     "Click a draft block once to select it whole, then copy. The tone gate has "
     "already run, so copy it verbatim. Posting the comment and performing the "
     "merge are separate human actions the maintainer takes; the agent drafted "
     "the words and nothing more."),
    ("What was not checked",
     "Two kinds live there: items never machine-checked by design — a human "
     "judgment that can never be marked done — and passes not yet run this "
     "session, which a later run can still cover. Neither can ever be resolved "
     "by this page."),
    ("The record behind it",
     "This is a plain-language reading view of the internal evidence record, "
     "generated by lq-maintainer-agent. It reformats that record only — the "
     "record is the source, and it is carried verbatim at the foot of the page."),
)

_HOWTO_PR = (
    ("Findings",
     "Issues the review raised in the lines this change touches. Each one names "
     "where it is, what to change, and why it matters, and carries the drafted "
     "replacement where the fix is a concrete edit — click a block once to "
     "select it whole. The strip at the top of the card lists every finding, "
     "including the minor ones folded below; ⚡ marks the ones with a drafted "
     "replacement ready to apply. Blocking and major findings read inline; "
     "minor and nit findings fold into the sub-card because none of them stops "
     "a merge on its own. Any low-confidence notes the review filter held back "
     "are shown below rather than dropped."),
    ("What I checked",
     "The work the run actually did, in the order it happened — what was read, "
     "which checks ran and what they returned, which review passes ran and "
     "which did not. It is a record of acts, not of conclusions: a row marked "
     "not-run means that work did not happen this session, and nothing else on "
     "this page makes it happen."),
    ("Next steps",
     "The follow-ups only a person can do before this is decided — each one "
     "closable, none of them a grade."),
)

_HOWTO_GATE = (
    ("The safety gate",
     "Automated checks that decide whether a dependency bump is routine enough "
     "to fast-track. Clearing them is not a verdict on the change — what they "
     "do not cover is listed under “what was not checked”. It renders only on "
     "dependency items, because that is the only kind of change it judges."),
)

_HOWTO_UAT = (
    ("Seen running?",
     "A user acceptance test (UAT): the running app is compared, screen by "
     "screen, against expectations written down before anyone looked. It only "
     "counts at the exact version being merged. Where it is required, the "
     "merge waits for it; where it is only recommended, it is a suggested next "
     "step. A pass answers that one question — it is not a code review, and it "
     "says nothing about screens it did not look at."),
)

# The finding chips (v0.7.3): severity, scope and disposition ride each finding
# as one short word, and their glosses live HERE, once, instead of restating a
# full sentence on every finding. The words are still glossed -- TG-03.5 is met
# by the gloss existing in the reader's reach, not by repeating it (the chip
# itself also carries the gloss as its tooltip).
_CHIP_KEYS = (("disposition", ("trivial", "relayable", "structural")),
              ("scope", ("in-scope", "follow-up", "pre-existing")))

_HOWTO_ISSUE = (
    ("Findings and obstacles",
     "Points the triage raised on this issue, and the rule-grounded obstacles it "
     "would meet if it became a PR. Neither is a grade of the issue or its filer."),
    ("Next steps",
     "The follow-ups only a person can do before this is acted on — each one "
     "closable, none of them a grade."),
    ("An issue is a proposal, not a change",
     "There is no diff to grade here: nothing is validated by running it, so the "
     "safety gate, the burden axes, and the auto-merge read do not apply."),
)


# The decision-ledger explainers (v0.7.3). The panel itself renders the
# decisions; what a settled row means, what a residual row means, and why a
# reserved-human row can never be closed here are said once, in the how-to
# card, instead of a paragraph above every ledger.
_HOWTO_SCOPING = (("scoping:residual", "A decision to make"),
                  ("scoping:settled", "Already settled"),
                  ("scoping:reserved", "Human-only rows"),
                  ("artifact:draft-adr", "draft ADR"),
                  ("artifact:de-stub", "DE stub"))


def build_howto_card(profile="pr", gate=False, g=None, chips=False, scoping=False,
                     uat=False):
    """The closed how-to card. `gate` adds the safety-gate paragraph only when
    this deck actually shows a gate, so the card never explains furniture the
    reader cannot see; `chips` adds the finding-chip glossary on the same
    terms, read from the glossary file so the wording stays normative; `uat`
    adds the "Seen running?" paragraph -- and with it the one gloss of the
    UAT acronym -- only when that card renders."""
    entries = (_HOWTO_PR if profile == "pr" else _HOWTO_ISSUE)
    if gate:
        entries = entries + _HOWTO_GATE
    if uat:
        entries = entries + _HOWTO_UAT
    if scoping and g is not None:
        for key, label in _HOWTO_SCOPING:
            cap = g.cap(key, "")
            if cap:
                entries = entries + ((label, cap),)
    if chips and g is not None:
        for prefix, words in _CHIP_KEYS:
            for w in words:
                cap = g.cap("%s:%s" % (prefix, w), "")
                if cap:
                    entries = entries + ((w, cap),)
    rows = "".join('<li><span class="h">%s</span><div class="d">%s</div></li>'
                   % (esc(k), esc(v))
                   for k, v in entries + _HOWTO_COMMON)
    return ('<details class="dd howto"><summary>How to read this page'
            '<span class="tag g-mute">first time here?</span></summary>'
            '<div class="body"><ul class="cov">%s</ul></div></details>' % rows)


def render_grounding_card(md, base, header_re, css_cls, title):
    """A visible grounding card (References / Predicted obstacles) built from a
    receipt body section: a plain intro paragraph plus the '- ' bullet lines,
    each sanitised and link-rendered. Returns '' if the section is absent."""
    raw = extract_section(md, header_re)
    if not raw:
        return ""
    intro_parts, items = [], []
    for line in raw.splitlines():
        s = line.strip()
        if not s:
            continue
        if s.startswith("- "):
            body = s[2:].strip()
            mlead = re.match(r"\*\*([^*]+)\*\*\s*(.*)$", body, re.DOTALL)
            if mlead:
                rest, _ = render_linked(mlead.group(2), base)
                items.append('<span class="refk">%s</span> %s'
                             % (esc(mlead.group(1)), rest))
            else:
                rest, _ = render_linked(body, base)
                items.append(rest)
        else:
            para, _ = render_linked(s, base)
            intro_parts.append(para)
    out = ['<section class="card grounding %s">' % css_cls]
    out.append('<h2>%s</h2>' % esc(title))
    if intro_parts:
        out.append('<p class="intro">%s</p>' % " ".join(intro_parts))
    if items:
        out.append('<ul>')
        out.extend('<li>%s</li>' % it for it in items)
        out.append('</ul>')
    out.append('</section>')
    return "".join(out)


def load_below_threshold(path):
    """Bullet lines of the report's '### Below threshold' section (the
    low-confidence findings the receipt filter held back -- deck-only, per
    design §9 as decided 2026-07). Fail-open: no path / unreadable file /
    absent section -> [] and the deck just lacks the card. The content is
    contributor-adjacent free text and is sanitised at render time like
    every finding."""
    if not path:
        return []
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError as exc:
        sys.stderr.write("render-deck: report not readable (%s); "
                         "skipping below-threshold card\n" % exc)
        return []
    m = re.search(r"^###\s+Below threshold\s*$(.*?)(?=^###\s|^---\s*$|\Z)",
                  text, re.MULTILINE | re.DOTALL)
    if not m:
        return []
    return [s.strip()[2:].strip() for s in m.group(1).splitlines()
            if s.strip().startswith("- ")]


def parse_footer(text):
    """Indentation parser for the bounded v1 schema: top-level scalars, the
    2-space nested maps (pinned / deterministic_checks / salvage), and lists
    of inline dicts (coverage / findings / salvage.parts)."""
    root = {}
    parent_key = None      # current top-level key holding a map or list
    deep_parent = None     # a nested map we are filling at indent 2
    deep_list_key = None   # a list key inside deep_parent (salvage.parts)
    for raw in text.splitlines():
        if not raw.strip():
            continue
        indent = len(raw) - len(raw.lstrip(" "))
        line = raw.strip()
        if indent == 0:
            deep_parent = None
            deep_list_key = None
            if line.endswith(":"):
                parent_key = line[:-1].strip()
                root[parent_key] = None  # children decide map vs list
            else:
                key, _, val = line.partition(":")
                parent_key = key.strip()
                root[parent_key] = _scalar(val)
        elif indent == 2 and parent_key is not None:
            if line.startswith("- "):
                item = line[2:].strip()
                val = _inline_dict(item) if item.startswith("{") else _scalar(item)
                if not isinstance(root.get(parent_key), list):
                    root[parent_key] = []
                root[parent_key].append(val)
                deep_parent = None
            elif line.endswith(":"):
                if not isinstance(root.get(parent_key), dict):
                    root[parent_key] = {}
                deep_parent = root[parent_key]
                deep_list_key = line[:-1].strip()
                deep_parent[deep_list_key] = None
            else:
                key, _, val = line.partition(":")
                if not isinstance(root.get(parent_key), dict):
                    root[parent_key] = {}
                root[parent_key][key.strip()] = _scalar(val)
                deep_parent = root[parent_key]
                deep_list_key = None
        elif indent >= 4 and deep_parent is not None and deep_list_key is not None:
            if line.startswith("- "):
                item = line[2:].strip()
                val = _inline_dict(item) if item.startswith("{") else _scalar(item)
                if not isinstance(deep_parent.get(deep_list_key), list):
                    deep_parent[deep_list_key] = []
                deep_parent[deep_list_key].append(val)
    return root


def enum_field(r, key, allowed, prefixes=()):
    """Read one OPTIONAL v0.7 enumerated footer field (category / tier /
    outcome / undo). Returns (known_value_or_None, display_string).

    Three ways to be absent -- key missing, `null`, `n-a` -- all give
    (None, ''), so a pre-v0.7 footer renders exactly as it did before.
    A value outside the enum never raises and is never silently dropped: it
    degrades to its own text (truncated, escaped by the caller), the same
    degrade-rather-than-hide rule the glossary follows. Prefix forms
    (`merge-after-<fix>`) classify by prefix and discard the trailing free
    text -- footer free text is never rendered (rules/injection-posture.md,
    §8.4)."""
    v = r.get(key)
    if v is None or isinstance(v, (bool, list, dict)):
        return None, ""
    raw = str(v).strip()
    if not raw or raw.lower() in ("null", "n-a", "none"):
        return None, ""
    low = raw.lower()
    if low in allowed:
        return low, low
    for p in prefixes:
        if low.startswith(p):
            return p, p
    return None, raw[:40]


def _num_subst(text, num):
    """Concretise the glossary's generic 'issue N' / 'pr N' placeholder with
    this item's number, so a decision line is runnable as written."""
    if not text or not num:
        return text
    return re.sub(r"\b(issue|pr|PR)\s+N\b", lambda m: "%s %s" % (m.group(1), num), text)


# --------------------------------------------------------------------------
# Glossary -- plain-language captions keyed by enumerated value.
# --------------------------------------------------------------------------

def load_glossary(path):
    g = {}
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        return g
    cur, cap, dec, in_dec = None, [], None, False

    def flush():
        if cur is not None:
            g[cur] = (" ".join(cap).strip(), dec)

    for line in text.splitlines():
        if line.startswith("### "):
            flush()
            cur, cap, dec, in_dec = line[4:].strip().lower(), [], None, False
        elif cur is not None:
            s = line.strip()
            if s.startswith("## ") or s == "---":
                flush()
                cur, cap, dec, in_dec = None, [], None, False
            elif s.startswith("→"):
                dec, in_dec = s[1:].strip(), True
            elif in_dec and s:          # continuation of a wrapped → line
                dec = (dec + " " + s).strip()
            elif s:
                cap.append(s)
    flush()
    return g


class Gloss:
    def __init__(self, table):
        self.t = table

    def cap(self, key, fallback=""):
        return self.t.get(key.lower(), (fallback, None))[0] or fallback

    def dec(self, key):
        return self.t.get(key.lower(), ("", None))[1]


# --------------------------------------------------------------------------
# HTML helpers
# --------------------------------------------------------------------------

def esc(s):
    """Escape TRUSTED text (our glossary / static strings). No hidden-char flag."""
    return html.escape(s or "")


def mono(s):
    t, _ = sanitize(s)
    return '<code>%s</code>' % t


CSS = """
:root{
  --paper:#eef1f5; --surface:#ffffff; --surface-2:#f5f7fa;
  --ink:#181d27; --ink-soft:#525c6b; --ink-faint:#7b8595;
  --line:#d8dee7; --line-soft:#e7ecf2;
  --accent:#38468f; --accent-ink:#38468f;
  --ok:#1f7a46; --ok-bg:#e4f2e9; --ok-line:#bfe0cd;
  --warn:#9a6410; --warn-bg:#faf0dc; --warn-line:#ecd3a1;
  --bad:#b22f22; --bad-bg:#fae7e4; --bad-line:#eebfb8;
  --info:#345a86; --info-bg:#e7eef7; --info-line:#c3d5ea;
  --shadow:0 1px 2px rgba(20,30,50,.06),0 8px 24px rgba(20,30,50,.06);
  --serif:"Iowan Old Style","Palatino Linotype",Palatino,Georgia,"Times New Roman",serif;
  --sans:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,Helvetica,Arial,sans-serif;
  --mono:ui-monospace,"SF Mono",Menlo,Consolas,"Liberation Mono",monospace;
}
@media (prefers-color-scheme:dark){
  :root{
    --paper:#0f131a; --surface:#171c25; --surface-2:#1d232e;
    --ink:#e8ecf3; --ink-soft:#aab4c2; --ink-faint:#7c8797;
    --line:#2b323d; --line-soft:#232a34;
    --accent:#aeb9ee; --accent-ink:#c2cbf3;
    --ok:#5cc487; --ok-bg:#16281e; --ok-line:#265238;
    --warn:#e0aa53; --warn-bg:#2b2213; --warn-line:#574321;
    --bad:#f0796b; --bad-bg:#2c1815; --bad-line:#5a2c26;
    --info:#8fb4e0; --info-bg:#152130; --info-line:#274058;
    --shadow:0 1px 2px rgba(0,0,0,.4),0 10px 30px rgba(0,0,0,.35);
  }
}
:root[data-theme="light"]{
  --paper:#eef1f5; --surface:#ffffff; --surface-2:#f5f7fa;
  --ink:#181d27; --ink-soft:#525c6b; --ink-faint:#7b8595;
  --line:#d8dee7; --line-soft:#e7ecf2; --accent:#38468f; --accent-ink:#38468f;
  --ok:#1f7a46; --ok-bg:#e4f2e9; --ok-line:#bfe0cd;
  --warn:#9a6410; --warn-bg:#faf0dc; --warn-line:#ecd3a1;
  --bad:#b22f22; --bad-bg:#fae7e4; --bad-line:#eebfb8;
  --info:#345a86; --info-bg:#e7eef7; --info-line:#c3d5ea;
}
:root[data-theme="dark"]{
  --paper:#0f131a; --surface:#171c25; --surface-2:#1d232e;
  --ink:#e8ecf3; --ink-soft:#aab4c2; --ink-faint:#7c8797;
  --line:#2b323d; --line-soft:#232a34; --accent:#aeb9ee; --accent-ink:#c2cbf3;
  --ok:#5cc487; --ok-bg:#16281e; --ok-line:#265238;
  --warn:#e0aa53; --warn-bg:#2b2213; --warn-line:#574321;
  --bad:#f0796b; --bad-bg:#2c1815; --bad-line:#5a2c26;
  --info:#8fb4e0; --info-bg:#152130; --info-line:#274058;
}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{
  margin:0; background:var(--paper); color:var(--ink);
  font-family:var(--sans); font-size:17px; line-height:1.6;
  -webkit-font-smoothing:antialiased;
}
.wrap{max-width:820px; margin:0 auto; padding:40px 22px 72px}
.eyebrow{
  font-size:12.5px; letter-spacing:.09em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:600; margin:0 0 12px;
}
.card{
  background:var(--surface); border:1px solid var(--line);
  border-radius:14px; box-shadow:var(--shadow);
}
/* Verdict hero */
.verdict{padding:30px 30px 26px; margin-bottom:18px; position:relative; overflow:hidden}
.verdict::before{content:""; position:absolute; inset:0 auto 0 0; width:6px}
.verdict.s-warn::before{background:var(--warn)}
.verdict.s-ok::before{background:var(--ok)}
.verdict.s-bad::before{background:var(--bad)}
.verdict.s-info::before{background:var(--info)}
.verdict h1{
  font-family:var(--serif); font-weight:600; font-size:33px; line-height:1.15;
  letter-spacing:-.01em; text-wrap:balance; margin:.1em 0 .35em;
}
.verdict .lede{font-size:18px; color:var(--ink-soft); margin:0; max-width:60ch}
.verdict .lede code{font-family:var(--mono); font-size:.86em; color:var(--ink)}
/* undo path — the highlighted decision line under an action outcome (RV-05) */
.verdict .undo{
  margin:18px 0 0; padding:11px 15px; border-radius:0 8px 8px 0;
  background:var(--info-bg); border-left:3px solid var(--info);
  font-size:15.5px; color:var(--ink); max-width:64ch;
}
.verdict .undo b{color:var(--info)}
.verdict .undo.u-warn{background:var(--warn-bg); border-left-color:var(--warn)}
.verdict .undo.u-warn b{color:var(--warn)}
.verdict .undo.u-bad{background:var(--bad-bg); border-left-color:var(--bad)}
.verdict .undo.u-bad b{color:var(--bad)}
.verdict .ctx{margin:14px 0 0; font-size:13.5px; color:var(--ink-faint)}
.verdict .ctx b{color:var(--ink-soft); font-weight:600}
.pinrow{
  display:flex; flex-wrap:wrap; gap:6px 18px; margin-top:22px;
  padding-top:16px; border-top:1px solid var(--line-soft);
  font-size:12.5px; color:var(--ink-faint);
}
.pinrow b{color:var(--ink-soft); font-weight:600}
.pinrow code{font-family:var(--mono); font-size:12px; color:var(--ink-soft)}
/* Up-front alert */
.alert{
  display:flex; gap:12px; padding:16px 18px; margin-bottom:18px;
  border-radius:12px; background:var(--warn-bg);
  border:1px solid var(--warn-line);
}
.alert .mark{color:var(--warn); font-size:20px; line-height:1.3; flex:none}
.alert p{margin:0; font-size:15.5px; color:var(--ink)}
.alert strong{color:var(--warn)}
.flagline{
  margin-bottom:18px; padding:12px 16px; border-radius:10px;
  background:var(--bad-bg); border:1px solid var(--bad-line);
  color:var(--bad); font-size:14px; font-weight:500;
}
/* Tiles */
.tiles{display:grid; grid-template-columns:repeat(3,1fr); gap:12px; margin-bottom:14px}
.tiles-5{grid-template-columns:repeat(auto-fit,minmax(132px,1fr))}
.tile{padding:16px 16px 15px; border-radius:12px}
.tile.t-ok{background:var(--ok-bg); border:1px solid var(--ok-line)}
.tile.t-warn{background:var(--warn-bg); border:1px solid var(--warn-line)}
.tile.t-bad{background:var(--bad-bg); border:1px solid var(--bad-line)}
.tile .k{font-size:12px; letter-spacing:.04em; text-transform:uppercase; color:var(--ink-faint); font-weight:600}
.tile .v{font-size:24px; font-weight:700; margin-top:4px; font-variant-numeric:tabular-nums}
.tile.t-ok .v{color:var(--ok)} .tile.t-warn .v{color:var(--warn)} .tile.t-bad .v{color:var(--bad)}
.tile .s{font-size:13px; color:var(--ink-soft); margin-top:2px}
/* Gate meter */
.meter{
  display:flex; align-items:center; gap:14px; flex-wrap:wrap;
  padding:14px 18px; margin-bottom:20px; border-radius:12px;
  background:var(--surface-2); border:1px solid var(--line-soft);
}
.meter .lab{font-size:12.5px; color:var(--ink-faint); font-weight:600; text-transform:uppercase; letter-spacing:.05em}
.dots{display:flex; gap:7px}
.dot{width:19px; height:19px; border-radius:50%; display:grid; place-items:center; font-size:12px; font-weight:700; color:#fff}
.dot.d-pass{background:var(--ok)} .dot.d-fail{background:var(--bad)} .dot.d-na{background:var(--ink-faint); opacity:.5}
.legend{font-size:12.5px; color:var(--ink-faint); margin-left:auto}
/* Decision — ONE card: the maintainer's recorded ruling (RP-18) where present,
   with the agent's recommendation-shaped line under it (v0.7.2 §4) */
.decision{padding:22px 24px; margin-bottom:22px; border:1px solid var(--accent); border-left-width:4px}
.decision h2{font-family:var(--serif); font-size:21px; font-weight:600; margin:0 0 8px}
.decision p{margin:0 0 8px; font-size:16px}
.decision .ruled-k{
  font-size:12.5px; letter-spacing:.05em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700; margin:0 0 6px;
}
.decision .agentline{
  margin:12px 0 0; padding-top:12px; border-top:1px solid var(--line-soft);
  font-size:14.5px; color:var(--ink-soft);
}
.decision .agentline b{color:var(--ink-soft); font-weight:600}
/* Next steps checklist */
.nextsteps{padding:22px 24px; margin-bottom:22px; border:1px solid var(--info-line); background:var(--info-bg)}
.nextsteps h2{font-family:var(--serif); font-size:21px; font-weight:600; margin:0 0 8px}
.nextsteps ul{margin:0; padding:0; list-style:none}
.nextsteps li{position:relative; padding:9px 0 9px 30px; border-top:1px solid var(--line-soft); font-size:15px}
.nextsteps li:first-child{border-top:0}
.nextsteps li::before{content:"\\2610"; position:absolute; left:2px; top:7px; color:var(--info); font-size:17px}
/* Section heading */
.sec-h{
  font-size:13px; letter-spacing:.08em; text-transform:uppercase; font-weight:700;
  color:var(--ink-faint); margin:30px 4px 12px;
}
/* Drill-downs */
details.dd{
  background:var(--surface); border:1px solid var(--line);
  border-radius:12px; margin-bottom:10px; overflow:hidden;
}
details.dd+details.dd{margin-top:0}
details.dd>summary{
  list-style:none; cursor:pointer; padding:16px 20px;
  display:flex; align-items:center; gap:12px; font-weight:600; font-size:16.5px;
}
details.dd>summary::-webkit-details-marker{display:none}
details.dd>summary::before{
  content:"\\203A"; font-size:20px; color:var(--ink-faint);
  transition:transform .15s ease; flex:none; width:14px;
}
details.dd[open]>summary::before{transform:rotate(90deg)}
details.dd>summary .tag{margin-left:auto; font-size:12px; font-weight:600; padding:2px 9px; border-radius:20px}
.tag.g-ok{background:var(--ok-bg); color:var(--ok); border:1px solid var(--ok-line)}
.tag.g-warn{background:var(--warn-bg); color:var(--warn); border:1px solid var(--warn-line)}
.tag.g-bad{background:var(--bad-bg); color:var(--bad); border:1px solid var(--bad-line)}
.tag.g-mute{background:var(--surface-2); color:var(--ink-faint); border:1px solid var(--line-soft)}
.dd .body{padding:2px 20px 20px; border-top:1px solid var(--line-soft)}
.dd .body>.intro{color:var(--ink-soft); font-size:15.5px; margin:14px 0 6px}
/* nested drill-down (e.g. minor/nit findings folded inside Findings) --
   deliberately quieter than a top-level .dd so nesting reads at a glance */
details.dd.sub{
  background:var(--surface-2); border:1px solid var(--line-soft);
  border-radius:10px; margin:14px 0 0; box-shadow:none;
}
details.dd.sub>summary{padding:11px 14px; font-size:14px; color:var(--ink-soft)}
details.dd.sub>summary::before{font-size:16px}
details.dd.sub .body{padding:2px 14px 14px}
/* check list */
.checks{list-style:none; margin:8px 0 0; padding:0}
.checks li{display:flex; gap:12px; padding:12px 0; border-top:1px solid var(--line-soft)}
.checks li:first-child{border-top:0}
.ci{flex:none; width:22px; height:22px; border-radius:50%; display:grid; place-items:center; font-size:13px; font-weight:700; color:#fff; margin-top:2px}
.ci.c-pass{background:var(--ok)} .ci.c-fail{background:var(--bad)} .ci.c-na{background:var(--ink-faint); opacity:.55}
.checks .name{font-weight:600; font-size:15px}
.checks .name .id{font-family:var(--mono); font-size:11.5px; color:var(--ink-faint); font-weight:500; margin-left:6px}
.checks .name .tag{margin-left:8px; font-size:11px; font-weight:600; padding:1px 8px; border-radius:20px; vertical-align:1px}
.checks .txt{font-size:14.5px; color:var(--ink-soft); margin-top:2px}
.decnote{
  margin-top:6px; font-size:14px; color:var(--ink); background:var(--warn-bg);
  border-left:3px solid var(--warn); padding:6px 12px; border-radius:0 6px 6px 0;
}
.decnote.d-bad{background:var(--bad-bg); border-left-color:var(--bad)}
/* the user acceptance card (v0.7.6, rules/uat.md) */
.uat>p{margin:6px 0 0; font-size:15.5px}
.uat .uatk{
  margin:0 0 6px; font-size:12px; letter-spacing:.05em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700;
}
.uat .uatd{color:var(--ink-soft); font-size:14.5px}
.uat .uatmeta{font-size:13.5px; color:var(--ink-faint)}
.uat .uatmeta code{font-family:var(--mono); font-size:12px; color:var(--ink-soft)}
/* coverage / human-only lists */
.cov{list-style:none; margin:6px 0 0; padding:0}
.cov li{padding:11px 0; border-top:1px solid var(--line-soft); font-size:15px}
.cov li:first-child{border-top:0}
.cov .h{font-weight:600}
.cov .never{color:var(--bad); font-weight:600; font-size:12.5px; text-transform:uppercase; letter-spacing:.03em}
.cov .open{color:var(--warn); font-weight:600; font-size:12.5px; text-transform:uppercase; letter-spacing:.03em}
.cov .d{color:var(--ink-soft); font-size:14.5px; margin-top:2px}
pre.receipt{
  margin:14px 0 0; padding:16px; border-radius:10px; background:var(--surface-2);
  border:1px solid var(--line-soft); overflow-x:auto;
  font-family:var(--mono); font-size:12.5px; line-height:1.55; color:var(--ink-soft);
  white-space:pre; -moz-tab-size:2; tab-size:2;
}
/* paste-ready drafts: one click selects the whole block (the deck is
   deliberately JS-free, so selection is the copy affordance) */
pre.receipt.paste{
  -webkit-user-select:all; user-select:all; cursor:copy; color:var(--ink);
}
.foot{margin-top:34px; padding-top:18px; border-top:1px solid var(--line); font-size:13px; color:var(--ink-faint)}
.foot .prov{display:grid; grid-template-columns:auto 1fr; gap:4px 14px; margin-bottom:14px}
.foot .prov dt{font-weight:600; color:var(--ink-soft)}
.foot .prov dd{margin:0; font-family:var(--mono); font-size:12px; color:var(--ink-soft); word-break:break-all}
.foot a{color:var(--accent-ink)}
/* grounding cards: References + Predicted obstacles (visible, not collapsed) */
.grounding{padding:22px 24px; margin-bottom:14px}
.grounding h2{font-family:var(--serif); font-size:20px; font-weight:600; margin:0 0 3px}
.grounding .intro{margin:0 0 10px; font-size:14px; color:var(--ink-soft)}
.grounding ul{list-style:none; margin:0; padding:0}
.grounding li{position:relative; padding:11px 0 11px 24px; border-top:1px solid var(--line-soft); font-size:15px}
.grounding li:first-child{border-top:0}
.grounding li::before{position:absolute; left:2px; top:12px; font-size:14px}
.grounding.g-ref li::before{content:"\\2192"; color:var(--info)}
.grounding.g-obs li::before{content:"\\25B8"; color:var(--warn)}
.grounding .refk{font-weight:600}
/* visible content cards (v0.7.2 §4 deck leanness): the findings and the
   paste-ready drafts are part of the visible spine, never behind a click */
.vcard{padding:22px 24px; margin-bottom:14px}
.vcard>h2{
  font-family:var(--serif); font-size:20px; font-weight:600; margin:0 0 4px;
  display:flex; align-items:center; gap:10px;
}
.vcard>h2 .tag{
  margin-left:auto; font-family:var(--sans); font-size:12px; font-weight:600;
  padding:2px 9px; border-radius:20px;
}
.vcard h3{
  font-size:12.5px; letter-spacing:.05em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700; margin:18px 0 0;
}
.vcard h3:first-of-type{margin-top:8px}
.vcard>.checks{margin-top:2px}
/* findings — the scan strip and the action-first cards (v0.7.3) */
.fstrip{display:flex; flex-wrap:wrap; gap:8px; margin:8px 0 2px; padding-bottom:14px; border-bottom:1px solid var(--line-soft)}
.fstrip a{
  display:inline-flex; align-items:center; gap:7px; text-decoration:none;
  padding:4px 11px; border-radius:20px; border:1px solid var(--line);
  background:var(--surface-2); color:var(--ink-soft); font-size:12.5px;
}
.fstrip .fid{font-family:var(--mono); font-size:11.5px; color:var(--ink-faint)}
.fstrip .sv{font-weight:700; text-transform:uppercase; letter-spacing:.04em; font-size:11px}
.fstrip .sv-hi{color:var(--bad)} .fstrip .sv-lo{color:var(--ink-faint)}
.fstrip .loc{font-family:var(--mono); font-size:11.5px}
.fstrip .one{color:var(--ok); font-weight:700}
ul.find{list-style:none; margin:0; padding:0}
ul.find>li{padding:18px 0; border-top:1px solid var(--line-soft)}
ul.find>li:first-child{border-top:0}
.fhead{display:flex; align-items:center; gap:9px; flex-wrap:wrap}
.fhead .id{font-family:var(--mono); font-size:12px; color:var(--ink-faint)}
.fhead .tag{font-size:11px; font-weight:600; padding:1px 8px; border-radius:20px}
.fsev{font-size:11.5px; font-weight:700; text-transform:uppercase; letter-spacing:.04em; padding:2px 9px; border-radius:5px}
.fsev.s-hi{background:var(--bad-bg); color:var(--bad); border:1px solid var(--bad-line)}
.fsev.s-lo{background:var(--surface-2); color:var(--ink-faint); border:1px solid var(--line-soft)}.fconf{display:inline-block;font-size:.72rem;letter-spacing:.02em;padding:.1rem .45rem;border-radius:999px;border:1px solid var(--line,#8886);margin-left:.35rem;vertical-align:middle}.fconf.c-high{color:var(--ok,#1a7f37);border-color:currentColor}.fconf.c-medium{color:var(--warn,#9a6700);border-color:currentColor}.fconf.c-low{color:var(--mute,#6b6b6b);border-color:currentColor;border-style:dashed}
.ftitle{font-size:16px; font-weight:600; margin:9px 0 0}
.fslots{display:grid; grid-template-columns:auto 1fr; gap:5px 16px; margin:11px 0 0; font-size:15px}
.fslots dt{
  font-size:11.5px; letter-spacing:.06em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700; padding-top:4px;
}
.fslots dd{margin:0; color:var(--ink)}
.fslots dd.loc{font-family:var(--mono); font-size:13.5px; word-break:break-all}
.fapply{margin:10px 0 0; font-size:14px; color:var(--ink-soft)}
.fapply b{font-size:11.5px; letter-spacing:.06em; text-transform:uppercase; color:var(--ink-faint); margin-right:8px}
.fnote{margin:8px 0 0; font-size:14px; color:var(--ink-soft)}
.plabel{
  font-size:11.5px; letter-spacing:.05em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700; margin:14px 0 -6px;
}
/* the decision ledger (D-13): the decisions themselves, not their machinery */
.grounding h3.ledger-h{
  font-size:11.5px; letter-spacing:.06em; text-transform:uppercase;
  color:var(--ink-faint); font-weight:700; margin:18px 0 2px;
}
.grounding .ledger-note{margin:14px 0 0; font-size:13.5px}
.grounding li .tag{margin-left:8px; font-size:11px; font-weight:600; padding:1px 8px; border-radius:20px}
.grounding li .open{
  color:var(--warn); font-weight:700; font-size:11px; text-transform:uppercase;
  letter-spacing:.04em; margin-right:8px;
}
/* the work log — what the run actually did, in order (v0.7.3) */
.wl{list-style:none; margin:6px 0 0; padding:0}
.wl li{display:flex; gap:12px; align-items:flex-start; padding:11px 0; border-top:1px solid var(--line-soft)}
.wl li:first-child{border-top:0}
.wl .act{
  flex:none; width:58px; padding-top:2px; font-size:11px; font-weight:700;
  letter-spacing:.05em; text-transform:uppercase; color:var(--ink-faint);
}
.wl .what{font-size:15px; font-weight:600}
.wl .ev{font-size:14px; color:var(--ink-soft); margin-top:2px}
.wl .rz{flex:none; margin-left:auto; font-size:11px; font-weight:600; padding:2px 9px; border-radius:20px}
.evid table, .evid .row{width:100%}
.evid h3+p.intro{margin:4px 0 0; font-size:14px; color:var(--ink-soft)}
.grounding a, .dd a, .nextsteps a, .decision a, .cov a, .vcard a{color:var(--accent-ink); text-underline-offset:2px}
:focus-visible{outline:2px solid var(--accent); outline-offset:2px; border-radius:4px}
@media (prefers-reduced-motion:reduce){*{transition:none!important}}
@media (max-width:560px){
  .tiles,.tiles-5{grid-template-columns:1fr} .verdict h1{font-size:27px}
  .wrap{padding:26px 15px 60px}
}
"""

STATE_WORD = {"pass": ("c-pass", "✓"), "fail": ("c-fail", "✗"), "n-a": ("c-na", "–")}
DOT_WORD = {"pass": ("d-pass", "✓"), "fail": ("d-fail", "✗"), "n-a": ("d-na", "–")}


# --------------------------------------------------------------------------
# "What I checked" -- the run's own evidence, rendered instead of buried
# --------------------------------------------------------------------------
# Everything below already lives in the internal evidence record: the work log
# (RP-20/RI-15), the anchor determination (RP-02), the security-vetting
# checklist (RP-04) and the self-attestation cross-check with its evidence
# column (RP-04a). Before v0.7.3 the deck rendered NONE of it -- the only
# check card was the seven-point dependency gate, which is `n-a` on a code
# change, so a maintainer reading a code PR's deck could not tell what the run
# had actually done. These are tables in the record; here they are rows.

_TABLE_ROW = re.compile(r"^\s*\|(.+)\|\s*$")
_TABLE_RULE = re.compile(r"^:?-{2,}:?$")

# Enumerated result words -> the badge they render as. Anything unrecognised
# renders as a neutral badge carrying the word itself: an unknown result is
# shown, never dropped and never upgraded to a pass.
_RES_OK = frozenset({"pass", "done", "yes", "covered", "verified-pass", "clear",
                     "matches"})
_RES_BAD = frozenset({"fail", "no", "verified-fail", "blocked", "differs"})
_RES_OPEN = frozenset({"not-run", "not run", "partial", "cannot-verify",
                       "not-covered", "not yet", "unknown", "skipped"})


def extract_table(md, header_re, level=r"#{2,4}"):
    """(header cells, data rows) of the first markdown table under a heading
    matching header_re, or ([], []) when the section or its table is absent.
    Stops at the next heading, so a section's sub-heading table (the
    self-attestation cross-check under the vetting checklist) is addressed by
    its own header instead of leaking into its parent's."""
    m = re.search(r"^" + level + r"\s+" + header_re + r"[^\n]*\n", md, re.MULTILINE)
    if not m:
        return [], []
    rows = []
    for line in md[m.end():].splitlines():
        s = line.strip()
        if s.startswith("#") or s.startswith("<!--") or s == "---":
            break
        mm = _TABLE_ROW.match(s)
        if mm:
            cells = [c.strip() for c in mm.group(1).split("|")]
            if cells and all(_TABLE_RULE.match(c) for c in cells if c):
                continue                      # the |---|---| rule row
            rows.append(cells)
        elif rows:
            break                             # blank line after the table ends it
    if not rows:
        return [], []
    return rows[0], [r for r in rows[1:] if any(c for c in r)]


def _res_badge(word):
    """An enumerated result word as its badge. The word itself is always the
    label -- a `not-run` row must read as not run, at a glance, forever
    (design v0.6 §8)."""
    w = re.split(r"[\s—–-]", (word or "").strip().lower(), maxsplit=1)[0] if word else ""
    full = (word or "").strip().lower()
    if full in _RES_OPEN or w in ("not", "cannot", "partial", "unknown", "skipped"):
        cls = "g-warn"
    elif full in _RES_OK or w in _RES_OK:
        cls = "g-ok"
    elif full in _RES_BAD or w in _RES_BAD:
        cls = "g-bad"
    else:
        cls = "g-mute"
    return '<span class="tag rz %s">%s</span>' % (cls, esc((word or "—").strip()))


def _wl_li(act, what_html, ev_html, result):
    """One evidence row. A `Verified` / `Result` cell that is a whole sentence
    (the anchor table writes "yes — repro steps run against the endpoint")
    would render as a pill the width of the card: the badge keeps the verdict
    word and the qualification drops into the evidence line, where sentences
    belong. Nothing is dropped."""
    res, tail = (result or "").strip(), ""
    m = re.match(r"^([\w-]+)\s*[—–-]\s*(.+)$", res, re.DOTALL)
    if m and len(res) > 18:
        res, tail = m.group(1), m.group(2).strip()
    if tail:
        ev_html = (ev_html + " · " + esc(tail)) if ev_html else esc(tail)
    return ('<li><span class="act">%s</span><div><div class="what">%s</div>%s</div>%s</li>'
            % (esc(act), what_html,
               ('<div class="ev">%s</div>' % ev_html) if ev_html else "",
               _res_badge(res)))


def _cells(row, n):
    """Row padded to n cells -- a short row is a malformed record line, not a
    reason to drop it."""
    return list(row[:n]) + [""] * max(0, n - len(row))


def build_evidence_card(md, g, base, checks, dep_gate, title="What I checked"):
    """The visible evidence card: the work log first (what the run actually
    ran, read and skipped, in order), then the anchor determination, the
    automated checks, the vetting checklist and the self-attestation
    cross-check. Returns '' when the record carries none of them, so a thin
    receipt grows no empty card."""
    blocks = []

    def lnk(s):
        h, _ = render_linked(s, base)
        return h

    hdr, rows = extract_table(md, r"Work log")
    if rows:
        items = []
        for row in rows:
            act, what, ev, res = _cells(row, 4)
            items.append(_wl_li(act or "step", lnk(what), lnk(ev), res))
        blocks.append(("The work log — in the order it happened", "".join(items)))

    hdr, rows = extract_table(md, r"Anchor")
    if rows:
        items = []
        for row in rows:
            kind, ref, verified = _cells(row, 3)
            items.append(_wl_li("anchor", lnk(ref) or esc(kind),
                                ("kind: " + esc(kind)) if (ref and kind) else "",
                                verified))
        blocks.append(("What this change is tied to", "".join(items)))

    if checks:
        rows_html = []
        for k in CHECK_ORDER:
            st = checks.get(k)
            if st not in ("pass", "fail", "n-a"):
                continue
            if st == "n-a":
                continue                      # an inapplicable check is not evidence
            label = g.cap("check:%s:label" % k, k.replace("_", " "))
            # The per-check glosses are written for the dependency-bump case
            # ("alongside the bump", "the lockfile"). On a code change the
            # check still ran and still counts as evidence, but its gloss
            # would describe a review that did not happen: label and result
            # only there.
            note = g.cap("check:%s:%s" % (k, st), "") if dep_gate else ""
            rows_html.append(_wl_li("check", esc(label), esc(note), st))
        if rows_html:
            blocks.append((
                "The automated checks that applied" if not dep_gate
                else "The dependency safety gate", "".join(rows_html)))

    hdr, rows = extract_table(md, r"Security-vetting checklist")
    if rows:
        items = []
        for row in rows:
            item, res = _cells(row, 2)
            if str(res).strip().lower() == "n-a":
                continue
            items.append(_wl_li("vetting", lnk(item), "", res))
        if items:
            blocks.append(("The security-vetting checklist", "".join(items)))

    hdr, rows = extract_table(md, r"Self-attestation cross-check")
    if rows:
        items = []
        for row in rows:
            item, claimed, verified, evidence = _cells(row, 4)
            ev = evidence
            if claimed:
                ev = ("contributor ticked: %s%s" % (claimed, (" · " + evidence) if evidence else ""))
            items.append(_wl_li("claim", lnk(item), lnk(ev), verified))
        blocks.append(("What the contributor claimed, re-derived from the diff",
                       "".join(items)))

    if not blocks:
        return ""
    out = ['<section class="card vcard evid"><h2>%s'
           '<span class="tag g-mute">this run</span></h2>' % esc(title)]
    for h3, body in blocks:
        out.append('<h3>%s</h3><ul class="wl">%s</ul>' % (esc(h3), body))
    out.append('</section>')
    return "".join(out)


# --------------------------------------------------------------------------
# "Seen running?" -- the user acceptance card (v0.7.6, rules/uat.md)
# --------------------------------------------------------------------------
# Rendered from the footer's optional `uat:` block (RP-22) only; the visible
# `### User acceptance` table supplies the expectation rows the card lists
# (UA-10). Absent block, or `gate: n-a`: no card, no hold line, no qualifier --
# the deck renders exactly as it did before v0.7.6.

def uat_state(r, head_sha):
    """The `uat:` block read into what the deck needs, or None when the block
    is absent or its gate is `n-a`. Ratchets only (UA-11, TR-09): a gate
    outside the enum reads as `required`, a status outside it as not passed,
    and `passed` satisfies the gate only when `at_sha` is a full SHA equal to
    the reviewed head (UA-03) -- a pass anywhere else is stale."""
    u = r.get("uat")
    if not isinstance(u, dict):
        return None
    gate_raw = str(u.get("gate") or "").strip().lower()
    if gate_raw == "n-a":
        return None
    gate = gate_raw if gate_raw in UAT_GATES else "required"
    status_raw = str(u.get("status") or "").strip().lower()
    status = status_raw if status_raw in UAT_STATUSES else ""
    by = str(u.get("by") or "").strip().lower()
    by = by if by in UAT_BY else ""
    at = str(u.get("at_sha") or "").strip().lower()
    at = at if _SHA40.match(at) else ""
    head = str(head_sha or "").strip().lower()
    at_head = bool(at) and at == head
    ran = status in ("passed", "failed", "not-reached") and bool(by)

    def _count(k):
        try:
            return max(0, int(str(u.get(k))))
        except (TypeError, ValueError):
            return None
    satisfied = gate == "required" and status == "passed" and at_head
    return {
        "gate": gate, "gate_raw": gate_raw or "missing",
        "status": status, "status_raw": status_raw or "missing",
        "by": by, "at": at, "at_head": at_head, "ran": ran,
        "stale": ran and bool(at) and not at_head,
        # The runtime qualifier narrows the caveat only on current evidence: a
        # UAT that looked at the screens at THIS head and reported what it saw.
        "seen": status in ("passed", "failed") and bool(by) and at_head,
        "hold": gate == "required" and not satisfied,
        "failed": status == "failed" and at_head,
        "expectations": _count("expectations"), "differs": _count("differs"),
    }


def uat_hold_line(u, g):
    """The decision card's one line while a required UAT is unmet (UA-03)."""
    if not u or not u["hold"]:
        return ""
    if u["failed"]:
        return ("Seen running at this version, and something differed from what "
                "was expected — the merge waits until that is resolved.")
    return g.cap("uat:hold", "") or ("Not yet seen running at this version — the "
                                     "merge should wait until it has been.")


def docs_state(r):
    """The v0.8 `docs:` block (RP-23) read into what the deck needs, or None
    when the block is absent or its surface is `none`. A surface outside the
    enum is kept as raw text and rendered as unrecognised (degrade, never
    hide); routes are plain identifiers and are escaped like every other
    footer value."""
    d = r.get("docs")
    if not isinstance(d, dict):
        return None
    raw = str(d.get("surface") or "").strip().lower()
    if raw in ("", "none"):
        return None
    routes = d.get("routes")
    if isinstance(routes, str):
        routes = [x.strip() for x in routes.strip("[]").split(",") if x.strip()]
    elif not isinstance(routes, list):
        routes = []
    routes = [str(x).strip() for x in routes if str(x).strip()][:6]
    try:
        pages = max(0, int(str(d.get("pages_changed"))))
    except (TypeError, ValueError):
        pages = 0
    return {"surface": raw if raw in DOCS_SURFACES else "", "raw": raw,
            "routes": routes, "pages": pages}


def docs_line(d, g):
    """The decision card's one documentation line (DS-05): the glossed surface
    plus the routes it named. Never a hold (DS-04)."""
    if not d:
        return ""
    if d["surface"]:
        cap = g.cap("docs:surface:%s" % d["surface"], "") or \
            ("Documentation surface: %s" % d["surface"])
    else:
        cap = ("Documentation surface recorded as \u201c%s\u201d, which this view does not "
               "recognise" % d["raw"][:40])
    if d["routes"]:
        cap += " \u2014 " + ", ".join(d["routes"])
    return cap


def build_uat_card(u, md, g, base):
    """'Seen running?' -- the gate in plain words, the status, who ran it and
    at which head, the counts, and the screens it looked at. Every figure
    comes from the enumerated footer block; the expectation rows come from the
    visible RP-22 table and are contributor-adjacent (sources may quote the PR
    body, verdict lines describe contribution output, UA-08), so each cell is
    sanitised and link-rendered like every body section."""
    if not u:
        return ""
    gate, status = u["gate"], u["status"]
    if u["hold"]:
        tag = ("g-bad", "merge waits") if u["failed"] else ("g-warn", "merge waits")
    elif gate == "required":
        tag = ("g-ok", "seen at this version")
    else:
        tag = ("g-mute", "suggested")
    out = ['<section class="card vcard uat"><h2>Seen running?'
           '<span class="tag %s">%s</span></h2>' % tag]
    out.append('<p class="uatk">user acceptance (UAT)</p>')
    gcap = g.cap("uat:gate:%s" % gate, "") or ("Gate recorded as “%s”" % u["gate_raw"][:40])
    if u["gate_raw"] not in UAT_GATES:
        gcap += (" (recorded as “%s”, which this view does not recognise — read as "
                 "required)" % u["gate_raw"][:40])
    out.append('<p><b>%s</b></p>' % esc(gcap))
    gdec = g.dec("uat:gate:%s" % gate)
    if gdec:
        out.append('<p class="uatd">%s</p>' % esc(gdec))
    if gate == "required" or status not in ("", "n-a"):
        scap = (g.cap("uat:status:%s" % status, "") if status else "") or \
            ("Status recorded as “%s” — not a pass" % u["status_raw"][:40])
        out.append('<p><b>Status:</b> %s</p>' % esc(scap))
        if u["stale"]:
            sdec = g.dec("uat:stale") or ("The change has moved on since it was looked "
                                          "at, so that result no longer counts.")
            out.append('<p class="decnote">%s</p>' % esc(sdec))
        else:
            sdec = g.dec("uat:status:%s" % status) if status else ""
            if sdec:
                out.append('<p class="uatd">%s</p>' % esc(sdec))
        if u["ran"] and not u["at"]:
            out.append('<p class="decnote">No commit was recorded for this run, so it '
                       'cannot count for the version being merged.</p>')
    if u["by"]:
        out.append('<p class="uatd">%s</p>'
                   % esc(g.cap("uat:by:%s" % u["by"], "Run by the %s." % u["by"])))
    elif gate == "required":
        out.append('<p class="uatd">Nobody has run it yet.</p>')
    meta = []
    if u["at"]:
        meta.append("at commit <code>%s</code>%s"
                    % (_short(u["at"]), "" if u["at_head"] else " — not the reviewed commit"))
    if u["expectations"] is not None:
        meta.append("%d expectation%s" % (u["expectations"],
                                          "" if u["expectations"] == 1 else "s"))
    if u["differs"] is not None and (u["differs"] or status in ("passed", "failed")):
        meta.append("%d differed" % u["differs"])
    if meta:
        out.append('<p class="uatmeta">%s</p>' % " · ".join(meta))

    hdr, rows = extract_table(md, r"User acceptance")
    if rows:
        items = []
        for row in rows:
            uid, screen, state, expected, source, verdict, evidence = _cells(row, 7)
            what, _ = render_linked(screen or uid, base)
            bits = []
            for label, val in (("state", state), ("expected", expected),
                               ("source", source), ("evidence", evidence)):
                if val:
                    h, _ = render_linked(val, base)
                    bits.append("%s: %s" % (label, h))
            items.append(_wl_li(uid or "screen", what, " · ".join(bits), verdict))
        out.append('<h3>%s</h3><ul class="wl">%s</ul>'
                   % ("The screens it looked at" if u["ran"]
                      else "What should be seen, screen by screen", "".join(items)))
    out.append('</section>')
    return "".join(out)


# --------------------------------------------------------------------------
# Findings -- the L-33 structure, recovered from the receipt's visible text
# --------------------------------------------------------------------------
# `rules/lanes.md` L-33 fixes what every finding carries: file / line /
# severity / canon citation / impact / ask / suggested comment, plus L-33a's
# drafted `suggestion` block and its one-line apply path. The receipt writes
# those as labelled lines. Before v0.7.3 the deck dumped the whole run into
# one paragraph, so a maintainer could not see WHAT to change or WHERE
# without reading prose -- and the inline-backtick pass mangled the
# ```suggestion fence, destroying the one-click block it exists to carry.
# Here the labels are parsed back out; each gets its own slot, and the fenced
# blocks are rendered verbatim as paste-ready text.

_F_KEY = {
    "impact": "impact",
    "ask": "ask",
    "disposition hint": "disposition",
    "scope": "scope",
    "suggested comment": "comment",
    "apply path": "apply",
}
_F_LABEL_RE = re.compile(
    r"^\s*(Impact|Ask|Disposition hint|Scope|Suggested comment|Apply path)\s*:\s*(.*)$",
    re.IGNORECASE)
_F_WHERE_RE = re.compile(r"^\s*`([^`]+)`\s*(?:[—–-]\s*)?")
# A location is a plain in-repo path plus a line (or line range). No `..`
# segment, no leading slash: the deck builds a blob URL out of this, and a
# traversal-shaped path would build a link to somewhere the finding is not.
_LOC_RE = re.compile(
    r"^(?!.*\.\.)([A-Za-z0-9_][A-Za-z0-9._/+-]*):(\d+)(?:[-–](\d+))?$")
_SHA_RE = re.compile(r"^[0-9a-f]{7,40}$")


def parse_finding_body(raw):
    """One finding's L-33 free text -> its labelled slots.

    Everything the parser does not recognise stays in `title` or `notes`, and
    an unclaimed fenced block lands in `extra` -- the deck never silently
    drops a line of the record it was rendered from. Returns a dict; a receipt
    written before the labels existed (or a terse finding) yields `title` only,
    which renders exactly as it did before."""
    slots = {"where": "", "title": "", "impact": "", "ask": "", "disposition": "",
             "scope": "", "comment": "", "apply": "", "suggestion": "",
             "suggestion_where": "", "followup": "", "notes": "", "extra": []}
    lines = (raw or "").splitlines()
    cur, pending, i, n = "title", None, 0, len(lines)
    while i < n:
        s = lines[i].strip()
        if _FENCE.match(s):
            buf, i = [], i + 1
            while i < n and not _FENCE.match(lines[i].strip()):
                buf.append(lines[i])
                i += 1
            i += 1                              # step past the closing fence
            block = "\n".join(buf).strip("\n")
            if pending == "suggestion" and not slots["suggestion"]:
                slots["suggestion"] = block
            elif pending == "followup" and not slots["followup"]:
                slots["followup"] = block
            elif block:
                slots["extra"].append(block)
            pending, cur = None, "notes"
            continue
        low = s.lower()
        if low.startswith("suggested change"):
            # the marker line names the target: "... on `file:line`:"
            ticks = re.findall(r"`([^`]+)`", s)
            if ticks:
                slots["suggestion_where"] = ticks[-1].strip()
            pending, cur = "suggestion", "notes"
            i += 1
            continue
        if low.startswith("drafted follow-up issue"):
            pending, cur = "followup", "notes"
            i += 1
            continue
        m = _F_LABEL_RE.match(lines[i])
        if m:
            cur = _F_KEY[m.group(1).strip().lower()]
            slots[cur] = m.group(2).strip()
            i += 1
            continue
        if s and cur:
            slots[cur] = (slots[cur] + " " + s).strip() if slots[cur] else s
        i += 1
    m = _F_WHERE_RE.match(slots["title"])
    if m and _LOC_RE.match(m.group(1).strip()):
        slots["where"] = m.group(1).strip()
        slots["title"] = slots["title"][m.end():].strip()
    if not slots["where"] and _LOC_RE.match(slots["suggestion_where"] or ""):
        slots["where"] = slots["suggestion_where"].strip()
    return slots


def where_link(where, head_sha, base):
    """`path:line` -> a click-through blob link pinned to the REVIEWED head SHA
    (`rules/canon-map.md`'s link rule: agent-constructable targets only, built
    from the canon:repo base plus validated parts -- never a URL lifted from
    contributor text). Returns '' unless the location parses as a plain repo
    path with a line number and the pinned head SHA is a real SHA, so a
    resumed or SHA-less record simply renders the location as text."""
    m = _LOC_RE.match((where or "").strip())
    if not m or not _SHA_RE.match(str(head_sha or "").strip()):
        return ""
    url = "%sblob/%s/%s#L%s" % (base, str(head_sha).strip(), m.group(1), m.group(2))
    if m.group(3):
        url += "-L%s" % m.group(3)
    return url if _url_allowed(url, base) else ""


def _paste_block(label, raw):
    """A labelled, verbatim, click-to-select block (the deck is JS-free, so
    `user-select:all` IS the copy affordance). Sanitised and escaped -- these
    quote contributor-adjacent text, and paste fidelity beats pretty."""
    txt, hidden = sanitize(raw)
    flag = ('<div class="flagline">⚠ Hidden characters were found in this block '
            'and removed before display.</div>' if hidden else "")
    return ('<div class="plabel">%s</div>%s<pre class="receipt paste">%s</pre>'
            % (esc(label), flag, txt))


def _fid_anchor(fid):
    return re.sub(r"[^A-Za-z0-9-]", "", str(fid or "F"))[:16] or "F"


def build_finding_li(f, ftext_map, g, base, head_sha):
    """One finding as an action-first card: what it is, WHERE, what to change,
    why it matters, then the paste-ready blocks and the apply path (L-33a).
    Severity / scope / disposition ride as chips -- their glosses live once in
    'How to read this page' instead of once per finding."""
    fid = str(f.get("id", "F"))
    sev = str(f.get("severity", "minor"))
    disp = str(f.get("disposition", "")).strip().lower()
    scope = str(f.get("scope", "")).strip().lower()
    p = parse_finding_body(ftext_map.get(fid.replace(" ", "").upper(), ""))
    title = p["title"] or g.cap("severity:" + sev, "")
    lo = sev.lower() in LOW_SEVERITIES

    chips = ['<span class="fsev %s">%s</span>' % ("s-lo" if lo else "s-hi", esc(sev.title())),
             '<span class="id">%s</span>' % esc(fid)]
    # v0.8 (rules/confidence.md CF-14): the derived confidence rides beside
    # the severity, with its two readings as the hover text. A blocking or
    # major finding below high confidence is marked as needing a human check
    # rather than as something that blocks (CF-04/CF-05).
    conf = str(f.get("confidence", "") or "").strip().lower()
    if conf in ("high", "medium", "low"):
        ev = str(f.get("evidence", "") or "").strip().lower()
        fa = str(f.get("fairness", "") or "").strip().lower()
        basis = " · ".join(x for x in (("evidence: " + ev) if ev else "",
                                       ("fairness: " + fa) if fa else "") if x)
        chips.append('<span class="fconf c-%s" title="%s">confidence %s</span>'
                     % (conf, esc(basis), esc(conf)))
        if not lo and conf != "high":
            chips.append('<span class="tag g-mute" title="rules/confidence.md CF-04: '
                         'below high confidence a blocking or major finding does not hold '
                         'the merge on its own; it is a check for a maintainer to run">'
                         'needs a human check — does not block</span>')
    # in-scope is the unremarkable default and gets no chip; follow-up /
    # pre-existing are the cases worth flagging as not this change's problem
    if scope and scope != "in-scope":
        chips.append('<span class="tag g-mute" title="%s">%s</span>'
                     % (esc(g.cap("scope:" + scope, "")), esc(scope)))
    if disp:
        chips.append('<span class="tag g-mute" title="%s">%s</span>'
                     % (esc(g.cap("disposition:" + disp, "")), esc(disp)))
    if p["suggestion"]:
        chips.append('<span class="tag g-ok">one-click apply</span>')

    out = ['<li class="f" id="%s">' % _fid_anchor(fid),
           '<div class="fhead">%s</div>' % "".join(chips)]
    if title:
        t_html, _ = render_linked(title, base)
        out.append('<p class="ftitle">%s</p>' % t_html)

    rows = []
    if p["where"]:
        url = where_link(p["where"], head_sha, base)
        loc = esc(p["where"])
        rows.append(("where", '<a href="%s">%s</a>' % (html.escape(url, quote=True), loc)
                     if url else loc, "loc"))
    if p["ask"]:
        h, _ = render_linked(p["ask"], base)
        rows.append(("change", h, ""))
    if p["impact"]:
        h, _ = render_linked(p["impact"], base)
        rows.append(("why", h, ""))
    if rows:
        out.append('<dl class="fslots">')
        for k, v, cls in rows:
            out.append('<dt>%s</dt><dd%s>%s</dd>'
                       % (esc(k), (' class="%s"' % cls) if cls else "", v))
        out.append('</dl>')

    if p["suggestion"]:
        tgt = p["suggestion_where"] or p["where"]
        out.append(_paste_block(
            "replacement for %s — click to select" % tgt if tgt
            else "the replacement — click to select", p["suggestion"]))
    if p["apply"]:
        h, _ = render_linked(p["apply"], base)
        out.append('<p class="fapply"><b>apply</b> %s</p>' % h)
    if p["comment"]:
        out.append('<details class="dd sub"><summary>The words to send'
                   '<span class="tag g-mute">paste-ready</span></summary>'
                   '<div class="body">%s</div></details>'
                   % _paste_block("drafted comment for this finding — click to select",
                                  p["comment"]))
    if p["followup"]:
        out.append('<details class="dd sub"><summary>Drafted follow-up issue'
                   '<span class="tag g-mute">you file it</span></summary>'
                   '<div class="body">%s</div></details>'
                   % _paste_block("drafted issue — click to select", p["followup"]))
    for blk in p["extra"]:
        out.append(_paste_block("from the record — click to select", blk))
    if p["notes"]:
        h, _ = render_linked(p["notes"], base)
        out.append('<p class="fnote">%s</p>' % h)
    out.append('</li>')
    return "".join(out)


def build_finding_strip(findings, ftext_map, base):
    """The scan strip: one chip per finding, highest severity first, each
    linking to its card below. Every finding appears here -- including the
    minor ones folded into the sub-card -- so the strip is the complete
    picture at a glance, and a one-click-appliable finding is visible as one
    without opening anything."""
    if len(findings) < 2:
        return ""
    chips = []
    for f in findings:
        fid = str(f.get("id", "F"))
        sev = str(f.get("severity", "minor"))
        p = parse_finding_body(ftext_map.get(fid.replace(" ", "").upper(), ""))
        loc = p["where"].rsplit("/", 1)[-1] if p["where"] else ""
        chips.append(
            '<a href="#%s"><span class="fid">%s</span>'
            '<span class="sv %s">%s</span>%s%s</a>'
            % (_fid_anchor(fid), esc(fid),
               "sv-lo" if sev.lower() in LOW_SEVERITIES else "sv-hi", esc(sev),
               ('<span class="loc">%s</span>' % esc(loc)) if loc else "",
               '<span class="one" title="a one-click replacement is drafted">⚡</span>'
               if p["suggestion"] else ""))
    return '<div class="fstrip">%s</div>' % "".join(chips)


def build_findings_body(findings, ftext_map, g, base, head_sha, filtered=0):
    """The findings card's inner HTML: scan strip, the blocking/major cards
    inline, the minor/nit cards in the one nested sub-card that survives
    (`rules/lanes.md` L-33). A finding carrying an unknown severity word counts
    as high -- an unrecognised label must never be the reason something stays
    folded."""
    if not findings:
        return ('<p>No issues were raised in the lines this change touches.%s</p>'
                % ("" if filtered <= 0 else " (%d low-signal note%s were filtered out.)"
                   % (filtered, "" if filtered == 1 else "s")))
    hi = [f for f in findings if str(f.get("severity", "")).lower() not in LOW_SEVERITIES]
    lo = [f for f in findings if str(f.get("severity", "")).lower() in LOW_SEVERITIES]
    out = [build_finding_strip(hi + lo, ftext_map, base)]
    if hi:
        out.append('<ul class="find">')
        out.extend(build_finding_li(f, ftext_map, g, base, head_sha) for f in hi)
        out.append('</ul>')
    if lo:
        out.append('<details class="dd sub"><summary>Minor findings'
                   '<span class="tag g-mute">%d</span></summary><div class="body">'
                   '<ul class="find">' % len(lo))
        out.extend(build_finding_li(f, ftext_map, g, base, head_sha) for f in lo)
        out.append('</ul></div></details>')
    return "".join(out)


# --------------------------------------------------------------------------
# Receipt footer v3 (templates/receipt-pr.md RP-24..RP-27, RI-16..RI-18).
# Every block is optional and additive; a v1 or v2 footer never reaches this
# code (read_v3 returns None unless the marker is :v3), so those decks render
# byte-for-byte as before. A v3 footer is validated STRICTLY from its raw text,
# line by line -- not from parse_footer's dict, which silently drops a
# continuation line and keeps a comma part that has no colon. The footer is
# enumerated fields only: any value outside its closed vocabulary, or any
# free text, fails closed with a one-line reason.
# --------------------------------------------------------------------------
V3_PASSES = ("anchor", "quality", "security", "tests")
V3_AGENTS = ("inline", "subagent", "codex-subagent", "mixed")
V3_REVIEW_STATUS = ("open", "parked", "design-pending", "decided", "merged")
V3_DOC_STATUS = ("Draft", "Proposed", "Accepted", "Rejected", "Superseded",
                 "Withdrawn", "Unknown")
V3_IC_STATES = ("open", "closed-by-push", "closed-by-decision")
V3_RAISED_BY = ("contributor", "maintainer", "agent", "canon-rule")
V3_ANSWERS = ("accepted", "adjusted", "overridden", "deferred")
V3_IC_KEYS = ("id", "document", "anchor", "doc_status", "canon_commit", "state", "first_head")
V3_RL_KEYS = ("id", "raised_by", "answer", "date")
V3_TOP = ("reviewed_at", "method", "review_status", "supersedes", "since_last",
          "inconsistencies", "rulings")
_V3_AT = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$")
_V3_DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_V3_DOC = re.compile(r"^[A-Za-z0-9._][A-Za-z0-9._/-]*$")
_V3_ANCHOR = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
_V3_PART = re.compile(r"^([a-z_]+):\s+([^\s,{}\[\]]+)$")

IC_STATE_CAP = {
    "open": ("Open", "g-mute",
             "Open at the head this record reviewed."),
    "closed-by-push": ("Closed by a push", "g-ok",
                       "Closed by a push: a later head no longer does what the stated "
                       "text does not say."),
    "closed-by-decision": ("Closed by a decision", "g-ok",
                           "Closed by a decision: the pulled record shows a decision "
                           "that changes the stated text."),
}


def _v3_fail(msg):
    raise ValueError("malformed receipt:v3 footer: " + msg)


def footer_version(md):
    m = re.search(r"<!--\s*lq-maintainer-agent:receipt:v([123])\s*\n", md)
    return int(m.group(1)) if m else 0


def _v3_valid_date(s, fmt):
    import datetime
    try:
        datetime.datetime.strptime(s, fmt)
        return True
    except ValueError:
        return False


def _v3_tuple(line, keys, where):
    """One `{key: value, ...}` tuple on ONE line, exactly the named keys, every
    value a single token (no spaces, so no prose can ride in it)."""
    s = line.strip()
    if not (s.startswith("{") and s.endswith("}")):
        _v3_fail("%s must be one {key: value, ...} tuple on a single line" % where)
    out = {}
    for part in s[1:-1].split(","):
        m = _V3_PART.match(part.strip())
        if not m:
            _v3_fail("%s has a part that is not `key: single-token` (free text is "
                     "not allowed in the footer): %r" % (where, part.strip()[:40]))
        if m.group(1) in out:
            _v3_fail("%s repeats the key %s" % (where, m.group(1)))
        out[m.group(1)] = m.group(2)
    if sorted(out) != sorted(keys):
        _v3_fail("%s must carry exactly the keys %s" % (where, ", ".join(keys)))
    return out


def _v3_enum(val, allowed, where):
    if val not in allowed:
        _v3_fail("%s is not one of %s: %r" % (where, "|".join(allowed), val[:40]))
    return val


def _v3_sha(val, where, issue, allow_null=False):
    if _SHA40.match(val):
        return val
    if allow_null and val == "null":
        return None
    if issue and val == "n-a":
        return None
    _v3_fail("%s must be a 40-hex SHA%s: %r"
             % (where, " or null" if allow_null else "", val[:40]))


def read_v3(md):
    """The v3 blocks of a `receipt:v3` footer, validated, or None for any other
    marker. Raises ValueError (clear one-line reason) on a malformed block.
    Keys absent from the footer are absent from the result: "absent" means the
    run predates v0.9, and is never read as "none found"."""
    if footer_version(md) != 3:
        return None
    text = extract_footer(md) or ""
    issue = bool(re.search(r"^profile:\s*issue\s*$", text, re.MULTILINE))
    groups, cur = {}, None
    for raw in text.splitlines():
        if not raw.strip():
            continue
        indent = len(raw) - len(raw.lstrip(" "))
        if indent == 0:
            key, _, val = raw.strip().partition(":")
            cur = key.strip()
            if cur in V3_TOP:
                if cur in groups:
                    _v3_fail("%s appears twice" % cur)
                groups[cur] = (val.strip(), [])
        elif cur in V3_TOP:
            groups[cur][1].append(raw.strip())
    out = {}
    for key in ("reviewed_at", "review_status", "supersedes", "since_last"):
        if key in groups and groups[key][1]:
            _v3_fail("%s takes a single-line value" % key)
    if "reviewed_at" in groups:
        v = groups["reviewed_at"][0]
        if not _V3_AT.match(v) or not _v3_valid_date(v, "%Y-%m-%dT%H:%M:%SZ"):
            _v3_fail("reviewed_at must be a UTC ISO 8601 time to the second "
                     "(YYYY-MM-DDTHH:MM:SSZ): %r" % v[:40])
        out["reviewed_at"] = v
    if "review_status" in groups:
        out["review_status"] = _v3_enum(groups["review_status"][0], V3_REVIEW_STATUS,
                                        "review_status")
    if "supersedes" in groups:
        out["supersedes"] = _v3_sha(groups["supersedes"][0], "supersedes", issue, True)
    if "since_last" in groups:
        t = _v3_tuple(groups["since_last"][0], ("prior_head", "section"), "since_last")
        out["since_last"] = {
            "prior_head": _v3_sha(t["prior_head"], "since_last.prior_head", issue, True),
            "section": _v3_enum(t["section"], ("present", "absent"), "since_last.section")}
    if "method" in groups:
        val, kids = groups["method"]
        if val:
            _v3_fail("method must be a block of indented keys")
        meth = {}
        for line in kids:
            k, _, v = line.partition(":")
            k, v = k.strip(), v.strip()
            if k in meth:
                _v3_fail("method.%s appears twice" % k)
            if k == "passes":
                if not (v.startswith("[") and v.endswith("]")):
                    _v3_fail("method.passes must be an inline list")
                items = [x.strip() for x in v[1:-1].split(",") if x.strip()]
                for it in items:
                    _v3_enum(it, V3_PASSES, "method.passes entry")
                if len(set(items)) != len(items):
                    _v3_fail("method.passes repeats a pass")
                meth[k] = items
            elif k == "agent":
                meth[k] = _v3_enum(v, V3_AGENTS, "method.agent")
            elif k == "time_cap_minutes":
                if v == "null":
                    meth[k] = None
                elif re.match(r"^[1-9]\d{0,3}$", v):
                    meth[k] = int(v)
                else:
                    _v3_fail("method.time_cap_minutes must be a whole number or null: %r"
                             % v[:40])
            else:
                _v3_fail("method has an unknown key: %r" % k[:40])
        out["method"] = meth
    for key, keys in (("inconsistencies", V3_IC_KEYS), ("rulings", V3_RL_KEYS)):
        if key not in groups:
            continue
        val, kids = groups[key]
        if val == "[]" and not kids:
            out[key] = []
            continue
        if val:
            _v3_fail("%s must be `[]` or a list of one-line tuples" % key)
        rows, ids = [], set()
        for line in kids:
            if not line.startswith("- "):
                _v3_fail("%s holds only `- {...}` entries, one per line" % key)
            t = _v3_tuple(line[2:], keys, "%s entry" % key)
            if t["id"] in ids:
                _v3_fail("%s repeats the id %s" % (key, t["id"]))
            ids.add(t["id"])
            if key == "inconsistencies":
                if not re.match(r"^IC-\d{1,4}$", t["id"]):
                    _v3_fail("inconsistency id must look like IC-1: %r" % t["id"][:20])
                d = t["document"]
                if not _V3_DOC.match(d) or ".." in d or "--" in d:
                    _v3_fail("inconsistency document must be a plain repo path: %r" % d[:60])
                if not _V3_ANCHOR.match(t["anchor"]):
                    _v3_fail("inconsistency anchor must be a lower-case slug "
                             "([a-z0-9-]+, no `--`): %r" % t["anchor"][:40])
                _v3_enum(t["doc_status"], V3_DOC_STATUS, "inconsistency doc_status")
                _v3_sha(t["canon_commit"], "inconsistency canon_commit", False)
                _v3_enum(t["state"], V3_IC_STATES, "inconsistency state")
                t["first_head"] = _v3_sha(t["first_head"], "inconsistency first_head", issue)
            else:
                if not re.match(r"^RL-\d{1,4}$", t["id"]):
                    _v3_fail("ruling id must look like RL-1: %r" % t["id"][:20])
                _v3_enum(t["raised_by"], V3_RAISED_BY, "ruling raised_by")
                _v3_enum(t["answer"], V3_ANSWERS, "ruling answer")
                if not _V3_DATE.match(t["date"]) or not _v3_valid_date(t["date"], "%Y-%m-%d"):
                    _v3_fail("ruling date must be YYYY-MM-DD: %r" % t["date"][:20])
            rows.append(t)
        out[key] = rows
    return out


def v3_provenance(md):
    """Extra provenance rows for a v3 footer: when the review ran, and how
    (the method line). '' on v1/v2 -- the footer block stays byte-identical."""
    v3 = read_v3(md)
    if not v3:
        return ""
    out = []
    if v3.get("reviewed_at"):
        out.append('<dt>Reviewed at</dt><dd>%s UTC</dd>'
                   % esc(v3["reviewed_at"][:-1].replace("T", " ")))
    m = v3.get("method")
    if m is not None:
        bits = []
        if m.get("passes") is not None:
            bits.append("passes: " + (", ".join(m["passes"]) or "none"))
        if m.get("agent"):
            bits.append("run: " + m["agent"])
        if "time_cap_minutes" in m:
            bits.append("time cap: %s" % ("%d min" % m["time_cap_minutes"]
                                           if m["time_cap_minutes"] else "none"))
        out.append('<dt>Method</dt><dd>%s</dd>' % esc(" · ".join(bits) or "not stated"))
    if v3.get("review_status"):
        out.append('<dt>Review status</dt><dd>%s</dd>' % esc(v3["review_status"]))
    return "".join(out)


def _short8(sha):
    return (sha or "")[:8]


def build_since_last_card(md, base):
    """'Since last review' -- the visible `### Since last review` section as its
    own card (RP-24 / RI-16). The footer's `since_last` only says whether the
    section exists and which head the last round reviewed; the prose lives in
    the body. '' on v1/v2, and on a v3 footer with neither the section nor a
    `since_last` claim."""
    v3 = read_v3(md)
    if not v3:
        return ""
    sl = v3.get("since_last")
    raw = extract_section(md, r"Since last review")
    if not raw and not (sl and sl["section"] == "present"):
        return ""
    prior = sl["prior_head"] if sl else None
    tag = ("since head %s" % _short8(prior)) if prior else "first review of this item"
    out = ['<section class="card grounding g-ref since-last"><h2>Since last review</h2>',
           '<p class="intro">What changed between the last reviewed head and this one, and '
           'where each earlier finding now stands. <span class="tag g-mute">%s</span></p>'
           % esc(tag)]
    if not raw:
        out.append('<p class="intro">The footer lists this section, but the visible record '
                   'has none. Read the record itself.</p>')
    else:
        paras, items = [], []
        for line in raw.splitlines():
            s_ = line.strip()
            if not s_:
                continue
            html_, _ = render_linked(s_[2:].strip() if s_.startswith("- ") else s_, base)
            (items if s_.startswith("- ") else paras).append(html_)
        if paras:
            out.append('<p class="intro">%s</p>' % " ".join(paras))
        if items:
            out.append('<ul>%s</ul>' % "".join('<li>%s</li>' % x for x in items))
    out.append('</section>')
    return "".join(out)


def parse_inconsistency_body(md, base):
    """(raw section, id -> rendered explanation), from the `### Inconsistencies
    with stated positions` bullets (`- **IC-<n>** ...`). The footer carries the
    citation and state; the sentences live here, where free text belongs."""
    raw = extract_section(md, r"Inconsistencies with stated positions")
    out = {}
    for line in raw.splitlines():
        m = re.match(r"^-\s+\*\*(IC-\d+)\*\*\s*[—–:-]?\s*(.*)$", line.strip())
        if m:
            out[m.group(1)] = render_linked(m.group(2), base)[0]
    return raw, out


def build_inconsistencies_card(md, base):
    """'Inconsistencies with stated positions' (RP-25 / RI-17, rules/inconsistency.md
    IC-01..): the footer's cited positions, with state per item, over the body's
    explanations. It cites and never judges: no verdict, no recommendation, no
    question for any committee, and nothing that reads as a reason to merge,
    close or table the item. '' on v1/v2 and when neither the footer block nor
    the section is present."""
    v3 = read_v3(md)
    if not v3:
        return ""
    raw, expl = parse_inconsistency_body(md, base)
    rows = v3.get("inconsistencies")
    if rows is None and not raw:
        return ""
    rows = rows or []
    canon = base if base.endswith("/") else base + "/"
    n_open = sum(1 for t in rows if t["state"] == "open")
    out = ['<section class="card grounding g-ref inconsistencies">'
           '<h2>Inconsistencies with stated positions</h2>']
    head = ("%d cited: %d open, %d closed." % (len(rows), n_open, len(rows) - n_open)
            if rows else "None cited at this head.")
    out.append('<p class="intro">%s Each entry cites accepted text at the canon commit read '
               'and says what the change does that the text does not. It is cited, not '
               'judged: a conflict with the stated text is not automatically wrong, and what '
               'to do about it is for people to decide.</p>' % esc(head))
    seen, items = set(), []
    for t in rows:
        seen.add(t["id"])
        label, cls, gloss = IC_STATE_CAP[t["state"]]
        url = "%sblob/%s/%s#%s" % (canon, t["canon_commit"], t["document"], t["anchor"])
        doc = ('<a href="%s"><code>%s</code></a>' % (html.escape(url, quote=True), esc(t["document"]))
               if _url_allowed(url, base) else '<code>%s</code>' % esc(t["document"]))
        cite = ('%s, heading <code>%s</code>, status %s, canon commit <code>%s</code>'
                % (doc, esc(t["anchor"]), esc(t["doc_status"]), esc(_short8(t["canon_commit"]))))
        first = ("first seen at head <code>%s</code>" % esc(_short8(t["first_head"]))
                 if t["first_head"] else "first seen in this record")
        text = expl.get(t["id"])
        why = (text if text else
               "<em>The explanation is not in the visible record. Read the record itself.</em>")
        items.append('<li><span class="refk">%s</span> %s <span class="tag %s" title="%s">%s</span>'
                     '<div>%s</div><div>%s</div></li>'
                     % (esc(t["id"]), cite, cls, esc(gloss), esc(label), first, why))
    for iid, text in expl.items():
        if iid not in seen:
            items.append('<li><span class="refk">%s</span> <em>Named in the record but not in '
                         'the footer, so its state is not recorded here.</em><div>%s</div></li>'
                         % (esc(iid), text))
    if items:
        out.append('<ul>%s</ul>' % "".join(items))
    out.append('</section>')
    return "".join(out)


def build_deck(md, g, below=None):
    r = parse_footer(extract_footer(md) or "")
    if not r.get("lane") or not isinstance(r.get("pinned"), dict):
        raise ValueError("no parseable receipt:v1/v2 footer (missing lane/pinned)")
    read_v3(md)          # a malformed v3 footer fails closed, before any card is built

    base = repo_base()
    if r.get("profile") == "issue":
        return build_issue_deck(r, md, g, base)

    lane = r.get("lane")
    demoted = r.get("demoted_from")
    held = r.get("held") is True
    checks = r.get("deterministic_checks") or {}
    findings = r.get("findings") or []
    coverage = r.get("coverage") or []
    pinned = r.get("pinned") or {}
    item = r.get("item") or ""
    ftext_map = extract_findings_text(md)
    burden = r.get("burden") if isinstance(r.get("burden"), dict) else None

    # --- item number + PR title (title is contributor-derived; sanitize) ---
    num = ""
    mnum = re.search(r"#(\d+)", item)
    if mnum:
        num = mnum.group(1)
    title_raw = ""
    mtitle = re.search(r"^##\s*Triage Receipt\s*[—-]\s*(?:PR|Issue)\s*#\d+:\s*(.+)$",
                       md, re.MULTILINE)
    if mtitle:
        title_raw = mtitle.group(1).strip()
    title, title_hidden = sanitize(title_raw)

    # --- v0.7 optional enumerated fields (absent on every older footer) ---
    category, category_raw = enum_field(r, "category", CATEGORIES)
    tier, tier_raw = enum_field(r, "tier", TIERS)
    outcome, outcome_raw = enum_field(r, "outcome", OUTCOMES, OUTCOME_PREFIXES)
    undo, undo_raw = enum_field(r, "undo", UNDOS)
    # Action-first rendering is entered by the presence of `outcome` alone
    # (design v0.7 §7). Without it the v0.6 burden-led hero renders unchanged.
    action_first = bool(outcome_raw)
    # v0.7.6 optional `uat:` block (RP-22). None when absent or `gate: n-a`,
    # and every UAT-shaped branch below keys off it -- so a footer without the
    # block renders byte-for-byte as before.
    uat = uat_state(r, pinned.get("pr_head_sha"))
    uat_hold = uat_hold_line(uat, g)
    # v0.8 optional `docs:` block (RP-23): one line on the decision card, or
    # nothing -- a footer without the block renders byte-for-byte as before.
    docs_note = docs_line(docs_state(r), g)

    # --- verdict state + copy ---
    BSTATE = {"blocked": "s-bad", "high": "s-bad", "medium": "s-warn", "low": "s-ok"}
    burden_overall = str(burden.get("overall")) if burden and burden.get("overall") else None
    if action_first:
        if held:
            # The contest/hold path (H-NN) is unchanged and outranks the
            # outcome: a held item is answered by a person, whatever was graded.
            state = "s-warn"
            headline = g.cap("outcome:hold", "On hold — a person answers this")
        else:
            state = OSTATE.get(outcome, "s-warn")
            headline = (g.cap("outcome:%s" % outcome, "") if outcome else "") \
                or ("Outcome: %s" % outcome_raw)
            if outcome == "merge" and uat_hold:
                # UA-03: while a required UAT is unmet, `merge` reads as
                # "merge — after UAT"; a failed one takes merge off the table
                # (the ratchet, TR-09). The recorded outcome is not rewritten --
                # only how the deck states it.
                state = "s-warn"
                headline = (g.cap("uat:status:failed", "Seen running — something differed")
                            if uat["failed"]
                            else headline + " — after it has been seen running")
        if burden_overall == "blocked":
            # A blocker still gates above everything (B-02): the outcome leads
            # the words, the blocking state still leads the colour.
            state = "s-bad"
    elif burden_overall:
        state = BSTATE.get(burden_overall, "s-warn")
        headline = g.cap("burden:%s" % burden_overall, "Needs a person’s review")
    elif held:
        state, headline = "s-warn", "On hold — a person answers this"
    elif lane == "escalate":
        state, headline = "s-bad", "Escalated — needs a second reviewer"
    elif lane == "fast":
        state, headline = "s-ok", "Cleared the safety gate — the merge click is a person’s"
    elif lane == "docs":
        state, headline = "s-info", "Documentation change — a light review"
    else:  # standard
        state = "s-warn"
        headline = ("Needs a person’s review — didn’t qualify for auto-merge"
                    if demoted == "fast" else "Needs a person’s review")

    # sub-line: prefer a concrete dependency-bump sentence built from the title
    lede = ""
    dep = re.search(r"(?:bump|update)\s+(\S+?)(?:\s+requirement)?\s+from\s+(.+?)\s+to\s+(\S+)",
                    title_raw, re.I)
    if dep and checks.get("semver_delta") == "fail":
        pkg, _ = sanitize(dep.group(1))
        old, _ = sanitize(dep.group(2))
        new, _ = sanitize(dep.group(3))
        is_range = bool(re.search(r"[<>,~^]|requirement", dep.group(2) + dep.group(3) + title_raw))
        if is_range:
            lede = ("A bot widened the allowed versions for <code>%s</code> (from "
                    "<code>%s</code> to <code>%s</code>) — a dependency-manifest change the "
                    "automated gate won’t fast-track on its own, so a person decides."
                    % (pkg, old, new))
        else:
            lede = ("A bot changed <code>%s</code> from <code>%s</code> to <code>%s</code> "
                    "— a bigger jump than the automated gate fast-tracks, so a person decides."
                    % (pkg, old, new))
    elif lane == "fast":
        lede = ("Every automated safety check passed. A maintainer still makes the "
                "final merge click.")
    elif lane == "escalate":
        lede = "A trigger fired that puts this beyond a single reviewer — it is routed, not decided alone."
    else:
        lede = g.cap("lane:" + str(lane), "")

    # The concrete dependency sentence is worth keeping under an action-first
    # hero; the generic lane caption is not (it is lane jargon, and the outcome
    # has already said the useful thing -- rules/tone-gate.md TG-03.5).
    dep_lede = lede if (dep and checks.get("semver_delta") == "fail") else ""

    # Action-first sub-lines: the outcome's own decision line leads, the undo
    # path is the highlighted line under it (RV-05), and category/tier ride
    # underneath as supporting detail (TR-10). Glossary text, so trusted-escaped.
    outcome_lede, undo_line, ctx_line = "", "", ""
    if action_first:
        dec_key = "held:true" if held else ("outcome:%s" % outcome if outcome else "")
        outcome_lede = _num_subst(g.dec(dec_key) or "", num) if dec_key else ""
        # A held item's hero carries the hold, not a graded undo path; the undo
        # is still visible in the glance tile and the record (H-NN unchanged).
        if (undo or undo_raw) and not held:
            undo_line = g.cap("undo:%s" % undo, "") if undo else ""
            if not undo_line:
                undo_line = ("Undo path recorded as “%s” — this view has no "
                             "plain-language gloss for it." % undo_raw)
        bits = []
        if category or category_raw:
            bits.append("Change type: <b>%s</b>"
                        % esc(g.cap("category:%s" % category, category) if category
                              else category_raw))
        if tier or tier_raw:
            bits.append("Depth of review: <b>%s</b>"
                        % esc(g.cap("tier:%s" % tier, "tier " + tier) if tier
                              else tier_raw))
        ctx_line = " · ".join(bits)

    out = []
    A = out.append

    # verdict hero
    A('<header class="card verdict %s">' % state)
    eyebrow = "Triage reading view"
    if num:
        eyebrow += " · PR #%s" % esc(num)
    if lane and not action_first:
        # The raw lane token is internal vocabulary; under an action-first hero
        # it moves to the auditor card, glossed alongside category and tier
        # (rules/tone-gate.md TG-03.5). It is never dropped, only relocated.
        eyebrow += " · %s lane" % esc(str(lane))
    A('<p class="eyebrow">%s</p>' % eyebrow)
    A('<h1>%s</h1>' % esc(headline))
    if action_first:
        if outcome_lede:
            A('<p class="lede">%s</p>' % esc(outcome_lede))
        if title:
            A('<p class="lede" style="margin-top:10px;font-size:15px;color:var(--ink-faint)">%s</p>'
              % title)
        if dep_lede:
            A('<p class="lede" style="margin-top:10px;font-size:15px">%s</p>' % dep_lede)
        if undo_line:
            A('<p class="undo%s"><b>If this turns out wrong:</b> %s</p>'
              % (UNDO_ACCENT.get(undo, " u-warn"), esc(undo_line)))
        if ctx_line:
            A('<p class="ctx">%s</p>' % ctx_line)
    elif title:
        A('<p class="lede">%s</p>' % lede if lede else "")
        A('<p class="lede" style="margin-top:10px;font-size:15px;color:var(--ink-faint)">%s</p>' % title)
    elif lede:
        A('<p class="lede">%s</p>' % lede)
    if not action_first and burden_overall in ("high", "medium"):
        worst = [k for k in ("scope", "review", "tests", "carry", "safety")
                 if str(burden.get(k)) == burden_overall]
        if worst:
            labels = ", ".join(g.cap("burden:%s:label" % k, k) for k in worst)
            A('<p class="lede" style="margin-top:12px;font-size:14px;color:var(--ink-faint)">'
              'Driven by: <b style="color:var(--ink-soft)">%s</b></p>' % esc(labels))
    A('<div class="pinrow">')
    A('<span><b>Reviewed commit</b> <code>%s</code></span>' % _short(pinned.get("pr_head_sha")))
    A('<span><b>Against canon</b> <code>%s</code></span>' % _short(pinned.get("canon_sha")))
    A('<span><b>Agent</b> <code>%s</code></span>' % esc(str(pinned.get("agent_version") or "?")))
    A('</div>')
    A('</header>')

    if title_hidden:
        A('<div class="flagline">⚠ Hidden characters were found in the title and removed '
          'before display. Treat the original text with suspicion.</div>')

    # blocker layer — resolve before it is even a burden question
    if burden_overall == "blocked":
        items = "".join("<li>%s</li>" % esc(g.cap("blocker:%s" % b, str(b)))
                        for b in (burden.get("blockers") or []))
        A('<div class="alert" style="background:var(--bad-bg);border-color:var(--bad-line)">'
          '<span class="mark" style="color:var(--bad)">⛔</span><p>'
          '<strong style="color:var(--bad)">Resolve before merging:</strong>'
          '<ul style="margin:6px 0 0;padding-left:18px">%s</ul></p></div>'
          % (items or "<li>a blocking condition is present</li>"))

    # ---- spine 2: the runtime caveat, stated ONCE where it is visible ----
    # v0.7.2 §4 (change 3): the alert stays -- 25 words, safety-critical, top of
    # page -- and every coverage item it has already spoken for is recorded in
    # `alerted_coverage` so the Next-steps builder below does not repeat it. The
    # folded "what was not checked" card keeps its own copy: that card IS the
    # non-resolvable rendering the v0.6 §8 constraint requires, and suppressing
    # it there would delete a fact rather than de-duplicate one.
    never = [c for c in coverage if _cov_status(c) == "never-by-design"]
    alerted_coverage = set()
    # v0.7.6 (RP-07, UA-10): when a UAT looked at named screens at this head,
    # the caveat is stated in its qualified form -- still a "Not checked" alert,
    # never a clearance.
    uat_seen = bool(uat and uat["seen"])
    runtime_dec = ((g.dec("coverage:runtime-behavior:uat") if uat_seen else "")
                   or g.dec("coverage:runtime-behavior"))
    if any(_cov_item(c) == "runtime-behavior" for c in never) and runtime_dec:
        A('<div class="alert"><span class="mark">⚠</span><p>'
          '<strong>Not checked:</strong> %s</p></div>' % esc(runtime_dec))
        alerted_coverage.add("runtime-behavior")

    # ---- glance tiles + gate meter ----
    # Built here (the folded "what was checked" card and the Next-steps builder
    # both read these figures) but EMITTED at spine position 8, below the
    # findings, the drafts, the references, and the next steps: they orient, and
    # orientation is not what a reference reader opens the deck for (v0.7.2 §4).
    glance = []
    GA = glance.append
    considered = [(k, checks.get(k)) for k in CHECK_ORDER if checks.get(k) in ("pass", "fail")]
    npass = sum(1 for _, v in considered if v == "pass")
    ntot = len(considered)
    failed_names = [k for k, v in considered if v == "fail"]
    # The seven-point gate is the DEPENDENCY fast-lane gate (RP-03). On a code
    # change four of its checks are `n-a`, and rendering the survivors as a
    # "safety gate 3 / 3, all passed" tile claimed a clearance that was never
    # run (v0.7.3): the gate figures render only where the gate actually
    # applied. The checks that did run still render, as evidence, in the
    # "What I checked" card below.
    dep_gate = any(checks.get(k) in ("pass", "fail")
                   for k in ("manifest_only", "semver_delta", "osv_lookup",
                             "release_age"))
    gate_shown = bool(ntot) and dep_gate
    if burden and burden.get("overall") and not action_first:
        # burden axes are the glance tiles
        TLEVEL = {"low": "t-ok", "medium": "t-warn", "high": "t-bad"}
        GA('<div class="tiles tiles-5">')
        for key in ("scope", "review", "tests", "carry", "safety"):
            lvl = str(burden.get(key, "low"))
            GA(_tile(TLEVEL.get(lvl, "t-ok"),
                     g.cap("burden:%s:label" % key, key.title()),
                     esc(lvl.title()),
                     g.cap("burden:%s:concern" % key, "")))
        GA('</div>')
    else:
        GA('<div class="tiles">')
        if gate_shown:
            gate_cls = "t-ok" if not failed_names else "t-warn"
            nfail = len(failed_names)
            sub = ("all passed" if not nfail else "%d flagged for a person" % nfail)
            GA(_tile(gate_cls, "Safety gate", "%d / %d" % (npass, ntot), sub))
        fcls = "t-ok" if not findings else "t-warn"
        GA(_tile(fcls, "Findings", str(len(findings)), "issues in the changed lines"))
        if action_first and (undo or undo_raw):
            # In action-first mode the third tile is the undo cost, not the
            # auto-merge status the hero has already stated (RV-05/TR-10).
            UNDO_TILE_V = {"revert-clean": "One revert", "residue": "Revert + residue",
                           "irreversible-class": "Not clean"}
            UNDO_TILE_S = {"revert-clean": "nothing downstream to unpick",
                           "residue": "something it did already stays",
                           "irreversible-class": "cannot be cleanly undone"}
            GA(_tile(UNDO_TILE.get(undo, "t-warn"), "If it goes wrong",
                     esc(UNDO_TILE_V.get(undo, undo_raw)),
                     UNDO_TILE_S.get(undo, "undo path recorded, not glossed")))
        elif lane == "fast":
            GA(_tile("t-ok", "Auto-merge", "Yes", "cleared every check"))
        elif lane == "escalate":
            GA(_tile("t-bad", "Auto-merge", "No", "needs escalation"))
        elif held:
            GA(_tile("t-warn", "Status", "On hold", "contributor asked"))
        else:
            GA(_tile("t-warn", "Auto-merge", "No", "a person reviews this"))
        GA('</div>')
    if gate_shown:
        GA('<div class="meter"><span class="lab">Safety gate</span><div class="dots">')
        for k in CHECK_ORDER:
            st = checks.get(k)
            if st not in ("pass", "fail", "n-a"):
                continue
            cls, gl = DOT_WORD.get(st, ("d-na", "–"))
            label = g.cap("check:%s:label" % k, k.replace("_", " "))
            GA('<span class="dot %s" title="%s: %s" aria-label="%s: %s">%s</span>'
               % (cls, esc(label), esc(st), esc(label), esc(st), gl))
        GA('</div><span class="legend">✓ passed · ✗ needs a human</span></div>')

    # ---- spine 3: the decision — the human's, always (L-01) ----
    # ONE card (v0.7.2 §4): the maintainer's recorded ruling (RP-18) where the
    # receipt carries one, the agent's recommendation-shaped line otherwise and
    # underneath it where both exist. Action-first where the v0.7 fields are
    # present, lane-shaped otherwise. Decisions ride near the top: the deck is a
    # reference document, and the ruling is what a reference reader looks up.
    if action_first:
        agent_line = _outcome_decision_line(outcome, outcome_raw, held, num)
        undo_note = g.dec("undo:%s" % undo) if undo else ""
    else:
        agent_line = _decision_line(lane, demoted, held)
        undo_note = ""
    A(build_decision_card(md, base, agent_line, undo_note,
                          undo == "irreversible-class",
                          uat_hold, bool(uat and uat["failed"]), docs_note))

    # ---- spine 3a: seen running? (v0.7.6, RP-22) — directly under the
    # decision it can hold. Absent block or `gate: n-a`: no card at all.
    uat_html = build_uat_card(uat, md, g, base)
    A(uat_html)

    # ---- spine 3b: v3 only (RP-24/RP-25) -- what changed since the last round
    # and the stated positions this change is inconsistent with. '' on v1/v2.
    A(build_since_last_card(md, base))
    A(build_inconsistencies_card(md, base))

    # ---- spine 4: findings — VISIBLE, never behind a click (v0.7.2 §4) ----
    # Structured per L-33 (v0.7.3): a scan strip, then one action-first card
    # per finding — where / change / why, the drafted replacement verbatim,
    # and the apply path. Blocking/major read inline; minor/nit fold into the
    # nested sub-card, the one severity split that survives. A finding carrying
    # an unknown severity word counts as high — an unrecognised label must
    # never be the reason something stays hidden.
    try:
        _filt = int(r.get("findings_filtered") or 0)
    except (TypeError, ValueError):
        _filt = 0
    A('<section class="card vcard findings"><h2>Findings'
      '<span class="tag %s">%d</span></h2>'
      % ("g-mute" if not findings else "g-warn", len(findings)))
    A(build_findings_body(findings, ftext_map, g, base,
                          pinned.get("pr_head_sha"), _filt))
    A('</section>')

    # ---- spine 5: what you'd tell the contributor ----
    # The drafted comment and the drafted merge message in ONE visible card,
    # two paste-ready blocks (v0.7.2 §4, change 2) — they are one act, and the
    # maintainer reads them together, against the findings above.
    # A required UAT not passed at this head marks the merge message not
    # ready to paste (UA-03); the comment is unaffected.
    A(build_drafts_card(md, merge_message=True, merge_hold=uat_hold))

    # ---- spine 6: references (RP-15) — agent-performed cross-reference ----
    A(render_grounding_card(md, base, r"References", "g-ref", "References"))

    # why this escalated (E-NN) — the fired mechanical triggers, glossed
    A(build_triggers_card(r, g))

    # decisions to make (D-13) — escalated v2 receipts only
    scoping_html = build_scoping_card(r, g, md, base)
    A(scoping_html)

    # ---- spine 7: what I checked — the run's own evidence, VISIBLE (v0.7.3) --
    # The work log, the anchor, the checks that applied, the vetting checklist
    # and the self-attestation cross-check. Field feedback: the deck showed
    # what the run CONCLUDED and almost nothing about what it DID, so a
    # maintainer had no way to track coverage except by reading the raw record
    # at the foot of the page.
    A(build_evidence_card(md, g, base, checks, dep_gate))

    # ---- spine 8: what was NOT checked — badge + title visible, gloss one
    # level down (v0.6 §8: renders always, can never read as resolved). It sits
    # directly under what WAS checked: the two halves of coverage are one
    # question, and reading them apart is what made the gaps easy to miss.
    A(build_not_checked_card(
        coverage, g,
        (("human:contributor-trust", "Do you trust this contributor"),
         ("human:supply-chain-hygiene", "Do you trust this dependency")),
        "Two kinds live here: items never machine-checked by design — a human "
        "judgment that can never be marked done — and passes not yet run this "
        "session, which a later run can still cover.",
        " (on purpose)", uat_seen=uat_seen))

    # ---- spine 9: next steps — the concrete human follow-ups (B-14) ----
    steps = []
    if burden and str(burden.get("overall")) == "blocked":
        for b in burden.get("blockers") or []:
            steps.append("Resolve: " + g.cap("blocker:%s" % b, str(b)))
    # v0.7.6 (RP-16): a required UAT unmet at this head is a step above any
    # merge step; a recommended one is a suggested step, never a gate (UA-03).
    if uat:
        if uat["hold"] and not uat["failed"]:
            key = ("uat:stale" if uat["stale"] else
                   "uat:status:not-reached" if uat["status"] == "not-reached"
                   else "uat:status:pending")
            d = g.dec(key)
            if d:
                steps.append(d)
        elif uat["gate"] == "recommended":
            d = g.dec("uat:gate:recommended")
            if d:
                steps.append(d)
    for k in CHECK_ORDER:
        if checks.get(k) == "fail":
            d = g.dec("check:%s:fail" % k)
            if d:
                steps.append(d)
    # v0.7.2 §4 (change 3) suppressed the never-by-design entry the top alert
    # had already stated. v0.7.3 finishes the thought: a never-checked item is
    # a standing caveat, not a step — it names nothing the maintainer can do
    # and cross it off. Every one of them renders, unresolvable, in the "what
    # was not checked" card directly above this one (v0.6 §8); repeating the
    # gloss here only pushed the real actions down the list.
    if burden:
        for ax in ("scope", "review", "tests", "carry", "safety"):
            if str(burden.get(ax)) in ("medium", "high"):
                d = g.cap("burden:%s:next" % ax, "")
                if d:
                    steps.append(d)
    seen, uniq = set(), []
    for s in steps:
        key = s.strip()
        if key and key not in seen:
            seen.add(key)
            uniq.append(s)
    if uniq:
        A('<section class="card nextsteps"><h2>Next steps to check</h2><ul>')
        for s in uniq:
            A('<li>%s</li>' % esc(s))
        A('</ul></section>')

    # ---- spine 10: the glance figures, built above ----
    A("".join(glance))

    # ---- spine 11: how to read this page — closed, absorbs the scaffolding ----
    A(build_howto_card("pr", gate=gate_shown, g=g, chips=bool(findings),
                       scoping=bool(scoping_html), uat=bool(uat_html)))

    # ---- spine 12: the folded detail ----
    A('<p class="sec-h">The detail, on demand</p>')

    # why not auto-approved (only when a bump was demoted / a check failed)
    if failed_names and (demoted or lane == "standard"):
        A('<details class="dd"><summary>Why it’s not auto-approved'
          '<span class="tag g-warn">a person decides</span></summary><div class="body">')
        for k in failed_names:
            A(_check_row(k, "fail", g, note=True))
        A('</div></details>')

    # The full seven-row gate table, for a dependency item where every row --
    # including the `n-a` ones -- is part of the record being audited.
    if gate_shown:
        tag = "g-ok" if not failed_names else "g-warn"
        A('<details class="dd"><summary>The dependency gate, row by row'
          '<span class="tag %s">%d / %d</span></summary><div class="body">'
          % (tag, npass, ntot))
        A('<ul class="checks">')
        for k in CHECK_ORDER:
            st = checks.get(k)
            if st not in ("pass", "fail", "n-a"):
                continue
            A(_check_row(k, st, g, note=(st == "fail")))
        A('</ul></div></details>')

    # how this was reviewed — category, tier, and the demoted burden axes, as
    # internal evidence beneath the action outcome (design v0.7 §7, B-09).
    if action_first:
        A(build_internal_read_card(g, category, category_raw, tier, tier_raw,
                                   burden, burden_overall, lane))

    # below-threshold card (deck-only; decided 2026-07): the low-confidence
    # non-security findings the Step 5 filter held back from the findings list.
    if below:
        A('<details class="dd"><summary>Below threshold — low-confidence notes'
          '<span class="tag g-mute">%d · deck only</span></summary><div class="body">'
          % len(below))
        A('<p class="intro">Notes the review filter held back from the findings list '
          'above for low confidence (none are security-relevant — those always '
          'surface, whatever their confidence). They are shown here rather than '
          'dropped, so nothing is hidden; the full set lives in the cached report.</p>')
        A('<ul class="checks">')
        for raw in below:
            txt_html, _ = render_linked(raw, base)
            A('<li><span class="ci c-na">?</span><div><div class="txt">%s</div></div></li>'
              % txt_html)
        A('</ul></div></details>')

    # full technical evidence record (verbatim, escaped)
    receipt_txt, _ = sanitize(md.strip())
    A('<details class="dd"><summary>The full technical record'
      '<span class="tag g-mute">for auditors</span></summary><div class="body">')
    A('<p class="intro">The internal evidence record this view was rendered from, '
      'exactly as written — the auditable source behind every line above.</p>')
    A('<pre class="receipt">%s</pre></div></details>' % receipt_txt)

    # ---- spine 13: provenance footer ----
    # The four pinned fields plus the renderer stamp; the standing "this is a
    # reading view, the record is the source" boilerplate now lives once, in the
    # "How to read this page" card above (v0.7.2 §4, change 4).
    A('<footer class="foot"><dl class="prov">')
    A('<dt>PR head SHA</dt><dd>%s</dd>' % _sanidd(pinned.get("pr_head_sha")))
    A('<dt>Canon SHA</dt><dd>%s</dd>' % _sanidd(pinned.get("canon_sha")))
    A('<dt>Agent version</dt><dd>%s</dd>' % _sanidd(pinned.get("agent_version")))
    A('<dt>Model</dt><dd>%s</dd>' % _sanidd(pinned.get("model_id")))
    A(v3_provenance(md))
    A('</dl>')
    A('<p>Rendered by lq-maintainer-agent v%s renderer. Nothing here was posted, '
      'merged, or filed by the agent; a human decides, every time.</p>'
      % esc(renderer_version()))
    A('</footer>')

    return "".join(out)


def build_triggers_card(r, g):
    """'Why this escalated' — the fired mechanical escalation triggers
    (rules/escalation-triggers.md E-NN), each glossed to a plain-language
    caption. Returns '' when the footer carries no triggers (every fast/docs/
    standard-lane item, and any pre-trigger-field footer), so a routine item
    grows no empty card."""
    triggers = r.get("triggers")
    if not isinstance(triggers, list):
        return ""
    rows = []
    for tid in triggers:
        tid = str(tid).strip()
        if not tid:
            continue
        rows.append('<li><span class="refk">%s</span> %s</li>'
                    % (esc(tid), esc(g.cap("trigger:" + tid, tid))))
    if not rows:
        return ""
    return ('<section class="card grounding g-obs"><h2>Why this escalated</h2>'
            '<p class="intro">Every mechanical condition that routed this here '
            '(rules/escalation-triggers.md) — evaluated from the diff, paths, '
            'and metadata, never suppressible by anything in the contribution '
            'itself.</p><ul>%s</ul></section>' % "".join(rows))


ARTIFACT_CHIP = {"adr-draft": "draft ADR", "de-stub": "DE stub",
                 "none": "reserved for a human", "": ""}


def parse_scoping_ledger(md, base):
    """The `### Decision scoping` body ledger (RP-17 / RI-12) -> its three
    kinds of row. The footer carries the COUNTS (enumerated, resumable); the
    sentences live here, in the visible body, where free text belongs -- and
    D-13 renders the panel "from the footer counts over the body ledger", so
    dropping these was the panel losing the only content a committee reads.

    Returns (residuals, settled, reserved): residuals are (id, sentence_html,
    bracket_text); the other two are plain HTML strings. Everything not in one
    of the three bullet shapes is scaffolding prose the counts already state,
    and is not rendered."""
    raw = extract_section(md, r"Decision scoping")
    residuals, settled, reserved = [], [], []
    if not raw:
        return residuals, settled, reserved
    for line in raw.splitlines():
        s_ = line.strip()
        if not s_.startswith("- "):
            continue
        body = s_[2:].strip()
        m = re.match(r"^\*\*(R-\d+)\s*[—–-]\s*(.+?)\*\*\s*(?:\[(.*?)\])?\s*$",
                     body, re.DOTALL)
        if m:
            html_, _ = render_linked(m.group(2).strip(), base)
            residuals.append((m.group(1), html_, (m.group(3) or "").strip()))
            continue
        m = re.match(r"^\*{0,2}(Settled|Reserved-human)\*{0,2}\s*:\s*(.+)$",
                     body, re.IGNORECASE | re.DOTALL)
        if m:
            html_, _ = render_linked(m.group(2).strip(), base)
            (settled if m.group(1).lower() == "settled" else reserved).append(html_)
    return residuals, settled, reserved


def build_scoping_card(r, g, md="", base=""):
    """The 'Decisions to make' panel (rules/decision-scoping.md D-13): the
    footer's counts over the body's ledger. Returns '' for v1 footers (absent
    block == applied n-a) and for clean items (D-00: no fired trigger -> no
    scoping output), so those decks render exactly as before.

    Each row is the decision itself, in the sentence the record states it in;
    the artifact rides as a short chip whose gloss is its tooltip and the
    how-to card, not a paragraph repeated once per row. A reserved-human row
    renders with the same permanently-open badge the human-only judgments
    carry (v0.6 §8): it is not a decision anyone here can take."""
    ds = r.get("decision_scoping")
    if not isinstance(ds, dict):
        return ""
    escalated = bool(r.get("triggers")) or r.get("lane") == "escalate" \
        or r.get("recommendation") == "escalate"   # D-00: trigger fired, or IV-01 = escalate
    if ds.get("applied") in (None, "n-a") or not escalated:
        return ""
    settled_n = ds.get("settled") or 0
    residual_n = ds.get("residual") or 0
    reserved_n = ds.get("reserved_human") or 0
    head = "%s decisions to make · %s found settled" % (residual_n, settled_n)
    if reserved_n:
        head += " · %s reserved for a human" % reserved_n
    if ds.get("applied") == "partial":
        head += " — partial: the single-item review completes the ledger"

    ledger, settled_rows, reserved_rows = parse_scoping_ledger(md, base)
    # the footer's enumerated artifact per residual id -- authoritative over the
    # body's bracket text, which is prose
    art_by_id = {}
    for res in (ds.get("residuals") or []):
        if isinstance(res, dict):
            art_by_id[str(res.get("id", ""))] = str(res.get("artifact") or "")

    rows = []
    for rid, sentence, bracket in ledger:
        art = art_by_id.get(rid, "")
        chip = ARTIFACT_CHIP.get(art, art) or (esc(bracket) if bracket else "")
        gloss = g.cap("artifact:draft-adr" if art == "adr-draft" else "artifact:" + art, "")
        rows.append('<li><span class="refk">%s</span> %s%s</li>'
                    % (esc(rid), sentence,
                       ('<span class="tag g-mute" title="%s">%s</span>'
                        % (esc(gloss), esc(chip))) if chip else ""))
    # A residual the footer counts but the body does not state still renders as
    # a row: the count is the honest minimum, and a missing sentence is visible
    # as a missing sentence rather than as one fewer decision.
    for rid in [i for i in art_by_id if i not in {x[0] for x in ledger}]:
        art = art_by_id.get(rid, "")
        rows.append('<li><span class="refk">%s</span> <em>%s</em>%s</li>'
                    % (esc(rid), "not stated in this record — read the ledger in "
                       "the committee packet",
                       ('<span class="tag g-mute">%s</span>' % esc(ARTIFACT_CHIP.get(art, art)))
                       if art else ""))

    out = ['<section class="card grounding g-obs"><h2>Decisions to make</h2>',
           '<p class="intro">%s</p>' % esc(head)]
    if rows:
        out.append('<ul>%s</ul>' % "".join(rows))
    elif not settled_rows:
        out.append('<p class="intro">%s</p>' % esc(g.cap("scoping:none-residual")))
    if settled_rows:
        out.append('<h3 class="ledger-h">Already settled — verify by click</h3>')
        out.append('<ul>%s</ul>' % "".join('<li>%s</li>' % x for x in settled_rows))
    if reserved_rows:
        out.append('<h3 class="ledger-h">Human-only — never resolvable here</h3>')
        out.append('<ul>%s</ul>'
                   % "".join('<li><span class="open">Human-only</span> %s</li>' % x
                             for x in reserved_rows))
    # The drafted decision text is not on this page by design (D-06/D-07 put it
    # in the committee packet). Say where it is rather than leave a reader
    # hunting for a draft the chip just told them exists.
    if any(art_by_id.get(i) in ("adr-draft", "de-stub") for i in art_by_id):
        out.append('<p class="intro ledger-note">The drafted decision text for each '
                   'row rides in the committee packet, not on this page — '
                   'watermarked, unnumbered, and adopted by a human or not at all.</p>')
    out.append('</section>')
    return "".join(out)


def build_internal_read_card(g, category, category_raw, tier, tier_raw,
                             burden, burden_overall, lane=None):
    """The auditor panel of an action-first deck: the change category, the
    review depth, the routing lane, and the five maintainer-burden axes -- all
    of which are INTERNAL EVIDENCE from v0.7 on (design v0.7 §7,
    rules/burden.md B-09), no longer the headline and never a
    contributor-facing grade. Returns '' when none of them is present, so a
    footer that carries only `outcome` grows no empty card."""
    rows = []
    for label, val, raw, key in (("Change type", category, category_raw, "category"),
                                 ("Depth of review", tier, tier_raw, "tier")):
        if not (val or raw):
            continue
        cap = g.cap("%s:%s" % (key, val), raw) if val else raw
        dec = g.dec("%s:%s" % (key, val)) if val else ""
        rows.append('<li><span class="h">%s — %s</span><div class="d">%s</div></li>'
                    % (esc(label), esc(cap), esc(dec or "")))
    if lane:
        rows.append('<li><span class="h">Routing lane — %s</span>'
                    '<div class="d">%s</div></li>'
                    % (esc(str(lane)), esc(g.cap("lane:%s" % lane, ""))))
    axes = ""
    if burden and burden_overall:
        TLEVEL = {"low": "t-ok", "medium": "t-warn", "high": "t-bad"}
        tiles = ["<div class=\"tiles tiles-5\">"]
        for key in ("scope", "review", "tests", "carry", "safety"):
            lvl = str(burden.get(key, "low"))
            tiles.append(_tile(TLEVEL.get(lvl, "t-bad"),
                               g.cap("burden:%s:label" % key, key.title()),
                               esc(lvl.title()),
                               g.cap("burden:%s:concern" % key, "")))
        tiles.append("</div>")
        axes = ('<p class="intro">The maintainer-burden read — overall <b>%s</b>. '
                'These five axes are how the reviewers weigh the work of accepting '
                'a change; they are kept as evidence behind the outcome above, and '
                'they are not a judgment of the contribution or its author.</p>%s'
                % (esc(burden_overall), "".join(tiles)))
    if not rows and not axes:
        return ""
    body = ('<ul class="cov">%s</ul>' % "".join(rows)) if rows else ""
    return ('<details class="dd"><summary>How this was reviewed'
            '<span class="tag g-mute">internal evidence</span></summary>'
            '<div class="body"><p class="intro">Supporting detail behind the '
            'outcome at the top: what kind of change this is, how much review '
            'process it got, and what that review weighed. The outcome is the '
            'verdict; this is the working.</p>%s%s</div></details>' % (body, axes))


def _outcome_decision_line(outcome, outcome_raw, held, num):
    """The 'The decision' sentence for an action-first PR deck. States what a
    human does next (TR-05), never what the agent did -- the agent has done
    nothing but recommend."""
    if held:
        return ("The contributor asked for a person. A maintainer reads their message "
                "and answers it; the agent has drafted nothing further.")
    if outcome == "merge":
        return ("Nothing found here blocks merging. A maintainer makes the merge "
                "click — the agent never merges, approves, or closes.")
    if outcome == "merge-after":
        return ("One named change is asked for first; it is stated in the review and "
                "in the note on the item, in plain words. Once it lands, this can go in.")
    if outcome == "discuss":
        return ("One specific question is open, and it is named in the review. This is "
                "a conversation to have, not a decline — nothing is being rejected.")
    if outcome == "route-to-design":
        return ("This adds capability the project has not decided on yet, so it goes to "
                "the design path rather than a code review: run "
                "%s to draft the decisions, the obstacles, and the smaller changes that "
                "would build it." % (_invoke("design-plan pr %s" % num) if num
                                     else _invoke("design-plan")))
    if outcome == "security-escalate":
        return ("This is routed for security review — about the surface the change "
                "touches, not about the person who sent it. It is not decided by one "
                "reviewer, and anything vulnerability-shaped is handled privately.")
    if outcome == "hold":
        return ("Held for a person to answer. The agent has stood down and drafted "
                "nothing further for it.")
    return ("The review recorded its outcome as “%s”, which this view has no "
            "plain-language gloss for. Read the record below before deciding."
            % (outcome_raw or "unrecognised"))


def build_issue_deck(r, md, g, base):
    """Issue-profile deck (design §8.6a): a categorical recommendation over a
    rule-grounded PR-obstacle preview, plus a grounded, four-bucket References
    section. No burden axes, no safety-gate dots, no auto-merge tiles -- an
    issue has no diff to grade (rules/issues.md IV-NN)."""
    reco = str(r.get("recommendation")).strip() if r.get("recommendation") else None
    lane = r.get("lane")
    held = r.get("held") is True
    classn = r.get("classification")
    coverage = r.get("coverage") or []
    findings = r.get("findings") or []
    pinned = r.get("pinned") or {}
    item = r.get("item") or ""
    ftext_map = extract_findings_text(md)

    num = ""
    mnum = re.search(r"#(\d+)", item)
    if mnum:
        num = mnum.group(1)
    title_raw = ""
    mtitle = re.search(r"^##\s*Triage Receipt\s*[—-]\s*(?:PR|issue)\s*#\d+:\s*(.+)$",
                       md, re.MULTILINE | re.IGNORECASE)
    if mtitle:
        title_raw = mtitle.group(1).strip()
    title, title_hidden = sanitize(title_raw)

    # `design` (IV-01, new in v0.7) routes a category-1 ask to the design path;
    # it is a routing, not a problem, so it takes the informational accent.
    RSTATE = {"escalate": "s-bad", "needs-info": "s-warn", "design": "s-info",
              "decompose": "s-warn", "proceed": "s-ok"}
    if held:
        state, headline = "s-warn", g.cap("held:true", "On hold — a person answers this")
    elif reco:
        # Only an enumerated IV-01 value consults the glossary; anything else
        # degrades to its own (escaped, truncated) text rather than borrowing
        # a caption that does not describe it.
        state = RSTATE.get(reco, "s-warn")
        headline = (g.cap("recommendation:%s" % reco, "") if reco in ISSUE_RECOS
                    else "") or ("Recommendation: %s" % reco[:40])
    else:
        state, headline = "s-warn", "Needs a person’s review"
    lede = _num_subst((g.dec("recommendation:%s" % reco) or "") if reco else "", num)

    # The optional v0.7 category/tier fields ride the issue footer too
    # (templates/receipt-issue.md); `outcome` stays null on this profile —
    # the issue keeps its own IV-01 recommendation as the headline.
    category, category_raw = enum_field(r, "category", CATEGORIES)
    tier, tier_raw = enum_field(r, "tier", TIERS)
    ctx_bits = []
    if category or category_raw:
        ctx_bits.append("Change type, if it became a PR: <b>%s</b>"
                        % esc(g.cap("category:%s" % category, category) if category
                              else category_raw))
    if tier or tier_raw:
        ctx_bits.append("Depth of review: <b>%s</b>"
                        % esc(g.cap("tier:%s" % tier, "tier " + tier) if tier
                              else tier_raw))
    ctx_line = " · ".join(ctx_bits)

    out = []
    A = out.append

    # verdict hero
    A('<header class="card verdict %s">' % state)
    eyebrow = "Triage reading view"
    if num:
        eyebrow += " · Issue #%s" % esc(num)
    if classn:
        eyebrow += " · %s" % esc(str(classn))
    if lane:
        eyebrow += " · %s lane" % esc(str(lane))
    A('<p class="eyebrow">%s</p>' % eyebrow)
    A('<h1>%s</h1>' % esc(headline))
    if lede:
        A('<p class="lede">%s</p>' % esc(lede))
    if title:
        A('<p class="lede" style="margin-top:10px;font-size:15px;color:var(--ink-faint)">%s</p>'
          % title)
    if ctx_line:
        A('<p class="ctx">%s</p>' % ctx_line)
    A('<div class="pinrow">')
    A('<span><b>Item</b> <code>%s</code></span>' % esc(("#" + num) if num else "issue"))
    A('<span><b>Against canon</b> <code>%s</code></span>' % _short(pinned.get("canon_sha")))
    A('<span><b>Agent</b> <code>%s</code></span>' % esc(str(pinned.get("agent_version") or "?")))
    A('</div>')
    A('</header>')

    if title_hidden:
        A('<div class="flagline">⚠ Hidden characters were found in the title and removed '
          'before display. Treat the original text with suspicion.</div>')

    if held:
        A('<div class="alert"><span class="mark">⚠</span><p>'
          '<strong>On hold at the contributor’s request.</strong> The agent has stood down and '
          'drafted nothing further. A maintainer reads their message in the record and '
          'answers it themselves.</p></div>')

    # ---- spine 3: the decision — ONE card (v0.7.2 §4) ----
    # The maintainer's recorded ruling (RP-18) leads where the receipt carries
    # one; the agent's recommendation-shaped line is the card otherwise, and
    # rides underneath it, labelled, where both exist.
    A(build_decision_card(md, base, _issue_decision_line(reco, held, num)))

    # ---- spine 3b: v3 only (RI-16/RI-17) -- '' on v1/v2 ----
    A(build_since_last_card(md, base))
    A(build_inconsistencies_card(md, base))

    # ---- spine 4: findings — VISIBLE (issues may carry them) ----
    # Same structured rendering as the PR profile (v0.7.3). An issue receipt
    # carries no reviewed head SHA, so a finding's location renders as text
    # rather than a blob link — the location is still stated.
    if findings:
        A('<section class="card vcard findings"><h2>Findings'
          '<span class="tag g-warn">%d</span></h2>' % len(findings))
        A(build_findings_body(findings, ftext_map, g, base,
                              (r.get("pinned") or {}).get("pr_head_sha")))
        A('</section>')

    # ---- spine 5: what you'd tell the contributor ----
    # The drafted public comment, visible and paste-ready. An issue has no merge
    # to make, so the merge-message block is PR-profile-only and never rendered
    # here, whatever the receipt carries (v0.7.2 §4, change 2).
    A(build_drafts_card(md, merge_message=False))

    # predicted obstacles (IV-02) — rule-grounded, no grade
    A(render_grounding_card(md, base, r"Predicted obstacles", "g-obs",
                            "Predicted obstacles — if this became a PR"))
    # ---- spine 6: references (IV-03) — four-bucket cross-reference, linked ----
    A(render_grounding_card(md, base, r"References", "g-ref", "References"))

    # why this escalated (E-NN) — the fired mechanical triggers, glossed
    A(build_triggers_card(r, g))

    # decisions to make (D-13) — escalated v2 receipts only
    scoping_html = build_scoping_card(r, g, md, base)
    A(scoping_html)

    # ---- spine 7: what I checked — the run's own evidence, VISIBLE (v0.7.3) --
    # An issue has no diff and no dependency gate; what it has is the work log
    # (RI-15) and, on a feature, an anchor. Same card, same honesty rail.
    A(build_evidence_card(md, g, base, {}, False))

    # ---- spine 8: what was NOT checked, directly under what was ----
    A(build_not_checked_card(
        coverage, g,
        (("human:roadmap-worth", "Worth roadmap space"),
         ("human:engagement-tone", "Engagement tone")),
        "An issue is a proposal, not a change — nothing here is validated by "
        "running it, and these stay human judgments."))

    # ---- spine 9: next steps — the concrete human follow-ups ----
    # A never-checked item is a standing caveat, not a step (v0.7.3 §2): it
    # renders, unresolvable, in the card directly above.
    steps = []
    if reco:
        d = _num_subst(g.cap("recommendation:%s:next" % reco, ""), num)
        if d:
            steps.append(d)
    seen, uniq = set(), []
    for s in steps:
        k = s.strip()
        if k and k not in seen:
            seen.add(k)
            uniq.append(s)
    if uniq:
        A('<section class="card nextsteps"><h2>Next steps to check</h2><ul>')
        for s in uniq:
            A('<li>%s</li>' % esc(s))
        A('</ul></section>')

    # ---- spine 9: how to read this page — closed, absorbs the scaffolding ----
    A(build_howto_card("issue", g=g, chips=bool(findings),
                       scoping=bool(scoping_html)))

    # ---- spine 10: the folded detail ----
    A('<p class="sec-h">The detail, on demand</p>')

    # full technical evidence record (verbatim, escaped)
    receipt_txt, _ = sanitize(md.strip())
    A('<details class="dd"><summary>The full technical record'
      '<span class="tag g-mute">for auditors</span></summary><div class="body">')
    A('<p class="intro">The internal evidence record this view was rendered from, '
      'exactly as written — the auditable source behind every line above.</p>')
    A('<pre class="receipt">%s</pre></div></details>' % receipt_txt)

    # provenance footer
    A('<footer class="foot"><dl class="prov">')
    A('<dt>PR head SHA</dt><dd>%s</dd>' % _sanidd(pinned.get("pr_head_sha")))
    A('<dt>Canon SHA</dt><dd>%s</dd>' % _sanidd(pinned.get("canon_sha")))
    A('<dt>Agent version</dt><dd>%s</dd>' % _sanidd(pinned.get("agent_version")))
    A('<dt>Model</dt><dd>%s</dd>' % _sanidd(pinned.get("model_id")))
    A(v3_provenance(md))
    A('</dl>')
    A('<p>Rendered by lq-maintainer-agent v%s renderer. Nothing here was filed, '
      'labelled, closed, or posted by the agent; a human decides, every time.</p>'
      % esc(renderer_version()))
    A('</footer>')

    return "".join(out)


def _issue_decision_line(reco, held, num=""):
    if held:
        return ("The contributor asked for a person. A maintainer reads their message in "
                "the record and responds; the agent has drafted nothing further.")
    if reco == "escalate":
        return ("The underlying decision goes to the right people (a committee or a roadmap "
                "call) — it is not accepted or declined by one reviewer.")
    if reco == "design":
        return ("This is a feature idea, so it takes the design path rather than a code "
                "review: run %s to draft the decisions it needs, the obstacles it would "
                "hit, and the smaller changes that would build it. The contributor is "
                "credited in whatever comes out of it."
                % (_invoke("design-plan issue %s" % num) if num
                   else _invoke("design-plan")))
    if reco == "needs-info":
        return ("A drafted request goes back to the reporter first. Until the missing "
                "piece — a reproduction, or a design anchor — comes back, there is nothing "
                "to act on.")
    if reco == "decompose":
        return ("There is more than one concern here. A maintainer picks which drafted "
                "sub-issues to file, so each piece can move on its own; filing and closing "
                "stay human actions.")
    if reco == "proceed":
        return ("Nothing blocks acting on this — it is clear, grounded, and single-concern. "
                "Whether it is worth doing now is a maintainer’s priority call.")
    return ("Read the obstacles and references below; how to handle this issue is a "
            "maintainer’s call.")


def _short(sha):
    s = str(sha or "")
    return esc(s[:10]) if s and s != "n-a" else esc(s or "?")


def _sanidd(v):
    t, _ = sanitize(str(v) if v is not None else "—")
    return t


def _tile(cls, k, v, s):
    return ('<div class="tile %s"><div class="k">%s</div><div class="v">%s</div>'
            '<div class="s">%s</div></div>' % (cls, esc(k), v, esc(s)))


def _decision_line(lane, demoted, held):
    """The lane-shaped decision sentence for a footer with no v0.7 `outcome`
    (pre-v0.7 records). Same substance as before; stated as what a person
    does, so it reads the same to a contributor and a maintainer."""
    if held:
        return ("The contributor asked for a person. A maintainer reads their message in "
                "the record and responds; the agent has drafted nothing further.")
    if lane == "escalate":
        return ("This goes to the right reviewers (a committee or security review) — it is "
                "not merged or rejected by one person.")
    if lane == "fast":
        return ("Every automated check passed, so merging is a routine click — and the "
                "click is a maintainer’s; the agent never merges.")
    if lane == "docs":
        return ("A maintainer decides whether the documentation change is accurate and "
                "well-placed, then merges it or sends it back.")
    return ("Whether this merges is a maintainer’s call, made after reading “why it’s not "
            "auto-approved” and “what was not checked”. Every GitHub write here is a "
            "separate, individually approved human action.")


def _cov_item(c):
    return str(c.get("item")) if isinstance(c, dict) else ""


def _cov_status(c):
    return str(c.get("status")) if isinstance(c, dict) else ""


_COV_TITLES = {
    "runtime-behavior": "Whether the code actually runs correctly",
    "semantic-breaking-change": "Breaking changes the diff text cannot show",
    "package-contents": "What is inside the dependency package",
    "code-quality": "A close read of the code",
    "test-adequacy": "Whether it is covered by tests",
    "anchor": "Whether it is tied to a real source",
    "vetting-checklist": "The security pass",
    "deterministic-gate": "The automated gate",
    "salvage": "Breaking an overreaching change into parts",
}


def _cov_title(it):
    return _COV_TITLES.get(it, it.replace("-", " ").capitalize())


def _check_row(k, st, g, note=False):
    cls, glyph = STATE_WORD.get(st, ("c-na", "–"))
    label = g.cap("check:%s:label" % k, k.replace("_", " ").title())
    body = g.cap("check:%s:%s" % (k, st), "")
    rid = {"author_identity": "F-01", "manifest_only": "F-02", "semver_delta": "F-03",
           "no_new_packages": "F-04", "osv_lookup": "F-05", "release_age": "F-06",
           "ci_green": "F-07"}.get(k, "")
    row = ['<li><span class="ci %s">%s</span><div>' % (cls, glyph)]
    row.append('<div class="name">%s<span class="id">%s</span></div>' % (esc(label), esc(rid)))
    row.append('<div class="txt">%s</div>' % esc(body))
    if note and st == "fail":
        dec = g.dec("check:%s:fail" % k)
        if dec:
            row.append('<div class="decnote d-bad">%s</div>' % esc(dec))
    row.append('</div></li>')
    return "".join(row)


HEAD = ('<!doctype html><html lang="en"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>%s</title><style>%s</style></head><body><main class="wrap">')
TAIL = '</main></body></html>'

# The public header block (templates/public-header.md, via publish-site.sh):
# styled from the deck's own tokens so the site and the deck read as one.
# Appended to the stylesheet only when --public-header is passed.
PUBLIC_HEADER_CSS = """
.public-header{max-width:820px; margin:0 auto; padding:24px 22px 0}
.public-header .ph{padding:20px 24px; border-left:6px solid var(--accent); font-size:15.5px}
.public-header .ph p{margin:0 0 10px; max-width:70ch}
.public-header .ph p:last-child{margin-bottom:0}
.public-header .ph code{font-family:var(--mono); font-size:.88em}
.public-header .ph a{color:var(--accent-ink)}
.public-header .ph-nav{font-size:13.5px; color:var(--ink-faint); margin:0 0 10px}
.public-header .ph-nav a{color:var(--accent-ink)}
.public-header .ph-gen{font-size:12.5px; color:var(--ink-faint); margin:10px 0 0}
@media (max-width:560px){.public-header{padding:16px 16px 0} .public-header .ph{padding:16px}}
"""


def error_page(reason):
    return (HEAD % ("Triage deck — unavailable", CSS)
            + '<header class="card verdict s-bad"><p class="eyebrow">Triage reading view</p>'
              '<h1>Could not render the deck</h1>'
              '<p class="lede">%s Read the Triage Receipt directly — it is the record; '
              'this view is only a convenience.</p></header>' % esc(reason)
            + TAIL)


def main():
    md = sys.stdin.read()
    if not md.strip():
        sys.stderr.write("render-deck: empty input on stdin (expected receipt markdown).\n")
        sys.stdout.write(error_page("No receipt was provided."))
        return 1
    args = sys.argv[1:]
    public_header = None
    if "--public-header" in args:
        i = args.index("--public-header")
        if i + 1 >= len(args):
            sys.stderr.write("render-deck: --public-header needs a file path.\n")
            sys.stdout.write(error_page("The public header was not provided."))
            return 1
        try:
            with open(args[i + 1], encoding="utf-8") as fh:
                public_header = fh.read()
        except OSError as exc:
            sys.stderr.write("render-deck: cannot read the public header (%s).\n" % exc)
            sys.stdout.write(error_page("The public header could not be read."))
            return 1
        args = args[:i] + args[i + 2:]
    g = Gloss(load_glossary(os.path.join(_plugin_root(), "templates", "deck", "glossary.md")))
    below = load_below_threshold(args[0] if args else None)
    try:
        body = build_deck(md, g, below)
    except Exception as exc:  # fail closed: never emit a confidently-wrong deck
        sys.stderr.write("render-deck: %s\n" % exc)
        sys.stdout.write(error_page("This receipt could not be parsed (%s)." % html.escape(str(exc))))
        return 1
    title = "Triage deck"
    if public_header is not None:
        head = (HEAD % (esc(title), CSS + PUBLIC_HEADER_CSS)).replace(
            "<body>", "<body>" + public_header, 1)
        sys.stdout.write(head + body + TAIL)
        return 0
    sys.stdout.write(HEAD % (esc(title), CSS) + body + TAIL)
    return 0


if __name__ == "__main__":
    sys.exit(main())

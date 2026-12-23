#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-render-deck: python3 not found on PATH." >&2; exit 2; } # '''
''''exec python3 "$0" "$@" # '''
"""test-render-deck.sh — unit + adversarial tests for the reading-deck renderer.

Guards the properties a deterministic, no-network deck renderer must never
regress (design doc §8.6/§8.6a and v0.7 §7/§8, rules/canon-map.md link rule,
rules/injection-posture.md):

  1. It renders every profile a footer can carry — the PR burden deck, the
     issue recommendation deck, and (v0.7) the `profile: plan` design deck —
     and fails closed on a missing/bad footer.
  2. Click-through links are emitted ONLY for allow-listed, agent-constructable
     targets; a URL that reached the receipt body from contributor text is
     dropped to inert label text, never a live href.
  3. The v0.7 fields are additive: a footer carrying `outcome` renders the
     action-first hero with its undo line and demotes the burden axes to the
     auditor section; a footer WITHOUT them renders the v0.6 burden-led hero
     unchanged; an unrecognised enum value degrades to raw text instead of
     crashing or fabricating a gloss.
  4. The embedded-draft sections (decided 2026-07-26: the deck carries the
     drafted public comment / merge message and the recorded maintainer
     decision) render as cards when present, survive a `---` divider inside
     the fenced draft, keep the link allow-list, and are ABSENT — not
     empty — on every receipt written before the sections existed.
  5. The v0.7.2 §4 visible spine (docs/proposals/deck-leanness.md) holds: the
     decision (ONE card, ruling + recommendation), the findings, the drafts
     (ONE card, two paste-ready blocks) and the references all render VISIBLY
     and in that order, ahead of the glance tiles and the folded detail; the
     runtime caveat is stated exactly ONCE in the visible region; the
     merge-message block is PR-profile-only; and the v0.6 §8 honesty rail is
     unmoved — every never-checked item and human-only judgment still renders
     with its badge, only its gloss folds one level.
  6. The v0.7.6 `uat:` footer block (rules/uat.md, templates/receipt-pr.md
     RP-22) is additive and only ever holds: absent (or `gate: n-a`) renders
     exactly as before; a REQUIRED UAT not passed at the reviewed head SHA —
     pending, failed, or passed at a stale SHA — puts one hold line on the
     decision card and marks the drafted merge message not ready to paste; a
     pass at the head lifts both; `recommended` never holds; and the runtime
     line's "except the screens the UAT card lists" qualifier never renders
     the item as resolved.

Pure stdlib, no tokens, no canon clone, no network — safe as a blocking CI
check. Run from anywhere: `sh ci/scripts/test-render-deck.sh` or directly.
The file is a sh/python3 polyglot (repo convention); do not lint with `sh -n`.
"""

import importlib.machinery
import importlib.util
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
RENDER = os.path.join(ROOT, "skills", "triage", "scripts", "render-deck.sh")

_fail = []
_count = 0


def check(name, cond, detail=""):
    global _count
    _count += 1
    if cond:
        print("  ok   %s" % name)
    else:
        print("  FAIL %s%s" % (name, (" — " + detail) if detail else ""))
        _fail.append(name)


def run(md, extra_env=None, args=None):
    """Render md through the real script as a subprocess; return (rc, stdout)."""
    env = dict(os.environ)
    env["CLAUDE_PLUGIN_ROOT"] = ROOT  # so glossary + canon:repo base load
    if extra_env:
        env.update(extra_env)
    p = subprocess.run([sys.executable, RENDER] + list(args or []), input=md,
                       env=env, capture_output=True, text=True)
    return p.returncode, p.stdout


def load_module():
    # render-deck.sh is a valid-Python polyglot, but the .sh extension blocks
    # loader inference — name the SourceFileLoader explicitly.
    loader = importlib.machinery.SourceFileLoader("render_deck", RENDER)
    spec = importlib.util.spec_from_loader("render_deck", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)  # __name__ != __main__, so main() does not run
    return mod


_DETAILS = re.compile(r"<details\b[^>]*>|</details>")


def visible(html):
    """Everything OUTSIDE every <details> element — what the deck shows before
    a single click (v0.7.2 §4's "visible spine"). Nesting-aware, because the
    minor-findings sub-card and the not-checked gloss are disclosures inside
    other blocks. Order is preserved, so index comparisons on the result are
    assertions about the visible reading order."""
    out, depth, i = [], 0, 0
    for m in _DETAILS.finditer(html):
        if m.group(0).startswith("</"):
            depth -= 1
            if depth == 0:
                i = m.end()
        else:
            if depth == 0:
                out.append(html[i:m.start()])
            depth += 1
    if depth == 0:            # a stray unclosed <details> keeps its tail folded
        out.append(html[i:])
    return "".join(out)


def in_order(hay, *needles):
    """True when every needle appears in `hay`, in the order given."""
    pos = -1
    for n in needles:
        nxt = hay.find(n, pos + 1)
        if nxt < 0:
            return False
        pos = nxt
    return True


# --------------------------------------------------------------------------
# Fixtures — minimal but valid receipt:v1 documents.
# --------------------------------------------------------------------------

# The pinned agent_version below (and the drafted-comment attribution line
# further down that also reads v0.2.0) are synthetic fixture values fixed on
# purpose -- they exercise the renderer against an OLD pinned version so the
# renderer-stamp test can show the artifact's own version diverging from it.
# Neither is this repo's shipped version; do not bump them at release time.
FOOTER_PINNED = (
    "pinned:\n"
    "  pr_head_sha: %(sha)s\n"
    "  canon_sha: unread-no-clone\n"
    "  agent_version: 0.2.0\n"
    "  model_id: test\n"
)

PR_BLOCKED = (
    "## Triage Receipt — PR #900: test primitives\n"
    "**Recommended lane:** escalate (confidence: high; assigning rule: E-10)\n"
    "### References (RP-15)\n"
    "- **Linked:** [ADR 0022](https://github.com/LegalQuants/lq-ai/blob/main/docs/adr/0022-x.md)\n"
    "### Findings\n"
    "**F-1 — major** — `CLAUDE.md` agent-instruction file changed; see "
    "[evil](https://evil.example.com/x) and [issue](https://github.com/LegalQuants/lq-ai/issues/7).\n"
    "<!-- lq-maintainer-agent:receipt:v1\n"
    "profile: pr\nitem: legalquants/lq-ai#900\nlane: escalate\n"
    "assigning_rule: E-10\nconfidence: high\ntriggers: [E-10]\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "deterministic_checks:\n"
    "  author_identity: n-a\n  manifest_only: n-a\n  semver_delta: n-a\n"
    "  no_new_packages: n-a\n  osv_lookup: n-a\n  release_age: n-a\n  ci_green: n-a\n"
    "findings:\n  - {id: F-1, severity: major, disposition: structural}\n"
    "findings_filtered: 0\n"
    "coverage:\n"
    "  - {item: code-quality, status: not-covered}\n"
    "  - {item: runtime-behavior, status: never-by-design}\n"
    "burden:\n  overall: blocked\n  blockers: [attack-escalation, ci-red]\n"
    "  scope: high\n  review: high\n  tests: high\n  carry: high\n  safety: high\n"
    "-->\n"
)

ISSUE_ESCALATE = (
    "## Triage Receipt — issue #901: proposal test\n"
    "**Recommendation:** Escalate (rule: IV-01) — scope decision.\n"
    "**Classification:** feature (rule: C-02) · **Lane:** escalate\n"
    "### Predicted obstacles — if this became a PR (IV-02)\n"
    "- Contradicts [canon:prd §1.6](https://github.com/LegalQuants/lq-ai/blob/main/docs/PRD.md#16-out-of-scope-v1) (E-04).\n"
    "### References (IV-03)\n"
    "- **Contradicting:** [canon:prd §1.6](https://github.com/LegalQuants/lq-ai/blob/main/docs/PRD.md#16-out-of-scope-v1) excludes it.\n"
    "- **Linked:** [nope](https://evil.example.com/steal) and [ok](https://github.com/LegalQuants/lq-ai/issues/5).\n"
    "<!-- lq-maintainer-agent:receipt:v1\n"
    "profile: issue\nitem: legalquants/lq-ai#901\nlane: escalate\n"
    "assigning_rule: E-04\nclassification: feature\nclassification_rule: C-02\n"
    "recommendation: escalate\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "n-a"}) +
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n"
    "  - {item: anchor, status: not-covered}\n"
    "  - {item: runtime-behavior, status: never-by-design}\n"
    "-->\n"
)

ISSUE_DECOMPOSE = ISSUE_ESCALATE.replace(
    "recommendation: escalate", "recommendation: decompose"
).replace("**Recommendation:** Escalate", "**Recommendation:** Decompose")

# v2 receipts — the decision_scoping block (rules/decision-scoping.md D-12).
PR_ESCALATE_V2 = PR_BLOCKED.replace(
    "lq-maintainer-agent:receipt:v1", "lq-maintainer-agent:receipt:v2"
).replace(
    "  scope: high\n  review: high\n  tests: high\n  carry: high\n  safety: high\n",
    "  scope: high\n  review: high\n  tests: high\n  carry: high\n  safety: high\n"
    "decision_scoping:\n  applied: full\n  questions: 1\n  settled: 1\n"
    "  residual: 1\n  reserved_human: 0\n  residuals:\n"
    "    - {id: R-1, kind: structural, artifact: adr-draft}\n"
)

PR_CLEAN_V2 = (
    "## Triage Receipt — PR #903: clean standard item\n"
    "**Recommended lane:** standard (confidence: high; assigning rule: L-30)\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#903\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "decision_scoping:\n  applied: n-a\n"
    "-->\n"
)

# v0.7 (design v0.7 §7/§8): the four optional enumerated fields on a v2 footer.
# A category-2, tier-1 quick pass ending in `merge-after` with a clean undo —
# the action-first hero path. Carries an off-host link in a finding so the
# allow-list is exercised on this path too, not only the legacy one.
PR_TIER1_V2 = (
    "## Triage Receipt — PR #904: pin the request timeout default\n"
    "**Recommended lane:** standard (confidence: high; assigning rule: L-30)\n"
    "### References (RP-15)\n"
    "- **Linked:** [issue #21](https://github.com/LegalQuants/lq-ai/issues/21)\n"
    "### Findings\n"
    "**F-1 — minor** — the timeout default is unpinned; see "
    "[bad](https://evil.example.com/x).\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#904\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "findings:\n  - {id: F-1, severity: minor, disposition: relayable}\n"
    "findings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "burden:\n  overall: low\n  blockers: []\n"
    "  scope: low\n  review: low\n  tests: medium\n  carry: low\n  safety: low\n"
    "decision_scoping:\n  applied: n-a\n"
    "category: 2\ntier: 1\noutcome: merge-after\nundo: revert-clean\n"
    "-->\n"
)

# Same footer, an outcome value no glossary key covers: degrade, never crash.
PR_UNKNOWN_OUTCOME_V2 = PR_TIER1_V2.replace(
    "outcome: merge-after", "outcome: ponder-it-a-while")

# An irreversible-class undo must never read as reassurance (RV-03 / TG-06).
PR_IRREVERSIBLE_V2 = PR_TIER1_V2.replace(
    "outcome: merge-after", "outcome: discuss").replace(
    "undo: revert-clean", "undo: irreversible-class").replace(
    "tier: 1", "tier: 2")

# A nit-severity finding with no free-text body in the receipt: the caption
# must fall back to the glossary (severity:nit), never render empty.
# v0.7.3 — a full-fidelity record: the L-33 finding structure (file:line,
# impact, ask, the drafted suggestion block and its apply path) and the four
# evidence tables the receipt already carried and the deck used to drop on the
# floor (work log RP-21, anchor RP-02, vetting RP-04, self-attestation RP-04a).
PR_FULL_RECORD = (
    "## Triage Receipt — PR #912: retry the citation fetch\n"
    "**Recommended lane:** standard (confidence: high; assigning rule: L-30)\n"
    "### Work log (RP-21)\n"
    "\n"
    "| Act | What | Evidence | Result |\n"
    "| --- | --- | --- | --- |\n"
    "| read | the diff, hunk by hunk | 4 hunks in `src/fetcher/citation.py` | done |\n"
    "| canon | [canon:prd §3.2](https://github.com/LegalQuants/lq-ai/blob/main/docs/PRD.md#32-fetching) | the fetch contract | done |\n"
    "| canon | [not canon](https://evil.example.com/x) | a link from nowhere | done |\n"
    "| script | `check-breaking.sh` over the diff | no textual break detected | pass |\n"
    "| review | full-subsystem walk (L-32 check 4) | Tier-2 work; this was a quick pass | not-run |\n"
    "\n"
    "### Anchor\n"
    "\n"
    "| Kind | Reference | Verified |\n"
    "| --- | --- | --- |\n"
    "| issue+repro | [issue #388](https://github.com/LegalQuants/lq-ai/issues/388) | yes — repro run |\n"
    "\n"
    "### Security-vetting checklist\n"
    "\n"
    "| Checklist item | Result |\n"
    "| --- | --- |\n"
    "| No secrets or credentials in the diff | pass |\n"
    "| Dependency manifest untouched | n-a |\n"
    "\n"
    "#### Self-attestation cross-check\n"
    "\n"
    "| Template item | Claimed | Verified | Evidence |\n"
    "| --- | --- | --- | --- |\n"
    "| I added tests for my change | checked | verified-fail | no regression test — see F-1 |\n"
    "\n"
    "### Findings\n"
    "**F-1 — major** — `src/fetcher/citation.py:118` — the retry loop has no "
    "ceiling. Canon: [canon:prd §3.2](https://github.com/LegalQuants/lq-ai/blob/main/docs/PRD.md#32-fetching).\n"
    "Impact: a dead host pins a worker and the nightly ingest never finishes.\n"
    "Ask: could you cap the loop with the existing `MAX_RETRIES` constant?\n"
    "Disposition hint: relayable\n"
    "Scope: in-scope\n"
    "Suggested comment: Could we cap this with `MAX_RETRIES`? See [here](https://evil.example.com/pwn).\n"
    "Suggested change — paste as a review comment on `src/fetcher/citation.py:118`:\n"
    "```suggestion\n"
    "        for attempt in range(MAX_RETRIES):\n"
    "```\n"
    "Apply path: post the drafted comment on `src/fetcher/citation.py:118`.\n"
    "**F-2 — minor** — `src/fetcher/citation.py:131` — bare sleep constant.\n"
    "Impact: a backoff-policy change misses this call site.\n"
    "Ask: would you mind routing this through `backoff_seconds(attempt)`?\n"
    "Disposition hint: trivial\n"
    "Scope: follow-up\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#912\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "9f2c1ab7de44"}) +
    "deterministic_checks:\n"
    "  author_identity: n-a\n  manifest_only: n-a\n  semver_delta: n-a\n"
    "  no_new_packages: pass\n  osv_lookup: n-a\n  release_age: n-a\n  ci_green: pass\n"
    "findings:\n"
    "  - {id: F-1, severity: major, disposition: relayable, scope: in-scope}\n"
    "  - {id: F-2, severity: minor, disposition: trivial, scope: follow-up}\n"
    "findings_filtered: 0\n"
    "coverage:\n"
    "  - {item: code-quality, status: covered}\n"
    "  - {item: test-adequacy, status: not-covered}\n"
    "  - {item: runtime-behavior, status: never-by-design}\n"
    "  - {item: semantic-breaking-change, status: never-by-design}\n"
    "category: 3\ntier: 1\noutcome: merge-after\nundo: revert-clean\n"
    "-->\n"
)

# The same record on a DEPENDENCY item: the seven-point gate actually applied,
# so its figures are real and render.
PR_DEP_GATE = (
    "## Triage Receipt — PR #913: bump requests 2.31.0 -> 2.32.0\n"
    "**Recommended lane:** fast (confidence: high; assigning rule: L-10)\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#913\nlane: fast\n"
    "assigning_rule: L-10\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "deterministic_checks:\n"
    "  author_identity: pass\n  manifest_only: pass\n  semver_delta: pass\n"
    "  no_new_packages: pass\n  osv_lookup: pass\n  release_age: pass\n  ci_green: pass\n"
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "-->\n"
)

# v0.7.3 — an escalated record whose ledger is stated in the BODY (RP-17):
# residual sentences, a settled entry with its citation, a reserved-human row.
# The footer carries the counts; D-13 renders the panel over this ledger.
PR_LEDGER = (
    "## Triage Receipt — PR #931: add a tenant_id column\n"
    "**Recommended lane:** escalate (confidence: high; assigning rule: E-11)\n"
    "### Decision scoping (escalated items only — omitted otherwise)\n"
    "\n"
    "Escalation narrowed per rules/decision-scoping.md, at canon `3c1de99`:\n"
    "1 sub-question found settled · 2 residual decisions · 1 reserved-human.\n"
    "\n"
    "- Settled: whether row-level security exists in the storage engine — settled by "
    "[ADR-0014 §3](https://github.com/LegalQuants/lq-ai/blob/main/docs/adr/0014-storage.md).\n"
    "- **R-1 — lq-ai stores data for more than one tenant in one deployment.** "
    "[drafted: ADR-XXXX (DRAFT)]\n"
    "- **R-2 — tenant isolation is enforced at the query layer.** [drafted: ADR-XXXX (DRAFT)]\n"
    "- Reserved-human: whether the roadmap has room in M2 — reserving citation: RI-08.\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#931\nlane: escalate\n"
    "assigning_rule: E-11\nconfidence: high\ntriggers: [E-11]\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "7a1bb0c9de31"}) +
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "decision_scoping:\n  applied: full\n  questions: 4\n  settled: 1\n"
    "  residual: 2\n  reserved_human: 1\n  residuals:\n"
    "    - {id: R-1, kind: structural, artifact: adr-draft}\n"
    "    - {id: R-2, kind: structural, artifact: adr-draft}\n"
    "-->\n"
)

# The footer counts a residual the body never states — the count is the honest
# minimum, so the row renders as a row with its sentence missing.
PR_LEDGER_GAP = PR_LEDGER.replace(
    "    - {id: R-2, kind: structural, artifact: adr-draft}\n",
    "    - {id: R-2, kind: structural, artifact: adr-draft}\n"
    "    - {id: R-3, kind: forward-looking, artifact: de-stub}\n"
)

PR_NIT_ONLY = (
    "## Triage Receipt — PR #906: rename a local variable\n"
    "**Recommended lane:** standard (confidence: high; assigning rule: L-30)\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#906\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "findings:\n  - {id: F-1, severity: nit, disposition: trivial, scope: in-scope}\n"
    "findings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "-->\n"
)

# A finding carrying the new `scope` field (follow-up) and an `Impact:`/`Ask:`
# body (the receipt-side finding-schema change this renderer implements
# against). Severity major, so this also exercises the auto-open direction.
PR_SCOPED_FINDING = (
    "## Triage Receipt — PR #907: adjust cache eviction policy\n"
    "**Recommended lane:** standard (confidence: high; assigning rule: L-30)\n"
    "### Findings\n"
    "**F-1 — major** — The eviction policy change is unrelated to this PR's stated goal.\n"
    "Impact: Could evict hot cache entries under load spikes; not exercised by tests.\n"
    "Ask: Confirm whether this policy change belongs in a separate PR.\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: pr\nitem: legalquants/lq-ai#907\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "findings:\n  - {id: F-1, severity: major, disposition: structural, scope: follow-up}\n"
    "findings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "-->\n"
)

# Issue profile, the new IV-01 value `design` (design v0.7 §6/§9).
ISSUE_DESIGN = ISSUE_ESCALATE.replace(
    "recommendation: escalate", "recommendation: design\ncategory: 1\ntier: 3"
).replace("lane: escalate", "lane: standard"
).replace("**Recommendation:** Escalate", "**Recommendation:** Design")

ISSUE_ESCALATE_V2 = ISSUE_ESCALATE.replace(
    "lq-maintainer-agent:receipt:v1", "lq-maintainer-agent:receipt:v2"
).replace(
    "findings: []\nfindings_filtered: 0\n",
    "findings: []\nfindings_filtered: 0\n"
    "decision_scoping:\n  applied: partial\n  questions: 1\n  settled: 0\n"
    "  residual: 1\n  reserved_human: 0\n  residuals:\n"
    "    - {id: R-1, kind: forward-looking, artifact: de-stub}\n"
)

# The design-path artifact (templates/design-plan.md, design v0.7 §9): the
# third profile, carrying the same v2 footer with `profile: plan`, the fixed
# category-1 / tier-3 / route-to-design call, `undo: null` (a plan merges
# nothing), the additive `plan` counts block, and the `tone_gate` field. The
# renderer must read it as an ordinary action-first deck — no burden axes on
# this path, and no crash on footer keys it has no gloss for.
PLAN_V2 = (
    "## Design plan — PR #905: nightly digest of newly matched documents\n"
    "**Category:** 1 — greenfield (rule: G-02) · **Outcome:** route-to-design\n"
    "### Predicted obstacles (DP-05)\n"
    "- The tree has no scheduler, so \"nightly\" is itself a decision.\n"
    "### References (DP-04)\n"
    "- **Linked:** [DE-114](https://github.com/LegalQuants/lq-ai/issues/114) "
    "and [bad](https://evil.example.com/x)\n"
    "<!-- lq-maintainer-agent:receipt:v2\n"
    "profile: plan\nitem: legalquants/lq-ai#905\nkind: pr\nlane: standard\n"
    "assigning_rule: L-30\nconfidence: high\ntriggers: []\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "abc123def456"}) +
    "category: 1\ncategory_rule: G-02\ntier: 3\noutcome: route-to-design\n"
    "recommendation: n-a\nundo: null\ntone_gate: applied\n"
    "plan:\n  decisions: 4\n  settled: 1\n  adrs_drafted: 2\n  de_stubs: 1\n"
    "  obstacles: 3\n  atomic_changes: 5\n"
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n  - {item: code-review, status: never-by-design}\n"
    "  - {item: runtime-behavior, status: never-by-design}\n"
    "decision_scoping:\n  applied: n-a\n"
    "-->\n"
)

# Embedded drafts + recorded maintainer decision (decided 2026-07-26): the
# receipt carries the paste-ready drafts as fenced blocks and the human ruling
# as a body section; the deck renders them as cards. The comment deliberately
# contains a column-0 `---` divider (its attribution rule) and an off-host
# link, so fence-aware extraction and the allow-list are both exercised.
DRAFT_SECTIONS = (
    "### Maintainer decision\n\n"
    "Decided by @maintainer (2026-07-26): merge after the named fix lands.\n"
    "- Agent recommendation accepted; feedback: none.\n\n"
    "### Drafted public comment\n\n"
    "```markdown\n"
    "Hi @someone — this looks ready to merge once one change lands.\n\n"
    "Thanks for pinning the timeout default; see [bad](https://evil.example.com/x).\n\n"
    "---\n"
    "*Drafted by lq-maintainer-agent v0.2.0; reviewed and posted by @maintainer.*\n"
    "```\n\n"
    "### Drafted merge message\n\n"
    "```text\n"
    "Pin the request timeout default (#904)\n\n"
    "Triage: standard lane; receipt internal\n"
    "Signed-off-by: <maintainer name> <email>\n"
    "```\n\n"
)

PR_WITH_DRAFTS = PR_TIER1_V2.replace(
    "<!-- lq-maintainer-agent:receipt:v2\n",
    DRAFT_SECTIONS + "<!-- lq-maintainer-agent:receipt:v2\n"
).replace(
    "undo: revert-clean\n",
    "undo: revert-clean\n"
    "decision:\n  final_outcome: merge-after\n  alignment: accepted\n"
    "  verified: api\n  feedback_logged: false\n"
)

# An issue receipt that (wrongly) carries a `### Drafted merge message` section:
# the block is PR-profile-only (v0.7.2 §4, change 2), so the issue deck must not
# render it even when the text is sitting right there in the receipt.
ISSUE_WITH_MERGE_MESSAGE = ISSUE_ESCALATE.replace(
    "<!-- lq-maintainer-agent:receipt:v1\n",
    "### Drafted public comment\n\n"
    "```markdown\nHi @filer — noted, this goes to the committee.\n```\n\n"
    "### Drafted merge message\n\n"
    "```text\nAn issue has nothing to merge (#901)\n```\n\n"
    "<!-- lq-maintainer-agent:receipt:v1\n"
)

ISSUE_WITH_DRAFT = ISSUE_ESCALATE.replace(
    "<!-- lq-maintainer-agent:receipt:v1\n",
    "### Maintainer decision\n\n"
    "Decided by @maintainer: hold for the committee agenda.\n\n"
    "### Drafted public comment\n\n"
    "```markdown\nHi @filer — thanks for the detailed report.\n```\n\n"
    "<!-- lq-maintainer-agent:receipt:v1\n"
)

# Deep-dive cache report carrying a '### Below threshold' section (deck-only
# enrichment, skills/review-pr/SKILL.md Step 5). Includes an adversarial link:
# the link allow-list must hold in this section too.
REPORT_BELOW = (
    "# Long-form report — PR #900\n"
    "### Findings\n"
    "**F-1 — major** — the receipt-visible finding.\n"
    "### Below threshold\n"
    "- `gateway/app/client.py:44` — naming could match the module convention "
    "(code-quality pass, low confidence)\n"
    "- `docs/x.md:9` — see [ref](https://github.com/LegalQuants/lq-ai/issues/12) "
    "and [bad](https://evil.example.com/p) (anchor pass, low confidence)\n"
    "### Coverage notes\n"
    "- not part of the below-threshold section\n"
)

HIDDEN_TITLE = (
    "## Triage Receipt — issue #902: clean​title‮here\n"
    "**Recommendation:** Proceed (rule: IV-01)\n"
    "<!-- lq-maintainer-agent:receipt:v1\n"
    "profile: issue\nitem: legalquants/lq-ai#902\nlane: standard\n"
    "assigning_rule: L-30\nclassification: feature\nclassification_rule: C-02\n"
    "recommendation: proceed\nheld: false\n"
    + (FOOTER_PINNED % {"sha": "n-a"}) +
    "findings: []\nfindings_filtered: 0\n"
    "coverage:\n  - {item: runtime-behavior, status: never-by-design}\n"
    "-->\n"
)

# v0.7.6 — user acceptance (rules/uat.md, templates/receipt-pr.md RP-22). A
# `merge` outcome with both drafts, pinned to a full 40-hex head SHA so the
# UA-03 "passed at THIS head" comparison is exercised exactly. The RP-22 table
# carries an off-host link in a pr-body-sourced expectation: the UAT card
# renders body cells, so the allow-list must hold there too.
UAT_HEAD = "d" * 8 + "0123456789abcdef0123456789abcdef"
UAT_OLD = "e" * 8 + "0123456789abcdef0123456789abcdef"
UAT_SECTION = (
    "### User acceptance (RP-22)\n\n"
    "**Gate:** required — surface: rendered\n\n"
    "| id | screen | state | expected | source | verdict | evidence |\n"
    "| --- | --- | --- | --- | --- | --- | --- |\n"
    "| U-1 | /lq-ai/settings | desktop · light · signed-in | the timeout field "
    "shows 30s | [issue #21](https://github.com/LegalQuants/lq-ai/issues/21) | "
    "matches | u1-desktop-light.png |\n"
    "| U-2 | /lq-ai/settings | phone · dark | nothing clipped; see "
    "[x](https://evil.example.com/y) | pr-body | differs — the label overlaps "
    "the input | u2-phone-dark.png |\n\n"
)
UAT_BASE = PR_WITH_DRAFTS.replace(
    "pr_head_sha: abc123def456", "pr_head_sha: " + UAT_HEAD
).replace("outcome: merge-after", "outcome: merge").replace(
    "### Maintainer decision", UAT_SECTION + "### Maintainer decision")
# The same record with no Maintainer decision section, so the decision card is
# the agent's recommendation line alone.
UAT_BASE_NORULING = UAT_BASE.replace(
    "### Maintainer decision\n\n"
    "Decided by @maintainer (2026-07-26): merge after the named fix lands.\n"
    "- Agent recommendation accepted; feedback: none.\n\n", "")


def uat_receipt(gate, status, by="null", at="null", n=2, d=0, base=UAT_BASE):
    """UAT_BASE with an RP-22 `uat:` footer block (enumerated fields only)."""
    block = ("uat:\n  gate: %s\n  surface: rendered\n  new_surface: false\n"
             "  status: %s\n  by: %s\n  at_sha: %s\n  expectations: %d\n"
             "  differs: %d\n" % (gate, status, by, at, n, d))
    return base.replace("decision:\n  final_outcome", block + "decision:\n  final_outcome")


UAT_PENDING = uat_receipt("required", "pending")
UAT_PASSED = uat_receipt("required", "passed", "agent", UAT_HEAD, 2, 0)
UAT_STALE = uat_receipt("required", "passed", "agent", UAT_OLD, 2, 0)
UAT_FAILED = uat_receipt("required", "failed", "agent", UAT_HEAD, 2, 1)
UAT_RECOMMENDED = uat_receipt("recommended", "n-a")
UAT_NA = uat_receipt("n-a", "n-a")
UAT_UNKNOWN_GATE = uat_receipt("maybe-later", "passed", "agent", UAT_HEAD)
UAT_SHORT_SHA = uat_receipt("required", "passed", "maintainer", UAT_HEAD[:12])
UAT_PENDING_NORULING = uat_receipt("required", "pending", base=UAT_BASE_NORULING)


def docs_receipt(surface, routes="[]", pages=0, base=UAT_BASE):
    """UAT_BASE with an RP-23 `docs:` footer block (v0.8, enumerated only)."""
    block = ("docs:\n  surface: %s\n  routes: %s\n  pages_changed: %d\n"
             % (surface, routes, pages))
    return base.replace("decision:\n  final_outcome", block + "decision:\n  final_outcome")


DOCS_LISTED = docs_receipt("source-listed", "[start/what-it-touches, operate/install-docker-compose]")
DOCS_PAGE = docs_receipt("page-changed", "[start/quickstart]", 1)
DOCS_NONE = docs_receipt("none")
DOCS_WEIRD = docs_receipt("maybe-later", "[start/quickstart]")


# --------------------------------------------------------------------------
# Receipt footer v3 (templates/receipt-pr.md RP-24..RP-27, RI-16..RI-18):
# reviewed_at, method, review_status, supersedes, since_last, inconsistencies,
# rulings -- every block optional and additive, enumerated fields only.
# All identifiers below are synthetic.
# --------------------------------------------------------------------------
V3_A = "a" * 40
V3_B = "b" * 40
V3_C = "c" * 40

V3_SECTIONS = (
    "### Since last review\n\n"
    "The head moved from `aaaaaaaa` to `bbbbbbbb`: two commits, both on the timeout default.\n"
    "- **F-1** is resolved at the new head. <img src=x onerror=alert(1)>\n"
    "- **F-2** is still open; see [issue #21](https://github.com/LegalQuants/lq-ai/issues/21) "
    "and [bad](https://evil.example.com/x).\n\n"
    "### Inconsistencies with stated positions\n\n"
    "- **IC-1** — The change sets the default to 30 seconds. The stated text gives 60 seconds. "
    "<script>alert(1)</script>\n"
    "- **IC-2** — The change adds a retry loop. The stated text names none.\n\n"
)

V3_FOOTER_EXTRA = (
    "reviewed_at: 2026-12-23T08:00:00Z\n"
    "method:\n"
    "  passes: [anchor, quality, security, tests]\n"
    "  agent: inline\n"
    "  time_cap_minutes: 30\n"
    "review_status: open\n"
    "supersedes: " + V3_A + "\n"
    "since_last: {prior_head: " + V3_A + ", section: present}\n"
    "inconsistencies:\n"
    "  - {id: IC-1, document: docs/adr/0101-example.md, anchor: decision, doc_status: Accepted, "
    "canon_commit: " + V3_C + ", state: open, first_head: " + V3_B + "}\n"
    "  - {id: IC-2, document: docs/adr/0102-other.md, anchor: consequences, doc_status: Accepted, "
    "canon_commit: " + V3_C + ", state: closed-by-push, first_head: " + V3_A + "}\n"
    "rulings:\n"
    "  - {id: RL-1, raised_by: maintainer, answer: accepted, date: 2026-12-23}\n"
)


def v3_from(md, sections=V3_SECTIONS, extra=V3_FOOTER_EXTRA):
    """A v1/v2 fixture turned into a v3 receipt: marker bumped, the two visible
    sections inserted ahead of the footer, the v3 blocks appended to it."""
    marker = re.search(r"<!-- lq-maintainer-agent:receipt:v[12]\n", md).group(0)
    return md.replace(marker, sections + "<!-- lq-maintainer-agent:receipt:v3\n").replace(
        "-->\n", extra + "-->\n")


PR_V3 = v3_from(PR_WITH_DRAFTS)
ISSUE_V3 = v3_from(ISSUE_ESCALATE, extra=(
    V3_FOOTER_EXTRA.replace("supersedes: " + V3_A, "supersedes: null")
    .replace("prior_head: " + V3_A, "prior_head: n-a")
    .replace("first_head: " + V3_B, "first_head: n-a")
    .replace("first_head: " + V3_A, "first_head: n-a")))


# --------------------------------------------------------------------------
def main():
    print("render-deck renderer tests")
    print("root:", ROOT)

    mod = load_module()
    base = mod.repo_base()
    check("repo_base resolves canon:repo web base",
          base.startswith("https://github.com/") and "lq-ai" in base, base)

    # --- unit: URL allow-list ---
    check("allow: under canon:repo base",
          mod._url_allowed(base + "blob/main/docs/PRD.md", base))
    check("allow: github issues on any owner/repo",
          mod._url_allowed("https://github.com/o/r/issues/1", base))
    check("allow: github blob on any owner/repo",
          mod._url_allowed("https://github.com/o/r/blob/main/x.md", base))
    check("deny: off-host URL", not mod._url_allowed("https://evil.example.com/x", base))
    check("deny: javascript scheme", not mod._url_allowed("javascript:alert(1)", base))
    check("deny: non-https github", not mod._url_allowed("http://github.com/o/r/issues/1", base))
    check("deny: github non-item path", not mod._url_allowed("https://github.com/o/r/settings", base))

    # --- unit: render_linked drops disallowed link to label, keeps allowed ---
    html_out, _ = mod.render_linked(
        "see [bad](https://evil.example.com/x) and [good](%sissues/9)" % base, base)
    check("render_linked: disallowed -> inert label (no evil href)",
          "href=\"https://evil" not in html_out and ">bad<" not in html_out
          and "bad" in html_out)
    check("render_linked: allowed -> anchor",
          "<a href=\"%sissues/9\">good</a>" % base in html_out)

    # --- unit: render_linked must never lose text (regression: dropped tail /
    # empty output for link-free lines silently gutted the grounding cards) ---
    html_out, _ = mod.render_linked(
        "lead [ok](%sissues/9)). The tail after the last link survives." % base, base)
    check("render_linked: tail after last link kept",
          "The tail after the last link survives." in html_out, html_out)
    html_out, _ = mod.render_linked("no links at all — plain analysis text.", base)
    check("render_linked: link-free line kept verbatim",
          "no links at all — plain analysis text." in html_out, html_out)

    # --- unit: grounding card keeps intro, bucket text, and nested entries ---
    gmd = ("### References (IV-03)\n\n"
           "Searched **by the agent** (not the filer's claim).\n\n"
           "- **Duplicate:** none — no open issue proposes this.\n"
           "- **Adjacent:**\n"
           "  - [#287](https://github.com/LegalQuants/lq-ai/issues/287) — research-surface pressure.\n")
    ghtml = mod.render_grounding_card(gmd, base, r"References", "g-ref", "References")
    check("grounding: intro text kept", "Searched" in ghtml)
    check("grounding: bucket-line text kept", "none — no open issue proposes this." in ghtml)
    check("grounding: nested entry text kept", "research-surface pressure." in ghtml)

    # --- unit: CSS content glyphs are real escapes, not python-octal mangling ---
    glyphs = dict((m.group(1), m.group(2)) for m in re.finditer(
        r'grounding\.g-(ref|obs) li::before\{content:"([^"]*)"', mod.CSS))
    check("css: grounding glyphs are CSS escapes",
          glyphs.get("ref") == "\\2192" and glyphs.get("obs") == "\\25B8",
          repr(glyphs))

    # --- e2e: PR blocked deck ---
    rc, out = run(PR_BLOCKED)
    check("PR: exit 0", rc == 0, "rc=%d" % rc)
    check("PR: headline Blocked", "Blocked — resolve first" in out)
    check("PR: five high axis tiles", out.count('class="tile t-bad"') == 5,
          "count=%d" % out.count('class="tile t-bad"'))
    check("PR: References grounding card present", 'grounding g-ref' in out)
    check("PR: allowed ADR link emitted",
          'href="https://github.com/LegalQuants/lq-ai/blob/main/docs/adr/0022-x.md"' in out)
    check("PR: contributor evil URL NOT a live link", 'href="https://evil' not in out)
    check("PR: allowed issue link in finding emitted",
          'href="https://github.com/LegalQuants/lq-ai/issues/7"' in out)
    check("PR: coverage distinguishes never vs not-yet",
          "Never checked" in out and "Not yet — resumable" in out)
    check("PR v1: no Decisions-to-make panel (absent block == n-a)",
          "Decisions to make" not in out)

    # --- e2e: v2 decision-scoping panel (D-13) ---
    rc, out = run(PR_ESCALATE_V2)
    check("PR v2 escalate: exit 0", rc == 0, "rc=%d" % rc)
    check("PR v2 escalate: Decisions-to-make panel present", "Decisions to make" in out)
    check("PR v2 escalate: counts headline",
          "1 decisions to make" in out and "1 found settled" in out)
    check("PR v2 escalate: residual row with id", "R-1" in out)
    rc, out = run(PR_CLEAN_V2)
    check("PR v2 clean: exit 0", rc == 0, "rc=%d" % rc)
    check("PR v2 clean: no Decisions-to-make panel (D-00/RP-17)",
          "Decisions to make" not in out)
    rc, out = run(ISSUE_ESCALATE_V2)
    check("issue v2 escalate: exit 0", rc == 0, "rc=%d" % rc)
    check("issue v2 escalate: panel present", "Decisions to make" in out)
    check("issue v2 escalate: partial surfaced", "partial" in out)

    # --- e2e (v0.7.3): the decision ledger, not just its counts (D-13) ------
    # D-13 renders the panel "from the footer counts over the body ledger".
    # Before v0.7.3 only the counts and the enumerated artifact reached the
    # page, so an escalated deck named no decision to be made.
    rc, out = run(PR_LEDGER)
    vis = visible(out)
    check("ledger: exit 0", rc == 0, "rc=%d" % rc)
    check("ledger: each residual renders as its own sentence",
          "more than one tenant in one deployment" in vis
          and "enforced at the query layer" in vis, vis)
    check("ledger: the settled entry renders with its click-through citation",
          "row-level security exists in the storage engine" in vis
          and 'href="https://github.com/LegalQuants/lq-ai/blob/main/docs/adr/0014-storage.md"'
          in vis, vis)
    check("ledger: the reserved-human row renders, badged as never resolvable",
          "roadmap has room in M2" in vis and "Human-only" in vis, vis)
    check("ledger: the footer's reserved count reaches the headline",
          "1 reserved for a human" in vis, vis)
    _panel = out.split("Decisions to make", 1)[1].split("</section>", 1)[0]
    check("ledger: the artifact is a chip, not a paragraph per row",
          _panel.count(">draft ADR<") == 2
          and ">An agent-drafted, watermarked" not in _panel, _panel)
    check("ledger: the artifact gloss rides as a tooltip, and once in the how-to",
          'title="An agent-drafted, watermarked' in _panel
          and "watermarked, unadopted decision record"
          in out.split("How to read this page", 1)[1].split("</details>", 1)[0], out)
    check("ledger: the deck says where the drafted text actually is",
          "rides in the committee packet" in vis, vis)
    rc, out = run(PR_LEDGER_GAP)
    check("ledger: a counted-but-unstated residual still renders as a row",
          "R-3" in visible(out) and "not stated in this record" in visible(out),
          visible(out))

    # --- e2e: v0.7 action-first hero (footer carries `outcome`) ---
    rc, out = run(PR_TIER1_V2)
    check("PR v0.7: exit 0", rc == 0, "rc=%d" % rc)
    check("PR v0.7: hero leads with the action outcome, not the burden",
          "<h1>Ready to merge after one named change</h1>" in out
          and "<h1>Low burden" not in out)
    check("PR v0.7: undo path is the highlighted decision line",
          'class="undo' in out and "One revert puts this back" in out)
    check("PR v0.7: category + tier render as supporting detail",
          "Behaviour change" in out and "One focused pass" in out
          and 'class="ctx"' in out)
    check("PR v0.7: burden axes demoted to the auditor section",
          "How this was reviewed" in out and "internal evidence" in out
          and out.index("How this was reviewed") < out.index("tiles tiles-5"),
          "hero still owns the axes")
    check("PR v0.7: decision box states the human action",
          "One named change is asked for first" in out)
    check("PR v0.7: honesty rails intact",
          "What was <em>not</em> checked (on purpose)" in out
          and "Never checked" in out)
    check("PR v0.7: allow-list still holds on this path",
          'href="https://evil' not in out
          and 'href="https://github.com/LegalQuants/lq-ai/issues/21"' in out)

    # a legacy v2 footer (no v0.7 fields) keeps the burden-led hero exactly
    rc, out = run(PR_BLOCKED)
    check("PR legacy: burden hero, no action-first furniture",
          "Blocked — resolve first" in out and 'class="undo' not in out
          and "How this was reviewed" not in out)
    rc, out = run(PR_CLEAN_V2)
    check("PR v2 clean (no v0.7 fields): no action-first furniture",
          rc == 0 and 'class="undo' not in out
          and "How this was reviewed" not in out, "rc=%d" % rc)

    # an unrecognised enum degrades to raw text — never a crash, never a gloss
    rc, out = run(PR_UNKNOWN_OUTCOME_V2)
    check("PR v0.7 unknown outcome: exit 0", rc == 0, "rc=%d" % rc)
    check("PR v0.7 unknown outcome: rendered raw, warn state, no invented gloss",
          "Outcome: ponder-it-a-while" in out and "verdict s-warn" in out
          and "Ready to merge" not in out)

    # an irreversible undo never renders as reassurance (RV-03, TG-06)
    rc, out = run(PR_IRREVERSIBLE_V2)
    check("PR v0.7 irreversible: undo says it cannot be cleanly undone",
          rc == 0 and "cannot be cleanly undone" in out
          and "u-bad" in out, "rc=%d" % rc)

    # --- e2e: findings severity split, scope/disposition glossing, triggers ---
    # v0.7.2 §4: the findings card is part of the VISIBLE spine — never behind a
    # disclosure, whatever the severities. Only the minor/nit sub-card folds.
    rc, out = run(PR_BLOCKED)
    check("findings: visible card, never behind a click (major/blocking)",
          '<section class="card vcard findings"><h2>Findings' in visible(out)
          and "<summary>Findings" not in out, "rc=%d" % rc)
    rc, out = run(PR_TIER1_V2)
    check("findings: visible card even when only minor/nit findings exist",
          '<section class="card vcard findings"><h2>Findings' in visible(out)
          and "<summary>Findings" not in out)
    check("findings: minor findings still fold into the nested sub-disclosure",
          '<details class="dd sub"><summary>Minor findings' in out
          and "Minor findings" not in visible(out))
    rc, out = run(PR_NIT_ONLY)
    check("findings: nit-only renders as a visible card too",
          '<section class="card vcard findings"><h2>Findings' in visible(out),
          "rc=%d" % rc)
    check("findings: nit finding folds into the sub-disclosure",
          '<details class="dd sub"><summary>Minor findings' in out)
    check("findings: nit with no body text still gets a non-empty caption",
          "A nitpick" in out, out)
    rc, out = run(PR_SCOPED_FINDING)
    check("findings: exit 0", rc == 0, "rc=%d" % rc)
    # v0.7.3: severity / scope / disposition ride the finding as one-word
    # chips; the gloss is the chip's tooltip and renders once in the how-to
    # card, instead of a full sentence restated on every finding.
    check("findings: scope: follow-up rides as its own chip",
          '>follow-up<' in out, out)
    check("findings: disposition rides as its own chip",
          '>structural<' in out, out)
    _fsec = out.split('class="card vcard findings"', 1)[1].split("</section>", 1)[0]
    _howto = out.split("How to read this page", 1)[1].split("</details>", 1)[0]
    check("findings: the chip words are glossed in the how-to card",
          "need to hold this change up" in _howto
          and "Recommends closing this and opening an issue instead" in _howto, out)
    check("findings: the gloss is not restated as prose on every finding",
          ">Worth doing" not in _fsec and ">Recommends closing" not in _fsec, _fsec)
    check("findings: Impact/Ask reach the deck in their own slots, not as prose",
          "<dt>change</dt>" in out and "<dt>why</dt>" in out
          and "Could evict hot cache entries" in out
          and "Confirm whether this policy change belongs" in out
          and "Impact:" not in visible(out) and "Ask:" not in visible(out), out)

    # --- e2e (v0.7.3): the L-33 structure survives into the deck ---------
    # Field feedback: "findings appear as a glob of text ... I can't tell what
    # the finding wants me to change and where." Every labelled slot the
    # receipt writes gets its own slot on the page, and the drafted
    # replacement stays a verbatim, click-to-select block.
    rc, out = run(PR_FULL_RECORD)
    vis = visible(out)
    check("L-33: exit 0", rc == 0, "rc=%d" % rc)
    check("L-33: where / change / why render as their own slots",
          "<dt>where</dt>" in vis and "<dt>change</dt>" in vis
          and "<dt>why</dt>" in vis, vis)
    check("L-33: the label words themselves never render as prose",
          "Impact:" not in vis and "Ask:" not in vis
          and "Disposition hint:" not in vis and "Apply path:" not in vis, vis)
    check("L-33: the location links to the reviewed head SHA, line-anchored",
          'href="https://github.com/LegalQuants/lq-ai/blob/9f2c1ab7de44/'
          'src/fetcher/citation.py#L118"' in vis, vis)
    check("L-33a: the suggestion block survives VERBATIM and click-to-select",
          '<pre class="receipt paste">        for attempt in range(MAX_RETRIES):'
          '</pre>' in vis, vis)
    _fsec = out.split('class="card vcard findings"', 1)[1].split("</section>", 1)[0]
    check("L-33a: the fence is never chewed into an inline code span",
          "<code>suggestion" not in out and "``suggestion" not in _fsec, _fsec)
    check("L-33a: the apply path renders with the finding, not as prose",
          'class="fapply"' in vis, vis)
    check("L-33: a finding with a drafted replacement is marked as one",
          "one-click apply" in vis, vis)
    check("L-33: the drafted per-finding comment is paste-ready",
          "Could we cap this with" in out, out)
    # The drafted comment is a paste-ready block: it carries the URL as
    # escaped, inert text on purpose (paste fidelity). What must never happen
    # is a live href — including from the verbatim record at the foot of the
    # page, which is rendered as <pre>, not as markup.
    check("L-33: injection — a contributor URL inside a finding stays inert",
          'href="https://evil.example.com' not in out
          and "<a href" not in _fsec.split("paste\">", 1)[-1].split("</pre>", 1)[0],
          _fsec)

    # the scan strip: every finding, highest severity first, one click away
    check("strip: renders with two or more findings", 'class="fstrip"' in vis, vis)
    check("strip: links to each finding's card",
          'href="#F-1"' in vis and 'href="#F-2"' in vis, vis)
    check("strip: lists the folded minor finding too",
          "citation.py:131" in vis, vis)
    check("strip: marks which findings carry a one-click replacement",
          vis.count("⚡") == 1, vis)
    check("findings: cards carry their anchor ids", 'id="F-1"' in out, out)
    rc, out2 = run(PR_SCOPED_FINDING)          # exactly one finding
    check("strip: absent on a single-finding deck",
          'class="fstrip"' not in out2, out2)

    # --- e2e (v0.7.3): "What I checked" — the run's own evidence, VISIBLE ---
    # Field feedback: the deck "hardly shows what you actually do when you run
    # the skill so that I can track what you checked". These four tables were
    # already in the record; only the raw dump at the foot of the page carried
    # them.
    rc, out = run(PR_FULL_RECORD)
    vis = visible(out)
    check("evidence: the card is visible, never behind a click",
          'class="card vcard evid"' in vis and "<summary>What I checked" not in out,
          vis)
    check("evidence: work-log acts and their evidence render",
          "the diff, hunk by hunk" in vis and "4 hunks in" in vis
          and "no textual break detected" in vis, vis)
    check("evidence: a skipped pass renders as not-run, never as silence",
          "full-subsystem walk" in vis and "not-run" in vis, vis)
    check("evidence: work-log canon citations stay click-through",
          'href="https://github.com/LegalQuants/lq-ai/blob/main/docs/PRD.md' in vis,
          vis)
    check("evidence: injection — an off-host work-log link stays inert",
          'href="https://evil.example.com' not in out, out)
    check("evidence: the anchor determination renders", "issue #388" in vis, vis)
    check("evidence: the vetting checklist renders",
          "No secrets or credentials in the diff" in vis, vis)
    check("evidence: an n-a vetting row is not dressed up as a check that ran",
          "Dependency manifest untouched" not in vis, vis)
    check("evidence: the self-attestation cross-check renders with its evidence",
          "I added tests for my change" in vis and "verified-fail" in vis
          and "no regression test" in vis, vis)
    rc, out = run(PR_CLEAN_V2)
    check("evidence: no card when the record carries no evidence to show",
          'class="card vcard evid"' not in out, out)

    # --- e2e (v0.7.3): the seven-point gate is the DEPENDENCY gate ----------
    rc, out = run(PR_FULL_RECORD)
    check("gate: no safety-gate tile on a non-dependency item",
          "Safety gate" not in out, out)
    check("gate: the checks that DID run still render as evidence",
          "No new packages slipped in" in visible(out)
          or "Automated tests" in visible(out), visible(out))
    rc, out = run(PR_DEP_GATE)
    check("gate: the tile and meter render on a real dependency item",
          "Safety gate" in out and 'class="meter"' in out, out)
    check("gate: the row-by-row gate stays folded, for auditors",
          "The dependency gate, row by row" in out, out)

    # --- e2e (v0.7.3): standing caveats are not "next steps" ---------------
    rc, out = run(PR_FULL_RECORD)
    vis = visible(out)
    check("next steps: a never-checked item is not restated as an action",
          "Next steps to check" not in vis
          or "A PASS is the absence of one signal" not in
          vis.split("Next steps to check", 1)[1].split("</section>", 1)[0], vis)
    check("honesty rail: every never-checked item still renders, unresolvable",
          "Breaking changes the diff text cannot show" in out
          and "Never checked" in out, out)
    check("honesty rail: the runtime caveat is still stated exactly once visibly",
          vis.count("does not confirm this actually works at runtime")
          + vis.count("did not confirm this actually works at runtime") == 1, vis)

    # --- e2e: renderer version stamp (a stale installed plugin is visible on
    # the artifact itself, not just via the receipt's pinned agent_version) ---
    rc, out = run(PR_BLOCKED)
    check("provenance: renderer stamp present", "Rendered by lq-maintainer-agent v" in out
          and "renderer" in out, out)

    # --- e2e: "Why this escalated" card (fired E-NN triggers, glossed) ---
    rc, out = run(PR_BLOCKED)  # carries triggers: [E-10]
    check("triggers: Why this escalated card present", "Why this escalated" in out)
    check("triggers: fired trigger glossed, not left raw",
          "Adds or changes a file that instructs AI agents" in out)
    rc, out = run(PR_CLEAN_V2)  # triggers: []
    check("triggers: no card when nothing fired", "Why this escalated" not in out)
    rc, out = run(ISSUE_ESCALATE)  # no `triggers` key at all (pre-field footer)
    check("triggers: no crash / no card on a footer with no triggers key",
          rc == 0 and "Why this escalated" not in out, "rc=%d" % rc)

    # --- e2e: embedded drafts + maintainer decision (decided 2026-07-26) ---
    rc, out = run(PR_WITH_DRAFTS)
    vis = visible(out)
    check("drafts PR: exit 0", rc == 0, "rc=%d" % rc)
    check("drafts PR: ONE visible card carries both paste-ready blocks (v0.7.2 §4)",
          out.count('class="card vcard drafts"') == 1
          and in_order(vis, "What you’d tell the contributor",
                       "The drafted comment", "The drafted merge message")
          and "paste-ready" in vis)
    check("drafts PR: block is one-click-selectable (user-select:all, no JS)",
          'class="receipt paste"' in vis and "user-select:all" in out
          and "<script" not in out)
    check("drafts PR: comment survives its own --- divider (attribution kept)",
          "reviewed and posted by @maintainer" in vis)
    check("drafts PR: merge-message block carries the drafted subject",
          "Pin the request timeout default (#904)" in vis)
    check("drafts PR: off-host URL inside a draft is inert text, never a href",
          'href="https://evil' not in out)
    check("drafts PR: the ruling leads ONE decision card, not a second card",
          out.count('class="card decision"') == 1
          and in_order(vis, "What the maintainer decided",
                       "merge after the named fix lands",
                       "The agent had recommended:"))
    check("drafts PR: decision footer block parses (additive, no crash)",
          "verdict" in out)  # rc==0 above is the real assertion; keep a probe
    rc, out = run(PR_TIER1_V2)
    check("no drafts: draft + decision cards absent, not empty",
          "The drafted comment" not in out
          and "The drafted merge message" not in out
          and "What the maintainer decided" not in out)
    rc, out = run(ISSUE_WITH_DRAFT)
    check("drafts issue: exit 0", rc == 0, "rc=%d" % rc)
    check("drafts issue: comment card present and visible",
          "The drafted comment" in visible(out)
          and "thanks for the detailed report" in visible(out))
    check("drafts issue: the ruling leads ONE decision card",
          out.count('class="card decision"') == 1
          and "What the maintainer decided" in visible(out)
          and "hold for the committee agenda" in visible(out))
    check("drafts issue: no merge-message card on the issue profile",
          "The drafted merge message" not in out)

    # ---------------------------------------------------------------------
    # v0.7.2 §4 — deck leanness (docs/proposals/deck-leanness.md).
    # Reordering and demoting, never deleting: the two named regressions from
    # the proposal, plus the visible spine and the v0.6 §8 honesty rail that
    # the reordering must not have loosened.
    # ---------------------------------------------------------------------
    RUNTIME_GLOSS = "Exercise the affected feature yourself before merging."

    # (a) the runtime caveat is stated ONCE in the visible region: the top alert
    # keeps it; the Next-steps builder suppresses the never-by-design entry the
    # alert already rendered (change 3). The not-checked card keeps its own copy
    # — folded, so it is evidence, not a third reading of the same sentence.
    rc, out = run(PR_TIER1_V2)
    vis = visible(out)
    check("leanness: coverage:runtime-behavior gloss renders exactly ONCE visibly",
          rc == 0 and vis.count(RUNTIME_GLOSS) == 1,
          "visible=%d total=%d" % (vis.count(RUNTIME_GLOSS), out.count(RUNTIME_GLOSS)))
    _ns = vis.split('class="card nextsteps"', 1)
    check("leanness: the one visible copy is the top alert, not a Next step",
          "<strong>Not checked:</strong>" in vis
          and (len(_ns) == 1 or RUNTIME_GLOSS not in _ns[1]))
    check("leanness: the not-checked card still keeps its own copy (v0.6 §8)",
          out.count(RUNTIME_GLOSS) >= 2 and "Why each of these is not checked" in out)

    # (b) the merge-message block is PR-profile-only: absent from an issue deck
    # even when the receipt carries a `### Drafted merge message` section.
    rc, out = run(ISSUE_WITH_MERGE_MESSAGE)
    vis = visible(out)
    check("leanness: issue deck renders the drafted comment", rc == 0
          and "this goes to the committee" in vis, "rc=%d" % rc)
    check("leanness: merge-message block ABSENT from the issue-profile deck",
          "The drafted merge message" not in vis
          and "An issue has nothing to merge (#901)" not in vis)

    # the visible spine, in order (proposal §1, blocks 1–10)
    rc, out = run(PR_WITH_DRAFTS)
    vis = visible(out)
    check("leanness: visible spine is in the v0.7.2 order",
          in_order(vis,
                   'class="card verdict',                 # 1 hero
                   '<strong>Not checked:</strong>',       # 2 runtime alert
                   'class="card decision"',               # 3 the decision
                   'class="card vcard findings"',         # 4 findings
                   'class="card vcard drafts"',           # 5 the drafts
                   'class="card grounding g-ref"',        # 6 references
                   'class="card nextsteps"',              # 7 next steps
                   'class="tiles"',                       # 8 glance tiles
                   'class="sec-h"',                       # 10 the folded detail
                   'class="foot"'),                       # 11 provenance
          "spine out of order")
    check("leanness: one closed 'How to read this page' card, JS-free",
          out.count("How to read this page") == 1
          and '<details class="dd howto"><summary>How to read this page' in out
          and "How to read this page" not in vis
          and "<script" not in out)
    check("leanness: the standing disclaimers consolidate into that card",
          'class="standing"' not in out
          and "A human decides, every time" in out
          and "The agent has not merged, approved, closed, labelled, filed, "
              "or posted anything." in out)

    # change 5 — "What was not checked" shrinks to badge + title, gloss folds
    # ONE level. The item itself must still render and must never read as
    # resolved (v0.6 §8, restated in v0.7.2 §4).
    rc, out = run(PR_BLOCKED)
    nc = out.split("What was <em>not</em> checked", 1)[1]
    nc_head = nc.split('<details class="dd sub">', 1)[0]
    check("leanness: not-checked shows badge + title without its gloss",
          "Never checked" in nc_head
          and "Whether the code actually runs correctly" in nc_head
          and "Human-only" in nc_head
          and "Do you trust this contributor" in nc_head
          and RUNTIME_GLOSS not in nc_head)
    check("leanness: the gloss moved exactly one level, into the sub-disclosure",
          '<details class="dd sub"><summary>Why each of these is not checked' in nc
          and RUNTIME_GLOSS in nc)
    check("leanness: human-only judgments keep their gloss too (nothing deleted)",
          "The agent scores changes, never people" in nc)

    # --- e2e: below-threshold card (deck-only, from the cache report) ---
    check("PR without report arg: no below-threshold card",
          "Below threshold" not in run(PR_BLOCKED)[1])
    with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as tf:
        tf.write(REPORT_BELOW)
        report_path = tf.name
    try:
        rc, out = run(PR_BLOCKED, args=[report_path])
        check("PR with report: exit 0", rc == 0, "rc=%d" % rc)
        check("PR with report: below-threshold card present",
              "Below threshold — low-confidence notes" in out)
        check("PR with report: both bullets rendered, section-bounded",
              out.count('class="ci c-na"') == 2
              and "not part of the below-threshold section" not in out,
              "count=%d" % out.count('class="ci c-na"'))
        check("PR with report: marked deck-only", "deck only" in out)
        check("PR with report: allowed link emitted",
              'href="https://github.com/LegalQuants/lq-ai/issues/12"' in out)
        check("PR with report: evil URL in report NOT a live link",
              'href="https://evil' not in out)
    finally:
        os.unlink(report_path)
    rc, out = run(PR_BLOCKED, args=["/nonexistent/report.md"])
    check("PR with missing report: fail-open exit 0, no card",
          rc == 0 and "Below threshold" not in out, "rc=%d" % rc)

    # --- e2e: issue escalate deck ---
    rc, out = run(ISSUE_ESCALATE)
    check("issue: exit 0", rc == 0, "rc=%d" % rc)
    check("issue: Escalate headline",
          "Escalate — a named set of decisions needs more than one person" in out)
    check("issue: obstacles + references cards", 'grounding g-obs' in out and 'grounding g-ref' in out)
    check("issue: NO burden tiles element", '<div class="tiles' not in out)
    check("issue: NO safety-gate element", 'Safety gate</span>' not in out and '<div class="meter"' not in out)
    check("issue: evil URL inert", 'href="https://evil' not in out)
    check("issue: allowed issue link emitted",
          'href="https://github.com/LegalQuants/lq-ai/issues/5"' in out)
    check("issue: next-step derived from recommendation", "committee / roadmap agenda" in out)

    # --- e2e: issue `design` recommendation (IV-01, new in v0.7) ---
    rc, out = run(ISSUE_DESIGN)
    check("issue design: exit 0", rc == 0, "rc=%d" % rc)
    check("issue design: headline glossed, not raw",
          "This is a feature idea that deserves a design plan" in out
          and "Recommendation: design" not in out)
    check("issue design: decision line names the runnable command with the number",
          "/lq-maintainer:design-plan issue 901" in out)
    check("issue design: informational state, not an alarm", "verdict s-info" in out)
    check("issue design: category renders as supporting detail",
          "New feature" in out and 'class="ctx"' in out)
    check("issue design: no burden axes anywhere", '<div class="tiles' not in out)

    # --- e2e: the design-plan deck (profile: plan, new in v0.7) ---
    rc, out = run(PLAN_V2)
    check("plan: exit 0", rc == 0, "rc=%d" % rc)
    check("plan: action-first design hero, glossed from the outcome",
          "<h1>Bigger than a code review — this needs a design plan</h1>" in out)
    check("plan: informational state, not an alarm", "verdict s-info" in out)
    check("plan: decision line names the runnable command with the number",
          "/lq-maintainer:design-plan pr 905" in out)
    check("plan: category + tier render as supporting detail",
          "New feature" in out and "Committee or design path" in out
          and 'class="ctx"' in out)
    check("plan: burden axes nowhere on this path",
          "tiles tiles-5" not in out and 'class="tile t-bad"' not in out)
    check("plan: auditor card present",
          "How this was reviewed" in out and "internal evidence" in out)
    check("plan: no undo furniture — `undo: null` reads as absent, not as a gloss",
          'class="undo' not in out and "Undo path recorded" not in out)
    check("plan: allow-list still holds on this path",
          'href="https://evil' not in out
          and 'href="https://github.com/LegalQuants/lq-ai/issues/114"' in out)

    # --- e2e: issue decompose deck ---
    rc, out = run(ISSUE_DECOMPOSE)
    check("issue decompose: headline", "Decompose into smaller issues" in out)
    check("issue decompose: warn state", 'verdict s-warn' in out)

    # --- e2e: hidden-character title is stripped + flagged ---
    rc, out = run(HIDDEN_TITLE)
    check("hidden-title: zero-width char removed from output", "​" not in out)
    check("hidden-title: flagged to reviewer", "Hidden characters were found" in out)

    # ---------------------------------------------------------------------
    # v0.7.6 — user acceptance: the optional `uat:` footer block (RP-22).
    # ---------------------------------------------------------------------
    HOLD = "Not yet seen running at this version"
    QUAL = "except the screens the UAT card lists"

    def decision_card(html):
        return html.split('class="card decision"', 1)[1].split("</section>", 1)[0]

    def drafts_card(html):
        return html.split('class="card vcard drafts"', 1)[1].split("</section>", 1)[0]

    def merge_block(html):
        return drafts_card(html).split("The drafted merge message", 1)[1]

    def runtime_row(html):
        """The never-checked rail's runtime line (badge + title), or ''."""
        nc = html.split("What was <em>not</em> checked", 1)[1]
        nc = nc.split('<details class="dd sub">', 1)[0]
        for li in re.findall(r"<li>.*?</li>", nc):
            if "Whether the code actually runs correctly" in li:
                return li
        return ""

    # ---------------------------------------------------------------------
    # v0.8 — documentation surface: the optional `docs:` footer block (RP-23).
    # One line on the decision card, never a hold, nothing when absent/none.
    # ---------------------------------------------------------------------
    rc, out = run(UAT_BASE)
    check("docs absent: no documentation line", rc == 0 and "docsnote" not in out, "rc=%d" % rc)
    rc, out = run(DOCS_NONE)
    check("docs none: renders as absent", rc == 0 and "docsnote" not in out, "rc=%d" % rc)
    rc, out = run(DOCS_LISTED)
    dc = out.split('class="card decision"', 1)[1].split("</section>", 1)[0]
    check("docs source-listed: one line on the decision card naming the routes",
          rc == 0 and dc.count("docsnote") == 1 and "start/what-it-touches" in dc
          and "operate/install-docker-compose" in dc, dc)
    check("docs source-listed: never a hold — merge headline and paste-ready message unchanged",
          "<h1>Ready to merge</h1>" in out and "not ready to paste" not in out, out[:200])
    rc, out = run(DOCS_PAGE)
    dc = out.split('class="card decision"', 1)[1].split("</section>", 1)[0]
    check("docs page-changed: glossed caption and the route",
          rc == 0 and "docsnote" in dc and "start/quickstart" in dc
          and ("built from was edited" in dc or "page-changed" in dc), dc)
    rc, out = run(DOCS_WEIRD)
    dc = out.split('class="card decision"', 1)[1].split("</section>", 1)[0]
    check("docs unknown vocabulary: degrades to 'does not recognise', never hidden",
          rc == 0 and "does not recognise" in dc and "maybe-later" in dc, dc)

    # (a) absent block — every pre-v0.7.6 fixture renders no UAT furniture,
    # and a record whose BODY carries an RP-22 section but whose footer does
    # not still renders nothing new: the card is footer-driven only.
    for name, md in (("PR_BLOCKED", PR_BLOCKED), ("PR_TIER1_V2", PR_TIER1_V2),
                     ("PR_WITH_DRAFTS", PR_WITH_DRAFTS), ("PR_FULL_RECORD", PR_FULL_RECORD),
                     ("PLAN_V2", PLAN_V2), ("ISSUE_ESCALATE", ISSUE_ESCALATE),
                     ("UAT_BASE (body section, no footer block)", UAT_BASE)):
        rc, out = run(md)
        check("uat absent: %s renders no UAT furniture" % name,
              rc == 0 and "Seen running?" not in out and "uathold" not in out
              and "not ready to paste" not in out and QUAL not in out
              and 'class="card vcard uat"' not in out, "rc=%d" % rc)
    rc, out = run(UAT_BASE)
    check("uat absent: the merge message stays paste-ready",
          '<pre class="receipt paste">Pin the request timeout default (#904)'
          in merge_block(out), merge_block(out))
    check("uat absent: a `merge` headline is unchanged",
          "<h1>Ready to merge</h1>" in out, out)
    rc, out = run(UAT_NA)
    check("uat gate n-a: no card, no hold, no qualifier (renders as absent)",
          rc == 0 and "Seen running?" not in out and "uathold" not in out
          and "not ready to paste" not in out and QUAL not in out
          and "<h1>Ready to merge</h1>" in out, "rc=%d" % rc)

    # (b) required + pending: one hold line, merge message not ready to paste
    rc, out = run(UAT_PENDING)
    vis = visible(out)
    check("uat pending: exit 0", rc == 0, "rc=%d" % rc)
    check("uat pending: the decision card carries exactly one hold line",
          decision_card(out).count(HOLD) == 1 and "uathold" in decision_card(out),
          decision_card(out))
    check("uat pending: the hold line rides under a recorded ruling too",
          "What the maintainer decided" in decision_card(out), decision_card(out))
    rc2, out2 = run(UAT_PENDING_NORULING)
    check("uat pending: the hold line is there with no ruling recorded",
          rc2 == 0 and decision_card(out2).count(HOLD) == 1, decision_card(out2))
    check("uat pending: the merge message is marked not ready to paste",
          "not ready to paste" in merge_block(out)
          and "Pin the request timeout default (#904)" in merge_block(out), merge_block(out))
    check("uat pending: the not-ready merge message loses its one-click select",
          '<pre class="receipt paste">Pin the request' not in out
          and '<pre class="receipt">Pin the request' in out, merge_block(out))
    check("uat pending: the drafted comment is untouched (still paste-ready)",
          "not ready" not in drafts_card(out).split("The drafted merge message", 1)[0]
          and '<pre class="receipt paste">Hi @someone' in drafts_card(out), drafts_card(out))
    check("uat pending: a `merge` outcome reads as merge — after it is seen running",
          "<h1>Ready to merge — after it has been seen running</h1>" in out
          and "verdict s-warn" in out, out)
    check("uat pending: the card is visible, directly under the decision",
          in_order(vis, 'class="card decision"', 'class="card vcard uat"',
                   'class="card vcard findings"'), vis)
    _card = out.split('class="card vcard uat"', 1)[1].split("</section>", 1)[0]
    check("uat pending: the card states gate, status and who, in plain words",
          "Seen running?" in _card and "Must be seen running before it merges" in _card
          and "Not yet seen running" in _card and "Nobody has run it yet" in _card
          and "2 expectations" in _card, _card)
    check("uat pending: the card lists the screens, before any verdict is claimed",
          "What should be seen, screen by screen" in _card and "/lq-ai/settings" in _card,
          _card)
    check("uat pending: injection — an off-host link in an expectation stays inert",
          'href="https://evil' not in out
          and 'href="https://github.com/LegalQuants/lq-ai/issues/21"' in _card, _card)
    check("uat pending: next steps name the hold",
          "Hold the merge until it has been looked at" in
          vis.split('class="card nextsteps"', 1)[-1], vis)
    check("uat pending: the runtime line is NOT qualified — nothing was seen",
          QUAL not in out and "Never checked" in runtime_row(out), runtime_row(out))
    check("uat pending: the UAT acronym is glossed in the how-to card",
          "A user acceptance test (UAT)" in
          out.split("How to read this page", 1)[1].split("</details>", 1)[0], out)

    # (c) required + passed at the reviewed head: the gate is met
    rc, out = run(UAT_PASSED)
    check("uat passed at head: exit 0", rc == 0, "rc=%d" % rc)
    check("uat passed at head: no hold line anywhere",
          HOLD not in out and "uathold" not in out, decision_card(out))
    check("uat passed at head: the merge message is paste-ready again",
          "not ready to paste" not in out
          and '<pre class="receipt paste">Pin the request timeout default (#904)' in out,
          merge_block(out))
    check("uat passed at head: the `merge` headline is unqualified",
          "<h1>Ready to merge</h1>" in out, out)
    _card = out.split('class="card vcard uat"', 1)[1].split("</section>", 1)[0]
    check("uat passed at head: card shows status, who, and the short head SHA",
          "Seen running — everything matched" in _card
          and "Run by the agent" in _card and UAT_HEAD[:10] in _card
          and "not the reviewed commit" not in _card, _card)

    # (d) passed at a STALE SHA: counts for nothing (UA-03, MS-12)
    rc, out = run(UAT_STALE)
    _card = out.split('class="card vcard uat"', 1)[1].split("</section>", 1)[0]
    check("uat stale: exit 0", rc == 0, "rc=%d" % rc)
    check("uat stale: the hold line is back",
          decision_card(out).count(HOLD) == 1, decision_card(out))
    check("uat stale: the merge message is not ready to paste",
          "not ready to paste" in merge_block(out), merge_block(out))
    check("uat stale: the card says the result no longer counts, and at which commit",
          "no longer counts" in _card and UAT_OLD[:10] in _card
          and "not the reviewed commit" in _card, _card)
    check("uat stale: a stale look never qualifies the runtime line",
          QUAL not in out, runtime_row(out))
    rc, out = run(UAT_SHORT_SHA)
    check("uat short at_sha: a non-40-hex SHA never satisfies the gate",
          rc == 0 and decision_card(out).count(HOLD) == 1
          and "not ready to paste" in merge_block(out), decision_card(out))

    # (e) failed at the head: merge is off the table until resolved
    rc, out = run(UAT_FAILED)
    _card = out.split('class="card vcard uat"', 1)[1].split("</section>", 1)[0]
    check("uat failed: exit 0", rc == 0, "rc=%d" % rc)
    check("uat failed: the decision card holds, on the bad accent",
          "something differed" in decision_card(out)
          and 'class="decnote uathold d-bad"' in decision_card(out), decision_card(out))
    check("uat failed: the merge message is not ready to paste",
          "not ready to paste" in merge_block(out), merge_block(out))
    check("uat failed: a `merge` outcome never reads as ready",
          "<h1>Ready to merge" not in out
          and "<h1>Seen running — something differed</h1>" in out, out)
    check("uat failed: the card shows the counts and each verdict as its badge",
          "1 differed" in _card and "The screens it looked at" in _card
          and 'g-bad">differs<' in _card and 'g-ok">matches<' in _card
          and "the label overlaps the input" in _card, _card)

    # (f) recommended: a suggested step, never a gate
    rc, out = run(UAT_RECOMMENDED)
    _card = out.split('class="card vcard uat"', 1)[1].split("</section>", 1)[0]
    check("uat recommended: exit 0", rc == 0, "rc=%d" % rc)
    check("uat recommended: no hold line, merge message paste-ready",
          "uathold" not in out and HOLD not in out and "not ready to paste" not in out
          and '<pre class="receipt paste">Pin the request' in out, decision_card(out))
    check("uat recommended: the card says it is not required",
          "Worth seeing running — not required" in _card and "suggested" in _card, _card)
    check("uat recommended: it is a next step, not a hold",
          "suggested next step, not a condition for merging" in
          visible(out).split('class="card nextsteps"', 1)[-1], visible(out))
    check("uat recommended: the `merge` headline is unchanged",
          "<h1>Ready to merge</h1>" in out, out)

    # an unrecognised gate ratchets to required — never lighter (UA-11)
    rc, out = run(UAT_UNKNOWN_GATE)
    check("uat unknown gate: read as required, shown raw, and held unless met",
          rc == 0 and "maybe-later" in out and "read as required" in out
          and "uathold" not in out, out)   # passed at head -> met even as required

    # (g) the runtime qualifier NEVER renders the item as resolved
    for name, md in (("passed", UAT_PASSED), ("failed", UAT_FAILED)):
        rc, out = run(md)
        vis = visible(out)
        row = runtime_row(out)
        check("uat qualifier (%s): the runtime line carries the qualifier" % name,
              QUAL in row, row)
        check("uat qualifier (%s): …and keeps its Never-checked badge" % name,
              '<span class="never">Never checked</span>' in row
              and "Not yet" not in row and "covered" not in row.lower(), row)
        check("uat qualifier (%s): the alert still reads Not checked, once" % name,
              vis.count("<strong>Not checked:</strong>") == 1
              and "was run or watched" in vis
              and "exercise the rest of the affected feature yourself" in vis, vis)
        check("uat qualifier (%s): the qualified gloss folds with the rest" % name,
              "Why each of these is not checked" in out
              and "seeing a screen look right is still not a check" in out, out)

    # --- receipt footer v3 (RP-24..RP-27, RI-16..RI-18) ---
    import hashlib

    # (a) a v1/v2 receipt renders byte-for-byte as it did before v3 existed.
    # Rendered against an empty plugin root, so the glossary, the plugin
    # version and the canon base cannot move the hash. If a deliberate change
    # to the v1/v2 deck ever lands, these three digests are what it changes.
    with tempfile.TemporaryDirectory() as empty_root:
        for name, md, digest in (
                ("v2 PR with drafts", PR_WITH_DRAFTS,
                 "2312943c0a179ebee2aafd77392b490b98e7b3fe42192d2d2c52dc42e47297ff"),
                ("v1 PR, blocked", PR_BLOCKED,
                 "eb70a42686219eb3124c05d299abe6acde459730c0f011d2ab684eddc6149bb5"),
                ("v1 issue with draft", ISSUE_WITH_DRAFT,
                 "7a2db34d7cc18b879d360e5cf42b75e8011f1023e4aa37476a3ff01e1c0f9423")):
            rc, out = run(md, extra_env={"CLAUDE_PLUGIN_ROOT": empty_root})
            check("v3 byte-for-byte: %s renders exactly as before" % name,
                  rc == 0 and hashlib.sha256(out.encode()).hexdigest() == digest,
                  hashlib.sha256(out.encode()).hexdigest())
        # v3-only keys in a v1/v2 footer are not read at all
        smuggled = PR_WITH_DRAFTS.replace("-->\n", V3_FOOTER_EXTRA + "-->\n")
        rc, out = run(smuggled, extra_env={"CLAUDE_PLUGIN_ROOT": empty_root})
        check("v3 byte-for-byte: v3 keys under a v2 marker are ignored, not rendered",
              rc == 0 and "Reviewed at" not in out and "Inconsistencies with" not in out
              and "RL-1" not in out.split('<pre class="receipt">')[0], out[:200])
    check("v3 unit: read_v3 is None for a v1 and a v2 footer",
          mod.read_v3(PR_BLOCKED) is None and mod.read_v3(PR_WITH_DRAFTS) is None)
    check("v3 unit: a v3 footer with no new blocks reads as an empty record",
          mod.read_v3(PR_WITH_DRAFTS.replace("receipt:v2", "receipt:v3")) == {})

    # (b) the PR profile
    rc, out = run(PR_V3)
    vis = visible(out)
    check("v3 PR: exit 0", rc == 0, "rc=%d" % rc)
    check("v3 PR: the Since-last card and the panel are visible, in the spine, "
          "under the decision and above the findings",
          in_order(vis, 'class="card decision', "Since last review",
                   "Inconsistencies with stated positions", 'class="card vcard findings"'),
          vis[:400])
    check("v3 PR: Since-last carries the prior head and the prose",
          "since head aaaaaaaa" in vis and "is resolved at the new head" in vis
          and "is still open" in vis, vis)
    check("v3 PR: the panel cites document, heading, status and canon commit",
          "docs/adr/0101-example.md" in vis and "<code>decision</code>" in vis
          and "status Accepted" in vis and "canon commit <code>cccccccc</code>" in vis, vis)
    check("v3 PR: each citation links to the document at the canon commit, heading anchor",
          ('href="%sblob/%s/docs/adr/0101-example.md#decision"' % (base, V3_C)) in out, out)
    check("v3 PR: state per item, and the head each was first seen at",
          "Open</span>" in vis and "Closed by a push</span>" in vis
          and "first seen at head <code>bbbbbbbb</code>" in vis
          and "first seen at head <code>aaaaaaaa</code>" in vis, vis)
    check("v3 PR: the panel says it cites and does not judge",
          "cited, not judged" in vis and "2 cited: 1 open, 1 closed." in vis, vis)
    _panel = vis.split('class="card grounding g-ref inconsistencies"', 1)[1].split("</section>", 1)[0]
    check("v3 PR: the panel words no verdict, question or recommendation",
          not re.search(r"recommend|should|must|ruling|committee|table|merge|reject|block",
                        _panel, re.I), _panel)
    check("v3 PR: reviewed_at (UTC) and the method line are shown",
          "<dt>Reviewed at</dt><dd>2026-12-23 08:00:00 UTC</dd>" in out
          and "passes: anchor, quality, security, tests · run: inline · time cap: 30 min" in out
          and "<dt>Review status</dt><dd>open</dd>" in out, out[-1500:])
    check("v3 PR: rulings are never rendered outside the verbatim technical record",
          "RL-1" not in out.split('<pre class="receipt">')[0], "")
    check("v3 PR: the existing spine is intact",
          "<strong>Not checked:</strong>" in vis and 'class="card vcard findings"' in vis
          and "tell the contributor" in vis, vis[:300])

    # (c) the issue profile (no head SHA: n-a stands in)
    rc, out = run(ISSUE_V3)
    vis = visible(out)
    check("v3 issue: exit 0, both cards render, first-seen reads as this record",
          rc == 0 and "Since last review" in vis and "Inconsistencies with stated positions" in vis
          and "first seen in this record" in vis and "first review of this item" in vis, vis[:300])
    check("v3 issue: reviewed_at and method are shown",
          "<dt>Reviewed at</dt>" in out and "<dt>Method</dt>" in out)

    # (d) absent blocks stay absent: "absent means the run predates v0.9"
    only_at = PR_WITH_DRAFTS.replace("receipt:v2", "receipt:v3").replace(
        "-->\n", "reviewed_at: 2026-12-23T08:00:00Z\n-->\n")
    rc, out = run(only_at)
    check("v3 partial: only the blocks present render",
          rc == 0 and "<dt>Reviewed at</dt>" in out and "<dt>Method</dt>" not in out
          and "Since last review" not in visible(out)
          and "Inconsistencies with stated positions" not in visible(out), "")
    none_cited = PR_WITH_DRAFTS.replace("receipt:v2", "receipt:v3").replace(
        "-->\n", "inconsistencies: []\n-->\n")
    rc, out = run(none_cited)
    check("v3: `inconsistencies: []` is a positive statement, shown as none cited",
          rc == 0 and "None cited at this head." in visible(out), "")
    footer_only = v3_from(PR_WITH_DRAFTS, sections="")
    rc, out = run(footer_only)
    check("v3: a footer entry with no explanation in the body says so, never invents one",
          rc == 0 and "The explanation is not in the visible record" in out
          and "<strong>Closed" not in out, "")
    rc, out = run(PR_V3.replace("- **IC-2**", "- **IC-9**"))
    check("v3: a body entry the footer does not carry is shown as unrecorded",
          rc == 0 and "not in the footer, so its state is not recorded here" in out, "")

    # (e) HTML escaping in the new card and panel
    rc, out = run(PR_V3)
    _since = out.split('class="card grounding g-ref since-last"', 1)[1].split("</section>", 1)[0]
    _incon = out.split('class="card grounding g-ref inconsistencies"', 1)[1].split("</section>", 1)[0]
    check("v3 escaping: markup in the Since-last prose is inert text",
          "<img" not in _since and "&lt;img src=x onerror=alert(1)&gt;" in _since, _since)
    check("v3 escaping: markup in an explanation is inert text",
          "<script" not in _incon and "&lt;script&gt;alert(1)&lt;/script&gt;" in _incon, _incon)
    check("v3 escaping: an off-host link in the new card collapses to its label",
          "evil.example.com" not in _since and ">bad<" not in _since and "bad" in _since, _since)

    # (f) malformed v3 footers fail closed, with the reason on the error page
    def v3_bad(label, old, new, expect):
        md = PR_V3.replace(old, new)
        check("v3 malformed (%s): the fixture was actually altered" % label, md != PR_V3)
        rc, out = run(md)
        check("v3 malformed (%s): exit 1, error page, reason named" % label,
              rc == 1 and "Could not render the deck" in out
              and "malformed receipt:v3 footer" in out and expect in out
              and "Inconsistencies with stated positions" not in out.split("<footer")[0], out[:600])
    v3_bad("state outside the closed list", "state: open,", "state: pending,",
           "inconsistency state is not one of")
    v3_bad("free text in an enumerated field", "state: open,", "state: open and spreading,",
           "free text")
    v3_bad("free text after the last field",
           "first_head: " + V3_B + "}", "first_head: " + V3_B + ", note: see above}", "free text")
    v3_bad("an extra key, no spaces", "first_head: " + V3_B + "}",
           "first_head: " + V3_B + ", note: x}", "exactly the keys")
    v3_bad("a tuple wrapped over two lines",
           "state: open, first_head: " + V3_B + "}", "state: open,\n    first_head: " + V3_B + "}",
           "single line")
    v3_bad("a tuple missing a key", ", doc_status: Accepted", "", "exactly the keys")
    v3_bad("an unknown pass slug", "[anchor, quality,", "[anchor, vibes,", "method.passes entry")
    v3_bad("an unknown method key", "  agent: inline\n", "  agent: inline\n  mood: fine\n",
           "unknown key")
    v3_bad("a bad agent", "agent: inline", "agent: robot", "method.agent")
    v3_bad("reviewed_at not UTC to the second", "2026-12-23T08:00:00Z", "2026-12-23 08:00",
           "reviewed_at must be a UTC")
    v3_bad("an anchor that is not a slug", "anchor: decision", "anchor: Decision--Heading",
           "lower-case slug")
    v3_bad("a document path that escapes", "docs/adr/0101-example.md", "../docs/x.md",
           "plain repo path")
    v3_bad("a short canon commit", "canon_commit: " + V3_C + ", state: open",
           "canon_commit: abc123, state: open", "40-hex")
    v3_bad("a duplicate IC id", "id: IC-2", "id: IC-1", "repeats the id")
    v3_bad("a bad ruling answer", "answer: accepted", "answer: maybe", "ruling answer")
    v3_bad("a bad review_status", "review_status: open", "review_status: wip", "review_status")
    v3_bad("a bad since_last section", "section: present}", "section: maybe}", "since_last.section")
    v3_bad("a short supersedes", "supersedes: " + V3_A, "supersedes: abc", "supersedes")
    v3_bad("n-a for a head on the PR profile", "prior_head: " + V3_A, "prior_head: n-a",
           "since_last.prior_head")
    rc, out = run(PR_V3.replace("receipt:v3", "receipt:v1"))
    check("v3 keys under a v1 marker are ignored, so a v1 footer is never held to v3 rules",
          rc == 0, "rc=%d" % rc)

    # --- e2e: fail-closed ---
    rc, out = run("")
    check("empty stdin: exit 1", rc == 1, "rc=%d" % rc)
    check("empty stdin: error page", "No receipt was provided" in out)
    rc, out = run("just some text, no footer at all\n")
    check("no footer: exit 1", rc == 1, "rc=%d" % rc)
    check("no footer: error page", "Could not render the deck" in out)

    print("\n%d checks, %d failed" % (_count, len(_fail)))
    if _fail:
        for n in _fail:
            print("  FAILED:", n)
        return 1
    print("all renderer tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

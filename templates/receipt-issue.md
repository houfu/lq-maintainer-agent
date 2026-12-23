# Template — Internal Evidence Record (receipt), issue profile

Rendered by `skills/review-issue/SKILL.md` (Step 7; and the batch path in
`skills/triage/SKILL.md`) for every triaged
issue **except vulnerability-suspect items, which get no receipt at
all** (`rules/issues.md` C-40 — the only output there is the drafted
private-advisory redirect,
`templates/contributor-responses/vulnerability-redirect.md`).
**As of v0.7 this is an internal evidence document, not a public
artifact** (design doc v0.7 §8): it is no longer posted to the issue.
It is stored in the maintainer's local cache today, and in the
community repo's per-item directory (`reviews/issue-<NNNN>/state.yaml`
+ `notes.md`, `docs/community-repo.md`) once that repo exists. The
public-facing counterpart is now `templates/pr-comment.md` — the same
short warm note used for PRs, drafted separately and tone-gated.
**Migration:** prior `receipt:v2` comments posted before v0.7 remain
readable for resume (I-09 author verification unchanged); the agent
stops writing new public receipts, not old ones. **Render, never
freehand.** Drafted (or updated in place, design doc §8.4) and stored
only behind an individual human approval.

The body below keeps its full rigor unchanged — only its audience
changed. Footer schema, update-ping convention, and shared field
semantics are defined once in `templates/receipt-pr.md` and are
normative here; this file states only the issue-profile deltas.

## Field rules

- **RI-01 — Classification line.** Classification (bug / feature /
  question / spam-suspect) + assigning rule ID (C-NN,
  `rules/issues.md`), **and** a lane + assigning rule like any other
  item (issues are never fast; most commonly standard or escalate).
- **RI-02 — References / cross-reference record (`C-60`, `IV-03`).** The
  **agent-performed** cross-reference (never the filer's self-attested
  search, `I-13`), sorted into four buckets — **duplicate**, **adjacent**,
  **contradicting**, **linked** — over open issues, open PRs, the DE list,
  and the roadmap (routed via `rules/canon-map.md`). The filer's "I
  searched, no duplicates" claim is recorded and then confirmed or
  corrected by the agent's own read; a discrepancy is a finding. Every
  match and every canon citation renders as a **click-through link**
  (`rules/canon-map.md` link rule — canon docs pinned to the canon SHA,
  issues/PRs by number, agent-constructed from validated sources only).
  The confirmed-or-corrected comparison against the filer's claim is
  this profile's self-attestation cross-check (`rules/self-attestation.md`
  T-06) and **renders here, internally, only** (T-07 as amended,
  design doc v0.7 §8) — a genuine correction never tabulates
  claimed-versus-verified on a contributor-facing surface; it
  surfaces there, if at all, as at most one courteous, blame-free
  note, tone-gated.
  "Nothing matched in a bucket" is a recordable result; an unperformed
  search is not.
- **RI-03 — Repro assessment (bugs).** Complete / partial / absent,
  itemized (versions, steps, expected vs. actual, logs), with the
  drafted request for missing pieces rendered from
  `templates/contributor-responses/repro-request.md`. An unanchored
  bug report is a repro request, never an escalation
  (`rules/anchoring.md` A-07).
- **RI-04 — Salvage section.** Same rules as
  `templates/receipt-pr.md` RP-06, with the issue-side split: drafted
  **titles + bodies** for each split issue, filed as GitHub
  sub-issues of the original, each crediting the original filer.
  The mechanical-split advisory line is not applicable to issues
  (there is no diff to partition), and the footer's
  `split_verified: false` still renders.
- **RI-05 — Slop disposition (§6.1).** Applied conservatively — only
  obvious slop (fabricated APIs/citations, tests asserting nothing,
  text answering a different repo's question, boilerplate detached
  from the item); anything arguable routes standard like every other
  item. When applied, the drafted response is
  `templates/contributor-responses/slop-close.md` — a
  close-with-pointer, never an insult — and the human posts it or
  doesn't. Agent-authored contributions are a distinct author class:
  never auto-declined, never fast-laned, anchors never waived.
- **RI-06 — Coverage statement.** What was checked and what was not,
  including the permanent line: **runtime behavior — never checked**
  (no repro is ever executed by the agent; reproduction is a human,
  sandboxed act per the sandbox-discipline doc).
- **RI-07 — Pinned fields.** Canon SHA, agent version, served model
  ID. There is no PR head SHA for an issue; the field renders `n/a`
  (and `n-a` in the footer) rather than being omitted, so the
  four-field tuple stays parseable across profiles.
- **RI-08 — Human-only items, permanently open.** Is this worth
  roadmap space, and contributor-engagement tone. Never render as
  resolved.
- **RI-09 — Contest/hold, attribution, footer, update ping.** Exactly
  as `templates/receipt-pr.md` RP-10–RP-14.
- **RI-10 — Conduct + next steps.** The receipt and every drafted reply
  meet `rules/conduct.md` (`CD-NN`) / `canon:code-of-conduct`
  (`rules/issues.md` C-80), and the receipt names the maintainer's next
  steps for the issue (C-81) — post the repro request, route the
  advisory, link the duplicate, promote the DE, or make the RI-08
  human-only calls.
- **RI-11 — Recommendation, obstacles, references (the issue deck,
  §8.6a).** The issue carries **no five-axis `burden` block** — those axes
  grade a code diff an issue does not have (`rules/burden.md` scope note).
  It carries instead the issue-deck fields (`rules/issues.md` `IV-NN`):
  - a **Recommendation** headline — one enumerated state
    (`needs-info` / `decompose` / `proceed` / `design` / `escalate`,
    `IV-01`), derived from the classification, repro/anchor status,
    salvage, and any escalation trigger — `design` for a category-1
    ask (`rules/change-categories.md` G-02), routing to
    `skills/design-plan/` exactly as a PR's `route-to-design` outcome
    does (design doc v0.7 §8, `rules/burden.md` B-10) — and recorded
    in the footer as the single `recommendation` field (`IV-06`);
  - a **Predicted obstacles** list (`IV-02`) — a rule-grounded preview of
    what a PR built from this issue would run into, each obstacle citing
    the rule/canon that would fire; **visible body only, never the
    footer**, and never a graded level;
  - a **References** section (`IV-03`) — the `C-60` cross-reference:
    matched duplicates (open issues + DE list), related open PRs, and the
    roadmap/DE entry the ask maps to.

  All other honesty rails are unchanged (`IV-05`): the deck is a private
  local view, coverage lists runtime as never-checked (RI-06), and the
  RI-08 human-only judgments render permanently open. A
  **vulnerability-suspect** issue gets no receipt and no deck at all
  (C-04/C-40) — recommendation included.
- **RI-12 — Decision scoping (escalated issues only).** As
  `templates/receipt-pr.md` RP-17, rendered if and only if the
  recommendation is `escalate` / a trigger fired
  (`rules/decision-scoping.md` D-00); absent otherwise, with the
  footer's `decision_scoping.applied: n-a`. Additionally, a Predicted
  obstacles line (IV-02) may take the sanctioned split form of D-14 —
  `settled: <part> — settled by [canon:<key> §x](link); open: R-<i> —
  <atomic sentence>` — still a rule-grounded fact (what canon has
  decided, verifiable at the citation), never speculation. The footer
  schema delta is defined in `templates/receipt-pr.md` (v2,
  `decision_scoping` block).
- **RI-13 — Maintainer decision + embedded drafted comment.** Exactly
  as `templates/receipt-pr.md` RP-18/RP-19, with two issue-profile
  deltas: the `decision.final_outcome` enum may use the IV-01
  `recommendation` vocabulary, and there is **no drafted merge
  message section** — an issue merges nothing. The drafted public
  comment is embedded as a fenced block and rendered on the deck as
  the paste-ready card; it is not a separate deliverable.
  **GitHub state wins here too (decided 2026-07-30, RP-18):** at
  finalize and on any resume, read the issue's live state
  (`gh issue view <n> --json state,stateReason`) before trusting or
  writing a ruling — it outranks whatever ruling is already recorded.
  A discrepancy (closed on GitHub with no ruling recorded; a recorded
  ruling that no longer matches the issue's open/closed state) is
  surfaced to the maintainer and recorded as a dated note in the
  visible decision section, never silently rewritten — and, as always,
  an absent decision block is never read as agreement.
- **RI-14 — Labels synced (v0.7.2; optional, footer only).** Exactly as
  `templates/receipt-pr.md` RP-20 — the agent-managed label set
  (`rules/labels.md` LB-02/LB-04) as it stands after the last sync,
  carried in the optional enumerated `labels_synced` footer field;
  **absent means "never synced"**, `[]` means synced with nothing
  agent-managed on the item, and the closed LB-02 vocabulary is the only
  thing that may appear (never free text, never a maintainer-applied
  label). Two issue-profile deltas: an issue has **no diff**, so it
  never carries a component label (`api`/`gateway`/`web`/`ci`); and a
  **vulnerability-suspect issue never reaches this field at all** —
  C-04/C-40 means no receipt and no label, period (`LB-03`), so there is
  nothing to record. The projection's reasons — the classification
  (`C-NN`), the `needs-info` recommendation (`IV-01`), the agent's own
  C-60 duplicate bucket — stay in the visible body; an LB-02a miss is
  reported to the maintainer as their call, never created (`LB-05`).
- **RI-15 — The work log (v0.7.3).** Exactly as
  `templates/receipt-pr.md` RP-21 — one row per act this run actually
  performed, in the order it happened, with enumerated `Act` and
  `Result`, short factual `What` and `Evidence`, and a `not-run` row
  for every named pass that did not run. Written as the work happens,
  never reconstructed. Two issue-profile deltas: there is **no diff**,
  so `read` rows cite the issue body, linked items, and files on
  `main` at the canon SHA rather than hunks at a head SHA; and the
  deterministic dependency scripts never apply, so `script` rows are
  usually absent rather than `n-a`. The duplicate/adjacent search the
  agent performs itself (`C-60`, `IV-03`) is a `query` row with what it
  actually searched — the row is what makes "searched by the agent, not
  by the filer's claim" (`I-13`) checkable rather than asserted. The
  deck renders it as the visible "What I checked" card.

- **RI-16 — Since last review (v0.9).** Exactly as
  `templates/receipt-pr.md` RP-24, from the second review of an issue
  onward: a visible `### Since last review` section, its own card in
  the deck. An issue has no head SHA, so the section compares the
  issue as the prior receipt read it (its body, its linked items and
  its comments, by the receipt's `reviewed_at`) with the issue now,
  and names which earlier findings and inconsistencies are resolved,
  still open or new. The footer's `since_last` carries `prior_head:
  n-a` on the issue profile (`null` on a first review). Absent block
  means the run predates v0.9.
- **RI-17 — Inconsistencies with stated positions (v0.9).** Exactly as
  `templates/receipt-pr.md` RP-25 and `rules/inconsistency.md`: cited,
  never judged, stated means accepted text at the pinned canon commit.
  Two issue-profile deltas: there is no head, so each entry's
  `first_head` reads `n-a` and `closed-by-push` cannot occur
  (`IC-14`); an inconsistency on an issue is `open` or
  `closed-by-decision`. An issue that would be a feature is previewed
  as the pull request it would become only in the Predicted obstacles
  section (IV-02); that section stays where it is, and this one lists
  only what the pulled record states.
- **RI-18 — Rulings, review time, method and the re-run offer
  (v0.9).** Exactly as `templates/receipt-pr.md` RP-26 and RP-27:
  `reviewed_at` is written by the agent in UTC at review time;
  `rulings` and `decision` are the maintainer's words to the agent,
  kept for resume, never the decision of record and never published;
  `method.passes` on the issue profile draws from the same closed set
  and lists only passes that actually ran. `supersedes` reads `n-a`
  or `null`, since an issue has no head. **The re-run offer reads
  "same head" as "the issue has not been updated since the receipt's
  `reviewed_at`, at the same canon pin"** — checked with one read-only
  `gh issue view --json updatedAt` — and when that holds the agent
  shows the receipt with its age and offers a re-run instead of
  reviewing again silently.


## Template

````markdown
## Triage Receipt — issue #<n>: <title>

**Recommendation:** <Needs info | Decompose | Proceed | Design | Escalate>
(rule: IV-01) — <one-line plain-language reason>

**Classification:** <bug | feature | question | spam-suspect>
(rule: <C-NN>) · **Lane:** <docs | standard | escalate>
(confidence: <high | medium | low>; assigning rule: <rule-id>)

<if held:>
> **Held at contributor request.** "<verbatim quoted request>"
> This item is marked human-only; the agent drafts nothing further for
> it except at explicit maintainer request. A maintainer will respond.

### Work log (RI-15)

Every act this run performed, in order — including the passes that did
not run. Enumerated `Act` and `Result`; one line each.

| Act | What | Evidence | Result |
| --- | --- | --- | --- |
| <read / canon / query / review / draft> | <the specific target — the issue body, a linked item, a path @ canon SHA, or the named pass with its rule ID> | <what came back, in one clause> | <done / pass / fail / not-run / partial / n-a> |

### Since last review (RI-16; second review onward — omitted on a first review)

The issue as the prior receipt read it (reviewed at `<UTC time>`)
against the issue now: <what changed.>
- <F-<i> | IC-<n>> — <resolved | still open | new>: <one clause.>

### Inconsistencies with stated positions (RI-17, `rules/inconsistency.md`)

Cited, not judged. "Stated" is accepted text at the canon commit read.
- **IC-<n>** — `<document path>`, heading "<heading>", status
  <Accepted | …>, canon `<sha>`. <One or two plain sentences: what the
  issue asks for that the stated text does not say.> By round:
  <receipt time> <open | closed by decision>; …
<or: None cited at this point. | or: Not run — <why>; see Coverage.>

### Predicted obstacles — if this became a PR (IV-02)

A rule-grounded preview, not a grade. Each line names the rule or canon
fact that would fire if the ask were submitted as-is.

- <obstacle> — <rule/canon that would fire, e.g. E-04 on a category-1
  ask / S-DECLINE / S-DUP #n>
- <where canon settles part of the ask (D-14): settled: <part> —
  settled by [canon:<key> §x](link); open: R-<i> — <atomic sentence>>
<or, if none: "None foreseen — a single, anchored, in-scope ask.">

### References (IV-03)

Searched **by the agent** (not the filer's self-attestation, I-13): open
issues; open PRs; the DE list; the roadmap. Filer's claim: <"searched, no
duplicates" | none> — <confirmed | corrected: …>. Every entry links.
- **Duplicate:** <none | [#n](link) / [DE-XXX](link) with one-line relation,
  cross-referenced both directions>
- **Adjacent:** <none | [#n](link) / [PR #n](link) / roadmap item — overlapping
  scope, one line each>
- **Contradicting:** <none | [canon:prd §x](link) non-goal / superseding
  [ADR-NNN](link) / declined DE — the conflict that may force escalate (E-06)>
- **Linked:** <none | [DE-XXX](link) / [#n](link) — dependency / blocked-by /
  referenced, one line each>

### Repro assessment (bugs; n/a otherwise)

Repro: <complete | partial | absent>

| Piece | Present |
| --- | --- |
| Version(s) | <yes / no> |
| Steps to reproduce | <yes / no> |
| Expected vs. actual | <yes / no> |
| Logs / output | <yes / no> |

Likely subsystem(s): <repo-relative pointers>
Suggested severity: <one of the project's severity levels>
<if pieces missing: request drafted from contributor-responses/repro-request.md.>

### Anchor (features; n/a otherwise)

| Kind | Reference | Verified |
| --- | --- | --- |
| <PRD / ADR / Roadmap / DE-XXX> | <citation> | <yes / no — "canon absent" escalates, never improvises> |

### Salvage decomposition (if applied)

| Part | One-sentence statement | Disposition |
| --- | --- | --- |
| P-<i> | <sentence> | <S-ACCEPT / S-DOCS / S-DE / S-DUP / S-DECLINE / S-SLOP> (<reason or citation>) |

Drafted split issues (to be filed as sub-issues of this one, by a
human): <titles, one line each; full bodies delivered in-session>.

### Decision scoping (escalated items only — omitted otherwise)

Escalation narrowed per rules/decision-scoping.md, at canon `<sha>`:
<s> sub-question(s) found settled · <r> residual decision(s) ·
<h> reserved-human. Settled entries are the agent's findings —
verify by click; a contested entry becomes an open decision (D-04).
Full ledger and drafted artifacts: committee packet (CP-03a/CP-08).

- Settled: <one line per entry — <sub-question> — settled by
  [canon:<key> §x / ADR-NNN / DE-XXX](link)> <or: none — nothing this
  escalation raises is already decided>
- **R-<i> — <atomic ratifiable sentence>** [drafted: ADR-XXXX (DRAFT)
  | DE stub | none — reserved-human]
- Reserved-human: <judgment — reserving citation> <or: none put at
  issue by this escalation>

### Coverage statement

Covered: <e.g. classification, duplicate search, repro assessment>
Not yet covered: <e.g. anchor verification — resumable>
Never checked, by design: runtime behavior — the agent does not
execute repro steps or contributed code.

### Human-only judgments — permanently open

- [ ] Worth roadmap space — a human prioritization call.
- [ ] Contributor-engagement tone — a human community call.

### Maintainer decision (RI-13; finalize stage only — omitted until a human rules)

Decided by @<maintainer> (<date>): <the ruling, in plain language>.
- Identity: <verified via GitHub API — <admin | maintain | write>
  permission on <owner>/<repo> | stated — check declined/unavailable;
  recorded on the user's word>.
- Agent recommendation <accepted | adjusted: <what changed> |
  overridden: <what the maintainer did instead>>.
- Feedback for the agent: <none | the maintainer's words — also
  appended to the cross-item feedback log, templates/feedback-log.md>.
- GitHub state at finalize (`gh issue view --json state,stateReason`):
  <matches the recorded ruling | discrepancy — <date>: <what the
  states disagreed on and how it was reconciled>>.

### Drafted public comment (RI-13)

Rendered from `templates/pr-comment.md`, tone-gated; posting is a
separate, individually approved human action.

```markdown
<the complete drafted comment, verbatim — paste-ready>
```

### Reviewed-at

| Field | Value |
| --- | --- |
| PR head SHA | n/a (issue) |
| Canon SHA | `<sha>` |
| Agent version | `<x.y.z>` |
| Model | `<served model ID>` |

---
*Drafted by [lq-maintainer-agent](https://github.com/houfu/lq-maintainer-agent/blob/main/docs/bot-behavior.md)
v<x.y.z>; reviewed and posted by @<maintainer>.*

<!-- lq-maintainer-agent:receipt:v3
profile: issue
item: <owner>/<repo>#<n>
lane: <docs|standard|escalate>
assigning_rule: <rule-id>
confidence: <high|medium|low>
demoted_from: <lane or null>
triggers: [<E-NN>, ...]
classification: <bug|feature|question|spam-suspect>
classification_rule: <C-NN>
recommendation: <needs-info|decompose|proceed|design|escalate>
held: <true|false>
pinned:
  pr_head_sha: n-a
  canon_sha: <sha>
  agent_version: <x.y.z>
  model_id: <served model ID>
deterministic_checks:
  author_identity: n-a
  manifest_only: n-a
  semver_delta: n-a
  no_new_packages: n-a
  osv_lookup: n-a
  release_age: n-a
  ci_green: n-a
findings:
  - {id: F-1, severity: <blocking|major|minor>, disposition: <trivial|relayable|structural>, scope: <in-scope|follow-up|pre-existing>, evidence: <observed|canon-gap|mechanical|inferred|unverified>, fairness: <own-burden|not-this-pr|preference|scope-expansion>, confidence: <high|medium|low>}
findings_filtered: <integer, 0 if none>
salvage:
  applied: <true|false>
  parts:
    - {id: P-1, disposition: <S-ACCEPT|S-DOCS|S-DE|S-DUP|S-DECLINE|S-SLOP>}
  split_proposed: <true|false>
  split_verified: false
duplicate_search: <performed|n-a>
coverage:
  - {item: classification, status: <covered|not-covered>}
  - {item: duplicate-search, status: <covered|not-covered|n-a>}
  - {item: repro-assessment, status: <covered|not-covered|n-a>}
  - {item: anchor, status: <covered|not-covered|n-a>}
  - {item: salvage, status: <covered|not-covered|n-a>}
  - {item: runtime-behavior, status: never-by-design}
decision_scoping:
  applied: <full|partial|n-a>
  questions: <integer>
  settled: <integer>
  residual: <integer>
  reserved_human: <integer>
  residuals:
    - {id: R-1, kind: <structural|forward-looking|reserved-human>, artifact: <adr-draft|de-stub|none>}
category: <1|2|3|4|null>
tier: <0|1|2|3|null>
outcome: null
undo: <revert-clean|residue|irreversible-class|null>
tone_gate: <applied|n-a>
labels_synced: [<name>, ...]
decision:
  final_outcome: <needs-info|decompose|proceed|design|escalate|hold|null>
  alignment: <accepted|adjusted|overridden|null>
  verified: <api|stated>
  feedback_logged: <true|false>
reviewed_at: <YYYY-MM-DDTHH:MM:SSZ>
method:
  passes: [<anchor|quality|security|tests>, ...]
  agent: <inline|subagent|codex-subagent|mixed>
  time_cap_minutes: <integer|null>
review_status: <open|parked|design-pending|decided|merged>
supersedes: <n-a|null>
since_last: {prior_head: <n-a|null>, section: <present|absent>}
inconsistencies:
  - {id: IC-<n>, document: <repo path>, anchor: <heading-slug>, doc_status: <Draft|Proposed|Accepted|Rejected|Superseded|Withdrawn|Unknown>, canon_commit: <40-hex>, state: <open|closed-by-decision>, first_head: n-a}
rulings:
  - {id: RL-<n>, raised_by: <contributor|maintainer|agent|canon-rule>, answer: <accepted|adjusted|overridden|deferred>, date: <YYYY-MM-DD>}
-->
````

The five v0.7 fields are shared with the PR footer schema
(`templates/receipt-pr.md`, `rules/burden.md` B-10, `rules/tone-gate.md`
TG-05) — `category` and `tier` apply to issues exactly as to PRs (a
feature-shaped issue is previewed under `rules/change-categories.md`
G-01); `outcome` stays `null` on the issue profile, which keeps its
own `recommendation` field above instead (`IV-01`, extended with
`design`); `undo` applies where the issue's predicted obstacles
include a reversibility call; `tone_gate` records `applied`/`n-a`
exactly as on the PR profile — `applied` once the gate has run over
every contributor-facing draft this issue produced, `n-a` when none
was produced or the run predates the field. The optional
`labels_synced` list (RP-20/RI-14, v0.7.2) is shared on the same
additive terms — absent until a sync has run, `[]` once one has with
nothing agent-managed on the item, closed LB-02 vocabulary only. The
optional `decision`
block (RP-18) is shared too — absent until a maintainer rules, with
the IV-01 vocabulary permitted in `final_outcome` on this profile.

The v0.9 footer blocks (marker `receipt:v3`: `reviewed_at`, `method`,
`review_status`, `supersedes`, `since_last`, `inconsistencies`,
`rulings`) are defined once in `templates/receipt-pr.md`'s footer
schema and are shared on the same additive terms — each optional,
absent meaning the run predates v0.9, enumerated fields only, every
tuple on one line. The issue-profile deltas are the ones the field
rules above state: no head SHA, so `supersedes`, `since_last.prior_head`
and each `first_head` read `n-a` (or `null` where a first review has
nothing to point at), and an inconsistency's `state` is `open` or
`closed-by-decision`. `rulings` and `decision` are the maintainer's
words to the agent and are never published.

## Vulnerability-suspect carve-out — reminder

No rendering of this template, ever, for a vulnerability-suspect
issue (C-04/E-08). The structured state block those items emit **in
session output only** (for resume and eval grading) uses the same
footer schema, is never drafted for posting, and contains no exploit
detail — see `rules/issues.md` C-40 and `evals/run-checks.md`.

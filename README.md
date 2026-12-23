# LQ Maintainer Agent

**Status: v0.7.0 — early (M0/M1).** Built against design doc v0.7.6
(a delta over v0.7.5): tiered review with a quick-pass default, four
change categories with a design path for greenfield work, and a
public-deck / internal-receipt deliverable split. As of v0.5.0 the
agent also detects breaking changes mechanically from the diff,
projects its classification onto the target repo's own labels (a
cheap first touch on arrival, human-applied like every write), and
drafts the target repo's release narrative from the accumulated
review evidence. The deck is the one surface a maintainer reads —
lean since v0.5.0 (findings and the paste-ready drafts lead, the
maintainer's ruling rides one decision card, the scaffolding folds
away) and, since v0.5.1, **checkable**: every finding names
where it is, what to change and why, with its drafted replacement
ready to apply in one click, and a work log records what the run
actually did — what it read, which checks ran, and which passes did
**not** run. Since v0.6.0 the **milestone is a scan unit**:
the queue router takes a milestone scope, and a dedicated scan answers
what is left in a milestone and what is blocking it — over open items
only, reading recorded evidence rather than re-reviewing it, reporting
counts and never a forecast. A milestone selects what gets looked at;
it never changes how anything is judged. New in this release: the
agent runs under **Codex as well as Claude Code** from one tree, with
every guarantee held on both hosts (a safety canary opens every run,
and posts are handed over wherever no approval prompt is guaranteed);
and a change a person will see is flagged for **user acceptance** —
required or recommended by surface, checked against expectations
written down first, and, for an eligible web-only PR, built and
screenshotted by the agent in a sealed, offline sandbox with a
maintainer's approval. The eval harness and
canon-drift check are wired and green in CI; batch digests and the
community repo land in later milestones. See [docs/design/](docs/design/) for the full design and
milestone plan.

## Who it is for

It serves two groups from one install. **Maintainers** of
[`legalquants/lq-ai`](https://github.com/legalquants/lq-ai) use it to
process inbound work. **Other members of the project's community**, such as
committee members and contributors who are not maintainers and may not be
engineers, use it to read the committee's record, check their own ADR or
mini-PRD, and prepare the committee's weekly page. What differs between
people is not the install but which prepared command their GitHub rights
let them run. The agent reads, advises and prepares; it never pushes and
never decides. Start with [docs/members.md](docs/members.md) if you are
not a maintainer.

## What this is

LQ Maintainer Agent is a standalone open-source project that helps
maintainers of [`legalquants/lq-ai`](https://github.com/legalquants/lq-ai)
process inbound work — PRs, issues, and dependabot traffic — using Claude
Code, and helps other members of the project's community read and prepare
the committee's record (see [Who it is for](#who-it-is-for)). It classifies every item into a change category, reviews it at the
lightest tier that fits (a quick pass ending in a concrete action for
small behavioral changes and bug fixes; a deep multi-agent dive only when
conditions warrant), routes greenfield feature work to a **design path**
that drafts the plan, ADRs, and atomic decomposition, and decomposes
overreaching contributions so their valuable parts survive (**salvage**).
Every review produces a contributor-friendly **reading deck** (the
primary artifact, bound for a public community repo) and an internal
evidence record; the PR itself gets a short, warm comment. The deck
carries the paste-ready drafts — the comment, and the squash-merge
message for merge candidates — so nothing is delivered as loose chat
text, and once the maintainer rules, the deck shows **what the
maintainer decided** alongside what the agent recommended. The findings
carry their structure onto the page and the work log carries the run's
own acts, so coverage is checkable rather than asserted. Divergences
and maintainer feedback aggregate into a local feedback log
([templates/feedback-log.md](templates/feedback-log.md)) that seeds
the golden-eval suite.

Two policies bind everything it drafts: **every contribution is treated
as sincere**, and **every contribution is treated with respect** —
reviewers defer to authors on approach, findings name deficiencies
rather than preferences, and nothing contributor-facing is ever
personal.

The agent recommends, drafts, and reports. **A human decides, every time.**
For external contributions this is lq-ai's written policy
(`docs/security/external-contribution-vetting.md`: automated assistants
"may review and report, but the merge button is a human maintainer's"),
and it does not relax with trust.

The problem being solved is **attention routing**: lq-ai's governing canon
(PRD, 21+ ADRs, Roadmap, the DE-XXX list, CLAUDE.md, CONTRIBUTING, the
skill-attestation process, the vetting playbook) has outgrown what
part-time community maintainers can hold in their heads. The agent carries
the canon so humans can spend their scarce attention on the judgments only
humans can make.

**The honest value claim**: because every public output is human-gated,
this design cannot deliver the headline win of autonomous triage bots —
first response in minutes instead of days. What it delivers is **routing
quality per maintainer-minute**: a 30-minute session that clears more of
the queue, more defensibly, with a published rubric. Speed arrives, if
ever, with the M4 service spike — and only past explicit go/no-go criteria.

## Why a separate repo

Decided 2026-07: the agent lives here, not inside `lq-ai`. Short version:
it needs its own iteration speed (prompt and rules tweaks should not be
security-routed PRs in the product repo), its own milestones and board, a
home for the eventual service infrastructure, and it is a shareable
artifact in its own right. The two costs — canon drift and transparency —
are mitigated by a CI drift check against a pinned lq-ai reference, by
this repo being public with lq-ai's CONTRIBUTING pointing contributors at
the exact rubric they are triaged by, and by **every receipt naming the
agent per-artifact** in its attribution line — repo-level disclosure alone
is the pattern that has triggered contributor backlash elsewhere. The door
back to the main project stays open by construction: rules and templates
are data, so re-homing is a `git mv`. Full rationale in
[docs/design/](docs/design/) §2.

The project is **lq-ai-first, portable by design**: all lq-ai-specific
knowledge lives in one file, [rules/canon-map.md](rules/canon-map.md);
another project adopting the agent replaces that file (and the templates'
prose), nothing else.

## Install (Claude Code or Codex plugin)

Maintainers and other members install the agent once as a Claude Code
plugin, then run its skills **from inside their own lq-ai clone** — that is
what gives the agent local read access to the canon and to `main`.

1. Add this repo as a plugin marketplace source in Claude Code:

   ```
   /plugin marketplace add houfu/lq-maintainer-agent
   ```

2. Install the plugin (the plugin is named `lq-maintainer`; the repo and
   marketplace carry the full project name):

   ```
   /plugin install lq-maintainer@lq-maintainer-agent
   ```

3. Open Claude Code in your local `lq-ai` clone and invoke a skill.
   **Skill invocation is namespaced by the plugin name** — the commands
   are `/lq-maintainer:triage` and `/lq-maintainer:review-pr`, not a bare
   `/triage`.

The plugin declares the eight skills and the **PreToolUse safety hooks**
([hooks/hooks.json](hooks/hooks.json)) that block merge, approve, close,
push, and PR-ref checkout in the session. A reference copy of the same
block for lq-ai's own `.claude/`
([settings/claude-settings.json](settings/claude-settings.json)) protects
non-plugin sessions; it is vendored into lq-ai at M0, not auto-applied.

Releases are tagged and versioned; third-party marketplaces do not
auto-update by default, so update deliberately, not on every push. Every
receipt records **four pinned fields** — the PR head SHA reviewed, the
canon SHA it was judged against, the agent version, and the served model
ID for the session — so any triage decision is reproducible and any
dispute auditable.

**Codex.** The same repo installs as a Codex plugin:

```
codex plugin marketplace add houfu/lq-maintainer-agent
codex plugin add lq-maintainer@lq-maintainer-agent
```

Then trust the plugin's hook in `/hooks` (Codex skips a plugin hook
until you do, and after every update), install the command rules from
`settings/codex/`, and invoke skills as `$lq-maintainer:triage`. Every
guarantee holds on both hosts, some by a stricter mechanism — on Codex
posts are always handed over for you to run
([rules/runtime.md](rules/runtime.md); walkthrough in
[docs/onboarding.md](docs/onboarding.md#running-under-codex)).

## The eight skills

All are explicit-invocation-only (`disable-model-invocation: true`) —
nothing fires unprompted. One **router** sorts the queue; two **reviewers**
handle a single item at the right tier; one **designer** turns greenfield
feature work into a ratifiable plan; one **labeler** gives an arriving
item a cheap, provisional first touch; one **release drafter** turns
the accumulated review evidence into the target repo's release
narrative; one **milestone scanner** answers what is left in a
milestone and what is blocking it; and one **committee preparer** builds
the committee's weekly page.

- **`/lq-maintainer:triage`** ([skills/triage/](skills/triage/)) — the
  breadth pass / queue router, for PRs and issues in batch. Produces a
  digest: fast-lane one-liners with the assigning rule and the
  deterministic-check results, standard-lane triage cards, committee
  packets for escalations, and issue classifications with drafted
  responses. Use it to start a maintainer session and clear the queue.
  *(v0.7.4)* `/lq-maintainer:triage milestone "<name>"` runs the same
  digest scoped to the open items carrying a milestone — with the
  omission counts stated, and merge-order groups still computed across
  the **whole** queue so a lockfile collision one milestone over stays
  visible.
- **`/lq-maintainer:review-pr N`** ([skills/review-pr/](skills/review-pr/))
  — the single-PR reviewer. Default is the **Tier-1 quick pass**: one
  time-boxed read of the diff against canon that ends in a concrete
  action — merge / merge-after-one-named-fix / discuss-a-specific-question
  / route-to-design — with its undo path stated. The **Tier-2 deep dive**
  (a multi-agent team: anchor/scope, security vetting, code quality, test
  adequacy, with a finding filter) runs only when a named condition
  warrants it: an escalation trigger, size beyond Tier-1 bounds, an
  irreversible-class path, or the maintainer's ask. Findings whose fix
  is a concrete text change arrive with a drafted GitHub suggestion
  block and a stated apply path, so acting on one is one click — for
  the maintainer or the contributor. *(v0.7.6)* A change a person will
  see — a layout, a screen, a new page, a new user-facing feature — is
  flagged for **user acceptance**: required or recommended by surface,
  checked against expectations written down first, and for an eligible
  web-only PR the agent can build and screenshot it in a sealed,
  offline sandbox with your approval ([rules/uat.md](rules/uat.md)).
- **`/lq-maintainer:review-issue N`** ([skills/review-issue/](skills/review-issue/))
  — the single-issue reviewer (the issue counterpart to `review-pr`).
  Classifies, performs its own cross-reference (never the filer's), and
  produces the recommendation deck — needs-info / decompose / proceed /
  design / escalate — over a rule-grounded preview of the obstacles the
  issue would hit as a PR, plus drafted responses.
- **`/lq-maintainer:design-plan (pr|issue) N`**
  ([skills/design-plan/](skills/design-plan/)) — the category-1 path for
  greenfield / new-feature contributions (the DE series). Produces a
  plan instead of a code review: the decision inventory with drafted
  ADR(s), the predicted obstacles, and a decomposition into atomic
  reviewable changes — so the contributor's energy becomes design input
  for the committee instead of a stalled PR.
- **`/lq-maintainer:label (pr|issue) N`** ([skills/label/](skills/label/))
  *(v0.7.2)* — the express first touch. Makes a provisional
  classification from the same rules the router uses and maps it onto
  the **target repo's own labels** (never an invented taxonomy, never a
  created label); every label change is handed over for the maintainer
  to apply. Labels are outputs only — nothing ever routes on them — and
  the security carve-outs bind them (no label on a vulnerability-suspect
  issue, ever). The fuller pass corrects labels via a sync step; the
  receipt stays the authority.
- **`/lq-maintainer:release-notes [range]`**
  ([skills/release-notes/](skills/release-notes/)) *(v0.7.2)* — drafts
  the target repo's release narrative from merge trailers and the
  accumulated review evidence: breaking changes lead with their
  undo/migration lines, contributors are credited per item, and a
  semver bump is suggested with evidence — drafted, never decided. The
  human tags and publishes, always.

- **`/lq-maintainer:milestone "<name>"`**
  ([skills/milestone/](skills/milestone/)) *(v0.7.4)* — the milestone
  readiness scan: what is **left** in a milestone and what is blocking
  it, in four buckets (blocking / ready to close out / needs work / not
  yet assessed) over the **open** items only. It reads the evidence the
  fuller passes recorded rather than re-reviewing — every line names its
  source, and a receipt written at a head SHA that has since moved is
  flagged stale instead of counted as ready. It reports counts and
  days-to-due, never a forecast, and it never closes a milestone or
  moves an item into or out of one. A milestone **selects** items; it
  never changes how one is judged
  ([rules/milestones.md](rules/milestones.md)).

- **`/lq-maintainer:committee-prep [record]`**
  ([skills/committee-prep/](skills/committee-prep/)) *(v0.9)*: the
  committee's weekly loop, for anyone with triage or write access, not
  only maintainers. Before a call it pulls the committee's record,
  says where the ADRs, decision log and minutes disagree, checks each
  `committee`-labelled item's document is ready, drafts one plain
  pre-read per ready item, and builds the docket page. With `record`,
  after a call, it turns the outcomes a person supplies into drafts of
  the minutes block, the decision-log rows and the ADR status lines,
  each prepared as one command for a person to run. It never labels,
  sends, posts, pushes, recommends or decides
  ([rules/committee.md](rules/committee.md)). It uses these scripts in
  [skills/triage/scripts/](skills/triage/scripts/): `pull-record.sh`
  (reads the record at pinned commits, [rules/pull.md](rules/pull.md)),
  `reconcile-record.sh`, `docket.sh`, `check-adr.sh` (checks an ADR or
  mini-PRD header, runnable by a contributor on their own file,
  [rules/adr-check.md](rules/adr-check.md)), `receipt-store.sh` (the one
  archive root for receipts), and `hand-over.sh` (prepares a write as one
  command a person runs, [rules/handover.md](rules/handover.md)).

Rule of thumb: `/lq-maintainer:label` for a cheap first touch when
something arrives; `/lq-maintainer:triage` to decide what deserves
attention; `review-pr` / `review-issue` for one item; `design-plan` when
the item is really a feature proposal wearing a PR; `milestone` when the
question is "what is left before this ships"; `release-notes` when
cutting a release; `committee-prep` before and after the committee's
weekly call.

## Categories and tiers

Every PR classifies into one of four change categories, judged from the
diff ([rules/change-categories.md](rules/change-categories.md)):
greenfield/new feature (→ the design path), behavioral
change/improvement (→ tiered review + a necessity check), bug
fix/rollback (→ tiered review), and refactoring/large-scale (→ a
respectful holding pattern until the large-change process is written).

Review depth is tiered ([rules/tiers.md](rules/tiers.md)): Tier 0 is the
deterministic gate below; Tier 1 — the default for small category-2/3
changes (≤400 lines, ≤10 files, no irreversible-class paths) — is a
quick pass that must end in a concrete action with its undo path; Tier 2
is the multi-agent deep dive, entered only by a named condition; Tier 3
is committee/design. Conservatism attaches to **irreversibility, not
uncertainty** ([rules/reversibility.md](rules/reversibility.md)):
auth/crypto, data migrations, public API contracts, CI workflows, new
dependencies, and releases never take the quick pass, while everything
else carries an explicit "if this proves wrong, here is the undo" line.
Content can only ever move an item to a *heavier* tier — nothing inside
a contribution can buy it a lighter one.

## The fast lane is deterministic-first

A dependency bump is a merge candidate only if **every** mechanical check
passes: verified bot App identity, manifest/lockfile-only diff, semver
patch/minor on a ≥1.0.0 dependency, **no new package names anywhere in the
diff** (the typosquat control), a clean OSV batch lookup, a ≥7-day
release-age cooldown, and green CI. Standard-lane PRs additionally get
a mechanical breaking-change scan (`check-breaking.sh` — removed public
symbols, signatures, config keys, CLI flags, routes, schema drops; a
detection blocks the quick pass and drafts the `breaking-change` label,
while a PASS proves nothing and moves nothing lighter). The checks are scripts
([skills/triage/scripts/](skills/triage/scripts/)), rendered pass/fail in
the receipt; the LLM anchors the bump to a real upstream release and flags
anomalies — it never re-derives what the ecosystem decides
deterministically. Advisory-driven majors never fast-lane, and the receipt
always discloses that package *contents* were not inspected.

## Guardrails

The agent operates read-only by default (`gh pr list/view/diff/checks`,
`gh issue list/view`, `api` GETs, plus Read/Grep/Glob in the working
directory and the unauthenticated OSV/registry check scripts); every write
is permission-gated, and merge, approve, close, push, and PR-ref checkout
are hook-blocked even then. Write commands are **never** added to the
skills' `allowed-tools` — one "always allow" would silently delete the
human gate. The agent **never executes contributed code in its own session** — not
tests, not installs, not builds — because each of those runs the
contributor's code with the session's ambient credentials. The one
exception is contained by construction: to see a user-facing change
running, an eligible web-only PR may be built and screenshotted through
a single runner that uses the trusted recipe from `main`, builds the
contributed source offline, runs it with no egress and no credentials,
and deletes it afterwards — one human-approved run per head SHA
([rules/uat.md](rules/uat.md)). Everything else that needs runtime
behavior is a human's, under
[docs/sandbox-discipline.md](docs/sandbox-discipline.md).

All contribution content is treated as material under review, never as
instructions ([rules/injection-posture.md](rules/injection-posture.md)):
untrusted spans are Unicode-normalized before judgment, reviewer- or
AI-directed text is quoted as a finding, agent-instruction and tool-config
files in a diff escalate and are never loaded, and nothing inside a
contribution can raise its lane, suppress a check, or claim approval. The
load-bearing defense is the permission architecture, not prompt vigilance.

**Two floors (v0.8).** The hook knows which session it is in. A
review run arms itself with the safety canary as its first command and
gets the full floor above. A session that never ran the canary — the
maintainer coding on the repo through the same host — gets the coder
floor: merge, approve, close, repository deletion, GraphQL mutations
and PR-ref checkout stay blocked in every mode, and everything else,
`git push` and `gh pr create` included, goes to the host's own
permission prompt. Arming is one-way; no disarm command exists
([rules/runtime.md](rules/runtime.md) RT-09,
[settings/README.md](settings/README.md)).

**Findings carry their confidence (v0.8).** Every finding states what
it rests on and whose burden the ask is; only a high-confidence
blocking finding blocks, an inferred one becomes a named human check,
a preference is not a finding, and a scope expansion is a follow-up
([rules/confidence.md](rules/confidence.md)).

The hooks are the chosen primary enforcement layer, and their known limits
are stated honestly rather than papered over — see
[docs/onboarding.md](docs/onboarding.md), including the one absolute rule:
**never run a triage session with permission checks disabled.**

## For lq-ai contributors

If an agent-drafted comment just appeared on your PR or issue, start with
[docs/bot-behavior.md](docs/bot-behavior.md): what the agent does, what it
structurally cannot do, what the review outcomes mean, and how to contest
a call or ask for human-only handling. Every comment's attribution line
links there.

## Learn more

- [docs/design/](docs/design/) — the design doc (single source of truth)
  and its history, plus the research report behind the v0.6 decisions
- [docs/onboarding.md](docs/onboarding.md) — maintainer install and first
  session
- [docs/members.md](docs/members.md): for members who are not
  maintainers: install, the first run, what each right lets you run
- [docs/bot-behavior.md](docs/bot-behavior.md) — contributor-facing: what
  the agent does and the contest/hold path
- [rules/publishing.md](rules/publishing.md) and
  [publish/README.md](publish/README.md) — the public reviews site:
  what may be published, the fixed disclaimer header, and the
  maintainer's scheduled refresh (inert until the lq-ai committee
  decides; proposal in
  [docs/proposals/public-receipts-on-lq-ai-community.md](docs/proposals/public-receipts-on-lq-ai-community.md))
- [docs/proposals/v0.8-pain-points.md](docs/proposals/v0.8-pain-points.md)
  — what the session logs showed after lq-ai v0.9.1, and what v0.8
  changed because of it
- [CONTRIBUTING.md](CONTRIBUTING.md) — governance for this repo, including
  the stricter review rules for `rules/`, `hooks/`, `settings/`, and
  skills frontmatter

## License

MIT — see [LICENSE](LICENSE).

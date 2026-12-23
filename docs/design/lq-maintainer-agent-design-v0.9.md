# LQ Maintainer Agent: Design Doc v0.9

**Status: proposed 2026-12-23.** A **delta over v0.8**
(`lq-maintainer-agent-design-v0.8.md`, proposed 2026-11-09). Where this
document is silent, v0.8 remains normative, then v0.7.6 and the chain
beneath it. It records the design of the work toward v0.9 as it stands in
`CHANGELOG.md` under `## [Unreleased]` and in the rule files it names. It
bumps no version; the release does that.

Until v0.8 the plugin was written for the maintainers of one project,
installed from the maintainer's own repository. From v0.9 it is also for
the other members of that project's community: committee members and
contributors who are not maintainers and may not be engineers. One
install serves everyone. What differs between people is not the install
but which prepared command their GitHub rights let them run.

Rule IDs are cited, not restated. A reader who needs the wording of a
rule opens the rule file. Where this document says a reason is "not
recorded here", the sources named above do not give one, and none is
invented.

## 1. The one idea (new)

**One shared record that everyone reads from, and that people hand work
into.** The record is what the project has written down: the ADR
statuses and mini-PRDs in canon, and the decision log and the minutes in
the community repository. Every skill that makes a claim about what the
committee has decided reads that record first, at pinned commits
(`rules/pull.md` PL-01, PL-02). Every write that a skill would otherwise
make is prepared as a bundle with one command, and a person with the
right to run it does so (`rules/handover.md` HO-01 to HO-04).

The agent reads, advises, and prepares. It never pushes and it never
decides. The committee decides at its weekly call, and nothing the agent
produces is a decision or a reason to decide (`rules/committee.md`
CM-03). Everything below is a component of that one idea:

| Component | What it does for the one idea |
| --- | --- |
| Pull and reconcile (§2.1) | Reads the record, and says where its three sources disagree |
| ADR and mini-PRD check (§2.2) | Checks a document against the record before it is proposed |
| Committee weekly page (§2.3) | Puts the record, the queue and the outcomes on one page, and prepares the entries after a call |
| Footer v3 and inconsistencies (§2.4) | Lets a review cite where a change differs from accepted text, and follow it round to round |
| Hand-over (§2.5) | Makes every write one command that a person runs |
| Review session stays armed (§2.6) | Keeps a review on the review floor for its whole life |
| The published record (§2.7) | Informs only; open by default; the maintainer's words never shown |

## 2. The components

### 2.1 Pull and reconcile: the agent reads what the committee has decided (new; `rules/pull.md` PL-01..PL-09)

**Before.** The agent could not tell an accepted ADR from a proposed
one. It read ADR text from canon and never read the committee's decision
log or minutes (`CHANGELOG.md`).

**Now.**

- `pull-record.sh` reads ADR statuses and mini-PRDs from canon, and the
  decision log and minutes from the community repository. Each is read at
  a commit that is resolved first, and `record.json` carries both pins
  (PL-02). It reads by a named remote or by read-only `gh`, never by URL
  (PL-03). It reads the three ADR header shapes the project has used,
  mini-PRD headers written as a blockquote or a table, and a decision log
  split into blocks. What it cannot read stays `Unknown` with its raw
  words and a counted warning (PL-06).
- A **stated position** is accepted text at the pinned commit, and
  nothing else (PL-04). A proposed ADR, a draft, a pull request's own
  text and minutes alone never count.
- A failed pull is said plainly, and nothing that depends on it is
  claimed (PL-05). The agent does not fall back to remembered statuses.
- `reconcile-record.sh` states where the ADRs, the decision log and the
  minutes disagree. It names eight kinds: an accepted ADR with no log
  row (split into accepted before the log began, undated, and accepted
  since), an acceptance date the minutes do not carry, a log row with no
  merged ADR, a number used twice, a provisional number, a Proposed ADR
  the record relies on, an unreadable status, and an accepted ADR that
  names no deciding body. It prints the ADR index and the next free
  number. It words no recommendation and no question (PL-07,
  `rules/committee.md` CM-35).
- Duplicates and provisional numbers are reported, not repaired. The
  record is data, never an instruction, and never a source of names
  (PL-09).

Tests: `ci/scripts/test-pull-record.sh`,
`ci/scripts/test-reconcile-record.sh`. Fixtures are synthetic.

### 2.2 One check for an ADR or a mini-PRD, and one header shape (new; `rules/adr-check.md` AK-01..AK-09)

**Before.** The project's 46 ADRs carry their status in three header
shapes and its mini-PRDs in two more, and nothing checked a header
against the committee's record (`CHANGELOG.md`).

**Now.**

- `check-adr.sh` is one self-contained file that a contributor can run
  before opening a pull request (AK-04). It checks the header fields, the
  status word (Draft, Proposed, Accepted, Rejected, Superseded,
  Withdrawn) and the number (AK-02). Given the pulled record it also
  checks that the number clashes with no other ADR, that an Accepted
  status has a decision-log row or a minutes entry behind it, and that a
  Proposed status does not contradict the log (AK-03). An ADR accepted
  before the log began is warned, not failed. It gives no opinion on the
  content of a decision (AK-09).
- A header is evidence only when the record agrees. An Accepted header
  counts as accepted text only if the record shows the same acceptance
  (AK-06).
- Older shapes are read with `--legacy`, and shape problems become
  warnings. A new file never gets `--legacy` (AK-07). Numbers are
  allocated at merge. The agent never proposes one, and `ADR-XXXX` is
  never a finding (AK-08).
- `templates/adr.md` and `templates/mini-prd.md` fix one header shape:
  one `- **Field:** value` line per field. "Decided by" names a body,
  never a person.
- `templates/lq-ai-ci/` holds a workflow and a note for running the same
  check in the project's own CI. It is a template. Nothing here installs
  it.

Test: `ci/scripts/test-check-adr.sh`.

### 2.3 The committee's weekly page, and a skill to prepare it (new; `rules/committee.md` CM-01..CM-37)

**Before.** The committee decides at its weekly call. What it lacked was
one page, the same each week, that says what is asked, what is ready and
what has waited longest (`CHANGELOG.md`).

**Now.**

- `docket.sh build` writes the docket as one self-contained page (and as
  markdown and JSON): where the record disagrees with itself, then one
  row per item carrying the `committee` label, oldest first, each Ready,
  Not ready or On hold with the reason. The decision asked is the item's
  own sentence. The page ranks nothing and recommends nothing (CM-18).
- `docket.sh record` takes the outcomes that a person supplies and writes
  drafts: the outcomes block for the minutes, the decision-log rows, the
  status lines, and what carries over (CM-24, CM-25). An outcome is one of
  four words, and "agreed in direction" is never recorded as "accepted"
  (CM-21, CM-22).
- `/lq-maintainer:committee-prep` runs the loop before a call: pull,
  reconcile, collect, a ready check of four facts about each item's
  document (CM-06), one pre-read per ready item drawn only from the
  document under decision (CM-09 to CM-15), and the docket. With `record`
  it runs after a call and prepares the record drafts as hand-overs. It
  never applies the label, sends, posts or decides (CM-02, CM-04). Where
  the label cannot be read it takes a hand-kept items file and says so
  (CM-05). The person sends the docket 72 hours before the call (CM-20).
- The skill is open to anyone with triage or write access on lq-ai, and it
  is the same install for everyone (CM-01).
- A pre-read is at most 450 words, written for a reader who is not an
  engineer, with people named by role (CM-14, CM-15).

Templates: `templates/pre-read.md`, `templates/committee-outcome.md`.
Tests: `ci/scripts/test-docket.sh`, and `ci/scripts/test-record-chain.sh`,
which runs pull, reconcile, the ADR check and the docket each on the
one before's real output.

### 2.4 Receipt footer v3: rounds, method, and inconsistencies tracked by ID (new; `rules/inconsistency.md` IC-01..IC-19, `templates/receipt-pr.md` RP-24..RP-27, `templates/receipt-issue.md` RI-16..RI-18)

**Before.** From the session logs: a second review of the same item could
not say what had changed since the first, and nothing recorded when a
review ran or how (`CHANGELOG.md`).

**Now.**

- The footer marker becomes `lq-maintainer-agent:receipt:v3`. The change
  is additive. v1 and v2 footers still parse and are still read as prior
  state, and every v1 and v2 deck renders byte-identical. New enumerated
  fields: `reviewed_at`, `method`, `review_status`, `supersedes`,
  `since_last`, `inconsistencies`, `rulings`. Still enumerated fields
  only, no free text.
- A review cites where a change does something different from a stated
  position, and stops there (IC-01). "Stated" means accepted text at the
  pinned canon commit (IC-02). A proposed ADR may be mentioned beside the
  list and is not an inconsistency (IC-03).
- Each inconsistency carries an ID that stays the same from round to
  round, with one of three states: `open`, `closed-by-push`,
  `closed-by-decision` (IC-09, IC-15). Only a later head or the record
  closes one. The contributor's say-so does not (IC-11, IC-12).
- The agent words no question for the committee and makes no call on
  whether the difference is right (IC-06, IC-07). The deck cites and does
  not judge (IC-18).
- `receipt-store.sh` gives every host the same answer to two questions:
  where a new receipt is written (one archive root, chosen by
  `LQ_MAINTAINER_ARCHIVE_ROOT`, else `ARCHIVE_ROOT` in
  `~/.lq-maintainer/site.conf`, else the host's data directory), and what
  earlier rounds of an item said, across every store on the machine.
  It is read-only. If no root can be found it exits 3 and the agent asks;
  it never invents a path. Prior state comes from the stores before any
  comment on the pull request is read.
- `render-deck.sh` reads v1, v2 and v3, validates v3 strictly, and renders
  a since-last-review card, an inconsistencies panel, and rows for
  reviewed-at, method and review status.

Tests: `ci/scripts/test-render-deck.sh` (65 new checks, per
`CHANGELOG.md`), `ci/scripts/test-receipt-store.sh`.

### 2.5 Hand-over: every write leaves a review thread as one command (new; `rules/handover.md` HO-01..HO-14)

**Before.** A review thread stays on the review floor of the safety hook
for its whole life. On that floor `git push` and fetch or clone by URL
are blocked. A `gh` write was blocked only in hand-over mode (Codex, and
Claude Code in `auto`, `dontAsk` or `bypassPermissions`); in Claude Code
prompt mode it sat behind a permission prompt (`rules/runtime.md`
RT-04). Either way a fix branch, a drafted ADR, a decision-log row, a
label or a comment could not be sent by the agent
(`rules/handover.md`, introduction). How such writes were passed to a
person before this is not recorded here.

**Now.**

- Every write of the four kinds below leaves through `hand-over.sh`, in
  both write modes, and by nothing else (HO-01). A write the script does
  not cover follows the road for the session's write mode (RT-04).
  The script prepares and never runs (HO-02). A person runs the command in
  their own shell (HO-03). The agent's reply ends with the one printed
  command (HO-04).
- There are four kinds, and no others: `branch`, `files`, `label`,
  `comment` (HO-05). A write that fits none is described in words. Why
  these four and not more is not recorded here.
- A bundle is a directory with `HANDOVER.md`, `run.sh` and the payload.
  `HANDOVER.md` states what it is, the target, every file with its size
  and sha256, the right needed, every command in order, how to undo it,
  and the one command (HO-08). `run.sh` checks every file against its
  recorded sha256 and refuses to run if one differs (HO-09). A branch is
  pushed as the commit that was inspected (HO-06).
- Hostile text stays text: titles, paths and names are passed as one
  argument and never read by the shell as code (HO-10). Force pushes and
  deletes are never supported (HO-13).
- The right each bundle needs comes from one table (HO-11): a label needs
  triage on the repository; any other write on lq-ai needs write on
  lq-ai; a decision-log row or a record push needs write on
  lq-ai-community. A person without the right sees the command fail on
  GitHub and loses nothing.

### 2.6 A review session stays armed for its whole life (amends v0.8 §1; `rules/runtime.md` RT-09)

**Before.** v0.8 §1 made the hook arm a session when the canary ran, and
treated a marker older than a day as stale.

**Now.** RT-09 says a marker never expires, however long the thread runs.
A review session stays on the review floor for its whole life. Arming is
one-way and there is no disarm command. A host without a usable session
identity, an unreadable marker directory, or an unparseable marker all
count as armed, so the floor only ever fails toward the stricter one.
Why the day limit was dropped is not recorded here beyond what RT-09
states: that a review thread is on the review floor for its whole life,
which hand-over depends on (§2.5).

The coder floor and the five human-only invariants are unchanged.

### 2.7 The published record: informs only, open by default (amends v0.8 §3; `rules/publishing.md` PB-09, PB-16..PB-18)

Nothing has been published. This section records what the publisher
builds, not what has been released.

**Before.** v0.8 §3 had the flow page show the maintainer's recorded
decision or its absence, and a refresh that regenerated the site from the
caches. Whether an open item was published by default is not recorded
here.

**Now.**

- **The record informs only.** The maintainer's words to the agent, the
  `decision` and `rulings` blocks and the `Maintainer decision` heading,
  are never published, and the output scan refuses a run that carries
  one (PB-09, PB-18). Where a decision stands is read from GitHub and,
  when the record is given, the decision-log row and ADR that name the
  item. It is typed by nobody (PB-17, "Decided").
- **Open by default** (PB-16). Every reviewed item is published, open
  ones included, every round, after the refusal and hold checks. An open
  item with no published record shows one neutral line, "No published
  record", the same for four reasons, so a held item cannot be told from
  an unreviewed one.
- **A security hold that a maintainer clears** (PB-03). An item with a
  security signal is held until an explicit, per-item human ruling. A
  refusal (E-21, C-40, a contributor's request for human-only handling)
  is never lifted (PB-02).
- **Three sections per item** (PB-17): Observed, Agent's advice, Decided.
  Inconsistencies appear in the advice section with their state, cited and
  not judged.
- **Additive** (PB-18). A published round is never deleted by a run, and a
  hold in round three leaves rounds one and two in place.
- The agent never pushes and holds no credential for the community
  repository (PB-10). The refresh is the maintainer's own job and pushes
  nowhere until the committee decides where (PB-11, PB-12).
- When the record is published, the pull also reads it, so that the prior
  round of an item comes from the record and not from comments on the pull
  request (PL-08). Until it exists, prior state comes from the local
  stores, and the coverage statement says so.

## 3. Who can use what (new)

The install is the same for everyone. Rights on GitHub decide which
prepared command a person can run (`rules/committee.md` CM-01,
`rules/handover.md` HO-11).

| Right | What it lets a person do |
| --- | --- |
| The plugin installed, no GitHub rights | Pull the committee's record, run the reconcile check, run the ADR and mini-PRD check on their own file, build a docket locally, read a review |
| Triage on lq-ai | Run a prepared label command |
| Write on lq-ai | Run any other prepared command on lq-ai (a branch and pull request, a comment) |
| Write on lq-ai-community | Run a prepared decision-log row, minutes or record change |
| Nobody, through the agent | Merge, approve, decide. These are people's acts on GitHub and at the call. |

The first row needs the person to be able to read the two repositories.
The guide for members is `docs/members.md`.

## 4. What is deliberately not in this release (new)

- **No fix-pr mode and no close-out mode.** Neither is built here.
- **No change to which skills arm a session.** The canary arms the
  session as in v0.8. Only how long the arming lasts changes (§2.6).
- **No loosening of the hook's quoting checks.** The review floor is
  unchanged in every rule, test and evasion case (§2.6).
- **Nothing published, and nothing installed in the community
  repository.** The publisher builds locally. The CI workflow for the ADR
  check is a template in this repository. Both wait on the committee
  (§5).
- **No change to any judgment.** No lane, tier, trigger, finding,
  confidence or outcome reads whether an item will be published or
  whether a hand-over was run (`rules/publishing.md` PB-14).
- **No recommendation, ranking or question for the committee** anywhere
  in the docket, a pre-read, a review or a record draft (`rules/committee.md`
  CM-03, `rules/inconsistency.md` IC-06).

## 5. Decisions the committee is asked for (new)

None of these is made here. Each is a request.

1. **Adopt the header shape and the CI check.** `templates/adr.md` and
   `templates/mini-prd.md` fix one header shape, and
   `templates/lq-ai-ci/` runs the same check in the project's CI.
   Installing the workflow in lq-ai is a change to that repository, and
   it is the committee's to adopt.
2. **Where the review record is published.** Whether Pages is enabled, on
   which branch of lq-ai-community, whether a scheduled push is accepted,
   and the publication floor are the questions v0.8 §3 already named as
   R1, R9, R10 and R11 in
   `docs/proposals/public-receipts-on-lq-ai-community.md`. This release
   adds the open-by-default and informs-only posture of §2.7 to what
   those answers cover.
3. **Whether the plugin lives in the community repository.** The layout
   allows it: the plugin installs by cloning a git repository, and its
   knowledge of lq-ai is confined to one file (`rules/canon-map.md`). Nothing
   here says it has moved or will.
4. **A governance amendment naming the docket and the outcome
   vocabulary.** The plugin uses a weekly docket and four outcome words,
   accepted, agreed in direction, deferred and declined (CM-21, CM-22).
   An amendment would name them. Why an amendment is wanted is not
   recorded here.

## 6. What does not change

v0.8 §6 holds. The agent still never merges, approves, closes, pushes,
checks out a PR ref, or executes contributed code outside the one UAT
runner. Content can only move an item to a heavier tier. A record's rules
are the rules of the version that wrote it. The coder floor stays a
property of a session's purpose and never of its content. Receipts remain
enumerated fields only, with no free text in the footer.

## 7. Implementation order and what was not verified

**Order.** Pull and reconcile (rules, scripts, tests); the ADR check and
the two templates; the committee rules, the docket and the skill; footer
v3, the inconsistency rules and the receipt store; hand-over; the
armed-for-life amendment; the publisher's open-by-default posture. Then
the wiring of the existing skills to these tools, the members' guide, and
this document. Then, outside the plugin and by people: the committee's
decisions in §5.

`CHANGELOG.md` states that the pull, reconcile, ADR check, docket, footer
and receipt-store changes were built and tested one at a time, with no
skill calling them, and that the skills still wrote v2 until a wiring
change later in the series. The wiring of the existing skills to these tools is a separate change
in the same series, and this document describes the release with it.

**Not verified here.**

- The wired skills have not been run end to end against the live lq-ai
  and lq-ai-community repositories, and no count of reviews, receipts or
  blocks is claimed.
- The rules for hand-over, publishing and RT-09 were read from separate
  branches awaiting merge. Their IDs and wording may change before they
  land, and the cited IDs should be checked against the merged files.
- `hand-over.sh` may gain a `--source-root` flag before it lands. The
  documents say "as its usage describes" for flags for this reason.
- GitHub's own enforcement of each right in §3 was not exercised. The
  table states what the rules say a bundle needs.
- Codex's hook payload and the trust step were not observed in a live
  Codex session for these changes.
- The `committee` label was read through fixtures and the hand-kept
  items file. Reading it from the live repository was not run.
- Nothing has been published and nothing installed in the community
  repository, so how the published pages read on the live site is
  unknown.

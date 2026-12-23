# The ADR and mini-PRD check (AK-NN)

Normative data for the LQ Maintainer Agent. Loaded by
`skills/review-pr/SKILL.md` when a pull request changes an ADR or a
mini-PRD. Every rule carries a stable ID (`AK-NN`). The check is the
script `skills/triage/scripts/check-adr.sh`; the header shapes it reads are
`templates/adr.md` and `templates/mini-prd.md`. It reads the pulled record
(`record.json`) and gives no opinion on the content of a decision.

- **AK-01 — When it runs.** `review-pr` runs the check when any changed
  path is under the `canon:adr` folder or the `canon:mini-prds` folder. It
  runs once per changed file, on the file as it stands at the pull request
  head. A README or index file in that folder is not an ADR and is not
  checked.
- **AK-02 — What it checks.** Every header field is present and non-empty.
  The status is one of Draft, Proposed, Accepted, Rejected, Superseded,
  Withdrawn, with its date. An Accepted status has a decided-on date, a
  deciding body and a minutes link. A Superseded status names what
  supersedes it. The number is `ADR-XXXX` or four digits that match the
  file name. A mini-PRD's delivery is one of not open, open for
  contribution, in progress, shipped.
- **AK-03 — Checks against the record.** When a pulled record is available
  the check also reads it with `--record`: the number clashes with no other
  ADR at the pinned commit; an Accepted status has a decision-log row or a
  minutes entry naming the number (an ADR accepted before the log's first
  dated row is warned, not failed, because no row can be expected); a Proposed status does not contradict a
  log row that records acceptance. The number is also compared with open
  pull requests when a list is available (`--open-prs`, with `--pr` for the
  pull request under review). Without a record the agent says the record
  checks did not run. It never reads their absence as a pass.
- **AK-04 — A contributor can run it.** The script is one file with no
  dependencies beyond python3. The review says so, with the command, in the
  author's next-step line: `sh check-adr.sh <file> --kind adr` (or
  `--kind mini-prd`). A
  contributor can run it before opening a pull request.
- **AK-05 — A failure is a finding for the author.** A `fail` line becomes
  a finding for the author to fix, with the script's own sentence, which
  says what to write instead. It is never a reason for the agent to decide,
  to approve, to block, or to word a question for the committee. A `warn`
  line is mentioned once and is not a finding.
- **AK-06 — A header is evidence only when the record agrees.** The status
  in a header is the author's statement, not a fact. An Accepted header
  counts as accepted text, for the inconsistency tracking (`IC-NN`),
  only when the pulled record shows the same
  acceptance at the pinned commit. A header that says Accepted where the
  record does not is cited as a disagreement and never relied on.
- **AK-07 — Legacy files.** The project has older ADRs in three header
  shapes (`**Status:** X`, `- **Status:** X`, `Status: X`). The review runs
  the check with `--legacy` on any ADR file that is not in the current
  shape. Shape problems are then warnings, because the file predates the
  template. A number problem or a status word outside the six still fails.
  A new file never gets `--legacy`.
- **AK-08 — Numbers are allocated at merge.** A new ADR carries `ADR-XXXX`
  until the pull request merges. The number is then given by a person at
  merge. The one place the next free number is read from is
  `reconcile-record.sh --next-number`, which prints one more than the
  highest number in any ADR file or any decision-log row of the pulled
  record (provisional rows too). A person runs it at merge. The agent
  never allocates a number, proposes one, offers that tool's output as the
  number for a pull request, or renames a file to give it one. `ADR-XXXX`
  is correct until then and is never a finding. A contributor who wrote a
  number early is told if it clashes (AK-03), not that it is wrong to
  have one.
- **AK-09 — Never decides.** The check says whether a file is in order, not
  whether a decision is right. The agent reports the output as written, does
  not soften a `fail` and does not add checks of its own.

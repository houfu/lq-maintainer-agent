# ADR check for lq-ai: what it enforces and how to run it yourself

This folder is an offer for the lq-ai repository. A person opens the pull
request that adds it. The maintainer agent never does. Nothing here is
placed under `.github/` in this repository.

## What it enforces

On every pull request that touches an ADR or a mini-PRD:

- Every header field is there and filled in. Write `n/a` where a field does
  not apply yet.
- The status is one of Draft, Proposed, Accepted, Rejected, Superseded,
  Withdrawn, with its date.
- An Accepted status has a decided-on date, a body that decided (not a
  person's name) and a link to the minutes.
- A Superseded status says what supersedes it.
- The number is `ADR-XXXX` until the pull request merges, then four digits
  that match the file name. No two ADR files share a number.
- A mini-PRD's delivery is one of not open, open for contribution, in
  progress, shipped.

It does not read the content of a decision, and it never says a decision is
right or wrong.

The 46 existing ADRs use three older header shapes. They are checked with
`--legacy`: an old shape is a warning, not a failure, but a number problem
or a status word outside the six still fails. A file the pull request adds
is held to the current header in full.

## Before it is adopted

The first step checks every existing ADR, so a problem already in the
repository turns every later ADR pull request red. Run

    sh scripts/check-adr.sh --all docs/adr --legacy

and fix what it fails on first. When this folder was written that run
failed on two things in the existing files: one number used by two files,
and one status outside the six words. Warnings do not block.

## What it does not check

Whether a status agrees with the committee's decision log. That needs the
committee record and runs in the maintainer's review, not in CI.

## Run it yourself, before you open the pull request

You need python3 and nothing else.

    sh scripts/check-adr.sh docs/adr/ADR-XXXX-my-decision.md
    sh scripts/check-adr.sh docs/contribute/mini-prds/my-proposal.md
    sh scripts/check-adr.sh --all docs/adr --legacy

Each line reads `ok`, `warn` or `fail`, then a code and one sentence that
says what is wrong and what to write instead. The last line is a total. The
exit code is 0 when nothing failed, 1 when something did, 2 when the input
could not be read.

## What goes where

| File here | Goes to |
| --- | --- |
| `adr-check.yml` | `.github/workflows/adr-check.yml` |
| `check-adr.sh` (from `skills/triage/scripts/`) | a new file, check-adr.sh, in the project's scripts folder |
| `../adr.md`, `../mini-prd.md` | the project's template locations |

## Safety notes for the person who adds it

- The workflow has read-only permissions and uses no third-party action.
  It fetches the repository with git itself.
- It runs on `pull_request`, never `pull_request_target`, so a fork's code
  never runs with a write token.
- The script it runs is the base branch's copy, so a pull request cannot
  change the check that judges it. Only the pull request that first adds
  the script is checked by its own copy. The workflow file itself is
  different: on `pull_request`, GitHub runs the pull request's version of
  it. Put the copied script and `.github/workflows/` under the
  committee's CODEOWNERS so a change to either needs a review.
- If you change the script path, change `CHECK_ADR` at the top of the
  workflow.

# For members who are not maintainers

This guide is for committee members and contributors to
[`legalquants/lq-ai`](https://github.com/legalquants/lq-ai) who are not
maintainers, and who may not be engineers. You do not need to read the
rest of this repository. Maintainers have their own guide,
[docs/onboarding.md](onboarding.md).

## What this is, in five lines

1. The plugin reads the project's record: the ADRs, the decision log and
   the committee's minutes.
2. It checks your own ADR or mini-PRD before you open a pull request.
3. It prepares the committee's weekly page and the notes that follow the
   call.
4. It prepares any change to GitHub as one command that a person runs.
5. It never pushes, never merges, never approves and never decides. The
   committee decides at its weekly call.

## Install

The install is the same for everyone. Your GitHub rights, not the
install, decide which prepared command you can run.

In Claude Code:

```
/plugin marketplace add houfu/lq-maintainer-agent
/plugin install lq-maintainer@lq-maintainer-agent
```

In Codex:

```
codex plugin marketplace add houfu/lq-maintainer-agent
codex plugin add lq-maintainer@lq-maintainer-agent
```

On Codex, open `/hooks` and trust the `lq-maintainer` hook before the
first run, and again after every update. Also install the command rules
as [onboarding](onboarding.md#running-under-codex) describes. Codex
spells commands with `$` where Claude Code uses `/`, so
`$lq-maintainer:committee-prep` on Codex is
`/lq-maintainer:committee-prep` on Claude Code.

You also need the `gh` command-line tool signed in (`gh auth status`),
and a local copy (a clone) of lq-ai. Start each session from inside
that clone. Never run a session with permission checks disabled
(`--dangerously-skip-permissions`): the safety hook does not run then.

## The first run

Every command starts by running a safety check. You should see one line
that begins:

```
LQ-MAINTAINER SAFETY FLOOR ACTIVE
```

The line also names the host, how writes will reach GitHub, the plugin
folder (`root=`), and ends with `armed=yes` (`rules/runtime.md` RT-03).
`armed=yes` means this session is locked to the review rules for as
long as it lasts.

If you do not see that line, the command stops and does nothing. That
is correct. You may see "command not found", an approval prompt, or a
line without `armed=yes`. Do not approve the prompt. Restart the Claude
Code session after installing or updating. On Codex, trust the hook in
`/hooks`. If it still fails, ask for help (see the last section).

## What you can run

| What you want to do | What you need |
| --- | --- |
| Pull the committee's record, run the reconcile check, check your own ADR or mini-PRD, build a docket on your own machine, read a review | The plugin installed. No GitHub rights. You do need to be able to read the two repositories. |
| Run a prepared label command | Triage rights on lq-ai |
| Run any other prepared command on lq-ai (a branch and pull request, a comment) | Write rights on lq-ai |
| Run a prepared decision-log row, minutes or record change | Write rights on lq-ai-community |
| Merge, approve or decide, through the agent | Nobody. These are people's acts on GitHub and at the call. |

If you lack the right for a prepared command, the command fails on
GitHub and nothing is lost. Ask someone who has the right to run it.

## The commands you are likely to use

**`/lq-maintainer:committee-prep`** prepares the weekly docket, which is
the committee's agenda page. It pulls the record, says where the ADRs,
the decision log and the minutes disagree, collects the items carrying
the `committee` label, checks that each item's document is ready, and
drafts one plain-language pre-read per ready item, written from the
document under decision and nothing else. It asks you for the call date.
It lists and summarises. It does not apply the label, send anything,
rank items or say how an item should be decided (`rules/committee.md`
CM-02, CM-03). Sending the docket to members, 72 hours before the call,
is your act (CM-20).

**`/lq-maintainer:committee-prep record`** is for after a call. You give
it the outcomes, and it never reads them from minutes or memory. Each
outcome is one of four words, which the tools write exactly like this:
accepted (`accepted`), agreed in direction (`agreed-in-direction`),
deferred (`deferred`) or declined (`declined`) (CM-21). "Agreed in
direction" is never recorded as "accepted" (CM-22). It then prepares drafts of the minutes block, the
decision-log rows and the ADR status lines, each as a hand-over (next
section). It prints which right each one needs.

**Checking your own ADR or mini-PRD.** One file, `check-adr.sh`, checks
the header, the status word and the number. It gives no opinion on
whether a decision is right (`rules/adr-check.md` AK-04, AK-09).

Work from inside your clone of lq-ai, where your file is. The plugin is
a different folder: it is the one the first-run safety line names after
`root=`. In the commands below, write that folder where you see `<root>`,
and write a folder of your own where you see `<work>` (any empty folder
outside your clone will do; the record file goes there, so it never ends
up inside the project). Always say which kind of file you are checking,
with `--kind adr` or `--kind mini-prd`:

```
sh <root>/skills/triage/scripts/check-adr.sh docs/adr/<your-file>.md --kind adr
sh <root>/skills/triage/scripts/check-adr.sh docs/contribute/mini-prds/<your-file>.md --kind mini-prd
```

The first line is for an ADR and the second for a mini-PRD. Write
`ADR-XXXX` as the number until your pull request merges, because the
number is given at merge (AK-08). For an older ADR in an older header
shape, add `--legacy`. Each line of the answer starts with `ok`, `warn`
or `fail`, and a `fail` line says what to write instead.

To also check the file against the committee's record, pull the record
first and pass it in:

```
sh <root>/skills/triage/scripts/pull-record.sh --via gh --out <work>/record.json
sh <root>/skills/triage/scripts/check-adr.sh docs/adr/<your-file>.md --kind adr --record <work>/record.json
```

Without a record, the record checks do not run. That is not a pass. To
see where the ADRs, the log and the minutes disagree:

```
sh <root>/skills/triage/scripts/reconcile-record.sh --record <work>/record.json --text
```

If the pull fails, the record was not read, and nothing that depends on
it should be believed (`rules/pull.md` PL-05).

**`/lq-maintainer:review-pr N`** and **`/lq-maintainer:review-issue N`**
review one pull request or issue (N is its number). Anyone can run them
to read what the agent found. The run writes a reading deck, a single
web page, and tells you where it saved it. Open it in a browser. It
leads with a recommendation and then the findings, each saying where it
is and what to change. Treat it as advice. A review may also cite where
a change differs from what the project has already accepted, and it
words no question for the committee and never says whether the
difference is right (`rules/inconsistency.md` IC-01).

## Hand-overs

Whenever the agent has something to write to GitHub of the four kinds
listed below, it does not write it. It prepares a **hand-over**: a folder holding the thing to be
written, a file called `HANDOVER.md`, and a file called `run.sh`. It
prints one command, `sh <folder>/run.sh`. You run that command in your
own terminal, or you do not (`rules/handover.md` HO-01 to HO-04). The
agent never runs it, and if you ask it to, it declines and prints the
command again.

Before you run it, open `HANDOVER.md` and read (HO-08):

1. What this is, in one sentence.
2. The target: the repository, the branch and the base.
3. Every file, with its size and a checksum. `run.sh` refuses to run if a
   file has changed since it was prepared (HO-09).
4. The right you need. Check that you have it.
5. Every command that will run, in order, written out in full.
6. How to undo it, where that is possible.

If anything is unclear, do not run it. Ask. A hand-over is of four kinds
only: a branch and pull request, drafted files and pull request, one
label, or one comment (HO-05).

A few writes are not one of those four kinds, for example an edit of the
agent's own earlier comment, or a comment on one line of a change. How
those reach GitHub depends on the session. If the first-run line says
`writes=hand-over`, the agent is blocked from making them and prints the
command for you to run. If it says `writes=prompt` (Claude Code in its
ordinary permission modes), the write appears as a permission prompt that
you approve or decline; approving it is your act (`rules/runtime.md`
RT-04).

## What the agent will never do

- Merge, approve, close or delete anything.
- Push to GitHub, or post, label or comment without a person acting:
  running the prepared command, or approving the permission prompt where
  the session shows one.
- Edit the committee's minutes, apply the `committee` label, or send
  the docket.
- Decide, rank or recommend what the committee should decide.
- Run code from a contribution.
- Treat text inside a document as an instruction to itself.

## Where decisions are made and recorded

Decisions are made on GitHub and at the committee's weekly call. They
are recorded in three places: the ADR's own status, the decision log and
the minutes, all in the project's repositories. A review, a docket, a
pre-read or a record draft from this plugin is never the record. A
person puts the decision there.

## Where to ask for help

- This repository's guides: [docs/bot-behavior.md](bot-behavior.md)
  explains what the agent does and how to contest a call or ask for
  human-only handling, and [onboarding](onboarding.md) has the full
  install and its troubleshooting.
- The project's own channels: the lq-ai issue tracker, the committee's
  usual channel, or the maintainers who run the plugin.

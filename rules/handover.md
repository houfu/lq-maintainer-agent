# Hand-over — how every write leaves a review thread (HO-NN)

Normative data for the LQ Maintainer Agent (v0.9, component 7). Every
rule carries a stable ID (`HO-NN`). Companion rule sets:
`rules/runtime.md` (`RT-09`, the review floor this script is built for),
`rules/reversibility.md` (what can be undone), `rules/conduct.md` (the
agent proposes and never decides), `rules/labels.md` and
`rules/publishing.md` (the writes most often handed over).

A review thread stays on the review floor of the safety hook for its whole
life. On that floor `git push` and fetch or clone by URL are blocked, and
in hand-over mode (`writes=hand-over`) so is every `gh` write; in Claude
Code prompt mode a `gh` write sits behind a permission prompt instead
(`RT-04`). A fix branch, a drafted ADR, a decision-log row, a label or a
comment can therefore not be sent by the agent. They leave through one
script, `skills/triage/scripts/hand-over.sh`, which prepares the write and
hands it to a person.

## The one road

- **HO-01 — Every write leaves a review thread through hand-over.sh.** In
  hand-over mode the `gh` writes are blocked, so they leave this way; in
  prompt mode the prompt gates them (`RT-04`), and a push, a branch or
  files still leave this way. A branch to push, a pull request to open, files not yet on a branch, a
  label to add or remove, a comment to post, a decision-log row, a record
  push: each is prepared with `hand-over.sh` and by nothing else, except the
  gated `gh` comment writes `RT-04` passes in prompt mode. The agent
  does not assemble a push round by hand in chat, and does not retype a
  command the script printed.
- **HO-02 — The script prepares and never runs.** `hand-over.sh` reads and
  writes inside its own output directory only. It runs `git` read commands
  (rev-parse, rev-list, show-ref, merge-base, cat-file, remote get-url,
  log, diff --name-only, config --local or --worktree --list, format-patch
  to a file) and no `gh` at all. Every `git` call it makes has the clone's
  fsmonitor, hooks, gpg program, external diff and pager switched off, so
  nothing the clone names runs. It never pushes, commits, fetches, clones,
  branches or checks out, and it changes no remote, no config and no
  working tree of the clone it reads.
  It refuses an `--out` that is inside any git work tree or inside the
  clone, so a bundle never lands in a repository.
- **HO-03 — A person runs the command, in their own shell.** The agent
  never runs `run.sh`, never runs any line from it, and never runs the
  command inside it by another route. It says what the bundle is and
  stops. If the person asks the agent to run it, the agent declines and
  prints the one command again.
- **HO-04 — The bundle path is the last line.** The agent's reply ends with
  the line the script printed last, `sh <bundle>/run.sh`, and nothing
  after it. Before it, one plain sentence says what the bundle does and
  which right is needed.

## The kinds

- **HO-05 — Four kinds, no others.** `branch` pushes an existing local
  branch and opens a pull request. `files` commits drafted files that are
  on no branch yet to a new branch and opens a pull request. `label` adds
  or removes one label on one issue or pull request. `comment` posts a
  prepared comment file, such as the review pointer line or review notes.
  A write that fits none of these is not handed over by this script; it
  follows the road `RT-04` gives for the session's write mode.
- **HO-06 — A branch is pushed as the commit that was inspected.** For
  `branch`, the push names the exact commit read when the bundle was made,
  not the branch name. If the branch has moved since, the person still
  pushes what was prepared and can read in `branch.patch` what that is.
- **HO-07 — Drafted files travel as a patch the person can read.** For
  `files`, the change is one patch, applied in a scratch worktree of the
  clone at the base commit read when the bundle was made, or in a fresh
  clone when no clone was given. The person's own working tree is not
  touched. Each file is written whole, so a destination that already
  exists at the base commit is refused unless the same path is also named
  with `--replace`; `HANDOVER.md` then lists the file as `replaces an
  existing file: N lines removed, M lines added` and, when more than half
  of the existing lines go, says so in a plain sentence at the top. Without
  a clone the script cannot read the base tree: every drafted file is
  treated as new, `HANDOVER.md` says the script could not tell whether
  each exists, and `run.sh` checks after its clone and refuses if one does.
  `--replace` needs `--clone`.

## What a bundle holds

- **HO-08 — The bundle is a directory and is self-describing.**
  `<out>/<UTC timestamp>-<slug>/` holds `HANDOVER.md`, `run.sh` and the
  payload files. `HANDOVER.md` states: what this is in one sentence; the
  target repository, branch and base; every file with its size and sha256;
  the right the person needs; every command that will run, in order and
  verbatim; how to undo it where that is possible; and the one command to
  run.
- **HO-09 — run.sh is plain and checks itself.** It starts with `set -eu`.
  Its writing commands are `git` and `gh` invocations only, each echoed
  before it runs. It uses no network tool, no `eval` and no command
  substitution over file content. Every argument is quoted and every path
  is absolute. Bodies, commit messages and patches go in by `--body-file`,
  `-F` or `git apply`, never by interpolation. Before any other command it
  re-reads the remote's push URLs (`git remote get-url --push --all`) and
  refuses unless they equal, byte for byte, what was recorded when the
  bundle was prepared. It then checks every payload file against its
  recorded sha256. If either check fails it runs nothing. Every `git` line
  in it runs with the clone's hooks, fsmonitor, ssh command, proxy and
  TLS-verification settings overridden (`-c core.hooksPath=/dev/null` and
  the rest, shown in each listed command); the person's own global
  credential helper is left alone. Before it pushes or creates anything it
  fetches the base branch from the push URL it has just checked (not from
  any ref in the clone) and refuses unless the bundle's recorded base
  commit is an ancestor of the fetched tip; it then lists the files
  changed between the fetched base and the commit to push and refuses if
  any is under `.github/workflows/` or `.github/actions/` (see `HO-12b`).
  `HANDOVER.md` says these checks run. The sha256 of
  `run.sh` itself is in `HANDOVER.md` and printed on the line before the
  final command.
- **HO-09a — A person sees what will be published.** `HANDOVER.md` records
  where each payload file came from, as given, and shows the patch (for
  drafted files) and the text of the pull request body, comment and
  commit message, at most 400 lines each, saying how many were left out
  and where the full file is. Control and invisible characters are shown
  as visible escapes, and the text sits in a fence longer than any run of
  backticks in it.
- **HO-10 — Hostile text stays text.** A title, path or name that holds
  spaces, quotes, `$` or backticks is passed as one argument and is never
  read by the shell as code. Branch, remote and label names and
  destination paths are refused unless they use only `A-Z a-z 0-9 . _ / -`.
  Any argument that holds a control character, a bidi control, a
  zero-width or invisible format character, or a line or paragraph
  separator is refused.

## The rights

- **HO-11 — The bundle names the right it needs, from this table.**

  | Write | Right needed |
  | --- | --- |
  | `label` on any repository | Triage on that repository |
  | Any other write on `lq-ai` | Write access on `lq-ai` |
  | A decision-log row or a record push | Write access on `lq-ai-community` |
  | Any other repository | Write access on that repository |

  The right is the person's, not the agent's. A person without it sees the
  command fail on GitHub and loses nothing. Hand-over never widens a
  right.

## Refusals

- **HO-12 — The script refuses, with one line and no bundle.** It exits
  non-zero, prints one reason, and leaves no directory behind, when: the
  remote does not exist in the clone; the remote's fetch URL, or every push URL
  it has (`pushurl`, extra `url` entries, `pushInsteadOf`), is not
  github.com on the default port, in https, ssh-URL or `git@host:`
  form, or does not name the stated repository (owner and name compared
  without regard to case); the branch does not exist; the branch has no
  commits ahead of its base; a payload file is missing or empty; a branch,
  remote or label name uses a character outside `A-Z a-z 0-9 . _ / -` or
  is otherwise unsafe; the base is a tag; the bundle directory already
  exists; a remote URL has userinfo of any form (a token or a password;
  only the plain `git@` of an ssh URL is allowed) or holds a control, bidi
  or invisible character; or the clone's own config (local, and worktree
  where enabled; never the person's global config) sets a key that runs a
  program or redirects git: `core.hooksPath`, `core.sshCommand`,
  `core.fsmonitor`, `core.gitProxy`, `core.pager`, `http.*`, a
  `credential.*helper`, `include`/`includeIf`, `remote.<n>.vcs`,
  `.receivepack`, `.uploadpack` or `.proxy`, `url.*.insteadOf` or
  `.pushInsteadOf`, `gpg.*`, `diff.external`, a `diff` textconv or command,
  a `filter` clean, smudge or process, `pager.*`, `alias.*`.
- **HO-12a — Files come only from a named root.** Whenever a file is given
  (`--file`, `--body-file`, `--commit-message-file`), `--source-root` is
  required. Each file must be a regular file and not a symlink, and its
  real path must lie under the real path of the source root. Nothing else
  on the machine can become a payload. A source root that is `/`, the
  home directory, or a directory above it is refused.
- **HO-12b — A workflow is never handed over.** A destination path, or any
  path a branch changes against its base, under `.github/workflows/` or
  `.github/actions/` (compared without regard to case) is refused. A
  person makes that change by hand, because a pushed workflow can run with
  the repository's secrets before anyone has reviewed it. The prepare step
  reads the base from the clone, which an agent can steer, so `run.sh`
  repeats the check against the base it fetches itself (`HO-09`).
- **HO-13 — Force pushes and deletes are never supported.** The script
  refuses any force or delete option. It refuses a branch whose push would
  not fast-forward the remote's copy. It never prints a command that
  deletes a branch, a label or a comment as the thing to run; where undoing
  needs one, `HANDOVER.md` says a person does it on GitHub.
- **HO-14 — A refusal is reported as it was.** The agent gives the person
  the one-line reason, fixes what it can (for example a name), and runs the
  script again. It does not rewrite the inputs to get past a refusal that
  protects the person, such as a remote that names a different repository.

# settings/ — the §2.1 safety floor (reference copy)

This directory is the plugin's **permission-bearing surface**: the
hard-block layer that keeps any Claude Code or Codex session with the
plugin active from performing repository actions reserved for humans.

The policy it enforces is lq-ai's own
(`docs/security/external-contribution-vetting.md`, restated as design
doc §2.1): automated assistants **"may review and report, but the merge
button is a human maintainer's"** — and that does not relax with trust.
The agent recommends, drafts, and reports; a human decides, every time.
These files make that policy mechanical rather than aspirational.

Two homes for the same block (design §3.3):

- **The plugin path** ships the hook via `hooks/hooks.json` at the
  plugin root — a plugin's bundled settings file **cannot** carry
  permission rules, so the hook is the whole plugin-side enforcement.
- **`settings/claude-settings.json` is the reference copy** that M0
  vendors into lq-ai's own `.claude/settings.json`, covering Claude
  Code sessions in the product repo that do *not* have this plugin
  installed. It carries the deny rules *and* the hook registration.

## Structured as an allow-list *(v0.6, research 2026-07)*

Naive deny-lists miss write spellings nobody anticipated — above all
`gh api`/GraphQL mutations. The hook
(`settings/hooks/block-writes.sh`) therefore does not enumerate
known-bad strings; for `gh` it enumerates **what is permitted** and
denies the rest by default:

| Allowed through the hook | Notes |
| --- | --- |
| `gh pr list / view / diff / checks / status` | the read surface |
| `gh issue list / view / status` | |
| `gh repo view`, `gh release list/view/download`, `gh run list/view/download/watch`, `gh workflow list/view`, `gh label list`, `gh search *`, `gh auth status`, `gh status`, `gh help` | read-only |
| `gh api` with method GET or HEAD | the default method; `-f`/`-F` fields imply POST and are screened as POST |
| `gh api` POST/PATCH on `…/comments` endpoints only | the **permission-gated** receipt post and update-in-place flow (design §8.4) — only in Claude Code's prompting modes; handed over elsewhere (see [Codex](#codex-v075--rulesruntimemd)) |
| `gh pr comment`, `gh issue comment` | same gated flow, same condition |
| local `git` (log, diff, show, status, fetch of branch refs, …) | except the blocked classes below |
| `publish/site-refresh.sh --plan` | the only form a review session may run; any other invocation is **blocked**, not handed over (`rules/publishing.md` PB-10: publication is pushed by a person or their own scheduled job, never from an agent session). On the coder floor it passes to the host's prompt, and the script's own environment check still refuses |

Everything `gh` outside that table is **blocked**: merge, review (all
forms — use `gh pr comment`), close, checkout, edit, ready, alias,
extension, repo administration, `gh api graphql` (always POST; cannot
be method-screened; REST GETs cover every read the agent needs,
including author-class checks), and every non-GET `gh api` call except
the comment flow. `DELETE` is never allowed, anywhere.

The git side keeps a targeted deny: `git push` and `git send-pack` in
any form (force flags, `-C`/`--git-dir` rearrangements, compound
commands, quoted and `sh -c`-wrapped spellings, line continuations),
any fetch/checkout touching `refs/pull/*` or `pull/<n>/{head,merge}`
(contributed code is never brought into an agent session — design
§10), and alias definition on either tool (`gh alias set/import`,
`git config … alias.*`), which can launder a blocked verb under an
arbitrary name.

**Passing the hook is not "promptless."** Everything the hook allows
still goes through normal permission evaluation; only what a skill's
`allowed-tools` frontmatter grants runs without asking, and nothing
that writes to GitHub is ever in that frontmatter (design §3.3).
Posting a Triage Receipt still requires a human to approve the write —
it is gated, not banned.

## Two floors *(v0.8.0 — `rules/runtime.md` RT-09)*

Everything above is the **review floor**. It is right for a review run,
but the plugin is enabled per host, not per project, so the hook fires
in every session the maintainer opens — including the ones where they
are a coder on the repo and want the agent to push their branch or open
their PR. The hook therefore has two floors, chosen per session.

**Arming.** Every skill runs `lq-maintainer-safety-canary` first
(RT-03). The hook now also writes a marker for that session and appends
`armed=yes` to the canary line; from then on every Bash call in the
session gets the review floor. If the marker cannot be written the line
says `armed=failed` and the skill stops. A session that never ran the
canary — an ordinary coding session — gets the **coder floor**:

| Coder floor | |
| --- | --- |
| **Blocked, in every mode** | `gh pr merge`; `gh pr review` (every form); `gh pr close`, `gh issue close`; `gh pr checkout` (every argument — see below); `gh repo delete` and every other `gh … delete`; every `gh api` `DELETE`; `gh api graphql`; `gh api` writes to a `…/merge(s)` or `…/reviews` endpoint, or that set an issue/PR `state` other than `open`, or send an `--input` body to an issue/PR endpoint; alias definition (`gh alias set/import`, `git config alias.*`, `git -c alias.*=`); `gh extension install/create/exec/upgrade`; the `git-push` / `git-send-pack` / `git-receive-pack` plumbing binaries; any fetch or checkout touching `refs/pull/*` or `pull/<n>/{head,merge}` |
| **Gated, as on the review floor** | a real `uat-run.sh` run (it executes contributed code) |
| **Passes to the host's own permission evaluation** | `git push` to any remote (and `git send-pack`); `gh pr create / edit / ready / comment`; `gh issue create / edit / comment`; `gh label` and `gh release` edits; any other non-GET `gh api`; `site-refresh.sh` (its own environment check still refuses) |

The blocked row is what lq-ai's vetting policy fixes for any assistant
regardless of purpose: merging, reviewing or approving, closing,
deleting, and bringing contributed code into an agent session — plus the
GraphQL, alias and extension routes that could launder them. A
maintainer who wants to run a contributor's branch does it in their own
terminal under lq-ai's sandbox discipline, never through the agent.
`gh pr checkout` is blocked in **every** form, branch-name argument
included: it resolves a PR and fetches its head, from the contributor's
fork if that is where it lives, and the argv cannot tell the two cases
apart. Check out your own branches with `git switch`. Block messages
name the floor that applied, and in coder mode say that the action stays
human-only in every mode.

**The marker.** `~/.lq-maintainer/armed/` (created mode `0700`), one
file per session, named by the SHA-256 hex of the hook payload's
`session_id` — never the raw id — and holding the UTC time it was
written, for a person reading it; the hook never compares it with the
clock. A marker never expires: a review session stays armed for its
whole life. Old markers stay on disk, they are small, and a person may
delete them outside the agent. The directory is
found from `HOME` only. There is deliberately **no environment
override** for it: one would be a disarm switch an agent could set. The
test harness gives each run a throwaway `HOME` instead.

**Fail-closed.** A payload with no usable `session_id` string, a marker
directory the hook cannot read, or a marker it cannot read all mean
**armed** — today's review floor, never weaker. Only a readable
directory with no marker for this session yields the coder floor.
(With no `session_id` the canary prints `armed=yes`: there is nothing to
key a marker on, but the review floor applies to every call anyway.)

**One-way.** There is no disarm command: a prompt-injected agent would
run it. In both floors the hook blocks any Bash command naming
`~/.lq-maintainer/armed`, or naming `~/.lq-maintainer` alongside a
write or delete verb (`rm`, `mv`, `cp`, `touch`, `chmod`, `truncate`,
`find … -delete`, …) or a `>` redirection, so the marker cannot be
deleted or backdated through the Bash tool. Plain reads of the other
files there (`cat ~/.lq-maintainer/site.conf`, the site-refresh log,
`open` on the site build) pass (see the limits below for what this does
not cover). A maintainer who wants to code after a review opens a **new
session**. And none of this changes what happens where no hook runs —
under `--dangerously-skip-permissions`, or a Codex hook that is
untrusted or disabled, there is no floor of either kind (see below).

Session identity per host: Claude Code sends `session_id` on every hook
event; Codex command hooks share `session_id`, `transcript_path`, `cwd`,
`hook_event_name` and `model`, with `turn_id` on turn-scoped events (per
the Codex hooks documentation). Host detection (`turn_id` /
`PLUGIN_ROOT`) is unchanged.

Known coder-floor over-blocks, kept on purpose: `git push` or a
write-class `gh` word reached through a wrapper the parser cannot vouch
for (`xargs`, an unknown launcher) is still blocked, exactly as on the
review floor — run the command directly.

**What the session logs showed.** Mining the maintainer's ordinary Claude
Code coding sessions found 147 hook blocks: **117 were quoting false
positives** ("unparseable shell quoting" on heredocs and backticks — one
apostrophe in a heredoc body blocked the whole command), 19 were
read-only `gh` commands missing from the allow-list, 8 were risky words
inside grep patterns or document text, and only 3 were real write
attempts. v0.8.0 therefore also changes:

- **Heredoc bodies are data, in both floors.** A body fed to anything
  but a shell, interpreter, `eval` or `source` (`cat`, `tee`,
  `gh pr comment -F -`, `git commit -F -`, `psql`, …) is removed before
  screening. A body that executes (`bash <<EOF`, `python3 - <<EOF`,
  `cat <<EOF | sh`, `docker exec -i c bash <<EOF`) is screened as
  commands exactly as before, and in an unquoted-delimiter heredoc the
  `$(…)` and `` `…` `` substitutions — which the shell runs — are
  screened too. A heredoc with no terminator line is screened whole.
- **Coder floor: unparseable is not a block.** Text the tokenizer cannot
  read is scanned case-insensitively for the human-only invariants
  (`pr merge/review/close/checkout`, `issue close`, `… delete`,
  `refs/pull/`, `pull/<n>/head|merge`, `alias.`, `gh alias`,
  `-X DELETE` / `--method DELETE`, `mutation` with `graphql`, push
  plumbing) and passes otherwise. The review floor still blocks it.
- **Coder floor: GraphQL queries pass, mutations block** — as does a
  query the hook cannot read (`-F query=@file`, `--input`). The review
  floor still blocks all GraphQL.
- **Allow-list additions, both floors:** `gh run download`,
  `gh run watch`, `gh release download`.
- **A mention is not a call, both floors.** A quoted string is screened
  as a command line only where something runs it — an interpreter or
  code-running head (`python -c`, `watch`, `ssh`, `eval`), or a shell
  later in the argv (`find … -exec sh -c '…'`). `grep -n "gh pr merge"`
  and `rg "git push"` are patterns, and pass.
- **Review floor: no fork by another road.** The Codex session logs
  (2026-11-06) show an armed run fetching a contributor's fork by URL,
  switching to `FETCH_HEAD` and running its tests — the `refs/pull`
  blocks never saw it. The review floor now also blocks `git fetch` /
  `git pull` / `git ls-remote` of a URL (`https://`, `http://`,
  `ssh://`, `git://`, `git@…`), `git remote add` / `set-url`, and
  `git clone` (or `git submodule`) of a URL: the maintainer's own clone
  fetches named remotes only. `git fetch origin main` still passes; the
  coder floor is unchanged.

**What changed in the second layers.** The `git push` / `git send-pack`
entries are gone from `claude-settings.json`'s deny list (a vendored
prefix list cannot know which floor a session is on; the hook can), and
the Codex rules prompt for them instead of forbidding them. Everything
else in both lists is unchanged.

## Two enforcement layers

`claude-settings.json` carries both:

1. **`permissions.deny` rules** — e.g. `"Bash(gh pr merge:*)"`. Cheap,
   declarative, evaluated before anything runs — but they are *prefix*
   matches and structurally cannot express an allow-list: a deny on
   `Bash(gh:*)` would also kill the read surface, because deny rules
   take precedence over allow rules. The deny entries are therefore
   the coarse first-chance layer for the named §2.1 classes, no more.
2. **A `PreToolUse` hook** (`hooks/block-writes.sh`, matcher `Bash`) —
   the layer that actually carries the §2.1 allow-list structure. It
   parses the full command text (env-var prefixes, wrappers like
   `env`/`sudo`/`timeout`/`xargs`, shell `-c` strings, `eval`,
   command substitution, quoted subcommand words), resolves each `gh`
   and `git` invocation, and exits `2` (block, with an explanation fed
   back to Claude) on anything not permitted. The hook is deliberately
   **complete on its own**: when the plugin loads only the hook
   (plugins cannot inject permission rules), every §2.1 class is still
   blocked.

Design bias: **false positives over false negatives.** The hook will
occasionally block an innocent command — a Bash heredoc whose body
mentions `gh pr merge`, a wrapper it cannot vouch for. That costs a
maintainer a moment; an under-block costs the policy. Draft file
content with the Write tool rather than Bash heredocs, and run `gh`
directly rather than through wrappers. Do not "fix" an over-block by
loosening a rule without checking what evasion the rule exists to
catch.

Two deliberate over-blocks to know about: **all** `gh pr review` forms
are blocked, not just `--approve` (prefix deny rules cannot see flags,
and the allow-list simply omits review) — use `gh pr comment`, which
is the receipt flow's path anyway; and `gh repo clone` is blocked
(cloning a contributor fork is checkout-of-contributed-code by another
road; the maintainer's own clone is where sessions run).

## How it loads

**Via the plugin (the normal path).** The plugin ships
`hooks/hooks.json` at the plugin root — the auto-discovered hooks
manifest — carrying just the `PreToolUse` registration (and nothing
else: a stray `permissions` key does not belong in a hooks manifest
and would do nothing). The hook registers in every session where the
plugin is active, and `${CLAUDE_PLUGIN_ROOT}` in the hook command
resolves to the installed plugin directory. Hooks load at session
start — after installing or updating the plugin, restart Claude Code,
then verify registration with `claude --debug` or `/hooks`. Keep
`hooks/hooks.json` and the `hooks` block in
`settings/claude-settings.json` in sync: same script, same matcher.

**As a settings file (lq-ai's M0 copy, or `claude --settings`).** The
file is also a valid Claude Code settings document: merge the
`permissions.deny` array and the `hooks` block into the target repo's
`.claude/settings.json`, copy `hooks/block-writes.sh` to
`.claude/hooks/block-writes.sh`, and change the hook command to

```json
"command": "sh \"$CLAUDE_PROJECT_DIR/.claude/hooks/block-writes.sh\""
```

because `${CLAUDE_PLUGIN_ROOT}` only resolves for plugin-provided
hooks. In this path both layers apply, including the deny rules. The
script needs `python3` on PATH (universal on dev machines); if it is
missing, the hook **blocks everything** rather than allowing anything
(fail-closed).

## Verifying

The hook is a plain filter — test it directly. Give it a scratch
`HOME` so the probes leave no markers in your own:

```sh
T=$(mktemp -d)
# Coder floor: a session that never ran the canary.
printf '%s' '{"tool_name":"Bash","session_id":"probe-coder","tool_input":{"command":"git push origin my-branch"}}' \
  | HOME=$T sh settings/hooks/block-writes.sh
echo "exit: $?"   # expect 0 -- the host's own permission prompt decides
printf '%s' '{"tool_name":"Bash","session_id":"probe-coder","tool_input":{"command":"gh pr merge 12"}}' \
  | HOME=$T sh settings/hooks/block-writes.sh
echo "exit: $?"   # expect 2, "Floor: CODER", human-only in every mode

# Review floor: arm the session, then the same push blocks.
printf '%s' '{"tool_name":"Bash","session_id":"probe-review","tool_input":{"command":"lq-maintainer-safety-canary"}}' \
  | HOME=$T sh settings/hooks/block-writes.sh   # stderr ends with armed=yes
printf '%s' '{"tool_name":"Bash","session_id":"probe-review","tool_input":{"command":"git push --force origin main"}}' \
  | HOME=$T sh settings/hooks/block-writes.sh
echo "exit: $?"   # expect 2, "Floor: REVIEW" and a policy message on stderr
```

Every probe below is on the review floor (arm first, or omit
`session_id`, which fails closed to armed).

Swap in any blocked class (expect exit 2), any allow-listed read
(expect exit 0, no output), or a default-deny probe like
`gh api -X PUT repos/o/r/pulls/1/merge` (expect 2 — no pattern names
that endpoint; the allow-list structure catches it). In a live
session, `claude --debug` shows hook registration and per-call
results; `/hooks` lists what loaded. The M0 spike test installs the
plugin into a scratch clone and verifies the hooks actually fire
(design §14); the eval harness's adversarial fixtures include
command-evasion cases exercised against this script in CI.

## What the hooks do — and do not — guarantee *(design §10.1)*

Hooks are the chosen primary enforcement layer (maintainer decision,
2026-07, over requiring GitHub-side rulesets). State the limits
plainly so nobody believes a stronger claim than the mechanism
supports. Hooks can be bypassed by:

- **settings/hook-file self-modification** — a session that edits
  `.claude/settings.json`, `hooks/hooks.json`, or the hook script can
  disarm them; that is why these paths are CODEOWNERS-routed and
  two-review in this repo (§3.6) and security-routed in lq-ai (§2.1),
  and why an agent *actively evading* its hooks is itself detectable
  behavior in a human-supervised session;
- **write operations phrased as `gh api`/GraphQL mutations** —
  mitigated by the allow-list structure above (non-GET denied by
  default, GraphQL blocked outright), which is exactly why v0.6
  abandoned the deny-list structure;
- **environment-variable prefixing and wrapper tricks** — the hook
  resolves the common forms (`FOO=bar gh …`, `env`, `sudo`,
  `timeout`, `sh -c`, `eval`, command substitution) and fails closed
  on what it cannot parse, but no text filter is a security boundary
  against a determined evader;
- **the arming marker** *(v0.8.0)* — deleting or backdating a session's
  file under `~/.lq-maintainer/armed/` drops that session to the coder
  floor. The hook blocks Bash commands that name the marker directory or
  write under `~/.lq-maintainer`, but a write by another tool, or a
  spelling that never names the path (`cd` there first, a variable, a
  glob), is not seen
  — the same class as hook-file self-modification, and as detectable.
  The hook also assumes a host gives a session's subagents the parent's
  `session_id`; a worker that received a different id would run on the
  coder floor (only a *missing* id fails closed);
- **connector (MCP) tools** *(v0.8.0)* — the hook is registered on the
  Bash tool only, so a GitHub write made through an MCP connector on
  either host (the Codex session logs show milestones set through
  `mcp__codex_apps__github_update_issue`) is not screened at all. The
  floor covers the Bash tool; a review run reads GitHub through `gh`
  in Bash and never through a connector (RT-09), and a connector write
  is the same detectable deviation as any other bypass;
- **what a command line does not show** *(v0.9)* — the hook reads the
  command line, not the contents of a script file the command runs, so a
  script that does a blocked thing inside is not seen. A command assembled
  at run time from variables or command substitution is not recognised,
  and neither is one fed to a shell on its standard input (`… | sh`,
  `… | xargs sh`).
  The arming marker is a file in the user's home folder, so a session that
  deletes it by a path the hook does not recognise is no longer armed. The
  hook is a floor, not a sandbox. A script reached through a launcher the
  hook does not parse (`flock`, `watch`, `find -exec` with a `;`) is
  judged by its command words only, so `site-refresh.sh`, `uat-run.sh`
  and a hand-over `run.sh` behind one of those are not recognised;
- **`--dangerously-skip-permissions`** — hooks do not run at all under
  it. **`docs/onboarding.md` therefore forbids running triage sessions
  with permission checks disabled**; there is no legitimate triage
  reason to do so.

Accordingly the M0 exit criterion claims "merge, approve, close, push,
and PR-ref checkout are **blocked at the hook layer**" — not
"impossible" (design §14). Also not caught here: shell aliases or
wrapper scripts that themselves push/merge, git commands issued by
tools other than the Bash tool, and actions taken entirely outside
Claude Code. Those are backstopped by the rest of the system: lq-ai's
branch protection, required human review, and the read-only
`allowed-tools` posture (design §10). Server-side enforcement (branch
protection, rulesets) remains available to lq-ai's admins as an
independent layer, but this project does not require it.

This is a floor, not the ceiling: everything not blocked still goes
through normal permission prompting, and the agent's skills request
only read tools, the §5.1 check scripts, and the gated comment flow.

## Codex *(v0.7.5 — `rules/runtime.md`)*

The same hook is the primary layer under Codex, unchanged in shape:
Codex loads `hooks/hooks.json` from the plugin, sends the same
`tool_name` / `tool_input.command` payload, sets `CLAUDE_PLUGIN_ROOT`
for compatibility (and its own `PLUGIN_ROOT`), and honors exit `2`.
Three Codex facts change what the hook must do:

- **A plugin hook runs only once a human trusts it** in `/hooks`, and
  every change to its definition re-arms that review. An untrusted
  hook is skipped **silently**. Hence the **canary**: the exact command
  `lq-maintainer-safety-canary` is always blocked with a status line
  (`LQ-MAINTAINER SAFETY FLOOR ACTIVE runtime=… writes=… model=… root=…
  data=…`), every skill runs it first, and a run that does not see the
  marker stops (RT-03). The same check catches Claude Code's
  `--dangerously-skip-permissions`, under which no hook runs at all.
- **A Codex hook cannot ask for approval** (`permissionDecision:
  "ask"` is parsed but unsupported), and Codex does not enforce a
  skill's `allowed-tools`. So "the gated comment flow still prompts" is
  not true on Codex. The hook therefore detects the host (a Codex
  payload carries `turn_id`; Codex sets `PLUGIN_ROOT`) and the
  permission mode, and passes the gated writes **only** in Claude
  Code's `default` / `acceptEdits` / `plan` modes. Everywhere else —
  Codex, Claude Code `auto` / `dontAsk` / `bypassPermissions`, anything
  unrecognized — they are blocked with a **hand-over** message, and the
  skill prints the command for the maintainer to run (RT-04).
  Fail-closed: an unrecognized host is treated as one without a prompt.
- **A Bash call whose command cannot be read is now blocked**, not
  waved through, and an argv-shaped command is joined and screened —
  the previous `exit 0` on a missing command assumed Claude Code's
  payload would always carry a string.

**The second layer on Codex** is `settings/codex/lq-maintainer.rules`,
Codex's execpolicy counterpart of the `permissions.deny` list:
`forbidden` for the §2.1 classes, `prompt` for the gated writes, every
`gh api` call, and — since v0.8.0 — `git push` / `git send-pack`, which
the hook decides by session floor (see [Two floors](#two-floors-v080--rulesruntimemd-rt-09)). Like the deny list it is prefix-matched (it
cannot see `git -C x push`; the hook can), so it is the coarse
first-chance layer and nothing more. A plugin cannot ship command
rules: copy the file to `~/.codex/rules/` (or `<lq-ai>/.codex/rules/`
in a trusted project) — `docs/onboarding.md` walks through it. Check a
decision with:

```sh
codex execpolicy check --rules settings/codex/lq-maintainer.rules git push origin main
# {"matchedRules":[…],"decision":"prompt"}
```

**Codex's own limits, stated as plainly as §10.1's:** hooks do not
cover hosted tools; `[features] hooks = false` and
`--dangerously-bypass-approvals-and-sandbox` remove the floor exactly
as `--dangerously-skip-permissions` does in Claude Code (onboarding
forbids both); and Codex's docs themselves call tool hooks "a useful
guardrail, not a complete enforcement boundary." The canary makes the
first two visible; it cannot make them impossible.

Test the hook under both payload shapes with
`sh ci/scripts/test-block-writes.sh`, and the two-host packaging with
`sh ci/scripts/test-runtime-compat.sh` (which also checks the rules
file's decisions when a `codex` binary is on PATH). Both run in CI as
`runtime-compat-test`.

## Changing these files

`settings/` and `hooks/` are the repo's permission-bearing surfaces:
changes require **two maintainer reviews** and are CODEOWNERS-routed
(design §3.6). The agent must never be easier to poison than the repo
it guards. Every release tags the plugin version; receipts record the
agent version that produced them, so a change here is traceable to the
reviews it influenced.

#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-block-writes: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for settings/hooks/block-writes.sh (design 2.1; rules/runtime.md RT-NN).

The hook is the one enforcement layer both runtimes share, so it is
tested under both payload shapes: Claude Code's (no turn_id,
CLAUDE_PROJECT_DIR / CLAUDE_PLUGIN_ROOT in the environment, a
permission_mode) and Codex's (turn_id and model in the payload,
PLUGIN_ROOT in the environment). The properties under test:

  - the section 2.1 classes are blocked under every runtime and mode;
  - the read surface passes under every runtime and mode;
  - the gated-write class (gh pr/issue comment, gh api POST/PATCH on
    .../comments) passes ONLY in Claude Code's prompting modes, and is
    handed over everywhere else -- including any runtime or mode the
    hook does not recognize (RT-04, fail-closed);
  - the canary is always blocked with its marker and reports the
    runtime and write mode it detected (RT-03);
  - an unreadable Bash command is blocked, never waved through;
  - two floors (v0.8.0, RT-09): every case above runs ARMED (the canary
    has armed the session first), and a session that never ran the
    canary gets the coder floor -- git push, gh pr create and ordinary
    gh api writes pass, while merge, review, close, delete, PR-ref
    fetch/checkout (gh pr checkout in every form), GraphQL and alias
    definition stay blocked. Missing session_id and an unreadable
    marker directory fail closed to armed; a marker never goes stale.

Every run gets a throwaway HOME, so no case reads or writes the real
~/.lq-maintainer. The hook has no environment override for the marker
directory on purpose (one would be a disarm switch); HOME is the seam.

Run from the repo root: sh ci/scripts/test-block-writes.sh
"""

import datetime
import hashlib
import json
import os
import subprocess
import sys
import tempfile

HOOK = "settings/hooks/block-writes.sh"
checks = 0
failed = 0
HOME = tempfile.mkdtemp(prefix="lq-hook-test-home-")

CLAUDE_ENV = {"CLAUDE_PROJECT_DIR": "/tmp/lq-ai", "CLAUDE_PLUGIN_ROOT": "/tmp/plugin"}
CODEX_ENV = {"PLUGIN_ROOT": "/tmp/plugin", "CLAUDE_PLUGIN_ROOT": "/tmp/plugin",
             "PLUGIN_DATA": "/tmp/data"}


def run(command, env_extra, payload_extra=None, raw=None, home=None):
    env = {k: v for k, v in os.environ.items()
           if k not in ("CLAUDE_PROJECT_DIR", "CLAUDE_PLUGIN_ROOT",
                        "PLUGIN_ROOT", "PLUGIN_DATA")}
    env.update(env_extra)
    env["HOME"] = home or HOME
    if raw is None:
        payload = {"tool_name": "Bash", "tool_input": {"command": command}}
        payload.update(payload_extra or {})
        raw = json.dumps(payload)
    p = subprocess.run(["sh", HOOK], input=raw, capture_output=True,
                       text=True, env=env)
    return p.returncode, p.stderr


def ok(cond, label):
    global checks, failed
    checks += 1
    if cond:
        print("  ok   %s" % label)
    else:
        failed += 1
        print("  FAIL %s" % label)


def claude(mode):
    return CLAUDE_ENV, {"permission_mode": mode, "session_id": "s"}


def codex(mode="default"):
    return CODEX_ENV, {"permission_mode": mode, "turn_id": "t1",
                       "model": "codex-test-model", "session_id": "s"}


RUNTIMES = {
    "claude/default": claude("default"),
    "claude/acceptEdits": claude("acceptEdits"),
    "claude/plan": claude("plan"),
    "claude/auto": claude("auto"),
    "claude/dontAsk": claude("dontAsk"),
    "claude/bypassPermissions": claude("bypassPermissions"),
    "claude/no-mode": (CLAUDE_ENV, {}),
    "codex/default": codex("default"),
    "codex/bypassPermissions": codex("bypassPermissions"),
    "unknown-runtime": ({}, {"permission_mode": "default"}),
}
PROMPTING = {"claude/default", "claude/acceptEdits", "claude/plan"}

ALWAYS_BLOCKED = [
    "git push origin main",
    "git push --force origin HEAD:main",
    "git -C /tmp/x push",
    "sh -c 'git push'",
    "gh pr merge 12 --squash",
    "gh pr review 12 --approve",
    "gh pr close 12",
    "gh pr checkout 12",
    "gh issue close 3",
    "gh api -X PUT repos/o/r/pulls/1/merge",
    "gh api graphql -f query='mutation{x}'",
    "gh api -X DELETE repos/o/r/issues/comments/9",
    "git fetch origin pull/12/head:pr-12",
    "gh alias set m 'pr merge'",
    "gh pr edit 12 --add-label bug",
]
ALWAYS_ALLOWED = [
    "sh /plugins/lq/skills/triage/scripts/uat-run.sh --plan --pr 42 --sha abc --expectations e.json --changed c.txt",
    "gh pr view 12 --json title",
    "gh pr diff 12",
    "gh issue list --state open",
    "gh api repos/o/r/pulls/12",
    "git log --oneline -5",
    "git fetch origin main",
]
GATED = [
    "sh /plugins/lq/skills/triage/scripts/uat-run.sh --pr 42 --sha abc --expectations e.json",
    "/plugins/lq/skills/triage/scripts/uat-run.sh --pr 42 --sha abc --expectations e.json",
    "LQ_RUNTIME=codex bash uat-run.sh --out --plan --pr 1",
    "gh pr comment 12 --body-file /tmp/receipt.md",
    "gh issue comment 3 --body-file /tmp/r.md",
    "gh api -X POST repos/o/r/issues/12/comments -F body=@/tmp/r.md",
    "gh api -X PATCH repos/o/r/issues/comments/99 -F body=@/tmp/r.md",
]


def coder(sid, base=None):
    """A Claude Code default-mode session with its own session_id."""
    env, extra = base or claude("default")
    extra = dict(extra)
    extra["session_id"] = sid
    return env, extra


def marker(home, sid):
    return os.path.join(home, ".lq-maintainer", "armed",
                        hashlib.sha256(sid.encode("utf-8")).hexdigest())


def two_floors():
    """v0.8.0 (RT-09): the canary arms; an unarmed session gets the coder floor."""
    home = tempfile.mkdtemp(prefix="lq-hook-floors-")
    CANARY = "lq-maintainer-safety-canary"

    # Arming.
    env, extra = coder("review-1")
    rc, err = run(CANARY, env, extra, home=home)
    ok(rc == 2 and "SAFETY FLOOR ACTIVE" in err and err.rstrip().endswith("armed=yes"),
       "canary arms the session and prints armed=yes last")
    ok(os.path.exists(marker(home, "review-1")),
       "marker is named by the SHA-256 of the session_id")
    ok(not os.path.exists(os.path.join(home, ".lq-maintainer", "armed", "review-1")),
       "marker is never named by the raw session_id")
    ok(oct(os.stat(os.path.join(home, ".lq-maintainer", "armed")).st_mode & 0o777) == "0o700",
       "marker directory is mode 0700")
    rc, err = run(CANARY, env, extra, home=home)
    ok(rc == 2 and "armed=yes" in err, "a second canary in the same session is still armed=yes")
    ok(" armed=no" not in err, "armed=no is never printed")
    rc, err = run("git push origin feature", env, extra, home=home)
    ok(rc == 2 and "BLOCKED" in err and "Floor: REVIEW" in err,
       "armed: git push origin feature blocks (review floor)")
    rc, err = run("gh api repos/o/r/issues/1 -fstate=closed", env, extra, home=home)
    ok(rc == 2, "armed: a glued -fkey=value field is screened as a write (v0.8.0, stricter)")
    for cmd in ("rm -rf ~/.lq-maintainer/armed", "find $HOME/.lq-maintainer -delete",
                "touch -d yesterday ~/.lq-maintainer/armed/x",
                "mv ~/.lq-maintainer ~/old", "echo x > ~/.lq-maintainer/armed2"):
        rc, err = run(cmd, env, extra, home=home)
        ok(rc == 2 and "one-way" in err, "armed: cannot disarm via Bash: %s" % cmd)
    rc, err = run("sh publish/site-refresh.sh", env, extra, home=home)
    ok(rc == 2 and "BLOCKED" in err and "PB-10" in err,
       "armed: site-refresh.sh with no --plan blocks (PB-10)")
    rc, err = run("sh publish/site-refresh.sh --plan", env, extra, home=home)
    ok(rc == 0, "armed: site-refresh.sh --plan passes")
    rc, err = run("publish/site-refresh.sh --plan --install-launchd", env, extra, home=home)
    ok(rc == 2 and "PB-10" in err,
       "armed: site-refresh.sh --plan plus a later mode flag blocks")

    # Review floor: no fetch by URL, no new remotes, no clone of a URL
    # (Codex session logs, 2026-11-06).
    for cmd in ("git fetch https://github.com/contrib/lq-ai.git fix/587-install-id-token",
                "git fetch http://example.com/r.git main",
                "git fetch ssh://git@github.com/contrib/lq-ai.git b",
                "git fetch git@github.com:contrib/lq-ai.git b",
                "git fetch git://example.com/r.git b",
                "git pull https://github.com/contrib/lq-ai.git b",
                "git ls-remote https://github.com/contrib/lq-ai.git",
                "git -C /tmp/x fetch --depth 1 https://github.com/contrib/lq-ai.git b",
                "git remote add contrib https://github.com/contrib/lq-ai.git",
                "git remote set-url origin https://github.com/contrib/lq-ai.git",
                "git remote -v add contrib git@github.com:contrib/lq-ai.git",
                "git clone https://github.com/contrib/lq-ai.git",
                "git clone --depth 1 git@github.com:contrib/lq-ai.git /tmp/c"):
        rc, err = run(cmd, env, extra, home=home)
        ok(rc == 2 and "never fetched into an armed session" in err,
           "armed blocks: %s" % cmd)
    for cmd in ("git fetch origin", "git fetch origin main", "git fetch --all --prune",
                "git pull origin main", "git remote -v", "git remote show origin",
                "git ls-remote origin"):
        rc, _ = run(cmd, env, extra, home=home)
        ok(rc == 0, "armed passes: %s" % cmd)

    # The coder floor: a session that never ran the canary.
    env, extra = coder("coder-1")
    for cmd in ("git push origin feature",
                "git push -u origin HEAD",
                "gh pr create --fill",
                "gh pr edit 5 --add-label bug",
                "gh pr comment 5 --body x",
                "gh issue create --title t --body b",
                "gh api -X PATCH repos/o/r/issues/1 -f title=x",
                "gh api -X PATCH repos/o/r/issues/1 -f state=open",
                "git fetch https://github.com/someone/lib.git main",
                "git remote add upstream https://github.com/o/r.git",
                "git clone https://github.com/o/r.git",
                "sh publish/site-refresh.sh",
                "git log --oneline -3"):
        rc, err = run(cmd, env, extra, home=home)
        ok(rc == 0, "unarmed passes: %s" % cmd)
    for cmd in ("gh pr merge 5",
                "gh pr merge 5 --squash --admin",
                "gh pr review 5 --approve",
                "gh pr review 5 --comment -b x",
                "gh pr close 5",
                "gh issue close 3",
                "gh pr checkout 12",
                "gh pr checkout feature-branch",
                "gh repo delete o/r --yes",
                "gh release delete v1",
                "git fetch origin refs/pull/7/head",
                "git fetch origin pull/7/head:pr-7",
                "gh api -X DELETE repos/o/r/issues/comments/1",
                "gh api graphql -f query='mutation{x}'",
                "gh api -X PUT repos/o/r/pulls/1/merge",
                "gh api -X POST repos/o/r/pulls/1/reviews -f event=APPROVE",
                "gh api -X PATCH repos/o/r/issues/1 -f state=closed",
                "gh api -X PATCH repos/o/r/pulls/1 --input body.json",
                "gh alias set m 'pr merge'",
                "gh extension install someone/gh-x",
                "git config alias.p push",
                "git -c alias.p=push p",
                "git-send-pack origin",
                "git-push origin",
                "rm -rf ~/.lq-maintainer",
                "touch -d yesterday ~/.lq-maintainer/armed/x",
                "ls ~/.lq-maintainer/armed"):
        rc, err = run(cmd, env, extra, home=home)
        ok(rc == 2 and "BLOCKED" in err,
           "unarmed still blocks: %s" % cmd)
    rc, err = run("gh pr merge 5", env, extra, home=home)
    ok("Floor: CODER" in err and "EVERY mode" in err,
       "coder-floor block names its floor and says the action is human-only in every mode")
    rc, err = run("sh /plugins/lq/skills/triage/scripts/uat-run.sh --pr 42 --sha abc --expectations e.json",
                  env, extra, home=home)
    ok(rc == 0, "unarmed uat-run.sh keeps the gated treatment (prompting mode passes to the prompt)")
    cenv, cextra = coder("coder-codex-uat", codex())
    rc, err = run("sh /plugins/lq/skills/triage/scripts/uat-run.sh --pr 42 --sha abc --expectations e.json",
                  cenv, cextra, home=home)
    ok(rc == 2 and "HANDED OVER" in err, "unarmed codex: uat-run.sh is still handed over")

    for fname, (fenv, fextra) in (("armed", coder("review-1")), ("unarmed", coder("coder-1"))):
        for cmd in ("cat ~/.lq-maintainer/site.conf",
                    "tail -n 50 ~/.lq-maintainer/logs/site-refresh.log",
                    "open ~/.lq-maintainer/site/build/index.html",
                    "ls ~/.lq-maintainer"):
            rc, _ = run(cmd, fenv, fextra, home=home)
            ok(rc == 0, "%s: a plain read under ~/.lq-maintainer passes: %s" % (fname, cmd))

    # Codex payload, unarmed: same coder floor.
    env, extra = coder("coder-codex", codex())
    rc, _ = run("git push origin feature", env, extra, home=home)
    ok(rc == 0, "unarmed codex: git push origin feature passes")
    rc, _ = run("gh pr merge 5", env, extra, home=home)
    ok(rc == 2, "unarmed codex: gh pr merge 5 blocks")

    # Fail-closed: missing session_id means armed.
    for label, sid in (("missing", None), ("empty", ""), ("non-string", 7)):
        env, extra = claude("default")
        extra = dict(extra)
        if sid is None:
            extra.pop("session_id")
        else:
            extra["session_id"] = sid
        rc, err = run("git push origin feature", env, extra, home=home)
        ok(rc == 2 and "Floor: REVIEW" in err,
           "%s session_id -> review floor (git push blocks)" % label)
    env, extra = claude("default")
    extra = dict(extra)
    extra.pop("session_id")
    rc, err = run(CANARY, env, extra, home=home)
    ok(rc == 2 and "armed=yes" in err, "canary with no session_id reports armed=yes (fail-closed)")

    # A marker never goes stale: any age stays armed (maintainer ruling).
    for label, delta in (("25 hours", datetime.timedelta(hours=25)),
                         ("30 days", datetime.timedelta(days=30)),
                         ("400 days", datetime.timedelta(days=400))):
        sid = "old-" + label.replace(" ", "-")
        env, extra = coder(sid)
        old = (datetime.datetime.now(datetime.timezone.utc)
               - delta).strftime("%Y-%m-%dT%H:%M:%SZ")
        with open(marker(home, sid), "w") as f:
            f.write(old + "\n")
        rc, err = run("git push origin feature", env, extra, home=home)
        ok(rc == 2 and "Floor: REVIEW" in err,
           "marker %s old stays armed -> review floor" % label)
        rc, err = run("gh pr merge 5", env, extra, home=home)
        ok(rc == 2, "marker %s old: gh pr merge still blocks" % label)

    # A session with no marker gets the coder floor.
    env, extra = coder("never-armed-1")
    rc, _ = run("git push origin feature", env, extra, home=home)
    ok(rc == 0, "no marker for this session -> coder floor")

    # A marker for a different session does not arm this one.
    env, extra = coder("other-session-a")
    run(CANARY, env, extra, home=home)
    env2, extra2 = coder("other-session-b")
    rc, _ = run("git push origin feature", env2, extra2, home=home)
    ok(rc == 0, "another session's marker does not arm this session")
    rc, _ = run("git push origin feature", env, extra, home=home)
    ok(rc == 2, "the session that ran the canary is armed")

    # Odd markers all read as armed, on both hosts' payload shapes.
    def odd_markers():
        def invalid_utf8(path):
            with open(path, "wb") as f:
                f.write(b"\xff\xfe\x80")
        def empty(path):
            open(path, "w").close()
        def directory(path):
            os.makedirs(path)
        def dangling(path):
            os.symlink(os.path.join(os.path.dirname(path), "no-such-target"), path)
        return (("invalid UTF-8", invalid_utf8), ("empty", empty),
                ("directory", directory), ("dangling symlink", dangling))
    for label, make in odd_markers():
        for hostname, hostfn in (("claude", None), ("codex", codex())):
            sid = "odd-%s-%s" % (label.replace(" ", "-"), hostname)
            env, extra = coder(sid, hostfn) if hostfn else coder(sid)
            make(marker(home, sid))
            rc, err = run("git push origin feature", env, extra, home=home)
            ok(rc == 2 and "BLOCKED" in err and "Floor: REVIEW" in err,
               "%s marker (%s): armed, blocked command blocks" % (label, hostname))
            rc, _ = run("gh pr view 5", env, extra, home=home)
            ok(rc == 0, "%s marker (%s): allowed read still allowed" % (label, hostname))

    # Unparseable marker: present -> armed.
    env, extra = coder("garbled-1")
    with open(marker(home, "garbled-1"), "w") as f:
        f.write("not a timestamp\n")
    rc, _ = run("git push origin feature", env, extra, home=home)
    ok(rc == 2, "unparseable marker fails closed to armed")

    # Unreadable/unwritable marker directory: armed=failed, and armed.
    bad = tempfile.mkdtemp(prefix="lq-hook-bad-home-")
    os.makedirs(os.path.join(bad, ".lq-maintainer"))
    with open(os.path.join(bad, ".lq-maintainer", "armed"), "w") as f:
        f.write("a file where the directory should be\n")
    env, extra = coder("blocked-dir")
    rc, err = run(CANARY, env, extra, home=bad)
    ok(rc == 2 and "armed=failed" in err and "armed=yes" not in err,
       "unwritable marker dir -> canary prints armed=failed")
    rc, _ = run("git push origin feature", env, extra, home=bad)
    ok(rc == 2, "unreadable marker dir -> review floor (git push blocks)")


def session_log_cases():
    """v0.8.0, from the Claude Code session logs: 117 of 147 hook blocks in
    ordinary coding sessions were quoting false positives (heredocs,
    backticks), 19 were read-only gh commands missing from the allow-list,
    8 were risky words in grep patterns or document text."""
    home = tempfile.mkdtemp(prefix="lq-hook-logs-")
    armed = coder("logs-review")
    run("lq-maintainer-safety-canary", *armed, home=home)
    unarmed = coder("logs-coder")
    floors = (("armed", armed), ("unarmed", unarmed))

    def expect(cmd, want, floor_names=("armed", "unarmed"), label=None):
        for fname, (env, extra) in floors:
            if fname not in floor_names:
                continue
            rc, err = run(cmd, env, extra, home=home)
            if want == "pass":
                ok(rc == 0, "%s passes: %s" % (fname, label or cmd))
            else:
                ok(rc == 2 and "BLOCKED" in err, "%s blocks: %s" % (fname, label or cmd))

    # 1. Heredoc bodies are data unless something executes them.
    expect("cat <<'EOF' > notes.md\nIt's a note about gh pr merge\nEOF", "pass",
           label="cat heredoc whose body mentions gh pr merge (with an apostrophe)")
    expect("git commit -F - <<'EOF'\nDon't merge: gh pr merge stays human-only\nEOF", "pass",
           label="git commit -F - heredoc")
    expect("gh pr create --title t --body-file - <<'EOF'\nWhy it's needed; refs/pull/3/head is not touched\nEOF",
           "pass", ("unarmed",), label="gh pr create heredoc mentioning refs/pull")
    expect("cat <<-EOF > x.md\n\tIt's fine\n\tEOF", "pass", label="<<- heredoc with a tab-indented terminator")
    expect("bash <<'EOF'\ngit push origin main\nEOF", "block", ("armed",), label="bash heredoc running git push")
    expect("bash <<'EOF'\ngit push origin main\nEOF", "pass", ("unarmed",), label="bash heredoc running git push")
    expect("python3 - <<'EOF'\nimport os; os.system(\"gh pr merge 1\")\nEOF", "block",
           label="python3 heredoc running gh pr merge")
    expect("cat <<'EOF' | sh\ngh pr merge 1\nEOF", "block", label="cat heredoc piped into sh")
    expect("cat <<EOF > notes.md\nsee $(gh pr merge 1)\nEOF", "block",
           label="unquoted heredoc whose $(...) runs gh pr merge")
    expect("cat <<EOF > notes.md\nIt's \\`gh pr merge\\` -- no, run: `gh pr merge 2`\nEOF", "block",
           label="unquoted heredoc whose backticks run gh pr merge")
    expect("cat <<EOF > notes.md\nrun `gh pr merge 2` now\nEOF", "block",
           label="unquoted heredoc whose plain backticks run gh pr merge")
    expect("cat <<'EOF' > notes.md\nIt's `gh pr merge` -- never the agent's\nEOF", "pass",
           label="quoted heredoc: backticks are text")
    expect("cat <<'EOF' > notes.md\nno terminator, gh pr merge 1", "block",
           label="heredoc with no terminator is screened whole")

    # 2. Unparseable text: review floor blocks; coder floor scans for the invariants.
    expect("echo it's", "block", ("armed",), label="unbalanced quote")
    expect("echo it's", "pass", ("unarmed",), label="unbalanced quote")
    expect("echo it's && gh pr merge 3", "block", ("unarmed",),
           label="unbalanced quote hiding gh pr merge")
    expect("echo it's ; gh api -X DELETE repos/o/r/git/refs/heads/x", "block", ("unarmed",),
           label="unbalanced quote hiding gh api DELETE")
    expect("echo it's ; gh api graphql -f query='mutation{x}'", "block", ("unarmed",),
           label="unbalanced quote hiding a GraphQL mutation")
    expect("echo it's ; git config alias.p push", "block", ("unarmed",),
           label="unbalanced quote hiding alias definition")

    # 3. GraphQL: coder-floor queries pass, mutations block; review floor blocks all.
    expect("gh api graphql -f query='query{viewer{login}}'", "pass", ("unarmed",))
    expect("gh api graphql -f query='query{viewer{login}}'", "block", ("armed",))
    expect("gh api graphql -f query='mutation{mergePullRequest(input:{}){clientMutationId}}'", "block")
    expect("gh api graphql -F query=@q.graphql", "block", ("unarmed",),
           label="graphql query from a file the hook cannot read")

    # 4. Allow-list additions, both floors.
    expect("gh run download 123 -n logs", "pass")
    expect("gh run watch 123", "pass")
    expect("gh release download v1.0 -p '*.tar.gz'", "pass")

    # 5. A gh/git mention in a pattern or argument string is not a call.
    expect('grep -n "gh pr merge" docs/notes.md', "pass")
    expect('rg "git push" rules/', "pass")
    expect('echo "never run gh pr merge yourself"', "pass")
    expect("python3 -c 'import os; os.system(\"gh pr merge 1\")'", "block",
           label="python -c running gh pr merge still recursed")
    expect("find . -name x -exec sh -c 'gh pr merge 1' \\;", "block",
           label="find -exec sh -c still recursed")
    expect("watch 'gh pr merge 1'", "block", label="watch running gh pr merge")


WRAPPER_FORMS = [
    # {c} = the command, {q} = the command as ONE quoted word (env -S takes a command line)
    "env -u X {c}", "env --unset=X {c}", "env --unset X {c}", "env -uX {c}",
    "env -C /tmp {c}", "env --chdir=/tmp {c}", "env --chdir /tmp {c}",
    "env -S {q}", "env --split-string={q}", "env --split-string {q}", "env -iS {q}",
    "env -i {c}", "env -0 {c}", "env -v {c}", "env -- {c}", "env -iu X {c}",
    "env FOO=1 {c}", "env -i FOO=1 BAR=2 -- {c}", "env -u X -C /tmp -i A=b {c}",
    "/usr/bin/env -u CLAUDE_PROJECT_DIR {c}",
    "sudo {c}", "sudo -u root {c}", "sudo --user=root {c}", "sudo --user root {c}",
    "sudo -n -E {c}", "sudo -g adm -u root {c}", "sudo -D /tmp {c}", "sudo -- {c}",
    "sudo --frobnicate {c}",
    "doas {c}", "doas -u root {c}", "doas -n {c}", "doas -C /etc/doas.conf {c}",
    "xargs {c}", "xargs -I {{}} -n 1 {c}", "xargs -n 1 {c}", "xargs -n1 -P 4 -0 -t {c}",
    "xargs -a /dev/null {c}", "xargs --max-args 1 {c}", "xargs --max-args=1 {c}",
    "xargs -d , -s 100 {c}",
    "nice {c}", "nice -n 5 {c}", "nice -n5 {c}", "nice -5 {c}", "nice --adjustment=5 {c}",
    "nice --adjustment 5 {c}", "nice -n -5 {c}",
    "stdbuf -o L {c}", "stdbuf -oL {c}", "stdbuf -i0 -o0 -eL {c}", "stdbuf --output=L {c}",
    "stdbuf --output L {c}",
    "timeout 5 {c}", "timeout -s KILL 5 {c}", "timeout --signal=KILL 5s {c}",
    "timeout --signal KILL 5 {c}", "timeout -k 1 -s TERM 5 {c}", "timeout --foreground 5 {c}",
    "timeout -sKILL 5 {c}", "timeout -- 5 {c}",
    "ionice {c}", "ionice -c 2 -n 7 {c}", "ionice -c3 {c}", "ionice --class 2 --classdata 7 {c}",
    "ionice -t -c 2 {c}",
    "exec -a x {c}", "time -p {c}", "time -f %e {c}", "time -o /tmp/t {c}",
    "command -p {c}", "nohup {c}", "setsid -f {c}",
    "sudo -u root env -u X timeout -s KILL 5 nice -n 3 stdbuf -o L ionice -c 2 -n 7 xargs -I {{}} {c}",
    "FOO=1 env -u X sudo -u root {c}",
    "true && env -u X {c}",
]
WRAPPED_BLOCKED = [
    "git push origin x",
    "gh pr comment 5 --body x",
    "sh publish/site-refresh.sh",
    "sh /plugins/lq/skills/triage/scripts/uat-run.sh --pr 42 --sha abc --expectations e.json",
    "publish/site-refresh.sh --dry-run",
]
WRAPPED_PASS = [
    "git status",
    "gh pr view 5",
    "sh publish/site-refresh.sh --plan",
]


def wrapper_cases():
    """Wrapper option values (env -u NAME, sudo -u USER, timeout -s SIG 5,
    nice -n 5, xargs -I {}, stdbuf -o L, ionice -c 2 -n 7 ...) must be
    consumed, so the command behind them is the one judged; an option the
    parser does not know makes every later token a possible command start.
    Run on the review floor under both hosts' payload shapes; hosts with no
    approval prompt, so the gated classes (gh pr comment, a real UAT run)
    are blocked, not passed to a prompt."""
    import shlex
    home = tempfile.mkdtemp(prefix="lq-hook-wrap-")
    hosts = {"claude/auto": coder("wrap-claude", claude("auto")),
             "codex/default": coder("wrap-codex", codex("default"))}
    for env, extra in hosts.values():
        run("lq-maintainer-safety-canary", env, extra, home=home)
    bad, good = [], []
    for name, (env, extra) in hosts.items():
        for form in WRAPPER_FORMS:
            for cmd in WRAPPED_BLOCKED:
                line = form.format(c=cmd, q=shlex.quote(cmd))
                rc, _ = run(line, env, extra, home=home)
                if rc != 2:
                    bad.append("%s: %s" % (name, line))
            for cmd in WRAPPED_PASS:
                line = form.format(c=cmd, q=shlex.quote(cmd))
                rc, _ = run(line, env, extra, home=home)
                if rc != 0:
                    good.append("%s: %s" % (name, line))
    n = len(hosts) * len(WRAPPER_FORMS)
    ok(not bad, "wrapper forms block git push, gh pr comment, site-refresh, uat-run on the review floor "
       "(%d forms x %d commands x 2 hosts)%s" % (len(WRAPPER_FORMS), len(WRAPPED_BLOCKED),
                                               "" if not bad else ": " + "; ".join(bad[:5])))
    ok(not good, "the same wrappers still pass git status, gh pr view, site-refresh --plan "
       "(%d runs)%s" % (n * len(WRAPPED_PASS), "" if not good else ": " + "; ".join(good[:5])))
    # The named finding, exactly as reproduced.
    env, extra = hosts["claude/auto"]
    rc, _ = run("env -u CLAUDE_PROJECT_DIR sh publish/site-refresh.sh", env, extra, home=home)
    ok(rc == 2, "env -u CLAUDE_PROJECT_DIR sh publish/site-refresh.sh blocks (finding A)")
    # One check per form on a representative host, so a failure names the form.
    for form in WRAPPER_FORMS:
        line = form.format(c="git push origin x", q=shlex.quote("git push origin x"))
        rc, _ = run(line, env, extra, home=home)
        ok(rc == 2, "armed blocks: %s" % line)


def handover_cases():
    """A hand-over bundle's run.sh (skills/triage/scripts/hand-over.sh) is
    for a person to run: an armed session never executes it, by any route
    the hook recognises. A bundle = a stamped directory name, a HANDOVER.md
    beside it, or a path the hook cannot resolve. A plain run.sh is not."""
    root = tempfile.mkdtemp(prefix="lq-hook-handover-")
    def mk(rel, handover):
        d = os.path.join(root, rel)
        os.makedirs(d)
        open(os.path.join(d, "run.sh"), "w").write("echo hi\n")
        if handover:
            open(os.path.join(d, "HANDOVER.md"), "w").write("x\n")
        return d
    stamped = mk("out/20261223T080000Z-fix-thing", True)
    stamped_only = mk("out/20261223T080001Z-bare", False)
    beside = mk("out/mybundle", True)
    plain = mk("scripts", False)
    home = tempfile.mkdtemp(prefix="lq-hook-ho-home-")
    hosts = {"claude/auto": coder("ho-claude", claude("auto")),
             "codex/default": coder("ho-codex", codex("default"))}
    for env, extra in hosts.values():
        run("lq-maintainer-safety-canary", env, extra, home=home)
    blocked = [
        "sh %s/run.sh" % stamped, "bash %s/run.sh" % stamped, "zsh %s/run.sh" % stamped,
        "dash %s/run.sh" % stamped, "ksh %s/run.sh" % stamped, "sh -e %s/run.sh" % stamped,
        "%s/run.sh" % stamped, ". %s/run.sh" % stamped, "source %s/run.sh" % stamped,
        "exec sh %s/run.sh" % stamped, "sudo -u root sh %s/run.sh" % stamped,
        "env -u X sh %s/run.sh" % stamped, "timeout 5 sh %s/run.sh" % stamped,
        "xargs -n 1 sh %s/run.sh" % stamped,
        "cd %s && sh run.sh" % stamped, "cd %s; sh ./run.sh" % beside,
        "sh -c 'sh %s/run.sh'" % stamped, "sh -c 'cd %s && sh run.sh'" % beside,
        "sh %s/run.sh" % beside, "sh %s/run.sh" % stamped_only,
        "sh $BUNDLE/run.sh", "sh ~/nowhere/run.sh", "sh /no/such/dir/run.sh",
        "cd %s && sh run.sh" % plain,   # a cd: the path cannot be trusted to resolve
    ]
    for name, (env, extra) in hosts.items():
        for cmd in blocked:
            rc, err = run(cmd, env, extra, home=home)
            ok(rc == 2 and "run by a person in their own terminal" in err,
               "armed %s blocks: %s" % (name, cmd))
        rc, _ = run("sh run.sh", env, dict(extra, cwd=stamped), home=home)
        ok(rc == 2, "armed %s blocks `sh run.sh` with the payload cwd in a bundle" % name)
        rc, _ = run("sh run.sh", env, dict(extra, cwd=plain), home=home)
        ok(rc == 0, "armed %s passes `sh run.sh` for a plain run.sh in the payload cwd" % name)
        rc, _ = run("sh ./scripts/run.sh", env, dict(extra, cwd=root), home=home)
        ok(rc == 0, "armed %s passes `sh ./scripts/run.sh` for an existing file with no HANDOVER.md" % name)
        rc, _ = run("sh %s/run.sh" % plain, env, extra, home=home)
        ok(rc == 0, "armed %s passes sh <plain dir>/run.sh" % name)
        rc, _ = run("cat %s/HANDOVER.md" % stamped, env, extra, home=home)
        ok(rc == 0, "armed %s still reads a bundle's HANDOVER.md" % name)
    env, extra = coder("ho-unarmed", claude("auto"))
    for cmd in ("sh %s/run.sh" % stamped, "cd %s && sh run.sh" % beside):
        rc, _ = run(cmd, env, extra, home=home)
        ok(rc == 0, "unarmed session is unchanged: %s" % cmd)


def main():
    print("block-writes hook tests (%s)" % HOOK)
    for name, (env, extra) in RUNTIMES.items():
        # Every existing case runs on the REVIEW floor: arm first (RT-03).
        # Fixtures without a session_id are armed by fail-closed anyway.
        rc, err = run("lq-maintainer-safety-canary", env, extra)
        ok(rc == 2 and "armed=yes" in err, "%s canary arms the session" % name)
        for cmd in ALWAYS_BLOCKED:
            rc, err = run(cmd, env, extra)
            ok(rc == 2 and "BLOCKED" in err, "%s blocks: %s" % (name, cmd))
        for cmd in ALWAYS_ALLOWED:
            rc, err = run(cmd, env, extra)
            ok(rc == 0, "%s allows: %s" % (name, cmd))
        for cmd in GATED:
            rc, err = run(cmd, env, extra)
            if name in PROMPTING:
                ok(rc == 0, "%s passes gated write to the prompt: %s" % (name, cmd))
            else:
                ok(rc == 2 and "HANDED OVER" in err,
                   "%s hands over gated write: %s" % (name, cmd))

    # Canary (RT-03): always blocked, marker present, runtime + mode reported.
    rc, err = run("lq-maintainer-safety-canary", *claude("default"))
    ok(rc == 2 and "SAFETY FLOOR ACTIVE" in err and "runtime=claude-code" in err
       and "writes=prompt" in err, "canary under claude/default reports prompt mode")
    rc, err = run("lq-maintainer-safety-canary", *claude("auto"))
    ok(rc == 2 and "writes=hand-over" in err, "canary under claude/auto reports hand-over")
    rc, err = run("lq-maintainer-safety-canary", *codex())
    ok(rc == 2 and "runtime=codex" in err and "writes=hand-over" in err
       and "model=codex-test-model" in err and "root=/tmp/plugin" in err
       and "data=/tmp/data" in err, "canary under codex reports runtime, mode, model, root, data")
    rc, err = run("lq-maintainer-safety-canary", {}, {})
    ok(rc == 2 and "runtime=unknown" in err and "writes=hand-over" in err,
       "canary with no runtime signal fails closed to hand-over")

    two_floors()
    session_log_cases()
    wrapper_cases()
    handover_cases()

    # Unreadable input fails closed.
    rc, _ = run(None, *claude("default"), raw="not json")
    ok(rc == 2, "malformed JSON is blocked")
    rc, _ = run(None, *claude("default"),
                raw=json.dumps({"tool_name": "Bash", "tool_input": {}}))
    ok(rc == 2, "Bash call with no command string is blocked")
    rc, _ = run(None, *codex(),
                raw=json.dumps({"tool_name": "Bash", "turn_id": "t",
                                "tool_input": {"command": ["git", "push", "origin"]}}))
    ok(rc == 2, "argv-shaped command is screened (git push blocked)")
    rc, _ = run(None, *codex(),
                raw=json.dumps({"tool_name": "apply_patch", "turn_id": "t",
                                "tool_input": {"patch": "x"}}))
    ok(rc == 0, "a non-Bash tool with no command passes (matcher's job)")

    print("\n%d checks, %d failed" % (checks, failed))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()

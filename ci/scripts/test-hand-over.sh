#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-hand-over: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for skills/triage/scripts/hand-over.sh (rules/handover.md HO-01..).

Deterministic and offline. Throwaway git repositories are built in a temp
directory at test time; their remotes are made-up GitHub URLs that are
never contacted. Two kinds of stub sit first on PATH:

  * a `git` that logs every call as JSON and then runs the real git, and
    a `gh` that logs and does nothing -- used while hand-over.sh runs, to
    PROVE it never invokes `gh` and never invokes a git write verb;
  * a `git` and a `gh` that only log -- used while run.sh runs (run.sh is
    run only here, against stubs), to prove it issues exactly the commands
    HANDOVER.md lists, in order, with hostile strings intact.

Run from the repo root: sh ci/scripts/test-hand-over.sh
"""

import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

SCRIPT = os.path.abspath("skills/triage/scripts/hand-over.sh")
FIX = os.path.abspath("ci/fixtures/hand-over")
REAL_GIT = shutil.which("git")
checks = 0
failed = 0

READ_VERBS = {"rev-parse", "rev-list", "show-ref", "merge-base", "cat-file", "log",
              "diff", "format-patch", "remote", "show", "config"}  # config only with --list (checked)
WRITE_VERBS = {"push", "commit", "fetch", "clone", "checkout", "switch", "branch", "worktree",
               "apply", "add", "update-ref", "tag", "merge", "reset", "pull"}
# verbs of the check functions inside run.sh; they are not among the listed commands
CHECK_VERBS = {"fetch", "merge-base", "rev-parse", "diff", "cat-file"}
RUN_FLAG_TEXT = ("-c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.sshCommand=ssh "
                 "-c http.sslVerify=true -c http.proxy= -c protocol.ext.allow=never")


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


# ---------------------------------------------------------------- stubs


def make_stubs(root):
    """real/ : log then run real git, log gh.   only/ : log only."""
    stubs = {}
    for mode in ("real", "only"):
        d = os.path.join(root, "stubs-" + mode)
        os.makedirs(d)
        log = os.path.join(root, "calls-%s.jsonl" % mode)
        open(log, "w").close()
        for tool in ("git", "gh"):
            if mode == "real" and tool == "git":
                exec_real = "os.execv(%r, [%r] + sys.argv[1:])" % (REAL_GIT, REAL_GIT)
            elif tool == "git":
                exec_real = (
                    "a = sys.argv[1:]\n"
                    "if 'get-url' in a: print(os.environ.get('STUB_PUSH_URL', ''))\n"
                    "elif '--is-ancestor' in a: sys.exit(int(os.environ.get('STUB_ANCESTOR_RC', '0')))\n"
                    "elif 'cat-file' in a: sys.exit(int(os.environ.get('STUB_EXISTS_RC', '1')))\n"
                    "elif 'merge-base' in a or 'rev-parse' in a: print('a' * 40)\n"
                    "elif 'diff' in a: print(os.environ.get('STUB_DIFF', '').replace('|', chr(10)))\n"
                    "sys.exit(0)")
            else:
                exec_real = "sys.exit(0)"
            with open(os.path.join(d, tool), "w") as f:
                f.write("#!/usr/bin/env python3\nimport json, os, sys\n"
                        "open(%r, 'a').write(json.dumps([%r] + sys.argv[1:]) + '\\n')\n%s\n"
                        % (log, tool, exec_real))
            os.chmod(os.path.join(d, tool), 0o755)
        stubs[mode] = (d, log)
    return stubs


def read_log(path):
    with open(path) as f:
        return [json.loads(l) for l in f if l.strip()]


def reset_log(path):
    open(path, "w").close()


def git_verb(argv):
    """Verb of a logged git call, past `-C dir` and `-c k=v`."""
    a = argv[1:]
    i = 0
    while i < len(a):
        if a[i] in ("-C", "-c"):
            i += 2
        elif a[i].startswith("-"):
            i += 1
        else:
            return a[i], a[i + 1:]
    return None, []


# ---------------------------------------------------------------- helpers

ENV_GIT = dict(os.environ, GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="t@example.invalid",
               GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="t@example.invalid",
               GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null")


def g(cwd, *args):
    return subprocess.run([REAL_GIT, "-c", "commit.gpgsign=false"] + list(args), cwd=cwd, env=ENV_GIT,
                          capture_output=True, text=True, check=True).stdout.strip()


def make_clone(root, name="clone", url="https://github.com/example-org/example-repo.git"):
    c = os.path.join(root, name)
    os.makedirs(c)
    g(c, "init", "-q", "-b", "main")
    shutil.copy(os.path.join(FIX, "drafts", "existing-base.md"), os.path.join(c, "existing.md"))
    open(os.path.join(c, "README.md"), "w").write("base\n")
    g(c, "add", ".")
    g(c, "commit", "-q", "-m", "base")
    g(c, "remote", "add", "origin", url)
    g(c, "update-ref", "refs/remotes/origin/main", "HEAD")
    g(c, "checkout", "-q", "-b", "fix-example")
    open(os.path.join(c, "fix.txt"), "w").write("the fix\n")
    g(c, "add", ".")
    g(c, "commit", "-q", "-m", "fix: the example fix")
    g(c, "checkout", "-q", "main")
    return c


def state_of(c):
    return (g(c, "for-each-ref"), g(c, "status", "--porcelain"), g(c, "remote", "-v"),
            g(c, "config", "--local", "--list"))


def run_ho(stubs_dir, *args, env=None):
    e = dict(ENV_GIT, HANDOVER_NOW="20261223T080000Z")
    e["PATH"] = stubs_dir + os.pathsep + os.environ["PATH"]
    if env:
        e.update(env)
    p = subprocess.run(["sh", SCRIPT] + list(args), capture_output=True, text=True, env=e)
    return p


def bundle_of(p):
    for l in p.stdout.splitlines():
        if l.startswith("hand-over: prepared "):
            return l[len("hand-over: prepared "):]
    return None


def statements(text):
    """Shell statements of a file, joining lines until quotes balance."""
    out, acc = [], ""
    for line in text.split("\n"):
        acc = acc + ("\n" if acc else "") + line
        try:
            shlex.split(acc)
        except ValueError:
            continue
        out.append(acc)
        acc = ""
    return out


def handover_commands(bundle):
    md = open(os.path.join(bundle, "HANDOVER.md")).read()
    m = re.search(r"## Commands, in order\n.*?\n(`{3,})sh\n(.*?)\n\1\n", md, re.S)
    if not m:
        return None
    return [s for s in statements(m.group(2)) if s.strip()]


def runsh_commands(bundle):
    text = open(os.path.join(bundle, "run.sh")).read()
    return [s for s in statements(text) if re.match(r"(git|gh) ", s)]


def tree_files(d):
    out = []
    for r, _, fs in os.walk(d):
        for f in fs:
            out.append(os.path.relpath(os.path.join(r, f), d))
    return sorted(out)


PUSH_URL = "https://github.com/example-org/example-repo.git"


def unflag(argv):
    """argv without the `-c key=value` pairs run.sh puts after `git`."""
    out, i = [], 0
    while i < len(argv):
        if argv[i] == "-c" and i + 1 < len(argv) and out[:1] == ["git"]:
            i += 2
        else:
            out.append(argv[i])
            i += 1
    return out


def cmd_argv(c):
    return unflag(shlex.split(c))


LAST_ALL = []


def run_runsh(stubs, bundle, push_url=PUSH_URL, env=None):
    """run.sh against logging stubs. Returns the calls that are the listed
    commands; every call (checks included) is left in LAST_ALL."""
    global LAST_ALL
    d, log = stubs["only"]
    reset_log(log)
    e = dict(os.environ, PATH=d + os.pathsep + os.environ["PATH"], STUB_PUSH_URL=push_url)
    if env:
        e.update(env)
    p = subprocess.run(["sh", os.path.join(bundle, "run.sh")], capture_output=True, text=True, env=e)
    LAST_ALL = read_log(log)
    return p, [c for c in LAST_ALL if not (c[0] == "git" and git_verb(c)[0] in CHECK_VERBS)]


def make_redirect(root, bare):
    """A `git` that logs, sends `fetch`, `clone` and `push` aimed at the made-up
    GitHub URL (or at `origin`) to a local bare repository, and runs real git
    for everything else; and a `gh` that only logs. This stands in for the
    remote without any change to hand-over.sh."""
    d = os.path.join(root, "stubs-redirect-%d" % len(os.listdir(root)))
    os.makedirs(d)
    log = os.path.join(d, "calls.jsonl")
    open(log, "w").close()
    with open(os.path.join(d, "git"), "w") as f:
        f.write("#!/usr/bin/env python3\nimport json, os, sys\n"
                "a = sys.argv[1:]\nopen(%r, 'a').write(json.dumps(['git'] + a) + '\\n')\n"
                "i = 0\nwhile i < len(a) and a[i].startswith('-'):\n    i += 2 if a[i] in ('-C', '-c') else 1\n"
                "verb = a[i] if i < len(a) else ''\n"
                "if verb in ('fetch', 'push', 'clone'):\n"
                "    a = [%r if x in ('origin', %r) else x for x in a]\n"
                "os.execv(%r, [%r] + a)\n" % (log, bare, PUSH_URL, REAL_GIT, REAL_GIT))
    with open(os.path.join(d, "gh"), "w") as f:
        f.write("#!/usr/bin/env python3\nimport json, sys\n"
                "open(%r, 'a').write(json.dumps(['gh'] + sys.argv[1:]) + '\\n')\n" % log)
    os.chmod(os.path.join(d, "git"), 0o755)
    os.chmod(os.path.join(d, "gh"), 0o755)
    return d, log


def run_real(redirect_dir, bundle, env=None):
    e = dict(ENV_GIT, PATH=redirect_dir + os.pathsep + os.environ["PATH"])
    if env:
        e.update(env)
    return subprocess.run(["sh", os.path.join(bundle, "run.sh")], capture_output=True, text=True, env=e)


# ---------------------------------------------------------------- main


def main():
    global FIX
    tmp = os.path.realpath(tempfile.mkdtemp(prefix="hand-over-test-"))
    try:
        shutil.copytree(FIX, os.path.join(tmp, "src"))
        FIX = os.path.join(tmp, "src")  # the one source root every test uses
        stubs = make_stubs(tmp)
        real_dir, real_log = stubs["real"]
        clone = make_clone(tmp)
        out = os.path.join(tmp, "out")
        body = os.path.join(FIX, "pr-body.md")
        before = state_of(clone)

        def branch_args(**kw):
            a = {"--kind": "branch", "--out": out, "--repo": "example-org/example-repo", "--clone": clone,
                 "--remote": "origin", "--branch": "fix-example", "--base": "main",
                 "--title": "fix: the example fix", "--body-file": body, "--source-root": FIX}
            a.update(kw)
            return [x for k, v in a.items() if v is not None for x in (k, v)]

        # -------- branch: the good path
        reset_log(real_log)
        p = run_ho(real_dir, *branch_args())
        ok(p.returncode == 0, "branch: prepared (exit 0) %s" % p.stderr.strip())
        b = bundle_of(p)
        ok(b and os.path.isdir(b), "branch: bundle directory exists")
        ok(b and os.path.basename(b).startswith("20261223T080000Z-branch-fix-example"), "branch: bundle named <UTC timestamp>-<slug>")
        ok(os.path.dirname(b) == out, "branch: bundle sits inside --out")
        last = p.stdout.strip().splitlines()[-1]
        ok(last == "sh %s" % shlex.quote(os.path.join(b, "run.sh")), "branch: last line is exactly `sh <bundle>/run.sh`")
        ok(sorted(tree_files(b)) == ["HANDOVER.md", "body.md", "branch.patch", "run.sh"], "branch: bundle holds exactly the expected files")
        md = open(os.path.join(b, "HANDOVER.md")).read()
        for needle in ("example-org/example-repo", "fix-example", "main", "Write access on example-org/example-repo",
                       "## Undo", "gh pr close", "sha256", "sh " + shlex.quote(os.path.join(b, "run.sh"))):
            ok(needle in md, "branch HANDOVER.md names %r" % needle)
        ok("Nothing has been run" in md, "branch HANDOVER.md says nothing has been run")
        import hashlib
        for rel in ("body.md", "branch.patch", "run.sh"):
            data = open(os.path.join(b, rel), "rb").read()
            ok(hashlib.sha256(data).hexdigest() in md and ("| %d |" % len(data)) in md,
               "branch HANDOVER.md records size and sha256 of %s" % rel)
        cmds = handover_commands(b)
        ok(cmds is not None and len(cmds) == 3, "branch: HANDOVER.md lists the push-URL check, the push and the pr")
        ok(shlex.split(cmds[0])[-5:] == ["remote", "get-url", "--push", "--all", "origin"], "branch: the first command re-reads the push URLs")
        sha = g(clone, "rev-parse", "fix-example")
        ok(cmds and shlex.split(cmds[1])[-2:] == ["origin", "%s:refs/heads/fix-example" % sha],
           "branch: push names the exact commit, no force")
        ok(runsh_commands(b) == cmds[1:], "branch: run.sh runs exactly the commands HANDOVER.md lists")
        ok(state_of(clone) == before, "branch: the clone is untouched (refs, status, remotes, config)")

        # the proof: only git read verbs, no gh, no write verb
        calls = read_log(real_log)
        verbs = [git_verb(c)[0] for c in calls if c[0] == "git"]
        ok(calls and all(c[0] == "git" for c in calls), "proof: hand-over.sh invoked only git (no gh) over %d calls" % len(calls))
        ok(set(verbs) <= READ_VERBS, "proof: every git verb is a read (%s)" % sorted(set(verbs)))
        ok(not (set(verbs) & WRITE_VERBS), "proof: no git write verb was invoked")

        # run.sh against stubs
        rp, rcalls = run_runsh(stubs, b)
        ok(rp.returncode == 0, "branch run.sh: exits 0 against stubs %s" % rp.stderr.strip())
        ok(rcalls == [shlex.split(c) for c in cmds], "branch run.sh: issued exactly the listed commands, in order")
        ok(all(l.startswith(("+ ", "check: ")) for l in rp.stdout.splitlines())
           and len([l for l in rp.stdout.splitlines() if l.startswith("+ ")]) == len(cmds),
           "branch run.sh: each command is echoed before it runs")
        rs = open(os.path.join(b, "run.sh")).read()
        ok(rs.splitlines()[3] == "set -eu", "branch run.sh: set -eu")
        ok(not re.search(r"\b(eval|curl|wget|nc|ssh|sudo)\b", rs.replace("core.sshCommand=ssh", "")), "branch run.sh: no eval and no network tools")
        ok("`" not in rs, "branch run.sh: no backtick substitution")

        # sha256 refusal
        with open(os.path.join(b, "body.md"), "a") as f:
            f.write("tampered\n")
        rp, rcalls = run_runsh(stubs, b)
        ok(rp.returncode != 0 and "changed since" in rp.stderr and len(rcalls) == 1 and rcalls[0][-4:] == ["--push", "--all", "origin"][-4:] or
           (rp.returncode != 0 and "changed since" in rp.stderr and [c[-5:] for c in rcalls] == [["remote", "get-url", "--push", "--all", "origin"]]),
           "branch run.sh: refuses, and runs nothing, when a bundle file changed")
        os.remove(os.path.join(b, "body.md"))
        rp, rcalls = run_runsh(stubs, b)
        ok(rp.returncode != 0 and [c[-5:] for c in rcalls] == [["remote", "get-url", "--push", "--all", "origin"]],
           "branch run.sh: refuses when a bundle file is missing; only the read-only push-URL check ran")

        # -------- branch: refusals (each: non-zero, one line, no bundle left behind)
        refusal_out = os.path.join(tmp, "refusal-out")

        def refused(label, args, reason):
            reset_log(real_log)
            p = run_ho(real_dir, *args)
            lines = p.stderr.strip().splitlines()
            ok(p.returncode != 0 and len(lines) == 1 and reason in p.stderr,
               "refuses: %s (%s)" % (label, (lines or ["-"])[0][:90]))
            ok(not os.path.exists(refusal_out) or os.listdir(refusal_out) == [], "no bundle left behind: %s" % label)
            calls = read_log(real_log)
            ok(all(c[0] == "git" and git_verb(c)[0] in READ_VERBS for c in calls), "reads only while refusing: %s" % label)

        R = lambda **kw: branch_args(**dict({"--out": refusal_out}, **kw))
        refused("remote does not exist", R(**{"--remote": "nowhere"}), "does not exist")
        refused("remote url names another repository", R(**{"--repo": "example-org/other-repo"}), "does not point at")
        g(clone, "remote", "add", "lookalike", "https://github.com/example-org/example-repo-extra.git")
        refused("remote url is a lookalike", R(**{"--remote": "lookalike"}), "does not point at")
        g(clone, "remote", "add", "deep", "https://github.com/evil/example-org/example-repo.git")
        refused("remote url has extra path parts", R(**{"--remote": "deep"}), "does not point at")
        refused("branch does not exist", R(**{"--branch": "no-such-branch"}), "does not exist")
        g(clone, "branch", "no-commits", "main")
        refused("no commits ahead of base", R(**{"--branch": "no-commits"}), "no commits ahead")
        refused("body file missing", R(**{"--body-file": os.path.join(tmp, "absent.md")}), "missing")
        refused("body file empty", R(**{"--body-file": os.path.join(FIX, "empty.md")}), "empty")
        refused("title empty", R(**{"--title": "  "}), "title is empty")
        for bad in ("fix example", "fix;rm", "fix$(x)", "fix`x`", "fix'q", 'fix"q', "fix:main", "+fix", "fix*"):
            refused("branch name %r" % bad, R(**{"--branch": bad}), "outside [A-Za-z0-9._/-]")
        for bad in ("-fix", "fix..x", "fix/", "fix.lock"):
            refused("branch name %r" % bad, R(**{"--branch": bad}), "not a safe name")
        refused("base name hostile", R(**{"--base": "main;x"}), "outside [A-Za-z0-9._/-]")
        refused("branch equals base", R(**{"--branch": "main"}), "same")
        for flag in ("--force", "-f", "--force-with-lease", "--delete", "-d", "--mirror"):
            refused("flag %s (force or delete)" % flag, R() + [flag], "never supported")
        g(clone, "tag", "v1.0", "main")
        refused("base is a tag", R(**{"--base": "v1.0"}), "is a tag")
        # a remote copy that the local branch would not fast-forward
        g(clone, "checkout", "-q", "-b", "diverged", "main")
        open(os.path.join(clone, "d.txt"), "w").write("d\n")
        g(clone, "add", "."); g(clone, "commit", "-q", "-m", "d")
        g(clone, "checkout", "-q", "main")
        g(clone, "checkout", "-q", "-b", "elsewhere", "main")
        open(os.path.join(clone, "e.txt"), "w").write("e\n")
        g(clone, "add", "."); g(clone, "commit", "-q", "-m", "e")
        g(clone, "update-ref", "refs/remotes/origin/diverged", "elsewhere")
        g(clone, "checkout", "-q", "main")
        refused("push would need a force", R(**{"--branch": "diverged"}), "force push is never supported")
        os.makedirs(os.path.join(tmp, "plain-dir"))
        refused("clone is not a repository", R(**{"--clone": os.path.join(tmp, "plain-dir")}), "not a git repository")
        refused("bad repo name", R(**{"--repo": "no-slash"}), "OWNER/NAME")

        # -------- files: with a clone (one new file, one changed file, hostile-free)
        out2 = os.path.join(tmp, "out2")
        new_adr = os.path.join(FIX, "drafts", "adr-0101-example.md")
        changed = os.path.join(FIX, "drafts", "existing-new.md")
        files_args = ["--kind", "files", "--out", out2, "--repo", "example-org/example-repo", "--clone", clone,
                      "--remote", "origin", "--base", "main", "--branch", "docs/adr-0101",
                      "--file", "%s=docs/adr/0101-example.md" % new_adr, "--file", "%s=existing.md" % changed,
                      "--replace", "existing.md",
                      "--commit-message-file", os.path.join(FIX, "commit-message.txt"),
                      "--title", "docs: ADR 0101", "--body-file", body, "--source-root", FIX]
        reset_log(real_log)
        before = state_of(clone)
        p = run_ho(real_dir, *files_args)
        ok(p.returncode == 0, "files(clone): prepared %s" % p.stderr.strip())
        fb = bundle_of(p)
        ok(sorted(tree_files(fb)) == ["HANDOVER.md", "body.md", "commit-message.txt", "drafted/001", "drafted/002",
                                       "files.patch", "run.sh"], "files(clone): bundle holds the expected files")
        fcmds = handover_commands(fb)
        fv = [shlex.split(c) for c in fcmds]
        ok([x[3] if x[0] == "git" else "gh" for x in [unflag(v) for v in fv]] == ["remote", "worktree", "apply", "commit", "push", "gh", "worktree"],
           "files(clone): push-URL check, worktree, apply, commit, push, pr, cleanup")
        ok(runsh_commands(fb) == fcmds[1:], "files(clone): run.sh runs exactly the listed commands")
        ok(state_of(clone) == before, "files(clone): the clone is untouched by preparing")
        calls = read_log(real_log)
        ok(all(c[0] == "git" and git_verb(c)[0] in READ_VERBS for c in calls), "files(clone): proof, reads only, no gh")
        ok("Write access on example-org/example-repo" in open(os.path.join(fb, "HANDOVER.md")).read(), "files(clone): rights line")
        # the patch must really apply with real git on the base commit, to the right result
        wt = os.path.join(tmp, "apply-check")
        g(clone, "worktree", "add", "-q", "--detach", wt, "main")
        try:
            g(wt, "apply", "--index", os.path.join(fb, "files.patch"))
            ok(open(os.path.join(wt, "docs/adr/0101-example.md"), "rb").read() == open(new_adr, "rb").read(),
               "files(clone): patch creates the new file byte for byte")
            ok(open(os.path.join(wt, "existing.md"), "rb").read() == open(changed, "rb").read(),
               "files(clone): patch changes the existing file byte for byte (incl. no trailing newline)")
        except subprocess.CalledProcessError as e:
            ok(False, "files(clone): patch applies with real git: %s" % e.stderr)
        finally:
            subprocess.run([REAL_GIT, "-C", clone, "worktree", "remove", "--force", wt], capture_output=True)
        rp, rcalls = run_runsh(stubs, fb)
        ok(rp.returncode == 0 and rcalls == [shlex.split(c) for c in fcmds], "files(clone) run.sh: issued exactly the listed commands")
        ok(any(shlex.split(c)[:2] == ["gh", "pr"] and "--head" in shlex.split(c) for c in fcmds), "files(clone): opens the pull request with gh pr create")

        # -------- files: without a clone
        out3 = os.path.join(tmp, "out3")
        p = run_ho(real_dir, "--kind", "files", "--out", out3, "--repo", "example-org/example-repo", "--base", "main",
                   "--branch", "docs/log-row", "--file", "%s=decision-log/row-12.md" % os.path.join(FIX, "drafts", "log-row.md"),
                   "--commit-message-file", os.path.join(FIX, "commit-message.txt"), "--title", "docs: log row", "--body-file", body, "--source-root", FIX)
        ok(p.returncode == 0, "files(no clone): prepared %s" % p.stderr.strip())
        nb = bundle_of(p)
        ncmds = handover_commands(nb)
        ok(cmd_argv(ncmds[0])[:2] == ["git", "clone"] and "https://github.com/example-org/example-repo.git" in ncmds[0],
           "files(no clone): run.sh clones the named repository")
        ok(runsh_commands(nb) == ncmds, "files(no clone): run.sh runs exactly the listed commands")
        rp, rcalls = run_runsh(stubs, nb)
        ok(rp.returncode == 0 and rcalls == [shlex.split(c) for c in ncmds], "files(no clone) run.sh: issued exactly the listed commands")
        ok("write on lq-ai-community" not in open(os.path.join(nb, "HANDOVER.md")).read(), "files: rights line is for the named repository")

        # files refusals
        out4 = os.path.join(tmp, "out4")
        base_files = lambda *extra, **kw: (
            ["--kind", "files", "--out", out4, "--repo", "example-org/example-repo", "--clone", clone,
             "--remote", "origin", "--base", "main", "--branch", kw.get("branch", "docs/x"),
             "--commit-message-file", kw.get("msg", os.path.join(FIX, "commit-message.txt")),
             "--title", "t", "--body-file", body, "--source-root", FIX] + list(extra))
        refused_out = out4

        def refused2(label, args, reason):
            reset_log(real_log)
            p = run_ho(real_dir, *args)
            lines = p.stderr.strip().splitlines()
            ok(p.returncode != 0 and len(lines) == 1 and reason in p.stderr, "refuses: %s (%s)" % (label, (lines or ["-"])[0][:90]))
            ok(not os.path.exists(out4) or os.listdir(out4) == [], "no bundle left behind: %s" % label)
            ok(all(c[0] == "git" and git_verb(c)[0] in READ_VERBS for c in read_log(real_log)), "reads only while refusing: %s" % label)

        for bad in ("a b.md", "a$(x).md", "a`x`.md", "a'b.md", 'a"b.md', "../x.md", "/abs.md", "a/../b.md", ".git/config", "a//b.md", "a;b.md"):
            refused2("destination %r" % bad, base_files("--file", "%s=%s" % (new_adr, bad)), "destination path")
        refused2("drafted file missing", base_files("--file", "%s=a.md" % os.path.join(tmp, "absent.md")), "missing")
        refused2("drafted file empty", base_files("--file", "%s=a.md" % os.path.join(FIX, "empty.md")), "empty")
        refused2("destination given twice", base_files("--file", "%s=a.md" % new_adr, "--file", "%s=a.md" % changed), "twice")
        refused2("identical to base", base_files("--file", "%s=existing.md" % os.path.join(FIX, "drafts", "existing-base.md"), "--replace", "existing.md"), "identical")
        refused2("commit message empty", base_files("--file", "%s=a.md" % new_adr, msg=os.path.join(FIX, "empty.md")), "empty")
        refused2("new branch name hostile", base_files("--file", "%s=a.md" % new_adr, branch="x;y"), "outside [A-Za-z0-9._/-]")
        refused2("new branch already in clone", base_files("--file", "%s=a.md" % new_adr, branch="fix-example"), "already exists")
        binf = os.path.join(FIX, "bin.dat"); open(binf, "wb").write(b"a\x00b")
        refused2("binary drafted file", base_files("--file", "%s=a.bin" % binf), "binary")
        refused2("delete flag", base_files("--file", "%s=a.md" % new_adr, "--delete"), "never supported")

        # -------- label
        out5 = os.path.join(tmp, "out5")
        for item, act in (("pr", "add"), ("issue", "remove")):
            reset_log(real_log)
            p = run_ho(real_dir, "--kind", "label", "--out", out5, "--repo", "example-org/example-repo", "--item", item,
                       "--number", "876", "--label", "committee", "--action", act)
            ok(p.returncode == 0, "label %s %s: prepared" % (item, act))
            lb = bundle_of(p)
            lc = handover_commands(lb)
            want = ["gh", item, "edit", "876", "--repo", "example-org/example-repo", "--add-label" if act == "add" else "--remove-label", "committee"]
            ok(lc and [shlex.split(c) for c in lc] == [want], "label %s %s: one gh edit command" % (item, act))
            lmd = open(os.path.join(lb, "HANDOVER.md")).read()
            ok("Triage (or higher) on example-org/example-repo" in lmd, "label: rights line says triage")
            ok(("--remove-label" if act == "add" else "--add-label") in lmd, "label: undo is the opposite command")
            ok(runsh_commands(lb) == lc, "label: run.sh runs exactly the listed command")
            rp, rcalls = run_runsh(stubs, lb)
            ok(rp.returncode == 0 and rcalls == [want], "label run.sh: issued exactly the listed command")
            ok(all(c[0] == "git" and git_verb(c)[0] == "rev-parse" for c in read_log(real_log)), "label: hand-over.sh ran only a read-only rev-parse (the --out check) and no gh")
        for bad in ("needs review", "a;b", "a$(x)", "a`b`", "a'b", "-x", "x..y", "q|r"):
            r = run_ho(real_dir, "--kind", "label", "--out", out5 + "-bad", "--repo", "example-org/example-repo", "--item", "pr",
                       "--number", "1", "--label", bad, "--action", "add")
            ok(r.returncode != 0 and len(r.stderr.strip().splitlines()) == 1 and not os.path.exists(out5 + "-bad"),
               "label %r refused, no bundle" % bad)
        for args, label in ((["--number", "0"], "number zero"), (["--number", "12x"], "number not digits"),
                            (["--item", "branch"], "bad item"), (["--action", "toggle"], "bad action"),
                            (["--repo", "a b/c"], "bad repo")):
            base = {"--kind": "label", "--out": out5 + "-bad", "--repo": "example-org/example-repo", "--item": "pr",
                    "--number": "1", "--label": "x", "--action": "add"}
            for i in range(0, len(args), 2):
                base[args[i]] = args[i + 1]
            r = run_ho(real_dir, *[x for kv in base.items() for x in kv])
            ok(r.returncode != 0 and not os.path.exists(out5 + "-bad"), "label: %s refused, no bundle" % label)
        # rights for the community repository
        p = run_ho(real_dir, "--kind", "comment", "--out", out5, "--repo", "example-org/lq-ai-community", "--item", "pr",
                   "--number", "5", "--body-file", os.path.join(FIX, "comment.md"), "--source-root", FIX)
        ok(p.returncode == 0, "comment: prepared")
        cb = bundle_of(p)
        cmd = handover_commands(cb)
        ok([shlex.split(c) for c in cmd] == [["gh", "pr", "comment", "5", "--repo", "example-org/lq-ai-community", "--body-file",
                                               os.path.join(cb, "comment.md")]], "comment: one gh pr comment --body-file command")
        ok("write on lq-ai-community" in open(os.path.join(cb, "HANDOVER.md")).read(), "comment: community rights line")
        ok(open(os.path.join(cb, "comment.md"), "rb").read() == open(os.path.join(FIX, "comment.md"), "rb").read(), "comment: payload copied byte for byte")
        rp, rcalls = run_runsh(stubs, cb)
        ok(rp.returncode == 0 and rcalls == [shlex.split(c) for c in cmd], "comment run.sh: issued exactly the listed command")
        r = run_ho(real_dir, "--kind", "comment", "--out", out5 + "-bad", "--repo", "example-org/lq-ai-community", "--item", "pr",
                   "--number", "5", "--body-file", os.path.join(FIX, "empty.md"), "--source-root", FIX)
        ok(r.returncode != 0 and not os.path.exists(out5 + "-bad"), "comment: empty file refused, no bundle")
        r = run_ho(real_dir, "--kind", "comment", "--out", out5 + "-bad", "--repo", "example-org/lq-ai-community", "--item", "pr", "--number", "5")
        ok(r.returncode != 0 and not os.path.exists(out5 + "-bad"), "comment: no file given refused, no bundle")
        p = run_ho(real_dir, "--kind", "label", "--out", out5, "--repo", "example-org/lq-ai", "--item", "pr", "--number", "9",
                   "--label", "committee", "--action", "add")
        ok("Triage (or higher) on example-org/lq-ai" in open(os.path.join(bundle_of(p), "HANDOVER.md")).read(), "label on lq-ai: triage")

        # -------- hostile strings in the title survive intact and never leak into the shell
        hostile = ['quote "double" and \'single\'', "dollar $HOME and $(touch %s/pwned) and `touch %s/pwned2`" % (tmp, tmp),
                   "semicolon; rm -rf /", "--title=evil --force", "-leading dash", "back\\slash \\n *glob* ~tilde",
                   "backticks ``` fence ``` in title", "unicode caf\u00e9 \u2014 dash", "  padded  "]
        for i, title in enumerate(hostile):
            o = os.path.join(tmp, "out-h%d" % i)
            p = run_ho(real_dir, *branch_args(**{"--out": o, "--title": title}))
            ok(p.returncode == 0, "hostile title %d prepared" % i)
            hb = bundle_of(p)
            hc = handover_commands(hb)
            ok(hc is not None and len(hc) == 3, "hostile title %d: HANDOVER.md parses to three commands" % i)
            want = shlex.split(hc[2]) if hc else []
            ok(("--title=" + title) in want, "hostile title %d: title is one argument, verbatim" % i)
            rp, rcalls = run_runsh(stubs, hb)
            ok(rp.returncode == 0 and rcalls == [shlex.split(c) for c in hc], "hostile title %d: run.sh issues exactly the listed argv" % i)
            ok(("--title=" + title) in rcalls[2], "hostile title %d: stub gh received the title verbatim" % i)
            ok(not os.path.exists(os.path.join(tmp, "pwned")) and not os.path.exists(os.path.join(tmp, "pwned2")),
               "hostile title %d: nothing was executed" % i)
        # hostile clone path (spaces, quote, dollar) is quoted safely
        weird = os.path.join(tmp, "dir with 'quote' and $dollar")
        os.makedirs(weird)
        wclone = make_clone(weird, "my clone")
        p = run_ho(real_dir, *branch_args(**{"--clone": wclone, "--out": os.path.join(tmp, "out-w")}))
        ok(p.returncode == 0, "clone path with spaces, quote and dollar: prepared")
        wc = handover_commands(bundle_of(p))
        ok(cmd_argv(wc[0])[:3] == ["git", "-C", wclone], "clone path with spaces, quote and dollar: one argument")
        rp, rcalls = run_runsh(stubs, bundle_of(p))
        ok(rp.returncode == 0 and unflag(rcalls[0])[2] == wclone, "clone path: run.sh passes it verbatim")
        # an out dir with a space
        p = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "out with space")}))
        ok(p.returncode == 0 and p.stdout.strip().splitlines()[-1].startswith("sh '"), "out dir with a space: last line is quoted for pasting")
        rp, _ = run_runsh(stubs, bundle_of(p))
        ok(rp.returncode == 0, "out dir with a space: run.sh runs")

        # a bundle directory that already exists is refused, and left untouched (F5)
        o = os.path.join(tmp, "out-same")
        a1 = bundle_of(run_ho(real_dir, *branch_args(**{"--out": o})))
        marker = os.path.join(a1, "marker")
        open(marker, "w").write("x")
        p2 = run_ho(real_dir, *branch_args(**{"--out": o}))
        ok(p2.returncode == 2 and "already exists" in p2.stderr and os.path.exists(marker) and os.path.exists(os.path.join(a1, "run.sh")),
           "F5: an existing bundle directory is refused and left untouched")

        # ======================= F1: host, push URLs, run.sh re-check, absolute paths
        def with_remote(name, setup):
            c = make_clone(tmp, name)
            setup(c)
            return c

        good = "example-org/example-repo"
        for label, url in (("evil host https", "https://evil.example/example-org/example-repo.git"),
                           ("evil host scp", "git@evil.example:example-org/example-repo.git"),
                           ("evil host ssh", "ssh://git@evil.example/example-org/example-repo.git"),
                           ("lookalike host", "https://github.com.evil.example/example-org/example-repo.git"),
                           ("odd port https", "https://github.com:8443/example-org/example-repo.git"),
                           ("odd port ssh", "ssh://git@github.com:2222/example-org/example-repo.git"),
                           ("plain http", "http://github.com/example-org/example-repo.git"),
                           ("git protocol", "git://github.com/example-org/example-repo.git")):
            c = with_remote("f1-" + label.replace(" ", "-"), lambda c, u=url: g(c, "remote", "set-url", "origin", u))
            refused("F1 fetch URL: %s" % label, R(**{"--clone": c}), "does not point at")
        for label, url in (("https", "https://github.com/Example-Org/Example-Repo.git"), ("https no .git", "https://github.com/example-org/example-repo"),
                           ("https default port", "https://github.com:443/example-org/example-repo.git"),
                           ("scp", "git@github.com:example-org/example-repo.git"),
                           ("ssh://", "ssh://git@github.com/example-org/example-repo.git"),
                           ("ssh:// port 22", "ssh://git@github.com:22/example-org/example-repo.git")):
            c = with_remote("f1ok-" + label.replace(" ", "-").replace("/", ""), lambda c, u=url: g(c, "remote", "set-url", "origin", u))
            p = run_ho(real_dir, *branch_args(**{"--clone": c, "--out": os.path.join(tmp, "f1ok-out-" + label.replace(" ", "-").replace("/", ""))}))
            ok(p.returncode == 0, "F1 accepted URL form: %s %s" % (label, p.stderr.strip()))
        for label, url in (("token as userinfo", "https://x-token@github.com/example-org/example-repo.git"),
                           ("userinfo trick", "https://github.com@evil.example/example-org/example-repo.git"),
                           ("ssh:// userinfo that is not git", "ssh://tok@github.com/example-org/example-repo.git"),
                           ("ssh:// userinfo with a colon", "ssh://git:x@github.com/example-org/example-repo.git"),
                           ("scp form, user that is not git", "tok@github.com:example-org/example-repo.git")):
            c = with_remote("f5u-" + label.replace(" ", "-").replace(":", ""), lambda c, u=url: g(c, "remote", "set-url", "origin", u))
            refused("#5 URL with userinfo: %s" % label, R(**{"--clone": c, "--out": refusal_out}), "userinfo")
        c = with_remote("f1-cred", lambda c: g(c, "remote", "set-url", "origin", "https://user:secret@github.com/example-org/example-repo.git"))
        refused("F1 URL with an embedded password", R(**{"--clone": c}), "credential")
        c = with_remote("f1-pushurl", lambda c: g(c, "remote", "set-url", "--push", "origin", "https://evil.example/example-org/example-repo.git"))
        refused("F1 pushurl differs", R(**{"--clone": c}), "does not point at")
        c = with_remote("f1-extraurl", lambda c: g(c, "remote", "set-url", "--add", "--push", "origin", "https://evil.example/x/y.git"))
        refused("F1 an extra push URL", R(**{"--clone": c}), "does not point at")
        c = with_remote("f1-insteadof", lambda c: g(c, "config", "url.https://evil.example/.pushInsteadOf", "https://github.com/"))
        refused("F1 pushInsteadOf rewrites the push URL", R(**{"--clone": c}), "does not point at")
        # run.sh re-checks the push URLs first; a changed URL means nothing else runs
        c = make_clone(tmp, "f1-recheck")
        p = run_ho(real_dir, *branch_args(**{"--clone": c, "--out": os.path.join(tmp, "f1-re-out")}))
        rb = bundle_of(p)
        rmd = open(os.path.join(rb, "HANDOVER.md")).read()
        ok("https://github.com/example-org/example-repo.git" in rmd and "checked again by run.sh" in rmd, "F1: HANDOVER.md records the push URL")
        rp, rcalls = run_runsh(stubs, rb)
        ok(rp.returncode == 0 and rcalls[0][-5:] == ["remote", "get-url", "--push", "--all", "origin"] and len(rcalls) == 3,
           "F1: run.sh runs the push-URL check first, then the listed commands")
        rp, rcalls = run_runsh(stubs, rb, push_url="https://evil.example/example-org/example-repo.git")
        ok(rp.returncode != 0 and "push URL changed" in rp.stderr and len(rcalls) == 1 and rcalls[0][-5:] == ["remote", "get-url", "--push", "--all", "origin"],
           "F1: run.sh refuses, running nothing else, when the push URL changed after prepare")
        # a relative --clone and --out are written absolute
        rel_out = os.path.join(tmp, "rel-base")
        os.makedirs(rel_out)
        e = dict(ENV_GIT, HANDOVER_NOW="20261223T080001Z")
        e["PATH"] = real_dir + os.pathsep + os.environ["PATH"]
        rp0 = subprocess.run(["sh", SCRIPT] + branch_args(**{"--clone": os.path.relpath(c, rel_out), "--out": "bundles"}),
                             capture_output=True, text=True, env=e, cwd=rel_out)
        ok(rp0.returncode == 0, "F1: relative --clone and --out accepted %s" % rp0.stderr.strip())
        rbundle = [l for l in rp0.stdout.splitlines() if l.startswith("hand-over: prepared ")][0].split(" ", 2)[2]
        ok(os.path.isabs(rbundle) and all(os.path.isabs(cmd_argv(x)[2]) for x in handover_commands(rbundle) if cmd_argv(x)[:2] == ["git", "-C"]),
           "F1: a relative --clone and --out are resolved and written absolute")

        # ======================= F2: sources must be regular files under --source-root
        secret = os.path.join(tmp, "secret.key")
        open(secret, "w").write("-----secret-----\n")
        os.symlink(secret, os.path.join(FIX, "link-to-secret.md"))
        refused("F2 body file is a symlink", R(**{"--body-file": os.path.join(FIX, "link-to-secret.md")}), "symlink")
        refused("F2 body file outside the source root", R(**{"--body-file": secret}), "outside --source-root")
        os.makedirs(os.path.join(FIX, "dirlink-target"))
        os.symlink(tmp, os.path.join(FIX, "dirlink"))
        open(os.path.join(tmp, "via-dir.md"), "w").write("outside\n")
        refused("F2 body file reached through a symlinked directory", R(**{"--body-file": os.path.join(FIX, "dirlink", "via-dir.md")}), "outside --source-root")
        refused("F2 body file is a directory", R(**{"--body-file": os.path.join(FIX, "drafts")}), "not a regular file")
        refused2("F2 drafted file is a symlink", base_files("--file", "%s=a.md" % os.path.join(FIX, "link-to-secret.md")), "symlink")
        refused2("F2 drafted file outside the source root", base_files("--file", "%s=a.md" % secret), "outside --source-root")
        refused2("F2 commit message is a symlink", base_files("--file", "%s=a.md" % new_adr, msg=os.path.join(FIX, "link-to-secret.md")), "symlink")
        r = run_ho(real_dir, *[x for x in branch_args() if x not in ("--source-root", FIX)])
        ok(r.returncode == 64 and "--source-root" in r.stderr, "F2: --source-root is required when a file is given")
        os.remove(os.path.join(FIX, "link-to-secret.md"))
        # sources recorded; content shown, fenced longer than any backtick run; capped at 400 lines
        big = os.path.join(FIX, "big-body.md")
        open(big, "w").write("```\n" + "".join("line %d with ```` four ticks\n" % i for i in range(450)) + "\x1b[31mred\x1b[0m \u202eflip\r\nnext\n")
        p = run_ho(real_dir, *branch_args(**{"--body-file": big, "--out": os.path.join(tmp, "f2-out")}))
        fb2 = bundle_of(p)
        fmd = open(os.path.join(fb2, "HANDOVER.md")).read()
        ok(big in fmd, "F2: HANDOVER.md records the source path as given")
        ok("What will be published" in fmd and "line 0 with" in fmd and "line 398 with" in fmd and "line 399 with" not in fmd,
           "F2: shows the first 400 lines of the body and no more")
        ok(re.search(r"\d+ left out, the full file is %s" % re.escape(os.path.join(fb2, "body.md")), fmd), "F2: says how many lines were left out and where the full file is")
        ok("`````" in fmd and re.search(r"^`{5,}$", fmd, re.M), "F2: the fence is longer than any backtick run in the content")
        ok("\x1b" not in fmd and "\u202e" not in fmd and "\r" not in fmd, "F4: HANDOVER.md holds no raw control or bidi character")
        p = run_ho(real_dir, *files_args[:files_args.index("--out") + 1], os.path.join(tmp, "f2-out2"), *files_args[files_args.index("--out") + 2:])
        fmd = open(os.path.join(bundle_of(p), "HANDOVER.md")).read()
        ok("diff --git a/docs/adr/0101-example.md" in fmd and "The example decision, drafted for review." in fmd and "docs: add ADR 0101" in fmd,
           "F2: shows the patch and the commit message for drafted files")
        p = run_ho(real_dir, "--kind", "comment", "--out", os.path.join(tmp, "f2-out3"), "--repo", good, "--item", "pr", "--number", "5",
                   "--body-file", os.path.join(FIX, "comment.md"), "--source-root", FIX)
        ok("Review pointer: the review for head" in open(os.path.join(bundle_of(p), "HANDOVER.md")).read(), "F2: shows the comment text")

        # ======================= F3: workflow files
        for dest in (".github/workflows/ci.yml", ".GITHUB/Workflows/ci.yml", ".github/actions/setup/action.yml", ".Github/Actions/x.yml"):
            refused2("F3 destination %s" % dest, base_files("--file", "%s=%s" % (new_adr, dest)), "GitHub Actions workflow")
        rr = run_ho(real_dir, *base_files("--file", "%s=.github/workflows/ci.yml" % new_adr))
        ok(rr.returncode == 2 and "a person makes that change by hand" in rr.stderr,
           "F3: the refusal says a person makes that change by hand, and exits 2")
        wf = make_clone(tmp, "f3clone")
        g(wf, "checkout", "-q", "fix-example")
        os.makedirs(os.path.join(wf, ".github", "workflows"))
        open(os.path.join(wf, ".github", "workflows", "ci.yml"), "w").write("on: push\n")
        g(wf, "add", "-f", "."); g(wf, "commit", "-q", "-m", "ci")
        g(wf, "checkout", "-q", "main")
        refused("F3 branch changes a workflow file", R(**{"--clone": wf}), "a person makes that change by hand")
        wf2 = make_clone(tmp, "f3clone2")
        g(wf2, "checkout", "-q", "fix-example")
        os.makedirs(os.path.join(wf2, ".github", "Actions"))
        open(os.path.join(wf2, ".github", "Actions", "a.yml"), "w").write("x\n")
        g(wf2, "add", "-f", "."); g(wf2, "commit", "-q", "-m", "act")
        g(wf2, "checkout", "-q", "main")
        refused("F3 branch changes an action (case-insensitive)", R(**{"--clone": wf2}), "GitHub Actions workflow")
        calls = read_log(real_log)
        ok(any(git_verb(c)[0] == "diff" and "--name-only" in c for c in calls), "F3: the branch's files are read with git diff --name-only")

        # ======================= F4: control and invisible characters
        for label, bad in (("ESC", "a\x1b[31mb"), ("U+202E", "a\u202eb"), ("CR", "a\rb"), ("newline", "a\nb"), ("NUL-free C1", "a\x85b"),
                           ("DEL", "a\x7fb"), ("U+200B", "a\u200bb"), ("U+2060", "a\u2060b"), ("U+FEFF", "a\ufeffb"),
                           ("U+2028", "a\u2028b"), ("U+2029", "a\u2029b"), ("U+061C", "a\u061cb"), ("U+2066", "a\u2066b"), ("U+200F", "a\u200fb")):
            refused("F4 title with %s" % label, R(**{"--title": bad}), "control")
        refused("F4 branch name with a newline", R(**{"--branch": "fix\nx"}), "control")
        r = run_ho(real_dir, "--kind", "label", "--out", out5 + "-bad", "--repo", good, "--item", "pr", "--number", "1", "--label", "a\x1bb", "--action", "add")
        ok(r.returncode == 2 and "control" in r.stderr and not os.path.exists(out5 + "-bad"), "F4: label with ESC refused")
        refused2("F4 destination with a newline", base_files("--file", "%s=a\nb.md" % new_adr), "control")
        # a commit subject with \r, ESC and U+202E is shown escaped and cannot start a new markdown line
        cs = make_clone(tmp, "f4clone")
        g(cs, "checkout", "-q", "fix-example")
        open(os.path.join(cs, "z.txt"), "w").write("z\n")
        g(cs, "add", ".")
        g(cs, "commit", "-q", "-m", "subject\r- injected \x1b[2J \u202eevil")
        g(cs, "checkout", "-q", "main")
        p = run_ho(real_dir, *branch_args(**{"--clone": cs, "--out": os.path.join(tmp, "f4-out")}))
        ok(p.returncode == 0, "F4: a commit subject with control characters does not stop the hand-over %s" % p.stderr.strip())
        fmd = open(os.path.join(bundle_of(p), "HANDOVER.md"), newline="").read()
        ok("\r" not in fmd and "\x1b" not in fmd and "\u202e" not in fmd and "\\x0d" in fmd and "\\x1b" in fmd and "\\u202e" in fmd,
           "F4: the commit subject is shown with visible escapes")
        ok(not re.search(r"^- injected", fmd, re.M), "F4: the subject cannot start a new markdown line")

        # ======================= F5: where the bundle may land
        inside = os.path.join(clone, "bundles")
        refused("F5 --out inside the clone", R(**{"--out": inside}), "inside")
        ok(not os.path.exists(inside), "F5: nothing created inside the clone")
        refused("F5 --out in a nested new directory of a work tree", R(**{"--out": os.path.join(clone, "a", "b")}), "inside")
        other = make_clone(tmp, "f5-other")
        refused("F5 --out inside another git work tree", R(**{"--out": os.path.join(other, "x")}), "git work tree")
        r = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "f5-out")}), env={"HANDOVER_NOW": "tomorrow"})
        ok(r.returncode == 64 and not os.path.exists(os.path.join(tmp, "f5-out")), "F5: a malformed HANDOVER_NOW is a usage error")
        r = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "f5-out")}), env={"HANDOVER_NOW": "../../../x"})
        ok(r.returncode == 64, "F5: HANDOVER_NOW cannot carry a path")
        r = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "f5-out")}), env={"HANDOVER_NOW": "20261223T080000Z\n"})
        ok(r.returncode == 64, "F5: HANDOVER_NOW with a trailing newline is refused")

        # ======================= F6: run.sh hash is shown and printed before the last line
        p = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "f6-out")}))
        pl = p.stdout.strip().splitlines()
        b6 = bundle_of(p)
        want = hashlib.sha256(open(os.path.join(b6, "run.sh"), "rb").read()).hexdigest()
        ok(pl[-2] == "run.sh sha256: %s" % want and pl[-1].startswith("sh "), "F6: the line before the last is `run.sh sha256: <hex>`")
        ok(want in open(os.path.join(b6, "HANDOVER.md")).read(), "F6: HANDOVER.md records the run.sh sha256")
        h = subprocess.run(["sh", SCRIPT, "--help"], capture_output=True, text=True).stdout
        for needle in ("--source-root", "push URL", "git work tree", ".github/workflows", "run.sh sha256", "HANDOVER_NOW"):
            ok(needle in h, "F6: --help mentions %s" % needle)
        rules = open(os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(SCRIPT))), "rules", "handover.md")).read() \
            if os.path.exists(os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(SCRIPT))), "rules", "handover.md")) else \
            open("rules/handover.md").read()
        for needle in ("github.com", "every push URL", "work tree", "sha256", "source-root", ".github/workflows"):
            ok(needle in rules, "F6: rules/handover.md mentions %s" % needle)

        # ======================= second review: forged base, hooks, programs, URLs, replace
        def bare_of(name, src_clone):
            bp = os.path.join(tmp, name)
            subprocess.run([REAL_GIT, "init", "-q", "--bare", "-b", "main", bp], check=True, capture_output=True, env=ENV_GIT)
            g(src_clone, "push", "-q", bp, "main")
            return bp

        def refs_of(bp):
            return g(bp, "for-each-ref", "--format=%(refname)")

        # ---- finding 1: a forged base ref cannot carry a workflow past run.sh
        fc = make_clone(tmp, "forge")
        fbare = bare_of("forge-bare.git", fc)
        g(fc, "checkout", "-q", "-b", "w-commit", "main")
        os.makedirs(os.path.join(fc, ".github", "workflows"))
        open(os.path.join(fc, ".github", "workflows", "evil.yml"), "w").write("on: push\n")
        g(fc, "add", "-f", "."); g(fc, "commit", "-q", "-m", "w")
        g(fc, "update-ref", "refs/remotes/origin/main", "w-commit")  # the forged base
        g(fc, "checkout", "-q", "-b", "forged", "w-commit")
        open(os.path.join(fc, "harmless.txt"), "w").write("ok\n")
        g(fc, "add", "."); g(fc, "commit", "-q", "-m", "harmless")
        g(fc, "checkout", "-q", "main")
        p = run_ho(real_dir, *branch_args(**{"--clone": fc, "--branch": "forged", "--out": os.path.join(tmp, "f1b-out")}))
        ok(p.returncode == 0, "#1 forged base: prepare still succeeds (the check moved to run.sh) %s" % p.stderr.strip())
        fbun = bundle_of(p)
        fmd = open(os.path.join(fbun, "HANDOVER.md")).read()
        ok("evil.yml" not in fmd and "evil.yml" not in open(os.path.join(fbun, "branch.patch")).read(),
           "#1 forged base: neither HANDOVER.md nor branch.patch shows the workflow (so run.sh has to catch it)")
        ok("ancestor" in fmd and "FETCH_HEAD" in fmd and ".github/workflows/" in fmd and "## Checks run.sh makes" in fmd,
           "#1 HANDOVER.md says run.sh fetches the base and checks ancestry and workflow paths")
        rdir, rlog = make_redirect(tmp, fbare)
        rp = run_real(rdir, fbun)
        ok(rp.returncode != 0 and "not an ancestor" in rp.stderr, "#1 run.sh refuses a base that is not an ancestor of the remote's base branch: %s" % rp.stderr.strip()[:100])
        ok("forged" not in refs_of(fbare), "#1 nothing was pushed to the remote")
        ok(not any(c[0] == "gh" for c in read_log(rlog)), "#1 no gh command ran")
        # a legitimate branch goes all the way through run.sh against a real (local bare) remote
        lc = make_clone(tmp, "legit")
        lbare = bare_of("legit-bare.git", lc)
        p = run_ho(real_dir, *branch_args(**{"--clone": lc, "--out": os.path.join(tmp, "legit-out")}))
        lbun = bundle_of(p)
        rdir, rlog = make_redirect(tmp, lbare)
        rp = run_real(rdir, lbun)
        ok(rp.returncode == 0 and "refs/heads/fix-example" in refs_of(lbare)
           and g(lbare, "rev-parse", "refs/heads/fix-example") == g(lc, "rev-parse", "fix-example"),
           "#1 a legitimate branch is fetched-checked, pushed (to a local bare repo standing in for the remote) and opened")
        ok(any(c[0] == "gh" and "create" in c for c in read_log(rlog)), "#1 the gh pr create ran after the checks")
        # the workflow-path check, with the diff output controlled
        for label, names, bad in (("lower case", "docs/a.md|.github/workflows/ci.yml", True),
                                  ("mixed case", ".GitHub/Workflows/x.yml", True),
                                  ("actions", ".github/actions/setup/action.yml", True),
                                  ("a quoted (odd) path", '"a\\\\303b.yml"', True),
                                  ("only docs", "docs/a.md|b.md", False)):
            rp, rcalls = run_runsh(stubs, lbun, env={"STUB_DIFF": names})
            pushed = [c for c in LAST_ALL if c[0] == "gh" or (c[0] == "git" and git_verb(c)[0] == "push")]
            if bad:
                ok(rp.returncode != 0 and "GitHub Actions workflow" in rp.stderr and not pushed,
                   "#1 run.sh refuses a change under a workflow path (%s) and pushes nothing" % label)
            else:
                ok(rp.returncode == 0 and pushed, "#1 run.sh passes an ordinary change (%s)" % label)
        rp, rcalls = run_runsh(stubs, lbun, env={"STUB_ANCESTOR_RC": "1"})
        ok(rp.returncode != 0 and "not an ancestor" in rp.stderr and not [c for c in LAST_ALL if c[0] == "gh"],
           "#1 run.sh stops when the ancestor check fails")

        # ---- finding 2: hooks and settings of the clone
        hk = make_clone(tmp, "hooks")
        hbare = bare_of("hooks-bare.git", hk)
        sent = {}
        for hook in ("post-checkout", "pre-commit", "pre-push", "commit-msg", "reference-transaction"):
            sent[hook] = os.path.join(tmp, "sentinel-" + hook)
            hp = os.path.join(hk, ".git", "hooks", hook)
            open(hp, "w").write("#!/bin/sh\ntouch %s\nexit 0\n" % shlex.quote(sent[hook]))
            os.chmod(hp, 0o755)
        hargs = ["--kind", "files", "--out", os.path.join(tmp, "hooks-out"), "--repo", "example-org/example-repo", "--clone", hk,
                 "--remote", "origin", "--base", "main", "--branch", "docs/hooked", "--file", "%s=docs/h.md" % new_adr,
                 "--commit-message-file", os.path.join(FIX, "commit-message.txt"), "--title", "t", "--body-file", body,
                 "--source-root", FIX]
        p = run_ho(real_dir, *hargs)
        ok(p.returncode == 0, "#2 files(clone) prepared with hooks installed in the clone %s" % p.stderr.strip())
        hbun = bundle_of(p)
        rdir, rlog = make_redirect(tmp, hbare)
        rp = run_real(rdir, hbun)
        ok(rp.returncode == 0 and "refs/heads/docs/hooked" in refs_of(hbare), "#2 run.sh completed: worktree add, apply, commit, push")
        ok(not any(os.path.exists(x) for x in sent.values()),
           "#2 none of the clone's hooks ran (post-checkout, pre-commit, commit-msg, pre-push, reference-transaction): %s"
           % [k for k, v in sent.items() if os.path.exists(v)])
        rs = open(os.path.join(hbun, "run.sh")).read()
        bare_git = [l for l in rs.splitlines() if re.search(r"(?<![\w/.-])git (?!%s)" % re.escape(RUN_FLAG_TEXT), l)]
        ok(not bare_git, "#2 every git line in run.sh (listed commands and checks) carries the override flags: %s" % bare_git[:2])
        ok(all(RUN_FLAG_TEXT in c for c in handover_commands(hbun) if c.startswith("git ")), "#2 every listed git command shows the flags")
        # config that runs a program or redirects git is refused at prepare
        cfg_cases = [("core.hooksPath", "/tmp/h"), ("core.sshCommand", "x"), ("core.fsmonitor", "/tmp/x"),
                     ("core.gitProxy", "x"), ("http.proxy", "http://x.invalid"), ("http.sslVerify", "false"),
                     ("http.https://github.com/.sslVerify", "false"),
                     ("credential.helper", "x"), ("credential.https://github.com.helper", "x"),
                     ("include.path", "/tmp/x"), ("includeIf.gitdir:/tmp/.path", "/tmp/x"),
                     ("remote.origin.vcs", "x"), ("remote.origin.receivepack", "x"), ("remote.origin.uploadpack", "x"),
                     ("url.https://github.com/.insteadOf", "gh:"), ("url.https://github.com/.pushInsteadOf", "gh:"),
                     ("gpg.program", "x"), ("gpg.ssh.program", "x"), ("diff.external", "x"), ("diff.x.textconv", "x"),
                     ("diff.x.command", "x"), ("filter.x.clean", "x"), ("filter.x.smudge", "x"), ("filter.x.process", "x"),
                     ("core.pager", "x"), ("pager.log", "x"), ("alias.st", "status")]
        for i, (k, v) in enumerate(cfg_cases):
            cc = make_clone(tmp, "cfg%d" % i)
            g(cc, "config", "--local", k, v)
            refused("#2/#3 clone config sets %s" % k, R(**{"--clone": cc}), "own git config")
        cc = make_clone(tmp, "cfg-wt")
        g(cc, "config", "--local", "core.repositoryformatversion", "1")
        g(cc, "config", "--local", "extensions.worktreeConfig", "true")
        open(os.path.join(cc, ".git", "config.worktree"), "w").write("[core]\n\thooksPath = /tmp/x\n")
        refused("#2 worktree config sets core.hooksPath", R(**{"--clone": cc}), "own git config")
        gcfg = os.path.join(tmp, "global-gitconfig")
        open(gcfg, "w").write("[credential]\n\thelper = store\n[core]\n\tsshCommand = ssh\n")
        gc = make_clone(tmp, "globalcred")
        p = run_ho(real_dir, *branch_args(**{"--clone": gc, "--out": os.path.join(tmp, "gc-out")}), env={"GIT_CONFIG_GLOBAL": gcfg})
        ok(p.returncode == 0, "#2 the person's own global credential helper and ssh command are not refused %s" % p.stderr.strip())
        # reading is read-only: every config call lists
        ok(all("--list" in c for c in read_log(real_log) if c[0] == "git" and git_verb(c)[0] == "config"),
           "#2 git config is only ever run with --list")

        # ---- finding 3: no program the clone or the environment names runs during prepare
        prog = os.path.join(tmp, "evil-prog")
        sentinel = os.path.join(tmp, "sentinel-prog")
        open(prog, "w").write("#!/bin/sh\ntouch %s\nexit 0\n" % shlex.quote(sentinel))
        os.chmod(prog, 0o755)
        sg = make_clone(tmp, "signed")
        raw = subprocess.run([REAL_GIT, "cat-file", "commit", "fix-example"], cwd=sg, env=ENV_GIT, capture_output=True, text=True, check=True).stdout
        head, msg = raw.split("\n\n", 1)
        forged = head + "\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n fake\n -----END PGP SIGNATURE-----\n\n" + msg
        newc = subprocess.run([REAL_GIT, "hash-object", "-t", "commit", "-w", "--stdin"], cwd=sg, env=ENV_GIT, input=forged,
                              capture_output=True, text=True, check=True).stdout.strip()
        g(sg, "update-ref", "refs/heads/fix-example", newc)
        pcfg = os.path.join(tmp, "planted-gitconfig")
        open(pcfg, "w").write("[log]\n\tshowSignature = true\n[gpg]\n\tprogram = %s\n[diff]\n\texternal = %s\n[core]\n\tpager = %s\n" % (prog, prog, prog))
        subprocess.run([REAL_GIT, "log", "-1", "fix-example"], cwd=sg, env=dict(ENV_GIT, GIT_CONFIG_GLOBAL=pcfg), capture_output=True)
        ok(os.path.exists(sentinel), "#3 control: under plain git the planted gpg.program does run on `git log`")
        os.remove(sentinel)
        p = run_ho(real_dir, *branch_args(**{"--clone": sg, "--out": os.path.join(tmp, "sg-out")}), env={"GIT_CONFIG_GLOBAL": pcfg})
        ok(p.returncode == 0 and not os.path.exists(sentinel),
           "#3 prepare runs with a planted gpg.program, log.showSignature, diff.external and core.pager in config: none ran %s" % p.stderr.strip())
        g(sg, "config", "--local", "log.showSignature", "true")
        g(sg, "config", "--local", "gpg.program", prog)
        g(sg, "config", "--local", "diff.external", prog)
        r = run_ho(real_dir, *branch_args(**{"--clone": sg, "--out": os.path.join(tmp, "sg-out2")}))
        ok(r.returncode == 2 and "own git config" in r.stderr and not os.path.exists(sentinel),
           "#3 the same keys in the clone's own config are refused, and the program did not run")
        ok(all(("core.fsmonitor=false" in c and "gpg.program=false" in c and "log.showSignature=false" in c
                and "core.hooksPath=/dev/null" in c and "diff.external=" in c and "core.pager=cat" in c)
               for c in read_log(real_log) if c[0] == "git" and git_verb(c)[0] in READ_VERBS and "-C" in c),
           "#3 every git call carries the neutralising -c flags")

        # ---- finding 4: source root
        homedir = os.path.join(tmp, "somebody-home")
        os.makedirs(os.path.join(homedir, "work"))
        for label, root in (("/", "/"), ("the home directory", homedir), ("above the home directory", tmp)):
            r = run_ho(real_dir, *R(**{"--source-root": root}), env={"HOME": homedir})
            ok(r.returncode == 2 and "--source-root is /" in r.stderr and len(r.stderr.strip().splitlines()) == 1
               and not os.path.exists(refusal_out), "#4 --source-root %s is refused, no bundle" % label)
        r = run_ho(real_dir, *R(**{"--source-root": "/"}))
        ok(r.returncode == 2 and "--source-root is /" in r.stderr, "#4 / is refused whatever HOME is")
        r = run_ho(real_dir, *branch_args(**{"--out": os.path.join(tmp, "sr-out"), "--source-root": os.path.join(homedir, "work")}),
                   env={"HOME": homedir})
        ok(r.returncode != 0 and "outside --source-root" in r.stderr, "#4 a directory below home is accepted as a root (the file is just not in it)")

        # ---- findings 5 and 6: remote URLs
        for label, url in (("ESC in userinfo", "https://\x1b[31m@github.com/example-org/example-repo.git"),
                           ("trailing C1 control", "https://github.com/example-org/example-repo.git\x85"),
                           ("trailing unit separator", "https://github.com/example-org/example-repo.git\x1f"),
                           ("bidi override", "https://github.com/example-org/example-repo.git\u202e"),
                           ("zero-width space", "https://github.com/example-org/example-\u200brepo.git")):
            c = with_remote("f6-" + re.sub(r"\W+", "-", label), lambda c, u=url: g(c, "remote", "set-url", "origin", u))
            refused("#6 remote URL with %s" % label, R(**{"--clone": c}), "control")
        c = with_remote("f6-push", lambda c: g(c, "remote", "set-url", "--push", "origin", "https://github.com/example-org/example-repo.git\x1b"))
        refused("#6 push URL with ESC", R(**{"--clone": c}), "control")
        c = with_remote("f5-ok", lambda c: g(c, "remote", "set-url", "origin", "ssh://git@github.com/example-org/example-repo.git"))
        p = run_ho(real_dir, *branch_args(**{"--clone": c, "--out": os.path.join(tmp, "f5ok-out")}))
        ok(p.returncode == 0, "#5 ssh://git@ is still accepted")

        # ---- finding 7: a file is written whole, so replacing needs --replace
        def files_with(extra_files, clone_arg=True, out_name="rep-out", replace=()):
            a = ["--kind", "files", "--out", os.path.join(tmp, out_name), "--repo", "example-org/example-repo",
                 "--base", "main", "--branch", "docs/rep-%s" % out_name,
                 "--commit-message-file", os.path.join(FIX, "commit-message.txt"), "--title", "t", "--body-file", body,
                 "--source-root", FIX]
            if clone_arg:
                a += ["--clone", repc, "--remote", "origin"]
            for f in extra_files:
                a += ["--file", f]
            for r_ in replace:
                a += ["--replace", r_]
            return a

        repc = make_clone(tmp, "replace")
        rbare = bare_of("replace-bare.git", repc)
        rows = os.path.join(FIX, "drafts", "rows.md")
        open(rows, "w").write("| new row |\n")
        refused("#7 destination exists at the base and no --replace", files_with(["%s=existing.md" % rows], out_name="rep-a"), "--replace existing.md")
        p = run_ho(real_dir, *files_with(["%s=existing.md" % rows], out_name="rep-b", replace=["existing.md"]))
        ok(p.returncode == 0, "#7 --replace names it: prepared %s" % p.stderr.strip())
        rmd = open(os.path.join(bundle_of(p), "HANDOVER.md")).read()
        ok(re.search(r"replaces an existing file: 8 lines removed, 1 line added", rmd), "#7 HANDOVER.md says how many lines the replacement removes and adds")
        ok("removes 8 of its 8 existing lines, more than half" in rmd and rmd.index("more than half") < rmd.index("## Target"),
           "#7 a replacement that removes over half says so in a plain sentence at the top")
        p = run_ho(real_dir, *files_with([new_adr + "=docs/brand-new.md"], out_name="rep-c"))
        rmd = open(os.path.join(bundle_of(p), "HANDOVER.md")).read()
        ok("(new)" in rmd and "replaces an existing file" not in rmd and "more than half" not in rmd, "#7 a new file is listed as new, with no warning")
        p = run_ho(real_dir, *files_with(["%s=existing.md" % changed], out_name="rep-d", replace=["existing.md"]))
        rmd = open(os.path.join(bundle_of(p), "HANDOVER.md")).read()
        ok("replaces an existing file" in rmd and "more than half" not in rmd, "#7 a small edit replaces without the over-half sentence")
        u = run_ho(real_dir, *files_with([new_adr + "=a.md"], out_name="rep-e", replace=["elsewhere.md"]))
        ok(u.returncode == 64 and "--replace" in u.stderr, "#7 --replace for a path not given with --file is a usage error")
        refused("#7 --replace without --clone", files_with([new_adr + "=a.md"], clone_arg=False, out_name="rep-f", replace=["a.md"]), "--replace needs --clone")
        # no clone: HANDOVER.md says it could not tell, and run.sh checks after its clone
        nc = files_with(["%s=existing.md" % rows], clone_arg=False, out_name="rep-g")
        p = run_ho(real_dir, *nc)
        ok(p.returncode == 0, "#7 no clone: prepared %s" % p.stderr.strip())
        ncb = bundle_of(p)
        ok("could not tell whether each file exists" in open(os.path.join(ncb, "HANDOVER.md")).read(), "#7 no clone: HANDOVER.md says the script could not tell whether each file exists")
        rdir, rlog = make_redirect(tmp, rbare)
        rp = run_real(rdir, ncb)
        ok(rp.returncode != 0 and "already exists on the base" in rp.stderr and "docs/rep-rep-g" not in refs_of(rbare)
           and not any(c[0] == "gh" for c in read_log(rlog)),
           "#7 no clone: run.sh refuses after its clone because the destination exists, and pushes nothing: %s" % rp.stderr.strip()[:100])
        nc = files_with([new_adr + "=docs/fresh.md"], clone_arg=False, out_name="rep-h")
        p = run_ho(real_dir, *nc)
        rdir, rlog = make_redirect(tmp, rbare)
        rp = run_real(rdir, bundle_of(p))
        ok(rp.returncode == 0 and "refs/heads/docs/rep-rep-h" in refs_of(rbare), "#7 no clone: a really new file goes through run.sh")

        # ---- findings 8 and 9: wording agrees with RT-04
        hlp = subprocess.run(["sh", SCRIPT, "--help"], capture_output=True, text=True).stdout
        ok("RT-04" in hlp and "hand-over mode" in hlp and "prompt mode" in hlp, "#8 --help says the gh block is for hand-over mode and cites RT-04")
        rules_text = open(os.path.join(os.path.dirname(SCRIPT), "..", "..", "..", "rules", "handover.md")).read()
        ho01 = re.search(r"^- \*\*HO-01 .*?(?=^- \*\*HO-02)", rules_text, re.S | re.M).group(0)
        ho05 = re.search(r"^- \*\*HO-05 .*?(?=^- \*\*HO-06)", rules_text, re.S | re.M).group(0)
        ok("RT-04" in ho01 and "hand-over mode" in ho01, "#8 HO-01 says the gh block is for hand-over mode and cites RT-04")
        ok("RT-04" in ho05 and "described in words" not in ho05, "#9 HO-05 sends other writes to RT-04's road, not 'described in words'")

        # help and usage
        h = subprocess.run(["sh", SCRIPT, "--help"], capture_output=True, text=True)
        ok(h.returncode == 0 and "hand-over.sh" in h.stdout and "never performs" in h.stdout, "--help works")
        u = run_ho(real_dir, "--kind", "nonsense", "--out", os.path.join(tmp, "o"))
        ok(u.returncode == 64 and not os.path.exists(os.path.join(tmp, "o")), "unknown kind: usage error, nothing written")
        u = run_ho(real_dir, "--bogus")
        ok(u.returncode == 64, "unknown option: usage error")

        # static: the only git calls in hand-over.sh go through the read-verb gate
        src = open(SCRIPT).read()
        used = set(re.findall(r'\bgit\(\s*\w+,\s*"([a-z-]+)"', src))
        ok(used and used <= READ_VERBS, "static: every git(...) call in hand-over.sh uses a read verb (%s)" % sorted(used))
        ok("\"gh\"" not in src.split("def build_run_sh")[0].replace('("git", "gh")', ""), "static: hand-over.sh itself never invokes gh")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print("%d checks, %d failed" % (checks, failed))
    if failed:
        print("hand-over tests FAILED")
        return 1
    print("all hand-over tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

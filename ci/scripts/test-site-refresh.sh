#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "test-site-refresh: python3 missing"; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
"""Tests for publish/site-refresh.sh (v0.9 component 5, "additive publishing").

Offline. The "remote" is a local bare repository in a temp directory; the
generator is a stub (ci/fixtures/site-refresh/stub-generator.sh, selected
with LQ_SITE_REFRESH_GENERATOR) that records the arguments it was called
with and writes a canned build. Nothing here can reach GitHub, and the only
push that can happen is to that bare repository. Properties under test:

  - the first-run configuration defaults to SELECT=all and PUBLISH=no, and
    the generator is called with --select all;
  - --keep-from is passed when a published tree is available, and the tree
    it points at holds what the branch holds;
  - CLEARANCE in site.conf reaches the generator as --clearance;
  - a build missing a published item or round stops before any push, with
    counts and no item names, and the remote is untouched;
  - a superset build is pushed only when PUBLISH=yes, and everything that was
    published is still on the branch afterwards;
  - PUBLISH=no and --dry-run never push (a pre-receive hook counts pushes);
  - PUBLISH=yes without a published branch stops;
  - the branch moving during the run stops the push;
  - the refresh refuses to run inside an agent session, by the environment
    AND by the parent-process chain (a fake process table, through the
    test-only seam; no real agent is involved);
  - the generator override is a test seam: ignored without the test's own
    variable, and never when PUBLISH=yes.

The generator under test is the stub installed as a fake plugin root's
skills/triage/scripts/publish-site.sh (site.conf PLUGIN_ROOT). `ps` is a
harness stub on PATH reporting a clean chain, so the suite also runs inside
an agent session; the ancestor checks use the script's own fake-table seam.

Run from the repo root: sh ci/scripts/test-site-refresh.sh
"""

import os
import shutil
import subprocess
import sys
import tempfile

SCRIPT = os.path.abspath("publish/site-refresh.sh")
STUB = os.path.abspath("ci/fixtures/site-refresh/stub-generator.sh")
checks = 0
failed = 0


def ok(cond, label):
    global checks, failed
    checks += 1
    print(("  ok   %s" if cond else "  FAIL %s") % label)
    if not cond:
        failed += 1


def sh(cmd, cwd=None, env=None):
    p = subprocess.run(cmd, shell=True, cwd=cwd, capture_output=True, text=True, env=env)
    return p.returncode, p.stdout.strip(), p.stderr.strip()


def git_env():
    e = dict(os.environ)
    e.update(GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.test", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.test",
             GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null")
    return e


def write(path, text="x\n"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        fh.write(text)


class World:
    """A temp HOME, a bare 'remote' seeded with a published branch, a stub generator."""

    def __init__(self, with_branch=True):
        self.root = tempfile.mkdtemp(prefix="sr-")
        self.home = os.path.join(self.root, "home")
        self.remote = os.path.join(self.root, "remote.git")
        self.pushes = os.path.join(self.root, "pushes.log")
        self.args_log = os.path.join(self.root, "args.log")
        self.canned = os.path.join(self.root, "canned")
        os.makedirs(self.home)
        self.plugin = os.path.join(self.root, "plugin")
        gen = os.path.join(self.plugin, "skills", "triage", "scripts", "publish-site.sh")
        os.makedirs(os.path.dirname(gen))
        shutil.copy(STUB, gen)
        self.generator = gen
        self.fakebin = os.path.join(self.root, "fakebin")
        write(os.path.join(self.fakebin, "ps"), "#!/bin/sh\necho '1 launchd'\n")
        os.chmod(os.path.join(self.fakebin, "ps"), 0o755)
        # a store so CACHES resolves
        os.makedirs(os.path.join(self.home, ".codex/plugins/data/lq-maintainer-lq-maintainer-agent"))
        env = git_env()
        sh("git init --quiet --bare -b gh-pages %s" % self.remote, env=env)
        hook = os.path.join(self.remote, "hooks", "pre-receive")
        write(hook, '#!/bin/sh\necho push >> "%s"\nexit 0\n' % self.pushes)
        os.chmod(hook, 0o755)
        if with_branch:
            seed = os.path.join(self.root, "seed")
            sh("git clone --quiet %s %s" % (self.remote, seed), env=env)
            sh("git checkout --quiet -b gh-pages", cwd=seed, env=env)
            for p in ("pr-1/aaaaaaaaaaaa/receipt.md", "pr-2/bbbbbbbbbbbb/receipt.md", "pr-2/cccccccccccc/receipt.md", "issue-9/issue/receipt.md"):
                write(os.path.join(seed, p), "published earlier\n")
            write(os.path.join(seed, "index.html"), "old index\n")
            sh("git add -A && git commit --quiet -m seed && git push --quiet origin gh-pages", cwd=seed, env=env)
            shutil.rmtree(seed)
            if os.path.exists(self.pushes):
                os.remove(self.pushes)  # the seed push does not count
        # the stub's canned build: new work only
        for p in ("pr-1/aaaaaaaaaaaa/receipt.md", "pr-7/dddddddddddd/receipt.md"):
            write(os.path.join(self.canned, p), "regenerated\n")
        write(os.path.join(self.canned, "index.html"), "new index\n")

    def conf(self, **kv):
        d = dict(PLUGIN_ROOT=self.plugin, CACHES="", COMMUNITY_REPO="LegalQuants/lq-ai-community", PAGES_BRANCH="gh-pages",
                 SELECT="all", ALLOW_SECURITY="", PUBLISH="no", WORKDIR=os.path.join(self.home, ".lq-maintainer", "site"))
        d.update(kv)
        os.makedirs(os.path.join(self.home, ".lq-maintainer"), exist_ok=True)
        with open(os.path.join(self.home, ".lq-maintainer", "site.conf"), "w") as fh:
            for k, v in d.items():
                fh.write('%s="%s"\n' % (k, v))

    def run(self, args=(), stub_mode="fresh", extra_env=None):
        e = {k: v for k, v in os.environ.items()
             if not (k.startswith("CLAUDE") or k.startswith("PLUGIN") or k.startswith("CODEX") or k.startswith("LQ_"))}
        e.update(git_env())
        e.update(HOME=self.home, LQ_SITE_REFRESH_REMOTE=self.remote, PATH=self.fakebin + os.pathsep + e.get("PATH", ""),
                 STUB_ARGS_LOG=self.args_log, STUB_CANNED=self.canned, STUB_MODE=stub_mode)
        if extra_env:
            e.update(extra_env)
        if os.path.exists(self.args_log):
            os.remove(self.args_log)
        p = subprocess.run(["sh", SCRIPT] + list(args), capture_output=True, text=True, env=e)
        return p.returncode, p.stdout, p.stderr

    def stub_args(self):
        if not os.path.exists(self.args_log):
            return None
        return open(self.args_log).read().split()

    def push_count(self):
        return len(open(self.pushes).read().split()) if os.path.exists(self.pushes) else 0

    def branch_head(self):
        return sh("git --git-dir=%s rev-parse refs/heads/gh-pages" % self.remote)[1]

    def branch_files(self):
        rc, out, _ = sh("git --git-dir=%s ls-tree -r --name-only refs/heads/gh-pages" % self.remote)
        return set(out.splitlines())

    def clean(self):
        shutil.rmtree(self.root, ignore_errors=True)


def main():
    print("first run and defaults")
    w = World()
    # No configuration yet, so the plugin root is the real one: use the test seam (PUBLISH=no).
    rc, out, err = w.run(extra_env={"LQ_SITE_REFRESH_GENERATOR": w.generator, "LQ_SITE_REFRESH_TEST_SEAM": "1"})
    cfg = open(os.path.join(w.home, ".lq-maintainer", "site.conf")).read()
    ok(rc == 0, "first run with no configuration exits 0 (exit %d: %s)" % (rc, err.splitlines()[-1] if err else ""))
    ok('SELECT="all"' in cfg and 'PUBLISH="no"' in cfg and "CLEARANCE=" in cfg and "ARCHIVE_ROOT=" in cfg,
       "default configuration: SELECT=all, PUBLISH=no, CLEARANCE and ARCHIVE_ROOT keys present")
    a = w.stub_args()
    ok(a is not None and a[a.index("--select") + 1] == "all", "the generator is called with --select all")
    ok("--keep-from" not in a and "--clearance" not in a, "PUBLISH=no with no checkout: no network work, no --keep-from; no clearance unless configured")
    ok(w.push_count() == 0 and w.branch_head() != "", "nothing pushed")
    ok(not os.path.exists(os.path.join(w.home, ".lq-maintainer", "site", "repo")), "no clone made (no network work with PUBLISH=no)")

    print("--keep-from and CLEARANCE")
    w.conf(PUBLISH="no", CLEARANCE="/tmp/clearance-file.txt")
    rc, out, err = w.run(["--dry-run"], stub_mode="superset")
    a = w.stub_args()
    ok(rc == 0, "--dry-run with a superset build exits 0 (exit %d: %s)" % (rc, err.splitlines()[-1] if err else ""))
    ok(a is not None and "--keep-from" in a, "--dry-run fetches the published branch and passes --keep-from")
    kept = a[a.index("--keep-from") + 1] if a and "--keep-from" in a else ""
    ok(a is not None and a[a.index("--clearance") + 1] == "/tmp/clearance-file.txt", "CLEARANCE reaches the generator as --clearance")
    ok(os.path.isfile(os.path.join(kept, "pr-2", "bbbbbbbbbbbb", "receipt.md")) and not os.path.exists(os.path.join(kept, ".git")),
       "the --keep-from tree is the published branch's tree, without .git")
    ok(w.push_count() == 0, "--dry-run does not push")
    # now there is a checkout: a plain PUBLISH=no run passes --keep-from with no network
    shutil.move(w.remote, w.remote + ".away")
    rc, out, err = w.run(stub_mode="superset")
    ok(rc == 0 and "--keep-from" in (w.stub_args() or []), "PUBLISH=no with an existing checkout passes --keep-from without touching the remote")
    shutil.move(w.remote + ".away", w.remote)
    w.clean()

    print("a build that would lose published records stops")
    w = World()
    w.conf(PUBLISH="yes")
    head0 = w.branch_head()
    rc, out, err = w.run(stub_mode="fresh")
    ok(rc == 1, "PUBLISH=yes, build missing published items: exit 1")
    ok("missing 2 item director" in err and "and 3 round" in err, "the message gives counts (%s)" % err.splitlines()[-1][:120])
    ok("pr-2" not in err and "issue-9" not in err, "the message names no item")
    ok(w.push_count() == 0 and w.branch_head() == head0, "nothing pushed; the remote branch is untouched")
    ok(os.path.isfile(os.path.join(w.home, ".lq-maintainer", "site", "build", "index.html")), "the build is left in place to read")
    ok("--keep-from" in (w.stub_args() or []), "--keep-from was passed")

    print("a superset build is pushed only when PUBLISH=yes")
    w.conf(PUBLISH="no")
    rc, out, err = w.run(stub_mode="superset")
    ok(rc == 0 and w.push_count() == 0 and w.branch_head() == head0, "PUBLISH=no: superset build generated, nothing pushed, remote untouched")
    ok("not pushed" in out, "it says it did not push")
    w.conf(PUBLISH="yes")
    rc, out, err = w.run(stub_mode="superset")
    ok(rc == 0 and w.push_count() == 1 and w.branch_head() != head0, "PUBLISH=yes: superset build pushed once (exit %d: %s)" % (rc, err.splitlines()[-1] if err else ""))
    files = w.branch_files()
    ok({"pr-1/aaaaaaaaaaaa/receipt.md", "pr-2/bbbbbbbbbbbb/receipt.md", "pr-2/cccccccccccc/receipt.md", "issue-9/issue/receipt.md",
        "pr-7/dddddddddddd/receipt.md", ".nojekyll", "README.md"} <= files,
       "everything published earlier is still on the branch, and the new item is added")
    rc, out, err = w.run(["--dry-run"], stub_mode="fresh")
    ok(rc == 1 and w.push_count() == 1, "--dry-run with a lossy build stops too, and pushes nothing")
    w.clean()

    print("other stops")
    w = World(with_branch=False)
    w.conf(PUBLISH="yes")
    rc, out, err = w.run(stub_mode="superset")
    ok(rc == 1 and "does not exist" in err and w.push_count() == 0, "PUBLISH=yes with no published branch: stop, nothing pushed")
    w.clean()
    w = World()
    w.conf(PUBLISH="yes")
    mover = os.path.join(w.root, "mover.sh")
    write(mover, '#!/bin/sh\nsh "%s" "$@"\ncd "%s" && git clone --quiet "%s" m && cd m && git checkout --quiet gh-pages && echo more > moved.txt && git add -A && git commit --quiet -m moved && git push --quiet origin gh-pages\n' % (STUB, w.root, w.remote))
    shutil.copy(mover, w.generator)
    rc, out, err = w.run(stub_mode="superset")
    ok(rc == 1 and "changed" in err and w.push_count() == 1, "the branch moving during the run stops the push (only the mover's push happened)")
    w.clean()
    w = World()
    w.conf(PUBLISH="no")
    rc, out, err = w.run(extra_env={"CLAUDE_PLUGIN_DATA": "/x"})
    ok(rc == 2 and "agent session" in err, "refuses to run inside an agent session")
    rc, out, err = w.run(["--plan"], extra_env={"CLAUDE_PLUGIN_DATA": "/x"})
    ok(rc == 0 and "--keep-from" in out and "compare" in out, "--plan prints the additive steps and runs nothing")
    ok(w.stub_args() is None, "--plan did not call the generator")
    w.clean()

    print("the parent-process chain (a fake process table)")
    w = World()
    w.conf(PUBLISH="no")
    seam = {"LQ_SITE_REFRESH_TEST_SEAM": "1", "LQ_SITE_REFRESH_PS_START": "100"}

    def table(*rows):
        path = os.path.join(w.root, "ps-table")
        write(path, "".join(r + "\n" for r in rows))
        return dict(seam, LQ_SITE_REFRESH_PS_TABLE=path)

    rc, out, err = w.run(extra_env=table("100 99 sh", "99 50 /usr/local/bin/claude", "50 1 launchd"))
    ok(rc == 2 and "ancestor" in err and w.stub_args() is None, "a Claude Code ancestor refuses, with no environment variable set")
    rc, out, err = w.run(extra_env=table("100 99 sh", "99 50 node", "50 40 /Applications/Codex.app/Contents/MacOS/codex", "40 1 launchd"))
    ok(rc == 2 and "ancestor" in err, "a Codex ancestor several steps up refuses")
    rc, out, err = w.run(["--install-launchd"], extra_env=table("100 99 sh", "99 1 claude"))
    ok(rc == 2 and "ancestor" in err, "every mode but --plan is refused")
    rc, out, err = w.run(["--plan"], extra_env=table("100 99 sh", "99 1 claude"))
    ok(rc == 0, "--plan is not refused by the ancestor check")
    rc, out, err = w.run(extra_env=table("100 99 sh", "99 50 zsh", "50 1 launchd"))
    ok(rc == 0 and w.stub_args() is not None, "a chain of shells ending at launchd runs")
    rc, out, err = w.run(extra_env=table("100 99 sh"))
    log = open(os.path.join(w.home, ".lq-maintainer", "logs", "site-refresh.log")).read()
    ok(rc == 0 and "parent-process check could not run" in log, "an unreadable chain does not refuse; one line is logged")
    chain = [("%d %d sh" % (100 + k, 101 + k)) for k in range(30)] + ["130 1 claude"]
    rc, out, err = w.run(extra_env=table(*chain))
    ok(rc == 0, "the walk stops after 25 steps (an agent 31 steps up is not reached)")
    rc, out, err = w.run(extra_env={"LQ_SITE_REFRESH_PS_TABLE": os.path.join(w.root, "ps-table"), "LQ_SITE_REFRESH_PS_START": "100"})
    ok(rc == 0, "the fake table is ignored without the test's own variable (the harness ps stub reports a clean chain)")
    w.conf(PUBLISH="yes")
    rc, out, err = w.run(stub_mode="superset", extra_env=table("100 99 sh", "99 1 claude"))
    ok(rc == 0, "the fake table is ignored when PUBLISH=yes (a real ps answered, not the table)")
    w.clean()

    print("the generator override is a test seam")
    w = World()
    flag = os.path.join(w.root, "seam-ran")
    other = os.path.join(w.root, "other-gen.sh")
    write(other, '#!/bin/sh\ntouch "%s"\nsh "%s" "$@"\n' % (flag, STUB))
    w.conf(PUBLISH="no")
    rc, out, err = w.run(extra_env={"LQ_SITE_REFRESH_GENERATOR": other})
    ok(rc == 0 and not os.path.exists(flag) and w.stub_args() is not None, "ignored without LQ_SITE_REFRESH_TEST_SEAM")
    rc, out, err = w.run(extra_env={"LQ_SITE_REFRESH_GENERATOR": other, "LQ_SITE_REFRESH_TEST_SEAM": "1"})
    ok(rc == 0 and os.path.exists(flag), "honoured with the test's own variable and PUBLISH=no")
    os.remove(flag)
    w.conf(PUBLISH="yes")
    head0 = w.branch_head()
    rc, out, err = w.run(stub_mode="superset", extra_env={"LQ_SITE_REFRESH_GENERATOR": other, "LQ_SITE_REFRESH_TEST_SEAM": "1"})
    ok(not os.path.exists(flag) and w.stub_args() is not None, "never honoured when PUBLISH=yes, even with the test variable")
    w.clean()

    print("\n%d checks, %d failed" % (checks, failed))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

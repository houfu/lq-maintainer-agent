#!/bin/sh
''''command -v python3 >/dev/null 2>&1 || { echo "hand-over: refused: python3 missing (fail-closed)" >&2; exit 1; } # '''
''''exec python3 "$0" "$@" # '''
HELP = """lq-maintainer-agent -- skills/triage/scripts/hand-over.sh

Prepares a write as a bundle a person can inspect, plus ONE command for
that person to run. It never performs the write (rules/handover.md HO-01,
HO-02). It is the road for a review session in hand-over mode, where `git
push` and every `gh` write are blocked; in Claude Code prompt mode a `gh`
write sits behind a permission prompt instead (rules/runtime.md RT-04). The
script itself only reads: `git` read verbs (rev-parse, rev-list, show-ref,
merge-base, cat-file, remote get-url, config --local|--worktree --list -z,
log, diff --name-only, format-patch to a file) and no `gh` at all. Every
git call it makes has the clone's hooks, fsmonitor, gpg program, external
diff and pager switched off. It writes only inside its own output
directory, which may not be inside any git work tree or inside --clone.

Usage:
  hand-over.sh --kind branch  --out DIR --repo OWNER/NAME --clone DIR
               --remote NAME --branch NAME --base NAME
               --title TEXT --body-file FILE --source-root DIR
  hand-over.sh --kind files   --out DIR --repo OWNER/NAME [--clone DIR
               --remote NAME] --base NAME --branch NEWNAME
               --file SRC=DEST-PATH (repeat) [--replace DEST-PATH (repeat)]
               --commit-message-file FILE
               --title TEXT --body-file FILE --source-root DIR
  hand-over.sh --kind label   --out DIR --repo OWNER/NAME --item pr|issue
               --number N --label NAME --action add|remove
  hand-over.sh --kind comment --out DIR --repo OWNER/NAME --item pr|issue
               --number N --body-file FILE --source-root DIR

  --source-root DIR is required whenever a file is given (--file,
  --body-file, --commit-message-file). Each such file must be a regular
  file, not a symlink, whose real path lies under DIR. DIR may not be /,
  the home directory, or a directory above it.

  branch   an existing local branch is ready to push and open as a pull
           request. The push names the exact commit that was inspected.
  files    drafted files that are on no branch yet. They become one commit
           on a new branch (a worktree of --clone, pinned to the base
           commit read now; or, with no --clone, a fresh clone made by
           run.sh), pushed, then opened as a pull request. Each file is
           written whole. With --clone, a destination that already exists at
           the base commit is refused unless the same path is also named with
           --replace (HANDOVER.md then says how many lines the replacement
           removes and adds, and warns when it removes over half). Without a
           clone the script cannot tell whether a file exists: HANDOVER.md
           says so, and run.sh refuses after its clone if one does.
           --replace needs --clone.
  label    add or remove one label on one issue or pull request.
  comment  post a prepared comment file to an issue or pull request.

Output: <out>/<UTC timestamp>-<slug>/ holding HANDOVER.md (what it is,
target, every file with size and sha256, the right the person needs, every
command verbatim, how to undo, the one command), run.sh (set -eu; only git
and gh commands, each echoed first, every git line run with the clone's
hooks, fsmonitor, ssh command, proxy and TLS settings overridden; first
re-reads the remote's push URLs and refuses unless they equal those
recorded; then refuses if a payload file no longer matches its recorded
sha256; then, before it pushes or creates anything, fetches the base branch
from the checked push URL and refuses unless the recorded base commit is an
ancestor of what it fetched, and refuses if any file changed between that
base and the commit to push is under .github/workflows/ or
.github/actions/) and the payload files.
HANDOVER.md also shows the text that will be published (patch, body,
comment, commit message; 400 lines at most each, control characters shown
as escapes). The last two lines printed are `run.sh sha256: <hex>` and
`sh <bundle>/run.sh`; nothing is run.

Refuses (exit 2, one line, no bundle left behind): the remote does not
exist in the clone; the remote's fetch URL or ANY push URL is not
github.com (https, ssh://git@ or git@ form, default port) or does not name
--repo; a file input is a symlink, not a regular file, or outside
--source-root, or --source-root is /, the home directory or above it; a
change touches .github/workflows/ or .github/actions/; the clone's own git
config sets a program or redirect (core.hooksPath, core.sshCommand,
core.fsmonitor, core.gitProxy, core.pager, http.*, credential helper,
include/includeIf, remote.<n>.vcs|receivepack|uploadpack|proxy,
url.*.insteadOf|pushInsteadOf, gpg.*, diff.external, diff textconv or
command, filter clean|smudge|process, pager.*, alias.*); a remote URL
carries userinfo (a token or password) or a control character;
an argument holds a control, bidi or invisible character; --out is inside
a git work tree or inside --clone; the bundle directory already exists; the branch does
not exist; the branch has no commits ahead of base; a payload file is
missing or empty; a branch, remote or label name has anything outside
[A-Za-z0-9._/-] (or starts with "-", holds "..", ends in "/" or ".lock");
a force push or a delete is asked for (never supported); the base is a
tag; the branch would not fast-forward the remote's copy; a drafted
file's destination path is unsafe.

Exit: 0 bundle prepared; 2 refused; 64 usage error; 1 internal error.
Env: HANDOVER_NOW=YYYYmmddTHHMMSSZ fixes the timestamp (tests); any other
form is a usage error.
"""
import difflib
import hashlib
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
from datetime import datetime, timezone

# The only git verbs this script may run. Every one is a read.
GIT_READ_VERBS = {
    "rev-parse", "rev-list", "show-ref", "merge-base", "cat-file", "log",
    "diff", "format-patch", "remote", "config",
}
# Every git call this script makes carries these, so a program the clone's
# config names (fsmonitor, gpg, external diff, pager, hooks) is never run.
PREPARE_FLAGS = [
    "-c", "core.fsmonitor=false", "-c", "gpg.program=false",
    "-c", "log.showSignature=false", "-c", "core.hooksPath=/dev/null",
    "-c", "diff.external=", "-c", "core.pager=cat",
    "-c", "protocol.ext.allow=never",
]
# Every git line run.sh runs carries these: the person's own machine must not
# run the clone's hooks or follow the clone's ssh, proxy or TLS settings. The
# person's global credential helper is left alone so the push can sign in.
RUN_FLAGS = [
    "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
    "-c", "core.sshCommand=ssh", "-c", "http.sslVerify=true",
    "-c", "http.proxy=", "-c", "protocol.ext.allow=never",
]
# Local (clone) config keys that run a program or redirect git; the clone is
# refused when its own config holds one. Matched on the lower-cased key.
CONFIG_REFUSED = re.compile(
    r"^(?:core\.(?:hookspath|sshcommand|fsmonitor|gitproxy|pager|askpass|alternaterefscommand)"
    r"|diff\.external|diff\..+\.(?:textconv|command)"
    r"|filter\..+\.(?:clean|smudge|process)|merge\..+\.driver"
    r"|pager\..*|alias\..*|gpg\..*|http\..*|credential\.(?:.*\.)?helper"
    r"|include\..*|includeif\..*"
    r"|remote\..+\.(?:vcs|receivepack|uploadpack|proxy)"
    r"|url\..+\.(?:insteadof|pushinsteadof))\Z")
# C0, DEL, C1, bidi controls, zero-width / invisible format characters,
# U+2028 and U+2029.
BAD_CHARS = re.compile(
    "[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069"
    "\u200b-\u200d\u2060\ufeff\u2028\u2029]")
SHOW_LINES = 400
WORKFLOW_MSG = "this change adds or edits a GitHub Actions workflow; a person makes that change by hand"
NAME_OK = re.compile(r"^[A-Za-z0-9._/-]+$")
REPO_OK = re.compile(r"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")
SHA_OK = re.compile(r"^[0-9a-f]{40}$")
FORBIDDEN_FLAGS = {
    "--force", "-f", "--force-with-lease", "--force-if-includes", "--delete",
    "-d", "--mirror", "--prune", "--no-verify",
}


class Refuse(Exception):
    pass


class Usage(Exception):
    pass


def git(clone, verb, *args, binary=False):
    """Run one git READ command in `clone`. Anything else is a bug."""
    if verb not in GIT_READ_VERBS:
        raise RuntimeError("hand-over bug: git %s is not a read verb" % verb)
    if verb == "remote" and (not args or args[0] != "get-url"):
        raise RuntimeError("hand-over bug: only `git remote get-url` is allowed")
    if verb == "diff" and "--name-only" not in args:
        raise RuntimeError("hand-over bug: only `git diff --name-only` is used")
    if verb == "config" and not (len(args) == 3 and args[0] in ("--local", "--worktree")
                                 and args[1:] == ("--list", "-z")):
        raise RuntimeError("hand-over bug: only `git config --local|--worktree --list -z` is allowed")
    extra = []
    if verb in ("log", "diff", "format-patch"):
        extra = ["--no-show-signature", "--no-ext-diff", "--no-textconv"]
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_OPTIONAL_LOCKS="0")
    for k in ("GIT_EXTERNAL_DIFF", "GIT_PAGER", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT"):
        env.pop(k, None)
    p = subprocess.run(["git"] + PREPARE_FLAGS + ["-C", clone, verb] + extra + list(args),
                       capture_output=True, env=env)
    if binary:
        return p.returncode, p.stdout
    return p.returncode, p.stdout.decode("utf-8", "replace").strip()


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def vis(text):
    """Show control, bidi and invisible characters as visible escapes.
    Newline and tab stay; every other line separator is escaped."""
    def esc(m):
        c = ord(m.group(0))
        return "\\x%02x" % c if c <= 0xFF else "\\u%04x" % c
    return BAD_CHARS.sub(lambda m: m.group(0) if m.group(0) in "\n\t" else esc(m), text)


def one_line(s, limit=100):
    s = vis(s.replace("\n", " ").replace("\t", " ")).strip()
    return s if len(s) <= limit else s[: limit - 1] + "..."


def fence_for(*texts):
    longest = 2
    for t in texts:
        for m in re.finditer(r"`+", t):
            longest = max(longest, len(m.group(0)))
    return "`" * (longest + 1)


def check_name(value, what):
    if not value or not NAME_OK.match(value):
        raise Refuse("%s has characters outside [A-Za-z0-9._/-]" % what)
    if value.startswith("-") or value.startswith("/") or ".." in value \
            or value.endswith("/") or value.endswith(".lock") or "//" in value:
        raise Refuse("%s is not a safe name" % what)


def check_remote_name(value):
    if not value or not re.match(r"^[A-Za-z0-9._-]+$", value) or value.startswith("-") \
            or ".." in value:
        raise Refuse("remote name has characters outside [A-Za-z0-9._-]")


def check_repo(value):
    if not value or not REPO_OK.match(value):
        raise Refuse("--repo must be OWNER/NAME")


def read_payload(path, what, root):
    try:
        st = os.lstat(path) if path else None
    except OSError:
        st = None
    if st is None:
        raise Refuse("%s is missing: %s" % (what, one_line(path or "(not given)", 60)))
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise Refuse("%s is a symlink or not a regular file" % what)
    real, base = os.path.realpath(path), os.path.realpath(root)
    if os.path.commonpath([real, base]) != base:
        raise Refuse("%s is outside --source-root" % what)
    with open(path, "rb") as f:
        data = f.read()
    if not data.strip():
        raise Refuse("%s is empty" % what)
    return data


_ON = r"([A-Za-z0-9._-]+/[A-Za-z0-9._-]+?)(?:\.git)?/?\Z"
_URL_FORMS = (  # (pattern, default port or None when the form has no port)
    (re.compile(r"^https://github\.com(?::(\d*))?/" + _ON, re.I), "443"),
    (re.compile(r"^ssh://(?:git@)?github\.com(?::(\d*))?/" + _ON, re.I), "22"),
    (re.compile(r"^(?:git@)?github\.com:" + _ON, re.I), None),
)


def url_names_repo(url, repo):
    """True when `url` is a github.com URL (https, ssh://git@ or git@host:)
    on the default port that names exactly `repo`."""
    u = url
    if BAD_CHARS.search(u):
        raise Refuse("a remote URL contains a control, bidi or invisible character")
    userinfo_msg = "a remote URL embeds userinfo (a credential or token); remove it first"
    m = re.match(r"^([A-Za-z][A-Za-z0-9+.-]*)://([^/?#\\]*)", u)
    if m and "@" in m.group(2):
        # the only userinfo allowed is the plain `git@` of an ssh:// URL
        if not (m.group(1).lower() == "ssh" and re.match(r"^git@[^@]*\Z", m.group(2))):
            raise Refuse(userinfo_msg)
    elif not m and re.match(r"^[^/:@]+@[^/:]+:", u) and not u.startswith("git@"):
        raise Refuse(userinfo_msg)
    for rx, default_port in _URL_FORMS:
        m = rx.match(u)
        if not m:
            continue
        if default_port is not None:
            port = m.group(1)
            if port is not None and port != default_port:
                return False
        return m.group(m.lastindex).lower() == repo.lower()
    return False


def strip_userinfo(url):
    return re.sub(r"^([A-Za-z][A-Za-z0-9+.-]*://)[^/@]*@", r"\1", url.strip())


def parse_args(argv):
    opts = {"file": [], "replace": []}
    value_flags = {
        "--kind", "--out", "--repo", "--clone", "--remote", "--branch", "--base",
        "--title", "--body-file", "--file", "--commit-message-file", "--item",
        "--number", "--label", "--action", "--source-root", "--replace",
    }
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("-h", "--help"):
            print(HELP)
            sys.exit(0)
        name, eq, val = a.partition("=")
        if a in FORBIDDEN_FLAGS or name in FORBIDDEN_FLAGS:
            raise Refuse("force pushes and deletes are never supported")
        if name not in value_flags:
            raise Usage("unknown option %s" % one_line(a, 40))
        if not eq:
            i += 1
            if i >= len(argv):
                raise Usage("%s needs a value" % name)
            val = argv[i]
        if BAD_CHARS.search(val):
            raise Refuse("an argument contains a control, bidi or invisible character")
        key = name[2:].replace("-", "_")
        if key in ("file", "replace"):
            opts[key].append(val)
        else:
            opts[key] = val
        i += 1
    return opts


def check_source_root(root):
    """`/`, the home directory and anything above it would make almost any
    file on the machine eligible as a payload."""
    real = os.path.realpath(root)
    homes = {os.path.realpath(os.path.expanduser("~"))}
    try:
        import pwd
        homes.add(os.path.realpath(pwd.getpwuid(os.getuid()).pw_dir))
    except Exception:
        pass
    for h in homes:
        if real == os.sep or h == real or h.startswith(real.rstrip(os.sep) + os.sep):
            raise Refuse("--source-root is / or a home directory or above one; name the directory the files are in")


def need(opts, *keys):
    for k in keys:
        if not opts.get(k):
            raise Usage("--%s is required" % k.replace("_", "-"))
    if any(opts.get(k) for k in ("file", "body_file", "commit_message_file")) and not opts.get("source_root"):
        raise Usage("--source-root is required when a file is given")
    if opts.get("source_root"):
        check_source_root(opts["source_root"])


def check_out(opts):
    """The bundle may not land inside a git work tree or inside --clone."""
    out = os.path.realpath(opts["out"])
    anc = out
    while not os.path.isdir(anc):
        anc = os.path.dirname(anc)
    rc, inside = git(anc, "rev-parse", "--is-inside-work-tree")
    if rc == 0 and inside == "true":
        raise Refuse("--out is inside a git work tree; choose a directory outside any repository")
    if opts.get("clone"):
        c = os.path.realpath(opts["clone"])
        if os.path.commonpath([out, c]) == c:
            raise Refuse("--out is inside --clone")


# ---------------------------------------------------------------- bundle


class Bundle:
    def __init__(self, out, slug):
        self.out_made = not os.path.isdir(out)
        self.out = os.path.realpath(out)
        now = os.environ.get("HANDOVER_NOW") or datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        if not re.fullmatch(r"\d{8}T\d{6}Z", now):
            raise Usage("HANDOVER_NOW must look like 20261223T080000Z")
        slug = re.sub(r"[^A-Za-z0-9._-]+", "-", slug).strip("-.")[:60] or "write"
        os.makedirs(self.out, exist_ok=True)
        self.dir = os.path.join(self.out, "%s-%s" % (now, slug))
        try:
            os.mkdir(self.dir)
        except FileExistsError:
            raise Refuse("the bundle directory already exists; nothing was changed")
        self.files = []  # (relative name, purpose, source as given or None, show)

    def put(self, name, data, purpose, source=None, show=False):
        full = os.path.join(self.dir, name)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as f:
            f.write(data)
        self.files.append((name, purpose, source, show))
        return full

    def abort(self):
        shutil.rmtree(self.dir, ignore_errors=True)
        if self.out_made:
            try:
                os.rmdir(self.out)
            except OSError:
                pass


def run_argv(argv):
    """A git argv as run.sh runs it: with the hook/ssh/proxy/TLS flags."""
    return [argv[0]] + RUN_FLAGS + list(argv[1:]) if argv[0] == "git" else list(argv)


def quoted(argv):
    return " ".join(shlex.quote(a) for a in argv)


def check_functions():
    """Shell functions run.sh calls before it writes anything. Every git
    line in them carries the same flags as the listed commands."""
    gf = quoted(["git"] + RUN_FLAGS)
    return [
        "refuse() { printf 'refused: %s\\n' \"$1\" >&2; exit 1; }",
        "tip=",
        "# base_check CLONE PUSHURL BASE BASESHA: the base is what the remote has now, not a local ref.",
        "base_check() {",
        "  printf 'check: fetch %s from the push URL, then require the recorded base commit %s to be its ancestor\\n' \"$3\" \"$4\"",
        "  %s -C \"$1\" fetch --no-tags --quiet \"$2\" \"refs/heads/$3\" || refuse \"could not fetch the base branch from the push URL\"" % gf,
        "  %s -C \"$1\" merge-base --is-ancestor \"$4\" FETCH_HEAD || refuse \"the recorded base commit is not an ancestor of the base branch on the remote\"" % gf,
        "  tip=$(%s -C \"$1\" rev-parse --verify --quiet \"FETCH_HEAD^{commit}\") || refuse \"could not read the fetched base branch\"" % gf,
        "}",
        "# exists_check DIR DEST...: after a fresh clone, no destination may already exist on the base.",
        "exists_check() {",
        "  d=$1; shift",
        "  for f in \"$@\"; do",
        "    if %s -C \"$d\" cat-file -e \"HEAD:$f\" 2>/dev/null; then" % gf,
        "      refuse \"$f already exists on the base branch; this writes the whole file, so it was not handed over as a replacement\"",
        "    fi",
        "  done",
        "}",
        "# change_check DIR REV: files changed between the fetched base and REV may not be workflows.",
        "change_check() {",
        "  [ -n \"$tip\" ] || refuse \"the base branch was not fetched\"",
        "  printf 'check: list the files changed between the fetched base branch and %s\\n' \"$2\"",
        "  mb=$(%s -C \"$1\" merge-base \"$tip\" \"$2\") || refuse \"no common history between the base branch and what would be pushed\"" % gf,
        "  names=$(%s -c core.quotePath=false -C \"$1\" diff --name-only --no-renames --no-ext-diff --no-textconv \"$mb\" \"$2\") || refuse \"could not list the changed files\"" % gf,
        "  if printf '%s\\n' \"$names\" | tr 'A-Z' 'a-z' | grep -q -e '^\\.github/workflows/' -e '^\\.github/actions/' -e '^\"'; then",
        "    refuse \"this change adds or edits a GitHub Actions workflow; a person makes that change by hand\"",
        "  fi",
        "}",
        "",
    ]


def build_run_sh(bundle, commands, guard=None):
    """commands: argv lists (git / gh only), or a string starting with `@`
    that is a call of one of the check functions (run, not listed). guard:
    (argv, recorded output) of the push-URL check that must pass first."""
    items = []
    for c in commands:
        if isinstance(c, str):
            items.append(c)
            continue
        if c[0] not in ("git", "gh"):
            raise RuntimeError("hand-over bug: run.sh may only run git and gh")
        items.append(run_argv(c))
    lines = [quoted(c) for c in items if not isinstance(c, str)]
    out = [
        "#!/bin/sh",
        "# Prepared by hand-over.sh (rules/handover.md). Read HANDOVER.md first.",
        "# Nothing here runs until a person runs it, in their own shell.",
        "set -eu",
        "",
    ]
    if guard:
        gline = quoted(run_argv(guard[0]))
        lines.insert(0, gline)
        out += [
            "printf '%s\\n' " + shlex.quote("+ " + gline),
            "got=$(%s) || { echo \"refused: could not read the push URL\" >&2; exit 1; }" % gline,
            "[ \"$got\" = %s ] || { echo \"refused: the push URL changed since this hand-over was prepared\" >&2; exit 1; }"
            % shlex.quote(guard[1]),
            "",
        ]
    out += [
        "verify() {",
        "  [ -f \"$1\" ] || { echo \"refused: $1 is missing\" >&2; exit 1; }",
        "  if command -v sha256sum >/dev/null 2>&1; then",
        "    got=$(sha256sum < \"$1\" | cut -d' ' -f1)",
        "  else",
        "    got=$(shasum -a 256 < \"$1\" | cut -d' ' -f1)",
        "  fi",
        "  [ \"$got\" = \"$2\" ] || { echo \"refused: $1 changed since this hand-over was prepared\" >&2; exit 1; }",
        "}",
        "",
    ]
    if any(isinstance(c, str) for c in items):
        out += check_functions()
    for rel, _, _, _ in bundle.files:
        full = os.path.join(bundle.dir, rel)
        out.append("verify %s %s" % (shlex.quote(full), sha256_of(full)))
    out.append("")
    for c in items:
        if isinstance(c, str):
            out.append(c[1:])
            continue
        line = quoted(c)
        out.append("printf '%s\\n' " + shlex.quote("+ " + line))
        out.append(line)
    out.append("")
    return "\n".join(out), lines


def rights_for(kind, repo, label_only=False):
    owner_name = repo.split("/")[1].lower()
    if kind == "label":
        return "Triage (or higher) on %s. Applying a label needs no more." % repo
    if owner_name == "lq-ai-community":
        return ("Write access on %s. A decision-log row or a record push needs write "
                "on lq-ai-community." % repo)
    if owner_name == "lq-ai":
        return "Write access on %s. Any write other than a label needs write on lq-ai." % repo
    return "Write access on %s." % repo


def shown(bundle, rel, full):
    text = open(full, "rb").read().decode("utf-8", "replace")
    lines = vis(text).split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    left = max(0, len(lines) - SHOW_LINES)
    head = "### `%s` (%d line%s" % (rel, len(lines), "" if len(lines) == 1 else "s")
    if left:
        head += "; %d left out, the full file is %s" % (left, full)
    head += ")"
    body = lines[:SHOW_LINES]
    f = fence_for(*body)
    return ["", head, "", f] + body + [f]


def write_handover(bundle, kind, summary, target_rows, commands, undo, repo, runsh_path, notes=None, checks=None):
    fence = fence_for(*commands)
    rows = ["| File | Size (bytes) | sha256 | What it is |", "| --- | --- | --- | --- |"]
    for rel, purpose, _, _ in bundle.files:
        full = os.path.join(bundle.dir, rel)
        rows.append("| `%s` | %d | `%s` | %s |" % (rel, os.path.getsize(full), sha256_of(full), purpose))
    rows.append("| `run.sh` | %d | `%s` | the commands below, with checks of the push URLs and the files above |"
                % (os.path.getsize(runsh_path), sha256_of(runsh_path)))
    md = ["# Hand-over: %s" % kind, "", summary, "",
          "Nothing has been run. The script that prepared this bundle only read.", "",
          "## Target", ""]
    md += ["- %s: %s" % (k, v) for k, v in target_rows]
    md += ["", "## Files", ""] + rows
    srcs = [(rel, src) for rel, _, src, _ in bundle.files if src]
    if srcs:
        sf = fence_for(*[x[1] for x in srcs])
        md += ["", "Where each file came from, as given:", "", sf]
        md += ["%s <- %s" % (rel, vis(src)) for rel, src in srcs] + [sf]
    md += ["", "## What will be published", "",
           "The text below is what the files above carry. Control and invisible characters are shown as escapes."]
    for rel, _, _, show in bundle.files:
        if show:
            md += shown(bundle, rel, os.path.join(bundle.dir, rel))
    md += ["", "## The right you need", "", rights_for(kind, repo), "",
           "## Commands, in order", "",
           "These are the lines `run.sh` runs, verbatim. Each is echoed before it runs.", "",
           fence + "sh"] + commands + [fence, ""]
    if checks:
        md += ["## Checks run.sh makes", ""] + checks + [""]
    md += ["## Undo", ""]
    md += undo or ["This cannot be undone with a command."]
    if notes:
        md += [""] + notes
    md += ["", "## Run it", "",
           "In your own shell (the agent never runs this). `run.sh` sha256 is `%s`; check it against the table above if you want to be sure it was not changed after it was prepared."
           % sha256_of(runsh_path), "",
           fence + "sh", "sh %s" % shlex.quote(os.path.join(bundle.dir, "run.sh")), fence, ""]
    with open(os.path.join(bundle.dir, "HANDOVER.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md))


# ---------------------------------------------------------------- patch


def split_lines(text):
    parts = text.split("\n")
    last = parts.pop()
    lines = [p + "\n" for p in parts]
    if last:
        lines.append(last)
    return lines


def make_patch(dest, old_text, new_text):
    """A `git apply` patch for one file. old_text None means a new file."""
    a = [] if old_text is None else split_lines(old_text)
    b = split_lines(new_text)
    head = ["diff --git a/%s b/%s\n" % (dest, dest)]
    if old_text is None:
        head += ["new file mode 100644\n", "--- /dev/null\n", "+++ b/%s\n" % dest]
    else:
        head += ["--- a/%s\n" % dest, "+++ b/%s\n" % dest]
    body = []
    diff = list(difflib.unified_diff(a, b, n=3, lineterm=""))
    for ln in diff[2:]:
        if ln.startswith("@@"):
            body.append(ln + "\n")
        else:
            body.append(ln if ln.endswith("\n") else ln + "\n\\ No newline at end of file\n")
    return "".join(head + body)


def check_dest(dest):
    if not dest or not NAME_OK.match(dest):
        raise Refuse("destination path has characters outside [A-Za-z0-9._/-]")
    parts = dest.split("/")
    if dest.startswith("/") or dest.endswith("/") or any(p in ("", ".", "..", ".git") for p in parts):
        raise Refuse("destination path is not a safe relative path")
    check_not_workflow(dest)


def check_not_workflow(path):
    low = path.lower()
    if low.startswith(".github/workflows/") or low.startswith(".github/actions/"):
        raise Refuse(WORKFLOW_MSG)


# ---------------------------------------------------------------- kinds


def resolve_base(clone, remote, base):
    rc, _ = git(clone, "show-ref", "--verify", "--quiet", "refs/tags/%s" % base)
    if rc == 0:
        raise Refuse("base %s is a tag; a pull request needs a branch" % base)
    for ref in ("refs/remotes/%s/%s" % (remote, base), "refs/heads/%s" % base):
        rc, sha = git(clone, "rev-parse", "--verify", "--quiet", ref + "^{commit}")
        if rc == 0 and SHA_OK.match(sha):
            return ref, sha
    raise Refuse("base %s does not exist in the clone" % base)


def read_urls(clone, remote, push):
    """The remote's URLs exactly as git prints them, one per line. A control,
    bidi or invisible character anywhere in them is refused before anything
    is trimmed, so none can be written into the bundle."""
    args = (["--push"] if push else []) + ["--all", remote]
    rc, raw = git(clone, "remote", "get-url", *args, binary=True)
    text = raw.decode("utf-8", "replace")
    if text.endswith("\n"):
        text = text[:-1]
    if rc != 0 or not text:
        return rc, ""
    for line in text.split("\n"):
        if BAD_CHARS.search(line):
            raise Refuse("a remote URL contains a control, bidi or invisible character")
    return rc, text


def config_keys(clone, scope):
    rc, raw = git(clone, "config", scope, "--list", "-z", binary=True)
    if rc != 0:
        return None
    keys = []
    for entry in raw.decode("utf-8", "replace").split("\0"):
        if entry:
            keys.append(entry.split("\n", 1)[0])
    return keys


def check_clone_config(clone):
    """Refuse a clone whose own config would run a program, or send git
    somewhere else, when a person later runs git in it. Local scope only:
    the person's own global and system config is theirs and is left alone.
    Reads the whole list; never trusts a `--get` of one key."""
    local = config_keys(clone, "--local")
    if local is None:
        raise Refuse("could not read the clone's local git config")
    keys = list(local)
    if any(k.lower() == "extensions.worktreeconfig" for k in local):
        wt = config_keys(clone, "--worktree")
        if wt is None:
            raise Refuse("could not read the clone's worktree git config")
        keys += wt
    for k in keys:
        if CONFIG_REFUSED.match(k.lower()):
            raise Refuse("the clone's own git config sets %s, which can run a program or redirect git; "
                         "remove it from the clone first" % one_line(k, 60))


def check_clone_remote(opts):
    """Returns (real clone path, fetch URL for display, push URLs as recorded)."""
    clone = os.path.realpath(opts["clone"])
    if not os.path.isdir(clone):
        raise Refuse("clone directory does not exist")
    rc, _ = git(clone, "rev-parse", "--git-dir")
    if rc != 0:
        raise Refuse("clone is not a git repository")
    check_remote_name(opts["remote"])
    rc, fetch = read_urls(clone, opts["remote"], False)
    if rc != 0 or not fetch:
        raise Refuse("remote %s does not exist in the clone" % opts["remote"])
    rc, push = read_urls(clone, opts["remote"], True)
    if rc != 0 or not push:
        raise Refuse("could not read the push URL of remote %s" % opts["remote"])
    for u in fetch.split("\n") + push.split("\n"):
        if not url_names_repo(u, opts["repo"]):
            raise Refuse("remote %s does not point at github.com/%s (fetch or push URL)" % (opts["remote"], opts["repo"]))
    check_clone_config(clone)
    shown_url = ", ".join(strip_userinfo(x) for x in fetch.split("\n"))
    return clone, shown_url, push


def call(name, *args):
    """A call of a check function in run.sh (see check_functions)."""
    return "@" + name + " " + " ".join(shlex.quote(a) for a in args)


def guard_for(clone, remote, push):
    return (["git", "-C", clone, "remote", "get-url", "--push", "--all", remote], push)


def base_checks(push, base, base_sha):
    url = vis(push.split("\n")[0])
    return [
        "Before it pushes or creates anything, `run.sh` makes these checks, and each one that fails stops it:", "",
        "- **The base is what the remote has now.** It fetches `refs/heads/%s` from `%s` (the push URL checked above, by URL and not through any ref in the clone) and refuses unless the base commit recorded here, `%s`, is an ancestor of what it fetched (`git merge-base --is-ancestor %s FETCH_HEAD`)." % (vis(base), url, base_sha, base_sha[:12]),
        "- **No workflow is carried.** It lists the files changed between the fetched base branch and the commit to be pushed and refuses if any is under `.github/workflows/` or `.github/actions/` (compared without regard to case; a path git has to quote is refused too).",
        "- **The clone's own settings do not run.** Every git line runs with the clone's hooks, fsmonitor, ssh command, proxy and TLS-verification settings overridden (the `-c` flags in each command). Your own global credential helper is not touched.",
    ]


def kind_branch(opts, state):
    need(opts, "out", "repo", "clone", "remote", "branch", "base", "title", "body_file")
    check_out(opts)
    repo, branch, base, remote = opts["repo"], opts["branch"], opts["base"], opts["remote"]
    check_repo(repo)
    check_name(branch, "branch name")
    check_name(base, "base name")
    clone, url, push = check_clone_remote(opts)
    rc, sha = git(clone, "rev-parse", "--verify", "--quiet", "refs/heads/%s^{commit}" % branch)
    if rc != 0 or not SHA_OK.match(sha):
        raise Refuse("branch %s does not exist in the clone" % branch)
    if branch == base:
        raise Refuse("branch and base are the same")
    base_ref, base_sha = resolve_base(clone, remote, base)
    rc, count = git(clone, "rev-list", "--count", "%s..%s" % (base_sha, sha))
    if rc != 0 or not count.isdigit() or int(count) == 0:
        raise Refuse("branch %s has no commits ahead of %s" % (branch, base))
    rc, theirs = git(clone, "rev-parse", "--verify", "--quiet", "refs/remotes/%s/%s^{commit}" % (remote, branch))
    if rc == 0 and SHA_OK.match(theirs):
        rc, _ = git(clone, "merge-base", "--is-ancestor", theirs, sha)
        if rc != 0:
            raise Refuse("pushing %s would not fast-forward the remote; a force push is never supported" % branch)
    rc, names = git(clone, "diff", "--name-only", "-z", "--no-renames", "%s...%s" % (base_sha, sha))
    if rc != 0:
        raise Refuse("could not list the files the branch changes")
    for n in names.split("\0"):
        if n:
            check_not_workflow(n)
    body = read_payload(opts["body_file"], "pull request body", opts.get("source_root"))
    title = opts["title"]
    if not title.strip():
        raise Refuse("pull request title is empty")
    rc, patch = git(clone, "format-patch", "--stdout", "%s..%s" % (base_sha, sha), binary=True)
    if rc != 0 or not patch.strip():
        raise Refuse("could not read the branch's commits")
    rc, logtxt = git(clone, "log", "--format=%h %s", "%s..%s" % (base_sha, sha))

    b = Bundle(opts["out"], "branch-%s" % branch)
    state["bundle"] = b
    b.put("branch.patch", patch, "the commits being pushed (%s commit%s), for reading only; the push sends commit %s"
          % (count, "" if count == "1" else "s", sha[:12]))
    b.put("body.md", body, "pull request body", source=opts["body_file"], show=True)
    cmds = [
        call("base_check", clone, push.split("\n")[0], base, base_sha),
        call("change_check", clone, sha),
        ["git", "-C", clone, "push", remote, "%s:refs/heads/%s" % (sha, branch)],
        ["gh", "pr", "create", "--repo", repo, "--base", base, "--head", branch,
         "--title=" + title, "--body-file", os.path.join(b.dir, "body.md")],
    ]
    return b, "branch", repo, cmds, {
        "summary": "Push local branch `%s` (commit `%s`, %s commit%s ahead of `%s`) to `%s` and open a pull request titled \"%s\"."
                   % (branch, sha[:12], count, "" if count == "1" else "s", base, repo, one_line(title)),
        "target": [("Repository", repo), ("Remote", "%s (%s)" % (remote, url)),
                   ("Push URL(s), checked again by run.sh", "`%s`" % vis(push).replace("\n", " ")), ("Branch", branch),
                   ("Pushed commit", sha), ("Base", "%s (%s)" % (base, base_sha[:12])), ("Clone", clone)],
        "undo": ["Close the pull request: `gh pr close <number> --repo %s` (the number is printed by the last command)." % repo,
                 "Delete the pushed branch only if you want it gone: a person does that on GitHub, or with the remote delete form of `git push`. This hand-over never does."],
        "notes": ["Commits (oldest first is in `branch.patch`):", ""] +
                 ["- " + l for l in vis(logtxt or "").split("\n")],
        "checks": base_checks(push, base, base_sha),
        "guard": guard_for(clone, remote, push),
    }


def kind_files(opts, state):
    need(opts, "out", "repo", "base", "branch", "title", "body_file", "commit_message_file")
    check_out(opts)
    repo, branch, base = opts["repo"], opts["branch"], opts["base"]
    check_repo(repo)
    check_name(branch, "branch name")
    check_name(base, "base name")
    if branch == base:
        raise Refuse("branch and base are the same")
    if not opts["file"]:
        raise Usage("at least one --file SRC=DEST-PATH is required")
    if opts.get("clone") and not opts.get("remote"):
        raise Usage("--remote is required with --clone")
    replace = set()
    for r in opts["replace"]:
        check_dest(r)
        replace.add(r)
    if replace and not opts.get("clone"):
        raise Refuse("--replace needs --clone: the script has to read the existing file to show what a replacement removes")
    drafted, seen = [], set()
    for spec in opts["file"]:
        src, eq, dest = spec.rpartition("=")
        if not eq or not src:
            raise Usage("--file needs SRC=DEST-PATH")
        check_dest(dest)
        if dest in seen:
            raise Refuse("destination %s is given twice" % dest)
        seen.add(dest)
        data = read_payload(src, "drafted file %s" % dest, opts.get("source_root"))
        if b"\x00" in data:
            raise Refuse("drafted file %s is binary; only text files are supported" % dest)
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            raise Refuse("drafted file %s is not UTF-8" % dest)
        drafted.append((dest, data, text, src))
    for r in replace:
        if r not in seen:
            raise Usage("--replace %s is not a destination given with --file" % one_line(r, 60))
    body = read_payload(opts["body_file"], "pull request body", opts.get("source_root"))
    msg = read_payload(opts["commit_message_file"], "commit message", opts.get("source_root"))
    title = opts["title"]
    if not title.strip():
        raise Refuse("pull request title is empty")

    clone = url = base_sha = push = None
    if opts.get("clone"):
        clone, url, push = check_clone_remote(opts)
        base_ref, base_sha = resolve_base(clone, opts["remote"], base)
        rc, theirs = git(clone, "rev-parse", "--verify", "--quiet",
                         "refs/remotes/%s/%s^{commit}" % (opts["remote"], branch))
        if rc == 0:
            raise Refuse("branch %s already exists on the remote; choose a new branch name" % branch)
        rc, _ = git(clone, "rev-parse", "--verify", "--quiet", "refs/heads/%s^{commit}" % branch)
        if rc == 0:
            raise Refuse("branch %s already exists in the clone; choose a new branch name" % branch)
    patch_parts, changes, warnings = [], [], []
    for dest, data, text, _src in drafted:
        old = None
        what = "new"
        if clone:
            rc, kind = git(clone, "cat-file", "-t", "%s:%s" % (base_sha, dest))
            if rc == 0:
                if kind != "blob":
                    raise Refuse("%s exists in the base and is not a file" % dest)
                if dest not in replace:
                    raise Refuse("%s already exists at the base commit; this writes the whole file, so name it with --replace %s if replacing it is meant" % (dest, dest))
                rc, old_b = git(clone, "cat-file", "blob", "%s:%s" % (base_sha, dest), binary=True)
                if rc != 0 or b"\x00" in old_b:
                    raise Refuse("%s in the base is binary or unreadable" % dest)
                try:
                    old = old_b.decode("utf-8")
                except UnicodeDecodeError:
                    raise Refuse("%s in the base is not UTF-8" % dest)
                if old == text:
                    raise Refuse("%s is identical to the base; nothing to change" % dest)
                old_lines, new_lines = split_lines(old), split_lines(text)
                dl = list(difflib.unified_diff(old_lines, new_lines, n=0, lineterm=""))[2:]
                removed = sum(1 for x in dl if x.startswith("-"))
                added = sum(1 for x in dl if x.startswith("+"))
                what = "replaces an existing file: %d line%s removed, %d line%s added" % (
                    removed, "" if removed == 1 else "s", added, "" if added == 1 else "s")
                if old_lines and removed * 2 > len(old_lines):
                    warnings.append("Replacing `%s` removes %d of its %d existing lines, more than half of the file."
                                    % (dest, removed, len(old_lines)))
        patch_parts.append(make_patch(dest, old, text))
        changes.append((dest, what))

    b = Bundle(opts["out"], "files-%s" % branch)
    state["bundle"] = b
    b.put("files.patch", "".join(patch_parts).encode("utf-8"), "the change as one patch (applied with git apply)", show=True)
    for i, (dest, data, text, src) in enumerate(drafted, 1):
        b.put("drafted/%03d" % i, data, "drafted file for `%s` (%s)" % (dest, dict(changes)[dest]), source=src)
    b.put("commit-message.txt", msg, "commit message", source=opts["commit_message_file"], show=True)
    b.put("body.md", body, "pull request body", source=opts["body_file"], show=True)
    P = lambda n: os.path.join(b.dir, n)
    pr = ["gh", "pr", "create", "--repo", repo, "--base", base, "--head", branch,
          "--title=" + title, "--body-file", P("body.md")]
    refspec = "refs/heads/%s:refs/heads/%s" % (branch, branch)
    if clone:
        wt = P("work")
        cmds = [
            call("base_check", clone, push.split("\n")[0], base, base_sha),
            ["git", "-C", clone, "worktree", "add", "-b", branch, wt, base_sha],
            ["git", "-C", wt, "apply", "--index", P("files.patch")],
            ["git", "-C", wt, "commit", "-F", P("commit-message.txt")],
            call("change_check", wt, "HEAD"),
            ["git", "-C", wt, "push", opts["remote"], refspec],
            pr,
            ["git", "-C", clone, "worktree", "remove", wt],
        ]
        target = [("Repository", repo), ("Remote", "%s (%s)" % (opts["remote"], url)),
                  ("Push URL(s), checked again by run.sh", "`%s`" % vis(push).replace("\n", " ")), ("New branch", branch),
                  ("Base", "%s (%s)" % (base, base_sha[:12])), ("Clone", clone),
                  ("Scratch worktree", wt)]
        notes = ["The commit is built in a scratch worktree at the base commit shown above, so your working tree is untouched. The commit uses your own git identity."]
        checks = base_checks(push, base, base_sha)
    else:
        cl = P("clone")
        cmds = [
            ["git", "clone", "--branch", base, "--single-branch", "https://github.com/%s.git" % repo, cl],
            call("exists_check", cl, *[d for d, _, _, _ in drafted]),
            ["git", "-C", cl, "switch", "-c", branch],
            ["git", "-C", cl, "apply", "--index", P("files.patch")],
            ["git", "-C", cl, "commit", "-F", P("commit-message.txt")],
            ["git", "-C", cl, "push", "origin", refspec],
            pr,
        ]
        target = [("Repository", repo), ("New branch", branch), ("Base", base),
                  ("Fresh clone made by run.sh", cl)]
        notes = ["No clone was given, so the script could not read the base tree and could not tell whether each file exists. The files are treated as new: after its clone, `run.sh` checks each destination and refuses, pushing nothing, if one already exists on the base. Give --clone (and --replace for each file meant to replace an existing one) to change existing files."]
        checks = ["Before it pushes or creates anything, `run.sh` checks, after its clone, that none of the destination paths already exists on the base branch, and refuses if one does. Every git line runs with hooks, fsmonitor, ssh command, proxy and TLS-verification settings overridden (the `-c` flags in each command). The workflow paths were refused when this bundle was prepared."]
    summary = ("Commit %d drafted file%s to new branch `%s` of `%s` and open a pull request titled \"%s\"."
               % (len(drafted), "" if len(drafted) == 1 else "s", branch, repo, one_line(title)))
    if warnings:
        summary += "\n\n" + " ".join(warnings)
    if not clone:
        summary += "\n\nThe script could not tell whether each file exists on the base; `run.sh` checks after its clone and refuses if one does."
    return b, "files", repo, cmds, {
        "summary": summary,
        "target": target + [("Destination paths", ", ".join("%s (%s)" % (d, w) for d, w in changes))],
        "undo": ["Close the pull request: `gh pr close <number> --repo %s` (the number is printed by the `gh pr create` line)." % repo,
                 "Remove the scratch copy with `git worktree remove` or by deleting the `work` or `clone` directory in the bundle."],
        "notes": notes,
        "checks": checks,
        "guard": guard_for(clone, opts["remote"], push) if clone else None,
    }


def kind_item(opts, state, which):
    need(opts, "out", "repo", "item", "number")
    check_out(opts)
    repo = opts["repo"]
    check_repo(repo)
    item = opts["item"]
    if item not in ("pr", "issue"):
        raise Usage("--item must be pr or issue")
    if not re.match(r"^[1-9][0-9]{0,8}$", opts["number"]):
        raise Usage("--number must be a positive integer")
    num = opts["number"]
    noun = "pull request" if item == "pr" else "issue"
    if which == "label":
        need(opts, "label", "action")
        label, action = opts["label"], opts["action"]
        check_name(label, "label name")
        if action not in ("add", "remove"):
            raise Usage("--action must be add or remove")
        b = Bundle(opts["out"], "label-%s-%s-%s" % (item, num, label))
        state["bundle"] = b
        flag = "--add-label" if action == "add" else "--remove-label"
        inv = "--remove-label" if action == "add" else "--add-label"
        cmds = [["gh", item, "edit", num, "--repo", repo, flag, label]]
        return b, "label", repo, cmds, {
            "summary": "%s the label `%s` %s %s #%s of `%s`." % (
                "Add" if action == "add" else "Remove", label, "to" if action == "add" else "from", noun, num, repo),
            "target": [("Repository", repo), (noun.capitalize(), "#" + num), ("Label", label), ("Action", action)],
            "undo": ["Run the opposite: `gh %s edit %s --repo %s %s %s`." % (item, num, repo, inv, shlex.quote(label))],
            "notes": None,
        }
    body = read_payload(opts.get("body_file"), "comment file", opts.get("source_root"))
    b = Bundle(opts["out"], "comment-%s-%s" % (item, num))
    state["bundle"] = b
    b.put("comment.md", body, "the comment, posted as written", source=opts["body_file"], show=True)
    cmds = [["gh", item, "comment", num, "--repo", repo, "--body-file", os.path.join(b.dir, "comment.md")]]
    return b, "comment", repo, cmds, {
        "summary": "Post the prepared comment file on %s #%s of `%s`." % (noun, num, repo),
        "target": [("Repository", repo), (noun.capitalize(), "#" + num)],
        "undo": ["Delete or edit the comment on the GitHub page (its menu). There is no command for it here."],
        "notes": None,
    }


def main(argv):
    state = {}
    try:
        opts = parse_args(argv)
        need(opts, "kind")
        kind = opts["kind"]
        if kind == "branch":
            result = kind_branch(opts, state)
        elif kind == "files":
            result = kind_files(opts, state)
        elif kind in ("label", "comment"):
            result = kind_item(opts, state, kind)
        else:
            raise Usage("--kind must be branch, files, label or comment")
        b, kname, repo, cmds, info = result
        text, lines = build_run_sh(b, cmds, info.get("guard"))
        runsh = os.path.join(b.dir, "run.sh")
        with open(runsh, "w", encoding="utf-8") as f:
            f.write(text)
        write_handover(b, kname, info["summary"], info["target"], lines, info["undo"], repo, runsh, info.get("notes"),
                       info.get("checks"))
        print("hand-over: prepared %s" % b.dir)
        print("run.sh sha256: %s" % sha256_of(runsh))
        print("sh %s" % shlex.quote(runsh))
        return 0
    except Refuse as e:
        if state.get("bundle"):
            state["bundle"].abort()
        print("hand-over: refused: %s" % e, file=sys.stderr)
        return 2
    except Usage as e:
        if state.get("bundle"):
            state["bundle"].abort()
        print("hand-over: usage: %s (see --help)" % e, file=sys.stderr)
        return 64
    except Exception as e:  # fail closed: never leave a half bundle
        if state.get("bundle"):
            state["bundle"].abort()
        print("hand-over: error: %s" % one_line(str(e), 200), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

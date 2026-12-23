#!/bin/sh
# lq-maintainer-agent -- publish/site-refresh.sh
#
# The scheduled refresh of the public reviews site (rules/publishing.md
# PB-11/PB-12). A maintainer runs this from their own terminal or from
# launchd on their own machine. It is NOT part of any skill: it runs no
# model, opens no agent session, and refuses to run inside one (below).
# It regenerates the site from the local caches with
# skills/triage/scripts/publish-site.sh, runs that script's sanitization
# scan, and -- only when the maintainer's configuration says publishing
# is enabled, and only to the branch the committee designated for
# generated output -- commits and pushes the result with the
# maintainer's own gh credential. It never touches `main`.
#
# ADDITIVE (v0.9). The refresh never deletes what it does not hold. It
# checks out the published branch FIRST and hands the generator a copy of
# that tree as `--keep-from`: items and rounds already published that this
# run does not regenerate are carried through, so a second maintainer's
# refresh keeps the first one's records. Before any push it compares the
# new build with the published tree; if any item directory or round
# published today is absent from the build, it STOPS and pushes nothing.
# The refresh reads the remote (fetch) only when PUBLISH=yes or with
# --dry-run; a plain run with PUBLISH=no does no network work.
#
# Everything stops before a push on: a refused item, a scan hit, a
# generator error, a missing Pages branch, a gh or git failure. A run
# that cannot publish still leaves the generated site in the build
# directory for the maintainer to read.
#
# Usage:
#   sh publish/site-refresh.sh              # generate; push only if PUBLISH=yes
#   sh publish/site-refresh.sh --plan       # print the steps, run nothing
#   sh publish/site-refresh.sh --dry-run    # fetch the published branch, generate + scan + compare, never push
#   sh publish/site-refresh.sh --install-launchd    # write + load the LaunchAgent
#   sh publish/site-refresh.sh --uninstall-launchd
#
# Configuration: ~/.lq-maintainer/site.conf (POSIX sh assignments; created
# with defaults on first run, PUBLISH=no). Keys:
#   PLUGIN_ROOT      the lq-maintainer-agent checkout (default: this script's parent)
#   CACHES           comma-separated cache roots (default: the three known stores)
#   COMMUNITY_REPO   owner/name (default LegalQuants/lq-ai-community)
#   PAGES_BRANCH     the branch Pages serves from (default gh-pages)
#   ARCHIVE_ROOT    the one archive root new receipts are written to (read by
#                    skills/triage/scripts/receipt-store.sh; also read as a cache here)
#   SELECT           merged | closed | all (default all)
#   CLEARANCE        path to the maintainer's clearance file, passed to the
#                    generator as --clearance (default: none)
#   RECORD           path to a record.json written by
#                    skills/triage/scripts/pull-record.sh, passed to the
#                    generator as --record for each item's Decided section
#                    (default: none; a path that does not exist is not passed)
#   ALLOW_SECURITY   space-separated item numbers a maintainer has ruled publishable (PB-03)
#   PUBLISH          yes | no (default no): whether a successful build is pushed
#   WORKDIR          build + clone directory (default ~/.lq-maintainer/site)
#   SCHEDULE_HOUR    launchd hour, 0-23 (default 6)
#
# Overrides (environment; for tests and unusual setups, not normal use):
#   LQ_SITE_REFRESH_GENERATOR   path of the generator to run instead of
#                               <PLUGIN_ROOT>/skills/triage/scripts/publish-site.sh.
#                               A TEST SEAM: ignored unless LQ_SITE_REFRESH_TEST_SEAM
#                               is set (only the test sets it), and never when
#                               PUBLISH=yes.
#   LQ_SITE_REFRESH_REMOTE      a git URL or path to clone the Pages branch from
#                               instead of `gh repo clone <COMMUNITY_REPO>`
#                               (also removes the need for gh)
#
# Test seam (same gate: LQ_SITE_REFRESH_TEST_SEAM set, PUBLISH not yes):
# LQ_SITE_REFRESH_PS_TABLE (a file of "pid ppid command" lines) replaces `ps`
# for the ancestor check below, and LQ_SITE_REFRESH_PS_START the pid it starts at.
#
# Exit: 0 generated (and pushed, if enabled and changed); 1 stopped before
# push, reason on stderr and in the log; 2 refused to run (agent session,
# lock held, missing tool).

set -u

LABEL="com.legalquants.lq-ai-reviews-site"
CONF_DIR="${HOME}/.lq-maintainer"
CONF="${CONF_DIR}/site.conf"
LOG_DIR="${CONF_DIR}/logs"
LOG="${LOG_DIR}/site-refresh.log"

here=$(cd "$(dirname "$0")" && pwd)
default_root=$(cd "${here}/.." && pwd)

mode="run"
for a in "$@"; do
  case "$a" in
    --plan) mode="plan" ;;
    --dry-run) mode="dry" ;;
    --install-launchd) mode="install" ;;
    --uninstall-launchd) mode="uninstall" ;;
    -h|--help) sed -n '2,70p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "site-refresh: unknown argument $a" >&2; exit 2 ;;
  esac
done

# --- never from inside an agent session (PB-10/PB-11) ----------------------
# Claude Code sets CLAUDE_PROJECT_DIR / CLAUDE_PLUGIN_ROOT for its tools and
# hooks; Codex sets PLUGIN_ROOT / CODEX_* . Any of them means a model is
# driving this shell, and the whole point of this script is that no model
# ever pushes to the community repository.
if [ -n "${CLAUDE_PROJECT_DIR:-}${CLAUDE_PLUGIN_ROOT:-}${CLAUDE_PLUGIN_DATA:-}${PLUGIN_ROOT:-}${PLUGIN_DATA:-}${CODEX_SANDBOX:-}${CODEX_HOME_OVERRIDE:-}" ] && [ "$mode" != "plan" ]; then
  echo "site-refresh: refusing to run inside an agent session (rules/publishing.md PB-11)." >&2
  echo "Run it from your own terminal, or let launchd run it." >&2
  exit 2
fi

mkdir -p "$CONF_DIR" "$LOG_DIR" 2>/dev/null || true
chmod 700 "$CONF_DIR" 2>/dev/null || true

if [ ! -f "$CONF" ]; then
  cat >"$CONF" <<EOF
# lq-maintainer-agent site refresh -- see publish/README.md
PLUGIN_ROOT="${default_root}"
CACHES=""
COMMUNITY_REPO="LegalQuants/lq-ai-community"
PAGES_BRANCH="gh-pages"
ARCHIVE_ROOT=""
SELECT="all"
CLEARANCE=""
RECORD=""
ALLOW_SECURITY=""
PUBLISH="no"
WORKDIR="${CONF_DIR}/site"
SCHEDULE_HOUR="6"
EOF
  echo "site-refresh: wrote default configuration to ${CONF} (PUBLISH=no)." >&2
fi
# shellcheck disable=SC1090
. "$CONF"

PLUGIN_ROOT="${PLUGIN_ROOT:-$default_root}"
COMMUNITY_REPO="${COMMUNITY_REPO:-LegalQuants/lq-ai-community}"
PAGES_BRANCH="${PAGES_BRANCH:-gh-pages}"
SELECT="${SELECT:-all}"
CLEARANCE="${CLEARANCE:-}"
RECORD="${RECORD:-}"
ARCHIVE_ROOT="${LQ_MAINTAINER_ARCHIVE_ROOT:-${ARCHIVE_ROOT:-}}"
PUBLISH="${PUBLISH:-no}"

# The test seams (generator override, fake process table) are honoured only
# when the test's own variable is set, and never when PUBLISH=yes.
seam="no"
if [ -n "${LQ_SITE_REFRESH_TEST_SEAM:-}" ] && [ "$PUBLISH" != "yes" ]; then seam="yes"; fi

# --- second, independent signal: the parent-process chain -------------------
# The environment check above is cleared by `env -u` / `env -i`. A model's
# shell still has the agent host as an ancestor, so walk the parent chain
# (ps only, at most 25 steps) and refuse when any ancestor's command is
# Claude Code or Codex. If the chain cannot be read, do NOT refuse on that
# ground alone (a person's cron or launchd job must keep working): log one line.
ps_row() {  # $1 = pid -> "ppid command"
  if [ "$seam" = "yes" ] && [ -n "${LQ_SITE_REFRESH_PS_TABLE:-}" ]; then
    while read -r _p _pp _comm; do
      [ "$_p" = "$1" ] && { printf '%s %s\n' "$_pp" "$_comm"; return 0; }
    done <"$LQ_SITE_REFRESH_PS_TABLE"
    return 1
  fi
  ps -o ppid=,comm= -p "$1" 2>/dev/null
}
# 0 = an agent host is an ancestor, 1 = none found, 2 = chain unreadable
agent_ancestor() {
  _pid="$$"; [ "$seam" = "yes" ] && _pid="${LQ_SITE_REFRESH_PS_START:-$$}"
  _n=0
  while [ "$_n" -lt 25 ] && [ "$_pid" -gt 1 ] 2>/dev/null; do
    _row=$(ps_row "$_pid") || return 2
    [ -n "$_row" ] || return 2
    set -- $_row
    _pp="$1"; shift
    _name=$(printf '%s' "$*" | tr 'A-Z' 'a-z'); _name="${_name##*/}"
    case "$_name" in claude|claude-*|claude\ *|codex|codex-*|codex\ *) return 0 ;; esac
    _pid="$_pp"; _n=$((_n + 1))
  done
  return 1
}
if [ "$mode" != "plan" ]; then
  agent_ancestor; _rc=$?
  if [ "$_rc" -eq 0 ]; then
    echo "site-refresh: refusing to run under an agent host (a Claude Code or Codex process is an ancestor of this shell; rules/publishing.md PB-11)." >&2
    echo "Run it from your own terminal, or let launchd run it." >&2
    exit 2
  elif [ "$_rc" -eq 2 ]; then
    printf '%s site-refresh: the parent-process check could not run (ps unreadable); relying on the environment check\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >>"$LOG" 2>/dev/null || true
  fi
fi
WORKDIR="${WORKDIR:-${CONF_DIR}/site}"
SCHEDULE_HOUR="${SCHEDULE_HOUR:-6}"
BUILD="${WORKDIR}/build"
CLONE="${WORKDIR}/repo"
GENERATOR="${PLUGIN_ROOT}/skills/triage/scripts/publish-site.sh"
[ "$seam" = "yes" ] && [ -n "${LQ_SITE_REFRESH_GENERATOR:-}" ] && GENERATOR="$LQ_SITE_REFRESH_GENERATOR"
REMOTE="${LQ_SITE_REFRESH_REMOTE:-}"
KEEP="${WORKDIR}/published"

if [ -z "${CACHES:-}" ]; then
  CACHES=""
  for c in \
    "${ARCHIVE_ROOT}" \
    "${HOME}/.codex/plugins/data/lq-maintainer-lq-maintainer-agent" \
    "${HOME}/.claude/plugins/data/lq-maintainer-lq-maintainer-agent" \
    "${HOME}/.claude/plugins/data/lq-maintainer-inline"; do
    [ -n "$c" ] && [ -d "$c" ] && CACHES="${CACHES}${CACHES:+,}${c}"
  done
fi

allow_flags=""
for n in ${ALLOW_SECURITY:-}; do allow_flags="${allow_flags} --allow-security ${n}"; done
clear_flags=""
[ -n "$CLEARANCE" ] && clear_flags=" --clearance ${CLEARANCE}"
record_flags=""
[ -n "$RECORD" ] && [ -f "$RECORD" ] && record_flags=" --record ${RECORD}"

stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }
log() { printf '%s %s\n' "$(stamp)" "$*" >>"$LOG"; }
stop() { echo "site-refresh: $*" >&2; log "stopped: $*"; exit 1; }

# --- launchd install / uninstall -------------------------------------------
plist_path="${HOME}/Library/LaunchAgents/${LABEL}.plist"
if [ "$mode" = "install" ]; then
  mkdir -p "${HOME}/Library/LaunchAgents"
  sed -e "s|__SCRIPT__|${here}/site-refresh.sh|g" \
      -e "s|__LOG_DIR__|${LOG_DIR}|g" \
      -e "s|<integer>6</integer><!-- SCHEDULE_HOUR -->|<integer>${SCHEDULE_HOUR}</integer>|g" \
      -e "s|__HOME__|${HOME}|g" \
      "${here}/${LABEL}.plist" >"$plist_path"
  launchctl bootout "gui/$(id -u)/${LABEL}" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$plist_path" || { echo "site-refresh: launchctl bootstrap failed" >&2; exit 1; }
  echo "site-refresh: installed ${LABEL}, daily at ${SCHEDULE_HOUR}:00 local time. PUBLISH=${PUBLISH} in ${CONF}."
  exit 0
fi
if [ "$mode" = "uninstall" ]; then
  launchctl bootout "gui/$(id -u)/${LABEL}" >/dev/null 2>&1 || true
  rm -f "$plist_path"
  echo "site-refresh: removed ${LABEL}."
  exit 0
fi

# --- plan -------------------------------------------------------------------
if [ "$mode" = "plan" ]; then
  if [ "$PUBLISH" = "yes" ] || [ "$mode" = "dry" ]; then
    plan_pub="fetch ${PAGES_BRANCH} of ${COMMUNITY_REPO} into ${CLONE} (read only), export its tree to ${KEEP}"
  else
    plan_pub="PUBLISH=no: no network; use the checkout already in ${CLONE}, if any, exported to ${KEEP}"
  fi
  cat <<EOF
site-refresh plan (nothing below runs under --plan)
  config      ${CONF}
  generator   ${GENERATOR}
  caches      ${CACHES:-<none found>}
  select      ${SELECT}   allow-security: ${ALLOW_SECURITY:-<none>}   clearance: ${CLEARANCE:-<none>}
  build       ${BUILD}
  1. acquire lock ${WORKDIR}/.lock (stop if held)
  2. published branch: ${plan_pub}
  3. ${GENERATOR} --caches <caches> --out ${BUILD}.new --status-from gh --select ${SELECT} --counts${allow_flags}${clear_flags}${record_flags} --keep-from ${KEEP} (when a published tree is available)
     -> a scan hit or any other non-zero exit: stop, no push. A held or refused item is left out and counted; it does not stop the run
  4. swap ${BUILD}.new into ${BUILD}
  5. compare: any item directory or round in ${KEEP} that is absent from ${BUILD}: stop, push nothing
  6. PUBLISH=${PUBLISH}: $( [ "$PUBLISH" = "yes" ] && echo "continue" || echo "stop here (generated locally, nothing pushed)" )
  7. confirm ${PAGES_BRANCH} has not moved, replace the branch tree with ${BUILD} (+ a generated README.md and .nojekyll), commit if changed
  8. git push origin ${PAGES_BRANCH} -- with the maintainer's own credential; never main
  9. append one line to ${LOG}
EOF
  exit 0
fi

# --- preflight --------------------------------------------------------------
command -v python3 >/dev/null 2>&1 || { echo "site-refresh: python3 not found" >&2; exit 2; }
command -v git >/dev/null 2>&1 || { echo "site-refresh: git not found" >&2; exit 2; }
if [ -z "$REMOTE" ]; then
  command -v gh >/dev/null 2>&1 || { echo "site-refresh: gh not found" >&2; exit 2; }
fi
[ -f "$GENERATOR" ] || { echo "site-refresh: generator not found at ${GENERATOR}" >&2; exit 2; }
[ -n "$CACHES" ] || { echo "site-refresh: no cache directories found; set CACHES in ${CONF}" >&2; exit 2; }
mkdir -p "$WORKDIR"
if ! mkdir "${WORKDIR}/.lock" 2>/dev/null; then
  echo "site-refresh: another run holds ${WORKDIR}/.lock" >&2; exit 2
fi
trap 'rmdir "${WORKDIR}/.lock" 2>/dev/null' EXIT INT TERM

# --- 2. the published branch, first -----------------------------------------
# Additive publishing: what is already published is the floor of the build.
# PUBLISH=yes needs it (and stops without it). --dry-run reads it when it can.
# A plain run with PUBLISH=no does no network work and uses a checkout that
# is already here, if any.
published_head=""
have_keep="no"
sync_err=""
sync_published() {
  # $1 = fetch (yes|no). Leaves ${KEEP} = the branch's tree, without .git.
  if [ ! -d "${CLONE}/.git" ]; then
    [ "$1" = "yes" ] || { sync_err="no local checkout of ${PAGES_BRANCH}"; return 1; }
    if [ -n "$REMOTE" ]; then
      git clone --quiet --no-checkout "$REMOTE" "$CLONE" >/dev/null 2>&1 || { sync_err="could not clone ${REMOTE}"; return 1; }
    else
      gh repo clone "$COMMUNITY_REPO" "$CLONE" -- --quiet --no-checkout >/dev/null 2>&1 || { sync_err="could not clone ${COMMUNITY_REPO}"; return 1; }
    fi
  fi
  if [ "$1" = "yes" ]; then
    ( cd "$CLONE" && git fetch --quiet origin ) >/dev/null 2>&1 || { sync_err="git fetch failed"; return 1; }
  fi
  if ! ( cd "$CLONE" && git rev-parse --verify --quiet "origin/${PAGES_BRANCH}" >/dev/null ); then
    sync_err="branch ${PAGES_BRANCH} does not exist on ${COMMUNITY_REPO}; the committee has not designated a Pages branch (PB-12)"
    return 1
  fi
  ( cd "$CLONE" && git checkout --quiet -f -B "$PAGES_BRANCH" "origin/${PAGES_BRANCH}" ) >/dev/null 2>&1 || { sync_err="checkout of ${PAGES_BRANCH} failed"; return 1; }
  published_head=$( cd "$CLONE" && git rev-parse "origin/${PAGES_BRANCH}" )
  rm -rf "$KEEP"; mkdir -p "$KEEP"
  ( cd "$CLONE" && git archive "origin/${PAGES_BRANCH}" ) | tar -x -C "$KEEP" || { sync_err="could not export the published tree"; return 1; }
  return 0
}
if [ "$PUBLISH" = "yes" ] && [ "$mode" != "dry" ]; then
  sync_published yes || stop "${sync_err}; nothing pushed"
  have_keep="yes"
elif [ "$mode" = "dry" ]; then
  if sync_published yes; then have_keep="yes"; else
    echo "site-refresh: no published tree to keep from (${sync_err}); building from local records only." >&2
    log "dry-run without published tree: ${sync_err}"
  fi
else
  if [ -d "${CLONE}/.git" ] && sync_published no; then have_keep="yes"; fi
fi
keep_flags=""
[ "$have_keep" = "yes" ] && keep_flags=" --keep-from ${KEEP}"

# --- 3. generate -------------------------------------------------------------
rm -rf "${BUILD}.new"
log "start select=${SELECT} publish=${PUBLISH} mode=${mode} keep=${have_keep}"
# shellcheck disable=SC2086
if ! sh "$GENERATOR" --caches "$CACHES" --out "${BUILD}.new" --status-from gh --select "$SELECT" --site-path "/${COMMUNITY_REPO##*/}/" --counts $allow_flags $clear_flags $record_flags $keep_flags >"${LOG_DIR}/generate.last" 2>&1; then
  stop "generator failed or refused (see ${LOG_DIR}/generate.last); nothing pushed"
fi
summary=$(grep '^summary: ' "${LOG_DIR}/generate.last" 2>/dev/null | tail -1)
[ -n "$summary" ] || summary=$(tail -1 "${LOG_DIR}/generate.last" 2>/dev/null)
[ -f "${BUILD}.new/index.html" ] || stop "generator produced no index.html"
rm -rf "${BUILD}.old"; [ -d "$BUILD" ] && mv "$BUILD" "${BUILD}.old"
mv "${BUILD}.new" "$BUILD"; rm -rf "${BUILD}.old"
log "generated: ${summary}"
# The generator's counts (numbers only, one per line) go to the log as they are.
grep -E '^(items|rounds|open items) [a-z -]+: [0-9]' "${LOG_DIR}/generate.last" 2>/dev/null | while IFS= read -r line; do log "count: ${line}"; done

# --- 4. never lose what is published -----------------------------------------
# Items are the top-level directories of the tree, rounds the directories one
# level down. Counts only; the stop message never names an item.
if [ "$have_keep" = "yes" ]; then
  dirs_of() { ( cd "$1" && find . -mindepth 1 -maxdepth 2 -type d ! -path './.git*' | sort ); }
  dirs_of "$KEEP" >"${WORKDIR}/.keep.dirs"
  dirs_of "$BUILD" >"${WORKDIR}/.build.dirs"
  lost_items=$(comm -23 "${WORKDIR}/.keep.dirs" "${WORKDIR}/.build.dirs" | awk -F/ 'NF==2' | wc -l | tr -d ' ')
  lost_rounds=$(comm -23 "${WORKDIR}/.keep.dirs" "${WORKDIR}/.build.dirs" | awk -F/ 'NF==3' | wc -l | tr -d ' ')
  rm -f "${WORKDIR}/.keep.dirs" "${WORKDIR}/.build.dirs"
  if [ "$lost_items" != "0" ] || [ "$lost_rounds" != "0" ]; then
    stop "the new build is missing ${lost_items} item director(ies) and ${lost_rounds} round(s) already published on ${PAGES_BRANCH}; nothing pushed. The build is left in ${BUILD} to read. A refresh may only add."
  fi
fi

if [ "$mode" = "dry" ] || [ "$PUBLISH" != "yes" ]; then
  echo "site-refresh: generated ${BUILD}; not pushed ($( [ "$mode" = "dry" ] && echo "--dry-run" || echo "PUBLISH=${PUBLISH}" ))."
  log "not pushed: $( [ "$mode" = "dry" ] && echo "dry-run" || echo "publish disabled" )"
  exit 0
fi

# --- 5. the Pages branch has not moved ---------------------------------------
( cd "$CLONE" && git fetch --quiet origin ) >/dev/null 2>&1 || stop "git fetch failed"
now_head=$( cd "$CLONE" && git rev-parse "origin/${PAGES_BRANCH}" 2>/dev/null )
[ "$now_head" = "$published_head" ] || stop "${PAGES_BRANCH} changed on ${COMMUNITY_REPO} while this run was building; run it again; nothing pushed"

# --- 6. replace the tree (the build is a superset of it) ---------------------
( cd "$CLONE" && find . -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} + )
cp -R "${BUILD}/." "$CLONE/"
touch "${CLONE}/.nojekyll"
cat >"${CLONE}/README.md" <<EOF
# lq-ai reviews — generated site

This branch holds **generated output**: the public reading decks and
records of lq-maintainer-agent's reviews of LegalQuants/lq-ai pull
requests and issues, regenerated by \`publish/site-refresh.sh\` from the
maintainers' local records. Nothing here is a decision. A human
maintainer decides whether and how a change merges; the committee's
record is on \`main\`.

Regenerated $(stamp). A refresh only adds: records already published are
carried through, never removed. Do not edit by hand. Generator and rules:
https://github.com/houfu/lq-maintainer-agent (\`rules/publishing.md\`).
EOF
if ( cd "$CLONE" && git add -A && git diff --cached --quiet ); then
  echo "site-refresh: site unchanged; nothing to push."
  log "unchanged"
  exit 0
fi
( cd "$CLONE" && git -c user.name="$(git config --get user.name || echo lq-maintainer site refresh)" \
                   -c user.email="$(git config --get user.email || echo noreply@localhost)" \
                   commit --quiet -m "site: refresh $(stamp)

${summary}" ) || stop "commit failed"

# --- 7. push -----------------------------------------------------------------
( cd "$CLONE" && git push --quiet origin "$PAGES_BRANCH" ) || stop "push to ${PAGES_BRANCH} failed"
echo "site-refresh: pushed ${PAGES_BRANCH} on ${COMMUNITY_REPO}."
log "pushed ${PAGES_BRANCH}: ${summary}"
exit 0

#!/bin/sh
# Stub of skills/triage/scripts/publish-site.sh for ci/scripts/test-site-refresh.sh.
# Records its arguments in $STUB_ARGS_LOG and writes a canned build to --out.
#   STUB_MODE=fresh     the canned build only (what a generator that ignored --keep-from would write)
#   STUB_MODE=superset  the canned build plus everything in --keep-from, which this run does not regenerate
# Never touches the network. Not the real generator.
echo "$@" >"${STUB_ARGS_LOG:?}"
out=""; keep=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    --keep-from) keep="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$out" ] || { echo "stub: --out missing" >&2; exit 2; }
mkdir -p "$out"
if [ "${STUB_MODE:-fresh}" = "superset" ] && [ -n "$keep" ]; then
  cp -R "$keep/." "$out/"
fi
cp -R "${STUB_CANNED:?}/." "$out/"
echo "stub generator: wrote canned build"

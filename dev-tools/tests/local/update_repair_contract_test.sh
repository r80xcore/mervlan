#!/bin/sh
# GROUP=UPDATE REPAIR RECOVERY
# COLLISION=7
# PRIORITY=1
# Focused standalone Repair manifest, import and Recovery checks.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
REPAIR="$ROOT/functions/update_mervlan_repair.sh"
MANIFEST="$ROOT/functions/update_mervlan_repair.manifest"
FOCUSED="$ROOT/dev-tools/experiments/rc3-lean-repair-luna/tests/test_standalone_persistent_repair.py"

# Discovery only. Every actual shard still runs all shell contract checks.
if [ "${1:-}" = --list-cases ]; then
    exec python3 "$FOCUSED" --list-cases
fi

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[ "$(sha256sum "$MANIFEST" | awk '{print $1}')" = \
  3475336656abe00c73d86526f7a385ff7b7328abd9c2a4d3b58f008e40d30c15 ] &&
  [ "$(awk 'NR > 2 && NF == 2 { n++ } END { print n+0 }' "$MANIFEST")" -eq 58 ] ||
  fail 'Repair manifest must retain the trusted 58-entry contract'

check_repair_imports() {
  LC_ALL=C awk '
    /^[[:space:]]*#/ { next }
    /^sequential_prepare\(\) \{$/ { integrated=1 }
    /^repair_web_progress\(\) \{$/ { progress=1 }
    /^}$/ { integrated=progress=0 }
    /(^|[;&|(){}])[[:space:]]*((if|then|do|else|elif|!|command|builtin)[[:space:]]+)*(\.|source)([[:space:]]|$)/ {
      if (integrated && $0 ~ /^[[:space:]]*\. "\$STAGE\/settings\/log_settings.sh" &&$/) next
      if (progress && $0 ~ /^[[:space:]]*\. "\$MERV_REPAIR_UPDATE_WORK\/settings\/lib_progress\.sh" &&$/) next
      exit 1
    }
  ' "$1"
}

check_repair_imports "$REPAIR" || fail 'unexpected Repair source import'
if { cat "$REPAIR"; printf '%s\n' 'if :; then . "$MERV_BASE/settings/var_settings.sh"; fi'; } |
  check_repair_imports -; then
  fail 'import checker allowed an installed library on the standalone path'
fi
if { cat "$REPAIR"; printf '%s\n' '. "$MERV_REPAIR_UPDATE_WORK/settings/lib_progress.sh" && :'; } |
  check_repair_imports -; then
  fail 'import checker allowed the private writer outside the progress function'
fi
if sed '/^repair_web_progress() {$/a\
    . "$MERV_REPAIR_UPDATE_WORK/settings/lib_json.sh" && :
' "$REPAIR" | check_repair_imports -; then
  fail 'import checker allowed an unrelated library inside the progress function'
fi
pass 'standalone bootstrap remains independent of installed libraries'

grep -Fq 'READY_FILE="$TXN_DIR/READY"' "$REPAIR" || fail 'persistent backup readiness marker missing'
grep -Fq 'recover) recover_main "$@"; return $? ;;' "$REPAIR" || fail 'independent recovery entrypoint missing'
grep -Fq 'journal_append state=committed' "$REPAIR" || fail 'durable transaction journal missing'
pass 'standalone Repair retains the approved cohort, persistent recovery and durable completion'

python3 "$FOCUSED"

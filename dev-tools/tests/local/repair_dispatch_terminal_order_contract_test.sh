#!/bin/sh
# GROUP=REPAIR WEBUI CORE
# COLLISION=5
# Runtime contract for the WebUI repair terminal handoff. It executes the
# dispatcher body with a supervised repair-shaped worker and records the
# lifecycle rather than relying on source ordering alone.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
SERVICE="$BASE_DIR/functions/service-event-handler.sh"
umask 077
mkdir -p /tmp/mervlan_tmp || exit 1
TEST_ROOT=$(mktemp -d /tmp/mervlan_tmp/selftest.repair-terminal-order.XXXXXX) || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15
mkdir "$TEST_ROOT/functions" || exit 1

awk '
  /^dispatch_if_executable\(\) \{/ { in_dispatch=1 }
  in_dispatch { print }
  in_dispatch && $0 == "}" { exit }
' "$SERVICE" > "$TEST_ROOT/dispatch_fn.sh" || exit 1
. "$TEST_ROOT/dispatch_fn.sh" || exit 1
MERV_BASE="$BASE_DIR"
. "$BASE_DIR/settings/lib_owner_lock.sh" || exit 1

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

WORKER="$TEST_ROOT/functions/update_mervlan_repair.sh"
TIMELINE="$TEST_ROOT/timeline"
cat > "$WORKER" <<'EOF'
#!/bin/sh
[ "${MERV_REPAIR_DEFER_WEBUI_TERMINAL:-}" = v1 ] || exit 91
printf '%s\n' repair-worker-return >> "$TIMELINE"
exit "${REPAIR_WORKER_RC:-0}"
EOF
chmod 700 "$WORKER"

MERV_BASE="$TEST_ROOT"
LOCKDIR="$TEST_ROOT/locks"
MERV_ACTION_LOCK_PATH="$LOCKDIR/mervlan_action.lock"
MERV_PROGRESS_ROOT="$TEST_ROOT/progress"
RAW='repairmain_vlanmgr_pgt_repair-order-token'
TYPE=repairmain
EVENT='vlanmgr_pgt_repair-order-token'
export MERV_BASE LOCKDIR MERV_ACTION_LOCK_PATH MERV_PROGRESS_ROOT RAW TYPE EVENT TIMELINE

logger() { :; }
get_progress_action_token() { printf 'repair-order-token\n'; }
merv_action_lock_enter() {
  MERV_ACTION_LOCK_MODE=self
  MERV_ACTION_LOCK_NONCE=dispatcher-nonce
  MERV_ACTION_LOCK_START=1
  return 0
}
merv_action_lock_export_child_context() {
  MERV_ACTION_LOCK_PARENT_HELD=1
  MERV_ACTION_LOCK_PARENT_PID=$$
  MERV_ACTION_LOCK_PARENT_START=1
  MERV_ACTION_LOCK_PARENT_NONCE=dispatcher-nonce
  return 0
}
merv_action_lock_clear_child_context() { return 0; }
merv_identity_proc_start() {
  [ "${IDENTITY_MODE:-ok}" = ok ] || return 1
  printf '1\n'
}
merv_identity_matches() { return 1; }
merv_action_lock_leave() {
  case "$1" in
    "$MERV_ACTION_LOCK_PATH") printf '%s\n' global-lock-release >> "$TIMELINE"; [ "${FAIL_RELEASE:-}" != global ] ;;
    *) printf '%s\n' event-lock-release >> "$TIMELINE"; [ "${FAIL_RELEASE:-}" != event ] ;;
  esac
}
merv_action_progress_init() {
  MERV_ACTION_PROGRESS_ENABLED=1
  MERV_ACTION_PROGRESS_LAST_RC=0
}
merv_action_progress_complete() {
  printf '%s\n' repair-terminal-complete >> "$TIMELINE"
  MERV_ACTION_PROGRESS_LAST_RC=0
}
merv_action_progress_fail() {
  printf '%s\n' repair-terminal-failed >> "$TIMELINE"
  MERV_ACTION_PROGRESS_LAST_RC=0
}

run_case() {
  : > "$TIMELINE"
  FAIL_RELEASE="${1:-}"
  IDENTITY_MODE="${2:-ok}"
  REPAIR_WORKER_RC="${3:-0}"
  export FAIL_RELEASE IDENTITY_MODE REPAIR_WORKER_RC
  # The dispatcher installs and clears its own traps. Keep fixture cleanup
  # in this shell across multiple simulated dispatches.
  (dispatch_if_executable "$WORKER")
}

run_case || fail 'successful deferred repair dispatch failed'
worker_line=$(grep -n '^repair-worker-return$' "$TIMELINE" | cut -d: -f1)
event_line=$(grep -n '^event-lock-release$' "$TIMELINE" | cut -d: -f1)
global_line=$(grep -n '^global-lock-release$' "$TIMELINE" | cut -d: -f1)
complete_line=$(grep -n '^repair-terminal-complete$' "$TIMELINE" | cut -d: -f1)
[ -n "$worker_line" ] && [ -n "$event_line" ] && [ -n "$global_line" ] && [ -n "$complete_line" ] || \
  fail 'successful handoff timeline is incomplete'
[ "$worker_line" -lt "$event_line" ] && [ "$event_line" -lt "$complete_line" ] && \
  [ "$global_line" -lt "$complete_line" ] || fail 'terminal complete preceded a required lifecycle boundary'

for release in event global; do
  if run_case "$release"; then
    fail "$release release failure returned clean success"
  fi
  grep -Fq 'repair-terminal-complete' "$TIMELINE" && fail "$release release failure published complete"
  grep -Fq 'repair-terminal-failed' "$TIMELINE" || fail "$release release failure did not publish failed"
done

# No authenticated worker identity can yield a child-side 99% handoff, but
# never dispatcher-owned complete. The dispatcher releases only after wait and
# resolves the deferred status as failure.
if run_case '' missing; then
  fail 'unverified worker identity returned clean success'
fi
grep -Fq 'repair-terminal-complete' "$TIMELINE" && fail 'unverified worker identity published complete'
grep -Fq 'repair-terminal-failed' "$TIMELINE" || fail 'unverified worker identity left deferred status unresolved'

# If the pre-repair action-progress helper is unavailable, the dispatcher uses
# its fixed, atomic repair-only format-v2 fallback after lock release.
merv_action_progress_init() { MERV_ACTION_PROGRESS_ENABLED=0; MERV_ACTION_PROGRESS_LAST_RC=1; }
rm -f "$MERV_PROGRESS_ROOT/repair-order-token.json"
run_case || fail 'fallback terminal publication failed'
grep -Fq '"state":"complete"' "$MERV_PROGRESS_ROOT/repair-order-token.json" || \
  fail 'repair-only fallback did not publish complete'

_outside="$TEST_ROOT/outside"
mkdir "$_outside" || exit 1
ln -s "$_outside" "$TEST_ROOT/redirected" || exit 1
for _unsafe in "$TEST_ROOT/progress/../outside" "$TEST_ROOT/redirected"; do
  MERV_PROGRESS_ROOT="$_unsafe"
  if run_case; then
    fail 'fallback accepted an unsafe progress directory'
  fi
  [ ! -e "$_outside/repair-order-token.json" ] || fail 'fallback wrote outside progress root'
done

# A pre-repair helper may lack validation and claim success. The dispatcher
# must reject the same unsafe path before invoking it.
merv_action_progress_init() { MERV_ACTION_PROGRESS_ENABLED=1; MERV_ACTION_PROGRESS_LAST_RC=0; }
if run_case; then
  fail 'dispatcher trusted the older helper for an unsafe progress directory'
fi
! grep -Fq 'repair-terminal-complete' "$TIMELINE" || fail 'unsafe directory reached shared helper'

MERV_PROGRESS_ROOT="$TEST_ROOT/progress"
_record="$MERV_PROGRESS_ROOT/repair-order-token.json"
rm -f "$_record"
printf 'sentinel\n' >"$_outside/record"
ln -s "$_outside/record" "$_record" || exit 1
if run_case; then
  fail 'fallback accepted a symlinked progress record'
fi
[ -L "$_record" ] && [ "$(cat "$_outside/record")" = sentinel ] ||
  fail 'fallback replaced the record link or modified its target'

printf 'REPAIR_DISPATCH_TERMINAL_ORDER_CONTRACT_OK\n'

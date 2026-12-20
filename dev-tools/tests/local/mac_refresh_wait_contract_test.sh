#!/bin/sh
# GROUP=OBSERVATION
# COLLISION=3
# Focused contract test for the synchronous MAC refresh observation wait.
set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
TEST_ROOT="${TMPDIR:-/tmp}/mervlan_tmp/selftest.mac-refresh-wait.$$"

# Route nested production `sh` calls through the requested interpreter.
case "${1:-}" in
  dash|busybox)
    _shell_path=$(command -v "$1") || exit 1
    mkdir -p "$TEST_ROOT/bin" || exit 1
    if [ "$1" = busybox ]; then
      printf '#!/bin/sh\nexec "%s" ash "$@"\n' "$_shell_path" >"$TEST_ROOT/bin/sh"
    else
      printf '#!/bin/sh\nexec "%s" "$@"\n' "$_shell_path" >"$TEST_ROOT/bin/sh"
    fi
    chmod 700 "$TEST_ROOT/bin/sh" || exit 1
    PATH="$TEST_ROOT/bin:$PATH"
    export PATH
    ;;
esac

cleanup() {
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT HUP INT TERM

fail() {
  printf '%s\n' "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  _needle=$1
  _file=$2
  grep -F "$_needle" "$_file" >/dev/null 2>&1 || \
    fail "expected '$_needle' in $_file"
}

line_number() {
  _needle=$1
  _file=$2
  grep -n -F "$_needle" "$_file" | head -n 1 | cut -d: -f1
}

setup_case() {
  _case_name=$1
  _case_root="$TEST_ROOT/$_case_name"
  mkdir -p "$_case_root/settings" "$_case_root/functions" \
    "$_case_root/tmp" "$_case_root/locks" "$_case_root/results" \
    "$_case_root/progress" || fail "unable to create fixture $_case_name"

  cp "$BASE_DIR/functions/mac_refresh.sh" \
    "$_case_root/functions/mac_refresh.sh" || fail "unable to copy MAC refresh entrypoint"
  chmod 700 "$_case_root/functions/mac_refresh.sh" || fail "unable to mark entrypoint executable"

  cat >"$_case_root/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
MERV_TEST_ROOT="${MERV_TEST_ROOT:?}"
TMPDIR="$MERV_TEST_ROOT/tmp"
LOCKDIR="$MERV_TEST_ROOT/locks"
RESULTDIR="$MERV_TEST_ROOT/results"
MERV_PROGRESS_ROOT="$MERV_TEST_ROOT/progress"
SETTINGS_FILE="$MERV_TEST_ROOT/settings/mervlan.conf"
HW_SETTINGS_FILE="$MERV_TEST_ROOT/settings/hw.conf"
export TMPDIR LOCKDIR RESULTDIR MERV_PROGRESS_ROOT SETTINGS_FILE HW_SETTINGS_FILE
EOF

  cat >"$_case_root/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
_merv_test_log() {
  printf '%s\n' "$*" >>"$MERV_TEST_ROOT/action.log"
}
info() { _merv_test_log "INFO $*"; }
warn() { _merv_test_log "WARN $*"; }
error() { _merv_test_log "ERROR $*"; }
EOF

  cat >"$_case_root/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF

  cat >"$_case_root/settings/lib_action_progress.sh" <<'EOF'
LIB_ACTION_PROGRESS_LOADED=1
merv_action_progress_init() {
  printf 'progress-init\n' >>"$MERV_TEST_ROOT/timeline"
}
merv_action_progress_update() {
  printf 'progress-update %s\n' "$*" >>"$MERV_TEST_ROOT/timeline"
}
merv_action_progress_complete() {
  printf 'progress-complete\n' >>"$MERV_TEST_ROOT/timeline"
  printf 'success\n' >"$MERV_TEST_ROOT/progress-final"
}
merv_action_progress_fail() {
  printf 'progress-fail %s\n' "$*" >>"$MERV_TEST_ROOT/timeline"
  printf 'failure %s\n' "$*" >"$MERV_TEST_ROOT/progress-final"
}
EOF

  cat >"$_case_root/functions/post_apply_worker.sh" <<'EOF'
#!/bin/sh
set -u

_action=${1:-status}
_trace="$MERV_TEST_ROOT/worker.trace"
_attempt_file="$MERV_TEST_ROOT/attempts"
printf '%s\n' "$_action" >>"$MERV_TEST_ROOT/worker.initializations"

_run_attempt() {
  _attempt=0
  if [ -f "$_attempt_file" ]; then
    _attempt=$(cat "$_attempt_file")
  fi
  _attempt=$((_attempt + 1))
  printf '%s\n' "$_attempt" >"$_attempt_file"

  case "${MERV_WORKER_SCENARIO:-immediate}" in
    immediate)
      : >"$MERV_TEST_ROOT/snapshot.completed"
      printf 'snapshot-complete\n' >>"$_trace"
      : >"$MERV_TEST_ROOT/collection.completed"
      printf 'collection-complete\n' >>"$_trace"
      printf 'worker-complete\n' >>"$MERV_TEST_ROOT/timeline"
      printf 'run attempt=%s rc=0\n' "$_attempt" >>"$_trace"
      return 0
      ;;
    defer-success)
      if [ "$_attempt" -eq 1 ]; then
        printf 'run attempt=%s rc=75\n' "$_attempt" >>"$_trace"
        return 75
      fi
      : >"$MERV_TEST_ROOT/snapshot.completed"
      printf 'snapshot-complete\n' >>"$_trace"
      : >"$MERV_TEST_ROOT/collection.completed"
      printf 'collection-complete\n' >>"$_trace"
      printf 'worker-complete\n' >>"$MERV_TEST_ROOT/timeline"
      printf 'run attempt=%s rc=0\n' "$_attempt" >>"$_trace"
      return 0
      ;;
    timeout)
      printf 'run attempt=%s rc=75\n' "$_attempt" >>"$_trace"
      return 75
      ;;
    failure)
      printf 'run attempt=%s rc=1\n' "$_attempt" >>"$_trace"
      return 1
      ;;
    *)
      printf 'run attempt=%s rc=2\n' "$_attempt" >>"$_trace"
      return 2
      ;;
  esac
}

_run_wait() {
  _max=${1:-120}
  case "$_max" in
    ''|*[!0-9]*) return 2 ;;
  esac
  printf 'run-wait %s\n' "$_max" >>"$_trace"
  _started=$(date +%s 2>/dev/null || printf '0')
  _deadline=$((_started + _max))
  while :; do
    _run_attempt
    _rc=$?
    case "$_rc" in
      0)
        [ -f "$MERV_TEST_ROOT/snapshot.completed" ] && \
          [ -f "$MERV_TEST_ROOT/collection.completed" ] && return 0
        ;;
      75) ;;
      *) return "$_rc" ;;
    esac
    _now=$(date +%s 2>/dev/null || printf '0')
    if [ "$_now" -ge "$_deadline" ]; then
      return 75
    fi
    sleep 1
  done
}

case "$_action" in
  request)
    [ "${2:-}" = snapshot-reset ] && [ "${3:-}" = collect ] || exit 2
    printf 'request %s %s\n' "$2" "$3" >>"$_trace"
    : >"$MERV_TEST_ROOT/snapshot.requested"
    : >"$MERV_TEST_ROOT/collection.requested"
    exit 0
    ;;
  request-wait)
    [ "${2:-}" = 2 ] && [ "${3:-}" = snapshot-reset ] && \
      [ "${4:-}" = collect ] || exit 2
    printf 'request-wait %s %s %s\n' "$2" "$3" "$4" >>"$_trace"
    if [ "${MERV_WORKER_SCENARIO:-immediate}" = request-failure ]; then
      printf 'request failed\n' >>"$_trace"
      exit 76
    fi
    : >"$MERV_TEST_ROOT/snapshot.requested"
    : >"$MERV_TEST_ROOT/collection.requested"
    printf 'snapshot_requested=1 collection_requested=1\n'
    printf 'live observation output\n'
    _run_wait "$2"
    exit $?
    ;;
  run)
    _run_attempt
    exit $?
    ;;
  run-wait)
    _run_wait "${2:-120}"
    exit $?
    ;;
  status)
    _snapshot_complete=0
    _collection_complete=0
    [ -f "$MERV_TEST_ROOT/snapshot.completed" ] && _snapshot_complete=1
    [ -f "$MERV_TEST_ROOT/collection.completed" ] && _collection_complete=1
    printf 'snapshot requested=1 completed=%s; collection requested=1 completed=%s\n' \
      "$_snapshot_complete" "$_collection_complete"
    exit 0
    ;;
  *)
    exit 2
    ;;
esac
EOF
  chmod 700 "$_case_root/functions/post_apply_worker.sh" || \
    fail "unable to mark worker fixture executable"
}

run_case() {
  _case_name=$1
  _scenario=$2
  _expected_rc=$3
  setup_case "$_case_name"

  _rc=0
  MERV_BASE="$_case_root" \
    MERV_TEST_ROOT="$_case_root" \
    MERV_WORKER_SCENARIO="$_scenario" \
    MERV_OBS_AUTOSTART_WAIT_SEC=2 \
    sh "$_case_root/functions/mac_refresh.sh" >"$_case_root/output" 2>&1 || _rc=$?

  [ "$_rc" -eq "$_expected_rc" ] || \
    fail "$_scenario returned $_rc, expected $_expected_rc (see $_case_root/output)"
  assert_contains "request-wait 2 snapshot-reset collect" "$_case_root/worker.trace"
  [ "$(wc -l <"$_case_root/worker.initializations")" -eq 2 ] || \
    fail "$_scenario initialized more than one coordinator plus status"
  [ "$(sed -n '1p' "$_case_root/worker.initializations")" = request-wait ] || \
    fail "$_scenario did not use one combined coordinator invocation"
  [ "$(sed -n '2p' "$_case_root/worker.initializations")" = status ] || \
    fail "$_scenario omitted the final status read"
  [ -f "$_case_root/snapshot.requested" ] || fail "snapshot request was not published"
  [ -f "$_case_root/collection.requested" ] || fail "collection request was not published"
  assert_contains 'live observation output' "$_case_root/output"
}

setup_case request_failure
_request_failure_rc=0
MERV_BASE="$TEST_ROOT/request_failure" \
  MERV_TEST_ROOT="$TEST_ROOT/request_failure" \
  MERV_WORKER_SCENARIO=request-failure \
  MERV_OBS_AUTOSTART_WAIT_SEC=2 \
  sh "$TEST_ROOT/request_failure/functions/mac_refresh.sh" \
  >"$TEST_ROOT/request_failure/output" 2>&1 || _request_failure_rc=$?
[ "$_request_failure_rc" -eq 1 ] || fail "request failure returned $_request_failure_rc, expected 1"
assert_contains 'failed to publish observation generations' "$TEST_ROOT/request_failure/action.log"
[ ! -f "$TEST_ROOT/request_failure/snapshot.requested" ] || fail 'failed request published snapshot generation'
[ "$(wc -l <"$TEST_ROOT/request_failure/worker.initializations")" -eq 1 ] || \
  fail 'failed request launched a separate wait or status process'

printf '%s\n' 'PASS: request failure remains distinct from observation execution failure'

run_case immediate immediate 0
assert_contains 'success' "$TEST_ROOT/immediate/progress-final"
[ -f "$TEST_ROOT/immediate/snapshot.completed" ] || fail "immediate snapshot did not complete"
[ -f "$TEST_ROOT/immediate/collection.completed" ] || fail "immediate collection did not complete"

run_case defer_success defer-success 0
assert_contains 'success' "$TEST_ROOT/defer_success/progress-final"
assert_contains 'run-wait 2' "$TEST_ROOT/defer_success/worker.trace"
assert_contains 'run attempt=1 rc=75' "$TEST_ROOT/defer_success/worker.trace"
assert_contains 'run attempt=2 rc=0' "$TEST_ROOT/defer_success/worker.trace"
[ -f "$TEST_ROOT/defer_success/snapshot.completed" ] || fail "deferred snapshot did not complete"
[ -f "$TEST_ROOT/defer_success/collection.completed" ] || fail "deferred collection did not complete"
_worker_line=$(line_number 'worker-complete' "$TEST_ROOT/defer_success/timeline")
_progress_line=$(line_number 'progress-complete' "$TEST_ROOT/defer_success/timeline")
[ -n "$_worker_line" ] && [ -n "$_progress_line" ] || fail "missing completion timeline markers"
[ "$_worker_line" -lt "$_progress_line" ] || \
  fail "MAC refresh reported completion before worker completion"

run_case timeout timeout 75
assert_contains 'failure' "$TEST_ROOT/timeout/progress-final"
assert_contains 'run-wait 2' "$TEST_ROOT/timeout/worker.trace"
assert_contains 'deferred/failed (rc=75); pending generation retained' "$TEST_ROOT/timeout/action.log"
[ ! -f "$TEST_ROOT/timeout/snapshot.completed" ] || fail "timeout completed snapshot unexpectedly"
[ ! -f "$TEST_ROOT/timeout/collection.completed" ] || fail "timeout completed collection unexpectedly"

run_case genuine_failure failure 1
assert_contains 'failure' "$TEST_ROOT/genuine_failure/progress-final"
assert_contains 'run-wait 2' "$TEST_ROOT/genuine_failure/worker.trace"
assert_contains 'run attempt=1 rc=1' "$TEST_ROOT/genuine_failure/worker.trace"
[ ! -f "$TEST_ROOT/genuine_failure/snapshot.completed" ] || fail "failed run completed snapshot unexpectedly"
assert_contains 'deferred/failed (rc=1); pending generation retained' "$TEST_ROOT/genuine_failure/action.log"

_failed_snapshot_line=$(line_number 'progress-fail' "$TEST_ROOT/genuine_failure/timeline")
[ -n "$_failed_snapshot_line" ] || fail 'execution failure did not terminally fail progress'

# N2: Real post_apply_worker.sh cleanup failure after data publication must:
# 1) fail direct waiter (run-wait) with hard failure (not 0 or 75),
# 2) fail a concurrent waiter after waiting for cleanup (not 0 from counters),
# 3) fail mac_refresh.sh with cleanup-specific progress/log distinct from deferral.
setup_real_worker_case() {
  _rw_case="$1"
  _rw_root="$TEST_ROOT/$_rw_case"
  mkdir -p "$_rw_root/settings" "$_rw_root/functions" "$_rw_root/tmp" "$_rw_root/locks" "$_rw_root/results" "$_rw_root/progress" || fail "mkdir $_rw_case"
  cp "$BASE_DIR/functions/post_apply_worker.sh" "$_rw_root/functions/post_apply_worker.sh" || fail "cp worker"
  cp "$BASE_DIR/functions/mac_refresh.sh" "$_rw_root/functions/mac_refresh.sh" || fail "cp mac_refresh"
  chmod 700 "$_rw_root/functions/post_apply_worker.sh" "$_rw_root/functions/mac_refresh.sh" || fail "chmod"
  for _rl in lib_identity.sh lib_owner_lock.sh; do
    cp "$BASE_DIR/settings/$_rl" "$_rw_root/settings/$_rl" || fail "cp $_rl"
  done
  cat >"$_rw_root/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
MERV_TEST_ROOT="${MERV_TEST_ROOT:?}"
TMPDIR="$MERV_TEST_ROOT/tmp"
LOCKDIR="$MERV_TEST_ROOT/locks"
RESULTDIR="$MERV_TEST_ROOT/results"
MERV_PROGRESS_ROOT="$MERV_TEST_ROOT/progress"
SETTINGS_FILE="$MERV_TEST_ROOT/settings/mervlan.conf"
HW_SETTINGS_FILE="$MERV_TEST_ROOT/settings/hw.conf"
MAX_SSIDS=4
MERV_NODE_ID=none
export TMPDIR LOCKDIR RESULTDIR MERV_PROGRESS_ROOT SETTINGS_FILE HW_SETTINGS_FILE MAX_SSIDS MERV_NODE_ID
EOF
  cat >"$_rw_root/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
_merv_test_log() { printf '%s\n' "$*" >>"$MERV_TEST_ROOT/action.log"; }
info() { _merv_test_log "INFO $*"; }
warn() { _merv_test_log "WARN $*"; }
error() { _merv_test_log "ERROR $*"; }
EOF
  cat >"$_rw_root/settings/lib_json.sh" <<'EOF'
LIB_JSON_LOADED=1
json_get_int() { printf '4\n'; }
json_get_flag() { printf '%s\n' "${2:-}"; }
json_get_section_value() { printf ''; }
EOF
  cat >"$_rw_root/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_proc_start_time() { merv_identity_proc_start "$1" "${2:-/proc}"; }
merv_process_identity_matches() { merv_identity_matches "$1" "$2" "${3:-/proc}"; }
merv_lock_state() { merv_owner_lock_state "$@"; }
EOF
  cat >"$_rw_root/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF
  cat >"$_rw_root/settings/lib_ssid_filter.sh" <<'EOF'
LIB_SSID_FILTER_LOADED=1
merv_cap_ssids() { printf '%s\n' "${1:-4}"; }
ssid_filter_init() { :; }
EOF
  cat >"$_rw_root/settings/lib_action_ack.sh" <<'EOF'
LIB_ACTION_ACK_LOADED=1
EOF
  cat >"$_rw_root/settings/lib_action_progress.sh" <<'EOF'
LIB_ACTION_PROGRESS_LOADED=1
merv_action_progress_init() { :; }
merv_action_progress_update() { :; }
merv_action_progress_complete() { printf 'success %s\n' "$*" >"$MERV_TEST_ROOT/progress-final"; }
merv_action_progress_fail() { printf 'failure %s\n' "$*" >"$MERV_TEST_ROOT/progress-final"; }
EOF
  cat >"$_rw_root/settings/mac_shield_snapshot.sh" <<'EOF'
LIB_MAC_SHIELD_SNAPSHOT_LOADED=1
merv_mac_is_main() { return 0; }
merv_mac_node_operation_lock_leave() {
  [ "${MERV_TEST_FAIL_LEAVE:-0}" = 1 ] && return 1
  return 0
}
EOF
  cat >"$_rw_root/functions/fake_snapshot.sh" <<'EOF'
#!/bin/sh
_c=$(cat "$MERV_TEST_ROOT/snap.count" 2>/dev/null || printf '0')
printf '%s\n' "$((_c + 1))" >"$MERV_TEST_ROOT/snap.count"
exit 0
EOF
  cat >"$_rw_root/functions/fake_collect.sh" <<'EOF'
#!/bin/sh
_c=$(cat "$MERV_TEST_ROOT/coll.count" 2>/dev/null || printf '0')
printf '%s\n' "$((_c + 1))" >"$MERV_TEST_ROOT/coll.count"
exit 0
EOF
  chmod 700 "$_rw_root/functions/fake_snapshot.sh" "$_rw_root/functions/fake_collect.sh" || fail "chmod fakes"
}

# N2a: Direct mac_refresh.sh + real worker cleanup failure after publication.
setup_real_worker_case real_cleanup_fail
_rc=0
MERV_BASE="$TEST_ROOT/real_cleanup_fail" \
  MERV_TEST_ROOT="$TEST_ROOT/real_cleanup_fail" \
  MERV_OBS_SNAPSHOT_CMD="$TEST_ROOT/real_cleanup_fail/functions/fake_snapshot.sh" \
  MERV_OBS_COLLECTION_CMD="$TEST_ROOT/real_cleanup_fail/functions/fake_collect.sh" \
  MERV_TEST_FAIL_LEAVE=1 \
  MERV_OBS_AUTOSTART_WAIT_SEC=5 \
  sh "$TEST_ROOT/real_cleanup_fail/functions/mac_refresh.sh" >"$TEST_ROOT/real_cleanup_fail/output" 2>&1 || _rc=$?
[ "$_rc" -eq 2 ] || fail "real_cleanup_fail returned $_rc, expected 2"
[ "$(cat "$TEST_ROOT/real_cleanup_fail/snap.count")" = "1" ] || fail "real_cleanup_fail expected 1 snapshot publication"
[ "$(cat "$TEST_ROOT/real_cleanup_fail/coll.count")" = "1" ] || fail "real_cleanup_fail expected 1 collection publication"
assert_contains 'status=cleanup_failed' "$TEST_ROOT/real_cleanup_fail/locks/observation/worker.result"
assert_contains 'cleanup/recovery failed' "$TEST_ROOT/real_cleanup_fail/action.log"
assert_contains 'failure MAC shield refresh cleanup failed' "$TEST_ROOT/real_cleanup_fail/progress-final"

# N2b: Pause after worker.lock release but before the original result rename.
# A second worker may see already-completed counters in this exact window.
setup_real_worker_case concurrent_cleanup_fail
_race_root="$TEST_ROOT/concurrent_cleanup_fail"
sed 's/^merv_owner_lock_release() {/merv_owner_lock_release_real() {/' \
  "$BASE_DIR/settings/lib_owner_lock.sh" >"$_race_root/settings/lib_owner_lock.sh"
cat >>"$_race_root/settings/lib_owner_lock.sh" <<'EOF'
merv_owner_lock_release() {
  merv_owner_lock_release_real "$@" || return $?
  case "${MERV_TEST_PAUSE_AFTER_RELEASE:-0}:$1" in
    1:*/observation/worker.lock)
      : >"$MERV_TEST_ROOT/in_cleanup"
      _w=0
      while [ "$_w" -lt 10 ] && [ ! -f "$MERV_TEST_ROOT/release_cleanup" ]; do
        sleep 1
        _w=$((_w + 1))
      done
      ;;
  esac
  return 0
}
EOF
MERV_BASE="$TEST_ROOT/concurrent_cleanup_fail" \
  MERV_TEST_ROOT="$TEST_ROOT/concurrent_cleanup_fail" \
  MERV_OBS_NO_AUTOSTART=1 \
  sh "$TEST_ROOT/concurrent_cleanup_fail/functions/post_apply_worker.sh" request snapshot-reset collect >/dev/null 2>&1 || fail "concurrent request failed"

MERV_BASE="$TEST_ROOT/concurrent_cleanup_fail" \
  MERV_TEST_ROOT="$TEST_ROOT/concurrent_cleanup_fail" \
  MERV_OBS_SNAPSHOT_CMD="$TEST_ROOT/concurrent_cleanup_fail/functions/fake_snapshot.sh" \
  MERV_OBS_COLLECTION_CMD="$TEST_ROOT/concurrent_cleanup_fail/functions/fake_collect.sh" \
  MERV_TEST_FAIL_LEAVE=1 \
  MERV_TEST_PAUSE_AFTER_RELEASE=1 \
  sh "$TEST_ROOT/concurrent_cleanup_fail/functions/post_apply_worker.sh" run >/dev/null 2>&1 &
_w1_pid=$!

_i=0
while [ "$_i" -lt 15 ] && [ ! -f "$TEST_ROOT/concurrent_cleanup_fail/in_cleanup" ]; do
  sleep 1
  _i=$((_i + 1))
done
[ -f "$TEST_ROOT/concurrent_cleanup_fail/in_cleanup" ] || { kill -KILL "$_w1_pid" 2>/dev/null || :; fail "worker1 did not enter cleanup"; }

# Counters have advanced and worker.lock is gone. The result is still pending.
assert_contains 'snapshot_completed_generation=1' "$TEST_ROOT/concurrent_cleanup_fail/locks/observation/request.state"
assert_contains 'collection_completed_generation=1' "$TEST_ROOT/concurrent_cleanup_fail/locks/observation/request.state"
[ ! -e "$_race_root/locks/observation/worker.lock" ] || fail "first worker did not release its lock"
[ ! -e "$_race_root/locks/observation/worker.result" ] || fail "first worker published before the barrier"

# Start a concurrent waiter while the first worker still owns finalization.
(
  MERV_BASE="$TEST_ROOT/concurrent_cleanup_fail" \
    MERV_TEST_ROOT="$TEST_ROOT/concurrent_cleanup_fail" \
    MERV_OBS_SNAPSHOT_CMD="$TEST_ROOT/concurrent_cleanup_fail/functions/fake_snapshot.sh" \
    MERV_OBS_COLLECTION_CMD="$TEST_ROOT/concurrent_cleanup_fail/functions/fake_collect.sh" \
    sh "$TEST_ROOT/concurrent_cleanup_fail/functions/post_apply_worker.sh" run-wait 10 >/dev/null 2>&1
  printf '%s\n' "$?" >"$TEST_ROOT/concurrent_cleanup_fail/waiter2.rc"
) &
_w2_pid=$!

sleep 2
[ ! -f "$TEST_ROOT/concurrent_cleanup_fail/waiter2.rc" ] || fail "concurrent waiter returned before worker cleanup settled"
: >"$TEST_ROOT/concurrent_cleanup_fail/release_cleanup"
wait "$_w1_pid" 2>/dev/null
_w1_rc=$?
wait "$_w2_pid" 2>/dev/null || :
_w2_rc=$(cat "$TEST_ROOT/concurrent_cleanup_fail/waiter2.rc" 2>/dev/null || printf 'missing')
[ "$_w1_rc" -eq 2 ] || fail "worker1 exited $_w1_rc, expected 2"
[ "$_w2_rc" -eq 2 ] || fail "concurrent waiter exited $_w2_rc, expected 2"
[ "$(cat "$TEST_ROOT/concurrent_cleanup_fail/snap.count")" = "1" ] || fail "concurrent waiter repeated destructive reset"

# A subsequent snapshot-only worker may confirm its new snapshot, but it
# cannot confirm collection work whose worker never finished cleanup.
race_worker() {
  MERV_BASE="$_race_root" MERV_TEST_ROOT="$_race_root" MERV_OBS_NO_AUTOSTART=1 \
    MERV_OBS_SNAPSHOT_CMD="$_race_root/functions/fake_snapshot.sh" \
    MERV_OBS_COLLECTION_CMD="$_race_root/functions/fake_collect.sh" \
    sh "$_race_root/functions/post_apply_worker.sh" "$@"
}
race_worker request snapshot >/dev/null 2>&1 || fail "next snapshot request failed"
race_worker run >/dev/null 2>&1 || fail "next snapshot run failed"
assert_contains 'snapshot_completed=2' "$_race_root/locks/observation/worker.result"
assert_contains 'collection_completed=0' "$_race_root/locks/observation/worker.result"
_rc=0
race_worker run-wait 0 >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 2 ] || fail "snapshot-only worker confirmed failed collection (rc=$_rc)"
race_worker request collect >/dev/null 2>&1 || fail "fresh collection request failed"
race_worker run-wait 0 >/dev/null 2>&1 || fail "a freshly collected generation did not settle"
assert_contains 'collection_completed=2' "$_race_root/locks/observation/worker.result"

printf '%s\n' 'MAC_REFRESH_WAIT_CONTRACT_OK'

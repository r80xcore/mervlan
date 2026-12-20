#!/bin/sh
# GROUP=NODES CORE
# COLLISION=EXCLUSIVE
# The manager-first TERM race failed under suite load. Keep the real timings.
# Focused local regression for gated detached-runner startup, serialized
# terminal publication, and authenticated cancellation.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
RUNNER="$BASE_DIR/functions/mervlan_node_runner.sh"
TEST_ROOT="/tmp/mervlan_tmp/selftest.node-runner-cancel.$$"
STATUS_ROOT="$TEST_ROOT/node_runs"
umask 077
mkdir -p "$STATUS_ROOT" || exit 1

PIDS_TO_CLEAN=""
cleanup() {
  for _p in $PIDS_TO_CLEAN; do
    kill -CONT "$_p" 2>/dev/null || :
    kill -KILL "$_p" 2>/dev/null || :
  done
  rm -rf "$TEST_ROOT"
}
trap cleanup 0 1 2 3 15

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

wait_for_file() {
  _wf_path="$1"
  _wf_max="${2:-50}"
  _wf_i=0
  while [ "$_wf_i" -lt "$_wf_max" ]; do
    [ -f "$_wf_path" ] && return 0
    sleep 1
    _wf_i=$((_wf_i + 1))
  done
  return 1
}

# 1. Existing baseline: cancel a live authenticated process and transition to failed.
mkdir -p "$STATUS_ROOT/1-1" || exit 1
sleep 60 &
_child_pid=$!
PIDS_TO_CLEAN="$PIDS_TO_CLEAN $_child_pid"
_child_start=$(awk '{print $22}' "/proc/$_child_pid/stat" 2>/dev/null || printf '')
_started=$(date +%s 2>/dev/null || printf '')
case "$_child_pid:$_child_start:$_started" in *[!0-9:]*|:*|*::*) fail "baseline identity" ;; esac
cat > "$STATUS_ROOT/1-1/node_1.status" <<EOF
format_version=1
run_id=1-1
node_id=1
state=started
pid=$_child_pid
proc_start_time=$_child_start
started_epoch=$_started
completed_epoch=0
exit_code=
reason=started
EOF

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$BASE_DIR/functions/mervlan_manager.sh" \
  sh "$RUNNER" cancel 1-1 1 >/dev/null 2>&1 || fail "baseline cancel failed"

kill -0 "$_child_pid" 2>/dev/null && {
  _st=$(awk '{print $3}' "/proc/$_child_pid/stat" 2>/dev/null || printf '')
  [ "$_st" = "Z" ] || fail "baseline child still alive"
}
grep -q '^state=failed$' "$STATUS_ROOT/1-1/node_1.status" || fail "baseline status not failed"
grep -q '^reason=runner-cancelled$' "$STATUS_ROOT/1-1/node_1.status" || fail "baseline reason mismatch"
wait "$_child_pid" 2>/dev/null || :

# Repeated cancel on terminal status must be safe and idempotent.
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$BASE_DIR/functions/mervlan_manager.sh" \
  sh "$RUNNER" cancel 1-1 1 >/dev/null 2>&1 || fail "repeated cancel failed"
grep -q '^reason=runner-cancelled$' "$STATUS_ROOT/1-1/node_1.status" || fail "repeated cancel altered reason"

# Helper fake manager that records a mutation marker and optionally waits.
MUT_MARKER="$TEST_ROOT/mutated"
FAKE_MGR="$TEST_ROOT/fake_mgr.sh"
cat > "$FAKE_MGR" <<EOF
#!/bin/sh
printf 'mutated\n' >> "$MUT_MARKER"
exit 0
EOF
chmod 755 "$FAKE_MGR"

# 2. Forced initial identity failure: non-success launch, no status file, no mutation.
rm -f "$MUT_MARKER"
_out=$(MERV_BASE="$BASE_DIR" \
  MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
  MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  MERV_NODE_RUNNER_FAULT="identity" \
  MERV_NODE_RUNNER_START_WAIT_SEC=5 \
  sh "$RUNNER" start 2-1 1 2>/dev/null)
_rc=$?
[ "$_rc" -ne 0 ] || fail "identity fault should fail start (out=$_out)"
[ ! -e "$STATUS_ROOT/2-1/node_1.status" ] || fail "identity fault should not publish status"
[ ! -e "$MUT_MARKER" ] || fail "identity fault allowed detached mutation"

# Check the unverified-PID branch directly without signaling a real process.
(
  awk '/^mnr_abort_own_child\(\) \{/{p=1} p; p && /^}/{exit}' \
    "$RUNNER" >"$TEST_ROOT/abort-child.fn"
  . "$TEST_ROOT/abort-child.fn"
  kill() { : >"$TEST_ROOT/unverified-signal"; }
  wait() { [ "$1" = "$MNR_CHILD_PID" ] && : >"$TEST_ROOT/unverified-wait"; }
  MNR_CHILD_PID=123 MNR_CHILD_START="" MNR_CHILD_REAPED=0 MNR_GATE_DIR=""
  mnr_abort_own_child
  [ "$MNR_CHILD_REAPED" -eq 1 ] && [ -f "$TEST_ROOT/unverified-wait" ] &&
    [ ! -e "$TEST_ROOT/unverified-signal" ]
) || fail "identity failure did not wait without signaling"

# 3. Forced started publication failure: non-success launch, no status file, no mutation.
rm -f "$MUT_MARKER"
_out=$(MERV_BASE="$BASE_DIR" \
  MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
  MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  MERV_NODE_RUNNER_FAULT="publish-started" \
  MERV_NODE_RUNNER_START_WAIT_SEC=5 \
  sh "$RUNNER" start 2-2 1 2>/dev/null)
_rc=$?
[ "$_rc" -ne 0 ] || fail "publish-started fault should fail start (out=$_out)"
[ ! -e "$STATUS_ROOT/2-2/node_1.status" ] || fail "publish-started fault should not publish status"
[ ! -e "$MUT_MARKER" ] || fail "publish-started fault allowed detached mutation"

# 4. Forced gate-open failure: runner fails cleanly, status=failed (runner-gate-failed), no mutation.
rm -f "$MUT_MARKER"
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
MERV_NODE_RUNNER_FAULT="gate-open" \
  sh "$RUNNER" run 2-3 1 >/dev/null 2>&1 && fail "gate-open fault should fail run"
[ ! -e "$MUT_MARKER" ] || fail "gate-open fault allowed detached mutation"
grep -q '^state=failed$' "$STATUS_ROOT/2-3/node_1.status" || fail "gate-open fault should publish failed"
grep -q '^reason=runner-gate-failed$' "$STATUS_ROOT/2-3/node_1.status" || fail "gate-open reason mismatch"

# 5. Normal run + duplicate launch refusal (no second mutation, complete preserved).
rm -f "$MUT_MARKER"
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  sh "$RUNNER" run 2-4 1 >/dev/null 2>&1 || fail "normal run failed"
grep -q '^state=complete$' "$STATUS_ROOT/2-4/node_1.status" || fail "normal run not complete"
[ "$(wc -l < "$MUT_MARKER" | awk '{print $1}')" = "1" ] || fail "normal run mutation count mismatch"
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  sh "$RUNNER" start 2-4 1 >/dev/null 2>&1 && fail "duplicate start should fail"
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  sh "$RUNNER" run 2-4 1 >/dev/null 2>&1 && fail "duplicate run should fail"
[ "$(wc -l < "$MUT_MARKER" | awk '{print $1}')" = "1" ] || fail "duplicate launch mutated"
grep -q '^state=complete$' "$STATUS_ROOT/2-4/node_1.status" || fail "duplicate launch altered status"

# 6. Manager-first race: manager traps TERM, completes cleanly while cancel waits;
#    cancel must preserve state=complete (manager-complete).
MGR_FIRST_READY="$TEST_ROOT/mgr_first_ready"
MGR_FIRST="$TEST_ROOT/mgr_first.sh"
cat > "$MGR_FIRST" <<EOF
#!/bin/sh
trap 'exit 0' TERM
: > "$MGR_FIRST_READY"
_i=0
while [ "\$_i" -lt 20 ]; do
  sleep 1
  _i=\$((_i + 1))
done
exit 0
EOF
chmod 755 "$MGR_FIRST"

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$MGR_FIRST" \
  sh "$RUNNER" run 3-1 1 >/dev/null 2>&1 &
_run_pid=$!
PIDS_TO_CLEAN="$PIDS_TO_CLEAN $_run_pid"
wait_for_file "$MGR_FIRST_READY" 15 || fail "mgr_first did not start"

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$MGR_FIRST" \
MERV_NODE_RUNNER_TERM_WAIT_SEC=3 \
  sh "$RUNNER" cancel 3-1 1 >/dev/null 2>&1 || {
    _cancel_rc=$?
    grep -E '^(state|reason)=[a-z-]+$' "$STATUS_ROOT/3-1/node_1.status" >&2 || :
    fail "mgr_first cancel failed (exit $_cancel_rc)"
  }
wait "$_run_pid" 2>/dev/null || fail "mgr_first runner did not exit 0"
grep -q '^state=complete$' "$STATUS_ROOT/3-1/node_1.status" || fail "mgr_first status overwritten"
grep -q '^reason=manager-complete$' "$STATUS_ROOT/3-1/node_1.status" || fail "mgr_first reason overwritten"

# 7. Cancel-first race + TERM->KILL escalation: manager ignores TERM; pause runner
#    with SIGSTOP so cancel publishes runner-cancelled first; resume runner and
#    verify runner preserves runner-cancelled.
MGR_STUBBORN_READY="$TEST_ROOT/mgr_stubborn_ready"
MGR_STUBBORN="$TEST_ROOT/mgr_stubborn.sh"
cat > "$MGR_STUBBORN" <<EOF
#!/bin/sh
trap '' TERM
: > "$MGR_STUBBORN_READY"
sleep 60
EOF
chmod 755 "$MGR_STUBBORN"

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$MGR_STUBBORN" \
  sh "$RUNNER" run 3-2 1 >/dev/null 2>&1 &
_run_pid2=$!
PIDS_TO_CLEAN="$PIDS_TO_CLEAN $_run_pid2"
wait_for_file "$MGR_STUBBORN_READY" 15 || fail "mgr_stubborn did not start"

kill -STOP "$_run_pid2" 2>/dev/null || fail "failed to pause runner"
MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_MANAGER="$MGR_STUBBORN" \
MERV_NODE_RUNNER_TERM_WAIT_SEC=1 \
MERV_NODE_RUNNER_KILL_WAIT_SEC=3 \
  sh "$RUNNER" cancel 3-2 1 >/dev/null 2>&1 || fail "cancel-first cancel failed"
grep -q '^state=failed$' "$STATUS_ROOT/3-2/node_1.status" || fail "cancel-first status not failed"
grep -q '^reason=runner-cancelled$' "$STATUS_ROOT/3-2/node_1.status" || fail "cancel-first reason mismatch"

kill -CONT "$_run_pid2" 2>/dev/null || :
wait "$_run_pid2" 2>/dev/null || :
grep -q '^state=failed$' "$STATUS_ROOT/3-2/node_1.status" || fail "runner overwrote cancel state"
grep -q '^reason=runner-cancelled$' "$STATUS_ROOT/3-2/node_1.status" || fail "runner overwrote cancel reason"

# 8. Unreadable identity remains unresolved: cancel must fail, not kill, and keep started.
mkdir -p "$STATUS_ROOT/4-1" "$TEST_ROOT/fake_proc_unread" || exit 1
sleep 60 &
_u_pid=$!
PIDS_TO_CLEAN="$PIDS_TO_CLEAN $_u_pid"
_u_start=$(awk '{print $22}' "/proc/$_u_pid/stat" 2>/dev/null || printf '')
mkdir -p "$TEST_ROOT/fake_proc_unread/$_u_pid"
printf 'malformed\n' > "$TEST_ROOT/fake_proc_unread/$_u_pid/stat"
cat > "$STATUS_ROOT/4-1/node_1.status" <<EOF
format_version=1
run_id=4-1
node_id=1
state=started
pid=$_u_pid
proc_start_time=$_u_start
started_epoch=$_started
completed_epoch=0
exit_code=
reason=started
EOF

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_PROC_ROOT="$TEST_ROOT/fake_proc_unread" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  sh "$RUNNER" cancel 4-1 1 >/dev/null 2>&1 && fail "unreadable identity cancel should fail"
kill -0 "$_u_pid" 2>/dev/null || fail "unreadable identity killed live process"
grep -q '^state=started$' "$STATUS_ROOT/4-1/node_1.status" || fail "unreadable identity altered status"
kill -KILL "$_u_pid" 2>/dev/null || :
wait "$_u_pid" 2>/dev/null || :

# 9. Stale PID reuse: cancel must NOT kill the reused process, and must report cancelled.
mkdir -p "$STATUS_ROOT/4-2" "$TEST_ROOT/fake_proc_reused" || exit 1
sleep 60 &
_r_pid=$!
PIDS_TO_CLEAN="$PIDS_TO_CLEAN $_r_pid"
_r_start=$(awk '{print $22}' "/proc/$_r_pid/stat" 2>/dev/null || printf '')
_r_other=$((_r_start + 999))
mkdir -p "$TEST_ROOT/fake_proc_reused/$_r_pid"
printf '%s (sleep) S 1 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 %s 0 0\n' "$_r_pid" "$_r_other" > "$TEST_ROOT/fake_proc_reused/$_r_pid/stat"
cat > "$STATUS_ROOT/4-2/node_1.status" <<EOF
format_version=1
run_id=4-2
node_id=1
state=started
pid=$_r_pid
proc_start_time=$_r_start
started_epoch=$_started
completed_epoch=0
exit_code=
reason=started
EOF

MERV_BASE="$BASE_DIR" \
MERV_NODE_STATUS_ROOT="$STATUS_ROOT" \
MERV_NODE_RUNNER_PROC_ROOT="$TEST_ROOT/fake_proc_reused" \
MERV_NODE_RUNNER_MANAGER="$FAKE_MGR" \
  sh "$RUNNER" cancel 4-2 1 >/dev/null 2>&1 || fail "reused PID cancel failed"
kill -0 "$_r_pid" 2>/dev/null || fail "reused PID cancel killed unrelated process"
grep -q '^state=failed$' "$STATUS_ROOT/4-2/node_1.status" || fail "reused PID status not failed"
grep -q '^reason=runner-cancelled$' "$STATUS_ROOT/4-2/node_1.status" || fail "reused PID reason mismatch"
kill -KILL "$_r_pid" 2>/dev/null || :
wait "$_r_pid" 2>/dev/null || :

printf 'NODE_RUNNER_CANCEL_CONTRACT_OK\n'

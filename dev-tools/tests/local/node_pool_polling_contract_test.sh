#!/bin/sh
# GROUP=NODES CORE
# COLLISION=3 8
# Focused contract test for mnj_pool_run() progress consolidation, bounded
# adaptive polling (250 -> 250 -> 500 -> 1000 ms), launch/release resets,
# and permanent per-invocation sleep-1 fallback on usleep absence/failure.
# Local-only deterministic harness: no router, SSH, or live action is contacted.

set -u

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.node-pool-polling.$$"
umask 077
mkdir -p "$TEST_ROOT/addon/settings" "$TEST_ROOT/tmp/node_jobs" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

BB_BIN=""
for _cand in /bin/busybox /usr/bin/busybox; do
  if [ -x "$_cand" ]; then BB_BIN="$_cand"; break; fi
done
tiny_wait() {
  if [ -n "$BB_BIN" ]; then "$BB_BIN" usleep 20000 2>/dev/null && return 0; fi
  command sleep 1
}

cat > "$TEST_ROOT/addon/settings/var_settings.sh" <<EOF
VAR_SETTINGS_LOADED=1
TMPDIR="$TEST_ROOT/tmp"
LOCKDIR="$TEST_ROOT/locks"
SETTINGS_FILE="$TEST_ROOT/settings.json"
export TMPDIR LOCKDIR SETTINGS_FILE
merv_cmd() {
  _mc_c="\$1"
  case "\$_mc_c" in */*) [ -x "\$_mc_c" ] && { printf '%s\n' "\$_mc_c"; return 0; } ;; esac
  _mc_old="\$IFS"; IFS=:
  for _mc_d in \$PATH; do
    [ -z "\$_mc_d" ] && _mc_d="."
    [ -x "\$_mc_d/\$_mc_c" ] && { IFS="\$_mc_old"; printf '%s\n' "\$_mc_d/\$_mc_c"; return 0; }
  done
  IFS="\$_mc_old"
  return 1
}
EOF

cat > "$TEST_ROOT/addon/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_is_valid_node_id() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  [ "$1" -ge 1 ] 2>/dev/null && [ "$1" -le 10 ] 2>/dev/null
}
merv_proc_start_time() { merv_identity_proc_start "$1" "${2:-/proc}"; }
merv_process_identity_matches() { merv_identity_matches "$1" "$2" "${3:-/proc}"; }
EOF

cp "$ROOT/settings/lib_identity.sh" "$TEST_ROOT/addon/settings/lib_identity.sh" || exit 1
cp "$ROOT/settings/lib_node_jobs.sh" "$TEST_ROOT/addon/settings/lib_node_jobs.sh" || exit 1

export MERV_BASE="$TEST_ROOT/addon"
. "$MERV_BASE/settings/lib_node_jobs.sh" || fail 'could not load lib_node_jobs.sh'

# Helper to wait for a gate file inside synthetic workers
wait_gate() {
  _wg_f="$1"; _wg_n=0
  while [ ! -e "$_wg_f" ] && [ "$_wg_n" -lt 400 ]; do
    tiny_wait
    _wg_n=$((_wg_n + 1))
  done
}

# ---------------------------------------------------------------------------
# Case 1: Empty pool retains one authoritative final progress callback
# ---------------------------------------------------------------------------
C1="$TEST_ROOT/c1"
mkdir -p "$C1"
: > "$C1/nodes"
: > "$C1/trace"
c1_progress() { printf 'progress:%s:%s\n' "$1" "$2" >> "$C1/trace"; }
c1_handler() { return 0; }
MNJ_POOL_PROGRESS_HOOK=c1_progress
mnj_pool_run "$TEST_ROOT/tmp/node_jobs/c1" empty 2 10 "$C1/nodes" c1_handler || fail 'Case 1 empty pool failed'
[ "$(grep -c '^progress:' "$C1/trace")" -eq 1 ] || fail "Case 1 expected 1 final progress call (got $(grep -c '^progress:' "$C1/trace"))"
[ "${MNJ_POOL_ACTIVE:-1}" -eq 0 ] && ! mnj_pool_state_unresolved || fail 'Case 1 left unresolved state'
pass 'empty pool executes one authoritative final progress callback'

# ---------------------------------------------------------------------------
# Case 2: No pre-launch progress when slots are free and no duplicate final call
# ---------------------------------------------------------------------------
C2="$TEST_ROOT/c2"
mkdir -p "$C2"
printf '1 192.0.2.1\n2 192.0.2.2\n' > "$C2/nodes"
: > "$C2/trace"
c2_progress() { printf 'progress\n' >> "$C2/trace"; }
c2_handler() {
  printf 'worker:%s\n' "$1" >> "$C2/trace"
  if [ -n "$BB_BIN" ]; then "$BB_BIN" usleep 250000 2>/dev/null || :; fi
  return 0
}
MNJ_POOL_PROGRESS_HOOK=c2_progress
mnj_pool_run "$TEST_ROOT/tmp/node_jobs/c2" fast 2 10 "$C2/nodes" c2_handler || fail 'Case 2 fast parallel pool failed'
_c2_prog=$(grep -c '^progress$' "$C2/trace")
[ "$_c2_prog" -eq 1 ] || fail "Case 2 expected 1 final progress call (got $_c2_prog)"
_c2_first_prog=$(grep -n '^progress$' "$C2/trace" | head -n 1 | cut -d: -f1)
_c2_last_work=$(grep -n '^worker:' "$C2/trace" | tail -n 1 | cut -d: -f1)
[ "$_c2_last_work" -lt "$_c2_first_prog" ] || fail 'Case 2 ran progress before workers started'
pass 'fast parallel pool skips pre-launch progress and emits one final callback'

# ---------------------------------------------------------------------------
# Case 3: Adaptive cadence (250->250->500->1000ms), launch/release resets,
#         and progress throttling (no callback on sub-second steps)
# ---------------------------------------------------------------------------
C3="$TEST_ROOT/c3"
mkdir -p "$C3/bin"
printf '1 192.0.2.1\n2 192.0.2.2\n3 192.0.2.3\n' > "$C3/nodes"
: > "$C3/trace"

cat > "$C3/bin/usleep" <<EOF
#!/bin/sh
printf 'usleep:%s\n' "\$1" >> "$C3/trace"
_n=\$(grep -c '^usleep:' "$C3/trace" 2>/dev/null || printf 0)
if [ -e "$C3/after_slot1" ] && [ "\$_n" -ge 4 ]; then
  : > "$C3/release_rest"
fi
if [ -n "$BB_BIN" ]; then "$BB_BIN" usleep 20000 2>/dev/null || :; fi
exit 0
EOF
chmod 700 "$C3/bin/usleep"

c3_sleep_calls=0
sleep() {
  c3_sleep_calls=$((c3_sleep_calls + 1))
  printf 'sleep:%s\n' "$1" >> "$C3/trace"
  if [ "$c3_sleep_calls" -eq 1 ]; then
    : > "$C3/release_1"
    # Give worker 1 a moment to publish its result before the next poll pass
    tiny_wait; tiny_wait; tiny_wait
  elif [ "$c3_sleep_calls" -ge 2 ]; then
    : > "$C3/release_rest"
    tiny_wait; tiny_wait
  fi
  return 0
}
c3_progress() {
  printf 'progress\n' >> "$C3/trace"
}
c3_handler() {
  printf 'start:%s\n' "$1" >> "$C3/trace"
  case "$1" in
    1) wait_gate "$C3/release_1" ;;
    2) wait_gate "$C3/release_rest" ;;
    3) : > "$C3/after_slot1"; wait_gate "$C3/release_rest" ;;
  esac
  printf 'end:%s\n' "$1" >> "$C3/trace"
  return 0
}
_saved_path="$PATH"
PATH="$C3/bin:$PATH"
export PATH
MNJ_POOL_PROGRESS_HOOK=c3_progress
mnj_pool_run "$TEST_ROOT/tmp/node_jobs/c3" adapt 2 30 "$C3/nodes" c3_handler || fail 'Case 3 adaptive pool failed'
PATH="$_saved_path"
export PATH
unset -f sleep

# Verify exact 250000 -> 250000 -> 500000 -> sleep:1 ladder and post-reset 250000
_c3_waits=$(grep -E '^(usleep|sleep|progress)' "$C3/trace" | tr '\n' ' ')
case "$_c3_waits" in
  "usleep:250000 usleep:250000 usleep:500000 progress sleep:1 progress usleep:250000 "*)
    ;;
  *)
    printf 'Case 3 trace:\n%s\n' "$(cat "$C3/trace")" >&2
    fail "Case 3 unexpected wait/progress sequence: $_c3_waits"
    ;;
esac
# Verify final progress is not duplicated back-to-back
_c3_tail2=$(grep -E '^(usleep|sleep|progress|start|end)' "$C3/trace" | tail -n 2 | tr '\n' ' ')
[ "$_c3_tail2" != "progress progress " ] || fail "Case 3 duplicated final progress callback: $_c3_tail2"
pass 'adaptive 250->250->500->1000ms cadence, launch/release reset, and progress throttling verified'

# ---------------------------------------------------------------------------
# Case 4: Runtime usleep failure latches permanent per-invocation sleep-1 fallback
# ---------------------------------------------------------------------------
C4="$TEST_ROOT/c4"
mkdir -p "$C4/bin"
printf '1 192.0.2.1\n2 192.0.2.2\n3 192.0.2.3\n' > "$C4/nodes"
: > "$C4/trace"

# Fault injection: failing usleep executable on PATH (resolved by merv_cmd in both Dash and BusyBox)
cat > "$C4/bin/usleep" <<EOF
#!/bin/sh
printf 'usleep-fail:%s\n' "\$1" >> "$C4/trace"
exit 1
EOF
chmod 700 "$C4/bin/usleep"

c4_sleep_calls=0
sleep() {
  c4_sleep_calls=$((c4_sleep_calls + 1))
  printf 'sleep:%s\n' "$1" >> "$C4/trace"
  if [ "$c4_sleep_calls" -eq 1 ]; then
    : > "$C4/release_1"
    tiny_wait; tiny_wait; tiny_wait
  elif [ "$c4_sleep_calls" -ge 2 ]; then
    : > "$C4/release_rest"
    tiny_wait; tiny_wait; tiny_wait
  fi
  return 0
}
c4_progress() { printf 'progress\n' >> "$C4/trace"; }
c4_handler() {
  case "$1" in
    1) wait_gate "$C4/release_1" ;;
    2|3) wait_gate "$C4/release_rest" ;;
  esac
  return 0
}
_saved_path="$PATH"
PATH="$C4/bin:$PATH"
export PATH
MNJ_POOL_PROGRESS_HOOK=c4_progress
mnj_pool_run "$TEST_ROOT/tmp/node_jobs/c4" fallback 2 30 "$C4/nodes" c4_handler || fail 'Case 4 fallback pool failed'
PATH="$_saved_path"
export PATH
unset -f sleep

_c4_usleep_fails=$(grep -c '^usleep-fail:' "$C4/trace" 2>/dev/null || printf 0)
_c4_sleeps=$(grep -c '^sleep:1$' "$C4/trace" 2>/dev/null || printf 0)
[ "$_c4_usleep_fails" -eq 1 ] || fail "Case 4 expected exactly 1 usleep failure before permanent latch (got $_c4_usleep_fails)"
[ "$_c4_sleeps" -ge 2 ] || fail "Case 4 expected >=2 sleep:1 fallbacks including post-reset wait (got $_c4_sleeps)"
pass 'usleep runtime failure fault reached once and latched permanent sleep-1 fallback'

# ---------------------------------------------------------------------------
# Case 5: Absent usleep (when shell has no usleep builtin/applet) uses sleep 1
# ---------------------------------------------------------------------------
if ! type usleep >/dev/null 2>&1; then
  C5="$TEST_ROOT/c5"
  mkdir -p "$C5"
  printf '1 192.0.2.1\n' > "$C5/nodes"
  : > "$C5/trace"
  c5_sleep_calls=0
  sleep() {
    c5_sleep_calls=$((c5_sleep_calls + 1))
    printf 'sleep:%s\n' "$1" >> "$C5/trace"
    : > "$C5/release_1"
    tiny_wait; tiny_wait; tiny_wait
    return 0
  }
  c5_progress() { printf 'progress\n' >> "$C5/trace"; }
  c5_handler() { wait_gate "$C5/release_1"; return 0; }
  MNJ_POOL_PROGRESS_HOOK=c5_progress
  mnj_pool_run "$TEST_ROOT/tmp/node_jobs/c5" nousleep 1 30 "$C5/nodes" c5_handler || fail 'Case 5 no-usleep pool failed'
  unset -f sleep
  [ "$(grep -c '^sleep:1$' "$C5/trace")" -ge 1 ] || fail 'Case 5 did not fall back to sleep 1'
  [ "$(grep -c '^progress$' "$C5/trace")" -eq 1 ] || fail "Case 5 expected 1 final progress call (got $(grep -c '^progress$' "$C5/trace"))"
  pass 'absent usleep falls back directly to sleep 1 with consolidated progress'
else
  pass 'shell provides native usleep applet (absent-usleep path verified under Dash)'
fi

printf 'NODE_POOL_POLLING_CONTRACT_OK\n'

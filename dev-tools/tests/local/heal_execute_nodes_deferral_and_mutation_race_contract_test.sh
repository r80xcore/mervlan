#!/bin/sh
# GROUP=CORE HEAL OBSERVATION
# COLLISION=5
# Contract test for:
# 1. heal_event.sh deferring to execute_nodes.lock (pre-lock, post-lock, pre-dispatch)
#    and cron-only pre-lock deferral when observation/worker.lock is active.
# 2. lib_owner_lock.sh merv_owner_lock_mutate handling transient concurrent
#    guard release without false hard failure while keeping obstructions fail-closed.
# 3. post_apply_worker.sh emitting diagnostics on rc=2 lock/settlement failures.
set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
umask 077
TEST_PARENT="${TMPDIR:-/tmp}/mervlan_tmp"
mkdir -p "$TEST_PARENT" || exit 1
TEST_ROOT=$(mktemp -d "$TEST_PARENT/selftest.heal-exec-mutate.XXXXXX") || exit 1

cleanup() {
  rm -rf "$TEST_ROOT"
}
trap cleanup 0 1 2 3 15

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

assert_contains() {
  grep -F "$1" "$2" >/dev/null 2>&1 || fail "expected '$1' in $2"
}

assert_not_contains() {
  if grep -F "$1" "$2" >/dev/null 2>&1; then
    fail "did not expect '$1' in $2"
  fi
}

# ============================================================================
# Part 1: Heal pre-lock, post-lock, and pre-dispatch deferral checks
# ============================================================================
HEAL="$BASE_DIR/functions/heal_event.sh"
HEAL_ROOT="$TEST_ROOT/heal"
mkdir -p "$HEAL_ROOT/locks/observation" || fail "mkdir heal"

cat >"$HEAL_ROOT/harness.sh" <<'EOF'
#!/bin/sh
set -u
LOCKDIR="${MERV_TEST_LOCKDIR:?}"
TRACE="${MERV_TEST_TRACE:?}"
LOG="${MERV_TEST_LOG:?}"
MERV_BASE="${MERV_TEST_BASE:?}"
sleep() {
  trace "sleep:$1"
  MERV_TEST_MGR_STATE="${MERV_TEST_WAKE_STATE:-absent}"
}
HEAL_LOCK_STALE_SEC=180
HEAL_LOCK_ACQUIRED=0
HEAL_LOCK_NONCE=""
HEAL_DHCP_TOKEN=""
HEAL_EXIT_REASON="process-exit"
HEAL_IFACE_VID_CACHE_ENABLED=0
_heal_cron_start=1700000000
_heal_cron_stamp="$LOCKDIR/vlan_heal_cron.last"
MERV_SETTINGS_RECONCILE_FILE="$LOCKDIR/missing.reconcile"
SETTINGS_FILE="$LOCKDIR/settings.json"
MERV_NODE_ID=none

trace() { printf '%s\n' "$*" >>"$TRACE"; }
info() { [ "${1:-}" = "-c" ] && shift 2; printf 'INFO %s\n' "$*" >>"$LOG"; }
warn() { [ "${1:-}" = "-c" ] && shift 2; printf 'WARN %s\n' "$*" >>"$LOG"; }
error() { [ "${1:-}" = "-c" ] && shift 2; printf 'ERROR %s\n' "$*" >>"$LOG"; }

merv_update_mutation_blocked() { return 1; }
merv_dhcp_hold_reconcile() { return 0; }
merv_dhcp_hold_abandon() { return 0; }
merv_dhcp_handoff_coalesce() { trace "coalesce:$*"; return 0; }
merv_nvram_inventory_invalidate() { return 0; }
any_vlan_configured() { return 0; }

merv_owner_lock_acquire() {
  trace "acquire:$1"
  mkdir -p "$1" || return 1
  MERV_LOCK_NONCE="fixture-nonce"
  if [ "${MERV_TEST_INJECT_AFTER_LOCK:-}" != "" ]; then
    MERV_TEST_EXEC_STATE="$MERV_TEST_INJECT_AFTER_LOCK"
  fi
  return 0
}
merv_owner_lock_release() {
  trace "release:$1"
  rmdir "$1" 2>/dev/null || return 1
  return 0
}
merv_owner_lock_state() {
  case "$1" in
    */execute_nodes.lock) printf '%s\n' "${MERV_TEST_EXEC_STATE:-absent}" ;;
    */mervlan_manager.lock) printf '%s\n' "${MERV_TEST_MGR_STATE:-absent}" ;;
    */observation/worker.lock) printf '%s\n' "${MERV_TEST_OBS_STATE:-absent}" ;;
    *) printf 'absent\n' ;;
  esac
}
merv_observation_wait_idle() {
  trace "wait-idle"
  MERV_TEST_EXEC_STATE="${MERV_TEST_AFTER_WAIT:-$MERV_TEST_EXEC_STATE}"
  return 0
}
EOF

# Join the mocked delay in the fixture only, so negative assertions also
# observe the completed child and no sleeper outlives the fixture.
sed -n '/^# Ensure locks directory exists for all lock\/cooldown files$/,/^if type merv_observation_wait_idle/{
  /^if type merv_observation_wait_idle/!p
  /^  ) .* \&$/a\
  wait "$!"
}' "$HEAL" >>"$HEAL_ROOT/harness.sh"
cat >>"$HEAL_ROOT/harness.sh" <<'EOF'
if type merv_observation_wait_idle >/dev/null 2>&1 &&
   ! merv_observation_wait_idle 120; then
  trace "wait-idle-failed"
  exit 0
fi
trace "past-wait-idle"
EVENT="${1:-initial}"
EVENT_LABEL="$EVENT"
EOF
sed -n '/^# Skip heal attempts while mervlan_manager/,/^# Skip heal if within self-restart/{ /^# Skip heal if within self-restart/!p; }' "$HEAL" >>"$HEAL_ROOT/harness.sh"
cat >>"$HEAL_ROOT/harness.sh" <<'EOF'
trace "reached-dispatch"
exit 0
EOF

mkdir -p "$HEAL_ROOT/functions" || fail "mkdir functions"
cat >"$HEAL_ROOT/functions/heal_event.sh" <<'EOF'
printf 'recheck:%s\n' "$1" >>"$MERV_TEST_TRACE"
EOF

run_heal_case() {
  _rhc_name="$1"
  _rhc_exec="$2"
  _rhc_obs="$3"
  _rhc_inject="$4"
  _rhc_arg="$5"
  _rhc_dir="$HEAL_ROOT/$_rhc_name"
  mkdir -p "$_rhc_dir/locks/observation" || fail "mkdir $_rhc_name"
  : >"$_rhc_dir/trace"
  : >"$_rhc_dir/log"
  _rhc_rc=0
  (
    export MERV_TEST_BASE="$HEAL_ROOT" MERV_TEST_AFTER_WAIT="${6:-}" MERV_TEST_WAKE_STATE="${7:-}"
    export MERV_TEST_LOCKDIR="$_rhc_dir/locks" MERV_TEST_TRACE="$_rhc_dir/trace" MERV_TEST_LOG="$_rhc_dir/log"
    export MERV_TEST_EXEC_STATE="$_rhc_exec" MERV_TEST_OBS_STATE="$_rhc_obs" MERV_TEST_INJECT_AFTER_LOCK="$_rhc_inject"
    set -- "$_rhc_arg"
    . "$HEAL_ROOT/harness.sh"
  ) || _rhc_rc=$?
  [ ! -d "$_rhc_dir/locks/vlan_event.lock" ] || fail "$_rhc_name leaked vlan_event.lock"
}

assert_recheck() {
  [ "$_rhc_rc" -eq 0 ] || fail "$_rhc_name rc=$_rhc_rc"
  [ "$(grep -Fxc "recheck:deferred_$_rhc_arg" "$_rhc_dir/trace")" -eq 1 ] || fail "expected one retry for $_rhc_name"
  assert_contains "sleep:90" "$_rhc_dir/trace"
  [ "$(grep -c 'scheduling deferred recheck' "$_rhc_dir/log")" -eq 1 ] || fail "duplicate retry"
}

# 1a: Pre-lock deferral when execute_nodes.lock is live (cron & service-event).
run_heal_case exec-live-cron live absent "" cron
[ "$_rhc_rc" -eq 0 ] || fail "exec-live-cron rc=$_rhc_rc"
assert_not_contains "acquire:" "$HEAL_ROOT/exec-live-cron/trace"
assert_contains "because execute_nodes is active" "$HEAL_ROOT/exec-live-cron/log"

run_heal_case exec-grace-event incomplete-grace absent "" restart_wireless
[ "$_rhc_rc" -eq 0 ] || fail "exec-grace-event rc=$_rhc_rc"
assert_not_contains "acquire:" "$HEAL_ROOT/exec-grace-event/trace"

assert_recheck
for event in restart_wireless restart_lan restart_net; do
  run_heal_case "exec-$event" live absent "" "$event"
  assert_recheck
  assert_not_contains "acquire:" "$_rhc_dir/trace"
done
for event in cron deferred_restart_wireless restart_dnsmasq; do
  run_heal_case "skip-$event" live absent "" "$event"
  assert_not_contains "scheduling deferred recheck" "$_rhc_dir/log"
done
for state in live incomplete-grace unknown; do
  run_heal_case "manager-$state" live absent "" restart_wireless "" "$state"
  assert_contains "sleep:90" "$_rhc_dir/trace"
  assert_not_contains "recheck:" "$_rhc_dir/trace"
done
run_heal_case exec-before-dispatch absent absent "" restart_wireless live
assert_recheck
assert_contains "release:" "$_rhc_dir/trace"
assert_not_contains "reached-dispatch" "$_rhc_dir/trace"
run_heal_case exec-after-lock absent absent live restart_lan
assert_recheck
assert_contains "release:" "$_rhc_dir/trace"
assert_not_contains "wait-idle" "$_rhc_dir/trace"

# 1b: Post-lock race when execute_nodes.lock appears right after vlan_event.lock.
run_heal_case exec-post-lock-race absent absent live cron
[ "$_rhc_rc" -eq 0 ] || fail "exec-post-lock-race rc=$_rhc_rc"
assert_contains "acquire:" "$HEAL_ROOT/exec-post-lock-race/trace"
assert_contains "release:" "$HEAL_ROOT/exec-post-lock-race/trace"
assert_not_contains "wait-idle" "$HEAL_ROOT/exec-post-lock-race/trace"
assert_contains "because execute_nodes is active (live)" "$HEAL_ROOT/exec-post-lock-race/log"

# 1c: Dead/reused execute_nodes.lock warns and continues; malformed fails closed.
run_heal_case exec-dead dead absent "" cron
[ "$_rhc_rc" -eq 0 ] || fail "exec-dead rc=$_rhc_rc"
assert_contains "reached-dispatch" "$HEAL_ROOT/exec-dead/trace"
assert_contains "execute_nodes.lock has a dead owner" "$HEAL_ROOT/exec-dead/log"

run_heal_case exec-malformed malformed absent "" cron
[ "$_rhc_rc" -eq 1 ] || fail "exec-malformed expected rc=1, got $_rhc_rc"
assert_not_contains "wait-idle" "$HEAL_ROOT/exec-malformed/trace"
assert_contains "invalid execute_nodes lock state" "$HEAL_ROOT/exec-malformed/log"

# 1d: Cron defers pre-lock on active observation/worker.lock; real service-event still proceeds.
run_heal_case obs-live-cron absent live "" cron
[ "$_rhc_rc" -eq 0 ] || fail "obs-live-cron rc=$_rhc_rc"
assert_not_contains "acquire:" "$HEAL_ROOT/obs-live-cron/trace"
assert_contains "deferring [cron] because observation worker is active" "$HEAL_ROOT/obs-live-cron/log"

run_heal_case obs-live-event absent live "" restart_wireless
[ "$_rhc_rc" -eq 0 ] || fail "obs-live-event rc=$_rhc_rc"
assert_contains "acquire:" "$HEAL_ROOT/obs-live-event/trace"
assert_contains "wait-idle" "$HEAL_ROOT/obs-live-event/trace"
assert_contains "reached-dispatch" "$HEAL_ROOT/obs-live-event/trace"

printf '%s\n' 'PASS: Heal defers to execute_nodes.lock and cron-only active observation without flashing vlan_event.lock'

# ============================================================================
# Part 2: lib_owner_lock.sh merv_owner_lock_mutate concurrent-release race
# ============================================================================
MUT_ROOT="$TEST_ROOT/mutate"
mkdir -p "$MUT_ROOT" || fail "mkdir mutate"

# 2a: Simulate a contender releasing $guard right after initial mkdir fails.
(
  MERV_BASE="$BASE_DIR"
  . "$BASE_DIR/settings/lib_owner_lock.sh"
  _race_lock="$MUT_ROOT/request.lock"
  _mkdir_calls=0
  mkdir() {
    if [ "${1:-}" = "$_race_lock.mutation" ] && [ "$_mkdir_calls" -eq 0 ]; then
      _mkdir_calls=1
      # Contender held it at mkdir time and released it before inspection.
      return 1
    fi
    command mkdir "$@"
  }
  _ran=0
  _cb() { _ran=1; return 0; }
  merv_owner_lock_mutate "$_race_lock" 0 _cb || exit 11
  [ "$_ran" -eq 1 ] || exit 12
  [ ! -e "$_race_lock.mutation" ] || exit 13

  # 2b: Contender releases and a second contender immediately re-acquires:
  # wait=0 must return 3 (transient contention), not 1 (hard obstruction).
  _mkdir_calls=0
  mkdir() {
    if [ "${1:-}" = "$_race_lock.mutation" ]; then
      _mkdir_calls=$((_mkdir_calls + 1))
      if [ "$_mkdir_calls" -eq 2 ]; then
        command mkdir "$_race_lock.mutation"
      fi
      return 1
    fi
    command mkdir "$@"
  }
  _rc=0
  merv_owner_lock_mutate "$_race_lock" 0 _cb || _rc=$?
  rmdir "$_race_lock.mutation" 2>/dev/null || :
  [ "$_rc" -eq 3 ] || exit 14
) || fail "merv_owner_lock_mutate concurrent-release race check failed (rc=$?)"

# 2c: Obstructions (regular file / symlink) still fail closed with rc=1.
(
  MERV_BASE="$BASE_DIR"
  . "$BASE_DIR/settings/lib_owner_lock.sh"
  _cb() { return 0; }
  _file_lock="$MUT_ROOT/file.lock"
  : >"$_file_lock.mutation"
  _rc=0
  merv_owner_lock_mutate "$_file_lock" 0 _cb || _rc=$?
  [ "$_rc" -eq 1 ] || exit 21

  _sym_lock="$MUT_ROOT/sym.lock"
  ln -s "$MUT_ROOT" "$_sym_lock.mutation"
  _rc=0
  merv_owner_lock_mutate "$_sym_lock" 0 _cb || _rc=$?
  [ "$_rc" -eq 1 ] || exit 22
) || fail "merv_owner_lock_mutate obstruction fail-closed check failed (rc=$?)"

printf '%s\n' 'PASS: merv_owner_lock_mutate handles transient guard release while failing closed on obstructions'

# ============================================================================
# Part 3: post_apply_worker.sh logs clear warnings on rc=2 lock/settlement paths
# ============================================================================
OBS_ROOT="$TEST_ROOT/obs"
mkdir -p "$OBS_ROOT/settings" "$OBS_ROOT/functions" "$OBS_ROOT/tmp" "$OBS_ROOT/locks/observation" "$OBS_ROOT/results" || fail "mkdir obs"
cp "$BASE_DIR/functions/post_apply_worker.sh" "$OBS_ROOT/functions/post_apply_worker.sh" || fail "cp worker"
chmod 700 "$OBS_ROOT/functions/post_apply_worker.sh" || fail "chmod worker"
cat >"$OBS_ROOT/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
LOG_SETTINGS_LOADED=1
LIB_JSON_LOADED=1
LIB_ACTION_ACK_LOADED=1
LIB_IDENTITY_LOADED=1
LIB_OWNER_LOCK_LOADED=1
LIB_MERVQT_LOADED=1
LIB_UPDATE_STATE_LOADED=1
LIB_SSID_FILTER_LOADED=1
LIB_MAC_SHIELD_SNAPSHOT_LOADED=1
LIB_PROGRESS_LOADED=1
: "${MERV_TEST_OBS_ROOT:?}"
TMPDIR="$MERV_TEST_OBS_ROOT/tmp"
LOCKDIR="$MERV_TEST_OBS_ROOT/locks"
RESULTDIR="$MERV_TEST_OBS_ROOT/results"
SETTINGS_FILE="$MERV_TEST_OBS_ROOT/settings/settings.json"
HW_SETTINGS_FILE="$MERV_TEST_OBS_ROOT/settings/hw.json"
MAX_SSIDS=1
MERV_NODE_ID=main
export TMPDIR LOCKDIR RESULTDIR SETTINGS_FILE HW_SETTINGS_FILE MAX_SSIDS MERV_NODE_ID
info() { [ "${1:-}" = "-c" ] && shift 2; printf 'INFO %s\n' "$*" >>"$MERV_TEST_OBS_ROOT/obs.log"; }
warn() { [ "${1:-}" = "-c" ] && shift 2; printf 'WARN %s\n' "$*" >>"$MERV_TEST_OBS_ROOT/obs.log"; }
error() { [ "${1:-}" = "-c" ] && shift 2; printf 'ERROR %s\n' "$*" >>"$MERV_TEST_OBS_ROOT/obs.log"; }
merv_cap_ssids() { printf '%s\n' "$1"; }
ssid_filter_init() { :; }
merv_update_mutation_blocked() { return 1; }
merv_mac_is_main() { return 0; }
merv_identity_nonce_next() { MERV_IDENTITY_NONCE="obs.$$"; return 0; }
merv_lock_state() { printf 'idle\n'; }
merv_owner_lock_state() { printf 'absent\n'; }
merv_owner_lock_acquire() {
  if [ "$1" = "$LOCKDIR/observation/request.lock" ] && [ "${MERV_TEST_FAIL_REQ_LOCK:-0}" = 1 ]; then
    return 1
  fi
  mkdir -p "$1" || return 1
  MERV_LOCK_NONCE="obs-nonce"
  MERV_LOCK_START=1
  return 0
}
merv_owner_lock_release() { rmdir "$1" 2>/dev/null || return 1; }
EOF

cat >"$OBS_ROOT/snap.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 700 "$OBS_ROOT/snap.sh" || fail "chmod snap"

MERV_BASE="$OBS_ROOT" MERV_TEST_OBS_ROOT="$OBS_ROOT" MERV_OBS_NO_AUTOSTART=1 \
  sh "$OBS_ROOT/functions/post_apply_worker.sh" request snapshot >/dev/null 2>&1 || fail "obs request"

_obs_rc=0
MERV_BASE="$OBS_ROOT" MERV_TEST_OBS_ROOT="$OBS_ROOT" \
  MERV_OBS_SNAPSHOT_CMD="$OBS_ROOT/snap.sh" \
  MERV_TEST_FAIL_REQ_LOCK=1 \
  sh "$OBS_ROOT/functions/post_apply_worker.sh" run >/dev/null 2>&1 || _obs_rc=$?
[ "$_obs_rc" -eq 2 ] || fail "expected rc=2 when obs_complete_generation cannot acquire request.lock, got $_obs_rc"
assert_contains "Observation: could not acquire request lock to complete snapshot generation 1" "$OBS_ROOT/obs.log"

printf '%s\n' 'PASS: post_apply_worker.sh emits diagnostic warnings on rc=2 paths'
printf '%s\n' 'HEAL_EXECUTE_NODES_DEFERRAL_AND_MUTATION_RACE_OK'

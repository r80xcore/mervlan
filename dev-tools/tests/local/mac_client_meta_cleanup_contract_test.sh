#!/bin/sh
# GROUP=MAC_SHIELD CORE WEBUI
# COLLISION=8
# Focused regression for N4 metadata cleanup propagation, deferred success
# finalization, and lock ordering across both EXIT registrations.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.mac-client-meta-cleanup.$$"
umask 077
mkdir -p "$TEST_ROOT" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

setup_case() {
  _sc_name="$1"
  _sc_dir="$TEST_ROOT/$_sc_name"
  mkdir -p "$_sc_dir/settings" "$_sc_dir/functions" "$_sc_dir/db" "$_sc_dir/locks" "$_sc_dir/tmp" || exit 1
  cp "$BASE_DIR/functions/mac_client_meta.sh" "$_sc_dir/functions/mac_client_meta.sh" || exit 1
  chmod 700 "$_sc_dir/functions/mac_client_meta.sh" || exit 1
  cat > "$_sc_dir/settings/common.sh" <<EOF
VAR_SETTINGS_LOADED=1; LOG_SETTINGS_LOADED=1; LIB_JSON_LOADED=1; LIB_MERVQT_LOADED=1
LIB_MAC_SHIELD_SNAPSHOT_LOADED=1; LIB_SSH_LOADED=1; LIB_ACTION_LOCK_LOADED=1
LIB_UPDATE_STATE_LOADED=1; LIB_ACTION_PROGRESS_LOADED=1
TMPDIR="$_sc_dir/tmp"; LOCKDIR="$_sc_dir/locks"
SETTINGS_FILE="$_sc_dir/settings.json"; HW_SETTINGS_FILE="$_sc_dir/settings.json"
MERV_MAC_OVERRIDE_DB="$_sc_dir/db/override.db"
MERV_CLIENT_NAME_DB="$_sc_dir/db/names.db"
MERV_MAC_DB_ACTIVE="$_sc_dir/db/active.db"
MERV_MAC_NODE_SYNC=0
info() { :; }; warn() { :; }; error() { printf 'ERR %s\n' "\$*" >> "$_sc_dir/err.log"; }
json_get_section_value() {
  case "\$2" in
    MAC_SHIELD_OVERRIDES) printf 'aa:bb:cc:dd:ee:ff\n' ;;
    CLIENT_NAME_OVERRIDES) printf 'aa:bb:cc:dd:ee:ff=TestBox\n' ;;
  esac
}
mervqt_mac_lower() { printf '%s\n' "\$1"; }
mervqt_valid_mac() { return 0; }
merv_mac_is_main() { [ "\${TEST_IS_MAIN:-1}" = 1 ]; }
merv_mac_best_db() { [ "\${TEST_HAS_DB:-0}" = 1 ] && printf '%s\n' "\$MERV_MAC_DB_ACTIVE"; }
ebt_mac_shield_init_and_apply() { [ "\${TEST_FAIL_SHIELD:-0}" = 1 ] && return 1; return 0; }
merv_update_mutation_blocked() { return 1; }
merv_action_progress_init() { :; }
merv_action_progress_phase() { :; }
merv_action_progress_update() { :; }
merv_action_progress_complete() { printf 'complete|%s\n' "\$1" >> "$_sc_dir/events.log"; }
merv_action_progress_fail() { printf 'fail|%s\n' "\$1" >> "$_sc_dir/events.log"; }
merv_action_lock_enter() {
  MERV_ACTION_LOCK_MODE=self; MERV_ACTION_LOCK_NONCE=meta-act; MERV_ACTION_LOCK_START=1
  printf 'action_enter\n' >> "$_sc_dir/events.log"
  return 0
}
merv_action_lock_export_child_context() {
  printf 'action_export\n' >> "$_sc_dir/events.log"
  [ "\${TEST_FAIL_EXPORT:-0}" = 1 ] && return 1
  return 0
}
merv_action_lock_leave() {
  printf 'action_leave\n' >> "$_sc_dir/events.log"
  [ "\${TEST_FAIL_ACTION_LEAVE:-0}" = 1 ] && return 1
  return 0
}
merv_lock_acquire() {
  MERV_LOCK_NONCE=meta-local
  printf 'local_acquire\n' >> "$_sc_dir/events.log"
  return 0
}
merv_lock_release() {
  printf 'local_release\n' >> "$_sc_dir/events.log"
  [ "\${TEST_FAIL_LOCAL_LEAVE:-0}" = 1 ] && return 1
  return 0
}
EOF
  for _l in var_settings.sh log_settings.sh lib_json.sh lib_mervqt.sh mac_shield_snapshot.sh lib_ssh.sh lib_action_lock.sh lib_update_state.sh lib_action_progress.sh; do
    printf '. "$MERV_BASE/settings/common.sh"\n' > "$_sc_dir/settings/$_l"
  done
  printf '#!/bin/sh\nexit 0\n' > "$_sc_dir/functions/post_apply_worker.sh"
  chmod 700 "$_sc_dir/functions/post_apply_worker.sh"
}

# 1. Handler 1: failed child-context export must release acquired Action lock.
setup_case export_fail
_rc=0
MERV_BASE="$TEST_ROOT/export_fail" TEST_FAIL_EXPORT=1 \
  sh "$TEST_ROOT/export_fail/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 75 ] || fail "export_fail rc=$_rc, expected 75"
grep -Fq 'action_leave' "$TEST_ROOT/export_fail/events.log" || fail "export_fail leaked Action lock"
! grep -Fq 'complete|' "$TEST_ROOT/export_fail/events.log" || fail "export_fail published complete"

# 2. Handler 1: node-context skip with Action lock release failure -> rc=75, no complete.
setup_case node_skip_cleanup_fail
_rc=0
MERV_BASE="$TEST_ROOT/node_skip_cleanup_fail" TEST_IS_MAIN=0 TEST_FAIL_ACTION_LEAVE=1 \
  sh "$TEST_ROOT/node_skip_cleanup_fail/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 75 ] || fail "node_skip_cleanup_fail rc=$_rc, expected 75"
! grep -Fq 'complete|' "$TEST_ROOT/node_skip_cleanup_fail/events.log" || fail "node_skip_cleanup_fail published complete"
grep -Fq 'fail|Client metadata completed, but cleanup failed' "$TEST_ROOT/node_skip_cleanup_fail/events.log" || fail "node_skip_cleanup_fail missing cleanup fail"

# 3. Handler 1: node-context skip with clean release -> rc=0, complete AFTER action_leave.
setup_case node_skip_ok
_rc=0
MERV_BASE="$TEST_ROOT/node_skip_ok" TEST_IS_MAIN=0 \
  sh "$TEST_ROOT/node_skip_ok/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 0 ] || fail "node_skip_ok rc=$_rc, expected 0"
_l1=$(grep -n '^action_leave$' "$TEST_ROOT/node_skip_ok/events.log" | head -n 1 | cut -d: -f1)
_l2=$(grep -n '^complete|Client metadata skipped on node context$' "$TEST_ROOT/node_skip_ok/events.log" | head -n 1 | cut -d: -f1)
[ -n "$_l1" ] && [ -n "$_l2" ] && [ "$_l1" -lt "$_l2" ] || fail "node_skip_ok completed before action_leave"

# 4. Handler 2: successful staged metadata save with Action lock release failure -> rc=75, no complete.
setup_case main_action_cleanup_fail
_rc=0
MERV_BASE="$TEST_ROOT/main_action_cleanup_fail" TEST_IS_MAIN=1 TEST_HAS_DB=0 TEST_FAIL_ACTION_LEAVE=1 \
  sh "$TEST_ROOT/main_action_cleanup_fail/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 75 ] || fail "main_action_cleanup_fail rc=$_rc, expected 75"
! grep -Fq 'complete|' "$TEST_ROOT/main_action_cleanup_fail/events.log" || fail "main_action_cleanup_fail published complete"
grep -Fq 'fail|Client metadata completed, but cleanup failed' "$TEST_ROOT/main_action_cleanup_fail/events.log" || fail "main_action_cleanup_fail missing cleanup fail"

# 5. Handler 2: successful staged save with clean release -> complete AFTER both local_release and action_leave.
setup_case main_staged_ok
_rc=0
MERV_BASE="$TEST_ROOT/main_staged_ok" TEST_IS_MAIN=1 TEST_HAS_DB=0 \
  sh "$TEST_ROOT/main_staged_ok/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 0 ] || fail "main_staged_ok rc=$_rc, expected 0"
_lr=$(grep -n '^local_release$' "$TEST_ROOT/main_staged_ok/events.log" | head -n 1 | cut -d: -f1)
_al=$(grep -n '^action_leave$' "$TEST_ROOT/main_staged_ok/events.log" | head -n 1 | cut -d: -f1)
_cm=$(grep -n '^complete|Client metadata saved; MAC Shield has no active database$' "$TEST_ROOT/main_staged_ok/events.log" | head -n 1 | cut -d: -f1)
[ -n "$_lr" ] && [ -n "$_al" ] && [ -n "$_cm" ] && [ "$_lr" -lt "$_al" ] && [ "$_al" -lt "$_cm" ] || \
  fail "main_staged_ok ordering mismatch (lr=$_lr al=$_al cm=$_cm)"

# 6. Handler 2: existing action failure (shield reload failed -> rc=2) + cleanup failure
#    must preserve rc=2 and keep the earlier specific failure text without overwriting.
setup_case shield_fail_and_cleanup_fail
: > "$TEST_ROOT/shield_fail_and_cleanup_fail/db/active.db"
_rc=0
MERV_BASE="$TEST_ROOT/shield_fail_and_cleanup_fail" TEST_IS_MAIN=1 TEST_HAS_DB=1 TEST_FAIL_SHIELD=1 TEST_FAIL_ACTION_LEAVE=1 \
  sh "$TEST_ROOT/shield_fail_and_cleanup_fail/functions/mac_client_meta.sh" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 2 ] || fail "shield_fail_and_cleanup_fail rc=$_rc, expected 2"
grep -Fq 'fail|Client metadata persisted, but MAC shield enforcement or follow-up work requires recovery' "$TEST_ROOT/shield_fail_and_cleanup_fail/events.log" || \
  fail "shield_fail_and_cleanup_fail lost earlier specific failure text"
! grep -Fq 'fail|Client metadata completed, but cleanup failed' "$TEST_ROOT/shield_fail_and_cleanup_fail/events.log" || \
  fail "shield_fail_and_cleanup_fail overwrote earlier failure with cleanup message"

printf 'MAC_CLIENT_META_CLEANUP_CONTRACT_OK\n'

#!/bin/sh
# GROUP=REPAIR HEAL CORE
# COLLISION=0
# PRIORITY=3
# Isolated runtime contract for the Heal/Manager maintenance admission race.
# It executes the exact production lock-admission and cleanup functions with
# synthetic locks; no router commands or production state are accessed.
set -eu

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
HEAL="$BASE_DIR/functions/heal_event.sh"
MANAGER="$BASE_DIR/functions/mervlan_manager.sh"
HANDLER="$BASE_DIR/functions/service-event-handler.sh"
WRAPPER="$BASE_DIR/functions/mervlan_boot_wrap.sh"
TEST_ROOT=$(mktemp -d "${MERVLAN_TEST_TMPDIR:-${TMPDIR:-/tmp}}/mervlan-repair_maintenance_admission.XXXXXX") || exit 1
umask 077
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

extract_marked() {
  _em_source=$1 _em_start=$2 _em_end=$3 _em_out=$4
  awk -v start="$_em_start" -v end="$_em_end" '
    index($0, start) { copying=1; next }
    index($0, end) { copying=0; exit }
    copying { print }
  ' "$_em_source" >"$_em_out" || return 1
  [ -s "$_em_out" ]
}

assemble_with_sources() {
  _aws_template=$1 _aws_output=$2 _aws_marker_a=$3 _aws_source_a=$4
  _aws_marker_b=$5 _aws_source_b=$6
  while IFS= read -r _aws_line || [ -n "$_aws_line" ]; do
    case "$_aws_line" in
      "$_aws_marker_a") cat "$_aws_source_a" || return 1 ;;
      "$_aws_marker_b") cat "$_aws_source_b" || return 1 ;;
      *) printf '%s\n' "$_aws_line" ;;
    esac
  done <"$_aws_template" >"$_aws_output"
}

_heal_guard=$(grep -n -m 1 '^if ! type merv_update_mutation_blocked' "$HEAL" | cut -d: -f1)
_heal_dhcp=$(grep -n -m 1 'merv_dhcp_hold_reconcile heal-start' "$HEAL" | cut -d: -f1)
[ -n "$_heal_guard" ] && [ -n "$_heal_dhcp" ] && [ "$_heal_guard" -lt "$_heal_dhcp" ] || \
  fail 'Heal does not fail closed before DHCP/bridge reconciliation'
_manager_guard=$(grep -n -m 1 '^if ! type merv_update_mutation_blocked' "$MANAGER" | cut -d: -f1)
_manager_boot=$(grep -n -m 1 '^if \[ "$MERV_MANAGER_MODE" = "boot" \]' "$MANAGER" | cut -d: -f1)
[ -n "$_manager_guard" ] && [ -n "$_manager_boot" ] && [ "$_manager_guard" -lt "$_manager_boot" ] || \
  fail 'Manager does not fail closed before boot-mode file writes'
_shield=$(grep -n -m 1 '^    # Inline shield re-link' "$HANDLER" | cut -d: -f1)
_async=$(grep -n -m 1 '^    # Fire-and-forget heal' "$HANDLER" | cut -d: -f1)
[ -n "$_shield" ] && [ -n "$_async" ] && [ "$_shield" -lt "$_async" ] || \
  fail 'event handler no longer restores the shield before asynchronous Heal'
if grep -q 'merv_update_mutation_blocked' "$HANDLER"; then
  fail 'event handler unexpectedly gates its inline shield on maintenance'
fi

extract_marked "$HEAL" MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT \
  END_MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT "$TEST_ROOT/heal-cleanup.fn" || fail 'Heal cleanup extraction'
extract_marked "$HEAL" MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT \
  END_MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT "$TEST_ROOT/heal-admission.block" || fail 'Heal admission extraction'
extract_marked "$MANAGER" MERVLAN_MANAGER_LOCK_ADMISSION_CONTRACT \
  END_MERVLAN_MANAGER_LOCK_ADMISSION_CONTRACT "$TEST_ROOT/manager-lock.fn" || fail 'Manager lock extraction'
extract_marked "$MANAGER" MERVLAN_MANAGER_EXIT_CLEANUP_CONTRACT \
  END_MERVLAN_MANAGER_EXIT_CLEANUP_CONTRACT "$TEST_ROOT/manager-cleanup.fn" || fail 'Manager cleanup extraction'

cat >"$TEST_ROOT/heal-race.sh" <<'HEAL_TEST'
#!/bin/sh
set -u
LOCK=${MERV_TEST_TRACE%/*}/vlan_event.lock
HEAL_LOCK_STALE_SEC=180
HEAL_LOCK_ACQUIRED=0
HEAL_LOCK_NONCE=
HEAL_DHCP_TOKEN=
HEAL_IFACE_VID_CACHE_ENABLED=0
HEAL_EXIT_REASON=process-exit
MERV_TEST_MAINTENANCE=0
info() { :; }
error() { :; }
merv_update_mutation_blocked() { [ "$MERV_TEST_MAINTENANCE" = 1 ]; }
merv_owner_lock_acquire() {
  HEAL_LOCK_ACQUIRED=1
  HEAL_LOCK_NONCE=heal-test-owner
  MERV_TEST_MAINTENANCE=1
  return 0
}
merv_owner_lock_release() {
  printf 'heal-lock-released\n' >>"$MERV_TEST_TRACE"
  return 0
}
merv_dhcp_hold_abandon() { return 0; }
merv_dhcp_hold_reconcile() {
  [ "$HEAL_LOCK_ACQUIRED" -eq 1 ] || exit 98
  printf 'heal-reconciliation-mutated\n' >>"$MERV_TEST_TRACE"
}
HEAL_CLEANUP_SOURCE
HEAL_ADMISSION_SOURCE
printf 'heal-mutated\n' >>"$MERV_TEST_TRACE"
HEAL_TEST

cat >"$TEST_ROOT/manager-race.sh" <<'MANAGER_TEST'
#!/bin/sh
set -u
DRY_RUN=no
LOCK_PATH=${MERV_TEST_TRACE%/*}/mervlan_manager.lock
LOCKDIR=${MERV_TEST_TRACE%/*}/mervlan-test-locks
MERV_ACTION_LOCK_PATH=${MERV_TEST_TRACE%/*}/mervlan-test-action.lock
MERV_MANAGER_LOCK_STALE_SEC=420
MERV_ACTION_RUNTIME_OWNER=0
LOCK_ACQUIRED=0
ACTION_LOCK_ACQUIRED=0
ACTION_LOCK_NONCE=
ACTION_LOCK_START=
ACTION_LOCK_MODE=none
MANAGER_LOCK_NONCE=
MANAGER_RUNTIME_OWNED=0
MANAGER_DHCP_TOKEN=
MANAGER_EXIT_REASON=process-exit
CHANGE_LOG=
MERV_ACTION_PROGRESS_ENABLED=0
MERV_TEST_MAINTENANCE=0
info() { :; }
error() { :; }
merv_update_mutation_blocked() { [ "$MERV_TEST_MAINTENANCE" = 1 ]; }
merv_action_lock_enter() {
  MERV_ACTION_LOCK_MODE=self
  MERV_ACTION_LOCK_NONCE=action-test-owner
  MERV_ACTION_LOCK_START=1
  return 0
}
merv_action_lock_export_child_context() { return 0; }
merv_action_lock_clear_child_context() { return 0; }
merv_action_lock_leave() {
  printf 'action-lock-released\n' >>"$MERV_TEST_TRACE"
  return 0
}
merv_owner_lock_state() { printf 'absent'; return 0; }
merv_owner_lock_acquire() {
  MERV_LOCK_NONCE=manager-test-owner
  MERV_TEST_MAINTENANCE=1
  return 0
}
merv_owner_lock_release() {
  printf 'manager-lock-released\n' >>"$MERV_TEST_TRACE"
  return 0
}
merv_action_runtime_start() {
  printf 'manager-runtime-started\n' >>"$MERV_TEST_TRACE"
  return 0
}
merv_dhcp_hold_abandon() { return 0; }
MANAGER_LOCK_SOURCE
MANAGER_CLEANUP_SOURCE
trap cleanup_on_exit EXIT
acquire_script_lock
printf 'manager-mutated\n' >>"$MERV_TEST_TRACE"
MANAGER_TEST

_heal_script="$TEST_ROOT/heal-race.sh.tmp"
assemble_with_sources "$TEST_ROOT/heal-race.sh" "$_heal_script" \
  HEAL_CLEANUP_SOURCE "$TEST_ROOT/heal-cleanup.fn" \
  HEAL_ADMISSION_SOURCE "$TEST_ROOT/heal-admission.block" || fail 'Heal harness assembly'
mv "$_heal_script" "$TEST_ROOT/heal-race.sh"

_manager_script="$TEST_ROOT/manager-race.sh.tmp"
assemble_with_sources "$TEST_ROOT/manager-race.sh" "$_manager_script" \
  MANAGER_LOCK_SOURCE "$TEST_ROOT/manager-lock.fn" \
  MANAGER_CLEANUP_SOURCE "$TEST_ROOT/manager-cleanup.fn" || fail 'Manager harness assembly'
mv "$_manager_script" "$TEST_ROOT/manager-race.sh"

awk '/^    enable\|disable\|setupenable\|setupdisable\|nodeenable\|nodedisable\|cronenable\|crondisable\|reconcile-pending\)/ {
  print "case \"$ACTION\" in"; p=1
} p; p && /^  esac/{exit}' "$BASE_DIR/functions/mervlan_boot.sh" >"$TEST_ROOT/boot-action.block"
sed -n '/^ACTION_REQUEST_TOKEN=/,/^# ===/{ /^# ===/d; p; }' \
  "$BASE_DIR/functions/hw_probe.sh" >"$TEST_ROOT/hardware-action.block"
[ -s "$TEST_ROOT/boot-action.block" ] && [ -s "$TEST_ROOT/hardware-action.block" ] || fail 'helper admission extraction'
sed -n '/^boot_status_reconcile() {/,/^boot_action_name() {/p' "$BASE_DIR/functions/mervlan_boot.sh" |
  sed '$d' >"$TEST_ROOT/boot-status.block"
awk '/^(node_preflight_failure_is_transient|process_pending_node_reconcile)\(\) \{/{p=1} p; p && /^}/{p=0}' \
  "$BASE_DIR/functions/mervlan_boot.sh" >"$TEST_ROOT/node-reconcile.fn"

awk '/^(_mode_shield|_mode_cron|_is_update_or_safe_boot_active)\(\) \{/{p=1} p; p && /^}/{p=0}' \
  "$WRAPPER" >"$TEST_ROOT/shield.fn"
cat >"$TEST_ROOT/shield-race.sh" <<'SHIELD_TEST'
set -u
LOCKDIR=${MERV_TEST_TRACE%/*}/shield-locks
SETTINGS_FILE=fixture
_test_maintenance=absent
info() { :; }
ebtables() { :; }
merv_dhcp_hold_acquire() { :; }
merv_boot_shield_lan_configured() { :; }
_is_update_recovery_or_safe_boot_active() { return 1; }
_merv_boot_maintenance_lock_state() { printf '%s\n' "$_test_maintenance"; }
_merv_boot_watchdog_transient_lock_enter() { _test_maintenance=active; }
_merv_boot_watchdog_transient_lock_leave() { printf 'boot-lock-released\n' >>"$MERV_TEST_TRACE"; }
_merv_boot_watchdog_classify_publication() { printf 'shield-mutated\n' >>"$MERV_TEST_TRACE"; exit 99; }
. "${MERV_TEST_TRACE%/*}/shield.fn"
_mode_shield
SHIELD_TEST

cat >"$TEST_ROOT/cron-helper.sh" <<'CRON_HELPER'
#!/bin/sh
[ "$1" = cronenable ] || exit 99
if [ ! -f "$MERV_TEST_CRON_READY" ]; then
  printf 'boot-action-busy\n'
  exit 75
fi
printf 'cron-enabled\n'
CRON_HELPER
chmod 700 "$TEST_ROOT/cron-helper.sh"
cat >"$TEST_ROOT/cron-retry.sh" <<'CRON_TEST'
set -eu
BOOT_SCRIPT=$1/cron-helper.sh LOG_chan_boot=$2/cron.trace
MERV_TEST_CRON_READY=$2/manager-released
export MERV_TEST_CRON_READY
MERV_BOOT_CRON_WAIT_SEC=1
info() { :; }
warn() { :; }
sleep() { : >"$MERV_TEST_CRON_READY"; }
_is_update_recovery_or_safe_boot_active() { return 1; }
_merv_boot_maintenance_lock_state() { printf 'absent\n'; }
. "$1/shield.fn"
_mode_cron
[ "$(cat "$LOG_chan_boot")" = 'boot-action-busy
cron-enabled' ]
CRON_TEST

cat >"$TEST_ROOT/helpers.sh" <<'HELPERS_TEST'
set -eu
MERV_BASE=$1
LOCKDIR=$2/locks MERV_STATE_ROOT=$2/state
fixtures=${2%/*}
mkdir -p "$LOCKDIR" "$MERV_STATE_ROOT"
. "$MERV_BASE/settings/lib_update_state.sh"
. "$MERV_BASE/settings/lib_action_lock.sh"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
error() { :; }
info() { :; }
warn() { :; }
boot_action_ack_error() { :; }
helper_entry() {
  ACTION=$1
  case "$ACTION" in
    hardware) shift; . "$fixtures/hardware-action.block" ;;
    *) . "$fixtures/boot-action.block" ;;
  esac
}
report_trace=$2/report.trace
merv_dhcp_hold_reconcile() { printf '%s\n' "$MERV_ACTION_LOCK_MODE" >"$report_trace"; }
report_entry() {
  ACTION=$1
  . "$fixtures/boot-status.block"
  printf 'output-ready\n'
}
maintenance=$LOCKDIR/mervlan_maintenance.lock
action=$LOCKDIR/mervlan_action.lock
( unset -f merv_update_mutation_blocked; ! merv_action_lock_enter_mutation ) || fail 'missing guard admitted'
[ "$(unset LIB_ACTION_LOCK_LOADED; MERV_BASE=$2/missing; report_entry status)" = output-ready ] &&
  [ ! -e "$report_trace" ] || fail 'missing Action library prevented status output'
if ( # Maintenance wins after the helper enters Action.
  merv_update_mutation_blocked() {
    merv_owner_lock_acquire "$maintenance" 0 0 test-maintenance || exit 98
    maintenance_nonce=$MERV_LOCK_NONCE
    return 0
  }
  merv_action_lock_enter_mutation && exit 97
  [ ! -e "$action" ] && merv_owner_lock_release "$maintenance" "$maintenance_nonce"
); then :; else fail 'late Maintenance admission'; fi

merv_owner_lock_acquire "$maintenance" 0 0 test-maintenance || fail 'maintenance owner'
nonce=$MERV_LOCK_NONCE start=$MERV_LOCK_START
if MERV_UPDATE_OWNER=1 merv_action_lock_enter_mutation; then fail 'bare flag bypassed maintenance'; fi
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_UPDATE_OWNER_START=$start MERV_UPDATE_OWNER_NONCE=$nonce
merv_action_lock_enter_mutation && [ "$MERV_ACTION_LOCK_MODE" = none ] && [ ! -e "$action" ] ||
  fail 'authenticated Update attempted reverse-order Action acquisition'
[ "$(report_entry report)" = output-ready ] && [ "$(cat "$report_trace")" = none ] &&
  [ ! -e "$action" ] || fail 'Update report tried to acquire Action'
unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
MERV_MAINTENANCE_DELEGATED=1 MERV_MAINTENANCE_OWNER_PID=$$
MERV_MAINTENANCE_OWNER_NONCE=$nonce MERV_MAINTENANCE_OWNER_START=$start
for kind in install uninstall backup recovery; do
  case "$kind" in
    install) MERV_INSTALL_DELEGATION=1 ;;
    uninstall) MERV_UNINSTALL_DELEGATION=1 ;;
    backup) MERV_BACKUP_DELEGATION=1 ;;
    recovery) MERV_RECOVERY_DELEGATION=1 ;;
  esac
  MERV_MAINTENANCE_DELEGATION_KIND=$kind
  merv_action_lock_enter_mutation && [ "$MERV_ACTION_LOCK_MODE" = none ] && [ ! -e "$action" ] ||
    fail "authenticated $kind delegation did not enter"
  ( helper_entry hardware ) && ( helper_entry enable ) || fail "authenticated $kind helper refused"
done
MERV_MAINTENANCE_DELEGATION_KIND=backup
rm -f "$report_trace"
[ "$(report_entry report)" = output-ready ] && [ "$(cat "$report_trace")" = none ] &&
  [ ! -e "$action" ] || fail 'Backup report tried to acquire Action'
merv_owner_lock_release "$maintenance" "$nonce" || fail 'delegated maintenance release'

( helper_entry hardware ) && ( helper_entry cronenable ) && [ ! -e "$action" ] ||
  fail 'direct helper exit did not release Action'
for operation in status report; do
  report_entry "$operation" >"$2/readout"
  [ "$(cat "$2/readout")" = output-ready ] && [ "$(cat "$report_trace")" = self ] &&
    [ ! -e "$action" ] && [ "$MERV_ACTION_LOCK_PARENT_HELD" = 0 ] ||
    fail "$operation left Action held or exported"
done
merv_action_lock_enter_mutation && [ "$MERV_ACTION_LOCK_MODE" = self ] || fail 'direct helper admission'
nonce=$MERV_ACTION_LOCK_NONCE start=$MERV_ACTION_LOCK_START
( merv_action_lock_enter_mutation && [ "$MERV_ACTION_LOCK_MODE" = parent ] && merv_action_lock_leave ) ||
  fail 'authenticated Action parent could not delegate'
for operation in hardware enable disable setupenable setupdisable nodeenable nodedisable cronenable crondisable; do
  rc=0
  ( unset MERV_ACTION_LOCK_PARENT_HELD; helper_entry "$operation" ) || rc=$?
  [ "$rc" -eq 75 ] || fail "competing $operation acquired Action (rc=$rc)"
done
rm -f "$report_trace"
for operation in status report; do
  [ "$(unset MERV_ACTION_LOCK_PARENT_HELD; report_entry "$operation")" = output-ready ] &&
    [ ! -e "$report_trace" ] || fail "busy $operation blocked output or reconciled DHCP"
done
merv_action_lock_leave "$action" "$nonce" "$start" self && [ ! -e "$action" ] || fail 'Action owner release'
merv_action_lock_clear_child_context

. "$MERV_BASE/settings/lib_node_reconcile.sh"
. "$fixtures/node-reconcile.fn"
merv_node_list_digest() { printf 'fixture-nodes\n'; }
sh() {
  [ "$2" = enable ] && [ "$MERV_NODE_RECONCILE_SUPPRESS_SCHEDULE" = 1 ] &&
    (merv_action_lock_parent_owned) || return 98
  return "$child_rc"
}
merv_action_lock_enter_mutation && [ "$MERV_ACTION_LOCK_MODE" = self ] ||
  fail 'deferred replay Action admission'
nonce=$MERV_ACTION_LOCK_NONCE start=$MERV_ACTION_LOCK_START
for outcome in 0 1; do
  merv_node_reconcile_write enable unreachable test 0 0 fixture-nodes || fail 'pending marker fixture'
  cp "$MERV_NODE_RECONCILE_FILE" "$2/pending-before"
  child_rc=75 rc=0
  process_pending_node_reconcile || rc=$?
  [ "$rc" -eq 75 ] && cmp -s "$2/pending-before" "$MERV_NODE_RECONCILE_FILE" || fail 'temporary refusal consumed a pending request'
  child_rc=$outcome rc=0
  process_pending_node_reconcile || rc=$?
  [ "$rc" -eq "$outcome" ] && [ ! -e "$MERV_NODE_RECONCILE_FILE" ] || fail 'success or terminal failure retained a completed request'
done
merv_action_lock_leave "$action" "$nonce" "$start" self || fail 'deferred replay Action release'
HELPERS_TEST

run_shell_case() {
  _rsc_shell=$1 _rsc_script=$2 _rsc_trace=$3
  rm -f "$_rsc_trace"
  case "$_rsc_shell" in
    dash)
      if MERV_TEST_TRACE="$_rsc_trace" /bin/sh "$_rsc_script" >/dev/null 2>&1; then _rsc=0; else _rsc=$?; fi
      ;;
    busybox)
      if MERV_TEST_TRACE="$_rsc_trace" busybox ash "$_rsc_script" >/dev/null 2>&1; then _rsc=0; else _rsc=$?; fi
      ;;
    *) return 1 ;;
  esac
  [ "$_rsc" -eq 75 ] || fail "$_rsc_shell $2 did not refuse after maintenance won the race (rc=$_rsc)"
  ! grep -Eq 'mutated|runtime-started' "$_rsc_trace" 2>/dev/null || fail "$_rsc_shell $2 passed the post-lock safety gate"
  grep -q 'lock-released' "$_rsc_trace" || fail "$_rsc_shell $2 did not release acquired runtime ownership"
}

for _race_shell in dash busybox; do
  run_shell_case "$_race_shell" "$TEST_ROOT/heal-race.sh" "$TEST_ROOT/heal.$_race_shell.trace"
  run_shell_case "$_race_shell" "$TEST_ROOT/manager-race.sh" "$TEST_ROOT/manager.$_race_shell.trace"
  run_shell_case "$_race_shell" "$TEST_ROOT/shield-race.sh" "$TEST_ROOT/shield.$_race_shell.trace"
done
/bin/sh "$TEST_ROOT/helpers.sh" "$BASE_DIR" "$TEST_ROOT/dash" || fail 'Dash direct-helper admission'
busybox ash "$TEST_ROOT/helpers.sh" "$BASE_DIR" "$TEST_ROOT/busybox" || fail 'BusyBox direct-helper admission'
/bin/sh "$TEST_ROOT/cron-retry.sh" "$TEST_ROOT" "$TEST_ROOT/dash" || fail 'Dash boot cron admission retry'
busybox ash "$TEST_ROOT/cron-retry.sh" "$TEST_ROOT" "$TEST_ROOT/busybox" || fail 'BusyBox boot cron admission retry'

pass 'Heal and Manager refuse a maintenance race after lock acquisition and release runtime ownership'
pass 'event shield restoration remains synchronous and outside the Heal maintenance gate'
pass 'boot shield defers after transient-lock acquisition and releases it'
pass 'direct helpers serialize and preserve authenticated Action and Maintenance delegation'
pass 'boot cron enables after Action contention drains'
pass 'status and report skip reconciliation under contention and release Action before output'
pass 'deferred node contention preserves the pending request for the next retry'

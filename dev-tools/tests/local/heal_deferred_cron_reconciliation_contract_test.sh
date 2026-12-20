#!/bin/sh
# GROUP=HEAL REPAIR CORE BOOT
# COLLISION=4 5
# PRIORITY=2
# Keep ID 4 shared with MAIN admission even with private boot defaults.
# Execute source-derived event, Heal admission, and five-minute cron branches
# against private fixture state. No installed paths or router commands run.
set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BASE_DIR=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
HANDLER="$BASE_DIR/functions/service-event-handler.sh"
HEAL="$BASE_DIR/functions/heal_event.sh"
BOOT="$BASE_DIR/functions/mervlan_boot.sh"
TEST_ROOT=""
umask 077
TEST_PARENT="${TMPDIR:-/tmp}/mervlan_tmp"
mkdir -p "$TEST_PARENT" || exit 1
_test_slot=0
while [ "$_test_slot" -lt 8 ]; do
  _test_candidate="$TEST_PARENT/selftest.heal-deferred.$$.$_test_slot"
  if mkdir "$_test_candidate" 2>/dev/null; then
    TEST_ROOT=$_test_candidate
    break
  fi
  _test_slot=$((_test_slot + 1))
done
[ -n "$TEST_ROOT" ] || { printf '%s\n' 'FAIL: could not allocate unique fixture root' >&2; exit 1; }
mkdir "$TEST_ROOT/locks" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  [ ! -f "$TEST_ROOT/trace.log" ] || cat "$TEST_ROOT/trace.log" >&2
  exit 1
}
pass() { printf 'PASS: %s\n' "$*"; }

awk '
  $0 == "    # Handler-level debounce for system events (prevents heal storms from rc event floods)" { copying=1 }
  copying && $0 == "  *)" { exit }
  copying { print }
' "$HANDLER" >"$TEST_ROOT/event.branch.raw" || fail 'could not extract production event branch'
[ -s "$TEST_ROOT/event.branch.raw" ] || fail 'production event branch is empty'
sed '$d' "$TEST_ROOT/event.branch.raw" |
  sed 's|/jffs/addons/mervlan/functions/heal_event.sh|"$MERV_TEST_HEAL_ENDPOINT"|' \
  >"$TEST_ROOT/event.branch" || fail 'could not prepare fixture-only event branch'

awk '
  $0 == "if ! type merv_update_mutation_blocked >/dev/null 2>&1; then" { copying=1 }
  copying && $0 == "# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT" { exit }
  copying { print }
' "$HEAL" >"$TEST_ROOT/admission.branch" || fail 'could not extract production Heal admission gate'
[ -s "$TEST_ROOT/admission.branch" ] || fail 'production Heal admission gate is empty'

awk '
  $0 == "if [ \"$EVENT\" = \"cron\" ]; then" { copying=1 }
  copying && index($0, "#                         SERVICE MONITORING (UNUSED)") { exit }
  copying { print }
' "$HEAL" >"$TEST_ROOT/cron.branch" || fail 'could not extract production cron reconciliation branch'
[ -s "$TEST_ROOT/cron.branch" ] || fail 'production cron reconciliation branch is empty'
grep -Fq '*/5 * * * * $INJ_BASE/functions/heal_event.sh cron' "$BOOT" ||
  fail 'existing five-minute Heal check is not scheduled by boot'
grep -Fq 'check_wl_iface_placements' "$TEST_ROOT/cron.branch" ||
  fail 'cron branch no longer checks wireless interface placement'
grep -Fq '"$VLAN_MANAGER" >/dev/null 2>&1 &' "$TEST_ROOT/cron.branch" ||
  fail 'cron branch no longer launches the existing Manager for repair'

cat >"$TEST_ROOT/admission.sh" <<'EOF'
#!/bin/sh
set -u
info() { printf 'heal-info:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
error() { printf 'heal-error:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
merv_update_mutation_blocked() { [ -e "$MERV_TEST_MAINTENANCE" ]; }
EOF
cat "$TEST_ROOT/admission.branch" >>"$TEST_ROOT/admission.sh"
cat >>"$TEST_ROOT/admission.sh" <<'EOF'
printf '%s\n' 'heal-mutation-path-reached' >>"$MERV_TEST_TRACE"
EOF
chmod 700 "$TEST_ROOT/admission.sh"

cat >"$TEST_ROOT/heal-endpoint.sh" <<'EOF'
#!/bin/sh
printf 'event-arrived:%s\n' "$*" >>"$MERV_TEST_TRACE"
exec sh "$MERV_TEST_ADMISSION_SCRIPT" "$@"
EOF
chmod 700 "$TEST_ROOT/heal-endpoint.sh"

cat >"$TEST_ROOT/event-fixture.sh" <<'EOF'
#!/bin/sh
set -u
COMBINED_NORM=wireless_restart
LOCKDIR="$MERV_TEST_ROOT/locks"
HEAL_WINDOW=60
MERV_HEAL_DELAY=1
MERV_HEAL_EVENT_DEBOUNCE=60
logger() { printf 'handler-log:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
sleep() { :; }
ebtables() {
  printf 'ebtables:%s\n' "$*" >>"$MERV_TEST_TRACE"
  return 0
}
EOF
cat "$TEST_ROOT/event.branch" >>"$TEST_ROOT/event-fixture.sh"
cat >>"$TEST_ROOT/event-fixture.sh" <<'EOF'
exit 0
EOF
chmod 700 "$TEST_ROOT/event-fixture.sh"

cat >"$TEST_ROOT/manager.sh" <<'EOF'
#!/bin/sh
printf '%s\n' manager-reconciliation-ran >>"$MERV_TEST_TRACE"
rm -f "$MERV_TEST_MISMATCH"
: >"$MERV_TEST_RECONCILED"
EOF
chmod 700 "$TEST_ROOT/manager.sh"

cat >"$TEST_ROOT/cron-fixture.sh" <<'EOF'
#!/bin/sh
set -u
MERV_BASE="$MERV_TEST_ROOT/fixture-base"
mkdir -p "$MERV_BASE/functions"
EVENT=cron
SETTINGS_FILE="$MERV_TEST_ROOT/settings.json"
LOCKDIR="$MERV_TEST_ROOT/locks"
VLAN_MANAGER="$MERV_TEST_MANAGER"
COOLDOWN_SEC=180
MERV_SETTINGS_RECONCILE_FILE="$MERV_TEST_ROOT/no-settings-reconcile"
MERV_STATE_ROOT="$MERV_TEST_ROOT/no-state"
info() { printf 'cron-info:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
warn() { printf 'cron-warn:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
error() { printf 'cron-error:%s\n' "$*" >>"$MERV_TEST_TRACE"; }
log_maintenance_due() { :; }
ebtables() { printf 'cron-ebtables:%s\n' "$*" >>"$MERV_TEST_TRACE"; return 0; }
restore_merv_qt_shield() { :; }
restore_merv_mac_shield() { :; }
check_vlan_config_fast() { return 0; }
log_health_if_needed() { :; }
json_get_flag() { printf '%s\n' "$2"; }
merv_mac_build_expected_iface_vid() { :; }
check_wl_iface_placements() {
  printf '%s\n' cron-placement-check >>"$MERV_TEST_TRACE"
  [ ! -e "$MERV_TEST_MISMATCH" ]
}
record_mismatch() { printf '%s\n' cron-mismatch-recorded >>"$MERV_TEST_TRACE"; }
heal_allowed() { return 0; }
mark_heal() { printf '%s\n' cron-heal-marked >>"$MERV_TEST_TRACE"; }
evict_wl_from_br0() { printf '%s\n' cron-evict-existing-wl-placement >>"$MERV_TEST_TRACE"; }
merv_update_mutation_blocked() { [ -e "$MERV_TEST_MAINTENANCE" ]; }
EOF
cat "$TEST_ROOT/admission.branch" >>"$TEST_ROOT/cron-fixture.sh"
cat "$TEST_ROOT/cron.branch" >>"$TEST_ROOT/cron-fixture.sh"
chmod 700 "$TEST_ROOT/cron-fixture.sh"

export MERV_TEST_ROOT="$TEST_ROOT"
export MERV_TEST_TRACE="$TEST_ROOT/trace.log"
export MERV_TEST_MAINTENANCE="$TEST_ROOT/maintenance.active"
export MERV_TEST_HEAL_ENDPOINT="$TEST_ROOT/heal-endpoint.sh"
export MERV_TEST_ADMISSION_SCRIPT="$TEST_ROOT/admission.sh"
export MERV_TEST_MANAGER="$TEST_ROOT/manager.sh"
export MERV_TEST_MISMATCH="$TEST_ROOT/wl-placement-mismatch"
export MERV_TEST_RECONCILED="$TEST_ROOT/reconciled"
: >"$MERV_TEST_TRACE"
: >"$MERV_TEST_MAINTENANCE"
: >"$MERV_TEST_MISMATCH"

sh "$TEST_ROOT/event-fixture.sh" || fail 'production event fixture failed'
_wait=0
while ! grep -Fq 'event-arrived:wireless_restart' "$MERV_TEST_TRACE"; do
  _wait=$((_wait + 1))
  [ "$_wait" -lt 200 ] || fail 'event handler did not launch deferred Heal'
  sleep 0.01
done
sh "$TEST_ROOT/event-fixture.sh" || fail 'debounced event fixture failed'
grep -Fq 'ebtables:-t filter -I FORWARD -j MERV_QT' "$MERV_TEST_TRACE" ||
  fail 'synchronous existing-chain shield relink did not run'
grep -Fq 'heal-info:-c vlan Heal deferred: Update/Repair maintenance is active' "$MERV_TEST_TRACE" ||
  fail 'actual Heal admission gate did not defer on maintenance'
grep -Fq 'event-arrived:wireless_restart' "$MERV_TEST_TRACE" || fail 'wireless event did not arrive'
! grep -Fq 'heal-mutation-path-reached' "$MERV_TEST_TRACE" || fail 'Heal continued into mutation while maintenance was active'
[ "$(grep -Fc 'event-arrived:wireless_restart' "$MERV_TEST_TRACE")" -eq 1 ] ||
  fail 'handler debounce failed to coalesce repeated wireless event'
[ -e "$MERV_TEST_MAINTENANCE" ] || fail 'maintenance fixture unexpectedly released early'

rm -f "$MERV_TEST_MAINTENANCE"
sh "$TEST_ROOT/cron-fixture.sh" || fail 'production cron fixture failed'
_wait=0
while [ ! -e "$MERV_TEST_RECONCILED" ]; do
  _wait=$((_wait + 1))
  [ "$_wait" -lt 200 ] || fail 'existing Heal check did not invoke Manager'
  sleep 0.01
done
grep -Fq 'cron-placement-check' "$MERV_TEST_TRACE" || fail 'cron omitted wireless placement inspection'
grep -Fq 'cron-mismatch-recorded' "$MERV_TEST_TRACE" || fail 'cron did not record the detected mismatch'
grep -Fq 'manager-reconciliation-ran' "$MERV_TEST_TRACE" || fail 'existing Manager did not reconcile placement'
[ ! -e "$MERV_TEST_MISMATCH" ] || fail 'wireless placement remained unreconciled'
[ ! -e "$MERV_TEST_MAINTENANCE" ] || fail 'maintenance was still active during cron reconciliation'

pass 'source-derived wireless event deferred by maintenance, shielded synchronously, debounced, then reconciled by the existing five-minute Heal check after release'

# Exercise the real boot entry point and Action admission. Hardware and SSH
# effects are recorded locally, with a clock shared by the worker and replay.
BOOT_FIX="$TEST_ROOT/fixture-base"
export BOOT_FIX REPO="$BASE_DIR" BOOT_TRACE="$TEST_ROOT/boot.trace"
export MERV_STATE_ROOT="$TEST_ROOT/boot-state" LOCKDIR="$TEST_ROOT/locks"
export MERV_NODE_RECONCILE_FILE="$MERV_STATE_ROOT/node_reconcile.pending"
export PUBLIC_MERV_BASE="$TEST_ROOT/public" MERV_BASE="$BOOT_FIX"
export MERV_ACTION_LOCK_PATH="$LOCKDIR/mervlan_action.lock"
mkdir -p "$BOOT_FIX/settings" "$BOOT_FIX/scripts" "$MERV_STATE_ROOT" "$TEST_ROOT/bin"
ln -s "$(readlink "/proc/$$/exe")" "$TEST_ROOT/bin/sh"
export PATH="$TEST_ROOT/bin:$PATH"
cp "$BOOT" "$BOOT_FIX/functions/mervlan_boot.sh"
chmod 755 "$BOOT_FIX/functions/mervlan_boot.sh"
for lib in json identity owner_lock update_state node_reconcile; do
  ln -s "$BASE_DIR/settings/lib_$lib.sh" "$BOOT_FIX/settings/lib_$lib.sh"
done
awk '
  { print }
  /^merv_action_lock_enter\(\) \{/ {
    print "  if [ \"${BOOT_PAUSE_AT_ADMISSION:-0}:${ACTION:-}\" = 1:reconcile-pending ]; then"
    print "    : > \"$BOOT_FIX/replay.waiting\""
    print "    for delay in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do"
    print "      [ ! -e \"$BOOT_FIX/replay.release\" ] || break"
    print "      sleep 0.1"
    print "    done"
    print "    [ -e \"$BOOT_FIX/replay.release\" ] || return 4"
    print "  fi"
  }
' "$BASE_DIR/settings/lib_action_lock.sh" >"$BOOT_FIX/settings/lib_action_lock.sh"
cat >"$BOOT_FIX/settings/var_settings.sh" <<'STUB'
VAR_SETTINGS_LOADED=1
SETTINGS_FILE="$BOOT_FIX/settings/settings.json"
SCRIPTS_DIR="$BOOT_FIX/scripts"
SERVICES_START="$SCRIPTS_DIR/services-start"
SERVICE_EVENT_WRAPPER="$SCRIPTS_DIR/service-event"
TEMPLATE_LIB="$REPO/templates/mervlan_templates.sh"
TEMPLATE_SERVICES=services-start
MERV_DISABLE_LOCKS=1
merv_has() { [ "$1" = cru ]; }
merv_cmd() { printf '%s/bin/cru\n' "$BOOT_FIX"; }
date() {
  if [ "${1:-}" = +%s ]; then cat "$BOOT_FIX/clock"; else command date "$@"; fi
}
awk() {
  if [ "${BOOT_MARKER_UNREADABLE:-0}:${ACTION:-}" = 1:reconcile-pending ] &&
     [ "${3:-}" = "$MERV_NODE_RECONCILE_FILE" ]; then
    return 1
  fi
  command awk "$@"
}
rm() {
  if [ "${BOOT_CLEAR_FAIL:-0}:${ACTION:-}:${2:-}" = "1:reconcile-pending:$MERV_NODE_RECONCILE_FILE" ]; then
    return 1
  fi
  command rm "$@"
}
STUB
cat >"$BOOT_FIX/settings/log_settings.sh" <<'STUB'
LOG_SETTINGS_LOADED=1
info() { :; }
warn() { printf 'warn:%s\n' "$*" >>"$BOOT_TRACE"; }
error() { printf 'error:%s\n' "$*" >>"$BOOT_TRACE"; }
STUB
cat >"$BOOT_FIX/settings/lib_mervqt.sh" <<'STUB'
LIB_MERVQT_LOADED=1
merv_mac_best_db() { :; }
ebt_mac_shield_init_and_apply() { printf 'shield:enable\n' >>"$BOOT_TRACE"; }
ebt_mac_shield_teardown() { printf 'shield:disable\n' >>"$BOOT_TRACE"; }
STUB
cat >"$BOOT_FIX/settings/lib_ssh.sh" <<'STUB'
LIB_SSH_LOADED=1
get_node_ssh_user() { printf 'fixture\n'; }
get_node_ssh_port() { printf '22\n'; }
merv_node_list_digest() { cat "$BOOT_FIX/digest"; }
merv_ssh_preflight_configured_nodes() {
  printf 'preflight:%s\n' "$ACTION" >>"$BOOT_TRACE"
  if [ "${MERV_NODE_RECONCILE_SUPPRESS_SCHEDULE:-0}" = 1 ]; then
    (merv_action_lock_parent_owned) || exit 99
    printf 'replay:authenticated\n' >>"$BOOT_TRACE"
  fi
  case "$(cat "$BOOT_FIX/outcome")" in
    unreachable|trust)
      MERV_SSH_LAST_REASON=$(cat "$BOOT_FIX/outcome")
      return 1 ;;
  esac
}
STUB
mkdir -p "$BOOT_FIX/bin" "$TEST_ROOT/private-tmp"
export TMPDIR="$TEST_ROOT/private-tmp"
cat >"$BOOT_FIX/bin/cru" <<'STUB'
#!/bin/sh
case "$1" in
  a) printf '%s #%s#\n' "$3" "$2" >"$BOOT_FIX/cron"
     printf 'cron:registered\n' >>"$BOOT_TRACE" ;;
  d) rm -f "$BOOT_FIX/cron" ;;
  l) [ ! -f "$BOOT_FIX/cron" ] || cat "$BOOT_FIX/cron" ;;
esac
STUB
chmod 700 "$BOOT_FIX/bin/cru"
printf '%s\n' '{' '  "IS_NODE": "0",' '  "BOOT_ENABLED": "1"' '}' >"$BOOT_FIX/settings/settings.json"
printf 'cksum:1.9\n' >"$BOOT_FIX/digest"
printf '1000\n' >"$BOOT_FIX/clock"
printf 'reachable\n' >"$BOOT_FIX/outcome"
: >"$BOOT_TRACE"
boot() { sh "$BOOT_FIX/functions/mervlan_boot.sh" "$@"; }
boot_rc() {
  _expected=$1
  shift
  _rc=0
  boot "$@" || _rc=$?
  [ "$_rc" -eq "$_expected" ] || { cat "$BOOT_TRACE" >&2; fail "boot $* rc=$_rc expected=$_expected"; }
}
defer() {
  printf 'unreachable\n' >"$BOOT_FIX/outcome"
  boot_rc 1 "$1"
  grep -qx "action=$1" "$MERV_NODE_RECONCILE_FILE" || fail "wrong queued boot intent for $1"
  printf 'reachable\n' >"$BOOT_FIX/outcome"
}
# The production Heal cron branch supplies the advisory check and worker call.
sed -i '/^EVENT=cron$/a . "$MERV_BASE/settings/lib_node_reconcile.sh"' "$TEST_ROOT/cron-fixture.sh"
for pair in disable:enable enable:disable; do
  older=${pair%:*} newer=${pair#*:}
  defer "$older"
  boot_rc 0 "$newer"
  [ ! -e "$MERV_NODE_RECONCILE_FILE" ] || fail 'completed intent left its predecessor queued'
  printf '1400\n' >"$BOOT_FIX/clock"
  : >"$BOOT_TRACE"
  sh "$TEST_ROOT/cron-fixture.sh" || fail 'Heal tick after successful replacement'
  [ ! -s "$BOOT_TRACE" ] || fail 'Heal dispatched superseded boot intent'
  if [ "$newer" = enable ]; then
    [ -s "$BOOT_FIX/scripts/services-start" ] || fail 'Heal removed enabled hooks'
  else
    ! grep -q 'MERVLAN START:' "$BOOT_FIX/scripts/services-start" || fail 'Heal restored disabled hooks'
  fi
done
pass 'last successful boot intent wins in both directions across a Heal tick'

defer disable
defer enable
cp "$MERV_NODE_RECONCILE_FILE" "$BOOT_FIX/pending.before"
printf 'trust\n' >"$BOOT_FIX/outcome"
boot_rc 1 disable
boot_rc 2 invalid-action
printf 'reachable\n' >"$BOOT_FIX/outcome"
MERV_SKIP_NODE_SYNC=1 boot_rc 0 disable
MERV_BOOT_CRON_RETRY=1 boot_rc 0 cronenable
[ ! -e "$BOOT_FIX/cron" ] || fail 'startup cron ignored the latest Disable'
cmp -s "$BOOT_FIX/pending.before" "$MERV_NODE_RECONCILE_FILE" || fail 'internal or refused action changed queued intent'
. "$BOOT_FIX/settings/lib_action_lock.sh"
merv_action_lock_enter || fail 'fixture Action acquisition'
boot_rc 75 reconcile-pending
boot_rc 75 disable
cmp -s "$BOOT_FIX/pending.before" "$MERV_NODE_RECONCILE_FILE" || fail 'busy admission consumed pending intent'
merv_action_lock_leave || fail 'fixture Action release'
printf '1800\n' >"$BOOT_FIX/clock"
boot_rc 0 reconcile-pending
grep -qx 'replay:authenticated' "$BOOT_TRACE" || fail 'replay did not authenticate delegated Action'
[ ! -e "$MERV_NODE_RECONCILE_FILE" ] || fail 'authenticated replay did not consume marker'
: >"$BOOT_TRACE"
MERV_BOOT_CRON_RETRY=1 boot_rc 0 cronenable
! grep -q '^cron:registered' "$BOOT_TRACE" || fail 'startup cron replaced its matching entry'
pass 'transient requests replace pending intent and replay waits for Action'

defer disable
printf 'cksum:2.9\n' >"$BOOT_FIX/digest"
printf '2200\n' >"$BOOT_FIX/clock"
: >"$BOOT_TRACE"
boot_rc 1 reconcile-pending
! grep -q '^preflight:' "$BOOT_TRACE" || fail 'changed target set reached replay child'
[ ! -e "$MERV_NODE_RECONCILE_FILE" ] || fail 'incompatible marker remained queued'
defer disable
printf '2600\n' >"$BOOT_FIX/clock"
: >"$BOOT_TRACE"
BOOT_MARKER_UNREADABLE=1 boot_rc 1 reconcile-pending
! grep -q '^preflight:' "$BOOT_TRACE" || fail 'failed marker read reached replay child'
BOOT_CLEAR_FAIL=1 boot_rc 1 reconcile-pending
grep -qx 'shield:disable' "$BOOT_TRACE" && [ -f "$MERV_NODE_RECONCILE_FILE" ] ||
  fail 'failed marker cleanup did not report after the delegated replay'
boot_rc 0 enable
mkdir "$MERV_NODE_RECONCILE_FILE"
: >"$BOOT_TRACE"
boot_rc 1 reconcile-pending
boot_rc 1 enable
! grep -q '^shield:' "$BOOT_TRACE" || fail 'marker cleanup failure reached hook mutation'
rmdir "$MERV_NODE_RECONCILE_FILE"
pass 'changed targets, unreadable marker and failed marker retirement fail closed'

defer disable
printf '3000\n' >"$BOOT_FIX/clock"
: >"$BOOT_TRACE"
BOOT_PAUSE_AT_ADMISSION=1 boot reconcile-pending &
replay_pid=$!
_replay_wait=0
while [ ! -e "$BOOT_FIX/replay.waiting" ] && [ "$_replay_wait" -lt 100 ]; do
  sleep 0.01
  _replay_wait=$((_replay_wait + 1))
done
[ -e "$BOOT_FIX/replay.waiting" ] || fail 'replay did not reach admission barrier'
defer enable
: >"$BOOT_TRACE"
: >"$BOOT_FIX/replay.release"
wait "$replay_pid" || fail 'replay returned an unexpected failure after admission'
grep -qx 'action=enable' "$MERV_NODE_RECONCILE_FILE" || fail 'old reader cleared the replacement'
[ ! -s "$BOOT_TRACE" ] || fail 'old reader dispatched superseded intent'
pass 'a replay paused before Action sees only the newer marker and respects its delay'

#!/bin/sh
# GROUP=HEAL VLAN MAC_SHIELD
# COLLISION=5
# Exercise production Heal branches with real lock, inventory and Shield
# helpers. Only fixture ebtables, NVRAM, workers and bridge probes are reachable.
set -eu

BASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
HEAL="$BASE_DIR/functions/heal_event.sh"
umask 077
mkdir -p /tmp/mervlan_tmp
TEST_ROOT=$(mktemp -d /tmp/mervlan_tmp/selftest.heal-pause.XXXXXXXX)
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 1' 1 2 3 15
export BASE_DIR TEST_ROOT

fail() { printf 'FAIL: %s\n' "$*" >&2; cat "$TEST_ROOT/trace" >&2; exit 1; }
hit() { grep -Fxq -- "$1" "$TEST_ROOT/trace" || fail "missing $1"; }
absent() { ! grep -Eq "$1" "$TEST_ROOT/trace" || fail "unexpected $1"; }

mkdir "$TEST_ROOT/bin" "$TEST_ROOT/functions" "$TEST_ROOT/locks"
awk "/^cat > .* <<'FAKE_EBTABLES'/{copy=1; next} /^FAKE_EBTABLES$/{exit} copy" \
    "$BASE_DIR/dev-tools/tests/router/mervlan_selftest.sh" >"$TEST_ROOT/bin/ebtables"
[ -s "$TEST_ROOT/bin/ebtables" ] || fail 'could not extract fixture ebtables'
cat >"$TEST_ROOT/functions/post_apply_worker.sh" <<'SCRIPT'
#!/bin/sh
[ ! -d "$TEST_ROOT/locks/vlan_event.lock" ] || exit 1
printf '%s\n' snapshot >>"$TEST_ROOT/trace"
SCRIPT
for action in settings_reconcile.sh mervlan_boot.sh manager; do
    cat >"$TEST_ROOT/functions/$action" <<'SCRIPT'
#!/bin/sh
printf '%s\n' "${0##*/}" >>"$TEST_ROOT/trace"
SCRIPT
done
chmod 700 "$TEST_ROOT/bin/ebtables" "$TEST_ROOT/functions/"*

cat >"$TEST_ROOT/heal.sh" <<'SCRIPT'
EVENT=$1
EVENT_LABEL=$EVENT
DAMAGE=$2
BLOCK=${3:-}
MERV_BASE=$BASE_DIR
LOCKDIR="$TEST_ROOT/locks"
LOCK="$LOCKDIR/vlan_event.lock"
HEAL_LOCK_STALE_SEC=180
SETTINGS_FILE="$TEST_ROOT/settings.json"
HEALTH_OK_FILE="$TEST_ROOT/health.last"
LAST_MISMATCH_FILE="$TEST_ROOT/mismatch"
HEALTH_LOG_INTERVAL_SEC=43200
COOLDOWN_SEC=90
MERV_STATE_ROOT="$TEST_ROOT/state"
MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT"
MERV_DHCP_HOLD_TEST_MODE=1
MERV_DHCP_HOLD_TEST_ROOT="$TEST_ROOT"
MERV_DHCP_HOLD_STATE_ROOT="$LOCKDIR/dhcp_hold"
MERV_DHCP_HOLD_EBTABLES=
MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
MERV_MAC_CHAIN=MERV_MAC
MERV_QT_CHAIN=MERV_QT
MERV_MAC_DB_ACTIVE="$TEST_ROOT/mac.db"
MERV_MAC_DB_JFFS="$TEST_ROOT/no-jffs-db"
MERV_MAC_OVERRIDE_DB="$TEST_ROOT/no-overrides"
MERV_MAC_SHIELD_DEBUG_FLAG="$TEST_ROOT/no-debug"
FAKE_EBTABLES_STATE="$TEST_ROOT/firewall"
export FAKE_EBTABLES_STATE
VAR_SETTINGS_LOADED=1
. "$BASE_DIR/settings/lib_json.sh"
. "$BASE_DIR/settings/lib_mervqt.sh"
. "$BASE_DIR/settings/mac_shield_snapshot.sh"
MERV_BASE=$TEST_ROOT
VLAN_MANAGER="$MERV_BASE/functions/manager"
trace() { printf '%s\n' "$*" >>"$TEST_ROOT/trace"; }
info() { trace "$*"; }
warn() { trace "$*"; }
error() { trace "$*"; }
mkdir() {
  command mkdir "$@" || return $?
  case "$*" in
    "$LOCK") trace event-lock ;;
    "$MERV_DHCP_HOLD_STATE_ROOT/state.lock") trace dhcp-lock ;;
  esac
}
rm() {
  case "$*" in
    *nvram_inventory.heal.1.*.data)
      [ ! -d "$LOCK" ] || { trace prune-held-event-lock; return 1; } ;;
  esac
  command rm "$@"
}
ebtables() {
  if [ "$*" = '-t filter -L' ]; then
    set -- "$@" --Lx
  fi
  "$TEST_ROOT/bin/ebtables" "$@"
}
_merv_timeout_run() {
  [ "$2 $3" = 'nvram show' ] || return 1
  trace nvram-show
  printf '%s\n' 'wl0.1_ssid=Guest'
}
merv_iface_vid_list() {
  merv_nvram_inventory_read && printf '%s\n' 'wl0.1 20'
}
merv_update_mutation_blocked() { return 1; }
merv_settings_reconcile_active() { return 0; }
merv_node_reconcile_active() { return 0; }
rc_queue_has() { return 1; }
rc_proc_busy() { return 1; }
heal_wireless_preentry_wait() { trace wireless-preentry; }
wait_for_rc_quiet() { trace rc-quiet; }
check_vlan_config_fast() { trace fast-check; [ "$DAMAGE" = healthy ]; }
check_vlan_config() { trace full-check; [ "$DAMAGE" = healthy ]; }
if [ "$EVENT" = deferred_restart_wireless ] && [ "$DAMAGE" = damaged ]; then
    # Simulate the successor at the handoff boundary, keeping the real fixture
    # lease unmutated so normal release and cleanup assertions still apply.
    merv_hard_evict_wl_from_br0() { trace eviction; }
    merv_dhcp_hold_mark_mutating() { return 0; }
    merv_dhcp_handoff_request() { MERV_DHCP_HANDOFF_ID=fixture; }
    merv_dhcp_hold_mark_handoff_wait() { return 0; }
    merv_dhcp_handoff_wait_ack() { wait "$!"; }
    merv_dhcp_handoff_parent_release() { merv_dhcp_hold_release "$1"; }
fi
sleep() {
    if [ "$1" = 90 ]; then trace retry-delay; return 1; fi
    command sleep "$@"
}
check_wl_iface_placements() { trace placement-check; }
heal_allowed() { [ "${BLOCK:-}" != cooldown ]; }
mark_heal() { trace cooldown; }
record_mismatch() { trace mismatch; }
evict_wl_from_br0() { trace eviction; }
merv_soft_evict_wl_from_br0() { trace soft-eviction; }
if [ "$BLOCK" = seed ]; then
    merv_dhcp_hold_acquire manager test-manager || exit 1
    token=$MERV_DHCP_HOLD_TOKEN
    ! merv_dhcp_hold_enforce "$token" || exit 1
    merv_dhcp_hold_mark_mutating "$token" bridge-cleanup &&
      merv_dhcp_hold_enforce "$token" &&
      merv_dhcp_hold_abandon "$token" post-restart-inventory-failed || exit 1
    exit 0
fi
SCRIPT
sed -n '/^if ! type merv_update_mutation_blocked .*; then$/,/^# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT/p;
        /^HEAL_DHCP_TOKEN=/,/^# END MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT/p;
        /^trim_spaces()/,/^}/p; /^is_number()/,/^}/p; /^sanitize_epoch()/,/^}/p;
        /^heal_request_dhcp_recovery()/,/^}/p;
        /^log_health_if_needed()/,/^}/p;
        /^if \[ "$EVENT" = "cron" \]; then$/,/^fi$/p;
        /^heal_schedule_recheck()/,/^}/p;
        /^should_heal_event()/,/^}/p; /^if should_heal_event "\$EVENT"; then$/,$p' \
    "$HEAL" >>"$TEST_ROOT/heal.sh"

printf '%s\n' '1 02:00:00:00:00:01 wl0.1 20' >"$TEST_ROOT/mac.db"
set_pause() { printf '{\n  "PAUSE": "%s"\n}\n' "$1" >"$TEST_ROOT/settings.json"; }
clock_ms() { awk '{printf "%.0f\n", $1 * 1000}' /proc/uptime; }
run_fixture() (
    set +eu
    . "$TEST_ROOT/heal.sh"
)
run_heal() {
    : >"$TEST_ROOT/trace"
    run_fixture "$@" || fail "Heal returned failure for $*"
    [ ! -d "$TEST_ROOT/locks/vlan_event.lock" ] || fail 'event lock leaked'
    [ ! -d "$TEST_ROOT/locks/dhcp_hold/state.lock" ] || fail 'DHCP state lock leaked'
    [ -z "$(ls "$TEST_ROOT/locks/dhcp_hold/owners")" ] || fail 'DHCP Hold lease leaked'
    absent 'reconciliation reported an unresolved fault'
}
set_pause on
for damage in healthy damaged; do
    # Simulate the firmware flushing all Shield chains and parent jumps.
    rm -rf "$TEST_ROOT/firewall"
    mkdir -p "$TEST_ROOT/firewall/chains"
    : >"$TEST_ROOT/firewall/chains/INPUT"
    : >"$TEST_ROOT/firewall/chains/FORWARD"
    pid1_start=$(awk '{sub(/^.*\) /, ""); print $20}' /proc/1/stat)
    stale="$TEST_ROOT/nvram_inventory.heal.1.$((pid1_start + 1)).data"
    : >"$stale"
    [ "$damage" != healthy ] || : >"$TEST_ROOT/locks/merv_dhcp_hold.active"
    started=$(clock_ms)
    run_heal cron "$damage"
    elapsed_ms=$(( $(clock_ms) - started ))
    for parent in INPUT FORWARD; do
        for chain in MERV_QT MERV_MAC; do
            grep -Fxq -- "-j $chain" "$TEST_ROOT/firewall/chains/$parent" ||
                fail "$chain jump missing from $parent"
        done
    done
    grep -Fxq -- '-i wl0.1 --logical-in br0 -j DROP' "$TEST_ROOT/firewall/chains/MERV_QT" ||
        fail 'quarantine DROP rule not restored'
    grep -Fxq -- '-s 02:00:00:00:00:01 --logical-in br0 -j DROP' "$TEST_ROOT/firewall/chains/MERV_MAC" ||
        fail 'MAC DROP rule not restored'
    [ ! -e "$stale" ] || fail 'stale inventory was not pruned'
    absent '^prune-held-event-lock$'
    hit settings_reconcile.sh
    hit mervlan_boot.sh
    absent '^(fast-check|full-check|placement-check|cooldown|mismatch|eviction|manager|snapshot)$'
    [ "$(grep -Fxc nvram-show "$TEST_ROOT/trace")" -eq 1 ] || fail 'expected one NVRAM acquisition'
    [ "$(grep -Fxc event-lock "$TEST_ROOT/trace")" -eq 1 ] || fail 'expected one runtime event acquisition'
    [ "$(grep -Fxc dhcp-lock "$TEST_ROOT/trace")" -eq 1 ] || fail 'expected one DHCP state acquisition'
    if [ "$damage" = healthy ]; then
        hit '-c vlan Cron: periodic VLAN healing deferred while PAUSE is on'
        for parent in INPUT FORWARD; do
            grep -Fxq -- '-j MERV_DHCP_HOLD' "$TEST_ROOT/firewall/chains/$parent" ||
                fail "active DHCP Hold jump missing from $parent"
        done
        grep -Fxq -- '-p IPv4 --ip-proto udp --ip-dport 67 -j DROP' \
            "$TEST_ROOT/firewall/chains/MERV_DHCP_HOLD" || fail 'active DHCP Hold DROP rule not restored'
        rm "$TEST_ROOT/locks/merv_dhcp_hold.active"
    else
        absent 'periodic VLAN healing deferred'
    fi
    printf 'PASS: paused %s cron in %sms, NVRAM=1 event-lock=1 DHCP-state-lock=1\n' "$damage" "$elapsed_ms"
done

for event in restart_wireless deferred_restart_wireless mac_precondition_orphan; do
    run_heal "$event" damaged
    hit dhcp-lock
    case "$event" in
        restart_wireless) hit wireless-preentry; hit rc-quiet ;;
    esac
    absent '^(full-check|cooldown|mismatch|eviction|soft-eviction|manager|snapshot)$|scheduling deferred recheck'
    printf 'PASS: paused %s cannot rebuild\n' "$event"
done

{
    printf 'APP_EVENT=1\nTYPE=apply\nEVENT=vlanmgr\n'
    printf '%s\n' 'dispatch_if_executable() { printf "%s\n" "$1"; }'
    handler="$BASE_DIR/functions/service-event-handler.sh"
    sed -n '/^if \[ "$APP_EVENT" = "0" \] && \[ -s "$SETTINGS_FILE" \]; then$/,/^fi$/p' "$handler"
    printf '%s\n' 'case "${TYPE}_${EVENT}" in'
    sed -n '/^  apply_vlanmgr)$/,/^    ;;/p' "$handler"
    printf '%s\n' 'esac'
} >"$TEST_ROOT/manual-apply.sh"
SETTINGS_FILE="$TEST_ROOT/settings.json"
LIB_JSON_LOADED=
. "$BASE_DIR/settings/lib_json.sh"
[ "$( . "$TEST_ROOT/manual-apply.sh" )" = /jffs/addons/mervlan/functions/mervlan_manager.sh ] ||
    fail 'manual Apply did not reach Manager dispatch while paused'
printf '%s\n' 'PASS: paused manual Apply reaches Manager dispatch'

set_pause off
run_heal cron healthy
hit fast-check
hit placement-check
hit snapshot
run_heal cron damaged
attempt=0
while ! grep -Fxq manager "$TEST_ROOT/trace"; do
    attempt=$((attempt + 1))
    [ "$attempt" -lt 100 ] || fail 'Manager was not dispatched'
    sleep 0.01
done
for action in full-check mismatch cooldown eviction manager snapshot; do hit "$action"; done
printf '%s\n' 'PASS: unpaused cron resumes validation, healing and observation'

run_heal restart_wireless healthy
hit '-c vlan Heal: scheduling deferred recheck in 90s for [restart_wireless]'
run_heal restart_lan healthy
absent 'scheduling deferred recheck'
run_heal deferred_restart_wireless healthy
hit full-check
absent '^(manager|mismatch|eviction)$|scheduling deferred recheck'
run_heal deferred_restart_wireless damaged
for action in full-check mismatch eviction manager; do hit "$action"; done
absent 'scheduling deferred recheck'
printf '%s\n' 'PASS: ordinary deferred checks respect placement and never requeue'

hold=$TEST_ROOT/locks/dhcp_hold
run_heal cron healthy seed
[ -f "$hold/recovery.pending" ] || fail 'missing recovery request'
set_pause on
run_heal cron healthy
absent '^manager$'
set_pause off
run_heal cron healthy cooldown
absent '^manager$'
mkdir "$TEST_ROOT/locks/mervlan_action.lock"
run_heal cron healthy
absent '^manager$'
rmdir "$TEST_ROOT/locks/mervlan_action.lock"
for state in completed failed; do
    dir="$hold/handoffs/$state"
    mkdir "$dir"
    echo 1 > "$dir/ready"
    echo heal > "$dir/parent_owner_type"
    echo fixture > "$dir/parent_run_id"
    echo fixture > "$dir/parent_token_reference"
    echo manager > "$dir/child_owner_type"
    echo "$state" > "$dir/handoff_state"
done
for event in deferred_restart_wireless cron; do
    run_heal "$event" healthy
    tries=0
    while ! grep -Fxq manager "$TEST_ROOT/trace"; do
        tries=$((tries+1))
        [ "$tries" -lt 3 ] || fail "missing recovery Manager for $event"
        sleep 1
    done
    [ "$(grep -Fxc manager "$TEST_ROOT/trace")" = 1 ] || fail 'duplicate dispatch'
    hit cooldown
    absent '^(eviction|mismatch)$|scheduling deferred recheck'
    [ -f "$hold/recovery.pending" ] || fail 'Heal cleared recovery'
done
for ready in "$hold"/failsafe/manager-*/ready; do echo malformed > "$ready"; done
run_heal cron healthy
absent '^manager$'
mv "$hold/failsafe" "$TEST_ROOT/retained"
mkdir "$hold/failsafe"
run_heal cron healthy
absent '^manager$'
printf '%s\n' 'PASS: only a retained manager failsafe requests verified recovery'

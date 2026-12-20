#!/bin/sh
# GROUP=HEAL SETTINGS
# COLLISION=0
# Exercise the early gate and the existing full-cron lifecycle in scratch state.
set -eu

REPO=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
HEAL="$REPO/functions/heal_event.sh"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-heal-interval.XXXXXXXX")
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 1' 1 2 15

MERV_BASE="$TEST_ROOT/base"
MERV_STATE_ROOT="$TEST_ROOT/state"
MERV_SETTINGS_RECONCILE_FILE=
STAMP="$TEST_ROOT/locks/vlan_heal_cron.last"
SETTINGS="$MERV_BASE/settings/settings.json"
TRACE="$TEST_ROOT/trace"
export TEST_ROOT MERV_BASE MERV_STATE_ROOT MERV_SETTINGS_RECONCILE_FILE STAMP TRACE
mkdir "$TEST_ROOT/bin" "$TEST_ROOT/locks" "$MERV_STATE_ROOT"
mkdir -p "$MERV_BASE/settings" "$MERV_BASE/functions"
shell_bin=$(readlink "/proc/$$/exe")
ln -s "$shell_bin" "$TEST_ROOT/bin/sh"
case "${shell_bin##*/}" in
    busybox*) ln -s "$shell_bin" "$TEST_ROOT/bin/awk"
              ln -s "$shell_bin" "$TEST_ROOT/bin/wc" ;;
esac
export PATH="$TEST_ROOT/bin:$PATH"

fail() { printf 'FAIL: %s\n' "$*" >&2; cat "$TRACE" >&2; exit 1; }
hit() { grep -Fxq "$1" "$TRACE" || fail "missing trace: $1"; }
absent() { ! grep -Fxq "$1" "$TRACE" || fail "unexpected trace: $1"; }

cat >"$MERV_BASE/functions/settings_reconcile.sh" <<'SCRIPT'
#!/bin/sh
printf 'reconcile:%s:%s\n' "$#" "$*" >>"$TRACE"
SCRIPT
chmod 700 "$MERV_BASE/functions/settings_reconcile.sh"
for worker in mervlan_boot.sh post_apply_worker.sh; do
    cat >"$MERV_BASE/functions/$worker" <<'SCRIPT'
#!/bin/sh
case "$MODE:${0##*/}:$*" in
    boot-fails:mervlan_boot.sh:reconcile-pending|snapshot-fails:post_apply_worker.sh:request\ snapshot)
        printf '%s\n' "$MODE" >>"$TRACE"
        exit 1 ;;
esac
SCRIPT
    chmod 700 "$MERV_BASE/functions/$worker"
done

cat >"$TEST_ROOT/tick" <<'SCRIPT'
trace() { printf '%s\n' "$*" >>"$TRACE"; }
awk() { trace awk; command awk "$@"; }
date() { trace date; [ "$MODE" != clock-fails ] && printf '%b' "$NOW"; }
wc() { trace wc; command wc "$@"; }
SCRIPT
sed -n '/^_heal_cron_start=$/,/MerVLAN environment setup #$/p' "$HEAL" |
    sed "s@/tmp/mervlan_tmp/locks/vlan_heal_cron.last@$STAMP@" >>"$TEST_ROOT/tick"
grep -qF "_heal_cron_stamp=$STAMP" "$TEST_ROOT/tick" || fail 'scratch stamp was not wired'
! grep -qF '/tmp/mervlan_tmp/' "$TEST_ROOT/tick" || fail 'fixture contains a production runtime path'

cat >>"$TEST_ROOT/tick" <<'SCRIPT'
trace runtime-init
[ "$MODE" != probe ] || exit 0
LOCK="$TEST_ROOT/locks/event"
LOCKDIR="$TEST_ROOT/locks"
MANAGER_LOCK="$LOCKDIR/manager"
HEAL_LOCK_STALE_SEC=180
SETTINGS_FILE="$MERV_BASE/settings/settings.json"
VLAN_MANAGER=/bin/true
EVENT=cron
EVENT_LABEL=cron
COOLDOWN_SEC=180
: "${MERV_SETTINGS_RECONCILE_FILE:=$MERV_STATE_ROOT/settings_reconcile.state}"
info() { :; }
warn() { trace "warn:$*"; }
error() { :; }
merv_update_mutation_blocked() {
    [ "$MODE" = maintenance ] || { [ "$MODE" = maintenance-race ] && [ -d "$LOCK" ]; }
}
merv_owner_lock_acquire() {
    [ "$MODE" != lock-busy ] && mkdir "$LOCK" || return 1
    MERV_LOCK_NONCE=test-nonce
}
merv_owner_lock_release() {
    trace release
    case "$MODE" in release-fails|double-fails|signal) return 1 ;; esac
    rmdir "$LOCK"
}
merv_owner_lock_state() {
    if [ "$MODE" = manager-busy ]; then printf 'live\n'; else printf 'absent\n'; fi
}
merv_dhcp_hold_reconcile() { [ "$MODE" != dhcp-fails ]; }
merv_dhcp_hold_abandon() { trace abandon; return 1; }
merv_node_reconcile_active() { [ "$MODE" = boot-fails ]; }
any_vlan_configured() { [ "$MODE" != no-vlans ] && [ "$MODE" != unknown-vlans ] || return "$VLAN_RC"; }
ebtables() { printf 'fixture shield rules\n'; }
restore_merv_qt_shield() { [ "$MODE" != shield-fails ]; }
log_maintenance_due() { [ "$MODE" != log-fails ]; }
log_health_if_needed() { :; }
json_get_flag() { printf '%s\n' "$2"; }
check_vlan_config_fast() { [ "$MODE" != damage ] && [ "$MODE" != cooldown ]; }
check_vlan_config() { return 1; }
merv_mac_build_expected_iface_vid() { :; }
check_wl_iface_placements() { [ "$MODE" != misplaced ]; }
record_mismatch() { trace mismatch; }
heal_allowed() { [ "$MODE" != cooldown ]; }
mark_heal() { trace manager-branch; }
evict_wl_from_br0() { :; }
merv_iface_vid_cache_disable() {
    trace cache-cleanup
    NOW='1700003950\n'
    [ "$MODE" != cleanup-fails ]
}
merv_nvram_inventory_prune_stale() { trace after-release; [ "$MODE" != prune-fails ]; }
mv() {
    [ ! -d "$LOCK" ] && [ "${2%/*}" = "${3%/*}" ] && [ "$3" = "$STAMP" ] &&
      [ "$(stat -c %a "$2")" = 600 ] || { trace bad-publication; return 1; }
    trace publish
    [ "$MODE" != publish-fails ] && command mv "$@"
}
SCRIPT
sed -n '/^if ! type merv_update_mutation_blocked >\/dev\/null 2>\&1; then$/,/^# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT/p;
        /^HEAL_DHCP_TOKEN=/,/^# END MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT/p;
        /^# Fast path: distinguish known-empty/,/^if type merv_observation_wait_idle/{ /^if type merv_observation_wait_idle/!p; }' "$HEAL" >>"$TEST_ROOT/tick"
cat >>"$TEST_ROOT/tick" <<'SCRIPT'
# These cases reach the real EXIT handler with owned runtime state.
HEAL_IFACE_VID_CACHE_ENABLED=1
case "$MODE" in
    abandon-fails) HEAL_DHCP_TOKEN=fixture-token ;;
    work-exit) exit 1 ;;
    double-fails) exit 42 ;;
    signal) kill -TERM "$$"; exit 98 ;;
esac
SCRIPT
sed -n '/^# Skip heal attempts while mervlan_manager/,/^# Skip heal if within self-restart/{ /^# Skip heal if within self-restart/!p; };
        /^if \[ "$EVENT" = "cron" \]; then$/,/^fi$/p' "$HEAL" >>"$TEST_ROOT/tick"

start=1700000000
tick() {
    mode=$1
    tick_time=$2
    shift 2
    [ "$#" -gt 0 ] || set -- cron
    : >"$TRACE"
    rc=0
    MODE="$mode" NOW="$tick_time" VLAN_RC="${VLAN_RC:-1}" sh "$TEST_ROOT/tick" "$@" || rc=$?
    absent bad-publication
}
configure() {
    printf '{\n  "General": {\n    "IS_NODE": "%s",\n    "HEAL_CRON_MINUTES": "%s"\n  }\n}\n' "${ROLE:-0}" "$1" >"$SETTINGS"
}
stamp() { printf '%s\n' "$1" >"$STAMP"; }
unchanged() { [ "$(cat "$STAMP")" = "$start" ] || fail 'previous stamp did not survive'; }

for interval in 10 15 30 45 60; do
    configure "$interval"
    stamp "$start"
    minute=5
    while [ "$minute" -lt "$interval" ]; do
        tick probe "$((start + minute * 60))\n"
        [ "$rc" -eq 0 ] || fail "deferred tick exit at $interval/$minute"
        [ "$(cat "$TRACE")" = "$(printf 'awk\ndate\nwc')" ] || fail 'deferred tick touched runtime or a worker'
        unchanged
        minute=$((minute + 5))
    done
    tick probe "$((start + interval * 60 - 61))\n"
    absent runtime-init
    tick probe "$((start + interval * 60 - 60))\n"
    hit runtime-init
    tick probe "$((start + interval * 60 - 17))\n"
    hit runtime-init
    tick probe "$((start + interval * 60))\n"
    hit runtime-init
done
printf 'PASS: all longer intervals, exact thresholds, jitter, and three-command deferred path\n'

# The only reconciliation call is the existing due entry point. Its marker is
# a wake hint even when malformed. Probe both default and overridden locations.
for ROLE in 0 1; do
    configure 60
    stamp "$start"
    marker="$MERV_STATE_ROOT/settings_reconcile.state"
    printf 'malformed=%s\n' '$(this is data)' >"$marker"
    for age in 300 600; do
        tick probe "$((start + age))\n"
        [ "$(cat "$TRACE")" = "$(printf 'awk\ndate\nwc\nreconcile:1:due')" ] || fail 'wrong deferred worker invocation'
        unchanged
    done
    MERV_SETTINGS_RECONCILE_FILE="$MERV_STATE_ROOT/override.state"
    tick probe "$((start + 300))\n"
    absent 'reconcile:1:due'
    mv "$marker" "$MERV_SETTINGS_RECONCILE_FILE"
    chmod 600 "$MERV_BASE/functions/settings_reconcile.sh"
    tick probe "$((start + 300))\n"
    absent 'reconcile:1:due'
    chmod 700 "$MERV_BASE/functions/settings_reconcile.sh"
    tick healthy "$((start + 3600))\n"
    hit runtime-init
    [ "$(grep -c '^reconcile:1:due$' "$TRACE")" -eq 1 ] || fail 'normal tick woke due more than once'
    cmp -s "$MERV_SETTINGS_RECONCILE_FILE" - <<'MARKER' || fail 'Heal interpreted or changed reconciliation data'
malformed=$(this is data)
MARKER
    rm "$MERV_SETTINGS_RECONCILE_FILE"
    MERV_SETTINGS_RECONCILE_FILE=
done
printf 'PASS: MAIN and NODE ticks preserve the independent reconciliation wake\n'

configure 5
stamp "$start"
tick healthy "$((start + 300))\n"
hit runtime-init
absent date
absent wc
unchanged
for config in \
    '{}' \
    '{"HEAL_CRON_MINUTES":"30"}' \
    '{"Other":{"General":{"HEAL_CRON_MINUTES":"30"}}}' \
    '{"General":{"Other":{"HEAL_CRON_MINUTES":"30"}}}' \
    '{"General":{"HEAL_CRON_MINUTES":30}}' \
    '{"General":{"HEAL_CRON_MINUTES":"030"}}' \
    '{"General":{"HEAL_CRON_MINUTES":"40"}}' \
    '{"General":{"HEAL_CRON_MINUTES":"30x"}}' \
    '{"General":{"HEAL_CRON_MINUTES":"30","HEAL_CRON_MINUTES":"5"}}' \
    '{"General":{"HEAL_CRON_MINUTES":"30"},"General":{}}' \
    '{"General":{"HEAL_CRON_MINUTES":"30","HEAL_CRON_MINUTE\u0053":"5"}}' \
    '{"General":{"HEAL_CRON_MINUTES":"30",}}'; do
    printf '%s\n' "$config" >"$SETTINGS"
    tick probe "$((start + 300))\n"
    hit runtime-init
    absent date
    absent wc
done
rm "$SETTINGS"
tick probe "$((start + 300))\n"
hit runtime-init
absent date
printf '%s\n' '{"Other":"\"HEAL_CRON_MINUTES\": \"5\"","General":{"HEAL_CRON_MINUTES":"30","Array":[{},{"HEAL_CRON_MINUTES":"5"}]}}' >"$SETTINGS"
tick probe "$((start + 300))\n"
absent runtime-init
for event in CRON cron-test crontest orphan deferred restart_wireless; do
    tick healthy "$((start + 300))\n" "$event"
    hit runtime-init
    absent awk
    absent date
    absent publish
done
tick healthy "$((start + 300))\n" cron extra
absent awk
absent publish
unchanged
printf 'PASS: compact and formatted settings, fail-open defaults and exact cron arguments\n'

configure 60
for invalid in '' '0\n' 'no\n' '01700000000\n' '+1700000000\n' ' 1700000000\n' '1700000000 \n' \
    '1700000000\n1700000001\n' '1700000000\n\n' '170000\0000000\n' '1700000000\n\0000' \
    '1700000400\n' '2147483648\n' '123456789012345678901234567890\n'; do
    printf '%b' "$invalid" >"$STAMP"
    tick probe "$((start + 300))\n"
    [ "$rc" -eq 0 ] || fail "unsafe stamp caused a shell error"
    hit runtime-init
done
rm "$STAMP"
tick probe "$((start + 300))\n"
hit runtime-init
mkfifo "$STAMP"
tick probe "$((start + 300))\n"
hit runtime-init
rm "$STAMP"
printf '%s\n' "$start" >"$TEST_ROOT/valid-time"
ln -s "$TEST_ROOT/valid-time" "$STAMP"
tick probe "$((start + 300))\n"
hit runtime-init
rm "$STAMP"
printf '%s' "$start" >"$STAMP"
tick probe "$((start + 300))\n"
absent runtime-init
stamp 2147483400
tick probe '2147483647\n'
absent runtime-init
stamp "$start"
for time in '0\n' '01700000300\n' '1700000300\n\n' '2147483648\n' '999999999999999999999\n' 'invalid\n'; do
    tick probe "$time"
    hit runtime-init
done
tick clock-fails ''
hit runtime-init
printf 'PASS: invalid, missing, future, nonregular, and out-of-range time fails open\n'

for mode in lock-busy manager-busy maintenance maintenance-race no-vlans unknown-vlans work-exit \
    dhcp-fails boot-fails shield-fails damage misplaced cooldown cleanup-fails release-fails abandon-fails double-fails signal \
    snapshot-fails prune-fails publish-fails; do
    stamp "$start"
    VLAN_RC=1
    [ "$mode" != unknown-vlans ] || VLAN_RC=2
    tick "$mode" "$((start + 3600))\n"
    unchanged
    [ "$mode" != publish-fails ] || { hit publish; [ "$rc" -eq 0 ] || fail 'publication failure was fatal'; }
    [ "$mode" = publish-fails ] || absent publish
    [ "$mode" != cleanup-fails ] || hit cache-cleanup
    case "$mode" in boot-fails|snapshot-fails) hit "$mode" ;; esac
    case "$mode" in
        abandon-fails|release-fails|cleanup-fails)
            [ "$rc" -eq 1 ] || fail "$mode did not report cleanup failure"
            absent after-release ;;
        double-fails)
            [ "$rc" -eq 42 ] || fail 'cleanup overwrote original status'
            absent after-release ;;
        signal)
            [ "$rc" -eq 143 ] || fail 'cleanup overwrote the TERM status'
            absent after-release ;;
    esac
    case "$mode" in release-fails|double-fails|signal) rmdir "$TEST_ROOT/locks/event" || fail 'release failure fixture' ;; esac
    [ ! -e "$STAMP.tmp.test-nonce" ] || fail 'publication left a temporary file'
    tick probe "$((start + 3900))\n"
    hit runtime-init
done
tick healthy "$((start + 3900))\n"
[ "$rc" -eq 0 ] || fail 'healthy pass failed'
[ "$(tail -n 4 "$TRACE")" = "$(printf 'cache-cleanup\nrelease\nafter-release\npublish')" ] || fail 'wrong cleanup/release/publication ordering'
[ "$(cat "$STAMP")" = "$((start + 3900))" ] || fail 'wrong captured start time'
[ "$(stat -c %a "$STAMP")" = 600 ] || fail 'stamp mode is not private'
[ ! -e "$STAMP.tmp.test-nonce" ] || fail 'successful publication left a temporary file'
printf 'PASS: retry safety, start epoch, and best-effort atomic publication after cleanup and release\n'

stamp "$start"
tick log-fails "$((start + 3600))\n"
[ "$rc" -eq 0 ] && [ "$(cat "$STAMP")" = "$((start + 3600))" ] || fail 'log failure suppressed a successful Heal stamp'
hit 'warn:-c vlan Cron: log maintenance did not complete'
tick log-fails "$((start + 3900))\n"
absent runtime-init
tick log-fails "$((start + 7200))\n"
[ "$rc" -eq 0 ] && [ "$(cat "$STAMP")" = "$((start + 7200))" ] || fail 'persistent log failure broke Heal cadence'
printf 'PASS: persistent log trimming failure warns and preserves the 60-minute Heal cadence\n'

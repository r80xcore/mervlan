#!/bin/sh
# GROUP=MAC_SHIELD NODES
# COLLISION=8
# Strict local MAC Shield enforcement must gate changed, force-reload, and
# intentional empty-reset snapshot outcomes before any node push is attempted.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.mac-snapshot-apply-matrix.$$"
umask 077
mkdir -p "$TEST_ROOT/locks" "$TEST_ROOT/db" "$TEST_ROOT/tmp" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

export MERV_BASE="$BASE_DIR"
export VAR_SETTINGS_LOADED=1
export TMPDIR="$TEST_ROOT/tmp"
export LOCKDIR="$TEST_ROOT/locks"
export RESULTDIR="$TEST_ROOT/results"
export MERV_STATE_ROOT="$TEST_ROOT/state"
export MERV_MAC_DB_ACTIVE="$TEST_ROOT/db/active.db"
export MERV_MAC_DB_JFFS="$TEST_ROOT/db/jffs.db"
export MERV_MAC_MAX_AGE_SEC=86400
export MERV_MAC_NODE_SYNC=1
export MERV_MAC_HEAL_TRIGGER=0
export SSH_KEY="$TEST_ROOT/db/ssh.key"
: > "$SSH_KEY"

. "$BASE_DIR/settings/lib_identity.sh" || exit 1
. "$BASE_DIR/settings/lib_owner_lock.sh" || exit 1
. "$BASE_DIR/settings/lib_mervqt.sh" || exit 1
merv_is_valid_node_id() { case "$1" in 1|2|3|4|5|6|7|8|9|10) return 0 ;; *) return 1 ;; esac; }
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 1

info() { :; }
warn() { :; }
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
merv_mac_snapshot_preconditions_ok() { return 0; }
merv_mac_is_main() { return 0; }
merv_mac_node_list() { printf '%s\n' '1 192.0.2.1'; }
merv_ssh_preflight_node_lines() { return 0; }
ssh_keys_effectively_installed() { return 0; }
merv_mac_collect_from_node() { return 0; }
MERV_MAC_PUSH_CALLS=0
merv_mac_push_db_to_nodes() { MERV_MAC_PUSH_CALLS=$((MERV_MAC_PUSH_CALLS + 1)); return 0; }
ebt_mac_shield_init_and_apply() { return 1; }

SNAP_RECORD=''
merv_mac_build_snapshot() {
  if [ -n "$SNAP_RECORD" ]; then
    printf '%s\n' "$SNAP_RECORD" > "$1" || return 1
    printf '1\n'
  else
    : > "$1" || return 1
    printf '0\n'
  fi
}

run_case() {
  _case=$1 _expected_reason=$2
  MERV_MAC_PUSH_CALLS=0
  if merv_mac_snapshot; then
    fail "$_case returned success after strict apply failure"
  fi
  [ "$MERV_MAC_LAST_STATUS" = apply_failed ] || fail "$_case status=$MERV_MAC_LAST_STATUS"
  [ "$MERV_MAC_LAST_REASON" = "$_expected_reason" ] || fail "$_case reason=$MERV_MAC_LAST_REASON"
  [ "$MERV_MAC_PUSH_CALLS" -eq 0 ] || fail "$_case began node push after local apply failure"
}

now=$(date +%s) || exit 1
printf '%s aa:bb:cc:dd:ee:01 wl0.2 10\n' "$now" > "$MERV_MAC_DB_ACTIVE"
SNAP_RECORD="$now aa:bb:cc:dd:ee:02 wl0.2 10"
export MERV_MAC_SNAPSHOT_RESET=0 MERV_MAC_SNAPSHOT_ALLOW_EMPTY=0 MERV_MAC_SNAPSHOT_FORCE_RELOAD=0
run_case changed local_enforcement_failed

printf '%s aa:bb:cc:dd:ee:03 wl0.2 10\n' "$now" > "$MERV_MAC_DB_ACTIVE"
SNAP_RECORD="$now aa:bb:cc:dd:ee:03 wl0.2 10"
export MERV_MAC_SNAPSHOT_FORCE_RELOAD=1
run_case force-reload local_enforcement_failed

printf '%s aa:bb:cc:dd:ee:04 wl0.2 10\n' "$now" > "$MERV_MAC_DB_ACTIVE"
SNAP_RECORD=''
export MERV_MAC_SNAPSHOT_RESET=1 MERV_MAC_SNAPSHOT_ALLOW_EMPTY=1 MERV_MAC_SNAPSHOT_FORCE_RELOAD=1
run_case empty-reset reset_local_enforcement_failed
[ ! -s "$MERV_MAC_DB_ACTIVE" ] || fail 'empty reset did not commit its explicit empty database'

# N2: In one real observation worker process, a snapshot-reset followed by a
# newer ordinary snapshot must clear all three MERV_MAC_SNAPSHOT_* flags on the
# ordinary generation so a temporarily absent client is retained.
N2_ROOT="$TEST_ROOT/n2_reset_scope"
mkdir -p "$N2_ROOT/settings" "$N2_ROOT/functions" "$N2_ROOT/db" "$N2_ROOT/tmp" "$N2_ROOT/locks" "$N2_ROOT/results" || exit 1
cp "$BASE_DIR/functions/post_apply_worker.sh" "$N2_ROOT/functions/post_apply_worker.sh" || exit 1
chmod 700 "$N2_ROOT/functions/post_apply_worker.sh" || exit 1
for _lib in lib_identity.sh lib_owner_lock.sh lib_radio.sh lib_mervqt.sh mac_shield_snapshot.sh; do
  cp "$BASE_DIR/settings/$_lib" "$N2_ROOT/settings/$_lib" || exit 1
done

cat > "$N2_ROOT/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
TMPDIR="$N2_TEST_ROOT/tmp"
LOCKDIR="$N2_TEST_ROOT/locks"
RESULTDIR="$N2_TEST_ROOT/results"
MERV_STATE_ROOT="$N2_TEST_ROOT/state"
SETTINGS_FILE="$N2_TEST_ROOT/settings/settings.json"
HW_SETTINGS_FILE="$N2_TEST_ROOT/settings/hw.json"
MERV_MAC_DB_ACTIVE="$N2_TEST_ROOT/db/active.db"
MERV_MAC_DB_JFFS="$N2_TEST_ROOT/db/jffs.db"
MERV_MAC_MAX_AGE_SEC=86400
MERV_MAC_NODE_SYNC=0
MERV_MAC_HEAL_TRIGGER=0
MAX_SSIDS=4
MERV_NODE_ID=none
export TMPDIR LOCKDIR RESULTDIR MERV_STATE_ROOT SETTINGS_FILE HW_SETTINGS_FILE
export MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS MERV_MAC_MAX_AGE_SEC MERV_MAC_NODE_SYNC MERV_MAC_HEAL_TRIGGER MAX_SSIDS MERV_NODE_ID
EOF
cat > "$N2_ROOT/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
info() { :; }; warn() { :; }; error() { :; }
EOF
cat > "$N2_ROOT/settings/lib_json.sh" <<'EOF'
LIB_JSON_LOADED=1
json_get_int() { printf '%s\n' "${2:-4}"; }
json_get_flag() { printf '%s\n' "${2:-}"; }
json_get_section_value() { printf ''; }
merv_is_valid_node_id() { case "$1" in 1|2|3|4|5|6|7|8|9|10) return 0 ;; *) return 1 ;; esac; }
EOF
cat > "$N2_ROOT/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF
cat > "$N2_ROOT/settings/lib_ssid_filter.sh" <<'EOF'
LIB_SSID_FILTER_LOADED=1
merv_cap_ssids() { printf '%s\n' "${1:-4}"; }
ssid_filter_init() { :; }
EOF
cat > "$N2_ROOT/settings/lib_action_ack.sh" <<'EOF'
LIB_ACTION_ACK_LOADED=1
EOF
cat > "$N2_ROOT/settings/lib_ssh.sh" <<'EOF'
LIB_SSH_LOADED=1
EOF
cat > "$N2_ROOT/settings/lib_action_lock.sh" <<'EOF'
LIB_ACTION_LOCK_LOADED=1
EOF
cat > "$N2_ROOT/settings/lib_node_jobs.sh" <<'EOF'
LIB_NODE_JOBS_LOADED=1
EOF

# Append test hooks to the copied mac_shield_snapshot.sh so merv_mac_snapshot
# runs in-process inside the single post_apply_worker.sh process.
cat >> "$N2_ROOT/settings/mac_shield_snapshot.sh" <<'EOF'
merv_mac_snapshot_preconditions_ok() { return 0; }
merv_mac_is_main() { return 0; }
merv_mac_node_list() { return 0; }
ebt_mac_shield_init_and_apply() { return 0; }
merv_mac_build_snapshot() {
  _n2_call=$(cat "$N2_TEST_ROOT/call.count" 2>/dev/null || printf '0')
  _n2_call=$((_n2_call + 1))
  printf '%s\n' "$_n2_call" > "$N2_TEST_ROOT/call.count"
  printf 'call=%s reset=%s allow_empty=%s force_reload=%s\n' \
    "$_n2_call" "${MERV_MAC_SNAPSHOT_RESET:-unset}" \
    "${MERV_MAC_SNAPSHOT_ALLOW_EMPTY:-unset}" \
    "${MERV_MAC_SNAPSHOT_FORCE_RELOAD:-unset}" >> "$N2_TEST_ROOT/flags.log"
  _n2_now=$(date +%s)
  if [ "$_n2_call" -eq 1 ]; then
    # Reset generation observes client aa:bb:cc:dd:ee:11 and queues an ordinary
    # follow-up generation while this same worker process is still running.
    printf '%s aa:bb:cc:dd:ee:11 wl0.2 10\n' "$_n2_now" > "$1" || return 1
    MERV_OBS_NO_AUTOSTART=1 sh "$MERV_BASE/functions/post_apply_worker.sh" request snapshot >/dev/null 2>&1 || return 1
    printf '1\n'
  else
    # Second (ordinary) generation sees client aa:bb:cc:dd:ee:11 temporarily
    # absent and observes a new client aa:bb:cc:dd:ee:22.
    printf '%s aa:bb:cc:dd:ee:22 wl0.2 10\n' "$_n2_now" > "$1" || return 1
    printf '1\n'
  fi
}
EOF

printf '%s aa:bb:cc:dd:ee:99 wl0.2 10\n' "$now" > "$N2_ROOT/db/active.db"
MERV_BASE="$N2_ROOT" N2_TEST_ROOT="$N2_ROOT" MERV_OBS_NO_AUTOSTART=1 \
  sh "$N2_ROOT/functions/post_apply_worker.sh" request snapshot-reset >/dev/null 2>&1 || fail "n2 request snapshot-reset failed"
MERV_BASE="$N2_ROOT" N2_TEST_ROOT="$N2_ROOT" \
  sh "$N2_ROOT/functions/post_apply_worker.sh" run >/dev/null 2>&1 || fail "n2 single-worker run failed"

[ "$(cat "$N2_ROOT/call.count" 2>/dev/null)" = "2" ] || fail "n2 expected 2 snapshot calls in one worker"
grep -q '^call=1 reset=1 allow_empty=1 force_reload=1$' "$N2_ROOT/flags.log" || fail "n2 gen1 reset flags missing"
grep -q '^call=2 reset=0 allow_empty=0 force_reload=0$' "$N2_ROOT/flags.log" || fail "n2 gen2 ordinary flags leaked"
! grep -q 'aa:bb:cc:dd:ee:99' "$N2_ROOT/db/active.db" || fail "n2 gen1 reset did not clear old entry"
grep -q 'aa:bb:cc:dd:ee:11' "$N2_ROOT/db/active.db" || fail "n2 gen2 ordinary snapshot dropped temporarily absent client"
grep -q 'aa:bb:cc:dd:ee:22' "$N2_ROOT/db/active.db" || fail "n2 gen2 ordinary snapshot missing new client"

printf 'MAC_SNAPSHOT_APPLY_MATRIX_CONTRACT_OK\n'

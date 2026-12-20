#!/bin/sh
# GROUP=SETTINGS
# COLLISION=0
# PRIORITY=2
# Focused M1b Save Settings batch-integration runtime tests.
# Exercises the real functions/save_settings.sh end-to-end inside an isolated
# disposable workspace under the caller's shell (dash or busybox ash).

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
TMP_ROOT="${TMPDIR:-/tmp}/mervlan-save-batch-int.$$"
umask 077
mkdir -p "$TMP_ROOT"
trap 'chmod -R u+w "$TMP_ROOT" 2>/dev/null || :; rm -rf "$TMP_ROOT"' 0 1 2 3 15

# Determine which shell is executing this script so child save_settings.sh runs
# under the same shell (dash vs busybox ash).
RUN_SH="${MERV_TEST_SH:-}"
if [ -z "$RUN_SH" ]; then
    case "${0:-}" in
        *) RUN_SH="sh" ;;
    esac
fi

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

# Build an isolated runtime tree that runs the real production save_settings.sh
# and shared libraries while keeping all durable/public paths inside TMP_ROOT.
make_env() {
    _me_dir="$1"
    rm -rf "$_me_dir"
    mkdir -p "$_me_dir/base/settings" "$_me_dir/base/functions" \
        "$_me_dir/state" "$_me_dir/public/settings" \
        "$_me_dir/tmp/results" "$_me_dir/tmp/locks" "$_me_dir/tmp/logs" \
        "$_me_dir/tmp/progress" "$_me_dir/tmp/action_ack"
    cp "$REPO_ROOT/settings/"*.sh "$_me_dir/base/settings/"
    cp "$REPO_ROOT/functions/save_settings.sh" "$_me_dir/base/functions/save_settings.sh"
    cp "$REPO_ROOT/settings/settings.json" "$_me_dir/base/settings/settings.json"

    cat > "$_me_dir/base/settings/var_settings.sh" <<EOF_VAR
[ -n "\${VAR_SETTINGS_LOADED:-}" ] && return 0 2>/dev/null
MERV_BASE="$_me_dir/base"
MERV_STATE_ROOT="$_me_dir/state"
MERV_SETTINGS_RECONCILE_FILE="\$MERV_STATE_ROOT/settings_reconcile.state"
TMPDIR="$_me_dir/tmp"
LOGDIR="\$TMPDIR/logs"
FUNCDIR="\$MERV_BASE/functions"
SETTINGSDIR="\$MERV_BASE/settings"
PUBLIC_MERV_BASE="$_me_dir/public"
PUBLIC_SETTINGS_DIR="\$PUBLIC_MERV_BASE/settings"
PUBLIC_SETTINGS_FILE="\$PUBLIC_SETTINGS_DIR/settings.json"
MERV_SETTINGS_RECONCILE_PUBLIC_ROOT="\$PUBLIC_MERV_BASE"
MERV_SETTINGS_RECONCILE_PUBLIC_FILE="\$PUBLIC_MERV_BASE/tmp/results/settings_reconcile.json"
LOCKDIR="\$TMPDIR/locks"
RESULTDIR="\$TMPDIR/results"
SETTINGS_FILE="\$SETTINGSDIR/settings.json"
HW_SETTINGS_FILE="\$SETTINGSDIR/settings.json"
CUSTOM_SETTINGS_FILE="$_me_dir/custom_settings.txt"
MERV_PROGRESS_ROOT="\$TMPDIR/progress"
MERV_MAX_NODES=10
ACTION_ACK_DIR="\$TMPDIR/action_ack"
MERV_ACTION_LOCK_PATH="\$LOCKDIR/mervlan_action.lock"
merv_has() { type "\$1" >/dev/null 2>&1; }
VAR_SETTINGS_LOADED=1
EOF_VAR

    cat > "$_me_dir/base/settings/log_settings.sh" <<EOF_LOG
[ -n "\${LOG_SETTINGS_LOADED:-}" ] && return 0 2>/dev/null
info() { printf 'INFO: %s\n' "\$*" >> "$_me_dir/save.log"; }
warn() { printf 'WARN: %s\n' "\$*" >> "$_me_dir/save.log"; }
error() { printf 'ERROR: %s\n' "\$*" >> "$_me_dir/save.log"; }
debug() { :; }
LOG_SETTINGS_LOADED=1
EOF_LOG
}

run_save() {
    _rs_dir="$1"
    _rs_tok="${2:-savetok1}"
    MERV_BASE="$_rs_dir/base" MERV_STATE_ROOT="$_rs_dir/state" \
        MERV_PROGRESS_TOKEN="$_rs_tok" \
        $RUN_SH "$_rs_dir/base/functions/save_settings.sh"
}

seed_realistic_settings() {
    _srs_file="$1"
    awk '
        {
            sub(/"NODE1": "none"/, "\"NODE1\": \"192.168.1.21\"")
            sub(/"NODE2": "none"/, "\"NODE2\": \"192.168.1.22\"")
            sub(/"MODEL": ""/, "\"MODEL\": \"XT8-TEST\"")
            sub(/"MAX_ETH_PORTS": "0"/, "\"MAX_ETH_PORTS\": \"3\"")
            sub(/"SSID_01": "unused-placeholder"/, "\"SSID_01\": \"CorpWiFi\"")
            sub(/"VLAN_01": "none"/, "\"VLAN_01\": \"10\"")
            print
        }
    ' "$_srs_file" > "$_srs_file.tmp" && mv "$_srs_file.tmp" "$_srs_file"
}

. "$REPO_ROOT/settings/lib_json.sh"

# --------------------------------------------------------------------------- #
# 1. All SAVE_SCOPE modes: normal, wan_native, override, clientmeta, full     #
#    plus ETH/TRUNK exclusivity, General single-path update, Hardware intact. #
# --------------------------------------------------------------------------- #
E1="$TMP_ROOT/e1"
make_env "$E1"
seed_realistic_settings "$E1/base/settings/settings.json"
# Seed a non-default override and clientmeta value to prove normal scope keeps them.
json_set_section2_value "Hardware_Override" "MAIN" "OVERRIDE_WAN" "eth9" "$E1/base/settings/settings.json"
json_set_section_value "ClientMeta" "CLIENT_NAME_OVERRIDES" "00:11:22:33:44:55=KeepMe" "$E1/base/settings/settings.json"

cat > "$E1/custom_settings.txt" <<'EOF'
header v1
unrelated_addon foo
vlanmgr_SAVE_SCOPE normal
vlanmgr_progress_token transient_tok
vlanmgr_action_request_token transient_req
vlanmgr_sshtrust_node1 transient_trust
vlanmgr_BOOT_ENABLED 1
vlanmgr_PAUSE on
vlanmgr_ENABLE_STP 1
vlanmgr_DRY_RUN no
vlanmgr_EXPERIMENTAL 1
vlanmgr_ENABLE_NATIVE_SSID 1
vlanmgr_AUTO_SYNC_SETTINGS 1
vlanmgr_HTML_CLIENT_REFRESH_MINUTES 15
vlanmgr_NODE_PARALLELISM 4
vlanmgr_BOOT_RC_TIMEOUT 60
vlanmgr_WAN_NATIVE_MAIN 100
vlanmgr_MAIN_WAN_NATIVE_IP 192.168.100.1
vlanmgr_MAIN_ASUS_IP 192.168.1.1
vlanmgr_PERSISTENT_DEBUG_LOGGING yes
vlanmgr_NODE1 192.168.1.21
vlanmgr_NODE1_WAN_NATIVE_IP 192.168.100.21
vlanmgr_NODE1_ROLE aimesh
vlanmgr_NODE2 192.168.1.22
vlanmgr_NODE2_WAN_NATIVE_IP none
vlanmgr_NODE2_ROLE standalone
vlanmgr_TRUNK1 1
vlanmgr_ETH1_VLAN 20
vlanmgr_TRUNK2 0
vlanmgr_ETH2_VLAN 30
vlanmgr_SSID_01 Guest Net
vlanmgr_VLAN_01 20
vlanmgr_OVERRIDE_MAIN_OVERRIDE_WAN eth0
vlanmgr_CLIENT_NAME_OVERRIDES bleed_attempt
EOF

run_save "$E1" tok_normal || fail "normal scope Save failed"
S1="$E1/base/settings/settings.json"
json_validate_file "$S1" || fail "normal scope output invalid JSON"
[ "$(json_get_section_value General BOOT_ENABLED "$S1")" = "1" ] || fail "General.BOOT_ENABLED not updated"
[ "$(json_get_section_value General NODE_PARALLELISM "$S1")" = "4" ] || fail "General.NODE_PARALLELISM not updated"
[ "$(json_get_section_value General BOOT_RC_TIMEOUT "$S1")" = "60" ] || fail "General.BOOT_RC_TIMEOUT not updated"
[ "$(json_get_section2_value VLAN WAN_Native WAN_NATIVE_MAIN "$S1")" = "100" ] || fail "VLAN.WAN_Native.WAN_NATIVE_MAIN not updated"
[ "$(json_get_section2_value VLAN WAN_Native PERSISTENT_DEBUG_LOGGING "$S1")" = "1" ] || fail "PERSISTENT_DEBUG_LOGGING not normalized to 1"
[ "$(json_get_section_value Nodes NODE1_ROLE "$S1")" = "aimesh" ] || fail "Nodes.NODE1_ROLE not updated"
[ "$(json_get_section_value Nodes NODE1_WAN_NATIVE_IP "$S1")" = "192.168.100.21" ] || fail "Nodes.NODE1_WAN_NATIVE_IP not updated"
[ "$(json_get_section2_value VLAN Ethernet_ports ETH1_VLAN "$S1")" = "none" ] || fail "ETH1_VLAN not forced to none by TRUNK1=1"
[ "$(json_get_section2_value VLAN Ethernet_ports ETH2_VLAN "$S1")" = "30" ] || fail "ETH2_VLAN=30 not preserved"
[ "$(json_get_section2_value WiFi SSIDs SSID_01 "$S1")" = "Guest Net" ] || fail "SSID_01 with space not persisted"
[ "$(json_get_section2_value Hardware_Override MAIN OVERRIDE_WAN "$S1")" = "eth9" ] || fail "normal scope bled into Hardware_Override"
[ "$(json_get_section_value ClientMeta CLIENT_NAME_OVERRIDES "$S1")" = "00:11:22:33:44:55=KeepMe" ] || fail "normal scope bled into ClientMeta"
[ "$(json_get_hw_value MODEL "" "$S1")" = "XT8-TEST" ] || fail "Hardware.MODEL not preserved"
! grep -q 'SAVE_SCOPE\|progress_token\|action_request_token\|sshtrust_node1' "$S1" || fail "transport metadata leaked into settings.json"
cmp -s "$S1" "$E1/public/settings/settings.json" || fail "public copy differs from authoritative settings"
# Ensure General keys appear once in settings.json (no root duplication)
[ "$(grep -c '"NODE_PARALLELISM"' "$S1")" -eq 1 ] || fail "NODE_PARALLELISM duplicated in settings.json"
pass "normal scope, General single-path, ETH/TRUNK exclusivity, and Hardware preservation"

# wan_native scope: only WAN_Native transport keys apply; VLAN_01 must not change.
cat > "$E1/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE wan_native
vlanmgr_WAN_NATIVE_MAIN 55
vlanmgr_MAIN_WAN_NATIVE_IP 10.0.55.1
vlanmgr_MAIN_ASUS_IP 10.0.1.1
vlanmgr_PERSISTENT_DEBUG_LOGGING off
vlanmgr_VLAN_01 999
EOF
run_save "$E1" tok_wn || fail "wan_native scope Save failed"
[ "$(json_get_section2_value VLAN WAN_Native WAN_NATIVE_MAIN "$S1")" = "55" ] || fail "wan_native scope did not update WAN_NATIVE_MAIN"
[ "$(json_get_section2_value VLAN WAN_Native PERSISTENT_DEBUG_LOGGING "$S1")" = "0" ] || fail "wan_native scope did not normalize PERSISTENT_DEBUG_LOGGING"
[ "$(json_get_section2_value VLAN Pool VLAN_01 "$S1")" = "20" ] || fail "wan_native scope bled into VLAN_01"
pass "wan_native scope isolation"

# override scope: only Hardware_Override keys apply.
cat > "$E1/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE override
vlanmgr_OVERRIDE_MAIN_MAP_OVERRIDE 1
vlanmgr_OVERRIDE_MAIN_WAN eth4
vlanmgr_OVERRIDE_NODE1_MAP_OVERRIDE 1
vlanmgr_OVERRIDE_NODE1_LAN2 eth2
vlanmgr_VLAN_01 888
EOF
run_save "$E1" tok_ovr || fail "override scope Save failed"
[ "$(json_get_section2_value Hardware_Override MAIN MAP_OVERRIDE "$S1")" = "1" ] || fail "override scope did not update MAIN.MAP_OVERRIDE"
[ "$(json_get_section2_value Hardware_Override MAIN OVERRIDE_WAN "$S1")" = "eth4" ] || fail "override scope did not update MAIN.OVERRIDE_WAN"
[ "$(json_get_section2_value Hardware_Override NODE1 OVERRIDE_LAN2 "$S1")" = "eth2" ] || fail "override scope did not update NODE1.OVERRIDE_LAN2"
[ "$(json_get_section2_value VLAN Pool VLAN_01 "$S1")" = "20" ] || fail "override scope bled into VLAN_01"
pass "override scope isolation"

# clientmeta scope (including quotes & spaces verified through batch + single-pass verifier).
cat > "$E1/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE clientmeta
vlanmgr_MAC_SHIELD_OVERRIDES AA:BB:CC:DD:EE:FF
vlanmgr_CLIENT_NAME_OVERRIDES AA:BB:CC:DD:EE:FF=Bob "TV" \Lab
vlanmgr_VLAN_01 777
EOF
run_save "$E1" tok_cm || fail "clientmeta scope Save failed"
json_validate_file "$S1" || fail "clientmeta special-char output invalid JSON"
[ "$(json_get_section_value ClientMeta MAC_SHIELD_OVERRIDES "$S1")" = "AA:BB:CC:DD:EE:FF" ] || fail "clientmeta MAC_SHIELD_OVERRIDES mismatch"
grep -Fq 'Bob \"TV\" \\Lab' "$S1" || fail "clientmeta escaped characters not persisted"
[ "$(json_get_section2_value VLAN Pool VLAN_01 "$S1")" = "20" ] || fail "clientmeta scope bled into VLAN_01"
pass "clientmeta scope isolation and special-character verification"

# full scope (no SAVE_SCOPE key): updates across normal + override + clientmeta.
cat > "$E1/custom_settings.txt" <<'EOF'
header v1
vlanmgr_VLAN_02 40
vlanmgr_NODE_PARALLELISM 5
vlanmgr_OVERRIDE_NODE2_MAP_OVERRIDE 1
vlanmgr_MAC_SHIELD_OVERRIDES 11:22:33:44:55:66
EOF
run_save "$E1" tok_full || fail "full scope Save failed"
[ "$(json_get_section2_value VLAN Pool VLAN_02 "$S1")" = "40" ] || fail "full scope did not update VLAN_02"
[ "$(json_get_section_value General NODE_PARALLELISM "$S1")" = "5" ] || fail "full scope did not update NODE_PARALLELISM"
[ "$(json_get_section2_value Hardware_Override NODE2 MAP_OVERRIDE "$S1")" = "1" ] || fail "full scope did not update Hardware_Override.NODE2"
[ "$(json_get_section_value ClientMeta MAC_SHIELD_OVERRIDES "$S1")" = "11:22:33:44:55:66" ] || fail "full scope did not update ClientMeta"
pass "full scope multi-section single batch"

# --------------------------------------------------------------------------- #
# 2. No-op Save, local-only Save, node-relevant Save, & reconcile generations #
# --------------------------------------------------------------------------- #
E2="$TMP_ROOT/e2"
make_env "$E2"
seed_realistic_settings "$E2/base/settings/settings.json"
S2="$E2/base/settings/settings.json"
cp "$S2" "$E2/before.json"

# No-op normal Save: identical bytes and no reconcile marker created.
cat > "$E2/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_VLAN_01 10
vlanmgr_SSID_01 CorpWiFi
vlanmgr_NODE_PARALLELISM 2
vlanmgr_BOOT_RC_TIMEOUT 45
vlanmgr_AUTO_SYNC_SETTINGS 1
EOF
run_save "$E2" tok_noop || fail "no-op Save failed"
cmp -s "$E2/before.json" "$S2" || fail "no-op Save modified settings bytes"
[ ! -e "$E2/state/settings_reconcile.state" ] || fail "no-op Save published unnecessary reconcile marker"
grep -q 'skipped-local-only' "$E2/tmp/action_ack/tok_noop.json" || fail "no-op Save ack did not classify skipped-local-only"
pass "no-op Save preserves bytes and skips node sync"

# Local-only change (NODE_PARALLELISM + EXPERIMENTAL + HTML_CLIENT_REFRESH_MINUTES): no reconcile.
cat > "$E2/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_NODE_PARALLELISM 3
vlanmgr_EXPERIMENTAL 1
vlanmgr_HTML_CLIENT_REFRESH_MINUTES 10
EOF
run_save "$E2" tok_local || fail "local-only Save failed"
[ "$(json_get_section_value General NODE_PARALLELISM "$S2")" = "3" ] || fail "local-only NODE_PARALLELISM not saved"
[ ! -e "$E2/state/settings_reconcile.state" ] || fail "local-only Save published reconcile marker"
grep -q 'skipped-local-only' "$E2/tmp/action_ack/tok_local.json" || fail "local-only Save ack did not report skipped-local-only"
pass "local-only Save skips node sync"

# Interval alone is node-relevant (AUTO_SYNC_SETTINGS=1): generation 1, pending.
cat > "$E2/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_HEAL_CRON_MINUTES 30
EOF
run_save "$E2" tok_gen1 || fail "node-relevant Save #1 failed"
[ "$(json_get_section_value General HEAL_CRON_MINUTES "$S2")" = "30" ] || fail "Heal interval is not in General"
[ "$(json_get_section_value General HTML_CLIENT_REFRESH_MINUTES "$S2")" = "10" ] || fail "unrelated Save changed the client refresh interval"
grep -q '^generation=1$' "$E2/state/settings_reconcile.state" || fail "expected reconcile generation=1"
grep -q '^status=pending$' "$E2/state/settings_reconcile.state" || fail "expected reconcile status=pending"
grep -q '"node_sync":"pending","node_sync_generation":"1"' "$E2/tmp/action_ack/tok_gen1.json" || fail "ack missing generation 1 pending"

# Node-relevant change #2 (AUTO_SYNC_SETTINGS=0): generation 2, paused.
cat > "$E2/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_RC_TIMEOUT 90
vlanmgr_AUTO_SYNC_SETTINGS 0
EOF
run_save "$E2" tok_gen2 || fail "node-relevant Save #2 failed"
grep -q '^generation=2$' "$E2/state/settings_reconcile.state" || fail "expected monotonic reconcile generation=2"
grep -q '^status=paused$' "$E2/state/settings_reconcile.state" || fail "expected reconcile status=paused"
grep -q '"node_sync":"paused","node_sync_generation":"2"' "$E2/tmp/action_ack/tok_gen2.json" || fail "ack missing generation 2 paused"
pass "reconciliation generation monotonicity and AUTO_SYNC_SETTINGS behavior"

# Save must also produce a new digest when a compact General currently puts
# the shared interval beside a MAIN-only key on the same line.
awk '
    /^  "General": \{/ { compact = 1 }
    compact {
        sub(/^[[:space:]]+/, "")
        printf "%s", $0
        if ($0 == "},") { compact = 0; print "" }
        next
    }
    { print }
' "$S2" > "$E2/compact.json"
mv "$E2/compact.json" "$S2"
printf 'header v1\nvlanmgr_SAVE_SCOPE normal\nvlanmgr_HEAL_CRON_MINUTES 45\n' > "$E2/custom_settings.txt"
run_save "$E2" tok_gen3 || fail "compact Heal interval Save failed"
[ "$(json_get_section_value_strict General HEAL_CRON_MINUTES "$S2")" = 45 ] || fail "compact interval value lost"
grep -q '^generation=3$' "$E2/state/settings_reconcile.state" || fail "compact interval change missed by node digest"
pass "compact Heal interval change publishes a node-relevant generation"

# --------------------------------------------------------------------------- #
# 3. Invalid inputs & failed batch preserve authoritative bytes               #
# --------------------------------------------------------------------------- #
E3="$TMP_ROOT/e3"
make_env "$E3"
seed_realistic_settings "$E3/base/settings/settings.json"
S3="$E3/base/settings/settings.json"
cp "$S3" "$E3/orig.json"

for bad_case in \
    "normal|vlanmgr_HEAL_CRON_MINUTES" \
    "normal|vlanmgr_HEAL_CRON_MINUTES 05" \
    "normal|vlanmgr_HEAL_CRON_MINUTES 40" \
    "normal|vlanmgr_HEAL_CRON_MINUTES $(printf '\t10')" \
    "full|vlanmgr_HEAL_CRON_MINUTES 60 " \
    "normal|vlanmgr_NODE_PARALLELISM 9" \
    "normal|vlanmgr_BOOT_RC_TIMEOUT 3" \
    "normal|vlanmgr_WAN_NATIVE_MAIN 9999" \
    "normal|vlanmgr_NODE1 999.1.1.1" \
    "normal|vlanmgr_NODE1_ROLE bogus" \
    "override|vlanmgr_OVERRIDE_NODE99_WAN eth1" \
    "normal|vlanmgr_WAN_NATIVE_NODE1 100"; do
    b_scope="${bad_case%%|*}"
    b_line="${bad_case#*|}"
    printf 'header v1\nvlanmgr_SAVE_SCOPE %s\n%s\n' "$b_scope" "$b_line" > "$E3/custom_settings.txt"
    if run_save "$E3" tok_bad; then
        fail "invalid input unexpectedly succeeded: $bad_case"
    fi
    cmp -s "$E3/orig.json" "$S3" || fail "invalid input mutated authoritative settings: $bad_case"
done

for interval in 5 10 15 30 45 60; do
    printf 'header v1\nvlanmgr_SAVE_SCOPE normal\nvlanmgr_HEAL_CRON_MINUTES %s\n' "$interval" > "$E3/custom_settings.txt"
    run_save "$E3" "tok_heal_$interval" || fail "valid Heal interval failed: $interval"
    [ "$(json_get_section_value General HEAL_CRON_MINUTES "$S3")" = "$interval" ] ||
        fail "valid Heal interval was not saved: $interval"
done
pass "all six explicit Heal intervals persist in General"

# Missing Hardware_Override target inside an existing Hardware_Override section
# must fail batch atomically without touching authoritative settings.
cat > "$S3" <<'EOF'
{
  "Hardware_Override": {
    "MAIN": {
      "MAP_OVERRIDE": "0"
    }
  }
}
EOF
cp "$S3" "$E3/orig_ho.json"
printf 'header v1\nvlanmgr_SAVE_SCOPE override\nvlanmgr_OVERRIDE_MAIN_MAP_OVERRIDE 1\nvlanmgr_OVERRIDE_NODE1_MAP_OVERRIDE 1\n' > "$E3/custom_settings.txt"
if run_save "$E3" tok_batchfail; then
    fail "missing target subsection unexpectedly succeeded"
fi
cmp -s "$E3/orig_ho.json" "$S3" || fail "failed batch mutated authoritative settings"
pass "invalid input and failed batch leave authoritative settings byte-identical"

# --------------------------------------------------------------------------- #
# 4. Missing section initialization & upgrade migrations                      #
# --------------------------------------------------------------------------- #
E4="$TMP_ROOT/e4"
make_env "$E4"
S4="$E4/base/settings/settings.json"

# Missing WAN_Native subsection + missing General.BOOT_RC_TIMEOUT + legacy flat General migration
cat > "$S4" <<'EOF'
{
  "VLAN": {
    "Pool": {
      "VLAN_01": "10"
    }
  }
}
EOF
cat > "$E4/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_AUTO_SYNC_SETTINGS 0
vlanmgr_WAN_NATIVE_MAIN 42
vlanmgr_MAIN_WAN_NATIVE_IP 10.42.0.1
EOF
run_save "$E4" tok_mig || fail "missing General + WAN_Native migration failed"
json_validate_file "$S4" || fail "migrated settings invalid JSON"
[ "$(json_get_section_value General AUTO_SYNC_SETTINGS "$S4")" = "0" ] || fail "General.AUTO_SYNC_SETTINGS missing after migration"
[ "$(json_get_section_value General BOOT_RC_TIMEOUT "$S4")" = "45" ] || fail "General.BOOT_RC_TIMEOUT default missing after migration"
[ "$(json_get_section_value General HTML_CLIENT_REFRESH_MINUTES "$S4")" = "0" ] || fail "client refresh must default to OFF after migration"
[ "$(json_get_section2_value VLAN WAN_Native WAN_NATIVE_MAIN "$S4")" = "42" ] || fail "VLAN.WAN_Native.WAN_NATIVE_MAIN missing after migration"
[ "$(json_get_section2_value VLAN WAN_Native MAIN_ASUS_IP "$S4")" = "none" ] || fail "VLAN.WAN_Native.MAIN_ASUS_IP default missing after migration"
[ "$(json_get_section2_value VLAN WAN_Native PERSISTENT_DEBUG_LOGGING "$S4")" = "0" ] || fail "VLAN.WAN_Native.PERSISTENT_DEBUG_LOGGING default missing"

printf '%s\n' '{' '  "HTML_CLIENT_REFRESH_MINUTES": "30"' '}' > "$S4"
printf 'header v1\nvlanmgr_SAVE_SCOPE normal\nvlanmgr_AUTO_SYNC_SETTINGS 0\n' > "$E4/custom_settings.txt"
run_save "$E4" tok_flat_refresh || fail "legacy client refresh migration failed"
[ "$(json_get_section_value General HTML_CLIENT_REFRESH_MINUTES "$S4")" = "30" ] || fail "migration changed the saved client refresh interval"

# Existing WAN_Native subsection lacking MAIN_WAN_NATIVE_IP/MAIN_ASUS_IP/PERSISTENT_DEBUG_LOGGING
cat > "$S4" <<'EOF'
{
  "General": {
    "BOOT_RC_TIMEOUT": "45"
  },
  "VLAN": {
    "WAN_Native": {
      "WAN_NATIVE_MAIN": "none"
    }
  }
}
EOF
cat > "$E4/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE wan_native
vlanmgr_WAN_NATIVE_MAIN none
EOF
run_save "$E4" tok_wn_upg || fail "WAN_Native partial-upgrade migration failed"
[ "$(json_get_section2_value VLAN WAN_Native MAIN_WAN_NATIVE_IP "$S4")" = "none" ] || fail "WAN_Native upgrade missed MAIN_WAN_NATIVE_IP"
[ "$(json_get_section2_value VLAN WAN_Native MAIN_ASUS_IP "$S4")" = "none" ] || fail "WAN_Native upgrade missed MAIN_ASUS_IP"
[ "$(json_get_section2_value VLAN WAN_Native PERSISTENT_DEBUG_LOGGING "$S4")" = "0" ] || fail "WAN_Native upgrade missed PERSISTENT_DEBUG_LOGGING"
pass "missing section and partial-upgrade migrations"

# --------------------------------------------------------------------------- #
# 5. Authoritative commit failure & public publication partial failure        #
# --------------------------------------------------------------------------- #
E5="$TMP_ROOT/e5"
make_env "$E5"
seed_realistic_settings "$E5/base/settings/settings.json"
S5="$E5/base/settings/settings.json"
cp "$S5" "$E5/orig.json"

# Public publication failure (non-writable public/settings dir): authoritative
# commit MUST succeed, ack MUST be partial with public-settings-publication-failed,
# and durable reconcile intent MUST still be published!
chmod 555 "$E5/public/settings"
cat > "$E5/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_VLAN_01 77
EOF
run_save "$E5" tok_pubfail || fail "public publication failure falsely failed local Save"
chmod 755 "$E5/public/settings"
[ "$(json_get_section2_value VLAN Pool VLAN_01 "$S5")" = "77" ] || fail "authoritative settings not committed on public failure"
grep -q '"status":"partial"' "$E5/tmp/action_ack/tok_pubfail.json" || fail "public failure ack not partial"
grep -q 'public-settings-publication-failed' "$E5/tmp/action_ack/tok_pubfail.json" || fail "public failure ack missing reason"
[ -f "$E5/state/settings_reconcile.state" ] || fail "public failure lost durable reconcile intent"
pass "public publication partial failure keeps authoritative commit and durable reconcile"

# Authoritative publication failure: inject an mv shell function (works under
# both dash and standalone busybox ash) that fails only when committing to SETTINGS_FILE.
cat >> "$E5/base/settings/var_settings.sh" <<EOF_MVFAIL
mv() {
    for _a in "\$@"; do
        [ "\$_a" = "$S5" ] && return 1
    done
    command mv "\$@"
}
EOF_MVFAIL
cp "$S5" "$E5/before_mvfail.json"
cat > "$E5/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_VLAN_01 88
EOF
if run_save "$E5" tok_mvfail; then
    fail "authoritative rename failure unexpectedly succeeded"
fi
cmp -s "$E5/before_mvfail.json" "$S5" || fail "authoritative rename failure altered settings.json"
pass "authoritative publication failure leaves settings byte-identical"

# --------------------------------------------------------------------------- #
# 6. Verify single-batch parse budget (<= 3 complete parses, 0 indiv setters) #
# --------------------------------------------------------------------------- #
E6="$TMP_ROOT/e6"
make_env "$E6"
seed_realistic_settings "$E6/base/settings/settings.json"
awk '
    /^_json_store_parse\(\) \{$/ {
        print
        print "    [ -n \"${MERV_TEST_PARSE_LOG:-}\" ] && printf \"%s\\n\" \"${2:-validate}\" >> \"$MERV_TEST_PARSE_LOG\""
        next
    }
    { print }
' "$E6/base/settings/lib_json.sh" > "$E6/base/settings/lib_json.sh.tmp"
mv "$E6/base/settings/lib_json.sh.tmp" "$E6/base/settings/lib_json.sh"
cat > "$E6/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE full
vlanmgr_BOOT_ENABLED 1
vlanmgr_NODE_PARALLELISM 3
vlanmgr_WAN_NATIVE_MAIN none
vlanmgr_NODE1 192.168.1.21
vlanmgr_NODE1_ROLE standalone
vlanmgr_NODE1_WAN_NATIVE_IP none
vlanmgr_VLAN_01 33
vlanmgr_OVERRIDE_MAIN_MAP_OVERRIDE 1
vlanmgr_MAC_SHIELD_OVERRIDES AA:BB:CC:DD:EE:FF
EOF
PARSE_LOG="$E6/parses.log"
: > "$PARSE_LOG"
MERV_TEST_PARSE_LOG="$PARSE_LOG" run_save "$E6" tok_budget || fail "budget Save failed"
parse_count=$(wc -l < "$PARSE_LOG" | tr -d '[:space:]')
batch_count=$(grep -c '^batch$' "$PARSE_LOG" || true)
scalar_count=$(grep -c '^scalar$' "$PARSE_LOG" || true)
[ "$parse_count" -eq 3 ] || fail "expected 3 total parses (init+batch+final), got $parse_count"
[ "$batch_count" -eq 1 ] || fail "expected 1 batch parse, got $batch_count"
[ "$scalar_count" -eq 0 ] || fail "expected 0 individual scalar parses, got $scalar_count"
pass "parse budget verified (3 total parses: 2 validate + 1 batch, 0 individual setters)"

# --------------------------------------------------------------------------- #
# 7. R1 Finding A: General legacy root compatibility, repeated Save after     #
#    migration, ordinary General-only, and ambiguous nested refusal           #
# --------------------------------------------------------------------------- #
E7="$TMP_ROOT/e7"
make_env "$E7"
S7="$E7/base/settings/settings.json"
P7="$E7/public/settings/settings.json"

# 7a. Existing structured General plus legacy root key (exact QC reproducer).
# First verify exact byte-for-byte mutation-seam output matching B, then verify
# full save_settings.sh end-to-end persistence and public publication.
cat > "$S7" <<'EOF'
{
  "General": {
    "BOOT_RC_TIMEOUT": "45",
    "BOOT_ENABLED": "0"
  },
  "BOOT_ENABLED": "0"
}
EOF
cat > "$E7/expected_gen_legacy.json" <<'EOF'
{
  "General": {
    "BOOT_RC_TIMEOUT": "45",
    "BOOT_ENABLED": "1"
  },
  "BOOT_ENABLED": "1"
}
EOF
SEAM7="$E7/seam7.sh"
sed -n '/^save_candidate_is_empty_object() {/,/^rm -f "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}"/p' \
    "$REPO_ROOT/functions/save_settings.sh" > "$SEAM7"
[ -s "$SEAM7" ] || fail "could not extract production mutation seam for 7a"
cp "$S7" "$E7/seam_cand.json"
printf 'BOOT_ENABLED\t1\n' > "$E7/seam_sorted.kv"
: > "$E7/seam_empty"
(
    . "$REPO_ROOT/settings/lib_json.sh"
    info() { :; }; warn() { :; }; error() { :; }
    RESULTDIR="$E7/tmp/results"
    TMP_KV="$E7/seam_empty"; TMP_SORTED="$E7/seam_sorted.kv"; TMP_JSON="$E7/seam_empty"
    TMP_OVERRIDE="$E7/seam_empty"; TMP_CLIENTMETA="$E7/seam_empty"; TMP_NORMAL="$E7/seam_empty"
    _save_candidate="$E7/seam_cand.json"
    MERV_IDENTITY_NONCE="r1seam.7a"
    SAVE_SCOPE="normal"
    . "$SEAM7"
) || fail "7a production mutation seam failed"
cmp -s "$E7/expected_gen_legacy.json" "$E7/seam_cand.json" || fail "existing General + legacy root seam output diverged from B"

cp "$S7" "$P7"
cat > "$E7/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_ENABLED 1
EOF
run_save "$E7" tok_gen_legacy || fail "existing General + legacy root key Save failed"
[ "$(json_get_section_value General BOOT_ENABLED "$S7")" = "1" ] || fail "full Save did not update General.BOOT_ENABLED=1"
[ "$(awk '/^  "BOOT_ENABLED":/{print $2}' "$S7")" = '"1",' ] || fail "full Save did not update legacy root BOOT_ENABLED=1"
cmp -s "$S7" "$P7" || fail "public copy did not match existing General + legacy root output"
pass "existing structured General plus legacy root key stays in sync"

# 7b. Initial legacy migration (no General section) followed by a second Save.
cat > "$S7" <<'EOF'
{
  "BOOT_ENABLED": "0",
  "VLAN_01": "10"
}
EOF
cp "$S7" "$P7"
cat > "$E7/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_ENABLED 1
EOF
run_save "$E7" tok_gen_mig1 || fail "initial legacy migration Save #1 failed"
[ "$(json_get_section_value General BOOT_ENABLED "$S7")" = "1" ] || fail "Save #1 did not set General.BOOT_ENABLED=1"
[ "$(awk '/^  "BOOT_ENABLED":/{print $2}' "$S7")" = '"1",' ] || fail "Save #1 did not update legacy root BOOT_ENABLED=1"

cat > "$E7/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_ENABLED 0
EOF
run_save "$E7" tok_gen_mig2 || fail "second Save after legacy migration failed"
[ "$(json_get_section_value General BOOT_ENABLED "$S7")" = "0" ] || fail "Save #2 did not set General.BOOT_ENABLED=0"
[ "$(awk '/^  "BOOT_ENABLED":/{print $2}' "$S7")" = '"0",' ] || fail "Save #2 did not update legacy root BOOT_ENABLED=0"
pass "initial legacy migration followed by subsequent Save keeps General and root in sync"

# 7c. Ordinary General-only structured settings without legacy root keys.
cat > "$S7" <<'EOF'
{
  "General": {
    "BOOT_RC_TIMEOUT": "45",
    "BOOT_ENABLED": "0"
  }
}
EOF
cp "$S7" "$P7"
cat > "$E7/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_ENABLED 1
EOF
run_save "$E7" tok_gen_only || fail "ordinary General-only Save failed"
[ "$(json_get_section_value General BOOT_ENABLED "$S7")" = "1" ] || fail "General-only BOOT_ENABLED not updated"
[ "$(grep -c '"BOOT_ENABLED"' "$S7")" -eq 1 ] || fail "General-only Save unexpectedly duplicated BOOT_ENABLED at root"
cp "$S7" "$E7/gen_only_before_noop.json"
run_save "$E7" tok_gen_only_noop || fail "ordinary General-only no-op Save failed"
cmp -s "$E7/gen_only_before_noop.json" "$S7" || fail "ordinary General-only no-op altered bytes"
pass "ordinary General-only settings update cleanly without creating root duplicates"

# 7d. Ambiguous nested General key (no root key, present in General and Other).
cat > "$S7" <<'EOF'
{
  "General": {
    "BOOT_RC_TIMEOUT": "45",
    "BOOT_ENABLED": "0"
  },
  "Other": {
    "BOOT_ENABLED": "0"
  }
}
EOF
cp "$S7" "$E7/ambig_orig.json"
cp "$S7" "$P7"
rm -f "$E7/state/settings_reconcile.state" "$E7/tmp/action_ack/"*
cat > "$E7/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_BOOT_ENABLED 1
EOF
if run_save "$E7" tok_gen_ambig; then
    fail "ambiguous General nested layout unexpectedly succeeded"
fi
cmp -s "$E7/ambig_orig.json" "$S7" || fail "ambiguous General refusal mutated authoritative settings"
cmp -s "$E7/ambig_orig.json" "$P7" || fail "ambiguous General refusal mutated public settings"
[ ! -e "$E7/state/settings_reconcile.state" ] || fail "ambiguous General refusal published reconcile state"
[ ! -e "$E7/tmp/action_ack/tok_gen_ambig.json" ] || fail "ambiguous General refusal published ack"
pass "ambiguous General flat-resolution layout fails closed"

# --------------------------------------------------------------------------- #
# 8. R1 Finding B: Payload-processing fault injections (partial output + fail)#
# --------------------------------------------------------------------------- #
assert_payload_fault_rejected() {
    _apfr_label="$1"
    _apfr_tok="$2"
    _apfr_expect_log="$3"
    _apfr_hook="$4"
    _apfr_dir="$TMP_ROOT/e8_${_apfr_label}"
    make_env "$_apfr_dir"
    seed_realistic_settings "$_apfr_dir/base/settings/settings.json"
    cp "$_apfr_dir/base/settings/settings.json" "$_apfr_dir/orig_auth.json"
    cp "$_apfr_dir/base/settings/settings.json" "$_apfr_dir/public/settings/settings.json"
    cp "$_apfr_dir/public/settings/settings.json" "$_apfr_dir/orig_pub.json"
    cat > "$_apfr_dir/custom_settings.txt" <<'EOF'
header v1
vlanmgr_SAVE_SCOPE normal
vlanmgr_VLAN_01 91
vlanmgr_VLAN_02 92
EOF
    printf '%s\n' "$_apfr_hook" >> "$_apfr_dir/base/settings/var_settings.sh"
    if [ "$_apfr_label" = "batch_create" ]; then
        mkdir -p "$_apfr_dir/tmp/results/vlanmgr_batch.faultnonce.1" \
                 "$_apfr_dir/tmp/results/vlanmgr_batch.faultnonce.2" \
                 "$_apfr_dir/tmp/results/vlanmgr_batch.faultnonce.3"
    fi
    if run_save "$_apfr_dir" "$_apfr_tok"; then
        fail "payload fault (${_apfr_label}) unexpectedly succeeded"
    fi
    grep -Fq "$_apfr_expect_log" "$_apfr_dir/save.log" ||
        fail "payload fault (${_apfr_label}) did not hit expected abort path: $_apfr_expect_log"
    cmp -s "$_apfr_dir/orig_auth.json" "$_apfr_dir/base/settings/settings.json" ||
        fail "payload fault (${_apfr_label}) mutated authoritative settings"
    cmp -s "$_apfr_dir/orig_pub.json" "$_apfr_dir/public/settings/settings.json" ||
        fail "payload fault (${_apfr_label}) mutated public settings"
    [ ! -e "$_apfr_dir/state/settings_reconcile.state" ] ||
        fail "payload fault (${_apfr_label}) published reconcile state"
    [ ! -e "$_apfr_dir/tmp/action_ack/${_apfr_tok}.json" ] ||
        fail "payload fault (${_apfr_label}) published completion ack"
    pass "payload fault rejected cleanly: ${_apfr_label}"
}

# 8a. Extractor emits one of two settings and a valid SAVE_SCOPE, then fails.
assert_payload_fault_rejected "extractor_partial" "tok_f_ext" "failed to extract payload" '
awk() {
    case "$*" in
        *"/^vlanmgr_/"*)
            printf "VLAN_01\t91\n" > "${TMP_KV}"
            printf "normal\n"
            return 1
            ;;
    esac
    command awk "$@"
}
'

# 8b. Scope filter emits partial stdout, then fails (must not be masked by sort).
assert_payload_fault_rejected "scope_filter_partial" "tok_f_flt" "failed to filter normal payload" '
awk() {
    case "$*" in
        *"MAC_SHIELD_OVERRIDES"*"CLIENT_NAME_OVERRIDES"*"!~ /^OVERRIDE_/"*|*"!~ /^OVERRIDE_/"*"MAC_SHIELD_OVERRIDES"*)
            printf "VLAN_01\t91\n"
            return 1
            ;;
    esac
    command awk "$@"
}
'

# 8c. Sort emits partial sorted output, then fails.
assert_payload_fault_rejected "sort_partial" "tok_f_srt" "failed to sort filtered payload" '
sort() {
    printf "VLAN_01\t91\n"
    return 1
}
'

# 8d. Normal/override/ClientMeta splitter emits partial TMP_NORMAL, then fails.
assert_payload_fault_rejected "splitter_partial" "tok_f_spl" "failed to split payload by section" '
awk() {
    case "$*" in
        *"print > fn"*)
            printf "VLAN_01\t91\n" > "${TMP_NORMAL}"
            return 1
            ;;
    esac
    command awk "$@"
}
'

# 8e. Intermediate mv replacement (TMP_NORMAL -> TMP_SORTED) fails.
assert_payload_fault_rejected "intermediate_mv" "tok_f_mv" "failed to replace sorted normal payload" '
mv() {
    case "$*" in
        *"vlanmgr_normal."*"vlanmgr_sorted."*) return 1 ;;
    esac
    command mv "$@"
}
'

# 8f. Batch file creation fails (pre-created directory collision on nonce path).
assert_payload_fault_rejected "batch_create" "tok_f_bat" "failed to create staged batch file" '
. "$MERV_BASE/settings/lib_identity.sh"
merv_identity_nonce_next() {
    _test_nonce_seq=$(( ${_test_nonce_seq:-0} + 1 ))
    MERV_IDENTITY_NONCE="faultnonce.${_test_nonce_seq}"
    return 0
}
'

printf 'SETTINGS_SAVE_BATCH_INTEGRATION_OK\n'

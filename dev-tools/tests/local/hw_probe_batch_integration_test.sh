#!/bin/sh
# GROUP=HARDWARE SETTINGS
# COLLISION=0
# PRIORITY=3
# Focused M1c-A Hardware Probe batch-integration runtime tests.
# Exercises the real functions/hw_probe.sh end-to-end inside an isolated
# disposable workspace under Dash or host BusyBox ash without relying on
# host-only utilities (no command/mktemp/stat/id/sha256sum dependencies).

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
PROBE_PROD="$REPO_ROOT/functions/hw_probe.sh"

TMP_ROOT=""
_t_try=0
while :; do
    _cand="${TMPDIR:-/tmp}/mervlan-hw-probe-m1c.$$.$_t_try"
    if (umask 077; mkdir "$_cand") 2>/dev/null; then
        TMP_ROOT="$_cand"
        break
    fi
    _t_try=$((_t_try + 1))
    [ "$_t_try" -lt 20 ] || { printf 'FAIL: cannot create temp root\n' >&2; exit 1; }
done
trap 'chmod -R u+w "$TMP_ROOT" 2>/dev/null || :; rm -rf "$TMP_ROOT"' 0 1 2 3 15

RUN_SH="${MERV_TEST_SH:-sh}"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

file_meta() {
    # Portable mode:uid:gid:inode via ls -ilnd
    _fm_line=$(LC_ALL=C ls -ilnd "$1") || return 1
    IFS=' ' read -r _fm_ino _fm_mode _fm_nlink _fm_uid _fm_gid _fm_rest <<EOF_FM
$_fm_line
EOF_FM
    printf '%s:%s:%s:%s\n' "$_fm_mode" "$_fm_uid" "$_fm_gid" "$_fm_ino"
}

file_mode_owner() {
    _fmo_line=$(LC_ALL=C ls -lnd "$1") || return 1
    IFS=' ' read -r _fmo_mode _fmo_nlink _fmo_uid _fmo_gid _fmo_rest <<EOF_FMO
$_fmo_line
EOF_FMO
    printf '%s:%s:%s\n' "$_fmo_mode" "$_fmo_uid" "$_fmo_gid"
}

# Obtain unmodified baseline hw_probe.sh from the pinned published commit
BASELINE_COMMIT="8abb4352792fe18f426b32174754154e68d4aae9"
BASELINE_PROBE=""
PARITY_TAG="differential baseline unavailable"
if git -C "$REPO_ROOT" rev-parse --verify "${BASELINE_COMMIT}:functions/hw_probe.sh" >/dev/null 2>&1; then
    BASELINE_PROBE="$TMP_ROOT/baseline_hw_probe.sh"
    git -C "$REPO_ROOT" show "${BASELINE_COMMIT}:functions/hw_probe.sh" > "$BASELINE_PROBE"
    chmod 755 "$BASELINE_PROBE"
    PARITY_TAG="baseline parity vs ${BASELINE_COMMIT}"
else
    printf 'NOTE: historical baseline commit %s unavailable; differential byte parity skipped\n' "$BASELINE_COMMIT"
fi

# Build an isolated runtime workspace with fake nvram on PATH
make_env() {
    _me_dir="$1"
    _me_probe="${2:-$PROBE_PROD}"
    rm -rf "$_me_dir"
    mkdir -p "$_me_dir/base/settings" "$_me_dir/base/functions" \
        "$_me_dir/state" "$_me_dir/public/settings" "$_me_dir/bin" \
        "$_me_dir/tmp/results" "$_me_dir/tmp/locks" "$_me_dir/tmp/logs" \
        "$_me_dir/tmp/action_ack"
    cp "$REPO_ROOT/settings/"*.sh "$_me_dir/base/settings/"
    cp "$_me_probe" "$_me_dir/base/functions/hw_probe.sh"
    chmod 755 "$_me_dir/base/functions/hw_probe.sh"
    cp "$REPO_ROOT/settings/settings.json" "$_me_dir/base/settings/settings.json"
    chmod 644 "$_me_dir/base/settings/settings.json"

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
MERV_MAX_NODES=10
ACTION_ACK_DIR="\$TMPDIR/action_ack"
MERV_ACTION_LOCK_PATH="\$LOCKDIR/mervlan_action.lock"
merv_has() { type "\$1" >/dev/null 2>&1; }
merv_is_valid_node_id() {
  case "\$1" in ''|*[!0-9]*) return 1 ;; esac
  [ "\$1" -ge 1 ] 2>/dev/null && [ "\$1" -le "\$MERV_MAX_NODES" ] 2>/dev/null
}
VAR_SETTINGS_LOADED=1
EOF_VAR

    cat > "$_me_dir/base/settings/log_settings.sh" <<EOF_LOG
[ -n "\${LOG_SETTINGS_LOADED:-}" ] && return 0 2>/dev/null
info() { printf 'INFO: %s\n' "\$*" >> "$_me_dir/probe.log"; }
warn() { printf 'WARN: %s\n' "\$*" >> "$_me_dir/probe.log"; }
error() { printf 'ERROR: %s\n' "\$*" >> "$_me_dir/probe.log"; }
debug() { :; }
LOG_SETTINGS_LOADED=1
EOF_LOG

    # Fake nvram driven by key=value file at $_me_dir/nvram.kv
    cat > "$_me_dir/bin/nvram" <<'EOF_NV'
#!/bin/sh
[ "$1" = "get" ] || exit 1
[ -f "${FAKE_NVRAM_FILE:-}" ] || exit 1
awk -v k="$2" '
  BEGIN { found=0 }
  {
    idx=index($0, "=")
    if (idx > 0 && substr($0, 1, idx-1) == k) {
      print substr($0, idx+1)
      found=1
      exit 0
    }
  }
  END { if (!found) exit 0 }
' "$FAKE_NVRAM_FILE"
EOF_NV
    chmod 755 "$_me_dir/bin/nvram"
}

run_probe() {
    _rp_dir="$1"
    _rp_tok="${2:-}"
    if [ -n "$_rp_tok" ]; then
        PATH="$_rp_dir/bin:$PATH" FAKE_NVRAM_FILE="$_rp_dir/nvram.kv" \
            MERV_BASE="$_rp_dir/base" MERV_STATE_ROOT="$_rp_dir/state" \
            $RUN_SH "$_rp_dir/base/functions/hw_probe.sh" "$_rp_tok"
    else
        PATH="$_rp_dir/bin:$PATH" FAKE_NVRAM_FILE="$_rp_dir/nvram.kv" \
            MERV_BASE="$_rp_dir/base" MERV_STATE_ROOT="$_rp_dir/state" \
            $RUN_SH "$_rp_dir/base/functions/hw_probe.sh"
    fi
}

. "$REPO_ROOT/settings/lib_json.sh"

# --------------------------------------------------------------------------- #
# 1. MAIN automatic profiles: RT-AX86U->RT-AX86S (odmpid), GT-BE98 overrides, #
#    unrelated settings preservation, catalog output, and baseline parity     #
# --------------------------------------------------------------------------- #
E1="$TMP_ROOT/e1_main_auto"
make_env "$E1"
json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$E1/base/settings/settings.json"
json_set_section2_value "VLAN" "Pool" "VLAN_01" "10" "$E1/base/settings/settings.json"
json_set_section_value "ClientMeta" "CLIENT_NAME_OVERRIDES" "AA:BB:CC:DD:EE:FF=KeepMe" "$E1/base/settings/settings.json"
cat > "$E1/nvram.kv" <<'EOF'
productid=RT-AX86U
odmpid=RT-AX86S
re_mode=0
wan_ifname=eth0
EOF
meta_before=$(file_mode_owner "$E1/base/settings/settings.json")
run_probe "$E1" || fail "MAIN automatic RT-AX86S probe failed"
S1="$E1/base/settings/settings.json"
json_validate_file "$S1" || fail "MAIN auto output invalid JSON"
[ "$(json_get_hw_value MODEL "" "$S1")" = "RT-AX86S" ] || fail "RT-AX86S MODEL mismatch"
[ "$(json_get_hw_value PRODUCTID "" "$S1")" = "RT-AX86S" ] || fail "RT-AX86S PRODUCTID not resolved to MODEL"
[ "$(json_get_hw_value MAX_ETH_PORTS "" "$S1")" = "4" ] || fail "RT-AX86S MAX_ETH_PORTS mismatch"
[ "$(json_get_hw_value WAN_IF "" "$S1")" = "eth0" ] || fail "RT-AX86S WAN_IF mismatch"
[ "$(json_get_section_array Hardware ETH_PORTS "$S1")" = "eth4 eth3 eth2 eth1" ] || fail "RT-AX86S ETH_PORTS mismatch"
[ "$(json_get_section_array Hardware LAN_PORT_LABELS "$S1")" = "LAN1 LAN2 LAN3 LAN4" ] || fail "RT-AX86S LAN_PORT_LABELS mismatch"
[ "$(json_get_section_array Hardware RADIO_INDEXES "$S1")" = "0 1 2" ] || fail "default RADIO_INDEXES mismatch"
[ "$(json_get_section_array Hardware RADIOS "$S1")" = "2.4 5g-1 5g-2" ] || fail "default RADIOS mismatch"
[ "$(json_get_hw_value GUEST_SLOTS "" "$S1")" = "3" ] || fail "default GUEST_SLOTS mismatch"
[ "$(json_get_hw_value MAX_SSIDS "" "$S1")" = "12" ] || fail "default MAX_SSIDS mismatch"
[ "$(json_get_section_value Nodes NODE1 "$S1")" = "192.168.50.21" ] || fail "unrelated Nodes.NODE1 modified"
[ "$(json_get_section2_value VLAN Pool VLAN_01 "$S1")" = "10" ] || fail "unrelated VLAN_01 modified"
[ "$(json_get_section_value ClientMeta CLIENT_NAME_OVERRIDES "$S1")" = "AA:BB:CC:DD:EE:FF=KeepMe" ] || fail "unrelated ClientMeta modified"
[ "$(file_mode_owner "$S1")" = "$meta_before" ] || fail "MAIN settings mode/ownership changed"
[ -s "$E1/public/settings/hardware_profiles.json" ] || fail "public hardware_profiles.json not generated"
json_validate_file "$E1/public/settings/hardware_profiles.json" || fail "public hardware_profiles.json invalid JSON"

if [ -n "$BASELINE_PROBE" ]; then
    E1B="$TMP_ROOT/e1_base"
    make_env "$E1B" "$BASELINE_PROBE"
    json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$E1B/base/settings/settings.json"
    json_set_section2_value "VLAN" "Pool" "VLAN_01" "10" "$E1B/base/settings/settings.json"
    json_set_section_value "ClientMeta" "CLIENT_NAME_OVERRIDES" "AA:BB:CC:DD:EE:FF=KeepMe" "$E1B/base/settings/settings.json"
    cp "$E1/nvram.kv" "$E1B/nvram.kv"
    run_probe "$E1B" || fail "baseline RT-AX86S probe failed"
    cmp -s "$E1B/base/settings/settings.json" "$S1" || fail "MAIN auto RT-AX86S differs from baseline bytes"
fi

# GT-BE98 with LAN_PORT_LABEL_OVERRIDES
cat > "$E1/nvram.kv" <<'EOF'
productid=GT-BE98
re_mode=0
wan_ifname=eth0
EOF
run_probe "$E1" || fail "GT-BE98 probe failed"
[ "$(json_get_hw_value MODEL "" "$S1")" = "GT-BE98" ] || fail "GT-BE98 MODEL mismatch"
[ "$(json_get_section_value Hardware LAN_PORT_LABEL_OVERRIDES "$S1")" = "1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6" ] || fail "GT-BE98 LAN_PORT_LABEL_OVERRIDES mismatch"
[ "$(json_get_section_array Hardware LAN_PORT_LABELS "$S1")" = "LAN1 LAN5 LAN6" ] || fail "GT-BE98 LAN_PORT_LABELS mismatch"
if [ -n "$BASELINE_PROBE" ]; then
    cp "$E1/nvram.kv" "$E1B/nvram.kv"
    run_probe "$E1B" || fail "baseline GT-BE98 probe failed"
    sed 's/"1=2.5G_LAN1-4_(shared)"/"1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"/g' "$E1B/base/settings/settings.json" > "$E1B/base/settings/settings.json.norm"
    cmp -s "$E1B/base/settings/settings.json.norm" "$S1" || fail "GT-BE98 differs from baseline bytes"
fi
pass "MAIN automatic detection, odmpid resolution, label overrides, catalog ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 2. MAIN manual Hardware_Override + NODE override propagation                #
# --------------------------------------------------------------------------- #
E2="$TMP_ROOT/e2_main_ovr"
make_env "$E2"
S2="$E2/base/settings/settings.json"
seed_overrides() {
    _so_f="$1"
    json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$_so_f"
    json_set_section2_value "Hardware_Override" "MAIN" "MAP_OVERRIDE" "1" "$_so_f"
    json_set_section2_value "Hardware_Override" "MAIN" "OVERRIDE_WAN" "eth5" "$_so_f"
    json_set_section2_value "Hardware_Override" "MAIN" "OVERRIDE_MAX_ETH_PORTS" "2" "$_so_f"
    json_set_section2_value "Hardware_Override" "MAIN" "OVERRIDE_LAN1" "eth2" "$_so_f"
    json_set_section2_value "Hardware_Override" "MAIN" "OVERRIDE_LAN2" "eth3" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE1" "MAP_OVERRIDE" "1" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE1" "OVERRIDE_MAX_ETH_PORTS" "4" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE2" "MAP_OVERRIDE" "0" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_MAX_ETH_PORTS" "7" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE3" "MAP_OVERRIDE" "1" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE3" "OVERRIDE_MAX_ETH_PORTS" "" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE4" "MAP_OVERRIDE" "1" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE4" "OVERRIDE_MAX_ETH_PORTS" "9" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE5" "MAP_OVERRIDE" "1" "$_so_f"
    json_set_section2_value "Hardware_Override" "NODE5" "OVERRIDE_MAX_ETH_PORTS" "6" "$_so_f"
    json_set_section_value "Hardware" "MAX_ETH_PORTS_NODE2" "3" "$_so_f"
    json_set_section_value "Hardware" "MAX_ETH_PORTS_NODE4" "2" "$_so_f"
}
seed_overrides "$S2"
cat > "$E2/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=0
wan_ifname=eth0
EOF
run_probe "$E2" || fail "MAIN override probe failed"
json_validate_file "$S2" || fail "MAIN override output invalid JSON"
[ "$(json_get_hw_value MODEL "" "$S2")" = "CUSTOM" ] || fail "override MODEL not CUSTOM"
[ "$(json_get_hw_value PRODUCTID "" "$S2")" = "CUSTOM" ] || fail "override PRODUCTID not CUSTOM"
[ "$(json_get_hw_value WAN_IF "" "$S2")" = "eth5" ] || fail "override WAN_IF not retained"
[ "$(json_get_hw_value MAX_ETH_PORTS "" "$S2")" = "2" ] || fail "override MAX_ETH_PORTS mismatch"
[ "$(json_get_section_array Hardware ETH_PORTS "$S2")" = "eth2 eth3" ] || fail "override ETH_PORTS mismatch"
[ "$(json_get_section_array Hardware LAN_PORT_LABELS "$S2")" = "LAN1 LAN2" ] || fail "override LAN_PORT_LABELS mismatch"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE1 "$S2")" = "4" ] || fail "NODE1 override not propagated"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE2 "$S2")" = "3" ] || fail "disabled NODE2 override modified"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE3 "$S2")" = "0" ] || fail "empty NODE3 override did not default to 0"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE4 "$S2")" = "2" ] || fail "invalid NODE4 override clobbered value"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE5 "$S2")" = "6" ] || fail "NODE5 override not propagated after invalid NODE4"
grep -Fq 'Override: MAX_ETH_PORTS_NODE1=4' "$E2/probe.log" || fail "missing NODE1 override info log"
grep -Fq 'Override: MAX_ETH_PORTS_NODE3=0' "$E2/probe.log" || fail "missing NODE3 override info log"
grep -Fq 'Override: MAX_ETH_PORTS_NODE5=6' "$E2/probe.log" || fail "missing NODE5 override info log"
grep -Fq "Override NODE4 MAX_ETH_PORTS '9' invalid (not 0-8), skipping" "$E2/probe.log" || fail "missing NODE4 invalid warning"
if [ -n "$BASELINE_PROBE" ]; then
    E2B="$TMP_ROOT/e2_base"
    make_env "$E2B" "$BASELINE_PROBE"
    seed_overrides "$E2B/base/settings/settings.json"
    cp "$E2/nvram.kv" "$E2B/nvram.kv"
    run_probe "$E2B" || fail "baseline MAIN override probe failed"
    cmp -s "$E2B/base/settings/settings.json" "$S2" || fail "MAIN override + NODE propagation differs from baseline bytes"
fi
pass "MAIN manual Hardware_Override and validated MAX_ETH_PORTS_NODEn propagation ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 3. NODE profile: re_mode=1 radios, NODE2 override, no NODEn propagation,    #
#    0600 mode preservation                                                   #
# --------------------------------------------------------------------------- #
E3="$TMP_ROOT/e3_node"
make_env "$E3"
S3="$E3/base/settings/settings.json"
seed_node_env() {
    _sn_f="$1"
    json_set_section_value "General" "IS_NODE" "1" "$_sn_f"
    json_set_section_value "General" "NODE_ID" "2" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE1" "MAP_OVERRIDE" "1" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE1" "OVERRIDE_MAX_ETH_PORTS" "7" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "MAP_OVERRIDE" "1" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_WAN" "eth0" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_MAX_ETH_PORTS" "3" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_LAN1" "eth1" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_LAN2" "eth2" "$_sn_f"
    json_set_section2_value "Hardware_Override" "NODE2" "OVERRIDE_LAN3" "eth3" "$_sn_f"
    json_set_section_value "Hardware" "MAX_ETH_PORTS_NODE1" "1" "$_sn_f"
    chmod 600 "$_sn_f"
}
seed_node_env "$S3"
cat > "$E3/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=1
wl0_ifname=eth4
wl1_ifname=eth5
wl0.1_ssid=Guest24
wl1.1_ssid=Guest5
wl1.2_ssid=IoT5
EOF
node_meta_before=$(file_mode_owner "$S3")
run_probe "$E3" || fail "NODE profile probe failed"
[ "$(json_get_hw_value MODEL "" "$S3")" = "CUSTOM" ] || fail "NODE override MODEL mismatch"
[ "$(json_get_section_array Hardware RADIO_INDEXES "$S3")" = "0 1" ] || fail "NODE re_mode=1 RADIO_INDEXES mismatch"
[ "$(json_get_section_array Hardware RADIOS "$S3")" = "2.4 5g-1" ] || fail "NODE re_mode=1 RADIOS mismatch"
[ "$(json_get_hw_value GUEST_SLOTS "" "$S3")" = "2" ] || fail "NODE GUEST_SLOTS mismatch"
[ "$(json_get_hw_value MAX_SSIDS "" "$S3")" = "8" ] || fail "NODE MAX_SSIDS mismatch"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE1 "$S3")" = "1" ] || fail "NODE wrongly propagated MAX_ETH_PORTS_NODE1"
[ "$(file_mode_owner "$S3")" = "$node_meta_before" ] || fail "NODE 0600 mode/ownership not preserved"
if [ -n "$BASELINE_PROBE" ]; then
    E3B="$TMP_ROOT/e3_base"
    make_env "$E3B" "$BASELINE_PROBE"
    seed_node_env "$E3B/base/settings/settings.json"
    cp "$E3/nvram.kv" "$E3B/nvram.kv"
    run_probe "$E3B" || fail "baseline NODE probe failed"
    cmp -s "$E3B/base/settings/settings.json" "$S3" || fail "NODE profile differs from baseline bytes"
fi
pass "NODE profile, re_mode=1 radio detection, MAIN-only override guard, and 0600 preservation"

# --------------------------------------------------------------------------- #
# 4. Changed vs unchanged hardware & reconciliation intent behavior           #
# --------------------------------------------------------------------------- #
E4="$TMP_ROOT/e4_reconcile"
make_env "$E4"
S4="$E4/base/settings/settings.json"
json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$S4"
cat > "$E4/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=0
wan_ifname=eth0
EOF

# Changed hardware with APMO token -> publishes reconcile gen 1 & action_ack_ok
run_probe "$E4" "vrt_change1" || fail "APMO changed hw_probe failed"
grep -q '^generation=1$' "$E4/state/settings_reconcile.state" || fail "changed APMO probe did not publish reconcile generation 1"
grep -q '"status":"ok"' "$E4/tmp/action_ack/vrt_change1.json" || fail "changed APMO probe did not emit action_ack_ok"

# Unchanged hardware with APMO token -> identical bytes, same inode (0 rewrites), no new gen
cp "$S4" "$E4/unchanged.before"
meta_unchanged_before=$(file_meta "$S4")
run_probe "$E4" "vrt_unchanged" || fail "APMO unchanged hw_probe failed"
cmp -s "$E4/unchanged.before" "$S4" || fail "unchanged hw_probe altered bytes"
[ "$(file_meta "$S4")" = "$meta_unchanged_before" ] || fail "unchanged hw_probe rewrote file unnecessarily"
grep -q '^generation=1$' "$E4/state/settings_reconcile.state" || fail "unchanged hw_probe bumped reconcile generation"
grep -q '"status":"ok"' "$E4/tmp/action_ack/vrt_unchanged.json" || fail "unchanged APMO probe did not emit action_ack_ok"

# Tokenless probe with hardware change -> never creates a reconcile marker
E4T="$TMP_ROOT/e4_tokenless"
make_env "$E4T"
json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$E4T/base/settings/settings.json"
cp "$E4/nvram.kv" "$E4T/nvram.kv"
run_probe "$E4T" || fail "tokenless probe failed"
[ ! -e "$E4T/state/settings_reconcile.state" ] || fail "tokenless probe published reconcile marker"
pass "changed/unchanged no-op write avoidance and APMO vs tokenless reconciliation"

# --------------------------------------------------------------------------- #
# 5. Legacy flat property resolution and missing-file initialization          #
# --------------------------------------------------------------------------- #
E5="$TMP_ROOT/e5_legacy"
make_env "$E5"
S5="$E5/base/settings/settings.json"
cat > "$S5" <<'JSON'
{
  "MODEL": "OLD_MODEL",
  "WAN_IF": "eth9",
  "UNRELATED_FLAT": "keep_me"
}
JSON
cat > "$E5/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=0
wan_ifname=eth0
EOF
run_probe "$E5" || fail "legacy flat hw_probe failed"
json_validate_file "$S5" || fail "legacy flat output invalid JSON"
[ "$(json_get_flag MODEL "" "$S5")" = "RT-AX95Q" ] || fail "legacy flat MODEL not updated"
[ "$(json_get_flag PRODUCTID "" "$S5")" = "RT-AX95Q" ] || fail "legacy flat PRODUCTID not inserted"
[ "$(json_get_flag WAN_IF "" "$S5")" = "eth0" ] || fail "legacy flat WAN_IF not updated"
[ "$(json_get_flag UNRELATED_FLAT "" "$S5")" = "keep_me" ] || fail "legacy flat unrelated key lost"
[ "$(json_get_array ETH_PORTS "$S5")" = "eth1 eth2 eth3" ] || fail "legacy flat ETH_PORTS array mismatch"
grep -Fq 'Failed to write LAN_PORT_LABEL_OVERRIDES' "$E5/probe.log" || fail "legacy flat missing LAN_PORT_LABEL_OVERRIDES warning"
if [ -n "$BASELINE_PROBE" ]; then
    E5B="$TMP_ROOT/e5_base"
    make_env "$E5B" "$BASELINE_PROBE"
    cat > "$E5B/base/settings/settings.json" <<'JSON'
{
  "MODEL": "OLD_MODEL",
  "WAN_IF": "eth9",
  "UNRELATED_FLAT": "keep_me"
}
JSON
    cp "$E5/nvram.kv" "$E5B/nvram.kv"
    run_probe "$E5B" || fail "baseline legacy flat probe failed"
    cmp -s "$E5B/base/settings/settings.json" "$S5" || fail "legacy flat layout differs from baseline bytes"
fi

# Missing settings.json initialization via ensure_json_store
E5M="$TMP_ROOT/e5_missing"
make_env "$E5M"
rm -f "$E5M/base/settings/settings.json"
cp "$E5/nvram.kv" "$E5M/nvram.kv"
run_probe "$E5M" || fail "missing-file hw_probe failed"
json_validate_file "$E5M/base/settings/settings.json" || fail "initialized store invalid JSON"
[ "$(json_get_flag MODEL "" "$E5M/base/settings/settings.json")" = "RT-AX95Q" ] || fail "initialized store MODEL mismatch"
if [ -n "$BASELINE_PROBE" ]; then
    E5MB="$TMP_ROOT/e5_missing_base"
    make_env "$E5MB" "$BASELINE_PROBE"
    rm -f "$E5MB/base/settings/settings.json"
    cp "$E5/nvram.kv" "$E5MB/nvram.kv"
    run_probe "$E5MB" || fail "baseline missing-file probe failed"
    cmp -s "$E5MB/base/settings/settings.json" "$E5M/base/settings/settings.json" || fail "missing-file init differs from baseline bytes"
fi
pass "legacy flat property resolution and missing-store initialization ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 5b. R1 regressions: formatting-independent Hardware detection (Finding B)   #
#     and quoted braces in earlier NODE override sections (Finding C)         #
# --------------------------------------------------------------------------- #
# Finding B-1: Exact multiline Hardware object (brace on next line)
E5F1="$TMP_ROOT/e5_hw_multiline"
make_env "$E5F1"
cat > "$E5F1/base/settings/settings.json" <<'JSON'
{
  "Hardware":
  {
    "MODEL": "OLD",
    "LAN_PORT_LABEL_OVERRIDES": "old"
  }
}
JSON
cat > "$E5F1/nvram.kv" <<'EOF'
productid=GT-BE98
re_mode=0
wan_ifname=eth0
EOF
run_probe "$E5F1" || fail "multiline Hardware object probe failed"
json_validate_file "$E5F1/base/settings/settings.json" || fail "multiline Hardware output invalid JSON"
[ "$(json_get_flag MODEL "" "$E5F1/base/settings/settings.json")" = "GT-BE98" ] || fail "multiline Hardware MODEL mismatch"
[ "$(json_get_flag LAN_PORT_LABEL_OVERRIDES "" "$E5F1/base/settings/settings.json")" = "1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6" ] || fail "multiline Hardware LAN_PORT_LABEL_OVERRIDES skipped"
if grep -Fq 'Failed to write LAN_PORT_LABEL_OVERRIDES' "$E5F1/probe.log"; then
    fail "multiline Hardware erroneously warned LAN_PORT_LABEL_OVERRIDES failure"
fi
if [ -n "$BASELINE_PROBE" ]; then
    E5F1B="$TMP_ROOT/e5_hw_multiline_base"
    make_env "$E5F1B" "$BASELINE_PROBE"
    cat > "$E5F1B/base/settings/settings.json" <<'JSON'
{
  "Hardware":
  {
    "MODEL": "OLD",
    "LAN_PORT_LABEL_OVERRIDES": "old"
  }
}
JSON
    cp "$E5F1/nvram.kv" "$E5F1B/nvram.kv"
    run_probe "$E5F1B" || fail "baseline multiline Hardware probe failed"
    sed 's/"1=2.5G_LAN1-4_(shared)"/"1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"/g' "$E5F1B/base/settings/settings.json" > "$E5F1B/base/settings/settings.json.norm"
    cmp -s "$E5F1B/base/settings/settings.json.norm" "$E5F1/base/settings/settings.json" || fail "multiline Hardware differs from baseline bytes"
fi

# Finding B-2: Compact single-line Hardware object & whitespace/tab before colon
E5F2="$TMP_ROOT/e5_hw_compact"
make_env "$E5F2"
printf '{"Hardware":{"MODEL":"OLD","LAN_PORT_LABEL_OVERRIDES":"old"}}\n' > "$E5F2/base/settings/settings.json"
cp "$E5F1/nvram.kv" "$E5F2/nvram.kv"
run_probe "$E5F2" || fail "compact Hardware object probe failed"
grep -Fq '"LAN_PORT_LABEL_OVERRIDES": "1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"' "$E5F2/base/settings/settings.json" || \
    grep -Fq '"LAN_PORT_LABEL_OVERRIDES":"1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"' "$E5F2/base/settings/settings.json" || \
    fail "compact Hardware LAN_PORT_LABEL_OVERRIDES not updated"
if [ -n "$BASELINE_PROBE" ]; then
    E5F2B="$TMP_ROOT/e5_hw_compact_base"
    make_env "$E5F2B" "$BASELINE_PROBE"
    printf '{"Hardware":{"MODEL":"OLD","LAN_PORT_LABEL_OVERRIDES":"old"}}\n' > "$E5F2B/base/settings/settings.json"
    cp "$E5F1/nvram.kv" "$E5F2B/nvram.kv"
    run_probe "$E5F2B" || fail "baseline compact Hardware probe failed"
    sed 's/"1=2.5G_LAN1-4_(shared)"/"1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"/g' "$E5F2B/base/settings/settings.json" > "$E5F2B/base/settings/settings.json.norm"
    cmp -s "$E5F2B/base/settings/settings.json.norm" "$E5F2/base/settings/settings.json" || fail "compact Hardware differs from baseline bytes"
fi

# Finding B-3: Valid JSON with Hardware present as non-object -> legacy flat fallback
E5F3="$TMP_ROOT/e5_hw_nonobj"
make_env "$E5F3"
printf '{\n  "Hardware": "legacy_string",\n  "MODEL": "OLD"\n}\n' > "$E5F3/base/settings/settings.json"
cp "$E5F1/nvram.kv" "$E5F3/nvram.kv"
run_probe "$E5F3" || fail "non-object Hardware legacy fallback failed"
[ "$(json_get_flag MODEL "" "$E5F3/base/settings/settings.json")" = "GT-BE98" ] || fail "non-object Hardware MODEL mismatch"
grep -Fq 'Failed to write LAN_PORT_LABEL_OVERRIDES' "$E5F3/probe.log" || fail "non-object Hardware missing warning"
if [ -n "$BASELINE_PROBE" ]; then
    E5F3B="$TMP_ROOT/e5_hw_nonobj_base"
    make_env "$E5F3B" "$BASELINE_PROBE"
    printf '{\n  "Hardware": "legacy_string",\n  "MODEL": "OLD"\n}\n' > "$E5F3B/base/settings/settings.json"
    cp "$E5F1/nvram.kv" "$E5F3B/nvram.kv"
    run_probe "$E5F3B" || fail "baseline non-object Hardware probe failed"
    cmp -s "$E5F3B/base/settings/settings.json" "$E5F3/base/settings/settings.json" || fail "non-object Hardware differs from baseline bytes"
fi

# Finding B-4: Hardware object exists but structured key has incompatible type -> MUST fail closed
E5F4="$TMP_ROOT/e5_hw_type_conflict"
make_env "$E5F4"
cat > "$E5F4/base/settings/settings.json" <<'JSON'
{
  "Hardware":
  {
    "MODEL": "OLD",
    "LAN_PORT_LABEL_OVERRIDES": []
  }
}
JSON
cp "$E5F4/base/settings/settings.json" "$E5F4/before.json"
cp "$E5F1/nvram.kv" "$E5F4/nvram.kv"
_rc=0
run_probe "$E5F4" "vrt_type_conflict" || _rc=$?
[ "$_rc" -ne 0 ] || fail "structured Hardware type conflict fell back instead of failing closed"
cmp -s "$E5F4/before.json" "$E5F4/base/settings/settings.json" || fail "structured Hardware type conflict modified file"
grep -q '"status":"error"' "$E5F4/tmp/action_ack/vrt_type_conflict.json" || fail "type conflict missing action_ack_error"

# Finding C: Exact fixture with quoted brace inside earlier NODE1 override section
E5C="$TMP_ROOT/e5_quoted_brace"
make_env "$E5C"
cat > "$E5C/base/settings/settings.json" <<'JSON'
{
  "Hardware": {
    "MAX_ETH_PORTS_NODE2": "2"
  },
  "Hardware_Override": {
    "NODE1": {
      "MAP_OVERRIDE": "0",
      "note": "{"
    },
    "NODE2": {
      "MAP_OVERRIDE": "1",
      "OVERRIDE_MAX_ETH_PORTS": "4"
    }
  }
}
JSON
cat > "$E5C/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=0
wan_ifname=eth0
EOF
run_probe "$E5C" || fail "quoted-brace NODE override fixture failed"
[ "$(json_get_section_value Hardware MAX_ETH_PORTS_NODE2 "$E5C/base/settings/settings.json")" = "4" ] || \
    fail "NODE2 override lost after quoted brace in NODE1"
grep -Fq 'Override: MAX_ETH_PORTS_NODE2=4' "$E5C/probe.log" || fail "missing NODE2 override log after quoted brace"
if [ -n "$BASELINE_PROBE" ]; then
    E5CB="$TMP_ROOT/e5_quoted_brace_base"
    make_env "$E5CB" "$BASELINE_PROBE"
    cat > "$E5CB/base/settings/settings.json" <<'JSON'
{
  "Hardware": {
    "MAX_ETH_PORTS_NODE2": "2"
  },
  "Hardware_Override": {
    "NODE1": {
      "MAP_OVERRIDE": "0",
      "note": "{"
    },
    "NODE2": {
      "MAP_OVERRIDE": "1",
      "OVERRIDE_MAX_ETH_PORTS": "4"
    }
  }
}
JSON
    cp "$E5C/nvram.kv" "$E5CB/nvram.kv"
    run_probe "$E5CB" || fail "baseline quoted-brace probe failed"
    cmp -s "$E5CB/base/settings/settings.json" "$E5C/base/settings/settings.json" || fail "quoted-brace fixture differs from baseline bytes"
fi
pass "R1 regressions: multiline/compact Hardware detection, fail-closed type conflict, and quoted-brace NODE override ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 6. Invalid JSON input & injected batch failure contract                     #
# --------------------------------------------------------------------------- #
E6="$TMP_ROOT/e6_corrupt"
make_env "$E6"
S6="$E6/base/settings/settings.json"
printf '{ "Hardware": { "MODEL": broken }\n' > "$S6"
cp "$S6" "$E6/corrupt.before"
cat > "$E6/nvram.kv" <<'EOF'
productid=RT-AX95Q
re_mode=0
wan_ifname=eth0
EOF
_rc=0
run_probe "$E6" "vrt_corrupt" || _rc=$?
[ "$_rc" -ne 0 ] || fail "corrupt settings.json unexpectedly succeeded"
cmp -s "$E6/corrupt.before" "$S6" || fail "corrupt settings.json was modified"
grep -q '"status":"error"' "$E6/tmp/action_ack/vrt_corrupt.json" || fail "corrupt failure missing action_ack_error"
grep -q 'HW_PROBE_FAILED' "$E6/tmp/action_ack/vrt_corrupt.json" || fail "corrupt failure missing HW_PROBE_FAILED code"
if grep -Fq 'Hardware profile refreshed:' "$E6/probe.log"; then
    fail "corrupt failure logged misleading refresh success"
fi
[ ! -e "$E6/state/settings_reconcile.state" ] || fail "corrupt failure published reconcile state"
if ls -d "$E6/tmp/.hw_probe_batch."* >/dev/null 2>&1; then
    fail "corrupt failure leaked batch workspace"
fi

# Injected json_apply_batch failure (native-compatible wrapper: no `command`)
E6F="$TMP_ROOT/e6_inject"
make_env "$E6F"
S6F="$E6F/base/settings/settings.json"
seed_overrides "$S6F"
cp "$S6F" "$E6F/valid.before"
meta_inj_before=$(file_meta "$S6F")
cp "$E6/nvram.kv" "$E6F/nvram.kv"
cat >> "$E6F/base/settings/lib_json.sh" <<'EOF_INJ'
json_apply_batch() { return 3; }
EOF_INJ
_rc=0
run_probe "$E6F" "vrt_injected" || _rc=$?
[ "$_rc" -ne 0 ] || fail "injected batch failure unexpectedly exited 0"
cmp -s "$E6F/valid.before" "$S6F" || fail "injected batch failure modified settings.json"
[ "$(file_meta "$S6F")" = "$meta_inj_before" ] || fail "injected batch failure changed inode/meta"
grep -q '"status":"error"' "$E6F/tmp/action_ack/vrt_injected.json" || fail "injected failure missing action_ack_error"
if grep -Fq 'Override: MAX_ETH_PORTS_NODE' "$E6F/probe.log"; then
    fail "injected batch failure logged misleading override propagation success"
fi
if grep -Fq 'Hardware profile refreshed:' "$E6F/probe.log"; then
    fail "injected batch failure logged misleading refresh success"
fi
[ ! -e "$E6F/state/settings_reconcile.state" ] || fail "injected batch failure published reconcile state"
if ls -d "$E6F/tmp/.hw_probe_batch."* >/dev/null 2>&1; then
    fail "injected batch failure leaked batch workspace"
fi

# Deterministic batch-file redirection failures via directory collision (no `command`)
REAL_MKDIR=""
for _d in /bin /usr/bin; do
    if [ -x "$_d/mkdir" ]; then REAL_MKDIR="$_d/mkdir"; break; fi
done
[ -n "$REAL_MKDIR" ] || fail "cannot locate mkdir binary"

# 6a. Primary _hp_batch redirection failure (structured store)
# Define mkdir as a shell function (overrides BusyBox standalone applets too; no `command`)
E6R1="$TMP_ROOT/e6_redir_primary"
make_env "$E6R1"
S6R1="$E6R1/base/settings/settings.json"
cp "$S6R1" "$E6R1/valid.before"
cp "$E6/nvram.kv" "$E6R1/nvram.kv"
cat >> "$E6R1/base/settings/lib_json.sh" <<EOF_MK1
mkdir() {
    "$REAL_MKDIR" "\$@" || return \$?
    case "\${1:-}" in
        */.hw_probe_batch.*) "$REAL_MKDIR" "\$1/batch" || return \$? ;;
    esac
}
EOF_MK1
_rc=0
run_probe "$E6R1" "vrt_redir_primary" 2>/dev/null || _rc=$?
[ "$_rc" -eq 1 ] || fail "primary batch redirection failure exited $_rc (expected 1)"
cmp -s "$E6R1/valid.before" "$S6R1" || fail "primary batch redirection failure modified settings.json"
grep -Fq 'Unable to initialize hardware profile batch file' "$E6R1/probe.log" || \
    fail "primary batch redirection error handler did not execute"
grep -q '"status":"error"' "$E6R1/tmp/action_ack/vrt_redir_primary.json" || \
    fail "primary batch redirection missing action_ack_error"
grep -q 'HW_PROBE_FAILED' "$E6R1/tmp/action_ack/vrt_redir_primary.json" || \
    fail "primary batch redirection missing HW_PROBE_FAILED"
if ls -d "$E6R1/tmp/.hw_probe_batch."* >/dev/null 2>&1; then
    fail "primary batch redirection failure leaked batch workspace"
fi

# 6b. Legacy _hp_batch_flat redirection failure (flat store without Hardware section)
E6R2="$TMP_ROOT/e6_redir_flat"
make_env "$E6R2"
S6R2="$E6R2/base/settings/settings.json"
printf '{\n  "MODEL": "OLD_FLAT"\n}\n' > "$S6R2"
cp "$S6R2" "$E6R2/valid.before"
cp "$E6/nvram.kv" "$E6R2/nvram.kv"
cat >> "$E6R2/base/settings/lib_json.sh" <<EOF_MK2
mkdir() {
    "$REAL_MKDIR" "\$@" || return \$?
    case "\${1:-}" in
        */.hw_probe_batch.*) "$REAL_MKDIR" "\$1/batch_flat" || return \$? ;;
    esac
}
EOF_MK2
_rc=0
run_probe "$E6R2" "vrt_redir_flat" 2>/dev/null || _rc=$?
[ "$_rc" -eq 1 ] || fail "flat batch redirection failure exited $_rc (expected 1)"
cmp -s "$E6R2/valid.before" "$S6R2" || fail "flat batch redirection failure modified settings.json"
grep -Fq 'Unable to initialize legacy hardware profile batch file' "$E6R2/probe.log" || \
    fail "flat batch redirection error handler did not execute"
grep -q '"status":"error"' "$E6R2/tmp/action_ack/vrt_redir_flat.json" || \
    fail "flat batch redirection missing action_ack_error"
grep -q 'HW_PROBE_FAILED' "$E6R2/tmp/action_ack/vrt_redir_flat.json" || \
    fail "flat batch redirection missing HW_PROBE_FAILED"
if ls -d "$E6R2/tmp/.hw_probe_batch."* >/dev/null 2>&1; then
    fail "flat batch redirection failure leaked batch workspace"
fi
pass "corrupt JSON, injected batch failure, and batch redirection failures fail closed with clean rollback, ack, and cleanup"

# --------------------------------------------------------------------------- #
# 7. Call-count verification: 1 parser call, 0 individual setters             #
# --------------------------------------------------------------------------- #
E7="$TMP_ROOT/e7_counts"
make_env "$E7"
S7="$E7/base/settings/settings.json"
seed_overrides "$S7"
cp "$E2/nvram.kv" "$E7/nvram.kv"
# Instrument lib_json.sh via sed rename + wrapper (no `command` builtin)
sed '
  s/^_json_store_parse()/_orig_json_store_parse()/
  s/^json_set_flag()/_orig_json_set_flag()/
  s/^json_set_section_value()/_orig_json_set_section_value()/
  s/^json_set_array()/_orig_json_set_array()/
  s/^json_apply_batch()/_orig_json_apply_batch()/
' "$E7/base/settings/lib_json.sh" > "$E7/base/settings/lib_json.sh.inst"
cat >> "$E7/base/settings/lib_json.sh.inst" <<EOF_CNT
_json_store_parse() { printf 'parse\n' >> "$E7/counts.log"; _orig_json_store_parse "\$@"; }
json_set_flag() { printf 'set_flag\n' >> "$E7/counts.log"; _orig_json_set_flag "\$@"; }
json_set_section_value() { printf 'set_sec\n' >> "$E7/counts.log"; _orig_json_set_section_value "\$@"; }
json_set_array() { printf 'set_arr\n' >> "$E7/counts.log"; _orig_json_set_array "\$@"; }
json_apply_batch() { printf 'batch\n' >> "$E7/counts.log"; _orig_json_apply_batch "\$@"; }
EOF_CNT
mv "$E7/base/settings/lib_json.sh.inst" "$E7/base/settings/lib_json.sh"

run_probe "$E7" || fail "instrumented hw_probe failed"
parse_n=$(grep -c '^parse$' "$E7/counts.log" || true)
batch_n=$(grep -c '^batch$' "$E7/counts.log" || true)
indiv_n=$(grep -cE '^set_(flag|sec|arr)$' "$E7/counts.log" || true)
[ "$parse_n" -eq 1 ] || fail "expected 1 _json_store_parse call, got $parse_n"
[ "$batch_n" -eq 1 ] || fail "expected 1 json_apply_batch call, got $batch_n"
[ "$indiv_n" -eq 0 ] || fail "expected 0 individual setter calls, got $indiv_n"
pass "call counts verified: 1 full-document parse, 1 batch, 0 individual setters"

if [ -n "$BASELINE_PROBE" ]; then
    printf 'HW_PROBE_BATCH_INTEGRATION_OK (%s)\n' "$PARITY_TAG"
else
    printf 'HW_PROBE_BATCH_INTEGRATION_OK (differential baseline skipped: commit %s unavailable)\n' "$BASELINE_COMMIT"
fi

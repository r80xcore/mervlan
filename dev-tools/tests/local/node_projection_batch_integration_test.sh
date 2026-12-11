#!/bin/sh
# GROUP=NODES SETTINGS
# Focused M1c-B NODE Settings Projection batch-integration tests.
# Exercises mnj_prepare_node_settings() in settings/lib_node_jobs.sh under Dash
# and host BusyBox ash without relying on host-only utilities (no command,
# mktemp, stat, id, or sha256sum dependencies).

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)

TMP_ROOT=""
_t_try=0
while :; do
    _cand="${TMPDIR:-/tmp}/mervlan-node-proj-m1c.$$.$_t_try"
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

file_mode_owner() {
    _fmo_line=$(LC_ALL=C ls -lnd "$1") || return 1
    IFS=' ' read -r _fmo_mode _fmo_nlink _fmo_uid _fmo_gid _fmo_rest <<EOF_FMO
$_fmo_line
EOF_FMO
    printf '%s:%s:%s\n' "$_fmo_mode" "$_fmo_uid" "$_fmo_gid"
}

assert_no_mpns_leaks() {
    if find "$1" -name '.mpns.*' -o -name '*.tmp.*' | grep -q .; then
        fail "temporary workspace leaked under $1"
    fi
}

# Set up isolated MERV_BASE for production and (when git HEAD is available) baseline
PROD_BASE="$TMP_ROOT/prod_base"
mkdir -p "$PROD_BASE/settings" "$TMP_ROOT/tmp"
cp "$REPO_ROOT/settings/"*.sh "$PROD_BASE/settings/"

BASELINE_COMMIT="8abb4352792fe18f426b32174754154e68d4aae9"
BASE_LIB=""
PARITY_TAG="differential baseline unavailable"
if git -C "$REPO_ROOT" rev-parse --verify "${BASELINE_COMMIT}:settings/lib_node_jobs.sh" >/dev/null 2>&1; then
    BASE_BASE="$TMP_ROOT/base_base"
    mkdir -p "$BASE_BASE/settings"
    cp "$REPO_ROOT/settings/"*.sh "$BASE_BASE/settings/"
    git -C "$REPO_ROOT" show "${BASELINE_COMMIT}:settings/lib_node_jobs.sh" > "$BASE_BASE/settings/lib_node_jobs.sh"
    BASE_LIB="$BASE_BASE/settings/lib_node_jobs.sh"
    PARITY_TAG="baseline parity vs ${BASELINE_COMMIT}"
else
    printf 'NOTE: historical baseline commit %s unavailable; differential byte parity skipped\n' "$BASELINE_COMMIT"
fi

run_prod() {
    # run_prod <main> <node_id> <out> [hw_src]
    MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" \
    $RUN_SH -c '
        unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
        VAR_SETTINGS_LOADED=1
        merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
        . "$MERV_BASE/settings/lib_identity.sh"
        . "$MERV_BASE/settings/lib_mervqt.sh"
        . "$MERV_BASE/settings/lib_json.sh"
        . "$MERV_BASE/settings/lib_node_jobs.sh"
        mnj_prepare_node_settings "$1" "$2" "$3" "${4:-}"
    ' _ "$1" "$2" "$3" "${4:-}"
}

run_base() {
    # run_base <main> <node_id> <out> [hw_src]
    MERV_BASE="$BASE_BASE" TMPDIR="$TMP_ROOT/tmp" \
    $RUN_SH -c '
        unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
        VAR_SETTINGS_LOADED=1
        merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
        . "$MERV_BASE/settings/lib_identity.sh"
        . "$MERV_BASE/settings/lib_mervqt.sh"
        . "$MERV_BASE/settings/lib_json.sh"
        . "$MERV_BASE/settings/lib_node_jobs.sh"
        mnj_prepare_node_settings "$1" "$2" "$3" "${4:-}"
    ' _ "$1" "$2" "$3" "${4:-}"
}

assert_parity() {
    # assert_parity <label> <main> <node_id> <prod_out> [hw_src]
    _ap_lbl="$1"; _ap_main="$2"; _ap_node="$3"; _ap_pout="$4"; _ap_hw="${5:-}"
    [ -n "$BASE_LIB" ] || return 0
    _ap_bout="$TMP_ROOT/base_out_$$_${_ap_node}.json"
    rm -f "$_ap_bout"
    run_base "$_ap_main" "$_ap_node" "$_ap_bout" "$_ap_hw" || fail "$_ap_lbl: baseline failed"
    cmp -s "$_ap_bout" "$_ap_pout" || fail "$_ap_lbl: output bytes differ from baseline"
    [ "$(file_mode_owner "$_ap_bout")" = "$(file_mode_owner "$_ap_pout")" ] || \
        fail "$_ap_lbl: output mode/ownership differs from baseline"
    rm -f "$_ap_bout"
}

# Source lib_json + lib_node_jobs in parent for read/contract assertions
VAR_SETTINGS_LOADED=1
merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
MERV_BASE="$PROD_BASE"
TMPDIR="$TMP_ROOT/tmp"
. "$PROD_BASE/settings/lib_identity.sh"
. "$PROD_BASE/settings/lib_mervqt.sh"
. "$PROD_BASE/settings/lib_json.sh"
. "$PROD_BASE/settings/lib_node_jobs.sh"

# --------------------------------------------------------------------------- #
# 1. Structured full settings: multiple NODE IDs, HW preservation, trunks,    #
#    VLAN ordering/filtering, source immutability, mode & transfer contract   #
# --------------------------------------------------------------------------- #
S1_DIR="$TMP_ROOT/c1_structured"
mkdir -p "$S1_DIR"
cp "$REPO_ROOT/settings/settings.json" "$S1_DIR/main.json"
chmod 644 "$S1_DIR/main.json"
json_set_section_value "Nodes" "NODE1" "192.168.50.21" "$S1_DIR/main.json"
json_set_section_value "Nodes" "NODE10" "192.168.50.30" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_01" "10" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_02" "none" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_03" "30" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_04" "10" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_05" "50" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Pool" "VLAN_09" "90" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Trunks" "TRUNK3" "1" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Trunks" "TAGGED_TRUNK3" "10,30,50" "$S1_DIR/main.json"
json_set_section2_value "VLAN" "Trunks" "UNTAGGED_TRUNK3" "10" "$S1_DIR/main.json"
json_set_section_value "Hardware" "MODEL" "GT-AX6000" "$S1_DIR/main.json"
json_set_section_value "Hardware" "MAX_SSIDS" "12" "$S1_DIR/main.json"
cp "$S1_DIR/main.json" "$S1_DIR/main.orig"
main_meta_before=$(file_mode_owner "$S1_DIR/main.json")

cat > "$S1_DIR/node_hw.json" <<'JSON'
{
  "Hardware": {
    "MODEL": "RT-AX95Q",
    "PRODUCTID": "RT-AX95Q",
    "MAX_SSIDS": "8",
    "MAX_ETH_PORTS": "3",
    "WAN_IF": "eth0"
  }
}
JSON

for nid in 1 2 10; do
    out="$S1_DIR/node_${nid}.json"
    run_prod "$S1_DIR/main.json" "$nid" "$out" "$S1_DIR/node_hw.json" || fail "structured NODE${nid} failed"
    json_validate_file "$out" || fail "structured NODE${nid} invalid JSON"
    [ "$(json_get_section_value General IS_NODE "$out")" = "1" ] || fail "NODE${nid} General.IS_NODE"
    [ "$(json_get_section_value General NODE_ID "$out")" = "$nid" ] || fail "NODE${nid} General.NODE_ID"
    [ "$(json_get_hw_value MODEL "" "$out")" = "RT-AX95Q" ] || fail "NODE${nid} Hardware.MODEL"
    [ "$(json_get_hw_value MAX_SSIDS "" "$out")" = "8" ] || fail "NODE${nid} Hardware.MAX_SSIDS"
    [ "$(json_get_flag TRUNK1 0 "$out")" = "1" ] || fail "NODE${nid} TRUNK1"
    [ "$(json_get_flag TRUNK3 0 "$out")" = "0" ] || fail "NODE${nid} TRUNK3 not reset"
    [ "$(json_get_flag UNTAGGED_TRUNK3 "" "$out")" = "none" ] || fail "NODE${nid} UNTAGGED_TRUNK3 not reset"
    # MAX_SSIDS=8 stops before VLAN_09=90, preserves order & duplicate VLAN 10
    [ "$(json_get_flag TAGGED_TRUNK1 "" "$out")" = "10,30,10,50" ] || fail "NODE${nid} TAGGED_TRUNK1 mismatch"
    mnj_settings_file_contract "$out" || fail "NODE${nid} transfer contract failed"
    prod_size="$MNJ_SETTINGS_SIZE"; prod_digest="$MNJ_SETTINGS_DIGEST"
    assert_parity "structured NODE${nid}" "$S1_DIR/main.json" "$nid" "$out" "$S1_DIR/node_hw.json"
    if [ -n "$BASE_LIB" ]; then
        run_base "$S1_DIR/main.json" "$nid" "$S1_DIR/base_${nid}.json" "$S1_DIR/node_hw.json" || fail "base contract run"
        mnj_settings_file_contract "$S1_DIR/base_${nid}.json" || fail "base contract check"
        [ "$prod_size" = "$MNJ_SETTINGS_SIZE" ] && [ "$prod_digest" = "$MNJ_SETTINGS_DIGEST" ] || \
            fail "NODE${nid} transfer contract differs from baseline"
    fi
done
cmp -s "$S1_DIR/main.orig" "$S1_DIR/main.json" || fail "MAIN source bytes modified"
[ "$(file_mode_owner "$S1_DIR/main.json")" = "$main_meta_before" ] || fail "MAIN source metadata modified"
assert_no_mpns_leaks "$S1_DIR"
pass "structured projection, multiple NODE IDs, HW preservation, VLAN order/cap, transfer contract, and source immutability"

# --------------------------------------------------------------------------- #
# 2. No-trunk path and trunk-enabled-with-empty-VLANs path                    #
# --------------------------------------------------------------------------- #
S2_DIR="$TMP_ROOT/c2_notrunk"
mkdir -p "$S2_DIR"
cp "$S1_DIR/main.json" "$S2_DIR/no_trunk.json"
json_set_section2_value "VLAN" "Trunks" "TRUNK3" "0" "$S2_DIR/no_trunk.json"
run_prod "$S2_DIR/no_trunk.json" 3 "$S2_DIR/out_nt.json" "$S1_DIR/node_hw.json" || fail "no-trunk failed"
[ "$(json_get_flag TRUNK1 0 "$S2_DIR/out_nt.json")" = "0" ] || fail "no-trunk TRUNK1 should be 0"
[ "$(json_get_flag TAGGED_TRUNK1 "" "$S2_DIR/out_nt.json")" = "none" ] || fail "no-trunk TAGGED_TRUNK1 should be none"
assert_parity "no-trunk" "$S2_DIR/no_trunk.json" 3 "$S2_DIR/out_nt.json" "$S1_DIR/node_hw.json"

# Trunks enabled on MAIN (TRUNK8=1), but all VLAN_01..16 are none
cp "$REPO_ROOT/settings/settings.json" "$S2_DIR/empty_vlans.json"
json_set_section2_value "VLAN" "Trunks" "TRUNK8" "1" "$S2_DIR/empty_vlans.json"
run_prod "$S2_DIR/empty_vlans.json" 4 "$S2_DIR/out_ev.json" || fail "empty-vlans trunk path failed"
[ "$(json_get_flag TRUNK1 0 "$S2_DIR/out_ev.json")" = "0" ] || fail "empty-vlans should leave TRUNK1=0"
[ "$(json_get_flag TRUNK8 0 "$S2_DIR/out_ev.json")" = "0" ] || fail "empty-vlans should reset TRUNK8=0"
assert_parity "empty-vlans-trunk" "$S2_DIR/empty_vlans.json" 4 "$S2_DIR/out_ev.json"
pass "no-trunk and trunk-with-no-VLANs parity"

# --------------------------------------------------------------------------- #
# 3. SSID capacity fallback: Hardware.MAX_SSIDS -> Limits.MAX_SSID_CAP -> 16  #
# --------------------------------------------------------------------------- #
S3_DIR="$TMP_ROOT/c3_cap"
mkdir -p "$S3_DIR"
cat > "$S3_DIR/cap_limits.json" <<'JSON'
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none"
  },
  "Limits": {
    "MAX_SSID_CAP": "6"
  },
  "Hardware": {
    "MODEL": "MAIN",
    "MAX_SSIDS": "0"
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "11",
      "VLAN_06": "66",
      "VLAN_07": "77"
    },
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "none"
    }
  }
}
JSON
run_prod "$S3_DIR/cap_limits.json" 2 "$S3_DIR/out_lim.json" || fail "Limits fallback failed"
[ "$(json_get_flag TAGGED_TRUNK1 "" "$S3_DIR/out_lim.json")" = "11,66" ] || fail "Limits.MAX_SSID_CAP=6 fallback mismatch"
assert_parity "Limits.MAX_SSID_CAP fallback" "$S3_DIR/cap_limits.json" 2 "$S3_DIR/out_lim.json"

cat > "$S3_DIR/cap_default16.json" <<'JSON'
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none"
  },
  "Limits": {
    "MAX_SSID_CAP": "invalid"
  },
  "Hardware": {
    "MODEL": "MAIN",
    "MAX_SSIDS": ""
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "11",
      "VLAN_16": "160",
      "VLAN_17": "170"
    },
    "Trunks": {
      "TRUNK2": "1",
      "TAGGED_TRUNK1": "none"
    }
  }
}
JSON
run_prod "$S3_DIR/cap_default16.json" 2 "$S3_DIR/out_def16.json" || fail "default 16 fallback failed"
[ "$(json_get_flag TAGGED_TRUNK1 "" "$S3_DIR/out_def16.json")" = "11,160" ] || fail "default 16 fallback mismatch"
assert_parity "default 16 fallback" "$S3_DIR/cap_default16.json" 2 "$S3_DIR/out_def16.json"
pass "MAX_SSIDS -> MAX_SSID_CAP -> 16 fallback parity"

# --------------------------------------------------------------------------- #
# 4. Legacy flat settings & mixed identity layouts                            #
# --------------------------------------------------------------------------- #
S4_DIR="$TMP_ROOT/c4_legacy_mixed"
mkdir -p "$S4_DIR"

# Flat legacy with trunk enabled
cat > "$S4_DIR/flat_trunk.json" <<'JSON'
{
  "IS_NODE": "0",
  "NODE_ID": "none",
  "TRUNK1": "1",
  "VLAN_01": "10",
  "VLAN_02": "20",
  "CUSTOM": "keep"
}
JSON
run_prod "$S4_DIR/flat_trunk.json" 5 "$S4_DIR/out_flat_trunk.json" || fail "flat legacy trunk failed"
[ "$(json_get_flag IS_NODE 0 "$S4_DIR/out_flat_trunk.json")" = "1" ] || fail "flat IS_NODE"
[ "$(json_get_flag NODE_ID none "$S4_DIR/out_flat_trunk.json")" = "5" ] || fail "flat NODE_ID"
[ "$(json_get_flag TAGGED_TRUNK1 "" "$S4_DIR/out_flat_trunk.json")" = "10,20" ] || fail "flat TAGGED_TRUNK1"
[ "$(json_get_flag CUSTOM "" "$S4_DIR/out_flat_trunk.json")" = "keep" ] || fail "flat CUSTOM lost"
assert_parity "flat legacy trunk" "$S4_DIR/flat_trunk.json" 5 "$S4_DIR/out_flat_trunk.json"

# Flat legacy without trunks
cat > "$S4_DIR/flat_notrunk.json" <<'JSON'
{
  "IS_NODE": "0",
  "NODE_ID": "none",
  "TRUNK1": "0",
  "VLAN_01": "10"
}
JSON
run_prod "$S4_DIR/flat_notrunk.json" 6 "$S4_DIR/out_flat_nt.json" || fail "flat legacy no-trunk failed"
assert_parity "flat legacy no-trunk" "$S4_DIR/flat_notrunk.json" 6 "$S4_DIR/out_flat_nt.json"

# Mixed A: both top-level and General have IS_NODE/NODE_ID
cat > "$S4_DIR/mixed_both.json" <<'JSON'
{
  "IS_NODE": "0",
  "NODE_ID": "none",
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none"
  },
  "TRUNK1": "0"
}
JSON
run_prod "$S4_DIR/mixed_both.json" 7 "$S4_DIR/out_mixed_both.json" || fail "mixed both failed"
[ "$(json_get_section_value General IS_NODE "$S4_DIR/out_mixed_both.json")" = "1" ] || fail "mixed both General.IS_NODE"
[ "$(json_get_section_value General NODE_ID "$S4_DIR/out_mixed_both.json")" = "7" ] || fail "mixed both General.NODE_ID"
assert_parity "mixed both identity" "$S4_DIR/mixed_both.json" 7 "$S4_DIR/out_mixed_both.json"

# Mixed B: General exists without IS_NODE/NODE_ID, root also lacks them
cat > "$S4_DIR/mixed_missing.json" <<'JSON'
{
  "General": {
    "BOOT_ENABLED": "1"
  },
  "Hardware": {
    "MODEL": "MAIN"
  }
}
JSON
run_prod "$S4_DIR/mixed_missing.json" 8 "$S4_DIR/out_mixed_missing.json" || fail "mixed missing failed"
assert_parity "mixed missing identity" "$S4_DIR/mixed_missing.json" 8 "$S4_DIR/out_mixed_missing.json"

# Mixed C: General has IS_NODE only, root has NODE_ID only
cat > "$S4_DIR/mixed_split.json" <<'JSON'
{
  "NODE_ID": "none",
  "General": {
    "IS_NODE": "0"
  }
}
JSON
run_prod "$S4_DIR/mixed_split.json" 9 "$S4_DIR/out_mixed_split.json" || fail "mixed split failed"
assert_parity "mixed split identity" "$S4_DIR/mixed_split.json" 9 "$S4_DIR/out_mixed_split.json"
pass "legacy flat and mixed identity layout ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 4b. R1 regressions: Finding A mixed-layout TRUNK detection, repeated TRUNK  #
#     keys (equal & conflicting), and mixed root + structured VLAN properties #
# --------------------------------------------------------------------------- #
S4B_DIR="$TMP_ROOT/c4b_r1_regressions"
mkdir -p "$S4B_DIR"

# Finding A exact fixture: root TRUNK1="0" + nested VLAN.Trunks.TRUNK1="1"
cat > "$S4B_DIR/finding_a_mixed.json" <<'JSON'
{
  "TRUNK1": "0",
  "VLAN_01": "187",
  "VLAN": {
    "Trunks": {
      "TRUNK1": "1"
    }
  }
}
JSON
run_prod "$S4B_DIR/finding_a_mixed.json" 2 "$S4B_DIR/out_finding_a.json" || fail "Finding A fixture failed"
[ "$(json_get_section2_value VLAN Trunks TRUNK1 "$S4B_DIR/out_finding_a.json")" = "0" ] || \
    fail "Finding A wrongly enabled nested TRUNK1"
[ "$(json_get_section2_value VLAN Trunks TAGGED_TRUNK1 "$S4B_DIR/out_finding_a.json")" = "none" ] || \
    fail "Finding A wrongly populated TAGGED_TRUNK1"
assert_parity "Finding A mixed TRUNK1=0/1" "$S4B_DIR/finding_a_mixed.json" 2 "$S4B_DIR/out_finding_a.json"

# Repeated TRUNK1 with equal values ("1" and "1") -> json_get_flag emits "1\n1" != "1"
cat > "$S4B_DIR/trunk_dup_equal.json" <<'JSON'
{
  "TRUNK1": "1",
  "VLAN_01": "187",
  "VLAN": {
    "Trunks": {
      "TRUNK1": "1"
    }
  }
}
JSON
run_prod "$S4B_DIR/trunk_dup_equal.json" 2 "$S4B_DIR/out_dup_eq.json" || fail "repeated equal TRUNK1 fixture failed"
[ "$(json_get_section2_value VLAN Trunks TRUNK1 "$S4B_DIR/out_dup_eq.json")" = "0" ] || \
    fail "repeated equal TRUNK1 wrongly enabled nested TRUNK1"
assert_parity "repeated equal TRUNK1=1/1" "$S4B_DIR/trunk_dup_equal.json" 2 "$S4B_DIR/out_dup_eq.json"

# Repeated TRUNK1 with conflicting values ("1" at root, "0" nested)
cat > "$S4B_DIR/trunk_dup_conflict.json" <<'JSON'
{
  "TRUNK1": "1",
  "VLAN_01": "187",
  "VLAN": {
    "Trunks": {
      "TRUNK1": "0"
    }
  }
}
JSON
run_prod "$S4B_DIR/trunk_dup_conflict.json" 2 "$S4B_DIR/out_dup_conf.json" || fail "repeated conflicting TRUNK1 fixture failed"
[ "$(json_get_section2_value VLAN Trunks TRUNK1 "$S4B_DIR/out_dup_conf.json")" = "0" ] || \
    fail "repeated conflicting TRUNK1 wrongly enabled nested TRUNK1"
assert_parity "repeated conflicting TRUNK1=1/0" "$S4B_DIR/trunk_dup_conflict.json" 2 "$S4B_DIR/out_dup_conf.json"

# Legacy root + structured VLAN properties: duplicate VLAN_01 filtered out, unique VLAN_02 & root VLAN_03 kept
cat > "$S4B_DIR/mixed_vlans.json" <<'JSON'
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none"
  },
  "VLAN_01": "10",
  "VLAN_03": "30",
  "VLAN": {
    "Pool": {
      "VLAN_01": "20",
      "VLAN_02": "25"
    },
    "Trunks": {
      "TRUNK2": "1",
      "TAGGED_TRUNK1": "none"
    }
  }
}
JSON
run_prod "$S4B_DIR/mixed_vlans.json" 2 "$S4B_DIR/out_mixed_vlans.json" || fail "mixed root/structured VLAN fixture failed"
[ "$(json_get_flag TAGGED_TRUNK1 "" "$S4B_DIR/out_mixed_vlans.json")" = "25,30" ] || \
    fail "mixed root/structured VLAN TAGGED_TRUNK1 mismatch"
assert_parity "mixed root/structured VLANs" "$S4B_DIR/mixed_vlans.json" 2 "$S4B_DIR/out_mixed_vlans.json"
pass "R1 regressions: mixed/repeated TRUNK keys and legacy root + structured VLANs ($PARITY_TAG)"

# --------------------------------------------------------------------------- #
# 5. Failure paths: invalid HW source, injected batch failures, failed final  #
#    publication, invalid node ID, existing output preservation & cleanup     #
# --------------------------------------------------------------------------- #
S5_DIR="$TMP_ROOT/c5_failures"
mkdir -p "$S5_DIR"
printf '{"EXISTING":"KEEP_ME"}\n' > "$S5_DIR/existing.json"
cp "$S5_DIR/existing.json" "$S5_DIR/existing.orig"

# 5a. Missing HW source
if run_prod "$S1_DIR/main.json" 1 "$S5_DIR/existing.json" "$S5_DIR/does_not_exist.json"; then
    fail "missing HW source accepted"
fi
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "missing HW source altered existing output"

# 5b. HW source without Hardware block
printf '{"General":{"IS_NODE":"1"}}\n' > "$S5_DIR/no_hw_block.json"
if run_prod "$S1_DIR/main.json" 1 "$S5_DIR/existing.json" "$S5_DIR/no_hw_block.json"; then
    fail "HW source without Hardware section accepted"
fi
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "no-HW-block altered existing output"

# 5c. HW source with malformed JSON inside Hardware (both trunk & no-trunk)
printf '{\n  "Hardware": {\n    "MODEL": bad_token\n  }\n}\n' > "$S5_DIR/bad_hw.json"
if run_prod "$S2_DIR/no_trunk.json" 1 "$S5_DIR/existing.json" "$S5_DIR/bad_hw.json"; then
    fail "malformed HW source (no-trunk) accepted"
fi
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "malformed HW (no-trunk) altered existing output"
if run_prod "$S1_DIR/main.json" 1 "$S5_DIR/existing.json" "$S5_DIR/bad_hw.json"; then
    fail "malformed HW source (with-trunk) accepted"
fi
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "malformed HW (with-trunk) altered existing output"

# 5d. Invalid node ID
for bad_nid in 0 11 abc ""; do
    if run_prod "$S1_DIR/main.json" "$bad_nid" "$S5_DIR/existing.json"; then
        fail "invalid node_id '$bad_nid' accepted"
    fi
done
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "invalid node_id altered existing output"

# 5e. Injected failure on 1st batch (identity) and 2nd batch (trunks)
# Native-compatible wrapper: no `command` builtin!
for fail_on in 1 2; do
    _rc=0
    MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" FAIL_ON="$fail_on" \
    $RUN_SH -c '
        unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
        VAR_SETTINGS_LOADED=1
        merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
        . "$MERV_BASE/settings/lib_identity.sh"
        . "$MERV_BASE/settings/lib_mervqt.sh"
        . "$MERV_BASE/settings/lib_json.sh"
        . "$MERV_BASE/settings/lib_node_jobs.sh"
        _BATCH_CALLS=0
        json_apply_batch() {
            _BATCH_CALLS=$((_BATCH_CALLS + 1))
            [ "$_BATCH_CALLS" -eq "$FAIL_ON" ] && return 3
            _json_update_store "${2:-$SETTINGS_FILE}" "${3:-}" batch "" "" "$1" ""
        }
        mnj_prepare_node_settings "$1" 2 "$2" "$3"
    ' _ "$S1_DIR/main.json" "$S5_DIR/existing.json" "$S1_DIR/node_hw.json" || _rc=$?
    [ "$_rc" -ne 0 ] || fail "injected batch #$fail_on failure unexpectedly succeeded"
    cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "injected batch #$fail_on failure altered existing output"
done

# 5f. Failed final publication: directory target and injected final mv failure
mkdir -p "$S5_DIR/dir_target"
if run_prod "$S1_DIR/main.json" 2 "$S5_DIR/dir_target" "$S1_DIR/node_hw.json"; then
    fail "final publication over directory unexpectedly succeeded"
fi
[ -d "$S5_DIR/dir_target" ] && [ ! -e "$S5_DIR/dir_target/settings.json" ] || \
    fail "failed final publication altered directory target"

# Injected final mv failure over existing valid output (native-compatible: no `command`)
REAL_MV=""
for _d in /bin /usr/bin; do
    if [ -x "$_d/mv" ]; then REAL_MV="$_d/mv"; break; fi
done
[ -n "$REAL_MV" ] || fail "cannot locate mv binary"
_rc=0
MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" REAL_MV="$REAL_MV" FAIL_MV_TARGET="$S5_DIR/existing.json" \
$RUN_SH -c '
    unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
    VAR_SETTINGS_LOADED=1
    merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
    . "$MERV_BASE/settings/lib_identity.sh"
    . "$MERV_BASE/settings/lib_mervqt.sh"
    . "$MERV_BASE/settings/lib_json.sh"
    . "$MERV_BASE/settings/lib_node_jobs.sh"
    mv() {
        for _a in "$@"; do
            [ "$_a" = "$FAIL_MV_TARGET" ] && return 1
        done
        "$REAL_MV" "$@"
    }
    mnj_prepare_node_settings "$1" 2 "$2" "$3"
' _ "$S1_DIR/main.json" "$S5_DIR/existing.json" "$S1_DIR/node_hw.json" || _rc=$?
[ "$_rc" -ne 0 ] || fail "injected final mv failure unexpectedly succeeded"
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "injected final mv failure altered existing output"

# 5g. Deterministic batch redirection failures (initial & trunk reset) via directory
# collision: verify nonzero return, cleanup, preserved output, and caller survival.
REAL_MKDIR=""
for _d in /bin /usr/bin; do
    if [ -x "$_d/mkdir" ]; then REAL_MKDIR="$_d/mkdir"; break; fi
done
[ -n "$REAL_MKDIR" ] || fail "cannot locate mkdir binary"

# Initial _mpns_batch redirection collision
_redir_init_out=$(MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" REAL_MKDIR="$REAL_MKDIR" \
$RUN_SH -c '
    unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
    VAR_SETTINGS_LOADED=1
    merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
    . "$MERV_BASE/settings/lib_identity.sh"
    . "$MERV_BASE/settings/lib_mervqt.sh"
    . "$MERV_BASE/settings/lib_json.sh"
    . "$MERV_BASE/settings/lib_node_jobs.sh"
    mkdir() {
        "$REAL_MKDIR" "$@" || return $?
        case "${1:-}" in
            */.mpns.*) "$REAL_MKDIR" "$1/batch" || return $? ;;
        esac
    }
    rc=0
    mnj_prepare_node_settings "$1" 2 "$2" "$3" 2>/dev/null || rc=$?
    printf "CALLER_SURVIVED rc=%d\n" "$rc"
' _ "$S1_DIR/main.json" "$S5_DIR/existing.json" "$S1_DIR/node_hw.json") || fail "initial batch redirection subshell terminated"
[ "$_redir_init_out" = "CALLER_SURVIVED rc=1" ] || \
    fail "initial batch redirection did not return control cleanly (got: $_redir_init_out)"
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "initial batch redirection altered existing output"
assert_no_mpns_leaks "$S5_DIR"

# Trunk _mpns_batch reset redirection collision
_redir_trunk_out=$(MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" REAL_MKDIR="$REAL_MKDIR" \
$RUN_SH -c '
    unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
    VAR_SETTINGS_LOADED=1
    merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
    . "$MERV_BASE/settings/lib_identity.sh"
    . "$MERV_BASE/settings/lib_mervqt.sh"
    . "$MERV_BASE/settings/lib_json.sh"
    . "$MERV_BASE/settings/lib_node_jobs.sh"
    json_reset_trunks_section() {
        _jrt_dir="${1%/*}"
        rm -f "$_jrt_dir/batch" && "$REAL_MKDIR" "$_jrt_dir/batch"
    }
    rc=0
    mnj_prepare_node_settings "$1" 2 "$2" "$3" 2>/dev/null || rc=$?
    printf "CALLER_SURVIVED rc=%d\n" "$rc"
' _ "$S1_DIR/main.json" "$S5_DIR/existing.json" "$S1_DIR/node_hw.json") || fail "trunk batch redirection subshell terminated"
[ "$_redir_trunk_out" = "CALLER_SURVIVED rc=1" ] || \
    fail "trunk batch redirection did not return control cleanly (got: $_redir_trunk_out)"
cmp -s "$S5_DIR/existing.orig" "$S5_DIR/existing.json" || fail "trunk batch redirection altered existing output"
assert_no_mpns_leaks "$S5_DIR"
pass "invalid HW source, injected batch/redirection failures, failed publication, output preservation, and cleanup"

# --------------------------------------------------------------------------- #
# 6. Independent parallel NODE worker isolation (shared parent $$)            #
# --------------------------------------------------------------------------- #
S6_DIR="$TMP_ROOT/c6_parallel"
mkdir -p "$S6_DIR"
for nid in 1 2 3 4; do
    cat > "$S6_DIR/hw_${nid}.json" <<JSON
{
  "Hardware": {
    "MODEL": "NODE_MODEL_${nid}",
    "MAX_SSIDS": "$((nid + 2))"
  }
}
JSON
done

MERV_BASE="$PROD_BASE" TMPDIR="$TMP_ROOT/tmp" \
$RUN_SH -c '
    unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
    VAR_SETTINGS_LOADED=1
    merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
    . "$MERV_BASE/settings/lib_identity.sh"
    . "$MERV_BASE/settings/lib_mervqt.sh"
    . "$MERV_BASE/settings/lib_json.sh"
    . "$MERV_BASE/settings/lib_node_jobs.sh"
    p1=""; p2=""; p3=""; p4=""
    mnj_prepare_node_settings "$1" 1 "$2/out_1.json" "$2/hw_1.json" & p1=$!
    mnj_prepare_node_settings "$1" 2 "$2/out_2.json" "$2/hw_2.json" & p2=$!
    mnj_prepare_node_settings "$1" 3 "$2/out_3.json" "$2/hw_3.json" & p3=$!
    mnj_prepare_node_settings "$1" 4 "$2/out_4.json" "$2/hw_4.json" & p4=$!
    rc=0
    wait "$p1" || rc=1
    wait "$p2" || rc=1
    wait "$p3" || rc=1
    wait "$p4" || rc=1
    exit "$rc"
' _ "$S1_DIR/main.json" "$S6_DIR" || fail "parallel worker projection failed"

for nid in 1 2 3 4; do
    [ "$(json_get_section_value General NODE_ID "$S6_DIR/out_${nid}.json")" = "$nid" ] || fail "parallel NODE${nid} ID mismatch"
    [ "$(json_get_hw_value MODEL "" "$S6_DIR/out_${nid}.json")" = "NODE_MODEL_${nid}" ] || fail "parallel NODE${nid} HW mismatch"
    assert_parity "parallel NODE${nid}" "$S1_DIR/main.json" "$nid" "$S6_DIR/out_${nid}.json" "$S6_DIR/hw_${nid}.json"
done
assert_no_mpns_leaks "$S6_DIR"
pass "parallel NODE worker isolation and parity"

# --------------------------------------------------------------------------- #
# 7. Call-count verification (with-trunk: 3 parses; no-trunk: 2 parses;       #
#    0 individual setters in both)                                            #
# --------------------------------------------------------------------------- #
S7_DIR="$TMP_ROOT/c7_counts"
mkdir -p "$S7_DIR/settings"
cp "$PROD_BASE/settings/"*.sh "$S7_DIR/settings/"
sed '
  s/^_json_store_parse()/_orig_json_store_parse()/
  s/^json_set_flag()/_orig_json_set_flag()/
  s/^json_set_section_value()/_orig_json_set_section_value()/
  s/^json_apply_batch()/_orig_json_apply_batch()/
' "$S7_DIR/settings/lib_json.sh" > "$S7_DIR/settings/lib_json.sh.inst"
cat >> "$S7_DIR/settings/lib_json.sh.inst" <<'EOF_CNT'
_json_store_parse() { printf 'parse\n' >> "$COUNT_LOG"; _orig_json_store_parse "$@"; }
json_set_flag() { printf 'set_flag\n' >> "$COUNT_LOG"; _orig_json_set_flag "$@"; }
json_set_section_value() { printf 'set_sec\n' >> "$COUNT_LOG"; _orig_json_set_section_value "$@"; }
json_apply_batch() { printf 'batch\n' >> "$COUNT_LOG"; _orig_json_apply_batch "$@"; }
EOF_CNT
mv "$S7_DIR/settings/lib_json.sh.inst" "$S7_DIR/settings/lib_json.sh"

for mode in trunk notrunk; do
    clog="$S7_DIR/counts_${mode}.log"
    : > "$clog"
    src="$S1_DIR/main.json"
    [ "$mode" = "notrunk" ] && src="$S2_DIR/no_trunk.json"
    MERV_BASE="$S7_DIR" TMPDIR="$TMP_ROOT/tmp" COUNT_LOG="$clog" \
    $RUN_SH -c '
        unset VAR_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_MERVQT_LOADED LIB_JSON_LOADED LIB_NODE_JOBS_LOADED
        VAR_SETTINGS_LOADED=1
        merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
        . "$MERV_BASE/settings/lib_identity.sh"
        . "$MERV_BASE/settings/lib_mervqt.sh"
        . "$MERV_BASE/settings/lib_json.sh"
        . "$MERV_BASE/settings/lib_node_jobs.sh"
        mnj_prepare_node_settings "$1" 2 "$2" "$3"
    ' _ "$src" "$S7_DIR/out_${mode}.json" "$S1_DIR/node_hw.json" || fail "instrumented $mode failed"
    p_cnt=$(grep -c '^parse$' "$clog" || true)
    b_cnt=$(grep -c '^batch$' "$clog" || true)
    s_cnt=$(grep -cE '^set_(flag|sec)$' "$clog" || true)
    if [ "$mode" = "trunk" ]; then
        [ "$p_cnt" -eq 3 ] || fail "trunk mode expected 3 parses, got $p_cnt"
        [ "$b_cnt" -eq 2 ] || fail "trunk mode expected 2 batches, got $b_cnt"
    else
        [ "$p_cnt" -eq 2 ] || fail "notrunk mode expected 2 parses, got $p_cnt"
        [ "$b_cnt" -eq 1 ] || fail "notrunk mode expected 1 batch, got $b_cnt"
    fi
    [ "$s_cnt" -eq 0 ] || fail "$mode expected 0 individual setters, got $s_cnt"
done
pass "call counts verified: trunk=3 parses/2 batches/0 setters; notrunk=2 parses/1 batch/0 setters"

if [ -n "$BASE_LIB" ]; then
    printf 'NODE_PROJECTION_BATCH_INTEGRATION_OK (%s)\n' "$PARITY_TAG"
else
    printf 'NODE_PROJECTION_BATCH_INTEGRATION_OK (differential baseline skipped: commit %s unavailable)\n' "$BASELINE_COMMIT"
fi

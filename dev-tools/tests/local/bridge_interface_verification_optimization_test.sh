#!/bin/sh
# GROUP=VLAN HARDWARE
# COLLISION=0
# PRIORITY=2
# Focused differential and contract suite for R3-M2c bridge, Ethernet expected
# state, interface discovery, and Manager security verification optimization.
#
# Compares the pinned published HEAD identities of settings/lib_br0_guard.sh
# and functions/mervlan_manager.sh against the candidate files using identical
# supporting libraries.
#
# Optional environment:
#   MERV_TEST_AWK=busybox   Route awk calls through an executable PATH wrapper
#                           invoking "busybox awk" (BusyBox ash 1.25.1 safe).
#   MERV_ORIG_REF=<commit>  Git ref for baseline comparison
#                           (default: 8abb4352792fe18f426b32174754154e68d4aae9).

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ORIG_REF="${MERV_ORIG_REF:-8abb4352792fe18f426b32174754154e68d4aae9}"
TEST_ROOT="/tmp/mervlan_tmp/selftest.m2c-bridge-verify.$$"
umask 077
mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/orig" "$TEST_ROOT/cand" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'FAIL: %s\n' "$1" >&2
}

cat > "$TEST_ROOT/bin/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
[ -f "${M2C_NVRAM_SRC:-}" ] || exit 3
cat "$M2C_NVRAM_SRC"
EOF
chmod 700 "$TEST_ROOT/bin/nvram" || exit 1
PATH="$TEST_ROOT/bin:$PATH"
export PATH

if [ "${MERV_TEST_AWK:-host}" = busybox ]; then
  cat > "$TEST_ROOT/bin/awk" <<'EOF'
#!/bin/sh
exec busybox awk "$@"
EOF
  chmod 700 "$TEST_ROOT/bin/awk" || exit 1
fi

ORIG_GUARD="$TEST_ROOT/orig/lib_br0_guard.sh"
ORIG_MGR="$TEST_ROOT/orig/mervlan_manager.sh"
CAND_GUARD="$BASE_DIR/settings/lib_br0_guard.sh"
CAND_MGR="$BASE_DIR/functions/mervlan_manager.sh"

git -C "$BASE_DIR" show "${ORIG_REF}:settings/lib_br0_guard.sh" > "$ORIG_GUARD" 2>/dev/null || {
  printf 'FATAL: unable to extract %s:settings/lib_br0_guard.sh\n' "$ORIG_REF" >&2
  exit 1
}
git -C "$BASE_DIR" show "${ORIG_REF}:functions/mervlan_manager.sh" > "$ORIG_MGR" 2>/dev/null || {
  printf 'FATAL: unable to extract %s:functions/mervlan_manager.sh\n' "$ORIG_REF" >&2
  exit 1
}

extract_fn() {
  awk -v n="$2" '
    { sub(/\r$/, "") }
    $0 ~ ("^" n "\\(\\)[[:space:]]*\\{") { on=1 }
    on { print }
    on && (/^}$/ || ($0 ~ ("^" n "\\(\\)") && /; }$/)) { exit }
  ' "$1" > "$3" || return 1
  [ -s "$3" ]
}

build_mgr_bundle() {
  _bmb_src="$1"
  _bmb_dst="$2"
  : > "$_bmb_dst"
  for _bmb_fn in normalize_basic normalize_iface normalize_ssid to_lower \
    merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
    iface_exists is_number ssid_configured_for_iface is_internal_vap \
    is_wl_iface is_native_radio validate_vlan_id remove_from_all_bridges \
    member_of_bridge_brctl_fallback member_of_bridge_sysfs member_of_bridge \
    verify_interface_binding attach_to_bridge note_bound_iface queue_watch \
    iface_bound find_if_by_ssid find_if_by_ssid_any bind_configured_ssids \
    merv_manager_final_security_check merv_manager_settle_observe \
    merv_manager_corrective_pass; do
    extract_fn "$_bmb_src" "$_bmb_fn" "$TEST_ROOT/tmp_fn.sh" || {
      printf 'FATAL: could not extract %s from %s\n' "$_bmb_fn" "$_bmb_src" >&2
      exit 1
    }
    sed 's#/sys/class/net#${MERV_SYS_CLASS_NET_ROOT}#g' "$TEST_ROOT/tmp_fn.sh" >> "$_bmb_dst" || exit 1
  done
}

ORIG_MGR_BUNDLE="$TEST_ROOT/orig/mgr_bundle.sh"
CAND_MGR_BUNDLE="$TEST_ROOT/cand/mgr_bundle.sh"
build_mgr_bundle "$ORIG_MGR" "$ORIG_MGR_BUNDLE"
build_mgr_bundle "$CAND_MGR" "$CAND_MGR_BUNDLE"

# Run a snippet with either orig or cand guard + manager bundle and identical supporting libs
run_variant() {
  _rv_which="$1"
  _rv_out="$2"
  _rv_body="$3"
  _rv_guard="$ORIG_GUARD"
  _rv_mgr="$ORIG_MGR_BUNDLE"
  if [ "$_rv_which" = cand ]; then
    _rv_guard="$CAND_GUARD"
    _rv_mgr="$CAND_MGR_BUNDLE"
  fi
  (
    MERV_BASE="$BASE_DIR"
    MERV_SYS_CLASS_NET_ROOT="$TEST_ROOT/sys_${_rv_which}"
    MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT/inv_${_rv_which}"
    MERV_NVRAM_INVENTORY_SCOPE="m2c_${_rv_which}"
    MERV_SSH_TMPDIR="$TEST_ROOT/ssh_${_rv_which}"
    MERV_MAC_CHAIN=MERV_MAC
    MERV_QT_CHAIN=MERV_QT
    MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
    MERV_MAC_DB_ACTIVE="$TEST_ROOT/mac_${_rv_which}.db"
    MERV_MAC_DB_JFFS="$TEST_ROOT/mac_${_rv_which}.jffs.db"
    MERV_MAC_OVERRIDE_DB="$TEST_ROOT/ovr_${_rv_which}.db"
    MERV_MAC_SHIELD_DEBUG_FLAG="$TEST_ROOT/off_${_rv_which}"
    DRY_RUN=no
    DEFAULT_BRIDGE=br0
    UPLINK_PORT=eth0
    LIB_NODE_JOBS_LOADED=1
    rm -rf "$MERV_SYS_CLASS_NET_ROOT" "$MERV_NVRAM_INVENTORY_ROOT"
    mkdir -p "$MERV_SYS_CLASS_NET_ROOT" "$MERV_NVRAM_INVENTORY_ROOT" "$MERV_SSH_TMPDIR" || exit 98
    : > "$MERV_MAC_DB_ACTIVE"
    : > "$MERV_MAC_OVERRIDE_DB"
    export MERV_BASE MERV_SYS_CLASS_NET_ROOT MERV_NVRAM_INVENTORY_ROOT \
      MERV_NVRAM_INVENTORY_SCOPE MERV_SSH_TMPDIR MERV_MAC_CHAIN MERV_QT_CHAIN \
      MERV_DHCP_HOLD_CHAIN MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS \
      MERV_MAC_OVERRIDE_DB MERV_MAC_SHIELD_DEBUG_FLAG DRY_RUN DEFAULT_BRIDGE UPLINK_PORT
    . "$BASE_DIR/settings/lib_identity.sh" || exit 97
    . "$BASE_DIR/settings/lib_json.sh" || exit 97
    . "$BASE_DIR/settings/lib_radio.sh" || exit 97
    . "$BASE_DIR/settings/lib_ssid_filter.sh" || exit 97
    . "$BASE_DIR/settings/lib_mervqt.sh" || exit 97
    . "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 97
    . "$_rv_guard" || exit 97
    . "$_rv_mgr" || exit 97
    info() { :; }; warn() { :; }; error() { :; }
    track_change() { :; }
    eval "$_rv_body"
  ) > "$_rv_out" 2>&1
}

check_diff() {
  _cd_label="$1"
  _cd_exp_rc="$2"
  _cd_body="$3"
  _cd_orig_rc=0
  _cd_cand_rc=0
  run_variant orig "$TEST_ROOT/out.orig" "$_cd_body" || _cd_orig_rc=$?
  run_variant cand "$TEST_ROOT/out.cand" "$_cd_body" || _cd_cand_rc=$?
  if [ "$_cd_orig_rc" -eq "$_cd_exp_rc" ] && [ "$_cd_cand_rc" -eq "$_cd_exp_rc" ] && \
     cmp -s "$TEST_ROOT/out.orig" "$TEST_ROOT/out.cand"; then
    pass "$_cd_label (rc=$_cd_cand_rc)"
  else
    fail "$_cd_label (expected_rc=$_cd_exp_rc orig_rc=$_cd_orig_rc cand_rc=$_cd_cand_rc orig=[$(cat "$TEST_ROOT/out.orig")] cand=[$(cat "$TEST_ROOT/out.cand")])"
  fi
}

check_cand_rc() {
  _ccr_label="$1"
  _ccr_exp_rc="$2"
  _ccr_body="$3"
  _ccr_rc=0
  run_variant cand "$TEST_ROOT/out.cand" "$_ccr_body" || _ccr_rc=$?
  if [ "$_ccr_rc" -eq "$_ccr_exp_rc" ]; then
    pass "$_ccr_label (cand_rc=$_ccr_rc)"
  else
    fail "$_ccr_label (expected_rc=$_ccr_exp_rc cand_rc=$_ccr_rc out=[$(cat "$TEST_ROOT/out.cand")])"
  fi
}

# ---------------------------------------------------------------------------
# 1. Expected Ethernet state: MAIN/NODE, none, multiple, compact, flat, invalid
# ---------------------------------------------------------------------------
SETTINGS_COMPACT="$TEST_ROOT/eth_compact.json"
printf '%s\n' '{"Hardware":{"ETH_PORTS":["lan1","lan2","lan3","lan4"]},"VLAN":{"Ethernet_ports":{"ETH1_VLAN":"100","ETH2_VLAN":"trunk","ETH3_VLAN":"none","ETH4_VLAN":"200"},"Node_overrides":{"NODE1":{"NODE1_Ethernet_ports":{"NODE1_ETH1_VLAN":"none","NODE1_ETH2_VLAN":"300","NODE1_ETH3_VLAN":"asus","NODE1_ETH4_VLAN":"400"}},"NODE2":{"NODE2_Ethernet_ports":{"NODE2_ETH1_VLAN":"none","NODE2_ETH2_VLAN":"none","NODE2_ETH3_VLAN":"trunk","NODE2_ETH4_VLAN":"asus"}}}}}' > "$SETTINGS_COMPACT"

SETTINGS_NONE="$TEST_ROOT/eth_none.json"
cp "$BASE_DIR/settings/settings.json" "$SETTINGS_NONE"

SETTINGS_FLAT="$TEST_ROOT/eth_flat.json"
cat > "$SETTINGS_FLAT" <<'EOF'
{
  "ETH1_VLAN": 150,
  "ETH2_VLAN": " 250 ",
  "ETH3_VLAN": "TRUNK",
  "ETH4_VLAN": "ASUS",
  "NODE3_ETH1_VLAN": "350",
  "NODE3_ETH2_VLAN": 450,
  "NODE3_ETH3_VLAN": "none"
}
EOF

SETTINGS_PRECEDENCE="$TEST_ROOT/eth_prec.json"
cat > "$SETTINGS_PRECEDENCE" <<'EOF'
{
  "ETH1_VLAN": "999",
  "ETH2_VLAN": "888",
  "VLAN": {
    "Ethernet_ports": {
      "ETH1_VLAN": "none",
      "ETH2_VLAN": "120",
      "ETH3_VLAN": ""
    }
  },
  "ETH3_VLAN": "130"
}
EOF

SETTINGS_INVALID="$TEST_ROOT/eth_invalid.json"
cat > "$SETTINGS_INVALID" <<'EOF'
{
  "VLAN": {
    "Ethernet_ports": {
      "ETH1_VLAN": "100",
      "ETH2_VLAN": "1"
    },
    "Node_overrides": {
      "NODE1": {
        "NODE1_Ethernet_ports": {
          "NODE1_ETH1_VLAN": "200",
          "NODE1_ETH2_VLAN": "4095"
        }
      }
    }
  }
}
EOF

SETTINGS_MIXED_COMPACT="$TEST_ROOT/eth_mixed_compact.json"
printf '%s\n' '{"VLAN":{"Ethernet_ports":{"ETH1_VLAN":"none"}},"ETH1_VLAN":"187"}' > "$SETTINGS_MIXED_COMPACT"

export SETTINGS_COMPACT SETTINGS_NONE SETTINGS_FLAT SETTINGS_PRECEDENCE SETTINGS_INVALID SETTINGS_MIXED_COMPACT

check_diff "eth: compact MAIN multiple managed + trunk + none" 0 \
  'ETH_PORTS="lan1 lan2 lan3 lan4"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" none'

check_diff "eth: compact MAIN Hardware.ETH_PORTS discovery when ETH_PORTS unset" 0 \
  'ETH_PORTS=""; HW_SETTINGS_FILE="$SETTINGS_COMPACT"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" main'

check_diff "eth: compact NODE1 multiple overrides" 0 \
  'ETH_PORTS="lan1 lan2 lan3 lan4"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" 1'

check_diff "eth: compact NODE2 no managed assignments (all none/trunk/asus)" 0 \
  'ETH_PORTS="lan1 lan2 lan3 lan4"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" 2'

check_diff "eth: compact NODE5 absent overrides are native empty" 0 \
  'ETH_PORTS="lan1 lan2 lan3 lan4"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" 5'

check_diff "eth: default settings.json MAIN 8 unconfigured ports" 0 \
  'ETH_PORTS="eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8"; merv_managed_eth_iface_vid_list "$SETTINGS_NONE" none'

check_diff "eth: default settings.json NODE1 8 unconfigured ports" 0 \
  'ETH_PORTS="eth1 eth2 eth3 eth4 eth5 eth6 eth7 eth8"; merv_managed_eth_iface_vid_list "$SETTINGS_NONE" 1'

check_diff "eth: legacy flat bare numbers, spaces, uppercase aliases (MAIN)" 0 \
  'ETH_PORTS=" eth1  eth2  eth3  eth4 "; merv_managed_eth_iface_vid_list "$SETTINGS_FLAT" none'

check_diff "eth: legacy flat bare numbers (NODE3)" 0 \
  'ETH_PORTS="eth1 eth2 eth3 eth4"; merv_managed_eth_iface_vid_list "$SETTINGS_FLAT" 3'

check_diff "eth: VLAN.Ethernet_ports precedence over top-level flat keys" 0 \
  'ETH_PORTS="eth1 eth2 eth3"; merv_managed_eth_iface_vid_list "$SETTINGS_PRECEDENCE" none'

check_diff "eth: invalid VLAN 1 on MAIN fails closed with prefix parity" 1 \
  'ETH_PORTS="eth1 eth2"; merv_managed_eth_iface_vid_list "$SETTINGS_INVALID" none'

check_diff "eth: invalid VLAN 4095 on NODE1 fails closed with prefix parity" 1 \
  'ETH_PORTS="eth1 eth2"; merv_managed_eth_iface_vid_list "$SETTINGS_INVALID" 1'

check_diff "eth: invalid NODE_ID 11 fails closed" 1 \
  'ETH_PORTS="eth1"; merv_managed_eth_iface_vid_list "$SETTINGS_COMPACT" 11'

check_diff "eth: mixed compact structured/legacy counterexample matches merv_effective_eth_vlan" 0 \
  'ETH_PORTS="eth1"; _v=$(merv_effective_eth_vlan 1 "$SETTINGS_MIXED_COMPACT" none) || exit 11; [ "$_v" = 187 ] || exit 12; merv_managed_eth_iface_vid_list "$SETTINGS_MIXED_COMPACT" none'

check_diff "eth: mixed compact counterexample final security check rejects absent eth1" 1 '
  SETTINGS_FILE="$SETTINGS_MIXED_COMPACT"
  ETH_PORTS="eth1"
  NODE_ID=none
  merv_dhcp_hold_rules_present() { return 0; }
  merv_l2_guard_verify_exact() { return 0; }
  merv_iface_vid_list() { return 0; }
  merv_manager_final_security_check
'

# ---------------------------------------------------------------------------
# 2. Bridge membership: sysfs, brctl fallback, missing, wrong, duplicate, partial
# ---------------------------------------------------------------------------
check_diff "bridge sysfs: exclusive expected membership passes" 0 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1" "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br100/brif"
  : > "$MERV_SYS_CLASS_NET_ROOT/br100/brif/eth1"
  merv_exact_bridge_membership eth1 100
'

check_diff "bridge sysfs: wrong bridge rejected" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1" "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br100/brif" "$MERV_SYS_CLASS_NET_ROOT/br200/brif"
  : > "$MERV_SYS_CLASS_NET_ROOT/br200/brif/eth1"
  merv_exact_bridge_membership eth1 100
'

check_diff "bridge sysfs: duplicate br0 + br100 rejected" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1" "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br100/brif"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br100/brif/eth1"
  merv_exact_bridge_membership eth1 100
'

check_diff "bridge sysfs: missing interface rejected" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br100/brif"
  : > "$MERV_SYS_CLASS_NET_ROOT/br100/brif/eth1"
  merv_exact_bridge_membership eth1 100
'

check_diff "bridge brctl fallback: exact continuation match passes" 0 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1"
  brctl() {
    printf "%s\n" \
      "bridge name	bridge id		STP enabled	interfaces" \
      "br100		8000.000000000001	no		eth0.100" \
      "							eth1" \
      "br0		8000.000000000000	no		eth10"
  }
  merv_exact_bridge_membership eth1 100 && member_of_bridge_brctl_fallback br100 eth1
'

check_diff "bridge brctl fallback: duplicate membership across bridges rejected" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1"
  brctl() {
    printf "%s\n" \
      "bridge name	bridge id		STP enabled	interfaces" \
      "br100		8000.000000000001	no		eth1" \
      "br0		8000.000000000000	no		eth1"
  }
  merv_exact_bridge_membership eth1 100
'

check_diff "bridge brctl fallback: prefix collision rejected" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1"
  brctl() {
    printf "%s\n" \
      "bridge name	bridge id		STP enabled	interfaces" \
      "br100		8000.000000000001	no		eth10"
  }
  merv_exact_bridge_membership eth1 100
'

check_cand_rc "bridge brctl fallback: failed/partial brctl show fails closed (exact)" 1 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/eth1"
  brctl() {
    printf "%s\n" \
      "bridge name	bridge id		STP enabled	interfaces" \
      "br100		8000.000000000001	no		eth1"
    return 1
  }
  merv_exact_bridge_membership eth1 100
'

check_cand_rc "bridge brctl fallback: failed/partial brctl show fails closed (member)" 1 '
  brctl() {
    printf "%s\n" \
      "bridge name	bridge id		STP enabled	interfaces" \
      "br100		8000.000000000001	no		eth1"
    return 1
  }
  member_of_bridge_brctl_fallback br100 eth1
'

# ---------------------------------------------------------------------------
# 3. Security verification: healthy MAIN/NODE, dormant, mapping change between
#    independent observations, and state changes after corrective mutations
# ---------------------------------------------------------------------------
M2C_SETTINGS="$TEST_ROOT/m2c_settings.json"
cp "$BASE_DIR/settings/settings.json" "$M2C_SETTINGS"
sed -i \
  -e 's/"SSID_01": "unused-placeholder"/"SSID_01": "IoT_Net"/' \
  -e 's/"SSID_02": "unused-placeholder"/"SSID_02": "Dormant_Net"/' \
  -e 's/"SSIDassign_01": "MAIN,none,none,none,none,none,none,none,none,none,none"/"SSIDassign_01": "MAIN,NODE1,none,none,none,none,none,none,none,none,none"/' \
  -e 's/"VLAN_01": "none"/"VLAN_01": "10"/' \
  -e 's/"VLAN_02": "none"/"VLAN_02": "20"/' \
  -e 's/"ETH1_VLAN": "none"/"ETH1_VLAN": "10"/' \
  -e 's/"NODE1_ETH1_VLAN": "none"/"NODE1_ETH1_VLAN": "10"/' \
  "$M2C_SETTINGS"
export M2C_SETTINGS

SECURITY_HARNESS='
  SETTINGS_FILE="$M2C_SETTINGS"
  HW_SETTINGS_FILE="$M2C_SETTINGS"
  MAX_SSIDS=12
  ETH_PORTS="eth1 eth2 eth3"
  NODE_ID="${TEST_NODE_ID:-none}"
  MERV_NODE_ID="$NODE_ID"
  ssid_filter_init "$NODE_ID"
  M2C_NVRAM_SRC="$MERV_NVRAM_INVENTORY_ROOT/nvram.raw"
  export M2C_NVRAM_SRC
  cat > "$M2C_NVRAM_SRC" <<NV
wl0_ssid=Home
wl0_ifname=wl0
wl0.1_ssid=IoT_Net
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl1.1_ssid=Dormant_Net
wl1.1_ifname=wl1.1
wl1.1_bss_enabled=0
NV
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br10/brif" \
    "$MERV_SYS_CLASS_NET_ROOT/br20/brif" "$MERV_SYS_CLASS_NET_ROOT/wl0" \
    "$MERV_SYS_CLASS_NET_ROOT/wl0.1" "$MERV_SYS_CLASS_NET_ROOT/eth1" \
    "$MERV_SYS_CLASS_NET_ROOT/eth2" "$MERV_SYS_CLASS_NET_ROOT/eth3"
  : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0"
  rc_queue_has() { return 1; }
  rc_proc_busy() { return 1; }
  build_ebt() {
    _pairs=$(merv_qt_expected_iface_vid_list 2>/dev/null)
    EBT_DUMP=$(
      printf "%s\n" \
        "ebtables -t filter -N MERV_DHCP_HOLD" \
        "ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD" \
        "ebtables -t filter -A INPUT -j MERV_DHCP_HOLD" \
        "ebtables -t filter -A MERV_DHCP_HOLD -p IPv4 --ip-proto udp --ip-dport 67 -j DROP" \
        "ebtables -t filter -N MERV_MAC" \
        "ebtables -t filter -A FORWARD -j MERV_MAC" \
        "ebtables -t filter -A INPUT -j MERV_MAC" \
        "ebtables -t filter -N MERV_QT" \
        "ebtables -t filter -A FORWARD -j MERV_QT" \
        "ebtables -t filter -A INPUT -j MERV_QT"
      printf "%s\n" "$_pairs" | awk "NF==2 { print \"ebtables -t filter -A MERV_QT -i \" \$1 \" --logical-in br0 -j DROP\" }"
    )
  }
  ebtables() { printf "%s\n" "$EBT_DUMP"; return 0; }
  brctl() {
    case "${1:-}" in
      addif) : > "$MERV_SYS_CLASS_NET_ROOT/$2/brif/$3" ;;
      delif) rm -f "$MERV_SYS_CLASS_NET_ROOT/$2/brif/$3" ;;
      show) printf "bridge name\tbridge id\tSTP enabled\tinterfaces\n" ;;
    esac
    return 0
  }
  wl() { return 0; }
  ensure_vlan_bridge() { mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br$1/brif"; }
  ebt_quarantine_release() { :; }
  merv_dhcp_hold_enforce() { merv_dhcp_hold_rules_present; }
  ebt_quarantine_ensure_expected_rules() { build_ebt; merv_qt_verify_exact; }
  merv_iface_vid_cache_disable
  build_ebt
'

check_diff "security: healthy MAIN with active VAP + dormant VAP + managed Ethernet" 0 \
  "$SECURITY_HARNESS"'
  merv_manager_final_security_check && [ "$(merv_manager_settle_observe)" = healthy ]
'

check_diff "security: healthy NODE1 with active VAP + managed Ethernet" 0 \
  'TEST_NODE_ID=1; '"$SECURITY_HARNESS"'
  merv_manager_final_security_check && [ "$(merv_manager_settle_observe)" = healthy ]
'

check_diff "security: dormant VAP attached to br0 is rejected" 1 \
  "$SECURITY_HARNESS"'
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/wl1.1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl1.1"
  merv_manager_final_security_check
'

check_diff "security: missing managed Ethernet fails" 1 \
  "$SECURITY_HARNESS"'
  rmdir "$MERV_SYS_CLASS_NET_ROOT/eth1"
  merv_manager_final_security_check
'

check_diff "security: unknown expected wireless state fails closed and never becomes valid empty" 1 \
  "$SECURITY_HARNESS"'
  merv_iface_vid_list() { return 1; }
  merv_manager_final_security_check
'

check_diff "security: mapping change between observations is seen immediately" 0 \
  "$SECURITY_HARNESS"'
  [ "$(merv_manager_settle_observe)" = healthy ] || exit 11
  # Change NVRAM mapping between independent observations and invalidate NVRAM inventory
  sed "s/wl0\.1/wl0.2/g" "$M2C_NVRAM_SRC" > "$M2C_NVRAM_SRC.new" && mv "$M2C_NVRAM_SRC.new" "$M2C_NVRAM_SRC"
  merv_nvram_inventory_invalidate || exit 12
  # Must see unhealthy because wl0.2 is absent and not in br10 or MERV_QT
  [ "$(merv_manager_settle_observe)" = unhealthy ] || exit 13
  # Now place wl0.2 properly and refresh QT; next observation must see healthy
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/wl0.2"
  : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.2"
  build_ebt
  [ "$(merv_manager_settle_observe)" = healthy ] || exit 14
'

check_diff "security: corrective pass fixes misplaced VAP and ETH, then verifies fresh" 0 \
  "$SECURITY_HARNESS"'
  rm -f "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1" "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth1"
  WATCH_IFACES="wl0.1,10 eth1,10"
  [ "$(merv_manager_settle_observe)" = unhealthy ] || exit 21
  merv_manager_corrective_pass || exit 22
  [ -e "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1" ] && [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1" ] || exit 23
  [ -e "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1" ] && [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth1" ] || exit 24
  [ "$(merv_manager_settle_observe)" = healthy ] || exit 25
'

check_diff "security: corrective pass fails closed when post-mutation state remains broken" 1 \
  "$SECURITY_HARNESS"'
  rm -f "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth1"
  brctl() { return 0; } # no-op addif -> placement fails post-mutation check
  WATCH_IFACES="wl0.1,10 eth1,10"
  merv_manager_corrective_pass
'

# ---------------------------------------------------------------------------
# 4. Interface discovery, UTF-8 normalization, remove_from_all_bridges, pass 2
# ---------------------------------------------------------------------------
check_diff "discovery: bind_configured_ssids + UTF-8 SSID + case fallback + unconfigured sweep" 0 '
  SFILE="$TEST_ROOT/disc_settings.json"
  cp "$BASE_DIR/settings/settings.json" "$SFILE"
  sed -i \
    -e "s/\"SSID_01\": \"unused-placeholder\"/\"SSID_01\": \"Guest-Net\"/" \
    -e "s/\"SSID_02\": \"unused-placeholder\"/\"SSID_02\": \"caseonly\"/" \
    -e "s/\"VLAN_01\": \"none\"/\"VLAN_01\": \"10\"/" \
    -e "s/\"VLAN_02\": \"none\"/\"VLAN_02\": \"20\"/" \
    "$SFILE"
  SETTINGS_FILE="$SFILE"
  MAX_SSIDS=12
  NODE_ID=none MERV_NODE_ID=none ENABLE_NATIVE_SSID=0
  ssid_filter_init none
  M2C_NVRAM_SRC="$MERV_NVRAM_INVENTORY_ROOT/disc_nvram.raw"
  export M2C_NVRAM_SRC
  printf "wl0_ssid=Home\nwl0_ifname=wl0\nwl0.1_ssid=  Guest-Net  \nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\nwl1.1_ssid=CaseOnly\nwl1.1_ifname=wl1.1\nwl1.1_bss_enabled=1\nwl0.2_ssid=Unconf\nwl0.2_ifname=wl0.2\nwl0.2_bss_enabled=1\nwl0.3_ssid=\nwl0.3_ifname=wl0.3\n" > "$M2C_NVRAM_SRC"
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br10/brif" \
    "$MERV_SYS_CLASS_NET_ROOT/br20/brif" "$MERV_SYS_CLASS_NET_ROOT/wl0" \
    "$MERV_SYS_CLASS_NET_ROOT/wl0.1" "$MERV_SYS_CLASS_NET_ROOT/wl1.1" \
    "$MERV_SYS_CLASS_NET_ROOT/wl0.2" "$MERV_SYS_CLASS_NET_ROOT/wl0.3"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl1.1"
  brctl() {
    case "${1:-}" in
      addif) : > "$MERV_SYS_CLASS_NET_ROOT/$2/brif/$3" ;;
      delif) rm -f "$MERV_SYS_CLASS_NET_ROOT/$2/brif/$3" ;;
      show)
        printf "bridge name\tbridge id\tSTP enabled\tinterfaces\n"
        printf "br0\t8000.1\tno\twl0\n\twl0.1\n\twl1.1\n"
        ;;
    esac
    return 0
  }
  wl() { return 0; }
  wait_for_interface() { iface_exists "$1"; }
  ensure_vlan_bridge() { mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br$1/brif"; }
  ebt_quarantine_release() { :; }
  BOUND_IFACES="" WATCH_IFACES="" WATCHDOG_QUEUE_LOG=0
  bind_configured_ssids || exit 31
  [ -e "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1" ] && [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1" ] || exit 32
  [ -e "$MERV_SYS_CLASS_NET_ROOT/br20/brif/wl1.1" ] && [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl1.1" ] || exit 33
  [ -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.2" ] || exit 34
  [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.3" ] || exit 35
'

check_diff "discovery: normalize_basic/normalize_ssid/to_lower/is_number parity across fast and slow paths" 0 '
  for _s in "" "wl0.1" "IoT_Net" "My Guest WiFi" "  leading-trailing  " "  Guest’s—Net  " "UPPER_123" "lower_123"; do
    printf "B:[%s] S:[%s] L:[%s]\n" "$(normalize_basic "$_s")" "$(normalize_ssid "$_s")" "$(to_lower "$_s")"
  done
  for _n in "" 0 1 100 4094 -5 abc "10a"; do
    if is_number "$_n"; then printf "N:%s=0\n" "$_n"; else printf "N:%s=1\n" "$_n"; fi
  done
'

check_cand_rc "remove_from_all_bridges: sysfs multi-bridge detach and brctl fallback" 0 '
  mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_SYS_CLASS_NET_ROOT/br10/brif" "$MERV_SYS_CLASS_NET_ROOT/br20/brif"
  : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1"
  : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1"
  DEL_LOG="$MERV_NVRAM_INVENTORY_ROOT/dels.log"
  : > "$DEL_LOG"
  brctl() {
    case "${1:-}" in
      delif) printf "%s:%s\n" "$2" "$3" >> "$DEL_LOG"; rm -f "$MERV_SYS_CLASS_NET_ROOT/$2/brif/$3" ;;
      show)
        printf "bridge name\tbridge id\tSTP enabled\tinterfaces\n"
        printf "br0\t8000.1\tno\twl0\n\twl9.9\n"
        printf "br20\t8000.2\tno\twl1.1\n"
        ;;
    esac
    return 0
  }
  remove_from_all_bridges wl0.1
  [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0.1" ] && [ ! -e "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1" ] || exit 41
  # Fallback when not in sysfs: must only detach bridge containing wl9.9, never continuation tokens
  : > "$DEL_LOG"
  remove_from_all_bridges wl9.9
  [ "$(cat "$DEL_LOG")" = "br0:wl9.9" ] || { printf "bad DEL_LOG=[%s]\n" "$(cat "$DEL_LOG")"; exit 42; }
  # Failed/partial brctl show acquisition must fail closed and perform zero detachments
  brctl() {
    case "${1:-}" in
      delif) printf "%s:%s\n" "$2" "$3" >> "$DEL_LOG"; return 0 ;;
      show)
        printf "bridge name\tbridge id\tSTP enabled\tinterfaces\n"
        printf "br0\t8000.1\tno\twl9.9\n"
        return 1
        ;;
    esac
    return 0
  }
  : > "$DEL_LOG"
  if remove_from_all_bridges wl9.9; then exit 43; fi
  [ ! -s "$DEL_LOG" ] || { printf "unexpected DEL_LOG on failed brctl show=[%s]\n" "$(cat "$DEL_LOG")"; exit 44; }
'

# ---------------------------------------------------------------------------
# 5. Caller-state preservation across all changed helpers (success and failure)
# ---------------------------------------------------------------------------
check_cand_rc "caller state: preserved across final_security_check (unset cache vars)" 0 \
  "$SECURITY_HARNESS"'
  unset _MERV_IFACE_VID_CACHE_ON _MERV_IFACE_VID_CACHE_STATUS _MERV_IFACE_VID_CACHE
  br=keep_br iface=keep_if vid=keep_vid val=keep_val pair=keep_pair eth_pairs=keep_ep
  merv_manager_final_security_check || exit 51
  [ "${_MERV_IFACE_VID_CACHE_ON+x}" != x ] || exit 52
  [ "${_MERV_IFACE_VID_CACHE_STATUS+x}" != x ] || exit 53
  [ "${_MERV_IFACE_VID_CACHE+x}" != x ] || exit 54
  [ "$br" = keep_br ] && [ "$iface" = keep_if ] && [ "$vid" = keep_vid ] && \
    [ "$val" = keep_val ] && [ "$pair" = keep_pair ] && [ "$eth_pairs" = keep_ep ] || exit 55

  # Also on failure path (unknown wireless expected state)
  merv_iface_vid_list() { return 1; }
  if merv_manager_final_security_check; then exit 56; fi
  [ "${_MERV_IFACE_VID_CACHE_ON+x}" != x ] || exit 57
  [ "${_MERV_IFACE_VID_CACHE_STATUS+x}" != x ] || exit 58
  [ "${_MERV_IFACE_VID_CACHE+x}" != x ] || exit 59
'

check_cand_rc "caller state: pre-set cache vars restored on success and all failure paths" 0 \
  "$SECURITY_HARNESS"'
  _MERV_IFACE_VID_CACHE_ON=0
  _MERV_IFACE_VID_CACHE_STATUS=unset
  _MERV_IFACE_VID_CACHE=keep_sentinel
  merv_manager_final_security_check || exit 71
  [ "$_MERV_IFACE_VID_CACHE_ON" = 0 ] && [ "$_MERV_IFACE_VID_CACHE_STATUS" = unset ] && \
    [ "$_MERV_IFACE_VID_CACHE" = keep_sentinel ] || exit 72

  # L2 guard failure path
  EBT_DUMP="broken"
  if merv_manager_final_security_check; then exit 73; fi
  [ "$_MERV_IFACE_VID_CACHE_ON" = 0 ] && [ "$_MERV_IFACE_VID_CACHE_STATUS" = unset ] && \
    [ "$_MERV_IFACE_VID_CACHE" = keep_sentinel ] || exit 74

  # Unknown wireless state failure path
  build_ebt
  merv_iface_vid_list() { return 1; }
  if merv_manager_final_security_check; then exit 75; fi
  [ "$_MERV_IFACE_VID_CACHE_ON" = 0 ] && [ "$_MERV_IFACE_VID_CACHE_STATUS" = unset ] && \
    [ "$_MERV_IFACE_VID_CACHE" = keep_sentinel ] || exit 76
'

check_cand_rc "caller state: preserved across bridge, ethernet, and corrective helpers" 0 \
  "$SECURITY_HARNESS"'
  br=keep_br iface=keep_if vid=keep_vid val=keep_val pair=keep_pair eth_pairs=keep_ep
  _mep_file=keep_mf _mebm_iface=keep_mi
  merv_managed_eth_iface_vid_list "$SETTINGS_FILE" none >/dev/null || exit 61
  merv_exact_bridge_membership eth1 10 || exit 62
  verify_interface_binding eth1 10 || exit 63
  member_of_bridge br10 eth1 || exit 64
  normalize_ssid "IoT_Net" >/dev/null || exit 65
  WATCH_IFACES="wl0.1,10 eth1,10"
  merv_manager_corrective_pass || exit 66
  [ "$br" = keep_br ] && [ "$iface" = keep_if ] && [ "$vid" = keep_vid ] && \
    [ "$val" = keep_val ] && [ "$pair" = keep_pair ] && [ "$eth_pairs" = keep_ep ] && \
    [ "$_mep_file" = keep_mf ] && [ "$_mebm_iface" = keep_mi ] || exit 67
'

printf 'M2C_BRIDGE_VERIFY_SUMMARY pass=%s fail=%s\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

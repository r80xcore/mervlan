#!/bin/sh
# GROUP=VLAN HARDWARE
# COLLISION=0
# Round 1 permanent contract: a single strict Ethernet resolver supplies all
# consumers, unknown state fails closed, and bridge proof is exact.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/expected-state-contract.$$"
umask 077
mkdir -p "$TEST_ROOT/sys/class/net" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assert_eq() { [ "$2" = "$3" ] || fail "$1 (got '$2', expected '$3')"; }
assert_rc() {
  _arc_label="$1"; _arc_expected="$2"; shift 2
  if "$@" >/dev/null 2>&1; then _arc_actual=0; else _arc_actual=$?; fi
  [ "$_arc_actual" -eq "$_arc_expected" ] || fail "$_arc_label rc=$_arc_actual expected=$_arc_expected"
}

SETTINGS_FILE="$TEST_ROOT/settings.json"
export SETTINGS_FILE
printf '%s\n' \
  '{' \
  '  "VLAN": {' \
  '    "Ethernet_ports": {' \
  '      "ETH1_VLAN": "100", "ETH2_VLAN": "trunk", "ETH3_VLAN": "none", "ETH4_VLAN": "bad"' \
  '    },' \
  '    "Node_overrides": {' \
  '      "NODE1": {"NODE1_Ethernet_ports": {' \
  '        "NODE1_ETH1_VLAN": "200", "NODE1_ETH2_VLAN": "trunk", "NODE1_ETH3_VLAN": "none", "NODE1_ETH4_VLAN": "oops"' \
  '      }}' \
  '    }' \
  '  }' \
  '}' > "$SETTINGS_FILE" || exit 1

MERV_BASE="$BASE_DIR"
export MERV_BASE
LIB_JSON_LOADED=
. "$BASE_DIR/settings/lib_json.sh" || fail 'could not load lib_json'
. "$BASE_DIR/settings/lib_br0_guard.sh" || fail 'could not load lib_br0_guard'

assert_eq 'MAIN numeric policy' "$(merv_effective_eth_vlan 1 "$SETTINGS_FILE" none)" 100
assert_eq 'MAIN trunk policy' "$(merv_effective_eth_vlan 2 "$SETTINGS_FILE" main)" trunk
assert_eq 'NODE numeric override' "$(merv_effective_eth_vlan 1 "$SETTINGS_FILE" 1)" 200
assert_eq 'NODE trunk override' "$(merv_effective_eth_vlan 2 "$SETTINGS_FILE" 1)" trunk
assert_eq 'NODE missing override is native' "$(merv_effective_eth_vlan 8 "$SETTINGS_FILE" 1)" none
assert_rc 'malformed MAIN policy' 1 merv_effective_eth_vlan 4 "$SETTINGS_FILE" none
assert_rc 'malformed NODE policy' 1 merv_effective_eth_vlan 4 "$SETTINGS_FILE" 1
assert_rc 'invalid node identity' 1 merv_effective_eth_vlan 1 "$SETTINGS_FILE" 11

ETH_PORTS='lan_a lan_b lan_c lan_d'
export ETH_PORTS
assert_eq 'NODE managed Ethernet mapping' "$(merv_managed_eth_iface_vid_list "$SETTINGS_FILE" 1)" 'lan_a 200'
assert_rc 'managed Ethernet resolver error propagates' 1 merv_managed_eth_iface_vid_list "$SETTINGS_FILE" none

MERV_SYS_CLASS_NET_ROOT="$TEST_ROOT/sys/class/net"
export MERV_SYS_CLASS_NET_ROOT
mkdir -p "$MERV_SYS_CLASS_NET_ROOT/lan_a" "$MERV_SYS_CLASS_NET_ROOT/eth0.200" \
  "$MERV_SYS_CLASS_NET_ROOT/wl0.1" "$MERV_SYS_CLASS_NET_ROOT/eth0" \
  "$MERV_SYS_CLASS_NET_ROOT/br0/brif" \
  "$MERV_SYS_CLASS_NET_ROOT/br100/brif" \
  "$MERV_SYS_CLASS_NET_ROOT/br200/brif" || exit 1
reset_membership() {
  for _rms_iface in lan_a eth0.200 wl0.1 eth0; do
    rm -f "$MERV_SYS_CLASS_NET_ROOT"/br*/brif/"$_rms_iface"
  done
}
reset_membership
: > "$MERV_SYS_CLASS_NET_ROOT/br200/brif/lan_a"
assert_rc 'correct bridge exact membership' 0 merv_exact_bridge_membership lan_a 200
reset_membership
: > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/lan_a"
assert_rc 'br0 is not a managed VLAN bridge' 1 merv_exact_bridge_membership lan_a 200
reset_membership
: > "$MERV_SYS_CLASS_NET_ROOT/br100/brif/lan_a"
assert_rc 'wrong VLAN bridge is rejected' 1 merv_exact_bridge_membership lan_a 200
reset_membership
: > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/lan_a"
: > "$MERV_SYS_CLASS_NET_ROOT/br200/brif/lan_a"
assert_rc 'multi-bridge membership is rejected' 1 merv_exact_bridge_membership lan_a 200
reset_membership
assert_rc 'absent bridge membership is rejected' 1 merv_exact_bridge_membership lan_a 200

# Older firmware may expose bridge members on indented continuation rows in
# `brctl show`; exercise the parser without a sysfs membership proof. The
# fallback must retain the owning bridge and compare interface names exactly.
brctl() {
  case "$1" in
    show) printf '%s\n' "$FAKE_BRCTL_SHOW" ;;
  esac
  return 0
}
FAKE_BRCTL_SHOW=$(printf '%s\n' \
  'bridge name     bridge id               STP enabled     interfaces' \
  'br200           8000.000000000000       no              eth0.200' \
  '                                                        lan_a' \
  '                                                        wl0.1' \
  'br0             8000.000000000001       no              eth0' \
  '                                                        lan_ab')
assert_rc 'brctl continuation membership is exact' 0 merv_exact_bridge_membership lan_a 200
assert_rc 'brctl tagged first member is exact' 0 merv_exact_bridge_membership eth0.200 200
assert_rc 'brctl wireless continuation membership is exact' 0 merv_exact_bridge_membership wl0.1 200
assert_rc 'brctl second bridge first member is exact' 0 merv_exact_bridge_membership eth0 0
FAKE_BRCTL_SHOW=$(printf '%s\n' \
  'bridge name     bridge id               STP enabled     interfaces' \
  'br200           8000.000000000000       no              lan_a' \
  '                                                        wl0.1' \
  'br100           8000.000000000002       no              lan_b')
assert_rc 'brctl first member and tagged wireless continuity are exact' 0 merv_exact_bridge_membership lan_a 200
FAKE_BRCTL_SHOW=$(printf '%s\n' \
  'bridge name     bridge id               STP enabled     interfaces' \
  'br200           8000.000000000000       no              eth0' \
  '                                                        lan_ab')
assert_rc 'brctl prefix member is rejected' 1 merv_exact_bridge_membership lan_a 200
FAKE_BRCTL_SHOW=$(printf '%s\n' \
  'bridge name     bridge id               STP enabled     interfaces' \
  'br200           8000.000000000000       no              eth0' \
  'br100           8000.000000000002       no              lan_a')
assert_rc 'brctl wrong bridge is rejected' 1 merv_exact_bridge_membership lan_a 200

# Exercise the real wireless inventory producer, JSON readers and node filter
# together. Only the device NVRAM read is replaced by a fixed record file;
# the producer and its JSON/filter dependencies remain production code.
(
  pass() { printf 'PASS: %s\n' "$1"; }
  LIB_NODE_JOBS_LOADED=1
  . "$BASE_DIR/settings/lib_json.sh" || exit 1
  . "$BASE_DIR/settings/lib_radio.sh" || exit 1
  . "$BASE_DIR/settings/lib_ssid_filter.sh" || exit 1
  . "$BASE_DIR/settings/lib_mervqt.sh" || exit 1
  . "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 1

  WIRELESS_SETTINGS="$TEST_ROOT/wireless-settings.json"
  HW_SETTINGS_FILE="$TEST_ROOT/hardware-settings.json"
  WIRELESS_NVRAM="$TEST_ROOT/wireless-nvram.data"
  MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT/nvram-cache"
  MERV_NVRAM_INVENTORY_SCOPE=expected-state-wireless
  mkdir -p "$MERV_NVRAM_INVENTORY_ROOT" || exit 1
  cat >"$WIRELESS_SETTINGS" <<'WIRELESS_JSON'
{
  "Hardware": {
    "MAX_SSIDS": "3"
  },
  "Limits": {
    "MAX_SSID_CAP": "16"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "first",
      "SSID_02": "second",
      "SSID_03": "third",
      "SSID_04": "shared",
      "SSID_05": "node-only"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN,NODE1",
      "SSIDassign_05": "NODE1"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "188",
      "VLAN_03": "189",
      "VLAN_04": "187",
      "VLAN_05": "190"
    }
  }
}
WIRELESS_JSON
  cat >"$HW_SETTINGS_FILE" <<'HARDWARE_JSON'
{
  "Hardware": {
    "MAX_SSIDS": "12"
  }
}
HARDWARE_JSON
  cat >"$WIRELESS_NVRAM" <<'NVRAM'
wl0.1_ssid=first
wl0.1_ifname=wl0.1
wl1.1_ssid=second
wl1.1_ifname=wl1.1
wl2.1_ssid=third
wl2.1_ifname=wl2.1
wl0.2_ssid=shared
wl0.2_ifname=wl0.2
wl1.2_ssid=node-only
wl1.2_ifname=wl1.2
NVRAM
  merv_nvram_inventory_read() {
    printf '%s\n' read >>"$TEST_ROOT/wireless-nvram.trace"
    MERV_NVRAM_INVENTORY_FILE=$WIRELESS_NVRAM
    [ -f "$MERV_NVRAM_INVENTORY_FILE" ] && [ ! -L "$MERV_NVRAM_INVENTORY_FILE" ]
  }
  SETTINGS_FILE=$WIRELESS_SETTINGS
  unset MAX_SSIDS MERV_NODE_ID NODE_ID
  _wireless_expected='wl0.1 187
wl1.1 188
wl2.1 189
wl0.2 187'
  _wireless_actual=$(merv_mac_build_expected_iface_vid) || exit 1
  assert_eq 'cold hardware context reads Hardware.MAX_SSIDS and preserves caller scope' \
    "$_wireless_actual" "$_wireless_expected"
  [ "${MAX_SSIDS+x}" != x ] || fail 'cold producer leaked MAX_SSIDS into its caller'

  (
    MAX_SSIDS=2
    HW_SETTINGS_FILE="$TEST_ROOT/missing-hardware-settings.json"
    _initialized_actual=$(merv_mac_build_expected_iface_vid) || exit 1
    assert_eq 'initialized MAX_SSIDS keeps existing two-slot semantics' \
      "$_initialized_actual" 'wl0.1 187
wl1.1 188'
    [ "$MAX_SSIDS" = 2 ] || fail 'initialized producer changed its caller MAX_SSIDS'
  ) || exit 1
  pass 'cold hardware settings and initialized caller context behave correctly'

  refuse_wireless_count() {
    if merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
      fail 'missing or invalid hardware SSID count produced a successful inventory'
    fi
  }
  unset MAX_SSIDS
  HW_SETTINGS_FILE="$TEST_ROOT/missing-hardware-settings.json"
  refuse_wireless_count
  for _invalid_count in 0 -1 +1 invalid 99999999999999999999999999; do
    cat >"$HW_SETTINGS_FILE" <<INVALID_HARDWARE_JSON
{
  "Hardware": {
    "MAX_SSIDS": "$_invalid_count"
  }
}
INVALID_HARDWARE_JSON
    refuse_wireless_count
  done
  cat >"$HW_SETTINGS_FILE" <<'MISSING_HARDWARE_JSON'
{
  "Hardware": {}
}
MISSING_HARDWARE_JSON
  refuse_wireless_count
  pass 'missing and invalid hardware counts fail closed'

  HW_SETTINGS_FILE="$TEST_ROOT/hardware-settings.json"
  MERV_NODE_ID=1
  _node_expected='wl0.2 187
wl1.2 190'
  assert_eq 'MAIN/NODE1 shared and node-only filtering' \
    "$(merv_mac_build_expected_iface_vid)" "$_node_expected"
  MERV_NODE_ID=2
  _empty_status=0
  _empty_actual=$(merv_mac_build_expected_iface_vid) || _empty_status=$?
  [ "$_empty_status" = 0 ] && [ -z "$_empty_actual" ] ||
    fail 'valid empty NODE2 assignment was not accepted as an empty inventory'
  pass 'MAIN, shared, NODE1-only and valid empty assignments filter correctly'

  unset MERV_NODE_ID
  sed 's/"MAX_SSID_CAP": "16"/"MAX_SSID_CAP": "3"/' \
    "$WIRELESS_SETTINGS" >"$TEST_ROOT/wireless-settings-capped.json"
  SETTINGS_FILE="$TEST_ROOT/wireless-settings-capped.json"
  assert_eq 'hardware slot cap remains effective' \
    "$(merv_mac_build_expected_iface_vid)" 'wl0.1 187
wl1.1 188
wl2.1 189'
  pass 'configured slot cap remains effective'

  : >"$TEST_ROOT/wireless-nvram.trace"
  SETTINGS_FILE="$WIRELESS_SETTINGS"
  merv_iface_vid_cache_enable || fail 'could not enable real expected-interface cache'
  assert_eq 'cached cold producer inventory' "$(merv_iface_vid_list)" "$_wireless_expected"
  assert_eq 'cached producer result is reused' "$(merv_iface_vid_list)" "$_wireless_expected"
  assert_eq 'derived cache avoids a second NVRAM read' \
    "$(wc -l <"$TEST_ROOT/wireless-nvram.trace" | tr -d '[:space:]')" 1
  merv_iface_vid_cache_invalidate || fail 'could not invalidate expected-interface cache'
  assert_eq 'invalidated cache rebuilds from real producer' "$(merv_iface_vid_list)" "$_wireless_expected"
  assert_eq 'invalidation permits one fresh NVRAM read' \
    "$(wc -l <"$TEST_ROOT/wireless-nvram.trace" | tr -d '[:space:]')" 2
  pass 'real producer JSON/filter path remains compatible with expected-interface cache'
) || fail 'wireless inventory regression failed'

. "$BASE_DIR/settings/mac_shield_snapshot.sh" || fail 'could not load MAC snapshot helpers'
CACHE_TRACE="$TEST_ROOT/cache.trace"
CACHE_MODE=error
warn() { :; }
merv_mac_build_expected_iface_vid() {
  printf '%s\n' "$CACHE_MODE" >> "$CACHE_TRACE"
  [ "$CACHE_MODE" = valid ] || return 1
  return 0
}
merv_iface_vid_cache_enable
assert_rc 'first cache error' 1 merv_iface_vid_list
assert_rc 'cached error stays an error' 1 merv_iface_vid_list
assert_eq 'error state calls builder once' "$(wc -l < "$CACHE_TRACE" | tr -d '[:space:]')" 1
merv_iface_vid_cache_invalidate
CACHE_MODE=valid
assert_rc 'valid known-empty state' 0 merv_iface_vid_list
assert_rc 'cached known-empty state' 0 merv_iface_vid_list
assert_eq 'valid empty state calls builder once after invalidation' "$(wc -l < "$CACHE_TRACE" | tr -d '[:space:]')" 2
CACHE_MODE=error
merv_iface_vid_cache_invalidate
assert_rc 'snapshot precondition rejects unknown expected state' 1 merv_mac_snapshot_preconditions_ok

printf 'EXPECTED_STATE_CONTRACT_OK\n'

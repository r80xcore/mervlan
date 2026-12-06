#!/bin/sh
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

# Issue #59: protected vs active views, derived cache isolation, conflict
# detection, producer error propagation, dormant bridge safety, and snapshot
# preconditions over real validated inventory data.
ISSUE59_ROOT="$TEST_ROOT/issue59-views"
ISSUE59_BIN="$ISSUE59_ROOT/bin"
ISSUE59_SYS="$ISSUE59_ROOT/sys/class/net"
mkdir -p "$ISSUE59_ROOT/inv" "$ISSUE59_BIN" "$ISSUE59_SYS/br0/brif" "$ISSUE59_SYS/br50/brif" "$ISSUE59_SYS/br99/brif" || exit 1
PATH="$ISSUE59_BIN:$PATH"
export PATH
cat > "$ISSUE59_BIN/nvram" <<'EOF_NV59'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
cat "${ISSUE59_NVRAM_RAW:?}"
EOF_NV59
chmod 700 "$ISSUE59_BIN/nvram" || exit 1
merv_has() { command -v "$1" >/dev/null 2>&1; }
_merv_log_err() { :; }
unset LIB_SSH_LOADED LIB_MAC_SHIELD_SNAPSHOT_LOADED
. "$BASE_DIR/settings/lib_ssh.sh" || fail 'could not load lib_ssh for timeout helper'
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || fail 'could not reload real snapshot helpers'
MERV_SSH_TMPDIR="$ISSUE59_ROOT/inv"
MERV_NVRAM_INVENTORY_ROOT="$ISSUE59_ROOT/inv"
MERV_NVRAM_INVENTORY_SCOPE=issue59-views
MERV_SYS_CLASS_NET_ROOT="$ISSUE59_SYS"
MAX_SSIDS=2
export MERV_SSH_TMPDIR MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MERV_SYS_CLASS_NET_ROOT MAX_SSIDS
mervqt_valid_vid() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge 2 ] && [ "$1" -le 4094 ]; }
mervqt_valid_wl_subif() { case "$1" in wl[0-9]*.*) return 0 ;; *) return 1 ;; esac; }
merv_is_wl_vap_iface() {
  case "${1:-}" in
    wl[0-9]*.*)
      case "${1#wl}" in
        *[!0-9.]*|.*|*.) return 1 ;;
      esac
      case "${1#*.}" in
        ''|*[!0-9]*|*.*) return 1 ;;
        *) return 0 ;;
      esac
      ;;
    *) return 1 ;;
  esac
}
merv_cap_ssids() { printf '%s\n' "${MAX_SSIDS:-2}"; }
ISSUE59_SLOT1_SSID=Guests
ISSUE59_SLOT1_VID=50
ISSUE59_SLOT2_SSID=''
ISSUE59_SLOT2_VID=none
get_ssid_slot_value() {
  case "$1" in
    1) printf '%s\n' "$ISSUE59_SLOT1_SSID" ;;
    2) printf '%s\n' "$ISSUE59_SLOT2_SSID" ;;
    *) printf '\n' ;;
  esac
}
get_vlan_slot_value() {
  case "$1" in
    1) printf '%s\n' "$ISSUE59_SLOT1_VID" ;;
    2) printf '%s\n' "$ISSUE59_SLOT2_VID" ;;
    *) printf 'none\n' ;;
  esac
}

ISSUE59_NVRAM_RAW="$ISSUE59_ROOT/nvram.raw"
export ISSUE59_NVRAM_RAW

# Matrix: 2 enabled + 1 disabled => protected=3, active=2; cache isolation
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_2E1D'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_2E1D
merv_iface_vid_cache_enable || fail 'issue59 cache enable'
_active_first=$(merv_iface_vid_active_list) || fail 'active list 2+1 failed'
_prot_after=$(merv_iface_vid_list) || fail 'protected list 2+1 failed'
assert_eq '2+1 active count' "$(printf '%s\n' "$_active_first" | sed '/^$/d' | wc -l | tr -d '[:space:]')" 2
assert_eq '2+1 protected count (cache not poisoned by active)' "$(printf '%s\n' "$_prot_after" | sed '/^$/d' | wc -l | tr -d '[:space:]')" 3
merv_iface_vid_cache_invalidate || fail 'cache invalidate before active second'
_prot_first=$(merv_iface_vid_list) || fail 'protected first 2+1 failed'
_active_second=$(merv_iface_vid_active_list) || fail 'active second 2+1 failed'
assert_eq '2+1 protected first count' "$(printf '%s\n' "$_prot_first" | sed '/^$/d' | wc -l | tr -d '[:space:]')" 3
assert_eq '2+1 active second count' "$(printf '%s\n' "$_active_second" | sed '/^$/d' | wc -l | tr -d '[:space:]')" 2

# Matrix: all disabled => protected=3, active=0
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_0E3D'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=0
EOF_0E3D
merv_iface_vid_cache_invalidate || fail 'cache invalidate all-disabled'
assert_eq 'all-disabled protected count' "$(merv_iface_vid_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 3
assert_eq 'all-disabled active count' "$(merv_iface_vid_active_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 0

# Snapshot preconditions on all-disabled: detached passes; in br0 or wrong bridge fails; unknown fails
rm -rf "$ISSUE59_SYS"/wl* "$ISSUE59_SYS"/br*/brif/*
assert_rc 'preconditions accept all-disabled detached VAPs' 0 merv_mac_snapshot_preconditions_ok
: > "$ISSUE59_SYS/br0/brif/wl2.2"
assert_rc 'preconditions reject dormant VAP in br0 even when active view is empty' 1 merv_mac_snapshot_preconditions_ok
rm -f "$ISSUE59_SYS/br0/brif/wl2.2"
: > "$ISSUE59_SYS/br99/brif/wl2.2"
assert_rc 'preconditions reject dormant VAP in wrong bridge' 1 merv_mac_snapshot_preconditions_ok
rm -f "$ISSUE59_SYS/br99/brif/wl2.2"
: > "$ISSUE59_SYS/br50/brif/wl2.2"
assert_rc 'preconditions accept dormant VAP exclusively in expected VLAN bridge' 0 merv_mac_snapshot_preconditions_ok
rm -f "$ISSUE59_SYS/br50/brif/wl2.2"

# Matrix: all enabled => protected=3, active=3; absent enabled fails preconditions
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_3E0D'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=1
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_3E0D
merv_iface_vid_cache_invalidate || fail 'cache invalidate all-enabled'
assert_eq 'all-enabled protected count' "$(merv_iface_vid_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 3
assert_eq 'all-enabled active count' "$(merv_iface_vid_active_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 3
assert_rc 'preconditions reject absent enabled VAP' 1 merv_mac_snapshot_preconditions_ok

# Conflicting iface->VID assignments cannot be hidden by deduplication
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_CONFLICT'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=Other
wl0.2_ifname=wl0.1
wl0.2_bss_enabled=1
EOF_CONFLICT
ISSUE59_SLOT2_SSID=Other
ISSUE59_SLOT2_VID=60
merv_iface_vid_cache_invalidate || fail 'cache invalidate conflict'
assert_rc 'conflicting iface->VID fails closed in protected builder' 65 merv_mac_build_expected_iface_vid protected
assert_rc 'conflicting iface->VID fails closed in active builder' 65 merv_mac_build_expected_iface_vid active
ISSUE59_SLOT2_SSID=''
ISSUE59_SLOT2_VID=none

# Malformed/missing inventory cannot become empty active success
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_BAD'
wl0.1_bss_enabled=2
EOF_BAD
merv_iface_vid_cache_invalidate || fail 'cache invalidate malformed'
assert_rc 'malformed inventory fails protected list' 1 merv_iface_vid_list
assert_rc 'malformed inventory fails active list' 1 merv_iface_vid_active_list

# Corrupt .data inventory after read still fails AWK builder cleanly (never empty success)
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_PROD'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
EOF_PROD
merv_iface_vid_cache_invalidate || fail 'cache invalidate producer test'
merv_nvram_inventory_read || fail 'producer test inventory read'
printf '%s\n' 'wl0.1_ssid=Guests' 'wl0.1_ifname=wl0.1' 'wl0.1_bss_enabled=2' > "$MERV_NVRAM_INVENTORY_FILE" || exit 1
merv_nvram_inventory_read() { return 0; }
assert_rc 'corrupt .data inventory fails builder with rc 65' 65 merv_mac_build_expected_iface_vid active
assert_rc 'corrupt .data inventory fails protected list' 1 merv_iface_vid_list
assert_rc 'corrupt .data inventory fails active list' 65 merv_iface_vid_active_list
unset LIB_MAC_SHIELD_SNAPSHOT_LOADED
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || fail 'restore snapshot after corrupt .data test'
merv_iface_vid_cache_enable || fail 're-enable cache after corrupt .data test'

# R1-D: Case-insensitive dormant SSID aligns between merv_nvram_ssid_all_disabled and builders
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_R1D'
wl2.2_ssid=guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_R1D
merv_iface_vid_cache_invalidate || fail 'cache invalidate R1-D'
rm -rf "$ISSUE59_SYS"/wl* "$ISSUE59_SYS"/br*/brif/*
assert_rc 'R1-D case-insensitive unique disabled slot counts as dormant' 0 merv_nvram_ssid_all_disabled Guests
_r1d_prot=$(merv_iface_vid_list) || fail 'R1-D protected list failed'
_r1d_act=$(merv_iface_vid_active_list) || fail 'R1-D active list failed'
assert_eq 'R1-D protected view covers case-insensitive dormant wl2.2' "$(printf '%s\n' "$_r1d_prot" | sed '/^$/d')" 'wl2.2 50'
assert_eq 'R1-D active view omits dormant wl2.2' "$(printf '%s\n' "$_r1d_act" | sed '/^$/d')" ''
assert_rc 'R1-D preconditions accept detached case-insensitive dormant VAP' 0 merv_mac_snapshot_preconditions_ok
: > "$ISSUE59_SYS/br0/brif/wl2.2"
assert_rc 'R1-D preconditions reject case-insensitive dormant VAP in br0' 1 merv_mac_snapshot_preconditions_ok
rm -f "$ISSUE59_SYS/br0/brif/wl2.2"

# R1-D: Ambiguous case-insensitive disabled slots are rejected uniformly
cat > "$ISSUE59_NVRAM_RAW" <<'EOF_R1D_AMBIG'
wl0.1_ssid=guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl2.2_ssid=GUESTS
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_R1D_AMBIG
merv_iface_vid_cache_invalidate || fail 'cache invalidate R1-D ambig'
assert_rc 'R1-D ambiguous case-insensitive disabled returns 1 (not dormant)' 1 merv_nvram_ssid_all_disabled Guests
assert_eq 'R1-D ambiguous protected view empty' "$(merv_iface_vid_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 0
assert_eq 'R1-D ambiguous active view empty' "$(merv_iface_vid_active_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" 0

# R1-C + R2-C: Contradictory enabled/disabled aliases for same ifname across explicit, empty, and absent ifname variants in both orders
for _r1c_mode in explicit empty absent; do
  case "$_r1c_mode" in
    explicit) _r1c_line='wl2.2_ifname=wl2.2' ;;
    empty)    _r1c_line='wl2.2_ifname=' ;;
    absent)   _r1c_line='' ;;
  esac
  for _r1c_ord in dis_first en_first; do
    if [ "$_r1c_ord" = dis_first ]; then
      {
        printf 'wl2.2_ssid=Guests\n'
        [ -n "$_r1c_line" ] && printf '%s\n' "$_r1c_line"
        printf 'wl2.2_bss_enabled=0\nwl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\n'
      } > "$ISSUE59_NVRAM_RAW"
    else
      {
        printf 'wl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\nwl2.2_ssid=Guests\n'
        [ -n "$_r1c_line" ] && printf '%s\n' "$_r1c_line"
        printf 'wl2.2_bss_enabled=0\n'
      } > "$ISSUE59_NVRAM_RAW"
    fi
    merv_iface_vid_cache_invalidate || fail "cache invalidate R2-C $_r1c_mode $_r1c_ord"
    merv_nvram_inventory_read || fail "read R2-C $_r1c_mode $_r1c_ord"
    assert_rc "R2-C $_r1c_mode $_r1c_ord alias helper detects conflict" 0 merv_nvram_iface_alias_conflict wl2.2 "$MERV_NVRAM_INVENTORY_FILE"
    assert_rc "R2-C $_r1c_mode $_r1c_ord dormant helper fails closed with rc 2" 2 merv_nvram_ssid_all_disabled Guests
    assert_rc "R2-C $_r1c_mode $_r1c_ord active list rejects contradictory alias" 65 merv_iface_vid_active_list
    assert_rc "R2-C $_r1c_mode $_r1c_ord preconditions fail closed" 1 merv_mac_snapshot_preconditions_ok
  done
done

# R2-A: Restore protected-state compatibility for legacy quoted SSIDs, missing/empty ifnames,
# and custom/internal-named VAPs without promoting operationally ineligible VAPs into active view.
LEGACY_BUILDER="$ISSUE59_ROOT/legacy_builder.sh"
HAS_LEGACY_GIT=0
if command -v git >/dev/null 2>&1 && git -C "$BASE_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
  git -C "$BASE_DIR" show HEAD:settings/mac_shield_snapshot.sh \
    | awk '/^merv_mac_build_expected_iface_vid\(\)/{f=1} f{print} f && /^}$/{exit}' > "$LEGACY_BUILDER" || exit 1
  HAS_LEGACY_GIT=1
fi

check_r2a_case() {
  _r2a_label="$1"
  _r2a_exp_prot="$2"
  _r2a_exp_act="$3"
  merv_iface_vid_cache_invalidate || fail "R2-A invalidate $_r2a_label"
  _r2a_prot=$(merv_mac_build_expected_iface_vid protected) || fail "R2-A protected failed: $_r2a_label"
  _r2a_act=$(merv_mac_build_expected_iface_vid active) || fail "R2-A active failed: $_r2a_label"
  assert_eq "R2-A $_r2a_label protected" "$(printf '%s' "$_r2a_prot" | tr '\n' '|')" "$_r2a_exp_prot"
  assert_eq "R2-A $_r2a_label active" "$(printf '%s' "$_r2a_act" | tr '\n' '|')" "$_r2a_exp_act"
  if [ "$HAS_LEGACY_GIT" -eq 1 ]; then
    _r2a_leg=$(
      (
        . "$LEGACY_BUILDER"
        merv_mac_build_expected_iface_vid
      )
    ) || fail "R2-A legacy HEAD builder failed: $_r2a_label"
    assert_eq "R2-A $_r2a_label matches HEAD protected output" "$(printf '%s' "$_r2a_prot" | tr '\n' '|')" "$(printf '%s' "$_r2a_leg" | tr '\n' '|')"
  fi
}

# Fixture A (quoted SSID) disabled & enabled
printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureA-disabled' 'wl2.2 50' ''
printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureA-enabled-quoted' 'wl2.2 50' ''

# Fixture B (empty ifname) and absent ifname, disabled & enabled
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureB-empty-ifname-disabled' 'wl2.2 50' ''
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureB-empty-ifname-enabled' 'wl2.2 50' ''
printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'absent-ifname-disabled' 'wl2.2 50' ''

# Fixture C (explicit alternate wl2.3 without wl2.3_ssid) disabled & enabled
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=wl2.3\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureC-wl2.3-disabled' 'wl2.3 50' ''
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=wl2.3\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'FixtureC-wl2.3-internal-enabled' 'wl2.3 50' ''

# Single-quoted legacy SSID + padded NVRAM quotes
printf "wl2.2_ssid='Guests'\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n" > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'single-quoted-SSID' 'wl2.2 50' ''
printf 'wl2.2_ssid= "Guests" \nwl2.2_ifname="wl2.2"\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
check_r2a_case 'padded-quoted-SSID-and-ifname' 'wl2.2 50' ''

# R2-B: Consistent UTF-8 / punctuation / backslash / case-folding normalization
assert_eq 'R2-B norm Swedish' "$(merv_normalize_ssid 'Gäster ÅÄÖ åäö Café')" 'Gäster ÅÄÖ åäö Café'
assert_eq 'R2-B norm emoji' "$(merv_normalize_ssid 'Guest📶Home🔥')" 'Guest📶Home🔥'
assert_eq 'R2-B norm smart dashes' "$(merv_normalize_ssid 'Guest—WiFi–5G')" 'Guest-WiFi-5G'
assert_eq 'R2-B norm smart quotes' "$(merv_normalize_ssid '‘Guest’ “Net”')" "'Guest' \"Net\""
_r2b_bom=$(printf '\357\273\277  \342\200\213Guest\342\200\214Net\342\200\215 \r ')
assert_eq 'R2-B norm BOM and zero-width' "$(merv_normalize_basic "$_r2b_bom")" 'GuestNet'
assert_eq 'R2-B norm literal backslash' "$(merv_normalize_ssid 'Guest\n\t\\Net')" 'Guest\n\t\\Net'

for _r2b_pair in \
  'ascii|Guests|Guests|wl2.2 50|1' \
  'swedish|Gäster ÅÄÖ åäö Café|Gäster ÅÄÖ åäö Café|wl2.2 50|1' \
  'emoji|Guest📶Home🔥|Guest📶Home🔥|wl2.2 50|1' \
  'smartdash|Guest—WiFi–5G|Guest—WiFi–5G|wl2.2 50|1' \
  'smartquote|‘Guest’ “Net”|‘Guest’ “Net”|wl2.2 50|1' \
  'literalbs|Guest\n\t\\Net|Guest\n\t\\Net|wl2.2 50|1' \
  'ci-ascii|Guests|guests|wl2.2 50|1'; do
  _r2b_name=${_r2b_pair%%|*}
  _r2b_rest=${_r2b_pair#*|}
  _r2b_cfg=${_r2b_rest%%|*}
  _r2b_rest=${_r2b_rest#*|}
  _r2b_nvr=${_r2b_rest%%|*}
  _r2b_rest=${_r2b_rest#*|}
  _r2b_exp=${_r2b_rest%%|*}
  ISSUE59_SLOT1_SSID="$_r2b_cfg"
  printf 'wl2.2_ssid=%s\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' "$_r2b_nvr" > "$ISSUE59_NVRAM_RAW"
  merv_iface_vid_cache_invalidate || fail "R2-B inv $_r2b_name"
  assert_eq "R2-B active $_r2b_name" "$(merv_mac_build_expected_iface_vid active)" "$_r2b_exp"
  assert_eq "R2-B protected $_r2b_name" "$(merv_mac_build_expected_iface_vid protected)" "$_r2b_exp"
  printf 'wl2.2_ssid=%s\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' "$_r2b_nvr" > "$ISSUE59_NVRAM_RAW"
  merv_iface_vid_cache_invalidate || fail "R2-B inv dormant $_r2b_name"
  assert_rc "R2-B dormant $_r2b_name" 0 merv_nvram_ssid_all_disabled "$_r2b_cfg"
done

# R2-B: BOM + zero-width NVRAM record (without ASCII CR which validator rejects as cntrl) and ambiguity rejection
_r2b_bom_nvr=$(printf '\357\273\277  \342\200\213Guest\342\200\214Net\342\200\215  ')
ISSUE59_SLOT1_SSID='GuestNet'
printf 'wl2.2_ssid=%s\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' "$_r2b_bom_nvr" > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'R2-B BOM inv'
assert_eq 'R2-B active BOM/ZW' "$(merv_mac_build_expected_iface_vid active)" 'wl2.2 50'
assert_eq 'R2-B protected BOM/ZW' "$(merv_mac_build_expected_iface_vid protected)" 'wl2.2 50'

ISSUE59_SLOT1_SSID='Gäster Café'
printf 'wl2.2_ssid=gäster café\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'R2-B UTF-8 case mismatch check'
assert_eq 'R2-B case ASCII Guests ambiguous rejection prep' '' ''
ISSUE59_SLOT1_SSID='Guests'
printf 'wl0.1_ssid=guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\nwl2.2_ssid=GUESTS\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'R2-B ambig inv'
assert_eq 'R2-B ambiguous active empty' "$(merv_mac_build_expected_iface_vid active)" ''
assert_eq 'R2-B ambiguous protected empty' "$(merv_mac_build_expected_iface_vid protected)" ''
assert_rc 'R2-B ambiguous dormant returns 1' 1 merv_nvram_ssid_all_disabled Guests
ISSUE59_SLOT1_SSID=Guests

# Dormant bridge safety: malformed/incomplete sysfs and brctl observations fail closed
DORMANT_SYS="$ISSUE59_ROOT/dormant-sys"
mkdir -p "$DORMANT_SYS/br0" || exit 1
MERV_SYS_CLASS_NET_ROOT="$DORMANT_SYS"
export MERV_SYS_CLASS_NET_ROOT
# R1-A: partial sysfs (br50/brif/wl2.2 exists, br0 lacks brif) MUST NOT return 0 before checking brctl
mkdir -p "$DORMANT_SYS/br50/brif" || exit 1
: > "$DORMANT_SYS/br50/brif/wl2.2"
unset -f brctl 2>/dev/null || true
assert_rc 'R1-A partial sysfs with br50 match but no brctl fails closed' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br50            8000.000000000000       no              wl2.2' \
    'br0             8000.000000000001       yes             wl2.2'
}
assert_rc 'R1-A partial sysfs falls back to brctl and rejects br0 membership' 1 merv_dormant_vap_bridge_safe wl2.2 50
rm -rf "$DORMANT_SYS/br50"

# R1-A: legitimate Linux /sys/class/net symlinked bridge directories succeed without brctl
SYMLINK_SYS="$ISSUE59_ROOT/symlink-sys"
SYMLINK_TGT="$ISSUE59_ROOT/symlink-targets"
mkdir -p "$SYMLINK_SYS" "$SYMLINK_TGT/br0/brif" "$SYMLINK_TGT/br50/brif" || exit 1
if ln -s "$SYMLINK_TGT/br0" "$SYMLINK_SYS/br0" 2>/dev/null &&
   ln -s "$SYMLINK_TGT/br50" "$SYMLINK_SYS/br50" 2>/dev/null; then
  MERV_SYS_CLASS_NET_ROOT="$SYMLINK_SYS"
  export MERV_SYS_CLASS_NET_ROOT
  unset -f brctl 2>/dev/null || true
  assert_rc 'R1-A symlinked bridge dirs accept detached VAP without brctl' 0 merv_dormant_vap_bridge_safe wl2.2 50
  : > "$SYMLINK_TGT/br50/brif/wl2.2"
  assert_rc 'R1-A symlinked bridge dirs accept exclusive br50 VAP without brctl' 0 merv_dormant_vap_bridge_safe wl2.2 50
  rm -f "$SYMLINK_TGT/br50/brif/wl2.2"
  : > "$SYMLINK_TGT/br0/brif/wl2.2"
  assert_rc 'R1-A symlinked bridge dirs reject br0 VAP without brctl' 1 merv_dormant_vap_bridge_safe wl2.2 50
  MERV_SYS_CLASS_NET_ROOT="$DORMANT_SYS"
  export MERV_SYS_CLASS_NET_ROOT
fi

# Incomplete sysfs (br0 lacks brif) without brctl fails closed
unset -f brctl 2>/dev/null || true
assert_rc 'dormant bridge safe rejects incomplete sysfs without brctl' 1 merv_dormant_vap_bridge_safe wl2.2 50
# Incomplete sysfs (br0 lacks brif) and failing/malformed/missing brctl
brctl() { return 1; }
assert_rc 'dormant bridge safe rejects incomplete sysfs + failing brctl' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() { printf '%s\n' 'garbage without header'; }
assert_rc 'dormant bridge safe rejects malformed brctl output' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() { printf '%s\n' 'bridge name     bridge id               STP enabled     interfaces'; }
assert_rc 'dormant bridge safe rejects header-only brctl output' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    '                                                        wl2.2'
}
assert_rc 'dormant bridge safe rejects indented continuation before bridge row' 1 merv_dormant_vap_bridge_safe wl2.2 50
# R1-B: strict brctl show field validation
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             garbage                 garbage'
}
assert_rc 'R1-B rejects malformed bridge id and STP fields' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.00000000000        no              eth0'
}
assert_rc 'R1-B rejects invalid bridge id length' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       maybe           eth0'
}
assert_rc 'R1-B rejects invalid STP enabled token' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       no              eth0    extra'
}
assert_rc 'R1-B rejects multi-token main bridge row' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       no              eth0' \
    '                                                        eth1    wl2.2'
}
assert_rc 'R1-B rejects multi-token continuation row' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       no              eth0'
}
assert_rc 'dormant bridge safe accepts detached VAP in valid brctl output' 0 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       yes             eth0' \
    '                                                        eth1'
}
assert_rc 'R1-B accepts valid yes STP and continuation row' 0 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br0             8000.000000000000       no              eth0' \
    '                                                        wl2.2'
}
assert_rc 'dormant bridge safe rejects VAP in br0 via brctl' 1 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br50            8000.000000000000       no              eth0.50' \
    '                                                        wl2.2'
}
assert_rc 'dormant bridge safe accepts VAP exclusively in br50 via brctl' 0 merv_dormant_vap_bridge_safe wl2.2 50
brctl() {
  printf '%s\n' \
    'bridge name     bridge id               STP enabled     interfaces' \
    'br50            8000.000000000000       no              wl2.2' \
    'br99            8000.000000000001       no              wl2.2'
}
assert_rc 'dormant bridge safe rejects multi-bridge VAP via brctl' 1 merv_dormant_vap_bridge_safe wl2.2 50

# R3-A + R3-B: State consistency across protected, active, classified, and snapshot preconditions
MERV_SYS_CLASS_NET_ROOT="$ISSUE59_SYS"
export MERV_SYS_CLASS_NET_ROOT
ISSUE59_SLOT1_SSID=Guests
ISSUE59_SLOT1_VID=50
ISSUE59_SLOT2_SSID=''
ISSUE59_SLOT2_VID=none
rm -rf "$ISSUE59_SYS"/wl* "$ISSUE59_SYS"/br*/brif/*
mkdir -p "$ISSUE59_SYS/wl2.2" "$ISSUE59_SYS/wl2.3" || exit 1

# QA-A1 in both record orders: disabled quoted wl2.2 + enabled lowercase wl2.3
for _qaa1_ord in dis_first en_first; do
  if [ "$_qaa1_ord" = dis_first ]; then
    printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\nwl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
  else
    printf 'wl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\nwl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
  fi
  merv_iface_vid_cache_invalidate || fail "QA-A1 inv $_qaa1_ord"
  _qa_prot=$(merv_mac_build_expected_iface_vid protected | tr '\n' '|')
  _qa_act=$(merv_mac_build_expected_iface_vid active | tr '\n' '|')
  _qa_cls=$(merv_mac_build_expected_iface_vid classified | tr '\n' '|')
  assert_eq "QA-A1 $_qaa1_ord protected covers both wl2.2 and wl2.3" "$_qa_prot" 'wl2.2 50|wl2.3 50|'
  assert_eq "QA-A1 $_qaa1_ord active has wl2.3" "$_qa_act" 'wl2.3 50|'
  case "|$_qa_cls" in
    *"|wl2.2 50 dormant|"*) ;;
    *) fail "QA-A1 $_qaa1_ord classified missing wl2.2 dormant ($_qa_cls)" ;;
  esac
  case "|$_qa_cls" in
    *"|wl2.3 50 strict|"*) ;;
    *) fail "QA-A1 $_qaa1_ord classified missing wl2.3 strict ($_qa_cls)" ;;
  esac
  rm -f "$ISSUE59_SYS"/br*/brif/*
  assert_rc "QA-A1 $_qaa1_ord preconditions reject absent active wl2.3" 1 merv_mac_snapshot_preconditions_ok
  : > "$ISSUE59_SYS/br50/brif/wl2.3"
  assert_rc "QA-A1 $_qaa1_ord preconditions accept wl2.3 in br50 with detached wl2.2" 0 merv_mac_snapshot_preconditions_ok
  : > "$ISSUE59_SYS/br0/brif/wl2.2"
  assert_rc "QA-A1 $_qaa1_ord preconditions reject dormant wl2.2 in br0" 1 merv_mac_snapshot_preconditions_ok
done

# QA-A1 normalized punctuation variant
ISSUE59_SLOT1_SSID='Guest—WiFi'
printf 'wl2.2_ssid="Guest—WiFi"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\nwl2.3_ssid=guest-wifi\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'QA-A1 punct inv'
assert_eq 'QA-A1 punct protected union' "$(merv_mac_build_expected_iface_vid protected | tr '\n' '|')" 'wl2.2 50|wl2.3 50|'
assert_eq 'QA-A1 punct active' "$(merv_mac_build_expected_iface_vid active | tr '\n' '|')" 'wl2.3 50|'
assert_eq 'QA-A1 punct classified' "$(merv_mac_build_expected_iface_vid classified | tr '\n' '|')" 'wl2.2 50 dormant|wl2.3 50 strict|'

# Active pair conflicting with protected VID across slots fails closed in all views
ISSUE59_SLOT1_SSID=Guests
ISSUE59_SLOT1_VID=50
ISSUE59_SLOT2_SSID=guests
ISSUE59_SLOT2_VID=60
printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'R3-A vid conflict inv'
assert_rc 'R3-A VID conflict fails protected builder' 65 merv_mac_build_expected_iface_vid protected
assert_rc 'R3-A VID conflict fails active builder' 65 merv_mac_build_expected_iface_vid active
assert_rc 'R3-A VID conflict fails classified builder' 65 merv_mac_build_expected_iface_vid classified
assert_rc 'R3-A VID conflict fails preconditions' 1 merv_mac_snapshot_preconditions_ok
ISSUE59_SLOT2_SSID=''
ISSUE59_SLOT2_VID=none

# R3-B / QA-A2: protected-only enabled / missing BSS / empty BSS must require strict placement
rm -rf "$ISSUE59_SYS"/wl* "$ISSUE59_SYS"/br*/brif/*
for _qaa2_case in empty_en absent_en empty_missing_bss absent_missing_bss empty_blank_bss; do
  case "$_qaa2_case" in
    empty_en)
      printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW" ;;
    absent_en)
      printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW" ;;
    empty_missing_bss)
      printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\n' > "$ISSUE59_NVRAM_RAW" ;;
    absent_missing_bss)
      printf 'wl2.2_ssid=Guests\n' > "$ISSUE59_NVRAM_RAW" ;;
    empty_blank_bss)
      printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=\n' > "$ISSUE59_NVRAM_RAW" ;;
  esac
  merv_iface_vid_cache_invalidate || fail "QA-A2 inv $_qaa2_case"
  assert_eq "QA-A2 $_qaa2_case protected" "$(merv_mac_build_expected_iface_vid protected | tr '\n' '|')" 'wl2.2 50|'
  assert_eq "QA-A2 $_qaa2_case active empty" "$(merv_mac_build_expected_iface_vid active)" ''
  assert_eq "QA-A2 $_qaa2_case classified strict" "$(merv_mac_build_expected_iface_vid classified | tr '\n' '|')" 'wl2.2 50 strict|'
  rm -rf "$ISSUE59_SYS/wl2.2" "$ISSUE59_SYS/br50/brif/wl2.2"
  assert_rc "QA-A2 $_qaa2_case absent VAP fails preconditions" 1 merv_mac_snapshot_preconditions_ok
  mkdir -p "$ISSUE59_SYS/wl2.2" || exit 1
  : > "$ISSUE59_SYS/br50/brif/wl2.2"
  assert_rc "QA-A2 $_qaa2_case strictly placed VAP passes preconditions" 0 merv_mac_snapshot_preconditions_ok
done

# Explicitly disabled empty/absent ifname -> dormant safe absence passes, br0/wrong bridge fails, re-enable restores strict
for _dis_mode in empty_dis absent_dis; do
  if [ "$_dis_mode" = empty_dis ]; then
    printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
  else
    printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=0\n' > "$ISSUE59_NVRAM_RAW"
  fi
  merv_iface_vid_cache_invalidate || fail "R3-B $_dis_mode inv"
  assert_eq "R3-B $_dis_mode classified dormant" "$(merv_mac_build_expected_iface_vid classified | tr '\n' '|')" 'wl2.2 50 dormant|'
  rm -rf "$ISSUE59_SYS/wl2.2" "$ISSUE59_SYS"/br*/brif/*
  assert_rc "R3-B $_dis_mode detached passes preconditions" 0 merv_mac_snapshot_preconditions_ok
  : > "$ISSUE59_SYS/br0/brif/wl2.2"
  assert_rc "R3-B $_dis_mode br0 fails preconditions" 1 merv_mac_snapshot_preconditions_ok
  rm -f "$ISSUE59_SYS/br0/brif/wl2.2"
  : > "$ISSUE59_SYS/br99/brif/wl2.2"
  assert_rc "R3-B $_dis_mode br99 fails preconditions" 1 merv_mac_snapshot_preconditions_ok
  rm -f "$ISSUE59_SYS/br99/brif/wl2.2"
done

# Re-enable after invalidation restores strict requirement
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$ISSUE59_NVRAM_RAW"
merv_iface_vid_cache_invalidate || fail 'R3-B reenable inv'
assert_eq 'R3-B reenable classified strict' "$(merv_mac_build_expected_iface_vid classified | tr '\n' '|')" 'wl2.2 50 strict|'
assert_rc 'R3-B reenable absent fails preconditions' 1 merv_mac_snapshot_preconditions_ok

printf 'EXPECTED_STATE_CONTRACT_OK\n'

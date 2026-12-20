#!/bin/sh
# GROUP=HARDWARE MAC_SHIELD VLAN
# COLLISION=0
# Focused contract and regression suite for R3-M2b NVRAM inventory consumption
# and expected wireless interface/VLAN derivation in settings/mac_shield_snapshot.sh.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/m2b-nvram-opt-test.$$"
umask 077
mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/inv" "$TEST_ROOT/ssh" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

FAILURES=0
CASES=0
fail() { printf 'FAIL: %s\n' "$1" >&2; FAILURES=$((FAILURES + 1)); }
pass() { printf 'PASS: %s\n' "$1"; }
case_pass() {
  CASES=$((CASES + 1))
  [ "$FAILURES" -eq "$1" ] && pass "$2"
}
assert_eq() { [ "$2" = "$3" ] || fail "$1 (got '$2', expected '$3')"; }

cat > "$TEST_ROOT/bin/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
printf 'show\n' >> "$M2B_NVRAM_TRACE"
[ "${M2B_NVRAM_FAIL:-0}" -eq 0 ] || exit 7
cat "$M2B_NVRAM_SRC"
EOF
chmod 700 "$TEST_ROOT/bin/nvram" || exit 1

PATH="$TEST_ROOT/bin:$PATH"
MERV_BASE="$BASE_DIR"
MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT/inv"
MERV_NVRAM_INVENTORY_SCOPE="m2b"
MERV_SSH_TMPDIR="$TEST_ROOT/ssh"
M2B_NVRAM_TRACE="$TEST_ROOT/nvram.trace"
M2B_NVRAM_SRC="$TEST_ROOT/nvram.raw"
M2B_NVRAM_FAIL=0
export PATH MERV_BASE MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE \
  MERV_SSH_TMPDIR M2B_NVRAM_TRACE M2B_NVRAM_SRC M2B_NVRAM_FAIL
: > "$M2B_NVRAM_TRACE"

LIB_NODE_JOBS_LOADED=1
. "$BASE_DIR/settings/lib_identity.sh" || exit 1
. "$BASE_DIR/settings/lib_json.sh" || exit 1
. "$BASE_DIR/settings/lib_radio.sh" || exit 1
. "$BASE_DIR/settings/lib_ssid_filter.sh" || exit 1
. "$BASE_DIR/settings/lib_mervqt.sh" || exit 1
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 1
info() { :; }
warn() { :; }
error() { :; }

shows() {
  if [ -s "$M2B_NVRAM_TRACE" ]; then
    wc -l < "$M2B_NVRAM_TRACE" | tr -d '[:space:]'
  else
    printf '0\n'
  fi
}

# 1. MAIN/NODE filtering, empty vs populated, shared radios, dedup/order, caps
_f=$FAILURES
SETTINGS_MAIN="$TEST_ROOT/settings_main.json"
cat > "$SETTINGS_MAIN" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "12"
  },
  "Limits": {
    "MAX_SSID_CAP": "16"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "IoT",
      "SSID_02": "GuestNet",
      "SSID_03": "NodeOnly",
      "SSID_04": "IoT",
      "SSID_05": "caseonly",
      "SSID_06": "ambiguous",
      "SSID_07": "baseexact",
      "SSID_08": "MultiDigit",
      "SSID_09": "unused-placeholder",
      "SSID_10": "OmittedIf",
      "SSID_11": "QuotedIf",
      "SSID_12": "NonWlIf"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN,NODE1",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "NODE1",
      "SSIDassign_04": "MAIN",
      "SSIDassign_05": "MAIN",
      "SSIDassign_06": "MAIN",
      "SSIDassign_07": "MAIN",
      "SSIDassign_08": "MAIN,NODE1",
      "SSIDassign_09": "MAIN",
      "SSIDassign_10": "MAIN",
      "SSIDassign_11": "MAIN",
      "SSIDassign_12": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20",
      "VLAN_03": "30",
      "VLAN_04": "99",
      "VLAN_05": "50",
      "VLAN_06": "60",
      "VLAN_07": "70",
      "VLAN_08": "80",
      "VLAN_09": "90",
      "VLAN_10": "100",
      "VLAN_11": "110",
      "VLAN_12": "120"
    }
  }
}
EOF
cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0_ssid=baseexact
wl0_ifname=eth4
wl1.1_ssid=IoT
wl1.1_ifname=wl1.1
wl0.1_ssid=IoT
wl0.1_ifname=wl0.1
wl0.2_ssid=  "GuestNet"  
wl0.2_ifname=wl0.2
wl0.3_ssid=NodeOnly
wl0.3_ifname=wl0.3
wl2.3_ssid=CaseOnly
wl2.3_ifname=wl2.3
wl2.4_ssid=Ambiguous
wl2.4_ifname=wl2.4
wl2.5_ssid=AMBIGUOUS
wl2.5_ifname=wl2.5
wl2.6_ssid=BaseExact
wl2.6_ifname=wl2.6
wl10.12_ssid=MultiDigit
wl10.12_ifname=wl10.12
wl0.10_ssid=OmittedIf
wl0.11_ssid=QuotedIf
wl0.11_ifname="wl0.11"
wl0.12_ssid=NonWlIf
wl0.12_ifname=eth9
wl0.13_ssid=NonWlIf
wl0.13_ifname=wl0.13abc
wl2.1_ssid=IoT
wl2.1_ifname=wl2.1
wl2.1_bss_enabled=0
EOF
SETTINGS_FILE="$SETTINGS_MAIN"
HW_SETTINGS_FILE="$SETTINGS_MAIN"
unset MAX_SSIDS MERV_NODE_ID NODE_ID
merv_nvram_inventory_invalidate || fail 'initial invalidate'
_main_out=$(merv_mac_build_expected_iface_vid) || fail 'MAIN derivation failed'
_main_exp='wl1.1 10
wl0.1 10
wl2.1 10
wl0.2 20
wl2.3 50
wl10.12 80
wl0.10 100
wl0.11 110'
assert_eq 'MAIN derivation order/dedup/case/multidigit/fallback' "$_main_out" "$_main_exp"
[ "${MAX_SSIDS+x}" != x ] || fail 'MAX_SSIDS leaked into caller'
MERV_NODE_ID=1
_node1_out=$(merv_mac_build_expected_iface_vid) || fail 'NODE1 derivation failed'
_node1_exp='wl1.1 10
wl0.1 10
wl2.1 10
wl0.3 30
wl10.12 80'
assert_eq 'NODE1 derivation' "$_node1_out" "$_node1_exp"
MERV_NODE_ID=2
_node2_out=$(merv_mac_build_expected_iface_vid) || fail 'NODE2 empty derivation failed'
assert_eq 'NODE2 valid empty derivation' "$_node2_out" ''
unset MERV_NODE_ID
case_pass "$_f" 'MAIN/NODE filtering, ordering, dedup, case fallback, ambiguity refusal, multidigit, ifname fallback'

# 2. Special-character SSIDs (spaces, quotes, backslashes, internal/trailing =, regex chars, case)
_f=$FAILURES
(
  cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0.1_ssid=My "Guest" WiFi
wl0.1_ifname=wl0.1
wl0.2_ssid=O'Brien's Net
wl0.2_ifname=wl0.2
wl0.3_ssid=Back\nSlash\\Test
wl0.3_ifname=wl0.3
wl0.4_ssid=Key=Val=1
wl0.4_ifname=wl0.4
wl0.5_ssid=TrailingEq=
wl0.5_ifname=wl0.5
wl0.6_ssid=regex[a-z].*(home)+$
wl0.6_ifname=wl0.6
wl0.7_ssid=ExactCase
wl0.7_ifname=wl0.7
wl0.8_ssid=exactcase
wl0.8_ifname=wl0.8
wl0.9_ssid=  'Quoted = Val'  
wl0.9_ifname=wl1.9
EOF
  merv_nvram_inventory_invalidate || exit 1
  merv_nvram_inventory_read || exit 1
  _eq_val=$(merv_nvram_inventory_value wl0.5_ssid) || exit 1
  [ "$_eq_val" = 'TrailingEq=' ] || exit 1
  MAX_SSIDS=9
  merv_cap_ssids() { printf '9\n'; }
  get_ssid_slot_value() {
    case "$1" in
      1) printf '%s\n' 'My "Guest" WiFi' ;;
      2) printf '%s\n' "O'Brien's Net" ;;
      3) printf '%s\n' 'Back\nSlash\\Test' ;;
      4) printf '%s\n' 'Key=Val=1' ;;
      5) printf '%s\n' 'TrailingEq=' ;;
      6) printf '%s\n' 'regex[a-z].*(home)+$' ;;
      7) printf '%s\n' 'ExactCase' ;;
      8) printf '%s\n' 'exactcase' ;;
      9) printf '%s\n' 'Quoted = Val' ;;
    esac
  }
  get_vlan_slot_value() { printf '%s\n' "$((10 + $1))"; }
  _sp_out=$(merv_mac_build_expected_iface_vid) || exit 1
  _sp_exp='wl0.1 11
wl0.2 12
wl0.3 13
wl0.4 14
wl0.5 15
wl0.6 16
wl0.7 17
wl0.8 18
wl1.9 19'
  [ "$_sp_out" = "$_sp_exp" ] || { printf 'GOT:\n%s\n' "$_sp_out" >&2; exit 1; }
) || fail 'special-character SSID derivation failed'
case_pass "$_f" 'special-character SSIDs (spaces, quotes, backslashes, =, trailing =, regex, case)'

# 3. Disabled guest lookup shared AWK path parity and edge cases
_f=$FAILURES
cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0.0_ssid=ZeroSlot
wl0.0_ifname=wl0.0
wl0.0_bss_enabled=0
wl0.1_ssid=Dormant
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl0.2_ssid=Active
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=MalformedBss
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=00
wl0.4_ssid=MissingBss
wl0.4_ifname=wl0.4
wl0.5_ssid=Aliased
wl0.5_ifname=wl0.5
wl0.5_bss_enabled=0
wl1.5_ssid=Other
wl1.5_ifname="wl0.5"
wl0.6_ssid=QuotedSelf
wl0.6_ifname="wl0.6"
wl0.6_bss_enabled=0
wl0.7_ssid=unused-placeholder
wl0.7_ifname=wl0.7
wl0.7_bss_enabled=0
wl0.8_ssid=0
wl0.8_ifname=wl0.8
wl0.8_bss_enabled=0
wl0.9_ssid=  SpacedName  
wl0.9_ifname=  wl0.9  
wl0.9_bss_enabled=0
wl10.12_ssid=MultiDormant
wl10.12_ifname=wl10.12
wl10.12_bss_enabled=0
EOF
merv_nvram_inventory_invalidate || fail 'disabled lookup invalidate'
merv_nvram_inventory_read || fail 'disabled lookup read'
merv_nvram_guest_lookup disabled-iface wl0.1 || fail 'canonical dormant wl0.1 rejected'
merv_nvram_guest_lookup disabled-iface wl0.9 || fail 'trimmed canonical dormant wl0.9 rejected'
merv_nvram_guest_lookup disabled-iface wl10.12 || fail 'multidigit canonical dormant wl10.12 rejected'
for _non_dormant in wl0.0 wl0.2 wl0.3 wl0.4 wl0.5 wl0.6 wl0.7 wl0.8 wl0 wl9.9; do
  if merv_nvram_guest_lookup disabled-iface "$_non_dormant"; then
    fail "non-dormant/non-canonical $_non_dormant accepted as disabled"
  fi
done
# Invalid status must fail closed
MERV_NVRAM_INVENTORY_STATUS=error
if merv_nvram_guest_lookup disabled-iface wl0.1; then
  fail 'disabled-iface accepted non-valid inventory status'
fi
MERV_NVRAM_INVENTORY_STATUS=valid
case_pass "$_f" 'disabled-iface shared AWK path enforces canonical dormant contract'

# 4. Failure propagation (vanished/symlinked inventory mid-derivation) and cached errors
_f=$FAILURES
(
  printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\n' > "$TEST_ROOT/vanish.data"
  MAX_SSIDS=1
  merv_cap_ssids() { printf '1\n'; }
  merv_nvram_inventory_read() {
    MERV_NVRAM_INVENTORY_FILE="$TEST_ROOT/vanish.data"
    MERV_NVRAM_INVENTORY_STATUS=valid
    return 0
  }
  get_ssid_slot_value() { rm -f "$TEST_ROOT/vanish.data"; printf 'Guest\n'; }
  get_vlan_slot_value() { printf '10\n'; }
  if merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
    exit 1
  fi
  # Symlink swap mid-derivation must also fail closed
  printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\n' > "$TEST_ROOT/real.data"
  printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\n' > "$TEST_ROOT/swap.data"
  merv_nvram_inventory_read() {
    MERV_NVRAM_INVENTORY_FILE="$TEST_ROOT/swap.data"
    MERV_NVRAM_INVENTORY_STATUS=valid
    return 0
  }
  get_ssid_slot_value() {
    rm -f "$TEST_ROOT/swap.data"
    ln -s "$TEST_ROOT/real.data" "$TEST_ROOT/swap.data"
    printf 'Guest\n'
  }
  if merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
    exit 1
  fi
) || fail 'mid-derivation vanished/symlinked inventory did not fail closed'

# Failed nvram show is memoized without retry
: > "$M2B_NVRAM_TRACE"
M2B_NVRAM_FAIL=1
merv_nvram_inventory_invalidate || fail 'error-cache invalidate'
if merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
  fail 'failed nvram show succeeded'
fi
if merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
  fail 'cached error succeeded on retry'
fi
assert_eq 'cached error did not retry nvram show' "$(shows)" 1
M2B_NVRAM_FAIL=0
case_pass "$_f" 'mid-derivation failure propagation, symlink refusal, and error memoization'

# 5. Cache boundaries, command substitutions, and independent observations with remap
_f=$FAILURES
cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0.1_ssid=IoT
wl0.1_ifname=wl0.1
EOF
SETTINGS_FILE="$SETTINGS_MAIN"
HW_SETTINGS_FILE="$SETTINGS_MAIN"
unset MAX_SSIDS MERV_NODE_ID NODE_ID
: > "$M2B_NVRAM_TRACE"
merv_iface_vid_cache_disable >/dev/null 2>&1 || :
merv_iface_vid_cache_enable || fail 'cache enable'
_c1=$(merv_iface_vid_list) || fail 'cache cold build'
assert_eq 'pre-remap cached value' "$_c1" 'wl0.1 10'
# Mutate NVRAM underneath while cache is active (rc in flight): cache must still serve prior value
cat > "$M2B_NVRAM_SRC" <<'EOF'
wl2.3_ssid=IoT
wl2.3_ifname=wl2.3
EOF
_c2=$(merv_iface_vid_list) || fail 'cache hit via cmdsub'
assert_eq 'cmdsub hit reuses cached derived result' "$_c2" 'wl0.1 10'
assert_eq 'cmdsub hit avoided extra nvram show' "$(shows)" 1
# Post-rc-quiet invalidation MUST expose the remapped VAP
merv_iface_vid_cache_invalidate || fail 'post-quiet invalidate'
_c3=$(merv_iface_vid_list) || fail 'post-quiet rebuild'
assert_eq 'post-quiet invalidation exposes remapped VAP' "$_c3" 'wl2.3 10'
assert_eq 'invalidation performed exactly one fresh nvram show' "$(shows)" 2
# Disabling cache makes independent observations rebuild cleanly after inventory invalidation
merv_iface_vid_cache_disable || fail 'cache disable'
cat > "$M2B_NVRAM_SRC" <<'EOF'
wl1.2_ssid=IoT
wl1.2_ifname=wl1.2
EOF
_c4=$(merv_iface_vid_list) || fail 'uncached fresh observation'
assert_eq 'disabled cache sees fresh mapping' "$_c4" 'wl1.2 10'
assert_eq 'disabled cache performed fresh nvram show' "$(shows)" 3
# Symlinked .iface.data with state must not serve symlink target; without state it must fail closed
merv_iface_vid_cache_enable || fail 'symlink cache enable'
_cp=$(merv_iface_vid_cache_path) || fail 'cache path'
_cs=$(merv_nvram_inventory_process_start "$MERV_NVRAM_INVENTORY_ROOT") || fail 'process start'
printf 'valid|%s|%s|0|ok\n' "$$" "$_cs" > "${_cp}.state"
printf 'wl0.1 10\n' > "$TEST_ROOT/outside.data"
ln -s "$TEST_ROOT/outside.data" "${_cp}.data"
_sym_out=$(merv_iface_vid_list) || fail 'symlinked .iface.data discard-and-rebuild failed'
assert_eq 'symlinked .iface.data did not serve outside target' "$_sym_out" 'wl1.2 10'
assert_eq 'outside symlink target remained untouched' "$(cat "$TEST_ROOT/outside.data")" 'wl0.1 10'
merv_iface_vid_cache_enable || fail 'symlink-only cache enable'
ln -s "$TEST_ROOT/outside.data" "${_cp}.data"
if merv_iface_vid_list >/dev/null 2>&1; then
  fail 'pre-existing symlink at .iface.data was overwritten'
fi
rm -f "${_cp}.data"
merv_iface_vid_cache_disable >/dev/null 2>&1 || :
case_pass "$_f" 'cache boundaries, cmdsub rehydration, post-quiet remap, and symlinked derived cache refusal'

# 6. Standalone /proc/$$/stat pure-shell parser parity when lib_identity is absent
_f=$FAILURES
if [ -r "/proc/$$/stat" ]; then
  _id_expected=$(merv_identity_current_start) || fail 'lib_identity current start'
  _id_standalone=$(
    unset -f merv_identity_current_start 2>/dev/null || :
    merv_nvram_inventory_process_start "$MERV_NVRAM_INVENTORY_ROOT"
  ) || fail 'standalone process start failed'
  assert_eq 'standalone pure-shell /proc/$$/stat start matches lib_identity' "$_id_standalone" "$_id_expected"
fi
case_pass "$_f" 'standalone /proc/$$/stat pure-shell start time matches lib_identity'

# 7. Deterministic shell-function fault injection for read failures
_f=$FAILURES
REAL_CAT=$(which cat 2>/dev/null || printf '/bin/cat')
(
  _ft="$TEST_ROOT/fault.trace"
  : > "$_ft"
  SETTINGS_FILE="$SETTINGS_MAIN"
  HW_SETTINGS_FILE="$SETTINGS_MAIN"
  unset MAX_SSIDS MERV_NODE_ID NODE_ID
  cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0.1_ssid=IoT
wl0.1_ifname=wl0.1
wl1.1_ssid=IoT
wl1.1_ifname=wl1.1
EOF
  merv_iface_vid_cache_disable >/dev/null 2>&1 || :
  merv_iface_vid_cache_enable || exit 1
  _seeded=$(merv_iface_vid_list) || exit 1
  [ "$_seeded" = 'wl0.1 10
wl1.1 10' ] || exit 1

  # 7a. Complete failure reading a populated derived cache
  _MERV_IFACE_VID_CACHE=""
  _MERV_IFACE_VID_CACHE_STATUS=unset
  FAULT_MODE=complete
  cat() {
    if [ "$#" -eq 0 ]; then
      printf '%s\n' "$FAULT_MODE" >> "$_ft"
      return 1
    fi
    "$REAL_CAT" "$@"
  }
  _out_complete=""
  _rc_complete=0
  _out_complete=$(merv_iface_vid_list) || _rc_complete=$?
  [ "$_rc_complete" -ne 0 ] || { printf '7a unexpected rc=0\n' >&2; exit 1; }
  [ -z "$_out_complete" ] || { printf '7a unexpected output: %s\n' "$_out_complete" >&2; exit 1; }
  # Inline call must also poison status and preserve stderr
  _MERV_IFACE_VID_CACHE="stale"
  _MERV_IFACE_VID_CACHE_STATUS=unset
  _inline_rc=0
  merv_iface_vid_list >/dev/null || _inline_rc=$?
  [ "$_inline_rc" -ne 0 ] || { printf '7a inline unexpected rc=0\n' >&2; exit 1; }
  [ -z "$_MERV_IFACE_VID_CACHE" ] && [ "$_MERV_IFACE_VID_CACHE_STATUS" = error ] || {
    printf '7a status=%s cache=%s\n' "$_MERV_IFACE_VID_CACHE_STATUS" "$_MERV_IFACE_VID_CACHE" >&2
    exit 1
  }
  grep -Fxq complete "$_ft" || { printf '7a fault not reached\n' >&2; exit 1; }

  # 7b. Partial failure after one valid derived-cache record
  : > "$_ft"
  _MERV_IFACE_VID_CACHE=""
  _MERV_IFACE_VID_CACHE_STATUS=unset
  FAULT_MODE=partial-derived
  cat() {
    if [ "$#" -eq 0 ]; then
      printf '%s\n' "$FAULT_MODE" >> "$_ft"
      IFS= read -r _one_rec || :
      printf '%s\n' "$_one_rec"
      return 1
    fi
    "$REAL_CAT" "$@"
  }
  _out_partial=""
  _rc_partial=0
  _out_partial=$(merv_iface_vid_list) || _rc_partial=$?
  [ "$_rc_partial" -ne 0 ] || { printf '7b unexpected rc=0\n' >&2; exit 1; }
  [ -z "$_out_partial" ] || { printf '7b false output: %s\n' "$_out_partial" >&2; exit 1; }
  _MERV_IFACE_VID_CACHE="stale"
  _MERV_IFACE_VID_CACHE_STATUS=unset
  _inline_rc=0
  merv_iface_vid_list >/dev/null || _inline_rc=$?
  [ "$_inline_rc" -ne 0 ] || { printf '7b inline unexpected rc=0\n' >&2; exit 1; }
  [ -z "$_MERV_IFACE_VID_CACHE" ] && [ "$_MERV_IFACE_VID_CACHE_STATUS" = error ] || {
    printf '7b status=%s cache=%s\n' "$_MERV_IFACE_VID_CACHE_STATUS" "$_MERV_IFACE_VID_CACHE" >&2
    exit 1
  }
  grep -Fxq partial-derived "$_ft" || { printf '7b fault not reached\n' >&2; exit 1; }

  # 7c. Valid genuinely empty derived cache still rehydrates cleanly as rc=0
  unset -f cat
  merv_iface_vid_cache_disable >/dev/null 2>&1 || :
  MERV_NODE_ID=2
  merv_iface_vid_cache_enable || exit 1
  _empty_seed=$(merv_iface_vid_list) || exit 1
  [ -z "$_empty_seed" ] || exit 1
  : > "$_ft"
  cat() {
    if [ "$#" -eq 0 ]; then
      printf 'empty-ok\n' >> "$_ft"
      "$REAL_CAT"
    else
      "$REAL_CAT" "$@"
    fi
  }
  _MERV_IFACE_VID_CACHE=""
  _MERV_IFACE_VID_CACHE_STATUS=unset
  _empty_out=""
  _empty_rc=0
  _empty_out=$(merv_iface_vid_list) || _empty_rc=$?
  [ "$_empty_rc" -eq 0 ] && [ -z "$_empty_out" ] || {
    printf '7c empty cache rc=%s out=%s\n' "$_empty_rc" "$_empty_out" >&2
    exit 1
  }
  grep -Fxq empty-ok "$_ft" || { printf '7c checked cat path not reached\n' >&2; exit 1; }
  unset -f cat
  unset MERV_NODE_ID
  merv_iface_vid_cache_disable >/dev/null 2>&1 || :

  # 7d. Dormant-interface lookup failure before a competing ifname owner is observed
  cat > "$M2B_NVRAM_SRC" <<'EOF'
wl0.1_ssid=Guest
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl1.1_ifname=wl0.1
EOF
  merv_nvram_inventory_invalidate || exit 1
  merv_nvram_inventory_read || exit 1
  if merv_nvram_guest_lookup disabled-iface wl0.1; then
    printf '7d competing owner accepted as dormant\n' >&2
    exit 1
  fi
  : > "$_ft"
  awk() {
    printf 'awk-partial-io-fail\n' >> "$_ft"
    # Verify the target file has the 3 dormant lines before the competing 4th line,
    # then fail before the 4th record completes.
    _last=""
    for _arg do _last="$_arg"; done
    [ -f "$_last" ] && "$REAL_CAT" "$_last" | grep -Fxq 'wl1.1_ifname=wl0.1' || return 99
    return 1
  }
  _dl_rc=0
  merv_nvram_guest_lookup disabled-iface wl0.1 || _dl_rc=$?
  unset -f awk
  [ "$_dl_rc" -eq 1 ] || { printf '7d unexpected rc=%s\n' "$_dl_rc" >&2; exit 1; }
  grep -Fxq awk-partial-io-fail "$_ft" || { printf '7d awk fault not reached\n' >&2; exit 1; }

  # 7e. Inventory value acquisition failure after requested key observed before completion
  _val_file="$TEST_ROOT/val-partial.data"
  printf 'wl0.1_ssid=Guest\nwl0.1_ssid=DuplicateEvil\n' > "$_val_file"
  MERV_NVRAM_INVENTORY_FILE="$_val_file"
  MERV_NVRAM_INVENTORY_STATUS=valid
  if merv_nvram_inventory_value wl0.1_ssid >/dev/null 2>&1; then
    printf '7e duplicate key accepted\n' >&2
    exit 1
  fi
  : > "$_ft"
  cat() {
    if [ "$#" -eq 0 ]; then
      printf 'val-partial-io-fail\n' >> "$_ft"
      IFS= read -r _first_kv || :
      printf '%s\n' "$_first_kv"
      return 1
    fi
    "$REAL_CAT" "$@"
  }
  _val_out=""
  _val_rc=0
  _val_out=$(merv_nvram_inventory_value wl0.1_ssid) || _val_rc=$?
  unset -f cat
  [ "$_val_rc" -ne 0 ] || { printf '7e partial read returned rc=0\n' >&2; exit 1; }
  [ -z "$_val_out" ] || { printf '7e leaked partial value: %s\n' "$_val_out" >&2; exit 1; }
  grep -Fxq val-partial-io-fail "$_ft" || { printf '7e cat fault not reached\n' >&2; exit 1; }

  # Emit marker on caller stderr to prove no reader clobbered fd 2
  printf 'stderr-ok\n' >&2
) 2> "$TEST_ROOT/case7.err" && grep -Fxq 'stderr-ok' "$TEST_ROOT/case7.err" || {
  cat "$TEST_ROOT/case7.err" >&2 2>/dev/null || :
  fail 'deterministic read-failure fault-injection cases failed'
}
case_pass "$_f" 'deterministic fault injection (derived complete/partial/empty, dormant partial, inventory value partial)'

if [ "$FAILURES" -ne 0 ]; then
  printf 'NVRAM_WIRELESS_DERIVATION_OPT_TEST_FAILED (%s failures)\n' "$FAILURES" >&2
  exit 1
fi
printf 'NVRAM_WIRELESS_DERIVATION_OPT_TEST_OK (%s cases)\n' "$CASES"

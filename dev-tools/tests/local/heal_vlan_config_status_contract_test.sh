#!/bin/sh
# Contract coverage for resolver status propagation in heal VLAN checks.
#
# The check callers are extracted from production so this test catches the
# command-substitution status loss.  The resolver failure cases use the real
# expected_vlans_from_settings implementation with isolated dependency
# fixtures; no router, bridge, or live healing action is invoked.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.heal-vlan-status.$$"
umask 077
mkdir -p "$TEST_ROOT" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

extract_function() {
    _name="$1"
    _source="$2"
    _destination="$3"
    awk -v function_name="$_name" '
        function brace_delta(line,    opens, closes) {
            opens = line
            gsub(/[^\{]/, "", opens)
            closes = line
            gsub(/[^\}]/, "", closes)
            return length(opens) - length(closes)
        }
        { sub(/\r$/, "") }
        !active && $0 ~ ("^" function_name "\\()[[:space:]]*\\{") {
            active=1
        }
        active {
            print
            depth += brace_delta($0)
            if (depth == 0) exit
        }
    ' "$_source" > "$_destination" || return 1
    [ -s "$_destination" ]
}

EXPECTED_FUNCTION="$TEST_ROOT/expected_vlans_from_settings.sh"
ANY_FUNCTION="$TEST_ROOT/any_vlan_configured.sh"
CHECK_FUNCTION="$TEST_ROOT/check_vlan_config.sh"
FAST_FUNCTION="$TEST_ROOT/check_vlan_config_fast.sh"
WL_PLACE_FUNCTION="$TEST_ROOT/check_wl_iface_placements.sh"
extract_function any_vlan_configured \
    "$BASE_DIR/functions/heal_event.sh" "$ANY_FUNCTION" || \
    fail 'could not extract production any_vlan_configured'
extract_function expected_vlans_from_settings \
    "$BASE_DIR/functions/heal_event.sh" "$EXPECTED_FUNCTION" || \
    fail 'could not extract production expected_vlans_from_settings'
extract_function check_vlan_config \
    "$BASE_DIR/functions/heal_event.sh" "$CHECK_FUNCTION" || \
    fail 'could not extract production check_vlan_config'
extract_function check_vlan_config_fast \
    "$BASE_DIR/functions/heal_event.sh" "$FAST_FUNCTION" || \
    fail 'could not extract production check_vlan_config_fast'
extract_function check_wl_iface_placements \
    "$BASE_DIR/functions/heal_event.sh" "$WL_PLACE_FUNCTION" || \
    fail 'could not extract production check_wl_iface_placements'

# Resolver dependencies: all settings are supplied by these isolated
# functions, so expected_vlans_from_settings never reads live configuration.
SETTINGS_FILE="$TEST_ROOT/settings.json"
MAX_SSIDS=0
ETH_PORTS=''
SSID_FILTER_FATAL=0
MERV_NODE_ID=none
TICKS_PER_SEC=0
TICK_CMD=:
export SETTINGS_FILE MAX_SSIDS ETH_PORTS SSID_FILTER_FATAL MERV_NODE_ID
export TICKS_PER_SEC TICK_CMD

trim_spaces() { printf '%s' "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'; }
is_number() {
    case "$1" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}
to_lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
sanitize_epoch() {
    _epoch_value=$(trim_spaces "$1")
    is_number "$_epoch_value" || _epoch_value=0
    printf '%s' "${_epoch_value:-0}"
}
error() { :; }
warn() { :; }
info() { :; }
get_vlan_slot_value() { printf '%s\n' none; }
get_ssid_slot_value() { printf '\n'; }
merv_effective_eth_vlan() { printf '%s\n' none; }
json_get_section2_value() { printf '%s\n' ''; }
json_get_flag() { printf '%s\n' ''; }

. "$ANY_FUNCTION" || fail 'could not load production any-VLAN fixture'
. "$EXPECTED_FUNCTION" || fail 'could not load production resolver fixture'
. "$CHECK_FUNCTION" || fail 'could not load production VLAN checker fixture'
. "$FAST_FUNCTION" || fail 'could not load production fast VLAN checker fixture'
. "$WL_PLACE_FUNCTION" || fail 'could not load production wl placement checker fixture'

# Timing is covered by heal_event_timing_contract_test.sh; keep this status
# propagation fixture focused on resolver/checker return semantics.
heal_protected_wait() { :; }

if grep -Fq 'merv_qt_ensure_expected_rules' "$CHECK_FUNCTION"; then
    fail 'check_vlan_config still duplicates QT reconciliation before settle'
else
    printf 'PASS: check_vlan_config delegates protected settle to heal_protected_wait\n'
fi

# The complete checker performs a monitoring window.  Keep it deterministic
# and immediate while retaining the real production control flow.
check_wan_native_health() { return 0; }
check_managed_eth_placements() { return 0; }
merv_qt_ensure_expected_rules() { :; }
actual_vlans_from_kernel() { printf '%s\n' "$ACTUAL_VLANS"; }

assert_nonzero() {
    _label="$1"
    _rc="$2"
    if [ "$_rc" -eq 0 ]; then
        printf 'FAILURE %s: returned zero for resolver failure\n' "$_label"
        FAILURES=$((FAILURES + 1))
    else
        printf 'PASS %s: returned nonzero (rc=%s)\n' "$_label" "$_rc"
    fi
}

assert_zero() {
    _label="$1"
    _rc="$2"
    if [ "$_rc" -ne 0 ]; then
        printf 'FAILURE %s: returned rc=%s\n' "$_label" "$_rc"
        FAILURES=$((FAILURES + 1))
    else
        printf 'PASS %s: returned zero\n' "$_label"
    fi
}

assert_exact() {
    _label="$1"
    _expected="$2"
    _rc="$3"
    if [ "$_rc" -ne "$_expected" ]; then
        printf 'FAILURE %s: returned rc=%s (expected %s)\n' \
            "$_label" "$_rc" "$_expected"
        FAILURES=$((FAILURES + 1))
    else
        printf 'PASS %s: returned rc=%s\n' "$_label" "$_rc"
    fi
}

run_checker() {
    _label="$1"
    _checker="$2"
    set +u
    "$_checker" >"$TEST_ROOT/${_label}.out" 2>&1
    _rc=$?
    set -u
    printf '%s\n' "$_rc"
}

run_resolver() {
    _label="$1"
    set +u
    expected_vlans_from_settings >"$TEST_ROOT/${_label}.out" 2>&1
    _rc=$?
    set -u
    printf '%s\n' "$_rc"
}

run_any() {
    _label="$1"
    set +u
    any_vlan_configured >"$TEST_ROOT/${_label}.out" 2>&1
    _rc=$?
    set -u
    printf '%s\n' "$_rc"
}

assert_output_contains() {
    _label="$1"
    _file="$2"
    _value="$3"
    if ! grep -Fxq "$_value" "$_file"; then
        printf 'FAILURE %s: output did not contain %s\n' "$_label" "$_value"
        FAILURES=$((FAILURES + 1))
    else
        printf 'PASS %s: output contained %s\n' "$_label" "$_value"
    fi
}

assert_output_empty() {
    _label="$1"
    _file="$2"
    if [ -s "$_file" ]; then
        printf 'FAILURE %s: output was not empty\n' "$_label"
        FAILURES=$((FAILURES + 1))
    else
        printf 'PASS %s: output was empty\n' "$_label"
    fi
}

FAILURES=0

# A resolver failure must never become the legitimate successful-empty path.
# Ethernet policy failure is a real expected_vlans_from_settings failure.
MAX_SSIDS=0
ETH_PORTS='eth1'
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() { return 1; }
ACTUAL_VLANS=''
_rc=$(run_any ethernet-resolver-failure-any)
assert_exact 'any_vlan_configured Ethernet failure is unknown' 2 "$_rc"
_rc=$(run_resolver ethernet-resolver-failure)
assert_nonzero 'real expected_vlans_from_settings Ethernet failure' "$_rc"
for _checker in check_vlan_config check_vlan_config_fast; do
    _rc=$(run_checker "ethernet-failure-$_checker" "$_checker")
    assert_nonzero "Ethernet resolver failure -> $_checker" "$_rc"
done

# SSID filter fatal is a separate real resolver failure path.
MAX_SSIDS=1
ETH_PORTS=''
SSID_FILTER_FATAL=1
merv_effective_eth_vlan() { printf '%s\n' none; }
get_vlan_slot_value() { printf '%s\n' none; }
_rc=$(run_any ssid-filter-fatal-any)
assert_exact 'any_vlan_configured SSID_FILTER_FATAL is unknown' 2 "$_rc"
_rc=$(run_resolver ssid-filter-fatal-resolver-failure)
assert_nonzero 'real expected_vlans_from_settings SSID_FILTER_FATAL failure' "$_rc"
for _checker in check_vlan_config check_vlan_config_fast; do
    _rc=$(run_checker "ssid-filter-fatal-$_checker" "$_checker")
    assert_nonzero "SSID_FILTER_FATAL -> $_checker" "$_rc"
done

# A configured logical Ethernet policy must remain visible even when the
# physical hardware map is unavailable. Placement uncertainty is checked later
# and must not be hidden by an empty expected set.
MAX_SSIDS=0
ETH_PORTS=''
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() {
    if [ "$1" -eq 1 ]; then
        printf '%s\n' 187
    else
        printf '%s\n' none
    fi
}
get_vlan_slot_value() { printf '%s\n' none; }
_rc=$(run_any configured-ethernet-without-hardware-any)
assert_exact 'configured Ethernet without hardware map is known configured' 0 "$_rc"
_rc=$(run_resolver configured-ethernet-without-hardware)
assert_zero 'configured Ethernet without hardware map resolves' "$_rc"
assert_output_contains 'configured Ethernet without hardware map output' \
    "$TEST_ROOT/configured-ethernet-without-hardware.out" 187
ACTUAL_VLANS=187
check_managed_eth_placements() { return 1; }
for _checker in check_vlan_config check_vlan_config_fast; do
    _rc=$(run_checker "configured-ethernet-without-hardware-$_checker" "$_checker")
    assert_nonzero "unknown Ethernet placement -> $_checker" "$_rc"
done

# Empty expected VLAN output is still a legitimate success when the resolver
# itself succeeds and every logical policy is unconfigured.
MAX_SSIDS=1
ETH_PORTS=''
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() { printf '%s\n' none; }
get_vlan_slot_value() { printf '%s\n' none; }
check_managed_eth_placements() { return 0; }
_rc=$(run_any empty-resolver-any)
assert_exact 'genuine empty configuration is known empty' 1 "$_rc"
_rc=$(run_resolver empty-resolver-success)
assert_zero 'real expected_vlans_from_settings successful empty' "$_rc"
assert_output_empty 'successful empty resolver output' \
    "$TEST_ROOT/empty-resolver-success.out"
_rc=$(run_checker empty-success check_vlan_config)
assert_zero 'successful empty resolver -> check_vlan_config' "$_rc"
_rc=$(run_checker empty-success-fast check_vlan_config_fast)
assert_zero 'successful empty resolver -> check_vlan_config_fast' "$_rc"

# A normal configured VLAN set must pass both real checker control flows.
MAX_SSIDS=1
ETH_PORTS=''
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() { printf '%s\n' none; }
get_vlan_slot_value() { printf '%s\n' 100; }
ACTUAL_VLANS=100
_rc=$(run_any normal-set-any)
assert_exact 'normal configured SSID policy is known configured' 0 "$_rc"
_rc=$(run_resolver normal-set-resolver-success)
assert_zero 'real expected_vlans_from_settings normal set' "$_rc"
assert_output_contains 'normal resolver output' \
    "$TEST_ROOT/normal-set-resolver-success.out" 100
_rc=$(run_checker normal-set check_vlan_config)
assert_zero 'normal VLAN set -> check_vlan_config' "$_rc"
_rc=$(run_checker normal-set-fast check_vlan_config_fast)
assert_zero 'normal VLAN set -> check_vlan_config_fast' "$_rc"

# A normal physical map still permits the logical Ethernet policy and both
# health checkers to succeed when exact placement proof succeeds.
MAX_SSIDS=1
ETH_PORTS='eth_real'
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() {
    if [ "$1" -eq 1 ]; then
        printf '%s\n' 187
    else
        printf '%s\n' none
    fi
}
get_vlan_slot_value() { printf '%s\n' none; }
ACTUAL_VLANS=187
check_managed_eth_placements() { return 0; }
_rc=$(run_any normal-ethernet-any)
assert_exact 'normal Ethernet policy is known configured' 0 "$_rc"
_rc=$(run_resolver normal-ethernet-resolver-success)
assert_zero 'normal Ethernet policy resolves' "$_rc"
assert_output_contains 'normal Ethernet resolver output' \
    "$TEST_ROOT/normal-ethernet-resolver-success.out" 187
_rc=$(run_checker normal-ethernet check_vlan_config)
assert_zero 'normal Ethernet policy -> check_vlan_config' "$_rc"
_rc=$(run_checker normal-ethernet-fast check_vlan_config_fast)
assert_zero 'normal Ethernet policy -> check_vlan_config_fast' "$_rc"

# H01-H10 + Issue #59 dormant-SSID / dormant-placement contract cases using
# real extracted snapshot helpers and bounded synthetic NVRAM inventories.
HEAL59_SYS="$TEST_ROOT/sys/class/net"
HEAL59_BIN="$TEST_ROOT/bin"
HEAL59_INV="$TEST_ROOT/inv"
mkdir -p "$HEAL59_SYS/br0/brif" "$HEAL59_SYS/br50/brif" "$HEAL59_SYS/br99/brif" "$HEAL59_BIN" "$HEAL59_INV" || exit 1
cat > "$HEAL59_BIN/nvram" <<'EOF_HNV'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
if [ "${HEAL59_NVRAM_FAIL:-0}" = "1" ]; then
  exit 2
fi
cat "${HEAL59_NVRAM_RAW:?}"
EOF_HNV
chmod 700 "$HEAL59_BIN/nvram" || exit 1
PATH="$HEAL59_BIN:$PATH"
MERV_SYS_CLASS_NET_ROOT="$HEAL59_SYS"
MERV_SSH_TMPDIR="$HEAL59_INV"
MERV_NVRAM_INVENTORY_ROOT="$HEAL59_INV"
MERV_NVRAM_INVENTORY_SCOPE=heal59
HEAL59_NVRAM_RAW="$TEST_ROOT/heal59.raw"
HEAL59_NVRAM_FAIL=0
export PATH MERV_SYS_CLASS_NET_ROOT MERV_SSH_TMPDIR MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE HEAL59_NVRAM_RAW HEAL59_NVRAM_FAIL

# Fail-closed check when SSID VLAN is configured but dormant helper is missing
MAX_SSIDS=1
ETH_PORTS=''
SSID_FILTER_FATAL=0
merv_effective_eth_vlan() { printf '%s\n' none; }
get_ssid_slot_value() { printf '%s\n' Guests; }
get_vlan_slot_value() { printf '%s\n' 50; }
_rc=$(run_resolver H00-missing-dormant-helper)
assert_nonzero 'H00 missing dormant helper fails closed on SSID VLAN' "$_rc"

# Now load real snapshot + timeout helpers for H01-H10
MERV_BASE="$BASE_DIR"
export MERV_BASE
. "$BASE_DIR/settings/lib_ssh.sh" || fail 'could not load lib_ssh'
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || fail 'could not load mac_shield_snapshot'
merv_has() { command -v "$1" >/dev/null 2>&1; }
_merv_log_err() { :; }
mervqt_valid_vid() { is_number "$1" && [ "$1" -ge 2 ] && [ "$1" -le 4094 ]; }
mervqt_valid_wl_subif() { case "$1" in wl[0-9]*.*) return 0 ;; *) return 1 ;; esac; }
merv_is_wl_vap_iface() {
  case "${1:-}" in
    wl[0-9]*.*)
      case "${1#wl}" in *[!0-9.]*|.*|*.) return 1 ;; esac
      case "${1#*.}" in ''|*[!0-9]*|*.*) return 1 ;; *) return 0 ;; esac
      ;;
    *) return 1 ;;
  esac
}
merv_cap_ssids() { printf '%s\n' "${MAX_SSIDS:-1}"; }

# H01: Partial-band Guests VLAN (2 enabled, 1 disabled) -> VLAN 50 expected
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H01'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_H01
merv_nvram_inventory_invalidate || fail 'H01 invalidate'
_rc=$(run_resolver H01-partial-band)
assert_zero 'H01 partial-band Guests resolves' "$_rc"
assert_output_contains 'H01 partial-band expects VLAN 50' "$TEST_ROOT/H01-partial-band.out" 50

# H09 (with H01 inventory): disabled absent wl2.2 + enabled wl0.1/wl3.1 in br50 -> no false placement mismatch
: > "$HEAL59_SYS/br50/brif/wl0.1"
: > "$HEAL59_SYS/br50/brif/wl3.1"
ACTUAL_VLANS=50
_rc=$(run_checker H09-disabled-absent-vap check_wl_iface_placements)
assert_zero 'H09 disabled absent VAP causes no placement mismatch' "$_rc"
_rc=$(run_checker H09-full-check check_vlan_config)
assert_zero 'H09 check_vlan_config passes with disabled absent wl2.2' "$_rc"

# H08: Enabled detached VAP still fails placement
rm -f "$HEAL59_SYS/br50/brif/wl3.1"
_rc=$(run_checker H08-enabled-detached check_wl_iface_placements)
assert_nonzero 'H08 enabled detached VAP fails placement' "$_rc"
: > "$HEAL59_SYS/br50/brif/wl3.1"

# Dormant wl2.2 in br0 or wrong bridge fails placement even when active wl0.1/wl3.1 are fine
: > "$HEAL59_SYS/br0/brif/wl2.2"
_rc=$(run_checker H09b-dormant-in-br0 check_wl_iface_placements)
assert_nonzero 'H09b dormant VAP in br0 fails placement' "$_rc"
rm -f "$HEAL59_SYS/br0/brif/wl2.2"
: > "$HEAL59_SYS/br99/brif/wl2.2"
_rc=$(run_checker H09c-dormant-wrong-bridge check_wl_iface_placements)
assert_nonzero 'H09c dormant VAP in wrong bridge fails placement' "$_rc"
rm -f "$HEAL59_SYS/br99/brif/wl2.2"

# H02: All Guests bands disabled -> VLAN 50 not expected solely from Guests
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H02'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=0
EOF_H02
rm -f "$HEAL59_SYS"/br*/brif/*
merv_nvram_inventory_invalidate || fail 'H02 invalidate'
_rc=$(run_resolver H02-all-disabled)
assert_zero 'H02 all-disabled resolves' "$_rc"
assert_output_empty 'H02 all-disabled omits wireless-only VLAN 50' "$TEST_ROOT/H02-all-disabled.out"
ACTUAL_VLANS=''
_rc=$(run_checker H02-detached-empty check_vlan_config)
assert_zero 'H02 check_vlan_config passes when all-disabled VAPs are detached' "$_rc"
# Dormant VAP in br0 must still fail check_vlan_config even when exp and active view are empty!
: > "$HEAL59_SYS/br0/brif/wl2.2"
_rc=$(run_checker H02-dormant-leak-empty-exp check_vlan_config)
assert_nonzero 'H02b dormant VAP in br0 fails check_vlan_config even when exp is empty' "$_rc"
rm -f "$HEAL59_SYS/br0/brif/wl2.2"

# H03: All disabled, Ethernet also uses VLAN 50 -> VLAN 50 expected
merv_effective_eth_vlan() { [ "$1" -eq 1 ] && printf '50\n' || printf 'none\n'; }
_rc=$(run_resolver H03-shared-eth)
assert_zero 'H03 all-disabled + Ethernet resolves' "$_rc"
assert_output_contains 'H03 preserves VLAN 50 from Ethernet' "$TEST_ROOT/H03-shared-eth.out" 50
merv_effective_eth_vlan() { printf '%s\n' none; }

# H04: All disabled, trunk also uses VLAN 50 -> VLAN 50 expected
json_get_section2_value() {
  case "$2:$3" in
    Trunks:TRUNK1) printf '1\n' ;;
    Trunks:TAGGED_TRUNK1) printf '50\n' ;;
    *) printf '\n' ;;
  esac
}
_rc=$(run_resolver H04-shared-trunk)
assert_zero 'H04 all-disabled + trunk resolves' "$_rc"
assert_output_contains 'H04 preserves VLAN 50 from trunk' "$TEST_ROOT/H04-shared-trunk.out" 50
json_get_section2_value() { printf '%s\n' ''; }

# H05: All disabled, another active SSID uses VLAN 50 -> VLAN 50 expected
MAX_SSIDS=2
get_ssid_slot_value() { [ "$1" = 1 ] && printf 'Guests\n' || printf 'ActiveGuest\n'; }
get_vlan_slot_value() { printf '50\n'; }
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H05'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
wl1.1_ssid=ActiveGuest
wl1.1_ifname=wl1.1
wl1.1_bss_enabled=1
EOF_H05
merv_nvram_inventory_invalidate || fail 'H05 invalidate'
_rc=$(run_resolver H05-shared-active-ssid)
assert_zero 'H05 all-disabled + active SSID resolves' "$_rc"
assert_output_contains 'H05 preserves VLAN 50 from other active SSID' "$TEST_ROOT/H05-shared-active-ssid.out" 50

# H06: Missing SSID records not falsely classified as dormant
MAX_SSIDS=1
get_ssid_slot_value() { printf 'MissingSSID\n'; }
get_vlan_slot_value() { printf '50\n'; }
_rc=$(run_resolver H06-missing-ssid)
assert_zero 'H06 missing SSID resolves' "$_rc"
assert_output_contains 'H06 missing SSID still expects VLAN 50 (not dormant)' "$TEST_ROOT/H06-missing-ssid.out" 50

# H07: Inventory failure -> nonzero resolver/checker result
HEAL59_NVRAM_FAIL=1
merv_nvram_inventory_invalidate || fail 'H07 invalidate'
_rc=$(run_resolver H07-inv-fail)
assert_nonzero 'H07 inventory failure fails expected_vlans_from_settings' "$_rc"
_rc=$(run_checker H07-inv-fail-check check_vlan_config)
assert_nonzero 'H07 inventory failure fails check_vlan_config' "$_rc"
HEAL59_NVRAM_FAIL=0

# H10: Re-enabled BSS after inventory refresh -> active placement restored
get_ssid_slot_value() { printf 'Guests\n'; }
get_vlan_slot_value() { printf '50\n'; }
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H10'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=1
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_H10
merv_nvram_inventory_invalidate || fail 'H10 invalidate'
_rc=$(run_resolver H10-reenabled)
assert_zero 'H10 re-enabled resolves' "$_rc"
assert_output_contains 'H10 re-enabled expects VLAN 50' "$TEST_ROOT/H10-reenabled.out" 50
: > "$HEAL59_SYS/br50/brif/wl0.1"
: > "$HEAL59_SYS/br50/brif/wl3.1"
_rc=$(run_checker H10-reenabled-unplaced check_wl_iface_placements)
assert_nonzero 'H10 re-enabled unplaced wl2.2 detected as mismatch' "$_rc"
: > "$HEAL59_SYS/br50/brif/wl2.2"
_rc=$(run_checker H10-reenabled-placed check_wl_iface_placements)
assert_zero 'H10 re-enabled placed wl2.2 passes' "$_rc"

# H02b-R1D: Unique case-insensitive dormant Guests -> empty expected VLANs, detached passes, br0 fails
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H02_R1D'
wl2.2_ssid=guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_H02_R1D
rm -f "$HEAL59_SYS"/br*/brif/*
merv_nvram_inventory_invalidate || fail 'H02-R1D invalidate'
_rc=$(run_resolver H02-R1D-case-dormant)
assert_zero 'H02-R1D case-insensitive dormant resolves' "$_rc"
assert_output_empty 'H02-R1D case-insensitive dormant omits VLAN 50' "$TEST_ROOT/H02-R1D-case-dormant.out"
ACTUAL_VLANS=''
_rc=$(run_checker H02-R1D-detached check_vlan_config)
assert_zero 'H02-R1D check_vlan_config passes when case-insensitive dormant VAP detached' "$_rc"
: > "$HEAL59_SYS/br0/brif/wl2.2"
_rc=$(run_checker H02-R1D-br0 check_vlan_config)
assert_nonzero 'H02-R1D check_vlan_config fails when case-insensitive dormant VAP is in br0' "$_rc"
rm -f "$HEAL59_SYS/br0/brif/wl2.2"

# R1-C + R2-C: Contradictory enabled/disabled aliases across explicit, empty, and absent ifname variants
for _h_mode in explicit empty absent; do
  case "$_h_mode" in
    explicit) _h_line='wl2.2_ifname=wl2.2' ;;
    empty)    _h_line='wl2.2_ifname=' ;;
    absent)   _h_line='' ;;
  esac
  for _h_ord in dis_first en_first; do
    if [ "$_h_ord" = dis_first ]; then
      {
        printf 'wl2.2_ssid=Guests\n'
        [ -n "$_h_line" ] && printf '%s\n' "$_h_line"
        printf 'wl2.2_bss_enabled=0\nwl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\n'
      } > "$HEAL59_NVRAM_RAW"
    else
      {
        printf 'wl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\nwl2.2_ssid=Guests\n'
        [ -n "$_h_line" ] && printf '%s\n' "$_h_line"
        printf 'wl2.2_bss_enabled=0\n'
      } > "$HEAL59_NVRAM_RAW"
    fi
    merv_nvram_inventory_invalidate || fail "H-R2C $_h_mode $_h_ord invalidate"
    _rc=$(run_resolver "H-R2C-$_h_mode-$_h_ord")
    assert_nonzero "H-R2C $_h_mode $_h_ord fails expected_vlans_from_settings" "$_rc"
    _rc=$(run_checker "H-R2C-check-$_h_mode-$_h_ord" check_vlan_config)
    assert_nonzero "H-R2C $_h_mode $_h_ord fails check_vlan_config" "$_rc"
  done
done

# R2-B: Smart em-dash SSID dormant and active resolution in heal
get_ssid_slot_value() { printf 'Guest—WiFi\n'; }
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H_R2B_DIS'
wl2.2_ssid=Guest—WiFi
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_H_R2B_DIS
rm -f "$HEAL59_SYS"/br*/brif/*
merv_nvram_inventory_invalidate || fail 'H-R2B dormant invalidate'
_rc=$(run_resolver H-R2B-dormant)
assert_zero 'H-R2B em-dash dormant resolves' "$_rc"
assert_output_empty 'H-R2B em-dash dormant omits VLAN 50' "$TEST_ROOT/H-R2B-dormant.out"
cat > "$HEAL59_NVRAM_RAW" <<'EOF_H_R2B_ACT'
wl2.2_ssid=Guest—WiFi
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=1
EOF_H_R2B_ACT
merv_nvram_inventory_invalidate || fail 'H-R2B active invalidate'
_rc=$(run_resolver H-R2B-active)
assert_zero 'H-R2B em-dash active resolves' "$_rc"
assert_output_contains 'H-R2B em-dash active expects VLAN 50' "$TEST_ROOT/H-R2B-active.out" 50
get_ssid_slot_value() { printf 'Guests\n'; }

# R3-A (QA-A1) in both record orders through Heal
MAX_SSIDS=1; ETH_PORTS=''; get_vlan_slot_value() { printf '50\n'; }
for _hq1_ord in dis_first en_first; do
  if [ "$_hq1_ord" = dis_first ]; then
    printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\nwl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\n' > "$HEAL59_NVRAM_RAW"
  else
    printf 'wl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\nwl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$HEAL59_NVRAM_RAW"
  fi
  merv_nvram_inventory_invalidate || fail "H-QA-A1 $_hq1_ord invalidate"
  _rc=$(run_resolver "H-QA-A1-$_hq1_ord")
  assert_zero "H-QA-A1 $_hq1_ord resolves" "$_rc"
  assert_output_contains "H-QA-A1 $_hq1_ord expects VLAN 50" "$TEST_ROOT/H-QA-A1-$_hq1_ord.out" 50
  rm -f "$HEAL59_SYS"/br*/brif/*
  ACTUAL_VLANS=50
  _rc=$(run_checker "H-QA-A1-absent-$_hq1_ord" check_wl_iface_placements)
  assert_nonzero "H-QA-A1 $_hq1_ord rejects absent wl2.3" "$_rc"
  : > "$HEAL59_SYS/br50/brif/wl2.3"
  _rc=$(run_checker "H-QA-A1-placed-$_hq1_ord" check_vlan_config)
  assert_zero "H-QA-A1 $_hq1_ord passes check_vlan_config when wl2.3 on br50 and wl2.2 detached" "$_rc"
  : > "$HEAL59_SYS/br0/brif/wl2.2"
  _rc=$(run_checker "H-QA-A1-dormant-br0-$_hq1_ord" check_vlan_config)
  assert_nonzero "H-QA-A1 $_hq1_ord fails when dormant wl2.2 is in br0" "$_rc"
done

# R3-B (QA-A2): empty/absent ifname with enabled, missing, or blank BSS state cannot get dormant exemption
for _hq2_case in empty_en absent_en empty_missing_bss absent_missing_bss empty_blank_bss; do
  case "$_hq2_case" in
    empty_en)          printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$HEAL59_NVRAM_RAW" ;;
    absent_en)         printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=1\n' > "$HEAL59_NVRAM_RAW" ;;
    empty_missing_bss) printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\n' > "$HEAL59_NVRAM_RAW" ;;
    absent_missing_bss) printf 'wl2.2_ssid=Guests\n' > "$HEAL59_NVRAM_RAW" ;;
    empty_blank_bss)   printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=\n' > "$HEAL59_NVRAM_RAW" ;;
  esac
  merv_nvram_inventory_invalidate || fail "H-QA-A2 $_hq2_case invalidate"
  _rc=$(run_resolver "H-QA-A2-$_hq2_case")
  assert_zero "H-QA-A2 $_hq2_case resolves" "$_rc"
  rm -f "$HEAL59_SYS"/br*/brif/*
  ACTUAL_VLANS=50
  _rc=$(run_checker "H-QA-A2-absent-place-$_hq2_case" check_wl_iface_placements)
  assert_nonzero "H-QA-A2 $_hq2_case absent fails check_wl_iface_placements" "$_rc"
  _rc=$(run_checker "H-QA-A2-absent-cfg-$_hq2_case" check_vlan_config)
  assert_nonzero "H-QA-A2 $_hq2_case absent fails check_vlan_config" "$_rc"
  : > "$HEAL59_SYS/br50/brif/wl2.2"
  _rc=$(run_checker "H-QA-A2-placed-cfg-$_hq2_case" check_vlan_config)
  assert_zero "H-QA-A2 $_hq2_case strictly placed passes check_vlan_config" "$_rc"
done

# Explicitly disabled empty/absent ifname -> safe absence passes, then re-enable restores strict
for _hq_dis in empty_dis absent_dis; do
  if [ "$_hq_dis" = empty_dis ]; then
    printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=0\n' > "$HEAL59_NVRAM_RAW"
  else
    printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=0\n' > "$HEAL59_NVRAM_RAW"
  fi
  merv_nvram_inventory_invalidate || fail "H-R3B $_hq_dis invalidate"
  rm -f "$HEAL59_SYS"/br*/brif/*
  ACTUAL_VLANS=''
  _rc=$(run_checker "H-R3B-$_hq_dis-detached" check_vlan_config)
  assert_zero "H-R3B $_hq_dis detached passes check_vlan_config" "$_rc"
  : > "$HEAL59_SYS/br0/brif/wl2.2"
  _rc=$(run_checker "H-R3B-$_hq_dis-br0" check_vlan_config)
  assert_nonzero "H-R3B $_hq_dis br0 fails check_vlan_config" "$_rc"
  rm -f "$HEAL59_SYS/br0/brif/wl2.2"
done

# Re-enable after invalidation restores strict requirement in check_vlan_config
printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$HEAL59_NVRAM_RAW"
merv_nvram_inventory_invalidate || fail 'H-R3B reenable invalidate'
rm -f "$HEAL59_SYS"/br*/brif/*
ACTUAL_VLANS=50
_rc=$(run_checker H-R3B-reenable check_vlan_config)
assert_nonzero 'H-R3B reenable absent fails check_vlan_config' "$_rc"

if [ "$FAILURES" -ne 0 ]; then
    fail "$FAILURES resolver status contract case(s) failed"
fi

printf 'HEAL_VLAN_CONFIG_STATUS_CONTRACT_OK\n'

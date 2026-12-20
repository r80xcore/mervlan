#!/bin/sh
# GROUP=HEAL VLAN
# COLLISION=0
# PRIORITY=2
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
get_vlan_slot_value() { printf '%s\n' none; }
merv_effective_eth_vlan() { printf '%s\n' none; }
json_get_section2_value() { printf '%s\n' ''; }
json_get_flag() { printf '%s\n' ''; }

. "$ANY_FUNCTION" || fail 'could not load production any-VLAN fixture'
. "$EXPECTED_FUNCTION" || fail 'could not load production resolver fixture'
. "$CHECK_FUNCTION" || fail 'could not load production VLAN checker fixture'
. "$FAST_FUNCTION" || fail 'could not load production fast VLAN checker fixture'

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

# ============================================================================
# Inventory-backed SSID presence and bridge expectation contract (M3b-F1)
# ============================================================================
# Run in an isolated subshell with the real JSON, SSID filter, and NVRAM
# inventory libraries plus production Heal functions extracted with a synthetic
# sysfs root so none of the stubbed resolver checks above are disturbed.
(
    INV_ROOT="$TEST_ROOT/nvram-presence"
    INV_BIN="$INV_ROOT/bin"
    INV_CACHE="$INV_ROOT/inventory"
    net="$INV_ROOT/net"
    MERV_SYS_CLASS_NET_ROOT="$net"
    MERV_NVRAM_INVENTORY_ROOT="$INV_CACHE"
    MERV_TEST_NVRAM_SRC="$INV_ROOT/nvram.raw"
    MERV_TEST_NVRAM_TRACE="$INV_ROOT/nvram.trace"
    MERV_TEST_NVRAM_FAIL=0
    MERV_BASE="$BASE_DIR"
    VAR_SETTINGS_LOADED=1
    SETTINGS_FILE="$INV_ROOT/settings.json"
    HW_SETTINGS_FILE="$SETTINGS_FILE"
    mkdir -p "$INV_BIN" "$INV_CACHE" "$net/br0/brif" || exit 1
    : > "$MERV_TEST_NVRAM_TRACE"

    cat > "$INV_BIN/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
printf 'show\n' >> "$MERV_TEST_NVRAM_TRACE"
[ "${MERV_TEST_NVRAM_FAIL:-0}" -eq 0 ] || exit 7
cat "$MERV_TEST_NVRAM_SRC"
EOF
    chmod 700 "$INV_BIN/nvram" || exit 1
    PATH="$INV_BIN:$PATH"
    export PATH MERV_BASE MERV_SYS_CLASS_NET_ROOT MERV_NVRAM_INVENTORY_ROOT \
        MERV_TEST_NVRAM_SRC MERV_TEST_NVRAM_TRACE MERV_TEST_NVRAM_FAIL \
        VAR_SETTINGS_LOADED SETTINGS_FILE HW_SETTINGS_FILE

    unset LIB_IDENTITY_LOADED LIB_JSON_LOADED LIB_SSID_FILTER_LOADED \
        LIB_MERVQT_LOADED LIB_MAC_SHIELD_SNAPSHOT_LOADED
    . "$BASE_DIR/settings/lib_identity.sh" || exit 1
    . "$BASE_DIR/settings/lib_json.sh" || exit 1
    . "$BASE_DIR/settings/lib_ssid_filter.sh" || exit 1
    . "$BASE_DIR/settings/lib_mervqt.sh" || exit 1
    . "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 1

    info() { :; }
    warn() { :; }
    error() { :; }
    check_wan_native_health() { return 0; }
    check_managed_eth_placements() { return 0; }
    heal_protected_wait() { return 0; }

    for _fn in trim_spaces to_lower is_number bridge_has_members \
        actual_vlans_from_kernel check_wl_iface_placements \
        expected_vlans_from_settings check_vlan_config check_vlan_config_fast; do
        awk -v name="$_fn" '
            $0 ~ ("^" name "\\(\\)[[:space:]]*\\{") { inside=1 }
            inside { sub(/\/sys\/class\/net/, "$net"); print }
            inside && (/^}$/ || /; }$/ && $0 ~ ("^" name "\\(")) { exit }
        ' "$BASE_DIR/functions/heal_event.sh" > "$INV_ROOT/fn_${_fn}.sh" || exit 1
        [ -s "$INV_ROOT/fn_${_fn}.sh" ] || exit 1
        . "$INV_ROOT/fn_${_fn}.sh" || exit 1
    done

    INV_FAILURES=0
    inv_assert_eq() {
        if [ "$2" != "$3" ]; then
            printf 'FAILURE %s: got [%s], expected [%s]\n' "$1" "$2" "$3"
            INV_FAILURES=$((INV_FAILURES + 1))
        else
            printf 'PASS %s: [%s]\n' "$1" "$2"
        fi
    }
    inv_assert_zero() {
        if [ "$2" -ne 0 ]; then
            printf 'FAILURE %s: returned rc=%s\n' "$1" "$2"
            INV_FAILURES=$((INV_FAILURES + 1))
        else
            printf 'PASS %s: returned zero\n' "$1"
        fi
    }
    inv_assert_nonzero() {
        if [ "$2" -eq 0 ]; then
            printf 'FAILURE %s: unexpectedly returned zero\n' "$1"
            INV_FAILURES=$((INV_FAILURES + 1))
        else
            printf 'PASS %s: returned nonzero (rc=%s)\n' "$1" "$2"
        fi
    }
    inv_shows() {
        if [ -s "$MERV_TEST_NVRAM_TRACE" ]; then
            wc -l < "$MERV_TEST_NVRAM_TRACE" | tr -d '[:space:]'
        else
            printf '0\n'
        fi
    }
    inv_reset_net() {
        rm -rf "$net"
        mkdir -p "$net/br0/brif"
    }
    inv_add_vap() {
        mkdir -p "$net/$1" "$net/br$2/brif"
        : > "$net/br$2/brif/$1"
    }
    inv_expected_line() {
        _el_out=""
        _el_rc=0
        set +u
        _el_out=$(expected_vlans_from_settings 2>/dev/null) || _el_rc=$?
        set -u
        INV_LAST_EXP=$(printf '%s\n' "$_el_out" | tr '\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        return "$_el_rc"
    }
    inv_run_fast() {
        _rf_rc=0
        set +u
        check_vlan_config_fast >/dev/null 2>&1 || _rf_rc=$?
        set -u
        return "$_rf_rc"
    }
    inv_run_full() {
        _rfull_rc=0
        set +u
        check_vlan_config >/dev/null 2>&1 || _rfull_rc=$?
        set -u
        return "$_rfull_rc"
    }

    # Case 1: Nonexistent SSID (XT8 repro: Net187/188/189 healthy + nonexistent asd on 233)
    inv_reset_net
    inv_add_vap wl0.1 187
    inv_add_vap wl0.2 188
    inv_add_vap wl0.3 189
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "4"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "Net188",
      "SSID_03": "Net189",
      "SSID_04": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN"
    },
    "APISO": {
      "APISO_01": "0",
      "APISO_02": "0",
      "APISO_03": "0",
      "APISO_04": "1"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "188",
      "VLAN_03": "189",
      "VLAN_04": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0_ssid=MainHome
wl0_ifname=eth6
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=Net188
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=Net189
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=1
EOF
    MAX_SSIDS=4
    MERV_NODE_ID=none
    SSID_FILTER_FATAL=0
    ssid_filter_init "$MERV_NODE_ID"
    merv_nvram_inventory_invalidate || exit 1
    : > "$MERV_TEST_NVRAM_TRACE"
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case1 nonexistent SSID resolver rc' "$_rc"
    inv_assert_eq 'case1 nonexistent SSID expected VLANs' "$INV_LAST_EXP" '187 188 189'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case1 nonexistent SSID fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case1 nonexistent SSID full check' "$_rc"
    inv_assert_eq 'case1 inventory reused across checks (single nvram show)' "$(inv_shows)" '1'

    # Case 1b: Only nonexistent SSID configured + valid empty NVRAM inventory
    inv_reset_net
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    printf 'lan_ipaddr=192.168.1.1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case1b empty valid inventory resolver rc' "$_rc"
    inv_assert_eq 'case1b empty valid inventory expected VLANs' "$INV_LAST_EXP" ''
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case1b empty valid inventory fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case1b empty valid inventory full check' "$_rc"

    # Case 2: Existing enabled SSID with missing kernel interface
    inv_reset_net
    inv_add_vap wl0.1 187
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "3"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "MissingNetdev",
      "SSID_03": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "210",
      "VLAN_03": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=MissingNetdev
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
EOF
    MAX_SSIDS=3
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case2 missing kernel iface resolver rc' "$_rc"
    inv_assert_eq 'case2 missing kernel iface expected VLANs' "$INV_LAST_EXP" '187 210'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case2 missing kernel iface fast check detects mismatch' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case2 missing kernel iface full check detects mismatch' "$_rc"

    # Case 3: Existing SSID with unresolved interface mapping (missing/empty/non-wl/base ifname)
    inv_reset_net
    inv_add_vap wl0.1 187
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "5"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "NoIfname",
      "SSID_03": "NonWlIf",
      "SSID_04": "BaseOnly",
      "SSID_05": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN",
      "SSIDassign_05": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "211",
      "VLAN_03": "212",
      "VLAN_04": "213",
      "VLAN_05": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0_ssid=BaseOnly
wl0_ifname=eth6
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=NoIfname
wl0.2_ifname=
wl0.2_bss_enabled=1
wl0.3_ssid=NonWlIf
wl0.3_ifname=eth9
wl0.3_bss_enabled=1
EOF
    MAX_SSIDS=5
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case3 unresolved interface mapping resolver rc' "$_rc"
    inv_assert_eq 'case3 unresolved interface mapping keeps VLANs' "$INV_LAST_EXP" '187 211 212 213'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case3 unresolved interface mapping fast check fails closed' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case3 unresolved interface mapping full check fails closed' "$_rc"

    # Case 4: Existing disabled SSID, without and with bridge members
    inv_reset_net
    inv_add_vap wl0.1 187
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "3"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "DormantNet",
      "SSID_03": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "220",
      "VLAN_03": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=DormantNet
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF
    MAX_SSIDS=3
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case4a disabled SSID without bridge members resolver rc' "$_rc"
    inv_assert_eq 'case4a disabled SSID without bridge members omitted' "$INV_LAST_EXP" '187'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case4a disabled SSID without bridge members fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case4a disabled SSID without bridge members full check' "$_rc"

    inv_add_vap wl2.2 220
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case4b disabled SSID with bridge members resolver rc' "$_rc"
    inv_assert_eq 'case4b disabled SSID with bridge members retained' "$INV_LAST_EXP" '187 220'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case4b disabled SSID with bridge members fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case4b disabled SSID with bridge members full check' "$_rc"

    : > "$net/br0/brif/wl2.2"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case4c disabled SSID leaked to br0 rejected by full check' "$_rc"
    rm -f "$net/br0/brif/wl2.2"

    # Case 5: Exact, case-only, ambiguous, quoted, and special-character SSID matches
    inv_reset_net
    inv_add_vap wl0.1 187
    inv_add_vap wl0.2 221
    inv_add_vap wl0.5 224
    inv_add_vap wl0.6 225
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "7"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "ExactNet",
      "SSID_02": "caseonly",
      "SSID_03": "ambig",
      "SSID_04": "dormantcase",
      "SSID_05": "GuestNet",
      "SSID_06": "Back\nSlash\\=Net[1]",
      "SSID_07": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN",
      "SSIDassign_05": "MAIN",
      "SSIDassign_06": "MAIN",
      "SSIDassign_07": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "221",
      "VLAN_03": "222",
      "VLAN_04": "223",
      "VLAN_05": "224",
      "VLAN_06": "225",
      "VLAN_07": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=ExactNet
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=CaseOnly
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=Ambig
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=1
wl1.3_ssid=AMBIG
wl1.3_ifname=wl1.3
wl1.3_bss_enabled=1
wl2.4_ssid=DormantCase
wl2.4_ifname=wl2.4
wl2.4_bss_enabled=0
wl0.5_ifname=wl0.5
wl0.5_bss_enabled=1
wl0.6_ssid=Back\nSlash\\=Net[1]
wl0.6_ifname=wl0.6
wl0.6_bss_enabled=1
EOF
    printf 'wl0.5_ssid=  "GuestNet"  \n' >> "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=7
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case5 exact/case/ambiguous/quoted/special resolver rc' "$_rc"
    inv_assert_eq 'case5 exact/case/ambiguous/quoted/special expected VLANs' \
        "$INV_LAST_EXP" '187 221 222 224 225'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case5 ambiguous SSID missing br222 fails fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case5 ambiguous SSID missing br222 fails full check' "$_rc"
    mkdir -p "$net/br222/brif"
    : > "$net/br222/brif/wl0.3"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case5 with br222 present fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case5 with br222 present full check passes' "$_rc"

    # Case 6: Nonexistent SSID sharing VLAN with another existing SSID, Ethernet port, or trunk
    # 6a: Shared with another existing SSID
    inv_reset_net
    inv_add_vap wl0.1 233
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "2"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "SharedExisting",
      "SSID_02": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233",
      "VLAN_02": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=SharedExisting
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
EOF
    MAX_SSIDS=2
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case6a shared existing SSID resolver rc' "$_rc"
    inv_assert_eq 'case6a shared existing SSID preserves VLAN 233' "$INV_LAST_EXP" '233'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case6a shared existing SSID fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case6a shared existing SSID full check passes' "$_rc"

    # 6b: Shared with an Ethernet access port
    inv_reset_net
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {
      "ETH1_VLAN": "233"
    },
    "Trunks": {}
  }
}
EOF
    printf 'wl0.1_ssid=Other\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case6b shared Ethernet port resolver rc' "$_rc"
    inv_assert_eq 'case6b shared Ethernet port preserves VLAN 233' "$INV_LAST_EXP" '233'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case6b shared Ethernet port missing br233 fails fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case6b shared Ethernet port missing br233 fails full check' "$_rc"
    mkdir -p "$net/br233/brif"
    : > "$net/br233/brif/eth1"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case6b shared Ethernet port present br233 passes fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case6b shared Ethernet port present br233 passes full check' "$_rc"

    # 6c: Shared with tagged and untagged trunk VLANs
    inv_reset_net
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "2"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd",
      "SSID_02": "asd2"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233",
      "VLAN_02": "234"
    },
    "Ethernet_ports": {},
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "187,233",
      "UNTAGGED_TRUNK1": "234"
    }
  }
}
EOF
    MAX_SSIDS=2
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case6c shared trunk resolver rc' "$_rc"
    inv_assert_eq 'case6c shared trunk preserves tagged and untagged VLANs' \
        "$INV_LAST_EXP" '187 233 234'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case6c shared trunk missing bridges fails fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case6c shared trunk missing bridges fails full check' "$_rc"
    mkdir -p "$net/br187/brif" "$net/br233/brif" "$net/br234/brif"
    : > "$net/br187/brif/eth2.187"
    : > "$net/br233/brif/eth2.233"
    : > "$net/br234/brif/eth2"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case6c shared trunk present bridges passes fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case6c shared trunk present bridges passes full check' "$_rc"

    # Case 7: MAIN/NODE assignment filtering
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "5"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "MainNet",
      "SSID_02": "MainMissing",
      "SSID_03": "NodeNet",
      "SSID_04": "NodeMissing",
      "SSID_05": "SharedNet"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "NODE1",
      "SSIDassign_04": "NODE1",
      "SSIDassign_05": "MAIN,NODE1"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "233",
      "VLAN_03": "240",
      "VLAN_04": "241",
      "VLAN_05": "242"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=MainNet
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=NodeNet
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=SharedNet
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=1
EOF
    MAX_SSIDS=5
    merv_nvram_inventory_invalidate || exit 1
    inv_reset_net
    inv_add_vap wl0.1 187
    inv_add_vap wl0.3 242
    MERV_NODE_ID=none
    ssid_filter_init "$MERV_NODE_ID"
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case7 MAIN filter resolver rc' "$_rc"
    inv_assert_eq 'case7 MAIN filter expected VLANs' "$INV_LAST_EXP" '187 242'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case7 MAIN filter fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case7 MAIN filter full check passes' "$_rc"

    inv_reset_net
    inv_add_vap wl0.2 240
    inv_add_vap wl0.3 242
    MERV_NODE_ID=1
    ssid_filter_init "$MERV_NODE_ID"
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case7 NODE1 filter resolver rc' "$_rc"
    inv_assert_eq 'case7 NODE1 filter expected VLANs' "$INV_LAST_EXP" '240 242'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case7 NODE1 filter fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case7 NODE1 filter full check passes' "$_rc"
    MERV_NODE_ID=none
    ssid_filter_init "$MERV_NODE_ID"

    # Case 8: Failed or malformed NVRAM acquisition must fail closed
    inv_reset_net
    inv_add_vap wl0.1 187
    MERV_TEST_NVRAM_FAIL=1
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_nonzero 'case8a failed nvram show resolver fails closed' "$_rc"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case8a failed nvram show fast check fails closed' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case8a failed nvram show full check fails closed' "$_rc"
    MERV_TEST_NVRAM_FAIL=0

    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=MainNet
wl0.1_ssid=DuplicateKey
wl0.1_ifname=wl0.1
EOF
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_nonzero 'case8b duplicate-key malformed inventory resolver fails closed' "$_rc"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case8b duplicate-key malformed inventory fast check fails closed' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case8b duplicate-key malformed inventory full check fails closed' "$_rc"

    printf 'wl0.1_ssid\n' > "$MERV_TEST_NVRAM_SRC"
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_nonzero 'case8c separatorless malformed inventory resolver fails closed' "$_rc"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case8c separatorless malformed inventory fast check fails closed' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case8c separatorless malformed inventory full check fails closed' "$_rc"

    # Case 9: SSID subsequently created in Asuswrt and recognized after inventory refresh
    inv_reset_net
    inv_add_vap wl0.1 187
    inv_add_vap wl0.2 188
    inv_add_vap wl0.3 189
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "4"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "Net188",
      "SSID_03": "Net189",
      "SSID_04": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "188",
      "VLAN_03": "189",
      "VLAN_04": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=Net188
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=Net189
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=1
EOF
    MAX_SSIDS=4
    merv_nvram_inventory_invalidate || exit 1
    : > "$MERV_TEST_NVRAM_TRACE"
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case9 before creation resolver rc' "$_rc"
    inv_assert_eq 'case9 before creation expected VLANs' "$INV_LAST_EXP" '187 188 189'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case9 before creation fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case9 before creation full check passes' "$_rc"
    inv_assert_eq 'case9 single nvram show before creation' "$(inv_shows)" '1'

    # Create SSID 'asd' in NVRAM; cached inventory remains valid until invalidated.
    cat >> "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.4_ssid=asd
wl0.4_ifname=wl0.4
wl0.4_bss_enabled=1
EOF
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_eq 'case9 cached inventory boundary before refresh' "$INV_LAST_EXP" '187 188 189'
    inv_assert_eq 'case9 no extra nvram show before refresh' "$(inv_shows)" '1'

    # Invalidate inventory to simulate refresh; VLAN 233 is now expected and missing.
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case9 after refresh resolver rc' "$_rc"
    inv_assert_eq 'case9 after refresh newly created SSID expected' "$INV_LAST_EXP" '187 188 189 233'
    inv_assert_eq 'case9 single refresh nvram show' "$(inv_shows)" '2'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case9 after refresh missing br233 fails fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case9 after refresh missing br233 fails full check' "$_rc"

    # Once br233 and wl0.4 are applied, both fast and full checks pass.
    inv_add_vap wl0.4 233
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case9 after apply fast check passes' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case9 after apply full check passes' "$_rc"

    # Load accepted Manager SSID lookup and binding functions for Cases 10-11
    # (read-only extraction; Manager source is untouched).
    MGR_TRACE="$INV_ROOT/mgr.trace"
    : > "$MGR_TRACE"
    for _mfn in normalize_basic normalize_iface normalize_ssid \
        merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
        ssid_configured_for_iface is_internal_vap is_native_radio is_wl_iface \
        iface_exists wait_for_interface find_if_by_ssid_any note_bound_iface \
        queue_watch verify_interface_binding attach_to_bridge bind_configured_ssids; do
        awk -v name="$_mfn" '
            $0 ~ ("^" name "\\(\\)[[:space:]]*\\{") { inside=1 }
            inside { sub(/\/sys\/class\/net/, "$net"); print }
            inside && (/^}$/ || /; }$/ && $0 ~ ("^" name "\\(")) { exit }
        ' "$BASE_DIR/functions/mervlan_manager.sh" > "$INV_ROOT/mfn_${_mfn}.sh" || exit 1
        [ -s "$INV_ROOT/mfn_${_mfn}.sh" ] || exit 1
        . "$INV_ROOT/mfn_${_mfn}.sh" || exit 1
    done
    info() { printf 'INFO:%s\n' "$*" >> "$MGR_TRACE"; }
    warn() { printf 'WARN:%s\n' "$*" >> "$MGR_TRACE"; }
    error() { printf 'ERROR:%s\n' "$*" >> "$MGR_TRACE"; }
    DRY_RUN=no
    DEFAULT_BRIDGE=br0
    ENABLE_NATIVE_SSID=0
    WAN_IF=eth5
    BOUND_IFACES=''
    WATCH_IFACES=''
    validate_vlan_id() { [ "$1" = none ] || mervqt_valid_vid "$1"; }
    track_change() { :; }
    ensure_vlan_bridge() {
        mkdir -p "$net/br$1/brif" && : > "$net/br$1/brif/${WAN_IF}.$1"
    }
    member_of_bridge() { [ -e "$net/$1/brif/$2" ]; }
    remove_from_all_bridges() {
        _rfab_d=""
        for _rfab_d in "$net"/*/brif; do
            [ -d "$_rfab_d" ] || continue
            rm -f "$_rfab_d/$1"
        done
    }
    brctl() {
        case "$1" in
            addif) : > "$net/$2/brif/$3" ;;
            delif) rm -f "$net/$2/brif/$3" ;;
            *) return 1 ;;
        esac
    }
    wl() { [ -d "$net/$2" ]; }
    ebt_quarantine_release() { :; }

    # Case 10a: Exact QC UTF-8 BOM reproduction (EF BB BF + asd)
    inv_reset_net
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    printf 'wl0.1_ssid=\357\273\277asd\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    MERV_NODE_ID=none
    ssid_filter_init "$MERV_NODE_ID"
    merv_nvram_inventory_invalidate || exit 1
    _mgr_bom_if=""
    _mgr_bom_rc=0
    set +u
    _mgr_bom_if=$(find_if_by_ssid_any asd 2>/dev/null) || _mgr_bom_rc=$?
    set -u
    inv_assert_zero 'case10a Manager find_if_by_ssid_any resolves BOM SSID' "$_mgr_bom_rc"
    inv_assert_eq 'case10a Manager resolved iface for BOM SSID' "$_mgr_bom_if" 'wl0.1'
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case10a Heal resolver rc for BOM SSID' "$_rc"
    inv_assert_eq 'case10a Heal retains VLAN 233 for BOM SSID' "$INV_LAST_EXP" '233'
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case10a BOM SSID missing kernel iface/bridge fails fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case10a BOM SSID missing kernel iface/bridge fails full check' "$_rc"
    inv_add_vap wl0.1 233
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case10a BOM SSID with br233 passes fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case10a BOM SSID with br233 passes full check' "$_rc"

    # Case 10b: Focused normalization parity with Manager and managed-VAP
    # derivation (BOM, ZWSP, ZWNJ, unmatched VAP quote, BOM in settings, exact
    # UTF-8, plus shell-faithful punctuation parity for curly quotes) alongside
    # negative controls (Caf vs Café, trulyabsent).
    inv_reset_net
    {
        printf '{\n  "Hardware": {\n    "MAX_SSIDS": "10"\n  },\n  "WiFi": {\n    "SSIDs": {\n'
        printf '      "SSID_01": "asd",\n'
        printf '      "SSID_02": "zwspnet",\n'
        printf '      "SSID_03": "zwnjnet",\n'
        printf '      "SSID_04": "unmatchq",\n'
        printf '      "SSID_05": "\357\273\277revbom",\n'
        printf '      "SSID_06": "Caf\303\251",\n'
        printf '      "SSID_07": "Caf",\n'
        printf '      "SSID_08": "trulyabsent",\n'
        printf '      "SSID_09": "O\047Brien",\n'
        printf '      "SSID_10": "dquot"\n'
        printf '    },\n    "SSIDassign": {\n'
        printf '      "SSIDassign_01": "MAIN",\n'
        printf '      "SSIDassign_02": "MAIN",\n'
        printf '      "SSIDassign_03": "MAIN",\n'
        printf '      "SSIDassign_04": "MAIN",\n'
        printf '      "SSIDassign_05": "MAIN",\n'
        printf '      "SSIDassign_06": "MAIN",\n'
        printf '      "SSIDassign_07": "MAIN",\n'
        printf '      "SSIDassign_08": "MAIN",\n'
        printf '      "SSIDassign_09": "MAIN",\n'
        printf '      "SSIDassign_10": "MAIN"\n'
        printf '    }\n  },\n  "VLAN": {\n    "Pool": {\n'
        printf '      "VLAN_01": "233",\n'
        printf '      "VLAN_02": "234",\n'
        printf '      "VLAN_03": "235",\n'
        printf '      "VLAN_04": "236",\n'
        printf '      "VLAN_05": "237",\n'
        printf '      "VLAN_06": "238",\n'
        printf '      "VLAN_07": "239",\n'
        printf '      "VLAN_08": "240",\n'
        printf '      "VLAN_09": "241",\n'
        printf '      "VLAN_10": "242"\n'
        printf '    },\n    "Ethernet_ports": {},\n    "Trunks": {}\n  }\n}\n'
    } > "$SETTINGS_FILE"
    {
        printf 'wl0.1_ssid=\357\273\277asd\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n'
        printf 'wl0.2_ssid=zwsp\342\200\213net\nwl0.2_ifname=wl0.2\nwl0.2_bss_enabled=1\n'
        printf 'wl0.3_ssid=zwnj\342\200\214net\nwl0.3_ifname=wl0.3\nwl0.3_bss_enabled=1\n'
        printf 'wl0.4_ssid=\047unmatchq\nwl0.4_ifname=wl0.4\nwl0.4_bss_enabled=1\n'
        printf 'wl0.5_ssid=revbom\nwl0.5_ifname=wl0.5\nwl0.5_bss_enabled=1\n'
        printf 'wl0.6_ssid=Caf\303\251\nwl0.6_ifname=wl0.6\nwl0.6_bss_enabled=1\n'
        printf 'wl0.7_ssid=O\342\200\231Brien\nwl0.7_ifname=wl0.7\nwl0.7_bss_enabled=1\n'
        printf 'wl0.8_ssid="dquot"\nwl0.8_ifname=wl0.8\nwl0.8_bss_enabled=1\n'
    } > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=10
    merv_nvram_inventory_invalidate || exit 1
    _vap_unmatch=""
    set +u
    _vap_unmatch=$(merv_mac_build_expected_iface_vid 2>/dev/null | grep -Fx 'wl0.4 236' || printf '')
    set -u
    inv_assert_eq 'case10b managed-VAP derivation recognizes unmatched quote' "$_vap_unmatch" 'wl0.4 236'
    _mgr_rsq_if=""
    _mgr_rsq_rc=0
    set +u
    _mgr_rsq_if=$(find_if_by_ssid_any "O'Brien" 2>/dev/null) || _mgr_rsq_rc=$?
    set -u
    if [ "$_mgr_rsq_rc" -eq 0 ]; then
        inv_assert_eq 'case10b Manager curly apostrophe resolved iface' "$_mgr_rsq_if" 'wl0.7'
        _exp_10b='233 234 235 236 237 238 241 242'
    else
        _exp_10b='233 234 235 236 237 238 242'
    fi
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case10b normalization parity resolver rc' "$_rc"
    inv_assert_eq 'case10b Heal matches Manager/VAP contracts and excludes Caf/trulyabsent' \
        "$INV_LAST_EXP" "$_exp_10b"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_nonzero 'case10b missing bridges fail fast check' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_nonzero 'case10b missing bridges fail full check' "$_rc"

    # Case 10c: Exact R2 negative control — configured 'Caf' must not match
    # NVRAM 'Café' in either Manager or Heal; neither creates/expects br233.
    inv_reset_net
    mkdir -p "$net/wl0.1"
    : > "$MGR_TRACE"
    BOUND_IFACES=''
    WATCH_IFACES=''
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Caf"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    printf 'wl0.1_ssid=Caf\303\251\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    merv_nvram_inventory_invalidate || exit 1
    _mgr_caf_if=""
    _mgr_caf_rc=0
    set +u
    _mgr_caf_if=$(find_if_by_ssid_any Caf 2>/dev/null) || _mgr_caf_rc=$?
    set -u
    inv_assert_nonzero 'case10c Manager does not match Caf against Café' "$_mgr_caf_rc"
    inv_assert_eq 'case10c Manager resolved iface for Caf is empty' "$_mgr_caf_if" ''
    _rc=0
    set +u
    bind_configured_ssids || _rc=$?
    set -u
    inv_assert_zero 'case10c Manager bind_configured_ssids rc for Caf vs Café' "$_rc"
    if [ -d "$net/br233" ]; then
        inv_assert_eq 'case10c Manager did not create br233 for Caf' 'present' 'absent'
    else
        inv_assert_eq 'case10c Manager did not create br233 for Caf' 'absent' 'absent'
    fi
    if grep -Fq "SSID_01 'Caf' not found on any band" "$MGR_TRACE"; then
        inv_assert_eq 'case10c Manager reported Caf not found' 'logged' 'logged'
    else
        inv_assert_eq 'case10c Manager reported Caf not found' 'missing' 'logged'
    fi
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case10c Heal resolver rc for Caf vs Café' "$_rc"
    inv_assert_eq 'case10c Heal excludes VLAN 233 for Caf vs Café' "$INV_LAST_EXP" ''
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case10c Heal fast check agrees with Manager (Caf vs Café)' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case10c Heal full check agrees with Manager (Caf vs Café)' "$_rc"

    # Case 10d: Reached fault coverage for target and inventory normalization
    # failures (tr -d, sed, and to_lower). Any stage failure must propagate as
    # an unavailable observation (nonzero), never as positive absence.
    inv_reset_net
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    printf 'wl0.1_ssid=\357\273\277ASD\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    merv_nvram_inventory_invalidate || exit 1
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case10d baseline BOM+case SSID resolves' "$_rc"
    inv_assert_eq 'case10d baseline BOM+case SSID expects 233' "$INV_LAST_EXP" '233'

    _REAL_TR=$(which tr) || exit 1
    _REAL_SED=$(which sed) || exit 1
    _FAULT_COUNT="$INV_ROOT/fault.count"
    _FAULT_HIT="$INV_ROOT/fault.hit"
    for _fault_case in target-tr:1 inv-tr:2 target-sed:1 inv-sed:2 target-lower:1 inv-lower:2; do
        _fault_kind=${_fault_case%:*}
        _fault_nth=${_fault_case#*:}
        for _fault_target in resolver fast full; do
            _fault_rc=0
            (
                printf '0\n' > "$_FAULT_COUNT"
                rm -f "$_FAULT_HIT"
                _fault_bump() {
                    _fb_n=$(cat "$_FAULT_COUNT" 2>/dev/null || printf '0')
                    _fb_n=$((_fb_n + 1))
                    printf '%s\n' "$_fb_n" > "$_FAULT_COUNT"
                    if [ "$_fb_n" -eq "$_fault_nth" ]; then
                        printf 'hit\n' > "$_FAULT_HIT"
                        return 0
                    fi
                    return 1
                }
                case "$_fault_kind" in
                    target-tr|inv-tr)
                        tr() {
                            if [ "${1:-}" = -d ] && _fault_bump; then
                                return 1
                            fi
                            "$_REAL_TR" "$@"
                        }
                        ;;
                    target-sed|inv-sed)
                        sed() {
                            if [ "${1:-}" = -e ] && _fault_bump; then
                                return 1
                            fi
                            "$_REAL_SED" "$@"
                        }
                        ;;
                    target-lower|inv-lower)
                        to_lower() {
                            if _fault_bump; then
                                return 1
                            fi
                            printf '%s' "$1" | "$_REAL_TR" 'A-Z' 'a-z'
                        }
                        ;;
                esac
                set +u
                case "$_fault_target" in
                    resolver) expected_vlans_from_settings >/dev/null 2>&1 ;;
                    fast) check_vlan_config_fast >/dev/null 2>&1 ;;
                    full) check_vlan_config >/dev/null 2>&1 ;;
                esac
            ) || _fault_rc=$?
            inv_assert_nonzero "case10d ${_fault_kind} fault fails closed (${_fault_target})" "$_fault_rc"
            if [ -f "$_FAULT_HIT" ]; then
                inv_assert_eq "case10d ${_fault_kind} fault reached (${_fault_target})" 'hit' 'hit'
            else
                inv_assert_eq "case10d ${_fault_kind} fault reached (${_fault_target})" 'missed' 'hit'
            fi
        done
    done

    # Case 11a: Accepted Manager does not create br233 for nonexistent SSID;
    # Heal and Manager agree on the resulting topology (187 188 189).
    inv_reset_net
    mkdir -p "$net/wl0.1" "$net/wl0.2" "$net/wl0.3"
    : > "$MGR_TRACE"
    BOUND_IFACES=''
    WATCH_IFACES=''
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "4"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "Net187",
      "SSID_02": "Net188",
      "SSID_03": "Net189",
      "SSID_04": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN",
      "SSIDassign_02": "MAIN",
      "SSIDassign_03": "MAIN",
      "SSIDassign_04": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "187",
      "VLAN_02": "188",
      "VLAN_03": "189",
      "VLAN_04": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    cat > "$MERV_TEST_NVRAM_SRC" <<'EOF'
wl0.1_ssid=Net187
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=Net188
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl0.3_ssid=Net189
wl0.3_ifname=wl0.3
wl0.3_bss_enabled=1
EOF
    MAX_SSIDS=4
    merv_nvram_inventory_invalidate || exit 1
    _rc=0
    set +u
    bind_configured_ssids || _rc=$?
    set -u
    inv_assert_zero 'case11a Manager bind_configured_ssids rc' "$_rc"
    if [ -d "$net/br233" ]; then
        inv_assert_eq 'case11a Manager did not create br233' 'present' 'absent'
    else
        inv_assert_eq 'case11a Manager did not create br233' 'absent' 'absent'
    fi
    if grep -Fq "SSID_04 'asd' not found on any band" "$MGR_TRACE"; then
        inv_assert_eq 'case11a Manager reported nonexistent SSID_04' 'logged' 'logged'
    else
        inv_assert_eq 'case11a Manager reported nonexistent SSID_04' 'missing' 'logged'
    fi
    _actual_11a=$(actual_vlans_from_kernel | tr '\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    inv_assert_eq 'case11a Manager resulting kernel bridges' "$_actual_11a" '187 188 189'
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case11a Heal resolver rc' "$_rc"
    inv_assert_eq 'case11a Heal expected VLANs match Manager topology' "$INV_LAST_EXP" "$_actual_11a"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case11a Heal fast check agrees with Manager topology' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case11a Heal full check agrees with Manager topology' "$_rc"

    # Case 11b: Accepted Manager creates br233 for BOM-prefixed SSID;
    # Heal and Manager agree on the resulting topology (233).
    inv_reset_net
    mkdir -p "$net/wl0.1"
    : > "$MGR_TRACE"
    BOUND_IFACES=''
    WATCH_IFACES=''
    cat > "$SETTINGS_FILE" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "1"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "asd"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "233"
    },
    "Ethernet_ports": {},
    "Trunks": {}
  }
}
EOF
    printf 'wl0.1_ssid=\357\273\277asd\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$MERV_TEST_NVRAM_SRC"
    MAX_SSIDS=1
    merv_nvram_inventory_invalidate || exit 1
    _rc=0
    set +u
    bind_configured_ssids || _rc=$?
    set -u
    inv_assert_zero 'case11b Manager bind_configured_ssids rc for BOM SSID' "$_rc"
    if [ -e "$net/br233/brif/wl0.1" ]; then
        inv_assert_eq 'case11b Manager bound wl0.1 into br233' 'bound' 'bound'
    else
        inv_assert_eq 'case11b Manager bound wl0.1 into br233' 'missing' 'bound'
    fi
    _actual_11b=$(actual_vlans_from_kernel | tr '\n' ' ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    inv_assert_eq 'case11b Manager resulting kernel bridges' "$_actual_11b" '233'
    _rc=0; inv_expected_line || _rc=$?
    inv_assert_zero 'case11b Heal resolver rc' "$_rc"
    inv_assert_eq 'case11b Heal expected VLANs match Manager BOM topology' "$INV_LAST_EXP" "$_actual_11b"
    _rc=0; inv_run_fast || _rc=$?
    inv_assert_zero 'case11b Heal fast check agrees with Manager BOM topology' "$_rc"
    _rc=0; inv_run_full || _rc=$?
    inv_assert_zero 'case11b Heal full check agrees with Manager BOM topology' "$_rc"

    merv_nvram_inventory_invalidate >/dev/null 2>&1 || :
    [ "$INV_FAILURES" -eq 0 ] || exit 1
) || FAILURES=$((FAILURES + 1))

# A stale MAIN trunk in a NODE settings file must never add a Heal bridge
# expectation or launch the trunk script during Manager Apply.
(
    MAX_SSIDS=0
    merv_effective_eth_vlan() { [ "$1" = "1" ] && printf '%s\n' 30 || printf '%s\n' none; }
    json_get_section2_value() {
        case "$3" in
            TRUNK1) printf '%s\n' 1 ;;
            TAGGED_TRUNK1) printf '%s\n' 400 ;;
            UNTAGGED_TRUNK1) printf '%s\n' 401 ;;
        esac
    }
    json_get_flag() { :; }

    extract_function detect_trunks_configured "$BASE_DIR/functions/mervlan_manager.sh" "$TEST_ROOT/detect-trunks.sh" || exit 1
    extract_function run_trunk_if_configured "$BASE_DIR/functions/mervlan_manager.sh" "$TEST_ROOT/run-trunk.sh" || exit 1
    . "$TEST_ROOT/detect-trunks.sh"
    . "$TEST_ROOT/run-trunk.sh"
    read_json_number() { [ "$1" != "TRUNK1" ] || printf '%s\n' 1; }
    info() { :; }
    FUNCDIR="$TEST_ROOT"
    DRY_RUN=no UPLINK_PORT=eth0 DEFAULT_BRIDGE=br0
    printf '%s\n' '#!/bin/sh' 'touch "$0.called"' > "$FUNCDIR/mervlan_trunk.sh"
    chmod 700 "$FUNCDIR/mervlan_trunk.sh" || exit 1

    NODE_ID=none MERV_IS_NODE=0 _SSID_FILTER_TOKEN=MAIN
    [ "$(expected_vlans_from_settings | paste -sd ' ' -)" = "30 400 401" ] || exit 1
    run_trunk_if_configured && [ "$TRUNK_APPLIED" = "1" ] && [ -f "$FUNCDIR/mervlan_trunk.sh.called" ] || exit 1
    rm "$FUNCDIR/mervlan_trunk.sh.called"

    NODE_ID=1 MERV_IS_NODE=0 _SSID_FILTER_TOKEN=NODE1
    [ "$(expected_vlans_from_settings)" = "30" ] || exit 1
    run_trunk_if_configured && [ "$TRUNK_APPLIED" = "0" ] && [ ! -e "$FUNCDIR/mervlan_trunk.sh.called" ] || exit 1
    NODE_ID=none MERV_IS_NODE=1 _SSID_FILTER_TOKEN=MAIN
    [ "$(expected_vlans_from_settings)" = "30" ] || exit 1
    run_trunk_if_configured && [ "$TRUNK_APPLIED" = "0" ] && [ ! -e "$FUNCDIR/mervlan_trunk.sh.called" ] || exit 1

    # Exercise the direct CLI entry point with compact persisted identity.
    # A dummy debug initializer stops MAIN before any interface commands.
    unset LIB_JSON_LOADED MERV_NODE_CONTEXT
    . "$BASE_DIR/settings/lib_json.sh"
    VAR_SETTINGS_LOADED=1 LOG_SETTINGS_LOADED=1 LIB_DEBUG_LOADED=1 LIB_STP_LOADED=1
    merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }
    debug_init_from_json() { exit 81; }
    printf '%s\n' '{"General":{"IS_NODE":"1","NODE_ID":"none"},"TRUNK1":"1"}' > "$SETTINGS_FILE"
    ( set --; . "$BASE_DIR/functions/mervlan_trunk.sh" ) || exit 1
    printf '%s\n' '{"General":{"IS_NODE":"0","NODE_ID":"1"},"TRUNK1":"1"}' > "$SETTINGS_FILE"
    ( set --; . "$BASE_DIR/functions/mervlan_trunk.sh" ) || exit 1
    printf '%s\n' '{"General":{"IS_NODE":"0","NODE_ID":"none"},"TRUNK1":"1"}' > "$SETTINGS_FILE"
    _trunk_rc=0
    ( set --; . "$BASE_DIR/functions/mervlan_trunk.sh" ) || _trunk_rc=$?
    [ "$_trunk_rc" -eq 81 ] || exit 1
) || fail 'MAIN-only LAN trunk contract in Apply, Heal, or standalone trunk entry'
printf 'PASS: Apply, Heal, and standalone trunk entry ignore stale NODE trunks\n'

(
    manager="$BASE_DIR/functions/mervlan_manager.sh"
    extract_function validate_vlan_id "$manager" "$TEST_ROOT/validate-vid.sh" || exit 1
    . "$TEST_ROOT/validate-vid.sh"
    {
        sed -n '/^main() {/,/^  # Lock order/p' "$manager"
        printf '%s\n' 'return 0' '}'
    } > "$TEST_ROOT/validate-candidate.sh"
    . "$TEST_ROOT/validate-candidate.sh"
    info() { :; }
    merv_main_apply_memory_snapshot() { :; }
    acquire_script_lock() { :; }
    apply_log_milestone() { :; }
    DRY_RUN=yes
    read_json() { printf '%s\n' "$eth_vlan"; }
    get_ssid_slot_value() { printf '%s\n' "$ssid_name"; }
    get_vlan_slot_value() { printf '%s\n' "$ssid_vlan"; }
    ETH_PORTS=eth1 MAX_SSIDS=1
    if eth_vlan=1 ssid_name=Guest ssid_vlan=20 main; then exit 1; fi
    if eth_vlan=20 ssid_name=Guest ssid_vlan=4095 main; then exit 1; fi
    eth_vlan=trunk ssid_name=Guest ssid_vlan=20 main || exit 1
    eth_vlan=none ssid_name=unused-placeholder ssid_vlan=4095 main || exit 1
) || fail 'Apply VLAN validation must reject invalid configured VLANs before DHCP Hold'
printf 'PASS: Apply rejects invalid Ethernet and configured SSID VLANs during preflight\n'

(
    extract_function ebt_ok "$BASE_DIR/functions/mervlan_trunk.sh" "$TEST_ROOT/trunk-ebt-ok.sh" || exit 1
    . "$TEST_ROOT/trunk-ebt-ok.sh"
    info() { :; }
    ebtables() { printf '%s\n' "$*" >> "$TEST_ROOT/trunk-ebtables.calls"; }
    DRY_RUN=yes MERV_EBT_OK='' MERV_EBT_PROTO=802_1Q
    ebt_ok && ebt_ok && [ ! -e "$TEST_ROOT/trunk-ebtables.calls" ] || exit 1
    DRY_RUN=no MERV_EBT_OK=''
    ebt_ok || exit 1
    grep -q -- '-A .*--vlan-id' "$TEST_ROOT/trunk-ebtables.calls" || exit 1
) || fail 'Trunk Dry Run must skip the active ebtables probe'
printf 'PASS: Trunk Dry Run skips the active ebtables probe\n'

if [ "$FAILURES" -ne 0 ]; then
    fail "$FAILURES resolver status contract case(s) failed"
fi

printf 'HEAL_VLAN_CONFIG_STATUS_CONTRACT_OK\n'

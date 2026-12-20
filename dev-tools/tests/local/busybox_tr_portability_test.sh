#!/bin/sh
# GROUP=SETTINGS HARDWARE VLAN MAC_SHIELD BOOT NODES INSTALL UPDATE RECOVERY
# COLLISION=0
# Focused portability test for R3-M2c-R2: native ASUS XT8 BusyBox 1.25.1 tr
# compiled without CONFIG_FEATURE_TR_CLASSES (literal [:class:] handling).
#
# Uses an executable PATH tr wrapper that emulates BusyBox 1.25.1 literal
# [:class:] behavior (so any regression to [:upper:]/[:lower:]/[:space:]
# fails deterministically on modern Linux hosts).
#
# Optional environment:
#   MERV_TEST_AWK=busybox   Route awk through an executable PATH wrapper
#                           invoking "busybox awk".
#   MERV_ORIG_REF=<commit>  Git ref for negative defect-detection check
#                           (default: 8abb4352792fe18f426b32174754154e68d4aae9).

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ORIG_REF="${MERV_ORIG_REF:-8abb4352792fe18f426b32174754154e68d4aae9}"
umask 077
mkdir -p /tmp/mervlan_tmp || exit 1
TEST_ROOT=$(mktemp -d /tmp/mervlan_tmp/selftest.busybox-tr-portability.XXXXXX) || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15
mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/inv" "$TEST_ROOT/ssh" || exit 1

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

find_abs_bin() {
  for _fab_d in /usr/bin /bin /usr/local/bin; do
    if [ -x "$_fab_d/$1" ]; then
      printf '%s\n' "$_fab_d/$1"
      return 0
    fi
  done
  return 1
}

REAL_TR=$(find_abs_bin tr) || { printf 'FATAL: tr not found\n' >&2; exit 1; }
REAL_AWK=$(find_abs_bin awk) || { printf 'FATAL: awk not found\n' >&2; exit 1; }
REAL_WC=$(find_abs_bin wc) || { printf 'FATAL: wc not found\n' >&2; exit 1; }

if [ "${MERV_TEST_AWK:-host}" = busybox ]; then
  cat > "$TEST_ROOT/bin/awk" <<'EOF'
#!/bin/sh
exec busybox awk "$@"
EOF
  chmod 700 "$TEST_ROOT/bin/awk" || exit 1
fi

# Executable PATH tr wrapper replicating ASUS XT8 BusyBox 1.25.1 tr without
# CONFIG_FEATURE_TR_CLASSES: [:class:] is NOT expanded as a character class,
# but instead treated as the literal characters '[', ':', ..., ']'.
cat > "$TEST_ROOT/bin/tr" <<EOF
#!/bin/sh
_has_class=0
for _a in "\$@"; do
  case "\$_a" in
    *"[:"*":]"*) _has_class=1; break ;;
  esac
done
if [ "\$_has_class" -eq 0 ]; then
  exec '$REAL_TR' "\$@"
fi
# Emulate BusyBox 1.25.1 literal-character handling of [:class:] args:
# pass each byte literally via awk so host GNU/BusyBox tr cannot expand classes.
_del=0
_s1=""
_s2=""
for _a in "\$@"; do
  case "\$_a" in
    -d) _del=1 ;;
    -*) ;;
    *)
      if [ -z "\$_s1" ]; then _s1="\$_a"; else _s2="\$_a"; fi
      ;;
  esac
done
exec '$REAL_AWK' -v del="\$_del" -v s1="\$_s1" -v s2="\$_s2" '
  BEGIN {
    n1 = length(s1); n2 = length(s2)
    for (i = 1; i <= n1; i++) {
      c = substr(s1, i, 1)
      if (del) {
        drop[c] = 1
      } else if (n2 > 0) {
        r = (i <= n2) ? substr(s2, i, 1) : substr(s2, n2, 1)
        map[c] = r
      }
    }
    ORS = ""
  }
  {
    line = \$0
    out = ""
    len = length(line)
    for (i = 1; i <= len; i++) {
      c = substr(line, i, 1)
      if (del) {
        if (!(c in drop)) out = out c
      } else {
        out = out ((c in map) ? map[c] : c)
      }
    }
    if (NR > 1) print "\n"
    print out
  }
'
EOF
chmod 700 "$TEST_ROOT/bin/tr" || exit 1

cat > "$TEST_ROOT/bin/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
cat "$TR_TEST_NVRAM"
EOF
chmod 700 "$TEST_ROOT/bin/nvram" || exit 1

PATH="$TEST_ROOT/bin:$PATH"
export PATH

# Ubuntu BusyBox ash (CONFIG_FEATURE_SH_STANDALONE) resolves built-in applets
# before PATH; dispatch tr via function to the executable wrapper so both dash
# and standalone busybox ash exercise the XT8-mode literal [:class:] behavior.
tr() { "$TEST_ROOT/bin/tr" "$@"; }

# 0. Self-check: verify the XT8-mode tr wrapper reproduces exact native firmware evidence
_self_bad=$(printf 'TRUNK ASUS trunk asus none\n' | tr '[:upper:]' '[:lower:]')
if [ "$_self_bad" = "TRUNK ASUS trlnk asls none" ]; then
  pass "self-check: XT8-mode tr wrapper reproduces native [:upper:]/[:lower:] corruption"
else
  fail "self-check: XT8-mode tr wrapper got [$_self_bad], expected [TRUNK ASUS trlnk asls none]"
fi

_self_good=$(printf 'TRUNK ASUS trunk asus none\n' | tr 'A-Z' 'a-z')
if [ "$_self_good" = "trunk asus trunk asus none" ]; then
  pass "self-check: explicit tr 'A-Z' 'a-z' produces exact lowercase"
else
  fail "self-check: explicit tr 'A-Z' 'a-z' got [$_self_good]"
fi

_self_ws_bad=$(printf ' \t123\r\n' | tr -d '[:space:]')
if [ "$_self_ws_bad" != "123" ]; then
  pass "self-check: XT8-mode tr wrapper reproduces native tr -d '[:space:]' failure"
else
  fail "self-check: XT8-mode tr wrapper unexpectedly stripped whitespace with [:space:]"
fi

_self_ws_good=$(printf ' \t123\r\n\013\014' | tr -d ' \t\r\n\v\f')
if [ "$_self_ws_good" = "123" ]; then
  pass "self-check: explicit 6-char ASCII whitespace deletion yields exact 123"
else
  fail "self-check: explicit 6-char ASCII whitespace deletion got [$_self_ws_good]"
fi

# 1. Negative control: prove the pinned historical source fails under XT8-mode tr
ORIG_JSON="$TEST_ROOT/lib_json.orig.sh"
if git -C "$BASE_DIR" show "${ORIG_REF}:settings/lib_json.sh" > "$ORIG_JSON" 2>/dev/null; then
  NEG_SETTINGS="$TEST_ROOT/neg_settings.json"
  cat > "$NEG_SETTINGS" <<'EOF'
{
  "VLAN": {
    "Ethernet_ports": {
      "ETH1_VLAN": "trunk",
      "ETH2_VLAN": "asus",
      "ETH3_VLAN": "TRUNK",
      "ETH4_VLAN": "ASUS",
      "ETH5_VLAN": "187"
    }
  }
}
EOF
  (
    LIB_JSON_LOADED=""
    . "$ORIG_JSON" || exit 99
    _neg_ok=0
    merv_effective_eth_vlan 1 "$NEG_SETTINGS" none >/dev/null 2>&1 && _neg_ok=1
    merv_effective_eth_vlan 2 "$NEG_SETTINGS" none >/dev/null 2>&1 && _neg_ok=1
    merv_effective_eth_vlan 3 "$NEG_SETTINGS" none >/dev/null 2>&1 && _neg_ok=1
    merv_effective_eth_vlan 4 "$NEG_SETTINGS" none >/dev/null 2>&1 && _neg_ok=1
    [ "$_neg_ok" -eq 0 ] || exit 1
    [ "$(merv_effective_eth_vlan 5 "$NEG_SETTINGS" none)" = "187" ] || exit 2
  ) && pass "negative control: pinned source reproduces native trunk/asus/TRUNK/ASUS failure under XT8-mode tr" \
    || fail "negative control: pinned source did not fail as expected under XT8-mode tr"
fi

# Load candidate libraries under XT8-mode tr
MERV_BASE="$BASE_DIR"
MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT/inv"
MERV_NVRAM_INVENTORY_SCOPE="tr_portability"
MERV_SSH_TMPDIR="$TEST_ROOT/ssh"
export MERV_BASE MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MERV_SSH_TMPDIR
LIB_NODE_JOBS_LOADED=1
. "$BASE_DIR/settings/lib_identity.sh" || exit 1
. "$BASE_DIR/settings/lib_json.sh" || exit 1
. "$BASE_DIR/settings/lib_radio.sh" || exit 1
. "$BASE_DIR/settings/lib_br0_guard.sh" || exit 1
. "$BASE_DIR/settings/mac_shield_snapshot.sh" || exit 1

extract_fn() {
  awk -v n="$2" '
    { sub(/\r$/, "") }
    $0 ~ ("^" n "\\(\\)[[:space:]]*\\{") { on=1 }
    on { print }
    on && (/^}$/ || ($0 ~ ("^" n "\\(\\)") && /; }$/)) { exit }
    END { if (!on) exit 1 }
  ' "$1" > "$3" || exit 1
}

MGR="$BASE_DIR/functions/mervlan_manager.sh"
for _fn in normalize_basic normalize_iface normalize_ssid to_lower \
  merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
  ssid_configured_for_iface is_internal_vap find_if_by_ssid_any; do
  extract_fn "$MGR" "$_fn" "$TEST_ROOT/fn_$_fn.sh"
  . "$TEST_ROOT/fn_$_fn.sh" || exit 1
done
info() { :; }; warn() { :; }; error() { :; }

assert_eq() {
  if [ "$2" = "$3" ]; then
    pass "$1"
  else
    fail "$1 (got [$2], expected [$3])"
  fi
}

assert_rc() {
  _ar_lbl="$1"; _ar_exp="$2"; shift 2
  _ar_rc=0
  "$@" >/dev/null 2>&1 || _ar_rc=$?
  if [ "$_ar_rc" -eq "$_ar_exp" ]; then
    pass "$_ar_lbl (rc=$_ar_rc)"
  else
    fail "$_ar_lbl (got rc=$_ar_rc, expected $_ar_exp)"
  fi
}

# 2. Numeric Ethernet VLANs, modes & aliases (mixed case), MAIN/NODE, structured/legacy parity, invalid rejection
ETH_JSON="$TEST_ROOT/eth_portability.json"
cat > "$ETH_JSON" <<'EOF'
{
  "VLAN": {
    "Ethernet_ports": {
      "ETH1_VLAN": "187",
      "ETH2_VLAN": "trunk",
      "ETH3_VLAN": "TRUNK",
      "ETH4_VLAN": "TrUnK",
      "ETH5_VLAN": "asus",
      "ETH6_VLAN": "ASUS",
      "ETH7_VLAN": "NoNe",
      "ETH8_VLAN": "bad_mode"
    },
    "Node_overrides": {
      "NODE1": {
        "NODE1_Ethernet_ports": {
          "NODE1_ETH1_VLAN": "205",
          "NODE1_ETH2_VLAN": "TRUNK",
          "NODE1_ETH3_VLAN": "AsUs",
          "NODE1_ETH4_VLAN": "NONE",
          "NODE1_ETH5_VLAN": "1",
          "NODE1_ETH6_VLAN": "4095",
          "NODE1_ETH7_VLAN": "trlnk"
        }
      }
    }
  }
}
EOF

ETH_FLAT="$TEST_ROOT/eth_flat_portability.json"
cat > "$ETH_FLAT" <<'EOF'
{
  "ETH1_VLAN": "187",
  "ETH2_VLAN": "TrUnK",
  "ETH3_VLAN": "ASUS",
  "NODE2_ETH1_VLAN": "310",
  "NODE2_ETH2_VLAN": "TRUNK",
  "NODE2_ETH3_VLAN": "AsUs"
}
EOF

assert_eq "eth MAIN numeric 187" "$(merv_effective_eth_vlan 1 "$ETH_JSON" none)" "187"
assert_eq "eth MAIN trunk lowercase" "$(merv_effective_eth_vlan 2 "$ETH_JSON" none)" "trunk"
assert_eq "eth MAIN TRUNK uppercase" "$(merv_effective_eth_vlan 3 "$ETH_JSON" main)" "trunk"
assert_eq "eth MAIN TrUnK mixed case" "$(merv_effective_eth_vlan 4 "$ETH_JSON" MAIN)" "trunk"
assert_eq "eth MAIN asus lowercase" "$(merv_effective_eth_vlan 5 "$ETH_JSON" none)" "none"
assert_eq "eth MAIN ASUS uppercase" "$(merv_effective_eth_vlan 6 "$ETH_JSON" none)" "none"
assert_eq "eth MAIN NoNe mixed case" "$(merv_effective_eth_vlan 7 "$ETH_JSON" none)" "none"
assert_rc "eth MAIN invalid bad_mode rejected" 1 merv_effective_eth_vlan 8 "$ETH_JSON" none

assert_eq "eth NODE1 numeric 205" "$(merv_effective_eth_vlan 1 "$ETH_JSON" 1)" "205"
assert_eq "eth NODE1 TRUNK uppercase" "$(merv_effective_eth_vlan 2 "$ETH_JSON" 1)" "trunk"
assert_eq "eth NODE1 AsUs mixed case" "$(merv_effective_eth_vlan 3 "$ETH_JSON" 1)" "none"
assert_eq "eth NODE1 NONE uppercase" "$(merv_effective_eth_vlan 4 "$ETH_JSON" 1)" "none"
assert_rc "eth NODE1 invalid VLAN 1 rejected" 1 merv_effective_eth_vlan 5 "$ETH_JSON" 1
assert_rc "eth NODE1 invalid VLAN 4095 rejected" 1 merv_effective_eth_vlan 6 "$ETH_JSON" 1
assert_rc "eth NODE1 corrupted trlnk rejected" 1 merv_effective_eth_vlan 7 "$ETH_JSON" 1
assert_eq "eth NODE1 missing port 8 defaults native none" "$(merv_effective_eth_vlan 8 "$ETH_JSON" 1)" "none"

assert_eq "eth legacy flat MAIN 187" "$(merv_effective_eth_vlan 1 "$ETH_FLAT" none)" "187"
assert_eq "eth legacy flat MAIN TrUnK" "$(merv_effective_eth_vlan 2 "$ETH_FLAT" none)" "trunk"
assert_eq "eth legacy flat MAIN ASUS" "$(merv_effective_eth_vlan 3 "$ETH_FLAT" none)" "none"
assert_eq "eth legacy flat NODE2 310" "$(merv_effective_eth_vlan 1 "$ETH_FLAT" 2)" "310"
assert_eq "eth legacy flat NODE2 TRUNK" "$(merv_effective_eth_vlan 2 "$ETH_FLAT" 2)" "trunk"
assert_eq "eth legacy flat NODE2 AsUs" "$(merv_effective_eth_vlan 3 "$ETH_FLAT" 2)" "none"

ETH_PORTS="eth1 eth2 eth3 eth4 eth5 eth6 eth7"
assert_eq "merv_managed_eth_iface_vid_list MAIN skips trunk/asus/none" \
  "$(merv_managed_eth_iface_vid_list "$ETH_JSON" none)" "eth1 187"

# 3. Node role resolution (standalone / AiMesh, mixed case, default, invalid)
ROLE_JSON="$TEST_ROOT/role_portability.json"
cat > "$ROLE_JSON" <<'EOF'
{
  "Nodes": {
    "NODE1_ROLE": "AiMesh",
    "NODE2_ROLE": "AIMESH",
    "NODE3_ROLE": "aimesh",
    "NODE4_ROLE": "Standalone",
    "NODE5_ROLE": "STANDALONE",
    "NODE6_ROLE": "",
    "NODE7_ROLE": "invalid_role"
  }
}
EOF
assert_eq "node_role AiMesh mixed case" "$(merv_node_role 1 "$ROLE_JSON")" "aimesh"
assert_eq "node_role AIMESH uppercase" "$(merv_node_role 2 "$ROLE_JSON")" "aimesh"
assert_eq "node_role aimesh lowercase" "$(merv_node_role 3 "$ROLE_JSON")" "aimesh"
assert_eq "node_role Standalone mixed case" "$(merv_node_role 4 "$ROLE_JSON")" "standalone"
assert_eq "node_role STANDALONE uppercase" "$(merv_node_role 5 "$ROLE_JSON")" "standalone"
assert_eq "node_role empty defaults standalone" "$(merv_node_role 6 "$ROLE_JSON")" "standalone"
assert_rc "node_role invalid_role rejected" 1 merv_node_role 7 "$ROLE_JSON"

# 4. WAN Native numeric and default modes (mixed case + invalid rejection)
WAN_JSON="$TEST_ROOT/wan_portability.json"
cat > "$WAN_JSON" <<'EOF'
{
  "VLAN": {
    "WAN_Native": {
      "WAN_NATIVE_MAIN": "ASUS",
      "WAN_NATIVE_NODE1": "asus",
      "WAN_NATIVE_NODE2": "NoNe",
      "WAN_NATIVE_NODE3": "100",
      "WAN_NATIVE_NODE4": "trunk",
      "WAN_NATIVE_NODE5": "1"
    }
  }
}
EOF
assert_eq "wan_native MAIN ASUS -> none" "$(merv_configured_wan_native_value main "$WAN_JSON")" "none"
assert_eq "wan_native NODE1 asus -> none" "$(merv_configured_wan_native_value 1 "$WAN_JSON")" "none"
assert_eq "wan_native NODE2 NoNe -> none" "$(merv_configured_wan_native_value 2 "$WAN_JSON")" "none"
assert_eq "wan_native NODE3 numeric 100" "$(merv_configured_wan_native_value 3 "$WAN_JSON")" "100"
assert_rc "wan_native NODE4 trunk rejected" 1 merv_configured_wan_native_value 4 "$WAN_JSON"
assert_rc "wan_native NODE5 VLAN 1 rejected" 1 merv_configured_wan_native_value 5 "$WAN_JSON"

# 5. Manager to_lower and case-insensitive SSID matching (preserving non-target characters)
assert_eq "to_lower preserves trunk/asus/digits/symbols" \
  "$(to_lower 'TRUNK_Asus-123:a/b.c!@#')" "trunk_asus-123:a/b.c!@#"
assert_eq "to_lower lowercase fast path preserves u/p/e/r" \
  "$(to_lower 'trunk_asus_upper_lower_99')" "trunk_asus_upper_lower_99"

TR_TEST_NVRAM="$TEST_ROOT/nvram.raw"
export TR_TEST_NVRAM
cat > "$TR_TEST_NVRAM" <<'EOF'
wl0.1_ssid=TrunkGuest_5G
wl0.1_ifname=wl0.1
wl0.2_ssid=asus_iot
wl0.2_ifname=wl0.2
EOF
merv_nvram_inventory_invalidate >/dev/null 2>&1 || :
assert_eq "find_if_by_ssid_any lowercase query matches mixed-case TrunkGuest_5G" \
  "$(find_if_by_ssid_any 'trunkguest_5g')" "wl0.1"
assert_eq "find_if_by_ssid_any uppercase query matches lowercase asus_iot" \
  "$(find_if_by_ssid_any 'ASUS_IOT')" "wl0.2"

# 6. Numeric normalization with all 6 explicit ASCII whitespace chars + quotes
INT_JSON="$TEST_ROOT/int_portability.json"
printf '{\n  "BOOT_ENABLED": " \t\013\0141\r ",\n  "BAD_INT": " \t12a\r ",\n  "Hardware": {\n    "MAX_SSIDS": " \t\013\01412\r "\n  }\n}\n' > "$INT_JSON"

assert_eq "json_get_int strips all 6 ASCII whitespace chars and quotes" \
  "$(json_get_int BOOT_ENABLED 0 "$INT_JSON")" "1"
assert_rc "json_get_int rejects non-numeric with whitespace" \
  1 json_get_int BAD_INT 9 "$INT_JSON"
assert_eq "json_get_hw_int strips all 6 ASCII whitespace chars and quotes" \
  "$(json_get_hw_int MAX_SSIDS 0 "$INT_JSON")" "12"

# Verify merge_preserved count extraction under XT8-mode tr (uses wc -l | tr -d ' \t\r\n\v\f')
OLD_MERGE="$TEST_ROOT/merge_old.json"
NEW_MERGE="$TEST_ROOT/merge_new.json"
cat > "$OLD_MERGE" <<'EOF'
{
  "General": {
    "BOOT_ENABLED": "1",
    "NODE_PARALLELISM": "3"
  }
}
EOF
cat > "$NEW_MERGE" <<'EOF'
{
  "General": {
    "BOOT_ENABLED": "0",
    "NODE_PARALLELISM": "2"
  }
}
EOF
mkdir -p "$TEST_ROOT/merge_work" || exit 1
if merv_settings_merge_preserved "$OLD_MERGE" "$NEW_MERGE" "$TEST_ROOT/merge_work" && \
   [ "${MERV_SETTINGS_MERGE_EXTRACTED:-0}" -eq 2 ] && \
   [ "${MERV_SETTINGS_MERGE_APPLIED:-0}" -eq 2 ] && \
   [ "$(json_get_int NODE_PARALLELISM 0 "$NEW_MERGE")" = "3" ]; then
  pass "merv_settings_merge_preserved count normalization works under XT8-mode tr"
else
  fail "merv_settings_merge_preserved failed under XT8-mode tr (extracted=${MERV_SETTINGS_MERGE_EXTRACTED:-unset})"
fi

# 7. The uninstall integer parser consumes the flag reader's raw output.
# Load just the function and inject bytes the line-oriented JSON fixture cannot carry.
uninstall_int() (
  extract_fn "$BASE_DIR/uninstall.sh" json_get_int "$TEST_ROOT/uninstall_int.sh"
  . "$TEST_ROOT/uninstall_int.sh" || exit 1
  json_get_flag() { printf '%s' "$raw_int"; }
  raw_int="$1"
  json_get_int BOOT_ENABLED 9 "$INT_JSON"
)

assert_eq "combined deletion removes only ASCII whitespace and double quotes" \
  "$(printf ' \t"[s:\rp\na\013c\014e]":x' | tr -d ' \t\r\n\v\f"')" '[s:pace]:x'
assert_eq "uninstall integer parser accepts a whitespace-padded quoted number" \
  "$(uninstall_int "$(printf ' \t"1\r\n2\013\014"')")" 12
int_rc=0
int_result=$(uninstall_int '12[:space:]') || int_rc=$?
assert_eq "uninstall integer parser preserves invalid characters and returns the default" \
  "$int_result:$int_rc" '9:1'

# 8. Source the actual generated remote body in this shell so tr goes through
# the emulation even under standalone ash. The boot command is a local stub.
node_boot_detail() (
  extract_fn "$BASE_DIR/functions/sync_nodes.sh" sync_node_boot_reconcile_body "$TEST_ROOT/boot_emitter.sh"
  . "$TEST_ROOT/boot_emitter.sh" || exit 1
  sync_node_boot_reconcile_body > "$TEST_ROOT/boot_body.sh" || exit 1
  . "$TEST_ROOT/boot_body.sh" || exit 1
  mkdir -p "$TEST_ROOT/node/settings" || exit 1
  cp "$INT_JSON" "$TEST_ROOT/node/settings/settings.json" || exit 1
  printf '%s\n' 'json_get_flag() { printf "%s" "$boot_flag"; }' > "$TEST_ROOT/node/settings/lib_json.sh" || exit 1
  SCRIPTS_DIR="$TEST_ROOT/node/scripts"
  boot_flag="$1"
  sh() {
    [ "$1" = "$TEST_ROOT/node/functions/mervlan_boot.sh" ] || return 99
    printf '%s\n' "$2" >> "$TEST_ROOT/boot_calls"
    return 17
  }
  : > "$TEST_ROOT/boot_calls"
  boot_rc=0
  sync_node_boot_reconcile "$TEST_ROOT/node" || boot_rc=$?
  printf '%s:%s:%s' "$boot_rc" "$SYNC_NODE_BOOT_DETAIL" "$(cat "$TEST_ROOT/boot_calls")"
)
assert_eq "generated Sync Nodes boot helper selects enable with padded flag" \
  "$(node_boot_detail "$(printf ' \t\r\n\013\0141 ')")" '1:boot-enable-failed:enable'
assert_eq "generated Sync Nodes boot helper rejects literal class characters before boot" \
  "$(node_boot_detail '0[:space:]')" '1:invalid-boot-enabled:'

# 9. Feed real count consumers the field padding that host wc may omit.
wc() {
  local _wc_count
  _wc_count=$("$REAL_WC" "$@") || return 1
  if [ "$1" = "${padded_wc:-}" ]; then
    printf ' \t\r\n\013\014%s\n' "$_wc_count"
  else
    printf '%s\n' "$_wc_count"
  fi
}
(
  padded_wc=-l
  MERV_STATE_ROOT="$TEST_ROOT/state"
  MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
  MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
  . "$BASE_DIR/settings/lib_update_state.sh" || exit 1
  merv_update_journal_write tr-test completed ref 1 1 0 0 0 none &&
    merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_STATE" = completed ] &&
    printf 'format=1\nrun_id=tr-test\ncreated_epoch=1\n' > "$MERV_UPDATE_QUIESCE_FILE" &&
    merv_update_quiesce_state && [ "$MERV_UPDATE_QUIESCE_STATE" = active ] &&
    printf 'extra=1\n' >> "$MERV_UPDATE_QUIESCE_FILE" &&
    { merv_update_quiesce_state; [ "$?" = 2 ] && [ "$MERV_UPDATE_QUIESCE_STATE" = malformed ]; }
) && pass "padded wc counts preserve Update journal and quiesce classification" \
  || fail "padded wc counts broke Update journal or quiesce classification"

archive_size_kb() (
  padded_wc=-c
  extract_fn "$BASE_DIR/functions/mervlan_backup.sh" mb_archive_expanded_kb "$TEST_ROOT/archive_size.sh"
  . "$TEST_ROOT/archive_size.sh" || exit 1
  printf 'fixture\n' | gzip -c > "$TEST_ROOT/archive.gz" || exit 1
  mb_archive_expanded_kb "$TEST_ROOT/archive.gz"
)
assert_eq "backup expanded archive size accepts a padded byte count" "$(archive_size_kb)" 1

# 10. Scan shipped shell and template text, including generated remote bodies.
# Limit the match to the tr command segment so later sed/grep/awk classes are allowed.
if awk '
  FNR == 1 { source = "" }
  /^[[:space:]]*#/ { next }
  source == "" { line = FNR }
  { source = source $0 }
  sub(/\\$/, "", source) { next }
  source ~ /(^|[[:space:]|;&(\/])tr[[:space:]]+[^|;&)]*\[:[[:alpha:]]+:\]/ {
    printf "%s:%d: %s\n", FILENAME, line, source
    bad = 1
  }
  { source = "" }
  END { if (bad) exit 1 }
' "$BASE_DIR"/functions/*.sh "$BASE_DIR"/settings/*.sh "$BASE_DIR"/templates/*.sh \
  "$BASE_DIR/install.sh" "$BASE_DIR/uninstall.sh" "$BASE_DIR/mervlan.asp"; then
  pass "shipped shell and templates have no tr character-class operands"
else
  fail "found a tr character-class operand in shipped shell or templates"
fi

printf 'BUSYBOX_TR_PORTABILITY_SUMMARY pass=%s fail=%s\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]

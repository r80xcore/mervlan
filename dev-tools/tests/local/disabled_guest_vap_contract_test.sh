#!/bin/sh
# GROUP=VLAN HARDWARE
# COLLISION=0
# Issue #59. Run the production phases with a synthetic NVRAM and netdev tree.
set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
MERV_BASE="${MERV_TEST_SOURCE_ROOT:-$BASE_DIR}"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-guest.XXXXXX") || exit 1
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 1' 1 2 3 15
TRACE="$TEST_ROOT/trace"
NVRAM="$TEST_ROOT/nvram"
export TRACE NVRAM
fail() { printf 'FAIL: %s\n' "$*" >&2; cat "$TRACE" >&2; exit 1; }
log() { printf '%s\n' "$*" >> "$TRACE"; }
info() { log "$@"; }
warn() { log "$@"; }
error() { log "$@"; }
assert() { "$@" || fail "$*"; }
reject() { if "$@"; then fail "unexpected success: $*"; fi; }
shows() { awk '/^nvram-show$/ { n++ } END { print n+0 }' "$TRACE"; }

mkdir "$TEST_ROOT/bin" || exit 1
cat > "$TEST_ROOT/bin/nvram" <<'NVRAM_CMD'
#!/bin/sh
[ "$1" = show ] || exit 2
echo nvram-show >> "$TRACE"
cat "$NVRAM"
NVRAM_CMD
chmod 700 "$TEST_ROOT/bin/nvram" || exit 1
PATH="$TEST_ROOT/bin:$PATH"
MERV_NVRAM_INVENTORY_ROOT="$TEST_ROOT/inventory"
MERV_SYS_CLASS_NET_ROOT="$TEST_ROOT/net"
net="$MERV_SYS_CLASS_NET_ROOT"
SNAPSHOT="$MERV_BASE/settings/mac_shield_snapshot.sh"
MANAGER="$MERV_BASE/functions/mervlan_manager.sh"
HEAL="$MERV_BASE/functions/heal_event.sh"
SETTINGS_FILE="$TEST_ROOT/settings.json" LOCKDIR="$TEST_ROOT/locks"
. "$MERV_BASE/settings/lib_br0_guard.sh"
. "$MERV_BASE/settings/lib_mervqt.sh"
. "$SNAPSHOT"

# Replace only the real kernel path in extracted code with the fixture root.
load_functions() {
  local source="$1" name
  shift
  for name do
    awk -v name="$name" '
      $0 ~ ("^" name "\\(\\)[[:space:]]*\\{") { inside=1 }
      inside { sub(/\/sys\/class\/net/, "$net"); print }
      inside && (/^}$/ || /; }$/ && $0 ~ ("^" name "\\(")) { exit }
    ' "$source" > "$TEST_ROOT/function.sh" || fail "extract $name"
    [ -s "$TEST_ROOT/function.sh" ] || fail "missing $name"
    . "$TEST_ROOT/function.sh" || fail "load $name"
  done
}
load_functions "$MANAGER" main apply_log_milestone normalize_basic normalize_iface normalize_ssid \
  to_lower merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
  merv_manager_restart_inventory_prepare \
  ssid_configured_for_iface is_internal_vap is_native_radio is_wl_iface iface_exists \
  wait_for_interface ssid_in_nvram find_if_by_ssid_any boot_wait_for_configured_ssids \
  bind_configured_ssids note_bound_iface queue_watch attach_to_bridge set_ap_isolation \
  verify_interface_binding merv_manager_final_security_check merv_manager_corrective_pass \
  merv_manager_settle_observe post_rc_watchdog is_number
load_functions "$SNAPSHOT" merv_mac_snapshot_preconditions_ok
load_functions "$HEAL" check_wl_iface_placements expected_vlans_from_settings \
  check_vlan_config check_vlan_config_fast bridge_has_members actual_vlans_from_kernel

MODEL=fixture PRODUCTID=fixture WAN_IF=eth5 TOPOLOGY=switch ETH_PORTS=''
DRY_RUN=no PERSISTENT=no MERV_MANAGER_MODE=normal MERV_IS_NODE=0 NODE_ID=''
MAX_SSIDS=1 _SSID_FILTER_TOKEN=MAIN DEFAULT_BRIDGE=br0 ENABLE_NATIVE_SSID=0
MANAGER_PARENT_RUN_ID='' MANAGER_HANDOFF_ID='' SKIP_COLLECT=yes
MERV_DHCP_HOLD_STATE_ROOT="$TEST_ROOT/hold"
MANAGER_DHCP_TOKEN='' BOUND_IFACES='' WATCH_IFACES=''
mkdir -p "$LOCKDIR" "$net/br0/brif" "$net/wl0.1" "$net/wl3.1"
touch "$SETTINGS_FILE"
get_ssid_slot_value() { [ "$1" != 1 ] || echo Guests; }
get_vlan_slot_value() { [ "$1" != 1 ] || echo 50; }
get_apiso_slot_value() { [ "$1" != 1 ] || echo 1; }
is_ssid_slot_allowed() { return 0; }
json_get_section2_value() { :; }
json_get_flag() { echo "${2:-}"; }
trim_spaces() { printf '%s\n' "$1"; }
validate_vlan_id() { [ "$1" = none ] || mervqt_valid_vid "$1"; }
merv_effective_eth_vlan() { if [ "$1" = 1 ]; then echo "${ETH_VID:-none}"; else echo none; fi; }
merv_managed_eth_iface_vid_list() { :; }
merv_is_valid_node_id() { return 1; }
check_wan_native_health() { :; }
check_managed_eth_placements() { :; }
heal_protected_wait() { :; }
wl_leaked_to_br0() { return 1; }

merv_main_apply_memory_snapshot() { :; }
merv_main_apply_advisory_record() { :; }
acquire_script_lock() { :; }
release_script_lock() { log lock-release; }
merv_action_progress_update() { :; }
merv_observation_wait_idle() { :; }
merv_native_auth_snapshot() { :; }
merv_native_auth_audit() { :; }
validate_configuration() { :; }
boot_wait_for_rc_quiet() { :; }
merv_dhcp_hold_reconcile() { :; }
merv_dhcp_hold_acquire() { MERV_DHCP_HOLD_TOKEN=test-token; }
merv_dhcp_hold_mark_mutating() { :; }
merv_dhcp_hold_mark_verified() { log verified; }
merv_dhcp_hold_release() { log hold-release; }
merv_dhcp_hold_abandon() { :; }
merv_dhcp_hold_rules_observed() { :; }
merv_dhcp_hold_rules_present() { :; }
merv_dhcp_hold_enforce() { :; }
run_wan_native() { :; }
run_trunk_if_configured() { :; }
show_configuration_summary() { :; }
restart_services() { :; }
is_ap_mode() { [ "${AP_MODE:-yes}" = yes ]; }
rc_queue_has() { return 1; }
rc_proc_busy() { return 1; }
merv_guarded_sleep() { :; }
sleep() { log "sleep:$1"; }
track_change() { :; }
ebtables() { return 1; }
ebt_mac_shield_init_and_apply() { :; }
ebt_quarantine_release() { log "qt-release:$1"; }
merv_mac_shield_verify_exact() { :; }
cleanup_existing_config() {
  rm -rf "$net/br50"
}
merv_manager_arm_l2_before_mutation() { ebt_quarantine_ensure_expected_rules; }
merv_guard_tick() { merv_qt_verify_exact; }
ebt_quarantine_ensure_expected_rules() {
  local pairs
  pairs=$(merv_qt_expected_iface_vid_list) || return 1
  printf '%s\n' "$pairs" > "$TEST_ROOT/qt"
}
_merv_ebtables_get_dump() {
  printf '%s\n' 'ebtables -t filter -N MERV_QT' \
    'ebtables -t filter -A FORWARD -j MERV_QT' 'ebtables -t filter -A INPUT -j MERV_QT'
  awk 'NF == 2 { print "ebtables -t filter -A MERV_QT -i " $1 " --logical-in br0 -j DROP" }' "$TEST_ROOT/qt"
}
merv_dhcp_hold_wait_stable() {
  if [ "$("$1")" = healthy ]; then return 0; fi
  "$2" && [ "$("$1")" = healthy ]
}
ensure_vlan_bridge() {
  mkdir -p "$net/br$1/brif" && touch "$net/br$1/brif/eth5.$1"
}
member_of_bridge() { [ -e "$net/$1/brif/$2" ]; }
remove_from_all_bridges() {
  local members
  for members in "$net"/*/brif; do rm -f "$members/$1"; done
}
brctl() {
  case "$1" in
    addif) : > "$net/$2/brif/$3" ;;
    delif) rm -f "$net/$2/brif/$3" ;;
    *) return 1 ;;
  esac
}
wl() {
  log "wl:$2:$3:${4:-}"
  [ -d "$net/$2" ]
}
merv_soft_evict_wl_from_br0() {
  local pairs iface vid
  pairs=$(merv_iface_vid_list) || return 1
  if [ "$1" = manager-post-quiet ]; then
    merv_qt_verify_exact && log "post-quiet-verify:exact"
    log "post-quiet-qt:$(tr '\n' ',' < "$TEST_ROOT/qt")"
  fi
  log "$1:$(shows):$(printf '%s\n' "$pairs" | tr '\n' ',')"
  while read -r iface vid; do
    [ -z "$iface" ] || rm -f "$net/br0/brif/$iface"
  done <<PAIRS
$pairs
PAIRS
}
wait_for_rc_quiet() {
  log "quiet:$(shows)"
  merv_guard_tick || return 1
  if [ "${REMAP:-no}" = yes ]; then
    sed 's/wl2\.2/wl2.3/g' "$NVRAM" > "$NVRAM.new" && mv "$NVRAM.new" "$NVRAM" || return 1
    remove_from_all_bridges wl2.2
    rmdir "$net/wl2.2" && mkdir "$net/wl2.3" || return 1
    touch "$net/br0/brif/wl2.3"
  fi
  # The guard tick keeps using the cache while rc is in flight.
  merv_guard_tick || return 1
  log "quiet:$(shows)"
}
boot_monotonic_now() {
  local t
  t=$(cat "$TEST_ROOT/clock") || return 1
  echo "$((t + 1))" > "$TEST_ROOT/clock"
  echo "$t"
}

guest() {
  printf '%s_ssid=Guests\n%s_ifname=%s\n' "$1" "$1" "$1"
  [ "$#" -lt 2 ] || printf '%s_bss_enabled=%s\n' "$1" "$2"
}
{
  guest wl0.1 1
  guest wl2.2 0
  guest wl3.1 1
} > "$NVRAM"
: > "$TRACE"
rc=0
main || rc=$?
printf 'Mixed Apply rc=%s, nvram show=%s, appearance sleep=%ss\n' "$rc" "$(shows)" \
  "$(awk -F: '/^sleep:/ { sum+=$2 } END { print sum+0 }' "$TRACE")"
if [ "${1:-}" = baseline ]; then
  assert test "$rc" -eq 1
  assert grep -Fq 'wl2.2 did not appear within ~63s' "$TRACE"
  assert grep -Fxq 'wl:wl2.2:ap_isolate:1' "$TRACE"
  assert grep -Fq 'AP isolation: one or more interface updates failed' "$TRACE"
  # The baseline Heal resolver runs without nounset in production.
  set +u
  reject check_vlan_config
  reject merv_mac_snapshot_preconditions_ok
  set -u
  assert test "$(shows)" -eq 1
  printf 'Baseline Heal and snapshot both rejected the absent band\n'
else
  assert test "$rc" -eq 0
  assert test "$(shows)" -eq 4
  reject grep -Eq '^sleep:|^wl:wl2\.2:|^qt-release:wl2\.2' "$TRACE"
  for band in wl0.1 wl3.1; do
    assert test -e "$net/br50/brif/$band"
    assert grep -Fxq "wl:$band:ap_isolate:1" "$TRACE"
  done
  assert grep -Fxq 'wl2.2 50' "$TEST_ROOT/qt"
  assert grep -Fxq hold-release "$TRACE"
  assert merv_manager_final_security_check
  assert merv_manager_corrective_pass
  assert check_vlan_config
  assert check_vlan_config_fast
  assert merv_mac_snapshot_preconditions_ok
  assert test "$(shows)" -eq 4

  # Reject both br0 and a foreign bridge even if the VAP also has a
  # purported membership in br50. A detached dormant netdev is allowed.
  mkdir -p "$net/wl2.2" "$net/other/brif"
  assert merv_mac_snapshot_preconditions_ok
  : > "$net/br50/brif/wl2.2"
  assert merv_manager_final_security_check
  for unsafe in br0 other; do
    : > "$net/$unsafe/brif/wl2.2"
    reject merv_manager_final_security_check
    reject merv_manager_corrective_pass
    reject check_vlan_config
    reject merv_mac_snapshot_preconditions_ok
    rm "$net/$unsafe/brif/wl2.2"
  done
  ln -s "$net/other" "$net/wl2.2/master"
  reject merv_manager_final_security_check
  rm "$net/wl2.2/master" "$net/br50/brif/wl2.2"
  rmdir "$net/wl2.2"

  # Exact QT still requires the DROP for the absent dormant VAP.
  sed -i '/^wl2\.2 /d' "$TEST_ROOT/qt"
  reject merv_manager_final_security_check
  assert ebt_quarantine_ensure_expected_rules

  # A conflicting ifname, missing or malformed state, and an enabled but
  # absent VAP all retain strict readiness and placement.
  cp "$NVRAM" "$TEST_ROOT/mixed"
  MERV_MANAGER_MODE=boot
  echo 0 > "$TEST_ROOT/clock"
  assert boot_wait_for_configured_ssids 1
  for state in alias missing malformed enabled; do
    case "$state" in
      alias)
        cat "$TEST_ROOT/mixed"
        printf '%s\n' 'wl1.4_ssid=Other' 'wl1.4_ifname=wl2.2' 'wl1.4_bss_enabled=1'
        ;;
      missing) sed '/^wl2\.2_bss_enabled=/d' "$TEST_ROOT/mixed" ;;
      malformed) sed 's/^wl2\.2_bss_enabled=0/wl2.2_bss_enabled=00/' "$TEST_ROOT/mixed" ;;
      enabled) sed 's/^wl2\.2_bss_enabled=0/wl2.2_bss_enabled=1/' "$TEST_ROOT/mixed" ;;
    esac > "$NVRAM"
    assert merv_nvram_inventory_invalidate
    assert merv_nvram_inventory_read
    reject merv_nvram_guest_lookup disabled-iface wl2.2
    reject boot_wait_for_configured_ssids 1
    reject merv_manager_final_security_check
    reject check_vlan_config
    reject merv_mac_snapshot_preconditions_ok
  done
  printf '%s\n' 'wl2.2_bss_enabled=0' >> "$NVRAM"
  assert merv_nvram_inventory_invalidate
  reject merv_nvram_inventory_read
  MERV_MANAGER_MODE=normal

  # Policy is applied normally once the band has been re-enabled.
  sed 's/_bss_enabled=0/_bss_enabled=1/' "$TEST_ROOT/mixed" > "$NVRAM"
  mkdir "$net/wl2.2"
  assert merv_iface_vid_cache_disable
  : > "$TRACE"
  assert main
  assert grep -Fxq 'wl:wl2.2:ap_isolate:1' "$TRACE"
  assert test -e "$net/br50/brif/wl2.2"
  assert test "$(shows)" -eq 4
  assert check_vlan_config
fi

# Use an initially enabled, present band to exercise the same restart path
# against either source tree. Capture which mapping QT verified at eviction.
for AP_MODE in yes no; do
  if [ -e "$net/wl2.3" ]; then
    remove_from_all_bridges wl2.3
    rmdir "$net/wl2.3"
  fi
  mkdir -p "$net/wl2.2"
  { guest wl0.1 1; guest wl2.2 1; guest wl3.1 1; } > "$NVRAM"
  assert merv_iface_vid_cache_disable
  BOUND_IFACES='' WATCH_IFACES='' REMAP=yes
  : > "$TRACE"
  rc=0
  main || rc=$?
  printf 'Mid-quiet remap AP mode=%s: Apply rc=%s, nvram show=%s, %s\n' \
    "$AP_MODE" "$rc" "$(shows)" "$(grep '^post-quiet-qt:' "$TRACE")"
  assert test "$(grep -c '^quiet:2$' "$TRACE")" -eq 2
  assert grep -Fxq 'post-quiet-verify:exact' "$TRACE"
  if [ "${1:-}" = baseline ]; then
    assert grep -Fxq 'post-quiet-qt:wl0.1 50,wl2.2 50,wl3.1 50,' "$TRACE"
    assert test "$(shows)" -eq 3
    reject grep -Fxq hold-release "$TRACE"
  else
    assert test "$rc" -eq 0
    assert grep -Fxq 'post-quiet-qt:wl0.1 50,wl2.3 50,wl3.1 50,' "$TRACE"
    assert test "$(shows)" -eq 4
    assert test -e "$net/br50/brif/wl2.3"
    assert grep -Fxq hold-release "$TRACE"
    reject test -e "$net/br0/brif/wl2.3"
    case " $WATCH_IFACES " in *" wl2.2,50 "*) fail 'stale corrective target' ;; esac
  fi
done
[ "${1:-}" != baseline ] || exit 0

# All-disabled VLANs need no bridge, but still have exact quarantine. Verify
# a unique case-only resolution retains protection and an unsafe attachment
# fails even when Heal has no expected active VLANs.
REMAP=no
remove_from_all_bridges wl0.1
remove_from_all_bridges wl2.3
remove_from_all_bridges wl3.1
rmdir "$net/wl0.1" "$net/wl2.3" "$net/wl3.1"
for label in Guests gUeStS; do
  if [ "$label" = Guests ]; then
    { guest wl0.1 0; guest wl2.2 0; guest wl3.1 0; } > "$NVRAM"
  else
    guest wl2.2 0 | sed "s/Guests/$label/" > "$NVRAM"
  fi
  assert merv_iface_vid_cache_disable
  BOUND_IFACES='' WATCH_IFACES=''
  : > "$TRACE"
  assert main
  assert test "$(shows)" -eq 4
  reject grep -Eq '^sleep:|^wl:' "$TRACE"
  reject test -d "$net/br50"
  assert grep -Fxq 'wl2.2 50' "$TEST_ROOT/qt"
  assert test -z "$(expected_vlans_from_settings)"
  ETH_VID=50
  assert test "$(expected_vlans_from_settings)" = 50
  ETH_VID=none
  assert check_vlan_config
  assert check_vlan_config_fast
  assert merv_mac_snapshot_preconditions_ok
  mkdir -p "$net/wl2.2"
  : > "$net/br0/brif/wl2.2"
  reject check_vlan_config
  reject check_vlan_config_fast
  reject merv_manager_final_security_check
  reject merv_mac_snapshot_preconditions_ok
  rm "$net/br0/brif/wl2.2"
  rmdir "$net/wl2.2"
done

# An enabled case-only match stays protected when it returns.
sed -i 's/_bss_enabled=0/_bss_enabled=1/' "$NVRAM"
mkdir "$net/wl2.2"
assert merv_iface_vid_cache_disable
: > "$TRACE"
assert main
assert grep -Fxq 'wl2.2 50' "$TEST_ROOT/qt"
assert grep -Fxq 'wl:wl2.2:ap_isolate:1' "$TRACE"
assert test -e "$net/br50/brif/wl2.2"
printf 'DISABLED_GUEST_VAP_CONTRACT_OK\n'

#!/bin/sh
# Manager NVRAM inventory contract.
#
# Exercises the production inventory reader, timeout seam, and manager main
# preflight with a fixture nvram command.  The fixture deliberately blocks the
# actual `nvram show` operation; elapsed time is therefore bounded by the
# production timeout helper rather than a simulated clock.  No router state is
# touched and all fixture state is private to this process.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="${TMPDIR:-/tmp}/mervlan-manager-nvram.$$"
BIN_DIR="$TEST_ROOT/bin"
TRACE="$TEST_ROOT/trace"
INVENTORY_ROOT="$TEST_ROOT/inventory"
umask 077
mkdir -p "$BIN_DIR" "$INVENTORY_ROOT" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

FAILURES=0
MANAGER_CASES=0
fail() { printf 'FAIL: %s\n' "$1" >&2; FAILURES=$((FAILURES + 1)); }
pass() { printf 'PASS: %s\n' "$1"; }
case_pass() {
  MANAGER_CASES=$((MANAGER_CASES + 1))
  [ "$FAILURES" -eq "$1" ] && pass "$2"
}

MANAGER="$BASE_DIR/functions/mervlan_manager.sh"
SNAPSHOT="$BASE_DIR/settings/mac_shield_snapshot.sh"
[ -f "$MANAGER" ] || fail "manager source missing: $MANAGER"
[ -f "$SNAPSHOT" ] || fail "snapshot source missing: $SNAPSHOT"

# The command is the NVRAM-related production boundary.  In stall mode it
# never returns on its own; the extracted production timeout helper must reap
# it.  Normal mode is a stable inventory fixture used to prove the valid path.
cat > "$BIN_DIR/nvram" <<'EOF'
#!/bin/sh
if [ "${1:-}" != show ]; then
  exit 2
fi
printf 'show-start\n' >> "$MANAGER_NVRAM_TRACE"
if [ "${MANAGER_NVRAM_MODE:-normal}" = stall ]; then
  exec sleep 10
fi
  case "${MANAGER_NVRAM_MODE:-normal}" in
  exit-status)
    printf 'status-output\n'
    exit 7
    ;;
  normal)
    {
      printf 'wl0.1_ssid=Guest\n'
      printf 'wl0.1_ifname=wl0.1\n'
      printf 'size: 123\n'
      printf 'unrelated=preserved-by-source-but-not-selected\n'
      printf 'wl_ssid=base-radio-but-not-an-inventory-target\n'
      printf 'wl_ifname=eth0\n'
      printf 'wlbp_ssid=backhaul-but-not-an-inventory-target\n'
      printf 'wlbp_ifname=wlbp0\n'
      printf 'wl0/foo_ssid=slash-namespace-but-not-an-inventory-target\n'
      printf 'wl0:foo_ifname=colon-namespace-but-not-an-inventory-target\n'
      printf '0:ccode=US\n'
      printf '0:ccode=US-duplicate-unrelated\n'
      printf '1:macaddr=00:11:22:33:44:55\n'
      printf 'pci/1/1/ccode=US\n'
      printf 'wl0.10_akm=psk2sae\n'
      printf 'wl0.10_auth=0\n'
      printf 'wl0.10_bss_enabled=0\n'
      printf 'wl2_chansps=firmware-wireless-metadata\n'
      _long_value=$(printf '%0717d' 0 | tr '0' X)
      printf 'rc_support=%s\n' "$_long_value"
      _normal_i=0
      while [ "$_normal_i" -lt 4653 ]; do
        printf 'unrelated_%04d=ignored-%04d\n' "$_normal_i" "$_normal_i"
        _normal_i=$((_normal_i + 1))
      done
    } > "${MANAGER_NVRAM_NORMAL_FILE:?}" || exit 3
    cat "$MANAGER_NVRAM_NORMAL_FILE" || exit 3
    ;;
  near-match)
    printf 'wl0.1_ssid=Guest\n'
    printf 'wl0.1_ifname=wl0.1\n'
    printf 'wl0..1_ssid=near-match\n'
    printf 'wl0.1_ssid_extra=suffix-variant\n'
    printf 'xwl0.1_ssid=prefix-variant\n'
    printf 'wlbp_ssid=unrelated-prefix\n'
    ;;
  saved-live)
    [ -n "${MANAGER_NVRAM_SAVED_LIVE_FILE:-}" ] &&
      [ -f "$MANAGER_NVRAM_SAVED_LIVE_FILE" ] || exit 3
    cat "$MANAGER_NVRAM_SAVED_LIVE_FILE" || exit 3
    ;;
  malformed-key)
    printf 'wl0.1_ssid\n'
    printf 'wl0.1_ifname\n'
    ;;
  malformed-prefix)
    printf 'wl0foo_ssid=Malformed\n'
    ;;
  malformed-suffix)
    printf 'wl0.1_ssid_extra=Malformed\n'
    ;;
  unsafe-ssid)
    printf 'wl0.1_ssid=Guest\001Unsafe\n'
    ;;
  unsafe-ifname)
    printf 'wl0.1_ifname=wl0.1;touch\n'
    ;;
  invalid-bss-2)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=2\n'
    ;;
  invalid-bss-false)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=false\n'
    ;;
  invalid-bss-cmd)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=0;touch\n'
    ;;
  dup-bss)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\nwl0.1_bss_enabled=0\n'
    ;;
  malformed-bss-key)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled\n'
    ;;
  quoted-bss)
    printf 'wl0.1_ssid=Guest\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled= "0" \n'
    printf 'wl0.2_ssid=Guest2\nwl0.2_ifname=wl0.2\nwl0.2_bss_enabled="1"\n'
    printf 'wl0.3_ssid=Guest3\nwl0.3_ifname=wl0.3\nwl0.3_bss_enabled=\n'
    printf 'wl0_bss_enabled=0\nwl0garbage_bss_enabled=0\nwl0.1.2_bss_enabled=0\nwl0.1_bss_enabled_extra=0\nwlbp_bss_enabled=0\n'
    ;;
  scale-200)
    _si=1
    while [ "$_si" -le 66 ]; do
      printf 'wl0.%d_ssid=S%d\nwl0.%d_ifname=wl0.%d\nwl0.%d_bss_enabled=%d\n' \
        "$_si" "$_si" "$_si" "$_si" "$_si" "$((_si % 2))"
      _si=$((_si + 1))
    done
    printf 'wl1.1_ssid=Extra\nwl1.1_ifname=wl1.1\n'
    ;;
  scale-385)
    _si=1
    while [ "$_si" -le 128 ]; do
      printf 'wl0.%d_ssid=S%d\nwl0.%d_ifname=wl0.%d\nwl0.%d_bss_enabled=1\n' \
        "$_si" "$_si" "$_si" "$_si" "$_si"
      _si=$((_si + 1))
    done
    printf 'wl1.1_ssid=OverLimit\n'
    ;;
  duplicate)
    printf 'wl0.1_ssid=Guest\n'
    printf 'wl0.1_ssid=Guest-again\n'
    ;;
esac
printf 'show-end\n' >> "$MANAGER_NVRAM_TRACE"
exit 0
EOF
chmod 700 "$BIN_DIR/nvram" || exit 1

PATH="$BIN_DIR:$PATH"
export PATH
MANAGER_NVRAM_TRACE="$TRACE"
MANAGER_NVRAM_NORMAL_FILE="$TEST_ROOT/normal.raw"
MANAGER_NVRAM_MODE=normal
export MANAGER_NVRAM_TRACE MANAGER_NVRAM_NORMAL_FILE MANAGER_NVRAM_MODE

# Extract complete named production functions.  Closing braces inside the
# bodies are indented; the unindented brace is the function boundary.
extract_fn() {
  _ef_src="$1" _ef_name="$2" _ef_dst="$3"
  awk -v wanted="$_ef_name" '
    $0 ~ ("^" wanted "\\(\\)[[:space:]]*\\{") { inside=1 }
    inside { print }
    inside && /^}$/ { exit }
  ' "$_ef_src" > "$_ef_dst" || return 1
  [ -s "$_ef_dst" ]
}

EXTRACTED="$TEST_ROOT/extracted"
mkdir -p "$EXTRACTED" || exit 1
extract_fn "$SNAPSHOT" merv_nvram_inventory_process_start "$EXTRACTED/inventory-process.sh" || fail 'inventory process-start extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_clear_state "$EXTRACTED/inventory-clear-state.sh" || fail 'inventory clear-state extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_set_error "$EXTRACTED/inventory-set-error.sh" || fail 'inventory set-error extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_target_key_valid "$EXTRACTED/inventory-target-key.sh" || fail 'inventory target-key extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_artifacts_safe "$EXTRACTED/inventory-artifacts-safe.sh" || fail 'inventory artifact safety extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_validate_records "$EXTRACTED/inventory-validate.sh" || fail 'inventory record validation extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_path "$EXTRACTED/inventory-path.sh" || fail 'inventory path extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_publish_state "$EXTRACTED/inventory-publish.sh" || fail 'inventory state extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_mark_error "$EXTRACTED/inventory-error.sh" || fail 'inventory error extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_invalidate "$EXTRACTED/inventory-invalidate.sh" || fail 'inventory invalidate extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_read "$EXTRACTED/inventory-read.sh" || fail 'inventory read extraction'
extract_fn "$SNAPSHOT" merv_nvram_inventory_value "$EXTRACTED/inventory-value.sh" || fail 'inventory value extraction'
extract_fn "$SNAPSHOT" merv_normalize_basic "$EXTRACTED/normalize-basic.sh" || fail 'normalize basic extraction'
extract_fn "$SNAPSHOT" merv_normalize_ssid "$EXTRACTED/normalize-ssid.sh" || fail 'normalize ssid extraction'
extract_fn "$SNAPSHOT" merv_nvram_slot_bss_disabled "$EXTRACTED/slot-bss-disabled.sh" || fail 'slot bss disabled extraction'
extract_fn "$SNAPSHOT" merv_nvram_iface_alias_conflict "$EXTRACTED/iface-alias-conflict.sh" || fail 'iface alias conflict extraction'
extract_fn "$SNAPSHOT" merv_nvram_ssid_all_disabled "$EXTRACTED/ssid-all-disabled.sh" || fail 'ssid all disabled extraction'
extract_fn "$SNAPSHOT" merv_dormant_vap_bridge_safe "$EXTRACTED/dormant-bridge-safe.sh" || fail 'dormant bridge safe extraction'
extract_fn "$SNAPSHOT" merv_mac_build_expected_iface_vid "$EXTRACTED/real-builder.sh" || fail 'real builder extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_active_list "$EXTRACTED/iface-active-list.sh" || fail 'active list extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_classified_list "$EXTRACTED/iface-classified-list.sh" || fail 'classified list extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_pairs_validate "$EXTRACTED/iface-pairs-validate.sh" || fail 'derived pair validator extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_cache_path "$EXTRACTED/iface-cache-path.sh" || fail 'derived cache path extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_cache_remove_files "$EXTRACTED/iface-cache-remove.sh" || fail 'derived cache removal extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_cache_enable "$EXTRACTED/iface-cache-enable.sh" || fail 'derived cache enable extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_cache_invalidate "$EXTRACTED/iface-cache-invalidate.sh" || fail 'derived cache invalidation extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_cache_disable "$EXTRACTED/iface-cache-disable.sh" || fail 'derived cache disable extraction'
extract_fn "$SNAPSHOT" merv_iface_vid_list "$EXTRACTED/iface-list.sh" || fail 'derived cache list extraction'
extract_fn "$MANAGER" main "$EXTRACTED/main.sh" || fail 'manager main extraction'
extract_fn "$MANAGER" cleanup_on_exit "$EXTRACTED/cleanup.sh" || fail 'manager cleanup extraction'
for _manager_fn in \
  normalize_basic normalize_iface normalize_ssid to_lower \
  merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
  ssid_configured_for_iface is_internal_vap find_if_by_ssid find_if_by_ssid_any \
  ssid_in_nvram boot_monotonic_now boot_wait_for_configured_ssids nvram_base_for_ifname \
  set_ap_isolation attach_to_bridge bind_configured_ssids \
  merv_manager_watch_vap_eligible merv_manager_corrective_pass merv_manager_final_security_check \
  merv_manager_verify_active_protected merv_manager_arm_l2_before_mutation; do
  extract_fn "$MANAGER" "$_manager_fn" "$EXTRACTED/$_manager_fn.sh" || \
    fail "manager SSID helper extraction: $_manager_fn"
done
extract_fn "$BASE_DIR/settings/lib_ssh.sh" _merv_timeout_collect_tree \
  "$EXTRACTED/timeout-collect.sh" || fail 'timeout tree collector extraction'
extract_fn "$BASE_DIR/settings/lib_ssh.sh" _merv_timeout_signal_tree \
  "$EXTRACTED/timeout-signal.sh" || fail 'timeout tree signal extraction'
extract_fn "$BASE_DIR/settings/lib_ssh.sh" _merv_timeout_run "$EXTRACTED/timeout.sh" || fail 'timeout helper extraction'

# XT8/ASUSWRT has no native timeout applet.  Force the production fallback so
# normal and stalled `nvram show` paths exercise the live shell shape locally.
merv_has() {
  [ "${1:-}" != timeout ] && command -v "$1" >/dev/null 2>&1
}
_merv_log_err() { printf 'TIMEOUT-ERROR:%s\n' "$*" >> "$TRACE"; }
. "$EXTRACTED/timeout-collect.sh" || fail 'timeout tree collector load'
. "$EXTRACTED/timeout-signal.sh" || fail 'timeout tree signal load'
. "$EXTRACTED/timeout.sh" || fail 'timeout helper load'
for _inventory_piece in "$EXTRACTED"/inventory-*.sh; do
  . "$_inventory_piece" || fail "inventory helper load: $_inventory_piece"
done
. "$EXTRACTED/normalize-basic.sh" || fail 'normalize basic load'
. "$EXTRACTED/normalize-ssid.sh" || fail 'normalize ssid load'
. "$EXTRACTED/slot-bss-disabled.sh" || fail 'slot bss disabled load'
. "$EXTRACTED/iface-alias-conflict.sh" || fail 'iface alias conflict load'
. "$EXTRACTED/ssid-all-disabled.sh" || fail 'ssid all disabled load'
. "$EXTRACTED/dormant-bridge-safe.sh" || fail 'dormant bridge safe load'
for _iface_piece in "$EXTRACTED"/iface-*.sh; do
  . "$_iface_piece" || fail "derived cache helper load: $_iface_piece"
done
for _manager_piece in \
  normalize_basic normalize_iface normalize_ssid to_lower \
  merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
  ssid_configured_for_iface is_internal_vap find_if_by_ssid find_if_by_ssid_any \
  ssid_in_nvram boot_monotonic_now boot_wait_for_configured_ssids nvram_base_for_ifname \
  set_ap_isolation bind_configured_ssids; do
  . "$EXTRACTED/$_manager_piece.sh" || fail "manager SSID helper load: $_manager_piece"
done

# Derived-cache tests keep the NVRAM read itself out of the oracle.  This stub
# is replaced by the real builder in the RC contract; here it lets the real
# cache wrapper exercise state identity and row validation deterministically.
mervqt_valid_vid() {
  [ "$1" -ge 2 ] 2>/dev/null && [ "$1" -le 4094 ] 2>/dev/null
}
MOCK_DERIVED_ROWS='wl0.1 10'
merv_mac_build_expected_iface_vid() {
  case "${1:-protected}" in
    classified)
      [ -n "$MOCK_DERIVED_ROWS" ] && printf '%s\n' "$MOCK_DERIVED_ROWS" | awk '{print $1 " " $2 " strict"}'
      ;;
    *)
      printf '%s\n' "$MOCK_DERIVED_ROWS"
      ;;
  esac
}

# Valid normal inventory: one real `nvram show`, validated records, and the
# process-scoped cache remain unchanged across repeated reads.
MERV_NVRAM_INVENTORY_ROOT="$INVENTORY_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=manager
MERV_NVRAM_READ_TIMEOUT=2
MERV_NVRAM_INVENTORY_MAX_RAW_BYTES=1048576
MERV_NVRAM_INVENTORY_MAX_RAW_RECORDS=32768
MERV_NVRAM_INVENTORY_MAX_RAW_LINES=32768
MERV_NVRAM_INVENTORY_MAX_RAW_LINE_BYTES=8192
MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES=32768
MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS=384
MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES=256
MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES=128
MERV_SSH_TMPDIR="$TEST_ROOT/timeout-root"
mkdir -p "$MERV_SSH_TMPDIR" || exit 1
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MERV_NVRAM_READ_TIMEOUT \
  MERV_NVRAM_INVENTORY_MAX_RAW_BYTES MERV_NVRAM_INVENTORY_MAX_RAW_RECORDS \
  MERV_NVRAM_INVENTORY_MAX_RAW_LINES MERV_NVRAM_INVENTORY_MAX_RAW_LINE_BYTES \
  MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES \
  MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES \
  MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES MERV_SSH_TMPDIR
: > "$TRACE"

timeout_tree_clean() {
  _ttc_leftovers=$(find "$MERV_SSH_TMPDIR" -type d -name 'timeout_out.*' -print 2>/dev/null) || return 1
  [ -z "$_ttc_leftovers" ]
}

# The live inventory caller enables noclobber while holding fd 3.  Exercise
# the real fallback directly in that shell shape and retain exact child
# output/status assertions so an ordinary `>` regression fails deterministically.
_case_failures=$FAILURES
rm -f "$TEST_ROOT/fallback-success.out"
if (
  set -C
  exec 3> "$TEST_ROOT/fallback-success.out" 2>/dev/null || exit 126
  _merv_timeout_run 2 nvram show >&3 2>/dev/null
  _timeout_capture_rc=$?
  exec 3>&-
  exit "$_timeout_capture_rc"
); then
  _timeout_capture_rc=0
else
  _timeout_capture_rc=$?
fi
[ "$_timeout_capture_rc" -eq 0 ] || fail "fallback normal command returned rc=$_timeout_capture_rc, expected 0"
cmp -s "$MANAGER_NVRAM_NORMAL_FILE" "$TEST_ROOT/fallback-success.out" ||
  fail 'fallback normal command output changed or was lost under noclobber'
timeout_tree_clean || fail 'fallback normal command left timeout scratch tree behind'
case_pass "$_case_failures" 'fallback preserved successful nvram status/output under noclobber and cleaned its tree'

MANAGER_NVRAM_MODE=exit-status
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
rm -f "$TEST_ROOT/fallback-status.out"
if (
  set -C
  exec 3> "$TEST_ROOT/fallback-status.out" 2>/dev/null || exit 126
  _merv_timeout_run 2 nvram show >&3 2>/dev/null
  _timeout_capture_rc=$?
  exec 3>&-
  exit "$_timeout_capture_rc"
); then
  _timeout_capture_rc=0
else
  _timeout_capture_rc=$?
fi
[ "$_timeout_capture_rc" -eq 7 ] || fail "fallback nonzero command returned rc=$_timeout_capture_rc, expected 7"
[ "$(cat "$TEST_ROOT/fallback-status.out" 2>/dev/null || printf '')" = status-output ] ||
  fail 'fallback nonzero command output was not preserved exactly'
timeout_tree_clean || fail 'fallback nonzero command left timeout scratch tree behind'
case_pass "$_case_failures" 'fallback preserved exact nonzero status/output and cleaned its tree'

MANAGER_NVRAM_MODE=stall
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
rm -f "$TEST_ROOT/fallback-timeout.out"
START_EPOCH=$(date +%s)
if (
  set -C
  exec 3> "$TEST_ROOT/fallback-timeout.out" 2>/dev/null || exit 126
  _merv_timeout_run 1 nvram show >&3 2>/dev/null
  _timeout_capture_rc=$?
  exec 3>&-
  exit "$_timeout_capture_rc"
); then
  _timeout_capture_rc=0
else
  _timeout_capture_rc=$?
fi
END_EPOCH=$(date +%s)
ELAPSED=$((END_EPOCH - START_EPOCH))
[ "$_timeout_capture_rc" -eq 124 ] || fail "fallback stalled command returned rc=$_timeout_capture_rc, expected 124"
[ ! -s "$TEST_ROOT/fallback-timeout.out" ] || fail 'fallback stalled command emitted unexpected output'
[ "$ELAPSED" -ge 1 ] && [ "$ELAPSED" -le 5 ] || fail "fallback stalled command exceeded hard bound (${ELAPSED}s)"
timeout_tree_clean || fail 'fallback stalled command left timeout scratch tree behind'
case_pass "$_case_failures" "fallback enforced hard deadline/status and cleaned its tree in ${ELAPSED}s"

MANAGER_NVRAM_MODE=normal
export MANAGER_NVRAM_MODE
: > "$TRACE"
_case_failures=$FAILURES
if ! merv_nvram_inventory_read; then
  fail "normal inventory unexpectedly failed (reason=${MERV_NVRAM_INVENTORY_REASON:-unset})"
fi
[ "$(wc -c < "$MANAGER_NVRAM_NORMAL_FILE" 2>/dev/null || printf 0)" -ge 100000 ] ||
  fail 'normal fixture is not live-sized by raw bytes'
[ "$(wc -l < "$MANAGER_NVRAM_NORMAL_FILE" 2>/dev/null || printf 0)" = 4672 ] ||
  fail 'normal fixture line count changed from the live-shaped input'
[ "$(awk 'index($0, "=") > 0 { n++ } END { print n + 0 }' "$MANAGER_NVRAM_NORMAL_FILE" 2>/dev/null || printf 0)" = 4671 ] ||
  fail 'normal fixture record count changed from the live-shaped input'
[ "$(awk '{ if (length($0) > max) max=length($0) } END { print max + 0 }' "$MANAGER_NVRAM_NORMAL_FILE" 2>/dev/null || printf 0)" = 728 ] ||
  fail 'normal fixture maximum unrelated line is not the live-observed 728 bytes'
[ "${MERV_NVRAM_INVENTORY_STATUS:-}" = valid ] || fail 'normal inventory status is not valid'
[ "$(merv_nvram_inventory_value wl0.1_ssid 2>/dev/null)" = Guest ] || fail 'normal inventory SSID value changed'
[ "$(merv_nvram_inventory_value wl0.1_ifname 2>/dev/null)" = wl0.1 ] || fail 'normal inventory ifname value changed'
[ "$(merv_nvram_inventory_value wl0.10_bss_enabled 2>/dev/null)" = 0 ] || fail 'normal inventory bss_enabled value not retained'
[ "$(wc -l < "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null || printf 0)" = 3 ] || fail 'normal inventory selected record count changed'
if grep -Eq '^(0:ccode|1:macaddr|pci/1/1/ccode|wl_ssid|wl_ifname|wlbp_ssid|wlbp_ifname)=' \
    "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null; then
  fail 'normal inventory selected unrelated NVRAM keys'
fi
merv_nvram_inventory_read || fail 'cached normal inventory read failed'
[ "$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)" = 1 ] || fail 'normal inventory did not retain one cached nvram show'
case_pass "$_case_failures" 'normal inventory validated and cached without changing selected records'

# Target-looking but non-exact firmware keys are unrelated records.  Only the
# two exact target records may be selected.
merv_nvram_inventory_invalidate || fail 'near-match inventory invalidation failed'
MANAGER_NVRAM_MODE=near-match
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
if ! merv_nvram_inventory_read; then
  fail "near-match inventory unexpectedly failed (reason=${MERV_NVRAM_INVENTORY_REASON:-unset})"
fi
[ "$(wc -l < "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null || printf 0)" = 2 ] ||
  fail 'near-match inventory selected a non-exact key'
case_pass "$_case_failures" 'near-match wl and wlbp namespaces were ignored semantically'

# When the bounded live-probe artifacts are present, feed their complete
# MAIN/NODE1 captures through the same production parser.  The cases are
# optional so this local contract remains portable outside the evidence bundle.
run_saved_live_case() {
  _rsl_label="$1"
  _rsl_file="$2"
  _rsl_expected_keys="$3"
  _rsl_expected_records="$4"
  if [ ! -f "$_rsl_file" ] || [ ! -f "$_rsl_expected_keys" ]; then
    printf 'SKIP: %s saved-live fixture unavailable (%s)\n' "$_rsl_label" "$_rsl_file" >&2
    return 0
  fi
  merv_nvram_inventory_invalidate || fail "$_rsl_label saved-live invalidation failed"
  MANAGER_NVRAM_MODE=saved-live
  MANAGER_NVRAM_SAVED_LIVE_FILE="$_rsl_file"
  export MANAGER_NVRAM_MODE MANAGER_NVRAM_SAVED_LIVE_FILE
  _case_failures=$FAILURES
  if ! merv_nvram_inventory_read; then
    fail "$_rsl_label saved-live inventory failed (reason=${MERV_NVRAM_INVENTORY_REASON:-unset})"
  fi
  [ "${MERV_NVRAM_INVENTORY_STATUS:-}" = valid ] || fail "$_rsl_label saved-live status is not valid"
  [ "$(wc -l < "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null || printf 0)" = "$_rsl_expected_records" ] ||
    fail "$_rsl_label saved-live selected record count changed"
  awk -F= '{print $1}' "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null | sort > "$TEST_ROOT/${_rsl_label}.selected.keys"
  awk '{sub(/\r$/, ""); print}' "$_rsl_expected_keys" | sort > "$TEST_ROOT/${_rsl_label}.expected.keys"
  cmp -s "$TEST_ROOT/${_rsl_label}.selected.keys" "$TEST_ROOT/${_rsl_label}.expected.keys" ||
    fail "$_rsl_label saved-live exact target key set changed"
  if grep -Eq '^(wl_|wlbp_|[0-9]+:|[^=]*/[^=]*=)' "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null; then
    fail "$_rsl_label saved-live retained an unrelated key"
  fi
  [ "$(merv_nvram_inventory_value wl0.1_ifname 2>/dev/null)" = wl0.1 ] ||
    fail "$_rsl_label saved-live selected ifname lookup changed"
  merv_nvram_inventory_read || fail "$_rsl_label saved-live cache revalidation failed"
  case_pass "$_case_failures" "$_rsl_label saved-live parser accepted raw bounds and selected exact targets"
}

run_saved_live_case MAIN "$BASE_DIR/.tmp/CORR-PREDEP-LIVE-2026-09-08/MAIN/nvram-show.raw" \
  "$BASE_DIR/.tmp/CORR-PREDEP-LIVE-2026-09-08/MAIN/exact-target-keys.txt" 30
run_saved_live_case NODE1 "$BASE_DIR/.tmp/CORR-PREDEP-LIVE-2026-09-08/NODE1/nvram-show.raw" \
  "$BASE_DIR/.tmp/CORR-PREDEP-LIVE-2026-09-08/NODE1/exact-target-keys.txt" 34

expect_inventory_failure() {
  _eif_mode="$1"
  _eif_reason="$2"
  merv_nvram_inventory_invalidate || fail "$_eif_mode inventory invalidation failed"
  MANAGER_NVRAM_MODE="$_eif_mode"
  export MANAGER_NVRAM_MODE
  _case_failures=$FAILURES
  _eif_rc=0
  if merv_nvram_inventory_read; then
    fail "$_eif_mode inventory unexpectedly succeeded"
  else
    _eif_rc=$?
  fi
  [ "$_eif_rc" -eq 2 ] || fail "$_eif_mode inventory returned rc=$_eif_rc, expected 2"
  [ "${MERV_NVRAM_INVENTORY_STATUS:-}" = error ] || fail "$_eif_mode inventory did not publish error status"
  [ "${MERV_NVRAM_INVENTORY_REASON:-}" = "$_eif_reason" ] ||
    fail "$_eif_mode inventory reason=${MERV_NVRAM_INVENTORY_REASON:-unset}, expected $_eif_reason"
  [ -z "${MERV_NVRAM_INVENTORY_FILE:-}" ] || fail "$_eif_mode inventory retained a data path"
  case_pass "$_case_failures" "$_eif_mode selected target failed closed"
}

expect_inventory_failure malformed-key inventory-malformed
expect_inventory_failure unsafe-ssid inventory-malformed
expect_inventory_failure unsafe-ifname inventory-malformed
expect_inventory_failure duplicate inventory-malformed
expect_inventory_failure invalid-bss-2 inventory-malformed
expect_inventory_failure invalid-bss-false inventory-malformed
expect_inventory_failure invalid-bss-cmd inventory-malformed
expect_inventory_failure dup-bss inventory-malformed
expect_inventory_failure malformed-bss-key inventory-malformed

# I01-I10: canonical BSS normalization, near-match exclusion, cached vs fresh
# validator parity, and expanded 384-record capacity.
merv_nvram_inventory_invalidate || fail 'quoted-bss invalidation failed'
MANAGER_NVRAM_MODE=quoted-bss
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
if ! merv_nvram_inventory_read; then
  fail "quoted-bss inventory unexpectedly failed (reason=${MERV_NVRAM_INVENTORY_REASON:-unset})"
fi
[ "$(merv_nvram_inventory_value wl0.1_bss_enabled 2>/dev/null)" = 0 ] || fail 'quoted 0 was not normalized canonically'
[ "$(merv_nvram_inventory_value wl0.2_bss_enabled 2>/dev/null)" = 1 ] || fail 'quoted 1 was not normalized canonically'
[ -z "$(merv_nvram_inventory_value wl0.3_bss_enabled 2>/dev/null)" ] || fail 'empty bss_enabled was not preserved empty'
[ "$(wc -l < "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null || printf 0)" = 9 ] || fail 'near-match or base-radio bss_enabled was selected'
merv_nvram_slot_bss_disabled wl0.1 "$MERV_NVRAM_INVENTORY_FILE" || fail 'slot bss disabled failed on canonical 0'
if merv_nvram_slot_bss_disabled wl0.2 "$MERV_NVRAM_INVENTORY_FILE"; then
  fail 'slot bss disabled treated canonical 1 as disabled'
else
  [ "$?" -eq 1 ] || fail 'slot bss disabled returned wrong rc for canonical 1'
fi
if merv_nvram_slot_bss_disabled wl0.3 "$MERV_NVRAM_INVENTORY_FILE"; then
  fail 'slot bss disabled treated empty flag as disabled'
else
  [ "$?" -eq 1 ] || fail 'slot bss disabled returned wrong rc for empty flag'
fi
if merv_nvram_slot_bss_disabled wl0.9 "$MERV_NVRAM_INVENTORY_FILE"; then
  fail 'slot bss disabled treated missing flag as disabled'
else
  [ "$?" -eq 1 ] || fail 'slot bss disabled returned wrong rc for missing flag'
fi
if merv_nvram_slot_bss_disabled wl0 "$MERV_NVRAM_INVENTORY_FILE"; then
  fail 'slot bss disabled treated base radio as disabled'
else
  [ "$?" -eq 1 ] || fail 'slot bss disabled returned wrong rc for base radio'
fi
# Cached validator rejects non-canonical quoted/invalid BSS values if tampered
printf 'wl0.1_bss_enabled="0"\n' > "$TEST_ROOT/uncanonical.data"
if merv_nvram_inventory_validate_records "$TEST_ROOT/uncanonical.data" 2>/dev/null; then
  fail 'cached validator accepted uncanonical quoted bss_enabled'
fi
if grep -v '^[[:space:]]*#' "$SNAPSHOT" | grep -Fq 'nvram get'; then
  fail 'mac_shield_snapshot.sh introduced direct nvram get calls'
fi
case_pass "$_case_failures" 'BSS key contract, canonical normalization, near-match exclusion, and cached validator parity'

merv_nvram_inventory_invalidate || fail 'scale-200 invalidation failed'
MANAGER_NVRAM_MODE=scale-200
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
if ! merv_nvram_inventory_read; then
  fail "scale-200 inventory failed under 384 limit (reason=${MERV_NVRAM_INVENTORY_REASON:-unset})"
fi
[ "$(wc -l < "${MERV_NVRAM_INVENTORY_FILE:-}" 2>/dev/null || printf 0)" = 200 ] || fail 'scale-200 record count mismatch'
case_pass "$_case_failures" 'valid inventory exceeding 128 selected records succeeded under 384 limit'

expect_inventory_failure scale-385 inventory-malformed

# The record bound applies to the complete raw key/value inventory, not only
# selected targets.  The normal fixture has unrelated legal keys and must fail
# when the raw record budget is lower than that complete input.
merv_nvram_inventory_invalidate || fail 'record-bound inventory invalidation failed'
MANAGER_NVRAM_MODE=normal
MERV_NVRAM_INVENTORY_MAX_RAW_RECORDS=2
export MANAGER_NVRAM_MODE MERV_NVRAM_INVENTORY_MAX_RAW_RECORDS
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'raw record bound unexpectedly accepted an oversized inventory'
else
  _record_bound_rc=$?
fi
[ "${_record_bound_rc:-0}" -eq 2 ] || fail "raw record bound returned rc=${_record_bound_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_STATUS:-}" = error ] || fail 'raw record bound did not publish error status'
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-malformed ] || fail 'raw record bound used the wrong failure class'
case_pass "$_case_failures" 'raw record bound covered unrelated input records'
MERV_NVRAM_INVENTORY_MAX_RAW_RECORDS=32768

# The complete-output line budget is independent from the key=value record
# budget and rejects excessive framing/output even when individual lines are
# otherwise valid.
merv_nvram_inventory_invalidate || fail 'raw-line-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_RAW_LINES=100
export MERV_NVRAM_INVENTORY_MAX_RAW_LINES
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'raw line bound unexpectedly accepted an oversized inventory'
else
  _raw_line_bound_rc=$?
fi
[ "${_raw_line_bound_rc:-0}" -eq 2 ] || fail "raw line bound returned rc=${_raw_line_bound_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-malformed ] || fail 'raw line bound used the wrong failure class'
case_pass "$_case_failures" 'raw line bound covered the complete output'
MERV_NVRAM_INVENTORY_MAX_RAW_LINES=32768
export MERV_NVRAM_INVENTORY_MAX_RAW_LINES

# Byte bounds apply before filtering, so ignored legal keys still consume the
# raw input budget.
merv_nvram_inventory_invalidate || fail 'byte-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_RAW_BYTES=32
export MERV_NVRAM_INVENTORY_MAX_RAW_BYTES
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'raw byte bound unexpectedly accepted an oversized inventory'
else
  _byte_bound_rc=$?
fi
[ "${_byte_bound_rc:-0}" -eq 2 ] || fail "raw byte bound returned rc=${_byte_bound_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-too-large ] || fail 'raw byte bound used the wrong failure class'
case_pass "$_case_failures" 'raw byte bound covered unrelated input records'
MERV_NVRAM_INVENTORY_MAX_RAW_BYTES=1048576
export MERV_NVRAM_INVENTORY_MAX_RAW_BYTES

# Selected-target bounds remain independent from the generous complete-input
# budget.  The normal fixture is globally small enough but has two targets;
# one selected record must therefore fail closed.
merv_nvram_inventory_invalidate || fail 'selected-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS=1
export MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'selected record bound unexpectedly accepted multiple targets'
else
  _selected_bound_rc=$?
fi
[ "${_selected_bound_rc:-0}" -eq 2 ] || fail "selected record bound returned rc=${_selected_bound_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-malformed ] || fail 'selected record bound used the wrong failure class'
case_pass "$_case_failures" 'selected target bound stayed separate from raw input bounds'
MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS=384
export MERV_NVRAM_INVENTORY_MAX_SELECTED_RECORDS

# Selected line/value/aggregate byte limits remain strict even though the raw
# limits carry a much larger live-derived safety margin.
merv_nvram_inventory_invalidate || fail 'selected-value-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES=4
export MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'selected value bound unexpectedly accepted the normal targets'
else
  _selected_value_rc=$?
fi
[ "${_selected_value_rc:-0}" -eq 2 ] || fail "selected value bound returned rc=${_selected_value_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-malformed ] || fail 'selected value bound used the wrong failure class'
case_pass "$_case_failures" 'selected target value bound failed closed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES=128
export MERV_NVRAM_INVENTORY_MAX_SELECTED_VALUE_BYTES

merv_nvram_inventory_invalidate || fail 'selected-line-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES=10
export MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'selected line bound unexpectedly accepted the normal targets'
else
  _selected_line_rc=$?
fi
[ "${_selected_line_rc:-0}" -eq 2 ] || fail "selected line bound returned rc=${_selected_line_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-malformed ] || fail 'selected line bound used the wrong failure class'
case_pass "$_case_failures" 'selected target line bound failed closed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES=256
export MERV_NVRAM_INVENTORY_MAX_SELECTED_LINE_BYTES

merv_nvram_inventory_invalidate || fail 'selected-byte-bound inventory invalidation failed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES=16
export MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES
_case_failures=$FAILURES
if merv_nvram_inventory_read; then
  fail 'selected byte bound unexpectedly accepted the normal targets'
else
  _selected_bytes_rc=$?
fi
[ "${_selected_bytes_rc:-0}" -eq 2 ] || fail "selected byte bound returned rc=${_selected_bytes_rc:-unset}, expected 2"
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = inventory-selected-too-large ] || fail 'selected byte bound used the wrong failure class'
case_pass "$_case_failures" 'selected aggregate byte bound failed closed'
MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES=32768
export MERV_NVRAM_INVENTORY_MAX_SELECTED_BYTES

# Restore the normal fixture before the timeout and manager-preflight cases.
MANAGER_NVRAM_MODE=normal
export MANAGER_NVRAM_MODE

# Invalidate the successful cache, then make the actual `nvram show` hang.  A
# fresh process-scoped error must be published and subsequent reads must not
# retry the unbounded operation.
merv_nvram_inventory_invalidate || fail 'inventory invalidation failed'
: > "$TRACE"
MANAGER_NVRAM_MODE=stall
export MANAGER_NVRAM_MODE
_case_failures=$FAILURES
START_EPOCH=$(date +%s)
if merv_nvram_inventory_read; then
  fail 'stalled nvram show unexpectedly returned a valid inventory'
else
  _inventory_rc=$?
fi
END_EPOCH=$(date +%s)
ELAPSED=$((END_EPOCH - START_EPOCH))
[ "$_inventory_rc" -eq 2 ] || fail "stalled inventory returned rc=$_inventory_rc, expected 2"
[ "${MERV_NVRAM_INVENTORY_STATUS:-}" = error ] || fail 'stalled inventory did not publish error status'
[ "${MERV_NVRAM_INVENTORY_REASON:-}" = timeout ] || fail "stalled inventory reason=${MERV_NVRAM_INVENTORY_REASON:-unset}, expected timeout"
[ "$ELAPSED" -ge 1 ] && [ "$ELAPSED" -le 5 ] || fail "stalled nvram show exceeded bound (${ELAPSED}s)"
merv_nvram_inventory_read && fail 'memoized inventory error unexpectedly became success'
_show_count_after_timeout=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
[ "$_show_count_after_timeout" = 1 ] || fail "memoized inventory error retried nvram show (count=$_show_count_after_timeout)"
case_pass "$_case_failures" "stalled nvram show returned classified timeout rc=2 in ${ELAPSED}s and was memoized"

# Load the real manager main preflight and cleanup.  DRY_RUN skips lock/device
# setup but does not skip the NVRAM preflight.  Every mutation seam is marked;
# none may run before the failed inventory gate, and the completion phrase must
# not be emitted.  Cleanup is invoked with the real extracted function after
# the failed main return, preserving the EXIT-status handoff semantics.
MERV_MANAGER_MODE=normal
DRY_RUN=yes
LOCKDIR="$TEST_ROOT/locks"
SETTINGS_FILE="$TEST_ROOT/settings.json"
MANAGER_DHCP_TOKEN=manager-nvram-token
MANAGER_RUNTIME_OWNED=1
CHANGE_LOG="$TEST_ROOT/change.log"
MERV_ACTION_PROGRESS_ENABLED=1
MERV_ACTION_PROGRESS_FINAL=0
mkdir -p "$LOCKDIR" || exit 1
: > "$CHANGE_LOG"
export MERV_MANAGER_MODE DRY_RUN LOCKDIR SETTINGS_FILE MANAGER_DHCP_TOKEN
export MANAGER_RUNTIME_OWNED CHANGE_LOG MERV_ACTION_PROGRESS_ENABLED MERV_ACTION_PROGRESS_FINAL
_case_failures=$FAILURES

info() { printf 'INFO:%s\n' "$*" >> "$TRACE"; }
warn() { printf 'WARN:%s\n' "$*" >> "$TRACE"; }
error() { printf 'ERROR:%s\n' "$*" >> "$TRACE"; }
merv_main_apply_memory_snapshot() { :; }
acquire_script_lock() { : > "$TEST_ROOT/acquire-lock-called"; return 0; }
merv_action_progress_update() { :; }
merv_observation_wait_idle() { :; }
merv_native_auth_snapshot() { :; }
validate_configuration() { :; }
# This inventory-focused main() harness does not exercise boot RC admission.
# Keep the new boot-only gate outside its NVRAM preflight assertions.
boot_wait_for_rc_quiet() { return 0; }

# Mutation markers must remain absent when the preflight inventory fails.
cleanup_existing_config() { : > "$TEST_ROOT/topology-mutation"; return 0; }
merv_manager_arm_l2_before_mutation() { : > "$TEST_ROOT/l2-arm"; return 0; }
bind_configured_ssids() { : > "$TEST_ROOT/ssid-bind"; return 0; }
attach_to_bridge() { : > "$TEST_ROOT/attach"; return 0; }
show_configuration_summary() { info -c cli,vlan '=== CONFIGURATION APPLIED ==='; }

merv_dhcp_hold_abandon() { printf 'dhcp-abandon:%s:%s\n' "$1" "$2" >> "$TRACE"; return 0; }
merv_action_runtime_finish() { printf 'runtime-finish\n' >> "$TRACE"; return 0; }
release_script_lock() { printf 'manager-lock-release\n' >> "$TRACE"; return 0; }
merv_action_progress_complete() { printf 'progress-complete\n' >> "$TRACE"; }
merv_action_progress_fail() { printf 'progress-fail:%s\n' "$*" >> "$TRACE"; }

. "$EXTRACTED/main.sh" || fail 'manager main load'
. "$EXTRACTED/cleanup.sh" || fail 'manager cleanup load'

run_cleanup_with_status() {
  _run_status="$1"
  if [ "$_run_status" -eq 0 ]; then
    :
  else
    false
  fi
  cleanup_on_exit
}
run_manager_attempt() {
  main
  _main_rc=$?
  printf 'main-rc:%s\n' "$_main_rc" >> "$TRACE"
  run_cleanup_with_status "$_main_rc"
}

if run_manager_attempt; then
  _attempt_rc=0
else
  _attempt_rc=$?
fi
[ "$_attempt_rc" -eq 1 ] || fail "manager failure/cleanup status changed (rc=$_attempt_rc)"
grep -Fq 'main-rc:1' "$TRACE" || fail 'manager main did not propagate inventory failure rc=1'
grep -Fq 'NVRAM inventory preflight failed; aborting before topology mutation' "$TRACE" || fail 'manager did not log preflight inventory failure'
[ ! -e "$TEST_ROOT/topology-mutation" ] || fail 'topology mutation started after inventory failure'
[ ! -e "$TEST_ROOT/l2-arm" ] || fail 'L2 arming started after inventory failure'
[ ! -e "$TEST_ROOT/ssid-bind" ] || fail 'SSID binding started after inventory failure'
[ ! -e "$TEST_ROOT/attach" ] || fail 'bridge attachment started after inventory failure'
if grep -Fq 'CONFIGURATION APPLIED' "$TRACE"; then
  fail 'manager emitted CONFIGURATION APPLIED after inventory failure'
fi
grep -Fq 'dhcp-abandon:manager-nvram-token:' "$TRACE" || fail 'cleanup did not abandon manager DHCP ownership'
grep -Fq 'runtime-finish' "$TRACE" || fail 'cleanup did not release manager runtime ownership'
grep -Fq 'manager-lock-release' "$TRACE" || fail 'cleanup did not release manager lock ownership'
[ ! -e "$CHANGE_LOG" ] || fail 'cleanup left manager change log behind'
grep -Fq 'progress-fail:' "$TRACE" || fail 'cleanup did not publish failed terminal progress'
case_pass "$_case_failures" "manager propagated timeout before topology/configuration and cleanup released owned resources (elapsed=${ELAPSED}s)"

# Identity lookup failure must fail closed even when callers still hold a
# previously successful inventory pointer.  No new nvram show may be started.
MOCK_IDENTITY_FAIL=0
merv_identity_current_start() {
  [ "${MOCK_IDENTITY_FAIL:-0}" -eq 0 ] || return 1
  _identity_stat=$(cat "/proc/$$/stat" 2>/dev/null) || return 1
  case "$_identity_stat" in *") "*) _identity_stat=${_identity_stat##*) } ;; *) return 1 ;; esac
  printf '%s\n' "$_identity_stat" | awk '{print $20}'
}
IDENTITY_ROOT="$TEST_ROOT/identity-root"
mkdir -p "$IDENTITY_ROOT" || exit 1
MERV_NVRAM_INVENTORY_ROOT="$IDENTITY_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=identity
MANAGER_NVRAM_MODE=normal
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MANAGER_NVRAM_MODE
MERV_NVRAM_INVENTORY_FILE="$TEST_ROOT/stale.data"
MERV_NVRAM_INVENTORY_STATUS=valid
MERV_NVRAM_INVENTORY_REASON=ok
MERV_NVRAM_INVENTORY_RC=0
MOCK_IDENTITY_FAIL=1
_case_failures=$FAILURES
_identity_before=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
if merv_nvram_inventory_read; then
  fail 'identity lookup failure unexpectedly returned valid inventory'
else
  _identity_rc=$?
fi
_identity_after=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
[ "$_identity_rc" -eq 2 ] || fail "identity lookup failure returned rc=$_identity_rc, expected 2"
[ "$_identity_after" = "$_identity_before" ] || fail 'identity lookup failure started nvram show'
[ "${MERV_NVRAM_INVENTORY_STATUS:-}" != valid ] || fail 'identity lookup failure retained valid inventory status'
[ -z "${MERV_NVRAM_INVENTORY_FILE:-}" ] || fail 'identity lookup failure retained stale inventory file'
case_pass "$_case_failures" 'identity lookup failure failed closed without reusing stale inventory'
MOCK_IDENTITY_FAIL=0

# A same-PID cache with a stale /proc start identity must be discarded and
# rebuilt; the stale derived data must never be accepted as current state.
STALE_ROOT="$TEST_ROOT/stale-cache"
mkdir -p "$STALE_ROOT" || exit 1
MERV_NVRAM_INVENTORY_ROOT="$STALE_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=stale
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE
merv_nvram_inventory_invalidate || fail 'stale-cache setup invalidation failed'
_stale_path=$(merv_nvram_inventory_path) || fail 'stale-cache path lookup failed'
_current_start=$(merv_nvram_inventory_process_start "$STALE_ROOT") || fail 'current identity lookup failed'
_stale_start=1
[ "$_current_start" = 1 ] && _stale_start=2
printf 'valid|%s|%s|0|ok\n' "$$" "$_stale_start" > "${_stale_path}.state"
printf 'wl0.1_ssid=Stale\nwl0.1_ifname=stale0.1\n' > "${_stale_path}.data"
_case_failures=$FAILURES
_stale_before=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
if ! merv_nvram_inventory_read; then
  fail 'same-PID stale cache was not rebuilt'
fi
_stale_after=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
[ "$(merv_nvram_inventory_value wl0.1_ssid 2>/dev/null)" = Guest ] || fail 'same-PID stale cache data was accepted'
[ "$_stale_after" -eq $((_stale_before + 1)) ] || fail 'same-PID stale cache did not trigger one rebuild'
case_pass "$_case_failures" 'same-PID stale cache identity was rejected and rebuilt'

# Malformed derived iface/VID rows are rejected before they can be rehydrated
# into the in-memory cache.
DERIVED_ROOT="$TEST_ROOT/derived-cache"
mkdir -p "$DERIVED_ROOT" || exit 1
MERV_NVRAM_INVENTORY_ROOT="$DERIVED_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=derived
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE
merv_nvram_inventory_invalidate || fail 'derived-cache setup invalidation failed'
_derived_path=$(merv_iface_vid_cache_path) || fail 'derived cache path lookup failed'
_derived_start=$(merv_nvram_inventory_process_start "$DERIVED_ROOT") || fail 'derived cache identity lookup failed'
printf 'valid|%s|%s|0|ok\n' "$$" "$_derived_start" > "${_derived_path}.state"
printf 'wl0.1 10 extra\n' > "${_derived_path}.data"
_MERV_IFACE_VID_CACHE_ON=1
_MERV_IFACE_VID_CACHE_STATUS=unset
_MERV_IFACE_VID_CACHE=''
_case_failures=$FAILURES
if merv_iface_vid_list >/dev/null 2>&1; then
  fail 'malformed derived cache row unexpectedly returned success'
else
  _derived_rc=$?
fi
[ "$_derived_rc" -eq 1 ] || fail "malformed derived cache row returned rc=$_derived_rc, expected 1"
[ "${_MERV_IFACE_VID_CACHE_STATUS:-}" = error ] || fail 'malformed derived cache row did not poison cache status'
[ -z "${_MERV_IFACE_VID_CACHE:-}" ] || fail 'malformed derived cache row leaked into memory'
case_pass "$_case_failures" 'malformed derived cache rows failed closed before rehydration'

# Cache invalidation must propagate an underlying inventory invalidation error
# instead of presenting a successful post-restart state to the manager.
INVALIDATE_ROOT="$TEST_ROOT/invalidate-cache"
mkdir -p "$INVALIDATE_ROOT" || exit 1
MERV_NVRAM_INVENTORY_ROOT="$INVALIDATE_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=invalidate
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE
_MERV_IFACE_VID_CACHE_ON=1
_MERV_IFACE_VID_CACHE_STATUS=valid
_MERV_IFACE_VID_CACHE='wl0.1 10'
_case_failures=$FAILURES
merv_nvram_inventory_invalidate() { return 1; }
if merv_iface_vid_cache_invalidate; then
  fail 'iface-to-VID invalidation swallowed underlying failure'
else
  _invalidate_rc=$?
fi
[ "$_invalidate_rc" -ne 0 ] || fail 'iface-to-VID invalidation returned zero after failure'
[ "${_MERV_IFACE_VID_CACHE_STATUS:-}" = error ] || fail 'failed invalidation did not leave cache in error state'
. "$EXTRACTED/inventory-invalidate.sh" || fail 'inventory invalidation restore failed'
case_pass "$_case_failures" 'iface-to-VID invalidation propagated underlying failure and stayed fail-closed'

# Both a symlinked cache root and a symlinked ancestor are untrusted paths.
# They must fail before mkdir or nvram show and must not reuse prior status.
SYMLINK_TARGET="$TEST_ROOT/symlink-target"
SYMLINK_ROOT="$TEST_ROOT/symlink-root"
mkdir -p "$SYMLINK_TARGET" || exit 1
ANCESTOR_TARGET="$TEST_ROOT/ancestor-target"
ANCESTOR_LINK="$TEST_ROOT/ancestor-link"
mkdir -p "$ANCESTOR_TARGET" || exit 1
SYMLINK_TESTS_BLOCKED=0
SYMLINK_BLOCKED_COUNT=0
if ln -s "$SYMLINK_TARGET" "$SYMLINK_ROOT" 2>/dev/null && [ -L "$SYMLINK_ROOT" ]; then
  MERV_NVRAM_INVENTORY_ROOT="$SYMLINK_ROOT"
  MERV_NVRAM_INVENTORY_SCOPE=symlink-root
  MERV_NVRAM_INVENTORY_STATUS=stale
  MERV_NVRAM_INVENTORY_FILE="$TEST_ROOT/stale-symlink.data"
  export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE
  _case_failures=$FAILURES
  _symlink_before=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
  _symlink_root_rc=0
  if merv_nvram_inventory_read; then
    _symlink_root_rc=0
    fail 'symlinked cache root unexpectedly returned success'
  else
    _symlink_root_rc=$?
  fi
  _symlink_after=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
  [ "$_symlink_root_rc" -eq 2 ] || fail "symlinked cache root returned rc=$_symlink_root_rc, expected 2"
  [ "$_symlink_after" = "$_symlink_before" ] || fail 'symlinked cache root invoked nvram show'
  [ "${MERV_NVRAM_INVENTORY_STATUS:-}" != valid ] || fail 'symlinked cache root retained valid status'
  case_pass "$_case_failures" 'symlinked cache root failed closed before inventory read'

  if ln -s "$ANCESTOR_TARGET" "$ANCESTOR_LINK" 2>/dev/null && [ -L "$ANCESTOR_LINK" ]; then
    MERV_NVRAM_INVENTORY_ROOT="$ANCESTOR_LINK/cache"
    MERV_NVRAM_INVENTORY_SCOPE=symlink-ancestor
    MERV_NVRAM_INVENTORY_STATUS=stale
    MERV_NVRAM_INVENTORY_FILE="$TEST_ROOT/stale-ancestor.data"
    export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE
    _case_failures=$FAILURES
    _ancestor_before=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
    _ancestor_rc=0
    if merv_nvram_inventory_read; then
      _ancestor_rc=0
      fail 'symlinked cache ancestor unexpectedly returned success'
    else
      _ancestor_rc=$?
    fi
    _ancestor_after=$(grep -c '^show-start$' "$TRACE" 2>/dev/null || printf 0)
    [ "$_ancestor_rc" -eq 2 ] || fail "symlinked cache ancestor returned rc=$_ancestor_rc, expected 2"
    [ "$_ancestor_after" = "$_ancestor_before" ] || fail 'symlinked cache ancestor invoked nvram show'
    [ "${MERV_NVRAM_INVENTORY_STATUS:-}" != valid ] || fail 'symlinked cache ancestor retained valid status'
    case_pass "$_case_failures" 'symlinked cache ancestor failed closed before inventory read'
  else
    SYMLINK_TESTS_BLOCKED=1
    SYMLINK_BLOCKED_COUNT=$((SYMLINK_BLOCKED_COUNT + 1))
    printf 'BLOCKED: harness cannot create a symlinked cache ancestor\n' >&2
  fi
else
  SYMLINK_TESTS_BLOCKED=1
  SYMLINK_BLOCKED_COUNT=$((SYMLINK_BLOCKED_COUNT + 2))
  printf 'BLOCKED: harness cannot create a symlinked cache root\n' >&2
fi

# Exercise the real main restart branch: a failed derived-cache invalidation
# must abort before post-restart eviction, quiet-wait, or shield re-arm work.
MERV_NVRAM_INVENTORY_ROOT="$INVENTORY_ROOT"
MERV_NVRAM_INVENTORY_SCOPE=manager
MANAGER_NVRAM_MODE=normal
export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MANAGER_NVRAM_MODE
. "$EXTRACTED/inventory-invalidate.sh" || fail 'inventory invalidation restore before restart case failed'
merv_nvram_inventory_invalidate || fail 'restart-case inventory setup invalidation failed'
merv_nvram_inventory_read || fail 'restart-case normal inventory setup failed'
MERV_MANAGER_MODE=normal
DRY_RUN=no
MERV_IS_NODE=0
NODE_ID=''
MODEL=fixture
PRODUCTID=fixture
WAN_IF=eth0
TOPOLOGY=fixture
PERSISTENT=no
MAX_SSIDS=0
ETH_PORTS=''
MERV_ACTION_PROGRESS_FINAL=0
MANAGER_DHCP_TOKEN=''
MERV_DHCP_HOLD_TOKEN=''
MANAGER_PARENT_RUN_ID=''
MANAGER_HANDOFF_ID=''
export MERV_MANAGER_MODE DRY_RUN MERV_IS_NODE NODE_ID MODEL PRODUCTID WAN_IF TOPOLOGY
export PERSISTENT MAX_SSIDS ETH_PORTS MERV_ACTION_PROGRESS_FINAL MANAGER_DHCP_TOKEN
export MERV_DHCP_HOLD_TOKEN
_case_failures=$FAILURES
boot_wait_for_configured_ssids() { return 0; }
merv_dhcp_hold_reconcile() { return 0; }
merv_dhcp_hold_acquire() { MERV_DHCP_HOLD_TOKEN=restart-case-token; return 0; }
merv_dhcp_hold_mark_mutating() { return 0; }
run_wan_native() { return 0; }
merv_iface_vid_cache_enable() { return 0; }
merv_iface_vid_cache_invalidate() { : > "$TEST_ROOT/restart-cache-invalidate"; return 1; }
restart_services() { : > "$TEST_ROOT/restart-services"; return 0; }
cleanup_existing_config() { : > "$TEST_ROOT/restart-cleanup"; return 0; }
bind_configured_ssids() { : > "$TEST_ROOT/restart-bind"; return 0; }
merv_soft_evict_wl_from_br0() { : > "$TEST_ROOT/post-restart-evict"; return 0; }
wait_for_rc_quiet() { : > "$TEST_ROOT/post-restart-quiet"; return 0; }
ebtables() { : > "$TEST_ROOT/post-restart-ebtables"; return 0; }
: > "$TRACE"
if main; then
  _restart_rc=0
else
  _restart_rc=$?
fi
[ "$_restart_rc" -eq 1 ] || fail "post-restart invalidation failure returned rc=$_restart_rc, expected 1"
[ -e "$TEST_ROOT/restart-cache-invalidate" ] || fail 'post-restart invalidation helper was not called'
[ -e "$TEST_ROOT/restart-services" ] || fail 'restart phase did not run before invalidation gate'
[ ! -e "$TEST_ROOT/post-restart-evict" ] || fail 'post-restart eviction ran after invalidation failure'
[ ! -e "$TEST_ROOT/post-restart-quiet" ] || fail 'post-restart quiet wait ran after invalidation failure'
[ ! -e "$TEST_ROOT/post-restart-ebtables" ] || fail 'post-restart shield re-arm ran after invalidation failure'
grep -Fq 'Post-restart iface-to-VID cache invalidation failed; aborting before post-restart guard work' "$TRACE" || fail 'post-restart invalidation failure was not logged'
case_pass "$_case_failures" 'post-restart invalidation failure aborted before guard work'

# Direct manager resolver/phase coverage.  The inventory reader is stubbed with
# a file-backed counter so the assertions survive command-substitution child
# shells.  This covers the manager-only reuse seam without changing the
# standalone inventory contract exercised above.
_case_failures=$FAILURES
if (
  set -u
  _ssid_root="$TEST_ROOT/ssid-manager"
  _ssid_inventory="$_ssid_root/published.data"
  _ssid_alternate="$_ssid_root/alternate.data"
  _ssid_symlink="$_ssid_root/published-link.data"
  _ssid_remap_pre="$_ssid_root/remap-pre.data"
  _ssid_remap_post="$_ssid_root/remap-post.data"
  _ssid_trace="$_ssid_root/trace"
  mkdir -p "$_ssid_root" || exit 1
  cat > "$_ssid_inventory" <<'EOF_SSID'
wl0.1_ssid=Guest
wl0.1_ifname=wl0.1
wl1.1_ssid=Guest
wl1.1_ifname=wl1.1
wl0.2_ssid=not-target
wl0.2_ifname=wl0.2
wl0.3_ssid=MiXeD
wl0.3_ifname=wl0.3
wl0.6_ssid=MiXeD
wl0.6_ifname=wl0.6
wl2.3_ssid=CaseOnly
wl2.3_ifname=wl2.3
wl0.4_ssid=Internal
wl0.4_ifname=wl0.5
wl0.5_ssid=
EOF_SSID
  printf '%s\n' 'wl9.9_ssid=Alternate' 'wl9.9_ifname=wl9.9' > "$_ssid_alternate" || exit 1
  printf '%s\n' 'wl0.1_ssid=SSID A' 'wl0.1_ifname=wl0.1' > "$_ssid_remap_pre" || exit 1
  printf '%s\n' 'wl1.2_ssid=SSID A' 'wl1.2_ifname=wl1.2' > "$_ssid_remap_post" || exit 1
  : > "$_ssid_trace" || exit 1

  for _manager_piece in \
    normalize_basic normalize_iface normalize_ssid to_lower \
    merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
    ssid_configured_for_iface is_internal_vap find_if_by_ssid find_if_by_ssid_any \
    ssid_in_nvram boot_monotonic_now boot_wait_for_configured_ssids nvram_base_for_ifname \
    set_ap_isolation attach_to_bridge bind_configured_ssids; do
    . "$EXTRACTED/$_manager_piece.sh" || exit 1
  done

  _phase_fail() { printf 'FAIL: SSID phase: %s\n' "$1" >&2; exit 1; }
  _phase_expect() { "$@" || _phase_fail "$*"; }
  _trace_count() {
    if grep -q "^$1$" "$_ssid_trace" 2>/dev/null; then
      grep -c "^$1$" "$_ssid_trace"
    else
      printf '0\n'
    fi
  }
  _trace_prefix_count() {
    if grep -q "^$1" "$_ssid_trace" 2>/dev/null; then
      grep -c "^$1" "$_ssid_trace"
    else
      printf '0\n'
    fi
  }

  info() { :; }
  warn() { :; }
  error() { :; }
  track_change() { :; }

  # Keep the test oracle independent of the production inventory reader while
  # retaining its key/value lookup shape.
  merv_nvram_inventory_read() {
    local _ssid_published="$_ssid_inventory"
    printf '%s\n' read >> "$_ssid_trace"
    if [ "${SSID_READ_FAIL:-0}" = 1 ]; then
      MERV_NVRAM_INVENTORY_FILE=''
      MERV_NVRAM_INVENTORY_STATUS=error
      MERV_NVRAM_INVENTORY_REASON=test-failure
      MERV_NVRAM_INVENTORY_RC=2
      return 2
    fi
    if [ "${SSID_REMAP_MODE:-}" = post ]; then
      _ssid_published="$_ssid_remap_post"
    elif [ "${SSID_REMAP_MODE:-}" = pre ]; then
      _ssid_published="$_ssid_remap_pre"
    fi
    MERV_NVRAM_INVENTORY_FILE="$_ssid_published"
    MERV_NVRAM_INVENTORY_STATUS=valid
    MERV_NVRAM_INVENTORY_REASON=ok
    MERV_NVRAM_INVENTORY_RC=0
    return 0
  }
  merv_nvram_inventory_value() {
    case "$1" in
      *_ifname) printf '%s\n' "lookup-ifname:$1" >> "$_ssid_trace" ;;
    esac
    awk -F= -v wanted="$1" \
      '$1 == wanted { print substr($0, index($0, "=") + 1); found=1; exit } END { exit(found ? 0 : 1) }' \
      "$MERV_NVRAM_INVENTORY_FILE"
  }
  # This counter-bearing classifier is intentionally deterministic: wl0.5 is
  # the internal VAP fixture, every other test interface is user-managed.
  is_internal_vap() {
    case " $BOUND_IFACES " in
      *" $1 "*) printf '%s\n' "class-bound:$1" >> "$_ssid_trace" ;;
      *) printf '%s\n' "class:$1" >> "$_ssid_trace" ;;
    esac
    [ "$1" = wl0.5 ]
  }
  iface_exists() { return 0; }
  is_wl_iface() { printf '%s\n' "wl-check:$1" >> "$_ssid_trace"; return 0; }
  is_ssid_slot_allowed() { [ "$1" = 1 ]; }
  get_ssid_slot_value() { [ "$1" = 1 ] && printf '%s\n' Guest; }
  get_vlan_slot_value() { [ "$1" = 1 ] && printf '%s\n' 10; }
  validate_vlan_id() { return 0; }
  ensure_vlan_bridge() { return 0; }
  is_native_radio() { return 1; }
  wait_for_interface() { return 0; }
  note_bound_iface() {
    BOUND_IFACES="$BOUND_IFACES $1"
    printf '%s\n' "bound:$1" >> "$_ssid_trace"
  }
  wl() { printf '%s\n' "wl:$*" >> "$_ssid_trace"; return 0; }
  nvram() { printf '%s\n' "nvram:$*" >> "$_ssid_trace"; return 0; }

  # Exact matches still return every radio, while unrelated SSIDs do not
  # resolve ifnames or invoke classification.  A single case-insensitive
  # fallback and an internal VAP retain their prior semantics.
  MERV_NVRAM_INVENTORY_FILE="$_ssid_inventory"
  MERV_NVRAM_INVENTORY_STATUS=valid
  MERV_NVRAM_INVENTORY_REASON=ok
  MERV_NVRAM_INVENTORY_RC=0
  BOUND_IFACES=''
  : > "$_ssid_trace"
  _resolved="$(find_if_by_ssid_any Guest "$_ssid_inventory")" || _resolved_rc=$?
  [ "${_resolved_rc:-0}" = 0 ] || _phase_fail "exact multi-radio lookup rc=${_resolved_rc:-unset}"
  [ "$_resolved" = "$(printf 'wl0.1\nwl1.1')" ] || _phase_fail "exact multi-radio result=$_resolved"
  [ "$(_trace_count read)" = 0 ] || _phase_fail 'current published inventory was reread for resolver reuse'
  [ "$(_trace_count lookup-ifname:wl0.1_ifname)" = 1 ] || _phase_fail 'first exact candidate ifname lookup count changed'
  [ "$(_trace_count lookup-ifname:wl1.1_ifname)" = 1 ] || _phase_fail 'second exact candidate ifname lookup count changed'
  [ "$(_trace_prefix_count lookup-ifname:)" = 2 ] || _phase_fail 'unrelated candidate reached ifname resolution'
  [ "$(_trace_prefix_count class:)" = 2 ] || _phase_fail 'unrelated candidate reached classification'

  : > "$_ssid_trace"
  _ambiguous_rc=0
  _resolved="$(find_if_by_ssid_any mixed "$_ssid_inventory")" || _ambiguous_rc=$?
  [ "$_ambiguous_rc" = 1 ] || _phase_fail "ambiguous case-insensitive fallback rc=$_ambiguous_rc"
  [ -z "$_resolved" ] || _phase_fail 'ambiguous case-insensitive fallback returned an interface'
  [ "$(_trace_prefix_count lookup-ifname:)" = 2 ] || _phase_fail 'ambiguous fallback did not inspect both matching interfaces'
  [ "$(_trace_prefix_count class:)" = 2 ] || _phase_fail 'ambiguous fallback classification count changed'

  : > "$_ssid_trace"
  _resolved="$(find_if_by_ssid_any caseonly "$_ssid_inventory")" || _resolved_rc=$?
  [ "${_resolved_rc:-0}" = 0 ] || _phase_fail "case-insensitive fallback rc=${_resolved_rc:-unset}"
  [ "$_resolved" = wl2.3 ] || _phase_fail "case-insensitive fallback result=$_resolved"
  [ "$(_trace_prefix_count lookup-ifname:)" = 1 ] || _phase_fail 'case-insensitive fallback resolved unrelated candidates'
  [ "$(_trace_prefix_count class:)" = 1 ] || _phase_fail 'case-insensitive fallback classification count changed'

  : > "$_ssid_trace"
  _internal_rc=0
  _resolved="$(find_if_by_ssid_any Internal "$_ssid_inventory")" || _internal_rc=$?
  [ "$_internal_rc" = 1 ] || _phase_fail "internal VAP lookup rc=$_internal_rc"
  [ -z "$_resolved" ] || _phase_fail 'internal VAP leaked into resolver result'
  [ "$(_trace_prefix_count lookup-ifname:)" = 1 ] || _phase_fail 'internal VAP did not resolve its matched ifname'
  [ "$(_trace_prefix_count class:)" = 1 ] || _phase_fail 'internal VAP classification count changed'

  # An unrelated regular path and a symlinked current path must never be
  # trusted as the published inventory; both fall back to the authoritative
  # reader and therefore use the fixture published by that reader.
  : > "$_ssid_trace"
  _resolved="$(find_if_by_ssid_any Guest "$_ssid_alternate")" || _resolved_rc=$?
  [ "${_resolved_rc:-0}" = 0 ] || _phase_fail 'alternate inventory path did not fail over to reader'
  [ "$_resolved" = "$(printf 'wl0.1\nwl1.1')" ] || _phase_fail 'alternate path was trusted over published inventory'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'alternate path did not force one authoritative read'

  if ln -s "$_ssid_inventory" "$_ssid_symlink" 2>/dev/null; then
    MERV_NVRAM_INVENTORY_FILE="$_ssid_symlink"
    MERV_NVRAM_INVENTORY_STATUS=valid
    MERV_NVRAM_INVENTORY_REASON=ok
    MERV_NVRAM_INVENTORY_RC=0
    : > "$_ssid_trace"
    _resolved="$(find_if_by_ssid_any Guest "$_ssid_symlink")" || _resolved_rc=$?
    [ "${_resolved_rc:-0}" = 0 ] || _phase_fail 'symlinked published path did not fail over to reader'
    [ "$_resolved" = "$(printf 'wl0.1\nwl1.1')" ] || _phase_fail 'symlinked path was trusted over published inventory'
    [ "$(_trace_count read)" = 1 ] || _phase_fail 'symlinked path did not force one authoritative read'
  fi

  # No-argument helpers retain the standalone fail-closed read behavior.
  SSID_READ_FAIL=1
  MERV_NVRAM_INVENTORY_FILE=''
  MERV_NVRAM_INVENTORY_STATUS=''
  MERV_NVRAM_INVENTORY_REASON=''
  MERV_NVRAM_INVENTORY_RC=''
  : > "$_ssid_trace"
  _standalone_rc=0
  _resolved="$(find_if_by_ssid_any Guest)" || _standalone_rc=$?
  [ "$_standalone_rc" = 2 ] || _phase_fail "standalone resolver failure rc=$_standalone_rc"
  [ -z "$_resolved" ] || _phase_fail 'standalone resolver emitted output after inventory failure'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'standalone resolver did not perform one fail-closed read'
  SSID_READ_FAIL=0

  # A restart invalidation must retire the prior derived/inventory state so a
  # remapped SSID is rebuilt from the post-restart NVRAM view.
  MERV_NVRAM_INVENTORY_ROOT="$_ssid_root/remap-cache"
  MERV_NVRAM_INVENTORY_SCOPE=ssid-remap
  mkdir -p "$MERV_NVRAM_INVENTORY_ROOT" || _phase_fail 'remap cache root setup failed'
  SSID_REMAP_MODE=pre
  BOUND_IFACES=''
  MERV_NVRAM_INVENTORY_FILE=''
  MERV_NVRAM_INVENTORY_STATUS=''
  MERV_NVRAM_INVENTORY_REASON=''
  MERV_NVRAM_INVENTORY_RC=''
  : > "$_ssid_trace"
  merv_manager_inventory_prepare '' || _phase_fail 'pre-restart inventory build failed'
  _resolved="$(find_if_by_ssid_any 'SSID A' "$MERV_NVRAM_INVENTORY_FILE")" || _phase_fail 'pre-restart SSID resolution failed'
  [ "$_resolved" = wl0.1 ] || _phase_fail "pre-restart SSID mapping=$_resolved"
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'pre-restart inventory was not read once'
  _remap_cache_path="$(merv_iface_vid_cache_path)" || _phase_fail 'restart cache path lookup failed'
  printf '%s\n' 'wl0.1 10' > "${_remap_cache_path}.data" || _phase_fail 'restart cache data setup failed'
  printf '%s\n' "valid|$$|1|0|ok" > "${_remap_cache_path}.state" || _phase_fail 'restart cache state setup failed'

  SSID_REMAP_MODE=post
  # The earlier main() restart-failure case deliberately overrides this
  # helper. Restore the extracted production implementation before proving
  # successful invalidation/remap behavior in the direct phase harness.
  . "$EXTRACTED/iface-cache-invalidate.sh" || _phase_fail 'restart cache invalidation helper restore failed'
  merv_iface_vid_cache_invalidate || _phase_fail 'restart cache invalidation failed'
  [ ! -e "${_remap_cache_path}.data" ] && [ ! -e "${_remap_cache_path}.state" ] ||
    _phase_fail 'restart cache artifacts survived invalidation'
  merv_manager_inventory_prepare '' || _phase_fail 'post-restart inventory rebuild failed'
  _resolved="$(find_if_by_ssid_any 'SSID A' "$MERV_NVRAM_INVENTORY_FILE")" || _phase_fail 'post-restart SSID resolution failed'
  [ "$_resolved" = wl1.2 ] || _phase_fail "post-restart SSID mapping=$_resolved"
  [ "$(_trace_count read)" = 2 ] || _phase_fail 'post-restart inventory did not rebuild once'

  # Bind validates once, reuses that path for resolution/classification, and
  # skips BOUND_SET members before the classifier during the unconfigured sweep.
  # Return the fixture reader to its ordinary published view after the remap
  # proof so this phase remains independent of the restart-only mapping.
  SSID_REMAP_MODE=''
  MERV_NVRAM_INVENTORY_FILE="$_ssid_inventory"
  MERV_NVRAM_INVENTORY_STATUS=valid
  MERV_NVRAM_INVENTORY_REASON=ok
  MERV_NVRAM_INVENTORY_RC=0
  MERV_MANAGER_MODE=normal
  MAX_SSIDS=1
  SETTINGS_FILE="$_ssid_root/settings.json"
  _SSID_FILTER_TOKEN=test
  SSID_FILTER_FATAL=0
  ENABLE_NATIVE_SSID=0
  PERSISTENT=no
  DRY_RUN=yes
  DEFAULT_BRIDGE=br0
  BOUND_IFACES=''
  : > "$_ssid_trace"
  _bind_output="$_ssid_root/bind-output"
  bind_configured_ssids > "$_bind_output" || _phase_fail 'bind phase failed'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'bind phase performed more than one inventory validation'
  [ "$(_trace_count class:wl0.1)" = 1 ] || _phase_fail 'bound wl0.1 was classified again during sweep'
  [ "$(_trace_count class:wl1.1)" = 1 ] || _phase_fail 'bound wl1.1 was classified again during sweep'
  [ "$(_trace_count class-bound:wl0.1)" = 1 ] || _phase_fail 'bound wl0.1 attach did not use the prepared inventory'
  [ "$(_trace_count class-bound:wl1.1)" = 1 ] || _phase_fail 'bound wl1.1 attach did not use the prepared inventory'
  grep -Fq 'class:wl0.2' "$_ssid_trace" || _phase_fail 'unconfigured wl0.2 was not classified'
  grep -Fq 'brctl addif br0 wl0.2' "$_bind_output" || _phase_fail 'unconfigured wl0.2 was not restored'
  ! grep -Fq 'brctl addif br0 wl0.1' "$_bind_output" || _phase_fail 'bound wl0.1 was swept into br0'

  # Boot readiness validates once, then reuses the same inventory for both
  # the SSID presence partition and multi-radio interface resolution.
  MERV_MANAGER_MODE=boot
  MAX_SSIDS=1
  : > "$_ssid_trace"
  boot_wait_for_configured_ssids 2 || _phase_fail 'boot readiness phase failed'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'boot readiness performed more than one inventory validation'
  [ "$(_trace_count lookup-ifname:wl0.1_ifname)" = 1 ] || _phase_fail 'boot readiness did not reuse resolver inventory'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'boot readiness resolver reread inventory'

  # AP isolation keeps standalone mapping fail-closed while an already
  # prepared path is reused for subsequent interfaces.
  MERV_MANAGER_MODE=normal
  DRY_RUN=no
  PERSISTENT=yes
  : > "$_ssid_trace"
  set_ap_isolation wl0.1 1 || _phase_fail 'standalone APISO mapping failed'
  set_ap_isolation wl1.1 0 "$_ssid_inventory" || _phase_fail 'reused APISO mapping failed'
  [ "$(_trace_count read)" = 1 ] || _phase_fail 'APISO mappings did not validate once then reuse'
  [ "$(_trace_prefix_count wl:)" = 2 ] || _phase_fail 'APISO interface update count changed'
  exit 0
); then
  case_pass "$_case_failures" 'manager SSID resolver and phase reuse contract'
else
  fail 'manager SSID resolver and phase reuse contract'
fi

# Issue #59 end-to-end Manager resolver, binding, AP isolation, alias safety,
# final security check, and post-restart watchdog contract (M01-M16 + addendum).
_case_failures=$FAILURES
if (
  set -u
  _i59_root="$TEST_ROOT/issue59-manager"
  _i59_sys="$_i59_root/sys/class/net"
  _i59_trace="$_i59_root/trace"
  _i59_inv="$_i59_root/published.data"
  mkdir -p "$_i59_sys/br0/brif" "$_i59_sys/br50/brif" "$_i59_sys/br60/brif" \
    "$_i59_sys/wl0.1" "$_i59_sys/wl3.1" "$_i59_sys/eth1" || exit 1
  : > "$_i59_trace"

  for _m_piece in \
    normalize_basic normalize_iface normalize_ssid to_lower \
    merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
    ssid_configured_for_iface is_internal_vap find_if_by_ssid find_if_by_ssid_any \
    ssid_in_nvram boot_monotonic_now boot_wait_for_configured_ssids nvram_base_for_ifname \
    set_ap_isolation attach_to_bridge bind_configured_ssids \
    merv_manager_watch_vap_eligible merv_manager_corrective_pass merv_manager_final_security_check \
    merv_manager_verify_active_protected merv_manager_arm_l2_before_mutation; do
    . "$EXTRACTED/$_m_piece.sh" || exit 1
  done
  . "$EXTRACTED/real-builder.sh" || exit 1
  . "$EXTRACTED/iface-active-list.sh" || exit 1
  . "$EXTRACTED/iface-classified-list.sh" || exit 1

  _i59_fail() { printf 'FAIL: Issue59 phase: %s\n' "$1" >&2; exit 1; }
  info() { printf 'INFO:%s\n' "$*" >> "$_i59_trace"; }
  warn() { printf 'WARN:%s\n' "$*" >> "$_i59_trace"; }
  error() { printf 'ERROR:%s\n' "$*" >> "$_i59_trace"; }
  track_change() { :; }

  MERV_SYS_CLASS_NET_ROOT="$_i59_sys"
  MERV_NVRAM_INVENTORY_FILE="$_i59_inv"
  MERV_NVRAM_INVENTORY_STATUS=valid
  MERV_NVRAM_INVENTORY_REASON=ok
  MERV_NVRAM_INVENTORY_RC=0
  SETTINGS_FILE="$_i59_root/settings.json"
  NODE_ID=none
  MAX_SSIDS=2
  _SSID_FILTER_TOKEN=test
  SSID_FILTER_FATAL=0
  ENABLE_NATIVE_SSID=0
  PERSISTENT=no
  DRY_RUN=no
  DEFAULT_BRIDGE=br0
  BOUND_IFACES=''
  WATCH_IFACES=''
  _MERV_IFACE_VID_CACHE_ON=0
  export MERV_SYS_CLASS_NET_ROOT MERV_NVRAM_INVENTORY_FILE MERV_NVRAM_INVENTORY_STATUS
  export MERV_NVRAM_INVENTORY_REASON MERV_NVRAM_INVENTORY_RC

  merv_nvram_inventory_read() {
    printf 'read\n' >> "$_i59_trace"
    if [ "${I59_INV_FAIL:-0}" = "1" ]; then
      MERV_NVRAM_INVENTORY_FILE=''
      MERV_NVRAM_INVENTORY_STATUS=error
      MERV_NVRAM_INVENTORY_REASON=test-failure
      MERV_NVRAM_INVENTORY_RC=2
      return 2
    fi
    MERV_NVRAM_INVENTORY_FILE="$_i59_inv"
    MERV_NVRAM_INVENTORY_STATUS=valid
    MERV_NVRAM_INVENTORY_REASON=ok
    MERV_NVRAM_INVENTORY_RC=0
    return 0
  }
  merv_nvram_inventory_value() {
    awk -F= -v wanted="$1" \
      '$1 == wanted { print substr($0, index($0, "=") + 1); found=1; exit } END { exit(found ? 0 : 1) }' \
      "$MERV_NVRAM_INVENTORY_FILE"
  }
  mervqt_valid_vid() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; [ "$1" -ge 2 ] && [ "$1" -le 4094 ]; }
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
  merv_is_wl_base_radio() {
    case "${1:-}" in wl[0-9]|wl[0-9][0-9]) return 0 ;; *) return 1 ;; esac
  }
  merv_cap_ssids() { printf '%s\n' "${MAX_SSIDS:-2}"; }
  validate_vlan_id() { return 0; }
  is_ssid_slot_allowed() { [ "$1" -le "${MAX_SSIDS:-2}" ]; }
  I59_S1=Guests; I59_V1=50; I59_S2=''; I59_V2=none
  get_ssid_slot_value() { [ "$1" = 1 ] && printf '%s\n' "$I59_S1" || printf '%s\n' "$I59_S2"; }
  get_vlan_slot_value() { [ "$1" = 1 ] && printf '%s\n' "$I59_V1" || printf '%s\n' "$I59_V2"; }
  iface_exists() { [ -d "$_i59_sys/$1" ]; }
  is_wl_iface() { iface_exists "$1"; }
  is_native_radio() { merv_is_wl_base_radio "$1"; }
  wait_for_interface() { printf 'wait:%s\n' "$1" >> "$_i59_trace"; iface_exists "$1"; }
  ensure_vlan_bridge() { mkdir -p "$_i59_sys/br$1/brif"; return 0; }
  member_of_bridge() { [ -e "$_i59_sys/$1/brif/$2" ]; }
  remove_from_all_bridges() { rm -f "$_i59_sys"/br*/brif/"$1"; }
  ebt_quarantine_release() { printf 'qt-release:%s\n' "$1" >> "$_i59_trace"; }
  note_bound_iface() { BOUND_IFACES="$BOUND_IFACES $1"; }
  queue_watch() {
    case " $WATCH_IFACES " in *" $1 "*) ;; *) WATCH_IFACES="${WATCH_IFACES}${WATCH_IFACES:+ }$1" ;; esac
  }
  merv_exact_bridge_membership() {
    _meb_c=0; _meb_b=''
    for _meb_d in "$_i59_sys"/br*/brif; do
      [ -e "$_meb_d/$1" ] || continue
      _meb_c=$((_meb_c + 1)); _meb_b="${_meb_d%/brif}"; _meb_b="${_meb_b##*/}"
    done
    [ "$_meb_c" -eq 1 ] && [ "$_meb_b" = "br$2" ]
  }
  verify_interface_binding() {
    case "$2" in none|trunk) return 0 ;; esac
    merv_exact_bridge_membership "$1" "$2"
  }
  brctl() {
    case "$1" in
      addif) : > "$_i59_sys/$2/brif/$3"; return 0 ;;
      delif) rm -f "$_i59_sys/$2/brif/$3"; return 0 ;;
    esac
    return 0
  }
  wl() {
    printf 'wl:%s\n' "$*" >> "$_i59_trace"
    if [ "${I59_WL_FAIL_IF:-}" = "${2:-}" ]; then
      return 1
    fi
    return 0
  }
  merv_dhcp_hold_rules_present() { return 0; }
  merv_dhcp_hold_enforce() { return 0; }
  ebt_quarantine_ensure_expected_rules() { return 0; }
  merv_l2_guard_verify_exact() { return 0; }
  merv_managed_eth_iface_vid_list() { printf '%s\n' "${I59_ETH_PAIRS:-}"; }

  # M01-M06: Issue #59 reproducer (wl0.1=1, wl2.2=0, wl3.1=1)
  cat > "$_i59_inv" <<'EOF_I59'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=Guests
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_I59
  # Make wl2.2 exist in sysfs/br0 too to verify M06 (never swept to br0 or qt-released)
  mkdir -p "$_i59_sys/wl2.2" || exit 1
  : > "$_i59_sys/br0/brif/wl2.2"

  [ "$(find_if_by_ssid_any Guests "$_i59_inv")" = "$(printf 'wl0.1\nwl3.1')" ] || _i59_fail 'M01 all-radio resolver failed'
  [ "$(find_if_by_ssid 0 Guests "$_i59_inv")" = wl0.1 ] || _i59_fail 'M02 band 0 resolver failed'
  if find_if_by_ssid 2 Guests "$_i59_inv" >/dev/null 2>&1; then _i59_fail 'M02 band 2 included disabled wl2.2'; fi

  : > "$_i59_trace"
  BOUND_IFACES=''; WATCH_IFACES=''
  bind_configured_ssids "$_i59_inv" || _i59_fail 'M03/M05 bind failed'
  ! grep -Fq 'wait:wl2.2' "$_i59_trace" || _i59_fail 'M03 waited for disabled wl2.2'
  ! grep -Fq 'qt-release:wl2.2' "$_i59_trace" || _i59_fail 'M06 released quarantine on disabled wl2.2'
  [ -e "$_i59_sys/br50/brif/wl0.1" ] && [ -e "$_i59_sys/br50/brif/wl3.1" ] || _i59_fail 'M05 enabled VAPs not bound to br50'
  [ ! -e "$_i59_sys/br50/brif/wl2.2" ] || _i59_fail 'M05 bound disabled wl2.2'
  # Protected=3, Active=2
  [ "$(merv_iface_vid_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" = 3 ] || _i59_fail 'protected view lost disabled wl2.2'
  [ "$(merv_iface_vid_active_list | sed '/^$/d' | wc -l | tr -d '[:space:]')" = 2 ] || _i59_fail 'active view included disabled wl2.2'

  # M04: AP isolation runs only on wl0.1 and wl3.1; M11: real failure aborts
  : > "$_i59_trace"
  for _ap_ifn in $(find_if_by_ssid_any Guests "$_i59_inv"); do
    set_ap_isolation "$_ap_ifn" 0 "$_i59_inv" || _i59_fail 'M04 AP isolation failed'
  done
  grep -Fq 'wl:-i wl0.1 ap_isolate 0' "$_i59_trace" || _i59_fail 'M04 missing wl0.1 ap_isolate'
  grep -Fq 'wl:-i wl3.1 ap_isolate 0' "$_i59_trace" || _i59_fail 'M04 missing wl3.1 ap_isolate'
  ! grep -Fq 'wl2.2' "$_i59_trace" || _i59_fail 'M04 touched wl2.2'
  I59_WL_FAIL_IF=wl0.1
  if set_ap_isolation wl0.1 0 "$_i59_inv"; then _i59_fail 'M11 AP isolation failure did not abort'; fi
  I59_WL_FAIL_IF=''

  # Final security check: rejects dormant wl2.2 while still in br0; passes when detached
  if merv_manager_final_security_check; then _i59_fail 'final security accepted dormant wl2.2 in br0'; fi
  rm -f "$_i59_sys/br0/brif/wl2.2"
  rm -rf "$_i59_sys/wl2.2"
  merv_manager_final_security_check || _i59_fail 'final security failed with detached dormant wl2.2'

  # M09: Enabled VAP missing from sysfs remains required
  rmdir "$_i59_sys/wl3.1" && rm -f "$_i59_sys/br50/brif/wl3.1"
  if merv_manager_final_security_check; then _i59_fail 'M09 absent enabled wl3.1 passed final security'; fi
  mkdir -p "$_i59_sys/wl3.1" && : > "$_i59_sys/br50/brif/wl3.1"

  # M07 / M08 / band single-result ordering / is_internal_vap rc 2
  cat > "$_i59_inv" <<'EOF_PRECEDENCE'
wl0_ssid=ExactBand
wl0_ifname=wl0
wl0.1_ssid=ExactBand
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl1.1_ssid=DisabledExact
wl1.1_ifname=wl1.1
wl1.1_bss_enabled=0
wl1.2_ssid=disabledexact
wl1.2_ifname=wl1.2
wl1.2_bss_enabled=1
wl2.1_ssid=AmbigCase
wl2.1_ifname=wl2.1
wl2.1_bss_enabled=0
wl2.2_ssid=ambigcase
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=1
EOF_PRECEDENCE
  [ "$(find_if_by_ssid 0 ExactBand "$_i59_inv")" = wl0 ] || _i59_fail 'find_if_by_ssid did not prefer base radio first'
  if find_if_by_ssid 1 DisabledExact "$_i59_inv" >/dev/null 2>&1; then _i59_fail 'M07 band resolver promoted fallback from disabled exact'; fi
  if find_if_by_ssid_any DisabledExact "$_i59_inv" >/dev/null 2>&1; then _i59_fail 'M07 any resolver promoted fallback from disabled exact'; fi
  if find_if_by_ssid 2 AMBIGCASE "$_i59_inv" >/dev/null 2>&1; then _i59_fail 'M08 band resolver promoted ambiguous fallback'; fi
  if find_if_by_ssid_any AMBIGCASE "$_i59_inv" >/dev/null 2>&1; then _i59_fail 'M08 any resolver promoted ambiguous fallback'; fi

  # is_internal_vap rc 2 must still propagate as rc 2
  is_internal_vap() { return 2; }
  _rc2=0; find_if_by_ssid_any ExactBand "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
  [ "$_rc2" -eq 2 ] || _i59_fail "find_if_by_ssid_any swallowed is_internal_vap rc 2 (got $_rc2)"
  . "$EXTRACTED/is_internal_vap.sh" || exit 1

  # M10: All-disabled SSID does not abort boot readiness
  cat > "$_i59_inv" <<'EOF_BOOT'
wl0.1_ssid=Guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=0
EOF_BOOT
  MERV_MANAGER_MODE=boot
  boot_wait_for_configured_ssids 1 "$_i59_inv" || _i59_fail 'M10 all-disabled SSID aborted boot readiness'
  MERV_MANAGER_MODE=normal

  # M12: Invalid inventory fails closed before mutation
  I59_INV_FAIL=1
  if bind_configured_ssids; then _i59_fail 'M12 invalid inventory did not abort bind'; fi
  I59_INV_FAIL=0

  # M16 + R1-C + R2-C: Same-ifname conflicting aliases (explicit, empty, and absent
  # disabled ifname) in BOTH record orders must fail closed across alias check,
  # resolvers, binding, AP isolation, and watchdog, and never attach dormant
  # wl2.2 to br0 or release its quarantine.
  for _if_mode in explicit empty absent; do
    case "$_if_mode" in
      explicit) _if_line='wl2.2_ifname=wl2.2' ;;
      empty)    _if_line='wl2.2_ifname=' ;;
      absent)   _if_line='' ;;
    esac
    for _alias_order in dis_first en_first; do
      if [ "$_alias_order" = dis_first ]; then
        {
          printf 'wl2.2_ssid=Guests\n'
          [ -n "$_if_line" ] && printf '%s\n' "$_if_line"
          printf 'wl2.2_bss_enabled=0\nwl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\n'
        } > "$_i59_inv"
      else
        {
          printf 'wl2.9_ssid=Guests\nwl2.9_ifname=wl2.2\nwl2.9_bss_enabled=1\nwl2.2_ssid=Guests\n'
          [ -n "$_if_line" ] && printf '%s\n' "$_if_line"
          printf 'wl2.2_bss_enabled=0\n'
        } > "$_i59_inv"
      fi
      merv_manager_inventory_prepare "$_i59_inv" || _i59_fail "R2-C $_if_mode $_alias_order prepare failed"
      _rc2=0; merv_nvram_iface_alias_conflict wl2.2 "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
      [ "$_rc2" -eq 0 ] || _i59_fail "R2-C $_if_mode $_alias_order alias_conflict rc=$_rc2 expected 0"
      _rc2=0; find_if_by_ssid_any Guests "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
      [ "$_rc2" -eq 2 ] || _i59_fail "R2-C $_if_mode $_alias_order find_if_by_ssid_any rc=$_rc2 expected 2"
      _rc2=0; find_if_by_ssid 2 Guests "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
      [ "$_rc2" -eq 2 ] || _i59_fail "R2-C $_if_mode $_alias_order find_if_by_ssid rc=$_rc2 expected 2"
      _rc2=0; ssid_in_nvram Guests "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
      [ "$_rc2" -eq 2 ] || _i59_fail "R2-C $_if_mode $_alias_order ssid_in_nvram rc=$_rc2 expected 2"
      _rc2=0; merv_manager_watch_vap_eligible wl2.2 50 "$_i59_inv" >/dev/null 2>&1 || _rc2=$?
      [ "$_rc2" -eq 2 ] || _i59_fail "R2-C $_if_mode $_alias_order watch_vap_eligible rc=$_rc2 expected 2"

      mkdir -p "$_i59_sys/wl2.2" || exit 1
      : > "$_i59_sys/br0/brif/wl2.2"
      : > "$_i59_trace"
      BOUND_IFACES=''
      if bind_configured_ssids "$_i59_inv"; then
        _i59_fail "R2-C $_if_mode $_alias_order bind_configured_ssids accepted conflicting alias"
      fi
      ! grep -Fq 'wait:wl2.2' "$_i59_trace" || _i59_fail "R2-C $_if_mode $_alias_order waited on aliased VAP"
      ! grep -Fq 'qt-release:wl2.2' "$_i59_trace" || _i59_fail "M16 $_if_mode $_alias_order released quarantine on aliased dormant VAP"

      # AP isolation lookup must fail closed with rc 2 and issue zero wl ap_isolate calls
      : > "$_i59_trace"
      _apiso_list=''
      _apiso_rc=0
      _apiso_list=$(find_if_by_ssid_any Guests "$_i59_inv") || _apiso_rc=$?
      [ "$_apiso_rc" -eq 2 ] || _i59_fail "R2-C $_if_mode $_alias_order APISO resolver rc=$_apiso_rc"
      [ -z "$_apiso_list" ] || _i59_fail "R2-C $_if_mode $_alias_order APISO resolver emitted '$_apiso_list'"

      # Watchdog corrective pass must abort fail-closed on conflicting alias
      : > "$_i59_trace"
      WATCH_IFACES='wl2.2,50'
      if merv_manager_corrective_pass; then
        _i59_fail "R2-C $_if_mode $_alias_order watchdog corrective pass succeeded on conflicting alias"
      fi
      ! grep -Fq 'wl:-i wl2.2 up' "$_i59_trace" || _i59_fail "R2-C $_if_mode $_alias_order watchdog called wl up on conflicting alias"

      # Cross-SSID alias (wl2.9=OtherUnconf) must never attach wl2.2 to br0 or release quarantine
      sed 's/wl2.9_ssid=Guests/wl2.9_ssid=OtherUnconf/' "$_i59_inv" > "$_i59_inv.tmp" && mv "$_i59_inv.tmp" "$_i59_inv"
      : > "$_i59_trace"
      BOUND_IFACES=''
      _cross_out=$(bind_configured_ssids "$_i59_inv") || :
      ! grep -Fq 'qt-release:wl2.2' "$_i59_trace" || _i59_fail "M16 $_if_mode $_alias_order released quarantine on cross-SSID alias"
      ! printf '%s\n' "$_cross_out" | grep -Fq 'wl2.2' || :

      rm -f "$_i59_sys/br0/brif/wl2.2"
      rm -rf "$_i59_sys/wl2.2"
    done
  done
  WATCH_IFACES=''

  # R2-B: Manager single-band and all-band resolver normalization parity (UTF-8, smart punctuation, BOM/ZW, backslash)
  _r2b_bom=$(printf '\357\273\277  \342\200\213Guest\342\200\214Net\342\200\215 \r ')
  for _r2b_spec in \
    'Guests|Guests' \
    'Gäster ÅÄÖ åäö Café|Gäster ÅÄÖ åäö Café' \
    'Guest📶Home🔥|Guest📶Home🔥' \
    'Guest—WiFi–5G|Guest—WiFi–5G' \
    '‘Guest’ “Net”|‘Guest’ “Net”' \
    'Guest\n\t\\Net|Guest\n\t\\Net' \
    'Guests|guests'; do
    _r2b_t=${_r2b_spec%%|*}
    _r2b_n=${_r2b_spec#*|}
    cat > "$_i59_inv" <<EOF_R2B_MGR
wl2.2_ssid=$_r2b_n
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=1
EOF_R2B_MGR
    [ "$(find_if_by_ssid_any "$_r2b_t" "$_i59_inv")" = wl2.2 ] || _i59_fail "R2-B any failed for $_r2b_t"
    [ "$(find_if_by_ssid 2 "$_r2b_t" "$_i59_inv")" = wl2.2 ] || _i59_fail "R2-B band failed for $_r2b_t"
  done
  printf 'wl2.2_ssid=%s\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' "$_r2b_bom" > "$_i59_inv"
  [ "$(find_if_by_ssid_any 'GuestNet' "$_i59_inv")" = wl2.2 ] || _i59_fail 'R2-B BOM/ZW any failed'
  [ "$(find_if_by_ssid 2 'GuestNet' "$_i59_inv")" = wl2.2 ] || _i59_fail 'R2-B BOM/ZW band failed'
  cat > "$_i59_inv" <<'EOF_R2B_AMB'
wl0.1_ssid=guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=GUESTS
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_R2B_AMB
  if find_if_by_ssid_any Guests "$_i59_inv" >/dev/null 2>&1; then
    _i59_fail 'R2-B ambiguous case fallback unexpectedly succeeded in find_if_by_ssid_any'
  fi

  # M14 + Watchdog addendum: disabled, unmapped, changed VID, conflicting VID,
  # ambiguous ifname, valid recovery (exact + unique case-insensitive fallback),
  # and non-wl preservation.
  cat > "$_i59_inv" <<'EOF_WD'
wl0.1_ssid=guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=DormantGuest
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=ChangedSSID
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_WD
  mkdir -p "$_i59_sys/wl0.1" "$_i59_sys/wl2.2" "$_i59_sys/wl3.1" "$_i59_sys/wl9.9" || exit 1
  rm -f "$_i59_sys"/br*/brif/*
  : > "$_i59_sys/br0/brif/wl0.1"
  : > "$_i59_sys/br0/brif/wl2.2"
  : > "$_i59_sys/br0/brif/wl3.1"
  : > "$_i59_sys/br0/brif/wl9.9"
  : > "$_i59_sys/br60/brif/eth1"
  MAX_SSIDS=2
  I59_S1=Guests; I59_V1=50; I59_S2=ChangedSSID; I59_V2=60
  I59_ETH_PAIRS='eth1 60'
  # Test merv_manager_watch_vap_eligible explicit return codes
  # 1) Disabled wl2.2 -> 1
  _rc=0; merv_manager_watch_vap_eligible wl2.2 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 1 ] || _i59_fail "watchdog disabled rc=$_rc expected 1"
  # 2) Unmapped wl9.9 -> 1
  _rc=0; merv_manager_watch_vap_eligible wl9.9 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 1 ] || _i59_fail "watchdog unmapped rc=$_rc expected 1"
  # 3) Changed VID (wl3.1 now on 60, watch has 50) -> 1
  _rc=0; merv_manager_watch_vap_eligible wl3.1 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 1 ] || _i59_fail "watchdog changed VID rc=$_rc expected 1"
  # 4) Enabled valid via unique case-insensitive fallback (wl0.1, guests vs Guests) -> 0
  merv_manager_watch_vap_eligible wl0.1 50 "$_i59_inv" || _i59_fail 'watchdog rejected valid case-insensitive fallback'
  # 5) Corrective pass moves wl0.1 -> br50 and keeps eth1 on br60, never calls wl up on wl2.2/wl9.9/wl3.1
  : > "$_i59_trace"
  WATCH_IFACES='wl0.1,50 wl2.2,50 wl9.9,50 wl3.1,50 eth1,60'
  rm -f "$_i59_sys/br0/brif/wl2.2" "$_i59_sys/br0/brif/wl3.1"
  : > "$_i59_sys/br60/brif/wl3.1"
  merv_manager_corrective_pass || _i59_fail 'M14 watchdog corrective pass failed'
  [ -e "$_i59_sys/br50/brif/wl0.1" ] || _i59_fail 'watchdog did not move eligible wl0.1 -> br50'
  ! grep -Fq 'wl:-i wl2.2 up' "$_i59_trace" || _i59_fail 'watchdog called wl up on disabled wl2.2'
  ! grep -Fq 'wl:-i wl9.9 up' "$_i59_trace" || _i59_fail 'watchdog called wl up on stale wl9.9'
  ! grep -Fq 'wl:-i wl3.1 up' "$_i59_trace" || _i59_fail 'watchdog called wl up on changed-VID wl3.1'

  # 5b) Disabled exact match must not promote case-insensitive fallback in watchdog either
  cat > "$_i59_inv" <<'EOF_WD_EXACTDIS'
wl0.1_ssid=guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=Guests
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
EOF_WD_EXACTDIS
  _rc=0; merv_manager_watch_vap_eligible wl0.1 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 1 ] || _i59_fail "watchdog promoted fallback from disabled exact match (rc=$_rc)"

  # Restore clean EOF_WD for conflict/ambiguous tests
  cat > "$_i59_inv" <<'EOF_WD_CLEAN'
wl0.1_ssid=guests
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl2.2_ssid=DormantGuest
wl2.2_ifname=wl2.2
wl2.2_bss_enabled=0
wl3.1_ssid=ChangedSSID
wl3.1_ifname=wl3.1
wl3.1_bss_enabled=1
EOF_WD_CLEAN

  # 6) Conflicting VID assignment (two slots resolve wl0.1 to 50 and 60) -> rc 2
  I59_S2=Guests; I59_V2=60
  _rc=0; merv_manager_watch_vap_eligible wl0.1 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 2 ] || _i59_fail "watchdog conflicting VID rc=$_rc expected 2"
  I59_S2=''; I59_V2=none

  # 7) Contradictory multiple ifname mappings -> rc 2
  cat >> "$_i59_inv" <<'EOF_WD_DUP'
wl0.8_ifname=wl0.1
EOF_WD_DUP
  _rc=0; merv_manager_watch_vap_eligible wl0.1 50 "$_i59_inv" || _rc=$?
  [ "$_rc" -eq 2 ] || _i59_fail "watchdog ambiguous ifname rc=$_rc expected 2"

  # M15: Native radio wl0 remains unaffected
  cat > "$_i59_inv" <<'EOF_NATIVE'
wl0_ssid=MainLAN
wl0_ifname=wl0
wl0_bss_enabled=0
EOF_NATIVE
  [ "$(find_if_by_ssid_any MainLAN "$_i59_inv")" = wl0 ] || _i59_fail 'M15 native radio behavior changed'

  # R3-A (QA-A1) + R3-B (QA-A2) production guard, binding, APISO, watchdog, and final check contracts
  merv_qt_expected_iface_vid_list() {
    _qte_pairs=$(merv_iface_vid_list) || return 1
    [ -n "$_qte_pairs" ] && printf '%s\n' "$_qte_pairs"
    return 0
  }
  merv_qt_ensure_expected_rules() {
    _qt_armed=$(merv_qt_expected_iface_vid_list) || return 1
    printf 'qt-arm:%s\n' "$(printf '%s\n' "$_qt_armed" | tr '\n' '|')" >> "$_i59_trace"
    return 0
  }
  ebt_mac_shield_init_and_apply() { return 0; }
  merv_mac_best_db() { echo "$_i59_root/mac.db"; }

  for _qa1_ord in dis_first en_first; do
    if [ "$_qa1_ord" = dis_first ]; then
      printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\nwl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\n' > "$_i59_inv"
    else
      printf 'wl2.3_ssid=guests\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\nwl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$_i59_inv"
    fi
    I59_S1=Guests; I59_V1=50; I59_S2=''; I59_V2=none; MAX_SSIDS=1; I59_ETH_PAIRS=''
    mkdir -p "$_i59_sys/wl2.2" "$_i59_sys/wl2.3" || exit 1
    rm -f "$_i59_sys"/br*/brif/*
    : > "$_i59_sys/br0/brif/wl2.3"
    : > "$_i59_trace"
    merv_manager_arm_l2_before_mutation || _i59_fail "R3-A $_qa1_ord pre-mutation L2 arm failed"
    grep -Fq 'qt-arm:wl2.2 50|wl2.3 50|' "$_i59_trace" || _i59_fail "R3-A $_qa1_ord L2 arm did not cover both wl2.2 and wl2.3"
    BOUND_IFACES=''; WATCH_IFACES=''
    bind_configured_ssids "$_i59_inv" || _i59_fail "R3-A $_qa1_ord bind failed"
    [ -e "$_i59_sys/br50/brif/wl2.3" ] || _i59_fail "R3-A $_qa1_ord bind did not move wl2.3 to br50"
    ! grep -Fq 'wl:-i wl2.2' "$_i59_trace" || _i59_fail "R3-A $_qa1_ord mutated disabled wl2.2"
    set_ap_isolation wl2.3 0 "$_i59_inv" || _i59_fail "R3-A $_qa1_ord ap_isolate failed"
    merv_manager_final_security_check || _i59_fail "R3-A $_qa1_ord final security failed"
    : > "$_i59_sys/br0/brif/wl2.3"
    rm -f "$_i59_sys/br50/brif/wl2.3"
    WATCH_IFACES='wl2.3,50'
    merv_manager_corrective_pass || _i59_fail "R3-A $_qa1_ord watchdog failed"
    [ -e "$_i59_sys/br50/brif/wl2.3" ] || _i59_fail "R3-A $_qa1_ord watchdog did not move wl2.3"
  done

  # R3-A fail-closed when active coverage is missing from protected view (before mutation)
  merv_iface_vid_list() { printf 'wl2.2 50\n'; }
  : > "$_i59_trace"
  : > "$_i59_sys/br0/brif/wl2.3"
  rm -f "$_i59_sys/br50/brif/wl2.3"
  if merv_manager_arm_l2_before_mutation; then
    _i59_fail 'R3-A pre-mutation arm succeeded with missing active protected coverage'
  fi
  if bind_configured_ssids "$_i59_inv"; then
    _i59_fail 'R3-A bind proceeded without protected coverage for active wl2.3'
  fi
  ! grep -Fq 'wait:wl2.3' "$_i59_trace" || _i59_fail 'R3-A bind waited without protected coverage'
  WATCH_IFACES='wl2.3,50'
  : > "$_i59_trace"
  if merv_manager_corrective_pass; then
    _i59_fail 'R3-A watchdog proceeded without protected coverage'
  fi
  ! grep -Fq 'wl:-i wl2.3' "$_i59_trace" || _i59_fail 'R3-A watchdog touched wl2.3 without protected coverage'
  . "$EXTRACTED/iface-list.sh" || exit 1

  # R3-A conflicting protected vs active VID fails pre-mutation and binding
  I59_S1=Guests; I59_V1=50; I59_S2=guests; I59_V2=60; MAX_SSIDS=2
  printf 'wl2.2_ssid="Guests"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$_i59_inv"
  if merv_manager_arm_l2_before_mutation; then
    _i59_fail 'R3-A conflicting VID succeeded pre-mutation arm'
  fi
  if bind_configured_ssids "$_i59_inv"; then
    _i59_fail 'R3-A conflicting VID succeeded bind'
  fi
  I59_S2=''; I59_V2=none; MAX_SSIDS=1; WATCH_IFACES=''

  # R3-B (QA-A2): enabled / missing BSS / empty BSS with empty or absent ifname cannot pass final check when absent
  rm -rf "$_i59_sys/wl2.2" "$_i59_sys/wl2.3" "$_i59_sys"/br*/brif/*
  for _mgr_a2 in empty_en absent_en empty_missing_bss absent_missing_bss; do
    case "$_mgr_a2" in
      empty_en)          printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$_i59_inv" ;;
      absent_en)         printf 'wl2.2_ssid=Guests\nwl2.2_bss_enabled=1\n' > "$_i59_inv" ;;
      empty_missing_bss) printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\n' > "$_i59_inv" ;;
      absent_missing_bss) printf 'wl2.2_ssid=Guests\n' > "$_i59_inv" ;;
    esac
    if merv_manager_final_security_check; then
      _i59_fail "R3-B $_mgr_a2 absent VAP passed final security check"
    fi
  done
  # Protected-only enabled VAP strictly placed in br50 passes final check; in br0 fails
  mkdir -p "$_i59_sys/wl2.2" || exit 1
  : > "$_i59_sys/br50/brif/wl2.2"
  printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$_i59_inv"
  merv_manager_final_security_check || _i59_fail 'R3-B placed enabled empty-ifname VAP failed final check'
  # Re-enable after dormant state restores strict requirement
  printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=0\n' > "$_i59_inv"
  rm -rf "$_i59_sys/wl2.2" "$_i59_sys"/br*/brif/*
  merv_manager_final_security_check || _i59_fail 'R3-B disabled empty-ifname detached VAP failed final check'
  printf 'wl2.2_ssid=Guests\nwl2.2_ifname=\nwl2.2_bss_enabled=1\n' > "$_i59_inv"
  if merv_manager_final_security_check; then
    _i59_fail 'R3-B re-enabled absent empty-ifname VAP passed final check'
  fi

  exit 0
); then
  case_pass "$_case_failures" 'Issue #59 Manager BSS-enabled, AP isolation, alias, and watchdog contract'
else
  fail 'Issue #59 Manager BSS-enabled, AP isolation, alias, and watchdog contract'
fi

# Case 36: Issue #59 R4 post-restart L2 guard ordering, status propagation,
# and unchanged-baseline comparison (F1-F15) against real extracted Manager
# orchestration and real lib_mervqt exact verifiers/restorers.
_case_failures=$FAILURES
if (
  set +u
  _r4_root="$TEST_ROOT/r4-post-restart"
  _r4_bin="$_r4_root/bin"
  _r4_sys="$_r4_root/sys/class/net"
  _r4_ebt="$_r4_root/ebt_state"
  _r4_locks="$_r4_root/locks"
  _r4_ext="$_r4_root/ext"
  _r4_inv_root="$_r4_root/inv"
  _r4_trace="$_r4_root/trace"
  _r4_ebt_trace="$_r4_root/ebt.trace"
  _r4_nvram_file="$_r4_root/nvram.raw"
  _r4_fault_file="$_r4_root/ebt.fault"
  _r4_svc_mode="$_r4_root/svc.mode"
  _r4_svc_trace="$_r4_root/svc.trace"
  mkdir -p "$_r4_bin" "$_r4_sys/br0/brif" "$_r4_sys/br50/brif" "$_r4_sys/wl0.1" \
    "$_r4_ebt" "$_r4_locks" "$_r4_ext" "$_r4_inv_root" || exit 1

  extract_fn "$MANAGER" run_service_with_timeout "$_r4_ext/run_service_with_timeout.sh" || exit 1
  extract_fn "$MANAGER" safe_service_restart "$_r4_ext/safe_service_restart.sh" || exit 1
  extract_fn "$MANAGER" is_ap_mode "$_r4_ext/is_ap_mode.sh" || exit 1
  extract_fn "$MANAGER" restart_services "$_r4_ext/restart_services.sh" || exit 1
  extract_fn "$MANAGER" merv_manager_restore_and_verify_l2_post_restart "$_r4_ext/restore_post_restart.sh" || exit 1
  extract_fn "$MANAGER" ebt_quarantine_ensure_expected_rules "$_r4_ext/ebt_qt_ensure.sh" || exit 1
  extract_fn "$MANAGER" merv_manager_settle_observe "$_r4_ext/settle_observe.sh" || exit 1
  extract_fn "$MANAGER" post_rc_watchdog "$_r4_ext/post_rc_watchdog.sh" || exit 1
  extract_fn "$MANAGER" wait_for_rc_quiet "$_r4_ext/wait_for_rc_quiet.sh" || exit 1
  extract_fn "$BASE_DIR/settings/lib_br0_guard.sh" merv_soft_evict_wl_from_br0 "$_r4_ext/soft_evict.sh" || exit 1
  sed 's@/sys/class/net@$MERV_SYS_CLASS_NET_ROOT@g' "$_r4_ext/soft_evict.sh" > "$_r4_ext/soft_evict.redirected.sh" || exit 1
  sed 's/^merv_iface_vid_cache_invalidate/__real_merv_iface_vid_cache_invalidate/' "$EXTRACTED/iface-cache-invalidate.sh" > "$_r4_ext/real_invalidate.sh" || exit 1
  git -C "$BASE_DIR" show HEAD:functions/mervlan_manager.sh > "$_r4_ext/baseline_manager.sh" || exit 1
  extract_fn "$_r4_ext/baseline_manager.sh" main "$_r4_ext/baseline_main.sh" || exit 1

  # Stateful synthetic ebtables matching lib_mervqt --Lx and -L <chain> --Lx parsing.
  cat > "$_r4_bin/ebtables" <<'EOF_EBT'
#!/bin/sh
state="$R4_EBT_STATE"
mkdir -p "$state" || exit 1
touch "$state/chain.INPUT" "$state/chain.FORWARD" "$state/chain.OUTPUT" || exit 1
[ -n "${R4_EBT_TRACE:-}" ] && printf '%s\n' "$*" >> "$R4_EBT_TRACE"
if [ -n "${R4_EBT_FAULT:-}" ] && [ -s "$R4_EBT_FAULT" ]; then
  _flt=$(sed -n '1p' "$R4_EBT_FAULT")
  if [ -n "$_flt" ]; then
    case " $* " in
      *"$_flt"*)
        if [ "${R4_EBT_FAULT_ONCE:-0}" = "1" ]; then
          sed '1d' "$R4_EBT_FAULT" > "$R4_EBT_FAULT.next" && mv "$R4_EBT_FAULT.next" "$R4_EBT_FAULT"
        fi
        exit 1
        ;;
    esac
  fi
fi

# One-shot tamper trigger after matching an ebtables command (simulates race/tamper before verify)
_trigger_post_hook() {
  [ -n "${R4_EBT_POST_HOOK:-}" ] && [ -s "$R4_EBT_POST_HOOK" ] || return 0
  _pat=$(sed -n '1p' "$R4_EBT_POST_HOOK")
  _act=$(sed -n '2p' "$R4_EBT_POST_HOOK")
  case " $* " in
    *"$_pat"*)
      : > "$R4_EBT_POST_HOOK"
      case "$_act" in
        flush-forward) : > "$state/chain.FORWARD" ;;
      esac
      ;;
  esac
}

[ "${1:-}" = "-t" ] && shift 2
op="${1:-}"
chain="${2:-}"
case "$op" in
  -L)
    if [ "${2:-}" = "--Lx" ] || [ -z "${2:-}" ]; then
      printf 'ebtables -t filter -P INPUT ACCEPT\n'
      printf 'ebtables -t filter -P FORWARD ACCEPT\n'
      printf 'ebtables -t filter -P OUTPUT ACCEPT\n'
      for _cf in "$state"/chain.*; do
        [ -f "$_cf" ] || continue
        _cn="${_cf##*chain.}"
        case "$_cn" in
          INPUT|FORWARD|OUTPUT) ;;
          *) printf 'ebtables -t filter -N %s\n' "$_cn" ;;
        esac
      done
      for _cf in "$state"/chain.*; do
        [ -f "$_cf" ] || continue
        _cn="${_cf##*chain.}"
        while IFS= read -r _ln; do
          [ -n "$_ln" ] && printf 'ebtables -t filter -A %s %s\n' "$_cn" "$_ln"
        done < "$_cf"
      done
      exit 0
    fi
    [ -f "$state/chain.$chain" ] || exit 1
    _cnt=$(awk 'NF{n++} END{print n+0}' "$state/chain.$chain")
    printf 'Bridge chain: %s, entries: %s, policy: ACCEPT\n' "$chain" "$_cnt"
    while IFS= read -r _ln; do
      [ -n "$_ln" ] && printf 'ebtables -t filter -A %s %s\n' "$chain" "$_ln"
    done < "$state/chain.$chain"
    exit 0
    ;;
  -N)
    [ -f "$state/chain.$chain" ] && exit 1
    : > "$state/chain.$chain"
    _trigger_post_hook "$@"
    exit 0
    ;;
  -I)
    [ -f "$state/chain.$chain" ] || exit 1
    shift 2
    case "${1:-}" in ''|*[!0-9]*) ;; *) shift ;; esac
    _rule="$*"
    { printf '%s\n' "$_rule"; cat "$state/chain.$chain"; } > "$state/chain.$chain.tmp.$$" &&
      mv "$state/chain.$chain.tmp.$$" "$state/chain.$chain"
    _trigger_post_hook "$op" "$chain" "$@"
    exit 0
    ;;
  -A)
    [ -f "$state/chain.$chain" ] || exit 1
    shift 2
    _rule="$*"
    printf '%s\n' "$_rule" >> "$state/chain.$chain"
    _trigger_post_hook "$op" "$chain" "$@"
    exit 0
    ;;
  -D)
    [ -f "$state/chain.$chain" ] || exit 1
    shift 2
    _rule="$*"
    awk -v r="$_rule" '
      BEGIN { done=0 }
      !done && $0 == r { done=1; next }
      { print }
      END { exit !done }
    ' "$state/chain.$chain" > "$state/chain.$chain.tmp.$$" || { rm -f "$state/chain.$chain.tmp.$$"; exit 1; }
    mv "$state/chain.$chain.tmp.$$" "$state/chain.$chain"
    exit 0
    ;;
  -F)
    [ -f "$state/chain.$chain" ] || exit 1
    : > "$state/chain.$chain"
    exit 0
    ;;
  -X)
    [ -f "$state/chain.$chain" ] || exit 1
    [ -s "$state/chain.$chain" ] && exit 1
    rm -f "$state/chain.$chain"
    exit 0
    ;;
  *)
    exit 1
    ;;
esac
EOF_EBT
  chmod 700 "$_r4_bin/ebtables" || exit 1

  cat > "$_r4_bin/brctl" <<'EOF_BRCTL'
#!/bin/sh
_sys="${MERV_SYS_CLASS_NET_ROOT:?}"
case "${1:-}" in
  addif)
    mkdir -p "$_sys/$2/brif" || exit 1
    : > "$_sys/$2/brif/$3"
    ;;
  delif)
    [ -n "${R4_TRACE_FILE:-}" ] && [ "$2" = "br0" ] && printf 'brctl-delif:%s\n' "$3" >> "$R4_TRACE_FILE"
    rm -f "$_sys/$2/brif/$3"
    ;;
  show)
    printf 'bridge name\tbridge id\t\tSTP enabled\tinterfaces\n'
    for _d in "$_sys"/br*; do
      [ -d "$_d/brif" ] || continue
      _bn="${_d##*/}"
      _ifs=$(ls -1 "$_d/brif" 2>/dev/null | tr '\n' ' ')
      printf '%s\t\t8000.001122334455\tno\t\t%s\n' "$_bn" "$_ifs"
    done
    ;;
esac
exit 0
EOF_BRCTL
  chmod 700 "$_r4_bin/brctl" || exit 1

  cat > "$_r4_bin/wl" <<'EOF_WL'
#!/bin/sh
[ -n "${R4_TRACE_FILE:-}" ] && printf 'wl:%s\n' "$*" >> "$R4_TRACE_FILE"
exit 0
EOF_WL
  chmod 700 "$_r4_bin/wl" || exit 1

  cat > "$_r4_bin/nvram" <<'EOF_NVRAM'
#!/bin/sh
case "${1:-}" in
  show)
    [ -n "${R4_NVRAM_TRACE:-}" ] && printf 'nvram-show\n' >> "$R4_NVRAM_TRACE"
    if [ -n "${R4_NVRAM_FAIL_FILE:-}" ] && [ -f "$R4_NVRAM_FAIL_FILE" ]; then
      exit 7
    fi
    cat "${R4_NVRAM_RAW:?}"
    exit 0
    ;;
  get)
    case "${2:-}" in
      sw_mode) printf '%s\n' "${R4_SW_MODE:-1}" ;;
      *) grep "^${2:-}=" "${R4_NVRAM_RAW:?}" 2>/dev/null | head -n 1 | cut -d= -f2- ;;
    esac
    exit 0
    ;;
  set|unset|commit)
    exit 0
    ;;
esac
exit 2
EOF_NVRAM
  chmod 700 "$_r4_bin/nvram" || exit 1

  cat > "$_r4_bin/mock_service" <<'EOF_SVC'
#!/bin/sh
printf 'service:%s\n' "$*" >> "${R4_SVC_TRACE:?}"
_m="${R4_SVC_MODE:-healthy}"
[ -f "${R4_SVC_MODE_FILE:-}" ] && _m=$(cat "$R4_SVC_MODE_FILE")
case "$_m" in
  slow_timeout) /bin/sleep 3; exit 0 ;;
  slow_guard_fail) /bin/sleep 3; exit 0 ;;
  flush_forward_slow) : > "${R4_EBT_STATE:?}/chain.FORWARD"; : > "${MERV_SYS_CLASS_NET_ROOT:?}/br0/brif/wl0.1"; /bin/sleep 1; exit 0 ;;
  nonzero) exit 2 ;;
  flush_forward)
    : > "${R4_EBT_STATE:?}/chain.FORWARD"
    exit 0
    ;;
esac
exit 0
EOF_SVC
  chmod 700 "$_r4_bin/mock_service" || exit 1

  PATH="$_r4_bin:$PATH"
  export PATH
  unset -f ebtables wl nvram 2>/dev/null || true
  brctl() {
    _sys="${MERV_SYS_CLASS_NET_ROOT:?}"
    case "${1:-}" in
      addif)
        mkdir -p "$_sys/$2/brif" || exit 1
        : > "$_sys/$2/brif/$3"
        ;;
      delif)
        [ -n "${R4_TRACE_FILE:-}" ] && [ "$2" = "br0" ] && printf 'brctl-delif:%s\n' "$3" >> "$R4_TRACE_FILE"
        rm -f "$_sys/$2/brif/$3"
        ;;
      show)
        printf 'bridge name\tbridge id\t\tSTP enabled\tinterfaces\n'
        for _d in "$_sys"/br*; do
          [ -d "$_d/brif" ] || continue
          _bn="${_d##*/}"
          _ifs=$(ls -1 "$_d/brif" 2>/dev/null | tr '\n' ' ')
          printf '%s\t\t8000.001122334455\tno\t\t%s\n' "$_bn" "$_ifs"
        done
        ;;
    esac
    return 0
  }
  R4_EBT_STATE="$_r4_ebt"
  R4_EBT_TRACE="$_r4_ebt_trace"
  R4_EBT_FAULT="$_r4_fault_file"
  R4_TRACE_FILE="$_r4_trace"
  R4_NVRAM_RAW="$_r4_nvram_file"
  R4_NVRAM_TRACE="$_r4_root/nvram.trace"
  R4_NVRAM_FAIL_FILE="$_r4_root/nvram.fail"
  R4_SVC_TRACE="$_r4_svc_trace"
  R4_SVC_MODE_FILE="$_r4_svc_mode"
  export R4_EBT_STATE R4_EBT_TRACE R4_EBT_FAULT R4_TRACE_FILE R4_NVRAM_RAW R4_NVRAM_TRACE R4_NVRAM_FAIL_FILE R4_SVC_TRACE R4_SVC_MODE_FILE

  MERV_BASE="$BASE_DIR"
  TMPDIR="$_r4_root/tmp"
  LOCKDIR="$_r4_locks"
  MERV_DHCP_HOLD_STATE_ROOT="$LOCKDIR/dhcp_hold"
  MERV_MAC_DB_ACTIVE="$_r4_root/mac.db"
  MERV_MAC_DB_JFFS="$_r4_root/mac_jffs.db"
  MERV_MAC_OVERRIDE_DB="$_r4_root/override.db"
  MERV_MAC_SHIELD_DEBUG_FLAG="$_r4_root/mac_shield_off"
  MERV_QT_CHAIN=MERV_QT
  MERV_MAC_CHAIN=MERV_MAC
  MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
  MERV_NVRAM_INVENTORY_ROOT="$_r4_inv_root"
  MERV_NVRAM_INVENTORY_SCOPE=r4mgr
  MERV_SYS_CLASS_NET_ROOT="$_r4_sys"
  MERV_SERVICE_CMD="$_r4_bin/mock_service"
  mkdir -p "$TMPDIR" || exit 1
  : > "$MERV_MAC_DB_ACTIVE"
  : > "$MERV_MAC_DB_JFFS"
  : > "$MERV_MAC_OVERRIDE_DB"
  export MERV_BASE TMPDIR LOCKDIR MERV_DHCP_HOLD_STATE_ROOT MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS
  export MERV_MAC_OVERRIDE_DB MERV_MAC_SHIELD_DEBUG_FLAG MERV_QT_CHAIN MERV_MAC_CHAIN MERV_DHCP_HOLD_CHAIN
  export MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MERV_SYS_CLASS_NET_ROOT MERV_SERVICE_CMD

  unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED LIB_RADIO_LOADED LIB_MERVQT_LOADED
  . "$BASE_DIR/settings/lib_identity.sh" || exit 1
  . "$BASE_DIR/settings/lib_owner_lock.sh" || exit 1
  . "$BASE_DIR/settings/lib_radio.sh" || exit 1
  . "$BASE_DIR/settings/lib_mervqt.sh" || exit 1

  # Load real snapshot builders/caches and real extracted Manager functions.
  . "$EXTRACTED/real-builder.sh" || exit 1
  . "$EXTRACTED/iface-active-list.sh" || exit 1
  . "$EXTRACTED/iface-classified-list.sh" || exit 1
  for _r4_f in \
    normalize_basic normalize_iface normalize_ssid to_lower \
    merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
    ssid_configured_for_iface is_internal_vap find_if_by_ssid find_if_by_ssid_any \
    ssid_in_nvram boot_monotonic_now boot_wait_for_configured_ssids nvram_base_for_ifname \
    set_ap_isolation attach_to_bridge bind_configured_ssids \
    merv_manager_watch_vap_eligible merv_manager_corrective_pass merv_manager_final_security_check \
    merv_manager_verify_active_protected merv_manager_arm_l2_before_mutation main; do
    . "$EXTRACTED/$_r4_f.sh" || exit 1
  done
  for _r4_f in run_service_with_timeout safe_service_restart is_ap_mode restart_services \
      restore_post_restart ebt_qt_ensure settle_observe post_rc_watchdog; do
    . "$_r4_ext/$_r4_f.sh" || exit 1
  done

  _r4_fail() { printf 'FAIL: R4 fixture: %s\n' "$1" >&2; tail -n 30 "$_r4_trace" >&2; exit 1; }
  _r4_reset_env() {
    rm -rf "$_r4_ebt" "$_r4_locks" "$_r4_sys"/br*/brif/* "$_r4_sys"/wl*.* "$_r4_root/post_hook" \
      "$_r4_root/nvram.fail" "$_r4_root/nvram.trace" "$_r4_root/clock" "$_r4_root/remapped-during-quiet" \
      "$_r4_root/inv.count"
    mkdir -p "$_r4_ebt" "$_r4_locks" "$_r4_sys/br0/brif" "$_r4_sys/br50/brif" "$_r4_sys/wl0.1" || exit 1
    touch "$_r4_ebt/chain.INPUT" "$_r4_ebt/chain.FORWARD" "$_r4_ebt/chain.OUTPUT"
    : > "$_r4_trace"
    : > "$_r4_ebt_trace"
    : > "$_r4_svc_trace"
    : > "$_r4_fault_file"
    : > "$R4_NVRAM_TRACE"
    printf 'healthy\n' > "$_r4_svc_mode"
    R4_EBT_FAULT_ONCE=0
    R4_EBT_POST_HOOK=''
    unset R4_EBT_POST_HOOK
    R4_SW_MODE=1; export R4_SW_MODE
    SETTINGS_FILE="$_r4_root/settings.json"
    : > "$SETTINGS_FILE"
    NODE_ID=none; MODEL=XT8; PRODUCTID=XT8; WAN_IF=eth0; TOPOLOGY=AP
    DRY_RUN=no; PERSISTENT=no; SKIP_COLLECT=yes; MAX_SSIDS=1; ETH_PORTS=''
    MERV_MANAGER_MODE=normal; MANAGER_PARENT_RUN_ID=''; MANAGER_HANDOFF_ID=''
    MANAGER_DHCP_TOKEN=''; MERV_DHCP_HOLD_TOKEN=''; MERV_IS_NODE=0
    MERV_SELF_RESTART_WINDOW=45; BOOT_RC_TIMEOUT=0; DEFAULT_BRIDGE=br0
    BOUND_IFACES=''; WATCH_IFACES=''; WATCHDOG_QUEUE_LOG=0
    MERV_ACTION_PROGRESS_FINAL=0; SSID_FILTER_FATAL=0; ENABLE_NATIVE_SSID=0
    _SSID_FILTER_TOKEN=r4; _MERV_SERVICE_GUARD_FAILED=0
    MERV_DHCP_SETTLE_STABLE_SEC=1; MERV_DHCP_SETTLE_MAX_SEC=3
    export DRY_RUN MERV_MANAGER_MODE DEFAULT_BRIDGE MERV_DHCP_SETTLE_STABLE_SEC MERV_DHCP_SETTLE_MAX_SEC
    merv_iface_vid_cache_disable >/dev/null 2>&1 || true
    merv_nvram_inventory_invalidate >/dev/null 2>&1 || true
    # Stub non-target Manager helpers while keeping L2/inventory/restart/bind/final real
    info() { printf 'INFO:%s\n' "$*" >> "$_r4_trace"; }
    warn() { printf 'WARN:%s\n' "$*" >> "$_r4_trace"; }
    error() { printf 'ERROR:%s\n' "$*" >> "$_r4_trace"; }
    _merv_guard_log() { info -c vlan "$*"; }
    merv_main_apply_memory_snapshot() { :; }
    merv_main_apply_advisory_record() { :; }
    acquire_script_lock() { :; }
    release_script_lock() { printf 'lock-release\n' >> "$_r4_trace"; return 0; }
    merv_action_progress_update() { :; }
    merv_observation_wait_idle() { return 0; }
    merv_native_auth_snapshot() { :; }
    merv_native_auth_audit() { :; }
    validate_configuration() { return 0; }
    validate_vlan_id() { return 0; }
    boot_wait_for_rc_quiet() { return 0; }
    boot_wait_for_configured_ssids() { return 0; }
    run_wan_native() { return 0; }
    run_trunk_if_configured() { return 0; }
    ebt_cleanup_all_trunk_rules() { :; }
    cleanup_existing_config() { printf 'cleanup\n' >> "$_r4_trace"; : > "$_r4_sys/br0/brif/wl0.1"; return 0; }
    show_configuration_summary() { :; }
    track_change() { :; }
    is_ssid_slot_allowed() { return 0; }
    is_wl_iface() { iface_exists "$1"; }
    is_native_radio() { merv_is_wl_base_radio "$1"; }
    wait_for_interface() { printf 'wait:%s\n' "$1" >> "$_r4_trace"; iface_exists "$1"; }
    remove_from_all_bridges() { rm -f "$_r4_sys"/br*/brif/"$1"; }
    ebt_quarantine_release() { :; }
    queue_watch() {
      case " $WATCH_IFACES " in *" $1 "*) ;; *) WATCH_IFACES="${WATCH_IFACES}${WATCH_IFACES:+ }$1" ;; esac
    }
    note_bound_iface() { BOUND_IFACES="${BOUND_IFACES}${BOUND_IFACES:+ }${1}"; }
    get_apiso_slot_value() { printf '0\n'; }
    merv_managed_eth_iface_vid_list() { :; }
    merv_effective_eth_vlan() { printf 'none\n'; }
    get_ssid_slot_value() { [ "$1" = "1" ] && printf '%s\n' "${R4_SSID1:-Guests}" || printf 'unused-placeholder\n'; }
    get_vlan_slot_value() { [ "$1" = "1" ] && printf '%s\n' "${R4_VID1:-50}" || printf 'none\n'; }
    merv_is_valid_node_id() { return 1; }
    rc_queue_has() { return 1; }
    rc_proc_busy() { return 1; }
    iface_exists() { [ -d "$_r4_sys/$1" ]; }
    ensure_vlan_bridge() { mkdir -p "$_r4_sys/br$1/brif"; }
    member_of_bridge() { [ -e "$_r4_sys/$1/brif/$2" ]; }
    verify_interface_binding() { merv_exact_bridge_membership "$1" "$2"; }
    merv_exact_bridge_membership() {
      _c=0; _b=''
      for _d in "$_r4_sys"/br*/brif; do
        [ -e "$_d/$1" ] || continue
        _c=$((_c + 1)); _b="${_d%/brif}"; _b="${_b##*/}"
      done
      [ "$_c" -eq 1 ] && [ "$_b" = "br$2" ]
    }
    merv_managed_wl_ifaces() {
      _p=$(merv_iface_vid_list 2>/dev/null) || return 1
      [ -n "$_p" ] && printf '%s\n' "$_p" | awk '{print $1}' | grep -E '^(wl|ra|ath)[0-9].*\.[0-9]+$'
      return 0
    }
    # Instrumented soft eviction executing real verifiers right at the brctl delif boundary
    merv_soft_evict_wl_from_br0() {
      _sg_tag="${1:-guard}"
      _sg_managed=$(merv_managed_wl_ifaces | tr '\n' ' ') || return 1
      printf 'evict-start:%s\n' "$_sg_tag" >> "$_r4_trace"
      [ -n "$_sg_managed" ] || return 0
      _sg_set=" $_sg_managed "
      for _sg_p in "$_r4_sys"/br0/brif/wl*.*; do
        [ -e "$_sg_p" ] || continue
        _sg_if="${_sg_p##*/}"
        case "$_sg_set" in *" $_sg_if "*) ;; *) continue ;; esac
        merv_qt_verify_exact >/dev/null 2>&1; _qtrc=$?
        merv_mac_shield_verify_exact >/dev/null 2>&1; _macrc=$?
        merv_l2_guard_verify_exact >/dev/null 2>&1; _l2rc=$?
        merv_dhcp_hold_rules_present >/dev/null 2>&1; _dhcprc=$?
        _qdump=$(ebtables -t filter -L MERV_QT --Lx 2>/dev/null || printf '')
        _drop=absent
        printf '%s\n' "$_qdump" | grep -Fq -- "-A MERV_QT -i $_sg_if --logical-in br0 -j DROP" && _drop=present
        printf 'delif:%s:%s:qt=%s:mac=%s:l2=%s:dhcp=%s:drop=%s\n' \
          "$_sg_tag" "$_sg_if" "$_qtrc" "$_macrc" "$_l2rc" "$_dhcprc" "$_drop" >> "$_r4_trace"
        brctl delif br0 "$_sg_if"
      done
      return 0
    }
    sleep() { :; }
    wait_for_rc_quiet() { printf 'wait-quiet\n' >> "$_r4_trace"; return 0; }
    . "$EXTRACTED/main.sh"
    . "$EXTRACTED/bind_configured_ssids.sh"
    . "$EXTRACTED/merv_manager_verify_active_protected.sh"
    . "$EXTRACTED/merv_manager_arm_l2_before_mutation.sh"
    . "$EXTRACTED/merv_manager_final_security_check.sh"
    . "$EXTRACTED/merv_manager_corrective_pass.sh"
    . "$EXTRACTED/iface-list.sh"
    . "$EXTRACTED/iface-cache-enable.sh"
    . "$EXTRACTED/iface-cache-invalidate.sh"
    . "$EXTRACTED/iface-cache-disable.sh"
    . "$_r4_ext/restore_post_restart.sh"
    . "$_r4_ext/restart_services.sh"
    . "$_r4_ext/run_service_with_timeout.sh"
    . "$_r4_ext/safe_service_restart.sh"
    . "$_r4_ext/ebt_qt_ensure.sh"
    eval "$(awk '/^merv_l2_guard_verify_exact\(\) \{/,/^}$/{print}' "$BASE_DIR/settings/lib_mervqt.sh")"
    eval "$(awk '/^merv_guard_tick\(\) \{/,/^}$/{print}' "$BASE_DIR/settings/lib_mervqt.sh")"
    eval "$(awk '/^merv_guarded_sleep\(\) \{/,/^}$/{print}' "$BASE_DIR/settings/lib_mervqt.sh")"
  }

  # F1 + F5 + F13: FORWARD jump removed during restart while child DROP rules remain
  _r4_reset_env
  R4_SSID1=Guests; R4_VID1=50
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() {
    printf 'restart-services\n' >> "$_r4_trace"
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_sys/br0/brif/wl0.1"
    merv_dhcp_hold_enforce || return 1
    return 0
  }
  wait_for_rc_quiet() {
    : > "$_r4_sys/br0/brif/wl0.1"
    printf 'wait-quiet\n' >> "$_r4_trace"
    return 0
  }
  main || _r4_fail 'F1/F5/F13 healthy post-FORWARD-flush restart failed'
  grep -Fq 'delif:manager-post-restart:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F1 post-restart delif lacked verified protection'
  grep -Fq 'delif:manager-post-quiet:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F1 post-quiet delif lacked verified protection'
  ! grep -Fq 'delif:manager-post-shield' "$_r4_trace" || _r4_fail 'F1 redundant post-shield delif unexpectedly present'
  ! merv_dhcp_hold_rules_present 2>/dev/null || _r4_fail 'F13 healthy run did not release DHCP hold'
  _ln_inv=$(grep -n 'INFO:post-restart-restore-start' "$_r4_trace" 2>/dev/null || true)
  _ln_ev=$(grep -n 'delif:manager-post-restart:' "$_r4_trace" | head -n 1 | cut -d: -f1)
  _ln_qt=$(grep -n 'MERV_QT: re-armed' "$_r4_trace" | head -n 1 | cut -d: -f1)
  [ -n "$_ln_ev" ] && [ -n "$_ln_qt" ] && [ "$_ln_ev" -lt "$_ln_qt" ] || _r4_fail 'F5 post-quiet ordering mismatch'

  # F2: INPUT jump removed during restart
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() {
    : > "$_r4_ebt/chain.INPUT"
    : > "$_r4_sys/br0/brif/wl0.1"
    merv_dhcp_hold_enforce || return 1
  }
  main || _r4_fail 'F2 INPUT-jump-flush restart failed'
  grep -Fq 'delif:manager-post-restart:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F2 INPUT jump not restored before eviction'

  # F3: Complete MERV_QT chain removed during restart
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() {
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_ebt/chain.INPUT"
    rm -f "$_r4_ebt/chain.MERV_QT"
    : > "$_r4_sys/br0/brif/wl0.1"
    merv_dhcp_hold_enforce || return 1
  }
  main || _r4_fail 'F3 full-chain-removal restart failed'
  grep -Fq 'delif:manager-post-restart:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F3 MERV_QT chain not rebuilt before eviction'

  # F4: Changed VAP mapping following restart (wl0.1 -> wl2.2)
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() {
    printf 'wl2.2_ssid=Guests\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$_r4_nvram_file"
    mkdir -p "$_r4_sys/wl2.2"
    rm -rf "$_r4_sys/wl0.1" "$_r4_sys/br0/brif/wl0.1"
    : > "$_r4_sys/br0/brif/wl2.2"
    merv_dhcp_hold_enforce || return 1
  }
  main || _r4_fail 'F4 remapped post-restart VAP failed'
  grep -Fq 'delif:manager-post-restart:wl2.2:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F4 remapped wl2.2 evicted without updated MERV_QT rule'

  # F6a: Restoration failure inside post-restart helper prevents eviction and preserves DHCP hold
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() {
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_sys/br0/brif/wl0.1"
    merv_dhcp_hold_enforce || return 1
    printf '%s\n' '-I FORWARD -j MERV_QT' > "$_r4_fault_file"
  }
  if main; then _r4_fail 'F6a succeeded despite QT restoration failure'; fi
  ! grep -Fq 'delif:manager-post-restart' "$_r4_trace" || _r4_fail 'F6a performed post-restart eviction after restoration failure'
  ! grep -Fq 'lock-release' "$_r4_trace" || _r4_fail 'F6a reached lock/verified release after restoration failure'
  merv_dhcp_hold_rules_present || _r4_fail 'F6a did not retain DHCP hold'

  # F6b: merv_dhcp_hold_enforce failure inside restart_services aborts main before eviction
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() { : > "$_r4_sys/br0/brif/wl0.1"; return 1; }
  if main; then _r4_fail 'F6b succeeded despite restart_services failure'; fi
  ! grep -Fq 'evict-start:manager-post-restart' "$_r4_trace" || _r4_fail 'F6b evicted after restart_services failure'

  # F7: Exact verification failure prevents eviction (tamper FORWARD right before exact verify)
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  merv_l2_guard_verify_exact() {
    # Succeed during pre-mutation arming, fail on post-restart verify
    if grep -Fq 'cleanup' "$_r4_trace"; then return 1; fi
    merv_mac_shield_verify_exact && merv_qt_verify_exact
  }
  restart_services() { : > "$_r4_sys/br0/brif/wl0.1"; merv_dhcp_hold_enforce; }
  if main; then _r4_fail 'F7 succeeded despite exact verification failure'; fi
  ! grep -Fq 'evict-start:manager-post-restart' "$_r4_trace" || _r4_fail 'F7 evicted after exact verification failure'

  # F8: Coverage inconsistency prevents eviction
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  merv_manager_verify_active_protected() {
    if grep -Fq 'cleanup' "$_r4_trace"; then return 1; fi
    return 0
  }
  restart_services() { : > "$_r4_sys/br0/brif/wl0.1"; merv_dhcp_hold_enforce; }
  if main; then _r4_fail 'F8 succeeded despite post-restart coverage inconsistency'; fi
  ! grep -Fq 'evict-start:manager-post-restart' "$_r4_trace" || _r4_fail 'F8 evicted after coverage inconsistency'

  # F9a & F9b: Simulated flush between rc-quiet completion and manager-post-quiet eviction
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() { merv_dhcp_hold_enforce; }
  wait_for_rc_quiet() {
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_sys/br0/brif/wl0.1"
    printf 'wait-quiet-flushed\n' >> "$_r4_trace"
    return 0
  }
  main || _r4_fail 'F9a failed to recover from post-quiet FORWARD flush'
  grep -Fq 'delif:manager-post-quiet:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F9a post-quiet delif ran before restoration/verification'

  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() { merv_dhcp_hold_enforce; }
  wait_for_rc_quiet() {
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_sys/br0/brif/wl0.1"
    printf '%s\n' '-I FORWARD -j MERV_QT' > "$_r4_fault_file"
    return 0
  }
  if main; then _r4_fail 'F9b succeeded after post-quiet restoration failure'; fi
  ! grep -Fq 'evict-start:manager-post-quiet' "$_r4_trace" || _r4_fail 'F9b evicted post-quiet after restoration failure'

  # F10: Guarded settle (merv_guarded_sleep 2) failure prevents second binding pass
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  restart_services() { merv_dhcp_hold_enforce; }
  merv_guarded_sleep() { return 1; }
  bind_configured_ssids() { printf 'bind-call\n' >> "$_r4_trace"; merv_exact_bridge_membership wl0.1 50 || attach_to_bridge wl0.1 50 Guests; return 0; }
  if main; then _r4_fail 'F10 succeeded despite guarded settle failure'; fi
  [ "$(grep -Fc 'bind-call' "$_r4_trace")" -eq 1 ] || _r4_fail 'F10 reached second binding pass after settle failure'

  # F11 + F12: Real restart_services, safe_service_restart, run_service_with_timeout
  # AP mode (sw_mode=3), non-AP mode (sw_mode=1), confirmed guard failure (rc 86),
  # already-busy rc skip (rc 0), bounded timeout (rc 124), and nonzero service exit.
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  merv_dhcp_hold_acquire manager r4f11 '' >/dev/null || exit 1
  R4_SW_MODE=3; : > "$_r4_svc_trace"
  restart_services || _r4_fail 'F11 AP-mode restart_services failed'
  grep -Fq 'service:switch restart' "$_r4_svc_trace" || _r4_fail 'F11 AP mode did not invoke switch restart'
  ! grep -Fq 'service:restart_wireless' "$_r4_svc_trace" || _r4_fail 'F11 AP mode unexpectedly invoked restart_wireless'

  R4_SW_MODE=1; : > "$_r4_svc_trace"
  restart_services || _r4_fail 'F11 non-AP-mode restart_services failed'
  grep -Fq 'service:restart_wireless' "$_r4_svc_trace" || _r4_fail 'F11 non-AP mode did not invoke restart_wireless'
  grep -Fq 'service:switch restart' "$_r4_svc_trace" || _r4_fail 'F11 non-AP mode did not invoke switch restart'

  # F11: confirmed merv_guard_tick failure inside run_service_with_timeout aborts restart_services and main
  printf 'slow_guard_fail\n' > "$_r4_svc_mode"
  merv_guard_tick() { return 1; }
  if restart_services; then _r4_fail 'F11 restart_services ignored confirmed guard failure'; fi
  [ "$_MERV_SERVICE_GUARD_FAILED" -eq 1 ] || _r4_fail 'F11 did not set _MERV_SERVICE_GUARD_FAILED'
  if run_service_with_timeout "switch restart" 2; _grc=$?; [ "$_grc" -ne 86 ]; then
    _r4_fail "F11 run_service_with_timeout returned $_grc instead of 86 on guard failure"
  fi
  . "$BASE_DIR/settings/lib_mervqt.sh" # restore real merv_guard_tick if needed (already defined cleanly)
  eval "$(awk '/^merv_guard_tick\(\) \{/,/^}$/{print}' "$BASE_DIR/settings/lib_mervqt.sh")"

  # F12: bounded service timeout (rc 124), already-busy rc (rc 0), and non-zero exit (rc 2) tolerated
  printf 'slow_timeout\n' > "$_r4_svc_mode"
  run_service_with_timeout "switch restart" 1; _trc=$?
  [ "$_trc" -eq 124 ] || _r4_fail "F12 expected timeout rc=124, got $_trc"
  [ "$_MERV_SERVICE_GUARD_FAILED" -eq 0 ] || _r4_fail 'F12 service timeout falsely marked guard failed'
  # Exercise timeout inside real restart_services by shortening wait threshold only for test
  safe_service_restart() {
    _MERV_SERVICE_GUARD_FAILED=0
    if rc_queue_has "${2:-$1}" || rc_proc_busy "${2:-$1}"; then return 0; fi
    run_service_with_timeout "$1" 1
  }
  restart_services || _r4_fail 'F12 restart_services failed on tolerated timeout'
  printf 'nonzero\n' > "$_r4_svc_mode"
  restart_services || _r4_fail 'F12 restart_services failed on tolerated nonzero service exit'
  rc_queue_has() { return 0; }
  : > "$_r4_svc_trace"
  restart_services || _r4_fail 'F12 restart_services failed on already-busy rc skip'
  [ ! -s "$_r4_svc_trace" ] || _r4_fail 'F12 already-busy rc did not skip service execution'

  # F14: Original Issue #59 scenario (wl0.1 enabled + wl2.2 disabled on Guests VID 50)
  _r4_reset_env
  mkdir -p "$_r4_sys/wl2.2"
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\nwl2.2_ssid=Guests\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=0\n' > "$_r4_nvram_file"
  restart_services() { : > "$_r4_ebt/chain.FORWARD"; : > "$_r4_sys/br0/brif/wl0.1"; merv_dhcp_hold_enforce; }
  main || _r4_fail 'F14 Issue #59 main restart flow failed'
  grep -Fq 'delif:manager-post-restart:wl0.1:qt=0:mac=0:l2=0:dhcp=0:drop=present' "$_r4_trace" || _r4_fail 'F14 missing verified MERV_QT protection at post-restart eviction'
  ebt_chk=$(grep -F -- '-A MERV_QT -i wl2.2 --logical-in br0 -j DROP' "$_r4_ebt_trace" || true)
  [ -n "$ebt_chk" ] || _r4_fail 'F14 MERV_QT did not protect dormant wl2.2'
  ! grep -Fq 'wl:-i wl2.2' "$_r4_trace" || _r4_fail 'F14 APISO/bind touched disabled wl2.2'
  [ -e "$_r4_sys/br50/brif/wl0.1" ] || _r4_fail 'F14 wl0.1 not bound to br50'

  # F15: Unchanged-baseline comparison reproducing inherited eviction-before-protection defect
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  . "$_r4_ext/baseline_main.sh" || exit 1
  ebt_quarantine_ensure_expected_rules() { merv_qt_ensure_expected_rules; }
  merv_guarded_sleep() { return 0; }
  restart_services() {
    : > "$_r4_ebt/chain.FORWARD"
    : > "$_r4_sys/br0/brif/wl0.1"
    merv_dhcp_hold_enforce
  }
  main || _r4_fail 'F15 baseline main execution errored unexpectedly'
  grep -Fq 'delif:manager-post-restart:wl0.1:qt=1:' "$_r4_trace" || _r4_fail 'F15 baseline did not reproduce inherited qt=1 eviction-before-protection defect'

  # F16a: Mid-quiet VAP remap (wl0.1 -> wl2.2) across BOTH AP-mode (sw_mode=3)
  # and non-AP-mode (sw_mode=1) using real wait_for_rc_quiet + real redirected
  # merv_soft_evict_wl_from_br0. Must refresh once post-quiet (0 calls during wait),
  # verify MERV_QT for wl2.2 before post-quiet eviction, evict wl2.2 from br0,
  # bind wl2.2 to br50 in second pass, and pass final verification + release.
  for _f16_sw in 3 1; do
    _r4_reset_env
    R4_SW_MODE="$_f16_sw"; export R4_SW_MODE
    printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
    printf 'flush_forward_slow\n' > "$_r4_svc_mode"
    printf '0\n' > "$_r4_root/clock"
    . "$_r4_ext/wait_for_rc_quiet.sh" || exit 1
    . "$_r4_ext/soft_evict.redirected.sh" || exit 1
    merv_rc_quiet_now() {
      _clk=$(cat "$_r4_root/clock") || return 1
      _clk=$((_clk + 1))
      printf '%s\n' "$_clk" > "$_r4_root/clock" || return 1
      printf '%s\n' "$_clk"
    }
    merv_rc_quiet_sleep() {
      if [ ! -f "$_r4_root/remapped-during-quiet" ]; then
        _f16_nv_pre_remap=$(awk 'END{print NR+0}' "$R4_NVRAM_TRACE")
        printf 'wl2.2_ssid=Guests\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n' > "$_r4_nvram_file"
        rm -rf "$_r4_sys/wl0.1" "$_r4_sys/br0/brif/wl0.1"
        mkdir -p "$_r4_sys/wl2.2"
        : > "$_r4_sys/br0/brif/wl2.2"
        : > "$_r4_root/remapped-during-quiet"
        printf 'F16-remapped-sw%s-nvram=%s\n' "$_f16_sw" "$_f16_nv_pre_remap" >> "$_r4_trace"
      fi
      _f16_nv_in_quiet=$(awk 'END{print NR+0}' "$R4_NVRAM_TRACE")
      printf 'F16-quiet-sleep-nvram=%s\n' "$_f16_nv_in_quiet" >> "$_r4_trace"
      return 0
    }
    merv_managed_wl_ifaces() {
      _pairs=$(merv_iface_vid_list 2>/dev/null) || return 1
      if [ "${_sg_tag:-}" = "manager-post-quiet" ]; then
        _cached=$(printf '%s\n' "$_pairs" | tr '\n' ',')
        _current=$(awk -F= '/_ifname=/{print $2; exit}' "$_r4_nvram_file")
        if merv_qt_verify_exact >/dev/null 2>&1; then _qt_rc=0; else _qt_rc=$?; fi
        _qdump=$(ebtables -t filter -L MERV_QT --Lx 2>/dev/null || printf '')
        _new_drop=0
        printf '%s\n' "$_qdump" | grep -Fq -- '-A MERV_QT -i wl2.2 --logical-in br0 -j DROP' && _new_drop=1
        _stale_drop=0
        printf '%s\n' "$_qdump" | grep -Fq -- '-A MERV_QT -i wl0.1 --logical-in br0 -j DROP' && _stale_drop=1
        _br0_new=0; [ -e "$_r4_sys/br0/brif/wl2.2" ] && _br0_new=1
        printf 'F16-postquiet cached_pairs=%s current=%s qt_verify=%s new_drop=%s stale_drop=%s br0_new=%s\n' \
          "$_cached" "$_current" "$_qt_rc" "$_new_drop" "$_stale_drop" "$_br0_new" >> "$_r4_trace"
      fi
      [ -n "$_pairs" ] && printf '%s\n' "$_pairs" | awk '{print $1}' | grep -E '^(wl|ra|ath)[0-9].*\.[0-9]+$'
      return 0
    }
    main || _r4_fail "F16a sw_mode=$_f16_sw mid-quiet remap restart failed"
    grep -Fq 'F16-postquiet cached_pairs=wl2.2 50, current=wl2.2 qt_verify=0 new_drop=1 stale_drop=0 br0_new=1' "$_r4_trace" ||
      _r4_fail "F16a sw_mode=$_f16_sw did not have refreshed protected/QT state for wl2.2 at post-quiet eviction"
    grep -Fq 'brctl-delif:wl2.2' "$_r4_trace" || _r4_fail "F16a sw_mode=$_f16_sw did not evict remapped wl2.2 from br0"
    [ ! -e "$_r4_sys/br0/brif/wl2.2" ] || _r4_fail "F16a sw_mode=$_f16_sw left wl2.2 in br0"
    [ -e "$_r4_sys/br50/brif/wl2.2" ] || _r4_fail "F16a sw_mode=$_f16_sw second bind did not bind wl2.2 to br50"
    ! merv_dhcp_hold_rules_present 2>/dev/null || _r4_fail "F16a sw_mode=$_f16_sw did not release DHCP hold"
    # Verify 0 nvram acquisitions inside quiet ticks and exact bounded 4 acquisitions total
    grep -Fq "F16-remapped-sw${_f16_sw}-nvram=2" "$_r4_trace" || _r4_fail "F16a sw_mode=$_f16_sw unexpected pre-quiet nvram count"
    ! grep -E 'F16-quiet-sleep-nvram=([^2]|[0-9]{2,})' "$_r4_trace" || _r4_fail "F16a sw_mode=$_f16_sw performed nvram show inside quiet loop"
    _f16_total_nv=$(awk 'END{print NR+0}' "$R4_NVRAM_TRACE")
    [ "$_f16_total_nv" -eq 4 ] || _r4_fail "F16a sw_mode=$_f16_sw expected 4 bounded nvram acquisitions, got $_f16_total_nv"
  done

  # F16b: Failed post-quiet merv_iface_vid_cache_invalidate aborts before post-quiet
  # restoration, eviction, second binding, and verified release while retaining DHCP Hold.
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  . "$_r4_ext/wait_for_rc_quiet.sh" || exit 1
  . "$_r4_ext/soft_evict.redirected.sh" || exit 1
  . "$_r4_ext/real_invalidate.sh" || exit 1
  printf '0\n' > "$_r4_root/inv.count"
  printf '0\n' > "$_r4_root/clock"
  merv_rc_quiet_now() { _clk=$(cat "$_r4_root/clock"); _clk=$((_clk + 1)); printf '%s\n' "$_clk" > "$_r4_root/clock"; printf '%s\n' "$_clk"; }
  merv_rc_quiet_sleep() { return 0; }
  merv_iface_vid_cache_invalidate() {
    _ic=$(cat "$_r4_root/inv.count")
    _ic=$((_ic + 1))
    printf '%s\n' "$_ic" > "$_r4_root/inv.count"
    [ "$_ic" -eq 1 ] || return 1
    __real_merv_iface_vid_cache_invalidate
  }
  bind_configured_ssids() {
    printf 'bind-call\n' >> "$_r4_trace"
    merv_exact_bridge_membership wl0.1 50 || attach_to_bridge wl0.1 50 Guests
    return 0
  }
  if main; then _r4_fail 'F16b succeeded despite post-quiet cache invalidation failure'; fi
  grep -Fq 'Post-quiet iface-to-VID cache invalidation failed; aborting before post-quiet guard work' "$_r4_trace" ||
    _r4_fail 'F16b did not log post-quiet invalidation failure'
  ! grep -Fq 'Re-arming L2 shields post-restart_wireless' "$_r4_trace" || _r4_fail 'F16b reached post-quiet re-arm after invalidation failure'
  ! grep -Fq 'BR0 guard[manager-post-quiet]' "$_r4_trace" || _r4_fail 'F16b reached post-quiet eviction after invalidation failure'
  [ "$(grep -Fc 'bind-call' "$_r4_trace")" -eq 1 ] || _r4_fail 'F16b reached second binding after invalidation failure'
  ! grep -Fq 'lock-release' "$_r4_trace" || _r4_fail 'F16b released lock after invalidation failure'
  merv_dhcp_hold_rules_present || _r4_fail 'F16b did not retain DHCP hold'

  # F16c: Failed fresh inventory read after post-quiet invalidation fails closed
  # before post-quiet eviction, second binding, and verified release.
  _r4_reset_env
  printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
  . "$_r4_ext/wait_for_rc_quiet.sh" || exit 1
  . "$_r4_ext/soft_evict.redirected.sh" || exit 1
  printf '0\n' > "$_r4_root/clock"
  merv_rc_quiet_now() { _clk=$(cat "$_r4_root/clock"); _clk=$((_clk + 1)); printf '%s\n' "$_clk" > "$_r4_root/clock"; printf '%s\n' "$_clk"; }
  merv_rc_quiet_sleep() { : > "$R4_NVRAM_FAIL_FILE"; return 0; }
  bind_configured_ssids() {
    printf 'bind-call\n' >> "$_r4_trace"
    merv_exact_bridge_membership wl0.1 50 || attach_to_bridge wl0.1 50 Guests
    return 0
  }
  if main; then _r4_fail 'F16c succeeded despite fresh post-quiet inventory read failure'; fi
  ! grep -Fq 'BR0 guard[manager-post-quiet]' "$_r4_trace" || _r4_fail 'F16c reached post-quiet eviction after failed fresh inventory read'
  [ "$(grep -Fc 'bind-call' "$_r4_trace")" -eq 1 ] || _r4_fail 'F16c reached second binding after failed fresh inventory read'
  ! grep -Fq 'lock-release' "$_r4_trace" || _r4_fail 'F16c released lock after failed fresh inventory read'
  merv_dhcp_hold_rules_present || _r4_fail 'F16c did not retain DHCP hold'

  # F16d: Unchanged mapping across AP-mode and non-AP-mode keeps bounded 4 acquisitions
  # (0 during wait_for_rc_quiet) and succeeds cleanly.
  for _f16d_sw in 3 1; do
    _r4_reset_env
    R4_SW_MODE="$_f16d_sw"; export R4_SW_MODE
    printf 'wl0.1_ssid=Guests\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n' > "$_r4_nvram_file"
    . "$_r4_ext/wait_for_rc_quiet.sh" || exit 1
    . "$_r4_ext/soft_evict.redirected.sh" || exit 1
    printf '0\n' > "$_r4_root/clock"
    merv_rc_quiet_now() { _clk=$(cat "$_r4_root/clock"); _clk=$((_clk + 1)); printf '%s\n' "$_clk" > "$_r4_root/clock"; printf '%s\n' "$_clk"; }
    merv_rc_quiet_sleep() { printf 'F16d-quiet-nvram=%s\n' "$(awk 'END{print NR+0}' "$R4_NVRAM_TRACE")" >> "$_r4_trace"; return 0; }
    main || _r4_fail "F16d sw_mode=$_f16d_sw unchanged restart failed"
    ! grep -E 'F16d-quiet-nvram=([^2]|[0-9]{2,})' "$_r4_trace" || _r4_fail "F16d sw_mode=$_f16d_sw refreshed inventory inside quiet loop"
    _f16d_total_nv=$(awk 'END{print NR+0}' "$R4_NVRAM_TRACE")
    [ "$_f16d_total_nv" -eq 4 ] || _r4_fail "F16d sw_mode=$_f16d_sw expected 4 bounded acquisitions, got $_f16d_total_nv"
  done

  exit 0
); then
  case_pass "$_case_failures" 'Issue #59 R4 post-restart L2 ordering, status propagation, and baseline defect comparison'
else
  fail 'Issue #59 R4 post-restart L2 ordering, status propagation, and baseline defect comparison'
fi

if [ "$SYMLINK_TESTS_BLOCKED" -ne 0 ]; then
  _manager_executed=$MANAGER_CASES
  _manager_passed=$((_manager_executed - FAILURES))
  printf 'MANAGER_NVRAM_INVENTORY_CONTRACT_PARTIAL (%s executed: %s passed, %s failed; %s symlink cases blocked by harness)\n' \
    "$_manager_executed" "$_manager_passed" "$FAILURES" "$SYMLINK_BLOCKED_COUNT"
else
  printf 'MANAGER_NVRAM_INVENTORY_CONTRACT_%s (%s cases)\n' \
    "$( [ "$FAILURES" -eq 0 ] && printf OK || printf FAILED )" "$MANAGER_CASES"
fi
if [ "$FAILURES" -ne 0 ]; then
  printf '%s manager NVRAM contract assertion(s) failed\n' "$FAILURES" >&2
  exit 1
fi

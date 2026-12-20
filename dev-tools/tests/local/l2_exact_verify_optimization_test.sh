#!/bin/sh
# GROUP=VLAN MAC_SHIELD
# COLLISION=0
# Focused differential and fault-injection suite for R3-M2a exact L2
# verification optimization in settings/lib_mervqt.sh.
#
# Compares the pinned published HEAD implementation against the candidate
# implementation across both ebtables listing formats, fault injection,
# healthy fast-path non-mutation, repair behavior, consecutive independent
# observations, caller-state preservation, and repeated invocations.
#
# Optional environment:
#   MERV_TEST_AWK=busybox   Route awk calls through "busybox awk".
#   MERV_ORIG_REF=<commit>  Git ref for baseline comparison
#                           (default: 8abb4352792fe18f426b32174754154e68d4aae9).

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ORIG_REF="${MERV_ORIG_REF:-8abb4352792fe18f426b32174754154e68d4aae9}"
TEST_ROOT="/tmp/mervlan_tmp/selftest.l2-exact-verify-m2a.$$"
umask 077
mkdir -p "$TEST_ROOT" || exit 1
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

ORIG_LIB="$TEST_ROOT/lib_mervqt.orig.sh"
CAND_LIB="$BASE_DIR/settings/lib_mervqt.sh"

git -C "$BASE_DIR" show "${ORIG_REF}:settings/lib_mervqt.sh" > "$ORIG_LIB" 2>/dev/null || {
  printf 'FATAL: unable to extract %s:settings/lib_mervqt.sh\n' "$ORIG_REF" >&2
  exit 1
}

if [ "${MERV_TEST_AWK:-host}" = busybox ]; then
  awk() { busybox awk "$@"; }
fi

# Helper: run a shell snippet with a specific lib_mervqt.sh loaded in a clean subshell.
run_with_lib() {
  _rwl_lib="$1"
  _rwl_body="$2"
  (
    MERV_BASE="$BASE_DIR"
    MERV_MAC_CHAIN=MERV_MAC
    MERV_QT_CHAIN=MERV_QT
    MERV_MAC_DB_ACTIVE="$TEST_ROOT/mac.active.db"
    MERV_MAC_DB_JFFS="$TEST_ROOT/mac.jffs.db"
    MERV_MAC_OVERRIDE_DB="$TEST_ROOT/mac.override.db"
    MERV_MAC_SHIELD_DEBUG_FLAG="$TEST_ROOT/mac_shield_off"
    DRY_RUN=no
    LIB_MERVQT_LOADED=""
    LIB_IDENTITY_LOADED=1
    LIB_OWNER_LOCK_LOADED=1
    LIB_RADIO_LOADED=""
    export MERV_BASE MERV_MAC_CHAIN MERV_QT_CHAIN MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS MERV_MAC_OVERRIDE_DB MERV_MAC_SHIELD_DEBUG_FLAG DRY_RUN
    . "$_rwl_lib" || exit 99
    eval "$_rwl_body"
  )
}

# Differential helper: run identical setup/invocation on orig and cand, expect both
# to return expected_rc.
check_diff_rc() {
  _cdr_label="$1"
  _cdr_expected="$2"
  _cdr_body="$3"
  run_with_lib "$ORIG_LIB" "$_cdr_body"
  _cdr_orig_rc=$?
  run_with_lib "$CAND_LIB" "$_cdr_body"
  _cdr_cand_rc=$?
  if [ "$_cdr_orig_rc" -eq "$_cdr_expected" ] && [ "$_cdr_cand_rc" -eq "$_cdr_expected" ]; then
    pass "$_cdr_label (orig=$_cdr_orig_rc cand=$_cdr_cand_rc)"
  else
    fail "$_cdr_label (expected=$_cdr_expected orig=$_cdr_orig_rc cand=$_cdr_cand_rc)"
  fi
}

# Build canonical dumps in both traditional ("Bridge chain:") and restore ("--Lx") formats.
build_dump_traditional() {
  _bdt_mac_rules="$1"
  _bdt_qt_rules="$2"
  printf '%s\n' \
    'Bridge table: filter' \
    '' \
    'Bridge chain: INPUT, entries: 2, policy: ACCEPT' \
    '-j MERV_QT' \
    '-j MERV_MAC' \
    '' \
    'Bridge chain: FORWARD, entries: 2, policy: ACCEPT' \
    '-j MERV_QT' \
    '-j MERV_MAC' \
    '' \
    'Bridge chain: MERV_MAC, entries: 0, policy: RETURN'
  [ -n "$_bdt_mac_rules" ] && printf '%s\n' "$_bdt_mac_rules"
  printf '%s\n' \
    '' \
    'Bridge chain: MERV_QT, entries: 0, policy: RETURN'
  [ -n "$_bdt_qt_rules" ] && printf '%s\n' "$_bdt_qt_rules"
}

build_dump_restore() {
  _bdr_mac_rules="$1"
  _bdr_qt_rules="$2"
  printf '%s\n' \
    'ebtables -t filter -N MERV_MAC' \
    'ebtables -t filter -N MERV_QT' \
    'ebtables -t filter -A INPUT -j MERV_QT' \
    'ebtables -t filter -A INPUT -j MERV_MAC' \
    'ebtables -t filter -A FORWARD -j MERV_QT' \
    'ebtables -t filter -A FORWARD -j MERV_MAC'
  if [ -n "$_bdr_mac_rules" ]; then
    printf '%s\n' "$_bdr_mac_rules" | while IFS= read -r _r; do
      [ -n "$_r" ] && printf 'ebtables -t filter -A MERV_MAC %s \n' "$_r"
    done
  fi
  if [ -n "$_bdr_qt_rules" ]; then
    printf '%s\n' "$_bdr_qt_rules" | while IFS= read -r _r; do
      [ -n "$_r" ] && printf 'ebtables -t filter -A MERV_QT %s \n' "$_r"
    done
  fi
}

reset_state_files() {
  rm -f "$TEST_ROOT/mac.active.db" "$TEST_ROOT/mac.jffs.db" \
        "$TEST_ROOT/mac.override.db" "$TEST_ROOT/mac_shield_off"
}

# ---------------------------------------------------------------------------
# 1. Valid empty and populated chains in both formats (MAC, QT, combined)
# ---------------------------------------------------------------------------
for FMT in traditional restore; do
  reset_state_files
  printf '' > "$TEST_ROOT/mac.active.db"
  if [ "$FMT" = traditional ]; then
    D_EMPTY=$(build_dump_traditional "" "")
  else
    D_EMPTY=$(build_dump_restore "" "")
  fi
  export D_EMPTY

  check_diff_rc "[$FMT] valid empty MERV_MAC + empty MERV_QT" 0 '
    merv_iface_vid_list() { :; }
    merv_managed_eth_iface_vid_list() { :; }
    merv_l2_guard_verify_exact "$D_EMPTY"
  '

  # Populated: 3 MACs (including unpadded/uppercase octets in dump + mixed spaces),
  # 2 wireless + 2 managed Ethernet QT interfaces, plus VID=none/1 filtered out.
  printf '%s\n' \
    '1700000001 08:95:42:19:53:b2 wl0.1 100' \
    '1700000002 AA:BB:CC:DD:EE:0F wl1.2 200' \
    '1700000003 00:01:02:03:04:05 wl0.2 100' \
    > "$TEST_ROOT/mac.active.db"

  MAC_RULES=$(printf '%s\n%s\n%s' \
    '-s 8:95:42:19:53:B2   --logical-in br0 -j DROP' \
    '  -s aa:bb:cc:dd:ee:f --logical-in br0 -j DROP  ' \
    '-s 0:1:2:3:4:5 --logical-in br0 -j DROP')
  QT_RULES=$(printf '%s\n%s\n%s\n%s' \
    '-i wl0.1 --logical-in br0 -j DROP' \
    '-i wl1.2 --logical-in br0 -j DROP' \
    '-i eth1 --logical-in br0 -j DROP' \
    '-i lan_mapped --logical-in br0 -j DROP')
  if [ "$FMT" = traditional ]; then
    D_POP=$(build_dump_traditional "$MAC_RULES" "$QT_RULES")
  else
    D_POP=$(build_dump_restore "$MAC_RULES" "$QT_RULES")
  fi
  export D_POP

  check_diff_rc "[$FMT] valid populated MAC (unpadded/upper/ws) + mixed wl/eth QT" 0 '
    merv_iface_vid_list() { printf "wl0.1 100\nwl1.2 200\nwl0.3 none\nwl0.4 1\n"; }
    merv_managed_eth_iface_vid_list() { printf "eth1 100\nlan_mapped 200\n"; }
    merv_l2_guard_verify_exact "$D_POP"
  '

  # Traditional format with -A prefix + policy/num headers inside chain
  if [ "$FMT" = traditional ]; then
    D_TRAD_EXTRA=$(printf '%s\n' \
      'Bridge table: filter' \
      'Bridge chain: INPUT, entries: 1, policy: ACCEPT' \
      '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 1, policy: ACCEPT' \
      '-j MERV_MAC' \
      'Bridge chain: MERV_MAC, entries: 3, policy: RETURN' \
      'policy: RETURN' \
      '-P MERV_MAC RETURN' \
      'num rule' \
      '-A MERV_MAC   -s 8:95:42:19:53:b2 --logical-in br0 -j DROP' \
      '-A MERV_MAC -s aa:bb:cc:dd:ee:f --logical-in br0 -j DROP' \
      '	-s 0:1:2:3:4:5	--logical-in	br0	-j	DROP	')
    export D_TRAD_EXTRA
    check_diff_rc "[traditional] -A prefix, policy/num skip, tab normalization" 0 '
      merv_mac_shield_verify_exact "$D_TRAD_EXTRA"
    '
  fi

  # Source/destination alias canonicalization via merv_ebtables_rule_count_exact
  # and direct _merv_ebtables_verify_chain_exact (candidate)
  if [ "$FMT" = traditional ]; then
    D_ALIAS=$(build_dump_traditional \
      '--mac-source 8:A:b:0C:d:E --mac-destination 0:1:2:3:4:5 --logical-in br0 -j DROP' \
      '')
  else
    D_ALIAS=$(build_dump_restore \
      '--mac-source 8:A:b:0C:d:E --mac-destination 0:1:2:3:4:5 --logical-in br0 -j DROP' \
      '')
  fi
  export D_ALIAS
  check_diff_rc "[$FMT] mac-source/mac-destination alias canonicalization" 0 '
    [ "$(merv_ebtables_rule_count_exact "$D_ALIAS" MERV_MAC "--mac-source 08:0a:0b:0c:0d:0e --mac-destination 00:01:02:03:04:05 --logical-in br0 -j DROP")" = 1 ]
  '
  if run_with_lib "$CAND_LIB" '
    _merv_ebtables_verify_chain_exact "$D_ALIAS" MERV_MAC \
      "--mac-source 08:0a:0b:0c:0d:0e --mac-destination 00:01:02:03:04:05 --logical-in br0 -j DROP" 1
  '; then
    pass "[$FMT] consolidated verifier canonicalizes --mac-source/--mac-destination aliases"
  else
    fail "[$FMT] consolidated verifier canonicalizes --mac-source/--mac-destination aliases"
  fi
done

# ---------------------------------------------------------------------------
# 2. Missing and duplicate chain declarations & parent jumps (both formats)
# ---------------------------------------------------------------------------
reset_state_files
printf '' > "$TEST_ROOT/mac.active.db"

for FMT in traditional restore; do
  if [ "$FMT" = traditional ]; then
    D_NO_CHAIN=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 1, policy: ACCEPT' '-j MERV_MAC')
    D_DUP_CHAIN=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN')
    D_NO_FWD=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN')
    D_NO_IN=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 0, policy: ACCEPT' \
      'Bridge chain: FORWARD, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN')
    D_DUP_FWD=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 2, policy: ACCEPT' '-j MERV_MAC' '-j MERV_MAC' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN')
    D_DUP_IN=$(printf '%s\n' \
      'Bridge chain: INPUT, entries: 2, policy: ACCEPT' '-j MERV_MAC' '-j MERV_MAC' \
      'Bridge chain: FORWARD, entries: 1, policy: ACCEPT' '-j MERV_MAC' \
      'Bridge chain: MERV_MAC, entries: 0, policy: RETURN')
  else
    D_NO_CHAIN=$(printf '%s\n' \
      'ebtables -t filter -A INPUT -j MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC')
    D_DUP_CHAIN=$(printf '%s\n' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -A INPUT -j MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC')
    D_NO_FWD=$(printf '%s\n' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -A INPUT -j MERV_MAC')
    D_NO_IN=$(printf '%s\n' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC')
    D_DUP_FWD=$(printf '%s\n' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -A INPUT -j MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC')
    D_DUP_IN=$(printf '%s\n' \
      'ebtables -t filter -N MERV_MAC' \
      'ebtables -t filter -A INPUT -j MERV_MAC' \
      'ebtables -t filter -A INPUT -j MERV_MAC' \
      'ebtables -t filter -A FORWARD -j MERV_MAC')
  fi
  export D_NO_CHAIN D_DUP_CHAIN D_NO_FWD D_NO_IN D_DUP_FWD D_DUP_IN

  check_diff_rc "[$FMT] missing chain declaration rejected" 1 'merv_mac_shield_verify_exact "$D_NO_CHAIN"'
  check_diff_rc "[$FMT] duplicate chain declaration rejected" 1 'merv_mac_shield_verify_exact "$D_DUP_CHAIN"'
  check_diff_rc "[$FMT] missing FORWARD parent jump rejected" 1 'merv_mac_shield_verify_exact "$D_NO_FWD"'
  check_diff_rc "[$FMT] missing INPUT parent jump rejected" 1 'merv_mac_shield_verify_exact "$D_NO_IN"'
  check_diff_rc "[$FMT] duplicate FORWARD parent jump rejected" 1 'merv_mac_shield_verify_exact "$D_DUP_FWD"'
  check_diff_rc "[$FMT] duplicate INPUT parent jump rejected" 1 'merv_mac_shield_verify_exact "$D_DUP_IN"'
  check_diff_rc "[$FMT] verify_parent_jumps rejects duplicate chain" 1 'merv_ebtables_verify_parent_jumps "$D_DUP_CHAIN" MERV_MAC'
  check_diff_rc "[$FMT] verify_parent_jumps rejects duplicate INPUT" 1 'merv_ebtables_verify_parent_jumps "$D_DUP_IN" MERV_MAC'
done

# ---------------------------------------------------------------------------
# 3. Missing, duplicated, incorrect, unexpected child rules & token exactness
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' \
  '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' \
  '1700000002 aa:bb:cc:dd:ee:02 wl0.1 100' \
  > "$TEST_ROOT/mac.active.db"

for FMT in traditional restore; do
  if [ "$FMT" = traditional ]; then
    mkdump() { build_dump_traditional "$1" "$2"; }
  else
    mkdump() { build_dump_restore "$1" "$2"; }
  fi

  D_MISS=$(mkdump '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '')
  D_DUP=$(mkdump "$(printf '%s\n%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j DROP')" '')
  D_UNEXP=$(mkdump "$(printf '%s\n%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:99 --logical-in br0 -j DROP')" '')
  D_WRONG_MAC=$(mkdump "$(printf '%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:ff --logical-in br0 -j DROP')" '')
  D_WRONG_BR=$(mkdump "$(printf '%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br1 -j DROP')" '')
  D_WRONG_ACT=$(mkdump "$(printf '%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j ACCEPT')" '')
  D_WRONG_ORDER=$(mkdump "$(printf '%s\n%s' \
    '--logical-in br0 -s aa:bb:cc:dd:ee:01 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j DROP')" '')
  D_EXTRA_TOK=$(mkdump "$(printf '%s\n%s' \
    '-s aa:bb:cc:dd:ee:01 --logical-in br0 -p IPv4 -j DROP' \
    '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j DROP')" '')
  D_QT_WRONG_IF=$(mkdump '' '-i wl0.2 --logical-in br0 -j DROP')
  D_QT_WRONG_BR=$(mkdump '' '-i wl0.1 --logical-in br50 -j DROP')
  D_QT_WRONG_ACT=$(mkdump '' '-i wl0.1 --logical-in br0 -j RETURN')
  D_QT_SUBSTR=$(mkdump '' '-i wl0.10 --logical-in br0 -j DROP')
  export D_MISS D_DUP D_UNEXP D_WRONG_MAC D_WRONG_BR D_WRONG_ACT D_WRONG_ORDER D_EXTRA_TOK \
         D_QT_WRONG_IF D_QT_WRONG_BR D_QT_WRONG_ACT D_QT_SUBSTR

  check_diff_rc "[$FMT] missing MAC child rule rejected" 1 'merv_mac_shield_verify_exact "$D_MISS"'
  check_diff_rc "[$FMT] duplicate MAC child rule rejected" 1 'merv_mac_shield_verify_exact "$D_DUP"'
  check_diff_rc "[$FMT] unexpected MAC child rule rejected" 1 'merv_mac_shield_verify_exact "$D_UNEXP"'
  check_diff_rc "[$FMT] wrong MAC rejected" 1 'merv_mac_shield_verify_exact "$D_WRONG_MAC"'
  check_diff_rc "[$FMT] wrong logical bridge rejected (MAC)" 1 'merv_mac_shield_verify_exact "$D_WRONG_BR"'
  check_diff_rc "[$FMT] wrong action ACCEPT rejected (MAC)" 1 'merv_mac_shield_verify_exact "$D_WRONG_ACT"'
  check_diff_rc "[$FMT] reordered rule tokens rejected (MAC)" 1 'merv_mac_shield_verify_exact "$D_WRONG_ORDER"'
  check_diff_rc "[$FMT] extra token in rule rejected (MAC)" 1 'merv_mac_shield_verify_exact "$D_EXTRA_TOK"'
  check_diff_rc "[$FMT] wrong interface rejected (QT)" 1 '
    merv_iface_vid_list() { printf "wl0.1 100\n"; }
    merv_qt_verify_exact "$D_QT_WRONG_IF"
  '
  check_diff_rc "[$FMT] wrong logical bridge rejected (QT)" 1 '
    merv_iface_vid_list() { printf "wl0.1 100\n"; }
    merv_qt_verify_exact "$D_QT_WRONG_BR"
  '
  check_diff_rc "[$FMT] wrong action RETURN rejected (QT)" 1 '
    merv_iface_vid_list() { printf "wl0.1 100\n"; }
    merv_qt_verify_exact "$D_QT_WRONG_ACT"
  '
  check_diff_rc "[$FMT] substring interface wl0.10 != wl0.1 rejected (QT)" 1 '
    merv_iface_vid_list() { printf "wl0.1 100\n"; }
    merv_qt_verify_exact "$D_QT_SUBSTR"
  '
done

# ---------------------------------------------------------------------------
# 4. MAC override exclusions and DB path selection (active vs JFFS fallback)
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' \
  '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' \
  '1700000002 AA:BB:CC:DD:EE:02 wl0.1 100' \
  > "$TEST_ROOT/mac.jffs.db"
printf '%s\n' '# comment' '' 'aa:bb:cc:dd:ee:02' > "$TEST_ROOT/mac.override.db"

D_OVR_OK=$(build_dump_restore '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '')
D_OVR_STALE=$(build_dump_restore "$(printf '%s\n%s' \
  '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
  '-s aa:bb:cc:dd:ee:02 --logical-in br0 -j DROP')" '')
export D_OVR_OK D_OVR_STALE

check_diff_rc "JFFS fallback DB + override excludes overridden MAC (case-insensitive)" 0 \
  'merv_mac_shield_verify_exact "$D_OVR_OK"'
check_diff_rc "Override rejects chain still carrying overridden MAC rule" 1 \
  'merv_mac_shield_verify_exact "$D_OVR_STALE"'

# Active DB takes precedence over JFFS DB
printf '%s\n' '1700000003 11:22:33:44:55:66 wl0.1 100' > "$TEST_ROOT/mac.active.db"
D_ACT=$(build_dump_restore '-s 11:22:33:44:55:66 --logical-in br0 -j DROP' '')
export D_ACT
check_diff_rc "Active DB selected ahead of JFFS fallback DB" 0 \
  'merv_mac_shield_verify_exact "$D_ACT"'
check_diff_rc "Active DB rejects stale JFFS-only rule" 1 \
  'merv_mac_shield_verify_exact "$D_OVR_OK"'

# ---------------------------------------------------------------------------
# 5. Duplicate expected rule identities (INCLUDING pre-existing defect proof)
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' \
  '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' \
  '1700000002 AA:BB:CC:DD:EE:01 wl0.1 100' \
  > "$TEST_ROOT/mac.active.db"

D_DUPEXP_ONE=$(build_dump_restore '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '')
D_DUPEXP_TWO=$(build_dump_restore "$(printf '%s\n%s' \
  '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
  '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP')" '')
D_DUPEXP_ROGUE=$(build_dump_restore "$(printf '%s\n%s' \
  '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' \
  '-s de:ad:be:ef:00:01 --logical-in br0 -j DROP')" \
  "$(printf '%s\n%s' \
  '-i wl0.1 --logical-in br0 -j DROP' \
  '-i rogue0 --logical-in br0 -j DROP')")
export D_DUPEXP_ONE D_DUPEXP_TWO D_DUPEXP_ROGUE

check_diff_rc "Duplicate expected MAC with 1 rule rejected" 1 'merv_mac_shield_verify_exact "$D_DUPEXP_ONE"'
check_diff_rc "Duplicate expected MAC with 2 duplicate rules rejected" 1 'merv_mac_shield_verify_exact "$D_DUPEXP_TWO"'

# Pre-existing defect verification: duplicate expected identity + 1 rogue rule!
run_with_lib "$ORIG_LIB" 'merv_mac_shield_verify_exact "$D_DUPEXP_ROGUE"'
_orig_mac_dup_rc=$?
run_with_lib "$CAND_LIB" 'merv_mac_shield_verify_exact "$D_DUPEXP_ROGUE"'
_cand_mac_dup_rc=$?
if [ "$_orig_mac_dup_rc" -eq 0 ] && [ "$_cand_mac_dup_rc" -eq 1 ]; then
  pass "PRE-EXISTING DEFECT CLOSED (MAC): duplicate expected MAC + rogue rule (orig=0 false-healthy, cand=1 rejected)"
else
  fail "Unexpected duplicate-expected+rogue MAC result (orig=$_orig_mac_dup_rc cand=$_cand_mac_dup_rc)"
fi

run_with_lib "$ORIG_LIB" '
  merv_iface_vid_list() { printf "wl0.1 100\nwl0.1 100\n"; }
  merv_qt_verify_exact "$D_DUPEXP_ROGUE"
'
_orig_qt_dup_rc=$?
run_with_lib "$CAND_LIB" '
  merv_iface_vid_list() { printf "wl0.1 100\nwl0.1 100\n"; }
  merv_qt_verify_exact "$D_DUPEXP_ROGUE"
'
_cand_qt_dup_rc=$?
if [ "$_orig_qt_dup_rc" -eq 0 ] && [ "$_cand_qt_dup_rc" -eq 1 ]; then
  pass "PRE-EXISTING DEFECT CLOSED (QT): duplicate expected iface + rogue rule (orig=0 false-healthy, cand=1 rejected)"
else
  fail "Unexpected duplicate-expected+rogue QT result (orig=$_orig_qt_dup_rc cand=$_cand_qt_dup_rc)"
fi

# ---------------------------------------------------------------------------
# 6. Invalid MAC database records & read errors
# ---------------------------------------------------------------------------
D_ONE_MAC=$(build_dump_restore '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '')
D_ZERO_MAC=$(build_dump_restore '' '')
export D_ONE_MAC D_ZERO_MAC

for BAD_CASE in \
  'badts:abc aa:bb:cc:dd:ee:01 wl0.1 100' \
  'badmac:1700000001 zz:bb:cc:dd:ee:01 wl0.1 100' \
  'shortmac:1700000001 8:bb:cc:dd:ee:01 wl0.1 100' \
  'badif:1700000001 aa:bb:cc:dd:ee:01 eth0 100' \
  'baseradio:1700000001 aa:bb:cc:dd:ee:01 wl0 100' \
  'vid1:1700000001 aa:bb:cc:dd:ee:01 wl0.1 1' \
  'vid4095:1700000001 aa:bb:cc:dd:ee:01 wl0.1 4095' \
  'missingvid:1700000001 aa:bb:cc:dd:ee:01 wl0.1' \
  'extratok:1700000001 aa:bb:cc:dd:ee:01 wl0.1 100 extra'; do
  _tag=${BAD_CASE%%:*}
  _rec=${BAD_CASE#*:}
  reset_state_files
  printf '%s\n' "$_rec" > "$TEST_ROOT/mac.active.db"
  check_diff_rc "Invalid MAC DB record rejected ($_tag)" 1 'merv_mac_shield_verify_exact "$D_ONE_MAC"'
done

# Non-newline-terminated corrupted last record: candidate must fail closed
reset_state_files
printf '1700000001 badmac wl0.1 100' > "$TEST_ROOT/mac.active.db"
if run_with_lib "$CAND_LIB" 'merv_mac_shield_verify_exact "$D_ZERO_MAC"'; then
  fail "Candidate accepted non-newline-terminated corrupted MAC DB record"
else
  pass "Candidate rejects non-newline-terminated corrupted MAC DB record"
fi

# Unreadable/missing DB path returned by merv_mac_best_db: candidate must fail closed
if run_with_lib "$CAND_LIB" '
  merv_mac_best_db() { printf "%s" "$TEST_ROOT/nonexistent.db"; return 0; }
  merv_mac_shield_verify_exact "$D_ZERO_MAC"
'; then
  fail "Candidate accepted unreadable/missing MAC DB path"
else
  pass "Candidate rejects unreadable/missing MAC DB path"
fi

# ---------------------------------------------------------------------------
# 7. Expected-state acquisition failures, dump failures, AWK fault injection
# ---------------------------------------------------------------------------
check_diff_rc "QT rejects merv_iface_vid_list failure" 1 '
  merv_iface_vid_list() { return 1; }
  merv_qt_verify_exact "$D_ZERO_MAC"
'
check_diff_rc "QT rejects merv_managed_eth_iface_vid_list failure" 1 '
  merv_iface_vid_list() { :; }
  merv_managed_eth_iface_vid_list() { return 1; }
  merv_qt_verify_exact "$D_ZERO_MAC"
'
check_diff_rc "QT rejects missing wireless provider" 1 '
  unset -f merv_iface_vid_list merv_mac_build_expected_iface_vid 2>/dev/null || :
  merv_qt_verify_exact "$D_ZERO_MAC"
'
check_diff_rc "QT rejects invalid managed interface name" 1 '
  merv_iface_vid_list() { printf "wl0.1;evil 100\n"; }
  merv_qt_verify_exact "$D_ZERO_MAC"
'

# Empty, failed, and malformed dump acquisition
check_diff_rc "Failed _merv_ebtables_get_dump rejected (MAC)" 1 '
  _merv_ebtables_get_dump() { return 4; }
  merv_mac_shield_verify_exact
'
check_diff_rc "Failed _merv_ebtables_get_dump rejected (QT)" 1 '
  _merv_ebtables_get_dump() { return 4; }
  merv_iface_vid_list() { :; }
  merv_qt_verify_exact
'
check_diff_rc "Empty dump from _merv_ebtables_get_dump rejected (MAC)" 1 '
  _merv_ebtables_get_dump() { printf ""; return 0; }
  merv_mac_shield_verify_exact
'
check_diff_rc "Malformed garbage dump rejected (MAC)" 1 '
  merv_mac_shield_verify_exact "not an ebtables dump at all"
'
check_diff_rc "Malformed garbage dump rejected (QT)" 1 '
  merv_iface_vid_list() { :; }
  merv_qt_verify_exact "not an ebtables dump at all"
'

# AWK fault injection via native-compatible shell function wrapper
reset_state_files
printf '' > "$TEST_ROOT/mac.active.db"
check_diff_rc "AWK execution failure fails closed (MAC)" 1 '
  awk() { return 127; }
  merv_mac_shield_verify_exact "$D_ZERO_MAC"
'
check_diff_rc "AWK execution failure fails closed (QT)" 1 '
  awk() { return 127; }
  merv_iface_vid_list() { :; }
  merv_qt_verify_exact "$D_ZERO_MAC"
'

# ---------------------------------------------------------------------------
# 8. Development-disabled MAC Shield & DRY_RUN behavior
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' > "$TEST_ROOT/mac.active.db"
printf '' > "$TEST_ROOT/mac_shield_off"

check_diff_rc "Debug-disabled MAC Shield accepts empty MERV_MAC chain with valid jumps" 0 \
  'merv_mac_shield_verify_exact "$D_ZERO_MAC"'
check_diff_rc "Debug-disabled MAC Shield rejects populated MERV_MAC chain" 1 \
  'merv_mac_shield_verify_exact "$D_ONE_MAC"'
check_diff_rc "Debug-disabled MAC Shield rejects missing parent jumps" 1 \
  'merv_mac_shield_verify_exact "$D_NO_FWD"'
rm -f "$TEST_ROOT/mac_shield_off"

check_diff_rc "DRY_RUN=yes skips dump acquisition and returns 0 (MAC+QT)" 0 '
  DRY_RUN=yes
  _merv_ebtables_get_dump() { exit 42; }
  merv_l2_guard_verify_exact
'

# ---------------------------------------------------------------------------
# 9. Consecutive independent observations (no cross-observation caching)
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' > "$TEST_ROOT/mac.active.db"
D_OBS_GOOD=$(build_dump_restore '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '-i wl0.1 --logical-in br0 -j DROP')
D_OBS_BAD_MAC=$(build_dump_restore '' '-i wl0.1 --logical-in br0 -j DROP')
D_OBS_BAD_QT=$(build_dump_restore '-s aa:bb:cc:dd:ee:01 --logical-in br0 -j DROP' '')
export D_OBS_GOOD D_OBS_BAD_MAC D_OBS_BAD_QT

check_diff_rc "Consecutive independent observations detect newly introduced MAC defect" 0 '
  _seq_file="$TEST_ROOT/obs_mac.seq"
  printf "0\n" > "$_seq_file"
  _merv_ebtables_get_dump() {
    _n=$(cat "$_seq_file")
    _n=$((_n + 1))
    printf "%s\n" "$_n" > "$_seq_file"
    if [ "$_n" -eq 1 ]; then
      printf "%s\n" "$D_OBS_GOOD"
    else
      printf "%s\n" "$D_OBS_BAD_MAC"
    fi
  }
  merv_mac_shield_verify_exact || exit 1
  if merv_mac_shield_verify_exact; then exit 1; fi
  [ "$(cat "$_seq_file")" = 2 ]
'

check_diff_rc "Consecutive independent observations detect newly introduced QT defect" 0 '
  _seq_file="$TEST_ROOT/obs_qt.seq"
  printf "0\n" > "$_seq_file"
  merv_iface_vid_list() { printf "wl0.1 100\n"; }
  _merv_ebtables_get_dump() {
    _n=$(cat "$_seq_file")
    _n=$((_n + 1))
    printf "%s\n" "$_n" > "$_seq_file"
    if [ "$_n" -eq 1 ]; then
      printf "%s\n" "$D_OBS_GOOD"
    else
      printf "%s\n" "$D_OBS_BAD_QT"
    fi
  }
  merv_qt_verify_exact || exit 1
  if merv_qt_verify_exact; then exit 1; fi
  [ "$(cat "$_seq_file")" = 2 ]
'

# ---------------------------------------------------------------------------
# 10. Healthy fast path does NOT mutate firewall; unhealthy triggers repair
# ---------------------------------------------------------------------------
reset_state_files
printf '%s\n' '1700000001 aa:bb:cc:dd:ee:01 wl0.1 100' > "$TEST_ROOT/mac.active.db"

if run_with_lib "$CAND_LIB" '
  _mut_log="$TEST_ROOT/fastpath.mut"
  _dump_cnt="$TEST_ROOT/fastpath.dumps"
  _awk_cnt="$TEST_ROOT/fastpath.awk"
  printf "" > "$_mut_log"
  printf "" > "$_dump_cnt"
  printf "" > "$_awk_cnt"
  mervqt_has_ebtables() { return 0; }
  merv_iface_vid_list() { printf "wl0.1 100\n"; }
  merv_managed_eth_iface_vid_list() { :; }
  merv_dhcp_hold_restore_if_active() { return 0; }
  awk() {
    printf "1\n" >> "$_awk_cnt"
    if [ "${MERV_TEST_AWK:-host}" = busybox ]; then
      busybox awk "$@"
    else
      /usr/bin/awk "$@"
    fi
  }
  ebtables() {
    case "$*" in
      *" -L --Lx")
        printf "1\n" >> "$_dump_cnt"
        printf "%s\n" "$D_OBS_GOOD"
        return 0
        ;;
      *)
        printf "%s\n" "$*" >> "$_mut_log"
        return 1
        ;;
    esac
  }
  merv_guard_tick || exit 1
  [ ! -s "$_mut_log" ] || exit 2
  [ "$(wc -l < "$_dump_cnt" | tr -d " ")" = 1 ] || exit 3
  [ "$(wc -l < "$_awk_cnt" | tr -d " ")" = 2 ] || exit 4
'; then
  pass "Healthy merv_guard_tick fast path performs 0 mutations, 1 ebtables dump, 2 AWK calls total"
else
  fail "Healthy merv_guard_tick fast path violated mutation/dump/AWK contract (rc=$?)"
fi

# Unhealthy state triggers exact restoration for both QT and MAC
if run_with_lib "$CAND_LIB" '
  _state="$TEST_ROOT/repair.state"
  _qt_fixed="$TEST_ROOT/repair.qtfixed"
  _ops="$TEST_ROOT/repair.ops"
  printf "broken\n" > "$_state"
  printf "0\n" > "$_qt_fixed"
  printf "" > "$_ops"
  mervqt_has_ebtables() { return 0; }
  merv_iface_vid_list() { printf "wl0.1 100\n"; }
  merv_managed_eth_iface_vid_list() { :; }
  merv_dhcp_hold_restore_if_active() { return 0; }
  merv_qt_ensure_expected_rules() {
    printf "qt_repair\n" >> "$_ops"
    printf "1\n" > "$_qt_fixed"
    return 0
  }
  ebt_mac_shield_init_and_apply() {
    printf "mac_repair:%s\n" "$1" >> "$_ops"
    printf "repaired\n" > "$_state"
    return 0
  }
  ebtables() {
    case "$*" in
      *" -L --Lx")
        if [ "$(cat "$_state")" = repaired ]; then
          printf "%s\n" "$D_OBS_GOOD"
        elif [ "$(cat "$_qt_fixed")" = 1 ]; then
          printf "%s\n" "$D_OBS_BAD_MAC"
        else
          printf "%s\n" "$D_ZERO_MAC"
        fi
        return 0
        ;;
    esac
    return 1
  }
  merv_guard_tick || exit 1
  grep -Fq "qt_repair" "$_ops" || exit 2
  grep -Fq "mac_repair:$TEST_ROOT/mac.active.db" "$_ops" || exit 3
'; then
  pass "Unhealthy merv_guard_tick invokes QT and MAC restoration and re-verifies post-repair"
else
  fail "Unhealthy merv_guard_tick restoration path failed (rc=$?)"
fi

# ---------------------------------------------------------------------------
# 11. Caller-state preservation and repeated invocation (populated -> empty -> populated)
# ---------------------------------------------------------------------------
if run_with_lib "$CAND_LIB" '
  _outer_ifs="$IFS"
  set -- alpha beta gamma
  _outer_var="keep_me"

  # Call 1: populated
  printf "%s\n" "1700000001 aa:bb:cc:dd:ee:01 wl0.1 100" > "$TEST_ROOT/mac.active.db"
  merv_iface_vid_list() { printf "wl0.1 100\n"; }
  merv_managed_eth_iface_vid_list() { :; }
  merv_l2_guard_verify_exact "$D_OBS_GOOD" || exit 11

  # Call 2: empty (must not leak rules from Call 1)
  printf "" > "$TEST_ROOT/mac.active.db"
  merv_iface_vid_list() { :; }
  merv_l2_guard_verify_exact "$D_ZERO_MAC" || exit 12

  # Call 3: populated again
  printf "%s\n" "1700000001 aa:bb:cc:dd:ee:01 wl0.1 100" > "$TEST_ROOT/mac.active.db"
  merv_iface_vid_list() { printf "wl0.1 100\n"; }
  merv_l2_guard_verify_exact "$D_OBS_GOOD" || exit 13

  [ "$IFS" = "$_outer_ifs" ] || exit 21
  [ "$#" -eq 3 ] && [ "$1" = alpha ] && [ "$2" = beta ] && [ "$3" = gamma ] || exit 22
  [ "$_outer_var" = keep_me ] || exit 23
'; then
  pass "Caller-state preservation (IFS, positional args, vars) and repeated invocations verified"
else
  fail "Caller-state preservation or repeated invocation failed (rc=$?)"
fi

printf 'SUMMARY: pass=%d fail=%d awk=%s\n' "$PASS_COUNT" "$FAIL_COUNT" "${MERV_TEST_AWK:-host}"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
printf 'L2_EXACT_VERIFY_OPTIMIZATION_TEST_OK\n'

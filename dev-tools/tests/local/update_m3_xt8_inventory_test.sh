#!/bin/sh
# Native XT8 listing grammar with representative MACs and managed interfaces.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d /tmp/mervlan-xt8-inventory.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
update=$repo/functions/update_mervlan.sh
recover=$repo/functions/mervlan_recover.sh
for source in "$update" "$recover"; do
  sed -n '/^_merv_combined_inventory() {$/,/^}$/p;
    /^_merv_combined_parent_jumps() {$/,/^}$/p;
    /^_merv_combined_chain_absent() {$/,/^}$/p' "$source" >"$root/${source##*/}"
done
cmp -s "$root/${update##*/}" "$root/${recover##*/}"
. "$root/${update##*/}"
sed -n '/^_rr_dump=\$(_merv_combined_inventory)/,/^_rr_authority && _rr_hold_clear /p' "$recover" |
  sed '$d' >"$root/original"
sed -n '/^_rr_dump=\$(_merv_combined_inventory)/,/^M3_TARGET_VERIFY$/p' "$update" |
  sed '$d' >"$root/target"
sed -n '/^update_m3_teardown_postconditions() {$/,/^}$/p' "$update" >"$root/teardown"
[ -s "$root/original" ] && [ -s "$root/target" ] && [ -s "$root/teardown" ]
. "$root/teardown"

MERV_BASE=$repo
MERV_MAC_CHAIN=MERV_MAC MERV_QT_CHAIN=MERV_QT
. "$repo/settings/lib_mervqt.sh"
DRY_RUN=no
db=$root/mac.db
merv_mac_best_db() { printf '%s\n' "$db"; }
merv_mac_shield_debug_disabled() { return 1; }
mervqt_override_list_read() { return 0; }
merv_iface_vid_list() { printf '%s\n' 'wl0.1 10' 'wl1.1 10' 'wl2.1 10'; }
merv_managed_eth_iface_vid_list() { printf '%s\n' 'eth4 10'; }

ebtables() {
  case "$*" in
    '-t filter -L') view=std ;;
    '-t filter -L --Lx') view=lx ;;
    *) exit 99 ;;
  esac
  cat "$root/$view" && [ ! -e "$root/$view.fail" ]
}
_rr_fail() { printf '%s\n' "$1" >&2; exit 1; }
runtime() (
  _rr_enabled=${2:-1} RUNTIME_FENCE_BOOT=
  _rr_pairs=
  [ "$_rr_enabled" = 0 ] || _rr_pairs=$(merv_qt_expected_iface_vid_list) || exit 1
  . "$root/$1"
)
expect() {
  label=$1 expected=$2
  shift 2
  if "$@" >"$root/log" 2>&1; then
    [ "$expected" = pass ] || { printf 'FAIL %s accepted\n' "$label" >&2; exit 1; }
  else
    [ "$expected" != pass ] && grep -Fq "$expected" "$root/log" ||
      { printf 'FAIL %s\n' "$label" >&2; cat "$root/log" >&2; exit 1; }
  fi
  printf 'PASS %s\n' "$label"
}
both() {
  expect "original $1" "$2" runtime original
  expect "target $1" "$2" runtime target
}

cat >"$root/empty" <<'STD'
Bridge table: filter

Bridge chain: INPUT, entries: 0, policy: ACCEPT

Bridge chain: FORWARD, entries: 0, policy: ACCEPT

Bridge chain: OUTPUT, entries: 0, policy: ACCEPT
STD
sed 's/entries: 0, policy: ACCEPT/entries: 2, policy: ACCEPT/; /Bridge chain: OUTPUT/s/entries: 2/entries: 0/;
  /Bridge chain: \(INPUT\|FORWARD\),/a\
-j MERV_QT\
-j MERV_MAC
' "$root/empty" >"$root/std.native"
cat >>"$root/std.native" <<'STD'

Bridge chain: MERV_MAC, entries: 6, policy: RETURN
STD
cat >"$root/lx.native" <<'LX'
ebtables -t filter -N MERV_MAC
ebtables -t filter -N MERV_QT
ebtables -t filter -A INPUT -j MERV_QT
ebtables -t filter -A INPUT -j MERV_MAC
ebtables -t filter -A FORWARD -j MERV_QT
ebtables -t filter -A FORWARD -j MERV_MAC
LX
for octet in 1 2 3 4 5 6; do
  printf '100 08:0a:00:00:00:0%s wl0.1 10\n' "$octet" >>"$db"
  printf '%s\n' "-s 8:a:0:0:0:$octet --logical-in br0 -j DROP" >>"$root/std.native"
  printf 'ebtables -t filter -A MERV_MAC -s 08:0A:00:00:00:0%s --logical-in br0 -j DROP\n' "$octet" >>"$root/lx.native"
done
printf '\nBridge chain: MERV_QT, entries: 4, policy: RETURN\n' >>"$root/std.native"
for iface in wl0.1 wl1.1 wl2.1 eth4; do
  printf '%s\n' "-i $iface --logical-in br0 -j DROP" >>"$root/std.native"
  printf 'ebtables -t filter -A MERV_QT -i %s --logical-in br0 -j DROP\n' "$iface" >>"$root/lx.native"
done
reset() { cp "$root/std.native" "$root/std"; cp "$root/lx.native" "$root/lx"; }
reset
both 'six MAC rules and four QT rules with native formatting' pass
printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' >>"$root/lx"
both 'explicit matching policy' pass
printf '%s\n' 'ebtables -t filter -P FORWARD DROP' >>"$root/lx"
both 'conflicting policy' 'chain evidence'

for change in missing extra duplicate identity; do
  reset
  case "$change" in
    missing)
      sed -i '/^-i eth4 /d; /chain: MERV_QT/s/entries: 4/entries: 3/' "$root/std"
      sed -i '/-A MERV_QT -i eth4 /d' "$root/lx" ;;
    extra|duplicate)
      iface=eth5
      [ "$change" = extra ] || iface=eth4
      sed -i '/chain: MERV_QT/s/entries: 4/entries: 5/' "$root/std"
      printf '%s\n' "-i $iface --logical-in br0 -j DROP" >>"$root/std"
      printf 'ebtables -t filter -A MERV_QT -i %s --logical-in br0 -j DROP\n' "$iface" >>"$root/lx" ;;
    identity)
      sed -i '/^-s 8:a:0:0:0:1 /s/-j DROP/-j ACCEPT/' "$root/std"
      sed -i '/-s 08:0A:00:00:00:01 /s/-j DROP/-j ACCEPT/' "$root/lx" ;;
  esac
  both "$change managed rule in both views" 'rule identity'
done
reset
sed -i 's/-j MERV_MAC$/-i wl0.1 -j MERV_MAC/' "$root/std" "$root/lx"
both 'qualified parent jump' 'MAC Shield chain evidence'
reset
sed -i '/^Bridge chain: FORWARD/s/entries: 2/entries: 1/;
  /^Bridge chain: FORWARD/,/^Bridge chain: OUTPUT/{ /^-j MERV_QT$/d; }' "$root/std"
sed -i '/-A FORWARD -j MERV_QT$/d' "$root/lx"
both 'missing FORWARD jump in both views' 'quarantine chain evidence'
reset
sed -i 's/-j MERV_MAC$/-j/' "$root/std" "$root/lx"
both 'malformed jump in both views' 'chain evidence'
reset
sed -i 's/-A MERV_QT -i wl0.1 /-A MERV_QT -i wl0.2 /' "$root/lx"
both 'one-view rule conflict' 'conflicting rule identity'
reset
printf '%s\n' 'ebtables -t filter -N MERV_QT' >>"$root/lx"
both 'duplicate chain' 'chain evidence'
reset
sed -i '/^Bridge chain: INPUT/s/entries:/invalid:/' "$root/std"
both 'malformed chain' 'chain evidence'
reset
printf '%s\n' 'invalid output' >>"$root/lx"
both 'malformed executable listing' 'chain evidence'
reset
for view in std lx; do
  : >"$root/$view.fail"
  both "failed $view listing with full output" 'listing acquisition failed'
  rm "$root/$view.fail"
done

_update_private_dir=$root SETTINGS_FILE=$root/settings PUBLIC_SETTINGS_FILE=$root/public
SERVICES_START=unused SERVICE_EVENT_WRAPPER=unused
TEMPLATE_SERVICES=unused TEMPLATE_SERVICES_ADDON=unused TEMPLATE_SERVICE_EVENT=unused
MERV_MAC_DB_ACTIVE=$root/active MERV_MAC_DB_JFFS=$root/saved
: >"$root/teardown.settings"; : >"$SETTINGS_FILE"; : >"$PUBLIC_SETTINGS_FILE"
merv_cmd() { printf '/bin/true\n'; }
error() { shift 2; printf '%s\n' "$*" >&2; }
update_m3_teardown_markers_absent() { return 0; }
update_path_absent_authoritative() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
update_m3_teardown_mac_saved_valid() { return 0; }
update_m3_hold_clear() { [ ! -e "$root/hold" ] || { printf 'Hold refused\n' >&2; return 1; }; }
cp "$root/empty" "$root/std"
: >"$root/lx"
expect 'disabled original with genuinely empty --Lx' pass runtime original 0
expect 'disabled target with genuinely empty --Lx' pass runtime target 0
expect 'teardown with genuinely empty --Lx' pass update_m3_teardown_postconditions
: >"$root/hold"
expect 'teardown retains Hold admission' 'Hold refused' update_m3_teardown_postconditions
rm "$root/hold"
printf '%s\n' 'ebtables -t filter -N MERV_MAC' >"$root/lx"
expect 'teardown vetoes executable-only residue' 'chain evidence' update_m3_teardown_postconditions
reset
expect 'teardown vetoes matching managed residue' 'residual' update_m3_teardown_postconditions

MERVLAN_RECOVERY_SOURCE_ONLY=1 MERVLAN_RECOVERY_BACKUP_ROOT=$root
cp "$recover" "$root/recover.sh"
cp "$repo/settings/lib_update_state.sh" "$root/update_state.sh"
cp "$repo/settings/lib_maintenance_recovery.sh" "$root/recovery_state.sh"
. "$root/recover.sh"
digest() { value=$(sha256sum "$1") && printf '%s\n' "${value%% *}"; }
cache=$(digest "$root/recover.sh")
state=$(digest "$root/update_state.sh")
maint=$(digest "$root/recovery_state.sh")
archive="$root/mervlan.backup.fixture.tar.gz"
printf '%s\n' fixture-archive >"$archive"
printf 'combined_recovery=%s:%s:%s:%s:%s:%s:%s\n' \
  "$cache" "$state" "$state" "$maint" "$maint" "$cache" "$cache" >"$archive.meta"
meta=$(digest "$archive.meta")
backup=$(digest "$archive")
cat >"$root/journal" <<RECORD
format=2
combined_run=update-123-456
state=publication-possible
tmp_base=/tmp/mervlan_tmp/updates.456
archive_sha256=$cache
backup_id=${archive##*/}
backup_sha256=$backup
backup_meta_sha256=$meta
owner_pid=456
owner_start=789
owner_nonce=123.456.789.1
activation_started=0
RECORD
journal=$(digest "$root/journal")
recovery_combined_cache_inputs "$root/journal"
backup_hash=$backup meta_hash=$meta original_archive=$archive recovery_combined_original_valid
printf '\n# changed cache\n' >>"$root/recover.sh"
if recovery_combined_cache_inputs "$root/journal"; then exit 1; fi
cp "$recover" "$root/recover.sh"
printf '\n# changed metadata\n' >>"$archive.meta"
if recovery_combined_cache_inputs "$root/journal"; then exit 1; fi
[ "$(digest "$root/journal")" = "$journal" ] && [ "$(digest "$archive")" = "$backup" ]
printf '%s\n' 'PASS Recovery cache and metadata binding reject changed bytes'

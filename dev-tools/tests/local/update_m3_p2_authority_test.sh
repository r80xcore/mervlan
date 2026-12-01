#!/bin/sh
# Focused P2 authority qualification using the accepted R3C fixture contracts.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
case ${1:-} in dash|busybox) engine=$1 ;; *) exit 2 ;; esac
root=$(mktemp -d /tmp/mervlan-m3-p2-authority.XXXXXX)
mkdir -p /tmp/mervlan_tmp
hold_root=$(mktemp -d /tmp/mervlan_tmp/selftest.p2.XXXXXX)
cleanup() { rc=$?; rm -rf "$root" "$hold_root"; exit "$rc"; }
trap cleanup EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

sed -n '/^update_m3_context_valid() {/,/^}/p;
  /^update_m3_boot_private_dir() {/,/^}/p;
  /^update_m3_boot_controller_valid() {/,/^}/p;
  /^update_m3_repair_barriers_valid() {/,/^}/p;
  /^update_m3_activation_paths_valid() {/,/^}/p;
  /^update_m3_publication_classify() {/,/^}/p;
  /^update_m3_activation_authority() {/,/^}/p;
  /^update_m3_hold_clear() {/,/^}/p' \
  "$repo/functions/update_mervlan.sh" >"$root/production.functions"

cat >"$root/controller" <<'P2_CONTROLLER'
#!/bin/sh
set -eu
engine=${1:-}
if [ "${2:-}" != ready ]; then
  case "$engine" in dash|busybox) ;; *) exit 2 ;; esac
  stamp=$(/bin/date +%s%N)
  case "$stamp" in ''|*[!0-9]*) exit 2 ;; esac
  dir=/tmp/mervlan-update-controller.$$.$stamp
  (umask 077; mkdir "$dir") || exit 1
  cp "$0" "$dir/controller.sh"
  chmod 700 "$dir/controller.sh"
  if [ "$engine" = dash ]; then exec dash "$dir/controller.sh" "$engine" ready; fi
  exec busybox ash "$dir/controller.sh" "$engine" ready
fi

# BEGIN production authority functions
P2_PRODUCTION_FUNCTIONS
# END production authority functions

root=$M3_P2_ROOT
private=${0%/*}
base=$root/jffs/addons/mervlan
backups=$root/jffs/addons/mervlan_backups
state=$root/state
locks=$root/locks
TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz UPDATE_ORIGINAL_DIR=$TMP_BASE/original
MERV_BASE=$base MERVLAN_BACKUP_DIR=$backups MERV_STATE_ROOT=$state LOCKDIR=$locks
MERV_UPDATE_JOURNAL=$state/update.journal MERV_UPDATE_QUIESCE_FILE=$state/update.quiesce
UPDATE_MAINTENANCE_LOCK=$locks/mervlan_maintenance.lock
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$UPDATE_MAINTENANCE_LOCK
MERV_MAINTENANCE_RECOVERY_ROOT=$backups
MERV_MAINTENANCE_RECOVERY_MARKER=$backups/.mervlan.recovery
MERV_DHCP_HOLD_STATE_ROOT=$M3_P2_HOLD_ROOT/dhcp_hold
MERV_DHCP_HOLD_TEST_ROOT=$M3_P2_HOLD_ROOT
MERV_DHCP_HOLD_TEST_MODE=1
MERV_DHCP_HOLD_EBTABLES=$M3_P2_HOLD_ROOT/ebtables
MERV_DHCP_HOLD_LEGACY_MARKER=$locks/merv_dhcp_hold.active
MERV_DHCP_HOLD_CHAIN=MERVLAN_TEST
UPDATE_RUN_ID=p2-authority-$$
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
UPDATE_RC3_MANAGER_BARRIER_OWNED=1 UPDATE_RC3_ACTION_BARRIER_MODE=self
UPDATE_RC3_ACTION_BARRIER_PATH=$locks/mervlan_action.lock
UPDATE_RC3_MANAGER_BARRIER_PATH=$locks/mervlan_manager.lock
UPDATE_M3_PUBLICATION_BLOCKED=0 UPDATE_NODES_TOUCHED=0
UPDATE_M3_ARCHIVE_SHA256=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
UPDATE_M3_ENGINE_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
UPDATE_M3_VERIFY_MODE=adaptive
UPDATE_BACKUP_ID=mervlan.backup.p2fixture.tar.gz
UPDATE_M3_ORIGINAL_BACKUP_SHA256=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
UPDATE_M3_ORIGINAL_META_SHA256=dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
UPDATE_JFFS_STAGE=$backups/.mervlan.new.$$
UPDATE_JFFS_OLD=$backups/.mervlan.old.$$
UPDATE_M3_PUBLICATION_BLOCKED=0 UPDATE_NODES_TOUCHED=0

mkdir -p "$base/settings" "$base/functions" "$base/templates" "$base/www" "$backups" \
  "$state" "$locks" "$root/tmp" "$M3_P2_HOLD_ROOT/dhcp_hold/owners" \
  "$M3_P2_HOLD_ROOT/dhcp_hold/failsafe" "$M3_P2_HOLD_ROOT/dhcp_hold/handoffs" \
  "$M3_P2_HOLD_ROOT/dhcp_hold/intents"
cp "$M3_P2_REPO/settings/lib_radio.sh" "$M3_P2_REPO/settings/var_settings.sh" \
  "$M3_P2_REPO/settings/log_settings.sh" "$base/settings/"
(umask 077; mkdir "$TMP_BASE" "$TMP_BASE/original")
chmod 700 "$root" "$state" "$locks" "$TMP_BASE" "$TMP_BASE/original" "$private"
cat >"$MERV_DHCP_HOLD_EBTABLES" <<'EBTABLES'
#!/bin/sh
case "$*" in
  '-t filter -L --Lx'|'-t filter -L')
    printf '%s\n' 'ebtables -t filter -P FORWARD ACCEPT' 'ebtables -t filter -P INPUT ACCEPT' ;;
  '-t filter -L MERVLAN_TEST --Lx'|'-t filter -L MERVLAN_TEST') exit 1 ;;
  '-t filter -L FORWARD --Lx'|'-t filter -L FORWARD') printf '%s\n' 'ebtables -t filter -P FORWARD ACCEPT' ;;
  '-t filter -L INPUT --Lx'|'-t filter -L INPUT') printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' ;;
  *) exit 1 ;;
esac
EBTABLES
chmod 700 "$MERV_DHCP_HOLD_EBTABLES"

. "$M3_P2_REPO/settings/lib_identity.sh"
. "$M3_P2_REPO/settings/lib_owner_lock.sh"
. "$M3_P2_REPO/settings/lib_update_state.sh"
. "$M3_P2_REPO/settings/lib_mervqt.sh"
error() { shift 2; printf '%s\n' "$*" >&2; }

merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 m3-p2-maintenance || exit 1
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
merv_owner_lock_acquire "$UPDATE_RC3_ACTION_BARRIER_PATH" 0 0 m3-p2-action || exit 1
UPDATE_RC3_ACTION_BARRIER_START=$MERV_LOCK_START UPDATE_RC3_ACTION_BARRIER_NONCE=$MERV_LOCK_NONCE
merv_owner_lock_acquire "$UPDATE_RC3_MANAGER_BARRIER_PATH" 0 0 m3-p2-manager || exit 1
UPDATE_RC3_MANAGER_BARRIER_NONCE=$MERV_LOCK_NONCE
UPDATE_M3_REPAIR_ACTION_PID=$$
export UPDATE_M3_REPAIR_ACTION_PID UPDATE_RC3_ACTION_BARRIER_START UPDATE_RC3_ACTION_BARRIER_NONCE
export UPDATE_RC3_MANAGER_BARRIER_NONCE UPDATE_RC3_ACTION_BARRIER_PATH UPDATE_RC3_MANAGER_BARRIER_PATH
export UPDATE_RC3_ACTION_BARRIER_MODE UPDATE_RC3_MANAGER_BARRIER_OWNED

cat >"$MERV_UPDATE_QUIESCE_FILE" <<EOF
format=1
run_id=$UPDATE_RUN_ID
created_epoch=1
EOF
chmod 600 "$MERV_UPDATE_QUIESCE_FILE"
write_journal() {
  journal_run=${1:-$UPDATE_RUN_ID} journal_state=${2:-activation-started} journal_activation=${3:-1}
  cat >"$MERV_UPDATE_JOURNAL" <<EOF
format=2
combined_run=$journal_run
state=$journal_state
tmp_base=$TMP_BASE
archive_sha256=$UPDATE_M3_ARCHIVE_SHA256
backup_id=$UPDATE_BACKUP_ID
backup_sha256=$UPDATE_M3_ORIGINAL_BACKUP_SHA256
backup_meta_sha256=$UPDATE_M3_ORIGINAL_META_SHA256
owner_pid=$$
owner_start=$MERV_UPDATE_OWNER_START
owner_nonce=$MERV_UPDATE_OWNER_NONCE
activation_started=$journal_activation
EOF
  chmod 600 "$MERV_UPDATE_JOURNAL"
}
write_journal

_update_private_dir=$private
_update_private_handoff=1 UPDATE_M3_PARENT_INITIALIZED=1
UPDATE_M3_BOOT_CONTROLLER_HASH=$(sha256sum "$0" | awk '{print $1}')
update_m3_sha256() { sha256sum "$1" | awk '{print $1}'; }
update_m3_verify_binding() { printf '%s\n' fixture-binding; }
update_path_absent_authoritative() {
  [ -n "$1" ] && [ ! -e "$1" ] && [ ! -L "$1" ] &&
  [ ! -L "${1%/*}" ] && [ -d "${1%/*}" ] && [ -r "${1%/*}" ] && [ -x "${1%/*}" ]
}
UPDATE_M3_VERIFY_BINDING=fixture-binding
UPDATE_M3_ACTIVATION_BINDING=$(merv_update_combined_read "$MERV_UPDATE_JOURNAL" && printf '%s' "$MERV_UPDATE_COMBINED_BINDING")
UPDATE_M3_ACTIVATION_JOURNAL=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
UPDATE_M3_VERIFY_BINDING=$(update_m3_verify_binding "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")")

expect_refuse() {
  name=$1; shift
  if "$@"; then printf 'FAIL expected refusal: %s\n' "$name" >&2; exit 1
  else rc=$?; fi
  [ "$rc" -ne 0 ] || { printf 'FAIL refusal returned zero: %s\n' "$name" >&2; exit 1; }
  printf 'PASS refused %s rc=%s\n' "$name" "$rc"
}
expect_valid() {
  if update_m3_activation_authority; then return 0; else rc=$?; fi
  merv_owner_lock_state "$UPDATE_MAINTENANCE_LOCK" >/dev/null 2>&1 || :
  printf 'FAIL canonical authority rc=%s maintenance_lock_state=%s\n' "$rc" "${MERV_OWNER_LOCK_STATE:-unknown}" >&2
  exit 1
}
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
restore_owner() { rm -f "$UPDATE_MAINTENANCE_LOCK/owner"; cp "$root/maintenance.owner.good" "$UPDATE_MAINTENANCE_LOCK/owner"; chmod 600 "$UPDATE_MAINTENANCE_LOCK/owner"; }
restore_action() { rm -f "$UPDATE_RC3_ACTION_BARRIER_PATH/owner"; cp "$root/action.owner.good" "$UPDATE_RC3_ACTION_BARRIER_PATH/owner"; chmod 600 "$UPDATE_RC3_ACTION_BARRIER_PATH/owner"; }
restore_manager() { rm -f "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner"; cp "$root/manager.owner.good" "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner"; chmod 600 "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner"; }
restore_quiesce() { cp "$root/quiesce.good" "$MERV_UPDATE_QUIESCE_FILE"; chmod 600 "$MERV_UPDATE_QUIESCE_FILE"; }
restore_journal() {
  write_journal "$UPDATE_RUN_ID" activation-started 1
  UPDATE_M3_ACTIVATION_JOURNAL=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
  UPDATE_M3_ACTIVATION_BINDING=$(merv_update_combined_read "$MERV_UPDATE_JOURNAL" && printf '%s' "$MERV_UPDATE_COMBINED_BINDING")
  UPDATE_M3_VERIFY_BINDING=$(update_m3_verify_binding "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")")
}

cp "$UPDATE_MAINTENANCE_LOCK/owner" "$root/maintenance.owner.good"
cp "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" "$root/action.owner.good"
cp "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" "$root/manager.owner.good"
cp "$MERV_UPDATE_QUIESCE_FILE" "$root/quiesce.good"
expect_valid
printf '%s\n' 'PASS valid canonical controller admission'
if ( update_m3_activation_authority ); then fail 'subshell with inherited $$ accepted'; else rc=$?; fi
[ "$rc" -ne 0 ] || fail 'subshell refusal returned zero'
printf 'PASS refused subshell with inherited $$ rc=%s\n' "$rc"

for owner_case in missing malformed symlink generation nonce; do
  restore_owner
  case "$owner_case" in
    missing) rm -f "$UPDATE_MAINTENANCE_LOCK/owner" ;;
    malformed) printf 'bad\n' >"$UPDATE_MAINTENANCE_LOCK/owner" ;;
    symlink) rm -f "$UPDATE_MAINTENANCE_LOCK/owner"; ln -s "$root/quiesce.good" "$UPDATE_MAINTENANCE_LOCK/owner" ;;
    generation) sed 's/^proc_start_time=.*/proc_start_time=1/' "$root/maintenance.owner.good" >"$UPDATE_MAINTENANCE_LOCK/owner" ;;
    nonce) sed 's/^owner_nonce=.*/owner_nonce=wrong-p2-nonce/' "$root/maintenance.owner.good" >"$UPDATE_MAINTENANCE_LOCK/owner" ;;
  esac
  chmod 600 "$UPDATE_MAINTENANCE_LOCK/owner" 2>/dev/null || :
  expect_refuse "maintenance owner $owner_case" update_m3_activation_authority
done
restore_owner

for q_case in missing malformed mismatched; do
  restore_quiesce
  case "$q_case" in
    missing) rm -f "$MERV_UPDATE_QUIESCE_FILE" ;;
    malformed) printf 'format=1\nrun_id=bad\n' >"$MERV_UPDATE_QUIESCE_FILE" ;;
    mismatched) sed 's/^run_id=.*/run_id=other-run/' "$root/quiesce.good" >"$MERV_UPDATE_QUIESCE_FILE" ;;
  esac
  chmod 600 "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null || :
  expect_refuse "quiesce $q_case" update_m3_activation_authority
done
restore_quiesce; restore_journal
expect_refuse 'incorrect optional runtime quiesce digest' update_m3_activation_authority wrong-runtime-digest

for journal_case in binding activation-flag; do
  restore_journal
  case "$journal_case" in
    binding) write_journal other-run activation-started 1 ;;
    activation-flag) write_journal "$UPDATE_RUN_ID" repair-verified 0 ;;
  esac
  UPDATE_M3_ACTIVATION_JOURNAL=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
  expect_refuse "journal $journal_case" update_m3_activation_authority
done
restore_journal

restore_action
printf 'pid=bad\n' >"$UPDATE_RC3_ACTION_BARRIER_PATH/owner"
expect_refuse 'action barrier' update_m3_activation_authority
restore_action; restore_manager
printf 'pid=bad\n' >"$UPDATE_RC3_MANAGER_BARRIER_PATH/owner"
expect_refuse 'manager barrier' update_m3_activation_authority
restore_action; restore_manager

# Use the actual production DHCP Hold predicate: a clear firmware dump passes;
# a durable legacy marker makes it fail closed at the authority boundary.
expect_valid
printf '%s\n' 'PASS actual DHCP Hold clear predicate accepted clear fixture state'
printf '%s\n' held >"$MERV_DHCP_HOLD_LEGACY_MARKER"
expect_refuse 'active DHCP Hold exclusion' update_m3_activation_authority
rm -f "$MERV_DHCP_HOLD_LEGACY_MARKER"
expect_valid
printf '%s\n' 'PASS barrier and DHCP Hold exclusions; canonical authority restored'
exit 0
P2_CONTROLLER

awk -v functions="$root/production.functions" '
  /^P2_PRODUCTION_FUNCTIONS$/ { while ((getline line < functions) > 0) print line; close(functions); next }
  { print }
' "$root/controller" >"$root/controller.complete"
chmod 700 "$root/controller.complete"
export M3_P2_ROOT=$root M3_P2_REPO=$repo M3_P2_HOLD_ROOT=$hold_root
if [ "$engine" = dash ]; then dash "$root/controller.complete" dash; else busybox ash "$root/controller.complete" busybox; fi

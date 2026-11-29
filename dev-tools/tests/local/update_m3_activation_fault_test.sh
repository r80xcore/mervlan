#!/bin/sh
# Focused host faults for the production persistent activation functions.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)

if [ "${1:-}" != child ]; then
  engine=${1:-}
  case "$engine" in dash|busybox) ;; *) exit 2 ;; esac
  root=$(mktemp -d /tmp/mervlan-activation-fault.XXXXXX)
  trap 'rm -rf "$root"' EXIT HUP INT TERM
  sed -n '/^# BEGIN M3 PERSISTENT ACTIVATION$/,/^# END M3 PERSISTENT ACTIVATION$/p' \
    "$repo/functions/update_mervlan.sh" >"$root/activation.functions"
  for scenario in capacity stage-obstructed old-obstructed journal-publish-fail journal-readback-fail uncertain-visible \
    stage-copy-fail stage-content stage-mode first-rename second-rename owner-loss barrier-loss post-rename-verify; do
    case "$engine" in
      dash) dash "$0" child "$scenario" "$root" ;;
      busybox) busybox sh "$0" child "$scenario" "$root" ;;
    esac
    printf 'PASS %s %s\n' "$engine" "$scenario"
  done
  exit 0
fi

scenario=$2 root=$3 case_root=$3/$2
mkdir -p "$case_root/jffs/addons/mervlan" "$case_root/jffs/addons/mervlan_backups" \
  "$case_root/state" "$case_root/work/updated_tree" "$case_root/work/m3-target-proof" \
  "$case_root/work/m3-backup-original-check/recovery-state-evidence" "$case_root/original" "$case_root/locks"
MERV_BASE=$case_root/jffs/addons/mervlan
MERVLAN_BACKUP_DIR=$case_root/jffs/addons/mervlan_backups
MERV_STATE_ROOT=$case_root/state
MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_BACKUP_DIR
MERV_MAINTENANCE_RECOVERY_MARKER=$MERVLAN_BACKUP_DIR/.mervlan.recovery
MERV_UPDATE_JOURNAL=$case_root/state/update.journal
MERV_UPDATE_QUIESCE_FILE=$case_root/state/update.quiesce
UPDATE_MAINTENANCE_LOCK=$case_root/locks/maintenance
TMP_BASE=$case_root/work
UPDATE_ORIGINAL_DIR=$case_root/original
UPDATE_BACKUP_ID=mervlan.backup.fixture.tar.gz
UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID
UPDATE_JFFS_STAGE=$MERVLAN_BACKUP_DIR/.mervlan.new.$$
UPDATE_JFFS_OLD=$MERVLAN_BACKUP_DIR/.mervlan.old.$$
UPDATE_RUN_ID=fixture-run
UPDATE_JFFS_RESERVE_KB=0
UPDATE_ACTIVATION_STARTED=0
DESTRUCTIVE_TOUCHED=0
UPDATE_NODES_TOUCHED=0
UPDATE_BACKUP_ARCHIVE_OK=1
BACKUP_READY=1
UPDATE_M3_ARCHIVE_SHA256=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
UPDATE_M3_ORIGINAL_BACKUP_SHA256=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
UPDATE_M3_ORIGINAL_META_SHA256=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
UPDATE_M3_VERIFY_BINDING=fixture-verify-binding
UPDATE_M3_PUBLICATION_BLOCKED=0
OWNER_OK=1 BARRIER_OK=1 GATE_OK=1 HOLD_OK=1 TEARDOWN_OK=1 CHAIN_OK=1 SAME_FS_OK=1
MERV_UPDATE_COMBINED_STATE=repair-verified
MERV_UPDATE_COMBINED_BINDING=fixture-original-binding
MOVE_COUNT=0 COPY_COUNT=0 SYNC_COUNT=0
TARGET_KB=100 ORIGINAL_KB=100 EVIDENCE_KB=100 TOTAL_KB=10000 AVAILABLE_KB=10000
[ "$scenario" != capacity ] || AVAILABLE_KB=2000
export MERV_BASE MERVLAN_BACKUP_DIR MERV_MAINTENANCE_RECOVERY_ROOT MERV_MAINTENANCE_RECOVERY_MARKER
export MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE UPDATE_MAINTENANCE_LOCK TMP_BASE UPDATE_ORIGINAL_DIR
export UPDATE_BACKUP_ID UPDATE_BACKUP_FINAL UPDATE_JFFS_STAGE UPDATE_JFFS_OLD UPDATE_RUN_ID UPDATE_JFFS_RESERVE_KB
export UPDATE_ACTIVATION_STARTED DESTRUCTIVE_TOUCHED UPDATE_NODES_TOUCHED UPDATE_BACKUP_ARCHIVE_OK BACKUP_READY
export UPDATE_M3_ARCHIVE_SHA256 UPDATE_M3_ORIGINAL_BACKUP_SHA256 UPDATE_M3_ORIGINAL_META_SHA256
export UPDATE_M3_VERIFY_BINDING UPDATE_M3_PUBLICATION_BLOCKED MERV_UPDATE_COMBINED_STATE MERV_UPDATE_COMBINED_BINDING
export OWNER_OK BARRIER_OK GATE_OK HOLD_OK TEARDOWN_OK CHAIN_OK SAME_FS_OK MOVE_COUNT COPY_COUNT SYNC_COUNT
export TARGET_KB ORIGINAL_KB EVIDENCE_KB TOTAL_KB AVAILABLE_KB

printf original >"$MERV_BASE/payload"
printf original-backup >"$UPDATE_ORIGINAL_DIR/payload"
printf archive >"$UPDATE_BACKUP_FINAL"
printf metadata >"$UPDATE_BACKUP_FINAL.meta"
printf evidence >"$TMP_BASE/m3-backup-original-check/recovery-state-evidence/payload"
printf 'format=1\nrun_id=fixture-run\ncreated_epoch=1\n' >"$MERV_UPDATE_QUIESCE_FILE"
printf target >"$TMP_BASE/updated_tree/payload"
chmod 644 "$TMP_BASE/updated_tree/payload"
printf 'format=2\nstate=repair-verified\nbinding=fixture-original-binding\nactivation_started=0\n' >"$MERV_UPDATE_JOURNAL"

update_m3_sha256() {
  local line
  line=$(sha256sum "$1") || return 1
  printf '%s\n' "${line%% *}"
}
update_m3_target_inventory() (
  cd "$1" || exit 1
  if [ "$scenario" = post-rename-verify ] && [ "$1" = "$MERV_BASE" ] && [ "$MOVE_COUNT" -ge 2 ]; then
    printf 'changed-after-installation\n'
    exit 0
  fi
  find . -type f -exec stat -c '%a %s %n' {} \; | LC_ALL=C sort
)
update_path_absent_authoritative() { [ -n "$1" ] && [ ! -e "$1" ] && [ ! -L "$1" ]; }
update_path_size_kb() {
  case "$1" in
    "$TMP_BASE/updated_tree") printf '%s\n' "$TARGET_KB" ;;
    "$UPDATE_ORIGINAL_DIR") printf '%s\n' "$ORIGINAL_KB" ;;
    "$TMP_BASE/m3-backup-original-check/recovery-state-evidence") printf '%s\n' "$EVIDENCE_KB" ;;
    *) return 1 ;;
  esac
}
update_fs_stats_kb() { printf '%s|%s\n' "$TOTAL_KB" "$AVAILABLE_KB"; }
merv_owner_lock_path_chain_safe() { [ "$CHAIN_OK" = 1 ]; }
merv_update_maintenance_lock_path() { printf '%s\n' "$UPDATE_MAINTENANCE_LOCK"; }
merv_update_combined_owner_valid() { [ "$OWNER_OK" = 1 ] && [ "$1" = "$UPDATE_RUN_ID" ]; }
update_m3_repair_barriers_valid() { [ "$BARRIER_OK" = 1 ]; }
update_m3_boot_controller_valid() { [ "$(update_m3_sha256 "$0")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ]; }
update_m3_context_valid() { [ "$OWNER_OK" = 1 ]; }
update_m3_verify_binding() { printf '%s\n' "$UPDATE_M3_VERIFY_BINDING"; }
update_m3_activation_same_fs() { [ "$SAME_FS_OK" = 1 ]; }
update_m3_activation_inode() {
  local entry
  [ ! -L "$1" ] && [ -d "$1" ] && entry=$(LC_ALL=C ls -di "$1") || return 1
  entry=${entry%% *}
  case "$entry" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$entry"
}
update_m3_target_tree_ready() { [ -d "$TMP_BASE/updated_tree" ] && [ -f "$TMP_BASE/m3-target-proof/inventory" ]; }
update_mark_recovery_required() { return 0; }
update_m3_publication_backup_valid() { return 0; }
update_m3_teardown_authority() { [ "$TEARDOWN_OK" = 1 ]; }
update_m3_hold_clear() { [ "$HOLD_OK" = 1 ]; }
merv_maintenance_recovery_direct_gate() { [ "$GATE_OK" = 1 ]; }
update_m3_publication_classify() {
  if grep -qx 'state=activation-started' "$MERV_UPDATE_JOURNAL"; then
    MERV_UPDATE_COMBINED_STATE=activation-started
  else
    MERV_UPDATE_COMBINED_STATE=repair-verified
  fi
  UPDATE_M3_PUBLICATION_STATE=$MERV_UPDATE_COMBINED_STATE
  MERV_UPDATE_COMBINED_BINDING=fixture-original-binding
}
merv_update_combined_transition() {
  [ "$1" = activation-started ] || return 1
  if [ "$scenario" = journal-publish-fail ]; then return 1; fi
  printf 'format=2\nstate=activation-started\nbinding=fixture-original-binding\nactivation_started=1\n' \
    >"$MERV_UPDATE_JOURNAL.tmp"
  /bin/mv -f "$MERV_UPDATE_JOURNAL.tmp" "$MERV_UPDATE_JOURNAL" || return 1
  [ "$scenario" != uncertain-visible ]
}
update_m3_publication_recovery_ready() { [ "$scenario" != uncertain-visible ]; }
update_m3_publication_readback() {
  [ "$1" = activation-started ] || return 1
  [ "$scenario" != journal-readback-fail ] || return 1
  return 0
}
cp() {
  COPY_COUNT=$((COPY_COUNT+1))
  if [ "$scenario" = stage-copy-fail ] && [ "$COPY_COUNT" = 1 ]; then
    /bin/cp -a "$2/payload" "$3/payload"
    return 1
  fi
  /bin/cp "$@" || return $?
  case "$scenario" in
    stage-content) printf 'changed-content\n' >"$3/payload" ;;
    stage-mode) chmod 600 "$3/payload" ;;
  esac
}
mv() {
  MOVE_COUNT=$((MOVE_COUNT+1))
  case "$scenario:$MOVE_COUNT" in first-rename:1|second-rename:2) return 1 ;; esac
  /bin/mv "$@"
}
sync() {
  SYNC_COUNT=$((SYNC_COUNT+1))
  case "$scenario:$SYNC_COUNT" in
    owner-loss:1) OWNER_OK=0 ;;
    barrier-loss:1) BARRIER_OK=0 ;;
  esac
  return 0
}

. "$root/activation.functions"

update_m3_target_inventory "$TMP_BASE/updated_tree" >"$TMP_BASE/m3-target-proof/inventory"
UPDATE_M3_TARGET_TREE_SEAL="target|$(update_m3_sha256 "$TMP_BASE/m3-target-proof/inventory")"
UPDATE_M3_BOOT_CONTROLLER_HASH=$(update_m3_sha256 "$0")
export UPDATE_M3_TARGET_TREE_SEAL UPDATE_M3_BOOT_CONTROLLER_HASH

case "$scenario" in
  stage-obstructed) printf blocked >"$UPDATE_JFFS_STAGE" ;;
  old-obstructed) mkdir "$UPDATE_JFFS_OLD" ;;
esac
rc=0
update_m3_activate_target || rc=$?
[ "$rc" -ne 0 ] || { printf 'unexpected activation success: %s\n' "$scenario" >&2; exit 1; }
before_journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
case "$scenario" in
  capacity|stage-obstructed|old-obstructed|journal-publish-fail)
    [ "$(sed -n 's/^state=//p' "$MERV_UPDATE_JOURNAL")" = repair-verified ] || exit 1
    [ ! -d "$UPDATE_JFFS_OLD" ] || [ "$scenario" = old-obstructed ] || exit 1
    ;;
  journal-readback-fail|uncertain-visible)
    grep -qx 'state=activation-started' "$MERV_UPDATE_JOURNAL" &&
      grep -qx 'activation_started=1' "$MERV_UPDATE_JOURNAL" || exit 1
    [ "$UPDATE_ACTIVATION_STARTED" = 0 ] && [ ! -e "$UPDATE_JFFS_STAGE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] || exit 1
    ;;
  stage-copy-fail|stage-content|stage-mode|owner-loss|barrier-loss)
    grep -qx 'state=activation-started' "$MERV_UPDATE_JOURNAL" &&
      [ -d "$UPDATE_JFFS_STAGE" ] && [ -d "$MERV_BASE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] || exit 1
    [ "$UPDATE_ACTIVATION_STARTED" = 1 ] && [ "$DESTRUCTIVE_TOUCHED" = 0 ] || exit 1
    ;;
  first-rename)
    [ -d "$UPDATE_JFFS_STAGE" ] && [ -d "$MERV_BASE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] || exit 1
    [ "$DESTRUCTIVE_TOUCHED" = 0 ] || exit 1
    ;;
  second-rename)
    [ ! -e "$MERV_BASE" ] && [ -d "$UPDATE_JFFS_OLD" ] && [ -d "$UPDATE_JFFS_STAGE" ] || exit 1
    [ "$DESTRUCTIVE_TOUCHED" = 1 ] || exit 1
    ;;
  post-rename-verify)
    [ -d "$MERV_BASE" ] && [ -d "$UPDATE_JFFS_OLD" ] && [ ! -e "$UPDATE_JFFS_STAGE" ] || exit 1
    [ "$DESTRUCTIVE_TOUCHED" = 1 ] && [ "$UPDATE_M3_ACTIVATION_COMPLETE" = 0 ] || exit 1
    ;;
esac
[ "$UPDATE_NODES_TOUCHED" = 0 ] || exit 1
retry_rc=0
update_m3_activate_target || retry_rc=$?
[ "$retry_rc" -ne 0 ] && [ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$before_journal" ] || exit 1

#!/bin/sh
# Actual Update failure, signal and EXIT code with real synthetic owner/journal.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=/tmp/mervlan-m3-failure-test.$$
(umask 077; mkdir "$work") || exit 1
trap 'rm -rf "$work"' EXIT HUP INT TERM
src=$repo/functions/update_mervlan.sh
for fn in update_record_phase update_mark_recovery_required update_m3_preparation_unresolved fail_update update_path_size_kb cleanup_tmp update_cleanup_on_exit update_m3_clear_unprepared update_m3_cleanup_controller handle_update_signal update_m3_context_valid update_m3_boot_private_dir update_m3_boot_controller_valid update_m3_hold_clear update_m3_prepare_prepublication; do
  sed -n "/^$fn() {/,/^}/p" "$src" >>"$work/functions"
done
sed -n '/^UPDATE_M3_PREPARATION_ENTERED="0"$/p' "$src" >"$work/initial"
[ -s "$work/initial" ] || exit 1
cat >"$work/driver" <<'DRIVER'
#!/bin/sh
repo=$1 case_dir=$2 scenario=$3
MERV_BASE=$repo MERV_STATE_ROOT=$case_dir/state
MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$case_dir/maintenance.lock
LOCKDIR=$case_dir/locks
MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
MERV_DHCP_HOLD_STATE_ROOT=$LOCKDIR/dhcp_hold
MERV_DHCP_HOLD_LEGACY_MARKER=$LOCKDIR/merv_dhcp_hold.active
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_radio.sh"
. "$repo/settings/lib_mervqt.sh"
. "$repo/settings/lib_update_state.sh"
. "$case_dir/../functions"
error() { :; }; warn() { :; }; info() { :; }
update_abort_node_pool() { return 0; }
update_remove_jffs_stage() { return 0; }
update_m3_parent_late_valid() { return 0; }
TMP_DIR=$case_dir/tmp TMP_BASE=$case_dir/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
BACKUP_DIR=$TMP_BASE/user-data UPDATE_JFFS_STAGE='' UPDATE_JFFS_OLD=''
UPDATE_RUN_ID=run-1 UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
UPDATE_MAINTENANCE_LOCK_OWNED=0 UPDATE_QUIESCE_ACTIVE=0 UPDATE_POOL_ABORT_FAILED=0
UPDATE_RECOVERY_REQUIRED=0 UPDATE_PRESERVE_TMP=0 UPDATE_PRESERVE_JFFS=0 UPDATE_ACTIVATION_STARTED=0
UPDATE_NODES_TOUCHED=0 UPDATE_RUNTIME_RESTORED=0 UPDATE_SUCCESS_FINALIZING=0 UPDATE_SIGNAL_HANDLING=0
UPDATE_RC3_REPAIR_CHILD_ACTIVE=0 DESTRUCTIVE_TOUCHED=0 TEARDOWN_DONE=0 PRE_BOOT_ENABLED=0 BACKUP_READY=1
MAC_DB_BACKUP_PRESENT=0
. "$case_dir/../initial"
mkdir -p "$TMP_BASE/original" "$BACKUP_DIR" "$case_dir/backups" \
  "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
  "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents" "$case_dir/bin"
cat >"$case_dir/bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2" = -t:filter ] || exit 71
shift 2
[ "${1:-}" = -L ] || exit 71
shift
case "${1:-}" in
  MERV_DHCP_HOLD) exit 1 ;;
  FORWARD) printf '%s\n' 'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' ;;
  INPUT) printf '%s\n' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' ;;
  --Lx)
    printf '%s\n' 'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' \
      'Bridge chain: INPUT, entries: 0, policy: ACCEPT' ;;
  *) exit 71 ;;
esac
EBTABLES
chmod 700 "$case_dir/bin/ebtables" "$LOCKDIR" "$MERV_DHCP_HOLD_STATE_ROOT" \
  "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
  "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents"
PATH=$case_dir/bin:$PATH
export PATH
chmod 700 "$TMP_BASE"
printf original >"$UPDATE_ORIGINAL_DIR/evidence"
printf private >"$BACKUP_DIR/evidence"
printf archive >"$case_dir/backups/original.tar.gz"
printf metadata >"$case_dir/backups/original.tar.gz.meta"
printf helper >"$case_dir/backups/recover.sh"
printf state >"$case_dir/backups/recovery_state.sh"
printf update >"$case_dir/backups/update_state.sh"
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 1800 2 fixture || exit 91
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
UPDATE_MAINTENANCE_LOCK_NONCE=$MERV_UPDATE_OWNER_NONCE
merv_update_quiesce_begin "$UPDATE_RUN_ID" || exit 92
merv_update_journal_write "$UPDATE_RUN_ID" backup ref 0 1 1 0 0 "$case_dir/backups/original.tar.gz" "$TMP_BASE" "$ARCHIVE" "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR" || exit 93
cp "$MERV_UPDATE_JOURNAL" "$case_dir/journal-before"
cp "$MERV_UPDATE_QUIESCE_FILE" "$case_dir/quiesce-before"
_update_private_dir=${0%/*} _update_private_handoff=0 UPDATE_M3_PARENT_INITIALIZED=1
UPDATE_M3_LIFECYCLE_STARTED=0
case "$scenario" in
  ordinary|inherited) ;;
  *) _update_private_handoff=1; UPDATE_M3_LIFECYCLE_STARTED=1 ;;
esac
if [ "$scenario" != ordinary ] && [ "$scenario" != inherited ]; then
  # Keep source and backup preparation synthetic, while exercising the real
  # coordinator and authenticated owner through an injected boot obstruction.
  printf source >"$ARCHIVE"
  update_m3_sha256() { sha256sum "$1" | cut -d ' ' -f1; }
  UPDATE_M3_ACQUIRE_READY=1 UPDATE_M3_ACQUIRE_RUN=$UPDATE_RUN_ID UPDATE_M3_ACQUIRE_ARCHIVE=$ARCHIVE
  UPDATE_M3_ACQUIRE_SHA256=$(update_m3_sha256 "$ARCHIVE")
  BACKUP_READY=0
  update_m3_freeze_source() { UPDATE_M3_ARCHIVE_SHA256=$UPDATE_M3_ACQUIRE_SHA256; UPDATE_M3_SOURCE_READY=1; }
  update_m3_bind_stage() { UPDATE_M3_STAGE_READY=1; UPDATE_PAYLOAD_DEV_TOOLS=0; }
  update_m3_parent_late_prepare() { UPDATE_M3_PARENT_LATE_READY=1; }
  update_m3_probe_prepare() { UPDATE_M3_PROBE_READY=1; }
  update_m3_prepare_original() { BACKUP_READY=1; UPDATE_M3_ORIGINAL_READY=1; }
  update_m3_boot_prepare() { printf 'boot-obstruction\n' >"$case_dir/boot-attempt"; return 1; }
  if update_m3_prepare_prepublication; then exit 94; fi
  [ "$UPDATE_M3_PREPARATION_ENTERED" = 1 ] && [ "$BACKUP_READY" = 1 ] && [ -f "$case_dir/boot-attempt" ] || exit 95
fi
if [ "$scenario" = mismatch ]; then
  UPDATE_RUN_ID=other-run
fi
trap update_cleanup_on_exit EXIT
case "$scenario" in
  signal) handle_update_signal 143 ;;
  exit) exit 9 ;;
  *) fail_update synthetic 'injected failure' ;;
esac
DRIVER
chmod 700 "$work/driver"
case "$(readlink "/proc/$$/exe")" in *busybox*) shell=busybox ;; *) shell=dash ;; esac
for scenario in integrated ordinary inherited signal exit mismatch; do
  case_dir=$work/$scenario
  mkdir "$case_dir"
  # An exec handoff makes the controller path contain its own PID.
  if SCENARIO=$scenario REPO=$repo CASE_DIR=$case_dir WORK=$work SHELL_KIND=$shell UPDATE_M3_PREPARATION_ENTERED=1 \
    sh -c '
      controller=/tmp/mervlan-update-controller.$$.987654
      (umask 077; mkdir "$controller") || exit 90
      printf "%s\n" "$controller" >"$CASE_DIR/controller-path"
      cp "$WORK/driver" "$controller/controller.sh" || exit 90
      if [ "$SHELL_KIND" = busybox ]; then exec busybox sh "$controller/controller.sh" "$REPO" "$CASE_DIR" "$SCENARIO"; fi
      exec dash "$controller/controller.sh" "$REPO" "$CASE_DIR" "$SCENARIO"
    ' >"$case_dir/output" 2>&1; then rc=0; else rc=$?; fi
  case "$scenario:$rc" in signal:143|exit:9|integrated:1|ordinary:1|inherited:1|mismatch:1) : ;; *) cat "$case_dir/output" >&2; echo "FAIL: $scenario rc=$rc" >&2; exit 1 ;; esac
  case "$scenario" in
    ordinary|inherited)
      [ ! -e "$case_dir/state/update.journal" ] && [ ! -e "$case_dir/state/update.quiesce" ] && [ ! -e "$case_dir/maintenance.lock" ] || { echo "FAIL: ordinary cleanup $scenario" >&2; exit 1; } ;;
    *)
      cmp -s "$case_dir/journal-before" "$case_dir/state/update.journal" && cmp -s "$case_dir/quiesce-before" "$case_dir/state/update.quiesce" &&
      [ -d "$case_dir/maintenance.lock" ] && [ "$(cat "$case_dir/backups/original.tar.gz")" = archive ] &&
      [ "$(cat "$case_dir/backups/original.tar.gz.meta")" = metadata ] &&
      [ "$(cat "$case_dir/backups/recover.sh")" = helper ] &&
      [ "$(cat "$case_dir/backups/recovery_state.sh")" = state ] &&
      [ "$(cat "$case_dir/backups/update_state.sh")" = update ] &&
      [ -f "$case_dir"/tmp/updates.*/original/evidence ] &&
      [ -f "$case_dir"/tmp/updates.*/user-data/evidence ] &&
      [ -f "$(cat "$case_dir/controller-path")/controller.sh" ] || { cat "$case_dir/output" >&2; echo "FAIL: retained recovery evidence $scenario" >&2; exit 1; } ;;
  esac
  # Only remove the exact synthetic controller directory created by this case.
  controller=$(cat "$case_dir/controller-path")
  rm -f "$controller/controller.sh"
  rmdir "$controller"
done
printf 'PASS: real failure, signal, EXIT, owner and journal retention\n'

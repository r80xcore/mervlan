#!/bin/sh
# Actual Update failure, signal and EXIT code with real synthetic owner/journal.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=$(mktemp -d /tmp/mervlan-m3-failure-test.XXXXXX) || exit 1
trap 'rm -rf "$work"' EXIT HUP INT TERM
src=$repo/functions/update_mervlan.sh
for fn in update_record_phase update_mark_recovery_required update_m3_preparation_unresolved fail_update update_path_size_kb cleanup_tmp update_cleanup_on_exit update_m3_clear_unprepared update_m3_cleanup_controller handle_update_signal update_m3_context_valid update_m3_boot_private_dir update_m3_boot_controller_valid update_m3_hold_clear update_m3_prepare_prepublication update_m3_run_combined update_path_absent_authoritative update_cleanup_tree update_pool_state_unresolved update_prior_tmp_workspaces_clear update_m3_publication_original_valid update_m3_target_entries_valid update_require_space_kb; do
  sed -n "/^$fn() {/,/^}/p" "$src" >>"$work/functions"
done
sed -n '/^UPDATE_M3_PREPARATION_ENTERED="0"$/p' "$src" >"$work/initial"
[ -s "$work/initial" ] || exit 1
# Exercise the exact inventory and digest checks inside the target launcher.
sed -n '/^[[:space:]]*# Detect added optional shell inputs/,/done <"\$MERV_M3_RT_DIR\/code"/p' "$src" >"$work/runtime-inventory"
[ -s "$work/runtime-inventory" ] || exit 1
find() {
  case "$*" in *' -type '*|*' ( '*|*' ) '*) return 70 ;; esac
  # Return a traversal error after emitting results, as a real find can.
  command find "$@" || return 1
  case "$*" in
    *' -name '*) [ "${find_fault:-none}" != names ] ;;
    *) [ "${find_fault:-none}" != entries ] ;;
  esac
}
. "$work/functions"
MERV_BASE=$work/tree MERV_M3_RT_DIR=$work entry=install.sh
mkdir -p "$MERV_BASE/functions/dir.sh" "$MERV_BASE/settings" "$MERV_BASE/templates"
printf 'original\n' >"$MERV_BASE/functions/required.sh"
(cd "$MERV_BASE" && sha256sum functions/required.sh) >"$work/code"
hash_file() { [ ! -L "$1" ] && [ -f "$1" ] && sha256sum "$1" | cut -d ' ' -f1; }
check_inventories() {
  tree_rc=0 runtime_rc=0
  update_m3_target_entries_valid "$MERV_BASE" || tree_rc=$?
  ( . "$work/runtime-inventory" ) || runtime_rc=$?
  [ "$tree_rc:$runtime_rc" = "$1:$2" ] ||
    { printf 'FAIL: %s inventory status %s:%s\n' "$3" "$tree_rc" "$runtime_rc" >&2; exit 1; }
  printf 'PASS: %s tree=%s runtime=%s\n' "$3" "$tree_rc" "$runtime_rc"
}
check_inventories 0 0 valid
bad_name="$MERV_BASE/functions/bad
name"
: >"$bad_name"
check_inventories 1 1 newline
rm "$bad_name"
ln -s required.sh "$MERV_BASE/functions/link.sh"
check_inventories 1 1 symlink
rm "$MERV_BASE/functions/link.sh"
mkfifo "$MERV_BASE/functions/pipe"
check_inventories 1 1 fifo
rm "$MERV_BASE/functions/pipe"
find_fault=names check_inventories 1 1 name-traversal-failure
find_fault=entries check_inventories 1 1 entries-traversal-failure
: >"$MERV_BASE/settings/extra.sh"
check_inventories 0 1 added-shell-input
rm "$MERV_BASE/settings/extra.sh"
printf 'changed\n' >"$MERV_BASE/functions/required.sh"
check_inventories 0 1 digest-mismatch
rm "$MERV_BASE/functions/required.sh"
check_inventories 0 1 missing-shell-input
cat >"$work/driver" <<'DRIVER'
#!/bin/sh
repo=$1 case_dir=$2 scenario=$3
if [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; then exit 90; fi
MERV_BASE=$case_dir/application MERV_STATE_ROOT=$case_dir/state
MERV_MAINTENANCE_RECOVERY_ROOT=$case_dir/backups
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
. "$repo/settings/lib_maintenance_recovery.sh"
. "$case_dir/../functions"
error() { shift 2; printf '[ERROR] %s\n' "$*"; }
warn() { shift 2; printf '[WARN] %s\n' "$*"; }
info() { shift 2; printf '[INFO] %s\n' "$*"; }
update_abort_node_pool() { return 0; }
update_remove_jffs_stage() { return 0; }
update_m3_parent_late_valid() { return 0; }
TMP_DIR=$case_dir/tmp TMP_BASE=$case_dir/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
BACKUP_DIR=$TMP_BASE/user-data
UPDATE_JFFS_STAGE=$MERV_MAINTENANCE_RECOVERY_ROOT/.mervlan.new.$$
UPDATE_JFFS_OLD=$MERV_MAINTENANCE_RECOVERY_ROOT/.mervlan.old.$$
UPDATE_RUN_ID=run-1 UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
UPDATE_MAINTENANCE_LOCK_OWNED=0 UPDATE_QUIESCE_ACTIVE=0 UPDATE_POOL_ABORT_FAILED=0
UPDATE_RECOVERY_REQUIRED=0 UPDATE_PRESERVE_TMP=0 UPDATE_PRESERVE_JFFS=0 UPDATE_ACTIVATION_STARTED=0
UPDATE_NODES_TOUCHED=0 UPDATE_RUNTIME_RESTORED=0 UPDATE_SUCCESS_FINALIZING=0 UPDATE_SIGNAL_HANDLING=0
UPDATE_RC3_REPAIR_CHILD_ACTIVE=0 DESTRUCTIVE_TOUCHED=0 TEARDOWN_DONE=0 PRE_BOOT_ENABLED=0 BACKUP_READY=1
MAC_DB_BACKUP_PRESENT=0
UPDATE_M3_RETIRABLE_PREPARATION_FAILURE=0 UPDATE_M3_RUNTIME_ATTEMPTED=0 UPDATE_M3_PUBLISH_ATTEMPTED=0
. "$case_dir/../initial"
mkdir -p "$TMP_BASE/original" "$BACKUP_DIR" "$case_dir/backups" "$MERV_BASE/functions" "$MERV_BASE/settings" \
  "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
  "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents" "$case_dir/bin"
cat >"$case_dir/bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2" = -t:filter ] || exit 71
shift 2
[ "${1:-}" = -L ] || exit 71
shift
case "${1:-}" in
  MERV_DHCP_HOLD)
    [ -n "${SIM_ACTIVE_HOLD_RULE:-}" ] && cat "$SIM_ACTIVE_HOLD_RULE" ;;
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
printf installed >"$MERV_BASE/functions/entry"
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
case "$scenario" in
  source*|hold*) phase=quiesced; BACKUP_READY=0; detail=none ;;
  *) phase=backup; detail=$case_dir/backups/original.tar.gz ;;
esac
update_record_phase "$phase" "$detail" || exit 93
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
  case "$scenario" in
    source*|hold*)
      update_m3_admit_local_settings() { :; }
      merv_node_list() { :; }
      update_m3_acquire_selected_source() { :; }
      UPDATE_M3_ORIGINAL_PUBLICATION="$(update_m3_sha256 "$MERV_BASE/functions/entry") functions/entry"
      update_m3_bind_stage() {
        mkdir "$STAGE_DIR" && : >"$STAGE_DIR/rejected name" || exit 97
        case "$scenario" in
          source-owner) UPDATE_MAINTENANCE_LOCK_NONCE=wrong ;;
          source-child) UPDATE_RC3_REPAIR_CHILD_ACTIVE=1 ;;
          source-space)
            update_fs_stats_kb() { printf '4096|1\n'; }
            update_require_space_kb "$TMP_DIR" 16384 'M3 target staging' '' return
            return $? ;;
        esac
        update_m3_target_entries_valid "$STAGE_DIR"
      }
      case "$scenario" in
        hold*)
          rm "$UPDATE_ORIGINAL_DIR/evidence"
          rmdir "$UPDATE_ORIGINAL_DIR"
          historical=$MERV_DHCP_HOLD_STATE_ROOT/handoffs/historical
          mkdir "$historical"
          printf '%s\n' completed >"$historical/handoff_state"
          printf '%s\n' protected >"$MERV_DHCP_HOLD_LEGACY_MARKER"
          SIM_ACTIVE_HOLD_RULE=$LOCKDIR/active-firewall-rule
          printf '%s\n' 'ebtables -t filter -A MERV_DHCP_HOLD -p IPv4 --ip-proto udp --ip-dport 67 -j DROP' \
            >"$SIM_ACTIVE_HOLD_RULE"
          export SIM_ACTIVE_HOLD_RULE
          cp -R "$LOCKDIR" "$case_dir/hold-before"
          update_m3_bind_stage() { mkdir "$STAGE_DIR"; UPDATE_M3_STAGE_READY=1 UPDATE_PAYLOAD_DEV_TOOLS=0; }
          update_m3_probe_prepare() {
            UPDATE_M3_PROBE_READY=1
            if [ "$scenario" = hold-interrupted ]; then handle_update_signal 143; fi
          }
          update_m3_prepare_original() { exit 96; }
          update_m3_repair_input_prepare() { exit 96; }
          update_rc3_recovery_helpers_ready() { exit 96; }
          ;;
      esac
      if [ "$scenario" = source-journal ]; then merv_update_journal_clear() { :; }; fi
      if [ "$scenario" = source-quiesce ]; then merv_update_quiesce_clear() { :; }; fi
      if [ "$scenario" = source-release ]; then MERV_OWNER_LOCK_FAULT=release-rmdir; fi
      trap update_cleanup_on_exit EXIT
      update_m3_run_combined
      exit 98
      ;;
  esac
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
controller_stamp=$(ls -di "$work" | awk '{print $1}')
case "$(readlink "/proc/$$/exe")" in *busybox*) shell=busybox ;; *) shell=dash ;; esac
for scenario in source source-space source-owner source-child source-journal source-quiesce source-release hold hold-interrupted integrated ordinary inherited signal exit mismatch; do
  case_dir=$work/$scenario
  mkdir "$case_dir"
  # An exec handoff makes the controller path contain its own PID.
  if SCENARIO=$scenario REPO=$repo CASE_DIR=$case_dir WORK=$work SHELL_KIND=$shell CONTROLLER_STAMP=$controller_stamp UPDATE_M3_PREPARATION_ENTERED=1 \
    sh -c '
      controller=/tmp/mervlan-update-controller.$$.$CONTROLLER_STAMP
      (umask 077; mkdir "$controller") || exit 90
      printf "%s\n" "$controller" >"$CASE_DIR/controller-path"
      cp "$WORK/driver" "$controller/controller.sh" || exit 90
      if [ "$SHELL_KIND" = busybox ]; then exec busybox sh "$controller/controller.sh" "$REPO" "$CASE_DIR" "$SCENARIO"; fi
      exec dash "$controller/controller.sh" "$REPO" "$CASE_DIR" "$SCENARIO"
    ' </dev/null >"$case_dir/output" 2>&1; then rc=0; else rc=$?; fi
  case "$scenario:$rc" in source*:1|hold:1|hold-interrupted:143|signal:143|exit:9|integrated:1|ordinary:1|inherited:1|mismatch:1) : ;; *) cat "$case_dir/output" >&2; echo "FAIL: $scenario rc=$rc" >&2; exit 1 ;; esac
  [ "$(cat "$case_dir/application/functions/entry")" = installed ] &&
  [ "$(cat "$case_dir/backups/original.tar.gz")" = archive ] &&
  [ "$(cat "$case_dir/backups/original.tar.gz.meta")" = metadata ] &&
  [ "$(cat "$case_dir/backups/recover.sh")" = helper ] &&
  [ "$(cat "$case_dir/backups/recovery_state.sh")" = state ] &&
  [ "$(cat "$case_dir/backups/update_state.sh")" = update ] || exit 1
  case "$scenario" in
    source|source-space|hold|ordinary|inherited)
      [ ! -e "$case_dir/state/update.journal" ] && [ ! -e "$case_dir/state/update.quiesce" ] &&
      [ ! -e "$case_dir/maintenance.lock" ] || { cat "$case_dir/output" >&2; exit 1; }
      case "$scenario" in source*)
        (
          MERV_STATE_ROOT=$case_dir/state MERV_UPDATE_JOURNAL=$case_dir/state/update.journal
          MERV_UPDATE_QUIESCE_FILE=$case_dir/state/update.quiesce TMP_DIR=$case_dir/tmp
          lock=$case_dir/maintenance.lock
          . "$repo/settings/lib_identity.sh"
          . "$repo/settings/lib_owner_lock.sh"
          . "$repo/settings/lib_update_state.sh"
          merv_owner_lock_acquire "$lock" 1800 0 retry &&
          merv_update_direct_admission_gate && update_prior_tmp_workspaces_clear &&
          merv_owner_lock_release "$lock" "$MERV_LOCK_NONCE"
        ) || exit 1
        grep -Fq 'Failed Update transaction retired.' "$case_dir/output"
        if [ "$scenario" = source ]; then cat "$case_dir/output"; fi ;;
      esac
      if [ "$scenario" = hold ]; then
        grep -Fq 'DHCP Hold verification rejected' "$case_dir/output"
        grep -Fq 'Combined Update failed in stage DHCP Hold verification' "$case_dir/output"
        grep -Fq 'Failed Update transaction retired.' "$case_dir/output"
        grep -Fq 'DHCP Hold verification remains an admission requirement' "$case_dir/output"
        [ -z "$(ls -A "$case_dir/tmp")" ] && [ ! -e "$(cat "$case_dir/controller-path")" ]
      fi ;;
    source-release)
      [ ! -e "$case_dir/state/update.journal" ] && [ ! -e "$case_dir/state/update.quiesce" ] &&
      [ -f "$case_dir/maintenance.lock/owner" ] &&
      [ -f "$(cat "$case_dir/controller-path")/controller.sh" ] &&
      grep -Fq 'Maintenance release is unconfirmed' "$case_dir/output" || exit 1
      if grep -Fq 'Failed Update transaction retired.' "$case_dir/output"; then exit 1; fi ;;
    *)
      cmp -s "$case_dir/journal-before" "$case_dir/state/update.journal" &&
      [ -d "$case_dir/maintenance.lock" ] &&
      [ -f "$(cat "$case_dir/controller-path")/controller.sh" ] || { cat "$case_dir/output" >&2; exit 1; }
      case "$scenario" in
        source-journal) [ ! -e "$case_dir/state/update.quiesce" ] ;;
        *) cmp -s "$case_dir/quiesce-before" "$case_dir/state/update.quiesce" ;;
      esac
      case "$scenario" in
        hold-interrupted) [ -d "$case_dir"/tmp/updates.*/ ] && [ ! -e "$case_dir"/tmp/updates.*/original ] ;;
        source-journal|source-quiesce) grep -Fq 'Could not confirm safe Update transaction retirement' "$case_dir/output" ;;
        *) [ -f "$case_dir"/tmp/updates.*/original/evidence ] && [ -f "$case_dir"/tmp/updates.*/user-data/evidence ] ;;
      esac || { cat "$case_dir/output" >&2; exit 1; }
      if grep -Fq 'Failed Update transaction retired.' "$case_dir/output"; then exit 1; fi ;;
  esac
  case "$scenario" in
    hold*) diff -r "$case_dir/hold-before" "$case_dir/locks"
      if grep -Fq 'ready for another Update or Repair' "$case_dir/output"; then exit 1; fi ;;
  esac
  printf 'PASS: %s exit=%s\n' "$scenario" "$rc"
  # Only remove the exact synthetic controller directory created by this case.
  controller=$(cat "$case_dir/controller-path")
  if [ -d "$controller" ]; then
    rm -f "$controller/controller.sh"
    rmdir "$controller"
  fi
done
printf 'PASS: real failure, signal, EXIT, owner and journal retention\n'

#!/bin/sh
# Prepare the two migration routes for the existing M3 preparation fixture.
# The ordinary route exercises its components and relocates its validated stage
# to stand in for an already activated tree. It never runs router activation.
set -eu
repo=$1 root=$2 locks=$3 shell=$4 route=$5
baseline=2399992eb8240107f1d2894f5d643aba6a4456a6
case "$root:$locks" in
  /tmp/mervlan_standalone_fixture.b0.*:/tmp/mervlan_tmp/selftest.mervlan-b0.*) ;;
  *) exit 2 ;;
esac
MERV_BASE=$root/jffs/addons/mervlan
MERV_STATE_ROOT=${MERV_BASE%/*}/mervlan_state
MERVLAN_BACKUP_DIR=${MERV_BASE%/*}/mervlan_backups
MERVLAN_BACKUP_DIR_OVERRIDE=$MERVLAN_BACKUP_DIR
MERVLAN_TMP_ROOT_OVERRIDE=$root/backup-tmp
MERVLAN_PUBLIC_ROOT_OVERRIDE=$root/public
MERVLAN_PUBLIC_RESULTS_OVERRIDE=$root/public/results
MERVLAN_WWW_USER_ROOT_OVERRIDE=$root/public
MERVLAN_UNDO_DIR_OVERRIDE=$root/undo
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$locks/mervlan_maintenance.lock
LOGROOT=$root/logs LOG_SYSLOG=0
export MERV_BASE MERV_STATE_ROOT LOGROOT LOG_SYSLOG MERVLAN_MAINTENANCE_LOCK_OVERRIDE
export MERVLAN_BACKUP_DIR_OVERRIDE MERVLAN_TMP_ROOT_OVERRIDE MERVLAN_PUBLIC_ROOT_OVERRIDE
export MERVLAN_PUBLIC_RESULTS_OVERRIDE MERVLAN_WWW_USER_ROOT_OVERRIDE MERVLAN_UNDO_DIR_OVERRIDE
mkdir -p "$MERV_BASE" "$root/build" "$root/public" "$root/logs" "$root/tmp" "$root/runtime"
mkdir -m 700 "$MERV_STATE_ROOT" "$MERVLAN_BACKUP_DIR"
git -C "$repo" -c tar.umask=0022 archive "$baseline" \
  functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt >"$root/original.tar"
tar -xf "$root/original.tar" -C "$MERV_BASE"
target=$root/build/mervlan-b0-target
mkdir "$target"
tar -xf "$root/original.tar" -C "$target"
cat >"$root/candidate.sha256" <<'HASHES'
42a23e164c65d5b8e896d2cde71d945aafdc379abda7a739510a014bd0367e8d  functions/update_mervlan.sh
94371f98f2709caea20cdfae53f545b57d5d576c84dd57c8b73950794c81d64f  functions/mervlan_recover.sh
1f936ad03d633089ed1150666fd6034f886fc0282a248e26cdf95183e77bba48  functions/update_mervlan_repair.sh
863335fd8b581dd9d4c8e8e88394a7bb93e7a45e47b237e3af96333c3006281f  settings/lib_owner_lock.sh
HASHES
while read -r hash path; do cp "$repo/$path" "$target/$path"; done <"$root/candidate.sha256"
(cd "$target" && sha256sum -c "$root/candidate.sha256" >/dev/null)
tar -czf "$root/target.tar.gz" -C "$root/build" mervlan-b0-target

old_update=$MERV_BASE/functions/update_mervlan.sh
old_recover=$MERV_BASE/functions/mervlan_recover.sh
grep -q 'version="0.112"' "$old_update"
grep -q 'version="0.18"' "$old_recover"
cp -p "$old_recover" "$root/recovery-0.18.sh"
"$shell" "$old_update" inventory legacy-cache
cmp -s "$old_recover" "$MERVLAN_BACKUP_DIR/recover.sh" || exit 1
# Keep opaque historical diagnostics outside the transaction paths.
printf '%s\n' 'previous transaction diagnostics' >"$MERVLAN_BACKUP_DIR/retained.log"
sha256sum "$MERVLAN_BACKUP_DIR/retained.log" >"$root/retained.sha256"
cp -p "$MERV_BASE/settings/settings.json" "$root/prior-settings.json"

. "$MERV_BASE/settings/var_settings.sh"
. "$MERV_BASE/settings/log_settings.sh"
. "$MERV_BASE/settings/lib_json.sh"
. "$MERV_BASE/settings/lib_owner_lock.sh"
. "$MERV_BASE/settings/lib_update_state.sh"
write_completed() {
  merv_update_journal_write previous-update completed local 0 1 0 0 0 none none none \
    "$root/tmp/updates.prior/stage" "$root/tmp/updates.prior/original" \
    "$MERVLAN_BACKUP_DIR/.mervlan.new.prior" "$MERVLAN_BACKUP_DIR/.mervlan.old.prior"
}
write_completed
merv_update_direct_admission_gate || exit 1

case "$route" in
  migration-update)
    . "$MERV_BASE/settings/lib_backup_state.sh"
    MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_BACKUP_DIR
    MERV_MAINTENANCE_RECOVERY_MARKER=$MERVLAN_BACKUP_DIR/.mervlan.recovery
    . "$MERV_BASE/settings/lib_maintenance_recovery.sh"
    {
      sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p;
        /^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p;
        /^CORE_STAGE_FILES=/,/^CORE_STAGE_DIRS=/p' "$old_update"
      printf '%s\n' 'old_update_inventory_refresh() {'
      sed -n '/run_update_step "backup inventory refresh"/,/UPDATE_PARTIAL=1;/p' "$old_update"
      printf '%s\n' '}'
      for fn in update_path_absent_authoritative update_changelog_version run_update_step \
        update_cleanup_files update_cleanup_tree update_filter_source_tree update_checksum_value \
        update_prepare_archive_metadata create_durable_preupdate_backup; do
        sed -n "/^$fn() {/,/^}/p" "$old_update"
      done
    } >"$root/ordinary-functions"
    . "$root/ordinary-functions"
    UPDATE_STEP_SEQ=0 MERV_UPDATE_STEP_DIR=$root/steps
    UPDATE_SOURCE=local TMP_BASE=$root/tmp/ordinary
    ARCHIVE=$TMP_BASE/mervlan.tar.gz RAW_ARCHIVE=$TMP_BASE/mervlan.tar
    mkdir -m 700 "$TMP_BASE"
    acquire_local_update_archive "$root/target.tar.gz" "$ARCHIVE" &&
      validate_update_archive_members "$ARCHIVE" || exit 1
    tar -xzf "$ARCHIVE" -C "$TMP_BASE"
    stage=$TMP_BASE/$UPDATE_ARCHIVE_TOPDIR
    update_filter_source_tree "$stage" && update_stage_core_valid "$stage" || exit 1
    create_durable_preupdate_backup "$MERV_BASE" || exit 1
    sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" >>"$root/retained.sha256"
    cmp -s "$old_recover" "$MERVLAN_BACKUP_DIR/recover.sh" || exit 1
    printf '%s\n' 'PASS Update 0.112 stage admission and ordinary backup with Recovery 0.18'

    merv_owner_lock_acquire "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" 0 0 migration-fixture
    MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_MAINTENANCE_DELEGATION_KIND=update
    MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
    export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_MAINTENANCE_DELEGATION_KIND
    export MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
    cp -p "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE/owner" "$root/ordinary-owner"
    merv_update_quiesce_begin migration-fixture
    merv_update_journal_write migration-fixture node-sync local 0 1 1 1 0 none
    mv "$MERV_BASE" "$root/pre-activation"
    mv "$stage" "$MERV_BASE"
    UPDATE_PARTIAL=0
    old_update_inventory_refresh
    [ "$UPDATE_PARTIAL" = 0 ] && cmp -s "$root/ordinary-owner" "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE/owner" || exit 1
    merv_update_quiesce_clear && write_completed &&
      merv_owner_lock_release "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" "$MERV_UPDATE_OWNER_NONCE" || exit 1
    unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_MAINTENANCE_DELEGATION_KIND
    unset MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
    printf '%s\n' 'PASS 0.112 post-activation inventory invocation refreshed the cache under the original owner'
    ;;
  migration-repair)
    mkdir "$root/repair-proc" "$root/repair-tmp"
    printf 'MemAvailable: 400000 kB\n' >"$root/meminfo"
    MERV_REPAIR_TEST_ONLY=1 MERV_REPAIR_TMP_ROOT="$root/repair-tmp" MERV_REPAIR_PROC_ROOT="$root/repair-proc" \
      MERV_REPAIR_MEMINFO="$root/meminfo" MERV_REPAIR_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
      MERV_REPAIR_LOCK="$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" MERV_REPAIR_LEGACY_LOCK_ROOT="$locks" \
      MERV_REPAIR_ACTION_LOCK="$locks/mervlan_action.lock" MERV_REPAIR_MANAGER_LOCK="$locks/mervlan_manager.lock" \
      FULL=0 "$shell" "$target/functions/update_mervlan_repair.sh" local "$root/target.tar.gz"
    diff -r "$target" "$MERV_BASE"
    cmp -s "$root/recovery-0.18.sh" "$MERVLAN_BACKUP_DIR/recover.sh" || exit 1
    printf '%s\n' 'PASS standalone Adaptive Repair installed the guarded files and left Recovery 0.18 cached'

    mv "$old_recover" "$root/recover-source.saved"
    "$shell" "$old_update" inventory obstructed-cache >"$root/inventory.log" 2>&1
    grep -Fq 'Emergency recovery helper is unavailable' "$LOGROOT/cli_output.log"
    cmp -s "$root/recovery-0.18.sh" "$MERVLAN_BACKUP_DIR/recover.sh" || exit 1
    mv "$root/recover-source.saved" "$old_recover"
    printf '%s\n' 'PASS inventory exited zero on cache failure, leaving the old helper in place'
    for journal in "$MERVLAN_BACKUP_DIR"/mervlan.repair.*/journal; do
      grep -qx 'state=committed' "$journal"
      sha256sum "$journal" "${journal%/*}/recover.sh" >>"$root/retained.sha256"
    done
    ;;
  *) exit 2 ;;
esac

compare_cache() {
  for mapping in functions/mervlan_recover.sh:recover.sh:700 \
    settings/lib_update_state.sh:update_state.sh:600 settings/lib_maintenance_recovery.sh:recovery_state.sh:600; do
    path=${mapping%%:*} file=${mapping#*:} mode=${mapping##*:}
    file=$MERVLAN_BACKUP_DIR/${file%:*}
    [ ! -L "$file" ] && [ "$(stat -c '%a' "$file")" = "$mode" ] && cmp -s "$MERV_BASE/$path" "$file" || return 1
  done
}
[ "$route" != migration-update ] || compare_cache
"$shell" "$old_update" inventory guarded-cache
compare_cache
MERVLAN_RECOVERY_BACKUP_ROOT=$MERVLAN_BACKUP_DIR MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT \
  "$shell" "$MERVLAN_BACKUP_DIR/recover.sh" update-status | grep -qx 'ordinary_update_recovery=clear'
if [ "$route" = migration-update ]; then
  MERVLAN_RECOVERY_BACKUP_ROOT=$MERVLAN_BACKUP_DIR MERVLAN_RECOVERY_TMP_ROOT=$root/archive-check \
    "$shell" "$MERVLAN_BACKUP_DIR/recover.sh" check "$UPDATE_BACKUP_ID"
fi
(cd "$MERV_BASE" && sha256sum -c "$root/candidate.sha256" >/dev/null)
cmp -s "$root/prior-settings.json" "$MERV_BASE/settings/settings.json"
sha256sum -c "$root/retained.sha256" >/dev/null
printf '%s\n' 'PASS public inventory and cached Recovery status verified all three cache identities and modes'

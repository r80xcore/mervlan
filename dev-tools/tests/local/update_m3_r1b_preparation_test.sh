#!/bin/sh
# Synthetic-only qualification of the otherwise unreachable preparation helpers.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
WORK=/tmp/mervlan-m3-r1b-test.$$
(umask 077; mkdir "$WORK") || exit 1
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
UPDATER=$ROOT/functions/update_mervlan.sh
sed -n '/^# BEGIN M3 PREPARATION HELPERS$/,/^# END M3 PREPARATION HELPERS$/p' "$UPDATER" >"$WORK/helpers"
sed -n '/^update_m3_sha256_init() {/,/^}$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^update_m3_sha256() {/,/^}$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^update_tree_valid() {/,/^}$/p' "$UPDATER" | sed 's/^update_tree_valid()/update_tree_valid_real()/' >>"$WORK/helpers"
sed -n '/^update_path_absent_authoritative() {/,/^}$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^update_path_size_kb() {/,/^}$/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^update_m3_sha256() {/,/^}$/p' "$UPDATER" | sed 's/^update_m3_sha256()/update_m3_sha256_real()/' >>"$WORK/helpers"
for fn in update_m3_target_state_valid update_m3_recovery_target_valid update_m3_publication_target_code_valid update_m3_repair_input_cohort_valid update_m3_boot_private_dir \
  update_m3_private_candidate update_m3_publication_recovery_ready; do
  sed -n "/^$fn() {/,/^}/p" "$UPDATER" >>"$WORK/helpers"
done
sed -n '/^update_m3_trees_equal() (/,/^)/p;
  /^update_m3_recovery_upgrade() (/,/^)/p' "$UPDATER" >>"$WORK/helpers"
sed -n '/^merv_owner_lock_path_chain_safe() {/,/^}/p' "$ROOT/settings/lib_owner_lock.sh" >>"$WORK/helpers"
. "$WORK/helpers"
update_m3_sha256_init || { echo 'FAIL: SHA-256 provider initialization' >&2; exit 1; }
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() { if "$@"; then fail "unexpected success: $*"; fi; }
warn() { :; }
error() { printf '%s\n' "$*" >&2; }
info() { :; }
TMP_DIR=$WORK/tmp
TMP_BASE=$TMP_DIR/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz
RAW_ARCHIVE=$TMP_BASE/mervlan.tar
STAGE_DIR=$TMP_BASE/stage
UPDATE_ORIGINAL_DIR=$TMP_BASE/original
MERV_BASE=$WORK/installed
MERV_MAC_DB_ACTIVE=$WORK/active.db
MERVLAN_BACKUP_DIR=$WORK/backups
MERV_UPDATE_QUIESCE_FILE=$WORK/quiesce
UPDATE_JFFS_RESERVE_KB=1
MERV_STATE_ROOT=$WORK/state
UPDATE_MAINTENANCE_LOCK_OWNED=1 MERV_UPDATE_OWNER_PID=$$ UPDATE_QUIESCE_ACTIVE=1 UPDATE_RUN_ID=test-run
UPDATE_PRESERVE_TMP=0 BACKUP_READY=0
CORE_STAGE_FILES='install.sh functions/update_mervlan.sh functions/target_only.sh settings/settings.json'
CORE_STAGE_DIRS='functions settings www'
mkdir -p "$TMP_BASE" "$MERVLAN_BACKUP_DIR" "$MERV_BASE/functions" "$MERV_BASE/settings" "$MERV_BASE/www"
chmod 700 "$TMP_BASE"
printf 'run_id=test-run\n' >"$MERV_UPDATE_QUIESCE_FILE"
for f in install.sh uninstall.sh changelog.txt mervlan.asp functions/update_mervlan.sh functions/mervlan_boot.sh functions/mervlan_wan.sh settings/settings.json www/index.html; do
  printf 'fixture\n' >"$MERV_BASE/$f"
done
chmod 700 "$MERV_BASE/functions/mervlan_wan.sh"
printf '#!/bin/sh\nexit 0\n' >"$MERV_BASE/functions/update_mervlan_repair.sh"
chmod 755 "$MERV_BASE/functions/update_mervlan_repair.sh"
printf 'format=2\ncohort=control-plane\n' >"$MERV_BASE/functions/update_mervlan_repair.manifest"
printf '#!/bin/sh\n[ "${RECOVERY_FAIL:-0}" = 0 ]\n' >"$MERV_BASE/functions/mervlan_recover.sh"
chmod 700 "$MERV_BASE/functions/mervlan_recover.sh"
printf 'recovery-state\n' >"$MERV_BASE/settings/lib_maintenance_recovery.sh"
printf 'update-state\n' >"$MERV_BASE/settings/lib_update_state.sh"
for rel in settings/var_settings.sh settings/log_settings.sh settings/lib_identity.sh settings/lib_owner_lock.sh \
    settings/lib_action_lock.sh settings/lib_json.sh settings/lib_ssh_trust.sh settings/lib_ssh.sh \
    settings/lib_radio.sh settings/lib_mervqt.sh settings/lib_action_ack.sh settings/lib_node_reconcile.sh \
    settings/lib_node_jobs.sh settings/lib_ssid_filter.sh settings/lib_br0_guard.sh settings/mac_shield_snapshot.sh \
    templates/mervlan_templates.sh functions/mervlan_boot.sh functions/hw_probe.sh; do
  mkdir -p "$MERV_BASE/$(dirname "$rel")"
  cp -p "$ROOT/$rel" "$MERV_BASE/$rel"
done
_update_private_dir=$WORK/controller
mkdir -p "$_update_private_dir/parent/settings"
chmod 700 "$MERVLAN_BACKUP_DIR"
cp -p "$MERV_BASE/settings/lib_update_state.sh" "$MERV_BASE/settings/lib_maintenance_recovery.sh" "$_update_private_dir/parent/settings/"
UPDATE_M3_PARENT_PROFILE=$(
  for file in lib_update_state lib_maintenance_recovery; do
    digest=$(update_m3_sha256 "$MERV_BASE/settings/$file.sh") || exit 1
    printf '%s parent settings/%s.sh\n' "$digest" "$file"
  done
)
mkdir -p "$WORK/build/package"
cp -pR "$MERV_BASE"/. "$WORK/build/package/"
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755)
    mkdir -p "$WORK/build/package/$(dirname "$rel")"
    cp "$ROOT/$rel" "$WORK/build/package/$rel"
    chmod "$mode" "$WORK/build/package/$rel" ;;
  esac
done <"$ROOT/functions/update_mervlan_repair.manifest"
printf 'target-only\n' >"$WORK/build/package/functions/target_only.sh"
tar -czf "$WORK/target.tar.gz" -C "$WORK/build" package
cp -pR "$WORK/build/package" "$STAGE_DIR"

# These doubles model the surrounding owner, storage, filter, Recovery and
# journal contracts; they do not qualify actual router ownership or Recovery.
merv_update_owner_context_valid() { [ "${OWNER_OK:-1}" = 1 ]; }
merv_update_quiesce_active() { [ "${QUIESCE_OK:-1}" = 1 ]; }
update_require_space_kb() { [ "${SPACE_OK:-1}" = 1 ] || exit 1; }
update_filter_source_tree() { :; }
update_tree_valid() { update_tree_valid_real "$@" || return 1; echo original-verified >>"$WORK/order"; }
create_durable_preupdate_backup() {
  [ "${BACKUP_FAIL:-0}" = 0 ] || return 1
  [ "$1" = "$UPDATE_ORIGINAL_DIR" ] || return 1
  [ "${RECOVERY_FAIL:-0}" = 0 ] || return 1
  UPDATE_BACKUP_ID=mervlan.backup.fixture.tar.gz
  UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID
  printf archive >"$UPDATE_BACKUP_FINAL"
  printf metadata >"$UPDATE_BACKUP_FINAL.meta"
  UPDATE_BACKUP_ARCHIVE_OK=1
  echo durable-checked >>"$WORK/order"
}
update_m3_boot_controller_valid() { :; }
update_m3_publication_parent_valid() { :; }
cp() {
  command cp "$@" || return 1
  case "${HELPER_FAIL:-0}:${2:-}" in
    1:"$MERVLAN_BACKUP_DIR"/.recover.sh.*) printf 'damaged private candidate\n' >>"$2" ;;
  esac
}
update_record_phase() {
  update_m3_publication_recovery_ready || return 1
  echo helpers-checked >>"$WORK/order"
  [ "${JOURNAL_FAIL:-0}" = 0 ] && [ "$2" = "$UPDATE_BACKUP_FINAL" ] || return 1
  printf 'backup=%s\n' "$2" >"$WORK/journal"
  echo journal-persisted >>"$WORK/order"
}
merv_update_journal_active() { :; }
merv_update_journal_get() {
  case "$1" in run_id) echo "$UPDATE_RUN_ID" ;; phase) echo backup ;; backup_ready|quiesced) echo 1 ;; activation_started) echo 0 ;; archive_path) echo "$ARCHIVE" ;; original_path) echo "$UPDATE_ORIGINAL_DIR" ;; detail) echo "$UPDATE_BACKUP_FINAL" ;; *) return 1 ;; esac
}

# One local acquisition, then all checks use that private copy. Simulate the
# remote downloader once as well; neither preparation helper may invoke it.
acquire_local_update_archive "$WORK/target.tar.gz" "$ARCHIVE" || fail acquisition
printf 'local\n' >"$WORK/acquisitions"
update_m3_freeze_source || fail freeze
download_update_archive() { printf 'remote\n' >>"$WORK/acquisitions"; cp "$WORK/target.tar.gz" "$ARCHIVE"; }
download_update_archive synthetic "$ARCHIVE"
update_m3_freeze_source || fail remote-freeze
[ "$(wc -l <"$WORK/acquisitions" | tr -d ' ')" = 2 ] || fail 'duplicate acquisition'
[ "${#UPDATE_M3_ARCHIVE_SHA256}" = 64 ] || fail digest
echo source-validated >"$WORK/order"
[ ! -e "$MERV_BASE/functions/target_only.sh" ] || fail 'original contains target-only file'
update_tree_valid_real "$MERV_BASE" || fail 'older original structural contract'
reject update_stage_core_valid "$MERV_BASE"
update_stage_core_valid "$STAGE_DIR" || fail 'target core contract'
mv "$STAGE_DIR/functions/target_only.sh" "$WORK/target-only"
reject update_stage_core_valid "$STAGE_DIR"
mv "$WORK/target-only" "$STAGE_DIR/functions/target_only.sh"
cp "$ARCHIVE" "$WORK/saved-archive"
printf x | dd of="$ARCHIVE" bs=1 seek=10 conv=notrunc 2>/dev/null
reject update_m3_archive_unchanged
cp "$WORK/saved-archive" "$ARCHIVE"
update_m3_archive_unchanged || fail restored-archive

# The byte cap applies to Repair preparation, not the normal Update helper.
dd if=/dev/zero of="$ARCHIVE" bs=1024 count=8193 2>/dev/null
reject update_m3_freeze_source
cp "$WORK/saved-archive" "$ARCHIVE"
update_m3_freeze_source || fail re-freeze
rm -rf "$TMP_BASE/m3-source-check"
rm "$STAGE_DIR/functions/update_mervlan_repair.sh"
(reject update_m3_bind_stage)
cp "$WORK/build/package/functions/update_mervlan_repair.sh" "$STAGE_DIR/functions/"
rm -rf "$TMP_BASE/m3-source-check"
rm "$STAGE_DIR/functions/update_mervlan_repair.manifest"
(reject update_m3_bind_stage)
cp "$WORK/build/package/functions/update_mervlan_repair.manifest" "$STAGE_DIR/functions/"
rm -rf "$TMP_BASE/m3-source-check"
printf changed >>"$STAGE_DIR/functions/update_mervlan_repair.sh"
(reject update_m3_bind_stage)
cp "$WORK/build/package/functions/update_mervlan_repair.sh" "$STAGE_DIR/functions/"
rm -rf "$TMP_BASE/m3-source-check"
update_m3_sha256() { case "$1" in */functions/update_mervlan_repair.sh) return 1 ;; *) update_m3_sha256_real "$@" ;; esac; }
(reject update_m3_bind_stage)
. "$WORK/helpers"
rm -rf "$TMP_BASE/m3-source-check"
(
  update_m3_bind_stage || fail stage-binding
  [ "${#UPDATE_M3_ENGINE_SHA256}" = 64 ] && [ "${#UPDATE_M3_MANIFEST_SHA256}" = 64 ] || fail identity

  OWNER_OK=0
  (reject update_m3_prepare_original)
  OWNER_OK=1 QUIESCE_OK=0
  (reject update_m3_prepare_original)
  QUIESCE_OK=1
  mv "$MERV_BASE/functions/mervlan_boot.sh" "$WORK/missing"
  (reject update_m3_prepare_original)
  mv "$WORK/missing" "$MERV_BASE/functions/mervlan_boot.sh"
  rm -rf "$UPDATE_ORIGINAL_DIR"
  ln -s "$WORK" "$UPDATE_ORIGINAL_DIR"
  (reject update_m3_prepare_original)
  rm "$UPDATE_ORIGINAL_DIR"
  for fault in BACKUP_FAIL RECOVERY_FAIL HELPER_FAIL JOURNAL_FAIL; do
    rm -rf "$UPDATE_ORIGINAL_DIR"
    export "$fault=1"
    (
      reject update_m3_prepare_original
      [ "$UPDATE_M3_ORIGINAL_READY" = 0 ] || fail "readiness on $fault"
    )
    export "$fault=0"
  done
  rm -rf "$UPDATE_ORIGINAL_DIR"
  printf 'source-validated\n' >"$WORK/order"
  update_m3_prepare_original || fail original-readiness
  [ "$UPDATE_M3_SOURCE_READY:$UPDATE_M3_STAGE_READY:$UPDATE_M3_ORIGINAL_READY:$BACKUP_READY" = 1:1:1:1 ] || fail readiness
  printf 'readiness-granted\n' >>"$WORK/order"
  printf 'source-validated\noriginal-verified\ndurable-checked\nhelpers-checked\njournal-persisted\nreadiness-granted\n' >"$WORK/expected"
  cmp -s "$WORK/order" "$WORK/expected" || { cat "$WORK/order" >&2; fail order; }
  # Exercise direct revalidation after readiness, not the bind-stage wrapper.
  cp "$UPDATE_BACKUP_FINAL" "$WORK/backup-evidence"
  cp "$UPDATE_BACKUP_FINAL.meta" "$WORK/metadata-evidence"
  cp "$WORK/journal" "$WORK/journal-evidence"
  printf x | dd of="$ARCHIVE" bs=1 seek=10 conv=notrunc 2>/dev/null
  reject update_m3_archive_unchanged
  [ "$UPDATE_M3_SOURCE_READY:$UPDATE_M3_STAGE_READY:$UPDATE_M3_ORIGINAL_READY" = 0:0:0 ] || fail 'direct digest mismatch retained readiness'
  [ "$BACKUP_READY" = 1 ] && cmp -s "$UPDATE_BACKUP_FINAL" "$WORK/backup-evidence" &&
    cmp -s "$UPDATE_BACKUP_FINAL.meta" "$WORK/metadata-evidence" &&
    cmp -s "$WORK/journal" "$WORK/journal-evidence" || fail 'backup or journal evidence changed'
  cp "$WORK/saved-archive" "$ARCHIVE"
  update_m3_archive_unchanged || fail 'restored archive identity'
  [ "$UPDATE_M3_SOURCE_READY:$UPDATE_M3_STAGE_READY:$UPDATE_M3_ORIGINAL_READY" = 0:0:0 ] || fail 'restored bytes revived readiness'

  # Independently exercise absent, unsafe, invalid-size and provider failures.
  reset_flags() { UPDATE_M3_SOURCE_READY=1 UPDATE_M3_STAGE_READY=1 UPDATE_M3_ORIGINAL_READY=1; }
  assert_revoked() { [ "$UPDATE_M3_SOURCE_READY:$UPDATE_M3_STAGE_READY:$UPDATE_M3_ORIGINAL_READY:$BACKUP_READY" = 0:0:0:1 ] || fail "$1"; }
  rm "$ARCHIVE"
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'missing archive'
  ln -s "$WORK/saved-archive" "$ARCHIVE"
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'symlink archive'
  rm "$ARCHIVE"
  mkdir "$ARCHIVE"
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'nonregular archive'
  rmdir "$ARCHIVE"
  : >"$ARCHIVE"
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'empty archive'
  dd if=/dev/zero of="$ARCHIVE" bs=1024 count=8193 2>/dev/null
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'oversized archive'
  cp "$WORK/saved-archive" "$ARCHIVE"
  printf x >>"$ARCHIVE"
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'size mismatch'
  cp "$WORK/saved-archive" "$ARCHIVE"
  saved_bytes=$UPDATE_M3_ARCHIVE_BYTES
  UPDATE_M3_ARCHIVE_BYTES=bad
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'invalid expected size'
  UPDATE_M3_ARCHIVE_BYTES=$saved_bytes
  update_m3_sha256() { return 1; }
  reset_flags; reject update_m3_archive_unchanged; assert_revoked 'SHA provider failure'
  . "$WORK/helpers"
  cmp -s "$UPDATE_BACKUP_FINAL" "$WORK/backup-evidence" &&
    cmp -s "$UPDATE_BACKUP_FINAL.meta" "$WORK/metadata-evidence" &&
    cmp -s "$WORK/journal" "$WORK/journal-evidence" || fail 'failure tests changed recovery evidence'

)
# A fresh controller must complete preparation to grant readiness again.
update_m3_freeze_source || fail 'requalification freeze'
rm -rf "$TMP_BASE/m3-source-check"
update_m3_bind_stage || fail 'requalification stage'
rm -rf "$UPDATE_ORIGINAL_DIR"
update_m3_prepare_original || fail 'requalification original'
[ "$UPDATE_M3_SOURCE_READY:$UPDATE_M3_STAGE_READY:$UPDATE_M3_ORIGINAL_READY" = 1:1:1 ] || fail requalification
echo 'PASS: M3 R1B isolated source and original preparation'

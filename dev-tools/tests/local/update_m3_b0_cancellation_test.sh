#!/bin/sh
# Frozen B0 ordinary pre-activation cancellation characterization.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
baseline=f84b598929aa7fd5ce96b3500dfeb5113e576e05
root=$(mktemp -d /tmp/mervlan-m3-b0-cancel.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
shell=$(readlink "/proc/$$/exe")
case "$shell" in *busybox*) ln -s "$shell" "$root/ash"; shell=$root/ash ;; esac

git -C "$repo" show "$baseline:functions/update_mervlan.sh" >"$root/b0-update.sh"
[ "$(sha256sum "$root/b0-update.sh" | cut -d ' ' -f1)" = 7bb9dcdd0593d156f1a0d7ff15002790a3fff3759c655d7513251d0038440fff ] || exit 1
for fn in update_record_phase update_mark_recovery_required update_path_size_kb \
  cleanup_tmp update_cleanup_on_exit handle_update_signal update_activation_started; do
  sed -n "/^$fn() {/,/^}/p" "$root/b0-update.sh"
done >"$root/functions"
git -C "$repo" show "$baseline:settings/lib_update_state.sh" >"$root/b0-state.sh"
mkdir "$root/cases"

for scenario in before-candidate retained-candidate; do
  case_dir=$root/cases/$scenario
  mkdir -p "$case_dir/state" "$case_dir/locks" "$case_dir/backups" "$case_dir/tmp" \
    "$case_dir/original/.backup_state/mac"
  chmod 700 "$case_dir" "$case_dir/state" "$case_dir/locks" "$case_dir/backups" "$case_dir/tmp"
  printf '%s\n' synthetic-mac-evidence >"$case_dir/original/.backup_state/mac/active.db"
  tar -czf "$case_dir/backups/unbound-mac.backup.tar.gz" -C "$case_dir/original" .
  printf 'format=1\narchive=unbound-mac.backup.tar.gz\nalgorithm=md5\nchecksum=%s\n' \
    "$(md5sum "$case_dir/backups/unbound-mac.backup.tar.gz" | cut -d ' ' -f1)" \
    >"$case_dir/backups/unbound-mac.backup.tar.gz.meta"
  sha256sum "$case_dir/backups/unbound-mac.backup.tar.gz" "$case_dir/backups/unbound-mac.backup.tar.gz.meta" \
    >"$case_dir/archive.sha256"
  cat >"$case_dir/driver" <<'DRIVER'
#!/bin/sh
set -eu
repo=$1 root=$2 case_dir=$3 scenario=$4
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$root/b0-state.sh"
. "$root/functions"
error() { :; }
warn() { :; }
info() { :; }
update_abort_node_pool() { return 0; }
update_remove_jffs_stage() { return 0; }
restore_update_original_tree() { printf called >"$case_dir/unexpected-restore"; return 1; }
MERV_BASE=$case_dir/original MERV_STATE_ROOT=$case_dir/state
MERV_UPDATE_JOURNAL=$case_dir/state/update.journal MERV_UPDATE_QUIESCE_FILE=$case_dir/state/update.quiesce
MERVLAN_BACKUP_DIR=$case_dir/backups MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$case_dir/locks/mervlan_maintenance.lock
UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
UPDATE_RUN_ID=b0-cancel-$$ TMP_DIR=$case_dir/tmp
TMP_BASE=$TMP_DIR/updates.$$ ARCHIVE=$TMP_BASE/mervlan.tar.gz
STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
UPDATE_BACKUP_ID=unbound-mac.backup.tar.gz
UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID
UPDATE_JFFS_STAGE= UPDATE_JFFS_OLD=
UPDATE_RC3_MANAGER_BARRIER_OWNED=0 UPDATE_RC3_ACTION_BARRIER_RELEASE=0
UPDATE_POOL_ABORT_FAILED=0 UPDATE_RECOVERY_REQUIRED=0 UPDATE_PRESERVE_TMP=0 UPDATE_PRESERVE_JFFS=0
UPDATE_ACTIVATION_STARTED=0 DESTRUCTIVE_TOUCHED=0 TEARDOWN_DONE=0 UPDATE_NODES_TOUCHED=0
UPDATE_SUCCESS_FINALIZING=0 UPDATE_SIGNAL_HANDLING=0 BACKUP_READY=1 MAC_DB_BACKUP_PRESENT=0
(umask 077; mkdir "$TMP_BASE" && mkdir "$UPDATE_ORIGINAL_DIR")
printf '%s\n' synthetic-target >"$ARCHIVE"
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 fixture || exit 91
UPDATE_MAINTENANCE_LOCK_NONCE=$MERV_LOCK_NONCE
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
merv_update_quiesce_begin "$UPDATE_RUN_ID"
merv_update_journal_write "$UPDATE_RUN_ID" backup ref 0 1 1 0 0 "$UPDATE_BACKUP_FINAL" \
  "$TMP_BASE" "$ARCHIVE" "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR"
if [ "$scenario" = retained-candidate ]; then
  archive_hash=$(sha256sum "$ARCHIVE" | cut -d ' ' -f1)
  backup_hash=$(sha256sum "$UPDATE_BACKUP_FINAL" | cut -d ' ' -f1)
  meta_hash=$(sha256sum "$UPDATE_BACKUP_FINAL.meta" | cut -d ' ' -f1)
  journal_hash=$(sha256sum "$MERV_UPDATE_JOURNAL" | cut -d ' ' -f1)
  quiesce_hash=$(sha256sum "$MERV_UPDATE_QUIESCE_FILE" | cut -d ' ' -f1)
  candidate=$MERV_STATE_ROOT/update.prepare.$journal_hash.$quiesce_hash
  printf 'format=2\ncombined_run=%s\nstate=prepared\ntmp_base=%s\narchive_sha256=%s\nbackup_id=%s\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=0\n' \
    "$UPDATE_RUN_ID" "$TMP_BASE" "$archive_hash" "$UPDATE_BACKUP_ID" "$backup_hash" "$meta_hash" \
    "$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" >"$candidate"
  chmod 600 "$candidate"
  sha256sum "$candidate" >"$case_dir/candidate.sha256"
  printf '%s\n' "$candidate" >"$case_dir/candidate.path"
fi
sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" >"$case_dir/lifecycle.sha256"
printf '%s\n' "$TMP_BASE" >"$case_dir/workspace.path"
if update_activation_started; then exit 81; fi
printf '%s:%s:%s:%s\n' "$DESTRUCTIVE_TOUCHED" "$UPDATE_ACTIVATION_STARTED" "$TEARDOWN_DONE" "$UPDATE_NODES_TOUCHED" >"$case_dir/boundary.flags"
trap update_cleanup_on_exit EXIT
trap 'handle_update_signal 143' TERM
kill -TERM "$$"
DRIVER
  chmod 700 "$case_dir/driver"
  rc=0
  "$shell" "$case_dir/driver" "$repo" "$root" "$case_dir" "$scenario" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 143 ] || { printf 'FAIL B0 cancellation %s rc=%s\n' "$scenario" "$rc" >&2; exit 1; }
  [ "$(cat "$case_dir/boundary.flags")" = 0:0:0:0 ] || exit 1
  workspace=$(cat "$case_dir/workspace.path")
  [ ! -e "$case_dir/locks/mervlan_maintenance.lock" ] && [ ! -e "$workspace" ] &&
    [ ! -e "$case_dir/unexpected-restore" ] || exit 1
  sha256sum -c "$case_dir/lifecycle.sha256" >/dev/null
  sha256sum -c "$case_dir/archive.sha256" >/dev/null
  tar -tzf "$case_dir/backups/unbound-mac.backup.tar.gz" | grep -q '\.backup_state/mac/active.db$' || exit 1
  case "$scenario" in
    before-candidate)
      if find "$case_dir/state" -maxdepth 1 -name 'update.prepare.*' -print | grep -q .; then exit 1; fi ;;
    retained-candidate)
      candidate=$(cat "$case_dir/candidate.path")
      [ -f "$candidate" ] && sha256sum -c "$case_dir/candidate.sha256" >/dev/null || exit 1 ;;
  esac
  printf 'PASS frozen B0 cancellation %s retained its observed lifecycle state\n' "$scenario"
done

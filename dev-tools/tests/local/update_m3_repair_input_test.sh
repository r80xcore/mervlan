#!/bin/sh
# Isolated preparation only. Ownership/controller and journal are synthetic;
# archive binding, cohort checks and private input validation are production.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=/tmp/mervlan-m3-repair-input.$$.$(date +%s)
(umask 077; mkdir "$work") || exit 1
trap 'rm -rf "$work"' EXIT HUP INT TERM
src=$repo/functions/update_mervlan.sh
sed -n '/^# BEGIN M3 PREPARATION HELPERS$/,/^# END M3 PREPARATION HELPERS$/p' "$src" >"$work/helpers"
sed -n '/^# BEGIN M3 PREPUBLICATION COORDINATION$/,/^# END M3 PREPUBLICATION COORDINATION$/p' "$src" >>"$work/helpers"
sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p' "$src" >>"$work/helpers"
sed -n '/^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p' "$src" >>"$work/helpers"
sed -n '/^update_m3_sha256_init() {/,/^}$/p' "$src" >>"$work/helpers"
for fn in update_path_absent_authoritative update_m3_sha256 update_tree_valid update_m3_boot_private_dir update_path_size_kb update_require_space_kb update_m3_publication_target_code_valid update_m3_target_state_valid update_m3_recovery_target_valid; do sed -n "/^$fn() {/,/^}/p" "$src" >>"$work/helpers"; done
sed -n '/^update_m3_target_entries_valid() {/,/^}/p' "$src" >>"$work/helpers"
sed -n '/^update_m3_trees_equal() (/,/^)/p' "$src" >>"$work/helpers"
. "$work/helpers"
update_m3_sha256_init || { echo 'FAIL: SHA-256 provider initialization' >&2; exit 1; }
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() { if "$@"; then fail "unexpected success: $*"; fi; }
warn() { :; }
fail_update() { fail 'unexpected ordinary space failure'; }
update_fs_stats_kb() {
  case "$1" in
    "$TMP_DIR") printf '%s\n' "$1" >"$work/freeze-path"; printf '%s\n' "${FREEZE_STATS:-100000|90000}" ;;
    "$_update_private_dir") printf '%s\n' "$1" >"$work/capacity-path"; printf '%s\n' "${CAPACITY_STATS-100000|90000}" ;;
    *) return 1 ;;
  esac
}
cp() {
  if [ "${INJECT_SOURCE_COPY_FAIL:-0}" = 1 ] &&
     [ "${2:-}" = "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT" ]; then
    mkdir -p "$3" && printf partial >"$3/partial"
    return 1
  fi
  command cp "$@"
}
update_filter_source_tree() { :; }
update_m3_boot_controller_valid() { [ "${CONTROLLER_OK:-1}" = 1 ]; }
update_m3_parent_late_valid() { :; }
merv_update_owner_context_valid() { [ "${OWNER_OK:-1}" = 1 ]; }
merv_update_quiesce_active() { :; }
merv_update_journal_active() { [ -f "$work/journal" ]; }
merv_update_journal_get() { sed -n "s/^$1=//p" "$work/journal"; }
TMP_DIR=$work/tmp TMP_BASE=$work/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz RAW_ARCHIVE=$TMP_BASE/mervlan.tar STAGE_DIR=$TMP_BASE/stage
UPDATE_ORIGINAL_DIR=$TMP_BASE/original MERV_BASE=$work/live MERVLAN_BACKUP_DIR=$work/backups MERV_STATE_ROOT=$work/state
MERV_UPDATE_QUIESCE_FILE=$work/quiesce _update_private_dir=$work/controller
UPDATE_MAINTENANCE_LOCK_OWNED=1 MERV_UPDATE_OWNER_PID=$$ UPDATE_QUIESCE_ACTIVE=1 UPDATE_RUN_ID=run1
DESTRUCTIVE_TOUCHED=0 UPDATE_ACTIVATION_STARTED=0 TEARDOWN_DONE=0 BACKUP_READY=1
UPDATE_M3_PREPARATION_ENTERED=1 UPDATE_M3_PREPARATION_RUN=run1 UPDATE_M3_PREPUBLICATION_READY=1 UPDATE_M3_PREPUBLICATION_RUN=run1
UPDATE_M3_PARENT_LATE_READY=1 UPDATE_M3_PROBE_READY=1
UPDATE_M3_BOOT_READY=1 UPDATE_M3_BOOT_RUN=run1 UPDATE_M3_BOOT_LIVE=$MERV_BASE
CORE_STAGE_FILES='functions/update_mervlan_repair.sh' CORE_STAGE_DIRS='functions'
mkdir -p "$TMP_BASE" "$MERV_BASE" "$MERVLAN_BACKUP_DIR" "$_update_private_dir" "$work/build/mervlan-target"
chmod 700 "$TMP_BASE" "$_update_private_dir"
printf 'run_id=run1\n' >"$MERV_UPDATE_QUIESCE_FILE"
# The exact reviewed cohort supplies harmless target bytes. No Repair code is run.
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755)
    case "$rel" in */*) mkdir -p "$work/build/mervlan-target/${rel%/*}" ;; esac
    cp "$repo/$rel" "$work/build/mervlan-target/$rel"; chmod "$mode" "$work/build/mervlan-target/$rel" ;;
  esac
done <"$repo/functions/update_mervlan_repair.manifest"
# Root-level rows remain files, not accidental parent directories.
for f in changelog.txt mervlan.asp install.sh uninstall.sh; do [ ! -d "$work/build/mervlan-target/$f" ] || fail "unexpected directory $f"; done
tar -czf "$work/target.tar.gz" -C "$work/build" mervlan-target
UPDATE_SOURCE=local UPDATE_LOCAL_ARCHIVE=$work/target.tar.gz
update_m3_acquire_selected_source || fail 'single source acquisition'
cp -pR "$work/build/mervlan-target" "$STAGE_DIR"
mkdir -p "$UPDATE_ORIGINAL_DIR/functions" "$UPDATE_ORIGINAL_DIR/settings" "$UPDATE_ORIGINAL_DIR/www"
for f in install.sh uninstall.sh changelog.txt mervlan.asp functions/update_mervlan.sh functions/mervlan_boot.sh functions/mervlan_wan.sh settings/settings.json www/index.html; do printf original >"$UPDATE_ORIGINAL_DIR/$f"; done
chmod 700 "$UPDATE_ORIGINAL_DIR/functions/mervlan_wan.sh"
printf '#!/bin/sh\n[ "$1" = check ] && [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/$2")" = backup ] && [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/$2.meta")" = metadata ]\n' >"$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh"
printf recovery >"$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh"
printf update >"$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh"
chmod 700 "$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh"
cp "$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
chmod 700 "$MERVLAN_BACKUP_DIR/recover.sh"; chmod 600 "$MERVLAN_BACKUP_DIR/recovery_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-live-original-check"
mkdir "$TMP_BASE/m3-backup-original-check"
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-backup-original-check/original"
UPDATE_BACKUP_ID=mervlan.backup.fixture.tar.gz UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/mervlan.backup.fixture.tar.gz
printf backup >"$UPDATE_BACKUP_FINAL"; printf metadata >"$UPDATE_BACKUP_FINAL.meta"
{ printf 'run_id=run1\nphase=backup\nbackup_ready=1\nquiesced=1\nactivation_started=0\narchive_path=%s\noriginal_path=%s\ndetail=%s\n' "$ARCHIVE" "$UPDATE_ORIGINAL_DIR" "$UPDATE_BACKUP_FINAL"; } >"$work/journal"
cp "$work/journal" "$work/journal-before"; cp "$MERV_UPDATE_QUIESCE_FILE" "$work/quiesce-before"
update_m3_freeze_source || fail freeze
update_m3_bind_stage || fail stage
[ "$(cat "$work/freeze-path")" = "$TMP_DIR" ] || fail 'freeze space check missing'
(reject update_m3_acquire_selected_source)
UPDATE_M3_ORIGINAL_READY=1
# GNU host tar can construct a sparse test archive whose stream is small but
# whose logical extracted file is larger than the accepted 16 MiB bound.
mkdir -p "$work/sparse-build/mervlan-sparse"
dd if=/dev/zero of="$work/sparse-build/mervlan-sparse/large" bs=1 count=1 seek=20971519 2>/dev/null
if command tar --sparse -czf "$work/sparse.tar.gz" -C "$work/sparse-build" mervlan-sparse 2>/dev/null; then
  (
    TMP_DIR=$work/sparse-tmp TMP_BASE=$work/sparse-tmp/updates.$$
    ARCHIVE=$TMP_BASE/mervlan.tar.gz RAW_ARCHIVE=$TMP_BASE/mervlan.tar UPDATE_ORIGINAL_DIR=$TMP_BASE/original
    mkdir -p "$TMP_BASE"; chmod 700 "$TMP_BASE"; cp "$work/sparse.tar.gz" "$ARCHIVE"
    update_m3_freeze_source || fail 'sparse archive freeze'
    [ "$UPDATE_M3_ARCHIVE_EXPANDED_BYTES" -lt 16777216 ] && [ -z "$UPDATE_M3_ARCHIVE_LOGICAL_BYTES" ] || fail 'sparse logical size admitted'
  )
else
  printf 'SKIP: host tar cannot create the sparse archive fixture\n' >&2
fi
# Measure the real admission calculation with controlled fresh filesystem
# statistics. Earlier freeze used its separately adequate FREEZE_STATS.
CAPACITY_STATS='100000|90000'
update_m3_repair_input_capacity || fail 'capacity measurement'
[ "$(cat "$work/capacity-path")" = "$_update_private_dir" ] || fail 'wrong destination filesystem'
capacity_required=$UPDATE_M3_REPAIR_CAPACITY_REQUIRED_KB
capacity_reserve=$UPDATE_M3_REPAIR_CAPACITY_RESERVE_KB
capacity_threshold=$((capacity_required + capacity_reserve))
printf 'Capacity fixture: expanded=%s bytes; logical=%s bytes; members=%s; components=%s; required=%s KiB; reserve=%s KiB; threshold=%s KiB\n' \
  "$UPDATE_M3_ARCHIVE_EXPANDED_BYTES" "$UPDATE_M3_ARCHIVE_LOGICAL_BYTES" "$UPDATE_M3_ARCHIVE_MEMBER_COUNT" "$UPDATE_M3_ARCHIVE_COMPONENT_COUNT" "$capacity_required" "$capacity_reserve" "$capacity_threshold"
[ "$capacity_reserve" = 5000 ] || fail reserve
[ "$capacity_threshold" -lt 90000 ] || fail fixture-capacity
CAPACITY_STATS="100000|$((capacity_threshold - 1))"
(reject update_m3_repair_input_prepare; [ ! -e "$_update_private_dir/repair-input" ] || fail 'insufficient space extracted')
for invalid in '' bad '100000|' '100000|-1' '100000|9999999999' '100000|invalid' '9999999999|90000'; do
  CAPACITY_STATS=$invalid
  (reject update_m3_repair_input_capacity; [ ! -e "$_update_private_dir/repair-input" ] || fail 'invalid space extracted')
done
CAPACITY_STATS='100000|90000'
for invalid in '' bad -1 0 16777217 9999999999; do
  (UPDATE_M3_ARCHIVE_EXPANDED_BYTES=$invalid; reject update_m3_repair_input_capacity; [ ! -e "$_update_private_dir/repair-input" ] || fail 'invalid expansion extracted')
  (UPDATE_M3_ARCHIVE_LOGICAL_BYTES=$invalid; reject update_m3_repair_input_capacity; [ ! -e "$_update_private_dir/repair-input" ] || fail 'invalid logical size extracted')
done
(UPDATE_M3_ARCHIVE_MEASURED_SHA256=wrong; reject update_m3_repair_input_capacity)
for invalid in '' bad -1 0 999999999 9999999999; do
  (UPDATE_M3_ARCHIVE_COMPONENT_COUNT=$invalid; reject update_m3_repair_input_capacity; [ ! -e "$_update_private_dir/repair-input" ] || fail 'invalid components extracted')
done
cp "$ARCHIVE" "$work/archive-before-admission"
printf x >>"$ARCHIVE"
(reject update_m3_repair_input_prepare; [ ! -e "$_update_private_dir/repair-input" ] || fail 'changed archive extracted')
cp "$work/archive-before-admission" "$ARCHIVE"
# A successfully admitted extraction that fails midway retains both the
# partial private tree and the independent original recovery evidence.
(INJECT_SOURCE_COPY_FAIL=1; reject update_m3_repair_input_prepare; [ "${UPDATE_M3_REPAIR_INPUT_READY:-0}" = 0 ] && [ -s "$_update_private_dir/repair-input/source/$UPDATE_M3_ARCHIVE_ROOT/partial" ] || fail 'partial source-copy evidence')
cmp -s "$work/journal" "$work/journal-before" && cmp -s "$MERV_UPDATE_QUIESCE_FILE" "$work/quiesce-before" &&
[ "$(cat "$UPDATE_BACKUP_FINAL")" = backup ] && [ "$(cat "$UPDATE_BACKUP_FINAL.meta")" = metadata ] || fail 'extraction failure lost recovery evidence'
rm "$_update_private_dir/repair-input/source/$UPDATE_M3_ARCHIVE_ROOT/partial"
rmdir "$_update_private_dir/repair-input/source/$UPDATE_M3_ARCHIVE_ROOT"
rmdir "$_update_private_dir/repair-input/source" "$_update_private_dir/repair-input"
# Refusal tests run before the private input directory is created.
(CONTROLLER_OK=0; reject update_m3_repair_input_prepare)
(OWNER_OK=0; reject update_m3_repair_input_prepare)
(UPDATE_M3_PREPUBLICATION_RUN=wrong; reject update_m3_repair_input_prepare)
(UPDATE_M3_ARCHIVE_ROOT=package; reject update_m3_repair_input_prepare)
cp -p "$STAGE_DIR/functions/update_mervlan_repair.manifest" "$work/stage-manifest"
printf '# changed\n' >>"$STAGE_DIR/functions/update_mervlan_repair.manifest"
(reject update_m3_repair_input_prepare)
cp -p "$work/stage-manifest" "$STAGE_DIR/functions/update_mervlan_repair.manifest"
(UPDATE_M3_REPAIR_INPUT_READY=1; reject update_m3_repair_input_valid; [ "$UPDATE_M3_REPAIR_INPUT_READY" = 0 ] || fail inherited-ready)
cp "$work/journal" "$work/journal-save"
sed 's/run_id=run1/run_id=wrong/' "$work/journal-save" >"$work/journal"
(reject update_m3_repair_input_prepare)
cp "$work/journal-save" "$work/journal"
cp "$STAGE_DIR/functions/update_mervlan_repair.sh" "$work/engine-save"
printf x >>"$STAGE_DIR/functions/update_mervlan_repair.sh"
(reject update_m3_repair_input_prepare)
cp "$work/engine-save" "$STAGE_DIR/functions/update_mervlan_repair.sh"; chmod 755 "$STAGE_DIR/functions/update_mervlan_repair.sh"
rm "$STAGE_DIR/functions/update_mervlan_repair.sh"
ln -s "$work/engine-save" "$STAGE_DIR/functions/update_mervlan_repair.sh"
(reject update_m3_repair_input_prepare)
rm "$STAGE_DIR/functions/update_mervlan_repair.sh"
cp "$work/engine-save" "$STAGE_DIR/functions/update_mervlan_repair.sh"; chmod 755 "$STAGE_DIR/functions/update_mervlan_repair.sh"
cp "$STAGE_DIR/functions/update_mervlan_repair.manifest" "$work/manifest-save"
printf '0644 unexpected\n' >>"$STAGE_DIR/functions/update_mervlan_repair.manifest"
(reject update_m3_repair_input_prepare)
cp "$work/manifest-save" "$STAGE_DIR/functions/update_mervlan_repair.manifest"; chmod 644 "$STAGE_DIR/functions/update_mervlan_repair.manifest"
printf '0644 changelog.txt\n' >>"$STAGE_DIR/functions/update_mervlan_repair.manifest"
(reject update_m3_repair_input_prepare)
cp "$work/manifest-save" "$STAGE_DIR/functions/update_mervlan_repair.manifest"; chmod 644 "$STAGE_DIR/functions/update_mervlan_repair.manifest"
sed 's/cohort=control-plane/cohort=other/' "$work/manifest-save" >"$STAGE_DIR/functions/update_mervlan_repair.manifest"
(reject update_m3_repair_input_prepare)
cp "$work/manifest-save" "$STAGE_DIR/functions/update_mervlan_repair.manifest"; chmod 644 "$STAGE_DIR/functions/update_mervlan_repair.manifest"
cp "$STAGE_DIR/settings/lib_json.sh" "$work/required-save"
rm "$STAGE_DIR/settings/lib_json.sh"
(reject update_m3_repair_input_prepare)
cp "$work/required-save" "$STAGE_DIR/settings/lib_json.sh"; chmod 644 "$STAGE_DIR/settings/lib_json.sh"
mkdir "$_update_private_dir/repair-input"; printf evidence >"$_update_private_dir/repair-input/evidence"
(reject update_m3_repair_input_prepare)
[ "$(cat "$_update_private_dir/repair-input/evidence")" = evidence ] || fail obstruction
rm "$_update_private_dir/repair-input/evidence"; rmdir "$_update_private_dir/repair-input"
# The exact measured threshold is sufficient for the full preparation.
CAPACITY_STATS="100000|$capacity_threshold"
update_m3_repair_input_prepare || fail prepare
[ -d "$_update_private_dir/repair-input/source/$UPDATE_M3_ARCHIVE_ROOT" ] || fail 'source not extracted'
[ "$UPDATE_M3_REPAIR_INPUT_READY" = 1 ] && [ "$UPDATE_M3_REPAIR_INPUT_RUN" = run1 ] || fail ready
cmp -s "$_update_private_dir/repair-input/repair.sh" "$repo/functions/update_mervlan_repair.sh" || fail engine
cmp -s "$_update_private_dir/repair-input/repair.manifest" "$repo/functions/update_mervlan_repair.manifest" || fail manifest
# Direct Repair-input revalidation checks the private engine and manifest.
# Source, staged dependencies and public assets are rechecked at their actual
# publication and child-execution boundaries in the corresponding fixtures.
printf x >>"$_update_private_dir/repair-input/repair.sh"
(reject update_m3_repair_input_valid; [ "$UPDATE_M3_REPAIR_INPUT_READY" = 0 ] || fail private-revocation)
cp "$work/engine-save" "$_update_private_dir/repair-input/repair.sh"; chmod 700 "$_update_private_dir/repair-input/repair.sh"
chmod 755 "$_update_private_dir/repair-input/repair.sh"
(reject update_m3_repair_input_valid; [ "$UPDATE_M3_REPAIR_INPUT_READY" = 0 ] || fail mode-revocation)
chmod 700 "$_update_private_dir/repair-input/repair.sh"
update_m3_repair_input_valid || fail revalidation
reject update_m3_repair_input_prepare
[ "$UPDATE_M3_REPAIR_INPUT_READY" = 0 ] || fail repeat-revocation
cmp -s "$work/journal" "$work/journal-before" && cmp -s "$MERV_UPDATE_QUIESCE_FILE" "$work/quiesce-before" &&
[ "$(cat "$UPDATE_BACKUP_FINAL")" = backup ] && [ "$(cat "$UPDATE_BACKUP_FINAL.meta")" = metadata ] &&
[ "$UPDATE_MAINTENANCE_LOCK_OWNED:$UPDATE_QUIESCE_ACTIVE" = 1:1 ] || fail evidence
[ "$DESTRUCTIVE_TOUCHED:$UPDATE_ACTIVATION_STARTED:$TEARDOWN_DONE" = 0:0:0 ] || fail destructive
# Independently exercise the real controller and owner gates used above.
for fn in update_m3_boot_controller_valid; do sed -n "/^$fn() {/,/^}/p" "$src" >>"$work/helpers"; done
cat >"$work/auth-driver" <<'DRIVER'
#!/bin/sh
repo=$1 work=$2
MERV_BASE=$work/auth-live MERV_STATE_ROOT=$work/auth-state
MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$work/auth-lock
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
. "$work/helpers"
TMP_DIR=$work/auth-tmp TMP_BASE=$TMP_DIR/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz UPDATE_ORIGINAL_DIR=$TMP_BASE/original
_update_private_dir=${0%/*} _update_private_handoff=1 UPDATE_M3_PARENT_INITIALIZED=1
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1 UPDATE_RUN_ID=auth-run
mkdir -p "$MERV_BASE" "$TMP_BASE" || exit 91
chmod 700 "$TMP_BASE"
merv_owner_lock_acquire "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" 1800 2 fixture || exit 92
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
merv_update_quiesce_begin "$UPDATE_RUN_ID" || exit 93
update_m3_boot_controller_valid && update_m3_context_valid || exit 94
chmod 755 "$_update_private_dir"
(if update_m3_repair_input_prepare; then exit 1; fi) || exit 95
chmod 700 "$_update_private_dir"
saved_nonce=$MERV_UPDATE_OWNER_NONCE MERV_UPDATE_OWNER_NONCE=invalid
(if update_m3_repair_input_prepare; then exit 1; fi) || exit 96
MERV_UPDATE_OWNER_NONCE=$saved_nonce
[ ! -e "$_update_private_dir/repair-input" ] || exit 97
merv_update_quiesce_clear && merv_owner_lock_release "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" "$MERV_UPDATE_OWNER_NONCE" || exit 98
DRIVER
case "$(readlink "/proc/$$/exe")" in *busybox*) shell=busybox ;; *) shell=dash ;; esac
REPO=$repo WORK=$work SHELL_KIND=$shell sh -c '
  controller=/tmp/mervlan-update-controller.$$.987655
  (umask 077; mkdir "$controller") || exit 90
  printf "%s\n" "$controller" >"$WORK/auth-controller-path"
  cp "$WORK/auth-driver" "$controller/controller.sh" || exit 90
  if [ "$SHELL_KIND" = busybox ]; then exec busybox sh "$controller/controller.sh" "$REPO" "$WORK"; fi
  exec dash "$controller/controller.sh" "$REPO" "$WORK"
' || fail 'real controller or owner gates'
controller=$(cat "$work/auth-controller-path")
rm "$controller/controller.sh"; rmdir "$controller"
printf 'PASS: frozen Repair input identity and refusal cases\n'

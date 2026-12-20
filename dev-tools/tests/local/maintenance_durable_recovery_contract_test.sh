#!/bin/sh
# GROUP=RECOVERY UPDATE CORE
# COLLISION=5
# PRIORITY=3
# Process-boundary durable maintenance-recovery contract.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." 2>/dev/null && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.durable-maintenance.$$"
umask 077
mkdir -p "$TEST_ROOT/extracted" "$TEST_ROOT/active/functions" "$TEST_ROOT/active/settings" "$TEST_ROOT/active/www" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

extract_function() {
  _mdr_src="$1" _mdr_name="$2" _mdr_out="$3"
  awk -v name="$_mdr_name" '
    function delta(line, i,c,n) { gsub(/\$\{[^}]*\}/, "", line); for (i=1; i<=length(line); i++) { c=substr(line,i,1); if(c=="{")n++; else if(c=="}")n-- } return n }
    !inside && $0 ~ "^[[:space:]]*" name "[[:space:]]*\\(\\)[[:space:]]*\\{" { inside=1 }
    inside { print; depth += delta($0); if (depth == 0) exit }
  ' "$_mdr_src" > "$_mdr_out" || return 1
  [ -s "$_mdr_out" ]
}

for _mdr_file in install.sh uninstall.sh changelog.txt mervlan.asp \
  functions/update_mervlan.sh functions/mervlan_boot.sh settings/settings.json www/index.html; do
  : > "$TEST_ROOT/active/$_mdr_file"
done

extract_function "$BASE_DIR/functions/mervlan_backup.sh" mb_reconcile_stale_stages \
  "$TEST_ROOT/extracted/mb_reconcile.sh" || fail 'backup reconciler extraction'
extract_function "$BASE_DIR/functions/mervlan_backup.sh" mb_begin_durable_recovery \
  "$TEST_ROOT/extracted/mb_begin_recovery.sh" || fail 'Backup recovery begin extraction'
extract_function "$BASE_DIR/functions/mervlan_backup.sh" mb_mark_durable_recovery_displaced \
  "$TEST_ROOT/extracted/mb_mark_displaced.sh" || fail 'Backup recovery transition extraction'
extract_function "$BASE_DIR/functions/mervlan_backup.sh" mb_clear_durable_recovery \
  "$TEST_ROOT/extracted/mb_clear_recovery.sh" || fail 'Backup recovery clear extraction'
extract_function "$BASE_DIR/functions/mervlan_backup.sh" mb_install_recovery_helper \
  "$TEST_ROOT/extracted/mb_install_recovery_helper.sh" || fail 'Recovery helper publisher extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_begin_durable_recovery \
  "$TEST_ROOT/extracted/recovery_begin.sh" || fail 'standalone Recovery begin extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_mark_durable_recovery_displaced \
  "$TEST_ROOT/extracted/recovery_mark_displaced.sh" || fail 'standalone Recovery transition extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_clear_durable_recovery \
  "$TEST_ROOT/extracted/recovery_clear.sh" || fail 'standalone Recovery clear extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_reconcile_stale_stages \
  "$TEST_ROOT/extracted/recovery_reconcile.sh" || fail 'Recovery reconciler extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_path_present \
  "$TEST_ROOT/extracted/recovery_path_present.sh" || fail 'Recovery path probe extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_path_chain_safe \
  "$TEST_ROOT/extracted/recovery_path_chain_safe.sh" || fail 'Recovery path-chain extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_path_parent_prepare \
  "$TEST_ROOT/extracted/recovery_path_parent_prepare.sh" || fail 'Recovery parent preparation extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_path_absent_authoritative \
  "$TEST_ROOT/extracted/recovery_path_absent_authoritative.sh" || fail 'Recovery absence probe extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_workspace_prepare \
  "$TEST_ROOT/extracted/recovery_workspace_prepare.sh" || fail 'Recovery workspace extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_update_recovery_status \
  "$TEST_ROOT/extracted/recovery_update_state.sh" || fail 'Recovery Update-state extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_drop_update_recorded_stages \
  "$TEST_ROOT/extracted/recovery_drop_update_stages.sh" || fail 'Recovery Update-stage cleanup extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_restore \
  "$TEST_ROOT/extracted/recovery_restore.sh" || fail 'Recovery restore extraction'
extract_function "$BASE_DIR/functions/mervlan_recover.sh" recovery_archive_id_valid \
  "$TEST_ROOT/extracted/recovery_archive_id_valid.sh" || fail 'Recovery archive-id extraction'
extract_function "$BASE_DIR/functions/update_mervlan.sh" update_reconcile_stale_stages \
  "$TEST_ROOT/extracted/update_reconcile.sh" || fail 'Update reconciler extraction'

MERV_MAINTENANCE_RECOVERY_ROOT="$TEST_ROOT/backups"
MERV_MAINTENANCE_RECOVERY_MARKER="$TEST_ROOT/backups/.mervlan.recovery"
MERV_STATE_ROOT="$TEST_ROOT/state"
MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
MERV_BASE="$TEST_ROOT/active"
MB_BACKUP_ROOT="$TEST_ROOT/backups"
MB_RECOVERY_SCRIPT="$TEST_ROOT/backups/recover.sh"
MERVLAN_RECOVERY_BACKUP_ROOT="$TEST_ROOT/backups"
MERVLAN_RECOVERY_ACTIVE_ROOT="$TEST_ROOT/active"
MERVLAN_RECOVERY_TMP_ROOT="$TEST_ROOT/recovery-tmp"
MERVLAN_RECOVERY_STATE_ROOT="$TEST_ROOT/state"
MERVLAN_BACKUP_DIR="$TEST_ROOT/backups"
mkdir -p "$MERV_MAINTENANCE_RECOVERY_ROOT" "$MERV_STATE_ROOT" || exit 1

export TMPDIR="$TEST_ROOT/tmp" LOCKDIR="$TEST_ROOT/locks"
mkdir -p "$TMPDIR" "$LOCKDIR" || exit 1
. "$BASE_DIR/settings/lib_maintenance_recovery.sh" || fail 'durable-state library load'
. "$BASE_DIR/settings/lib_update_state.sh" || fail 'Update-state library load'
. "$BASE_DIR/settings/lib_identity.sh" || fail 'identity library load'
. "$BASE_DIR/settings/lib_owner_lock.sh" || fail 'owner-lock library load'

warn() { :; }
error() { :; }
recovery_log() { :; }
recovery_error() { :; }
mb_remove_jffs_stage() { rm -rf "$1"; }
recovery_tree_valid() {
  [ -d "$1" ] || return 1
  for _mdr_need in install.sh uninstall.sh changelog.txt mervlan.asp \
    functions/update_mervlan.sh functions/mervlan_boot.sh settings/settings.json www/index.html; do
    [ -f "$1/$_mdr_need" ] || return 1
  done
}
update_tree_valid() { recovery_tree_valid "$1"; }
update_remove_jffs_stage() { rm -rf "$1"; }

. "$TEST_ROOT/extracted/mb_reconcile.sh" || fail 'backup reconciler load'
. "$TEST_ROOT/extracted/mb_begin_recovery.sh" || fail 'Backup recovery begin load'
. "$TEST_ROOT/extracted/mb_mark_displaced.sh" || fail 'Backup recovery transition load'
. "$TEST_ROOT/extracted/mb_clear_recovery.sh" || fail 'Backup recovery clear load'
. "$TEST_ROOT/extracted/mb_install_recovery_helper.sh" || fail 'Recovery helper publisher load'
. "$TEST_ROOT/extracted/recovery_begin.sh" || fail 'standalone Recovery begin load'
. "$TEST_ROOT/extracted/recovery_mark_displaced.sh" || fail 'standalone Recovery transition load'
. "$TEST_ROOT/extracted/recovery_clear.sh" || fail 'standalone Recovery clear load'
. "$TEST_ROOT/extracted/recovery_update_state.sh" || fail 'Recovery Update-state load'
. "$TEST_ROOT/extracted/recovery_drop_update_stages.sh" || fail 'Recovery Update-stage cleanup load'
. "$TEST_ROOT/extracted/recovery_reconcile.sh" || fail 'Recovery reconciler load'
. "$TEST_ROOT/extracted/recovery_path_present.sh" || fail 'Recovery path probe load'
. "$TEST_ROOT/extracted/recovery_path_chain_safe.sh" || fail 'Recovery path-chain load'
. "$TEST_ROOT/extracted/recovery_path_parent_prepare.sh" || fail 'Recovery parent preparation load'
. "$TEST_ROOT/extracted/recovery_path_absent_authoritative.sh" || fail 'Recovery absence probe load'
. "$TEST_ROOT/extracted/recovery_workspace_prepare.sh" || fail 'Recovery workspace load'
. "$TEST_ROOT/extracted/update_reconcile.sh" || fail 'Update reconciler load'
. "$TEST_ROOT/extracted/recovery_archive_id_valid.sh" || fail 'Recovery archive-id load'

owner_lock="$TEST_ROOT/maintenance.lock"
mkdir -p "$owner_lock" || exit 1
merv_owner_v2_write_atomic "$owner_lock" 999999 1 dead-maintenance 1 1 || fail 'dead owner fixture'
merv_owner_lock_acquire "$owner_lock" 0 0 durable-successor || fail 'dead owner reclaim'
owner_nonce="$MERV_LOCK_NONCE"
merv_owner_lock_release "$owner_lock" "$owner_nonce" || fail 'dead owner successor release'
pass 'dead maintenance owner remains reclaimable without durable state'

MB_RECOVERY_SOURCE="$BASE_DIR/functions/mervlan_recover.sh"
MB_RECOVERY_STATE_SOURCE="$BASE_DIR/settings/lib_maintenance_recovery.sh"
MB_UPDATE_STATE_SOURCE="$BASE_DIR/settings/lib_update_state.sh"
MB_RECOVERY_SCRIPT="$TEST_ROOT/published/recover.sh"
MB_RECOVERY_STATE_SCRIPT="$TEST_ROOT/published/recovery_state.sh"
MB_UPDATE_STATE_SCRIPT="$TEST_ROOT/published/update_state.sh"
MB_BACKUP_ROOT="$TEST_ROOT/published"
mb_install_recovery_helper || fail 'Recovery helper publication'
[ -x "$MB_RECOVERY_SCRIPT" ] && [ -r "$MB_RECOVERY_STATE_SCRIPT" ] && [ -r "$MB_UPDATE_STATE_SCRIPT" ] || fail 'Recovery helper publication omitted durable parser'
pass 'standalone Recovery publishes both durable-state parsers'
MB_BACKUP_ROOT="$TEST_ROOT/backups"
MB_RECOVERY_SCRIPT="$TEST_ROOT/backups/recover.sh"

old="$TEST_ROOT/backups/.mervlan.old.4242"
stage="$TEST_ROOT/backups/.mervlan.new.4242"

reset_recovery_fixture() {
  rm -rf "$old" "$stage" "$MERV_MAINTENANCE_RECOVERY_MARKER" || exit 1
  mkdir -p "$old" "$stage" || exit 1
  : > "$old/sentinel"
  : > "$stage/sentinel"
}

assert_marker() {
  _mdr_kind="$1" _mdr_phase="$2"
  merv_maintenance_recovery_read || fail "marker read $_mdr_kind/$_mdr_phase"
  [ "$MERV_MAINTENANCE_RECOVERY_KIND" = "$_mdr_kind" ] || fail "marker kind $_mdr_kind/$_mdr_phase"
  [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = "$_mdr_phase" ] || fail "marker phase $_mdr_kind/$_mdr_phase"
  [ "$MERV_MAINTENANCE_RECOVERY_OLD" = "$old" ] || fail "marker old $_mdr_kind/$_mdr_phase"
  [ "$MERV_MAINTENANCE_RECOVERY_STAGE" = "$stage" ] || fail "marker stage $_mdr_kind/$_mdr_phase"
}

# Exercise the real Restore and standalone Recovery begin/transition/clear
# callers.  Directly writing a displaced marker would not catch the original
# create-only writer bug.
reset_recovery_fixture
MB_JFFS_OLD="$old"; MB_JFFS_STAGE="$stage"; MB_DURABLE_RECOVERY_OWNED=0
mb_begin_durable_recovery || fail 'Backup recovery begin'
assert_marker restore prepared
mb_mark_durable_recovery_displaced || fail 'Backup recovery prepared-to-displaced transition'
assert_marker restore displaced
mb_clear_durable_recovery || fail 'Backup recovery clear'
[ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Backup recovery marker remained after clear'
pass 'Backup Restore durable recovery transitions prepared to displaced'

reset_recovery_fixture
RECOVERY_JFFS_OLD="$old"; RECOVERY_JFFS_STAGE="$stage"; RECOVERY_DURABLE_RECOVERY_OWNED=0
recovery_begin_durable_recovery || fail 'standalone Recovery begin'
assert_marker recovery prepared
recovery_mark_durable_recovery_displaced || fail 'standalone Recovery prepared-to-displaced transition'
assert_marker recovery displaced
recovery_clear_durable_recovery || fail 'standalone Recovery clear'
[ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'standalone Recovery marker remained after clear'
pass 'standalone Recovery durable recovery transitions prepared to displaced'

# Creation remains create-only, and only the authenticated prepared-to-
# displaced transition is allowed.
reset_recovery_fixture
merv_maintenance_recovery_write restore prepared "$old" "$stage" || fail 'prepared marker creation'
if merv_maintenance_recovery_write recovery prepared "$old" "$stage"; then fail 'creation overwrote existing marker'; fi
assert_marker restore prepared
if merv_maintenance_recovery_transition recovery prepared displaced "$old" "$stage"; then fail 'wrong kind transition'; fi
assert_marker restore prepared
if merv_maintenance_recovery_transition restore prepared displaced "$old.bad" "$stage"; then fail 'wrong old-path transition'; fi
assert_marker restore prepared
if merv_maintenance_recovery_transition restore prepared displaced "$old" "$stage.bad"; then fail 'wrong stage-path transition'; fi
assert_marker restore prepared
if merv_maintenance_recovery_transition restore displaced displaced "$old" "$stage"; then fail 'wrong expected phase transition'; fi
assert_marker restore prepared
if merv_maintenance_recovery_transition restore prepared prepared "$old" "$stage"; then fail 'unsupported transition'; fi
assert_marker restore prepared
printf 'format=1\nkind=restore\nphase=prepared\nold=../../outside\nstage=.mervlan.new.4242\n' > "$TEST_ROOT/malformed-marker" || exit 1
cp -p "$TEST_ROOT/malformed-marker" "$MERV_MAINTENANCE_RECOVERY_MARKER" || exit 1
if merv_maintenance_recovery_transition restore prepared displaced "$old" "$stage"; then fail 'malformed marker transition'; fi
cmp -s "$TEST_ROOT/malformed-marker" "$MERV_MAINTENANCE_RECOVERY_MARKER" || fail 'malformed marker changed'
rm -f "$MERV_MAINTENANCE_RECOVERY_MARKER"
merv_maintenance_recovery_write restore prepared "$old" "$stage" || fail 'symlink fixture marker creation'
rm -f "$MERV_MAINTENANCE_RECOVERY_MARKER"
ln -s "$old/sentinel" "$MERV_MAINTENANCE_RECOVERY_MARKER" || exit 1
if merv_maintenance_recovery_transition restore prepared displaced "$old" "$stage"; then fail 'symlink marker transition'; fi
[ -L "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'symlink marker was replaced'
rm -f "$MERV_MAINTENANCE_RECOVERY_MARKER"
merv_maintenance_recovery_write restore displaced "$old" "$stage" || fail 'displaced marker fixture creation'
if merv_maintenance_recovery_transition restore displaced displaced "$old" "$stage"; then fail 'displaced-to-displaced transition'; fi
assert_marker restore displaced
merv_maintenance_recovery_clear || fail 'transition rejection fixture cleanup'
pass 'durable recovery transition rejects foreign, malformed, symlink, and unsupported state'

reset_recovery_fixture
mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
merv_maintenance_recovery_write restore displaced "$old" "$stage" || fail 'durable marker write'

if mb_reconcile_stale_stages; then fail 'Backup admitted unresolved durable transaction'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'Backup deleted protected durable stages'
pass 'dead-owner successor Backup admission preserves exact protected stages'

if ! recovery_reconcile_stale_stages; then fail 'explicit Recovery rejected valid durable transaction'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'Recovery admission deleted protected durable stages before archive validation'
pass 'explicit Recovery admission preserves protected prior transaction'

# A successor Update has no authority to consume an interrupted Restore or
# standalone Recovery. These cases intentionally have no Update journal or
# quiesce marker, so only the foreign durable marker can protect the trees.
if update_reconcile_stale_stages; then fail 'Update admitted unresolved Restore durable transaction'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] && [ -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Update deleted Restore-protected stages'
pass 'successor Update preserves Restore-protected stages without Update state'

# Reset the fixture's prior Restore marker before representing a separate
# authenticated Recovery transaction. Production code never overwrites an
# active marker; each scenario must model its predecessor as already consumed.
merv_maintenance_recovery_clear || fail 'prior durable marker fixture cleanup'
merv_maintenance_recovery_write recovery displaced "$old" "$stage" || fail 'Recovery durable marker write'
if update_reconcile_stale_stages; then fail 'Update admitted unresolved standalone Recovery transaction'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] && [ -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Update deleted Recovery-protected stages'
pass 'successor Update preserves Recovery-protected stages without Update state'

merv_update_journal_write previous activated refs/heads/dev 0 1 1 1 0 interrupted \
  "$TEST_ROOT/work" none none none "$stage" "$old" old new || fail 'previous Update journal write'
merv_update_quiesce_begin previous || fail 'previous Update quiesce write'
merv_update_journal_state
[ "${MERV_UPDATE_JOURNAL_STATE:-}" = active ] || fail 'valid Update journal was not classified active'
if update_reconcile_stale_stages; then fail 'successor Update admitted active prior journal'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'Update deleted prior rollback source'
[ -e "$MERV_UPDATE_JOURNAL" ] && [ -e "$MERV_UPDATE_QUIESCE_FILE" ] || fail 'Update overwrote prior durable state'
pass 'successor Update preserves journal quiesce and rollback source'

merv_update_quiesce_clear || fail 'quiesce cleanup'
merv_update_journal_clear || fail 'journal cleanup'
merv_maintenance_recovery_drop_recorded_stages || fail 'successful explicit recovery exact cleanup'
[ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] && [ ! -e "$old" ] && [ ! -e "$stage" ] || fail 'successful explicit recovery did not clear durable state'
pass 'successful explicit recovery clears only exact recorded stages'

mkdir -p "$old" "$stage" "$TEST_ROOT/backups/.mervlan.old.unrelated" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
: > "$TEST_ROOT/backups/.mervlan.old.unrelated/sentinel"
merv_update_journal_write previous activated refs/heads/dev 0 1 1 1 0 interrupted \
  "$TEST_ROOT/work" none none none "$stage" "$old" old new || fail 'Update explicit-recovery journal write'
recovery_drop_update_recorded_stages || fail 'explicit Recovery exact Update-stage cleanup'
[ ! -e "$old" ] && [ ! -e "$stage" ] || fail 'explicit Recovery retained recorded Update stages'
[ -e "$TEST_ROOT/backups/.mervlan.old.unrelated/sentinel" ] || fail 'explicit Recovery removed unrelated Update stage'
merv_update_journal_clear || fail 'explicit Recovery Update journal cleanup'
rm -rf "$TEST_ROOT/backups/.mervlan.old.unrelated"
pass 'explicit Recovery clears only journal-bound Update stages'

mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
merv_update_journal_write previous activated refs/heads/dev 0 1 1 1 0 interrupted \
  "$TEST_ROOT/work" none none none "$stage" "$old" old new || fail 'Backup Update journal write'
merv_update_quiesce_begin previous || fail 'Backup Update quiesce write'
if mb_reconcile_stale_stages; then fail 'Backup admitted unresolved Update recovery'; fi
if ! recovery_reconcile_stale_stages; then fail 'explicit Recovery rejected unresolved Update recovery'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'Update recovery state did not protect Backup/Recovery stages'
merv_update_quiesce_clear || fail 'Backup Update quiesce cleanup'
merv_update_journal_clear || fail 'Backup Update journal cleanup'
rm -rf "$old" "$stage"
pass 'Backup and Recovery preserve stages protected by prior Update state'

# A fully rolled-back prepared transaction has no exact old or stage tree left.
# With a complete active tree this is safe to retire, but only this exact state
# is reclaimable; malformed or displaced state remains protected below.
reset_recovery_fixture
rm -rf "$old" "$stage"
merv_maintenance_recovery_write restore prepared "$old" "$stage" || fail 'fully rolled-back prepared marker write'
mb_reconcile_stale_stages || fail 'Backup did not retire fully rolled-back prepared state'
[ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Backup retained fully rolled-back prepared marker'
pass 'Backup retires prepared state when active tree and exact recorded trees are reconciled'

reset_recovery_fixture
rm -rf "$old" "$stage"
merv_maintenance_recovery_write recovery prepared "$old" "$stage" || fail 'Recovery fully rolled-back prepared marker write'
recovery_reconcile_stale_stages || fail 'Recovery did not retire fully rolled-back prepared state'
[ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Recovery retained fully rolled-back prepared marker'
pass 'standalone Recovery retires fully rolled-back prepared state'

reset_recovery_fixture
rm -rf "$old" "$stage"
merv_maintenance_recovery_write restore displaced "$old" "$stage" || fail 'displaced missing-tree marker write'
if mb_reconcile_stale_stages; then fail 'Backup guessed away displaced missing-tree state'; fi
[ -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Backup cleared displaced missing-tree marker'
recovery_reconcile_stale_stages || fail 'Recovery rejected preserved displaced missing-tree state'
[ -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Recovery cleared displaced missing-tree marker'
merv_maintenance_recovery_clear || fail 'displaced missing-tree fixture cleanup'
pass 'displaced state with missing trees remains protected'

mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
merv_maintenance_recovery_write restore prepared "$old" "$stage" || fail 'prepared marker write'
rm -rf "$old"
mb_reconcile_stale_stages || fail 'known abandoned pre-activation stage was not reconciled'
[ ! -e "$stage" ] && [ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'prepared abandoned stage cleanup incomplete'
pass 'normal dead-owner pre-activation cleanup remains reclaimable'

mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
printf 'format=1\nkind=restore\nphase=displaced\nold=../../outside\nstage=.mervlan.new.4242\n' > "$MERV_MAINTENANCE_RECOVERY_MARKER"
if mb_reconcile_stale_stages; then fail 'malformed durable marker admitted Backup'; fi
if recovery_reconcile_stale_stages; then fail 'malformed durable marker admitted Recovery cleanup'; fi
if update_reconcile_stale_stages; then fail 'malformed durable marker admitted Update cleanup'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'malformed marker deleted ambiguous stage'
pass 'malformed durable metadata fails closed without arbitrary deletion'

rm -f "$MERV_MAINTENANCE_RECOVERY_MARKER"
if update_reconcile_stale_stages; then fail 'Update admitted unbound stale stages without durable state'; fi
[ -e "$old" ] && [ -e "$stage" ] || fail 'Update deleted unbound stale stages without durable state'
pass 'Update preserves unbound stale stages without durable state'

mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"
merv_maintenance_recovery_write restore prepared "$old" "$stage" || fail 'Update prepared marker write'
rm -rf "$old"
update_reconcile_stale_stages || fail 'Update did not reconcile known abandoned pre-activation stage'
[ ! -e "$stage" ] && [ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] || fail 'Update prepared-stage reconciliation retained marker or stage'
pass 'Update preserves the known abandoned pre-activation reclaim rule'

mkdir -p "$old" "$stage" || exit 1
: > "$old/sentinel"
: > "$stage/sentinel"

printf 'format=1\nrun_id=bad\n' > "$MERV_UPDATE_JOURNAL"
if ! merv_update_journal_requires_safe_boot; then fail 'malformed Update journal did not block'; fi
if merv_update_journal_active; then fail 'malformed Update journal was classified as a valid active transaction'; fi
if update_reconcile_stale_stages; then fail 'malformed Update journal admitted stale cleanup'; fi
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'malformed Update journal deleted stage'
pass 'malformed Update durable state blocks destructive successor'

# Archive validation must happen before the real Recovery flow reaches stale
# reconciliation; a later invalid request cannot consume a prior transaction.
RECOVERY_STATE_HELPER="$TEST_ROOT/backups/recovery_state.sh"
RECOVERY_UPDATE_STATE_HELPER="$TEST_ROOT/backups/update_state.sh"
RECOVERY_WORK="$TEST_ROOT/recovery-work"
RECOVERY_JFFS_STAGE="$TEST_ROOT/backups/.mervlan.new.7777"
RECOVERY_JFFS_OLD="$TEST_ROOT/backups/.mervlan.old.7777"
RECOVERY_LOCK_OWNED=0
recovery_load_durable_state() { return 0; }
recovery_load_update_state() { return 0; }
recovery_update_recovery_status() { return 1; }
merv_maintenance_recovery_read() { MERV_MAINTENANCE_RECOVERY_STATUS=absent; return 1; }
recovery_acquire_lock() { RECOVERY_LOCK_OWNED=1; return 0; }
recovery_export_maintenance_context() { return 0; }
recovery_log() { :; }
recovery_validate_archive() { return 1; }
recovery_reconcile_stale_stages() { : > "$TEST_ROOT/reconcile-was-called"; return 0; }
. "$TEST_ROOT/extracted/recovery_restore.sh" || fail 'Recovery restore flow load'
rm -f "$TEST_ROOT/reconcile-was-called"
if recovery_restore mervlan.backup.invalid.tar.gz yes; then fail 'invalid Recovery archive unexpectedly succeeded'; fi
[ ! -e "$TEST_ROOT/reconcile-was-called" ] || fail 'invalid Recovery archive reached stale cleanup'
[ -e "$old/sentinel" ] && [ -e "$stage/sentinel" ] || fail 'invalid Recovery archive deleted protected prior stages'
pass 'invalid Recovery request cannot reach stale cleanup before validation'

printf 'MAINTENANCE_DURABLE_RECOVERY_CONTRACT_OK\n'

# Use the actual Restore command, owner libraries, dispatcher-style parent
# tuple, staged renames and signal handler. Stub only archive/device work.
FIX="$TEST_ROOT/action-cases"
export FIX REPO="$BASE_DIR"
export MERV_BASE="$FIX/active" LOCKDIR="$FIX/locks" MERV_STATE_ROOT="$FIX/state"
export MERV_ACTION_LOCK_PATH="$LOCKDIR/mervlan_action.lock"
export MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$LOCKDIR/mervlan_maintenance.lock"
export MERVLAN_TMP_ROOT_OVERRIDE="$FIX/tmp" MERVLAN_BACKUP_DIR_OVERRIDE="$FIX/backups"
export MERVLAN_PUBLIC_RESULTS_OVERRIDE="$FIX/results"
export MERVLAN_UNDO_DIR_OVERRIDE="$FIX/undo"
export MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
export MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
export MERV_MAINTENANCE_RECOVERY_ROOT="$FIX/backups"
export MERV_MAINTENANCE_RECOVERY_MARKER="$FIX/backups/.mervlan.recovery"
mkdir -p "$FIX/bin" "$FIX/target" "$FIX/undo" "$LOCKDIR" "$MERV_STATE_ROOT" "$FIX/tmp" "$FIX/backups"
ln -s "$(readlink "/proc/$$/exe")" "$FIX/bin/sh"
export PATH="$FIX/bin:$PATH"

archive=mervlan.backup.fixture.tar.gz
: >"$FIX/backups/$archive"
: >"$FIX/undo/mervlan.undo.restore.tar.gz"
printf '%s\n' "$archive" >"$FIX/undo/update.meta"
mkdir -p "$MERV_BASE/functions" "$MERV_BASE/settings" "$MERV_BASE/www"
for lib in json identity owner_lock action_lock update_state maintenance_recovery backup_state node_reconcile; do
  cp "$BASE_DIR/settings/lib_$lib.sh" "$MERV_BASE/settings/"
done
cat >"$MERV_BASE/settings/var_settings.sh" <<'STUB'
VAR_SETTINGS_LOADED=1
SETTINGS_FILE="$MERV_BASE/settings/settings.json"
STUB
cat >"$MERV_BASE/settings/log_settings.sh" <<'STUB'
LOG_SETTINGS_LOADED=1
info() { :; }
warn() { :; }
error() { printf '%s\n' "$*" >&2; }
STUB
printf 'LIB_MERVQT_LOADED=1\n' >"$MERV_BASE/settings/lib_mervqt.sh"
printf 'LIB_SSH_LOADED=1\n' >"$MERV_BASE/settings/lib_ssh.sh"
cat >"$MERV_BASE/settings/settings.json" <<'STUB'
{
  "General": {"BOOT_ENABLED": "0"},
  "SSH": {"SSH_USER": "fixture", "SSH_PORT": "22"},
  "Nodes": {}
}
STUB
printf 'original\n' >"$MERV_BASE/changelog.txt"
cat >"$MERV_BASE/functions/mervlan_boot.sh" <<'STUB'
#!/bin/sh
. "$MERV_BASE/settings/lib_owner_lock.sh"
. "$MERV_BASE/settings/lib_update_state.sh"
. "$MERV_BASE/settings/lib_action_lock.sh"
merv_maintenance_delegation_valid && merv_action_lock_parent_owned || exit 1
printf 'hook:%s\n' "$1" >>"$FIX/trace"
STUB
cat >"$MERV_BASE/functions/sync_nodes.sh" <<'STUB'
#!/bin/sh
. "$MERV_BASE/settings/lib_owner_lock.sh"
. "$MERV_BASE/settings/lib_update_state.sh"
. "$MERV_BASE/settings/lib_action_lock.sh"
merv_maintenance_sync_context_valid && merv_action_lock_enter &&
  [ "$MERV_ACTION_LOCK_MODE" = parent ] && merv_action_lock_export_child_context || exit 1
printf 'sync:authenticated\n' >>"$FIX/trace"
merv_action_lock_leave
STUB
touch "$MERV_BASE/install.sh" "$MERV_BASE/www/index.html" "$MERV_BASE/www/style.css"
chmod 755 "$MERV_BASE/functions/"*.sh
cp -R "$MERV_BASE/." "$FIX/target/" || fail 'prepare Restore target'
printf 'selected\n' >"$FIX/target/changelog.txt"
sed '/^case "\$1" in$/,$d' "$BASE_DIR/functions/mervlan_backup.sh" >"$FIX/backup.sh"
cat >>"$FIX/backup.sh" <<'STUB'
mb_install_recovery_helper() { :; }
mb_require_space_kb() { :; }
mb_validate_archive_tree() { MB_RESTORE_TREE="$FIX/target"; }
mb_prepare_restore_candidate() { cp -R "$2" "$3"; }
merv_ssh_preflight_settings_file() { :; }
merv_backup_state_configured_nodes() { :; }
mb_prepare_trust_transaction() { :; }
mb_publish_target_trust() { :; }
mb_restore_original_trust() { :; }
mb_refresh_public_tree() { :; }
mb_list_configured_nodes() { printf '1 192.0.2.1\n'; }
ssh_keys_effectively_installed() { :; }
mb_validate_restored_ssh_readiness() { :; }
mb_push_restored_mac_db() { :; }
mb_verify_restored_runtime() { :; }
mb_refresh_inventory() { :; }
mb_test_pause() {
  [ "$1:${FIX_PAUSE:-0}" = target_active:1 ] || return 0
  : >"$FIX/active.ready"
  local tries=0
  while [ ! -e "$FIX/active.release" ] && [ "$tries" -lt 250 ]; do
    sleep 0.02
    tries=$((tries + 1))
  done
}
mv() {
  if [ "$1" = "$MERV_BASE" ]; then printf 'active:rename\n' >>"$FIX/trace"; fi
  command mv "$@"
}
rmdir() {
  if [ "${FIX_RELEASE_FAIL:-0}:$1" = "1:$MERV_ACTION_LOCK_PATH" ]; then return 1; fi
  command rmdir "$@"
}
rm() {
  if [ "$1:${2:-}" = "-f:${MERV_NODE_RECONCILE_FILE:-unset}" ]; then
    (merv_action_lock_parent_owned) || return 1
    [ "${FIX_PENDING_CLEAR_FAIL:-0}" = 0 ] || return 1
  fi
  command rm "$@"
}
if [ "${FIX_EXPORT_FAIL:-0}" = 1 ]; then
  . "$MERV_BASE/settings/lib_action_lock.sh"
  merv_action_lock_export_child_context() { return 1; }
fi
STUB
sed -n '/^case "\$1" in$/,$p' "$BASE_DIR/functions/mervlan_backup.sh" >>"$FIX/backup.sh"

restore_run() { sh "$FIX/backup.sh" "$@" >>"$FIX/output" 2>&1; }
restore_refused() {
  _restore_rc=0
  restore_run "$@" || _restore_rc=$?
  [ "$_restore_rc" = 1 ] && [ ! -s "$FIX/trace" ] &&
    cmp -s "$FIX/pending.before" "$MERV_NODE_RECONCILE_FILE" &&
    [ "$(cat "$MERV_BASE/changelog.txt")" = original ] || {
    cat "$FIX/output" >&2
    fail "Restore refusal with no hook or tree mutation: $* rc=$_restore_rc"
  }
}
: >"$FIX/trace"
. "$MERV_BASE/settings/lib_action_lock.sh" || fail 'Action fixture library'
. "$MERV_BASE/settings/lib_node_reconcile.sh" || fail 'deferred node action fixture library'
merv_node_reconcile_write disable unreachable fixture 0 0 same-node-set ||
  fail 'create deferred Disable'
cp "$MERV_NODE_RECONCILE_FILE" "$FIX/pending.before" || fail 'preserve deferred Disable fixture'
for contender in apply sync; do
  merv_owner_lock_acquire "$MERV_ACTION_LOCK_PATH" 0 0 "$contender" || fail 'competing Action owner'
  competing_nonce=$MERV_LOCK_NONCE
  restore_refused restore "$archive" yes overlap-restore
  restore_refused undo restore yes overlap-undo-restore
  restore_refused undo update yes overlap-undo-update
  merv_owner_lock_release "$MERV_ACTION_LOCK_PATH" "$competing_nonce" || fail 'competing Action release'
done
merv_action_lock_enter && merv_action_lock_export_child_context || fail 'dispatcher export'
action_nonce=$MERV_ACTION_LOCK_NONCE
action_start=$MERV_ACTION_LOCK_START
MERV_ACTION_LOCK_PARENT_NONCE=wrong restore_refused restore "$archive" yes invalid-parent
merv_action_lock_leave "$MERV_ACTION_LOCK_PATH" "$action_nonce" "$action_start" self || fail 'dispatcher release'
merv_action_lock_clear_child_context
FIX_EXPORT_FAIL=1 restore_refused restore "$archive" yes failed-export
[ ! -e "$MERV_ACTION_LOCK_PATH" ] || fail 'Action leaked when delegation export failed'
merv_owner_lock_acquire "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" 0 0 maintenance-fixture || fail 'fixture maintenance owner'
maintenance_nonce=$MERV_LOCK_NONCE
restore_refused restore "$archive" yes maintenance-busy
[ ! -e "$MERV_ACTION_LOCK_PATH" ] || fail 'Action leaked when Maintenance unavailable'
merv_owner_lock_release "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" "$maintenance_nonce" || fail 'fixture maintenance release'
pass 'busy Apply or Sync excludes all Restore/Undo modes, invalid parent and busy Maintenance fail before mutation'

FIX_PAUSE=1 sh "$FIX/backup.sh" undo restore yes signal-case >>"$FIX/output" 2>&1 &
restorer=$!
_wait=0
while [ ! -e "$FIX/active.ready" ] && [ "$_wait" -lt 250 ]; do sleep 0.02; _wait=$((_wait + 1)); done
[ -e "$FIX/active.ready" ] && [ "$(cat "$MERV_BASE/changelog.txt")" = selected ] ||
  { cat "$FIX/output" >&2; fail 'Restore did not reach active-tree barrier'; }
for contender in apply sync; do
  if merv_owner_lock_acquire "$MERV_ACTION_LOCK_PATH" 0 0 "$contender"; then
    fail "$contender entered Action during Restore"
  fi
done
kill -TERM "$restorer" || fail 'signal Restore'
_restore_rc=0
wait "$restorer" || _restore_rc=$?
[ "$_restore_rc" = 143 ] && [ "$(cat "$MERV_BASE/changelog.txt")" = original ] &&
  cmp -s "$FIX/pending.before" "$MERV_NODE_RECONCILE_FILE" &&
  [ ! -e "$MERV_ACTION_LOCK_PATH" ] && [ ! -e "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" ] &&
  [ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] ||
  { cat "$FIX/output" >&2; fail "Restore signal rollback status or cleanup: $_restore_rc"; }
grep -qx 'hook:disable' "$FIX/trace" && grep -qx 'sync:authenticated' "$FIX/trace" ||
  fail 'signal rollback hook or Sync lacked its authenticated delegation'
pass 'active Restore excludes Apply and Sync, TERM rolls back under both owners and preserves status 143'

_restore_rc=0
FIX_PENDING_CLEAR_FAIL=1 restore_run restore "$archive" yes pending-clear-failed || _restore_rc=$?
[ "$_restore_rc" = 1 ] && [ "$(cat "$MERV_BASE/changelog.txt")" = original ] &&
  cmp -s "$FIX/pending.before" "$MERV_NODE_RECONCILE_FILE" &&
  [ ! -e "$MERV_ACTION_LOCK_PATH" ] && [ ! -e "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" ] &&
  [ ! -e "$MERV_MAINTENANCE_RECOVERY_MARKER" ] &&
  grep -Fq 'Restore could not retire a deferred node action; the original installation was restored.' \
    "$FIX/results/maintenance_result.json" ||
  { cat "$FIX/output" >&2; fail 'deferred Disable cleanup failure did not roll back Restore'; }
pass 'failure to retire a deferred Disable rolls back Restore and preserves the marker'

merv_action_lock_enter && merv_action_lock_export_child_context || fail 'valid dispatcher parent'
action_nonce=$MERV_ACTION_LOCK_NONCE
action_start=$MERV_ACTION_LOCK_START
: >"$FIX/trace"
restore_run undo update yes dispatcher || { cat "$FIX/output" >&2; fail 'parent-owned Undo Update'; }
grep -qx 'hook:setupenable' "$FIX/trace" && grep -qx 'sync:authenticated' "$FIX/trace" ||
  fail 'parent-owned Restore hooks and Sync did not authenticate'
merv_action_lock_parent_owned && [ ! -e "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" ] ||
  fail 'dispatcher Action owner lost or Maintenance retained'
! merv_node_reconcile_active || fail 'Undo Update retained a deferred Disable'
merv_action_lock_leave "$MERV_ACTION_LOCK_PATH" "$action_nonce" "$action_start" self || fail 'valid dispatcher release'
merv_action_lock_clear_child_context
pass 'dispatcher Action survives successful Undo Update and delegates hooks and Sync separately'

merv_owner_lock_acquire "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" 0 0 update-fixture || fail 'Update owner for inventory'
maintenance_nonce=$MERV_LOCK_NONCE
merv_update_journal_write update-fixture quiesced fixture 0 0 1 0 0 fixture &&
  merv_update_quiesce_begin update-fixture || fail 'Update journal for inventory'
MERV_MAINTENANCE_DELEGATION_KIND=update MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ \
  MERV_UPDATE_OWNER_START="$MERV_LOCK_START" MERV_UPDATE_OWNER_NONCE="$maintenance_nonce" \
  restore_run inventory inventory-delegation || { cat "$FIX/output" >&2; fail 'Update inventory delegation'; }
[ ! -e "$MERV_ACTION_LOCK_PATH" ] &&
  merv_owner_lock_owner_matches "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" "$maintenance_nonce" ||
  fail 'delegated inventory changed its parent maintenance owner or acquired Action'
merv_update_quiesce_clear && merv_update_journal_clear &&
  merv_owner_lock_release "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" "$maintenance_nonce" || fail 'fixture Update cleanup'
pass 'authenticated Update still delegates Backup inventory independently of Action'

_restore_rc=0
merv_node_reconcile_write disable unreachable fixture 0 0 same-node-set ||
  fail 'create deferred Disable before Action release fault'
FIX_RELEASE_FAIL=1 restore_run undo restore yes cleanup-failed || _restore_rc=$?
[ "$_restore_rc" = 1 ] && [ -f "$MERV_ACTION_LOCK_PATH/owner" ] &&
  [ ! -e "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" ] &&
  ! merv_node_reconcile_active &&
  grep -Fq '"state":"error","phase":"cleanup"' "$FIX/results/maintenance_result.json" ||
  { cat "$FIX/output" >&2; fail 'Action cleanup failure did not reach caller and terminal result'; }
pass 'required Action release failure reports an error after Maintenance releases'

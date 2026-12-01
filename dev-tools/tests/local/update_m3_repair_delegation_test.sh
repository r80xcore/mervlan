#!/bin/sh
# Exercise the real controller adapter and Repair entry with canonical paths
# relocated to isolated host state. Unexpected standalone mutation is fenced.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=$(mktemp -d /tmp/mervlan-m3-delegation.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
interpreter=$(readlink "/proc/$$/exe")
case "$interpreter" in
  *busybox*) ln -s "$interpreter" "$work/ash"; shell=$work/ash ;;
  *) shell=$(command -v dash) ;;
esac
update=$repo/functions/update_mervlan.sh
repair=$repo/functions/update_mervlan_repair.sh
manifest=$repo/functions/update_mervlan_repair.manifest
mkdir -p "$work/target/mervlan-fixture/functions"
target=$work/target/mervlan-fixture/functions
sed "s|/tmp/mervlan_tmp/locks|$work/current/locks|g; s|/jffs/addons/mervlan_state|$work/current/state|g" "$repair" |
  awk '{ print } /^(repair_run|acquire|release|backup_files|publication|cleanup)\(\) \{/ {
    print "  echo unexpected-standalone-mutation >&2; exit 90"
  }' >"$target/update_mervlan_repair.sh"
cp "$manifest" "$target/update_mervlan_repair.manifest"
tar -czf "$work/target.tar.gz" -C "$work/target" mervlan-fixture
{
  printf '%s\n' '#!/bin/sh'
  sed -n '/^# BEGIN MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER$/,/^# END MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER$/p' "$update"
  for f in update_m3_sha256 update_m3_sha256_init update_m3_boot_private_dir update_m3_boot_controller_valid update_m3_context_valid \
    update_m3_archive_unchanged update_m3_target_entries_valid update_tree_valid update_m3_repair_input_context \
    update_m3_repair_input_check update_m3_repair_input_valid update_m3_repair_reader_hashes; do
    sed -n "/^$f() {/,/^}/p" "$update"
  done
  sed -n '/^update_m3_trees_equal() (/,/^)/p' "$update"
  sed -n '/^# BEGIN M3 REPAIR CHILD DELEGATION$/,/^# END M3 REPAIR CHILD DELEGATION$/p' "$update"
} | sed "s|/tmp/mervlan_tmp/locks|$work/current/locks|g; s|/jffs/addons/mervlan_state|$work/current/state|g" >"$work/controller"

cat >"$work/driver" <<'DRIVER'
set -eu
repo=$1 work=$2 shell=$3 scenario=$4
root=$work/current
_update_private_dir=${0%/*}
_update_private_handoff=1 UPDATE_M3_PARENT_INITIALIZED=1
trap 'rm -rf "$_update_private_dir"' EXIT
trap 'exit 143' TERM
fail() { printf 'FAIL %s: %s\n' "$scenario" "$*" >&2; exit 1; }
info() { :; }
error() { fail "$*"; }
LOCKDIR=$root/locks
MERV_STATE_ROOT=$root/state
MERV_BASE=$root/live
MERVLAN_BACKUP_DIR=$root/backups
TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$
STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original ARCHIVE=$TMP_BASE/mervlan.tar.gz
UPDATE_RUN_ID=fixture-$$
UPDATE_MAINTENANCE_LOCK=$LOCKDIR/mervlan_maintenance.lock
UPDATE_BACKUP_ID=mervlan.backup.fixture.tar.gz
UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID
input=$_update_private_dir/repair-input
request=$input/delegation/request
(umask 077; mkdir -p "$TMP_BASE" "$UPDATE_ORIGINAL_DIR/functions" "$UPDATE_ORIGINAL_DIR/settings" \
  "$UPDATE_ORIGINAL_DIR/www" "$MERV_BASE" "$MERVLAN_BACKUP_DIR" "$input/source" "$_update_private_dir/parent/settings" \
  "$TMP_BASE/m3-source-check" "$TMP_BASE/m3-backup-original-check")
for f in lib_identity lib_owner_lock; do cp "$repo/settings/$f.sh" "$_update_private_dir/parent/settings/"; done
git -C "$repo" show f84b598929aa7fd5ce96b3500dfeb5113e576e05:settings/lib_update_state.sh   >"$_update_private_dir/parent/settings/lib_update_state.sh"
# The child checks the frozen B0 reader before import.
b0=$repo/dev-tools/tests/local/fixtures/b0
awk '/^diff --git / { selected=($3 == "a/settings/lib_update_state.sh") }
     selected { print }' "$b0/source.patch" >"$root/b0-state.patch"
if [ -s "$root/b0-state.patch" ]; then
  /usr/bin/patch -s "$_update_private_dir/parent/settings/lib_update_state.sh" <"$root/b0-state.patch"
fi
[ "$(sha256sum "$_update_private_dir/parent/settings/lib_update_state.sh" | cut -d ' ' -f1)" = 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284 ]
# Bind deliberately different but compatible original readers.
for f in lib_identity lib_owner_lock lib_update_state; do
  printf '\n# synthetic compatible original generation\n' >>"$_update_private_dir/parent/settings/$f.sh"
done
for f in lib_identity lib_owner_lock lib_update_state; do . "$_update_private_dir/parent/settings/$f.sh"; done
. "$repo/settings/lib_action_lock.sh"
update_m3_sha256_init || fail 'SHA-256 provider initialization'
UPDATE_M3_PARENT_PROFILE=$(
  for f in lib_identity lib_owner_lock lib_update_state; do
    digest=$(update_m3_sha256 "$_update_private_dir/parent/settings/$f.sh") || exit 1
    printf '%s parent settings/%s.sh\n' "$digest" "$f"
  done
)
readonly UPDATE_M3_PARENT_PROFILE
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ UPDATE_MAINTENANCE_LOCK_OWNED=1
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 1800 0 fixture || fail 'maintenance acquisition'
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
UPDATE_QUIESCE_ACTIVE=1
merv_update_quiesce_begin "$UPDATE_RUN_ID"
journal() {
  merv_update_journal_write "$1" backup ref 0 1 1 0 0 "$UPDATE_BACKUP_FINAL" "$TMP_BASE" "$ARCHIVE" \
    "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR"
}
journal "$UPDATE_RUN_ID"
cp "$MERV_UPDATE_JOURNAL" "$root/journal-before"
cp "$MERV_UPDATE_QUIESCE_FILE" "$root/quiesce-before"
cp "$UPDATE_MAINTENANCE_LOCK/owner" "$root/maintenance-before"

# The R2A-4A fixture exercises real full-cohort prep, capacity, and extraction.
# Model its output here with a small archive and synthetic original/Recovery.
update_m3_repair_input_cohort_valid() { :; }
update_m3_parent_late_valid() { :; }
for f in install.sh uninstall.sh changelog.txt mervlan.asp functions/update_mervlan.sh functions/mervlan_boot.sh \
  functions/mervlan_wan.sh settings/settings.json www/index.html; do printf original >"$UPDATE_ORIGINAL_DIR/$f"; done
chmod 700 "$UPDATE_ORIGINAL_DIR/functions/mervlan_wan.sh"
printf '#!/bin/sh\n[ "$1" = check ] && [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/$2")" = backup ]\n' >"$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh"
printf recovery >"$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh"
printf state >"$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh"
cp "$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
chmod 700 "$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
chmod 600 "$MERVLAN_BACKUP_DIR/recovery_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-live-original-check"
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-backup-original-check/"
printf backup >"$UPDATE_BACKUP_FINAL"; printf metadata >"$UPDATE_BACKUP_FINAL.meta"
printf live >"$MERV_BASE/sentinel"
cp "$work/target.tar.gz" "$ARCHIVE"
tar -xzf "$ARCHIVE" -C "$input/source"
UPDATE_M3_ARCHIVE_ROOT=mervlan-fixture
cp -pR "$input/source/$UPDATE_M3_ARCHIVE_ROOT" "$STAGE_DIR"
cp -pR "$STAGE_DIR" "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT"
cp "$STAGE_DIR/functions/update_mervlan_repair.sh" "$input/repair.sh"
cp "$STAGE_DIR/functions/update_mervlan_repair.manifest" "$input/repair.manifest"
chmod 700 "$input/repair.sh"; chmod 600 "$input/repair.manifest"
UPDATE_M3_ARCHIVE_SHA256=$(update_m3_sha256 "$ARCHIVE")
UPDATE_M3_ARCHIVE_BYTES=$(wc -c <"$ARCHIVE" | tr -d '[:space:]')
UPDATE_M3_ENGINE_SHA256=$(update_m3_sha256 "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT/functions/update_mervlan_repair.sh")
UPDATE_M3_MANIFEST_SHA256=$(update_m3_sha256 "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT/functions/update_mervlan_repair.manifest")
readonly UPDATE_M3_ENGINE_SHA256 UPDATE_M3_MANIFEST_SHA256
UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256=$UPDATE_M3_ARCHIVE_SHA256
UPDATE_M3_REPAIR_INPUT_RUN=$UPDATE_RUN_ID UPDATE_M3_REPAIR_INPUT_READY=1
UPDATE_M3_ACQUIRE_SHA256=$UPDATE_M3_ARCHIVE_SHA256 UPDATE_M3_ACQUIRE_ARCHIVE=$ARCHIVE
UPDATE_M3_ACQUIRE_RUN=$UPDATE_RUN_ID UPDATE_M3_ACQUIRE_READY=1
UPDATE_M3_BOOT_RUN=$UPDATE_RUN_ID UPDATE_M3_BOOT_LIVE=$MERV_BASE
UPDATE_M3_BOOT_CONTROLLER_HASH=$(update_m3_sha256 "$0")
UPDATE_M3_PREPARATION_ENTERED=1 UPDATE_M3_PREPARATION_RUN=$UPDATE_RUN_ID
UPDATE_M3_PREPUBLICATION_READY=1 UPDATE_M3_PREPUBLICATION_RUN=$UPDATE_RUN_ID
UPDATE_M3_SOURCE_READY=1 UPDATE_M3_STAGE_READY=1 UPDATE_M3_ORIGINAL_READY=1 BACKUP_READY=1
UPDATE_M3_PARENT_LATE_READY=1 UPDATE_M3_PROBE_READY=1 UPDATE_M3_BOOT_READY=1
DESTRUCTIVE_TOUCHED=0 UPDATE_ACTIVATION_STARTED=0 TEARDOWN_DONE=0
export MERV_REPAIR_TEST_ONLY=1 LIB_UPDATE_STATE_LOADED

replace_field() {
  awk -v n="$1" -v v="$2" '{$n=v; print}' "$request" >"$root/request-new"
  # The real adapter has opened this inode as fd 8 before calling env.
  cat "$root/request-new" >"$request"
}
env() {
  [ "$#" -eq 6 ] && [ "$1:$2:$3" = '-i:PATH=/sbin:/bin:/usr/sbin:/usr/bin:/bin/sh' ] || fail 'unexpected launch'
  shift 3
  : >"$root/launched"
  for name in action manager; do cp "$LOCKDIR/mervlan_$name.lock/owner" "$root/$name-before"; done
  case "$scenario" in
    pid) replace_field 4 1 ;;
    generation) replace_field 5 1 ;;
    nonce) replace_field 6 invalid ;;
    forged) replace_field 1 fabricated ;;
    stale) replace_field 3 previous-run ;;
    mode) set -- "$1" "$2" full ;;
    maintenance-missing) mv "$UPDATE_MAINTENANCE_LOCK/owner" "$root/hold" ;;
    owner-symlink)
      mv "$UPDATE_MAINTENANCE_LOCK/owner" "$root/hold"
      ln -s "$root/hold" "$UPDATE_MAINTENANCE_LOCK/owner" ;;
    maintenance-changed) sed 's/^owner_nonce=.*/owner_nonce=replaced/' "$root/maintenance-before" >"$UPDATE_MAINTENANCE_LOCK/owner" ;;
    wrong-journal)
      journal other-run
      replace_field 15 "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" ;;
    wrong-quiesce)
      merv_update_quiesce_begin other-run
      replace_field 16 "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" ;;
    detached)
      /usr/bin/env -i PATH="$PATH" "$shell" -c '"$0" "$@"; result=$?; exit "$result"' "$shell" "$@"
      return $? ;;
    marker)
      /usr/bin/env -i PATH="$PATH" LIB_UPDATE_STATE_LOADED=1 "$shell" "$@"
      return $? ;;
    no-fd)
      /usr/bin/env -i PATH="$PATH" "$shell" "$@" 8<&-
      return $? ;;
    manager-lost|action-lost) kind=${scenario%-lost}; mv "$LOCKDIR/mervlan_$kind.lock/owner" "$root/hold" ;;
    identity-late|owner-reader-late|state-reader-late)
      case "$scenario" in
        identity-late) reader=lib_identity ;;
        owner-reader-late) reader=lib_owner_lock ;;
        state-reader-late) reader=lib_update_state ;;
      esac
      printf 'printf imported > "%s"\n' "$root/unbound-reader-imported" >>"$_update_private_dir/parent/settings/$reader.sh" ;;
    manifest-late) printf x >>"$input/repair.manifest" ;;
    archive-late) printf x >>"$ARCHIVE" ;;
    signal)
      /usr/bin/env -i PATH="$PATH" "$shell" -c 'kill -TERM "$$"'
      return $? ;;
    zero-without-claim) return 0 ;;
    orphan)
      /usr/bin/env -i PATH="$PATH" "$shell" -c '
        parent=$1 start=$2 interpreter=$3
        shift 3
        IFS= read -r line <"/proc/$parent/stat" || exit 91
        tail=${line##*) }
        [ "$(printf "%s\n" "$tail" | awk "{print \$20}")" = "$start" ] || exit 92
        IFS= read -r line <"/proc/$$/stat" || exit 93
        tail=${line##*) }; tail=${tail#* }
        [ "${tail%% *}" = "$parent" ] || exit 94
        kill -KILL "$parent" || exit 95
        exec "$interpreter" "$@"
      ' orphan "$$" "$MERV_UPDATE_OWNER_START" "$shell" "$@"
      return $? ;;
  esac
  /usr/bin/env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin "$shell" "$@"
}
mode=adaptive
case "$scenario" in
  full) mode=full ;;
  engine) printf '\n# changed\n' >>"$input/repair.sh" ;;
  manifest) printf x >>"$input/repair.manifest" ;;
  archive) printf x >>"$ARCHIVE" ;;
  action-busy|manager-busy)
    kind=${scenario%-busy}
    merv_owner_lock_acquire "$LOCKDIR/mervlan_$kind.lock" 0 0 fixture || fail busy ;;
  controller) chmod 755 "$_update_private_dir" ;;
  inherited-ready) UPDATE_M3_PREPUBLICATION_RUN=wrong ;;
  teardown) TEARDOWN_DONE=1 ;;
  # The verify-only child authenticates the archive bytes; backup bytes are
  # authenticated at prepared. Parent admission still requires backup files.
  recovery) mv "$UPDATE_BACKUP_FINAL" "$root/held-backup" ;;
esac
rc=0
update_m3_repair_delegate "$mode" >"$root/result" 2>&1 || rc=$?
case "$scenario" in
  adaptive|full)
    [ "$rc" = 0 ] && grep -Fxq "Update Repair delegation verified ($mode)" "$root/result" || {
      cat "$root/result" >&2; fail "admission status $rc"; }
    # The adapter cannot launch twice, and a replay from the real controller
    # with the still-openable ticket cannot make a second admission claim.
    if update_m3_repair_delegate "$mode"; then fail 'repeat adapter'; fi
    if /usr/bin/env -i PATH="$PATH" "$shell" "$input/repair.sh" --mervlan-update-verify "$mode" \
      8<"$request" >"$root/replay-result" 2>&1; then fail replay; fi
    grep -Fxq 'Update Repair delegation refused' "$root/replay-result" || fail 'replay status' ;;
  signal) [ "$rc" = 143 ] || fail "signal status $rc" ;;
  *) [ "$rc" = 2 ] || { cat "$root/result" >&2; fail "refusal status $rc"; } ;;
esac
case "$scenario" in
  engine|manifest|action-busy|manager-busy|controller|inherited-ready|teardown|recovery)
    [ ! -e "$root/launched" ] || fail 'launched after parent refusal' ;;
  adaptive|full|signal|zero-without-claim) [ -e "$root/launched" ] || fail 'missing child' ;;
  *) grep -Fxq 'Update Repair delegation refused' "$root/result" || { cat "$root/result" >&2; fail 'missing child refusal'; } ;;
esac
case "$scenario" in
  adaptive|full) [ -d "$input/delegation/admitted" ] || fail claim ;;
  *) [ ! -e "$input/delegation/admitted" ] || fail 'refused child claimed admission' ;;
esac
case "$scenario" in
  maintenance-missing|owner-symlink) mv -f "$root/hold" "$UPDATE_MAINTENANCE_LOCK/owner" ;;
  maintenance-changed) cp "$root/maintenance-before" "$UPDATE_MAINTENANCE_LOCK/owner" ;;
  manager-lost|action-lost) mv "$root/hold" "$LOCKDIR/mervlan_${scenario%-lost}.lock/owner" ;;
  recovery) mv "$root/held-backup" "$UPDATE_BACKUP_FINAL" ;;
  wrong-journal) cp "$root/journal-before" "$MERV_UPDATE_JOURNAL" ;;
  wrong-quiesce) cp "$root/quiesce-before" "$MERV_UPDATE_QUIESCE_FILE" ;;
esac
[ ! -e "$root/unbound-reader-imported" ] || fail 'altered private reader was imported'
if [ -f "$root/launched" ]; then
  for name in action manager; do cmp -s "$root/$name-before" "$LOCKDIR/mervlan_$name.lock/owner" || fail "$name lock changed"; done
fi
cmp -s "$root/maintenance-before" "$UPDATE_MAINTENANCE_LOCK/owner" || fail 'maintenance lock changed'
cmp -s "$root/journal-before" "$MERV_UPDATE_JOURNAL" && cmp -s "$root/quiesce-before" "$MERV_UPDATE_QUIESCE_FILE" ||
  fail 'Update state changed'
[ "$(find "$MERVLAN_BACKUP_DIR" -type d | wc -l)" -eq 1 ] && [ "$(ls -A "$MERVLAN_BACKUP_DIR" | wc -l)" -eq 5 ] ||
  fail 'secondary backup'
[ "$(ls -A "$MERV_BASE")" = sentinel ] && [ "$(cat "$MERV_BASE/sentinel")" = live ] || fail publication
DRIVER

for scenario in adaptive full pid generation nonce forged stale mode maintenance-missing maintenance-changed owner-symlink \
  wrong-journal wrong-quiesce detached marker no-fd manager-lost action-lost identity-late owner-reader-late state-reader-late manifest-late archive-late \
  signal zero-without-claim engine manifest archive action-busy manager-busy controller inherited-ready teardown recovery orphan; do
  mkdir "$work/current"
  rc=0
  "$shell" -c '
    set -eu
    work=$1
    dir=/tmp/mervlan-update-controller.$$.$(/bin/date +%s%N)
    (umask 077; mkdir "$dir")
    printf "%s\n" "$dir" >"$work/current/controller-path"
    cat "$work/controller" "$work/driver" >"$dir/controller.sh"
    exec "$3" "$dir/controller.sh" "$2" "$work" "$3" "$4"
  ' fixture "$work" "$repo" "$shell" "$scenario" || rc=$?
  if [ "$scenario" = orphan ]; then
    [ "$rc" = 137 ]
    # The shell running the exact child entry has been reparented. Wait
    # boundedly for its refusal before touching the fixture evidence.
    for second in 1 2 3 4 5; do
      if grep -Fxq 'Update Repair delegation refused' "$work/current/result"; then break; fi
      sleep 1
    done
    grep -Fxq 'Update Repair delegation refused' "$work/current/result"
    private=$(cat "$work/current/controller-path")
    case "$private" in /tmp/mervlan-update-controller.*) ;; *) exit 1 ;; esac
    suffix=${private#/tmp/mervlan-update-controller.}
    case "${suffix%.*}:${suffix##*.}" in *[!0-9:]*|:*|*:) exit 1 ;; esac
    [ ! -e "$private/repair-input/delegation/admitted" ]
    for name in maintenance action manager; do
      cmp -s "$work/current/$name-before" "$work/current/locks/mervlan_$name.lock/owner"
    done
    cmp -s "$work/current/journal-before" "$work/current/state/update.journal"
    cmp -s "$work/current/quiesce-before" "$work/current/state/update.quiesce"
    [ "$(ls -A "$work/current/live")" = sentinel ] && [ "$(cat "$work/current/live/sentinel")" = live ]
    rm -rf "$private"
  elif [ "$rc" -ne 0 ]; then
    exit "$rc"
  fi
  printf 'PASS %s\n' "$scenario"
  rm -rf "$work/current"
done

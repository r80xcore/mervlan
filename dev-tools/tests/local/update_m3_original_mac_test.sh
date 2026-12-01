#!/bin/sh
# Isolated backup and cold-Recovery matrix. The end-to-end baseline fixture
# separately qualifies the full publication and original boot controller.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
mkdir -p /tmp/mervlan_tmp
work=$(mktemp -d /tmp/mervlan_tmp/selftest.mervlan-mac.XXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
shell=$(readlink "/proc/$$/exe")
case "$shell" in *busybox*) ln -s "$shell" "$work/ash"; shell=$work/ash ;; esac
mkdir "$work/b0"
b0=$repo/dev-tools/tests/local/fixtures/b0
git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 \
  functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt |
  tar -xf - -C "$work/b0"
(cd "$work/b0" && /usr/bin/patch -s -p1 <"$b0/source.patch" && /usr/bin/sha256sum -c "$b0/SHA256SUMS" >/dev/null)
chmod 755 "$work/b0/functions/mervlan_recover.sh"
up=$repo/functions/update_mervlan.sh
for f in update_m3_sha256_init update_m3_sha256 update_m3_context_valid update_m3_boot_controller_valid update_m3_boot_private_dir \
  update_path_absent_authoritative update_cleanup_files update_cleanup_tree update_m3_mac_identity \
  update_m3_mac_record update_m3_original_mac_capture update_m3_recovery_target_valid \
  update_checksum_value update_prepare_archive_metadata create_durable_preupdate_backup; do
  sed -n "/^$f() {/,/^}/p" "$up"
done >"$work/helpers"
cat >"$work/driver" <<'DRIVER'
set -eu
root=$1 work=$2 repo=$3 scenario=$4
_update_private_dir=${0%/*}
trap 'rm -rf "$_update_private_dir"' EXIT
_update_private_handoff=1 UPDATE_M3_PARENT_INITIALIZED=1
MERV_BASE=$root/live MERV_STATE_ROOT=$root/state MERVLAN_BACKUP_DIR=$root/backups
MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_BACKUP_DIR
MERV_MAC_DB_ACTIVE=$root/active.db MERV_MAC_DB_JFFS=$MERV_BASE/tmp/mac_shield.db
UPDATE_MAINTENANCE_LOCK=$root/locks/mervlan_maintenance.lock
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$UPDATE_MAINTENANCE_LOCK
LOGROOT=$root/logs LOG_SYSLOG=0 TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
UPDATE_RUN_ID=mac-$$ UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
(umask 077; mkdir -p "$root/locks" "$MERVLAN_BACKUP_DIR" "$MERV_STATE_ROOT" "$STAGE_DIR/functions")
cp -pR "$work/b0" "$MERV_BASE"
for lib in var_settings lib_identity lib_owner_lock lib_json lib_ssh lib_backup_state lib_maintenance_recovery lib_update_state; do
  . "$MERV_BASE/settings/$lib.sh"
done
cp "$repo/functions/mervlan_recover.sh" "$STAGE_DIR/functions/"
chmod 755 "$STAGE_DIR/functions/mervlan_recover.sh"
cp "$MERV_BASE/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
cp "$MERV_BASE/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh"
cp "$STAGE_DIR/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
printf 'target\n' >"$ARCHIVE"
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 fixture
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
merv_update_quiesce_begin "$UPDATE_RUN_ID"
fail() { printf 'FAIL %s: %s\n' "$scenario" "$*" >&2; exit 1; }
info() { :; }
warn() { :; }
update_m3_sha256_init || fail "digest provider"
UPDATE_M3_TARGET_RECOVERY_SHA256=$(update_m3_sha256 "$STAGE_DIR/functions/mervlan_recover.sh")
UPDATE_M3_RECOVERY_IDENTITIES=$(
  for file in "$STAGE_DIR/functions/mervlan_recover.sh" "$MERV_BASE/settings/lib_update_state.sh" \
    "$repo/settings/lib_update_state.sh" "$MERV_BASE/settings/lib_maintenance_recovery.sh" \
    "$repo/settings/lib_maintenance_recovery.sh" "$repo/settings/lib_identity.sh" "$repo/settings/lib_owner_lock.sh"; do
    update_m3_sha256 "$file" || exit 1
  done | paste -sd :
)
mkdir "$MERV_BASE/tmp"
case "$scenario" in
  active-only|structural|identical|checkpoint-empty|copy-fail|payload-*) printf '1 02:00:00:00:00:01 wl0.1 10\n' >"$MERV_MAC_DB_ACTIVE" ;;
  active-empty|mixed-empty) : >"$MERV_MAC_DB_ACTIVE" ;;
  obstructed) ln -s "$root/missing" "$MERV_MAC_DB_ACTIVE" ;;
esac
case "$scenario" in
  identical|payload-*) cp -p "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" ;;
  structural|checkpoint-only|mixed-empty) printf '2 02:00:00:00:00:02 wl0.2 20\n' >"$MERV_MAC_DB_JFFS" ;;
  checkpoint-empty) : >"$MERV_MAC_DB_JFFS" ;;
esac
if [ "$scenario" = copy-fail ]; then
  cp() {
    case "$*" in *mac/active.db)
      for dest do :; done
      printf 'partial' >"$dest"
      return 1 ;;
    esac
    command cp "$@"
  }
fi
cp -pR "$MERV_BASE" "$UPDATE_ORIGINAL_DIR"
case "$scenario" in
  obstructed|copy-fail)
    if create_durable_preupdate_backup "$UPDATE_ORIGINAL_DIR" mac 1; then fail 'unsafe capture accepted'; fi
    [ -z "$(find "$MERVLAN_BACKUP_DIR" -name '*.tar.gz*')" ] || fail 'published incomplete backup'
    printf 'PASS %s\n' "$scenario"
    exit 0 ;;
esac
create_durable_preupdate_backup "$UPDATE_ORIGINAL_DIR" mac 1 || fail 'backup creation'
if [ "$scenario" = payload-missing ] || [ "$scenario" = payload-corrupt ]; then
  mkdir "$root/damaged"
  tar -xzf "$UPDATE_BACKUP_FINAL" -C "$root/damaged"
  if [ "$scenario" = payload-missing ]; then
    rm "$root/damaged/original/.backup_state/mac/active.db"
  else
    printf x >>"$root/damaged/original/.backup_state/mac/active.db"
  fi
  tar -czf "$UPDATE_BACKUP_FINAL" -C "$root/damaged" original
  update_prepare_archive_metadata "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_ID" "$UPDATE_BACKUP_FINAL.meta" mac
fi
merv_update_journal_write "$UPDATE_RUN_ID" backup ref 0 1 1 0 0 \
  "$UPDATE_BACKUP_FINAL" "$TMP_BASE" "$ARCHIVE" "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR"
[ "$scenario" != identical ] || cp -p "$MERV_UPDATE_JOURNAL" "$root/format1-journal"
merv_update_combined_transition prepared "$UPDATE_RUN_ID" "$TMP_BASE" "$(update_m3_sha256 "$ARCHIVE")" \
  "$UPDATE_BACKUP_ID" "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")"
diff -r "$MERV_BASE" "$UPDATE_ORIGINAL_DIR" >/dev/null || fail 'original changed'
mv "$TMP_BASE" "$root/no-controller-work"
cold=$root/cold
extract() {
  test_shell=$(readlink "/proc/$$/exe")
  case "$test_shell" in *busybox*) test_shell=$work/ash ;; esac
  /bin/sh -ec '
    mkdir "$1/.mervlan.new.$$" "$1/.mervlan.old.$$"
    printf retain >"$1/.mervlan.new.$$/sentinel"
    printf retain >"$1/.mervlan.old.$$/sentinel"
    exec env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERVLAN_RECOVERY_TMP_ROOT="$2" \
      MERVLAN_RECOVERY_BACKUP_ROOT="$1" MERVLAN_RECOVERY_STATE_ROOT="$3" \
      MERVLAN_RECOVERY_ACTIVE_ROOT="$4/no-installed" \
      "$5" "$1/recover.sh" extract-original-mac "$6" "$2/original-mac.fixture"
  ' cold "$MERVLAN_BACKUP_DIR" "$cold" "$MERV_STATE_ROOT" "$root" "$test_shell" "$UPDATE_BACKUP_ID"
}
case "$scenario" in
  payload-*)
    if extract; then fail 'tampered durable payload accepted'; fi
    [ ! -e "$cold/original-mac.fixture" ] ;;
  *)
    extract || fail 'cold Recovery'
    out=$cold/original-mac.fixture
    update_m3_mac_record "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" | cmp -s - "$out/format"
    for role in active checkpoint; do
      case "$role" in active) original=$MERV_MAC_DB_ACTIVE ;; *) original=$MERV_MAC_DB_JFFS ;; esac
      if [ -f "$original" ]; then cmp -s "$original" "$out/$role.db"; else [ ! -e "$out/$role.db" ]; fi
    done ;;
esac
# Retain real owner records at both barrier paths after this shell exits.
cp -pR "$UPDATE_MAINTENANCE_LOCK" "$root/locks/mervlan_action.lock"
cp -pR "$UPDATE_MAINTENANCE_LOCK" "$root/locks/mervlan_manager.lock"
[ "$(find "$MERVLAN_BACKUP_DIR" -name sentinel | wc -l)" = 2 ] || fail 'read-only Recovery removed installation evidence'
printf 'PASS %s\n' "$scenario"
DRIVER
for scenario in identical structural active-only checkpoint-only neither active-empty mixed-empty checkpoint-empty \
  obstructed copy-fail payload-missing payload-corrupt; do
  "$shell" -ec '
    private=/tmp/mervlan-update-controller.$$.$(/bin/date +%s%N)
    (umask 077; mkdir "$private")
    cat "$2/helpers" "$2/driver" >"$private/controller.sh"
    exec "$1" "$private/controller.sh" "$2/$4" "$2" "$3" "$4"
  ' fixture "$shell" "$work" "$repo" "$scenario"
done
# Demonstrate the read path again after the real controller process has
# exited, retaining only its durable journal and authenticated backup.
root=$work/identical
owner=$(sed -n 's/^owner_pid=//p' "$root/state/update.journal")
if kill -0 "$owner" 2>/dev/null; then exit 1; fi
mv "$root/live" "$root/removed-live"
cold=$root/cold-after-exit
id=$(sed -n 's/^backup_id=//p' "$root/state/update.journal")
env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERVLAN_RECOVERY_TMP_ROOT="$cold" \
  MERVLAN_RECOVERY_BACKUP_ROOT="$root/backups" MERVLAN_RECOVERY_STATE_ROOT="$root/state" \
  MERVLAN_RECOVERY_ACTIVE_ROOT="$root/live" \
  "$shell" "$root/backups/recover.sh" extract-original-mac "$id" "$cold/original-mac.fixture"
cmp -s "$root/active.db" "$cold/original-mac.fixture/active.db"
cmp -s "$root/removed-live/tmp/mac_shield.db" "$cold/original-mac.fixture/checkpoint.db"
printf '%s\n' 'PASS cold Recovery after owner exit'

cat >"$work/restore-driver" <<'RESTORE_TEST'
set -eu
root=$1 fault=$2 repo=$3
MERVLAN_RECOVERY_BACKUP_ROOT=$root/backups
MERVLAN_RECOVERY_STATE_ROOT=$root/state
MERVLAN_RECOVERY_ACTIVE_ROOT=$root/live
MERVLAN_RECOVERY_TMP_ROOT=$root/restore
MERVLAN_RECOVERY_LOCK_OVERRIDE=$root/locks/mervlan_maintenance.lock
MERVLAN_RECOVERY_SOURCE_ONLY=1
cmp -s "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh" "$repo/functions/mervlan_recover.sh"
. "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh"
df() {
  case "$fault:$*" in
    authority:*"$root/restore")
      command mv "$RECOVERY_LOCK/owner" "$root/saved-recovery-owner" || return 1 ;;
    ram-space:*"$root/restore"|flash-space:*"$root/backups")
      command df "$@" | awk 'NR == 2 { $4 = 0; $5 = "100%" } { print }'
      return $? ;;
  esac
  command df "$@"
}
tar() {
  case "$fault:$1" in incomplete:-xzpf)
    command tar "$@" && rm "$RECOVERY_STAGE/original/.backup_state/mac/format" || return 1 ;;
    *) command tar "$@" ;;
  esac
}
cp() {
  case "$fault:$*" in
    stage-copy:*'/.mervlan.new.'*)
      for dest do :; done
      mkdir "$dest" && printf 'partial' >"$dest/partial"
      return 1 ;;
  esac
  command cp "$@"
}
mv() {
  case "$fault:$*" in
    interrupted:*'/.mervlan.new.'*" $root/live") kill -KILL "$$" ;;
    replacement:*'/.mervlan.new.'*" $root/live"|mac-write:*'/.mervlan-mac.'*" $root/active.db") return 1 ;;
  esac
  command mv "$@"
}
recovery_combined_restore independent "$root/active.db"
RESTORE_TEST

run_restore() {
  restore_rc=0
  "$shell" "$work/restore-driver" "$root" "$1" "$repo" || restore_rc=$?
}
for scenario in identical structural active-only checkpoint-only neither active-empty mixed-empty checkpoint-empty payload-missing payload-corrupt; do
  root=$work/$scenario
  journal=$root/state/update.journal
  id=$(sed -n 's/^backup_id=//p' "$journal")
  rm -rf "$root/no-controller-work"
  sha256sum "$journal" "$root/state/update.quiesce" "$root/backups/$id" "$root/backups/$id.meta" >"$root/restore.sha256"
  case "$scenario" in
    payload-*)
      run_restore pass
      [ "$restore_rc" -eq 1 ] && [ ! -e "$root/backups/.mervlan.recovery" ]
      sha256sum -c "$root/restore.sha256" >/dev/null
      printf 'PASS restore refused %s\n' "$scenario"
      continue ;;
    identical) mv "$root/removed-live" "$root/live" ;;
  esac
  cp -pR "$root/live" "$root/expected"
  if [ "$scenario" = identical ]; then
    mv "$journal" "$root/format2-journal"
    cp -p "$root/format1-journal" "$journal"
    run_restore pass
    [ "$restore_rc" -eq 1 ] && [ ! -e "$root/backups/.mervlan.recovery" ]
    cmp -s "$root/format1-journal" "$journal"
    diff -r "$root/expected" "$root/live"
    mv "$root/format2-journal" "$journal"
    printf '%s\n' 'PASS format-1 interval retained journal and unchanged installation'
    for damaged in "$root/backups/$id" "$root/backups/$id.meta"; do
      cp -p "$damaged" "$root/file-before"
      printf 'corruption\n' >>"$damaged"
      run_restore pass
      [ "$restore_rc" -eq 1 ] && [ ! -e "$root/backups/.mervlan.recovery" ]
      mv "$root/file-before" "$damaged"
      printf 'PASS refused damaged %s\n' "${damaged##*/}"
    done
  fi
  if [ -f "$root/active.db" ]; then cp -p "$root/active.db" "$root/expected-active"; fi
  chmod 700 "$root/live/changelog.txt"
  printf 'dirty active\n' >"$root/active.db"
  printf 'dirty checkpoint\n' >"$root/live/tmp/mac_shield.db"
  printf 'dirty source\n' >>"$root/live/changelog.txt"
  case "$scenario" in
    identical) fault=interrupted ;;
    structural) fault=mac-write ;;
    active-only) fault=stage-copy ;;
    checkpoint-only) fault=replacement ;;
    neither) fault=incomplete ;;
    active-empty) fault=ram-space ;;
    mixed-empty) fault=flash-space ;;
    checkpoint-empty) fault=authority ;;
  esac
  if [ "$fault" != none ]; then
    run_restore "$fault"
    case "$fault" in interrupted) [ "$restore_rc" -eq 137 ] ;; *) [ "$restore_rc" -eq 1 ] ;; esac
    sha256sum -c "$root/restore.sha256" >/dev/null
    case "$fault" in
      interrupted|mac-write|stage-copy|replacement) [ -f "$root/backups/.mervlan.recovery" ] ;;
      *) [ ! -e "$root/backups/.mervlan.recovery" ] && grep -qx 'dirty source' "$root/live/changelog.txt" ;;
    esac
    if [ "$fault" = authority ]; then
      run_restore pass
      [ "$restore_rc" -eq 1 ] && [ ! -e "$root/backups/.mervlan.recovery" ]
      mv "$root/saved-recovery-owner" "$root/locks/mervlan_maintenance.lock/owner"
    fi
    printf 'PASS %s preserved failure evidence\n' "$fault"
  fi
  run_restore pass
  [ "$restore_rc" -eq 3 ]
  diff -r "$root/expected" "$root/live"
  [ "$(stat -c %a "$root/expected/changelog.txt")" = "$(stat -c %a "$root/live/changelog.txt")" ]
  if [ -f "$root/expected-active" ]; then
    cmp -s "$root/expected-active" "$root/active.db"
  else
    [ ! -e "$root/active.db" ]
  fi
  sha256sum -c "$root/restore.sha256" >/dev/null
  grep -qx 'phase=displaced' "$root/backups/.mervlan.recovery"
  printf 'PASS exact restore %s\n' "$scenario"
done

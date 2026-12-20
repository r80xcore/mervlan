#!/bin/sh
# GROUP=UPDATE MAC_SHIELD RECOVERY
# COLLISION=8
# Exercise the real Update MAC backup helper using only synthetic files.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=/tmp/mervlan-update-mac-backup-test.$$
(umask 077; mkdir "$root") || exit 1
trap 'rm -rf "$root"' EXIT HUP INT TERM
updater=$repo/functions/update_mervlan.sh
sed -n '/^update_path_absent_authoritative() {/,/^}/p' "$updater" > "$root/functions"
sed -n '/^backup_main_mac_db_for_update() {/,/^}/p' "$updater" >> "$root/functions"
awk '/^# Preserve main MAC DB before teardown/{copy=1} /^# REPLACE INSTALLATION/{exit} copy{print}' "$updater" > "$root/teardown-gate"
. "$root/functions"
fail() { echo "FAIL: $*" >&2; exit 1; }
info() { :; }
warn() { return 0; }
cp() {
  case "${COPY_MODE:-normal}" in
    fail) return 1 ;;
    wrong) /bin/cp "$@" && printf 'wrong\n' > "$3" ;;
    missing) /bin/cp "$@" && rm -f "$3" ;;
    *) /bin/cp "$@" ;;
  esac
}
setup() {
  rm -rf "$root/work"
  mkdir -p "$root/work/backup/tmp" "$root/work/active" "$root/work/jffs"
  BACKUP_DIR=$root/work/backup
  MERV_MAC_DB_ACTIVE=$root/work/active/db
  MERV_MAC_DB_JFFS=$root/work/jffs/db
  MAC_DB_BACKUP_PRESENT=9 MERV_UPDATE_MAC_BACKUP_SEQ=0 COPY_MODE=normal
}
reject() { if backup_main_mac_db_for_update; then fail "unexpected success: $*"; fi; [ "$MAC_DB_BACKUP_PRESENT" = 0 ] || fail "flag set: $*"; }

setup
backup_main_mac_db_for_update || fail 'absent databases'
[ "$MAC_DB_BACKUP_PRESENT" = 0 ] || fail 'absent flag'

setup
printf 'active original\n' > "$MERV_MAC_DB_ACTIVE"
printf 'different JFFS database\n' > "$MERV_MAC_DB_JFFS"
printf 'older JFFS backup\n' > "$BACKUP_DIR/tmp/mac_shield.db"
backup_main_mac_db_for_update || fail 'nonempty active'
[ "$MAC_DB_BACKUP_PRESENT" = 1 ] && cmp -s "$MERV_MAC_DB_ACTIVE" "$BACKUP_DIR/tmp/mac_shield.db" || fail 'active bytes'

setup
: > "$MERV_MAC_DB_ACTIVE"
printf 'stale nonempty backup\n' > "$BACKUP_DIR/tmp/mac_shield.db"
backup_main_mac_db_for_update || fail 'empty active'
[ "$MAC_DB_BACKUP_PRESENT" = 1 ] && [ -f "$BACKUP_DIR/tmp/mac_shield.db" ] && [ ! -s "$BACKUP_DIR/tmp/mac_shield.db" ] || fail 'empty database'

setup
printf 'JFFS fallback\n' > "$MERV_MAC_DB_JFFS"
backup_main_mac_db_for_update || fail 'JFFS fallback'
[ "$MAC_DB_BACKUP_PRESENT" = 1 ] && cmp -s "$MERV_MAC_DB_JFFS" "$BACKUP_DIR/tmp/mac_shield.db" || fail 'JFFS bytes'

for mode in fail wrong missing; do
  setup
  printf 'current database\n' > "$MERV_MAC_DB_ACTIVE"
  printf 'old backup\n' > "$BACKUP_DIR/tmp/mac_shield.db"
  COPY_MODE=$mode
  reject "$mode"
  [ "$(cat "$BACKUP_DIR/tmp/mac_shield.db")" = 'old backup' ] || fail "$mode replaced existing backup"
  reject "repeated $mode"
  [ "$(cat "$BACKUP_DIR/tmp/mac_shield.db")" = 'old backup' ] || fail "$mode admitted stale backup"
  COPY_MODE=normal
  backup_main_mac_db_for_update || fail "retry after $mode"
  [ "$MAC_DB_BACKUP_PRESENT" = 1 ] && cmp -s "$MERV_MAC_DB_ACTIVE" "$BACKUP_DIR/tmp/mac_shield.db" || fail "retry bytes after $mode"
done

setup
printf 'current database\n' > "$MERV_MAC_DB_ACTIVE"
printf 'old backup\n' > "$BACKUP_DIR/tmp/mac_shield.db"
( cmp() { printf called > "$root/work/cmp-called"; return 1; }; reject 'comparison failure' )
[ -f "$root/work/cmp-called" ] || fail 'comparison fault not reached'
[ "$(cat "$BACKUP_DIR/tmp/mac_shield.db")" = 'old backup' ] || fail 'comparison failure replaced backup'
setup
printf 'current database\n' > "$MERV_MAC_DB_ACTIVE"
printf 'old backup\n' > "$BACKUP_DIR/tmp/mac_shield.db"
( mv() { printf called > "$root/work/mv-called"; return 1; }; reject 'publication failure' )
[ -f "$root/work/mv-called" ] || fail 'publication fault not reached'
[ "$(cat "$BACKUP_DIR/tmp/mac_shield.db")" = 'old backup' ] || fail 'publication failure replaced backup'

setup
printf 'protected\n' > "$root/work/protected"
ln -s "$root/work/protected" "$MERV_MAC_DB_ACTIVE"
reject 'symlink source'
[ "$(cat "$root/work/protected")" = protected ] || fail 'symlink source changed'
rm "$MERV_MAC_DB_ACTIVE"
mkdir "$MERV_MAC_DB_ACTIVE"
reject 'directory source'
rmdir "$MERV_MAC_DB_ACTIVE"
ln -s "$root/work/missing" "$MERV_MAC_DB_ACTIVE"
reject 'dangling source symlink'

setup
printf 'protected\n' > "$root/work/protected"
ln -s "$root/work/protected" "$MERV_MAC_DB_JFFS"
reject 'symlink fallback source'
[ "$(cat "$root/work/protected")" = protected ] || fail 'symlink fallback changed'

setup
printf 'source\n' > "$MERV_MAC_DB_ACTIVE"
printf 'protected\n' > "$root/work/protected"
ln -s "$root/work/protected" "$BACKUP_DIR/tmp/mac_shield.db"
reject 'symlink destination'
[ "$(cat "$root/work/protected")" = protected ] || fail 'symlink destination changed'
rm "$BACKUP_DIR/tmp/mac_shield.db"
mkdir "$BACKUP_DIR/tmp/mac_shield.db"
reject 'directory destination'
rmdir "$BACKUP_DIR/tmp/mac_shield.db"
rmdir "$BACKUP_DIR/tmp"
ln -s "$root/work" "$BACKUP_DIR/tmp"
reject 'symlink backup directory'

# Run the exact production gate and teardown block with inert action stubs.
setup
printf 'source\n' > "$MERV_MAC_DB_ACTIVE"
printf '#!/bin/sh\nexit 0\n' > "$root/work/boot"
chmod 700 "$root/work/boot"
BOOT_SCRIPT=$root/work/boot TEARDOWN_DONE=0 COPY_MODE=fail
fail_update() { printf '%s\n' "$TEARDOWN_DONE" > "$root/work/teardown-state"; exit 91; }
run_update_step() { printf '%s\n' "$1" >> "$root/work/teardown-actions"; }
rc=0
( . "$root/teardown-gate" ) || rc=$?
[ "$rc" = 91 ] && [ "$(cat "$root/work/teardown-state")" = 0 ] &&
  [ ! -e "$root/work/teardown-actions" ] && [ "$(cat "$MERV_MAC_DB_ACTIVE")" = source ] || fail 'failed backup reached teardown'
echo 'PASS: Update MAC backup preservation and teardown gate'

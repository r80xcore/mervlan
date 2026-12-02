#!/bin/sh
# Exercise production stage and fleet admission without dispatching a device job.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d /tmp/mervlan-target-fleet.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
fixture=$repo/dev-tools/tests/local/fixtures/repeatable-update
/bin/sh "$fixture/prepare.sh" "$repo" "$root"
updater=$repo/functions/update_mervlan.sh
{
  sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p;
    /^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p;
    /^CORE_STAGE_FILES=/,/^CORE_STAGE_DIRS=/p;
    /^update_m3_target_inventory() (/,/^)/p;
    /^update_m3_trees_equal() (/,/^)/p' "$updater"
  for fn in update_m3_sha256_init update_m3_sha256 update_m3_freeze_source update_m3_archive_unchanged \
    update_m3_bind_stage update_m3_target_runtime_contract update_m3_target_entries_valid \
    update_filter_source_tree update_changelog_version update_m3_repair_input_cohort_valid \
    update_m3_publication_target_valid update_m3_publication_target_code_valid \
    update_m3_target_state_valid update_m3_recovery_target_valid update_m3_boot_private_dir \
    update_m3_mac_identity update_m3_runtime_mac_valid update_m3_runtime_code_valid update_m3_run_fleet; do
    sed -n "/^$fn() {/,/^}/p" "$updater"
  done
} >"$root/functions"
. "$root/functions"

update_m3_context_valid() { :; }
update_require_space_kb() { :; }
update_path_size_kb() { du -sk "$1" | cut -f1; }
update_path_absent_authoritative() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
merv_owner_lock_path_chain_safe() { [ ! -L "$1" ] && [ -d "$1" ]; }
info() { :; }
warn() { :; }
error() { printf '%s\n' "$*" >&2; }

UPDATE_SOURCE=local
UPDATE_M3_NODES='1 192.0.2.1'
update_m3_sha256_init

bind() {
  TMP_BASE=$root/$1
  TMP_DIR=$root STAGE_DIR=$TMP_BASE/stage ARCHIVE=$TMP_BASE/mervlan.tar.gz
  RAW_ARCHIVE=$TMP_BASE/mervlan.tar
  mkdir "$TMP_BASE"
  acquire_local_update_archive "$2" "$ARCHIVE" &&
  update_m3_freeze_source && update_m3_bind_stage
}

for fault in missing symlink non-executable incompatible unguarded-owner-library; do
  mkdir -p "$root/$fault-input/mervlan-fault"
  cp -pR "$root/pkg/mervlan-changed"/. "$root/$fault-input/mervlan-fault/"
  file=$root/$fault-input/mervlan-fault/functions/sync_nodes.sh
  case "$fault" in
    missing) rm "$file" ;;
    symlink) rm "$file"; ln -s mervlan_boot.sh "$file" ;;
    non-executable) chmod 644 "$file" ;;
    incompatible) sed -i 's/fleet-sync-v1/fleet-sync-v2/' "$file" ;;
    unguarded-owner-library)
      sed -i '/^# MerVLAN combined Update contract: owner-mutation-v1$/d' \
        "$root/$fault-input/mervlan-fault/settings/lib_owner_lock.sh" ;;
  esac
  tar -czf "$root/$fault.tar.gz" -C "$root/$fault-input" mervlan-fault
  if (bind "$fault" "$root/$fault.tar.gz") >"$root/$fault.log" 2>&1; then
    printf 'FAIL accepted %s configured fleet executable\n' "$fault" >&2
    exit 1
  fi
  case "$fault" in
    symlink) ;;
    *) grep -Fq 'Target archive lacks a required combined Update runtime or fleet contract' "$root/$fault.log" ||
       { cat "$root/$fault.log" >&2; exit 1; } ;;
  esac
  printf 'PASS refused %s target contract fixture before publication\n' "$fault"
done
bind verified "$root/changed.tgz"
_update_private_dir=$TMP_BASE/controller
mkdir -p "$_update_private_dir/repair-input/source"
tar -xzf "$ARCHIVE" -C "$_update_private_dir/repair-input/source"
update_m3_archive_unchanged
update_m3_publication_target_valid
printf 'PASS configured Node stage accepted both changed fleet dependencies\n'
for path in functions/sync_nodes.sh settings/mac_shield_snapshot.sh install.sh settings/lib_owner_lock.sh; do
  cp -p "$STAGE_DIR/$path" "$root/file.before"
  printf '\n# modified after binding\n' >>"$STAGE_DIR/$path"
  if update_m3_publication_target_valid; then
    printf 'FAIL accepted changed bound stage file %s\n' "$path" >&2
    exit 1
  fi
  mv "$root/file.before" "$STAGE_DIR/$path"
done

# Carry staged identities into the same runtime verification used at dispatch.
MERV_BASE=$TMP_BASE/active
cp -pR "$STAGE_DIR" "$MERV_BASE"
run_dir=$_update_private_dir/target-runtime
(umask 077; mkdir "$run_dir")
update_m3_target_inventory "$STAGE_DIR" |
  awk '$1 ~ /[.]sh$/ && $2 ~ /^-/ { print $3, substr($1,3) }' >"$run_dir/code"
UPDATE_M3_RUNTIME_CODE=$(update_m3_sha256 "$run_dir/code")
UPDATE_M3_TARGET_RETIRED=1 UPDATE_M3_RUNTIME_MAC=absent
LOCKDIR=$root/locks MERV_STATE_ROOT=$root/state
mkdir -p "$LOCKDIR" "$MERV_STATE_ROOT" "$MERV_BASE/tmp"
MERV_MAC_DB_ACTIVE=$root/mac_shield.db MERV_MAC_DB_JFFS=$MERV_BASE/tmp/mac_shield.db
MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal
MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
SETTINGS_FILE=$MERV_BASE/settings/settings.json SYNC_SCRIPT=$MERV_BASE/functions/sync_nodes.sh
MERV_UPDATE_OWNER_START=1 MERV_UPDATE_OWNER_NONCE=owner
MERV_ACTION_LOCK_PARENT_PID=$$ MERV_ACTION_LOCK_PARENT_START=1 MERV_ACTION_LOCK_PARENT_NONCE=action
UPDATE_RC3_MANAGER_BARRIER_NONCE=manager
update_m3_repair_barriers_valid() { :; }
merv_node_list() { printf '%s\n' "$UPDATE_M3_NODES"; }
merv_action_lock_export_child_context() { :; }

# Keep the controller admission path real and substitute only the transport
# boundary. The maintained Sync and MAC pool fixtures cover child settlement.
env() {
  local arg manager= mac=
  [ "$1" = -i ] || return 90
  for arg; do
    case "$arg" in
      MERV_COMBINED_SYNC_MANAGER_NONCE=*) manager=${arg#*=} ;;
      MERV_COMBINED_SYNC_MAC=*) mac=${arg#*=} ;;
    esac
  done
  while [ "$#" -gt 2 ]; do shift; done
  [ "$1:$2:$manager:$mac" = "/bin/sh:$SYNC_SCRIPT:manager:absent" ] || return 90
  printf '%s\n' dispatch >>"$root/dispatch"
  return "$child_status"
}
for child_status in 0 1 75 10; do
  rc=0
  update_m3_run_fleet || rc=$?
  case "$child_status:$rc:$UPDATE_M3_FLEET" in
    0:0:ok|1:0:partial|75:0:partial|10:1:unconfirmed) ;;
    *) exit 1 ;;
  esac
done
[ "$(wc -l <"$root/dispatch")" -eq 4 ]
mkdir "$LOCKDIR/sync_nodes.lock"
child_status=0
if update_m3_run_fleet; then exit 1; fi
[ "$UPDATE_M3_FLEET" = unconfirmed ]
rmdir "$LOCKDIR/sync_nodes.lock"
for path in functions/sync_nodes.sh settings/mac_shield_snapshot.sh; do
  cp -p "$MERV_BASE/$path" "$root/file.before"
  printf '\n# modified after activation\n' >>"$MERV_BASE/$path"
  update_m3_run_fleet
  [ "$UPDATE_M3_FLEET" = partial ] && [ "$(wc -l <"$root/dispatch")" -eq 5 ] || exit 1
  mv "$root/file.before" "$MERV_BASE/$path"
done
printf 'PASS fleet admission used bound identities and retained settled and unconfirmed outcomes\n'

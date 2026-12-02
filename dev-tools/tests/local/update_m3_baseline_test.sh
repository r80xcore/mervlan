#!/bin/sh
# Host-only qualification of an actual installed payload and a distinct
# local target. The optional publisher scenarios can write only fixture files.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
mkdir -p /tmp/mervlan_tmp
root=$(mktemp -d /tmp/mervlan_standalone_fixture.b0.XXXXXX)
fixture_locks=$(mktemp -d /tmp/mervlan_tmp/selftest.mervlan-b0.XXXXXX)
cleanup_fixture() {
  cleanup_rc=$?
  if [ "$cleanup_rc" -eq 0 ]; then
    rm -rf "$root" "$fixture_locks"
  else
    printf 'retained failed fixture: %s %s\n' "$root" "$fixture_locks" >&2
  fi
}
trap cleanup_fixture EXIT
trap 'exit 1' HUP INT TERM
shell=$(readlink "/proc/$$/exe")
case "$shell" in *busybox*) ln -s "$shell" "$root/ash"; shell=$root/ash ;; esac

scenario=${1:-normal}
rollback=${2:-}
runtime=${3:-files}
case "$rollback" in ''|live|independent) ;; *) exit 2 ;; esac
case "$rollback:$runtime" in *:files|:runtime|live:runtime|live:runtime-faults|live:runtime-projection|live:finalize|independent:runtime|independent:runtime-retry|independent:runtime-projection|independent:runtime-projection-retry|independent:finalize|independent:finalize-interrupt) ;; *) exit 2 ;; esac
case "$scenario" in
  migration-update|migration-repair) [ "$rollback:$runtime" = :files ] || exit 2 ;;
  normal|pre-write|post-rename|adaptive|full|interrupted-preparation|before-first|prepare-fail|prefix|adaptive-prefix|owner-lost|final-fail|wrong-plan|bad-result|archive-damaged|stage-damaged|backup-damaged) ;;
  teardown-ok|teardown-unconfirmed|teardown-backup|teardown-runner|teardown-library|teardown-barrier|teardown-nonzero|teardown-residual|teardown-partial|teardown-interrupt|teardown-mac) ;;
  *) exit 2 ;;
esac
live=$root/jffs/addons/mervlan
case "$scenario" in
  migration-*)
    "$shell" "$repo/dev-tools/tests/local/fixtures/rc3-migration/prepare.sh" \
      "$repo" "$root" "$fixture_locks" "$shell" "$scenario"
    ;;
  *)
mkdir -p "$live" "$root/build" "$root/backups/mervlan.repair.retained"
b0=$repo/dev-tools/tests/local/fixtures/b0
git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 \
  functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt |
  tar -xf - -C "$live"
(cd "$live" && /usr/bin/patch -s -p1 <"$b0/source.patch" && /usr/bin/sha256sum -c "$b0/SHA256SUMS" >/dev/null)
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755) chmod "$mode" "$live/$rel" ;; esac
done <"$live/functions/update_mervlan_repair.manifest"
mkdir "$root/public" "$root/backup-tmp" "$root/logs" "$root/state" "$root/locks" "$root/tmp"
chmod 700 "$root/backups"
mkdir "$root/repair-proc" "$root/repair-tmp" "$root/jffs/addons/mervlan_backups" "$root/runtime"
printf 'MemAvailable: 400000 kB\n' >"$root/meminfo"
cp -pR "$live" "$root/build/mervlan-b0-clean"
tar -czf "$root/standalone.tar.gz" -C "$root/build" mervlan-b0-clean
MERV_BASE="$live" MERV_REPAIR_TEST_ONLY=1 MERV_REPAIR_TMP_ROOT="$root/repair-tmp" \
  MERV_REPAIR_PROC_ROOT="$root/repair-proc" MERV_REPAIR_MEMINFO="$root/meminfo" \
  MERV_REPAIR_BACKUP_ROOT="$root/jffs/addons/mervlan_backups" \
  MERV_REPAIR_LOCK="$root/locks/mervlan_maintenance.lock" MERV_REPAIR_LEGACY_LOCK_ROOT="$root/locks" \
  MERV_REPAIR_ACTION_LOCK="$root/locks/mervlan_action.lock" MERV_REPAIR_MANAGER_LOCK="$root/locks/mervlan_manager.lock" \
  FULL=0 "$shell" "$live/functions/update_mervlan_repair.sh" local "$root/standalone.tar.gz" >"$root/standalone.log" 2>&1 ||
  { cat "$root/standalone.log" >&2; exit 1; }
grep -q 'replaced=0 verified no-op' "$root/standalone.log"
[ -z "$(ls -A "$root/jffs/addons/mervlan_backups")" ]
printf '%s\n' 'PASS complete installed baseline can run standalone Repair with zero writes'
# A transition failure permanently blocks its controller. Qualify each
# damaged durable input in a fresh controller before the rest of normal.
if [ "${1:-normal}:${M3_BASELINE_REFUSALS:-all}" = normal:all ]; then
  for durable_fault in backup metadata; do
    case "$(readlink "/proc/$$/exe")" in
      *busybox*) M3_BASELINE_REFUSALS=$durable_fault busybox ash "$0" "$@" ;;
      *) M3_BASELINE_REFUSALS=$durable_fault dash "$0" "$@" ;;
    esac
  done
fi
if [ "$scenario:${M3_BASELINE_MAC_PRESENT:-0}" = normal:1 ]; then
  mkdir -p "$live/tmp"
  printf '%s\n' '100 02:00:00:00:00:01 wl0.1 10' >"$root/runtime/mac_shield.db"
  printf '%s\n' '90 02:00:00:00:00:01 wl0.1 10' >"$live/tmp/mac_shield.db"
fi
case "$scenario" in teardown-*)
  mkdir -p "$live/tmp" "$root/scripts" "$root/public-view" "$root/bin"
  sed 's/"BOOT_ENABLED": "0"/"BOOT_ENABLED": "1"/' "$live/settings/settings.json" >"$root/enabled"
  cp "$root/enabled" "$live/settings/settings.json"
  cp "$root/enabled" "$root/public-view/settings.json"
  printf '%s 02:00:00:00:00:01 wl0.1 10\n' "$(($(date +%s) - 10))" >"$live/tmp/mac_shield.db"
  cp "$live/tmp/mac_shield.db" "$root/runtime/mac_shield.db"
  if [ "$scenario" = teardown-ok ]; then
    cp "$live/tmp/mac_shield.db" "$root/checkpoint-before"
    printf '%s 02:00:00:00:00:01 wl0.1 10\n' "$(date +%s)" >"$root/mac-snapshot"
    sed -n '/^merv_mac_merge_db() {/,/^}/p' "$repo/settings/mac_shield_snapshot.sh" >"$root/mac-merge"
    (
      . "$root/mac-merge"
      MERV_MAC_DB_ACTIVE=$root/runtime/mac_shield.db MERV_MAC_DB_JFFS=$live/tmp/mac_shield.db
      MERV_MAC_MAX_AGE_SEC=3600
      merv_mac_merge_db "$root/mac-snapshot"
    )
    cmp -s "$root/checkpoint-before" "$live/tmp/mac_shield.db"
    ! cmp -s "$live/tmp/mac_shield.db" "$root/runtime/mac_shield.db"
    cp "$root/runtime/mac_shield.db" "$root/active-before"
  fi
  printf '%s\n' "$scenario" >"$root/teardown-case"
  cat >"$root/bin/cru" <<'CRU'
#!/bin/sh
[ "$#" = 1 ] && [ "$1" = l ] || exit 2
if [ -f "${0%/*}/../cron-residue" ]; then printf '%s\n' 'mervlan_health'; fi
CRU
  chmod 700 "$root/bin/cru"
  printf '%s\n' '### >>> MERVLAN START: services-start [tpl=services-start.v1.tpl md5=stub]' \
    '### <<< MERVLAN END: services-start [tpl=services-start-addon.v1.tpl md5=stub]' >"$root/scripts/services-start"
  printf '%s\n' '### >>> MERVLAN START: service-event [tpl=service-event.v1.tpl md5=stub]' >"$root/scripts/service-event"
  cat >"$root/action-fixture" <<'ACTION'
# The private launcher verified the exact original boot script and preloaded
# the exact B0 libraries. Only the device-facing dispatch is substituted.
[ "$MERV_SKIP_NODE_SYNC" = 1 ] && [ "$#" = 2 ] && [ -z "$2" ] || exit 96
type json_set_flag >/dev/null 2>&1 && type merv_qt_teardown >/dev/null 2>&1 || exit 96
ACTION=$1
if merv_update_mutation_blocked; then exit 96; fi
_case_root=${_boot_live%/jffs/addons/mervlan}
_case=$(cat "$_case_root/teardown-case") || exit 96
clear_hook() {
  # A real B0 template write under /jffs/scripts guarantees a shebang.
  # Keep that firmware path behavior in the relocated runtime fixture.
  if [ -f "$_case_root/runtime-fault" ]; then
    printf '#!/bin/sh\n' >"$1"
  else
    : >"$1"
  fi
}
printf '%s\n' "$1" >>"$_case_root/boot-actions"
case "$1:$_case" in
  disable:teardown-nonzero) exit 42 ;;
  disable:*)
    json_set_flag BOOT_ENABLED 0 "$SETTINGS_FILE" || exit 96
    clear_hook "$_case_root/scripts/services-start"
    [ "$_case" = teardown-residual ] || cp "$SETTINGS_FILE" "$_case_root/public-view/settings.json"
    case "$_case" in
      teardown-interrupt) kill -TERM "$$"; exit 143 ;;
      teardown-barrier) rm -f "$MERV_UPDATE_BOOT_MANAGER_PATH/owner" ;;
    esac ;;
  setupdisable:teardown-partial) exit 42 ;;
  setupdisable:*)
    clear_hook "$_case_root/scripts/service-event"
    rm -f "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" ;;
  *) exit 96 ;;
esac
ACTION
;; esac
if [ "$runtime" != files ]; then
  cp "$repo/dev-tools/tests/local/fixtures/r2c2/runtime.sh" "$root/runtime-fixture.sh"
  . "$root/runtime-fixture.sh"
  runtime_fixture_prepare "$root" "$live"
  case "$runtime" in
    runtime-projection) printf 'projection-matrix\n' >"$root/runtime-fault" ;;
    *) printf 'pass\n' >"$root/runtime-fault" ;;
  esac
  case "$scenario" in teardown-*)
    cp "$live/settings/settings.json" "$root/enabled"
    cp "$root/enabled" "$root/public-view/settings.json" ;;
  esac
fi
# Build the target separately from current sources. The child verifier's
# canonical router paths are relocated only in its host fixture copy.
target=$root/build/mervlan-b0-target
mkdir "$target"
while IFS= read -r rel; do
  case "$rel" in */*) mkdir -p "$target/${rel%/*}" ;; esac
  cp -p "$repo/$rel" "$target/$rel"
done <<TARGET_FILES
$(cut -d ' ' -f3- "$b0/SHA256SUMS")
TARGET_FILES
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755) chmod "$mode" "$target/$rel" ;; esac
done <"$target/functions/update_mervlan_repair.manifest"
engine=$target/functions/update_mervlan_repair.sh
sed "s|/tmp/mervlan_tmp/locks|$fixture_locks|g; s|/jffs/addons/mervlan_state|$root/state|g;
  s|:=/jffs/addons/mervlan_backups}|:=$root/backups}|;
  s|:=/jffs/addons/mervlan}|:=$live}|;
  s|MERV_REPAIR_PROC_ROOT:=/proc}|MERV_REPAIR_PROC_ROOT:=$root/repair-proc}|;
  s|:=/proc/meminfo}|:=$root/meminfo}|" "$engine" |
  awk -v scenario="$scenario" -v root="$root" '
    { print }
    /^prepare_publication\(\) \{/ && scenario == "before-first" { print "  return 1" }
    /cp "\$_pb_source"/ && scenario == "prepare-fail" { print "    return 1" }
    /mv -f "\$_pu_tmp" "\$_pu_target"/ {
      print "    printf \"%s\\n\" \"$_pu_rel\" >>\"" root "/renames\" || return 1"
      if (scenario == "prefix" || scenario == "adaptive-prefix") print "    return 1"
      if (scenario == "owner-lost") print "    rm -f \"$du_locks/mervlan_manager.lock/owner\" || return 1"
    }
    /^final_verify\(\) \{/ && scenario == "final-fail" { print "  return 1" }
    /select_publication &&$/ && scenario == "wrong-plan" {
      print "  printf x >>\"$WORK/classified\" &&"
    }
    /mv "\$WORK\/result.tmp"/ && scenario == "bad-result" { print "    printf x >>\"$WORK/result\"" }
    /^(acquire|release|backup_files|restore_transaction)\(\) \{/ {
      if (scenario !~ /^(normal|pre-write|post-rename)$/) print "  exit 90"
    }
  ' >"$root/host-engine"
cat "$root/host-engine" >"$engine"
case "$rollback:$runtime:${M3_PUBLIC_COLD_RECOVERY:-0}" in
  independent:finalize*:0|*:*:1)
    # Relocate the firmware MAC path before the target digest is bound.
    sed 's@independent /tmp/mervlan_tmp/mac_shield.db finalize@independent "${MERVLAN_RECOVERY_TMP_ROOT%/*}/runtime/mac_shield.db" finalize@' \
      "$target/functions/mervlan_recover.sh" >"$root/fixture-recover.sh"
    cat "$root/fixture-recover.sh" >"$target/functions/mervlan_recover.sh"
    ;;
esac
printf '\nHost fixture target differs from the installed release.\n' >>"$target/changelog.txt"
tar -czf "$root/target.tar.gz" -C "$root/build" mervlan-b0-target
printf '#!/bin/sh\nprintf "unexpected retained helper execution\\n" >"%s"\nexit 99\n' \
  "$root/obsolete-ran" >"$root/backups/mervlan.repair.retained/recover.sh"
chmod 700 "$root/backups/mervlan.repair.retained/recover.sh"
sha256sum "$root/backups/mervlan.repair.retained/recover.sh" >"$root/retained.sha256"
# Seed a stale root cache. The normal inventory child must refresh it
# before the controller selects the independent Recovery executable.
printf '#!/bin/sh\nprintf "unexpected stale cache execution\\n" >"%s"\nexit 99\n' \
  "$root/obsolete-ran" >"$root/backups/recover.sh"
chmod 700 "$root/backups/recover.sh"
printf ':\n' >"$root/backups/update_state.sh"
chmod 600 "$root/backups/update_state.sh"
    ;;
esac

up=$repo/functions/update_mervlan.sh
{
  for section in 'M3 PARENT INITIALIZATION' 'M3 PARENT LATE LIBRARIES' \
    'M3 PRIVATE SSH PROBE' 'M3 PREPARATION HELPERS' 'M3 PRIVATE BOOT RUNNER' \
    'M3 PREPUBLICATION COORDINATION' 'M3 PUBLICATION JOURNAL' \
    'M3 REPAIR CHILD DELEGATION' 'M3 UPDATE-OWNED PUBLICATION' 'M3 ORIGINAL TEARDOWN' \
    'M3 ORIGINAL ROLLBACK' 'MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER'; do
    sed -n "/^# BEGIN $section\$/,/^# END $section\$/p" "$up"
  done
  sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p;
          /^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p;
          /^CORE_STAGE_FILES=/,/^CORE_STAGE_DIRS=/p' "$up"
  for fn in update_changelog_version run_update_step update_record_phase update_path_absent_authoritative \
    update_cleanup_files update_cleanup_tree update_filter_source_tree update_tree_valid update_path_size_kb \
    update_fs_stats_kb update_require_space_kb update_checksum_value update_prepare_archive_metadata create_durable_preupdate_backup \
    update_rc3_recovery_helpers_ready update_mark_recovery_required backup_main_mac_db_for_update \
    update_m3_hold_clear; do
    sed -n "/^$fn() {/,/^}/p" "$up"
  done
} | sed "s|/tmp/mervlan_tmp/locks|$fixture_locks|g; s|/jffs/addons/mervlan_state|$root/state|g;
  " | sed 's|\$LOCKDIR|$FIXTURE_LOCKDIR|g; s|/bin/sh "$dir/repair.sh"|"$FIXTURE_SHELL" "$dir/repair.sh"|' >"$root/helpers"
case "$scenario" in teardown-*)
  # Keep device paths unreachable. The launcher still authenticates and
  # preloads the unchanged original closure before entering the fixture.
  sed -i 's|^\. "\$_boot_dir/functions/mervlan_boot.sh"$|. "${_boot_live%/jffs/addons/mervlan}/action-fixture"|;
          s|^\. "\$_boot_dir/templates/mervlan_templates.sh" \&\&$|mkdir() { [ "$*" = "-p /tmp/mervlan_tmp/mervlan_tpls" ] \&\& return 0; command mkdir "$@"; }\n. "$_boot_dir/templates/mervlan_templates.sh" \&\&|;
          s|/bin/sh "$launcher" "$1"|"$FIXTURE_SHELL" "$launcher" "$1"|;
          s|"\$PUBLIC_SETTINGS_FILE"|"$root/public-view/settings.json"|g;
          s|"\$SERVICES_START"|"$root/scripts/services-start"|g;
          s|"\$SERVICE_EVENT_WRAPPER"|"$root/scripts/service-event"|g' "$root/helpers"
  ! grep -Fq '. "$_boot_dir/functions/mervlan_boot.sh"' "$root/helpers"
  grep -Fq '/action-fixture"' "$root/helpers"
;; esac

cat >"$root/driver" <<'DRIVER'
set -e
root=$1 scenario=$2 FIXTURE_SHELL=$3 rollback=$4 FIXTURE_LOCKDIR=$5 runtime=$6
_update_private_dir=${0%/*}
_update_private_source=$root/trusted-controller.sh
_update_private_handoff=1
trap 'rc=$?; if [ "$rc" -ne 0 ]; then printf "FAIL baseline step=%s rc=%s\n" "$step" "$rc" >&2; fi; rm -rf "$_update_private_dir"' EXIT
step=configuration
MERV_BASE=$root/jffs/addons/mervlan
MERV_STATE_ROOT=$root/state
TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$
BACKUP_DIR=$TMP_BASE/backup
ARCHIVE=$TMP_BASE/mervlan.tar.gz RAW_ARCHIVE=$TMP_BASE/mervlan.tar
STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
MERVLAN_BACKUP_DIR=$root/backups
case "$scenario" in
  migration-*)
    MERV_STATE_ROOT=${MERV_BASE%/*}/mervlan_state
    MERVLAN_BACKUP_DIR=${MERV_BASE%/*}/mervlan_backups
    ;;
esac
MERVLAN_BACKUP_DIR_OVERRIDE=$MERVLAN_BACKUP_DIR
MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_BACKUP_DIR
MERVLAN_PUBLIC_ROOT_OVERRIDE=$root/public
MERVLAN_PUBLIC_RESULTS_OVERRIDE=$root/public/results
MERVLAN_WWW_USER_ROOT_OVERRIDE=$root/public
MERVLAN_TMP_ROOT_OVERRIDE=$root/backup-tmp
MERVLAN_UNDO_DIR_OVERRIDE=$root/undo
MERVLAN_RECOVERY_ACTIVE_ROOT=$MERV_BASE
MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
LOGROOT=$root/logs LOG_SYSLOG=0
UPDATE_MAINTENANCE_LOCK=$FIXTURE_LOCKDIR/mervlan_maintenance.lock
MERV_ACTION_LOCK_PATH=$FIXTURE_LOCKDIR/mervlan_action.lock
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$UPDATE_MAINTENANCE_LOCK
MERV_UPDATE_STEP_DIR=$root/steps UPDATE_STEP_SEQ=0
UPDATE_SOURCE=local UPDATE_LOCAL_ARCHIVE=$root/target.tar.gz
UPDATE_RUN_ID=b0-$$ UPDATE_JFFS_RESERVE_KB=5120
DESTRUCTIVE_TOUCHED=0 UPDATE_ACTIVATION_STARTED=0 TEARDOWN_DONE=0 BACKUP_READY=0 MAC_DB_BACKUP_PRESENT=0
MERV_MAC_DB_ACTIVE=$root/runtime/mac_shield.db
MERV_DHCP_HOLD_TEST_MODE=1 MERV_DHCP_HOLD_TEST_ROOT=$FIXTURE_LOCKDIR
MERV_DHCP_HOLD_STATE_ROOT=$FIXTURE_LOCKDIR/dhcp_hold
MERV_DHCP_HOLD_LEGACY_MARKER=$FIXTURE_LOCKDIR/merv_dhcp_hold.active
cat >"$FIXTURE_LOCKDIR/ebtables" <<'DHCP_EBTABLES'
#!/bin/sh
[ -n "${SIM_ROOT:-}" ] || exit 71
exec "$SIM_ROOT/runtime-bin/ebtables" "$@"
DHCP_EBTABLES
chmod 700 "$FIXTURE_LOCKDIR/ebtables"
if [ ! -x "$root/runtime-bin/ebtables" ]; then
  mkdir -p "$root/runtime-bin"
  cat >"$root/runtime-bin/ebtables" <<'EBTABLES'
#!/bin/sh
case "$*" in
  '-t filter -L --Lx') exit 0 ;;
  '-t filter -L')
    printf '%s\n' 'Bridge table: filter' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' \
      'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' 'Bridge chain: OUTPUT, entries: 0, policy: ACCEPT' ;;
  '-t filter -L INPUT --Lx'|'-t filter -L INPUT')
    printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' ;;
  '-t filter -L FORWARD --Lx'|'-t filter -L FORWARD')
    printf '%s\n' 'ebtables -t filter -P FORWARD ACCEPT' ;;
  *) exit 1 ;;
esac
EBTABLES
  chmod 700 "$root/runtime-bin/ebtables"
fi
MERV_DHCP_HOLD_EBTABLES=$FIXTURE_LOCKDIR/ebtables
SIM_ROOT=$root SIM_FAULT=pass
case "$scenario" in teardown-*)
  export PATH="$root/bin:$PATH"
;; esac
PATH="$root/runtime-bin:$PATH"
export PATH
export MERV_BASE MERV_STATE_ROOT LOGROOT LOG_SYSLOG MERVLAN_MAINTENANCE_LOCK_OVERRIDE
export MERV_DHCP_HOLD_TEST_MODE MERV_DHCP_HOLD_TEST_ROOT MERV_DHCP_HOLD_STATE_ROOT MERV_DHCP_HOLD_LEGACY_MARKER
export MERV_DHCP_HOLD_EBTABLES
export SIM_ROOT SIM_FAULT
export MERVLAN_BACKUP_DIR_OVERRIDE MERVLAN_TMP_ROOT_OVERRIDE MERVLAN_PUBLIC_ROOT_OVERRIDE
export MERVLAN_PUBLIC_RESULTS_OVERRIDE MERVLAN_WWW_USER_ROOT_OVERRIDE MERVLAN_UNDO_DIR_OVERRIDE
export MERVLAN_RECOVERY_ACTIVE_ROOT MERVLAN_RECOVERY_STATE_ROOT
(umask 077; mkdir "$TMP_BASE")
[ "$scenario" != teardown-ok ] || mkdir "$BACKUP_DIR"
fail_update() { printf 'FAIL unexpected ordinary Update abort: %s\n' "$*" >&2; exit 1; }

step=initialize
update_m3_parent_initialize || exit 1
update_m3_bind_original_publication && update_m3_publication_original_valid "$MERV_BASE" || exit 1
# Refuse a changed original executable even when checking the live tree alone.
(
  file=$MERV_BASE/functions/update_mervlan.sh
  cp -p "$file" "$root/original-controller.saved" || exit 1
  trap 'mv -f "$root/original-controller.saved" "$file"' EXIT
  printf '\n# modified after original binding\n' >>"$file" || exit 1
  if update_m3_publication_original_valid "$MERV_BASE"; then exit 1; fi
) || exit 1
UPDATE_M3_ORIGINAL_PROBE_SHA256=$(update_m3_sha256 "$MERV_BASE/functions/ssh_hostkey_probe.sh") || exit 1
readonly UPDATE_M3_ORIGINAL_PROBE_SHA256
case "$scenario" in teardown-*)
  # Exercise the original DHCP status, lock, release and absence functions
  # with a relocated state root and a deterministic inspection command.
  ebtables() {
    case "$*" in
      '-t filter -L --Lx')
        if [ -f "$root/rule-residue" ]; then cat "$root/rule-residue"; fi ;;
      '-t filter -L')
        printf '%s\n' 'Bridge table: filter' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' \
          'Bridge chain: OUTPUT, entries: 0, policy: ACCEPT'
        if [ -f "$root/rule-residue" ]; then
          printf '%s\n' 'Bridge chain: FORWARD, entries: 1, policy: ACCEPT'
          sed 's/^ebtables -t filter -A FORWARD //' "$root/rule-residue"
        else
          printf '%s\n' 'Bridge chain: FORWARD, entries: 0, policy: ACCEPT'
        fi ;;
      '-t filter -L FORWARD --Lx'|'-t filter -L INPUT --Lx') return 0 ;;
      *) return 1 ;;
    esac
  }
;; esac
case "$runtime:$scenario" in
  files:teardown-*)
    update_m3_hold_clear || { printf 'Update DHCP Hold clear predicate rejected initialized clear state\n' >&2; exit 1; }
    printf '%s\n' 'PASS actual Update DHCP Hold clear predicate accepted observable clear state' ;;
  files:*) ;;
  *)
    update_m3_hold_clear || { printf 'Update DHCP Hold clear predicate rejected initialized clear state\n' >&2; exit 1; }
    printf '%s\n' 'PASS actual Update DHCP Hold clear predicate accepted observable clear state' ;;
esac
merv_update_direct_admission_gate || exit 1
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 fixture
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1 MERV_MAINTENANCE_DELEGATION_KIND=update
export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE MERV_MAINTENANCE_DELEGATION_KIND
merv_update_quiesce_begin "$UPDATE_RUN_ID"
update_record_phase quiesced
step=target-acquisition
update_m3_acquire_selected_source || exit 1
mkdir "$TMP_BASE/unpacked"
tar -xzf "$ARCHIVE" -C "$TMP_BASE/unpacked"
mv "$TMP_BASE/unpacked/mervlan-b0-target" "$STAGE_DIR"
update_filter_source_tree "$STAGE_DIR"

step=original-preparation
case "${MERV_M3_ARCHIVE_TRUST:-absent}" in
  present)
    mkdir -p "${MERV_SSH_TRUST_FILE%/*}"
    chmod 700 "${MERV_SSH_TRUST_FILE%/*}"
    printf 'MERV_SSH_TRUST_V1\nversion\tnode_id\tslot\tmac\thost\tport\talgorithm\tpublic_key_b64\tfingerprint_sha256\tcreated_epoch\tupdated_epoch\n' >"$MERV_SSH_TRUST_FILE"
    chmod 600 "$MERV_SSH_TRUST_FILE" ;;
  absent) rm -f "$MERV_SSH_TRUST_FILE" ;;
  *) exit 2 ;;
esac
if [ "$scenario" = interrupted-preparation ]; then
  mkdir -p "${MERV_MAC_DB_ACTIVE%/*}"
  printf '%s 02:00:00:00:00:01 wl0.1 10\n' "$(($(date +%s) - 10))" >"$MERV_MAC_DB_ACTIVE"
fi
update_m3_prepare_prepublication || exit 1
[ "${UPDATE_M3_PREPUBLICATION_READY:-0}" = 1 ] && [ "${UPDATE_M3_BOOT_READY:-0}" = 1 ]
case "$scenario" in
  migration-*)
    step=migration-original-side
    type merv_owner_lock_mutate >/dev/null
    [ "${UPDATE_M3_ORIGINAL_READY:-0}" = 1 ]
    update_m3_original_code_valid || exit 1
    update_m3_publication_recovery_ready || exit 1
    [ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ]
    sha256sum -c "$root/retained.sha256" >/dev/null
    merv_update_quiesce_clear && merv_update_journal_clear &&
      merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$MERV_UPDATE_OWNER_NONCE" || exit 1
    printf '%s\n' "PASS $scenario reached guarded original preparation before Repair delegation"
    exit 0
    ;;
esac
printf '%s\n' 'PASS genuine original preparation, private boot launcher and inventory cache refresh'
if [ "$scenario" = interrupted-preparation ]; then
  journal_hash=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
  quiesce_hash=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")
  candidate="$MERV_STATE_ROOT/update.prepare.$journal_hash.$quiesce_hash"
  [ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] &&
    [ "$(merv_update_journal_get phase '')" = backup ] &&
    [ "$(merv_update_journal_get activation_started '')" = 0 ] &&
    [ ! -L "$candidate" ] && [ -f "$candidate" ] &&
    [ "$(LC_ALL=C ls -ld "$candidate" | cut -c1-10)" = -rw------- ] || exit 1
  merv_update_combined_read "$candidate" || exit 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = prepared:0 ] || exit 1
  [ "$MERV_UPDATE_COMBINED_BINDING" = \
    "$UPDATE_RUN_ID|$TMP_BASE|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE" ] || exit 1
  printf '%s\n' "$MERV_UPDATE_COMBINED_BINDING" >"$root/interrupted-binding"
  printf '%s\n' "$journal_hash" >"$root/interrupted-journal.sha256"
  printf '%s\n' "$quiesce_hash" >"$root/interrupted-quiesce.sha256"
  [ "$(tar -tzf "$UPDATE_BACKUP_FINAL" | grep -c '/.backup_state/ssh_trust/known_hosts.v1$')" = \
    "$( [ "${MERV_M3_ARCHIVE_TRUST:-absent}" = present ] && printf 1 || printf 0 )" ] || exit 1
  cp -pR "$UPDATE_ORIGINAL_DIR" "$root/expected-original"
  cp -p "$MERV_MAC_DB_ACTIVE" "$root/expected-active"
  if [ -f "$MERV_SSH_TRUST_FILE" ]; then
    cp -p "$MERV_SSH_TRUST_FILE" "$root/expected-trust"
  else
    : >"$root/expected-trust-absent"
  fi
  sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" >"$root/final-retained.sha256"
  printf '%s\n' "$TMP_BASE" >"$root/controller-work"
  printf '%s\n' "$candidate" >"$root/interrupted-candidate"
  printf '%s\n' 'PASS preparation stopped with format 1 plus an authenticated candidate'
  exit 0
fi
step=verify-original-and-target
update_m3_publication_original_valid
cmp -s "$MERV_BASE/changelog.txt" "$UPDATE_ORIGINAL_DIR/changelog.txt"
cmp -s "$MERV_BASE/changelog.txt" "$TMP_BASE/m3-backup-original-check/original/changelog.txt"
if cmp -s "$STAGE_DIR/changelog.txt" "$UPDATE_ORIGINAL_DIR/changelog.txt"; then exit 1; fi
[ "$(update_m3_sha256 "$ARCHIVE")" != "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ]
update_m3_repair_input_prepare
update_m3_publication_target_valid
[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ]
[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ]

step=delegation
if [ -n "$rollback" ]; then
  cp -pR "$UPDATE_ORIGINAL_DIR" "$root/expected-original"
  if [ -f "$MERV_MAC_DB_ACTIVE" ]; then cp -p "$MERV_MAC_DB_ACTIVE" "$root/expected-active"; fi
fi
if update_m3_record_publication_boundary prepared; then exit 1; fi
mode=adaptive
case "$scenario" in full|prefix|owner-lost|prepare-fail|final-fail) mode=full ;; esac
update_m3_repair_delegate "$mode" || exit 1
update_m3_publication_prepare_recovery
sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
  "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" >"$root/unchanged.sha256"
reject_boundary() {
  if update_m3_record_publication_boundary "$1"; then
    printf 'Unexpected boundary %s at %s\n' "$1" "$step" >&2
    exit 1
  fi
}
if [ "$scenario" = normal ]; then
  step=refusal-checks
  journal_before=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
  reject_boundary publication-possible
  record="$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac/format"
  candidate="$MERV_STATE_ROOT/update.prepare.$journal_before.$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")"
  sha256sum "$candidate" "$MERV_UPDATE_JOURNAL" >"$root/prepared-boundary.sha256"
  refusal_cases=${M3_BASELINE_REFUSALS:-all}
  check_prepared_refusal() {
    case " $refusal_cases " in *" all "*|*" $1 "*) ;; *) return 0 ;; esac
    printf 'Checking prepared refusal: %s (%s)\n' "$1" "$2"
    reject_boundary prepared
    sha256sum -c "$root/prepared-boundary.sha256" >/dev/null
  }
  for file in "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" "$record"; do
    if [ -f "$file" ]; then
      cp -p "$file" "$root/mac-boundary-original"
      printf '\nchanged\n' >>"$file"
      check_prepared_refusal mac "changed $file"
      rm "$file"
      check_prepared_refusal mac "missing $file"
      mv "$root/mac-boundary-original" "$file"
    else
      created_parent=
      if [ ! -d "${file%/*}" ]; then
        created_parent=${file%/*}
        mkdir "$created_parent"
      fi
      printf unexpected >"$file"
      check_prepared_refusal mac "unexpected $file"
      rm "$file"
      if [ -n "$created_parent" ]; then rmdir "$created_parent"; fi
    fi
    sha256sum -c "$root/unchanged.sha256" "$root/prepared-boundary.sha256" >/dev/null
  done
  case " $refusal_cases " in
    *" all "*|*" mac "*) printf 'PASS prepared refused changed MAC identities and retained backup, candidate and journal (present=%s)\n' "${M3_BASELINE_MAC_PRESENT:-0}" ;;
  esac
  # Stage a coherent but unsupported executable across all original views.
  # Authentic B0 is restored before the positive test.
  for tree in "$MERV_BASE" "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-live-original-check" \
      "$TMP_BASE/m3-backup-original-check/original"; do
    printf '\n# unsupported original\n' >>"$tree/functions/update_mervlan.sh"
  done
  check_prepared_refusal original 'coherently changed original Update code'
  for tree in "$MERV_BASE" "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-live-original-check" \
      "$TMP_BASE/m3-backup-original-check/original"; do
    cat "$root/original-updater" >"$tree/functions/update_mervlan.sh"
  done
  for file in "$MERV_BASE/functions/mervlan_recover.sh" "$STAGE_DIR/changelog.txt" \
      "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" "$MERVLAN_BACKUP_DIR/update_state.sh" \
      "$_update_private_dir/parent/settings/lib_update_state.sh"; do
    case "$file" in
      "$MERV_BASE"/*) refusal_case=live-recovery ;;
      "$STAGE_DIR"/*) refusal_case=stage ;;
      "$UPDATE_BACKUP_FINAL") refusal_case=backup ;;
      "$UPDATE_BACKUP_FINAL.meta") refusal_case=metadata ;;
      "$MERVLAN_BACKUP_DIR"/*) refusal_case=cached-reader ;;
      *) refusal_case=private-reader ;;
    esac
    case "$refusal_cases:$refusal_case" in all:backup|all:metadata) continue ;; esac
    cp -p "$file" "$root/restore-file"
    printf '\n# damaged\n' >>"$file"
    check_prepared_refusal "$refusal_case" "damaged $file"
    mv "$root/restore-file" "$file"
    UPDATE_M3_REPAIR_INPUT_READY=1
    case "$refusal_cases:$refusal_case" in
      backup:backup|metadata:metadata)
        [ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_RECOVERY_REQUIRED" = format-1-backup:1:1 ]
        reject_boundary prepared
        sha256sum -c "$root/unchanged.sha256" "$root/prepared-boundary.sha256" >/dev/null
        ;;
    esac
  done
  saved_nonce=$UPDATE_RC3_MANAGER_BARRIER_NONCE
  UPDATE_RC3_MANAGER_BARRIER_NONCE=invalid
  check_prepared_refusal manager 'changed Manager nonce'
  UPDATE_RC3_MANAGER_BARRIER_NONCE=$saved_nonce
  saved_nonce=$MERV_UPDATE_OWNER_NONCE
  MERV_UPDATE_OWNER_NONCE=invalid
  check_prepared_refusal owner 'changed maintenance nonce'
  MERV_UPDATE_OWNER_NONCE=$saved_nonce
  [ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal_before" ]
  if [ "$refusal_cases" != all ] && [ "$refusal_cases" != intent ]; then
    printf 'PASS selected prepared refusal cases: %s\n' "$refusal_cases"
    exit 0
  fi
  if [ "$refusal_cases" = all ]; then
    printf '%s\n' 'PASS unsupported original and changed inputs, cache and owner refused before format 2'
  fi
fi
fault=none flushes=0
sync() {
  flushes=$((flushes + 1))
  case "$fault:$flushes" in pre-write:1|post-rename:2) return 1 ;; esac
  if [ "$fault" = repair-flush ] && grep -qx 'state=repair-verified' "$MERV_UPDATE_JOURNAL"; then return 1; fi
  /bin/sync
}
cached_status() {
  MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" "$MERVLAN_BACKUP_DIR/recover.sh" update-status
}
step=prepared
if update_m3_publish_repair "$mode"; then exit 1; fi
if [ "$scenario" = pre-write ]; then
  fault=pre-write
  reject_boundary prepared
  [ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_RECOVERY_REQUIRED" = format-1-backup:1:1 ]
  [ "$(cached_status)" = ordinary_update_recovery=required ]
  fault=none
  reject_boundary prepared
else
  update_m3_record_publication_boundary prepared
  [ "$UPDATE_M3_PUBLICATION_STATE" = prepared ]
  printf '%s\n' 'PASS dormant prepared independently read back by Recovery'
  step=intent
  if [ "$scenario" = post-rename ]; then
    fault=post-rename flushes=0
    reject_boundary publication-possible
    [ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_RECOVERY_REQUIRED" = publication-possible:1:1 ]
    [ "$(cached_status)" = "$(printf 'combined_state=publication-possible\nbackup_id=%s\n' "$UPDATE_BACKUP_ID")" ]
    fault=none
    reject_boundary publication-possible
    if update_m3_publish_repair "$mode"; then exit 1; fi
  else
    if [ "$scenario" = normal ]; then
      if update_m3_record_publication_boundary prepared; then exit 1; fi
      sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" >"$root/intent-boundary.sha256"
      for file in "$STAGE_DIR/changelog.txt" "$MERV_BASE/functions/mervlan_recover.sh" \
          "$_update_private_dir/parent/settings/lib_update_state.sh" "$MERV_MAC_DB_ACTIVE"; do
        if [ -f "$file" ]; then cp -p "$file" "$root/restore-file"; fi
        printf '\n# damaged after prepared\n' >>"$file"
        sha256sum "$file" >"$root/intent-tampered.sha256"
        reject_boundary publication-possible
        sha256sum -c "$root/intent-boundary.sha256" "$root/unchanged.sha256" "$root/intent-tampered.sha256" >/dev/null
        [ ! -e "$candidate" ] && [ -z "${UPDATE_M3_INTENT_JOURNAL:-}" ]
        if [ -f "$root/restore-file" ]; then
          mv "$root/restore-file" "$file"
        else
          rm "$file"
        fi
        UPDATE_M3_REPAIR_INPUT_READY=1
        printf 'PASS intent refused changed %s and retained prepared evidence\n' "$file"
      done
    fi
    update_m3_record_publication_boundary publication-possible
    [ "$UPDATE_M3_PUBLICATION_STATE" = publication-possible ]
    printf '%s\n' 'PASS dormant publication intent independently read back by Recovery'
  fi
fi
case "$scenario" in
  normal|pre-write|post-rename) update_m3_publication_original_valid ;;
  *)
    step=publication
    if "$FIXTURE_SHELL" "$_update_private_dir/repair-input/repair.sh" --mervlan-update-publish "$mode" \
      8<"$_update_private_dir/repair-input/delegation/request"; then exit 1; fi
    wrong_mode=full
    [ "$mode" != full ] || wrong_mode=adaptive
    if update_m3_publish_repair "$wrong_mode"; then exit 1; fi
    case "$scenario" in
      teardown-unconfirmed)
        fault=repair-flush
        if update_m3_publish_repair "$mode"; then exit 1; fi
        [ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_M3_REPAIR_VERIFIED_JOURNAL" = repair-verified:1: ]
        [ "$(cached_status)" = "$(printf 'combined_state=repair-verified\nbackup_id=%s\n' "$UPDATE_BACKUP_ID")" ]
        if update_m3_teardown_original || update_m3_teardown_ready; then exit 1; fi
        [ ! -e "$root/boot-actions" ]
        ;;
      adaptive|full|teardown-*)
        update_m3_publish_repair "$mode" || exit 1
        [ "$UPDATE_M3_PUBLICATION_STATE" = repair-verified ]
        plan=$_update_private_dir/repair-input/plan/work/classified
        awk -F'|' '$7 == 1 { print $6 }' "$plan" >"$root/expected-renames"
        cmp -s "$root/expected-renames" "$root/renames"
        count=$(wc -l <"$root/renames")
        case "$mode" in
          full) [ "$count" = 58 ] ;;
          adaptive) [ "$count" -gt 0 ] && [ "$count" -lt 58 ] ;;
        esac
        printf 'PASS %s published and independently verified %s files in order\n' "$mode" "$count"
        case "$scenario" in teardown-*)
          step=teardown
          changed=
          case "$scenario" in
            teardown-backup) changed=$UPDATE_BACKUP_FINAL.meta ;;
            teardown-runner) changed=$_update_private_dir/boot/launcher.sh ;;
            teardown-library) changed=$_update_private_dir/boot/templates/mervlan_templates.sh ;;
            teardown-mac) changed=$MERV_MAC_DB_ACTIVE ;;
          esac
          if [ -n "$changed" ]; then cp -p "$changed" "$root/saved"; printf x >>"$changed"; fi
          if [ "$scenario" = teardown-ok ]; then
            # A poisoned installed boot executable proves there is no fallback.
            printf '%s\n' 'exit 99' >"$MERV_BASE/functions/mervlan_boot.sh"
            update_m3_teardown_original && update_m3_teardown_ready || exit 1
            [ "$(cat "$root/boot-actions")" = "$(printf 'disable\nsetupdisable')" ]
            [ "$UPDATE_ACTIVATION_STARTED" = 0 ]
            [ "$(cached_status)" = "$(printf 'combined_state=repair-verified\nbackup_id=%s\n' "$UPDATE_BACKUP_ID")" ]
            printf '%s\n' 'PASS authenticated teardown completed with activation unset'
            cp "$_update_private_dir/teardown.settings" "$root/expected"
            printf x >>"$_update_private_dir/teardown.settings"
            if update_m3_teardown_ready; then exit 1; fi
            mv "$root/expected" "$_update_private_dir/teardown.settings"
            saved_run=$UPDATE_RUN_ID
            UPDATE_RUN_ID=stale
            if update_m3_teardown_ready; then exit 1; fi
            UPDATE_RUN_ID=$saved_run
            printf '%s\n' 'PASS changed completion settings and stale run cannot authorize teardown'
            printf '%s\n' 'mervlan_health' >"$root/runtime-cron"
            if update_m3_teardown_postconditions; then exit 1; fi
            rm "$root/runtime-cron"
            printf '%s\n' 'PASS residual health cron refuses teardown completion'
            printf '%s\n' '### <<< MERVLAN END: service-event [tpl=service-event.v1.tpl md5=orphan]' >"$root/scripts/service-event"
            if update_m3_teardown_postconditions; then exit 1; fi
            printf '%s\n' 'PASS orphan service-event marker refuses teardown completion'
            if [ "$runtime" = files ]; then
              : >"$root/scripts/service-event"
            else
              printf '#!/bin/sh\n' >"$root/scripts/service-event"
            fi
            cp -p "$root/runtime-rules/FORWARD" "$root/teardown-forward"
            for chain in MERV_QT MERV_MAC MERV_DHCP_HOLD; do
              printf 'ebtables -t filter -A FORWARD -j %s\n' "$chain" >"$root/rule-residue"
              printf '%s\n' "-A FORWARD -j $chain" >>"$root/runtime-rules/FORWARD"
              if update_m3_teardown_postconditions; then exit 1; fi
              cp -p "$root/teardown-forward" "$root/runtime-rules/FORWARD"
              printf 'PASS residual %s rule refuses teardown completion\n' "$chain"
            done
            rm "$root/rule-residue"
            update_m3_teardown_postconditions
            [ ! -e "$MERV_MAC_DB_ACTIVE" ] && [ ! -e "$MERV_MAC_DB_JFFS" ]
            # Run Recovery with an absent installed tree and the entire
            # controller transaction workspace unavailable.
            mv "$TMP_BASE" "$root/removed-workspace"
            cold=$root/cold-recovery
            env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
              MERVLAN_RECOVERY_ACTIVE_ROOT="$root/missing-installed" MERVLAN_RECOVERY_TMP_ROOT="$cold" \
              MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" "$MERVLAN_BACKUP_DIR/recover.sh" \
              extract-original-mac "$UPDATE_BACKUP_ID" "$cold/original-mac.fixture"
            cmp -s "$root/active-before" "$cold/original-mac.fixture/active.db"
            cmp -s "$root/checkpoint-before" "$cold/original-mac.fixture/checkpoint.db"
            mv "$root/removed-workspace" "$TMP_BASE"
            printf '%s\n' 'PASS exact timestamp-divergent databases recovered without controller workspace'
          else
            if update_m3_teardown_original || update_m3_teardown_ready; then exit 1; fi
            [ -z "$UPDATE_M3_TEARDOWN_COMPLETION" ] && [ "$UPDATE_RECOVERY_REQUIRED" = 1 ]
            if [ -n "$changed" ]; then mv "$root/saved" "$changed"; fi
            durable=repair-verified
            case "$scenario" in
              teardown-backup|teardown-runner|teardown-library|teardown-mac)
                [ ! -e "$root/boot-actions" ]
                [ "$scenario" != teardown-library ] || durable=recovery-required ;;
              teardown-nonzero|teardown-interrupt|teardown-barrier)
                [ "$(cat "$root/boot-actions")" = disable ]
                [ "$scenario" = teardown-barrier ] || durable=recovery-required ;;
              teardown-partial|teardown-residual)
                [ "$(cat "$root/boot-actions")" = "$(printf 'disable\nsetupdisable')" ]
                durable=recovery-required ;;
            esac
            [ "$(cached_status)" = "$(printf 'combined_state=%s\nbackup_id=%s\n' "$durable" "$UPDATE_BACKUP_ID")" ]
          fi
          if update_m3_teardown_original; then exit 1; fi
        ;; esac
        ;;
      *)
        altered=
        case "$scenario" in
          archive-damaged) altered=$ARCHIVE ;;
          stage-damaged) altered=$STAGE_DIR/changelog.txt ;;
          backup-damaged) altered=$UPDATE_BACKUP_FINAL ;;
        esac
        if [ -n "$altered" ]; then
          cp -p "$altered" "$root/altered-original"
          printf x >>"$altered"
        fi
        if update_m3_publish_repair "$mode"; then exit 1; fi
        if [ -n "$altered" ]; then
          mv "$root/altered-original" "$altered"
          [ ! -e "$_update_private_dir/repair-input/plan/request" ]
        fi
        if [ "$scenario" = before-first ]; then
          publisher=$_update_private_dir/repair-input
          if env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin "$FIXTURE_SHELL" "$publisher/repair.sh" --mervlan-update-publish "$mode" \
            8<"$publisher/publish/request" >"$root/replay" 2>&1; then exit 1; fi
          grep -q 'File exists' "$root/replay"
        fi
        [ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_RECOVERY_REQUIRED" = publication-possible:1:1 ]
        [ "$(cached_status)" = "$(printf 'combined_state=publication-possible\nbackup_id=%s\n' "$UPDATE_BACKUP_ID")" ]
        case "$scenario" in
          prefix|adaptive-prefix|owner-lost) [ "$(wc -l <"$root/renames")" = 1 ] ;;
          final-fail|bad-result) [ -s "$root/renames" ] ;;
          *) [ ! -e "$root/renames" ] ;;
        esac
        if [ -e "$root/renames" ]; then
          head -n "$(wc -l <"$root/renames")" "$_update_private_dir/repair-input/ordered.cohort" |
            awk '{print $2}' >"$root/expected-prefix"
          if [ "$mode" = full ]; then cmp -s "$root/renames" "$root/expected-prefix"; fi
        fi
        printf 'PASS %s kept publication intent and the original evidence\n' "$scenario"
        ;;
    esac
    if update_m3_publish_repair "$mode"; then exit 1; fi
    case "$scenario" in
      teardown-*) cmp -s "$UPDATE_ORIGINAL_DIR/settings/settings.json" "$root/enabled" ;;
      *) cmp -s "$UPDATE_ORIGINAL_DIR/settings/settings.json" "$MERV_BASE/settings/settings.json" ;;
    esac
    [ "$(find "$MERVLAN_BACKUP_DIR" -name 'mervlan.repair.*' -print)" = "$MERVLAN_BACKUP_DIR/mervlan.repair.retained" ]
    ;;
esac
sha256sum -c "$root/unchanged.sha256" >/dev/null
sha256sum -c "$root/retained.sha256" >/dev/null
[ ! -e "$root/obsolete-ran" ]
merv_update_quiesce_active
printf 'PASS %s preserved the original, owner and Recovery evidence\n' "$scenario"
if [ -n "$rollback" ]; then
  step=true-original
  sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" >"$root/final-retained.sha256"
  sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" >>"$root/unchanged.sha256"
  if [ "$rollback" = live ]; then
    sha256sum "$UPDATE_MAINTENANCE_LOCK/owner" "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" \
      "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" >"$root/live-owner-barriers.sha256"
    runtime_case=$runtime
    rc=0
    boundary=3
    if [ "$runtime" != files ]; then
      . "$root/runtime-fixture.sh"
      boundary=4
      if [ "$runtime" = runtime-faults ]; then
        cp -p "$UPDATE_MAINTENANCE_LOCK/owner" "$root/runtime-owner"
        for fault in bad-executable bad-dependency hold nonzero no-cron interrupted stale-result authority \
          projection-publish-fail projection-unmount-fail projection-mount-fail \
          projection-metadata-readback projection-no-page projection-conflict \
          projection-menu-conflict projection-obstructed projection-temp-partial hold-incomplete-inventory; do
          printf '%s\n' "$fault" >"$root/runtime-fault"
          fault_rc=0
          update_m3_rollback_original runtime || fault_rc=$?
          [ "$fault_rc" = 1 ]
          sha256sum -c "$root/unchanged.sha256" >/dev/null
          grep -qx 'phase=displaced' "$MERVLAN_BACKUP_DIR/.mervlan.recovery"
          case "$fault" in
            hold) rm -f "$FIXTURE_LOCKDIR/dhcp_hold/recovery.pending" ;;
            nonzero) printf '#!/bin/sh\n' >"$root/scripts/service-event" ;;
            projection-temp-partial)
              find "$root/runtime-www" -name '*.mervlan-new.*' -type f -print | grep -q . || exit 1 ;;
            projection-obstructed)
              [ -d "$root/runtime-www/mervlan/vlan_index_style.css" ] || exit 1 ;;
            authority)
              [ ! -e "$UPDATE_MAINTENANCE_LOCK/owner" ]
              cp -p "$root/runtime-owner" "$UPDATE_MAINTENANCE_LOCK/owner" ;;
          esac
          printf 'PASS runtime %s refused with evidence preserved\n' "$fault"
        done
        printf 'pass\n' >"$root/runtime-fault"
      fi
      [ "$runtime_case" = finalize ] || runtime=runtime
    fi
    [ "$runtime" != runtime-projection ] || runtime=runtime
    if [ "$runtime_case" = finalize ]; then
      printf 'nonzero\n' >"$root/runtime-fault"
      rc=0
      update_m3_rollback_original finalize || rc=$?
      [ "$rc" = 1 ] &&
        { grep -q '^state=repair-verified$' "$MERV_UPDATE_JOURNAL" ||
          grep -q '^state=recovery-required$' "$MERV_UPDATE_JOURNAL"; } &&
        [ -f "$MERV_UPDATE_QUIESCE_FILE" ] &&
        [ -f "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] || {
          printf 'runtime refusal did not preserve unresolved evidence\n' >&2; exit 1;
        }
      printf '#!/bin/sh\n' >"$root/scripts/service-event"
      printf 'pass\n' >"$root/runtime-fault"
      rc=0
    fi
    update_m3_rollback_original "$runtime" || rc=$?
    if [ "$runtime_case" = finalize ]; then
      [ "$rc" = 0 ] || { printf 'live finalize returned %s\n' "$rc" >&2; exit 1; }
      [ ! -e "$MERV_UPDATE_JOURNAL" ] && [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] &&
        [ ! -e "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] || exit 1
      ! find "$MERVLAN_BACKUP_DIR" -maxdepth 1 \( -name '.mervlan.new.*' -o -name '.mervlan.old.*' \) -print | grep . || exit 1
      [ -f "$UPDATE_MAINTENANCE_LOCK/owner" ] &&
        [ -f "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" ] &&
        [ -f "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" ] || exit 1
      sha256sum -c "$root/live-owner-barriers.sha256" >/dev/null || exit 1
      (
        unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
        unset MERV_MAINTENANCE_DELEGATION_KIND
        merv_update_mutation_blocked || exit 1
        if merv_maintenance_direct_admit; then exit 1; fi
      ) || exit 1
      runtime_fixture_projection_assert "$root" "$root/expected-original" || exit 1
      printf '%s\n' 'PASS live finalize retired evidence and retained Update owner and barriers'
    else
      [ "$rc" -eq "$boundary" ] || { printf 'unexpected live restore status %s\n' "$rc" >&2; exit 1; }
    fi
    if [ "$runtime_case" = runtime-projection ]; then
      runtime_fixture_projection_assert "$root" "$root/expected-original" || {
        printf 'runtime projection repair did not match the original B0 projection\n' >&2; exit 1;
      }
      printf '%s\n' 'PASS live runtime repaired the exact missing/stale public projection and preserved unrelated state'
    fi
    if [ "$runtime_case" != finalize ]; then
      [ "$UPDATE_RECOVERY_REQUIRED" = 1 ] && update_m3_rollback_authority
      # Ordinary mutation remains fenced by the live Update owner.
      merv_update_mutation_blocked
      if merv_maintenance_direct_admit; then exit 1; fi
      printf '%s\n' 'PASS frozen B0 ordinary runtime admission remains fenced'
    fi
  else
    printf '%s\n' "$TMP_BASE" >"$root/controller-work"
  fi
fi
DRIVER

cp "$live/functions/update_mervlan.sh" "$root/original-updater"
"$shell" -c '
  set -e
  root=$1
  private=/tmp/mervlan-update-controller.$$.$(/bin/date +%s%N)
  (umask 077; mkdir "$private")
  cat "$root/helpers" "$root/driver" >"$private/controller.sh"
  cp "$private/controller.sh" "$root/trusted-controller.sh"
  exec "$2" "$private/controller.sh" "$root" "$3" "$2" "$4" "$5" "$6"
' baseline "$root" "$shell" "$scenario" "$rollback" "$fixture_locks" "$runtime"

cold_restore() {
  if [ "$1" = finalize-interrupt ]; then
    "$shell" -ec '
    root=$1 FIXTURE_LOCKDIR=$3 FIXTURE_SHELL=$4
    runtime_mode=$5
    recovery_scenario=$6
    [ "$runtime_mode" != runtime-projection ] || runtime_mode=runtime
    [ "$runtime_mode" != finalize-interrupt ] || runtime_mode=finalize
    if [ "$5" = finalize-interrupt ]; then
      rm() {
        case "$*" in
          "-f $root/state/update.quiesce")
            /bin/rm "$@" || return $?
            printf "quiesce-removed\n" >>"$root/retire-order.log"
            kill -TERM "$$"
            return 0 ;;
        esac
        /bin/rm "$@"
      }
    fi
    MERVLAN_RECOVERY_BACKUP_ROOT=$1/backups
    MERVLAN_RECOVERY_TMP_ROOT=$1/cold-restore
    MERVLAN_RECOVERY_ACTIVE_ROOT=$1/jffs/addons/mervlan
    MERVLAN_RECOVERY_STATE_ROOT=$1/state
    MERVLAN_RECOVERY_LOCK_OVERRIDE=$3/mervlan_maintenance.lock
    sync() {
      if [ "$recovery_scenario" = interrupted-preparation ] &&
         [ ! -e "$root/promotion-sync-failed" ] &&
         ! find "$root/state" -maxdepth 1 -name 'update.prepare.*' -type f -print | grep . &&
         grep -qx format=2 "$root/state/update.journal"; then
        : >"$root/promotion-sync-failed"
        return 1
      fi
      /bin/sync
    }
    cmp -s "$0" "$root/fixture-recover.sh"
    . "$root/runtime-fixture.sh"
    set -- restore-combined yes
    . "$0"
    ' "$root/backups/recover.sh" "$root" "$repo" "$fixture_locks" "$shell" "$1" "$scenario" &
    recovery_pid=$!
    printf '%s\n' "$recovery_pid" >"$root/recovery.pid"
    recovery_rc=0
    wait "$recovery_pid" || recovery_rc=$?
    return "$recovery_rc"
  fi
  "$shell" -ec '
    root=$1 FIXTURE_LOCKDIR=$3 FIXTURE_SHELL=$4
    runtime_mode=$5
    recovery_scenario=$6
    [ "$runtime_mode" != runtime-projection ] || runtime_mode=runtime
    MERVLAN_RECOVERY_BACKUP_ROOT=$1/backups
    MERVLAN_RECOVERY_TMP_ROOT=$1/cold-restore
    MERVLAN_RECOVERY_ACTIVE_ROOT=$1/jffs/addons/mervlan
    MERVLAN_RECOVERY_STATE_ROOT=$1/state
    MERVLAN_RECOVERY_LOCK_OVERRIDE=$3/mervlan_maintenance.lock
    sync() {
      if [ "$recovery_scenario" = interrupted-preparation ] &&
         [ ! -e "$root/promotion-sync-failed" ] &&
         ! find "$root/state" -maxdepth 1 -name 'update.prepare.*' -type f -print | grep . &&
         grep -qx format=2 "$root/state/update.journal"; then
        : >"$root/promotion-sync-failed"
        return 1
      fi
      /bin/sync
    }
    if [ "$runtime_mode" = finalize ]; then
      cmp -s "$0" "$root/fixture-recover.sh"
      . "$root/runtime-fixture.sh"
      set -- restore-combined yes
      . "$0"
      exit $?
    fi
    MERVLAN_RECOVERY_SOURCE_ONLY=1
    cmp -s "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh" "$2/functions/mervlan_recover.sh"
    . "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh"
    if [ "$5" != files ]; then . "$root/runtime-fixture.sh"; fi
    recovery_combined_restore independent "$1/runtime/mac_shield.db" "$runtime_mode"
  ' "$root/backups/recover.sh" "$root" "$repo" "$fixture_locks" "$shell" "$1" "$scenario"
}

assert_reconciled_admission_blocked() {
  "$shell" -ec '
    root=$1 fixture_locks=$2 base=$1/expected-original
    MERV_BASE=$base MERV_STATE_ROOT=$root/state LOCKDIR=$fixture_locks
    MERV_UPDATE_JOURNAL=$root/state/update.journal MERV_UPDATE_QUIESCE_FILE=$root/state/update.quiesce
    MERVLAN_BACKUP_DIR=$root/backups MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$fixture_locks/mervlan_maintenance.lock
    MERV_MAINTENANCE_RECOVERY_ROOT=$root/backups MERV_MAINTENANCE_RECOVERY_MARKER=$root/backups/.mervlan.recovery
    export MERV_BASE MERV_STATE_ROOT LOCKDIR MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
    export MERVLAN_BACKUP_DIR MERVLAN_MAINTENANCE_LOCK_OVERRIDE
    export MERV_MAINTENANCE_RECOVERY_ROOT MERV_MAINTENANCE_RECOVERY_MARKER
    . "$base/settings/lib_update_state.sh"
    . "$base/settings/lib_maintenance_recovery.sh"
    merv_update_journal_state &&
      [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_STATE" = reconciled:completed ] &&
      merv_update_mutation_blocked
    if merv_maintenance_direct_admit; then exit 1; fi
  ' admission "$root" "$fixture_locks"
}

assert_terminal_retired() {
  [ ! -e "$root/state/update.journal" ] && [ ! -L "$root/state/update.journal" ] &&
    [ ! -e "$root/state/update.quiesce" ] && [ ! -L "$root/state/update.quiesce" ] &&
    [ ! -e "$root/backups/.mervlan.recovery" ] && [ ! -L "$root/backups/.mervlan.recovery" ] || return 1
  ! find "$root/backups" -maxdepth 1 \( -name '.mervlan.new.*' -o -name '.mervlan.old.*' \) -print | grep .
}

assert_interrupted_lock_unchanged() {
  if [ -f "$root/interrupted-lock-owner" ]; then
    cmp -s "$root/interrupted-lock-owner" "$fixture_locks/mervlan_maintenance.lock/owner"
  else
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ]
  fi
}

if [ "$rollback" = independent ]; then
  runtime_case=$runtime
  controller_work=$(cat "$root/controller-work")
  case "$controller_work" in "$root"/tmp/updates.*) rm -rf "$controller_work" ;; *) exit 1 ;; esac
  if [ "$scenario" = interrupted-preparation ]; then
    candidate=$(cat "$root/interrupted-candidate")
    case "$candidate" in "$root"/state/update.prepare.*) ;; *) exit 1 ;; esac
    [ ! -e "$controller_work" ] && [ ! -e "$controller_work/mervlan.tar.gz" ] && [ -f "$candidate" ] || exit 1
    [ "$(sed -n '1p' "$root/state/update.journal")" = format=1 ] &&
      [ "$(sha256sum "$root/state/update.journal" | cut -d ' ' -f1)" = "$(cat "$root/interrupted-journal.sha256")" ] &&
      [ "$(sha256sum "$root/state/update.quiesce" | cut -d ' ' -f1)" = "$(cat "$root/interrupted-quiesce.sha256")" ] || exit 1
    . "$repo/settings/lib_identity.sh"
    IFS='|' read -r interrupted_run interrupted_tmp interrupted_archive interrupted_backup interrupted_backup_hash \
      interrupted_meta_hash interrupted_pid interrupted_start interrupted_nonce <"$root/interrupted-binding"
    if merv_identity_matches "$interrupted_pid" "$interrupted_start"; then
      printf '%s\n' 'original controller generation still live after interruption' >&2
      exit 1
    fi
    if [ -f "$fixture_locks/mervlan_maintenance.lock/owner" ]; then
      cp -p "$fixture_locks/mervlan_maintenance.lock/owner" "$root/interrupted-lock-owner"
    fi
    interrupted_backup_path=$(sed -n 's/^detail=//p' "$root/state/update.journal")
    MERVLAN_RECOVERY_BACKUP_ROOT="$root/backups" MERVLAN_RECOVERY_ACTIVE_ROOT="$live" \
      MERVLAN_RECOVERY_TMP_ROOT="$root/recovery-check" MERVLAN_RECOVERY_STATE_ROOT="$root/state" \
      "$root/backups/recover.sh" check "${interrupted_backup_path##*/}" >/dev/null || exit 1
    cp -p "$root/state/update.journal" "$root/interrupted-journal.original"
    candidate_hash=$(sha256sum "$candidate" | cut -d ' ' -f1)
    backup_hash=$(sha256sum "$root/backups/$interrupted_backup" "$root/backups/$interrupted_backup.meta")
    sed 's/^updated_epoch=.*/updated_epoch=1234567890/' "$root/interrupted-journal.original" >"$root/interrupted-journal.changed"
    mv "$root/interrupted-journal.changed" "$root/state/update.journal"
    rc=0
    cold_restore finalize || rc=$?
    [ "$rc" = 1 ] && [ -f "$candidate" ] &&
      [ "$(sha256sum "$candidate" | cut -d ' ' -f1)" = "$candidate_hash" ] &&
      [ "$(sha256sum "$root/backups/$interrupted_backup" "$root/backups/$interrupted_backup.meta")" = "$backup_hash" ] &&
      [ ! -e "$root/backups/.mervlan.recovery" ] && assert_interrupted_lock_unchanged || exit 1
    diff -r "$root/expected-original" "$live"
    cp -p "$root/interrupted-journal.original" "$root/state/update.journal"
    mv "$root/state/update.journal" "$root/interrupted-journal.retired"
    rc=0
    cold_restore finalize || rc=$?
    [ "$rc" = 1 ] && [ -f "$candidate" ] &&
      [ "$(sha256sum "$candidate" | cut -d ' ' -f1)" = "$candidate_hash" ] &&
      [ "$(sha256sum "$root/backups/$interrupted_backup" "$root/backups/$interrupted_backup.meta")" = "$backup_hash" ] &&
      [ ! -e "$root/backups/.mervlan.recovery" ] && assert_interrupted_lock_unchanged || exit 1
    tar -tzf "$root/backups/$interrupted_backup" | grep -q '/.backup_state/mac/active.db$' || exit 1
    mv "$root/interrupted-journal.retired" "$root/state/update.journal"
    diff -r "$root/expected-original" "$live"
    printf '%s\n' 'PASS candidate was inert after canonical journal change or retirement; MAC-bearing original archive remained untouched'
    diff -r "$root/expected-original" "$live"
  fi
  if [ "$scenario" = teardown-ok ]; then rm -rf "$live"; fi
  if [ "$runtime" = runtime-retry ]; then
    printf 'no-cron\n' >"$root/runtime-fault"
    rc=0
    cold_restore runtime || rc=$?
    [ "$rc" -eq 1 ] && grep -qx 'phase=displaced' "$root/backups/.mervlan.recovery" || exit 1
    sha256sum -c "$root/unchanged.sha256" >/dev/null
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ]
    printf 'PASS cold partial runtime retained original evidence\n'
    printf 'pass\n' >"$root/runtime-fault"
    runtime=runtime
  fi
  if [ "$runtime" = runtime-projection-retry ]; then
    printf 'projection-interrupt\n' >"$root/runtime-fault"
    rc=0
    cold_restore runtime || rc=$?
    [ "$rc" = 1 ] || { printf 'projection interruption returned %s\n' "$rc" >&2; exit 1; }
    grep -qx 'phase=displaced' "$root/backups/.mervlan.recovery" || {
      printf 'displaced recovery marker missing after interruption\n' >&2; exit 1;
    }
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ] || {
      printf 'maintenance lock survived interrupted Recovery\n' >&2; exit 1;
    }
    [ -f "$root/runtime-menu-generated.js" ] || {
      printf 'interruption left no generated menu reservation\n' >&2; exit 1;
    }
    [ "$(grep -c 'tabName: "MerVLAN"' "$root/runtime-menu-generated.js")" = 1 ] || {
      printf 'interrupted generated menu has wrong MerVLAN entry count\n' >&2; exit 1;
    }
    grep -Fq 'url: "user2.asp", tabName: "MerVLAN"' "$root/runtime-menu-generated.js" || {
      printf 'interrupted allocation did not retain user2.asp\n' >&2; exit 1;
    }
    cmp -s "$root/expected-original/mervlan.asp" "$root/runtime-www/user2.asp" || {
      printf 'interrupted allocation did not publish the exact original ASP\n' >&2; exit 1;
    }
    ! grep -q '^mervlan_page ' "$root/runtime-custom-settings" || {
      printf 'interruption published page metadata before mount confirmation\n' >&2; exit 1;
    }
    [ "$(find "$root/runtime-www" -maxdepth 1 -name 'user*.asp' -type f | wc -l | tr -d '[:space:]')" = 3 ] || {
      printf 'interrupted provisioning changed the expected three-page inventory\n' >&2; exit 1;
    }
    grep -Fqx 'RESERVED ADDON ASP' "$root/runtime-www/user1.asp" || {
      printf 'interrupted provisioning overwrote the occupied user1.asp\n' >&2; exit 1;
    }
    grep -Fqx 'OTHER ADDON ASP' "$root/runtime-www/user9.asp" || {
      printf 'interrupted provisioning changed the unrelated user9.asp\n' >&2; exit 1;
    }
    [ ! -e "$root/runtime-www/user3.asp" ] || {
      printf 'interrupted provisioning allocated an unnecessary orphan page\n' >&2; exit 1;
    }
    sha256sum -c "$root/unchanged.sha256" >/dev/null || {
      printf 'original journal or quiesce changed during interrupted projection\n' >&2; exit 1;
    }
    printf 'pass\n' >"$root/runtime-fault"
    printf '%s\n' 'PASS interrupted page registration retained its reservation and did not overwrite the occupied page'
    runtime=runtime
  fi
  if [ "$scenario" = interrupted-preparation ]; then
    printf 'pass\n' >"$root/runtime-fault"
    rc=0
    cold_restore finalize || rc=$?
    [ "$rc" = 1 ] && [ -f "$root/promotion-sync-failed" ] || {
      printf 'candidate promotion post-rename sync returned %s\n' "$rc" >&2; exit 1;
    }
    [ ! -e "$candidate" ] && [ ! -L "$candidate" ] &&
      grep -qx format=2 "$root/state/update.journal" &&
      grep -qx state=prepared "$root/state/update.journal" &&
      [ ! -e "$root/backups/.mervlan.recovery" ] &&
      [ ! -e "$fixture_locks/mervlan_maintenance.lock" ] || exit 1
    "$shell" -ec '
      repo=$1 root=$2
      MERV_STATE_ROOT=$root/state MERV_UPDATE_JOURNAL=$root/state/update.journal
      . "$repo/settings/lib_update_state.sh"
      merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE" = 2:prepared ] &&
        [ "$MERV_UPDATE_COMBINED_BINDING" = "$(cat "$root/interrupted-binding")" ]
    ' promotion-binding "$repo" "$root" || exit 1
    [ "$(sha256sum "$root/state/update.quiesce" | cut -d ' ' -f1)" = "$(cat "$root/interrupted-quiesce.sha256")" ] || exit 1
    sha256sum -c "$root/final-retained.sha256" >/dev/null
    printf '%s\n' 'PASS interrupted candidate promotion retained bound canonical evidence after post-rename sync failure'
    printf 'bad-executable\n' >"$root/runtime-fault"
    rc=0
    cold_restore finalize || rc=$?
    [ "$rc" = 1 ] || { printf 'interrupted preparation runtime refusal returned %s\n' "$rc" >&2; exit 1; }
    grep -qx 'format=2' "$root/state/update.journal" &&
      grep -qx 'state=prepared' "$root/state/update.journal" &&
      [ "$(sed -n 's/^combined_run=//p' "$root/state/update.journal")" = "$interrupted_run" ] &&
      grep -qx 'kind=recovery' "$root/backups/.mervlan.recovery" &&
      grep -qx 'phase=prepared' "$root/backups/.mervlan.recovery" || exit 1
    marker_old=$(sed -n 's/^old=//p' "$root/backups/.mervlan.recovery")
    marker_stage=$(sed -n 's/^stage=//p' "$root/backups/.mervlan.recovery")
    case "$marker_old:$marker_stage" in .mervlan.old.*:.mervlan.new.*) ;; *) exit 1 ;; esac
    [ ! -e "$root/backups/$marker_old" ] && [ ! -L "$root/backups/$marker_old" ] &&
      [ ! -e "$root/backups/$marker_stage" ] && [ ! -L "$root/backups/$marker_stage" ] &&
      [ ! -e "$candidate" ] && [ ! -L "$candidate" ] || exit 1
    [ "$(sed -n 's/^owner_pid=//p' "$root/state/update.journal")" = "$interrupted_pid" ] &&
      [ "$(sed -n 's/^owner_start=//p' "$root/state/update.journal")" = "$interrupted_start" ] &&
      [ "$(sed -n 's/^owner_nonce=//p' "$root/state/update.journal")" = "$interrupted_nonce" ] || exit 1
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ] || exit 1
    [ "$(sha256sum "$root/state/update.quiesce" | cut -d ' ' -f1)" = "$(cat "$root/interrupted-quiesce.sha256")" ] || exit 1
    cmp -s "$root/expected-active" "$root/runtime/mac_shield.db" || exit 1
    diff -r "$root/expected-original" "$live"
    if [ -f "$root/expected-trust" ]; then
      cmp -s "$root/expected-trust" "$root/state/ssh_trust/known_hosts.v1" || exit 1
    else
      [ ! -e "$root/state/ssh_trust/known_hosts.v1" ] && [ ! -L "$root/state/ssh_trust/known_hosts.v1" ] || exit 1
    fi
    for slot in "$root"/backups/.mervlan.old.* "$root"/backups/.mervlan.new.*; do
      [ ! -e "$slot" ] && [ ! -L "$slot" ] || exit 1
    done
    "$shell" -ec '
      repo=$1 root=$2
      MERV_STATE_ROOT=$root/state MERV_UPDATE_JOURNAL=$root/state/update.journal
      . "$repo/settings/lib_update_state.sh"
      merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE" = 2:prepared ] &&
        [ "$MERV_UPDATE_COMBINED_BINDING" = "$(cat "$root/interrupted-binding")" ]
    ' binding "$repo" "$root" || exit 1
    sha256sum -c "$root/final-retained.sha256" >/dev/null
    printf 'PASS interrupted preparation promoted without displacement and retained retry evidence\n'
    printf 'pass\n' >"$root/runtime-fault"
  fi
  if [ "$runtime" = finalize-interrupt ]; then
    rc=0
    cold_restore finalize-interrupt || rc=$?
    case "$rc" in 1|143) ;; *) printf 'retirement interruption returned %s\n' "$rc" >&2; exit 1 ;; esac
    retire_order=$(cat "$root/retire-order.log" 2>/dev/null || printf absent)
    [ "$retire_order" = quiesce-removed ] || {
      printf 'retirement interruption returned %s order=%s recovery_pid=%s\n' \
        "$rc" "$retire_order" "$(cat "$root/recovery.pid" 2>/dev/null || printf absent)" >&2
      exit 1;
    }
    grep -q '^state=reconciled$' "$root/state/update.journal" &&
      grep -q '^activation_started=0$' "$root/state/update.journal" || exit 1
    [ ! -e "$root/state/update.quiesce" ] && [ ! -e "$root/backups/.mervlan.recovery" ] || exit 1
    ! find "$root/backups" -maxdepth 1 \( -name '.mervlan.new.*' -o -name '.mervlan.old.*' \) -print | grep . || exit 1
    assert_reconciled_admission_blocked
    MERVLAN_RECOVERY_BACKUP_ROOT="$root/backups" MERVLAN_RECOVERY_STATE_ROOT="$root/state" \
      "$root/backups/recover.sh" update-status | grep -qx 'combined_state=reconciled' || exit 1
    rm -f "$root/runtime/mac_shield.db"
    . "$root/runtime-fixture.sh"
    runtime_fixture_projection_reset "$root" "$root/expected-original" unreserved '' user1.asp
    runtime=finalize
    printf '%s\n' 'PASS interruption after quiesce removal left a fenced reconciled journal'
  fi
  rc=0
  if [ "$runtime" = finalize ]; then
    cold_restore finalize || rc=$?
    [ "$rc" = 0 ] || { printf 'independent finalize returned %s\n' "$rc" >&2; exit 1; }
    assert_terminal_retired || exit 1
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ] || exit 1
    "$shell" -ec '
      root=$1 fixture_locks=$2 base=$1/expected-original
      MERV_BASE=$base MERV_STATE_ROOT=$root/state LOCKDIR=$fixture_locks
      MERV_UPDATE_JOURNAL=$root/state/update.journal MERV_UPDATE_QUIESCE_FILE=$root/state/update.quiesce
      MERVLAN_BACKUP_DIR=$root/backups MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$fixture_locks/mervlan_maintenance.lock
      MERV_MAINTENANCE_RECOVERY_ROOT=$root/backups MERV_MAINTENANCE_RECOVERY_MARKER=$root/backups/.mervlan.recovery
      export MERV_BASE MERV_STATE_ROOT LOCKDIR MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
      export MERVLAN_BACKUP_DIR MERVLAN_MAINTENANCE_LOCK_OVERRIDE
      export MERV_MAINTENANCE_RECOVERY_ROOT MERV_MAINTENANCE_RECOVERY_MARKER
      . "$base/settings/lib_update_state.sh"
      . "$base/settings/lib_maintenance_recovery.sh"
      merv_update_journal_state || [ "$MERV_UPDATE_JOURNAL_STATE" = absent ]
      merv_update_mutation_blocked && exit 1
      merv_maintenance_direct_admit && merv_maintenance_direct_release
    ' admission "$root" "$fixture_locks"
    runtime_case=finalize
    sha256sum -c "$root/final-retained.sha256" >/dev/null
    printf '%s\n' 'PASS independent finalize retired evidence and restored ordinary admission'
  else
    cold_restore "$runtime" || rc=$?
    case "$runtime:$rc" in files:3|runtime:4|runtime-projection:4) ;; *) printf 'unexpected cold restore status %s\n' "$rc" >&2; exit 1 ;; esac
    [ ! -e "$fixture_locks/mervlan_maintenance.lock" ]
  fi
  case "$runtime" in runtime-projection|runtime-projection-retry)
    runtime_fixture_projection_assert "$root" "$root/expected-original" || {
      printf 'cold Recovery projection repair did not match the original B0 projection\n' >&2; exit 1;
    }
    printf '%s\n' 'PASS cold Recovery repaired the exact public projection with controller workspace and installed addon unavailable'
    ;;
  esac
fi
if [ -n "$rollback" ]; then
  diff -r "$root/expected-original" "$live"
  if [ -f "$root/expected-active" ]; then
    cmp -s "$root/expected-active" "$root/runtime/mac_shield.db"
  else
    [ ! -e "$root/runtime/mac_shield.db" ]
  fi
  if [ "$runtime" = finalize ]; then
    assert_terminal_retired || exit 1
    sha256sum -c "$root/final-retained.sha256" >/dev/null
    runtime_fixture_projection_assert "$root" "$root/expected-original" || exit 1
    printf 'PASS %s %s finalized and restored exact files, MAC state and projection\n' "$rollback" "$scenario"
  else
    sha256sum -c "$root/unchanged.sha256" >/dev/null
    grep -qx 'phase=displaced' "$root/backups/.mervlan.recovery"
    printf 'PASS %s %s restored exact files and both MAC states; evidence retained\n' "$rollback" "$scenario"
  fi
fi

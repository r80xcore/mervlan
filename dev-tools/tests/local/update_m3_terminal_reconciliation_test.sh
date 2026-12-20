#!/bin/sh
# GROUP=UPDATE RECOVERY CORE
# COLLISION=0
# PRIORITY=1
# Host-only contracts for retained format-2 Recovery.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
mkdir -p /tmp/mervlan_tmp
root=$(mktemp -d /tmp/mervlan_tmp/selftest.mervlan-terminal.XXXXXX)
trap 'rm -rf "$root" "${R3D_RETIRE_ROOT:-}"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$root/bin"
cat >"$root/bin/sync" <<'SYNC'
#!/bin/sh
n=0; [ ! -r "$SYNC_COUNT" ] || n=$(cat "$SYNC_COUNT")
n=$((n+1)); printf '%s\n' "$n" >"$SYNC_COUNT"
case "$FAULT:$n" in pre-sync:1|post-sync:2|unlink-sync:4) exit 1 ;; esac
exit 0
SYNC
cat >"$root/bin/sed" <<'SED'
#!/bin/sh
case "$FAULT:$1" in write:s/^state=.*/state=reconciled/) exit 1 ;; esac
exec /bin/sed "$@"
SED
cat >"$root/bin/mv" <<'MV'
#!/bin/sh
case "$FAULT:$*" in rename:*"$JOURNAL") exit 1 ;; esac
exec /bin/mv "$@"
MV
cat >"$root/bin/sha256sum" <<'SHA'
#!/bin/sh
if [ "$FAULT" = readback ] && [ "$#" = 1 ] && [ "$1" = "$JOURNAL" ] &&
   grep -q '^state=reconciled$' "$JOURNAL"; then exit 1; fi
exec /usr/bin/sha256sum "$@"
SHA
cat >"$root/bin/rm" <<'RM'
#!/bin/sh
case "$FAULT:${1:-}:${2:-}:$#" in
  "stage-fail:-rf:$STAGE:2"|"forward-stage-fail:-rf:$FORWARD_STAGE:2"|\
  "forward-old-fail:-rf:$FORWARD_OLD:2"|"marker-fail:-f:$MARKER:2"|\
  "quiesce-fail:-f:$QUIESCE:2"|"journal-fail:-f:$JOURNAL:2") exit 1 ;;
esac
/bin/rm "$@" || exit $?
case "$FAULT:${1:-}:${2:-}:$#" in
  "stage-interrupt:-rf:$STAGE:2"|"marker-interrupt:-f:$MARKER:2"|\
  "quiesce-interrupt:-f:$QUIESCE:2"|"journal-interrupt:-f:$JOURNAL:2"|\
  "forward-stage-interrupt:-rf:$FORWARD_STAGE:2"|"forward-old-interrupt:-rf:$FORWARD_OLD:2")
    exit 143 ;;
esac
RM
chmod 700 "$root/bin/"*
PATH="$root/bin:$PATH"; FAULT=none SYNC_COUNT=$root/sync-count RETIRE_PID=$root/retire.pid
hash -r
export PATH FAULT SYNC_COUNT RETIRE_PID

# Shell functions intercept the exact command names even in BusyBox ash's
# applet-first standalone mode, where PATH shims alone are bypassed.
sync() {
  n=0; [ ! -r "$SYNC_COUNT" ] || n=$(cat "$SYNC_COUNT")
  n=$((n+1)); printf '%s\n' "$n" >"$SYNC_COUNT"
  if [ "$FAULT" = before-fence ] && [ "$FENCE_RETIRE_STARTED" = 1 ]; then return 1; fi
  case "$FAULT:$n" in pre-sync:1|post-sync:2|unlink-sync:4) return 1 ;; esac
  return 0
}
date() {
  [ "$FAULT:$*" != create:+%s ] || return 1
  /bin/date "$@"
}
sed() { case "$FAULT:$1" in write:s/^state=.*/state=reconciled/) return 1 ;; esac; /bin/sed "$@"; }
mv() { case "$FAULT:$*" in rename:*"$JOURNAL") return 1 ;; esac; /bin/mv "$@"; }
sha256sum() {
  if [ "$FAULT" = readback ] && [ "$#" = 1 ] && [ "$1" = "$JOURNAL" ] &&
    grep -q '^state=reconciled$' "$JOURNAL"; then return 1; fi
  /usr/bin/sha256sum "$@"
}
rmdir() {
  if [ "${FAULT:-none}:$1" = "fence-rmdir-interrupt:$runtime_fence" ]; then
    /bin/rmdir "$1" || return $?
    return 143
  fi
  /bin/rmdir "$@"
}
rm() {
  case "$*" in
    "-rf $STAGE") printf 'stage\n' >>"$ORDER_FILE" ;;
    "-rf $OLD") printf 'old\n' >>"$ORDER_FILE" ;;
    "-rf $FORWARD_STAGE") printf 'forward-stage\n' >>"$ORDER_FILE" ;;
    "-rf $FORWARD_OLD") printf 'forward-old\n' >>"$ORDER_FILE" ;;
    "-f $MARKER") printf 'marker\n' >>"$ORDER_FILE" ;;
    "-f $runtime_fence/boot") printf 'fence-boot\n' >>"$ORDER_FILE" ;;
    "-f $QUIESCE") printf 'quiesce\n' >>"$ORDER_FILE" ;;
    "-f $JOURNAL") printf 'journal\n' >>"$ORDER_FILE" ;;
  esac
  case "$FAULT:${1:-}:${2:-}:$#" in
    "stage-fail:-rf:$STAGE:2"|"marker-fail:-f:$MARKER:2"|\
    "quiesce-fail:-f:$QUIESCE:2"|"journal-fail:-f:$JOURNAL:2"|\
    "forward-stage-fail:-rf:$FORWARD_STAGE:2"|"forward-old-fail:-rf:$FORWARD_OLD:2") return 1 ;;
  esac
  /bin/rm "$@" || return $?
  case "$*" in "-f $MARKER") FENCE_RETIRE_STARTED=1 ;; esac
  case "$FAULT:${1:-}:${2:-}:$#" in
    "stage-interrupt:-rf:$STAGE:2"|"marker-interrupt:-f:$MARKER:2"|\
    "quiesce-interrupt:-f:$QUIESCE:2"|"journal-interrupt:-f:$JOURNAL:2"|\
    "forward-stage-interrupt:-rf:$FORWARD_STAGE:2"|"forward-old-interrupt:-rf:$FORWARD_OLD:2"|\
    "fence-boot-interrupt:-f:$runtime_fence/boot:2") return 143 ;;
  esac
  return 0
}

terminal_rm_path_matching_regression() {
  local match_root="$root/path-matcher-regression" rc
  mkdir -p "$match_root" || return 1
  STAGE="$match_root/.mervlan.new.22"
  FORWARD_STAGE="$match_root/.mervlan.new.2"
  ORDER_FILE="$match_root/order.log"
  export STAGE FORWARD_STAGE ORDER_FILE
  FAULT=forward-stage-fail; export FAULT
  : >"$STAGE" && : >"$FORWARD_STAGE" || return 1

  "$root/bin/rm" -rf "$STAGE" || return 1
  [ ! -e "$STAGE" ] && [ -f "$FORWARD_STAGE" ] || return 1
  : >"$STAGE" || return 1
  rm -rf "$STAGE" || return 1
  [ ! -e "$STAGE" ] && [ -f "$FORWARD_STAGE" ] || return 1

  rc=0; "$root/bin/rm" -rf "$FORWARD_STAGE" || rc=$?
  [ "$rc" = 1 ] && [ -f "$FORWARD_STAGE" ] || return 1
  rc=0; rm -rf "$FORWARD_STAGE" || rc=$?
  [ "$rc" = 1 ] && [ -f "$FORWARD_STAGE" ] || return 1
  printf '%s\n' 'PASS PID-independent rm matcher keeps .new.2 distinct from .new.22'
}

MERV_BASE=$root/fixture/jffs/addons/mervlan MERV_STATE_ROOT=$root/state
MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
MERVLAN_RECOVERY_BACKUP_ROOT=$root/backups MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
MERVLAN_RECOVERY_TMP_ROOT=$root/tmp MERVLAN_RECOVERY_ACTIVE_ROOT=$root/active MERVLAN_RECOVERY_SOURCE_ONLY=1
MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_RECOVERY_BACKUP_ROOT
MERV_MAINTENANCE_RECOVERY_MARKER=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery
JOURNAL=$MERV_UPDATE_JOURNAL QUIESCE=$MERV_UPDATE_QUIESCE_FILE MARKER=$MERV_MAINTENANCE_RECOVERY_MARKER
STAGE= OLD= FORWARD_STAGE= FORWARD_OLD= runtime_fence=
ORDER_FILE=$root/order.log
export MERV_BASE MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
export MERVLAN_RECOVERY_BACKUP_ROOT MERVLAN_RECOVERY_STATE_ROOT MERVLAN_RECOVERY_TMP_ROOT MERVLAN_RECOVERY_ACTIVE_ROOT MERVLAN_RECOVERY_SOURCE_ONLY
export MERV_MAINTENANCE_RECOVERY_ROOT MERV_MAINTENANCE_RECOVERY_MARKER JOURNAL QUIESCE MARKER ORDER_FILE
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
. "$repo/settings/lib_maintenance_recovery.sh"
sed 's|</proc/sys/kernel/random/boot_id|<"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"|g' \
  "$repo/functions/mervlan_recover.sh" >"$root/mervlan_recover.private.sh"
[ "$(grep -Fc 'test-boot-id' "$root/mervlan_recover.private.sh")" = 2 ] || exit 1
. "$root/mervlan_recover.private.sh"

setup_case() {
  rm -rf "$root/case"; : >"$SYNC_COUNT"; : >"$ORDER_FILE"
  mkdir -p "$root/case/state" "$root/case/jffs/addons/mervlan" "$root/case/jffs/addons/mervlan_backups" "$root/case/tmp" "$root/case/active" "$root/case/locks"
  MERV_BASE=$root/case/jffs/addons/mervlan
  MERV_STATE_ROOT=$root/case/state
  MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal; MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
  MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$root/case/locks/mervlan_maintenance.lock
  MERVLAN_RECOVERY_BACKUP_ROOT=$root/case/jffs/addons/mervlan_backups; MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
  MERVLAN_RECOVERY_TMP_ROOT=$root/case/tmp; MERVLAN_RECOVERY_ACTIVE_ROOT=$MERV_BASE
  runtime_fence=$MERVLAN_RECOVERY_STATE_ROOT/target-runtime.started
  runtime_fence_state=absent runtime_fence_boot= runtime_boot_id= FENCE_RETIRE_STARTED=0
  printf '%s\n' 11111111-1111-4111-8111-111111111111 >"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"
  active_mac=$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db
  MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_RECOVERY_BACKUP_ROOT
  MERV_MAINTENANCE_RECOVERY_MARKER=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery
  JOURNAL=$MERV_UPDATE_JOURNAL; QUIESCE=$MERV_UPDATE_QUIESCE_FILE; MARKER=$MERV_MAINTENANCE_RECOVERY_MARKER
  export MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE MERVLAN_MAINTENANCE_LOCK_OVERRIDE MERVLAN_RECOVERY_BACKUP_ROOT
  export MERVLAN_RECOVERY_STATE_ROOT MERVLAN_RECOVERY_TMP_ROOT MERVLAN_RECOVERY_ACTIVE_ROOT
  export MERV_MAINTENANCE_RECOVERY_ROOT MERV_MAINTENANCE_RECOVERY_MARKER JOURNAL QUIESCE MARKER ORDER_FILE
  FORWARD_STAGE= FORWARD_OLD=
  original_archive=$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.backup.fixture.tar.gz
  backup_id=${original_archive##*/}; : >"$original_archive"
  printf 'fixture metadata\n' >"$original_archive.meta"
  archive_hash=$(sha256sum "$original_archive" | awk '{print $1}')
  backup_hash=$archive_hash; meta_hash=$(sha256sum "$original_archive.meta" | awk '{print $1}')
  mkdir "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.22" "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.11" \
    "$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained"
  printf keep >"$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained/payload"
  run=fixture-1; tmp_base=/tmp/updates.$$
  owner_start=123456; owner_nonce=fixture.nonce.1; activation=${1:-0}; forward_stage=; forward_old=
  state=repair-verified
  if [ "$activation" = 1 ]; then
    state=activation-started
    forward_stage=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$$
    forward_old=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$$
    FORWARD_STAGE=$forward_stage FORWARD_OLD=$forward_old
    mkdir "$forward_stage" "$forward_old"
    printf forward-stage >"$forward_stage/payload"
    printf forward-old >"$forward_old/payload"
  fi
  original_binding="$run|$tmp_base|$archive_hash|$backup_id|$backup_hash|$meta_hash|$$|$owner_start|$owner_nonce"
  printf 'format=2\ncombined_run=%s\nstate=%s\ntmp_base=%s\narchive_sha256=%s\nbackup_id=%s\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=%s\n' \
    "$run" "$state" "$tmp_base" "$archive_hash" "$backup_id" "$backup_hash" "$meta_hash" "$$" "$owner_start" "$owner_nonce" "$activation" >"$JOURNAL"
  printf 'format=1\nrun_id=%s\ncreated_epoch=1\n' "$run" >"$QUIESCE"
  STAGE=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.22
  OLD=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.11
  RECOVERY_JFFS_STAGE=$STAGE; RECOVERY_JFFS_OLD=$OLD
  export STAGE OLD FORWARD_STAGE FORWARD_OLD RECOVERY_JFFS_STAGE RECOVERY_JFFS_OLD
  merv_maintenance_recovery_write recovery displaced "$OLD" "$STAGE"
  merv_update_combined_read "$JOURNAL"; original_binding=$MERV_UPDATE_COMBINED_BINDING
  journal_digest=$(recovery_update_digest "$JOURNAL"); quiesce_digest=$(recovery_mac_identity "$QUIESCE")
  context=independent runtime=finalize terminal=0 runtime_verified=1 resuming=0
}
# Exercise real Recovery authority before the terminal fault matrix replaces
# the exclusion check. The journal names an expired controller generation.
original_mac_and_exclusion() (
  setup_case 1
  FAULT=none
  RECOVERY_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
  original_pid=$$ original_start=$owner_start
  [ "$(recovery_proc_start "$original_pid")" != "$original_start" ] || exit 1
  recovery_acquire_lock

  # Simulate the same transaction across a boot boundary. An outstanding
  # recorded fence is refused on the originating boot.
  mkdir "$runtime_fence"
  IFS= read -r boot <"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"
  printf '%s|%s\n' "$boot" "$original_binding" >"$runtime_fence/boot"
  if recovery_combined_fence_admit >"$root/boot-refusal" 2>&1; then exit 1; fi
  grep -Fq 'Reboot manually' "$root/boot-refusal"
  printf '%s\n' 22222222-2222-4222-8222-222222222222 >"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"
  recovery_combined_fence_admit
  printf '%s\n' 'PASS Recovery refuses an activated transaction on the originating boot and admits its recorded fence after reboot'

  RECOVERY_WORK=$MERVLAN_RECOVERY_TMP_ROOT/work
  mkdir -p "$RECOVERY_WORK/original-mac" "${active_mac%/*}"
  payload=$RECOVERY_WORK/original-mac/active.db
  printf '%s\n' original-active >"$payload"
  printf '%s\n' target-active >"$active_mac"
  expected=$(recovery_mac_identity "$payload")
  recovery_combined_runtime_authority

  # Simulate the surviving firmware worker's exact Heal lock owner.
  sleep 60 &
  worker=$!
  trap 'kill "$worker" 2>/dev/null || :; wait "$worker" 2>/dev/null || :' EXIT
  worker_start=$(merv_identity_proc_start "$worker")
  heal=${RECOVERY_LOCK%/*}/vlan_event.lock
  mkdir "$heal"
  epoch=$(command date +%s)
  merv_owner_v2_write_atomic "$heal" "$worker" "$worker_start" fixture.worker "$epoch" "$epoch"
  [ "$(merv_owner_lock_state "$heal" /proc)" = live ] || exit 1
  if recovery_combined_active_mac "$active_mac" "$expected"; then exit 1; fi
  grep -qx target-active "$active_mac"
  kill "$worker"
  wait "$worker" 2>/dev/null || :
  trap - EXIT
  [ "$(merv_owner_lock_state "$heal" /proc || :)" = dead ] || exit 1
  printf '%s\n' 'PASS Recovery refuses a surviving firmware worker and admits its expired lock'

  # Start at the replacement boundary with an already extracted original.
  # The checkpoint belongs to that tree and is distinct from the active DB.
  RECOVERY_TREE=$RECOVERY_WORK/original
  mkdir -p "$RECOVERY_TREE/tmp" "$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp"
  printf '%s\n' original-checkpoint >"$RECOVERY_TREE/tmp/mac_shield.db"
  printf '%s\n' target-checkpoint >"$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db"
  (cd "$RECOVERY_TREE" && find . -print) | LC_ALL=C sort >"$RECOVERY_WORK/tree.expected"
  rm -rf "$STAGE" "$OLD"
  rm -f "$MARKER"
  recovery_combined_replace
  cmp -s "$RECOVERY_TREE/tmp/mac_shield.db" "$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db"
  grep -qx target-checkpoint "$OLD/tmp/mac_shield.db"
  [ -f "$JOURNAL" ] && [ -f "$QUIESCE" ] && [ -f "$MARKER" ] || exit 1
  printf '%s\n' 'PASS Recovery replaces the activated tree and restores its original MAC checkpoint'

  recovery_combined_active_mac "$active_mac" "$expected"
  cmp -s "$payload" "$active_mac"
  : >"$payload"
  recovery_combined_active_mac "$active_mac" "$(recovery_mac_identity "$payload")"
  [ -f "$active_mac" ] && [ ! -s "$active_mac" ] || exit 1
  rm "$payload"
  recovery_combined_active_mac "$active_mac" absent
  recovery_path_absent_authoritative "$active_mac"
  recovery_release_lock
  printf '%s\n' 'PASS Recovery restores populated, empty and absent original active MAC state'
)

original_runtime_inventory() (
  # Only ebtables is simulated. Both Recovery predicates and the Hold
  # library consume the same two firmware listing forms.
  sed -n '/^_rr_hold_clear() {$/,/^}$/p; /^_merv_combined_inventory() {$/,/^}$/p' \
    "$repo/functions/mervlan_recover.sh" >"$root/runtime-predicates.sh"
  . "$root/runtime-predicates.sh"
  MERV_BASE=$repo
  . "$repo/settings/lib_mervqt.sh"
  inventory_dir=$root/inventory
  LOCKDIR=$inventory_dir/locks
  mkdir -p "$LOCKDIR"
  MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
  MERV_DHCP_HOLD_STATE_ROOT=$LOCKDIR/dhcp_hold
  MERV_DHCP_HOLD_LEGACY_MARKER=$LOCKDIR/merv_dhcp_hold.active
  MERV_DHCP_HOLD_EBTABLES=
  RUNTIME_FENCE_BOOT=
  ebtables() {
    case "$*" in
      '-t filter -L') cat "$inventory_dir/standard" ;;
      '-t filter -L --Lx') cat "$inventory_dir/executable"; [ ! -e "$inventory_dir/listing-failed" ] ;;
      '-t filter -L INPUT'|'-t filter -L FORWARD'|'-t filter -L INPUT --Lx'|'-t filter -L FORWARD --Lx') return 0 ;;
      *) return 1 ;;
    esac
  }
  cat >"$inventory_dir/standard" <<'STD'
Bridge table: filter

Bridge chain: INPUT, entries: 0, policy: ACCEPT

Bridge chain: FORWARD, entries: 0, policy: ACCEPT

Bridge chain: OUTPUT, entries: 0, policy: ACCEPT
STD
  : >"$inventory_dir/executable"
  _rr_hold_clear
  : >"$MERV_DHCP_HOLD_LEGACY_MARKER"
  if _rr_hold_clear >"$root/hold-refusal" 2>&1; then exit 1; fi
  [ -f "$MERV_DHCP_HOLD_LEGACY_MARKER" ] || exit 1
  rm "$MERV_DHCP_HOLD_LEGACY_MARKER"
  printf '%s\n' 'ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD' >"$inventory_dir/executable"
  : >"$inventory_dir/listing-failed"
  if _rr_hold_clear >"$root/hold-refusal" 2>&1; then exit 1; fi
  grep -Fq 'DHCP Hold verification rejected' "$root/hold-refusal"
  rm "$inventory_dir/listing-failed"
  printf '%s\n' 'PASS Recovery verifies clear DHCP Hold and rejects a retained marker or partial firewall evidence'

  cat >>"$inventory_dir/standard" <<'STD'

Bridge chain: MERV_MAC, entries: 1, policy: RETURN
-s 8:a:0:0:0:1 --logical-in br0 -j DROP

Bridge chain: MERV_QT, entries: 1, policy: RETURN
-i wl0.1 --logical-in br0 -j DROP
STD
  cat >"$inventory_dir/executable" <<'LX'
ebtables -t filter -N MERV_MAC
ebtables -t filter -N MERV_QT
ebtables -t filter -A MERV_MAC -s 08:0A:00:00:00:01 --logical-in br0 -j DROP
ebtables -t filter -A MERV_QT -i wl0.1 --logical-in br0 -j DROP
LX
  _merv_combined_inventory >"$root/parsed"
  cmp -s "$inventory_dir/standard" "$root/parsed"
  sed -i 's/wl0.1/wl1.1/' "$inventory_dir/executable"
  if _merv_combined_inventory >"$root/parsed" 2>"$root/inventory-refusal"; then exit 1; fi
  grep -Fq 'conflicting rule identity or count' "$root/inventory-refusal"
  printf '%s\n' 'PASS Recovery accepts XT8 MAC formatting and rejects a conflicting interface rule'
)

resume_retirement() {
  merv_update_combined_read "$JOURNAL" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = "reconciled:$activation" ] || return 1
  original_binding=$MERV_UPDATE_COMBINED_BINDING
  journal_digest=$(recovery_update_digest "$JOURNAL"); quiesce_digest=$(recovery_mac_identity "$QUIESCE")
  terminal=1 runtime=finalize runtime_verified=1
  if [ "$activation" = 1 ]; then
    runtime_fence=$MERVLAN_RECOVERY_STATE_ROOT/target-runtime.started
    runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
    recovery_combined_fence_admit && recovery_combined_fence_arm || return 1
    (unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE; merv_update_mutation_blocked) || return 1
    if (unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE; merv_maintenance_direct_admit); then return 1; fi
  fi
  sync && recovery_combined_terminal_authority && recovery_combined_retire_reconciled 1
}
commit_case() {
  name=$1 fault=$2 expected=$3; setup_case
  FAULT=$fault; export FAULT
  [ "$name" != runtime-failure ] || runtime_verified=0
  rc=0; recovery_combined_commit_reconciled || rc=$?
  [ "$rc" -ne 0 ] || exit 1
  FAULT=none; export FAULT
  merv_update_combined_read "$JOURNAL" || exit 1
  if [ "$expected" = old ]; then
    [ "$MERV_UPDATE_COMBINED_STATE" = repair-verified ] && [ -f "$QUIESCE" ] && [ -f "$MARKER" ] || exit 1
  else
    [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = reconciled:0 ] &&
      [ -f "$QUIESCE" ] && [ -f "$MARKER" ] || exit 1
    resume_retirement || exit 1
    [ "$(cat "$ORDER_FILE")" = "$(printf 'stage\nold\nmarker\nquiesce\njournal')" ] || exit 1
  fi
  [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained/payload")" = keep ] || exit 1
  printf 'PASS commit %s\n' "$name"
}
retire_case() {
  name=$1 fault=$2 kind=$3; setup_case
  FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
  terminal=1; runtime_verified=1; journal_digest=$(recovery_update_digest "$JOURNAL")
  : >"$SYNC_COUNT"; FAULT=$fault; export FAULT
  if [ "$kind" = interrupt ]; then
    rc=0; recovery_combined_retire_reconciled 0 || rc=$?
    [ "$rc" -ne 0 ] || exit 1
  else
    rc=0; recovery_combined_retire_reconciled 0 || rc=$?; [ "$rc" -ne 0 ] || exit 1
  fi
  FAULT=none; export FAULT
  if [ "$kind" = absent ]; then
    [ ! -e "$JOURNAL" ] && [ ! -e "$QUIESCE" ] && [ ! -e "$MARKER" ] || exit 1
  else
    [ -f "$JOURNAL" ] && [ "$(sed -n 's/^state=//p' "$JOURNAL")" = reconciled ] || exit 1
    if [ "$fault" = quiesce-interrupt ]; then
      pending_rc=0
      recovery_update_recovery_status || pending_rc=$?
      [ "$pending_rc" = 0 ] && merv_update_mutation_blocked || exit 1
      if merv_maintenance_direct_admit; then exit 1; fi
    fi
    resume_retirement || exit 1
    [ ! -e "$JOURNAL" ] && [ ! -e "$QUIESCE" ] && [ ! -e "$MARKER" ] || exit 1
  fi
  [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained/payload")" = keep ] || exit 1
  printf 'PASS retire %s\n' "$name"
}

activation_retire_case() {
  name=$1 fault=$2 kind=$3; setup_case 1
  FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
  terminal=1 runtime=finalize runtime_verified=1 journal_digest=$(recovery_update_digest "$JOURNAL")
  : >"$SYNC_COUNT"; FAULT=$fault; export FAULT
  rc=0; recovery_combined_retire_reconciled 0 || rc=$?
  [ "$rc" -ne 0 ] || exit 1
  FAULT=none; export FAULT
  [ -f "$JOURNAL" ] && [ "$(sed -n 's/^state=//p' "$JOURNAL")" = reconciled ] &&
    [ -f "$QUIESCE" ] && [ -f "$MARKER" ] || exit 1
  case "$fault" in
    forward-stage-interrupt) [ ! -e "$FORWARD_STAGE" ] && [ -d "$FORWARD_OLD" ] || exit 1 ;;
    forward-old-interrupt) [ ! -e "$FORWARD_STAGE" ] && [ ! -e "$FORWARD_OLD" ] || exit 1 ;;
    forward-old-fail) [ ! -e "$FORWARD_STAGE" ] && [ -d "$FORWARD_OLD" ] || exit 1 ;;
    *) [ -d "$FORWARD_STAGE" ] && [ -d "$FORWARD_OLD" ] || exit 1 ;;
  esac
  merv_update_mutation_blocked || exit 1
  if merv_maintenance_direct_admit; then exit 1; fi
  if [ "$fault" = forward-stage-fail ] || [ "$fault" = forward-stage-interrupt ]; then
    grep -q '^stage$' "$ORDER_FILE" && grep -q '^old$' "$ORDER_FILE" || exit 1
    ! grep -q '^marker$' "$ORDER_FILE" || exit 1
  fi
  UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
  merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 fixture || exit 1
  MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
  MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
  UPDATE_MAINTENANCE_LOCK_OWNED=1
  resume_retirement || exit 1
  [ ! -e "$FORWARD_STAGE" ] && [ ! -e "$FORWARD_OLD" ] &&
    [ ! -e "$JOURNAL" ] && [ ! -e "$QUIESCE" ] && [ ! -e "$MARKER" ] || exit 1
  (
    unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
    merv_update_mutation_blocked
  ) || exit 1
  merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$MERV_UPDATE_OWNER_NONCE" || exit 1
  UPDATE_MAINTENANCE_LOCK_OWNED=0
  if (unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE; merv_update_mutation_blocked); then exit 1; fi
  [ "$(grep -n '^forward-stage$' "$ORDER_FILE" | cut -d: -f1 | head -n1)" -lt \
    "$(grep -n '^marker$' "$ORDER_FILE" | cut -d: -f1 | head -n1)" ] || exit 1
  [ "$(grep -n '^forward-old$' "$ORDER_FILE" | cut -d: -f1 | head -n1)" -lt \
    "$(grep -n '^marker$' "$ORDER_FILE" | cut -d: -f1 | head -n1)" ] || exit 1
  [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained/payload")" = keep ] || exit 1
  printf 'PASS activation retirement %s resumed before marker/quiesce/journal removal\n' "$name"
}

activation_fence_retire_case() {
  name=$1 fault=$2; setup_case 1
  FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
  terminal=1 runtime=finalize runtime_verified=1 journal_digest=$(recovery_update_digest "$JOURNAL")
  runtime_fence=$MERVLAN_RECOVERY_STATE_ROOT/target-runtime.started
  runtime_boot_id=$(cat "$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id")
  runtime_fence_state=recorded runtime_fence_boot=$runtime_boot_id
  mkdir "$runtime_fence" && chmod 700 "$runtime_fence"
  printf '%s|%s\n' "$runtime_fence_boot" "$original_binding" >"$runtime_fence/boot"
  chmod 600 "$runtime_fence/boot"
  : >"$SYNC_COUNT"; : >"$ORDER_FILE"; FAULT=$fault; export FAULT
  rc=0; recovery_combined_retire_reconciled 0 || rc=$?
  [ "$rc" -ne 0 ] || exit 1
  FAULT=none; export FAULT
  [ -f "$JOURNAL" ] && [ "$(sed -n 's/^state=//p' "$JOURNAL")" = reconciled ] &&
    [ ! -e "$MARKER" ] && [ ! -e "$FORWARD_STAGE" ] && [ ! -e "$FORWARD_OLD" ] || exit 1
  (unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE; merv_update_mutation_blocked) || exit 1
  if (unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE; merv_maintenance_direct_admit); then exit 1; fi
  case "$fault" in
    before-fence)
      [ -f "$runtime_fence/boot" ] && [ -f "$QUIESCE" ] || exit 1
      runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
      if recovery_combined_fence_admit; then exit 1; fi
      printf 'PASS same-boot terminal fence admission refused after interruption before fence retirement\n'
      printf '%s\n' 22222222-2222-4222-8222-222222222222 >"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"
      ;;
    fence-boot-interrupt)
      [ -d "$runtime_fence" ] && [ ! -e "$runtime_fence/boot" ] && [ -f "$QUIESCE" ] || exit 1
      runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
      terminal=0
      if recovery_combined_fence_admit; then exit 1; fi
      terminal=1 runtime_fence_state=absent
      recovery_combined_fence_admit && [ "$runtime_fence_state" = empty ] || exit 1
      printf 'PASS empty fence admitted only at the reconciled terminal boundary\n'
      ;;
    fence-rmdir-interrupt)
      [ ! -e "$runtime_fence" ] && [ -f "$QUIESCE" ] || exit 1
      ;;
    quiesce-interrupt)
      [ ! -e "$runtime_fence" ] && [ ! -e "$QUIESCE" ] || exit 1
      ;;
  esac
  resume_retirement || exit 1
  [ ! -e "$runtime_fence" ] && [ ! -e "$JOURNAL" ] && [ ! -e "$QUIESCE" ] &&
    [ ! -e "$MARKER" ] && [ ! -e "$FORWARD_STAGE" ] && [ ! -e "$FORWARD_OLD" ] || exit 1
  [ "$(cat "$MERVLAN_RECOVERY_BACKUP_ROOT/mervlan.repair.retained/payload")" = keep ] || exit 1
  printf 'PASS activation fence retirement %s resumed under terminal boot policy\n' "$name"
}

activation_fixture_rejections() {
  setup_case 1
  runtime=files
  if recovery_combined_authority; then exit 1; fi
  runtime=runtime
  if recovery_combined_authority; then exit 1; fi

  rm -rf "$FORWARD_STAGE"; ln -s "$FORWARD_OLD" "$FORWARD_STAGE"
  if recovery_combined_forward_slots_valid; then exit 1; fi
  rm -f "$FORWARD_STAGE"; mkdir "$FORWARD_STAGE"
  saved_forward_stage=$forward_stage
  forward_stage=$STAGE
  if recovery_combined_forward_slots_valid; then exit 1; fi
  forward_stage=$saved_forward_stage

  setup_case 0
  stray_stage=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$$
  stray_old=$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$$
  mkdir "$stray_stage" "$stray_old"
  forward_stage= forward_old=
  FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
  terminal=1 runtime=finalize runtime_verified=1 journal_digest=$(recovery_update_digest "$JOURNAL")
  rc=0; recovery_combined_retire_reconciled 0 || rc=$?
  [ "$rc" = 0 ] && [ -d "$stray_stage" ] && [ -d "$stray_old" ] || exit 1
  ! grep -q '^forward-' "$ORDER_FILE" || exit 1
  [ ! -e "$JOURNAL" ] && [ ! -e "$QUIESCE" ] && [ ! -e "$MARKER" ] || exit 1

  setup_case 1
  FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
  terminal=1 runtime=finalize runtime_verified=1 journal_digest=$(recovery_update_digest "$JOURNAL")
  rm -f "$QUIESCE"; quiesce_digest=absent
  rc=0; recovery_combined_retire_reconciled 0 || rc=$?
  [ "$rc" -ne 0 ] && [ -d "$FORWARD_STAGE" ] && [ -d "$FORWARD_OLD" ] &&
    [ -f "$JOURNAL" ] && [ -f "$MARKER" ] || exit 1
  printf '%s\n' 'PASS activation=1 refuses file/runtime Recovery, obstructed/conflicting slots, unbound retirement, and missing quiesce'
}

r3d_source_controller_checks() {
  awk '/^update_m3_publication_classify\(\)/ { active=1 } active { print } active && /^}/ { exit }' \
    "$repo/functions/update_mervlan.sh" >"$root/r3d-controller-functions.sh"
  awk '/^update_m3_rollback_authority\(\)/ { active=1 } active { print } active && /^}/ { exit }' \
    "$repo/functions/update_mervlan.sh" >>"$root/r3d-controller-functions.sh"
  . "$root/r3d-controller-functions.sh"
  update_m3_boot_controller_valid() { return 0; }
  update_m3_context_valid() { return 0; }
  update_m3_repair_barriers_valid() { return 0; }
}

# Materialize the cache at the target-reader handoff and bind it through
# the metadata digest that the synthetic journal will authenticate.
r3d_bind_target_cache() (
  cache=$1 meta=$2 target_settings=$3
  cp -p "$root/mervlan_recover.r3d.private.sh" "$cache/recover.sh" &&
  cp -p "$repo/settings/lib_update_state.sh" "$cache/update_state.sh" &&
  cp -p "$repo/settings/lib_maintenance_recovery.sh" "$cache/recovery_state.sh" &&
  chmod 700 "$cache/recover.sh" &&
  chmod 600 "$cache/update_state.sh" "$cache/recovery_state.sh" || exit 1
  values=$(
    for file in "$cache/recover.sh" "$root/b0/settings/lib_update_state.sh" "$cache/update_state.sh" \
      "$root/b0/settings/lib_maintenance_recovery.sh" "$cache/recovery_state.sh" \
      "$target_settings/lib_identity.sh" "$target_settings/lib_owner_lock.sh"; do
      digest=$(recovery_update_digest "$file") || exit 1
      printf '%s:' "$digest"
    done
  ) || exit 1
  printf 'format=1\ncombined_recovery=%s\n' "${values%:}" >"$meta"
  chmod 600 "$meta"
)

r3d_commit_fixture() {
  setup_case 1
  rm -f "$JOURNAL" "$QUIESCE"
  MERVLAN_BACKUP_DIR=$MERVLAN_RECOVERY_BACKUP_ROOT
  UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
  tmp_base="$root/case/tmp/updates.$$"
  mkdir -p "$tmp_base" "$MERV_BASE/settings"
  printf '%s\n' original-backup >"$original_archive"
  r3d_bind_target_cache "$MERVLAN_RECOVERY_BACKUP_ROOT" "$original_archive.meta" "$repo/settings" || exit 1
  printf '%s\n' target-archive >"$tmp_base/mervlan.tar.gz"
  archive_hash=$(sha256sum "$tmp_base/mervlan.tar.gz" | awk '{print $1}')
  backup_hash=$(sha256sum "$original_archive" | awk '{print $1}')
  meta_hash=$(sha256sum "$original_archive.meta" | awk '{print $1}')
  merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 r3d || exit 1
  MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
  MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
  MERV_UPDATE_STATE_SEQ=0
  run=r3d-$$
  merv_update_quiesce_begin "$run" || exit 1
  chmod 600 "$MERV_UPDATE_QUIESCE_FILE"
  printf 'format=2\ncombined_run=%s\nstate=activation-started\ntmp_base=%s\narchive_sha256=%s\nbackup_id=%s\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=1\n' \
    "$run" "$tmp_base" "$archive_hash" "$backup_id" "$backup_hash" "$meta_hash" \
    "$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" >"$JOURNAL"
  chmod 600 "$JOURNAL"
  UPDATE_RUN_ID=$run TMP_BASE=$tmp_base UPDATE_M3_ARCHIVE_SHA256=$archive_hash
  UPDATE_BACKUP_ID=$backup_id UPDATE_M3_ORIGINAL_BACKUP_SHA256=$backup_hash
  UPDATE_M3_ORIGINAL_META_SHA256=$meta_hash UPDATE_ACTIVATION_STARTED=1
  UPDATE_NODES_TOUCHED=0
  export MERVLAN_BACKUP_DIR UPDATE_MAINTENANCE_LOCK UPDATE_RUN_ID TMP_BASE UPDATE_M3_ARCHIVE_SHA256
  export UPDATE_BACKUP_ID UPDATE_M3_ORIGINAL_BACKUP_SHA256 UPDATE_M3_ORIGINAL_META_SHA256
  export UPDATE_ACTIVATION_STARTED UPDATE_NODES_TOUCHED
  merv_update_combined_read "$JOURNAL" || exit 1
  original_binding=$MERV_UPDATE_COMBINED_BINDING
  r3d_source_controller_checks
}

r3d_commit_interruption_case() {
  fault=$1
  r3d_commit_fixture
  # Both accepted cached readers must understand the still-rollback-eligible
  # activation journal after the target reader is published beside the backup.
  ( unset LIB_UPDATE_STATE_LOADED; LIB_OWNER_LOCK_LOADED=1
    . "$MERVLAN_RECOVERY_BACKUP_ROOT/update_state.sh"
    merv_update_combined_read "$JOURNAL" &&
      [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = activation-started:1 ] ) || exit 1
  ( unset LIB_UPDATE_STATE_LOADED; LIB_OWNER_LOCK_LOADED=1
    . "$root/b0/settings/lib_update_state.sh"
    merv_update_combined_read "$JOURNAL" &&
      [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = activation-started:1 ] ) || exit 1
  FAULT=$fault; export FAULT; : >"$SYNC_COUNT"
  rc=0
  merv_update_combined_transition target-committed "$UPDATE_RUN_ID" "$TMP_BASE" \
    "$UPDATE_M3_ARCHIVE_SHA256" "$UPDATE_BACKUP_ID" \
    "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256" || rc=$?
  [ "$rc" -ne 0 ] || exit 1
  FAULT=none; export FAULT
  merv_update_combined_read "$JOURNAL" || exit 1
  if [ "$fault" = rename ]; then
    [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = activation-started:1 ] &&
      update_m3_rollback_authority finalize || exit 1
    printf '%s\n' 'PASS failed pre-rename commit preserved activation journal and original rollback eligibility after cached-reader publication'
    return 0
  fi
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = target-committed:1 ] || exit 1
  update_m3_publication_classify
  [ "$UPDATE_M3_PUBLICATION_STATE" = unknown ] || exit 1
  if update_m3_rollback_authority finalize; then exit 1; fi
  ( unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
    merv_update_mutation_blocked ) || exit 1
  ( unset LIB_UPDATE_STATE_LOADED; LIB_OWNER_LOCK_LOADED=1
    . "$MERVLAN_RECOVERY_BACKUP_ROOT/update_state.sh"
    merv_update_combined_read "$JOURNAL" &&
      [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = target-committed:1 ] ) || exit 1
  if ( unset LIB_UPDATE_STATE_LOADED; LIB_OWNER_LOCK_LOADED=1
       . "$root/b0/settings/lib_update_state.sh"
       merv_update_combined_read "$JOURNAL" ); then exit 1; fi
  MERVLAN_RECOVERY_UPDATE_STATE_HELPER=$MERVLAN_RECOVERY_BACKUP_ROOT/update_state.sh
  MERVLAN_RECOVERY_STATE_HELPER=$MERVLAN_RECOVERY_BACKUP_ROOT/recovery_state.sh
  MERVLAN_RECOVERY_TMP_ROOT=$root/case/recovery-tmp
  mkdir -p "$MERVLAN_RECOVERY_TMP_ROOT"
  output=$root/case/restore-output
  rc=0
  MERVLAN_RECOVERY_SOURCE_ONLY=0 \
  MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_RECOVERY_BACKUP_ROOT" \
    MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" \
    MERVLAN_RECOVERY_TMP_ROOT="$MERVLAN_RECOVERY_TMP_ROOT" \
    MERVLAN_RECOVERY_UPDATE_STATE_HELPER="$MERVLAN_RECOVERY_UPDATE_STATE_HELPER" \
    MERVLAN_RECOVERY_STATE_HELPER="$MERVLAN_RECOVERY_STATE_HELPER" \
    busybox ash "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh" restore "$backup_id" yes >"$output" 2>&1 || rc=$?
  [ "$rc" -ne 0 ] && grep -q 'Combined Update state requires its dedicated recovery procedure' "$output" || exit 1
  [ -s "$original_archive" ] && [ -s "$original_archive.meta" ] || exit 1
  printf '%s\n' 'PASS post-rename sync failure left a visible committed target; B0 and original rollback refused it, target reader blocked mutation, and target retirement remains authoritative'
  # Clear the fixture owner only after the blocked-state assertion.
  merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$MERV_UPDATE_OWNER_NONCE" || exit 1
  rm -f "$QUIESCE" "$JOURNAL"
  if ( unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
       merv_update_mutation_blocked ); then exit 1; fi
  printf '%s\n' 'PASS ordinary mutation became eligible only after target terminal records were removed'
}

r3d_independent_retirement_fixture() {
  have_old=$1
  base="/tmp/mervlan_tmp/selftest.r3d.$$"
  R3D_RETIRE_ROOT=$base
  export R3D_RETIRE_ROOT
  rm -rf "$base"
  state_root=$base/state backup_root=$base/jffs/addons/mervlan_backups
  active_root=$base/jffs/addons/mervlan tmp_root=$base/tmp
  lock_root=$base/locks
  mkdir -p "$state_root" "$backup_root" "$active_root/settings" "$tmp_root" "$lock_root"
  cp -p "$repo/settings/lib_identity.sh" "$active_root/settings/lib_identity.sh"
  cp -p "$repo/settings/lib_owner_lock.sh" "$active_root/settings/lib_owner_lock.sh"
  printf '\n# compatible bound target\n' >>"$active_root/settings/lib_identity.sh"
  printf '\n# compatible bound target\n' >>"$active_root/settings/lib_owner_lock.sh"
  printf '%s\n' terminal-original >"$backup_root/mervlan.backup.fixture.tar.gz"
  r3d_bind_target_cache "$backup_root" "$backup_root/mervlan.backup.fixture.tar.gz.meta" "$active_root/settings" || exit 1
  archive_hash=$(printf '%s\n' target-runtime | sha256sum | awk '{print $1}')
  backup_hash=$(sha256sum "$backup_root/mervlan.backup.fixture.tar.gz" | awk '{print $1}')
  meta_hash=$(sha256sum "$backup_root/mervlan.backup.fixture.tar.gz.meta" | awk '{print $1}')
  pid=99999999 start=123456 nonce=r3d.independent.nonce run=r3d-retire
  workspace="$tmp_root/updates.$pid" archive="$workspace/mervlan.tar.gz"
  binding="$run|$workspace|$archive_hash|mervlan.backup.fixture.tar.gz|$backup_hash|$meta_hash|$pid|$start|$nonce"
  printf '%s\n' "$binding" >"$base/binding"
  printf 'format=2\ncombined_run=%s\nstate=target-committed\ntmp_base=%s\narchive_sha256=%s\nbackup_id=mervlan.backup.fixture.tar.gz\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=1\n' \
    "$run" "$workspace" "$archive_hash" "$backup_hash" "$meta_hash" "$pid" "$start" "$nonce" >"$state_root/update.journal"
  printf 'format=1\nrun_id=%s\ncreated_epoch=1\n' "$run" >"$state_root/update.quiesce"
  boot_id=11111111-1111-4111-8111-111111111111
  printf '%s\n' "$boot_id" >"$state_root/test-boot-id"
  mkdir "$state_root/target-runtime.started"
  printf '%s|%s\n' "$boot_id" "$binding" >"$state_root/target-runtime.started/boot"
  [ "$have_old" = 0 ] || { mkdir "$backup_root/.mervlan.old.$pid" && printf old >"$backup_root/.mervlan.old.$pid/payload"; }
  MERVLAN_RECOVERY_BACKUP_ROOT=$backup_root MERVLAN_RECOVERY_ACTIVE_ROOT=$active_root
  MERVLAN_RECOVERY_STATE_ROOT=$state_root MERVLAN_RECOVERY_TMP_ROOT=$tmp_root
  MERVLAN_RECOVERY_LOCK_OVERRIDE=$lock_root/mervlan_maintenance.lock
  export MERVLAN_RECOVERY_BACKUP_ROOT MERVLAN_RECOVERY_ACTIVE_ROOT MERVLAN_RECOVERY_STATE_ROOT
  export MERVLAN_RECOVERY_TMP_ROOT MERVLAN_RECOVERY_LOCK_OVERRIDE
  printf '%s\n' target-retained >"$active_root/target-version"
  printf keep >"$active_root/unrelated-addon-state"
  : >"$base/runtime-replay.log"
}

r3d_independent_retirement_case() {
  have_old=$1 stop=$2
  r3d_independent_retirement_fixture "$have_old"
  rc=0
  if [ "$stop" = before-old ]; then
    MERVLAN_RECOVERY_SOURCE_ONLY=0 MERVLAN_R3D_STOP_BEFORE_OLD=1 \
      busybox ash "$backup_root/recover.sh" retire-target >"$base/first.log" 2>&1 || rc=$?
    [ "$rc" = 99 ] || { cat "$base/first.log" >&2; exit 1; }
    [ "$rc" = 99 ] && [ -d "$backup_root/.mervlan.old.99999999" ] || exit 1
  elif [ "$stop" = after-old ]; then
    MERVLAN_RECOVERY_SOURCE_ONLY=0 MERVLAN_R3D_STOP_AFTER_OLD=1 \
      busybox ash "$backup_root/recover.sh" retire-target >"$base/first.log" 2>&1 || rc=$?
    [ "$rc" = 99 ] || { cat "$base/first.log" >&2; exit 1; }
    [ "$rc" = 99 ] && [ ! -e "$backup_root/.mervlan.old.99999999" ] || exit 1
  fi
  [ -f "$state_root/update.journal" ] && [ -f "$state_root/update.quiesce" ] &&
    [ -f "$state_root/target-runtime.started/boot" ] || exit 1
  MERVLAN_RECOVERY_SOURCE_ONLY=0 busybox ash "$backup_root/recover.sh" retire-target >"$base/retire.log" 2>&1 || {
    cat "$base/retire.log" >&2; exit 1;
  }
  [ ! -e "$backup_root/.mervlan.old.99999999" ] &&
    [ ! -e "$state_root/target-runtime.started" ] &&
    [ ! -e "$state_root/update.quiesce" ] && [ ! -e "$state_root/update.journal" ] &&
    [ ! -e "$tmp_root/updates.99999999" ] && [ -z "$(find "$tmp_root" -mindepth 1 -print -quit)" ] &&
    [ "$(cat "$active_root/target-version")" = target-retained ] &&
    [ "$(cat "$active_root/unrelated-addon-state")" = keep ] && [ ! -s "$base/runtime-replay.log" ] || exit 1
  printf 'PASS actual cached retire-target dispatch resumed after %s; new Recovery owner retired records without workspace or runtime replay\n' "$stop"
}

if [ "${1:-all}" = all ]; then
  original_mac_and_exclusion
  original_runtime_inventory
fi
recovery_combined_exclusions() { return 0; }

if [ "${1:-all}" = fence ]; then
  activation_fence_retire_case before-fence-retirement before-fence
  activation_fence_retire_case between-fence-unlink-and-rmdir fence-boot-interrupt
  activation_fence_retire_case after-fence-removal-before-quiesce fence-rmdir-interrupt
  activation_fence_retire_case after-quiesce-removal-before-journal quiesce-interrupt
elif [ "${1:-all}" = independent ] || [ "${1:-all}" = r3d ]; then
  mkdir -p "$root/b0/settings"
  git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 | tar -xf - -C "$root/b0"
  (cd "$root/b0" && /usr/bin/patch -s -p1 <"$repo/dev-tools/tests/local/fixtures/b0/source.patch" &&
    sha256sum -c "$repo/dev-tools/tests/local/fixtures/b0/SHA256SUMS" >/dev/null) || exit 1
  [ "$(sha256sum "$root/b0/settings/lib_update_state.sh" | awk '{print $1}')" = \
    6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284 ] || exit 1
  sed -e 's|<\/proc/sys/kernel/random/boot_id|<"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"|g' \
      -e '/sync && recovery_combined_fence_admit && recovery_combined_terminal_authority &&/a\
         { [ "${MERVLAN_R3D_STOP_BEFORE_OLD:-0}" != 1 ] || exit 99; } &&' \
      -e '/         recovery_combined_retire_records; }; then/i\
         { [ "${MERVLAN_R3D_STOP_AFTER_OLD:-0}" != 1 ] || exit 99; } &&' \
      "$repo/functions/mervlan_recover.sh" >"$root/mervlan_recover.r3d.private.sh"
  [ "$(grep -Fc 'MERVLAN_RECOVERY_STATE_ROOT/test-boot-id' "$root/mervlan_recover.r3d.private.sh")" = 2 ] &&
    [ "$(grep -Fc 'MERVLAN_R3D_STOP_BEFORE_OLD' "$root/mervlan_recover.r3d.private.sh")" = 1 ] &&
    [ "$(grep -Fc 'MERVLAN_R3D_STOP_AFTER_OLD' "$root/mervlan_recover.r3d.private.sh")" = 1 ] || exit 1
  sed -e 's|<"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"|</proc/sys/kernel/random/boot_id|g' \
      -e '/MERVLAN_R3D_STOP_BEFORE_OLD/d' -e '/MERVLAN_R3D_STOP_AFTER_OLD/d' \
      "$root/mervlan_recover.r3d.private.sh" >"$root/recovery-roundtrip.sh"
  cmp -s "$repo/functions/mervlan_recover.sh" "$root/recovery-roundtrip.sh" || exit 1
  printf '%s\n' 'PASS private Recovery adaptations authenticated: boot-ID relocation and two boundary-only interruption points'
  if [ "$1" = r3d ]; then
    r3d_commit_interruption_case rename
    r3d_commit_interruption_case post-sync
  fi
  r3d_independent_retirement_case 1 before-old
  r3d_independent_retirement_case 0 after-old
  RECOVERY_JFFS_OLD= RECOVERY_JFFS_STAGE=
  recovery_combined_set_replacement_slots "$(awk 'BEGIN { for (i=1; i<=64; i++) printf "a" }')" || exit 1
  [ "${RECOVERY_JFFS_OLD##*.mervlan.old.}" = "$(awk 'BEGIN { for (i=1; i<=64; i++) printf "10" }')" ] || exit 1
  printf '%s\n' 'PASS original Recovery replacement-slot encoding retained its two-decimal-digits-per-hex-nibble behavior'
else
terminal_rm_path_matching_regression || exit 1
commit_case runtime-failure none old
commit_case candidate-create create old
commit_case candidate-write write old
commit_case pre-rename-sync pre-sync old
commit_case rename rename old
commit_case post-rename-sync post-sync visible
commit_case post-rename-readback readback visible
retire_case stage-failure stage-fail retry
retire_case stage-interruption stage-interrupt interrupt
retire_case marker-failure marker-fail retry
retire_case marker-interruption marker-interrupt interrupt
retire_case quiesce-failure quiesce-fail retry
retire_case quiesce-interruption quiesce-interrupt interrupt
retire_case journal-failure journal-fail retry
retire_case journal-unlink-interruption journal-interrupt absent
activation_retire_case forward-stage-failure forward-stage-fail retry
activation_retire_case forward-stage-interruption forward-stage-interrupt interrupt
activation_retire_case forward-old-failure forward-old-fail retry
activation_retire_case forward-old-interruption forward-old-interrupt interrupt
activation_fence_retire_case before-fence-retirement before-fence
activation_fence_retire_case between-fence-unlink-and-rmdir fence-boot-interrupt
activation_fence_retire_case after-fence-removal-before-quiesce fence-rmdir-interrupt
activation_fence_retire_case after-quiesce-removal-before-journal quiesce-interrupt
activation_fixture_rejections

setup_case; FAULT=none; export FAULT; recovery_combined_commit_reconciled || exit 1
terminal=1; runtime_verified=1; journal_digest=$(recovery_update_digest "$JOURNAL")
: >"$SYNC_COUNT"; FAULT=unlink-sync; export FAULT
rc=0; recovery_combined_retire_reconciled 0 || rc=$?
[ "$rc" -ne 0 ] && [ ! -e "$JOURNAL" ] || exit 1
printf '%s\n' 'PASS post-unlink sync uncertainty kept journal absent'
fi


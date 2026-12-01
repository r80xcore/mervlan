#!/bin/sh
# Focused runtime failure boundaries using extracted production functions.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
if [ "${1:-}" != child ]; then
  engine=${1:-all}
  case "$engine" in dash|busybox|all) ;; *) exit 2 ;; esac
  for scenario in fence-create fence-sync install-fail hardware-fail setupenable-fail boot-action-fail \
      mac-active-fail mac-checkpoint-fail verify-fail child-launch child-exec child-grant-fail \
      child-install-settled child-install-unsettled; do
    case "$engine" in
      dash) dash "$0" child "$scenario" || exit $? ;;
      busybox) busybox ash "$0" child "$scenario" || exit $? ;;
      all)
        dash "$0" child "$scenario" || exit $?
        busybox ash "$0" child "$scenario" || exit $?
        ;;
    esac
  done
  exit 0
fi

scenario=$2
root=$(mktemp -d /tmp/mervlan-m3-r3c-runtime-fault.XXXXXX)
cleanup() { rc=$?; rm -rf "$root"; exit "$rc"; }
trap cleanup EXIT HUP INT TERM
fail() { printf 'FAIL %s: %s\n' "$scenario" "$*" >&2; exit 1; }
base=$root/jffs/addons/mervlan
backups=$root/jffs/addons/mervlan_backups
state=$root/state
locks=$root/locks
private=$root/controller
dir=$private/target-runtime
_update_private_dir=$private
TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$
BACKUP_DIR=$root/backup
UPDATE_ORIGINAL_DIR=$root/original
MERV_BASE=$base MERVLAN_BACKUP_DIR=$backups MERV_STATE_ROOT=$state
LOCKDIR=$locks UPDATE_MAINTENANCE_LOCK=$locks/mervlan_maintenance.lock
MERV_UPDATE_JOURNAL=$state/update.journal MERV_UPDATE_QUIESCE_FILE=$state/update.quiesce
MERV_MAC_DB_ACTIVE=$root/mac/active.db MERV_MAC_DB_JFFS=$base/tmp/mac_shield.db
SETTINGS_FILE=$base/settings/settings.json
UPDATE_RUN_ID=r3c-fault-$$ PRE_BOOT_ENABLED=0
UPDATE_M3_ACTIVATION_COMPLETE=1 UPDATE_M3_ACTIVATION_BINDING=fault-binding
UPDATE_M3_ACTIVATION_JOURNAL= UPDATE_M3_RUNTIME_QUIESCE=fault-quiesce
UPDATE_M3_RUNTIME_BOOT=0 UPDATE_M3_RUNTIME_TRUST=fault-trust
UPDATE_M3_RUNTIME_BOOT_ID=11111111-1111-4111-8111-111111111111
UPDATE_M3_RUNTIME_HARDWARE=fault-hardware UPDATE_M3_RUNTIME_CODE=
UPDATE_M3_RUNTIME_ATTEMPTED=0 UPDATE_M3_RUNTIME_COMPLETE=
UPDATE_M3_RUNTIME_HEAL= UPDATE_M3_REPAIR_ACTION_PID=$$
UPDATE_RC3_ACTION_BARRIER_START=1 UPDATE_RC3_ACTION_BARRIER_NONCE=fault-action
UPDATE_RC3_MANAGER_BARRIER_NONCE=fault-manager
UPDATE_M3_SHA256_PROVIDER=sum UPDATE_M3_BOOT_CONTROLLER_HASH=fault-controller
UPDATE_M3_ACTIVATION_INVENTORY=
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_UPDATE_OWNER_START=1 MERV_UPDATE_OWNER_NONCE=fault-owner
MERV_DHCP_HOLD_STATE_ROOT=$root/hold MERV_DHCP_HOLD_LEGACY_MARKER=$locks/merv_dhcp_hold.active
MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
export MERV_BASE MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE LOCKDIR
export UPDATE_MAINTENANCE_LOCK MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$UPDATE_MAINTENANCE_LOCK
export MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS MERV_DHCP_HOLD_STATE_ROOT MERV_DHCP_HOLD_LEGACY_MARKER
export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
export UPDATE_RUN_ID UPDATE_M3_RUNTIME_BOOT UPDATE_M3_RUNTIME_CODE UPDATE_M3_SHA256_PROVIDER

mkdir -p "$base/functions" "$base/settings" "$base/templates" "$base/tmp" "$backups" \
  "$state" "$locks" "$private" "$root/mac" "$root/tmp/m3-target-proof" \
  "$TMP_BASE/original/settings" "$TMP_BASE/m3-backup-original-check/original/settings" \
  "$BACKUP_DIR/tmp" "$UPDATE_ORIGINAL_DIR/settings" "$MERV_DHCP_HOLD_STATE_ROOT"
mkdir -p "$TMP_BASE/m3-target-proof"
chmod 700 "$root" "$state" "$private" "$TMP_BASE" "$TMP_BASE/m3-target-proof"
printf '%s\n' 'fixture settings' >"$SETTINGS_FILE"
printf '%s\n' 'fixture quiesce' >"$MERV_UPDATE_QUIESCE_FILE"
cp "$SETTINGS_FILE" "$UPDATE_ORIGINAL_DIR/settings/settings.json"
cp "$SETTINGS_FILE" "$TMP_BASE/m3-backup-original-check/original/settings/settings.json"
printf '%s\n' backup-mac >"$BACKUP_DIR/tmp/mac_shield.db"
printf '%s\n' old-active >"$MERV_MAC_DB_ACTIVE"
printf '%s\n' old-checkpoint >"$MERV_MAC_DB_JFFS"

cat >"$base/functions/hw_probe.sh" <<'PROBE'
#!/bin/sh
exit 0
PROBE
cat >"$base/functions/mervlan_boot.sh" <<BOOT
#!/bin/sh
printf '%s\n' "\$*" >>"$root/actual-child.argv"
sleep 1
exit 7
BOOT
chmod 755 "$base/functions/hw_probe.sh" "$base/functions/mervlan_boot.sh"

# The sealed inventory carries the fixture's own bytes, as it does in Update.
for path in uninstall.sh install.sh; do
  printf '#!/bin/sh\nexit 0\n' >"$base/$path"
  chmod 755 "$base/$path"
done
case "$scenario" in
  child-install-*)
    mutating=0
    [ "$scenario" != child-install-unsettled ] || mutating=1
    {
      printf '#!/bin/sh\n'
      sed -n '/^install_maintenance_exit_handler() {/,/^}/p' "$repo/install.sh"
      printf 'INSTALL_M3_REINSTALL=1 INSTALL_M3_MUTATING=%s\n' "$mutating"
      printf "trap 'install_maintenance_exit_handler' EXIT\nexit 1\n"
    } >"$base/install.sh"
    ;;
esac
for path in uninstall.sh install.sh functions/hw_probe.sh functions/mervlan_boot.sh; do
  digest=$(sha256sum "$base/$path") || exit 1
  printf './%s -rwxr-xr-x %s\n' "$path" "${digest%% *}"
done >"$TMP_BASE/m3-target-proof/inventory"

sed -n '/^update_m3_mac_identity() {/,/^}/p;
  /^update_m3_activation_inode() {/,/^}/p;
  /^update_m3_private_candidate() {/,/^}/p;
  /^update_m3_runtime_mac_valid() {/,/^}/p;
  /^update_m3_runtime_restore_mac() {/,/^}/p;
  /^update_m3_runtime_fence_matches() {/,/^}/p;
  /^update_m3_runtime_fence_identity() {/,/^}/p;
  /^update_m3_runtime_fence_publish() (/,/^)/p;
  /^update_m3_runtime_child() {/,/^}/p;
  /^update_m3_runtime_target_once() {/,/^}/p;
  /^update_m3_runtime_target() {/,/^}/p;
  /^update_m3_runtime_fail() {/,/^}/p' \
  "$repo/functions/update_mervlan.sh" >"$root/source.functions"
sed "s|/jffs/addons/mervlan|$base|g" "$root/source.functions" >"$root/runtime.functions"
grep -F "[ \"\$MERV_BASE\" = $base ]" "$root/runtime.functions" >/dev/null ||
  fail 'private controller did not preserve the relocated canonical installation check'
. "$root/runtime.functions"

update_m3_sha256() {
  digest_line=$(sha256sum "$1") || return 1
  digest=${digest_line%% *}
  case "$digest" in ''|*[!0123456789abcdefABCDEF]*) return 1 ;; esac
  [ "${#digest}" -eq 64 ] || return 1
  printf '%s\n' "$digest"
}
printf '%s\n' fixture-journal >"$MERV_UPDATE_JOURNAL"
UPDATE_M3_ACTIVATION_JOURNAL=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")
UPDATE_M3_BOOT_CONTROLLER_HASH=$(update_m3_sha256 "$0")
update_path_absent_authoritative() {
  [ -n "$1" ] && [ ! -e "$1" ] && [ ! -L "$1" ] &&
  [ ! -L "${1%/*}" ] && [ -d "${1%/*}" ] && [ -r "${1%/*}" ] && [ -x "${1%/*}" ]
}
update_m3_target_trust_identity() { printf '%s\n' fault-trust; }
update_m3_teardown_mac_saved_valid() { return 0; }
update_m3_target_state_valid() { return 0; }
update_m3_activation_ready() { return 0; }
update_m3_activation_authority() { return 0; }
update_m3_runtime_authority() { return 0; }
update_m3_rollback_authority() { return 0; }
update_m3_rollback_original() { printf 'attempt\n' >>"$root/rollback-attempts"; return 1; }
error() { :; }
update_m3_runtime_verify() { [ "$scenario" != verify-fail ]; }
update_m3_runtime_code_valid() { return 0; }
json_get_flag() { case "$1" in IS_NODE) printf '0\n' ;; *) printf '\n' ;; esac; }
json_get_section_value() { case "$2" in BOOT_ENABLED) printf '0\n' ;; *) printf '\n' ;; esac; }
merv_owner_lock_path_chain_safe() { return 0; }
merv_owner_v2_matches() { return 0; }
merv_identity_proc_start() {
  stat_line=$(cat "/proc/$1/stat") || return 1
  stat_tail=${stat_line##*) }
  printf '%s\n' "$stat_tail" | awk '{print $20}'
}
merv_update_combined_owner_valid() { return 0; }
update_m3_repair_barriers_valid() { return 0; }
merv_owner_lock_acquire() { MERV_LOCK_NONCE=fault-heal; return 0; }
merv_owner_lock_release() { return 0; }
update_mark_recovery_required() { printf '%s\n' mark-recovery >>"$root/events"; }
update_m3_target_inventory() { cat "$TMP_BASE/m3-target-proof/inventory"; }

case "$scenario" in child-*)
  mkdir -p "$dir" "$base/settings" "$base/templates"
  awk '{print $3, substr($1,3)}' "$TMP_BASE/m3-target-proof/inventory" >"$dir/code"
  UPDATE_M3_RUNTIME_CODE=$(update_m3_sha256 "$dir/code")
  UPDATE_M3_RUNTIME_BOOT=0 UPDATE_M3_RUNTIME_QUIESCE=fault-quiesce
  UPDATE_M3_ACTIVATION_JOURNAL=fault-journal UPDATE_M3_ACTIVATION_BINDING=fault-binding
  UPDATE_M3_RUNTIME_HEAL=fault-heal UPDATE_M3_REPAIR_ACTION_PID=$$
  UPDATE_RC3_ACTION_BARRIER_START=1 UPDATE_RC3_ACTION_BARRIER_NONCE=fault-action
  UPDATE_RC3_MANAGER_BARRIER_NONCE=fault-manager UPDATE_M3_BOOT_CONTROLLER_HASH=fault-controller
  MERV_UPDATE_OWNER_START=1 MERV_UPDATE_OWNER_NONCE=fault-owner
  MERV_M3_RT_DIR=$dir
  entry=functions/mervlan_boot.sh action=setupenable
  case "$scenario" in
    child-launch)
      env() { printf '%s\n' env-shim-failed >>"$root/events"; return 127; }
      ;;
    child-grant-fail) : >"$dir/grant.new" ;;
    child-install-*) entry=install.sh action=reinstall ;;
  esac
  rc=0
  _m3_runtime_workers=none
  update_m3_runtime_child "$entry" "$action" || rc=$?
  [ "$rc" -ne 0 ] || fail 'runtime child returned zero on failure'
  case "$scenario" in
    child-launch)
      unset -f env
      [ ! -e "$root/actual-child.argv" ] || fail 'child ran after launch failure'
      printf '%s\n' 'PASS target child launch failure refused'
      ;;
    child-exec)
      [ -s "$root/actual-child.argv" ] || fail 'target child did not execute before its deliberate failure'
      [ -f "$dir/mervlan_boot.sh.setupenable" ] || fail 'grant missing after child execution failure'
      printf '%s\n' 'PASS target child execution failure refused after authenticated grant'
      ;;
    child-grant-fail)
      [ -f "$dir/grant.new" ] || fail 'grant publication obstruction disappeared'
      [ ! -e "$dir/mervlan_boot.sh.setupenable" ] || fail 'target grant published despite the obstruction'
      [ ! -e "$root/actual-child.argv" ] || fail 'child executed without published grant'
      printf '%s\n' 'PASS grant publication failure refused; child remained unadmitted'
      ;;
    child-install-settled)
      [ "$rc:$_m3_runtime_workers" = 76:settled ] || fail 'settled installer failure did not authorize Recovery'
      printf '%s\n' 'PASS installer EXIT handler reports settled failure'
      ;;
    child-install-unsettled)
      [ "$rc:$_m3_runtime_workers" = 2:uncertain ] || fail 'in-flight installer failure falsely authorized Recovery'
      printf '%s\n' 'PASS installer mutation failure remains unconfirmed'
      ;;
  esac
  exit 0
  ;;
esac

# Orchestration child substitute records execution order and gives the actual
# production coordinator explicit failing child results at each boundary.
update_m3_runtime_child() {
  printf '%s %s\n' "$1" "$2" >>"$root/events"
  case "$scenario:$1:$2" in
    install-fail:install.sh:reinstall) return 7 ;;
    hardware-fail:install.sh:reinstall) return 0 ;;
    setupenable-fail:functions/mervlan_boot.sh:setupenable) return 8 ;;
    boot-action-fail:functions/mervlan_boot.sh:disable) return 9 ;;
  esac
  if [ "$1:$2" = install.sh:reinstall ] && [ "$scenario" != hardware-fail ]; then
    printf '%s\n' hardware >"$dir/hardware.identity"
  fi
  return 0
}

sync() {
  if [ -f "$root/sync.count" ]; then count=$(wc -l <"$root/sync.count"); else count=0; fi
  count=$((count + 1))
  printf '%s\n' "$count" >"$root/sync.count"
  printf 'sync %s\n' "$count" >>"$root/events"
  [ "$scenario:$count" != fence-sync:1 ]
}
mkdir() {
  case "$scenario:$*" in
    fence-create:"$state/target-runtime.started.new."*) return 1 ;;
  esac
  for arg do
    if [ "$arg" = "$state/target-runtime.started" ] && [ "$scenario" = fence-create ]; then
      printf '%s\n' fence-mkdir-fail >>"$root/events"
      return 1
    fi
  done
  command mkdir "$@"
}

if [ "$scenario" = fence-create ] || [ "$scenario" = fence-sync ] ||
   [ "$scenario" = install-fail ] || [ "$scenario" = hardware-fail ] ||
   [ "$scenario" = setupenable-fail ] || [ "$scenario" = boot-action-fail ] ||
   [ "$scenario" = mac-active-fail ] || [ "$scenario" = mac-checkpoint-fail ] ||
   [ "$scenario" = verify-fail ]; then
  update_m3_activation_inventory=$(update_m3_target_inventory "$base" | sha256sum | awk '{print $1}')
  UPDATE_M3_ACTIVATION_INVENTORY=$update_m3_activation_inventory
  update_m3_sha256 "$BACKUP_DIR/tmp/mac_shield.db" >/dev/null || fail 'backup MAC identity unavailable'
  if [ "$scenario" = mac-active-fail ]; then
    cp() { return 1; }
  fi
  if [ "$scenario" = mac-checkpoint-fail ]; then
    mv() { [ "${3:-}" != "$MERV_MAC_DB_JFFS" ] || return 1; command mv "$@"; }
  fi
  rc=0
  update_m3_runtime_target || rc=$?
  [ "$rc" -ne 0 ] || fail 'failing runtime phase reported completion'
  [ -z "$UPDATE_M3_RUNTIME_COMPLETE" ] || fail 'failed runtime retained completion evidence'
  case "$scenario" in
    fence-create|fence-sync)
      ! grep -Eq '^(uninstall|install|functions/)' "$root/events" || fail 'target child ran before durable fence completed'
      ;;
    install-fail) ! grep -q '^functions/mervlan_boot.sh' "$root/events" || fail 'boot logic ran after installer failure' ;;
    hardware-fail) ! grep -q '^functions/mervlan_boot.sh' "$root/events" || fail 'boot logic ran after hardware evidence failure' ;;
    setupenable-fail) ! grep -q '^functions/mervlan_boot.sh disable' "$root/events" || fail 'boot action ran after setupenable failure' ;;
    boot-action-fail) grep -q '^functions/mervlan_boot.sh disable' "$root/events" || fail 'required boot action was not reached' ;;
    mac-active-fail|mac-checkpoint-fail) ! grep -q '^functions/mervlan_boot.sh' "$root/events" || fail 'boot logic ran after MAC restoration failure' ;;
    verify-fail) grep -q '^functions/mervlan_boot.sh disable' "$root/events" || fail 'runtime verification was not reached' ;;
  esac
  before=$(wc -l <"$root/events" | tr -d '[:space:]')
  retry_rc=0
  update_m3_runtime_target || retry_rc=$?
  [ "$retry_rc" -ne 0 ] || fail 'failed runtime target retried successfully'
  after=$(wc -l <"$root/events" | tr -d '[:space:]')
  [ "$before" = "$after" ] || fail 'failed target runtime made a speculative forward retry'
  case "$scenario" in
    fence-create) [ ! -e "$state/target-runtime.started" ] || fail 'failed fence creation left a visible fence';;
    fence-sync)
      [ -d "$state/target-runtime.started" ] && [ ! -L "$state/target-runtime.started" ] || fail 'sync failure lost the visible runtime fence'
      [ "$(cat "$root/sync.count")" = 2 ] || fail 'visible fence was not re-synced before rollback admission'
      [ "$(wc -l <"$root/rollback-attempts" | tr -d '[:space:]')" = 1 ] || fail 'eligible live Recovery was not attempted exactly once' ;;
  esac
  printf 'PASS %s refused with no false completion or forward retry\n' "$scenario"
  exit 0
fi

fail "unknown scenario $scenario"

#!/bin/sh
# Host-only authenticated target-runtime admission qualification.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
case ${1:-} in dash|busybox) shell=$1 ;; *) exit 2 ;; esac
fixture_mode=${2:-all}
case "$fixture_mode" in all|lean|readiness) ;; *) exit 2 ;; esac
root=$(mktemp -d /tmp/mervlan-m3-r3c-admission.XXXXXX)
private=$(mktemp -d "/tmp/mervlan-update-controller.$$.r3c.XXXXXX")
cleanup() {
  rc=$?
  rm -rf "$root" "$private"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
hash_file() { sha256sum "$1" | awk '{print $1}'; }

base=$root/base state=$root/state locks=$root/tmp/locks run=r3c-admission-$$
mkdir -p "$base/settings" "$base/functions" "$base/templates" "$base/www" "$state" "$locks" "$root/bin" "$private/target-runtime"
chmod 700 "$root" "$state" "$locks" "$private" "$private/target-runtime"
cp "$repo/settings/lib_identity.sh" "$repo/settings/lib_owner_lock.sh" \
  "$repo/settings/lib_update_state.sh" "$repo/settings/lib_json.sh" \
  "$repo/settings/var_settings.sh" "$repo/settings/log_settings.sh" \
  "$repo/settings/lib_radio.sh" "$repo/settings/lib_action_ack.sh" \
  "$repo/settings/lib_mervqt.sh" "$repo/settings/lib_settings_reconcile.sh" "$base/settings/"
cp "$repo/functions/hw_probe.sh" "$base/functions/hw_probe.sh"
chmod 755 "$base/functions/hw_probe.sh"
cp "$repo/uninstall.sh" "$base/uninstall.sh"
chmod 755 "$base/uninstall.sh"
cp "$repo/functions/update_mervlan.sh" "$private/controller.sh"
chmod 700 "$private/controller.sh"
cat "/proc/$$/cmdline" >"$private/target-runtime/controller.argv"

MERV_BASE=$base MERV_STATE_ROOT=$state MERV_UPDATE_JOURNAL=$state/update.journal
MERV_UPDATE_QUIESCE_FILE=$state/update.quiesce LOCKDIR=$locks
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$locks/mervlan_maintenance.lock
MERVLAN_RUNTIME_TMP_OVERRIDE=$root/tmp
TMP_DIR=$MERVLAN_RUNTIME_TMP_OVERRIDE
MERV_MAC_DB_ACTIVE=$root/runtime/mac_shield.active
MERV_MAC_DB_JFFS=$base/tmp/mac_shield.db
MERV_DHCP_HOLD_STATE_ROOT=$locks/dhcp_hold
MERV_DHCP_HOLD_LEGACY_MARKER=$locks/merv_dhcp_hold.active
UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
UPDATE_RUN_ID=$run UPDATE_M3_RUNTIME_BOOT=1
MERV_UPDATE_OWNER=1
export MERV_BASE MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
export LOCKDIR MERVLAN_MAINTENANCE_LOCK_OVERRIDE MERVLAN_RUNTIME_TMP_OVERRIDE
export MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS
export MERV_DHCP_HOLD_STATE_ROOT MERV_DHCP_HOLD_LEGACY_MARKER

. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
merv_owner_lock_acquire "$locks/mervlan_maintenance.lock" 0 0 m3-r3c || fail 'maintenance owner acquisition'
MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START
MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
merv_owner_lock_acquire "$locks/mervlan_action.lock" 0 0 m3-r3c-action || fail 'action barrier acquisition'
UPDATE_RC3_ACTION_BARRIER_START=$MERV_LOCK_START
UPDATE_RC3_ACTION_BARRIER_NONCE=$MERV_LOCK_NONCE
merv_owner_lock_acquire "$locks/mervlan_manager.lock" 0 0 m3-r3c-manager || fail 'manager barrier acquisition'
UPDATE_RC3_MANAGER_BARRIER_NONCE=$MERV_LOCK_NONCE
merv_owner_lock_acquire "$locks/vlan_event.lock" 0 0 m3-r3c-heal || fail 'Heal lock acquisition'
UPDATE_M3_RUNTIME_HEAL=$MERV_LOCK_NONCE
UPDATE_M3_REPAIR_ACTION_PID=$$
UPDATE_RC3_ACTION_BARRIER_PATH=$locks/mervlan_action.lock
UPDATE_RC3_MANAGER_BARRIER_PATH=$locks/mervlan_manager.lock
UPDATE_RC3_ACTION_BARRIER_MODE=self
UPDATE_RC3_MANAGER_BARRIER_OWNED=1
export UPDATE_M3_REPAIR_ACTION_PID UPDATE_RC3_ACTION_BARRIER_START UPDATE_RC3_ACTION_BARRIER_NONCE
export UPDATE_M3_RUNTIME_HEAL UPDATE_RC3_MANAGER_BARRIER_NONCE
export UPDATE_RC3_ACTION_BARRIER_PATH UPDATE_RC3_MANAGER_BARRIER_PATH
export UPDATE_RC3_ACTION_BARRIER_MODE UPDATE_RC3_MANAGER_BARRIER_OWNED

mkdir "$state/target-runtime.started"
chmod 700 "$state/target-runtime.started"
printf '%s\n' "$locks/vlan_event.lock" >"$private/target-runtime/heal-path"
printf '%s\n' "$locks/mervlan_action.lock" >"$private/target-runtime/action-path"
printf '%s\n' "$locks/mervlan_manager.lock" >"$private/target-runtime/manager-path"
tmp_base=$root/controller-work/updates.$$
mkdir -p "$tmp_base"
printf 'format=2\ncombined_run=%s\nstate=activation-started\ntmp_base=%s\narchive_sha256=%064d\nbackup_id=mervlan.backup.r3c.tar.gz\nbackup_sha256=%064d\nbackup_meta_sha256=%064d\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=1\n' \
  "$run" "$tmp_base" 1 2 3 "$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" >"$MERV_UPDATE_JOURNAL"
chmod 600 "$MERV_UPDATE_JOURNAL"
printf 'format=1\nrun_id=%s\ncreated_epoch=1\n' "$run" >"$MERV_UPDATE_QUIESCE_FILE"
chmod 600 "$MERV_UPDATE_QUIESCE_FILE"
merv_update_journal_state || fail 'synthetic format-2 journal did not parse'
[ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_RUN" = \
  "2:activation-started:1:$run" ] || fail 'synthetic journal has wrong state'

MERV_M3_RT_CONTROLLER=$private
_update_private_dir=$private
MERV_M3_RT_CONTROLLER_HASH=$(hash_file "$private/controller.sh")
MERV_M3_RT_DIR=$private/target-runtime
MERV_M3_RT_CODE=$MERV_M3_RT_DIR/code
MERV_M3_RT_CODE_HASH=
MERV_M3_RT_RUN=$run
MERV_M3_RT_BINDING=$MERV_UPDATE_COMBINED_BINDING
MERV_M3_RT_JOURNAL=$(hash_file "$MERV_UPDATE_JOURNAL")
MERV_M3_RT_QUIESCE=$(hash_file "$MERV_UPDATE_QUIESCE_FILE")
MERV_M3_RT_BOOT=1
MERV_M3_RT_ACTION_PID=$$
MERV_M3_RT_ACTION_START=$UPDATE_RC3_ACTION_BARRIER_START
MERV_M3_RT_ACTION_NONCE=$UPDATE_RC3_ACTION_BARRIER_NONCE
MERV_M3_RT_MANAGER_NONCE=$UPDATE_RC3_MANAGER_BARRIER_NONCE
MERV_M3_RT_HEAL_NONCE=$UPDATE_M3_RUNTIME_HEAL
UPDATE_M3_ACTIVATION_BINDING=$MERV_M3_RT_BINDING
UPDATE_M3_ACTIVATION_JOURNAL=$MERV_M3_RT_JOURNAL
UPDATE_M3_RUNTIME_QUIESCE=$MERV_M3_RT_QUIESCE
UPDATE_M3_BOOT_CONTROLLER_HASH=$MERV_M3_RT_CONTROLLER_HASH
export MERV_M3_RT_CONTROLLER MERV_M3_RT_CONTROLLER_HASH MERV_M3_RT_DIR
export MERV_M3_RT_RUN MERV_M3_RT_BINDING MERV_M3_RT_JOURNAL MERV_M3_RT_QUIESCE
export MERV_M3_RT_BOOT MERV_M3_RT_ACTION_PID MERV_M3_RT_ACTION_START MERV_M3_RT_ACTION_NONCE
export MERV_M3_RT_MANAGER_NONCE MERV_M3_RT_HEAL_NONCE

UPDATE_M3_SHA256_PROVIDER=sum
update_m3_sha256() { hash_file "$1"; }
update_path_absent_authoritative() {
  ls -ld "$1" >/dev/null 2>&1 && return 1
  [ ! -L "${1%/*}" ] && [ -d "${1%/*}" ] && [ -r "${1%/*}" ] && [ -x "${1%/*}" ]
}
update_m3_runtime_code_valid() {
  [ "$(hash_file "$MERV_M3_RT_DIR/code")" = "$UPDATE_M3_RUNTIME_CODE" ] || return 1
  while IFS=' ' read -r digest path; do
    [ "$(hash_file "$MERV_BASE/$path")" = "$digest" ] || return 1
  done <"$MERV_M3_RT_DIR/code"
}
update_m3_runtime_authority() {
  merv_update_owner_context_valid && merv_update_quiesce_active && merv_update_journal_state &&
  [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_RUN" = "2:activation-started:1:$UPDATE_RUN_ID" ] &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$UPDATE_M3_ACTIVATION_BINDING" ] &&
  [ "$(hash_file "$MERV_UPDATE_JOURNAL")" = "$UPDATE_M3_ACTIVATION_JOURNAL" ] &&
  [ "$(hash_file "$MERV_UPDATE_QUIESCE_FILE")" = "$UPDATE_M3_RUNTIME_QUIESCE" ] &&
  merv_owner_v2_matches "$UPDATE_RC3_ACTION_BARRIER_PATH" "$UPDATE_M3_REPAIR_ACTION_PID" \
    "$UPDATE_RC3_ACTION_BARRIER_START" "$UPDATE_RC3_ACTION_BARRIER_NONCE" /proc &&
  merv_owner_v2_matches "$UPDATE_RC3_MANAGER_BARRIER_PATH" "$$" \
    "$MERV_UPDATE_OWNER_START" "$UPDATE_RC3_MANAGER_BARRIER_NONCE" /proc &&
  merv_owner_v2_matches "$locks/vlan_event.lock" "$$" "$MERV_UPDATE_OWNER_START" "$UPDATE_M3_RUNTIME_HEAL" /proc &&
  [ -d "$state/target-runtime.started" ] && [ ! -L "$state/target-runtime.started" ]
}

sed -n '/^update_m3_sha256_init() {/,/^}/p; /^update_m3_repair_barriers_valid() {/,/^}/p; /^update_m3_runtime_child() {/,/^}/p' \
  "$repo/functions/update_mervlan.sh" >"$root/launcher-functions"
. "$root/launcher-functions"
update_m3_sha256_init || fail 'SHA-256 provider initialization'

cat >"$base/functions/mervlan_boot.sh" <<'BOOT'
#!/bin/sh
. "$MERV_BASE/settings/lib_identity.sh"
. "$MERV_BASE/settings/lib_owner_lock.sh"
. "$MERV_BASE/settings/lib_update_state.sh"
fault=$(cat "$MERV_M3_RT_DIR/fault" 2>/dev/null || printf direct)
grant="$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable"
case "$fault" in
  missing-grant) rm -f "$grant" ;;
  damaged-grant) printf 'damaged\n' >"$grant" ;;
  mismatched-grant) sed '1s/.*/999999/' "$grant" >"$grant.new" && mv "$grant.new" "$grant" ;;
  wrong-pid) MERV_M3_RT_CHILD_PID=999999; export MERV_M3_RT_CHILD_PID ;;
  wrong-start) MERV_M3_RT_CHILD_START=1; export MERV_M3_RT_CHILD_START ;;
  owner) printf 'format=2\npid=999999\nproc_start_time=1\nnonce=bad\ncreated_epoch=1\nheartbeat_epoch=1\n' >"$MERVLAN_MAINTENANCE_LOCK_OVERRIDE/owner" ;;
  journal) sed 's/^state=activation-started$/state=recovery-required/' "$MERV_UPDATE_JOURNAL" >"$MERV_UPDATE_JOURNAL.new" && mv "$MERV_UPDATE_JOURNAL.new" "$MERV_UPDATE_JOURNAL" ;;
  quiesce) sed 's/^run_id=.*/run_id=other-run/' "$MERV_UPDATE_QUIESCE_FILE" >"$MERV_UPDATE_QUIESCE_FILE.new" && mv "$MERV_UPDATE_QUIESCE_FILE.new" "$MERV_UPDATE_QUIESCE_FILE" ;;
  heal) printf 'format=2\npid=999999\nproc_start_time=1\nnonce=bad\ncreated_epoch=1\nheartbeat_epoch=1\n' >"$(cat "$MERV_M3_RT_DIR/heal-path")/owner" ;;
  action) printf 'format=2\npid=999999\nproc_start_time=1\nnonce=bad\ncreated_epoch=1\nheartbeat_epoch=1\n' >"$(cat "$MERV_M3_RT_DIR/action-path")/owner" ;;
  manager) printf 'format=2\npid=999999\nproc_start_time=1\nnonce=bad\ncreated_epoch=1\nheartbeat_epoch=1\n' >"$(cat "$MERV_M3_RT_DIR/manager-path")/owner" ;;
  fence) rmdir "$MERV_STATE_ROOT/target-runtime.started" ;;
esac
check() { merv_update_m3_target_context_valid functions/mervlan_boot.sh setupenable; }
case "$fault" in
  wrong-entry) if merv_update_m3_target_context_valid install.sh reinstall; then result=accepted; else result=refused; fi ;;
  wrong-arg) if merv_update_m3_target_context_valid functions/mervlan_boot.sh disable; then result=accepted; else result=refused; fi ;;
  descendant|cmdline)
    if ( check ); then result=accepted; else result=refused; fi ;;
  reuse)
    if ( check ); then exit 1; fi
    printf 'descendant-refused\n' >"$MERV_M3_RT_DIR/descendant"
    if check; then result=accepted; else result=refused; fi ;;
  *) if check; then result=accepted; else result=refused; fi ;;
esac
printf '%s\n' "$result" >"$MERV_M3_RT_DIR/result"
case "$fault:$result" in
  direct:accepted|reuse:accepted|*:refused) exit 0 ;;
  *) exit 1 ;;
esac
BOOT
chmod 755 "$base/functions/mervlan_boot.sh"

cat >"$base/install.sh" <<'INSTALL_HEAD'
#!/bin/sh
. "$MERV_BASE/settings/lib_identity.sh"
. "$MERV_BASE/settings/lib_owner_lock.sh"
. "$MERV_BASE/settings/lib_update_state.sh"
. "$MERV_BASE/settings/lib_json.sh"
INSTALL_HEAD
sed -n '/^install_external_owner_current() {/,/^}/p' "$repo/install.sh" >>"$base/install.sh"
sed -n '/^run_install_hardware_probe() {/,/^}/p' "$repo/install.sh" >>"$base/install.sh"
cat >>"$base/install.sh" <<'INSTALL_BODY'
MODE=reinstall TEST_RUN=0
SETTINGS_FILE=$MERV_BASE/settings/settings.json
TMP_DIR=$MERVLAN_RUNTIME_TMP_OVERRIDE
PUBLIC_DIR=$MERV_M3_RT_DIR/public
INSTALL_EXTERNAL_CAPTURED=0
nvram() { : >"$MERV_M3_RT_DIR/nvram-called"; return 0; }
install_external_owner_current || exit 1
printf 'projection-check-1\n' >>"$MERV_M3_RT_DIR/projection-checks"
run_install_hardware_probe && exit 1
[ -f "$MERV_M3_RT_DIR/nvram-called" ] || exit 1
printf 'hardware-probe-admitted\n' >"$MERV_M3_RT_DIR/probe-result"
install_external_owner_current || exit 1
printf 'projection-check-2\n' >>"$MERV_M3_RT_DIR/projection-checks"
install_external_owner_current || exit 1
printf 'projection-check-3\n' >>"$MERV_M3_RT_DIR/projection-checks"
printf 'accepted\n' >"$MERV_M3_RT_DIR/result"
exit 0
INSTALL_BODY
chmod 755 "$base/install.sh"
printf '{"General":{"BOOT_ENABLED":"1"},"Hardware":{}}\n' >"$base/settings/settings.json"

# Bind the actual launcher to a small source inventory. The admission helper
# itself is the production function and validates every live owner/barrier,
# journal/quiesce digest, process generation, command line, entrypoint and grant.
UPDATE_M3_RUNTIME_CODE=$MERV_M3_RT_DIR/code
printf public-asset >"$base/www/index.html"
(
  cd "$base"
  { find functions settings templates -type f -name '*.sh' -print; printf '%s\n' install.sh uninstall.sh www/index.html; } |
    LC_ALL=C sort | while IFS= read -r path; do
      path=${path#./}
      printf '%s %s\n' "$(hash_file "$base/$path")" "$path"
    done
) >"$MERV_M3_RT_DIR/code"
MERV_M3_RT_CODE=$(hash_file "$MERV_M3_RT_DIR/code")
UPDATE_M3_RUNTIME_CODE=$MERV_M3_RT_CODE
MERV_M3_RT_CONTROLLER_HASH=$(hash_file "$private/controller.sh")
UPDATE_M3_ACTIVATION_JOURNAL=$(hash_file "$MERV_UPDATE_JOURNAL")
UPDATE_M3_RUNTIME_QUIESCE=$(hash_file "$MERV_UPDATE_QUIESCE_FILE")
MERV_M3_RT_JOURNAL=$UPDATE_M3_ACTIVATION_JOURNAL
MERV_M3_RT_QUIESCE=$UPDATE_M3_RUNTIME_QUIESCE
MERV_M3_RT_BINDING=$MERV_UPDATE_COMBINED_BINDING
UPDATE_M3_ACTIVATION_BINDING=$MERV_M3_RT_BINDING
UPDATE_M3_ACTIVATION_JOURNAL=$MERV_M3_RT_JOURNAL
UPDATE_M3_RUNTIME_QUIESCE=$MERV_M3_RT_QUIESCE
MERV_M3_RT_ACTION_PID=$$
MERV_M3_RT_ACTION_START=$UPDATE_RC3_ACTION_BARRIER_START
MERV_M3_RT_ACTION_NONCE=$UPDATE_RC3_ACTION_BARRIER_NONCE
MERV_M3_RT_MANAGER_NONCE=$UPDATE_RC3_MANAGER_BARRIER_NONCE
MERV_M3_RT_HEAL_NONCE=$UPDATE_M3_RUNTIME_HEAL
MERV_M3_RT_ENTRY_HASH=$(hash_file "$base/functions/mervlan_boot.sh")
MERV_M3_RT_PROBE_HASH=$(hash_file "$base/functions/hw_probe.sh")
UPDATE_MAINTENANCE_LOCK=$MERVLAN_MAINTENANCE_LOCK_OVERRIDE
export MERV_M3_RT_CONTROLLER_HASH MERV_M3_RT_CODE MERV_M3_RT_JOURNAL MERV_M3_RT_QUIESCE
export MERV_M3_RT_BINDING MERV_M3_RT_ACTION_PID MERV_M3_RT_ACTION_START MERV_M3_RT_ACTION_NONCE
export MERV_M3_RT_MANAGER_NONCE MERV_M3_RT_HEAL_NONCE MERV_M3_RT_ENTRY_HASH MERV_M3_RT_PROBE_HASH

save_authority() {
  cp "$MERV_UPDATE_JOURNAL" "$root/journal.saved"
  cp "$MERV_UPDATE_QUIESCE_FILE" "$root/quiesce.saved"
  cp "$locks/mervlan_maintenance.lock/owner" "$root/maintenance.owner"
  cp "$locks/mervlan_action.lock/owner" "$root/action.owner"
  cp "$locks/mervlan_manager.lock/owner" "$root/manager.owner"
  cp "$locks/vlan_event.lock/owner" "$root/heal.owner"
}
restore_authority() {
  cp "$root/journal.saved" "$MERV_UPDATE_JOURNAL"
  cp "$root/quiesce.saved" "$MERV_UPDATE_QUIESCE_FILE"
  cp "$root/maintenance.owner" "$locks/mervlan_maintenance.lock/owner"
  cp "$root/action.owner" "$locks/mervlan_action.lock/owner"
  cp "$root/manager.owner" "$locks/mervlan_manager.lock/owner"
  cp "$root/heal.owner" "$locks/vlan_event.lock/owner"
  [ -d "$state/target-runtime.started" ] || mkdir "$state/target-runtime.started"
  chmod 700 "$state/target-runtime.started"
  UPDATE_M3_ACTIVATION_JOURNAL=$(hash_file "$MERV_UPDATE_JOURNAL")
  UPDATE_M3_RUNTIME_QUIESCE=$(hash_file "$MERV_UPDATE_QUIESCE_FILE")
  MERV_M3_RT_JOURNAL=$UPDATE_M3_ACTIVATION_JOURNAL
  MERV_M3_RT_QUIESCE=$UPDATE_M3_RUNTIME_QUIESCE
}
run_direct_case() {
  name=$1 expected=$2 rc=0
  rm -f "$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable" "$MERV_M3_RT_DIR/result" \
    "$MERV_M3_RT_DIR/descendant" "$MERV_M3_RT_DIR/fault"
  printf '%s\n' "$name" >"$MERV_M3_RT_DIR/fault"
  update_m3_runtime_authority || fail "synthetic authority is invalid before $name"
  update_m3_runtime_code_valid || fail "synthetic code inventory is invalid before $name"
  merv_update_combined_owner_valid "$UPDATE_RUN_ID" || fail "combined owner invalid before $name"
  update_m3_repair_barriers_valid || fail "barriers invalid before $name"
  update_m3_runtime_child functions/mervlan_boot.sh setupenable || rc=$?
  [ "$(cat "$MERV_M3_RT_DIR/result" 2>/dev/null || printf absent)" = "$expected" ] ||
    fail "admission case $name: helper did not report $expected (launcher rc=$rc)"
  case "$name" in owner|journal|quiesce|heal|action|manager|fence) [ "$rc" -ne 0 ] || fail "authority invalidation $name survived launcher revalidation" ;; *) [ "$rc" -eq 0 ] || fail "expected helper refusal was not isolated for $name" ;; esac
  [ "$name" != reuse ] || [ "$(cat "$MERV_M3_RT_DIR/descendant")" = descendant-refused ] || fail 'unrelated descendant was admitted'
  rm -f "$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable"
  restore_authority
}

save_authority
readiness_assertion() {
  # This assertion targets only stale in-memory completion after the final
  # authority recheck. Earlier predicates are arranged as authenticated
  # fixture positives so the deliberate refusal is the final authority test.
  printf '%s\n' hardware >"$MERV_M3_RT_DIR/hardware.identity"
  UPDATE_M3_ACTIVATION_BINDING=binding UPDATE_M3_ACTIVATION_JOURNAL=journal
  UPDATE_M3_RUNTIME_CODE=code UPDATE_M3_RUNTIME_HARDWARE=$(hash_file "$MERV_M3_RT_DIR/hardware.identity")
  UPDATE_M3_RUNTIME_BOOT=1 UPDATE_M3_RUNTIME_TRUST=fixture-trust
  UPDATE_M3_RUNTIME_COMPLETE="binding|journal|code|$UPDATE_M3_RUNTIME_HARDWARE|1"
  update_m3_activation_installed_valid() { return 0; }
  update_m3_runtime_fence_matches() { return 0; }
  update_m3_target_trust_identity() { printf '%s\n' fixture-trust; }
  update_m3_runtime_mac_valid() { return 0; }
  update_m3_activation_authority() { return 1; }
  if update_m3_target_runtime_ready; then fail 'failed completion recheck reported ready'; fi
  [ -z "$UPDATE_M3_RUNTIME_COMPLETE" ] || fail 'failed completion recheck retained readiness'
  printf '%s\n' 'PASS failed final authority recheck clears in-memory readiness'
}
if [ "$fixture_mode" = readiness ]; then
  sed -n '/^update_m3_target_runtime_ready() {$/,/^}$/p' \
    "$repo/functions/update_mervlan.sh" >"$root/runtime-ready-function"
  . "$root/runtime-ready-function"
  readiness_assertion
  exit 0
fi
if [ "$fixture_mode" = lean ]; then
  reject_runtime_input() {
    entry=$1 arg=$2 rc=0
    rm -f "$MERV_M3_RT_DIR/${entry##*/}.$arg" "$MERV_M3_RT_DIR/result"
    update_m3_runtime_child "$entry" "$arg" || rc=$?
    [ "$rc" -ne 0 ] && [ ! -s "$MERV_M3_RT_DIR/result" ] || fail "changed input was executed: $entry $arg rc=$rc"
  }
  cp "$base/settings/lib_update_state.sh" "$root/state-library.saved"
  printf '# modified dependency\n' >>"$base/settings/lib_update_state.sh"
  reject_runtime_input functions/mervlan_boot.sh setupenable
  mv "$root/state-library.saved" "$base/settings/lib_update_state.sh"
  cp "$base/www/index.html" "$root/public-asset.saved"
  printf '# modified public asset\n' >>"$base/www/index.html"
  reject_runtime_input install.sh reinstall
  mv "$root/public-asset.saved" "$base/www/index.html"
  printf '#!/bin/sh\nexit 0\n' >"$base/functions/optional.sh"
  chmod 755 "$base/functions/optional.sh"
  reject_runtime_input functions/mervlan_boot.sh setupenable
  rm -f "$base/functions/optional.sh"
  printf '%s\n' 'PASS changed required shell dependency, public asset and added optional shell input refused before child execution'
  for case_name in owner journal action fence; do run_direct_case "$case_name" refused; done
  printf '%s\n' 'PASS lost owner, journal authority, action barrier and runtime fence refused handoff'
  exit 0
fi

if [ "${M3_R3C_STALE_REPLAY_ONLY:-0}" = 1 ]; then
  # Keep the authenticated grant from the successful child after wait returns,
  # then replay it from a new direct child with the old PID/start tuple.
  # The live owner and all other authority remain valid, so refusal must come
  # from binding the grant to the exited process generation.
  rm -f "$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable" "$MERV_M3_RT_DIR/result" \
    "$MERV_M3_RT_DIR/fault"
  printf '%s\n' direct >"$MERV_M3_RT_DIR/fault"
  update_m3_runtime_child functions/mervlan_boot.sh setupenable || fail 'authorized child did not complete before stale-grant replay'
  IFS= read -r MERV_M3_RT_CHILD_PID <"$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable" || fail 'grant PID missing after child exit'
  MERV_M3_RT_CHILD_START=$(sed -n '2p' "$MERV_M3_RT_DIR/mervlan_boot.sh.setupenable") || fail 'grant start generation missing after child exit'
  export MERV_M3_RT_CHILD_PID MERV_M3_RT_CHILD_START
  [ -n "$MERV_M3_RT_CHILD_PID" ] && [ -n "$MERV_M3_RT_CHILD_START" ] || fail 'stale grant identity was incomplete'
  printf '%s\n' stale-replay >"$MERV_M3_RT_DIR/fault"
  /bin/sh "$base/functions/mervlan_boot.sh" setupenable || fail 'stale-grant replay child failed unexpectedly'
  [ "$(cat "$MERV_M3_RT_DIR/result")" = refused ] || fail 'exited child grant was replayed by a later process'
  printf '%s\n' 'PASS stale grant refused after authorized child exit'
  exit 0
fi
run_direct_case direct accepted
for case_name in missing-grant damaged-grant mismatched-grant wrong-pid wrong-start wrong-entry wrong-arg descendant cmdline; do
  run_direct_case "$case_name" refused
done
run_direct_case reuse accepted
for case_name in owner journal quiesce heal action manager fence; do
  run_direct_case "$case_name" refused
done

# Exercise the actual installer owner checker and run_install_hardware_probe
# with the actual hw_probe.sh sourced in its isolated subprocess. The synthetic
# nvram returns an empty product id, so the probe must stop before device writes;
# reaching nvram proves the sourced subprocess passed the authenticated probe grant.
rm -f "$MERV_M3_RT_DIR/install.sh.reinstall" "$MERV_M3_RT_DIR/result" \
  "$MERV_M3_RT_DIR/projection-checks" "$MERV_M3_RT_DIR/probe-result" "$MERV_M3_RT_DIR/nvram-called"
MERV_M3_RT_ENTRY_HASH=$(hash_file "$base/install.sh")
export MERV_M3_RT_ENTRY_HASH
installer_rc=0
update_m3_runtime_child install.sh reinstall || installer_rc=$?
[ "$installer_rc" -eq 0 ] || fail "installer sourced-probe admission launcher (rc=$installer_rc)"
[ "$(cat "$MERV_M3_RT_DIR/result")" = accepted ] || fail 'installer authority checks did not pass'
[ "$(cat "$MERV_M3_RT_DIR/probe-result")" = hardware-probe-admitted ] || fail 'actual sourced hardware probe did not reach firmware probe'
[ "$(wc -l <"$MERV_M3_RT_DIR/projection-checks" | tr -d '[:space:]')" = 3 ] || fail 'installer projection authority was not rechecked three times'
[ -f "$MERV_M3_RT_DIR/nvram-called" ] || fail 'actual sourced hardware probe did not reach firmware probe'
printf '%s\n' 'PASS actual installer projection checks and sourced hardware-probe subprocess admission'

# Ordinary format-2 mutation stays fenced even while the private target grant
# is valid; the target grant is not an Update or maintenance delegation.
merv_update_mutation_blocked || fail 'format-2 ordinary mutation fence was weakened'
if merv_maintenance_direct_admit; then fail 'maintenance direct admission bypassed the live owner'; fi
printf '%s\n' 'PASS ordinary format-2 mutation and maintenance-delegation fences remain closed'

# The production readiness helper must clear stale in-memory success after a
# failed final authority recheck.
sed -n '/^update_m3_target_runtime_ready() {/,/^}/p' \
  "$repo/functions/update_mervlan.sh" >"$root/runtime-ready-function"
. "$root/runtime-ready-function"
readiness_assertion

printf 'PASS %s target-runtime admission with real process generations, owner records, journal, quiesce and grants\n' "$1"

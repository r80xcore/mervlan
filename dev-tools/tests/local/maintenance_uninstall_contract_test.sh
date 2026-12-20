#!/bin/sh
# GROUP=INSTALL CORE
# COLLISION=8
# Focused R5 maintenance admission and full-uninstall ordering contracts.
# Uses only an isolated owner record; no router, node, or live addon paths.

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
BASE_DIR=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
TEST_ROOT="/tmp/mervlan_tmp/selftest.maintenance.$$"
umask 077
mkdir -p "$TEST_ROOT/state" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

export MERV_BASE="$BASE_DIR"
export MERV_STATE_ROOT="$TEST_ROOT/state"
export MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
export MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
export MERV_UPDATE_MAINTENANCE_LOCK="$TEST_ROOT/maintenance.lock"

. "$BASE_DIR/settings/var_settings.sh" || fail load-settings
. "$BASE_DIR/settings/lib_update_state.sh" || fail load-maintenance

merv_maintenance_direct_admit || fail standalone-admission
[ "${MERV_MAINTENANCE_ENTRY_OWNED:-0}" = "1" ] || fail standalone-owner
merv_maintenance_direct_release || fail standalone-release
[ "$(merv_owner_lock_state "$MERV_UPDATE_MAINTENANCE_LOCK")" = "absent" ] || fail owner-leaked
pass standalone-admission-and-release

# Direct maintenance admission must not claim a new owner over a live or
# malformed Update transaction.  Rejection also has to release the owner it
# briefly acquired, while preserving the durable evidence for recovery.
merv_update_journal_write run-direct extracting refs/heads/test 0 0 1 0 0 direct || fail direct-journal-write
merv_update_quiesce_begin run-direct || fail direct-quiesce-write
if merv_maintenance_direct_admit; then fail direct-active-state-bypass; fi
[ "$(merv_owner_lock_state "$MERV_UPDATE_MAINTENANCE_LOCK")" = "absent" ] || fail direct-active-owner-leaked
[ "$(merv_update_quiesce_state >/dev/null 2>&1; printf '%s' "$MERV_UPDATE_QUIESCE_STATE")" = active ] || fail direct-quiesce-disappeared
[ "$(merv_update_journal_state >/dev/null 2>&1; printf '%s' "$MERV_UPDATE_JOURNAL_STATE")" = active ] || fail direct-journal-disappeared
merv_update_quiesce_clear || fail direct-quiesce-clear
if merv_maintenance_direct_admit; then fail direct-journal-active-bypass; fi
[ "$(merv_owner_lock_state "$MERV_UPDATE_MAINTENANCE_LOCK")" = "absent" ] || fail direct-journal-owner-leaked
merv_update_journal_clear || fail direct-journal-clear
printf 'malformed\n' > "$MERV_UPDATE_JOURNAL" || fail direct-malformed-journal-write
if merv_maintenance_direct_admit; then fail direct-malformed-journal-bypass; fi
[ "$(merv_owner_lock_state "$MERV_UPDATE_MAINTENANCE_LOCK")" = "absent" ] || fail direct-malformed-owner-leaked
rm -f "$MERV_UPDATE_JOURNAL"
printf 'format=1\nrun_id=broken\n' > "$MERV_UPDATE_QUIESCE_FILE" || fail direct-malformed-quiesce-write
if merv_maintenance_direct_admit; then fail direct-malformed-quiesce-bypass; fi
[ "$(merv_owner_lock_state "$MERV_UPDATE_MAINTENANCE_LOCK")" = "absent" ] || fail direct-malformed-quiesce-owner-leaked
rm -f "$MERV_UPDATE_QUIESCE_FILE"
pass direct-admission-update-state-gate

# A bare Boolean update hint cannot bypass a live owner.
merv_owner_lock_acquire "$MERV_UPDATE_MAINTENANCE_LOCK" 60 1 maintenance-test || fail owner-acquire
MERV_UPDATE_OWNER=1
unset MERV_MAINTENANCE_DELEGATION_KIND MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
if merv_maintenance_delegation_valid; then fail bare-update-bypass; fi
pass bare-update-bypass-rejected

# Exact backup delegation is accepted only while the canonical owner is live.
MERV_MAINTENANCE_DELEGATED=1
MERV_MAINTENANCE_DELEGATION_KIND=backup
MERV_BACKUP_DELEGATION=1
MERV_MAINTENANCE_OWNER_PID="$$"
MERV_MAINTENANCE_OWNER_START="$MERV_LOCK_START"
MERV_MAINTENANCE_OWNER_NONCE="$MERV_LOCK_NONCE"
export MERV_MAINTENANCE_DELEGATED MERV_MAINTENANCE_DELEGATION_KIND \
  MERV_BACKUP_DELEGATION MERV_MAINTENANCE_OWNER_PID \
  MERV_MAINTENANCE_OWNER_START MERV_MAINTENANCE_OWNER_NONCE
merv_maintenance_delegation_valid || fail exact-backup-delegation
sh -c '. "$MERV_BASE/settings/lib_update_state.sh"; merv_maintenance_delegation_valid' || fail delegated-child-context
MERV_MAINTENANCE_SYNC=1
export MERV_MAINTENANCE_SYNC
merv_maintenance_sync_context_valid || fail backup-sync-delegation
sh -c '. "$MERV_BASE/settings/lib_update_state.sh"; merv_maintenance_sync_context_valid' || fail delegated-child-sync-context
MERV_MAINTENANCE_OWNER_NONCE=forged
if merv_maintenance_delegation_valid; then fail forged-delegation; fi
if merv_maintenance_sync_context_valid; then fail forged-sync-delegation; fi
MERV_MAINTENANCE_OWNER_NONCE="$MERV_LOCK_NONCE"
merv_maintenance_sync_context_valid || fail restored-sync-delegation
merv_owner_lock_release "$MERV_UPDATE_MAINTENANCE_LOCK" "$MERV_LOCK_NONCE" || fail owner-release
if merv_maintenance_delegation_valid; then fail stale-delegation; fi
if merv_maintenance_sync_context_valid; then fail stale-sync-delegation; fi
unset MERV_MAINTENANCE_SYNC
pass exact-live-delegation-and-forgery-rejection

_sync_gate_count=$(grep -c 'merv_maintenance_sync_context_valid' "$BASE_DIR/functions/sync_nodes.sh")
[ "$_sync_gate_count" -ge 2 ] || fail sync-node-gates-use-authenticated-delegation
pass sync-node-gates-use-authenticated-delegation

# Update delegation requires both the authenticated owner and durable
# journal/quiesce state; the owner tuple alone is insufficient.
merv_owner_lock_acquire "$MERV_UPDATE_MAINTENANCE_LOCK" 60 1 update-test || fail update-owner-acquire
MERV_UPDATE_OWNER=1
MERV_UPDATE_OWNER_PID="$$"
MERV_UPDATE_OWNER_START="$MERV_LOCK_START"
MERV_UPDATE_OWNER_NONCE="$MERV_LOCK_NONCE"
MERV_MAINTENANCE_DELEGATION_KIND=update
if merv_maintenance_delegation_valid; then fail update-without-quiesce; fi
merv_update_journal_write run-r5 extracting refs/heads/test 0 0 1 0 0 r5 || fail journal-write
merv_update_quiesce_begin run-r5 || fail quiesce-write
merv_maintenance_delegation_valid || fail update-delegation
MERV_MAINTENANCE_SYNC=1
export MERV_MAINTENANCE_SYNC
merv_maintenance_sync_context_valid || fail update-sync-delegation

# A v0.53.26 Update parent has no delegation-kind marker, but after the target
# tree is activated it still owns the live canonical record and the matching
# durable journal/quiesce state.  Only that narrow public-refresh handoff is
# accepted; the normal new-parent delegation remains unchanged.
unset MERV_MAINTENANCE_DELEGATION_KIND
merv_update_journal_write run-legacy activated refs/heads/test 0 0 1 1 0 legacy || fail legacy-journal-write
merv_update_quiesce_begin run-legacy || fail legacy-quiesce-write
merv_update_legacy_reinstall_context_valid || fail legacy-reinstall-context
MERV_MAINTENANCE_DELEGATION_KIND=update
merv_maintenance_delegation_valid || fail normal-update-delegation
unset MERV_MAINTENANCE_DELEGATION_KIND

# A stale/mismatched durable marker or forged owner tuple cannot bridge the
# handoff, even while the process that owns the lock is still alive.
merv_update_quiesce_begin stale-run || fail stale-quiesce-write
if merv_update_legacy_reinstall_context_valid; then fail stale-quiesce-accepted; fi
merv_update_quiesce_begin run-legacy || fail legacy-quiesce-restore
MERV_UPDATE_OWNER_NONCE=forged
if merv_update_legacy_reinstall_context_valid; then fail forged-legacy-context; fi
MERV_UPDATE_OWNER_NONCE="$MERV_LOCK_NONCE"
merv_owner_lock_release "$MERV_UPDATE_MAINTENANCE_LOCK" "$MERV_LOCK_NONCE" || fail update-owner-release
if merv_update_legacy_reinstall_context_valid; then fail stale-owner-accepted; fi
pass update-journal-and-quiesce-required

# The compatibility bridge is source-guarded to the public/runtime reinstall
# modes in both entry points; no full uninstall path may inherit it.
grep -Fq 'if [ "$MODE" = "reinstall" ]' "$BASE_DIR/install.sh" || fail install-reinstall-guard
grep -Fq 'if [ "$ACTION" = "reinstall" ]' "$BASE_DIR/uninstall.sh" || fail uninstall-reinstall-guard
pass legacy-bridge-reinstall-only

# Static uninstall ordering: two complete preflights precede remote deletion,
# and local full-tree removal appears only after the remote operation.
UNINSTALL="$BASE_DIR/uninstall.sh"
preflight_count=$(grep -c 'preflight_full_uninstall_nodes' "$UNINSTALL")
[ "$preflight_count" -ge 3 ] || fail second-preflight-contract
remote_line=$(grep -n 'remove_nodes_full_install; then' "$UNINSTALL" | cut -d: -f1 | head -n 1)
local_line=$(grep -n 'rm -rf /jffs/addons/mervlan' "$UNINSTALL" | tail -n 1 | cut -d: -f1)
[ -n "$remote_line" ] && [ -n "$local_line" ] && [ "$remote_line" -lt "$local_line" ] || fail remote-before-local
grep -Fq 'local control plane, settings, and trust were retained' "$UNINSTALL" || fail partial-failure-message
pass full-uninstall-preflight-and-recovery-order

# Exercise both local teardown blocks with private hook files and a boot helper
# stand-in. The UI cleanup and file-removal phases are outside this fixture.
HOOK_FLOW="$TEST_ROOT/uninstall-hooks.sh"
sed -n '/^# Reinstall is an internal public\/runtime/,/^# ====/{ /^# ====/!p; }
        /^# Remove service-event and addon hooks/,/^####/{ /^####/!p; }' "$UNINSTALL" |
    sed -e 's|/jffs/scripts/|$HOOK_CASE/scripts/|g' \
        -e 's/BOOT_SCRIPT/HOOK_BOOT_SCRIPT/g' -e 's/SETTINGS_FILE/HOOK_SETTINGS_FILE/g' \
        -e 's/TMPDIR/HOOK_CASE/g' > "$HOOK_FLOW"
grep -Fq 'UNINSTALL_HOOKS_OK=1' "$HOOK_FLOW" || fail uninstall-hook-flow-extraction

check_local_uninstall() (
  local action="$1" nodes="$2" keys="$3" fault="$4" expected_calls="$5"
  HOOK_CASE="$TEST_ROOT/hooks-$action-$nodes-$keys-$fault"
  mkdir -p "$HOOK_CASE/scripts" || exit 1
  MERV_BASE="$HOOK_CASE/addon"
  HOOK_SETTINGS_FILE="$HOOK_CASE/settings.json"
  HOOK_BOOT_SCRIPT="$HOOK_CASE/boot.sh"
  LOGTAG=test
  export HOOK_CASE MERV_BASE HOOK_SETTINGS_FILE fault
  unset MERV_SKIP_NODE_SYNC
  printf '{ "BOOT_ENABLED": "1" }\n' > "$HOOK_SETTINGS_FILE"
  printf '%s\n' 'unrelated service hook' "$MERV_BASE/functions/service-event-handler.sh" > "$HOOK_CASE/scripts/service-event"
  printf '%s\n' 'unrelated boot hook' "$MERV_BASE/functions/mervlan_boot_wrap.sh manager" \
    "$MERV_BASE/functions/mervlan_boot_wrap.sh install" > "$HOOK_CASE/scripts/services-start"
  : > "$HOOK_CASE/calls"
  cat > "$HOOK_BOOT_SCRIPT" <<'BOOT'
#!/bin/sh
printf '%s:%s\n' "$1" "${MERV_SKIP_NODE_SYNC:-0}" >> "$HOOK_CASE/calls"
case "$1" in
  disable)
    if [ "$fault" = preflight ] && [ "${MERV_SKIP_NODE_SYNC:-0}" = "0" ]; then exit 1; fi
    [ "$fault" != boot-state ] || exit 0
    printf '{ "BOOT_ENABLED": "0" }\n' > "$HOOK_SETTINGS_FILE"
    [ "$fault" = manager ] || sed -i '/mervlan_boot_wrap.sh manager/d' "$HOOK_CASE/scripts/services-start"
    ;;
  setupdisable)
    sed -i '/service-event-handler.sh/d' "$HOOK_CASE/scripts/service-event"
    [ "$fault" = addon ] || sed -i '/mervlan_boot_wrap.sh install/d' "$HOOK_CASE/scripts/services-start"
    ;;
esac
BOOT
  ACTION="$action"
  has_configured_nodes() { [ "$nodes" = "1" ]; }
  ssh_keys_effectively_installed() { [ "$keys" = "1" ]; }
  list_configured_nodes() { printf '%s\n' '192.0.2.10'; }
  logger() { :; }
  if ( . "$HOOK_FLOW" ) > "$HOOK_CASE/output" 2>&1; then
    case "$fault" in manager|addon|boot-state) fail "uninstall accepted $fault residue" ;; esac
  else
    case "$fault" in manager|addon|boot-state) ;; *) cat "$HOOK_CASE/output"; fail "uninstall failed: $action/$fault" ;; esac
  fi
  [ "$(paste -sd ' ' "$HOOK_CASE/calls")" = "$expected_calls" ] ||
    fail "unexpected boot helper calls: $action/$nodes/$keys/$fault"
  if [ "$action" = reinstall ]; then
    grep -Fq '"BOOT_ENABLED": "1"' "$HOOK_SETTINGS_FILE" &&
      grep -Fq 'mervlan_boot_wrap.sh manager' "$HOOK_CASE/scripts/services-start" ||
      fail 'reinstall changed boot state or hooks'
  elif [ "$fault" = none ] || [ "$fault" = preflight ]; then
    grep -Fq '"BOOT_ENABLED": "0"' "$HOOK_SETTINGS_FILE" &&
      [ "$(cat "$HOOK_CASE/scripts/services-start")" = 'unrelated boot hook' ] &&
      [ "$(cat "$HOOK_CASE/scripts/service-event")" = 'unrelated service hook' ] ||
      fail "uninstall did not remove only MerVLAN hooks: $action/$fault"
  fi
)

check_local_uninstall standard 0 0 none 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall full 0 0 none 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall standard 1 0 none 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall full 1 1 none 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall standard 1 1 none 'crondisable:0 disable:0 setupdisable:1 nodedisable:0'
check_local_uninstall standard 1 1 preflight 'crondisable:0 disable:0 disable:1 setupdisable:1 nodedisable:0'
check_local_uninstall standard 0 0 manager 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall full 0 0 addon 'crondisable:0 disable:1 setupdisable:1'
check_local_uninstall standard 0 0 boot-state 'crondisable:0 disable:1'
check_local_uninstall reinstall 1 1 none ''
pass local-uninstall-hooks-independent-of-node-access

# Existing installations can have a configured node that predates persisted
# AUTO_NODE<n>_MAC.  Full uninstall must pass that explicit legacy `none`
# identity to the same strict endpoint-bound SSH preflight, not fail before
# the verifier gets a chance to authenticate it.
PREFLIGHT_HELPER="$TEST_ROOT/uninstall-preflight.sh"
sed -n '/^preflight_full_uninstall_nodes() {/,/^}/p' "$UNINSTALL" > "$PREFLIGHT_HELPER" || fail preflight-extract
[ -s "$PREFLIGHT_HELPER" ] || fail preflight-helper-empty
if TEST_ROOT="$TEST_ROOT" PREFLIGHT_HELPER="$PREFLIGHT_HELPER" sh -c '
  ACTION=full
  TMPDIR="$TEST_ROOT/tmp"
  SETTINGS_FILE="$TEST_ROOT/settings.json"
  LOGTAG=test
  mkdir -p "$TMPDIR" || exit 1
  merv_node_list() { printf "%s\\n" "1 192.0.2.10"; }
  json_get_flag() { printf "%s" ""; }
  get_node_ssh_port() { printf "%s\\n" 22; }
  logger() { :; }
  merv_ssh_preflight_node_set() { cat "$1" > "$TEST_ROOT/preflight.tsv"; return 0; }
  . "$PREFLIGHT_HELPER" || exit 2
  preflight_full_uninstall_nodes || exit 3
  [ "$(cat "$TEST_ROOT/preflight.tsv")" = "1 192.0.2.10 none" ]
'; then :; else fail full-uninstall-legacy-node-preflight; fi
pass full-uninstall-legacy-node-preflight

# Full node cleanup must leave no node-local MerVLAN control-plane directories,
# remove only MerVLAN metadata, and disable node hooks before its runtime is
# erased.  Capture the authenticated remote command through the real helper.
REMOTE_HELPER="$TEST_ROOT/remove-nodes.sh"
sed -n '/^remove_nodes_full_install() {/,/^}/p' "$UNINSTALL" > "$REMOTE_HELPER" || fail remove-nodes-extract
[ -s "$REMOTE_HELPER" ] || fail remove-nodes-helper-empty
if TEST_ROOT="$TEST_ROOT" REMOTE_HELPER="$REMOTE_HELPER" sh -c '
  SSH_KEY="$TEST_ROOT/router-node-key"
  FULL_DELETE_BACKUPS=1
  printf x > "$SSH_KEY" || exit 1
  merv_node_list() { printf "%s\\n" "1 192.0.2.10"; }
  logger() { :; }
  merv_ssh_exec() { printf "%s" "$3" > "$TEST_ROOT/remote-cleanup.sh"; return 0; }
  . "$REMOTE_HELPER" || exit 2
  remove_nodes_full_install || exit 3
'; then :; else fail full-uninstall-node-cleanup-command; fi
grep -Fq 'MERV_NODE_CONTEXT=1; export MERV_NODE_CONTEXT;' "$TEST_ROOT/remote-cleanup.sh" || fail full-uninstall-node-cleanup-local-context
for cleanup_path in \
  '/jffs/addons/mervlan' \
  '/tmp/mervlan_tmp' \
  '/www/user/mervlan' \
  '/www/user/merlin_vlan_manager' \
  '/jffs/addons/mervlan_state' \
  '/jffs/addons/mervlan_backups'; do
  grep -Fq "$cleanup_path" "$TEST_ROOT/remote-cleanup.sh" || fail "node-cleanup-path-missing:$cleanup_path"
done
grep -Fq 'mervlan_boot.sh nodedisable' "$TEST_ROOT/remote-cleanup.sh" || fail node-hook-cleanup-missing
grep -Fq 'mervlan_version' "$TEST_ROOT/remote-cleanup.sh" || fail node-metadata-cleanup-missing
pass full-uninstall-node-cleanup-command

printf 'MAINTENANCE_UNINSTALL_CONTRACT_OK\n'

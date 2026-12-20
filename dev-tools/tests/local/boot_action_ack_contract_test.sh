#!/bin/sh
# GROUP=BOOT WEBUI
# COLLISION=8
# Run the boot entry point and real acknowledgement writer in private state.
set -eu

REPO=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
WORK=$(mktemp -d /tmp/mervlan-boot-ack.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
trap 'exit 1' HUP INT TERM
export WORK
export MERV_BASE="$WORK/base" LOCKDIR="$WORK/locks" MERV_STATE_ROOT="$WORK/state"
export PUBLIC_MERV_BASE="$WORK/public" TMPDIR="$WORK/tmp"
export MERV_ACTION_LOCK_PATH="$LOCKDIR/mervlan_action.lock"
export ACK_LOG="$WORK/log"
mkdir -p "$MERV_BASE/settings" "$LOCKDIR" "$TMPDIR" "$MERV_STATE_ROOT" "$WORK/bin"
ln -s "$(readlink "/proc/$$/exe")" "$WORK/bin/sh"
export PATH="$WORK/bin:$PATH"

fail() { printf 'FAIL: %s\n' "$*" >&2; cat "$ACK_LOG" >&2; exit 1; }
for lib in json identity owner_lock action_lock update_state node_reconcile action_ack; do
  ln -s "$REPO/settings/lib_$lib.sh" "$MERV_BASE/settings/lib_$lib.sh"
done
cp "$REPO/functions/mervlan_boot.sh" "$WORK/boot.sh"
cat > "$MERV_BASE/settings/var_settings.sh" <<'STUB'
VAR_SETTINGS_LOADED=1
SETTINGS_FILE="$WORK/settings.json"
SCRIPTS_DIR="$WORK/obstruction/child"
SERVICES_START="$WORK/services-start"
TEMPLATE_LIB="$WORK/templates"
TEMPLATE_SERVICES=services-start
MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
merv_has() { return 1; }
STUB
cat > "$MERV_BASE/settings/log_settings.sh" <<'STUB'
LOG_SETTINGS_LOADED=1
info() { :; }
warn() { printf 'warn: %s\n' "$*" >>"$ACK_LOG"; }
error() { printf 'error: %s\n' "$*" >>"$ACK_LOG"; }
STUB
printf '%s\n' 'tpl_path() { return 1; }' > "$WORK/templates"
printf '%s\n' 'LIB_MERVQT_LOADED=1' > "$MERV_BASE/settings/lib_mervqt.sh"
cat > "$MERV_BASE/settings/lib_ssh.sh" <<'STUB'
LIB_SSH_LOADED=1
get_node_ssh_user() { printf 'fixture\n'; }
get_node_ssh_port() { printf '22\n'; }
merv_ssh_preflight_configured_nodes() {
  case "$OUTCOME" in
    unreachable|trust)
      MERV_SSH_LAST_REASON=$OUTCOME
      return 1
      ;;
  esac
}
STUB
printf '%s\n' '{' '  "IS_NODE": "0"' '}' > "$WORK/settings.json"
: > "$WORK/obstruction"
: > "$ACK_LOG"

check_ack() {
  _token="$1" _expected_rc="$2" _code="$3" _result="$4"
  _rc=0
  OUTCOME="$_token" sh "$WORK/boot.sh" enable "$_token" >>"$ACK_LOG" 2>&1 || _rc=$?
  [ "$_rc" = "$_expected_rc" ] || fail "$_token exit was $_rc"
  jq -e --arg token "$_token" --arg code "$_code" --argjson result "$_result" '
    .request_token == $token and .action == "enableservice_vlanmgr" and
    .status == "error" and .error_code == $code and .result == $result and
    .warnings == []
  ' "$PUBLIC_MERV_BASE/tmp/results/actions/$_token.json" >/dev/null ||
    fail "$_token correlated acknowledgement"
  printf 'PASS: %s wrote error code %s with result %s\n' "$_token" "$_code" "$_result"
}

. "$MERV_BASE/settings/lib_action_lock.sh"
merv_action_lock_enter || fail 'fixture Action acquisition'
check_ack busy 75 UPDATE_MAINTENANCE_ACTIVE '{}'
merv_action_lock_leave || fail 'fixture Action release'
check_ack unreachable 1 NODE_UNREACHABLE '{"reason":"node-unreachable"}'
grep -qx 'action=enable' "$MERV_STATE_ROOT/node_reconcile.pending" || fail 'actual deferral marker missing'
check_ack trust 1 SSH_TRUST_REQUIRED '{"reason":"ssh-trust-required"}'
check_ack hook 1 SCRIPTS_DIR_CREATE_FAILED '{}'

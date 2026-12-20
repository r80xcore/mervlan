#!/bin/sh
# GROUP=CORE WEBUI SETTINGS RECOVERY
# COLLISION=5
# Verify service-event-handler.sh publishes correlated busy acknowledgements
# promptly when mervlan_action.lock is held for hardware probe, boot, settings,
# SSH trust, and all maintenance actions under Dash and BusyBox ash.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
HANDLER="$ROOT/functions/service-event-handler.sh"
WORK=$(mktemp -d /tmp/mervlan_tmp_busy_ack.XXXXXX)
HOLDER_PID=""

cleanup() {
  if [ -n "${HOLDER_PID:-}" ]; then
    kill "$HOLDER_PID" 2>/dev/null || :
    wait "$HOLDER_PID" 2>/dev/null || :
  fi
  rm -rf "$WORK" 2>/dev/null || :
}
trap cleanup EXIT HUP INT TERM

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

hex_encode() {
  printf '%s' "$1" | od -An -tx1 -v | tr -d ' \t\r\n'
}

mkdir -p "$WORK/locks" "$WORK/www/mervlan/tmp/results/actions" \
  "$WORK/state" "$WORK/progress" "$WORK/tmp" "$WORK/bin"
cat >"$WORK/bin/logger" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod 700 "$WORK/bin/logger"

# Hold the real global action lock with a verified live process owner.
cat >"$WORK/hold_lock.sh" <<'EOF'
#!/bin/sh
set -eu
. "$MERV_BASE/settings/lib_action_lock.sh"
merv_action_lock_enter "$MERV_ACTION_LOCK_PATH" || exit 1
: >"$WORK/lock.ready"
while [ ! -f "$WORK/lock.release" ]; do
  sleep 1
done
merv_action_lock_leave "$MERV_ACTION_LOCK_PATH" "$MERV_ACTION_LOCK_NONCE" "$MERV_ACTION_LOCK_START" "$MERV_ACTION_LOCK_MODE" || :
EOF
chmod 700 "$WORK/hold_lock.sh"

MERV_BASE="$ROOT" \
LOCKDIR="$WORK/locks" \
MERV_ACTION_LOCK_PATH="$WORK/locks/mervlan_action.lock" \
WORK="$WORK" \
  sh "$WORK/hold_lock.sh" &
HOLDER_PID=$!

_wait=0
while [ ! -f "$WORK/lock.ready" ] && [ "$_wait" -lt 40 ]; do
  sleep 0.1
  _wait=$((_wait + 1))
done
[ -f "$WORK/lock.ready" ] || fail 'global action lock holder did not become ready'

run_busy_case() {
  _shell="$1"
  _raw="$2"
  _token="$3"
  _expected_action="$4"
  _ack="$WORK/www/mervlan/tmp/results/actions/${_token}.json"
  rm -f "$_ack"
  _rc=0
  PATH="$WORK/bin:$PATH" \
  MERV_BASE="$ROOT" \
  LOCKDIR="$WORK/locks" \
  MERV_ACTION_LOCK_PATH="$WORK/locks/mervlan_action.lock" \
  PUBLIC_MERV_BASE="$WORK/www/mervlan" \
  MERV_STATE_ROOT="$WORK/state" \
  MERV_PROGRESS_ROOT="$WORK/progress" \
  TMPDIR="$WORK/tmp" \
  MERV_SETTINGS_FILE="$WORK/nonexistent-settings.json" \
  SETTINGS_FILE="$WORK/nonexistent-settings.json" \
    "$_shell" "$HANDLER" "$_raw" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 75 ] || fail "$_shell $_expected_action expected rc=75, got rc=$_rc"
  [ -f "$_ack" ] || fail "$_shell $_expected_action did not publish $_ack"
  grep -Fq "\"request_token\":\"$_token\",\"action\":\"$_expected_action\",\"status\":\"busy\"" "$_ack" ||
    fail "$_shell $_expected_action ack mismatch: $(cat "$_ack")"
  grep -Fq '"Another action is already running; try again after it finishes."' "$_ack" ||
    fail "$_shell $_expected_action missing busy message: $(cat "$_ack")"
}

for _shell in /usr/bin/dash '/usr/bin/busybox'; do
  _shell_label="dash"
  if [ "$_shell" = '/usr/bin/busybox' ]; then
    _shell_label="busybox"
    _shell_exec() {
      _raw="$1"; _token="$2"; _expected_action="$3"
      _ack="$WORK/www/mervlan/tmp/results/actions/${_token}.json"
      rm -f "$_ack"
      _rc=0
      PATH="$WORK/bin:$PATH" \
      MERV_BASE="$ROOT" \
      LOCKDIR="$WORK/locks" \
      MERV_ACTION_LOCK_PATH="$WORK/locks/mervlan_action.lock" \
      PUBLIC_MERV_BASE="$WORK/www/mervlan" \
      MERV_STATE_ROOT="$WORK/state" \
      MERV_PROGRESS_ROOT="$WORK/progress" \
      TMPDIR="$WORK/tmp" \
      MERV_SETTINGS_FILE="$WORK/nonexistent-settings.json" \
      SETTINGS_FILE="$WORK/nonexistent-settings.json" \
        busybox ash "$HANDLER" "$_raw" >/dev/null 2>&1 || _rc=$?
      [ "$_rc" -eq 75 ] || fail "busybox $_expected_action expected rc=75, got rc=$_rc"
      [ -f "$_ack" ] || fail "busybox $_expected_action did not publish $_ack"
      grep -Fq "\"request_token\":\"$_token\",\"action\":\"$_expected_action\",\"status\":\"busy\"" "$_ack" ||
        fail "busybox $_expected_action ack mismatch: $(cat "$_ack")"
    }
  else
    _shell_exec() { run_busy_case dash "$1" "$2" "$3"; }
  fi

  _tag_hex=$(hex_encode "mytag")
  _t_hw="hw-${_shell_label}-1"
  _t_en="en-${_shell_label}-1"
  _t_dis="dis-${_shell_label}-1"
  _t_save="save-${_shell_label}-1"
  _t_ssh="ssh-${_shell_label}-1"
  _t_inv="inv-${_shell_label}-1"
  _t_mb="mb-${_shell_label}-1"
  _t_del="del-${_shell_label}-1"
  _t_dall="dall-${_shell_label}-1"
  _t_res="res-${_shell_label}-1"
  _t_ures="ures-${_shell_label}-1"
  _t_uupd="uupd-${_shell_label}-1"

  _shell_exec "hwprobe_vlanmgr_vrt_$(hex_encode "$_t_hw")" "$_t_hw" hwprobe_vlanmgr
  _shell_exec "enableservice_vlanmgr_vrt_$(hex_encode "$_t_en")" "$_t_en" enableservice_vlanmgr
  _shell_exec "disableservice_vlanmgr_vrt_$(hex_encode "$_t_dis")" "$_t_dis" disableservice_vlanmgr
  _shell_exec "save_vlanmgr_pgt_$(hex_encode "$_t_save")" "$_t_save" save_vlanmgr
  _shell_exec "sshtrustprobe_vlanmgr_vrt_$(hex_encode "$_t_ssh")" "$_t_ssh" sshtrustprobe_vlanmgr
  _shell_exec "backupinventory_vlanmgr_$(hex_encode "$_t_inv")" "$_t_inv" backupinventory_vlanmgr
  _shell_exec "manualbackup_vlanmgr_$(hex_encode "$_t_mb")_${_tag_hex}" "$_t_mb" manualbackup_vlanmgr
  _shell_exec "deletebackup_vlanmgr_$(hex_encode "$_t_del")_m.20260101-120000.mytag" "$_t_del" deletebackup_vlanmgr
  _shell_exec "deleteallbackups_vlanmgr_$(hex_encode "$_t_dall")" "$_t_dall" deleteallbackups_vlanmgr
  _shell_exec "restorebackup_vlanmgr_$(hex_encode "$_t_res")_a.20260101-120000" "$_t_res" restorebackup_vlanmgr
  _shell_exec "undorestore_vlanmgr_$(hex_encode "$_t_ures")" "$_t_ures" undorestore_vlanmgr
  _shell_exec "undoupdate_vlanmgr_$(hex_encode "$_t_uupd")" "$_t_uupd" undoupdate_vlanmgr

  pass "$_shell_label: correlated busy acknowledgements published for hwprobe, boot, settings, ssh trust, and all 7 maintenance actions"
done

: >"$WORK/lock.release"
wait "$HOLDER_PID" 2>/dev/null || :
HOLDER_PID=""
printf 'DISPATCHER_BUSY_ACK_CONTRACT_OK\n'

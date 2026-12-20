#!/bin/sh
# GROUP=BOOT CORE
# COLLISION=2 4 8
# Focused contract test for R2-N1 MAIN boot admission sequencing.
# Exercises real production boot wrapper, mervlan_boot.sh cronenable,
# mervlan_manager.sh lock admission/cleanup, and lib_action_lock.sh under
# both Dash and BusyBox ash with synthetic device/process fixtures.
set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
BASE_DIR=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
WRAPPER="$BASE_DIR/functions/mervlan_boot_wrap.sh"
BOOT_SRC="$BASE_DIR/functions/mervlan_boot.sh"
MANAGER_SRC="$BASE_DIR/functions/mervlan_manager.sh"
TEST_ROOT=$(mktemp -d /tmp/mervlan-boot-main-admission.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 1' HUP INT TERM
umask 077

_FAILURES=0
fail() { printf 'FAIL: %s\n' "$*" >&2; _FAILURES=$((_FAILURES + 1)); }
pass() { printf 'PASS: %s\n' "$*"; }

extract_marked() {
  _em_src=$1 _em_start=$2 _em_end=$3 _em_out=$4
  awk -v s="$_em_start" -v e="$_em_end" '
    index($0, s) { p=1; next }
    index($0, e) { p=0; exit }
    p { print }
  ' "$_em_src" >"$_em_out" || return 1
  [ -s "$_em_out" ]
}

extract_marked "$MANAGER_SRC" \
  'BEGIN MERVLAN_MANAGER_LOCK_ADMISSION_CONTRACT' \
  'END MERVLAN_MANAGER_LOCK_ADMISSION_CONTRACT' \
  "$TEST_ROOT/manager-lock.fn" || { printf 'FAIL: extract manager lock\n' >&2; exit 1; }
extract_marked "$MANAGER_SRC" \
  'BEGIN MERVLAN_MANAGER_EXIT_CLEANUP_CONTRACT' \
  'END MERVLAN_MANAGER_EXIT_CLEANUP_CONTRACT' \
  "$TEST_ROOT/manager-cleanup.fn" || { printf 'FAIL: extract manager cleanup\n' >&2; exit 1; }

awk '/^(_is_update_recovery_or_safe_boot_active|_merv_boot_maintenance_lock_state|_is_update_or_safe_boot_active|_mode_manager|_mode_cron)\(\) \{/{p=1} p; p && /^}$/{p=0}' \
  "$WRAPPER" >"$TEST_ROOT/wrapper.fn"
[ -s "$TEST_ROOT/wrapper.fn" ] || { printf 'FAIL: extract wrapper functions\n' >&2; exit 1; }

wait_for_file() {
  _wff_path=$1 _wff_tries=0
  while [ ! -e "$_wff_path" ] && [ "$_wff_tries" -lt 200 ]; do
    sleep 0.05
    _wff_tries=$((_wff_tries + 1))
  done
  [ -e "$_wff_path" ]
}

make_env() {
  _me_dir=$1 _me_shell_bin=$2
  mkdir -p "$_me_dir/bin" "$_me_dir/mervlan/settings" "$_me_dir/mervlan/functions" \
    "$_me_dir/tmp/flags" "$_me_dir/tmp/logs" "$_me_dir/tmp/changes" \
    "$_me_dir/locks" "$_me_dir/state" "$_me_dir/scripts"
  ln -s "$_me_shell_bin" "$_me_dir/bin/sh"
  case "${_me_shell_bin##*/}" in
    busybox*)
      ln -s "$_me_shell_bin" "$_me_dir/bin/awk"
      ln -s "$_me_shell_bin" "$_me_dir/bin/sed"
      ;;
  esac
  ln -s "$BASE_DIR/templates" "$_me_dir/mervlan/templates"
  for _me_lib in lib_json lib_identity lib_owner_lock lib_action_lock lib_update_state \
    lib_radio lib_node_reconcile lib_ssh_trust lib_action_ack log_settings; do
    ln -s "$BASE_DIR/settings/${_me_lib}.sh" "$_me_dir/mervlan/settings/${_me_lib}.sh"
  done
  cat >"$_me_dir/mervlan/settings/var_settings.sh" <<EOF
VAR_SETTINGS_LOADED=1
MERV_DISABLE_LOCKS=1
merv_has() { type "\$1" >/dev/null 2>&1; }
merv_cmd() {
  case "\$1" in
    cru) printf '%s\n' "$_me_dir/bin/cru"; return 0 ;;
  esac
  return 1
}
TMPDIR="$_me_dir/tmp"
LOGDIR="$_me_dir/tmp/logs"
LOCKDIR="$_me_dir/locks"
CHANGES="$_me_dir/tmp/changes"
SETTINGSDIR="$_me_dir/mervlan/settings"
SETTINGS_FILE="$_me_dir/mervlan/settings/settings.json"
HW_SETTINGS_FILE="$_me_dir/mervlan/settings/settings.json"
PUBLIC_SETTINGS_FILE="$_me_dir/public-settings.json"
PUBLIC_SETTINGS_DIR="$_me_dir"
SCRIPTS_DIR="$_me_dir/scripts"
BOOT_SCRIPT="$_me_dir/bin/boot"
VLAN_MANAGER="$_me_dir/bin/vlan_manager"
SERVICE_EVENT_HANDLER="$_me_dir/mervlan/functions/service-event-handler.sh"
SERVICE_EVENT_WRAPPER="$_me_dir/scripts/service-event"
SERVICES_START="$_me_dir/scripts/services-start"
TEMPLATE_LIB="$_me_dir/mervlan/templates/mervlan_templates.sh"
TEMPLATE_SERVICES=services-start
TEMPLATE_SERVICES_ADDON=services-start-addon
TEMPLATE_SERVICE_EVENT=service-event
EOF
  cat >"$_me_dir/mervlan/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_mac_best_db() { :; }
ebt_mac_shield_init_and_apply() { :; }
ebt_mac_shield_teardown() { :; }
merv_dhcp_hold_abandon() { return 0; }
EOF
  cat >"$_me_dir/mervlan/settings/lib_ssh.sh" <<'EOF'
LIB_SSH_LOADED=1
get_node_ssh_user() { printf '%s\n' fixture; }
get_node_ssh_port() { printf '%s\n' 22; }
merv_ssh_preflight_configured_nodes() { return 0; }
merv_ssh_skip_log() { :; }
EOF
  cp "$BOOT_SRC" "$_me_dir/mervlan/functions/mervlan_boot.sh"
  chmod 755 "$_me_dir/mervlan/functions/mervlan_boot.sh"

  cat >"$_me_dir/bin/boot" <<EOF
#!/bin/sh
exec "$_me_dir/bin/sh" "$_me_dir/mervlan/functions/mervlan_boot.sh" "\$@"
EOF
  cat >"$_me_dir/bin/vlan_manager" <<EOF
#!/bin/sh
exec "$_me_dir/bin/sh" "$_me_dir/mervlan/functions/mervlan_manager.sh" "\$@"
EOF
  chmod 755 "$_me_dir/bin/boot" "$_me_dir/bin/vlan_manager"

  # Synthetic cru that signals when cronenable holds the real global action lock
  # and waits on an optional gate file so we can reproduce the exact overlap.
  cat >"$_me_dir/bin/cru" <<'EOF'
#!/bin/sh
case "$1" in
  d) : > "$FIX_CRON_DB" ;;
  a)
    printf '%s\n' "$3" > "$FIX_CRON_DB"
    if [ -n "${FIX_CRON_HOLD_STARTED:-}" ]; then
      : > "$FIX_CRON_HOLD_STARTED"
    fi
    if [ -n "${FIX_CRON_HOLD_RELEASE:-}" ]; then
      _i=0
      while [ ! -e "$FIX_CRON_HOLD_RELEASE" ] && [ "$_i" -lt 200 ]; do
        sleep 0.05
        _i=$((_i + 1))
      done
    fi
    ;;
  l) cat "$FIX_CRON_DB" 2>/dev/null || : ;;
  *) exit 2 ;;
esac
EOF
  chmod 755 "$_me_dir/bin/cru"

  # Synthetic post_apply_worker.sh to confirm post-Apply observation runs after boot.
  cat >"$_me_dir/mervlan/functions/post_apply_worker.sh" <<'EOF'
#!/bin/sh
printf 'post_apply_worker:%s\n' "$*" >> "$FIX_TRACE"
exit 0
EOF
  chmod 755 "$_me_dir/mervlan/functions/post_apply_worker.sh"

  # Manager fixture executing the REAL production acquire_script_lock /
  # release_script_lock / cleanup_on_exit against real lib_action_lock.sh.
  cat >"$_me_dir/mervlan/functions/mervlan_manager.sh" <<EOF
#!/bin/sh
set -u
export MERV_BASE="$_me_dir/mervlan"
. "\$MERV_BASE/settings/var_settings.sh"
. "\$MERV_BASE/settings/log_settings.sh"
. "\$MERV_BASE/settings/lib_owner_lock.sh"
. "\$MERV_BASE/settings/lib_action_lock.sh"
. "\$MERV_BASE/settings/lib_update_state.sh"
merv_action_progress_complete() { :; }
merv_action_progress_fail() { :; }
merv_dhcp_hold_abandon() { return 0; }
MERV_MANAGER_MODE=normal
for _a in "\$@"; do
  case "\$_a" in
    boot) MERV_MANAGER_MODE=boot ;;
  esac
done
DRY_RUN=no
LOCK_PATH="\$LOCKDIR/mervlan_manager.lock"
CHANGE_LOG="\$CHANGES/vlan_changes.\$\$"
LOCK_ACQUIRED=0
ACTION_LOCK_ACQUIRED=0
ACTION_LOCK_MODE=none
ACTION_LOCK_NONCE=""
ACTION_LOCK_START=""
MANAGER_LOCK_NONCE=""
MANAGER_DHCP_TOKEN=""
MANAGER_EXIT_REASON=process-exit
MANAGER_RUNTIME_OWNED=0
MERV_ACTION_RUNTIME_OWNER=0
MERV_ACTION_PROGRESS_ENABLED=0
MERV_ACTION_PROGRESS_FINAL=0

. "$TEST_ROOT/manager-lock.fn"
. "$TEST_ROOT/manager-cleanup.fn"
trap cleanup_on_exit EXIT

printf 'manager_entry mode=%s\n' "\$MERV_MANAGER_MODE" >> "\$FIX_TRACE"
if [ -n "\${FIX_MGR_WAIT_FOR:-}" ]; then
  _w=0
  while [ ! -e "\$FIX_MGR_WAIT_FOR" ] && [ "\$_w" -lt 200 ]; do
    sleep 0.05
    _w=\$((_w + 1))
  done
fi
if [ "\${FIX_MGR_SLEEP_COUNT:-0}" = 1 ]; then
  sleep() {
    printf 'manager_sleep:%s\n' "\$*" >> "\$FIX_TRACE"
    if [ "\${FIX_RELEASE_GUARD:-0}" = 1 ]; then
      rmdir "\$LOCKDIR/mervlan_action.lock.mutation" || exit 98
    fi
    if [ -n "\${FIX_MGR_SLEEP_TRIGGER_FILE:-}" ]; then
      : > "\$FIX_MGR_SLEEP_TRIGGER_FILE"
    fi
    if [ -n "\${FIX_MGR_SLEEP_TRIGGER_QUIESCE:-}" ]; then
      printf 'quiesce=1\n' > "\$FIX_MGR_SLEEP_TRIGGER_QUIESCE"
    fi
    /bin/sleep 0.05
  }
fi
acquire_script_lock
printf 'manager_admitted mode=%s action_mode=%s\n' "\$MERV_MANAGER_MODE" "\$ACTION_LOCK_MODE" >> "\$FIX_TRACE"
if [ -n "\${FIX_MGR_HOLD_STARTED:-}" ]; then
  : > "\$FIX_MGR_HOLD_STARTED"
fi
if [ -n "\${FIX_MGR_HOLD_RELEASE:-}" ]; then
  _w=0
  while [ ! -e "\$FIX_MGR_HOLD_RELEASE" ] && [ "\$_w" -lt 200 ]; do
    /bin/sleep 0.05
    _w=\$((_w + 1))
  done
fi
printf 'manager_applied\n' >> "\$FIX_TRACE"
exit 0
EOF
  chmod 755 "$_me_dir/mervlan/functions/mervlan_manager.sh"

  # Synthetic install.sh reinstall that acquires the REAL maintenance lock.
  cat >"$_me_dir/mervlan/install.sh" <<EOF
#!/bin/sh
set -u
export MERV_BASE="$_me_dir/mervlan"
. "\$MERV_BASE/settings/var_settings.sh"
. "\$MERV_BASE/settings/lib_owner_lock.sh"
. "\$MERV_BASE/settings/lib_update_state.sh"
_lock=\$(merv_update_maintenance_lock_path)
merv_owner_lock_acquire "\$_lock" 1800 2 mervlan_maintenance || exit 1
_nonce=\$MERV_LOCK_NONCE
printf 'reinstall_started:%s\n' "\$*" >> "\$FIX_TRACE"
if [ -n "\${FIX_REINSTALL_STARTED:-}" ]; then
  : > "\$FIX_REINSTALL_STARTED"
fi
if [ -n "\${FIX_REINSTALL_RELEASE:-}" ]; then
  _w=0
  while [ ! -e "\$FIX_REINSTALL_RELEASE" ] && [ "\$_w" -lt 200 ]; do
    sleep 0.05
    _w=\$((_w + 1))
  done
fi
merv_owner_lock_release "\$_lock" "\$_nonce" || exit 1
printf 'reinstall_finished\n' >> "\$FIX_TRACE"
exit 0
EOF
  chmod 755 "$_me_dir/mervlan/install.sh"
}

run_wrapper_mode() {
  _rwm_dir=$1 _rwm_mode=$2 _rwm_is_node=$3
  "$_rwm_dir/bin/sh" -c '
    set -u
    export MERV_BASE=$1
    MODE=$2; IS_NODE_VAL=$3; WRAPPER_FN=$4
    . "$MERV_BASE/settings/var_settings.sh"
    . "$MERV_BASE/settings/log_settings.sh"
    . "$MERV_BASE/settings/lib_json.sh"
    . "$MERV_BASE/settings/lib_owner_lock.sh"
    . "$MERV_BASE/settings/lib_update_state.sh"
    _FLAG_DIR="$TMPDIR/flags"
    _FLAG_FILE="$_FLAG_DIR/.install_ok"
    _flag_exists() { [ -f "$_FLAG_FILE" ]; }
    _write_flag() { mkdir -p "$_FLAG_DIR"; : > "$_FLAG_FILE"; printf "flag_written\n" >> "$FIX_TRACE"; }
    _is_node_runtime() { [ "$IS_NODE_VAL" = 1 ]; }
    _merv_boot_watchdog_transient_lock_enter() { return 0; }
    _merv_boot_watchdog_transient_lock_leave() { return 0; }
    . "$WRAPPER_FN"
    case "$MODE" in
      manager) _mode_manager ;;
      cron) _mode_cron ;;
      *) exit 2 ;;
    esac
  ' sh "$_rwm_dir/mervlan" "$_rwm_mode" "$_rwm_is_node" "$TEST_ROOT/wrapper.fn"
}

run_suite_for_shell() {
  _shell_name=$1 _shell_bin=$2

  # -------------------------------------------------------------------------
  # Case 1: Observed MAIN boot ordering with overlapping cron registration
  # -------------------------------------------------------------------------
  _d="$TEST_ROOT/${_shell_name}-case1-main-overlap"
  make_env "$_d" "$_shell_bin"
  printf '{"IS_NODE":"0","BOOT_ENABLED":"1","PAUSE":"off"}\n' >"$_d/mervlan/settings/settings.json"
  : >"$_d/trace.log"
  : >"$_d/cron.db"
  _rc=0
  (
    export PATH="$_d/bin:$PATH" LOGROOT="$_d/tmp/logs" LOG_SYSLOG=0
    export MERV_STATE_ROOT="$_d/state" MERV_BASE="$_d/mervlan"
    export FIX_TRACE="$_d/trace.log" FIX_CRON_DB="$_d/cron.db"
    export FIX_REINSTALL_STARTED="$_d/reinstall.started"
    export FIX_REINSTALL_RELEASE="$_d/reinstall.release"
    export FIX_CRON_HOLD_STARTED="$_d/cron.holding"
    export FIX_CRON_HOLD_RELEASE="$_d/cron.release"
    export FIX_MGR_WAIT_FOR="$_d/cron.holding"
    export FIX_MGR_SLEEP_COUNT=1
    export FIX_MGR_SLEEP_TRIGGER_FILE="$_d/cron.release"
    export MERV_BOOT_CRON_WAIT_SEC=10 MERV_BOOT_CRON_POLL_SEC=1
    export MERV_BOOT_ACTION_WAIT_SEC=10 MERV_BOOT_ACTION_POLL_SEC=1

    # 1. Start MAIN boot manager wrapper (runs install.sh reinstall first)
    run_wrapper_mode "$_d" manager 0 >/dev/null 2>&1 &
    _mgr_pid=$!
    wait_for_file "$_d/reinstall.started" || exit 11

    # 2. Start boot cron wrapper while reinstall holds maintenance lock
    run_wrapper_mode "$_d" cron 0 >/dev/null 2>&1 &
    _cron_pid=$!
    _w=0
    while [ "$_w" -lt 100 ]; do
      grep -Fq 'Cron waiting for temporary maintenance to clear' "$_d/tmp/logs/boot_wrap.log" 2>/dev/null && break
      sleep 0.05
      _w=$((_w + 1))
    done
    grep -Fq 'Cron waiting for temporary maintenance to clear' "$_d/tmp/logs/boot_wrap.log" || exit 12

    # 3. Release reinstall so maintenance clears, manager launches, and cron races
    : >"$_d/reinstall.release"

    # Wait for cronenable to hold real mervlan_action.lock
    wait_for_file "$_d/cron.holding" || exit 13

    # Safety backstop: if unmodified manager aborts immediately without sleeping,
    # release cron after manager exits so the test does not hang.
    (
      _b=0
      while kill -0 "$_mgr_pid" 2>/dev/null && [ "$_b" -lt 80 ]; do
        sleep 0.05
        _b=$((_b + 1))
      done
      : >"$_d/cron.release"
    ) &
    _backstop_pid=$!

    _mgr_rc=0; wait "$_mgr_pid" || _mgr_rc=$?
    _cron_rc=0; wait "$_cron_pid" || _cron_rc=$?
    wait "$_backstop_pid" 2>/dev/null || :

    printf 'mgr_rc=%s cron_rc=%s\n' "$_mgr_rc" "$_cron_rc" >"$_d/result"
    [ "$_cron_rc" -eq 0 ] || exit 14
    [ "$_mgr_rc" -eq 0 ] || exit 15
    grep -Fq 'Maintenance cleared; cron proceeding' "$_d/tmp/logs/boot_wrap.log" || exit 16
    grep -Fq 'Boot manager waiting for global action lock' "$_d/tmp/logs/vlan_manager.log" || exit 17
    ! grep -Fq 'Could not acquire global action lock; aborting' "$_d/tmp/logs/vlan_manager.log" || exit 24
    grep -Fq 'manager_applied' "$_d/trace.log" || exit 18
    grep -Fq 'post_apply_worker:run-wait' "$_d/trace.log" || exit 19
    _flag_ln=$(grep -n 'flag_written' "$_d/trace.log" | head -n 1 | cut -d: -f1)
    _mgr_ln=$(grep -n 'manager_entry' "$_d/trace.log" | head -n 1 | cut -d: -f1)
    _app_ln=$(grep -n 'manager_applied' "$_d/trace.log" | head -n 1 | cut -d: -f1)
    _obs_ln=$(grep -n 'post_apply_worker:run-wait' "$_d/trace.log" | head -n 1 | cut -d: -f1)
    [ "$_flag_ln" -lt "$_mgr_ln" ] && [ "$_mgr_ln" -lt "$_app_ln" ] && [ "$_app_ln" -lt "$_obs_ln" ] || exit 25
    grep -Fq 'heal_event.sh cron' "$_d/cron.db" || exit 20
    [ ! -e "$_d/locks/mervlan_action.lock" ] || exit 21
    [ ! -e "$_d/locks/mervlan_manager.lock" ] || exit 22
    [ ! -e "$_d/locks/mervlan_maintenance.lock" ] || exit 23
  ) || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    pass "$_shell_name: case1 MAIN boot overlap with cron registration succeeds without Heal"
  else
    fail "$_shell_name: case1 MAIN boot overlap failed (rc=$_rc, $(cat "$_d/result" 2>/dev/null || printf 'no-result'))"
  fi

  # -------------------------------------------------------------------------
  # Case 2: Clean release-boundary race in lib_action_lock.sh
  # -------------------------------------------------------------------------
  _d="$TEST_ROOT/${_shell_name}-case2-release-race"
  make_env "$_d" "$_shell_bin"
  _rc=0
  (
    export PATH="$_d/bin:$PATH" MERV_BASE="$_d/mervlan" LOCKDIR="$_d/locks"
    "$_d/bin/sh" -c '
      set -eu
      . "$MERV_BASE/settings/lib_owner_lock.sh"
      . "$MERV_BASE/settings/lib_action_lock.sh"
      _orig_acquire_calls=0
      merv_owner_lock_acquire() {
        _orig_acquire_calls=$((_orig_acquire_calls + 1))
        if [ "$_orig_acquire_calls" -eq 1 ]; then
          # Simulate live owner releasing right after acquire failed with max=0.
          return 1
        fi
        MERV_LOCK_NONCE="nonce-retry-ok"
        MERV_LOCK_START=12345
        return 0
      }
      merv_owner_lock_state() { printf "absent\n"; return 0; }
      merv_action_lock_enter "$LOCKDIR/mervlan_action.lock"
      [ "$MERV_ACTION_LOCK_MODE" = self ] || exit 31
      [ "$_orig_acquire_calls" -eq 2 ] || exit 32

      # Genuine identity/acquire failure while lock stays absent must still return 4.
      _fail_calls=0
      merv_owner_lock_acquire() { _fail_calls=$((_fail_calls + 1)); return 1; }
      _rc=0
      merv_action_lock_enter "$LOCKDIR/mervlan_action.lock" || _rc=$?
      [ "$_rc" -eq 4 ] || exit 33
      [ "$MERV_ACTION_LOCK_LAST_FAILURE" = action-lock-owner-unknown ] || exit 34
      [ "$_fail_calls" -eq 2 ] || exit 35
    '
  ) || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    pass "$_shell_name: case2 lib_action_lock release-boundary race recovers and genuine failure fails closed"
  else
    fail "$_shell_name: case2 lib_action_lock release-boundary race failed (rc=$_rc)"
  fi

  # -------------------------------------------------------------------------
  # Case 3: Normal NODE boot (Manager wins Action first, cron retries and succeeds)
  # -------------------------------------------------------------------------
  _d="$TEST_ROOT/${_shell_name}-case3-node-boot"
  make_env "$_d" "$_shell_bin"
  printf '{"IS_NODE":"1","BOOT_ENABLED":"1","PAUSE":"off"}\n' >"$_d/mervlan/settings/settings.json"
  : >"$_d/trace.log"
  : >"$_d/cron.db"
  _rc=0
  (
    export PATH="$_d/bin:$PATH" LOGROOT="$_d/tmp/logs" LOG_SYSLOG=0
    export MERV_STATE_ROOT="$_d/state" MERV_BASE="$_d/mervlan"
    export FIX_TRACE="$_d/trace.log" FIX_CRON_DB="$_d/cron.db"
    export FIX_MGR_HOLD_STARTED="$_d/mgr.holding"
    export FIX_MGR_HOLD_RELEASE="$_d/mgr.release"
    export FIX_MGR_SLEEP_COUNT=1
    export MERV_BOOT_CRON_WAIT_SEC=10 MERV_BOOT_CRON_POLL_SEC=1
    export MERV_BOOT_ACTION_WAIT_SEC=10 MERV_BOOT_ACTION_POLL_SEC=1

    run_wrapper_mode "$_d" manager 1 >/dev/null 2>&1 &
    _mgr_pid=$!
    wait_for_file "$_d/mgr.holding" || exit 41

    run_wrapper_mode "$_d" cron 1 >/dev/null 2>&1 &
    _cron_pid=$!
    _w=0
    while [ "$_w" -lt 100 ]; do
      grep -Fq 'Cron waiting for action admission' "$_d/tmp/logs/boot_wrap.log" 2>/dev/null && break
      sleep 0.05
      _w=$((_w + 1))
    done
    grep -Fq 'Cron waiting for action admission' "$_d/tmp/logs/boot_wrap.log" || exit 42

    : >"$_d/mgr.release"
    wait "$_mgr_pid" || exit 43
    wait "$_cron_pid" || exit 44

    ! grep -Fq 'reinstall_started' "$_d/trace.log" || exit 45
    ! grep -Fq 'manager_sleep:' "$_d/trace.log" || exit 46
    grep -Fq 'manager_applied' "$_d/trace.log" || exit 47
    grep -Fq 'post_apply_worker:run-wait' "$_d/trace.log" || exit 48
    grep -Fq 'heal_event.sh cron' "$_d/cron.db" || exit 49
    ! grep -Fq "Boot action 'cronenable' refused" "$_d/tmp/logs/vlan_manager.log" || exit 50
    [ ! -e "$_d/locks/mervlan_action.lock" ] || exit 51
  ) || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    pass "$_shell_name: case3 normal NODE boot skips reinstall, zero manager wait, eventual cron succeeds"
  else
    fail "$_shell_name: case3 normal NODE boot failed (rc=$_rc)"
  fi

  # -------------------------------------------------------------------------
  # Case 4: Legitimate competing operations (long Action owner, normal mode, maintenance)
  # -------------------------------------------------------------------------
  _d="$TEST_ROOT/${_shell_name}-case4-competing"
  make_env "$_d" "$_shell_bin"
  printf '{"IS_NODE":"0","BOOT_ENABLED":"1","PAUSE":"off"}\n' >"$_d/mervlan/settings/settings.json"
  : >"$_d/trace.log"
  : >"$_d/cron.db"
  _rc=0
  (
    export PATH="$_d/bin:$PATH" LOGROOT="$_d/tmp/logs" LOG_SYSLOG=0
    export MERV_STATE_ROOT="$_d/state" MERV_BASE="$_d/mervlan"
    export FIX_TRACE="$_d/trace.log" FIX_CRON_DB="$_d/cron.db"

    # Start a long-lived competing Action owner
    "$_d/bin/sh" -c '
      MERV_BASE=$1; LOCKDIR=$2; READY=$3; RELEASE=$4
      . "$MERV_BASE/settings/lib_action_lock.sh"
      merv_action_lock_enter "$LOCKDIR/mervlan_action.lock" || exit 1
      : >"$READY"
      while [ ! -e "$RELEASE" ]; do sleep 0.05; done
      merv_action_lock_leave "$LOCKDIR/mervlan_action.lock"
    ' sh "$_d/mervlan" "$_d/locks" "$_d/owner.ready" "$_d/owner.release" &
    _owner_pid=$!
    trap ': >"$_d/owner.release"; wait "$_owner_pid" 2>/dev/null || :' 0
    wait_for_file "$_d/owner.ready" || exit 61

    # 4a: Normal (non-boot) manager fails immediately with zero sleeps
    : >"$_d/trace.log"
    _rc4a=0
    FIX_MGR_SLEEP_COUNT=1 MERV_BOOT_ACTION_WAIT_SEC=5 \
      "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" >/dev/null 2>&1 || _rc4a=$?
    [ "$_rc4a" -eq 75 ] || exit 62
    ! grep -Fq 'manager_sleep:' "$_d/trace.log" || exit 63
    ! grep -Fq 'manager_applied' "$_d/trace.log" || exit 64

    # 4b: Boot manager waits boundedly, fails closed (rc=75), preserves live owner
    : >"$_d/trace.log"
    _rc4b=0
    FIX_MGR_SLEEP_COUNT=1 MERV_BOOT_ACTION_WAIT_SEC=2 MERV_BOOT_ACTION_POLL_SEC=1 \
      "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" boot >/dev/null 2>&1 || _rc4b=$?
    [ "$_rc4b" -eq 75 ] || exit 65
    [ "$(grep -Fc 'manager_sleep:1' "$_d/trace.log")" -eq 2 ] || exit 66
    ! grep -Fq 'manager_applied' "$_d/trace.log" || exit 67
    [ -d "$_d/locks/mervlan_action.lock" ] || exit 68

    # 4c: Update/quiesce activating mid-wait aborts boot manager immediately
    : >"$_d/trace.log"
    _rc4c=0
    FIX_MGR_SLEEP_COUNT=1 FIX_MGR_SLEEP_TRIGGER_QUIESCE="$_d/state/update.quiesce" \
      MERV_BOOT_ACTION_WAIT_SEC=10 MERV_BOOT_ACTION_POLL_SEC=1 \
      "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" boot >/dev/null 2>&1 || _rc4c=$?
    [ "$_rc4c" -eq 75 ] || exit 69
    [ "$(grep -Fc 'manager_sleep:1' "$_d/trace.log")" -eq 1 ] || exit 70
    ! grep -Fq 'manager_applied' "$_d/trace.log" || exit 71
    rm -f "$_d/state/update.quiesce"

    # Competing owner releases cleanly (proving its lock was never touched)
    : >"$_d/owner.release"
    wait "$_owner_pid" || exit 72
    trap - 0
    [ ! -e "$_d/locks/mervlan_action.lock" ] || exit 73
  ) || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    pass "$_shell_name: case4 competing live Action and Update suppression fail closed and preserve owner"
  else
    fail "$_shell_name: case4 competing operations failed (rc=$_rc)"
  fi

  # -------------------------------------------------------------------------
  # Case 5: Genuine admission failures (malformed, symlink, invalid parent)
  # -------------------------------------------------------------------------
  _d="$TEST_ROOT/${_shell_name}-case5-genuine-failures"
  make_env "$_d" "$_shell_bin"
  printf '{"IS_NODE":"0","BOOT_ENABLED":"1","PAUSE":"off"}\n' >"$_d/mervlan/settings/settings.json"
  : >"$_d/trace.log"
  : >"$_d/cron.db"
  _rc=0
  (
    export PATH="$_d/bin:$PATH" LOGROOT="$_d/tmp/logs" LOG_SYSLOG=0
    export MERV_STATE_ROOT="$_d/state" MERV_BASE="$_d/mervlan"
    export FIX_TRACE="$_d/trace.log" FIX_CRON_DB="$_d/cron.db"
    export FIX_MGR_SLEEP_COUNT=1 MERV_BOOT_ACTION_WAIT_SEC=5 MERV_BOOT_ACTION_POLL_SEC=1

    # Cron has removed its owner directory but still holds the mutation guard.
    guard="$_d/locks/mervlan_action.lock.mutation"
    mkdir "$guard" || exit 90
    run_guard_case() {
      : >"$FIX_TRACE"
      manager_rc=0
      "$_d/bin/sh" "$MERV_BASE/functions/mervlan_manager.sh" "$@" >/dev/null 2>&1 || manager_rc=$?
    }
    run_guard_case
    [ "$manager_rc" = 75 ] && [ -d "$guard" ] &&
      ! grep -Eq 'manager_sleep:|manager_applied' "$FIX_TRACE" || exit 91
    MERV_BOOT_ACTION_WAIT_SEC=2 run_guard_case boot
    [ "$manager_rc" = 75 ] && [ -d "$guard" ] &&
      [ "$(grep -Fc manager_sleep:1 "$FIX_TRACE")" = 2 ] &&
      ! grep -q manager_applied "$FIX_TRACE" || exit 92
    grep -Fq 'mode=boot, rc=3, reason=action-mutation-busy, waited=2s' "$LOGROOT/vlan_manager.log" || exit 93
    FIX_MGR_SLEEP_TRIGGER_QUIESCE="$_d/state/update.quiesce" run_guard_case boot
    [ "$manager_rc" = 75 ] && [ -d "$guard" ] &&
      [ "$(grep -Fc manager_sleep:1 "$FIX_TRACE")" = 1 ] &&
      ! grep -q manager_applied "$FIX_TRACE" || exit 94
    rm -f "$_d/state/update.quiesce"
    FIX_RELEASE_GUARD=1 run_guard_case boot
    [ "$manager_rc" = 0 ] && [ ! -e "$guard" ] &&
      [ "$(grep -Fc manager_sleep:1 "$FIX_TRACE")" = 1 ] &&
      [ "$(grep -Fc manager_applied "$FIX_TRACE")" = 1 ] || exit 95
    ln -s "$_d/locks" "$guard" || exit 96
    run_guard_case boot
    [ "$manager_rc" = 75 ] && [ -L "$guard" ] &&
      ! grep -Eq 'manager_sleep:|manager_applied' "$FIX_TRACE" || exit 97
    unlink "$guard" || exit 99

    # 5a: Malformed owner record -> rc=75, zero sleeps, lock preserved
    mkdir -p "$_d/locks/mervlan_action.lock"
    printf 'corrupt-owner\n' >"$_d/locks/mervlan_action.lock/owner"
    : >"$_d/trace.log"
    _rc5a=0
    "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" boot >/dev/null 2>&1 || _rc5a=$?
    [ "$_rc5a" -eq 75 ] || exit 81
    ! grep -Fq 'manager_sleep:' "$_d/trace.log" || exit 82
    [ -f "$_d/locks/mervlan_action.lock/owner" ] || exit 83
    rm -rf "$_d/locks/mervlan_action.lock"

    # 5b: Symlink obstruction -> rc=75, zero sleeps, symlink preserved
    ln -s "$_d/nonexistent-target" "$_d/locks/mervlan_action.lock"
    : >"$_d/trace.log"
    _rc5b=0
    "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" boot >/dev/null 2>&1 || _rc5b=$?
    [ "$_rc5b" -eq 75 ] || exit 84
    ! grep -Fq 'manager_sleep:' "$_d/trace.log" || exit 85
    [ -L "$_d/locks/mervlan_action.lock" ] || exit 86
    rm -f "$_d/locks/mervlan_action.lock"

    # 5c: Invalid parent context -> rc=75, zero sleeps
    : >"$_d/trace.log"
    _rc5c=0
    MERV_ACTION_LOCK_PARENT_HELD=1 MERV_ACTION_LOCK_PARENT_PID=999999 \
      MERV_ACTION_LOCK_PARENT_START=1 MERV_ACTION_LOCK_PARENT_NONCE=bogus \
      "$_d/bin/sh" "$_d/mervlan/functions/mervlan_manager.sh" boot >/dev/null 2>&1 || _rc5c=$?
    [ "$_rc5c" -eq 75 ] || exit 87
    ! grep -Fq 'manager_sleep:' "$_d/trace.log" || exit 88
  ) || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    pass "$_shell_name: case5 boot guard retries bounded, malformed, symlink, and invalid-parent admission failures abort immediately"
  else
    fail "$_shell_name: case5 genuine admission failures failed (rc=$_rc)"
  fi
}

DASH_BIN=$(command -v dash 2>/dev/null || printf '/bin/sh')
# BusyBox ash may report its built-in applet name instead of a symlink target.
BUSYBOX_BIN=$("$DASH_BIN" -c 'command -v busybox' 2>/dev/null || printf '')
[ -n "$BUSYBOX_BIN" ] || { printf 'FAIL: busybox required\n' >&2; exit 1; }

run_suite_for_shell dash "$DASH_BIN"
run_suite_for_shell busybox "$BUSYBOX_BIN"

if [ "$_FAILURES" -eq 0 ]; then
  printf 'BOOT_MAIN_ADMISSION_CONTRACT_OK\n'
  exit 0
fi
printf 'BOOT_MAIN_ADMISSION_CONTRACT_FAIL (%s failure(s))\n' "$_FAILURES" >&2
exit 1

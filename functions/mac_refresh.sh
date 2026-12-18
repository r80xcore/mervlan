#!/bin/sh
# ============================================================================
# - File: mac_refresh.sh || version="0.25"
# - Purpose: Request a destructive-safe MAC reset snapshot and client refresh.
# ============================================================================
: "${MERV_BASE:=/jffs/addons/mervlan}"
if { [ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -z "${LOG_SETTINGS_LOADED:-}" ]; } || \
   { [ -z "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ]; }; then
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED
fi
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || exit 75
[ -n "${LIB_ACTION_PROGRESS_LOADED:-}" ] || . "$MERV_BASE/settings/lib_action_progress.sh" 2>/dev/null || :
if ! type merv_action_progress_init >/dev/null 2>&1; then
  merv_action_progress_init() { :; }
  merv_action_progress_phase() { :; }
  merv_action_progress_update() { :; }
  merv_action_progress_complete() { :; }
  merv_action_progress_fail() { :; }
fi

merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "macrefresh_vlanmgr" "Rebuild MAC Shield" \
  "Preparing MAC shield refresh..."
if merv_update_mutation_blocked; then
  merv_action_progress_fail "MAC shield refresh refused while Update maintenance is active"
  exit 75
fi

# Allow the synchronous observation worker and MAC snapshot code to publish
# detailed milestones into this same backend-owned progress record.
MERV_MAC_REFRESH_PROGRESS=1
export MERV_MAC_REFRESH_PROGRESS MERV_PROGRESS_TOKEN
export MERV_ACTION_PROGRESS_STARTED_AT MERV_ACTION_PROGRESS_PID
export MERV_ACTION_PROGRESS_OWNER_START MERV_ACTION_PROGRESS_NONCE

merv_action_progress_update prepare 0 0 5 \
  "Preparing MAC Shield rebuild..."

MAC_REFRESH_FAIL_MSG="MAC shield refresh failed; see the VLAN log for details"
mac_refresh_progress_exit() {
  _mr_rc=$?
  trap - EXIT
  if [ "$_mr_rc" -eq 0 ]; then
    merv_action_progress_complete "MAC shield refresh complete"
  else
    merv_action_progress_fail "$MAC_REFRESH_FAIL_MSG"
  fi
  exit "$_mr_rc"
}
trap 'mac_refresh_progress_exit' EXIT

WORKER="$MERV_BASE/functions/post_apply_worker.sh"
if [ ! -x "$WORKER" ]; then
  error -c cli,vlan "MAC Refresh: observation coordinator is unavailable"
  exit 1
fi

# Manual refresh is synchronous for the UI. snapshot-reset is still only a
# generation request: the worker owns both the observation lock and the inner
# snapshot/collection locks, preserving the global lock order.
info -c cli,vlan "MAC Refresh: requesting reset snapshot and client collection"
merv_action_progress_update prepare 0 0 10 \
  "Queuing MAC Shield rebuild and client collection..."

MERV_OBS_NO_AUTOSTART=1 sh "$WORKER" request-wait \
  "${MERV_OBS_AUTOSTART_WAIT_SEC:-120}" snapshot-reset collect
_rc=$?
if [ "$_rc" -eq 76 ]; then
  error -c cli,vlan "MAC Refresh: failed to publish observation generations"
  MAC_REFRESH_FAIL_MSG="MAC shield refresh could not be queued; see the VLAN log for details"
  exit 1
fi

if [ "$_rc" -eq 0 ]; then
  _status=$(sh "$WORKER" status 2>/dev/null | tr '\n' ';' | sed 's/;*$//')
  info -c cli,vlan "MAC Refresh: complete - ${_status:-observation generations complete}"
  merv_action_progress_update finish 1 1 98 \
    "Finalizing MAC Shield refresh..."
  exit 0
fi

_status=$(sh "$WORKER" status 2>/dev/null | tr '\n' ';' | sed 's/;*$//')
case "$_status" in
  *worker_result=cleanup_failed*)
    error -c cli,vlan "MAC Refresh: cleanup/recovery failed (rc=$_rc); data may have been published - ${_status:-status unavailable}"
    MAC_REFRESH_FAIL_MSG="MAC shield refresh cleanup failed; recovery may be required (see VLAN log)"
    ;;
  *)
    if [ "$_rc" -eq 75 ]; then
      MAC_REFRESH_FAIL_MSG="MAC shield refresh deferred while another router action is active; try again shortly"
    fi
    warn -c cli,vlan "MAC Refresh: deferred/failed (rc=$_rc); pending generation retained - ${_status:-status unavailable}"
    ;;
esac
exit "$_rc"

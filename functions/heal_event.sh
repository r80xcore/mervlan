#!/bin/sh
#
# ============================================================================ #
#                                                                              #
#   /$$      /$$                     /$$    /$$ /$$        /$$$$$$  /$$   /$$  #
#  | $$$    /$$$                    | $$   | $$| $$       /$$__  $$| $$$ | $$  #
#  | $$$$  /$$$$  /$$$$$$   /$$$$$$ | $$   | $$| $$      | $$  \ $$| $$$$| $$  #
#  | $$ $$/$$ $$ /$$__  $$ /$$__  $$|  $$ / $$/| $$      | $$$$$$$$| $$ $$ $$  #
#  | $$  $$$| $$| $$$$$$$$| $$  \__/ \  $$ $$/ | $$      | $$__  $$| $$  $$$$  #
#  | $$\  $ | $$| $$_____/| $$        \  $$$/  | $$      | $$  | $$| $$\  $$$  #
#  | $$ \/  | $$|  $$$$$$$| $$         \  $/   | $$$$$$$$| $$  | $$| $$ \  $$  #
#  |__/     |__/ \_______/|__/          \_/    |________/|__/  |__/|__/  \__/  #
#                                                                              #
# ============================================================================ #
#                  - File: heal_event.sh || version="0.84"                     #
# ============================================================================ #
# - Purpose:    Automated healing of VLAN configurations called by with        #
#               cooldown to avoid rapid retriggers. Called if invoked by       #
#               the service-event wrapper.                                     #
# ============================================================================ #
#                                                                              #
# The fixed five-minute trigger can defer full Heal before loading any library.
# Match only a unique string member of the root General object. Tokenize JSON
# so compact files, nested objects and escaped text cannot shadow the setting.
_heal_cron_start=
if [ "$#" -eq 1 ] && [ "$1" = cron ]; then
  _heal_cron_base="${MERV_BASE:-/jffs/addons/mervlan}"
  _heal_cron_minutes=$(LC_ALL=C awk '
    BEGIN { depth = 0; want[0] = "root" }
    {
      rest = $0
      while (length(rest)) {
        if (sub(/^[ \t\r]+/, "", rest)) continue
        first = substr(rest, 1, 1)
        if (first == "\"") {
          if (!match(rest, /^"[^"\\[:cntrl:]]*"/) &&
              !match(rest, /^"([^"\\[:cntrl:]]|\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]))*"/)) exit 1
        } else if (index("[]{}:,", first)) RLENGTH = 1
        else if (!match(rest, /^(true|false|null|-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?)/)) exit 1
        token = substr(rest, 1, RLENGTH)
        rest = substr(rest, RLENGTH + 1)
        state = want[depth]
        if (state == "root" && token != "{") exit 1
        if ((state == "first" || state == "next") && token == close_token[depth]) {
          if (depth == 2 && general) {
            if (!interval) exit 1
            general = 0
          }
          depth--
        } else if (state == "next" && token == ",") {
          want[depth] = close_token[depth] == "}" ? "key" : "value"
        } else if (state == "colon" && token == ":") {
          want[depth] = "value"
        } else if (state == "key" || (state == "first" && close_token[depth] == "}")) {
          if (token !~ /^"/) exit 1
          if ((depth == 1 || (depth == 2 && general)) && index(token, "\\")) exit 1
          key[depth] = token
          want[depth] = "colon"
        } else if (state == "root" || state == "first" || state == "value") {
          if (token ~ /^[]}:,]$/) exit 1
          if (depth == 1 && key[depth] == "\"General\"") {
            if (general_seen++ || token != "{") exit 1
            general = 1
          }
          if (depth == 2 && general && key[depth] == "\"HEAL_CRON_MINUTES\"") {
            if (interval || token !~ /^"(10|15|30|45|60)"$/) exit 1
            interval = substr(token, 2, 2)
          }
          want[depth] = depth ? "next" : "end"
          if (token == "{" || token == "[") {
            close_token[++depth] = token == "{" ? "}" : "]"
            want[depth] = "first"
          }
        } else exit 1
      }
    }
    END {
      if (depth || want[0] != "end") exit 1
      if (interval) print interval
    }
  ' "$_heal_cron_base/settings/settings.json" 2>/dev/null) || _heal_cron_minutes=
  if [ -n "$_heal_cron_minutes" ]; then
    _heal_cron_stamp=/tmp/mervlan_tmp/locks/vlan_heal_cron.last
    _heal_cron_epoch_valid() {
      case "$1" in ''|0*|*[!0-9]*) return 1 ;; esac
      # Check ten-digit epochs in pieces that fit even in a 32-bit shell.
      [ "${#1}" -lt 10 ] && return 0
      [ "${#1}" -eq 10 ] && { [ "${1%?}" -lt 214748364 ] ||
        { [ "${1%?}" -eq 214748364 ] && [ "${1#?????????}" -le 7 ]; }; }
    }

    # Keep extra trailing newlines visible to the validator.
    _heal_cron_now=$(date +%s 2>/dev/null && printf '.') || _heal_cron_now=
    _heal_cron_now=${_heal_cron_now%'.'}
    _heal_cron_now=${_heal_cron_now%'
'}
    if _heal_cron_epoch_valid "$_heal_cron_now"; then
      _heal_cron_start=$_heal_cron_now
      # Check the byte count as read can discard NULs and stops at one line.
      _heal_cron_last=
      _heal_cron_newline=1
      if [ -f "$_heal_cron_stamp" ] && [ ! -L "$_heal_cron_stamp" ] &&
         { IFS= read -r _heal_cron_last 2>/dev/null <"$_heal_cron_stamp" || _heal_cron_newline=0; } &&
         _heal_cron_epoch_valid "$_heal_cron_last" &&
         [ "$(wc -c 2>/dev/null <"$_heal_cron_stamp")" -eq "$((${#_heal_cron_last} + _heal_cron_newline))" ] 2>/dev/null &&
         [ "$_heal_cron_last" -le "$_heal_cron_start" ] &&
         [ "$((_heal_cron_start - _heal_cron_last))" -lt "$((_heal_cron_minutes * 60 - 60))" ]; then
        # Preserve the five-minute settings retry even when full Heal is deferred.
        if [ -e "${MERV_SETTINGS_RECONCILE_FILE:-${MERV_STATE_ROOT:-/jffs/addons/mervlan_state}/settings_reconcile.state}" ] &&
           [ -x "$_heal_cron_base/functions/settings_reconcile.sh" ]; then
          sh "$_heal_cron_base/functions/settings_reconcile.sh" due >/dev/null 2>&1 || :
        fi
        exit 0
      fi
    fi
  fi
fi

_heal_cron_publish_stamp() (
  [ -n "${HEAL_LOCK_NONCE:-}" ] && [ ! -d "$_heal_cron_stamp" ] || exit 0
  _heal_cron_tmp="$_heal_cron_stamp.tmp.$HEAL_LOCK_NONCE"
  umask 077
  (set -C; : >"$_heal_cron_tmp") || exit 0
  if ! printf '%s\n' "$_heal_cron_start" >"$_heal_cron_tmp" ||
     ! mv -f "$_heal_cron_tmp" "$_heal_cron_stamp"; then
    rm -f "$_heal_cron_tmp"
  fi
) 2>/dev/null

# ================================================== MerVLAN environment setup #
: "${MERV_BASE:=/jffs/addons/mervlan}"
if { [ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -z "${LOG_SETTINGS_LOADED:-}" ]; } || \
   { [ -z "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ]; }; then
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_JSON_LOADED LIB_SSID_FILTER_LOADED LIB_MERVQT_LOADED LIB_OWNER_LOCK_LOADED LIB_MAC_SHIELD_SNAPSHOT_LOADED
fi
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_JSON_LOADED:-}" ]   || . "$MERV_BASE/settings/lib_json.sh"
[ -n "${LIB_SSID_FILTER_LOADED:-}" ] || . "$MERV_BASE/settings/lib_ssid_filter.sh"
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_owner_lock.sh" 2>/dev/null || true
# Graceful-degradation: load MERV_MAC enforcement libs if present.
# heal_event.sh degrades safely if the files are missing (partial install).
[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" 2>/dev/null || true
[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || true
[ -n "${LIB_NODE_RECONCILE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_node_reconcile.sh" 2>/dev/null || true
[ -n "${LIB_SETTINGS_RECONCILE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_settings_reconcile.sh" 2>/dev/null || true
[ -n "${LIB_MAC_SHIELD_SNAPSHOT_LOADED:-}" ] || . "$MERV_BASE/settings/mac_shield_snapshot.sh" 2>/dev/null || true
[ -n "${LIB_BR0_GUARD_LOADED:-}" ] || . "$MERV_BASE/settings/lib_br0_guard.sh" 2>/dev/null || true
[ -n "${LIB_RADIO_LOADED:-}" ] || . "$MERV_BASE/settings/lib_radio.sh" 2>/dev/null || true
# =========================================== End of MerVLAN environment setup #
. /usr/sbin/helper.sh

if ! type merv_update_mutation_blocked >/dev/null 2>&1; then
  error -c vlan "Heal refused: maintenance classifier unavailable"
  exit 75
fi
if merv_update_mutation_blocked; then
  info -c vlan "Heal deferred: Update/Repair maintenance is active"
  exit 0
fi
# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT

# Bootstrap hardware layout (MAX_SSIDS, ETH_PORTS) similar to mervlan_manager.sh
: "${HW_SETTINGS_FILE:=$SETTINGS_FILE}"

if [ -z "${MAX_SSIDS:-}" ]; then
  MAX_SSIDS=$(json_get_int MAX_SSIDS 0 "$HW_SETTINGS_FILE")
fi
if type merv_cap_ssids >/dev/null 2>&1; then
  MAX_SSIDS=$(merv_cap_ssids "$MAX_SSIDS" "$HW_SETTINGS_FILE")
else
  [ -z "$MAX_SSIDS" ] && MAX_SSIDS=12
  [ "$MAX_SSIDS" -gt 16 ] 2>/dev/null && MAX_SSIDS=16
fi

if [ -z "${ETH_PORTS:-}" ]; then
  ETH_PORTS=$(json_get_section_array "Hardware" "ETH_PORTS" "$HW_SETTINGS_FILE")
  [ -z "$ETH_PORTS" ] && ETH_PORTS=$(json_get_array ETH_PORTS "$HW_SETTINGS_FILE")
fi

# Initialize SSID filter based on node identity (affects which VLAN slots we consider)
MERV_IS_NODE="$(json_get_scalar IS_NODE "$SETTINGS_FILE")"
MERV_NODE_ID="$(json_get_scalar NODE_ID "$SETTINGS_FILE")"
ssid_filter_init "$MERV_NODE_ID"
# ============================================================================ #
#                          INITIALIZATION & SETUP                              #
# Establish locks to prevent concurrent execution, implement cooldown and      #
# debounce mechanisms to avoid rapid re-triggers, and verify VLAN              #
# configurations exist before proceeding.                                      #
# ============================================================================ #

# ============================================================================ #
#                             HELPER FUNCTIONS                                 #
# Utility functions for VLAN validation, service monitoring, and config        #
# consistency checks.                                                          #
# ============================================================================ #

trim_spaces() {
  printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

to_lower() {
  printf '%s' "$1" | tr 'A-Z' 'a-z'
}

is_number() {
  local v
  v=$(trim_spaces "$1")
  case "$v" in
    ''|*[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

sanitize_epoch() {
  local v
  v=$(trim_spaces "$1")
  is_number "$v" || v=0
  printf '%s' "${v:-0}"
}

# ============================================================================ #
# any_vlan_configured                                                          #
# Scan settings.json for any numeric VLAN assignments (2–4094) on logical      #
# Ethernet ports or SSIDs. Returns 0 if found, 1 for known-empty, and 2 when   #
# configuration state is unknown. Used as the early Heal guard.                #
# ============================================================================ #
any_vlan_configured() {
  # Ensure MAX_SSIDS is numeric; fallback to 12 if unset
  local max_ssids idx i vlan token
  max_ssids=$(sanitize_epoch "$MAX_SSIDS")
  [ "$max_ssids" -ge 1 ] 2>/dev/null || max_ssids=12

  # Check logical Ethernet policy independently from the physical ETH_PORTS map.
  idx=1
  while [ "$idx" -le 8 ]; do
    vlan=$(merv_effective_eth_vlan "$idx" "$SETTINGS_FILE" "${MERV_NODE_ID:-none}") || {
      error -c vlan "Heal: Ethernet policy is unknown for logical port $idx"
      return 2
    }
    vlan=$(trim_spaces "$vlan")
    token=$(to_lower "$vlan")
    case "$token" in
      none|trunk) ;;
      *)
        if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
          return 0
        fi
        error -c vlan "Heal: invalid Ethernet policy for logical port $idx"
        return 2
        ;;
    esac
    idx=$((idx+1))
  done

  # Check SSID VLANs from VLAN pool (VLAN_01..VLAN_NN, filtered by node assignment)
  # We only care if any VLAN_NN is a valid VLAN ID assigned to this node.
  local i=1 vlan tmp
  while [ $i -le "$max_ssids" ]; do
    # Use filtered accessor to respect node assignment
    vlan=$(get_vlan_slot_value "$i" "$SETTINGS_FILE")
    # Check for fatal filter condition after first accessor call
    if [ "$i" -eq 1 ] && [ "${SSID_FILTER_FATAL:-0}" = "1" ]; then
      error -c vlan "Heal: aborting due to SSID filter fatal condition (MAX_SSIDS not set)"
      return 2
    fi
    vlan=$(trim_spaces "$vlan")
    if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
      return 0
    fi
    i=$((i+1))
  done

  return 1
}

# ============================================================================ #
#                         PRE-EXECUTION VALIDATION                             #
# Fast-path exit if no VLANs configured, establish lock to prevent concurrent  #
# execution, and initialize cooldown/debounce mechanisms.                      #
# ============================================================================ #

# Ensure locks directory exists for all lock/cooldown files
mkdir -p "$LOCKDIR" 2>/dev/null

# Reuse the wireless safety-net check when orchestration blocks a restart.
# Only original events qualify, so a busy deferred check falls back to cron.
heal_schedule_recheck() {
  case "${1:-}" in
    restart_wireless*|wireless*|restart_wl*|wl_restart|wl_start|\
    wl*_restart|wl*_start|wl*_down|wl*_up) ;;
    restart_lan*|lan_restart|lan_start|restart_net*|net_restart|net_start)
      [ "${2:-}" = orchestration ] || return 0
      ;;
    *) return 0 ;;
  esac

  info -c vlan "Heal: scheduling deferred recheck in 90s for [$1]"
  (
    trap - EXIT INT TERM
    sleep 90 || exit 0
    type merv_owner_lock_state >/dev/null 2>&1 || exit 0
    case "$(merv_owner_lock_state "$LOCKDIR/mervlan_manager.lock")" in
      live|incomplete-grace|unknown) exit 0 ;;
    esac
    sh "$MERV_BASE/functions/heal_event.sh" "deferred_$1"
  ) </dev/null >/dev/null 2>&1 &
}

# Pre-lock deferral: avoid flashing vlan_event.lock into obs_config_observable
# while execute_nodes is active, and avoid the vlan_event.lock vs
# observation/worker.lock inversion on periodic cron ticks. Observation alone
# does not suppress real service events.
if type merv_owner_lock_state >/dev/null 2>&1; then
  case "$(merv_owner_lock_state "$LOCKDIR/execute_nodes.lock")" in
    live|incomplete-grace)
      heal_schedule_recheck "${1:-}" orchestration
      info -c vlan "Heal: skipping [${1:-initial}] because execute_nodes is active"
      exit 0
      ;;
  esac
  if [ "$#" -eq 1 ] && [ "$1" = cron ]; then
    case "$(merv_owner_lock_state "$LOCKDIR/observation/worker.lock")" in
      live|incomplete-grace)
        info -c vlan "Heal: deferring [cron] because observation worker is active"
        exit 0
        ;;
    esac
  fi
fi

# Hard mutex via the shared lock primitive (lib_owner_lock.sh). This is the same
# implementation the manager uses: atomic mkdir plus a complete process
# identity record. Non-blocking (max_wait_iters=0): heal skips on contention
# rather than queueing. A crashed heal is quarantined only after its recorded
# owner is proven dead or PID-reused.
LOCK="$LOCKDIR/vlan_event.lock"
HEAL_LOCK_STALE_SEC="${HEAL_LOCK_STALE_SEC:-${MERV_HEAL_LOCK_STALE_SEC:-180}}"
HEAL_DHCP_TOKEN=""
HEAL_EXIT_REASON="process-exit"
HEAL_IFACE_VID_CACHE_ENABLED=0
# BEGIN MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT
heal_cleanup_on_exit() {
  _heal_cleanup_rc=$?
  _heal_cleanup_failed=0
  if [ "${HEAL_IFACE_VID_CACHE_ENABLED:-0}" -eq 1 ]; then
    if type merv_iface_vid_cache_disable >/dev/null 2>&1 &&
       merv_iface_vid_cache_disable >/dev/null 2>&1; then
      HEAL_IFACE_VID_CACHE_ENABLED=0
    else
      _heal_cleanup_failed=1
      error -c vlan "Heal cleanup could not disable its iface-to-VID cache; best-effort state cleanup failed"
    fi
  elif type merv_nvram_inventory_invalidate >/dev/null 2>&1; then
    merv_nvram_inventory_invalidate >/dev/null 2>&1 || _heal_cron_start=
  fi
  if [ -n "${HEAL_DHCP_TOKEN:-}" ]; then
    if merv_dhcp_hold_abandon "$HEAL_DHCP_TOKEN" "${HEAL_EXIT_REASON}-${_heal_cleanup_rc}" >/dev/null 2>&1; then
      HEAL_DHCP_TOKEN=""
    else
      _heal_cleanup_failed=1
      error -c vlan "Heal cleanup could not resolve its DHCP hold; safety state was retained"
    fi
  fi
  if [ "${HEAL_LOCK_ACQUIRED:-0}" -eq 1 ] &&
     type merv_owner_lock_release >/dev/null 2>&1 &&
     merv_owner_lock_release "$LOCK" "${HEAL_LOCK_NONCE:-}" 2>/dev/null; then
    HEAL_LOCK_ACQUIRED=0
  elif [ "${HEAL_LOCK_ACQUIRED:-0}" -eq 1 ]; then
    _heal_cleanup_failed=1
    error -c vlan "Heal cleanup could not release its owner lock; recovery is required"
  fi
  # Preserve an original failure code when cleanup also fails. A successful
  # path still reports cleanup failure so retained protection is not hidden.
  if [ "$_heal_cleanup_failed" -ne 0 ] && [ "$_heal_cleanup_rc" -eq 0 ]; then
    _heal_cleanup_rc=1
  fi
  if [ "$_heal_cleanup_rc" -eq 0 ] && type heal_cron_after_release >/dev/null 2>&1; then
    heal_cron_after_release
  fi
  return "$_heal_cleanup_rc"
}
# END MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT
# BEGIN MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT
if type merv_owner_lock_acquire >/dev/null 2>&1; then
  if merv_owner_lock_acquire "$LOCK" "$HEAL_LOCK_STALE_SEC" 0 "vlan_event"; then
    HEAL_LOCK_ACQUIRED=1
    HEAL_LOCK_NONCE="${MERV_LOCK_NONCE:-}"
    trap 'HEAL_EXIT_REASON=signal-int; exit 130' INT
    trap 'HEAL_EXIT_REASON=signal-term; exit 143' TERM
    trap 'heal_cleanup_on_exit; _heal_exit_rc=$?; trap - EXIT; exit "$_heal_exit_rc"' EXIT
  else
    ! merv_update_mutation_blocked && type merv_dhcp_handoff_coalesce >/dev/null 2>&1 &&
      merv_dhcp_handoff_coalesce heal manager duplicate-heal >/dev/null 2>&1 || :
    info -c vlan "Heal: skipping [${1:-initial}] — vlan_event.lock held by another instance"
    exit 0
  fi
else
  error -c vlan "Heal: owner-aware lock support is unavailable; refusing to run"
  exit 1
fi

# Recheck after owning vlan_event.lock to close the admission/lock race.
# heal_cleanup_on_exit releases this runtime lock on refusal.
if ! type merv_update_mutation_blocked >/dev/null 2>&1 ||
   merv_update_mutation_blocked; then
  info -c vlan "Heal deferred after runtime-lock admission: maintenance active or unverifiable"
  exit 75
fi
# Reconcile before early exits, under the Heal lock and after maintenance
# admission. The reconciler only takes the inner DHCP state lock.
_heal_recovery_pending=0
if type merv_dhcp_hold_reconcile >/dev/null 2>&1; then
  if ! merv_dhcp_hold_reconcile heal-start >/dev/null 2>&1; then
    _heal_cron_start=
    warn -c vlan "Heal: DHCP ownership reconciliation reported an unresolved fault"
  elif [ -n "${MERV_DHCP_HOLD_STATE_ROOT:-}" ] && [ -f "$MERV_DHCP_HOLD_STATE_ROOT/recovery.pending" ]; then
    _heal_recovery_pending=1
  fi
fi

# END MERVLAN_HEAL_LOCK_ADMISSION_CONTRACT

# Fast path: distinguish known-empty settings from unknown configuration state.
_any_vlan_rc=0
any_vlan_configured || _any_vlan_rc=$?
case "$_any_vlan_rc" in
  0)
    ;;
  1)
    info -c cli,vlan "Heal: no VLANs configured in settings; exiting"
    exit 0
    ;;
  *)
    error -c vlan "Heal: VLAN configuration state is unknown; refusing to run"
    exit 1
    ;;
esac

# Release the Heal lock on exit if Manager is already busy.
# Uses the shared lock-state helper so a CRASHED manager (lock dir left behind
# with a dead/absent PID) cannot block every future heal forever — that was the
# old failure mode that required a manual cleanup or reboot.
MANAGER_LOCK="$LOCKDIR/mervlan_manager.lock"
if type merv_owner_lock_state >/dev/null 2>&1; then
  _mgr_state=$(merv_owner_lock_state "$MANAGER_LOCK")
else
  # The owner-aware lock contract is mandatory for mutating heal work.
  error -c vlan "Heal: owner-aware lock support is unavailable; refusing to run"
  exit 1
fi
case "$_mgr_state" in
  live|incomplete-grace|unknown)
    type merv_dhcp_handoff_coalesce >/dev/null 2>&1 &&
      merv_dhcp_handoff_coalesce heal manager manager-active >/dev/null 2>&1 || :
    info -c vlan "Heal: skipping [${1:-initial}] because mervlan_manager is active (${_mgr_state})"
    exit 0
    ;;
  dead|reused)
    warn -c vlan "Heal: mervlan_manager.lock has a dead owner; continuing without deleting it"
    ;;
  absent)
    :
    ;;
  *)
    error -c vlan "Heal: invalid manager lock state '${_mgr_state}'; refusing to run"
    exit 1
    ;;
esac

# Defer throughout multi-node orchestration (Phases 1-4, including nodes-only
# and post-apply observation after local mervlan_manager.lock is released).
EXEC_NODES_LOCK="$LOCKDIR/execute_nodes.lock"
_exec_nodes_state=$(merv_owner_lock_state "$EXEC_NODES_LOCK")
case "$_exec_nodes_state" in
  live|incomplete-grace|unknown)
    heal_schedule_recheck "${1:-}" orchestration
    info -c vlan "Heal: skipping [${1:-initial}] because execute_nodes is active (${_exec_nodes_state})"
    exit 0
    ;;
  dead|reused)
    warn -c vlan "Heal: execute_nodes.lock has a dead owner; continuing without deleting it"
    ;;
  absent)
    :
    ;;
  *)
    error -c vlan "Heal: invalid execute_nodes lock state '${_exec_nodes_state}'; refusing to run"
    exit 1
    ;;
esac

if type merv_observation_wait_idle >/dev/null 2>&1 &&
   ! merv_observation_wait_idle "${MERV_OBSERVATION_WAIT_SEC:-120}"; then
  warn -c vlan "Heal: observation worker did not become idle; event remains for the next health tick"
  exit 0
fi

# ============================================================================ #
#                         COOLDOWN & DEBOUNCE LOGIC                            #
# Implement rate limiting to prevent rapid re-triggers of vlan_manager.sh      #
# (90-second minimum interval) and event debouncing (2-second minimum).        #
# ============================================================================ #

# Cooldown file tracks last vlan_manager execution time (prevents thrashing)
COOLDOWN_FILE="$LOCKDIR/vlan_heal.last"
COOLDOWN_SEC=90
# Delay between config checks during retry (allows interfaces to settle)
VLAN_SETTLE_DELAY="${VLAN_SETTLE_DELAY:-3}"
VLAN_SETTLE_DELAY=$(sanitize_epoch "$VLAN_SETTLE_DELAY")
[ "$VLAN_SETTLE_DELAY" -ge 1 ] 2>/dev/null || VLAN_SETTLE_DELAY=3

# Health heartbeat and mismatch tracking for cron-based monitoring
HEALTH_OK_FILE="$LOCKDIR/vlan_health_ok.last"
HEALTH_LOG_INTERVAL_SEC=$((12 * 3600)) # 12 hours
LAST_MISMATCH_FILE="$LOCKDIR/vlan_last_mismatch.last"

# ============================================================================ #
# heal_allowed                                                                 #
# Check if sufficient time has elapsed (COOLDOWN_SEC) since last vlan_manager  #
# invocation. Returns 0 if heal allowed.                                       #
# ============================================================================ #
heal_allowed() {
  local now last_raw last
  now=$(date +%s)
  
  # Read timestamp of last heal; default to 0 (epoch) if file doesn't exist
  last_raw=$(cat "$COOLDOWN_FILE" 2>/dev/null || echo 0)
  last=$(sanitize_epoch "$last_raw")
  # Return success if elapsed time >= cooldown threshold
  [ $((now - last)) -ge "$COOLDOWN_SEC" ]
}

# ============================================================================ #
# mark_heal                                                                    #
# Record current timestamp in cooldown file to mark when vlan_manager was      #
# invoked. Used to enforce rate-limiting for subsequent heal attempts.         #
# ============================================================================ #
mark_heal() {
  date +%s > "$COOLDOWN_FILE"
}


heal_request_dhcp_recovery() {
  local lock
  [ "$heal_paused" = off ] || return 0
  _heal_cron_start=
  heal_allowed && ! merv_update_mutation_blocked || return 0
  for lock in mervlan_manager.lock execute_nodes.lock observation/worker.lock mervlan_action.lock; do
    # The worker directory is created lazily on first observation.
    if [ "$lock" = observation/worker.lock ] && [ ! -e "$LOCKDIR/observation" ] &&
       [ ! -L "$LOCKDIR/observation" ]; then
      continue
    fi
    [ "$(merv_owner_lock_state "$LOCKDIR/$lock")" = absent ] || return 0
  done
  merv_dhcp_hold_reconcile heal-recovery &&
    [ "${MERV_DHCP_MANAGER_RECOVERY:-0}" = 1 ] || return 0
  mark_heal || return 0
  warn -c vlan "Heal: VLAN placement healthy but manager DHCP failsafe remains, requesting verified Apply"
  "$VLAN_MANAGER" </dev/null >/dev/null 2>&1 &
}

record_mismatch() {
  date +%s > "$LAST_MISMATCH_FILE"
}

log_health_if_needed() {
  local now last_ok_raw last_ok last_m_raw last_m since_ts hours since_str

  now=$(date +%s)
  last_ok_raw=$(cat "$HEALTH_OK_FILE" 2>/dev/null || echo 0)
  last_ok=$(sanitize_epoch "$last_ok_raw")

  if [ $((now - last_ok)) -lt "$HEALTH_LOG_INTERVAL_SEC" ]; then
    return 0
  fi

  if [ -n "${1:-}" ]; then
    info -c vlan "$1"
    printf '%s\n' "$now" > "$HEALTH_OK_FILE"
    return 0
  fi

  last_m_raw=$(cat "$LAST_MISMATCH_FILE" 2>/dev/null || echo 0)
  last_m=$(sanitize_epoch "$last_m_raw")

  if [ "$last_m" -gt 0 ]; then
    since_ts="$last_m"
  else
    since_ts="$now"
  fi

  hours=$(( (now - since_ts) / 3600 ))
  [ "$hours" -lt 0 ] && hours=0

  since_str=$(date -d "@$since_ts" '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date '+%Y-%m-%d %H:%M:%S')

  info -c vlan "Heal: no VLAN damage since ${since_str} (≈${hours}h ago)"

  printf '%s\n' "$now" > "$HEALTH_OK_FILE"
}

# ============================================================================ #
#                           VLAN VALIDATION LOGIC                              #
# Functions to query actual VLAN interfaces from kernel and expected VLANs     #
# from settings.json, then compare for mismatches.                             #
# ============================================================================ #

# ============================================================================ #
# actual_vlans_from_kernel                                                     #
# Enumerate bridge interfaces (br1, br2, ...) currently active in the kernel   #
# by scanning /sys/class/net. Excludes br0 (main LAN bridge). Returns sorted   #
# numeric list of VLAN IDs.                                                    #
# ============================================================================ #
bridge_has_members() {
  local br member has_edge members count
  br="$1"

  [ -d "/sys/class/net/$br/brif" ] || return 1

  members=$(ls "/sys/class/net/$br/brif" 2>/dev/null)
  [ -n "$members" ] || return 1

  count=0
  has_edge=0
  for member in $members; do
    count=$((count + 1))
    case "$member" in
      eth0|eth0.*|vlan[0-9]*|bond[0-9]*) ;;  # Uplink/WAN only - don't count as edge
      eth[0-9]*) has_edge=1 ;;  # LAN port or LAN VLAN subinterface (trunk) - count as edge
      wl*|ra*|ath*|psta*|apcli*|lan*|wan*) has_edge=1 ;;  # Wireless/client interfaces
      *) has_edge=1 ;;
    esac
  done

  [ "$count" -gt 0 ] && [ "$has_edge" -eq 1 ]
}

actual_vlans_from_kernel() {
  local br name

  for br in /sys/class/net/br[0-9]*; do
    [ -e "$br" ] || continue
    name="${br##*/}"
    [ "$name" = "br0" ] && continue

    if bridge_has_members "$name"; then
      printf '%s\n' "${name#br}"
    fi
  done | sort -n
}

# ============================================================================ #
# wl_leaked_to_br0                                                             #
# Detect the restart_wireless race condition where firmware dumps wireless     #
# SSID subinterfaces back into br0 while trunk subinterfaces keep VLAN bridges #
# alive, causing bridge_has_members / actual_vlans_from_kernel to report a     #
# false-positive healthy state.                                                #
#                                                                              #
# Logic: only flag a leak when BOTH conditions hold simultaneously:            #
#   1. At least one wl*.* (or ra*.*|ath*.*) subinterface is present in br0    #
#   2. No such subinterface exists in ANY non-br0 VLAN bridge                 #
#                                                                              #
# This dual condition self-filters unmanaged guest networks: if wl0.2 is a    #
# native Asuswrt guest legitimately in br0, but MerVLAN's wl0.1 is correctly  #
# in br5, condition 2 is false and no alert fires. Post-heal, once the managed #
# interfaces are restored to their VLAN bridges, condition 2 flips false again #
# and the check clears — no infinite loop.                                     #
#                                                                              #
# Returns 0 (true) if a leak is detected, 1 (false) otherwise.                #
# ============================================================================ #
wl_leaked_to_br0() {
  local iface_path iface has_wl_in_br0 has_wl_in_vlan br_path

  has_wl_in_br0=0
  has_wl_in_vlan=0

  # Condition 1: any wl*.* subinterface in br0?
  for iface_path in /sys/class/net/br0/brif/*; do
    [ -e "$iface_path" ] || continue
    iface="${iface_path##*/}"
    case "$iface" in
      wl*.*|ra*.*|ath*.*)
        has_wl_in_br0=1
        break
        ;;
    esac
  done

  [ "$has_wl_in_br0" -eq 1 ] || return 1

  # Condition 2: no wl*.* subinterface in any VLAN bridge (br1..br9*)?
  for br_path in /sys/class/net/br[1-9]*/brif; do
    [ -d "$br_path" ] || continue
    for iface_path in "$br_path"/*; do
      [ -e "$iface_path" ] || continue
      iface="${iface_path##*/}"
      case "$iface" in
        wl*.*|ra*.*|ath*.*)
          has_wl_in_vlan=1
          break 2
          ;;
      esac
    done
  done

  [ "$has_wl_in_vlan" -eq 0 ]
}

# ============================================================================ #
# check_wl_iface_placements                                                    #
# Per-interface leak detector using settings-derived expected placements.      #
# Checks each config-expected wl subinterface individually:                    #
#   - If in br0: report a per-interface leak                                   #
#   - If in correct VLAN bridge: report as correct                             #
#   - If in neither: log at debug level (may be restarting; not a hard fail)  #
#                                                                              #
# Returns 0 if ALL expected interfaces are in their correct VLAN bridge.       #
# Returns 1 on any mismatch (at least one interface is in br0).                #
#                                                                              #
# Unlike wl_leaked_to_br0, this fires even when only SOME interfaces leaked    #
# (e.g. native guest SSID keeps condition 2 of wl_leaked_to_br0 false).       #
# ============================================================================ #
check_wl_iface_placements() {
  local pairs iface vid ok

  ok=1
  pairs=$(merv_iface_vid_list 2>/dev/null) || {
    error -c vlan "Placement: expected managed VAP state is unknown"
    return 1
  }
  [ -n "$pairs" ] || return 0
  merv_nvram_inventory_read || return 1

  while IFS=' ' read -r iface vid; do
    [ -n "$iface" ] && [ -n "$vid" ] || continue

    if merv_nvram_guest_lookup disabled-iface "$iface"; then
      if ! merv_dormant_vap_bridge_safe "$iface" "$vid"; then
        warn -c vlan "Placement: dormant $iface has unsafe bridge membership"
        ok=0
      fi
    elif [ -e "/sys/class/net/br${vid}/brif/$iface" ]; then
      # Correctly placed in its VLAN bridge
      continue
    elif [ -e "/sys/class/net/br0/brif/$iface" ]; then
      warn -c vlan "Placement: $iface expected br${vid} but is in br0 — restart_wireless race suspected"
      ok=0
    else
      # Called after wait_for_rc_quiet — rc is settled, so "no bridge" means
      # the VAP detached (firmware brought it down or a flush left it orphan).
      # Treat as a hard mismatch so heal re-applies bridge membership instead
      # of leaving the client population stranded until the next reboot.
      warn -c vlan "Placement: $iface expected br${vid} but found in neither bridge — VAP detached"
      ok=0
    fi
  done <<_PAIRS_
$pairs
_PAIRS_

  [ "$ok" -eq 1 ]
}

# A live VLAN bridge alone is not evidence that its configured physical
# access port is on that bridge. Resolve node-aware Ethernet policy and prove
# exclusive bridge membership for every numeric managed port.
check_managed_eth_placements() {
  local pairs iface vid bad

  pairs=$(merv_managed_eth_iface_vid_list "$SETTINGS_FILE" "${MERV_NODE_ID:-none}" 2>/dev/null) || {
    error -c vlan "Placement: expected managed Ethernet state is unknown"
    return 1
  }
  [ -n "$pairs" ] || return 0
  bad=0
  while IFS=' ' read -r iface vid; do
    [ -n "$iface" ] && [ -n "$vid" ] || continue
    if [ ! -d "/sys/class/net/$iface" ]; then
      warn -c vlan "Placement: managed Ethernet $iface is absent"
      bad=1
    elif ! merv_exact_bridge_membership "$iface" "$vid"; then
      warn -c vlan "Placement: managed Ethernet $iface is not exclusively in br${vid}"
      bad=1
    fi
  done <<_ETH_PAIRS_
$pairs
_ETH_PAIRS_
  [ "$bad" -eq 0 ]
}

# ============================================================================ #
# evict_wl_from_br0                                                            #
# Pre-eviction guard: immediately removes wl subinterfaces from br0 before    #
# invoking the VLAN manager, closing the DHCP leak window that exists while   #
# the manager is detecting and repairing bridges. Brings each subinterface    #
# down first so clients cannot grab a br0 lease in the gap between the delif  #
# and the manager's brctl addif into the correct VLAN bridge.                 #
# Scoped to MERVLAN-managed interfaces only — firmware-owned interfaces (e.g. #
# AiMesh management SSIDs like wl0.1 on nodes) that legitimately belong in    #
# br0 are never touched.                                                       #
# ============================================================================ #
evict_wl_from_br0() {
  local iface iface_path evicted managed_ifaces
  evicted=0

  # Resolve MERVLAN-managed wl interfaces from settings + NVRAM.
  # Only these can leak to br0; firmware-owned AiMesh SSIDs must be left alone.
  managed_ifaces=""
  if type merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
    pairs=$(merv_iface_vid_list 2>/dev/null) || return 1
    managed_ifaces=$(printf '%s\n' "$pairs" | awk '{print $1}')
  fi
  # Nothing to evict if no MERVLAN-managed wl interfaces are configured.
  [ -n "$managed_ifaces" ] || return 0

  for iface_path in /sys/class/net/br0/brif/wl*.*; do
    [ -e "$iface_path" ] || continue
    iface="${iface_path##*/}"
    # Skip firmware-owned interfaces (not in MERVLAN-managed set)
    printf '%s\n' "$managed_ifaces" | grep -qxF "$iface" || continue
    wl -i "$iface" down 2>/dev/null
    brctl delif br0 "$iface" 2>/dev/null
    info -c vlan "Heal: pre-evicted $iface from br0 (DHCP gate)"
    evicted=$((evicted + 1))
  done
  [ "$evicted" -gt 0 ] && info -c vlan "Heal: evicted ${evicted} wl subinterface(s) from br0"
  return 0
}

# Script-level state for repair-log deduplication — reset once per process invocation.
# restore_merv_qt_shield, merv_qt_ensure_expected_rules and the merv_dhcp_hold_*
# helpers now live in settings/lib_mervqt.sh (sourced above) so heal_event.sh,
# mervlan_manager.sh and the MERV_MAC snapshot all share one implementation and
# can never drift apart. The shared functions read MERV_DHCP_HOLD_CHAIN from
# var_settings.sh.

rc_queue_has() {
  [ -f /tmp/rc_service ] && grep -E "$1" /tmp/rc_service 2>/dev/null | grep -qv '^$'
}

rc_proc_busy() {
  ps w 2>/dev/null | grep -E "[s]ervice" | grep -E "$1" >/dev/null 2>&1
}

heal_wall_clock_now() {
  _heal_now=$(date +%s 2>/dev/null) || return 1
  case "$_heal_now" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$_heal_now"
}

heal_rc_busy() {
  rc_queue_has 'restart_wireless|start_lan|stop_lan|switch|httpd' >/dev/null 2>&1 || \
    rc_proc_busy 'restart_wireless|wlconf|start_lan|switch|httpd' >/dev/null 2>&1
}

# Use the same consolidated strict guard coordinator as manager. The fallback
# keeps heal compatible with older partial installs while preserving the
# existing QT/MAC/DHCP guard ordering when the coordinator is available.
heal_guard_tick() {
  local _hgt_rules=""
  if type merv_guard_tick >/dev/null 2>&1; then
    merv_guard_tick
    return $?
  fi
  if type _merv_ebtables_get_dump >/dev/null 2>&1; then
    _hgt_rules=$(_merv_ebtables_get_dump 2>/dev/null) || return 1
  elif type ebtables >/dev/null 2>&1; then
    _hgt_rules=$(ebtables -t filter -L 2>/dev/null) || return 1
  else
    return 1
  fi
  type restore_merv_qt_shield >/dev/null 2>&1 || return 1
  restore_merv_qt_shield "$_hgt_rules" || return $?
  if type restore_merv_mac_shield >/dev/null 2>&1; then
    restore_merv_mac_shield "$_hgt_rules" || return $?
  fi
  if type merv_dhcp_hold_restore_if_active >/dev/null 2>&1; then
    merv_dhcp_hold_restore_if_active || return $?
  fi
  return 0
}

# merv_iface_vid_cache_invalidate() also invalidates the process-scoped NVRAM
# inventory. If this invocation could not enable the derived cache, invalidate
# the underlying inventory directly so a post-restart mapping is still fresh.
heal_refresh_iface_vid_state() {
  if [ "${HEAL_IFACE_VID_CACHE_ENABLED:-0}" -eq 1 ]; then
    if type merv_iface_vid_cache_invalidate >/dev/null 2>&1; then
      merv_iface_vid_cache_invalidate || return $?
    else
      warn -c vlan "Heal: iface-to-VID cache invalidation helper unavailable after rc idle"
      return 1
    fi
  elif type merv_nvram_inventory_invalidate >/dev/null 2>&1; then
    merv_nvram_inventory_invalidate || return $?
  else
    warn -c vlan "Heal: NVRAM inventory invalidation helper unavailable after rc idle"
    return 1
  fi
  heal_guard_tick || return $?
  return 0
}

# This is only a cheap restart/teardown signal. It deliberately does not
# replace strict exact QT verification performed by heal_guard_tick().
heal_qt_structure_teardown_observed() {
  local _hqsto_dump="${1:-}"
  [ -n "$_hqsto_dump" ] || return 1
  type merv_ebtables_verify_parent_jumps >/dev/null 2>&1 || return 1
  if merv_ebtables_verify_parent_jumps "$_hqsto_dump" "$MERV_QT_CHAIN" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

# Poll for wireless teardown with a real wall-clock budget. Structural/RC
# observations are cheap; the strict guard runs once per one-second polling
# interval and the post-guard timestamp makes one slow guard unable to hide an
# exceeded deadline.
heal_wireless_preentry_wait() {
  local max_sec start now elapsed rules structural rc_active
  max_sec="${1:-5}"
  case "$max_sec" in ''|*[!0-9]*) max_sec=5 ;; esac
  start=$(heal_wall_clock_now) || {
    warn -c vlan "Heal: pre-entry wait could not acquire timestamp; failing closed"
    return 1
  }

  while :; do
    now=$(heal_wall_clock_now) || {
      warn -c vlan "Heal: pre-entry wait could not acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))
    if [ "$elapsed" -ge "$max_sec" ]; then
      info -c vlan "Heal: pre-entry timeout (${max_sec}s) — proceeding to rc wait"
      return 0
    fi

    rules=""
    if type _merv_ebtables_get_dump >/dev/null 2>&1; then
      rules=$(_merv_ebtables_get_dump 2>/dev/null || printf '')
    elif type ebtables >/dev/null 2>&1; then
      rules=$(ebtables -t filter -L 2>/dev/null || printf '')
    fi
    now=$(heal_wall_clock_now) || {
      warn -c vlan "Heal: pre-entry wait could not acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))
    if [ "$elapsed" -ge "$max_sec" ]; then
      info -c vlan "Heal: pre-entry timeout (${max_sec}s) — proceeding to rc wait"
      return 0
    fi

    structural=0
    [ -n "$rules" ] && heal_qt_structure_teardown_observed "$rules" && structural=1
    rc_active=0
    heal_rc_busy && rc_active=1

    now=$(heal_wall_clock_now) || {
      warn -c vlan "Heal: pre-entry wait could not acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))
    [ "$elapsed" -ge "$max_sec" ] && {
      info -c vlan "Heal: pre-entry timeout (${max_sec}s) — proceeding to rc wait"
      return 0
    }

    heal_guard_tick || return $?
    now=$(heal_wall_clock_now) || {
      warn -c vlan "Heal: pre-entry wait could not acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))

    if [ "$structural" -eq 1 ]; then
      info -c vlan "Heal: structural MERV_QT teardown detected after ${elapsed}s"
      return 0
    fi
    if [ "$rc_active" -eq 1 ] || heal_rc_busy; then
      info -c vlan "Heal: rc restart activity detected after ${elapsed}s"
      return 0
    fi
    if [ "$elapsed" -ge "$max_sec" ]; then
      info -c vlan "Heal: pre-entry timeout (${max_sec}s) — proceeding to rc wait"
      return 0
    fi
    sleep 1
  done
}

# Wall-clock protected delay for VLAN validation. A strict guard is performed
# at most once per second; the deadline is checked before and after each guard.
heal_protected_wait() {
  local duration start now elapsed
  duration="${1:-1}"
  case "$duration" in ''|*[!0-9]*) duration=1 ;; esac
  [ "$duration" -gt 0 ] || return 0
  start=$(heal_wall_clock_now) || return 1
  while :; do
    now=$(heal_wall_clock_now) || return 1
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))
    [ "$elapsed" -ge "$duration" ] && return 0
    heal_guard_tick || return $?
    now=$(heal_wall_clock_now) || return 1
    [ "$now" -lt "$start" ] && start="$now"
    elapsed=$((now - start))
    [ "$elapsed" -ge "$duration" ] && return 0
    sleep 1
  done
}

wait_for_rc_quiet() {
  local need_sec max_wait_sec quiet_since start now elapsed_wait elapsed_quiet
  local refresh_pending busy_before busy_after

  need_sec="${1:-6}"
  max_wait_sec="${2:-45}"
  case "$need_sec" in ''|*[!0-9]*) need_sec=6 ;; esac
  case "$max_wait_sec" in ''|*[!0-9]*) max_wait_sec=45 ;; esac

  info -c vlan "wait_for_rc_quiet: watching rc (need=${need_sec}s quiet, max=${max_wait_sec}s)"

  # Build/repair the pre-restart expected state once before timing starts.
  merv_qt_ensure_expected_rules || return $?
  start=$(heal_wall_clock_now) || {
    warn -c vlan "wait_for_rc_quiet: failed to acquire initial timestamp; failing closed"
    return 1
  }
  quiet_since=""
  refresh_pending=1

  while :; do
    now=$(heal_wall_clock_now) || {
      warn -c vlan "wait_for_rc_quiet: failed to acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    [ -n "$quiet_since" ] && [ "$now" -lt "$quiet_since" ] && quiet_since="$now"
    elapsed_wait=$((now - start))

    busy_before=0
    heal_rc_busy && busy_before=1
    if [ "$busy_before" -eq 1 ]; then
      quiet_since=""
      refresh_pending=1
    elif [ "$refresh_pending" -eq 0 ] && [ -n "$quiet_since" ] &&
         [ $((now - quiet_since)) -ge "$need_sec" ]; then
      elapsed_quiet=$((now - quiet_since))
      info -c vlan "wait_for_rc_quiet: rc quiet for ${elapsed_quiet}s; proceeding"
      return 0
    fi

    # A required first/post-RC refresh is allowed to complete even if the
    # deadline was reached at the preceding observation. Other idle work stops
    # at the deadline before another synchronous guard starts.
    if [ "$busy_before" -eq 0 ] && [ "$refresh_pending" -eq 1 ]; then
      heal_refresh_iface_vid_state || return $?
      refresh_pending=0
    elif [ "$elapsed_wait" -ge "$max_wait_sec" ]; then
      if [ "$busy_before" -eq 1 ]; then
        warn -c vlan "wait_for_rc_quiet: timeout after ${elapsed_wait}s while rc remains active; retaining DHCP protection"
        return 1
      fi
      warn -c vlan "wait_for_rc_quiet: timeout after ${elapsed_wait}s with rc idle; continuing to stable verification"
      return 0
    else
      heal_guard_tick || return $?
    fi

    # Sample after synchronous guard work. A busy->idle transition does not
    # start the quiet timer until the next pass invalidates/rebuilds mapping.
    now=$(heal_wall_clock_now) || {
      warn -c vlan "wait_for_rc_quiet: failed to acquire timestamp; failing closed"
      return 1
    }
    [ "$now" -lt "$start" ] && start="$now"
    [ -n "$quiet_since" ] && [ "$now" -lt "$quiet_since" ] && quiet_since="$now"
    busy_after=0
    heal_rc_busy && busy_after=1
    if [ "$busy_after" -eq 1 ]; then
      quiet_since=""
      refresh_pending=1
    elif [ "$busy_before" -eq 1 ]; then
      quiet_since=""
      refresh_pending=1
      continue
    else
      if [ -z "$quiet_since" ]; then
        quiet_since="$now"
      elif [ $((now - quiet_since)) -ge "$need_sec" ]; then
        elapsed_quiet=$((now - quiet_since))
        elapsed_wait=$((now - start))
        if [ "$elapsed_wait" -lt "$max_wait_sec" ]; then
          info -c vlan "wait_for_rc_quiet: rc quiet for ${elapsed_quiet}s; proceeding"
          return 0
        fi
      fi
      refresh_pending=0
    fi

    elapsed_wait=$((now - start))
    if [ "$elapsed_wait" -ge "$max_wait_sec" ]; then
      if [ "$busy_after" -eq 1 ]; then
        warn -c vlan "wait_for_rc_quiet: timeout after ${elapsed_wait}s while rc remains active; retaining DHCP protection"
        return 1
      fi
      if [ "$refresh_pending" -eq 1 ]; then
        heal_refresh_iface_vid_state || return $?
        refresh_pending=0
        now=$(heal_wall_clock_now) || return 1
        heal_rc_busy && {
          warn -c vlan "wait_for_rc_quiet: timeout after ${elapsed_wait}s while rc remains active; retaining DHCP protection"
          return 1
        }
      fi
      warn -c vlan "wait_for_rc_quiet: timeout after ${elapsed_wait}s with rc idle; continuing to stable verification"
      return 0
    fi

    sleep 1
  done
}


# ============================================================================ #
# expected_vlans_from_settings                                                 #
# Parse settings.json for all configured VLAN IDs, extracting numeric values   #
# (2–4094 range) from Pool, Ethernet_ports, and Trunks sections.               #
# Returns deduplicated sorted list of all expected VLANs.                      #
# ============================================================================ #
expected_vlans_from_settings() {
  # Pull VLAN IDs from:
  #  - VLAN.Pool (VLAN_01..NN) - SSID VLANs
  #  - VLAN.Ethernet_ports (ETHx_VLAN) - Access port VLANs  
  #  - VLAN.Trunks (TAGGED/UNTAGGED_TRUNKx) - Trunk VLANs
  # using section-aware JSON helpers for nested structure.
  local vids="" tmp i idx vlan token ssid ssid_trimmed inv_file inv_rc inventory_ready=0
  local _norm_target _norm_target_low

  # SSID VLAN pool from VLAN.Pool section (filtered by node assignment)
  i=1
  while [ $i -le "${MAX_SSIDS:-12}" ]; do
    # Use filtered accessor to respect node assignment
    vlan=$(get_vlan_slot_value "$i" "$SETTINGS_FILE")
    # Check for fatal filter condition after first accessor call
    if [ "$i" -eq 1 ] && [ "${SSID_FILTER_FATAL:-0}" = "1" ]; then
      error -c vlan "expected_vlans_from_settings: aborting due to SSID filter fatal condition"
      printf ''
      return 1
    fi
    vlan=$(trim_spaces "$vlan")
    if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
      # A configured SSID that is positively absent from a validated NVRAM
      # inventory, or only present as disabled VAPs with no active bridge
      # members, must not independently require a VLAN bridge. Ethernet and
      # trunk expectations for the same VID are added below.
      if type merv_nvram_inventory_read >/dev/null 2>&1; then
        if [ "$inventory_ready" -eq 0 ]; then
          merv_nvram_inventory_read || return 1
          inventory_ready=1
        fi
        inv_file="${MERV_NVRAM_INVENTORY_FILE:-}"
        if [ "${MERV_NVRAM_INVENTORY_STATUS:-}" != valid ] ||
           [ -z "$inv_file" ] || [ ! -f "$inv_file" ] || [ -L "$inv_file" ]; then
          return 1
        fi
        ssid=$(get_ssid_slot_value "$i" "$SETTINGS_FILE")
        ssid_trimmed=$(trim_spaces "$ssid")
        if [ -n "$ssid_trimmed" ] && [ "$ssid_trimmed" != "unused-placeholder" ]; then
          inv_rc=0
          (
            exec 3< "$inv_file" 2>/dev/null || exit 1
            [ ! -L "$inv_file" ] || { exec 3<&-; exit 1; }
            LC_ALL=C MERV_HEAL_TARGET_SSID="$ssid" awk '
              function trim(s) {
                sub(/^[[:space:]]+/, "", s)
                sub(/[[:space:]]+$/, "", s)
                return s
              }
              function norm_vap(s) {
                sub(/^[[:space:]]*["\047]/, "", s)
                sub(/["\047][[:space:]]*$/, "", s)
                return trim(s)
              }
              BEGIN {
                raw_target = ENVIRON["MERV_HEAL_TARGET_SSID"]
                target = trim(raw_target)
                tlow = tolower(target)
                need_norm = (raw_target !~ /^[\011 -~]*$/)
                rc = (target == "") ? 2 : 10
              }
              rc != 10 { exit rc }
              {
                eq = index($0, "=")
                if (eq <= 1) next
                key = substr($0, 1, eq - 1)
                if (key !~ /^wl[0-9]+(\.[0-9]+)?_ssid$/) next
                val = substr($0, eq + 1)
                tval = trim(val)
                if (tval == "") next
                if (tval == target || tolower(tval) == tlow) {
                  rc = 0
                  exit 0
                }
                qval = norm_vap(val)
                if (qval != "" && (qval == target || tolower(qval) == tlow)) {
                  rc = 0
                  exit 0
                }
                if (val !~ /^[\011 -~]*$/) need_norm = 1
              }
              END { exit (rc == 10 && need_norm) ? 11 : rc }
            ' <&3
            _awk_rc=$?
            exec 3<&-
            exit "$_awk_rc"
          ) || inv_rc=$?
          if [ "$inv_rc" -eq 11 ]; then
            # Uncommon non-ASCII path: mirror Manager normalize_basic/normalize_ssid
            # using individually checked tr, sed, and case-folding stages so a
            # failed pipeline stage never masks an error as positive absence.
            inv_rc=10
            _norm_target=$(printf '%s' "$ssid" \
              | tr -d '\r\357\273\277\342\200\213\342\200\214\342\200\215') || return 1
            _norm_target=$(printf '%s' "$_norm_target" \
              | sed -e 's/^[[:space:]]*//; s/[[:space:]]*$//' \
                    -e 's/—/-/g' -e 's/–/-/g' \
                    -e "s/[‘’]/'/g" -e 's/[“”]/"/g') || return 1
            if [ -n "$_norm_target" ] && [ "$_norm_target" != "unused-placeholder" ]; then
              _norm_target_low=$(to_lower "$_norm_target") || return 1
              (
                exec 3< "$inv_file" 2>/dev/null || exit 1
                [ ! -L "$inv_file" ] || { exec 3<&-; exit 1; }
                while IFS= read -r _inv_line <&3 || [ -n "$_inv_line" ]; do
                  case "$_inv_line" in
                    wl[0-9]*_ssid=*)
                      _inv_raw=${_inv_line#*=}
                      [ -n "$_inv_raw" ] || continue
                      case "$_inv_raw" in
                        " "*|*" "|*[!A-Za-z0-9_.:/" "-]*)
                          _inv_norm=$(printf '%s' "$_inv_raw" \
                            | tr -d '\r\357\273\277\342\200\213\342\200\214\342\200\215') || { exec 3<&-; exit 1; }
                          _inv_norm=$(printf '%s' "$_inv_norm" \
                            | sed -e 's/^[[:space:]]*//; s/[[:space:]]*$//' \
                                  -e 's/—/-/g' -e 's/–/-/g' \
                                  -e "s/[‘’]/'/g" -e 's/[“”]/"/g') || { exec 3<&-; exit 1; }
                          ;;
                        *)
                          _inv_norm="$_inv_raw"
                          ;;
                      esac
                      [ -n "$_inv_norm" ] || continue
                      if [ "$_inv_norm" = "$_norm_target" ]; then
                        exec 3<&-
                        exit 0
                      fi
                      _inv_norm_low=$(to_lower "$_inv_norm") || { exec 3<&-; exit 1; }
                      if [ "$_inv_norm_low" = "$_norm_target_low" ]; then
                        exec 3<&-
                        exit 0
                      fi
                      ;;
                  esac
                done
                exec 3<&-
                exit 10
              ) && inv_rc=0 || inv_rc=$?
            fi
          fi
          case "$inv_rc" in
            0) ;;
            10)
              i=$((i + 1))
              continue
              ;;
            *)
              return 1
              ;;
          esac
        fi
        if [ -n "$ssid" ] && type merv_nvram_guest_lookup >/dev/null 2>&1 &&
           merv_nvram_guest_lookup disabled-ssid "$ssid" >/dev/null &&
           ! bridge_has_members "br$vlan"; then
          i=$((i + 1))
          continue
        fi
      fi
      vids="$vids
$vlan"
    fi
    i=$((i+1))
  done

  # Access-port VLANs from logical ETH1..ETH8 policy slots. Do not infer
  # physical interface names here; placement is proven separately.
  idx=1
  while [ "$idx" -le 8 ]; do
    vlan=$(merv_effective_eth_vlan "$idx" "$SETTINGS_FILE" "${MERV_NODE_ID:-none}") || {
      error -c vlan "expected_vlans_from_settings: Ethernet policy is unknown for port $idx"
      return 1
    }
    vlan=$(trim_spaces "$vlan")
    token=$(to_lower "$vlan")
    case "$token" in
      none|trunk)
        ;;
      *)
        if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
          vids="$vids
$vlan"
        else
          error -c vlan "expected_vlans_from_settings: invalid Ethernet policy for port $idx"
          return 1
        fi
        ;;
    esac
    idx=$((idx+1))
  done

  # Trunk VLANs from VLAN.Trunks section (both tagged and untagged)
  idx=1
  while [ "${MERV_IS_NODE:-0}" != "1" ] && [ "${_SSID_FILTER_TOKEN:-MAIN}" = "MAIN" ] &&
        [ "$idx" -le 8 ]; do
    # First check if trunk is enabled (TRUNKx must be 1 or positive integer)
    trunk_enabled=$(json_get_section2_value "VLAN" "Trunks" "TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
    if [ -z "$trunk_enabled" ]; then
      trunk_enabled=$(json_get_flag "TRUNK${idx}" "0" "$SETTINGS_FILE" 2>/dev/null)
    fi
    
    # Skip this trunk if disabled (0) or missing
    case "$trunk_enabled" in
      0|none|"") 
        idx=$((idx+1))
        continue
        ;;
    esac
    
    # Trunk is enabled - read TAGGED_TRUNKx (can be comma-separated like "187,188,189")
    tagged=$(json_get_section2_value "VLAN" "Trunks" "TAGGED_TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
    if [ -z "$tagged" ] || [ "$tagged" = "none" ]; then
      tagged=$(json_get_flag "TAGGED_TRUNK${idx}" "" "$SETTINGS_FILE")
    fi
    tagged=$(trim_spaces "$tagged")
    
    # Parse comma-separated VLAN IDs from tagged trunk
    if [ -n "$tagged" ] && [ "$tagged" != "none" ]; then
      # Save IFS and split by comma
      oldifs="$IFS"
      IFS=','
      for vid in $tagged; do
        IFS="$oldifs"
        vid=$(trim_spaces "$vid")
        if is_number "$vid" && [ "$vid" -ge 2 ] && [ "$vid" -le 4094 ]; then
          vids="$vids
$vid"
        fi
      done
      IFS="$oldifs"
    fi
    
    # Read UNTAGGED_TRUNKx (single VLAN ID)
    untagged=$(json_get_section2_value "VLAN" "Trunks" "UNTAGGED_TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
    if [ -z "$untagged" ] || [ "$untagged" = "none" ]; then
      untagged=$(json_get_flag "UNTAGGED_TRUNK${idx}" "" "$SETTINGS_FILE")
    fi
    untagged=$(trim_spaces "$untagged")
    
    if is_number "$untagged" && [ "$untagged" -ge 2 ] && [ "$untagged" -le 4094 ]; then
      vids="$vids
$untagged"
    fi
    
    idx=$((idx+1))
  done

  printf '%s
' "$vids" \
    | sed '/^[[:space:]]*$/d' \
    | sort -n \
    | uniq
}

# ============================================================================ #
# check_vlan_config                                                            #
# Compare expected VLANs (from settings.json) with actual VLANs (from kernel). #
# On mismatch, logs details and returns 1. On match, returns 0. Requires       #
# mismatch to persist across 2 checks with delay to avoid false positives      #
# during transient rc states.                                                  #
# ============================================================================ #
check_wan_native_health() {
  # The WAN helper's health mode is strictly observational: it validates the
  # expected br0 native transport (and configured MAIN DHCP state) without
  # creating an upper, touching bridge membership, or signalling DHCP. Heal
  # itself continues to hand all mutation to the normal manager owner.
  _cwnh_helper="$MERV_BASE/functions/mervlan_wan.sh"
  [ -x "$_cwnh_helper" ] || {
    warn -c vlan "WAN Native health: helper is unavailable or not executable"
    return 1
  }
  sh "$_cwnh_helper" health >/dev/null 2>&1 || {
    warn -c vlan "WAN Native health mismatch detected"
    return 1
  }
  return 0
}

check_vlan_config() {
  local exp cur exp_str cur_str missing extra mismatch_count

  check_wan_native_health || return 1

  exp=$(expected_vlans_from_settings) || return 1
  exp_str=$(printf '%s\n' "$exp" | xargs 2>/dev/null)

  # Fast-path placement check: if wl subinterfaces are already misplaced at
  # check entry (called after wait_for_rc_quiet confirms rc is done), skip
  # the 27s monitoring window and heal immediately. Without this, trunk
  # configurations keep VLAN bridges alive via subinterfaces regardless of
  # wl placement, so the bridge-presence loop passes 10/10 and placement is
  # only detected at the tail — adding ~27s of unnecessary delay.
  if type merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
    if ! check_wl_iface_placements; then
      warn -c vlan "wl subinterfaces already misplaced at check entry — skipping monitoring window"
      return 1
    fi
  fi
  if [ -z "$exp" ]; then
    info -c vlan "VLAN check OK: no active VLANs expected"
    return 0
  fi
  if ! check_managed_eth_placements; then
    warn -c vlan "managed Ethernet already misplaced at check entry — skipping monitoring window"
    return 1
  fi

  # Multi-check validation with full monitoring window
  # - Always performs all max_checks to ensure VLANs remain stable
  # - Heals if heal_threshold consecutive mismatches detected
  # - Only returns OK if all checks pass without hitting threshold
  # This ensures we don't miss issues that appear mid-window
  local mismatch_count=0
  local check=1
  local max_checks=10         # Always run this many checks (27s total window)
  local heal_threshold=3      # Trigger heal after this many consecutive mismatches (6s)
  local settle_delay=3        # Seconds between checks
  local pass_count=0          # Track successful checks

  while [ "$check" -le "$max_checks" ]; do
    cur=$(actual_vlans_from_kernel)
    cur_str=$(printf '%s\n' "$cur" | xargs 2>/dev/null)

    if [ "$(printf '%s\n' "$exp")" = "$(printf '%s\n' "$cur")" ]; then
      # VLANs match on this check
      info -c vlan "VLAN check pass ${check}/${max_checks} OK: expected=${exp_str:-none} actual=${cur_str:-none}"
      mismatch_count=0  # Reset consecutive mismatch counter
      pass_count=$((pass_count + 1))
    else
      # Mismatch detected
      mismatch_count=$((mismatch_count + 1))

      missing=""
      for vid in $exp; do
        printf '%s\n' "$cur" | grep -Fx "$vid" >/dev/null 2>&1 || missing="$missing $vid"
      done
      missing=${missing# }

      extra=""
      for vid in $cur; do
        printf '%s\n' "$exp" | grep -Fx "$vid" >/dev/null 2>&1 || extra="$extra $vid"
      done
      extra=${extra# }

      if [ "$mismatch_count" -ge "$heal_threshold" ]; then
        # Hit heal threshold — trigger healing immediately
        warn -c vlan "VLAN mismatch confirmed (${mismatch_count}/${heal_threshold} consecutive): expected{${exp_str:-none}} actual{${cur_str:-none}} missing{${missing:-none}} extra{${extra:-none}}"
        return 1
      fi

      # Mismatch but not yet at threshold
      info -c vlan "VLAN mismatch on pass ${check}/${max_checks} (consecutive: ${mismatch_count}/${heal_threshold}): missing{${missing:-none}} extra{${extra:-none}}"
    fi

    # Continue to next check (unless this was the last one)
    if [ "$check" -lt "$max_checks" ]; then
      # Active settle keeps the strict L2 shields in place, but the duration is
      # wall-clock bounded and the expensive guard runs at most once per second.
      heal_protected_wait "$settle_delay" || return $?
    fi
    check=$((check + 1))
  done

  # Completed all checks without hitting heal threshold
  info -c vlan "VLAN monitoring complete: ${pass_count}/${max_checks} checks passed, ${mismatch_count} consecutive mismatches (below ${heal_threshold} threshold)"

  # Secondary leak detector: first try per-interface placement check (settings-derived,
  # catches partial leaks where only some managed SSIDs moved to br0 while a native
  # guest SSID keeps wl_leaked_to_br0's condition 2 false). Fall back to wl_leaked_to_br0
  # for environments where the settings-derived resolver is unavailable.
  if type merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
    if ! check_wl_iface_placements; then
      warn -c vlan "VLAN bridges present (trunk alive) but wl subinterfaces misplaced — restart_wireless race suspected"
      return 1
    fi
  else
    if wl_leaked_to_br0; then
      warn -c vlan "VLAN bridges present (trunk alive) but wl subinterfaces detected in br0 — restart_wireless race condition suspected"
      return 1
    fi
  fi

  if ! check_managed_eth_placements; then
    warn -c vlan "VLAN bridges present but managed Ethernet access port is misplaced"
    return 1
  fi

  return 0
}

check_vlan_config_fast() {
  local exp cur exp_str cur_str missing extra

  check_wan_native_health || return 1

  exp=$(expected_vlans_from_settings) || return 1
  if [ -z "$exp" ]; then
    # Dormant-only VLAN policy can produce an empty bridge expectation.
    if type merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
      check_wl_iface_placements
      return $?
    fi
    return 0
  fi
  exp_str=$(printf '%s\n' "$exp" | xargs 2>/dev/null)

  cur=$(actual_vlans_from_kernel)
  cur_str=$(printf '%s\n' "$cur" | xargs 2>/dev/null)

  if [ "$(printf '%s\n' "$exp")" = "$(printf '%s\n' "$cur")" ]; then
    check_managed_eth_placements
    return $?
  fi

  missing=""
  for vid in $exp; do
    printf '%s\n' "$cur" | grep -Fx "$vid" >/dev/null 2>&1 || missing="$missing $vid"
  done
  missing=${missing# }

  extra=""
  for vid in $cur; do
    printf '%s\n' "$exp" | grep -Fx "$vid" >/dev/null 2>&1 || extra="$extra $vid"
  done
  extra=${extra# }

  warn -c vlan "Fast VLAN mismatch: expected{${exp_str:-none}} actual{${cur_str:-none}} missing{${missing:-none}} extra{${extra:-none}}"
  return 1
}

# Manual test mode: allow admins to invoke a one-off validation
if [ "$1" = "--test" ] || [ "$1" = "test" ]; then
  info -c vlan "Manual VLAN check triggered via --test"
  if ! check_vlan_config; then
    if heal_allowed; then
      info -c cli,vlan "Manual check detected mismatch — invoking vlan_manager (cooldown ${COOLDOWN_SEC}s)"
      mark_heal
      evict_wl_from_br0
      "$VLAN_MANAGER" >/dev/null 2>&1 &
    else
      info -c cli,vlan "Manual check mismatch but heal suppressed (within ${COOLDOWN_SEC}s cooldown)"
    fi
  fi
  exit 0
fi

# Cron escalation test mode: simulate VLAN mismatch to test full escalation flow
if [ "$1" = "cron-test" ] || [ "$1" = "crontest" ]; then
  info -c cli,vlan "=== CRON ESCALATION TEST MODE ==="
  info -c cli,vlan "This will inject a fake VLAN (9999) to trigger the full escalation cycle"
  
  # Override expected_vlans_from_settings to inject fake VLAN
  expected_vlans_from_settings() {
    # Get real VLANs first
    local real_vlans
    real_vlans=$(expected_vlans_from_settings_real)
    
    # Add fake VLAN 9999 to force mismatch
    printf '%s\n9999\n' "$real_vlans" | sed '/^[[:space:]]*$/d' | sort -n | uniq
  }
  
  # Save original function
  expected_vlans_from_settings_real() {
    local vids tmp i idx vlan

    i=1
    while :; do
      tmp=$(printf 'VLAN_%02d' "$i")
      vlan=$(json_get_section2_value "VLAN" "Pool" "$tmp" "$SETTINGS_FILE" 2>/dev/null)
      if [ -z "$vlan" ] || [ "$vlan" = "none" ]; then
        vlan=$(json_get_flag "$tmp" "" "$SETTINGS_FILE")
      fi
      [ -z "$vlan" ] && break
      vlan=$(trim_spaces "$vlan")
      if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
        vids="$vids
$vlan"
      fi
      i=$((i+1))
    done

    idx=1
    for eth in $ETH_PORTS; do
      vlan=$(json_get_section2_value "VLAN" "Ethernet_ports" "ETH${idx}_VLAN" "$SETTINGS_FILE" 2>/dev/null)
      if [ -z "$vlan" ] || [ "$vlan" = "none" ]; then
        vlan=$(json_get_flag "ETH${idx}_VLAN" "" "$SETTINGS_FILE")
      fi
      vlan=$(trim_spaces "$vlan")
      if is_number "$vlan" && [ "$vlan" -ge 2 ] && [ "$vlan" -le 4094 ]; then
        vids="$vids
$vlan"
      fi
      idx=$((idx+1))
    done

    idx=1
    while [ "${MERV_IS_NODE:-0}" != "1" ] && [ "${_SSID_FILTER_TOKEN:-MAIN}" = "MAIN" ] &&
          [ "$idx" -le 8 ]; do
      # First check if trunk is enabled (TRUNKx must be 1 or positive integer)
      trunk_enabled=$(json_get_section2_value "VLAN" "Trunks" "TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
      if [ -z "$trunk_enabled" ]; then
        trunk_enabled=$(json_get_flag "TRUNK${idx}" "0" "$SETTINGS_FILE" 2>/dev/null)
      fi
      
      # Skip this trunk if disabled (0) or missing
      case "$trunk_enabled" in
        0|none|"") 
          idx=$((idx+1))
          continue
          ;;
      esac
      
      # Trunk is enabled - read TAGGED_TRUNKx
      tagged=$(json_get_section2_value "VLAN" "Trunks" "TAGGED_TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
      if [ -z "$tagged" ] || [ "$tagged" = "none" ]; then
        tagged=$(json_get_flag "TAGGED_TRUNK${idx}" "" "$SETTINGS_FILE")
      fi
      tagged=$(trim_spaces "$tagged")
      
      if [ -n "$tagged" ] && [ "$tagged" != "none" ]; then
        oldifs="$IFS"
        IFS=','
        for vid in $tagged; do
          IFS="$oldifs"
          vid=$(trim_spaces "$vid")
          if is_number "$vid" && [ "$vid" -ge 2 ] && [ "$vid" -le 4094 ]; then
            vids="$vids
$vid"
          fi
        done
        IFS="$oldifs"
      fi
      
      untagged=$(json_get_section2_value "VLAN" "Trunks" "UNTAGGED_TRUNK${idx}" "$SETTINGS_FILE" 2>/dev/null)
      if [ -z "$untagged" ] || [ "$untagged" = "none" ]; then
        untagged=$(json_get_flag "UNTAGGED_TRUNK${idx}" "" "$SETTINGS_FILE")
      fi
      untagged=$(trim_spaces "$untagged")
      
      if is_number "$untagged" && [ "$untagged" -ge 2 ] && [ "$untagged" -le 4094 ]; then
        vids="$vids
$untagged"
      fi
      
      idx=$((idx+1))
    done

    printf '%s
' "$vids" \
      | sed '/^[[:space:]]*$/d' \
      | sort -n \
      | uniq
  }
  
  # Simulate cron event
  info -c cli,vlan "--- Phase 1: Fast check (should detect fake VLAN 9999) ---"
  if ! check_vlan_config_fast; then
    record_mismatch
    info -c vlan "Cron test: Fast check detected mismatch — escalating to full validation..."
    
    info -c cli,vlan "--- Phase 2: Full validation (10 passes over 27s) ---"
    if ! check_vlan_config; then
      if heal_allowed; then
        info -c cli,vlan "Cron test: VLAN damage confirmed — would normally heal here (skipping actual heal in test mode)"
        info -c cli,vlan "In production, this would run: $VLAN_MANAGER"
      else
        info -c cli,vlan "Cron test: Damage confirmed but heal suppressed (within ${COOLDOWN_SEC}s cooldown)"
      fi
    else
      info -c vlan "Cron test: Escalation cleared — VLANs recovered (unexpected in test mode)"
    fi
  else
    info -c cli,vlan "Cron test: Fast check passed (unexpected — fake VLAN should have been detected)"
  fi
  
  info -c cli,vlan "=== CRON ESCALATION TEST COMPLETE ==="
  exit 0
fi

# Normalize incoming event payload into a single lower-case token
RAW_EVENT="$1"
if [ $# -gt 0 ]; then
  shift
  while [ $# -gt 0 ]; do
    RAW_EVENT="${RAW_EVENT}_$1"
    shift
  done
fi

if [ -z "$RAW_EVENT" ]; then
  info -c cli,vlan "Heal: invoked without event payload; nothing to do"
  exit 0
fi

EVENT=$(printf '%s' "$RAW_EVENT" | tr 'A-Z' 'a-z' | tr ' ' '_' | tr '-' '_')
EVENT=$(printf '%s' "$EVENT" | tr -s '_' '_' | sed 's/^_//; s/_$//')
EVENT_LABEL="$EVENT"

# Skip heal attempts while mervlan_manager is already applying changes.
# Use the shared lock-state helper (not a raw [ -d ]) so a CRASHED manager that
# left mervlan_manager.lock behind with a dead/absent PID cannot block every
# subsequent heal event here — the same stale-safe guarantee applied at entry.
if ! type merv_owner_lock_state >/dev/null 2>&1; then
  error -c vlan "Heal: owner-aware lock support is unavailable; refusing to run"
  exit 1
fi
case "$(merv_owner_lock_state "$MANAGER_LOCK")" in
  live|incomplete-grace|unknown)
    info -c vlan "Heal: skipping [$EVENT_LABEL] because mervlan_manager is active or its owner is unknown"
    exit 0
    ;;
esac
case "$(merv_owner_lock_state "${EXEC_NODES_LOCK:-$LOCKDIR/execute_nodes.lock}")" in
  live|incomplete-grace|unknown)
    heal_schedule_recheck "$EVENT" orchestration
    info -c vlan "Heal: skipping [$EVENT_LABEL] because execute_nodes is active or its owner is unknown"
    exit 0
    ;;
esac

# Skip heal if within self-restart window (prevents async event loops from mervlan_manager)
# The marker contains an expiry timestamp; if now < expiry, we're still in the window.
SELF_RESTART_MARKER="$LOCKDIR/self_restart.marker"
if [ -f "$SELF_RESTART_MARKER" ]; then
  expiry_ts=$(cat "$SELF_RESTART_MARKER" 2>/dev/null || echo 0)
  case "$expiry_ts" in ''|*[!0-9]*) expiry_ts=0 ;; esac
  now=$(date +%s)
  if [ "$now" -lt "$expiry_ts" ]; then
    info -c vlan "Heal: skipping [$EVENT_LABEL] — within self-restart window"
    exit 0
  fi
fi

# Event debounce: suppress same event if triggered again within 2 seconds
EVENT_DEBOUNCE="$LOCKDIR/vlan_event.last"
event_now=$(date +%s)
last_event_raw=$(cat "$EVENT_DEBOUNCE" 2>/dev/null || echo 0)
last_event=$(sanitize_epoch "$last_event_raw")
if [ "$last_event" -gt 0 ] && [ $((event_now - last_event)) -lt 2 ]; then
  info -c vlan "Event suppressed by debounce: [$EVENT_LABEL]"
  exit 0
fi
# Record current event timestamp for next debounce check
printf '%s\n' "$event_now" > "$EVENT_DEBOUNCE"


# --- Periodic CRU-driven check (EVENT=cron) ---------------------------------
if [ "$EVENT" = "cron" ]; then
  # This is deliberately only a cheap persistent due check.  The separately
  # owned worker takes the global action lock before any SSH work, so this
  # health lock is never retained across a node synchronization.
  if [ -x "$MERV_BASE/functions/settings_reconcile.sh" ] &&
      { { type merv_settings_reconcile_active >/dev/null 2>&1 && merv_settings_reconcile_active; } || \
        [ -e "${MERV_SETTINGS_RECONCILE_FILE:-$MERV_STATE_ROOT/settings_reconcile.state}" ]; }; then
    sh "$MERV_BASE/functions/settings_reconcile.sh" due >/dev/null 2>&1 || :
  fi
  if [ -x "$MERV_BASE/functions/mervlan_boot.sh" ] &&
     type merv_node_reconcile_active >/dev/null 2>&1 && merv_node_reconcile_active; then
    if ! sh "$MERV_BASE/functions/mervlan_boot.sh" reconcile-pending >/dev/null 2>&1; then
      _heal_cron_start=
      warn -c vlan "Cron: deferred node reconciliation did not complete"
    fi
  fi

  # Central helper owns trimming policy; the five-minute health cron only runs
  # its cheap due gate.  Actual maintenance occurs at most once per 24 hours.
  if type log_maintenance_due >/dev/null 2>&1; then
    log_maintenance_due || warn -c vlan "Cron: log maintenance did not complete"
  fi

  # Fix A: one-shot shield restore at cron entry.
  # Re-links MERV_QT/MERV_MAC FORWARD/INPUT jump rules if firmware's rc flushed
  # them during a restart_wireless that our event handler missed or fired late.
  # Single ebtables read shared by both restore calls — not a loop, not polling.
  if type ebtables >/dev/null 2>&1; then
    _cron_rules=$(ebtables -t filter -L 2>/dev/null)
    restore_merv_qt_shield "$_cron_rules" || _heal_cron_start=
    if type restore_merv_mac_shield >/dev/null 2>&1; then
      restore_merv_mac_shield "$_cron_rules" || _heal_cron_start=
    fi
  fi

  # Phase 1: Fast sensor check, unless configuration healing is paused.
  heal_paused=$(json_get_flag PAUSE off "$SETTINGS_FILE" 2>/dev/null)
  if [ "$heal_paused" = on ]; then
    log_health_if_needed "Cron: periodic VLAN healing deferred while PAUSE is on"
  elif ! check_vlan_config_fast; then
    record_mismatch
    info -c vlan "Cron: Fast check detected mismatch — escalating to full validation..."

    # Phase 2: Escalated full validation (10 passes over 27s)
    # If it returns 1, damage is confirmed (3+ consecutive mismatches)
    if ! check_vlan_config; then
      # A background Manager launch does not confirm repair.
      _heal_recovery_pending=0
      _heal_cron_start=
      if heal_allowed; then
        info -c cli,vlan "Cron: VLAN damage confirmed after escalation — healing (cooldown ${COOLDOWN_SEC}s)"
        mark_heal
        evict_wl_from_br0
        "$VLAN_MANAGER" >/dev/null 2>&1 &
      else
        info -c cli,vlan "Cron: Damage confirmed but heal suppressed (within ${COOLDOWN_SEC}s cooldown)"
      fi
    else
      info -c vlan "Cron: Escalation cleared — VLANs recovered or mismatch was transient"
    fi
  else
    log_health_if_needed
    # Fix B: fast check passed (bridges alive via trunk) but wl subinterfaces may
    # still be in br0 due to a restart_wireless race. The trunk keeps VLAN bridges
    # alive so check_vlan_config_fast cannot detect this; check placement directly.
    # Single synchronous call — no loop, no polling overhead.
    if type merv_mac_build_expected_iface_vid >/dev/null 2>&1; then
      if ! check_wl_iface_placements; then
        _heal_recovery_pending=0
        _heal_cron_start=
        warn -c vlan "Cron: wl placement mismatch despite healthy bridges — restart_wireless race"
        record_mismatch
        if heal_allowed; then
          info -c cli,vlan "Cron: wl subinterface(s) misplaced — healing (cooldown ${COOLDOWN_SEC}s)"
          mark_heal
          evict_wl_from_br0
          "$VLAN_MANAGER" >/dev/null 2>&1 &
        else
          info -c cli,vlan "Cron: wl placement mismatch but heal suppressed (within ${COOLDOWN_SEC}s cooldown)"
        fi
      fi
    fi
  fi

  if [ "${_heal_recovery_pending:-0}" = 1 ]; then
    heal_request_dhcp_recovery
  fi

  # Register best-effort work after the critical checks. The exit handler
  # runs it only after cleanup and release of this Heal's event lock.
  heal_cron_after_release() {
    # Bounded observation autostart can lead to another Heal request.
    if [ "$heal_paused" != on ] && [ -x "$MERV_BASE/functions/post_apply_worker.sh" ]; then
      MERV_OBS_NO_AUTOSTART=0 sh "$MERV_BASE/functions/post_apply_worker.sh" \
        request snapshot </dev/null >/dev/null 2>&1 || _heal_cron_start=
    fi

    # The pruner verifies each inventory owner independently of this lock.
    if type merv_nvram_inventory_prune_stale >/dev/null 2>&1; then
      merv_nvram_inventory_prune_stale >/dev/null 2>&1 || _heal_cron_start=
    fi
    if [ -n "${_heal_cron_start:-}" ] && type _heal_cron_publish_stamp >/dev/null 2>&1; then
      _heal_cron_publish_stamp || :
    fi
  }

  exit 0
fi


# ============================================================================ #
#                         SERVICE MONITORING (UNUSED)                          #
# ensure_process provides infrastructure for restarting background services    #
# (watchdog, actions) if they die. Currently commented out but available for   #
# future expansion.                                                            #
# ============================================================================ #

# ============================================================================ #
# ensure_process                                                               #
# Check if a background process (identified by pidfile) is still running.      #
# If not running, restart it. Used for watchdog and background action handlers.#
# ============================================================================ #
ensure_process() {
  # $1 label (for logging), $2 binary path, $3 pidfile location
  _label="$1"; _bin="$2"; _pidfile="$3"
  # Skip if binary doesn't exist or isn't executable
  [ -x "$_bin" ] || return 0

  # Check if pidfile exists and process is still alive
  if [ -f "$_pidfile" ] && pid=$(cat "$_pidfile" 2>/dev/null) && [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    # Process is alive; nothing to do
    return 0
  fi

  # Process is dead or pidfile missing; restart it
  "$_bin" >/dev/null 2>&1 &
  newpid=$!
  # Save new PID to pidfile
  echo "$newpid" > "$_pidfile"
  info -c cli,vlan "Restarted $_label (pid $newpid)"
}

# Service monitoring currently disabled; uncomment if watchdog/actions restart needed
#check_services() {
#        ensure_process watchdog "$WATCHDOG" "$WATCHDOG_PIDFILE"
#        ensure_process actions "$ACTIONS" "$ACTIONS_PIDFILE"
#}

should_heal_event() {
  case "$1" in
    # Wi-Fi / LAN / NET
    restart_wireless*|wireless*|restart_wl*|wl_restart|wl_start|wl*_restart|wl*_start|wl*_down|wl*_up|\
    restart_lan*|lan_restart|lan_start|lan|lan_*|\
    restart_net*|net_restart|net_start|net|net_*)
      return 0
      ;;
    # WAN lifecycle
    wan_start*|wan_restart*|restart_wan*|wan_down*|wan_up*|wan_renew*|wan|wan_rebind*|\
    wan_stop*|wan_connect*|wan_disconnect*)
      return 0
      ;;
    # Firewall / NAT reconfigure
    firewall_start*|restart_firewall*|firewall_restart*|firewall|firewall_*|\
    nat_start*|restart_nat*|nat_restart*|nat|nat_*)
      return 0
      ;;
    # NOTE: httpd events intentionally excluded - httpd restarts do not affect
    # VLAN configuration, and healing on them creates an event loop since
    # mervlan_manager.sh calls restart_httpd after applying VLANs.
    # Generic reload orchestrators
    reload|reload_*|restart_all|services_restart|service_restart|restart_services|service_reload)
      return 0
      ;;
    # Deferred safety-net rechecks scheduled by Fix 3 (fires ~90s after a
    # wireless event to catch firmware that settles after the main heal window)
    deferred_*)
      return 0
      ;;
    # dnsmasq refresh
    dnsmasq|dnsmasq_*|restart_dnsmasq*|dnsmasq_restart*|dnsmasq_start*|dnsmasq_stop*)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

# ============================================================================ #
#                          MAIN EVENT HANDLER                                  #
# Dispatch on event type. For system events (restart, wireless, wan, httpd),   #
# check VLAN config and heal if needed and cooldown allows.                    #
# ============================================================================ #

# ============================================================================ #
# Event-based VLAN healing dispatch                                            #
# Respond to specific system events by checking VLAN config and triggering     #
# heal if config mismatch is detected and cooldown allows.                     #
# ============================================================================ #

if should_heal_event "$EVENT"; then
  heal_paused=$(json_get_flag PAUSE off "$SETTINGS_FILE" 2>/dev/null)
  _MANAGER_STARTED=0
  _HOLD_RELEASED=0
  HEAL_RUN_ID="heal-$(date +%s 2>/dev/null || echo 0)-$$"
  HEAL_HANDOFF_ID=""
  info -c vlan "Heal: event [$EVENT_LABEL] matched watchlist"

  # Own a distinct lease before observing or mutating event-driven bridge state.
  if ! merv_dhcp_hold_acquire heal "$HEAL_RUN_ID"; then
    error -c cli,vlan "Heal: cannot establish token-owned DHCP protection; aborting"
    HEAL_EXIT_REASON="acquire-failed"
    exit 1
  fi
  HEAL_DHCP_TOKEN="$MERV_DHCP_HOLD_TOKEN"

  # Keep repeated strict guard work on the existing derived iface-to-VID cache.
  # The cache is scoped to this heal invocation and is invalidated on each
  # observed busy-to-idle transition below; a partial install can still fall
  # back to the uncached strict path.
  if type merv_iface_vid_cache_enable >/dev/null 2>&1; then
    if merv_iface_vid_cache_enable; then
      HEAL_IFACE_VID_CACHE_ENABLED=1
    else
      warn -c vlan "Heal: iface-to-VID cache initialization failed; continuing with strict uncached guards"
    fi
  else
    warn -c vlan "Heal: iface-to-VID cache helper unavailable; continuing with strict uncached guards"
  fi

  # For wireless restart events, wait for rc to settle BEFORE reading kernel
  # state. Firmware's restart_wireless can take several minutes on some
  # hardware; checking mid-restart produces a false-positive healthy result
  # (trunk subinterfaces keep VLAN bridges alive while wl interfaces are
  # still being torn down and rebuilt by the wireless driver). Use a generous
  # 120s max_wait to cover slow Broadcom DFS restarts.
  # Fix C: for all other matched events (dnsmasq from MAC-binding changes,
  # firewall, lan, wan, deferred, etc.) perform a one-shot shield restore
  # before the VLAN check — these events skip wait_for_rc_quiet so orphaned
  # chains would otherwise stay unrepaired for the full 27s check window.
  # Single ebtables read; no loop, no CPU concern.
  case "$EVENT" in
    restart_wireless*|wireless*|restart_wl*|wl_restart|wl_start|\
    wl*_restart|wl*_start|wl*_down|wl*_up)
      # Pre-entry wait: actively poll for evidence the wireless restart has
      # begun rather than relying on a blind sleep in service-event-handler.
      # service-event-handler uses delay=0 for wireless events, so heal
      # starts immediately (~50ms) but holds here until either:
      #   1. ebtables loses the MERV_QT chain or a required parent jump
      #   2. rc shows restart_wireless / wlconf as active
      # Strict guards run at a sane one-second cadence while the deadline is
      # measured from the wall clock.
      info -c vlan "Heal: wireless event [$EVENT_LABEL] — pre-entry wait (max 5s)"
      if ! heal_wireless_preentry_wait 5; then
        warn -c vlan "Heal: pre-entry strict guard failed; retaining DHCP protection"
        HEAL_EXIT_REASON="pre-entry-guard-failed"
        exit 1
      fi
      info -c vlan "Heal: wireless event — waiting for rc to settle before VLAN check (max 120s)"
      if ! wait_for_rc_quiet 6 120; then
        warn -c vlan "Heal: rc remained active after wireless settle timeout; retaining DHCP protection"
        merv_dhcp_hold_mark_mutating "$HEAL_DHCP_TOKEN" rc-active-timeout >/dev/null 2>&1 || :
        HEAL_EXIT_REASON="rc-active-timeout"
        exit 1
      fi

      # rc/wlconf is now quiet enough to stop fighting firmware.
      # Bridge surgery is allowed after wait_for_rc_quiet returns.
      [ "$heal_paused" != on ] && type merv_soft_evict_wl_from_br0 >/dev/null 2>&1 && \
        merv_soft_evict_wl_from_br0 "heal-post-rc"
      ;;
    *)
      # If restart_wireless is concurrently running (e.g. MAC binding change
      # triggered both dnsmasq and wireless restarts and we caught the dnsmasq
      # event first), use the full restore loop so we keep re-linking chains as
      # firmware flushes them throughout the wireless restart sequence.
      # If rc is already quiet, a single read is sufficient — no polling overhead.
      if rc_queue_has 'restart_wireless' || rc_proc_busy 'restart_wireless|wlconf'; then
        info -c vlan "Heal: non-wireless event but wireless rc active — waiting for rc quiet (max 30s)"
        if ! wait_for_rc_quiet 6 30; then
          warn -c vlan "Heal: rc remained active after settle timeout; retaining DHCP protection"
          merv_dhcp_hold_mark_mutating "$HEAL_DHCP_TOKEN" rc-active-timeout >/dev/null 2>&1 || :
          HEAL_EXIT_REASON="rc-active-timeout"
          exit 1
        fi
      elif type ebtables >/dev/null 2>&1; then
        _evt_rules=$(ebtables -t filter -L 2>/dev/null)
        # The strict restorer already verifies and repairs the quarantine.
        restore_merv_qt_shield "$_evt_rules" || merv_qt_ensure_expected_rules
        type restore_merv_mac_shield >/dev/null 2>&1 && restore_merv_mac_shield "$_evt_rules"
      fi
      ;;
  esac

  if [ "$heal_paused" != on ] && ! check_vlan_config; then
    record_mismatch
    # VLAN config mismatch detected after event.
    # A mismatch here means at least one managed VAP is confirmed in br0.
    # Do NOT wait again before evicting: the second wait_for_rc_quiet was the
    # direct cause of the 9-10s confirmed exposure window seen in field logs.
    if heal_allowed; then
      info -c cli,vlan "VLAN config missing after [$EVENT_LABEL] — hard-evicting br0 leaks immediately, then healing (cooldown ${COOLDOWN_SEC}s)"

      # Mark first to prevent rapid re-triggers while we close the leak.
      mark_heal
      if ! merv_dhcp_hold_mark_mutating "$HEAL_DHCP_TOKEN" heal-hard-eviction; then
        error -c cli,vlan "Heal: cannot publish mutation phase; refusing bridge changes"
        HEAL_EXIT_REASON="mutating-publish-failed"
        exit 1
      fi

      # Hard evict once: wl down + brctl delif. Only runs on confirmed mismatch.
      if type merv_hard_evict_wl_from_br0 >/dev/null 2>&1; then
        merv_hard_evict_wl_from_br0 "heal-confirmed"
      else
        evict_wl_from_br0
      fi

      # No second rc wait here. Mismatch is already confirmed.
      type merv_soft_evict_wl_from_br0 >/dev/null 2>&1 && \
        merv_soft_evict_wl_from_br0 "heal-pre-manager"

      # Publish an exact handoff before launching the successor manager.
      if ! merv_dhcp_handoff_request "$HEAL_DHCP_TOKEN" manager; then
        error -c cli,vlan "Heal: cannot publish manager handoff request"
        HEAL_EXIT_REASON="handoff-request-failed"
        exit 1
      fi
      HEAL_HANDOFF_ID="$MERV_DHCP_HANDOFF_ID"
      if ! merv_dhcp_hold_mark_handoff_wait "$HEAL_DHCP_TOKEN" "$HEAL_HANDOFF_ID"; then
        error -c cli,vlan "Heal: cannot publish handoff-wait phase"
        HEAL_EXIT_REASON="handoff-wait-failed"
        exit 1
      fi
      "$VLAN_MANAGER" "--parent-run-id=$HEAL_RUN_ID" "--handoff-id=$HEAL_HANDOFF_ID" >/dev/null 2>&1 &
      _MANAGER_STARTED=1
      if merv_dhcp_handoff_wait_ack "$HEAL_HANDOFF_ID" "$HEAL_RUN_ID" "${MERV_HEAL_HANDOFF_ACK_SEC:-10}"; then
        if merv_dhcp_handoff_parent_release "$HEAL_DHCP_TOKEN" "$HEAL_HANDOFF_ID"; then
          HEAL_DHCP_TOKEN=""
          _HOLD_RELEASED=1
          info -c cli,vlan "Heal: exact manager handoff acknowledged ($HEAL_HANDOFF_ID)"
        else
          error -c cli,vlan "Heal: acknowledged manager handoff could not retire parent; retaining fail-closed protection"
          HEAL_EXIT_REASON="handoff-parent-release-failed"
          exit 1
        fi
      else
        merv_dhcp_handoff_fail "$HEAL_HANDOFF_ID" "$HEAL_DHCP_TOKEN" acknowledgement-timeout >/dev/null 2>&1 || :
        error -c cli,vlan "Heal: manager handoff acknowledgement timed out; retaining fail-closed protection"
        HEAL_EXIT_REASON="handoff-timeout"
        exit 1
      fi
    else
      # Cooldown is active — do not run manager again.
      # Still hard-evict so confirmed br0 leaks are not left sitting.
      if ! merv_dhcp_hold_mark_mutating "$HEAL_DHCP_TOKEN" heal-cooldown-eviction; then
        HEAL_EXIT_REASON="cooldown-mutation-publish-failed"
        exit 1
      fi
      if type merv_hard_evict_wl_from_br0 >/dev/null 2>&1; then
        merv_hard_evict_wl_from_br0 "heal-cooldown"
      else
        evict_wl_from_br0
      fi
      if check_vlan_config && merv_dhcp_hold_rules_present; then
        _heal_verification="${HEAL_RUN_ID}-cooldown-$(date +%s 2>/dev/null || echo 0)"
        if merv_dhcp_hold_mark_verified "$HEAL_DHCP_TOKEN" "$_heal_verification" &&
           merv_dhcp_hold_release "$HEAL_DHCP_TOKEN"; then
          HEAL_DHCP_TOKEN=""
          _HOLD_RELEASED=1
        fi
      fi
      if [ "$_HOLD_RELEASED" -eq 0 ]; then
        error -c cli,vlan "Heal: cooldown eviction did not reach verified state; retaining failsafe"
        HEAL_EXIT_REASON="cooldown-verification-failed"
        exit 1
      fi
      info -c cli,vlan "Heal suppressed after [$EVENT_LABEL] (within ${COOLDOWN_SEC}s cooldown)"
    fi
  fi

  if [ "$_MANAGER_STARTED" -eq 0 ] && [ "$_HOLD_RELEASED" -eq 0 ]; then
    # No mismatch was observed, so mutation never began and protected release
    # is valid. Do not perform a late untracked bridge eviction here.
    if merv_dhcp_hold_release "$HEAL_DHCP_TOKEN"; then
      HEAL_DHCP_TOKEN=""
      _HOLD_RELEASED=1
      case "$EVENT:${_heal_recovery_pending:-0}" in deferred_*:1) heal_request_dhcp_recovery ;; esac
    else
      HEAL_EXIT_REASON="protected-release-failed"
      exit 1
    fi
  fi

  # A paused event kept its protection window, then retired its unmutated lease.
  [ "$heal_paused" != on ] || exit 0

  # Firmware can resume wireless changes after the initial quiet window.
  heal_schedule_recheck "$EVENT"
  # Service monitoring currently disabled (uncommitted check_services call)
  #check_services
fi

exit 0

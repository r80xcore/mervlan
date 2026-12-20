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
#              - File: execute_nodes.sh || version="0.72.7"                  #
# ============================================================================ #
# - Purpose:    Execute the MerVLAN Manager on configured nodes via SSH using  #
#               the settings defined in settings.json.                         #
# ============================================================================ #
#                                                                              #
# ================================================== MerVLAN environment setup #
: "${MERV_BASE:=/jffs/addons/mervlan}"
if { [ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -z "${LOG_SETTINGS_LOADED:-}" ]; } || \
   { [ -z "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ]; }; then
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_JSON_LOADED LIB_SSH_LOADED LIB_OWNER_LOCK_LOADED
fi
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_SSH_LOADED:-}" ] || . "$MERV_BASE/settings/lib_ssh.sh"
[ -n "${LIB_JSON_LOADED:-}" ] || . "$MERV_BASE/settings/lib_json.sh"
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_owner_lock.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the owner-lock library; refusing node execution"
  exit 1
}
[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the DHCP/L2 safety library; refusing node execution"
  exit 1
}
[ -n "${LIB_NODE_JOBS_LOADED:-}" ] || . "$MERV_BASE/settings/lib_node_jobs.sh"
[ -n "${LIB_ACTION_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_action_lock.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the action-lock library; refusing node execution"
  exit 1
}
[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the Update lifecycle state library; refusing node execution"
  exit 75
}
# Optional web progress publication. The parent orchestration script owns the
# progress token; worker processes must never publish to the shared status file.
merv_action_progress_init() { :; }
merv_action_progress_update() { :; }
merv_action_progress_complete() { :; }
merv_action_progress_fail() { :; }
if [ -f "$MERV_BASE/settings/lib_action_progress.sh" ]; then
  if ! . "$MERV_BASE/settings/lib_action_progress.sh" 2>/dev/null; then
    warn -c cli,vlan "Action progress publication is unavailable for node execution"
  fi
fi
# Runtime marker used by the HTML to block redundant client refreshes during
# node applies, including applies started by boot/event handlers.
if [ -f "$MERV_BASE/settings/lib_action_runtime.sh" ]; then
  if ! . "$MERV_BASE/settings/lib_action_runtime.sh" 2>/dev/null; then
    error -c cli,vlan "Unable to load the action-runtime library; refusing node execution"
    exit 1
  fi
else
  error -c cli,vlan "Action-runtime library is missing; refusing node execution"
  exit 1
fi
if [ -f "$MERV_BASE/settings/lib_action_ack.sh" ]; then
  if ! . "$MERV_BASE/settings/lib_action_ack.sh" 2>/dev/null; then
    error -c cli,vlan "Unable to load the action acknowledgement library; refusing node execution"
    exit 1
  fi
else
  error -c cli,vlan "Action acknowledgement library is missing; refusing node execution"
  exit 1
fi
# =========================================== End of MerVLAN environment setup #
SSH_NODE_USER=$(get_node_ssh_user)
SSH_NODE_PORT=$(get_node_ssh_port)

execute_nodes_pool_state_unresolved() {
  if type mnj_pool_state_unresolved >/dev/null 2>&1; then
    mnj_pool_state_unresolved
    return $?
  fi
  # Without the canonical helper, the caller cannot prove that all pool
  # metadata is clean. Retain ownership so a later recovery pass can inspect
  # the unresolved state instead of racing an unknown worker.
  return 0
}

execute_nodes_reconcile_signal_children() {
  # Reconcile pending and published node workers through the pool's single
  # identity-safe abort path.  PID alone is never sufficient after a signal.
  if execute_nodes_pool_state_unresolved && type mnj_pool_abort_active >/dev/null 2>&1; then
    mnj_pool_abort_active failed parent-signal ||
      error -c cli,vlan "Execute: node-pool interruption cleanup could not reconcile every worker"
  fi
  if [ -n "${main_pid:-}" ]; then
    case "${main_start:-}" in
      ''|*[!0-9]*)
        # Identity publication failed. Do not signal by PID alone; wait for
        # the direct child to terminate before releasing ownership.
        wait "$main_pid" 2>/dev/null || :
        main_pid=""
        ;;
      *)
        if type merv_process_identity_matches >/dev/null 2>&1 &&
           merv_process_identity_matches "$main_pid" "$main_start" 2>/dev/null; then
          kill -TERM "$main_pid" 2>/dev/null || :
          _ens_n=0
          while [ "$_ens_n" -lt 5 ] && merv_process_identity_matches "$main_pid" "$main_start" 2>/dev/null; do
            sleep 1
            _ens_n=$((_ens_n + 1))
          done
          if merv_process_identity_matches "$main_pid" "$main_start" 2>/dev/null; then
            kill -KILL "$main_pid" 2>/dev/null || :
          fi
          wait "$main_pid" 2>/dev/null || :
        else
          # A valid-looking start value is not enough when the identity
          # helper is unavailable or the exact match cannot be established.
          # Do not signal by PID alone; reap the direct child before cleanup.
          wait "$main_pid" 2>/dev/null || :
        fi
        main_pid=""
        ;;
    esac
  fi
  # Detached node runners intentionally outlive the SSH launch request. On
  # cancellation, reconcile only exact configured node/run identities; the
  # runner authenticates its child PID/start pair before terminating it.
  execute_nodes_cancel_detached_nodes
}

execute_nodes_cancel_detached_nodes() {
  [ -n "${APPLY_RUN_ID:-}" ] || return 0
  _enc_nodes_file="${_exec_jobs_root:-}/ready"
  [ -f "$_enc_nodes_file" ] || _enc_nodes_file="${_exec_nodes_file:-}"
  [ -f "$_enc_nodes_file" ] || return 0
  while IFS=' ' read -r _enc_node _enc_ip _enc_extra || [ -n "$_enc_node" ]; do
    [ -n "$_enc_node" ] && [ -n "$_enc_ip" ] && [ -z "$_enc_extra" ] || continue
    MERV_SSH_RETRIES=1 merv_ssh_exec "$_enc_node" "$_enc_ip" \
      "sh '$MERV_BASE/functions/mervlan_node_runner.sh' cancel '$APPLY_RUN_ID' '$_enc_node'" \
      >/dev/null 2>&1 || :
  done < "$_enc_nodes_file"
}

execute_nodes_progress_cleanup() {
  _enpc_rc=$?
  _enpc_cleanup_rc=0
  _enpc_pool_abort_failed=0
  _enpc_runtime_rc=0
  _enpc_nodes_lock_rc=0
  _enpc_action_lock_rc=0
  # The pool must be fully reconciled before releasing either owner lock.  A
  # failed identity check deliberately retains slot metadata for recovery.
  if execute_nodes_pool_state_unresolved && type mnj_pool_abort_active >/dev/null 2>&1; then
    if ! mnj_pool_abort_active failed parent-exit; then
      _enpc_pool_abort_failed=1
    fi
  fi
  # The shared pool, not the caller's abort flag, is authoritative. Retain
  # every Execute ownership record if reconciliation has not proven idle.
  if execute_nodes_pool_state_unresolved; then
    _enpc_pool_abort_failed=1
    _enpc_cleanup_rc=1
    error -c cli,vlan "Execute cleanup retained ownership because node workers could not be reconciled"
  fi
  if [ "$_enpc_pool_abort_failed" -eq 0 ] && [ "${EXEC_RUNTIME_OWNED:-0}" -eq 1 ]; then
    merv_action_runtime_finish 2>/dev/null || { _enpc_runtime_rc=$?; _enpc_cleanup_rc=1; error -c cli,vlan "Execute cleanup could not release the action-runtime marker (rc=$_enpc_runtime_rc)"; }
  fi
  if [ "$_enpc_pool_abort_failed" -eq 0 ] && [ "${EXEC_NODES_LOCK_ACQUIRED:-0}" -eq 1 ]; then
    merv_owner_lock_release "$EXEC_NODES_LOCK" "${_exec_nodes_lock_nonce:-}" 2>/dev/null || { _enpc_nodes_lock_rc=$?; _enpc_cleanup_rc=1; error -c cli,vlan "Execute cleanup could not release its owner lock (rc=$_enpc_nodes_lock_rc)"; }
  fi
  if [ "$_enpc_pool_abort_failed" -eq 0 ] && [ "${EXEC_ACTION_LOCK_ACQUIRED:-0}" -eq 1 ]; then
    merv_action_lock_leave "$_exec_action_lock_path" "$_exec_action_lock_nonce" "$_exec_action_lock_start" "${_exec_action_lock_mode:-self}" >/dev/null 2>&1 || { _enpc_action_lock_rc=$?; _enpc_cleanup_rc=1; error -c cli,vlan "Execute cleanup could not release the global action lock (rc=$_enpc_action_lock_rc)"; }
    [ "$_enpc_action_lock_rc" -eq 0 ] && EXEC_ACTION_LOCK_ACQUIRED=0
  fi
  [ "$_enpc_cleanup_rc" -eq 0 ] || _enpc_rc=1
  if [ "${MERV_ACTION_PROGRESS_ENABLED:-0}" -eq 1 ] &&
     [ "${MERV_ACTION_PROGRESS_FINAL:-0}" -eq 0 ]; then
    if [ "$_enpc_rc" -eq 0 ]; then
      if [ "${MODE:-full}" = "nodesonly" ]; then
        merv_action_progress_complete "Node apply complete"
      else
        merv_action_progress_complete "Apply complete"
      fi
    else
      if [ "${MODE:-full}" = "nodesonly" ]; then
        merv_action_progress_fail "Node apply failed; see the VLAN log for details"
      else
        merv_action_progress_fail "Apply with nodes failed; see the VLAN log for details"
      fi
    fi
  fi
  return "$_enpc_rc"
}

EXEC_SIGNAL_HANDLING=0
execute_nodes_handle_signal() {
  _ens_signal_status="$1"
  [ "${EXEC_SIGNAL_HANDLING:-0}" -eq 0 ] || exit "$_ens_signal_status"
  EXEC_SIGNAL_HANDLING=1
  trap - INT TERM
  error -c cli,vlan "Execute interrupted (rc=$_ens_signal_status); reconciling tracked node and router workers"
  execute_nodes_reconcile_signal_children
  if type merv_action_progress_fail >/dev/null 2>&1; then
    merv_action_progress_fail "Apply interrupted; tracked workers were stopped"
  fi
  exit "$_ens_signal_status"
}

# ----------------------------------------------------------- Concurrency lock --
# execute_nodes orchestrates a local manager apply plus remote node runs. The
# local manager self-locks, but two overlapping execute_nodes invocations (e.g.
# UI double-submit) would still fire redundant remote work. Take a NON-BLOCKING
# self-lock so the second invocation skips cleanly. Lower urgency than sync/
# mac_refresh (no local config files are overwritten here), hence best-effort.
EXEC_NODES_LOCK="$LOCKDIR/execute_nodes.lock"
EXEC_NODES_LOCK_ACQUIRED=0
EXEC_ACTION_LOCK_ACQUIRED=0
EXEC_PHASE4_ACTION_LOCK_HELD=0
_exec_action_lock_path="${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}"
_exec_lock_ack_action=executenodes_vlanmgr
[ "${1:-}" = nodesonly ] && _exec_lock_ack_action=executenodesonly_vlanmgr
merv_action_lock_enter "$_exec_action_lock_path"
_exec_action_lock_rc=$?
if [ "$_exec_action_lock_rc" -eq 0 ]; then
  _exec_action_lock_mode="${MERV_ACTION_LOCK_MODE:-none}"
  [ "$_exec_action_lock_mode" = self ] && EXEC_ACTION_LOCK_ACQUIRED=1
  EXEC_PHASE4_ACTION_LOCK_HELD=1
  _exec_action_lock_nonce="$MERV_ACTION_LOCK_NONCE"
  _exec_action_lock_start="$MERV_ACTION_LOCK_START"
  if ! merv_action_lock_export_child_context; then
    merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_exec_lock_ack_action" \
      "${_exec_lock_ack_action}" "Preparing apply..."
    merv_action_progress_fail "The apply owner context was invalid; no work was started."
    action_ack_lock_failure "$MERV_PROGRESS_TOKEN" "$_exec_lock_ack_action" 4 global >/dev/null 2>&1 || :
    merv_action_lock_leave "$_exec_action_lock_path" "$_exec_action_lock_nonce" \
      "$_exec_action_lock_start" "$_exec_action_lock_mode" >/dev/null 2>&1 || :
    exit 75
  fi
else
  merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_exec_lock_ack_action" \
    "${_exec_lock_ack_action}" "Preparing apply..."
  _exec_lock_message="The apply could not start because its action lock could not be acquired."
  [ "$_exec_action_lock_rc" -eq 3 ] && _exec_lock_message="Another configuration action is already running; the apply was not started."
  merv_action_progress_fail "$_exec_lock_message"
  if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_lock_failure >/dev/null 2>&1; then
    action_ack_lock_failure "$MERV_PROGRESS_TOKEN" "$_exec_lock_ack_action" \
      "$_exec_action_lock_rc" global >/dev/null 2>&1 || :
  fi
  exit 75
fi
if type merv_owner_lock_acquire >/dev/null 2>&1; then
  mkdir -p "$LOCKDIR" 2>/dev/null || {
    error -c cli,vlan "Execute: unable to prepare its lock directory"
    if [ "$EXEC_ACTION_LOCK_ACQUIRED" -eq 1 ]; then
      merv_action_lock_leave "$_exec_action_lock_path" "$_exec_action_lock_nonce" "$_exec_action_lock_start" "${_exec_action_lock_mode:-self}" >/dev/null 2>&1 || error -c cli,vlan "Execute: global action-lock cleanup failed"
      [ -d "${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}" ] && warn -c cli,vlan "Execute: global action lock was retained for recovery"
    fi
    exit 1
  }
  if merv_owner_lock_acquire "$EXEC_NODES_LOCK" "${MERV_EXEC_NODES_LOCK_STALE_SEC:-900}" 0 "execute_nodes"; then
    EXEC_NODES_LOCK_ACQUIRED=1
    _exec_nodes_lock_nonce="$MERV_LOCK_NONCE"
    _exec_nodes_owner_pid="$$"
    _exec_nodes_owner_start="${MERV_LOCK_START:-}"
    trap 'execute_nodes_progress_cleanup' EXIT
    trap 'execute_nodes_handle_signal 130' INT
    trap 'execute_nodes_handle_signal 143' TERM
  else
    if [ "$EXEC_ACTION_LOCK_ACQUIRED" -eq 1 ]; then
      if merv_action_lock_leave "$_exec_action_lock_path" "$_exec_action_lock_nonce" "$_exec_action_lock_start" "${_exec_action_lock_mode:-self}" >/dev/null 2>&1; then
        EXEC_ACTION_LOCK_ACQUIRED=0
      else
        error -c cli,vlan "Execute: could not release the global action lock after contention; lock retained for recovery"
      fi
    fi
    warn -c cli,vlan "Execute: another execute_nodes run is in progress — skipping"
    exit 0
  fi
fi
export EXEC_PHASE4_ACTION_LOCK_HELD
# ============================================================================ #
#                          INITIALIZATION & LOGGING                            #
# Display welcome message and prepare for node execution. Log script           #
# invocation for diagnostic purposes.                                          #
# ============================================================================ #

info -c cli,vlan "=== VLAN Manager Node Execution ==="
info -c cli,vlan ""

# Optional mode selector (accept "nodesonly" to skip local execution)
MODE="full"
if [ $# -gt 0 ]; then
    case "$1" in
        nodesonly)
            MODE="nodesonly"
            shift
            info -c cli,vlan "Nodes-only mode: local VLAN manager execution will be skipped"
            ;;
        *)
            warn -c cli,vlan "Unknown argument '$1'; ignoring and proceeding normally"
            ;;
    esac
fi

if [ "$MODE" = "full" ]; then
    EXECUTE_PROGRESS_ACTION="executenodes_vlanmgr"
    EXECUTE_PROGRESS_LABEL="Apply VLAN + Nodes"
    EXECUTE_PROGRESS_START="Preparing router and nodes..."
else
    EXECUTE_PROGRESS_ACTION="executenodesonly_vlanmgr"
    EXECUTE_PROGRESS_LABEL="Apply VLAN to Nodes"
    EXECUTE_PROGRESS_START="Preparing node apply..."
fi
merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$EXECUTE_PROGRESS_ACTION" \
    "$EXECUTE_PROGRESS_LABEL" "$EXECUTE_PROGRESS_START"

if merv_update_mutation_blocked; then
  warn -c cli,vlan "Execute refused: Update maintenance is active"
  merv_action_progress_fail "Apply refused while Update maintenance is active"
  exit 75
fi

EXEC_RUNTIME_OWNED=0
if type merv_action_runtime_start >/dev/null 2>&1 &&
   merv_action_runtime_start "$EXECUTE_PROGRESS_ACTION" "$EXECUTE_PROGRESS_LABEL" \
     "Applying VLAN configuration on router and node(s)..."; then
  EXEC_RUNTIME_OWNED=1
fi

# ============================================================================ #
#                         PRE-EXECUTION VALIDATION                             #
# Verify that all required files and configurations are present and valid      #
# before attempting to connect to or execute on any nodes. Abort if checks     #
# fail to prevent partial or corrupted state.                                  #
# ============================================================================ #

# Verify settings.json exists at expected location
if [ ! -f "$SETTINGS_FILE" ]; then
    error -c cli,vlan "ERROR: Settings file not found at $SETTINGS_FILE"
    exit 1
fi

# Verify SSH keys are effectively installed via shared helper
if ! ssh_keys_effectively_installed; then
    error -c cli,vlan "ERROR: SSH keys are not fully configured"
    warn -c cli,vlan "Either SSH_KEYS_INSTALLED is 0/missing and no key files exist, or the SSH keys have not been generated/installed yet."
    warn -c cli,vlan "Use 'SSH Key Install' in the UI to set them up."
    exit 1
fi

# Verify SSH key pair files actually exist on filesystem
if [ -z "${SSH_KEY:-}" ] || [ ! -f "$SSH_KEY" ] || \
   [ -z "${SSH_PUBKEY:-}" ] || [ ! -f "$SSH_PUBKEY" ]; then
    error -c cli,vlan "ERROR: SSH key files not found"
    warn -c cli,vlan "Please run the SSH key generator first"
    exit 1
fi

# Verify public key is installed in authorized_keys on this router
PUBKEY_CONTENT=$(cat "$SSH_PUBKEY" 2>/dev/null || printf '')
if [ -z "$PUBKEY_CONTENT" ]; then
    error -c cli,vlan "ERROR: SSH public key file is empty at $SSH_PUBKEY"
    exit 1
fi
if [ ! -f /root/.ssh/authorized_keys ] || ! grep -qF "$PUBKEY_CONTENT" /root/.ssh/authorized_keys; then
    error -c cli,vlan "ERROR: SSH public key not found in /root/.ssh/authorized_keys"
    warn -c cli,vlan "Please install the SSH keys using the 'SSH Key Install' feature"
    info -c cli,vlan "If already done, try rebooting both the main router and nodes"
    exit 1
fi

info -c cli,vlan "✓ SSH key verification passed"

# ============================================================================ #
#                             HELPER FUNCTIONS                                 #
# Utility functions for node discovery, SSH validation, JFFS verification,     #
# settings synchronization, and remote VLAN manager execution.                 #
# ============================================================================ #

# ============================================================================ #
# get_node_ips                                                                 #
# Extract NODE1-NODE10 IP addresses from settings.json. Parse JSON format       #
# and filter out "none" entries and invalid IP addresses.                      #
# ============================================================================ #
get_node_ips() {
    merv_node_list
}

NODE_IPS=$(get_node_ips)
APPLY_RUN_ID="$(date +%s 2>/dev/null || printf 0)-$$"
_exec_seen_ids=" "
_exec_seen_ips=" "
while IFS=' ' read -r _exec_check_id _exec_check_ip _exec_check_extra || [ -n "$_exec_check_id" ]; do
    [ -z "$_exec_check_extra" ] && merv_is_valid_node_id "$_exec_check_id" && _merv_is_ipv4 "$_exec_check_ip" || {
        error -c cli,vlan "Execute: invalid node list entry"
        exit 1
    }
    case "$_exec_seen_ids" in *" $_exec_check_id "*) error -c cli,vlan "Execute: duplicate node ID $_exec_check_id"; exit 1;; esac
    case "$_exec_seen_ips" in *" $_exec_check_ip "*) error -c cli,vlan "Execute: duplicate node IP $_exec_check_ip"; exit 1;; esac
    _exec_seen_ids="$_exec_seen_ids$_exec_check_id "
    _exec_seen_ips="$_exec_seen_ips$_exec_check_ip "
done <<EOF
$NODE_IPS
EOF

# Check if any nodes are configured
if [ -z "$NODE_IPS" ]; then
    warn -c cli,vlan "No nodes configured in settings.json"
    exit 0
fi

info -c cli,vlan "Found nodes: $(echo "$NODE_IPS" | awk '{print $2}' | tr '\n' ' ')"
echo ""
EXEC_NODE_COUNT=$(printf '%s\n' "$NODE_IPS" | awk 'NF { count++ } END { print count + 0 }')

# Parent transaction boundary: validate every configured node's canonical
# identity, endpoint, pinned host key, and client capability before any JFFS
# check, settings copy, or manager launch can mutate a node or the main router.
_exec_trust_file="$TMPDIR/execute_nodes_trust.$APPLY_RUN_ID"
MERV_NODE_SSH_PORT="$SSH_NODE_PORT"
export MERV_NODE_SSH_PORT
: > "$_exec_trust_file" || { error -c cli,vlan "Execute: unable to stage SSH trust preflight"; exit 1; }
while IFS=' ' read -r _exec_trust_id _exec_trust_ip _exec_trust_extra || [ -n "$_exec_trust_id" ]; do
    [ -n "$_exec_trust_id" ] || continue
    _exec_trust_mac=""
    if type json_get_flag >/dev/null 2>&1; then
        _exec_trust_mac=$(json_get_flag "AUTO_NODE${_exec_trust_id}_MAC" "" "$SETTINGS_FILE" 2>/dev/null)
    fi
    printf '%s %s %s\n' "$_exec_trust_id" "$_exec_trust_ip" "$_exec_trust_mac" >> "$_exec_trust_file" || { error -c cli,vlan "Execute: unable to stage node identity"; exit 1; }
done <<EOF
$NODE_IPS
EOF
 merv_ssh_preflight_node_set "$_exec_trust_file"
_exec_trust_rc=$?
if [ "$_exec_trust_rc" -ne 0 ]; then
    error -c cli,vlan "Execute: SSH trust preflight failed (${MERV_SSH_TRUST_LAST_REASON:-unverified-node})"
    _exec_trust_worker_rc=1
    if [ -f "$MERV_BASE/functions/ssh_trust_action.sh" ] && [ -n "${MERV_PROGRESS_TOKEN:-}" ]; then
        MERV_SSH_TRUST_ORIGINAL_ACTION="${EXECUTE_PROGRESS_ACTION:-executenodes_vlanmgr}" \
        MERV_SSH_TRUST_ACK_ACTION="${EXECUTE_PROGRESS_ACTION:-executenodes_vlanmgr}" \
        MERV_ACTION_LOCK_PARENT_HELD=1 \
        sh "$MERV_BASE/functions/ssh_trust_action.sh" probe "$MERV_PROGRESS_TOKEN" >/dev/null 2>&1
        _exec_trust_worker_rc=$?
    fi
    if [ "$_exec_trust_worker_rc" -ne 0 ] && type action_ack_ssh_trust_required >/dev/null 2>&1 && [ -n "${MERV_PROGRESS_TOKEN:-}" ]; then
        if ! action_ack_ssh_trust_required "$MERV_PROGRESS_TOKEN" "${EXECUTE_PROGRESS_ACTION:-executenodes_vlanmgr}" '{"reason":"ssh-trust-required"}' "SSH host-key verification is required before node changes." '[]' >/dev/null 2>&1; then
            error -c cli,vlan "Execute: SSH trust-required acknowledgement failed"
        fi
    fi
    exit "${_exec_trust_rc:-6}"
fi
rm -f "$_exec_trust_file" 2>/dev/null || {
    error -c cli,vlan "Execute: trust preflight temporary cleanup failed"
    exit 75
}
merv_action_progress_update preflight 1 1 15 \
    "Validated settings, SSH, and $EXEC_NODE_COUNT configured node(s)..."

# ============================================================================ #
# test_ssh_connection                                                          #
# Verify SSH connectivity to a node using dropbear client. Attempts echo       #
# command with timeout. Returns 0 if successful, 1 if connection fails.        #
# ============================================================================ #
test_ssh_connection() {
    node_id="$1"
    node_ip="$2"
    # Use wrapper-based SSH test with precheck and timeout
    if merv_ssh_test "$node_id" "$node_ip"; then
        return 0
    else
        return 1
    fi
}

# ============================================================================ #
# ensure_settings_conf_exists                                                  #
# Verify that local settings.json exists before attempting to propagate it     #
# to nodes. Abort if missing to prevent blank or corrupted node configs.       #
# ============================================================================ #
ensure_settings_conf_exists() {
    if [ ! -f "$SETTINGS_FILE" ]; then
        error -c cli,vlan "ERROR: settings.json not found at $SETTINGS_FILE"
        return 1
    fi
    return 0
}

# Verify the existing receiver temporary before publishing it on the node.
execute_stream_settings() {
    local node="$1" ip="$2" source="$3" target="$4" cmd receipt
    case "$target" in /*) ;; *) return 1 ;; esac
    case "$target" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
    mnj_settings_file_contract "$source" || return 1

    cmd="
        target='$target'; temp=\"\$target.tmp.\$\$\";
        trap 'rm -f \"\$temp\"' 0;
        trap 'exit 1' 1 2 15;
        cat > \"\$temp\" || exit 1;
        size=\$(wc -c < \"\$temp\") || exit 1;
        [ \"\${size##* }\" = '$MNJ_SETTINGS_SIZE' ] || exit 1;
        algo='$MNJ_SETTINGS_ALGO';
        if type \"\${algo}sum\" >/dev/null 2>&1; then
            line=\$(\"\${algo}sum\" < \"\$temp\") || exit 1;
            digest=\${line%% *};
        else
            line=\$(openssl dgst \"-\$algo\" < \"\$temp\") || exit 1;
            digest=\${line##* };
        fi;
        [ \"\$digest\" = '$MNJ_SETTINGS_DIGEST' ] || exit 1;
        [ ! -d \"\$target\" ] && mv -f \"\$temp\" \"\$target\" || exit 1;
        printf 'SETTINGS_PUBLISHED\n'
    "
    # Let the SSH client read the file directly. The receiver rejects short
    # streams even if a transport presents the incomplete input as clean EOF.
    receipt=$(merv_ssh_stream_stdin "$node" "$ip" "$cmd" 2>/dev/null < "$source") || return 1
    [ "$receipt" = SETTINGS_PUBLISHED ]
}

sync_settings_conf_for_node() {
    local node_id="$1" node_ip="$2"
    local remote_dir="${SETTINGSDIR:-$MERV_BASE/settings}"
    local remote_path="$remote_dir/settings.json"
    local work="${MERV_NODE_JOB_DIR:-}" prepared hardware jffs_out jffs_cmd jffs_reply jffs_vals node_hw rc=1

    [ -n "$work" ] && [ -d "$work" ] || return 1
    case "$remote_dir" in /*) ;; *) return 1 ;; esac
    case "$remote_dir" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac

    prepared="$work/settings.prepared"
    jffs_out="$work/settings.jffs"
    hardware=""

    # Combine JFFS readiness verification and remote settings directory creation
    # into one authenticated command with strict readiness-before-mutation order.
    jffs_cmd="
        jffs_on=\$(nvram get jffs2_on 2>/dev/null) || { printf 'MERV_JFFS_ERR=query_failed\n'; exit 0; }
        jffs_scripts=\$(nvram get jffs2_scripts 2>/dev/null) || { printf 'MERV_JFFS_ERR=query_failed\n'; exit 0; }
        jffs_on=\$(printf '%s' \"\$jffs_on\" | tr -d '\r') || { printf 'MERV_JFFS_ERR=query_failed\n'; exit 0; }
        jffs_scripts=\$(printf '%s' \"\$jffs_scripts\" | tr -d '\r') || { printf 'MERV_JFFS_ERR=query_failed\n'; exit 0; }
        if [ \"\$jffs_on\" != 1 ] || [ \"\$jffs_scripts\" != 1 ]; then
            case \"\$jffs_on:\$jffs_scripts\" in
                0:0|0:1|1:0) printf 'MERV_JFFS_ERR=not_ready:%s:%s\n' \"\$jffs_on\" \"\$jffs_scripts\" ;;
                *) printf 'MERV_JFFS_ERR=unknown\n' ;;
            esac
            exit 0
        fi
        mkdir -p '$remote_dir' >/dev/null 2>&1 || { printf 'MERV_JFFS_ERR=dir_failed\n'; exit 0; }
        printf 'MERV_JFFS_DIR_READY\n'
    "

    if ! printf '' 2>/dev/null > "$jffs_out"; then
        error -c cli,vlan "✗ Failed to stage JFFS readiness response on NODE${node_id} ($node_ip)"
        return 1
    fi
    MERV_NODE_ENDPOINT_SELECTED=""
    MERV_SSH_LAST_REASON=""
    if ! merv_ssh_exec "$node_id" "$node_ip" "$jffs_cmd" > "$jffs_out" 2>/dev/null; then
        rm -f "$jffs_out" 2>/dev/null
        if [ -n "${MERV_SSH_LAST_REASON:-}" ]; then
            error -c cli,vlan "✗ Failed to determine JFFS status on $node_ip ($MERV_SSH_LAST_REASON)"
        else
            error -c cli,vlan "✗ Failed to determine JFFS status on $node_ip"
        fi
        return 1
    fi
    [ -n "${MERV_NODE_ENDPOINT_SELECTED:-}" ] && node_ip="$MERV_NODE_ENDPOINT_SELECTED"

    jffs_reply=$(cat "$jffs_out" 2>/dev/null) || {
        rm -f "$jffs_out" 2>/dev/null
        error -c cli,vlan "✗ Failed to read JFFS readiness response from NODE${node_id} ($node_ip)"
        return 1
    }
    rm -f "$jffs_out" 2>/dev/null

    case "$jffs_reply" in
        MERV_JFFS_DIR_READY)
            info -c cli,vlan "✓ JFFS already enabled on $node_ip"
            info -c cli,vlan "✓ Ensured directory $remote_dir on $node_ip"
            ;;
        MERV_JFFS_ERR=not_ready:0:0|MERV_JFFS_ERR=not_ready:0:1|MERV_JFFS_ERR=not_ready:1:0)
            jffs_vals="${jffs_reply#MERV_JFFS_ERR=not_ready:}"
            error -c cli,vlan "✗ JFFS is not fully enabled on $node_ip (jffs2_on=${jffs_vals%:*}, jffs2_scripts=${jffs_vals#*:})"
            error -c cli,vlan '   "Sync Nodes" must be executed before multi-configuring nodes.'
            return 1
            ;;
        MERV_JFFS_ERR=unknown)
            error -c cli,vlan "✗ Failed to determine JFFS status on $node_ip (unknown jffs2_on/jffs2_scripts value)"
            error -c cli,vlan '   "Sync Nodes" must be executed before multi-configuring nodes.'
            return 1
            ;;
        MERV_JFFS_ERR=query_failed)
            error -c cli,vlan "✗ Failed to determine JFFS status on $node_ip"
            return 1
            ;;
        MERV_JFFS_ERR=dir_failed)
            error -c cli,vlan "✗ Failed to create directory $remote_dir on $node_ip"
            return 1
            ;;
        *)
            error -c cli,vlan "✗ Unexpected JFFS readiness response from NODE${node_id} ($node_ip)"
            return 1
            ;;
    esac

    # Keep Hardware acquisition as its original separate SSH operation.
    # Inherited limitations (documented in R3-M3a-P1, not resolved here):
    # json_extract_hardware_section is line-oriented and expects a canonical
    # standalone root "Hardware": { ... } block; split/escaped/duplicate/
    # same-line-sibling JSON forms, non-file or unreadable settings.json edge
    # cases, and grep-based extraction-vs-absence ambiguity remain unchanged.
    node_hw=$(merv_ssh_exec "$node_id" "$node_ip" "
        if [ -f '$remote_path' ]; then
            . '$remote_dir/lib_json.sh' 2>/dev/null || exit 1
            json_extract_hardware_section '$remote_path' 2>/dev/null || {
                grep -q '\"Hardware\"[[:space:]]*:' '$remote_path'
                [ \"\$?\" -eq 1 ]
            }
        fi
    " 2>/dev/null) || {
        error -c cli,vlan "✗ Failed to read existing hardware on NODE${node_id}"
        return 1
    }

    [ -z "$node_hw" ] || hardware="$work/settings.hardware"
    if { [ -z "$hardware" ] || printf '%s\n' "$node_hw" 2>/dev/null > "$hardware"; } &&
       mnj_prepare_node_settings "$SETTINGS_FILE" "$node_id" "$prepared" "$hardware" &&
       execute_stream_settings "$node_id" "$node_ip" "$prepared" "$remote_path"; then
        info -c cli,vlan "✓ Published verified settings.json on NODE${node_id} ($node_ip)"
        rc=0
    else
        error -c cli,vlan "✗ Failed to publish verified settings.json on NODE${node_id} ($node_ip)"
    fi
    rm -f "$prepared" "$hardware" "$jffs_out" 2>/dev/null
    return "$rc"
}

# Verify local settings.json exists before proceeding with any node operations
if ! ensure_settings_conf_exists; then
    exit 1
fi

# ============================================================================ #
# verify_node_completion                                                       #
# Check if a node has completed mervlan_manager execution by reading its       #
# completion marker file. Returns 0 if complete, 1 if not.                     #
# ============================================================================ #
verify_node_completion() {
    node_id="$1"
    node_ip="$2"
    _vnc_deadline=$(( $(date +%s) + ${MERV_NODE_COMPLETION_MAX_SEC:-600} ))
    while [ "$(date +%s)" -lt "$_vnc_deadline" ]; do
        marker_content=$(MERV_SSH_RETRIES=1 merv_ssh_exec "$node_id" "$node_ip" "sh '$MERV_BASE/functions/mervlan_node_runner.sh' status '$APPLY_RUN_ID' '$node_id'" 2>/dev/null)
        if [ $? -eq 0 ] && execute_status_valid "$marker_content" "$node_id"; then
            case "$EXEC_STATUS_STATE" in
                complete) return 0 ;;
                failed) fetch_node_runner_logs "$node_id" "$node_ip"; return 1 ;;
            esac
        fi
        sleep "${MERV_NODE_MARKER_POLL_SEC:-5}"
    done
    # Detached runners are not tied to this SSH session. Reconcile the exact
    # run/node identity before reporting timeout to the parent pool.
    MERV_SSH_RETRIES=1 merv_ssh_exec "$node_id" "$node_ip" \
      "sh '$MERV_BASE/functions/mervlan_node_runner.sh' cancel '$APPLY_RUN_ID' '$node_id'" \
      >/dev/null 2>&1 || :
    fetch_node_runner_logs "$node_id" "$node_ip"
    return 1
}

# Strictly validate the remote runner payload again on the parent.  The remote
# runner already validates its file; this prevents an SSH response from being
# mistaken for a current-run terminal status.
execute_status_valid() {
    _esv_text="$1" _esv_node="$2"
    EXEC_STATUS_STATE=""; _esv_keys=" "
    _esv_run=""; _esv_pid=""; _esv_start=""; _esv_started=""; _esv_done=""; _esv_exit=""; _esv_reason=""
    while IFS= read -r _esv_line || [ -n "$_esv_line" ]; do
        case "$_esv_line" in *=*) _esv_key=${_esv_line%%=*}; _esv_val=${_esv_line#*=} ;; *) return 1;; esac
        case "$_esv_keys" in *" $_esv_key "*) return 1;; esac
        _esv_keys="$_esv_keys$_esv_key "
        case "$_esv_key" in
            format_version) [ "$_esv_val" = 1 ] || return 1;; run_id) _esv_run=$_esv_val;; node_id) [ "$_esv_val" = "$_esv_node" ] || return 1;;
            state) EXEC_STATUS_STATE=$_esv_val;; pid) _esv_pid=$_esv_val;; proc_start_time) _esv_start=$_esv_val;; started_epoch) _esv_started=$_esv_val;;
            completed_epoch) _esv_done=$_esv_val;; exit_code) _esv_exit=$_esv_val;; reason) _esv_reason=$_esv_val;; *) return 1;; esac
    done <<EOF
$_esv_text
EOF
    for _esv_required in format_version run_id node_id state pid proc_start_time started_epoch completed_epoch exit_code reason; do
        case "$_esv_keys" in *" $_esv_required "*) ;; *) return 1;; esac
    done
    [ "$_esv_run" = "$APPLY_RUN_ID" ] || return 1
    case "$_esv_pid:$_esv_start:$_esv_started:$_esv_done" in *[!0-9:]*|:*|*::*) return 1;; esac
    case "$_esv_reason" in ''|*[!A-Za-z0-9._-]*) return 1;; esac
    case "$EXEC_STATUS_STATE" in
      started) [ "$_esv_done" = 0 ] && [ -z "$_esv_exit" ];;
      complete) [ "$_esv_exit" = 0 ] && [ "$_esv_done" -ge "$_esv_started" ] 2>/dev/null;;
      failed) case "$_esv_exit" in ''|*[!0-9]*) false;; *) [ "$_esv_exit" -ne 0 ] 2>/dev/null && [ "$_esv_done" -ge "$_esv_started" ] 2>/dev/null;; esac;;
      *) false;;
    esac
}

fetch_node_runner_logs() {
    _enrl_id="$1" _enrl_ip="$2"
    [ "${DEBUG:-0}" = 1 ] || [ "${MERV_NODE_FETCH_LOGS_ON_FAILURE:-0}" = 1 ] || return 0
    _enrl_out=$(MERV_SSH_RETRIES=1 merv_ssh_exec "$_enrl_id" "$_enrl_ip" "d='$MERV_NODE_STATUS_ROOT/$APPLY_RUN_ID'; for f in \"\$d/cli.log\" \"\$d/vlan.log\" \"\$d/stdout.log\"; do [ -f \"\$f\" ] && tail -n 200 \"\$f\"; done" 2>/dev/null)
    [ -n "$_enrl_out" ] && printf '%s\n' "$_enrl_out" | while IFS= read -r _enrl_line; do info -c vlan "NODE${_enrl_id}: $_enrl_line"; done
}

# ============================================================================ #
# execute_vlan_manager_on_node                                                 #
# Invoke mervlan_manager.sh on a remote node via SSH. Logs all steps and       #
# captures output. Returns 0 on success, 1 on failure.                         #
# ============================================================================ #
execute_vlan_manager_on_node() {
    local node_id="$1" node_ip="$2"
    local remote_vlan_manager remote_runner launch_cmd launch_out output="" rc=1
    remote_vlan_manager="$(printf '%s' "$MERV_BASE/functions/mervlan_manager.sh" | tr -d '\r')"
    remote_runner="$(printf '%s' "$MERV_BASE/functions/mervlan_node_runner.sh" | tr -d '\r')"
    case "$remote_vlan_manager" in /*) ;; *) return 1 ;; esac
    case "$remote_vlan_manager" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
    case "$remote_runner" in /*) ;; *) return 1 ;; esac
    case "$remote_runner" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac

    info -c cli,vlan "Executing VLAN manager on $node_ip..."

    # Check Manager existence and launch the detached runner in one
    # authenticated operation.  Retain the default pre-command reachability
    # budget (MERV_SSH_RETRIES) while enforcing strict single-shot execution
    # (MERV_SSH_EXEC_RETRY_SAFE=0) so an ambiguous timeout or remote failure
    # never replays the launch.
    launch_cmd="
        if [ ! -f '$remote_vlan_manager' ]; then
            printf 'MERV_LAUNCH_MISSING_MANAGER\n'
            exit 0
        fi
        sh '$remote_runner' start '$APPLY_RUN_ID' '$node_id'
    "

    MERV_NODE_ENDPOINT_SELECTED=""
    MERV_SSH_LAST_REASON=""
    if [ -n "${MERV_NODE_JOB_DIR:-}" ] && [ -d "$MERV_NODE_JOB_DIR" ]; then
        launch_out="$MERV_NODE_JOB_DIR/launch.out"
        if ! printf '' 2>/dev/null > "$launch_out"; then
            error -c cli,vlan "✗ Failed to stage launch response on $node_ip"
            return 1
        fi
        MERV_SSH_EXEC_RETRY_SAFE=0 merv_ssh_exec "$node_id" "$node_ip" "$launch_cmd" > "$launch_out" 2>/dev/null
        rc=$?
        [ "$rc" -eq 0 ] && [ -n "${MERV_NODE_ENDPOINT_SELECTED:-}" ] && node_ip="$MERV_NODE_ENDPOINT_SELECTED"
        if [ "$rc" -eq 0 ]; then
            output=$(cat "$launch_out" 2>/dev/null) || {
                rm -f "$launch_out" 2>/dev/null
                error -c cli,vlan "✗ Failed to read launch response from $node_ip"
                return 1
            }
        fi
        rm -f "$launch_out" 2>/dev/null
    else
        output=$(MERV_SSH_EXEC_RETRY_SAFE=0 merv_ssh_exec "$node_id" "$node_ip" "$launch_cmd" 2>/dev/null)
        rc=$?
    fi

    if [ "$rc" -ne 0 ]; then
        if [ -n "${MERV_SSH_LAST_REASON:-}" ]; then
            error -c cli,vlan "✗ Failed to execute VLAN manager on $node_ip (rc=$rc, reason=$MERV_SSH_LAST_REASON)"
        else
            error -c cli,vlan "✗ Failed to execute VLAN manager on $node_ip (rc=$rc)"
        fi
        return 1
    fi

    case "$output" in
        MERV_LAUNCH_MISSING_MANAGER)
            error -c cli,vlan "✗ VLAN manager script missing on $node_ip at $remote_vlan_manager"
            warn  -c cli,vlan "   Run 'Sync Nodes' to deploy the addon before executing nodes"
            return 1
            ;;
        started|complete)
            info -c cli,vlan "✓ Successfully executed VLAN manager on $node_ip"
            return 0
            ;;
        failed)
            error -c cli,vlan "✗ VLAN manager failed immediately on $node_ip"
            if type fetch_node_runner_logs >/dev/null 2>&1; then
                fetch_node_runner_logs "$node_id" "$node_ip"
            fi
            return 1
            ;;
        *)
            error -c cli,vlan "✗ Unexpected VLAN manager launch response on $node_ip"
            return 1
            ;;
    esac
}

# Bounded-worker handlers.  Parent aggregation remains in this script.
execute_prepare_job() {
    _epj_id="$1" _epj_ip="$2"
    MERV_NODE_ENDPOINT_SELECTED=""
    test_ssh_connection "$_epj_id" "$_epj_ip" || return 1
    [ -n "${MERV_NODE_ENDPOINT_SELECTED:-}" ] && _epj_ip="$MERV_NODE_ENDPOINT_SELECTED"
    sync_settings_conf_for_node "$_epj_id" "$_epj_ip"
}
execute_launch_job() { execute_vlan_manager_on_node "$1" "$2"; }
execute_status_job() { verify_node_completion "$1" "$2"; }

# Parent-only progress hook for bounded node worker pools. Each worker writes
# only to its own result file; this hook aggregates validated success markers
# into a small user-facing node count without exposing the full CLI log.
execute_nodes_progress_hook() {
    [ "${MERV_ACTION_PROGRESS_ENABLED:-0}" -eq 1 ] || return 0
    _enph_root="$1"
    _enph_phase="$2"
    _enph_nodes_file=""
    _enph_base=0
    _enph_span=0
    _enph_label="Working on nodes..."
    case "$_enph_phase" in
        prepare)
            _enph_nodes_file="${_exec_nodes_file:-}"
            _enph_base=25
            _enph_span=15
            _enph_label="Preparing nodes"
            ;;
        launch)
            _enph_nodes_file="${_exec_jobs_root:-}/ready"
            _enph_base=45
            if [ "${MODE:-full}" = "nodesonly" ]; then
                _enph_span=30
                _enph_label="Applying VLAN configuration to nodes"
            else
                _enph_span=25
                _enph_label="Applying VLAN configuration on router and nodes"
            fi
            ;;
        status)
            _enph_nodes_file="${_exec_jobs_root:-}/launched"
            if [ "${MODE:-full}" = "nodesonly" ]; then
                _enph_base=90
                _enph_span=7
            else
                _enph_base=85
                _enph_span=10
            fi
            _enph_label="Verifying node completion"
            ;;
        *) return 0 ;;
    esac
    [ -f "$_enph_nodes_file" ] || return 0
    _enph_total=$(awk 'NF { count++ } END { print count + 0 }' "$_enph_nodes_file" 2>/dev/null)
    case "$_enph_total" in ''|*[!0-9]*) _enph_total=0 ;; esac
    [ "$_enph_total" -gt 0 ] 2>/dev/null || return 0
    _enph_done=0
    while IFS=' ' read -r _enph_node _enph_ip _enph_extra || [ -n "$_enph_node" ]; do
        [ -z "$_enph_extra" ] || continue
        [ -f "$_enph_root/node_${_enph_node}/result" ] || continue
        grep -q '^state=ok$' "$_enph_root/node_${_enph_node}/result" 2>/dev/null &&
            _enph_done=$((_enph_done + 1))
    done < "$_enph_nodes_file"
    _enph_percent=$((_enph_base + (_enph_span * _enph_done / _enph_total)))
    merv_action_progress_update "$_enph_phase" "$_enph_done" "$_enph_total" \
        "$_enph_percent" "$_enph_label: $_enph_done of $_enph_total complete..."
}

execute_supervise_local_manager() {
    _eslm_pid="$1"; _eslm_start="$2"; _eslm_rc_file="$3"; _eslm_limit="$4"
    case "$_eslm_pid:$_eslm_start:$_eslm_limit" in *[!0-9:]*|:*|*::*) return 125 ;; esac
    _eslm_deadline=$(( $(date +%s 2>/dev/null || printf 0) + _eslm_limit ))
    while merv_process_identity_matches "$_eslm_pid" "$_eslm_start" 2>/dev/null; do
        _eslm_now=$(date +%s 2>/dev/null || printf 0)
        [ "$_eslm_now" -lt "$_eslm_deadline" ] 2>/dev/null || break
        sleep 1
    done
    if merv_process_identity_matches "$_eslm_pid" "$_eslm_start" 2>/dev/null; then
        kill -TERM "$_eslm_pid" 2>/dev/null || return 124
        _eslm_n=0
        while [ "$_eslm_n" -lt 5 ] && merv_process_identity_matches "$_eslm_pid" "$_eslm_start" 2>/dev/null; do sleep 1; _eslm_n=$((_eslm_n + 1)); done
        if merv_process_identity_matches "$_eslm_pid" "$_eslm_start" 2>/dev/null; then
            kill -KILL "$_eslm_pid" 2>/dev/null || return 124
            sleep 1
        fi
    fi
    wait "$_eslm_pid" 2>/dev/null
    _eslm_wait_rc=$?
    [ "$_eslm_wait_rc" -eq 0 ] || info -c vlan "Execute: local manager wait returned rc=$_eslm_wait_rc; using its published result"
    # The tracked child is the manager itself, not a bookkeeping wrapper.
    # Its wait status is the authoritative terminal result.
    return "$_eslm_wait_rc"
}

# ============================================================================ #
#                      MAIN NODE EXECUTION LOOP                                #
# Phase 1: Prepare nodes (connectivity and verified settings publication)      #
# Phase 2: Execute VLAN manager on all nodes in parallel                       #
# Phase 3: Verify completion of all nodes before proceeding                    #
# ============================================================================ #

info -c cli,vlan "Starting VLAN manager execution on nodes..."
overall_success=true
local_success=true

# Track which nodes are ready for execution
READY_NODES=""
LAUNCHED_NODES=""

# ============================================================================ #
# PHASE 1: Prepare all nodes in bounded parallel workers                       #
# ============================================================================ #
info -c cli,vlan "--- Phase 1: Preparing nodes ---"

_exec_nodes_file="$TMPDIR/execute_nodes.$APPLY_RUN_ID"
printf '%s\n' "$NODE_IPS" > "$_exec_nodes_file"
_exec_jobs_root="$TMPDIR/node_jobs/$APPLY_RUN_ID"
merv_action_progress_update node_prepare 0 "$EXEC_NODE_COUNT" 25 \
    "Preparing nodes: 0 of $EXEC_NODE_COUNT complete..."
MNJ_POOL_PROGRESS_HOOK=execute_nodes_progress_hook
if ! mnj_pool_run "$_exec_jobs_root/prepare" prepare "${MERV_NODE_PARALLELISM:-}" "${MERV_NODE_PREPARE_MAX_SEC:-180}" "$_exec_nodes_file" execute_prepare_job; then
    overall_success=false
fi
execute_nodes_progress_hook "$_exec_jobs_root/prepare" prepare
while IFS=' ' read -r node_id node_ip _exec_extra || [ -n "$node_id" ]; do
    [ -z "$_exec_extra" ] || continue
    if mnj_result_validate "$_exec_jobs_root/prepare/node_$node_id/result" "$node_id" prepare && [ "$MNJ_RESULT_STATE" = ok ]; then
        READY_NODES="${READY_NODES}${READY_NODES:+
}$node_id $node_ip"
    else
        overall_success=false
    fi
done < "$_exec_nodes_file"
_execute_ready_count=$(printf '%s\n' "$READY_NODES" | awk 'NF { count++ } END { print count + 0 }')
merv_action_progress_update node_prepare "$_execute_ready_count" "$EXEC_NODE_COUNT" 40 \
    "Nodes prepared: $_execute_ready_count of $EXEC_NODE_COUNT ready..."

if [ "$_execute_ready_count" -ne "$EXEC_NODE_COUNT" ] 2>/dev/null; then
    error -c cli,vlan "Node preparation was not complete for the configured set; refusing partial mutation"
    overall_success=false
elif [ -z "$READY_NODES" ]; then
    warn -c cli,vlan "No nodes ready for execution"
    
    # Still run main router if not in nodesonly mode
    if [ "$MODE" != "nodesonly" ]; then
        info -c cli,vlan "Executing VLAN manager on main router (no nodes)..."
        local_script="$(printf '%s' "$MERV_BASE/functions/mervlan_manager.sh" | tr -d '\r')"
        if [ -f "$local_script" ]; then
            # Keep collection in the shared final phase below so a no-node
            # combined run cannot publish the client inventory twice.
            # Track the actual manager child even when there are no remote
            # nodes. This keeps signal/timeout cancellation authenticated in
            # the no-node path as well as the parallel path below.
            MERV_PROGRESS_TOKEN="" MERV_ACTION_RUNTIME_OWNER=1 \
              sh "$local_script" --no-collect >>"$CLI_LOG" 2>&1 &
            main_pid=$!
            main_start=$(merv_proc_start_time "$main_pid" 2>/dev/null || printf '')
            case "$main_start" in
              ''|*[!0-9]*)
                error -c cli,vlan "ERROR: Could not record local manager process identity"
                wait "$main_pid" 2>/dev/null || :
                local_success=false
                main_pid=""
                ;;
              *)
                execute_supervise_local_manager "$main_pid" "$main_start" "" "${MERV_MAIN_MANAGER_MAX_SEC:-600}"
                _main_supervise_rc=$?
                [ "$_main_supervise_rc" -eq 0 ] && local_success=true || local_success=false
                main_pid=""
                ;;
            esac
        fi
    fi
else
    # ============================================================================ #
    # PHASE 2: Execute VLAN manager on ALL in parallel (nodes + main router)     #
    # ============================================================================ #
    info -c cli,vlan "--- Phase 2: Executing on all routers in parallel ---"
    
    printf '%s\n' "$READY_NODES" > "$_exec_jobs_root/ready"
    _execute_ready_count=$(printf '%s\n' "$READY_NODES" | awk 'NF { count++ } END { print count + 0 }')
    if [ "$MODE" = "nodesonly" ]; then
        merv_action_progress_update apply 0 "$EXEC_NODE_COUNT" 45 \
            "Starting VLAN configuration on $_execute_ready_count node(s)..."
    else
        merv_action_progress_update apply 0 "$EXEC_NODE_COUNT" 45 \
            "Starting VLAN configuration on router and $_execute_ready_count node(s)..."
    fi
    if ! mnj_pool_run "$_exec_jobs_root/launch" launch "${MERV_NODE_PARALLELISM:-}" "${MERV_NODE_LAUNCH_MAX_SEC:-180}" "$_exec_jobs_root/ready" execute_launch_job; then
        overall_success=false
    fi
    execute_nodes_progress_hook "$_exec_jobs_root/launch" launch
    while IFS=' ' read -r node_id node_ip _exec_extra || [ -n "$node_id" ]; do
        [ -z "$_exec_extra" ] || continue
        if mnj_result_validate "$_exec_jobs_root/launch/node_$node_id/result" "$node_id" launch && [ "$MNJ_RESULT_STATE" = ok ]; then
            LAUNCHED_NODES="${LAUNCHED_NODES}${LAUNCHED_NODES:+
}$node_id $node_ip"
        else
            overall_success=false
        fi
    done < "$_exec_jobs_root/ready"
    
    # Launch main router execution in background (with --no-collect flag)
    if [ "$MODE" != "nodesonly" ]; then
        info -c cli,vlan "Launching execution on main router..."
        local_script="$(printf '%s' "$MERV_BASE/functions/mervlan_manager.sh" | tr -d '\r')"
        if [ -f "$local_script" ]; then
            # Track the manager process itself. A bookkeeping wrapper may die
            # while its manager child continues mutating the router.
            MERV_PROGRESS_TOKEN="" MERV_ACTION_RUNTIME_OWNER=1 \
              sh "$local_script" --no-collect >>"$CLI_LOG" 2>&1 &
            main_pid=$!
            main_start=$(merv_proc_start_time "$main_pid" 2>/dev/null || printf '')
            case "$main_start" in
              ''|*[!0-9]*)
                error -c cli,vlan "ERROR: Could not record local manager process identity"
                # The manager is a direct child, so waiting reaps it without
                # issuing an unauthenticated PID kill.
                wait "$main_pid" 2>/dev/null || :
                local_success=false
                main_pid=""
                ;;
            esac
        fi
    fi
    
    # Wait for all background executions to complete
    if [ "$MODE" = "nodesonly" ]; then
        merv_action_progress_update wait 0 1 75 \
            "Waiting for $_execute_ready_count node(s) to finish..."
    else
        merv_action_progress_update wait 0 1 70 \
            "Waiting for router and $_execute_ready_count node(s) to finish..."
    fi
    info -c cli,vlan "Waiting for all executions to complete..."
    if [ -n "${main_pid:-}" ]; then
        execute_supervise_local_manager "$main_pid" "$main_start" "" "${MERV_MAIN_MANAGER_MAX_SEC:-600}"
        _main_supervise_rc=$?
        [ "$_main_supervise_rc" -eq 0 ] || local_success=false
    fi
    if [ "$MODE" = "nodesonly" ]; then
        merv_action_progress_update wait 1 1 90 \
            "Node operations finished; verifying node completion..."
    else
        merv_action_progress_update wait 1 2 78 \
            "Router execution finished; waiting for node operations..."
    fi
    info -c cli,vlan "All executions finished"
    
    # Check if main router succeeded (if we ran it)
    if [ "$MODE" != "nodesonly" ]; then
        if [ -n "${main_pid:-}" ]; then
            _main_rc="${_main_supervise_rc:-1}"
            if [ "${_main_rc:-1}" = "0" ]; then
                info -c cli,vlan "✓ Main router execution completed"
                local_success=true
            else
                error -c cli,vlan "✗ Main router execution failed (rc=${_main_rc:-?})"
                local_success=false
            fi
        elif [ -n "${local_script:-}" ] && [ ! -f "$local_script" ]; then
            error -c cli,vlan "✗ Local VLAN manager script missing"
            local_success=false
        else
            # rc file missing (script may not have been launched)
            warn -c cli,vlan "⚠ Main router exit status unavailable"
            local_success=false
        fi
    fi
    
    # ============================================================================ #
    # PHASE 3: Verify completion markers on all nodes                            #
    # ============================================================================ #
    info -c cli,vlan "--- Phase 3: Verifying node completions ---"

    if [ -n "$LAUNCHED_NODES" ]; then
        printf '%s\n' "$LAUNCHED_NODES" > "$_exec_jobs_root/launched"
        if [ "$MODE" = "nodesonly" ]; then
            merv_action_progress_update verify 0 "$EXEC_NODE_COUNT" 90 \
                "Verifying node completion: 0 of $EXEC_NODE_COUNT complete..."
        else
            merv_action_progress_update verify 0 "$EXEC_NODE_COUNT" 85 \
                "Verifying node completion: 0 of $EXEC_NODE_COUNT complete..."
        fi
        MNJ_POOL_PROGRESS_HOOK=execute_nodes_progress_hook
        if ! mnj_pool_run "$_exec_jobs_root/status" status "${MERV_NODE_PARALLELISM:-}" "${MERV_NODE_COMPLETION_MAX_SEC:-600}" "$_exec_jobs_root/launched" execute_status_job; then
            overall_success=false
        fi
        execute_nodes_progress_hook "$_exec_jobs_root/status" status
    else
        warn -c cli,vlan "No node launches acknowledged; skipping completion polling"
    fi
    
    # ============================================================================ #
    # PHASE 4: Publish one cluster observation after all work is verified       #
    # ============================================================================ #
    # A detached node manager must finish and publish a successful terminal
    # marker before the router-owned snapshot can update its MAC-shield DB.
    # Otherwise the node may verify against a DB that changed mid-apply.
    if [ "$overall_success" = "true" ] && [ "$local_success" = "true" ]; then
        if [ -f "$FUNCDIR/post_apply_worker.sh" ]; then
        merv_action_progress_update complete 1 1 98 "Refreshing client inventory..."
        info -c cli,vlan "--- Phase 4: Refreshing client inventory ---"
        if MERV_OBS_EXECUTE_NODES_OWNER_GRANT=1 \
           MERV_OBS_EXECUTE_NODES_OWNER_PID="$_exec_nodes_owner_pid" \
           MERV_OBS_EXECUTE_NODES_OWNER_START="$_exec_nodes_owner_start" \
           MERV_OBS_EXECUTE_NODES_OWNER_NONCE="$_exec_nodes_lock_nonce" \
           MERV_ACTION_LOCK_PARENT_HELD="$EXEC_PHASE4_ACTION_LOCK_HELD" \
           MERV_OBS_NO_AUTOSTART=1 sh "$FUNCDIR/post_apply_worker.sh" \
             request snapshot collect >/dev/null 2>&1 &&
           MERV_OBS_EXECUTE_NODES_OWNER_GRANT=1 \
           MERV_OBS_EXECUTE_NODES_OWNER_PID="$_exec_nodes_owner_pid" \
           MERV_OBS_EXECUTE_NODES_OWNER_START="$_exec_nodes_owner_start" \
           MERV_OBS_EXECUTE_NODES_OWNER_NONCE="$_exec_nodes_lock_nonce" \
           MERV_ACTION_LOCK_PARENT_HELD="$EXEC_PHASE4_ACTION_LOCK_HELD" \
           sh "$FUNCDIR/post_apply_worker.sh" run-wait "${MERV_OBS_AUTOSTART_WAIT_SEC:-120}"; then
            info -c cli,vlan "✓ VLAN client list refresh completed"
        else
            _exec_observation_rc=$?
            overall_success=false
            warn -c cli,vlan "✗ Post-apply observation failed (rc=$_exec_observation_rc); generation remains pending"
        fi
    else
        overall_success=false
        warn -c cli,vlan "✗ Post-apply observation unavailable; client inventory was not refreshed"
        fi
    else
        warn -c cli,vlan "Skipping post-apply observation until every node has reached terminal verified success"
    fi
fi

echo ""

# ============================================================================ #
#                        EXECUTION SUMMARY                                     #
# Report overall success or failure based on node and main router execution    #
# results. Exit with appropriate code (0=success, 1=failure).                  #
# ============================================================================ #

info -c cli,vlan "=== Execution Summary ==="

if [ "$overall_success" = "true" ] && [ "$local_success" = "true" ]; then
    if [ "$MODE" = "nodesonly" ]; then
        info -c cli,vlan "✓ SUCCESS: VLAN manager executed on all nodes (main router skipped)"
    else
        info -c cli,vlan "✓ SUCCESS: VLAN manager executed on all nodes and main router"
    fi
    exit 0
else
    warn -c cli,vlan "⚠️  PARTIAL SUCCESS: See details above (nodes or main may have failed)"
    info -c cli,vlan "Check the log at $CLI_LOG for details"
    exit 1
fi

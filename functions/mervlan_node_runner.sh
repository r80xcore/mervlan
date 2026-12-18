#!/bin/sh
# File: mervlan_node_runner.sh || version="0.72.1"
# Structured, detached node-manager runner.  Status files are untrusted input
# to callers and are always parsed, never sourced.

: "${MERV_BASE:=/jffs/addons/mervlan}"
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" || exit 2
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] || [ ! -r "$MERV_BASE/settings/lib_owner_lock.sh" ] || . "$MERV_BASE/settings/lib_owner_lock.sh" || exit 2

MNR_ACTION="${1:-}"
MNR_RUN_ID="${2:-}"
MNR_NODE_ID="${3:-}"
MNR_PUBLISH_SEQ=0
MNR_FINAL=0
MNR_STARTED_PUBLISHED=0
MNR_CHILD_REAPED=0
MNR_CHILD_PID=""
MNR_CHILD_START=""
MNR_STARTED_EPOCH=""
MNR_GATE_DIR=""
MNR_STATUS_LOCK=""
MNR_MANAGER="${MERV_NODE_RUNNER_MANAGER:-$VLAN_MANAGER}"

mnr_valid_run_id() {
  case "$1" in
    [0-9]*-[0-9]*) ;;
    *) return 1 ;;
  esac
  _mnr_left=${1%-*}
  _mnr_right=${1#*-}
  case "$_mnr_left:$_mnr_right" in *[!0-9:]*|*:|:*) return 1 ;; esac
  return 0
}

mnr_valid_reason() {
  case "$1" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
  return 0
}

mnr_valid_status_root() {
  case "${MERV_NODE_STATUS_ROOT:-}" in
    "$RESULTDIR/node_runs"|/tmp/mervlan_tmp/selftest.*/*) ;;
    *) return 1 ;;
  esac
  case "$MERV_NODE_STATUS_ROOT" in
    *..*|*[!A-Za-z0-9_./-]*) return 1 ;;
  esac
  return 0
}

mnr_is_selftest_root() {
  case "${MERV_NODE_STATUS_ROOT:-}" in
    /tmp/mervlan_tmp/selftest.*/*) return 0 ;;
    *) return 1 ;;
  esac
}

mnr_test_fault() {
  mnr_is_selftest_root || return 1
  [ -n "${1:-}" ] || return 1
  case ",${MERV_NODE_RUNNER_FAULT:-}," in *",$1,"*) return 0 ;; esac
  return 1
}

mnr_proc_root() {
  _mnr_pr="${MERV_NODE_RUNNER_PROC_ROOT:-/proc}"
  if [ "$_mnr_pr" = "/proc" ]; then
    printf '/proc\n'
    return 0
  fi
  mnr_is_selftest_root || return 1
  case "$_mnr_pr" in
    /tmp/mervlan_tmp/selftest.*) ;;
    *) return 1 ;;
  esac
  case "$_mnr_pr" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  printf '%s\n' "$_mnr_pr"
  return 0
}

mnr_init_paths() {
  mnr_valid_run_id "$MNR_RUN_ID" || return 1
  merv_is_valid_node_id "$MNR_NODE_ID" || return 1
  mnr_valid_status_root || return 1
  MNR_RUN_DIR="$MERV_NODE_STATUS_ROOT/$MNR_RUN_ID"
  MNR_STATUS_FILE="$MNR_RUN_DIR/node_$MNR_NODE_ID.status"
  MNR_STATUS_LOCK="$MNR_RUN_DIR/.node_${MNR_NODE_ID}.lock"
  return 0
}

# Classify a target process by authenticated PID and /proc start time:
# live | dead | reused | unknown
mnr_proc_state() {
  _mps_pid="${1:-}"
  _mps_expected="${2:-}"
  _mps_root="${3:-}"
  if [ -z "$_mps_root" ]; then
    _mps_root=$(mnr_proc_root 2>/dev/null) || { printf 'unknown\n'; return 0; }
  fi
  merv_identity_positive_uint "$_mps_pid" || { printf 'unknown\n'; return 0; }
  merv_identity_positive_uint "$_mps_expected" || { printf 'unknown\n'; return 0; }
  [ -d "$_mps_root" ] && [ -r "$_mps_root" ] || { printf 'unknown\n'; return 0; }
  _mps_line=$(cat "$_mps_root/$_mps_pid/stat" 2>/dev/null)
  if [ -n "$_mps_line" ]; then
    case "$_mps_line" in
      *") "*) _mps_tail=${_mps_line##*) } ;;
      *) printf 'unknown\n'; return 0 ;;
    esac
    _mps_pstate=$(printf '%s\n' "$_mps_tail" | awk '{print $1}')
    _mps_actual=$(printf '%s\n' "$_mps_tail" | awk '{print $20}')
    merv_identity_positive_uint "$_mps_actual" || { printf 'unknown\n'; return 0; }
    if [ "$_mps_actual" != "$_mps_expected" ]; then
      printf 'reused\n'
      return 0
    fi
    case "$_mps_pstate" in
      Z|X|x) printf 'dead\n'; return 0 ;;
    esac
    if [ "$_mps_root" != "/proc" ] || kill -0 "$_mps_pid" 2>/dev/null; then
      printf 'live\n'
    else
      printf 'unknown\n'
    fi
    return 0
  fi
  if [ -e "$_mps_root/$_mps_pid/stat" ] || [ -d "$_mps_root/$_mps_pid" ]; then
    printf 'unknown\n'
    return 0
  fi
  if [ "$_mps_root" = "/proc" ] && kill -0 "$_mps_pid" 2>/dev/null; then
    printf 'unknown\n'
    return 0
  fi
  printf 'dead\n'
  return 0
}

mnr_now() {
  _mnr_now=$(date +%s 2>/dev/null || printf '')
  case "$_mnr_now" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$_mnr_now"
}

# mnr_status_validate_file <file> <run-id> <node-id>
mnr_status_validate_file() {
  _mnr_file="$1"
  _mnr_expected_run="$2"
  _mnr_expected_node="$3"
  [ -f "$_mnr_file" ] || return 1
  MNR_STATUS_FORMAT=""; MNR_STATUS_RUN=""; MNR_STATUS_NODE=""
  MNR_STATUS_STATE=""; MNR_STATUS_PID=""; MNR_STATUS_START=""
  MNR_STATUS_STARTED=""; MNR_STATUS_COMPLETED=""; MNR_STATUS_EXIT=""
  MNR_STATUS_REASON=""
  _mnr_seen_format=0; _mnr_seen_run=0; _mnr_seen_node=0; _mnr_seen_state=0
  _mnr_seen_pid=0; _mnr_seen_start=0; _mnr_seen_started=0; _mnr_seen_completed=0
  _mnr_seen_exit=0; _mnr_seen_reason=0
  while IFS= read -r _mnr_line || [ -n "$_mnr_line" ]; do
    case "$_mnr_line" in *=*) _mnr_key=${_mnr_line%%=*}; _mnr_value=${_mnr_line#*=} ;; *) return 1 ;; esac
    case "$_mnr_key" in
      format_version) [ "$_mnr_seen_format" -eq 0 ] || return 1; _mnr_seen_format=1; MNR_STATUS_FORMAT=$_mnr_value ;;
      run_id) [ "$_mnr_seen_run" -eq 0 ] || return 1; _mnr_seen_run=1; MNR_STATUS_RUN=$_mnr_value ;;
      node_id) [ "$_mnr_seen_node" -eq 0 ] || return 1; _mnr_seen_node=1; MNR_STATUS_NODE=$_mnr_value ;;
      state) [ "$_mnr_seen_state" -eq 0 ] || return 1; _mnr_seen_state=1; MNR_STATUS_STATE=$_mnr_value ;;
      pid) [ "$_mnr_seen_pid" -eq 0 ] || return 1; _mnr_seen_pid=1; MNR_STATUS_PID=$_mnr_value ;;
      proc_start_time) [ "$_mnr_seen_start" -eq 0 ] || return 1; _mnr_seen_start=1; MNR_STATUS_START=$_mnr_value ;;
      started_epoch) [ "$_mnr_seen_started" -eq 0 ] || return 1; _mnr_seen_started=1; MNR_STATUS_STARTED=$_mnr_value ;;
      completed_epoch) [ "$_mnr_seen_completed" -eq 0 ] || return 1; _mnr_seen_completed=1; MNR_STATUS_COMPLETED=$_mnr_value ;;
      exit_code) [ "$_mnr_seen_exit" -eq 0 ] || return 1; _mnr_seen_exit=1; MNR_STATUS_EXIT=$_mnr_value ;;
      reason) [ "$_mnr_seen_reason" -eq 0 ] || return 1; _mnr_seen_reason=1; MNR_STATUS_REASON=$_mnr_value ;;
      *) return 1 ;;
    esac
  done < "$_mnr_file"
  [ "$_mnr_seen_format$_mnr_seen_run$_mnr_seen_node$_mnr_seen_state$_mnr_seen_pid$_mnr_seen_start$_mnr_seen_started$_mnr_seen_completed$_mnr_seen_exit$_mnr_seen_reason" = 1111111111 ] || return 1
  [ "$MNR_STATUS_FORMAT" = 1 ] && mnr_valid_run_id "$MNR_STATUS_RUN" &&
    [ "$MNR_STATUS_RUN" = "$_mnr_expected_run" ] && merv_is_valid_node_id "$MNR_STATUS_NODE" &&
    [ "$MNR_STATUS_NODE" = "$_mnr_expected_node" ] || return 1
  case "$MNR_STATUS_PID:$MNR_STATUS_START:$MNR_STATUS_STARTED:$MNR_STATUS_COMPLETED" in
    *[!0-9:]*|:*|*::*) return 1 ;;
  esac
  mnr_valid_reason "$MNR_STATUS_REASON" || return 1
  case "$MNR_STATUS_STATE" in
    started) [ "$MNR_STATUS_COMPLETED" = 0 ] && [ -z "$MNR_STATUS_EXIT" ] ;;
    complete) [ "$MNR_STATUS_COMPLETED" -ge "$MNR_STATUS_STARTED" ] 2>/dev/null && [ "$MNR_STATUS_EXIT" = 0 ] ;;
    failed) case "$MNR_STATUS_EXIT" in ''|*[!0-9]*) false ;; *) [ "$MNR_STATUS_EXIT" -ne 0 ] 2>/dev/null && [ "$MNR_STATUS_COMPLETED" -ge "$MNR_STATUS_STARTED" ] 2>/dev/null ;; esac ;;
    *) false ;;
  esac
}

# Remove only complete, validated, old run directories.  BusyBox find differs
# across firmware builds, so enumerate direct children and validate every path
# before removing exact known runner artifacts.  Unknown files make rmdir fail
# and preserve the directory for inspection.
mnr_prune_old_runs() {
  mnr_valid_status_root || return 1
  case "${MERV_NODE_STATUS_RETENTION_SEC:-}" in ''|*[!0-9]*) return 0 ;; esac
  [ "$MERV_NODE_STATUS_RETENTION_SEC" -gt 0 ] 2>/dev/null || return 0
  _mnr_prune_now=$(mnr_now) || return 1
  _mnr_prune_cutoff=$((_mnr_prune_now - MERV_NODE_STATUS_RETENTION_SEC))
  for _mnr_prune_dir in "$MERV_NODE_STATUS_ROOT"/*; do
    [ -d "$_mnr_prune_dir" ] || continue
    _mnr_prune_run=${_mnr_prune_dir##*/}
    mnr_valid_run_id "$_mnr_prune_run" || continue
    [ "$_mnr_prune_dir" = "$MERV_NODE_STATUS_ROOT/$_mnr_prune_run" ] || continue
    [ "$_mnr_prune_dir" = "$MNR_RUN_DIR" ] && continue
    _mnr_prune_status="$_mnr_prune_dir/node_$MNR_NODE_ID.status"
    mnr_status_validate_file "$_mnr_prune_status" "$_mnr_prune_run" "$MNR_NODE_ID" || continue
    case "$MNR_STATUS_STATE" in complete|failed) ;; *) continue ;; esac
    [ "$MNR_STATUS_COMPLETED" -le "$_mnr_prune_cutoff" ] 2>/dev/null || continue
    rm -f "$_mnr_prune_status" "$_mnr_prune_dir/cli.log" \
      "$_mnr_prune_dir/vlan.log" "$_mnr_prune_dir/stdout.log" \
      "$_mnr_prune_dir/runner.log" 2>/dev/null || continue
    rmdir "$_mnr_prune_dir/ssh" 2>/dev/null || :
    rmdir "$_mnr_prune_dir" 2>/dev/null || :
  done
  return 0
}

mnr_lock_acquire() {
  MNR_LOCK_NONCE=""
  merv_owner_lock_acquire "$MNR_STATUS_LOCK" 0 "${MERV_NODE_RUNNER_LOCK_RETRIES:-15}" "node_runner_${MNR_NODE_ID}" >/dev/null 2>&1 || return 1
  MNR_LOCK_NONCE="$MERV_LOCK_NONCE"
  [ -n "$MNR_LOCK_NONCE" ] || return 1
  return 0
}

mnr_lock_release() {
  [ -n "${MNR_LOCK_NONCE:-}" ] || return 0
  _mnr_rel_nonce="$MNR_LOCK_NONCE"
  MNR_LOCK_NONCE=""
  merv_owner_lock_release "$MNR_STATUS_LOCK" "$_mnr_rel_nonce" >/dev/null 2>&1
}

mnr_publish_locked() {
  _mnr_state="$1"
  _mnr_exit="$2"
  _mnr_reason="$3"
  mnr_valid_reason "$_mnr_reason" || return 1
  [ -n "$MNR_CHILD_PID" ] && [ -n "$MNR_CHILD_START" ] && [ -n "$MNR_STARTED_EPOCH" ] || return 1
  mkdir -p "$MNR_RUN_DIR" 2>/dev/null || return 1
  MNR_PUBLISH_SEQ=$((MNR_PUBLISH_SEQ + 1))
  _mnr_tmp="$MNR_RUN_DIR/.node_$MNR_NODE_ID.status.$$.${MNR_PUBLISH_SEQ}"
  umask 077
  {
    printf 'format_version=1\nrun_id=%s\nnode_id=%s\nstate=%s\npid=%s\nproc_start_time=%s\nstarted_epoch=%s\n' \
      "$MNR_RUN_ID" "$MNR_NODE_ID" "$_mnr_state" "$MNR_CHILD_PID" "$MNR_CHILD_START" "$MNR_STARTED_EPOCH"
    case "$_mnr_state" in
      started) printf 'completed_epoch=0\nexit_code=\nreason=%s\n' "$_mnr_reason" ;;
      complete|failed) _mnr_done=$(mnr_now) || exit 1; printf 'completed_epoch=%s\nexit_code=%s\nreason=%s\n' "$_mnr_done" "$_mnr_exit" "$_mnr_reason" ;;
      *) exit 1 ;;
    esac
  } > "$_mnr_tmp" 2>/dev/null || { rm -f "$_mnr_tmp" 2>/dev/null || :; return 1; }
  mnr_status_validate_file "$_mnr_tmp" "$MNR_RUN_ID" "$MNR_NODE_ID" || { rm -f "$_mnr_tmp" 2>/dev/null || :; return 1; }
  mv "$_mnr_tmp" "$MNR_STATUS_FILE" 2>/dev/null || { rm -f "$_mnr_tmp" 2>/dev/null || :; return 1; }
  case "$_mnr_state" in complete|failed) MNR_FINAL=1 ;; esac
  return 0
}

mnr_publish_started() {
  mnr_lock_acquire || return 1
  _mnr_ps_rc=1
  if [ ! -e "$MNR_STATUS_FILE" ] && ! mnr_test_fault publish-started; then
    if mnr_publish_locked started '' started; then
      MNR_STARTED_PUBLISHED=1
      _mnr_ps_rc=0
    fi
  fi
  mnr_lock_release || return 1
  return "$_mnr_ps_rc"
}

# mnr_publish_terminal <state> <exit> <reason> [require_dead]
mnr_publish_terminal() {
  _mnr_pt_state="$1"
  _mnr_pt_exit="$2"
  _mnr_pt_reason="$3"
  _mnr_pt_req_dead="${4:-0}"
  mnr_lock_acquire || return 2
  _mnr_pt_rc=2
  if mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
    case "$MNR_STATUS_STATE" in
      complete|failed)
        MNR_FINAL=1
        _mnr_pt_rc=0
        ;;
      started)
        if [ "$MNR_STATUS_PID" = "$MNR_CHILD_PID" ] && [ "$MNR_STATUS_START" = "$MNR_CHILD_START" ]; then
          MNR_STARTED_EPOCH="$MNR_STATUS_STARTED"
          _mnr_pt_allow=1
          if [ "$_mnr_pt_req_dead" -eq 1 ]; then
            _mnr_pt_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
            case "$_mnr_pt_pstate" in
              dead|reused) ;;
              *) _mnr_pt_allow=0 ;;
            esac
          fi
          if [ "$_mnr_pt_allow" -eq 1 ] && mnr_publish_locked "$_mnr_pt_state" "$_mnr_pt_exit" "$_mnr_pt_reason"; then
            _mnr_pt_rc=0
          fi
        fi
        ;;
    esac
  fi
  mnr_lock_release || return 2
  return "$_mnr_pt_rc"
}

mnr_gate_cleanup() {
  [ -n "${MNR_GATE_DIR:-}" ] || return 0
  case "$MNR_GATE_DIR" in
    "$MNR_RUN_DIR"/.gate_*)
      rm -rf "$MNR_GATE_DIR" 2>/dev/null || :
      ;;
  esac
  MNR_GATE_DIR=""
  return 0
}

mnr_abort_own_child() {
  if [ -n "${MNR_GATE_DIR:-}" ] && [ -d "$MNR_GATE_DIR" ]; then
    : > "$MNR_GATE_DIR/abort" 2>/dev/null || :
  fi
  [ -n "${MNR_CHILD_PID:-}" ] && [ "${MNR_CHILD_REAPED:-0}" -eq 0 ] || return 0
  if [ -n "${MNR_CHILD_START:-}" ]; then
    _mnr_ac_state=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
    if [ "$_mnr_ac_state" = "live" ]; then
      kill -TERM "$MNR_CHILD_PID" 2>/dev/null || :
      sleep 1
      _mnr_ac_state=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
      [ "$_mnr_ac_state" = "live" ] && kill -KILL "$MNR_CHILD_PID" 2>/dev/null || :
    fi
  fi
  # With no verified start time, leave the bounded gate closed and wait.
  # The shell can reap an async child before wait, freeing its PID.
  wait "$MNR_CHILD_PID" 2>/dev/null || :
  MNR_CHILD_REAPED=1
}

mnr_run_exit() {
  _mnr_rc=$?
  if [ "$MNR_STARTED_PUBLISHED" -eq 1 ] && [ "$MNR_FINAL" -eq 0 ]; then
    mnr_publish_terminal failed "${_mnr_rc:-1}" runner-exit || :
  elif [ "$MNR_STARTED_PUBLISHED" -eq 0 ] && [ -n "${MNR_CHILD_PID:-}" ]; then
    mnr_abort_own_child
  fi
  mnr_gate_cleanup
}

mnr_run_term() {
  mnr_abort_own_child
  if [ "$MNR_STARTED_PUBLISHED" -eq 1 ] && [ "$MNR_FINAL" -eq 0 ]; then
    mnr_publish_terminal failed 143 runner-terminated || :
  fi
  mnr_gate_cleanup
  MNR_FINAL=1
  trap - EXIT INT TERM
  exit 143
}

mnr_run() {
  mnr_init_paths || return 2
  [ ! -e "$MNR_STATUS_FILE" ] || return 2
  [ -f "$MNR_MANAGER" ] || return 2
  mkdir -p "$MNR_RUN_DIR" 2>/dev/null || return 2
  _mnr_self_pid="$$"
  _mnr_self_start=$(merv_proc_start_time "$_mnr_self_pid" 2>/dev/null) || {
    printf 'mervlan_node_runner: failed to read runner identity\n' >&2
    return 2
  }
  merv_identity_nonce_next || return 2
  _mnr_gate_tok="$MERV_IDENTITY_NONCE"
  MNR_PUBLISH_SEQ=$((MNR_PUBLISH_SEQ + 1))
  umask 077
  MNR_GATE_DIR="$MNR_RUN_DIR/.gate_${MNR_NODE_ID}.${_mnr_self_pid}.${MNR_PUBLISH_SEQ}"
  mkdir "$MNR_GATE_DIR" 2>/dev/null || { MNR_GATE_DIR=""; return 2; }
  trap - EXIT INT TERM
  trap mnr_run_exit EXIT
  trap mnr_run_term INT TERM
  LOG_chan_cli="$MNR_RUN_DIR/cli.log"
  LOG_chan_vlan="$MNR_RUN_DIR/vlan.log"
  export LOG_chan_cli LOG_chan_vlan
  : > "$LOG_chan_cli" 2>/dev/null || return 2
  : > "$LOG_chan_vlan" 2>/dev/null || return 2
  : > "$MNR_RUN_DIR/stdout.log" 2>/dev/null || return 2
  MNR_STARTED_EPOCH=$(mnr_now) || return 2
  _mnr_gate_timeout="${MERV_NODE_RUNNER_GATE_TIMEOUT_SEC:-15}"
  case "$_mnr_gate_timeout" in ''|*[!0-9]*|0) _mnr_gate_timeout=15 ;; esac
  sh -c '
    _g_dir="$1"; _g_tok="$2"; _g_ppid="$3"; _g_pstart="$4"; _g_mgr="$5"; _g_timeout="$6"
    _g_i=0
    while [ "$_g_i" -lt "$_g_timeout" ]; do
      [ ! -f "$_g_dir/abort" ] || exit 125
      if [ -f "$_g_dir/go" ]; then
        _g_val=$(cat "$_g_dir/go" 2>/dev/null || printf "")
        [ "$_g_val" = "$_g_tok" ] || exit 125
        exec sh "$_g_mgr"
      fi
      _g_line=$(cat "/proc/$_g_ppid/stat" 2>/dev/null || printf "")
      case "$_g_line" in
        *") "*)
          _g_tail=${_g_line##*) }
          _g_cur=$(printf "%s\n" "$_g_tail" | awk "{print \$20}")
          [ "$_g_cur" = "$_g_pstart" ] || exit 125
          ;;
        *) exit 125 ;;
      esac
      sleep 1
      _g_i=$((_g_i + 1))
    done
    exit 124
  ' _ "$MNR_GATE_DIR" "$_mnr_gate_tok" "$_mnr_self_pid" "$_mnr_self_start" "$MNR_MANAGER" "$_mnr_gate_timeout" > "$MNR_RUN_DIR/stdout.log" 2>&1 &
  MNR_CHILD_PID=$!
  _mnr_pr=$(mnr_proc_root 2>/dev/null) || {
    printf 'mervlan_node_runner: invalid proc root\n' >&2
    mnr_abort_own_child
    mnr_gate_cleanup
    return 2
  }
  if mnr_test_fault identity; then
    MNR_CHILD_START=""
  else
    MNR_CHILD_START=$(merv_identity_proc_start "$MNR_CHILD_PID" "$_mnr_pr" 2>/dev/null || printf '')
  fi
  if [ -z "$MNR_CHILD_START" ]; then
    printf 'mervlan_node_runner: failed to authenticate child identity (pid=%s)\n' "$MNR_CHILD_PID" >&2
    mnr_abort_own_child
    mnr_gate_cleanup
    return 2
  fi
  _mnr_cstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START" "$_mnr_pr")
  if [ "$_mnr_cstate" != "live" ]; then
    printf 'mervlan_node_runner: child exited before startup gate opened (pid=%s state=%s)\n' "$MNR_CHILD_PID" "$_mnr_cstate" >&2
    mnr_abort_own_child
    mnr_gate_cleanup
    return 2
  fi
  if ! mnr_publish_started; then
    printf 'mervlan_node_runner: failed to publish started status\n' >&2
    mnr_abort_own_child
    mnr_gate_cleanup
    return 2
  fi
  _mnr_go_tmp="$MNR_GATE_DIR/.go.tmp.$$"
  if mnr_test_fault gate-open || ! printf '%s\n' "$_mnr_gate_tok" > "$_mnr_go_tmp" 2>/dev/null || ! mv "$_mnr_go_tmp" "$MNR_GATE_DIR/go" 2>/dev/null; then
    rm -f "$_mnr_go_tmp" 2>/dev/null || :
    printf 'mervlan_node_runner: failed to open startup gate\n' >&2
    mnr_abort_own_child
    mnr_gate_cleanup
    mnr_publish_terminal failed 2 runner-gate-failed || :
    MNR_FINAL=1
    return 2
  fi
  wait "$MNR_CHILD_PID"
  _mnr_rc=$?
  MNR_CHILD_REAPED=1
  mnr_gate_cleanup
  if [ "$_mnr_rc" -eq 0 ]; then
    mnr_publish_terminal complete 0 manager-complete || return 2
    return 0
  fi
  mnr_publish_terminal failed "$_mnr_rc" manager-failed || return 2
  return "$_mnr_rc"
}

# Reconcile one detached manager by the authenticated PID/start identity in
# its canonical status record.  This command is intentionally narrow: it does
# not kill a process by PID alone and it never touches another run's marker.
mnr_cancel() {
  mnr_init_paths || return 2
  mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID" || return 2
  case "$MNR_STATUS_STATE" in
    complete|failed) return 0 ;;
    started) ;;
    *) return 2 ;;
  esac
  MNR_CHILD_PID="$MNR_STATUS_PID"
  MNR_CHILD_START="$MNR_STATUS_START"
  MNR_STARTED_EPOCH="$MNR_STATUS_STARTED"
  _mnr_c_term_wait="${MERV_NODE_RUNNER_TERM_WAIT_SEC:-2}"
  case "$_mnr_c_term_wait" in ''|*[!0-9]*) _mnr_c_term_wait=2 ;; esac
  _mnr_c_kill_wait="${MERV_NODE_RUNNER_KILL_WAIT_SEC:-3}"
  case "$_mnr_c_kill_wait" in ''|*[!0-9]*) _mnr_c_kill_wait=3 ;; esac
  _mnr_c_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
  case "$_mnr_c_pstate" in
    unknown) return 2 ;;
    dead|reused) ;;
    live)
      if ! mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
        return 2
      fi
      case "$MNR_STATUS_STATE" in
        complete|failed) return 0 ;;
        started) [ "$MNR_STATUS_PID" = "$MNR_CHILD_PID" ] && [ "$MNR_STATUS_START" = "$MNR_CHILD_START" ] || return 2 ;;
        *) return 2 ;;
      esac
      kill -TERM "$MNR_CHILD_PID" 2>/dev/null || :
      _mnr_c_i=0
      while [ "$_mnr_c_i" -lt "$_mnr_c_term_wait" ]; do
        _mnr_c_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
        case "$_mnr_c_pstate" in
          dead|reused) break ;;
          unknown) return 2 ;;
        esac
        if mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
          case "$MNR_STATUS_STATE" in complete|failed) return 0 ;; esac
        fi
        sleep 1
        _mnr_c_i=$((_mnr_c_i + 1))
      done
      _mnr_c_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
      if [ "$_mnr_c_pstate" = "live" ]; then
        if ! mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
          return 2
        fi
        case "$MNR_STATUS_STATE" in
          complete|failed) return 0 ;;
          started) [ "$MNR_STATUS_PID" = "$MNR_CHILD_PID" ] && [ "$MNR_STATUS_START" = "$MNR_CHILD_START" ] || return 2 ;;
          *) return 2 ;;
        esac
        kill -KILL "$MNR_CHILD_PID" 2>/dev/null || :
        _mnr_c_i=0
        while [ "$_mnr_c_i" -lt "$_mnr_c_kill_wait" ]; do
          _mnr_c_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
          case "$_mnr_c_pstate" in
            dead|reused) break ;;
            unknown) return 2 ;;
          esac
          sleep 1
          _mnr_c_i=$((_mnr_c_i + 1))
        done
      fi
      _mnr_c_pstate=$(mnr_proc_state "$MNR_CHILD_PID" "$MNR_CHILD_START")
      case "$_mnr_c_pstate" in
        dead|reused) ;;
        *) return 2 ;;
      esac
      ;;
    *) return 2 ;;
  esac
  mnr_publish_terminal failed 143 runner-cancelled 1
}

mnr_start() {
  mnr_init_paths || return 2
  mnr_prune_old_runs || return 2
  [ ! -e "$MNR_STATUS_FILE" ] || return 2
  mkdir -p "$MNR_RUN_DIR" 2>/dev/null || return 2
  nohup sh "$0" run "$MNR_RUN_ID" "$MNR_NODE_ID" </dev/null >> "$MNR_RUN_DIR/runner.log" 2>&1 &
  _mnr_runner_pid=$!
  _mnr_runner_start=$(merv_proc_start_time "$_mnr_runner_pid" 2>/dev/null || printf '')
  _mnr_start_wait="${MERV_NODE_RUNNER_START_WAIT_SEC:-10}"
  case "$_mnr_start_wait" in ''|*[!0-9]*|0) _mnr_start_wait=10 ;; esac
  _mnr_wait=0
  while [ "$_mnr_wait" -lt "$_mnr_start_wait" ]; do
    if mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
      printf '%s\n' "$MNR_STATUS_STATE"
      return 0
    fi
    if [ -n "$_mnr_runner_start" ]; then
      _mnr_rstate=$(mnr_proc_state "$_mnr_runner_pid" "$_mnr_runner_start" "/proc")
      case "$_mnr_rstate" in
        dead|reused)
          if mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
            printf '%s\n' "$MNR_STATUS_STATE"
            return 0
          fi
          return 1
          ;;
      esac
    fi
    sleep 1
    _mnr_wait=$((_mnr_wait + 1))
  done
  if mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID"; then
    printf '%s\n' "$MNR_STATUS_STATE"
    return 0
  fi
  return 1
}

case "$MNR_ACTION" in
  start) mnr_start ;;
  status) mnr_init_paths && mnr_status_validate_file "$MNR_STATUS_FILE" "$MNR_RUN_ID" "$MNR_NODE_ID" && cat "$MNR_STATUS_FILE" ;;
  run) mnr_run ;;
  cancel) mnr_cancel ;;
  *) exit 2 ;;
esac

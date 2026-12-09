#!/bin/sh
# R3-M3b-P1 isolated host profiling benchmark for MerVLAN worker-pool polling.
# Profiles unmodified settings/lib_node_jobs.sh in a private temporary workspace
# with deterministic synthetic worker handlers and realistic progress-hook models.
# Separates minimally instrumented timing runs from detailed timeline/strace runs.
# No production files are modified and no router/SSH contact is made.
#
# Usage:
#   sh dev-tools/experiments/rc3-m3b-pool-polling-benchmark.sh [options]
#     --shell sh|busybox       Shell interpreter for pool execution (default: sh)
#     --reps N                 Repetitions for short/med timed cases (default: 5)
#     --long-reps N            Repetitions for long timed cases (default: 3)
#     --mode all|micro|timing|trace|candidates  Section selector (default: all)
#     --variant NAME           Candidate variant for timing/trace:
#                                baseline | fixed250 | adaptive_raw | adaptive_throttled | adaptive_full

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd) || exit 1
SHELL_MODE="sh"
REPS=5
LONG_REPS=3
RUN_MODE="all"
VARIANT="baseline"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --shell) SHELL_MODE="${2:-sh}"; shift 2 ;;
    --reps) REPS="${2:-5}"; shift 2 ;;
    --long-reps) LONG_REPS="${2:-3}"; shift 2 ;;
    --mode) RUN_MODE="${2:-all}"; shift 2 ;;
    --variant) VARIANT="${2:-baseline}"; shift 2 ;;
    *) printf 'Unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done

REAL_SH=$(command -v sh)
REAL_BB=$(command -v busybox 2>/dev/null || printf '')
REAL_PY=$(command -v python3 2>/dev/null || printf '')
REAL_STRACE=$(command -v strace 2>/dev/null || printf '')

[ -n "$REAL_PY" ] || { printf 'ERROR: python3 required for host profiling metrics\n' >&2; exit 1; }
[ -n "$REAL_BB" ] || { printf 'ERROR: busybox required for deterministic usleep handler and ash checks\n' >&2; exit 1; }

if [ "$SHELL_MODE" = "busybox" ]; then
  RUN_SHELL_BIN="$REAL_BB"
  RUN_SHELL_ARG="sh"
else
  RUN_SHELL_BIN="$REAL_SH"
  RUN_SHELL_ARG=""
fi

WORK="/tmp/mervlan_tmp/selftest.m3b-pool-bench.$$"
umask 077
mkdir -p "$WORK" || exit 1
trap 'rm -rf "$WORK"' 0 1 2 3 15

# Helper: run a shell script file using selected interpreter
run_in_shell() {
  if [ -n "$RUN_SHELL_ARG" ]; then
    "$RUN_SHELL_BIN" "$RUN_SHELL_ARG" "$@"
  else
    "$RUN_SHELL_BIN" "$@"
  fi
}

# Build a clean isolated addon directory with unmodified lib_node_jobs.sh + lib_identity.sh
setup_isolated_base() {
  _sib_dir="$1"
  _sib_variant="${2:-baseline}"
  rm -rf "$_sib_dir"
  mkdir -p "$_sib_dir/addon/settings" "$_sib_dir/tmp/node_jobs" "$_sib_dir/tmp/logs/node_workers" "$_sib_dir/tmp/progress" || exit 1

  cp "$REPO/settings/lib_identity.sh" "$_sib_dir/addon/settings/lib_identity.sh" || exit 1
  cp "$REPO/settings/lib_node_jobs.sh" "$_sib_dir/addon/settings/lib_node_jobs.sh" || exit 1

  cat > "$_sib_dir/addon/settings/var_settings.sh" <<EOF
VAR_SETTINGS_LOADED=1
TMPDIR="$_sib_dir/tmp"
LOGDIR="$_sib_dir/tmp/logs"
LOCKDIR="$_sib_dir/tmp/locks"
SETTINGS_FILE="$_sib_dir/settings.json"
MERV_MAX_NODES=10
export TMPDIR LOGDIR LOCKDIR SETTINGS_FILE MERV_MAX_NODES
if ! type merv_has >/dev/null 2>&1; then
  merv_has() { type "\$1" >/dev/null 2>&1; }
  merv_cmd() {
    _merv_c="\$1"
    case "\$_merv_c" in */*) [ -x "\$_merv_c" ] && { printf '%s\n' "\$_merv_c"; return 0; } ;; esac
    _merv_oldIFS="\$IFS"; IFS=:
    for _merv_d in \$PATH; do
      [ -z "\$_merv_d" ] && _merv_d="."
      [ -x "\$_merv_d/\$_merv_c" ] && { IFS="\$_merv_oldIFS"; printf '%s\n' "\$_merv_d/\$_merv_c"; return 0; }
    done
    IFS="\$_merv_oldIFS"
    return 1
  }
fi
EOF

  cat > "$_sib_dir/addon/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_is_valid_node_id() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  [ "$1" -ge 1 ] 2>/dev/null && [ "$1" -le 10 ] 2>/dev/null
}
merv_proc_start_time() { merv_identity_proc_start "$1" "${2:-/proc}"; }
merv_process_identity_matches() { merv_identity_matches "$1" "$2" "${3:-/proc}"; }
EOF

  # Provide a synthetic usleep wrapper in $_sib_dir/bin ONLY when testing candidate
  # variants under Dash (which has no usleep on Ubuntu PATH, while XT8 BusyBox 1.25.1
  # provides compiled usleep). Unmodified baseline never calls usleep.
  mkdir -p "$_sib_dir/bin"
  cat > "$_sib_dir/bin/usleep" <<EOF
#!/bin/sh
exec '$REAL_BB' usleep "\$@"
EOF
  chmod 700 "$_sib_dir/bin/usleep"

  if [ "$_sib_variant" != "baseline" ]; then
    apply_candidate_variant "$_sib_dir/addon/settings/lib_node_jobs.sh" "$_sib_variant"
  fi
}

# Apply experimental candidate patches ONLY to private temporary copies in $WORK
apply_candidate_variant() {
  _acv_file="$1"
  _acv_var="$2"
  "$REAL_PY" - "$_acv_file" "$_acv_var" <<'PY'
import sys

path, var = sys.argv[1], sys.argv[2]
src = open(path, 'r').read()

if var == 'fixed250':
    # Fixed 250ms usleep (with sleep 1 fallback), unchanged progress & poll_slot
    helper = '''
mnj_pool_sleep_step() {
  if [ -n "${_mnj_usleep:-}" ] && "$_mnj_usleep" "$1" 2>/dev/null; then
    return 0
  fi
  _mnj_usleep=""
  sleep 1
}
'''
    src = src.replace('mnj_pool_run() {', helper + '\nmnj_pool_run() {', 1)
    src = src.replace(
        'MNJ_POOL_ACTIVE=1',
        'MNJ_POOL_ACTIVE=1\n  _mnj_usleep=""\n  type merv_cmd >/dev/null 2>&1 && _mnj_usleep=$(merv_cmd usleep 2>/dev/null || printf "")\n  [ -n "$_mnj_usleep" ] || ! type usleep >/dev/null 2>&1 || _mnj_usleep="usleep"',
        1
    )
    src = src.replace('      sleep 1\n    done', '      mnj_pool_sleep_step 250000\n    done', 1)
    src = src.replace(
        '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && sleep 1',
        '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && mnj_pool_sleep_step 250000',
        1
    )

elif var in ('adaptive_raw', 'adaptive_throttled', 'adaptive_full'):
    # Bounded adaptive polling: 100ms (x4) -> 250ms (x4) -> 500ms (x4) -> 1000ms steady-state
    # Resets to fast cadence on any slot completion or new launch.
    # adaptive_throttled: also throttles mnj_pool_progress to >=1s or slot state change + final,
    #   and shares a single `date +%s` per mnj_pool_poll_all pass.
    # adaptive_full: same as adaptive_throttled + checks /proc/uptime for monotonic progress throttle
    #   and caches /proc/uptime (or shares single date +%s) + skips redundant poll/progress when launching into empty slots.
    throttle_progress = var in ('adaptive_throttled', 'adaptive_full')
    full_opt = (var == 'adaptive_full')

    # Replace mnj_poll_slot + mnj_pool_poll_all
    old_poll = '''mnj_poll_slot() {
  _mnj_slot="$1"; mnj_slot_get "$_mnj_slot"; [ -n "$MNJ_GP" ] || return 0
  if mnj_result_validate "$MNJ_GD/result" "$MNJ_GN" "$MNJ_POOL_PHASE"; then
    mnj_child_identity_live "$MNJ_GD" && return 0
    wait "$MNJ_GP" 2>/dev/null || :
    mnj_slot_set "$_mnj_slot" '' '' '' '' ''
    return 0
  fi
  _mnj_now=$(date +%s 2>/dev/null || printf 0)
  if ! merv_process_identity_matches "$MNJ_GP" "$MNJ_GS"; then
    mnj_reconcile_slot "$_mnj_slot" failed missing-result || return 1
  elif [ "$_mnj_now" -ge "$MNJ_GL" ] 2>/dev/null; then
    mnj_reconcile_slot "$_mnj_slot" timeout parent-deadline || return 1
  fi
  return 0
}

mnj_pool_poll_all() {
  mnj_poll_slot 1 || return 1
  mnj_poll_slot 2 || return 1
  mnj_poll_slot 3 || return 1
  mnj_poll_slot 4 || return 1
  mnj_poll_slot 5 || return 1
  return 0
}'''
    assert old_poll in src, "old_poll block not found"

    if throttle_progress:
        new_poll = '''mnj_poll_slot() {
  _mnj_slot="$1"; mnj_slot_get "$_mnj_slot"; [ -n "$MNJ_GP" ] || return 0
  if mnj_result_validate "$MNJ_GD/result" "$MNJ_GN" "$MNJ_POOL_PHASE"; then
    mnj_child_identity_live "$MNJ_GD" && return 0
    wait "$MNJ_GP" 2>/dev/null || :
    mnj_slot_set "$_mnj_slot" '' '' '' '' ''
    MNJ_POLL_CHANGED=1
    return 0
  fi
  if [ -n "${_mnj_poll_now:-}" ]; then
    _mnj_now="$_mnj_poll_now"
  else
    _mnj_now=$(date +%s 2>/dev/null || printf 0)
  fi
  if ! merv_process_identity_matches "$MNJ_GP" "$MNJ_GS"; then
    mnj_reconcile_slot "$_mnj_slot" failed missing-result || return 1
    MNJ_POLL_CHANGED=1
  elif [ "$_mnj_now" -ge "$MNJ_GL" ] 2>/dev/null; then
    mnj_reconcile_slot "$_mnj_slot" timeout parent-deadline || return 1
    MNJ_POLL_CHANGED=1
  fi
  return 0
}

mnj_pool_poll_all() {
  MNJ_POLL_CHANGED=0
  _mnj_poll_now=""
  if [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; then
    _mnj_poll_now=$(date +%s 2>/dev/null || printf 0)
  fi
  mnj_poll_slot 1 || { _mnj_poll_now=""; return 1; }
  mnj_poll_slot 2 || { _mnj_poll_now=""; return 1; }
  mnj_poll_slot 3 || { _mnj_poll_now=""; return 1; }
  mnj_poll_slot 4 || { _mnj_poll_now=""; return 1; }
  mnj_poll_slot 5 || { _mnj_poll_now=""; return 1; }
  _mnj_poll_now=""
  return 0
}'''
    else:
        new_poll = '''mnj_poll_slot() {
  _mnj_slot="$1"; mnj_slot_get "$_mnj_slot"; [ -n "$MNJ_GP" ] || return 0
  if mnj_result_validate "$MNJ_GD/result" "$MNJ_GN" "$MNJ_POOL_PHASE"; then
    mnj_child_identity_live "$MNJ_GD" && return 0
    wait "$MNJ_GP" 2>/dev/null || :
    mnj_slot_set "$_mnj_slot" '' '' '' '' ''
    MNJ_POLL_CHANGED=1
    return 0
  fi
  _mnj_now=$(date +%s 2>/dev/null || printf 0)
  if ! merv_process_identity_matches "$MNJ_GP" "$MNJ_GS"; then
    mnj_reconcile_slot "$_mnj_slot" failed missing-result || return 1
    MNJ_POLL_CHANGED=1
  elif [ "$_mnj_now" -ge "$MNJ_GL" ] 2>/dev/null; then
    mnj_reconcile_slot "$_mnj_slot" timeout parent-deadline || return 1
    MNJ_POLL_CHANGED=1
  fi
  return 0
}

mnj_pool_poll_all() {
  MNJ_POLL_CHANGED=0
  mnj_poll_slot 1 || return 1
  mnj_poll_slot 2 || return 1
  mnj_poll_slot 3 || return 1
  mnj_poll_slot 4 || return 1
  mnj_poll_slot 5 || return 1
  return 0
}'''
    src = src.replace(old_poll, new_poll, 1)

    if full_opt:
        # Adaptive poll helper with sub-second fast start (100ms x4 -> 200ms x4 -> 500ms x4 -> 1000ms)
        # Progress runs on first call, on any slot change, or once >= 1000ms elapsed since last progress.
        # Identity check: fast-path `kill -0` on sub-second polls, full /proc identity verification every >=1000ms
        # OR whenever `kill -0` fails OR whenever result appears. Wait: keep full merv_process_identity_matches
        # on EVERY pass in adaptive_throttled, and test identity-interval gating separately ONLY in adaptive_full
        # so we can measure its exact delta!
        old_id_check = '''  if ! merv_process_identity_matches "$MNJ_GP" "$MNJ_GS"; then
    mnj_reconcile_slot "$_mnj_slot" failed missing-result || return 1
    MNJ_POLL_CHANGED=1
  elif [ "$_mnj_now" -ge "$MNJ_GL" ] 2>/dev/null; then
    mnj_reconcile_slot "$_mnj_slot" timeout parent-deadline || return 1
    MNJ_POLL_CHANGED=1
  fi'''
        new_id_check = '''  if [ "${_mnj_poll_id_due:-1}" -eq 1 ] || ! kill -0 "$MNJ_GP" 2>/dev/null; then
    if ! merv_process_identity_matches "$MNJ_GP" "$MNJ_GS"; then
      mnj_reconcile_slot "$_mnj_slot" failed missing-result || return 1
      MNJ_POLL_CHANGED=1
      return 0
    fi
  fi
  if [ "$_mnj_now" -ge "$MNJ_GL" ] 2>/dev/null; then
    mnj_reconcile_slot "$_mnj_slot" timeout parent-deadline || return 1
    MNJ_POLL_CHANGED=1
  fi'''
        assert old_id_check in src
        src = src.replace(old_id_check, new_id_check, 1)

    adaptive_helpers = '''
mnj_pool_wait_reset() {
  _mnj_w_idle=0
}

mnj_pool_wait_step() {
  if [ "$_mnj_w_idle" -lt 4 ]; then
    _mnj_w_us=100000; _mnj_w_ms=100
  elif [ "$_mnj_w_idle" -lt 8 ]; then
    _mnj_w_us=250000; _mnj_w_ms=250
  elif [ "$_mnj_w_idle" -lt 12 ]; then
    _mnj_w_us=500000; _mnj_w_ms=500
  else
    _mnj_w_us=1000000; _mnj_w_ms=1000
  fi
  if [ "$_mnj_w_ms" -lt 1000 ] && [ -n "${_mnj_usleep:-}" ] && "$_mnj_usleep" "$_mnj_w_us" 2>/dev/null; then
    _mnj_w_step="$_mnj_w_ms"
  else
    [ "$_mnj_w_ms" -lt 1000 ] && _mnj_usleep=""
    sleep 1
    _mnj_w_step=1000
  fi
  _mnj_w_idle=$((_mnj_w_idle + 1))
  _mnj_prog_acc=$((_mnj_prog_acc + _mnj_w_step))
  _mnj_id_acc=$((_mnj_id_acc + _mnj_w_step))
}
'''
    src = src.replace('mnj_pool_run() {', adaptive_helpers + '\nmnj_pool_run() {', 1)
    src = src.replace(
        'MNJ_POOL_ACTIVE=1',
        'MNJ_POOL_ACTIVE=1\n  _mnj_usleep=""\n  type merv_cmd >/dev/null 2>&1 && _mnj_usleep=$(merv_cmd usleep 2>/dev/null || printf "")\n  [ -n "$_mnj_usleep" ] || ! type usleep >/dev/null 2>&1 || _mnj_usleep="usleep"\n  _mnj_w_idle=0; _mnj_prog_acc=1000; _mnj_id_acc=1000; _mnj_poll_id_due=1',
        1
    )

    if throttle_progress:
        # Dispatch wait loop (skip progress before initial launches; fire once >=1s elapsed or slot state changed)
        old_disp = '''    while :; do
      if ! mnj_pool_poll_all; then
        MNJ_POOL_SETUP_FAILED=1
        break
      fi
      mnj_pool_progress
      _mnj_slot=""
      for _mnj_try_slot in 1 2 3 4 5; do
        [ "$_mnj_try_slot" -le "$MNJ_POOL_PAR" ] 2>/dev/null || break
        mnj_slot_get "$_mnj_try_slot"
        if [ -z "$MNJ_GP" ]; then _mnj_slot="$_mnj_try_slot"; break; fi
      done
      [ -n "$_mnj_slot" ] && break
      sleep 1
    done'''
        new_disp = '''    while :; do
      _mnj_slot=""
      for _mnj_try_slot in 1 2 3 4 5; do
        [ "$_mnj_try_slot" -le "$MNJ_POOL_PAR" ] 2>/dev/null || break
        mnj_slot_get "$_mnj_try_slot"
        if [ -z "$MNJ_GP" ]; then _mnj_slot="$_mnj_try_slot"; break; fi
      done
      [ -n "$_mnj_slot" ] && break
      _mnj_poll_id_due=0
      [ "$_mnj_id_acc" -ge 1000 ] && { _mnj_poll_id_due=1; _mnj_id_acc=0; }
      if ! mnj_pool_poll_all; then
        MNJ_POOL_SETUP_FAILED=1
        break
      fi
      if [ "${MNJ_POLL_CHANGED:-0}" -eq 1 ]; then
        mnj_pool_wait_reset
        _mnj_prog_acc=1000
      fi
      if [ "$_mnj_prog_acc" -ge 1000 ]; then
        mnj_pool_progress
        _mnj_prog_acc=0
        _mnj_prog_dirty=0
      fi
      _mnj_slot=""
      for _mnj_try_slot in 1 2 3 4 5; do
        [ "$_mnj_try_slot" -le "$MNJ_POOL_PAR" ] 2>/dev/null || break
        mnj_slot_get "$_mnj_try_slot"
        if [ -z "$MNJ_GP" ]; then _mnj_slot="$_mnj_try_slot"; break; fi
      done
      [ -n "$_mnj_slot" ] && break
      mnj_pool_wait_step
    done'''
        assert old_disp in src
        src = src.replace(old_disp, new_disp, 1)

        # Reset adaptive cadence on each worker launch and mark progress dirty
        src = src.replace(
            "MNJ_POOL_PENDING_PID=''; MNJ_POOL_PENDING_START=''; MNJ_POOL_PENDING_DIR=''; MNJ_POOL_PENDING_NODE=''",
            "MNJ_POOL_PENDING_PID=''; MNJ_POOL_PENDING_START=''; MNJ_POOL_PENDING_DIR=''; MNJ_POOL_PENDING_NODE=''\n    mnj_pool_wait_reset; _mnj_prog_dirty=1",
            1
        )

        # Settlement loop + deduplicated final progress call
        old_settle = '''  while [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; do
    if ! mnj_pool_poll_all; then
      mnj_pool_abort_active failed pool-poll-failed || :
      return 2
    fi
    mnj_pool_progress
    [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && sleep 1
  done
  mnj_pool_progress'''
        new_settle = '''  while [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; do
    _mnj_poll_id_due=0
    [ "$_mnj_id_acc" -ge 1000 ] && { _mnj_poll_id_due=1; _mnj_id_acc=0; }
    if ! mnj_pool_poll_all; then
      mnj_pool_abort_active failed pool-poll-failed || :
      return 2
    fi
    if [ "${MNJ_POLL_CHANGED:-0}" -eq 1 ]; then
      mnj_pool_wait_reset
      _mnj_prog_dirty=1
      _mnj_prog_acc=1000
    fi
    if [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; then
      if [ "$_mnj_prog_acc" -ge 1000 ]; then
        mnj_pool_progress
        _mnj_prog_acc=0
        _mnj_prog_dirty=0
      fi
      mnj_pool_wait_step
    fi
  done
  mnj_pool_progress'''
        assert old_settle in src
        src = src.replace(old_settle, new_settle, 1)
    else:
        # adaptive_raw: adaptive sleep only, no progress throttling
        src = src.replace(
            '      sleep 1\n    done',
            '      [ "${MNJ_POLL_CHANGED:-0}" -eq 1 ] && mnj_pool_wait_reset\n      mnj_pool_wait_step\n    done',
            1
        )
        src = src.replace(
            "MNJ_POOL_PENDING_PID=''; MNJ_POOL_PENDING_START=''; MNJ_POOL_PENDING_DIR=''; MNJ_POOL_PENDING_NODE=''",
            "MNJ_POOL_PENDING_PID=''; MNJ_POOL_PENDING_START=''; MNJ_POOL_PENDING_DIR=''; MNJ_POOL_PENDING_NODE=''\n    mnj_pool_wait_reset",
            1
        )
        src = src.replace(
            '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && sleep 1',
            '[ "${MNJ_POLL_CHANGED:-0}" -eq 1 ] && mnj_pool_wait_reset\n    [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && mnj_pool_wait_step',
            1
        )

open(path, 'w').write(src)
PY
}

# Inject lightweight /proc/uptime monotonic event markers into a PRIVATE copy of lib_node_jobs.sh
# ONLY used in Section C (detailed timeline), never in Section B (minimally instrumented timing).
instrument_pool_copy() {
  _ipc_file="$1"
  "$REAL_PY" - "$_ipc_file" <<'PY'
import sys

path = sys.argv[1]
src = open(path, 'r').read()

ts_helper = r'''
_bench_ev() {
  [ -n "${BENCH_EVENT_LOG:-}" ] || return 0
  IFS=' ' read -r _bev_up _bev_rest < /proc/uptime 2>/dev/null || _bev_up="0.00"
  printf '%s|%s\n' "$_bev_up" "$1" >> "$BENCH_EVENT_LOG"
}
'''
src = ts_helper + src

# Worker lifecycle markers (inside mnj_worker)
src = src.replace(
    'mnj_worker() {\n  MNJ_WORK_DIR="$1"; MNJ_WORK_NODE="$2"; MNJ_WORK_PHASE="$3"; shift 3',
    'mnj_worker() {\n  MNJ_WORK_DIR="$1"; MNJ_WORK_NODE="$2"; MNJ_WORK_PHASE="$3"; shift 3\n  _bench_ev "WORKER_ENTER|$MNJ_WORK_NODE"',
    1
)
src = src.replace(
    '  "$@" > "$MNJ_WORK_DIR/stdout.log" 2>&1 &',
    '  _bench_ev "HANDLER_FORK|$MNJ_WORK_NODE"\n  "$@" > "$MNJ_WORK_DIR/stdout.log" 2>&1 &',
    1
)
src = src.replace(
    '  wait "$MNJ_CHILD_PID"; _mnj_rc=$?\n  if [ "$_mnj_rc" -eq 0 ]; then mnj_publish_result "$MNJ_WORK_DIR" "$MNJ_WORK_NODE" "$MNJ_WORK_PHASE" ok "$MNJ_WORK_STARTED" worker-ok || return 2\n  else mnj_publish_result "$MNJ_WORK_DIR" "$MNJ_WORK_NODE" "$MNJ_WORK_PHASE" failed "$MNJ_WORK_STARTED" worker-failed || return 2; fi\n  MNJ_WORK_FINAL=1\n  return "$_mnj_rc"',
    '  wait "$MNJ_CHILD_PID"; _mnj_rc=$?\n  _bench_ev "HANDLER_REAPED|$MNJ_WORK_NODE"\n  if [ "$_mnj_rc" -eq 0 ]; then mnj_publish_result "$MNJ_WORK_DIR" "$MNJ_WORK_NODE" "$MNJ_WORK_PHASE" ok "$MNJ_WORK_STARTED" worker-ok || return 2\n  else mnj_publish_result "$MNJ_WORK_DIR" "$MNJ_WORK_NODE" "$MNJ_WORK_PHASE" failed "$MNJ_WORK_STARTED" worker-failed || return 2; fi\n  _bench_ev "RESULT_PUBLISHED|$MNJ_WORK_NODE"\n  MNJ_WORK_FINAL=1\n  return "$_mnj_rc"',
    1
)

# Reconcile slot markers (tracks the race where a worker finishes between result check and identity check)
src = src.replace(
    '  wait "$MNJ_GP" 2>/dev/null || :\n  mnj_slot_set "$_mnj_slot" \'\' \'\' \'\' \'\' \'\'\n  return 0',
    '  _bench_ev "SLOT_DETECTED|$MNJ_GN|$_mnj_slot|reconcile"\n  wait "$MNJ_GP" 2>/dev/null || :\n  mnj_slot_set "$_mnj_slot" \'\' \'\' \'\' \'\' \'\'\n  _bench_ev "SLOT_REAPED|$MNJ_GN|$_mnj_slot|reconcile"\n  return 0',
    1
)

# Poll slot detection & reaping markers
src = src.replace(
    '  if mnj_result_validate "$MNJ_GD/result" "$MNJ_GN" "$MNJ_POOL_PHASE"; then\n    mnj_child_identity_live "$MNJ_GD" && return 0\n    wait "$MNJ_GP" 2>/dev/null || :\n    mnj_slot_set "$_mnj_slot" \'\' \'\' \'\' \'\' \'\'',
    '  if mnj_result_validate "$MNJ_GD/result" "$MNJ_GN" "$MNJ_POOL_PHASE"; then\n    _bench_ev "SLOT_DETECTED|$MNJ_GN|$_mnj_slot"\n    mnj_child_identity_live "$MNJ_GD" && return 0\n    wait "$MNJ_GP" 2>/dev/null || :\n    mnj_slot_set "$_mnj_slot" \'\' \'\' \'\' \'\' \'\'\n    _bench_ev "SLOT_REAPED|$MNJ_GN|$_mnj_slot"',
    1
)

# Poll pass & progress markers
src = src.replace(
    'mnj_pool_poll_all() {',
    'mnj_pool_poll_all() {\n  _bench_ev "POLL_PASS_START"',
    1
)
src = src.replace(
    '  mnj_poll_slot 5 || return 1\n  return 0\n}',
    '  mnj_poll_slot 5 || return 1\n  _bench_ev "POLL_PASS_END"\n  return 0\n}',
    1
)
src = src.replace(
    '  mnj_poll_slot 5 || { _mnj_poll_now=""; return 1; }\n  _mnj_poll_now=""\n  return 0\n}',
    '  mnj_poll_slot 5 || { _mnj_poll_now=""; return 1; }\n  _mnj_poll_now=""\n  _bench_ev "POLL_PASS_END"\n  return 0\n}',
    1
)
src = src.replace(
    '  "$MNJ_POOL_PROGRESS_HOOK" "$MNJ_POOL_ROOT" "$MNJ_POOL_PHASE"',
    '  _bench_ev "PROGRESS_START"\n  "$MNJ_POOL_PROGRESS_HOOK" "$MNJ_POOL_ROOT" "$MNJ_POOL_PHASE"\n  _bench_ev "PROGRESS_END"',
    1
)

# Pool start / dispatch slot wait / launch / sleep / end
src = src.replace(
    '  MNJ_POOL_ACTIVE=1',
    '  _bench_ev "POOL_START"\n  MNJ_POOL_ACTIVE=1',
    1
)
src = src.replace(
    '  while IFS=\' \' read -r MNJ_POOL_NODE MNJ_POOL_IP MNJ_POOL_EXTRA || [ -n "$MNJ_POOL_NODE" ]; do\n    _mnj_slot=""',
    '  while IFS=\' \' read -r MNJ_POOL_NODE MNJ_POOL_IP MNJ_POOL_EXTRA || [ -n "$MNJ_POOL_NODE" ]; do\n    _mnj_slot=""\n    _bench_ev "SLOT_WAIT_START|$MNJ_POOL_NODE"',
    1
)
src = src.replace(
    '    [ "$MNJ_POOL_SETUP_FAILED" -eq 0 ] && [ -n "$_mnj_slot" ] || break',
    '    _bench_ev "SLOT_WAIT_END|$MNJ_POOL_NODE|$_mnj_slot"\n    [ "$MNJ_POOL_SETUP_FAILED" -eq 0 ] && [ -n "$_mnj_slot" ] || break\n    _bench_ev "LAUNCH_START|$MNJ_POOL_NODE|$_mnj_slot"',
    1
)
src = src.replace(
    '    mnj_slot_set "$_mnj_slot" "$_mnj_pid" "$_mnj_start" "$MNJ_POOL_DIR" "$MNJ_POOL_NODE" $((_mnj_now + MNJ_POOL_TIMEOUT))',
    '    mnj_slot_set "$_mnj_slot" "$_mnj_pid" "$_mnj_start" "$MNJ_POOL_DIR" "$MNJ_POOL_NODE" $((_mnj_now + MNJ_POOL_TIMEOUT))\n    _bench_ev "LAUNCH_PUBLISHED|$MNJ_POOL_NODE|$_mnj_slot"',
    1
)
# Sleep markers (baseline or candidate)
src = src.replace(
    '      sleep 1\n    done',
    '      _bench_ev "SLEEP_START|dispatch|1000"\n      sleep 1\n      _bench_ev "SLEEP_END|dispatch|1000"\n    done',
    1
)
src = src.replace(
    '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && sleep 1',
    'if [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; then _bench_ev "SLEEP_START|settle|1000"; sleep 1; _bench_ev "SLEEP_END|settle|1000"; fi',
    1
)
src = src.replace(
    '      mnj_pool_wait_step\n    done',
    '      _bench_ev "SLEEP_START|dispatch|adapt"\n      mnj_pool_wait_step\n      _bench_ev "SLEEP_END|dispatch|$_mnj_w_step"\n    done',
    1
)
src = src.replace(
    '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && mnj_pool_wait_step',
    'if [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; then _bench_ev "SLEEP_START|settle|adapt"; mnj_pool_wait_step; _bench_ev "SLEEP_END|settle|$_mnj_w_step"; fi',
    1
)
src = src.replace(
    '      mnj_pool_wait_step\n    fi\n  done',
    '      _bench_ev "SLEEP_START|settle|adapt"\n      mnj_pool_wait_step\n      _bench_ev "SLEEP_END|settle|$_mnj_w_step"\n    fi\n  done',
    1
)
# Also fix exact sleep_step instrumentation for fixed250
src = src.replace(
    '      mnj_pool_sleep_step 250000\n    done',
    '      _bench_ev "SLEEP_START|dispatch|250"\n      mnj_pool_sleep_step 250000\n      _bench_ev "SLEEP_END|dispatch|250"\n    done',
    1
)
src = src.replace(
    '[ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ] && mnj_pool_sleep_step 250000',
    'if [ -n "$MNJ_S1_PID$MNJ_S2_PID$MNJ_S3_PID$MNJ_S4_PID$MNJ_S5_PID" ]; then _bench_ev "SLEEP_START|settle|250"; mnj_pool_sleep_step 250000; _bench_ev "SLEEP_END|settle|250"; fi',
    1
)
src = src.replace(
    '  mnj_pool_progress\n  MNJ_POOL_ACTIVE=0',
    '  mnj_pool_progress\n  MNJ_POOL_ACTIVE=0\n  _bench_ev "POOL_END"',
    1
)

open(path, 'w').write(src)
PY
}

# Print interpreter and nested shell provenance
probe_interpreters() {
  printf '=== ENVIRONMENT & INTERPRETER PROBE (shell=%s) ===\n' "$SHELL_MODE"
  cat > "$WORK/shebang_probe.sh" <<'EOF'
#!/bin/sh
readlink /proc/$$/exe 2>/dev/null || ls -l /proc/$$/exe
EOF
  chmod 700 "$WORK/shebang_probe.sh"

  cat > "$WORK/interp_probe.sh" <<EOF
printf '  top_level_exe: %s\n' "\$(readlink /proc/\$\$/exe 2>/dev/null || printf unknown)"
( printf '  subshell_exe: %s\n' "\$(readlink /proc/\$\$/exe 2>/dev/null || printf unknown)" )
printf '  nested_sh_c_exe: %s\n' "\$(sh -c 'readlink /proc/\$\$/exe 2>/dev/null || printf unknown')"
printf '  shebang_script_exe: %s\n' "\$('$WORK/shebang_probe.sh')"
printf '  type_usleep: %s\n' "\$(type usleep 2>&1 | tr '\n' ' ')"
printf '  type_sleep: %s\n' "\$(type sleep 2>&1 | tr '\n' ' ')"
printf '  type_date: %s\n' "\$(type date 2>&1 | tr '\n' ' ')"
printf '  type_cat: %s\n' "\$(type cat 2>&1 | tr '\n' ' ')"
printf '  type_awk: %s\n' "\$(type awk 2>&1 | tr '\n' ' ')"
EOF
  run_in_shell "$WORK/interp_probe.sh"
  printf '  strace: %s\n' "${REAL_STRACE:-unavailable}"
  printf '  uptime_sample: %s\n' "$(cat /proc/uptime)"
}

# Section A: sub-millisecond microbenchmarks of pool primitives & progress hooks
run_microbenchmarks() {
  printf '\n=== SECTION A: MICROBENCHMARKS (shell=%s) ===\n' "$SHELL_MODE"
  _mb_dir="$WORK/micro"
  setup_isolated_base "$_mb_dir" baseline

  # Build realistic fixture files for microbenchmarks
  mkdir -p "$_mb_dir/tmp/node_jobs/mb/node_1" "$_mb_dir/tmp/node_jobs/mb/node_2" \
           "$_mb_dir/tmp/node_jobs/mb/node_3" "$_mb_dir/tmp/node_jobs/mb/node_4" \
           "$_mb_dir/tmp/node_jobs/mb/node_5"
  printf '1 192.0.2.1\n2 192.0.2.2\n' > "$_mb_dir/nodes2"
  printf '1 192.0.2.1\n2 192.0.2.2\n3 192.0.2.3\n4 192.0.2.4\n5 192.0.2.5\n' > "$_mb_dir/nodes5"
  for _n in 1 2 3 4 5; do
    printf 'line1\nline2\nline3\n' > "$_mb_dir/tmp/node_jobs/mb/node_${_n}/cli.log"
    printf 'vlan1\nvlan2\nvlan3\n' > "$_mb_dir/tmp/node_jobs/mb/node_${_n}/vlan.log"
    printf 'stdout1\n' > "$_mb_dir/tmp/node_jobs/mb/node_${_n}/stdout.log"
  done

  # Sleep requested vs actual elapsed
  "$REAL_PY" - "$RUN_SHELL_BIN" "$RUN_SHELL_ARG" "$REAL_BB" <<'PY'
import statistics, subprocess, sys, time

sh_bin, sh_arg, bb = sys.argv[1], sys.argv[2], sys.argv[3]
print('  [sleep/usleep requested vs actual elapsed, 5 reps each]')
cases = [
    ('sleep 1 (1000ms)', 1000, 'sleep 1'),
    ('busybox usleep 50000 (50ms)', 50, f'{bb} usleep 50000'),
    ('busybox usleep 100000 (100ms)', 100, f'{bb} usleep 100000'),
    ('busybox usleep 200000 (200ms)', 200, f'{bb} usleep 200000'),
    ('busybox usleep 250000 (250ms)', 250, f'{bb} usleep 250000'),
    ('busybox usleep 500000 (500ms)', 500, f'{bb} usleep 500000'),
]
for label, req, cmd in cases:
    vals = []
    for _ in range(5):
        argv = [sh_bin, sh_arg, '-c', cmd] if sh_arg else [sh_bin, '-c', cmd]
        t0 = time.monotonic_ns()
        r = subprocess.run(argv, capture_output=True)
        dt = (time.monotonic_ns() - t0) / 1e6
        vals.append(round(dt, 2))
    med = statistics.median(vals)
    print(f'    {label:32s}: median={med:7.2f}ms (overrun={med-req:+6.2f}ms, runs={vals})')
PY

  # Core pool primitive microbenchmarks inside one persistent shell process (eliminates outer startup)
  cat > "$_mb_dir/run_primitives.sh" <<'EOF'
#!/bin/sh
set -u
MB_DIR="$1"
REAL_PY="$2"
export MERV_BASE="$MB_DIR/addon"
. "$MERV_BASE/settings/var_settings.sh"
. "$MERV_BASE/settings/lib_node_jobs.sh"

# Spawn a real long-lived sleeper to represent a live worker
sleep 30 >/dev/null 2>&1 &
LIVE_PID=$!
LIVE_START=$(merv_proc_start_time "$LIVE_PID")
trap 'kill -KILL "$LIVE_PID" 2>/dev/null || :; wait "$LIVE_PID" 2>/dev/null || :' 0 1 2 3 15

# Publish one valid terminal result for node_1
MNJ_WORK_OWNER_PID=$$
MNJ_WORK_OWNER_START=$(merv_identity_current_start)
merv_identity_nonce_next
MNJ_WORK_OWNER_NONCE="$MERV_IDENTITY_NONCE"
mnj_publish_result "$MB_DIR/tmp/node_jobs/mb/node_1" 1 testphase ok "$(date +%s)" worker-ok
printf '%s\n' "$LIVE_PID" > "$MB_DIR/tmp/node_jobs/mb/node_2/child.pid"
printf '%s\n' "$LIVE_START" > "$MB_DIR/tmp/node_jobs/mb/node_2/child.proc_start_time"
printf '999999\n' > "$MB_DIR/tmp/node_jobs/mb/node_1/child.pid"
printf '1\n' > "$MB_DIR/tmp/node_jobs/mb/node_1/child.proc_start_time"

# Realistic sync_pool_progress helper (mirrors functions/sync_nodes.sh:2434-2721)
sync_copy_view() {
  [ -f "$1" ] || return 0
  _t="$2.new.$$"
  cp "$1" "$_t" 2>/dev/null || { rm -f "$_t"; return 1; }
  chmod 644 "$_t" 2>/dev/null || { rm -f "$_t"; return 1; }
  mv "$_t" "$2" 2>/dev/null || { rm -f "$_t"; return 1; }
}
sync_hook_model() {
  _r="$1"; _ph="$2"; _nf="$SYNC_NODES_FILE"
  _vr="$TMPDIR/logs/node_workers"; _jv="$_vr/mb"
  mkdir -p "$_jv"; chmod 755 "$_vr" "$_jv"
  _j="$_vr/.index.$$.new"
  printf '%s' '{"format_version":1,"jobs":[' > "$_j"
  _first=1
  while IFS=' ' read -r _nid _nip _ex || [ -n "$_nid" ]; do
    [ -z "$_ex" ] || continue
    _nd="$_r/node_$_nid"; _vn="$_jv/node_$_nid"
    mkdir -p "$_vn"; chmod 755 "$_vn"
    sync_copy_view "$_nd/cli.log" "$_vn/cli.json"
    sync_copy_view "$_nd/vlan.log" "$_vn/vlan.json"
    sync_copy_view "$_nd/stdout.log" "$_vn/stdout.json"
    _st=running
    mnj_result_validate "$_nd/result" "$_nid" "$_ph" && _st="$MNJ_RESULT_STATE"
    [ "$_first" -eq 1 ] || printf ',' >> "$_j"
    printf '{"node_id":"%s","state":"%s"}' "$_nid" "$_st" >> "$_j"
    _first=0
  done < "$_nf"
  printf ']}\n' >> "$_j"; chmod 644 "$_j"; mv "$_j" "$_vr/index.json"
  # Relay cursor check (no new lines after first pass)
  while IFS=' ' read -r _nid _nip _ex || [ -n "$_nid" ]; do
    [ -z "$_ex" ] || continue
    _lg="$_r/node_$_nid/vlan.log"; _cu="$_r/.vlan_cursor.node_$_nid"
    [ -f "$_lg" ] || continue
    _seen=$(cat "$_cu" 2>/dev/null || printf 0)
    _tot=$(wc -l < "$_lg" 2>/dev/null | tr -d ' ')
    if [ "$_tot" -gt "$_seen" ] 2>/dev/null; then
      printf '%s\n' "$_tot" > "$_cu.new.$$" && mv "$_cu.new.$$" "$_cu"
    fi
  done < "$_nf"
  # Progress update scan
  while IFS=' ' read -r _nid _nip _ex || [ -n "$_nid" ]; do
    [ -z "$_ex" ] || continue
    mnj_result_validate "$_r/node_$_nid/result" "$_nid" "$_ph" >/dev/null 2>&1 || :
  done < "$_nf"
  _now=$(date +%s 2>/dev/null || printf 0)
}

exec_hook_model() {
  _r="$1"; _ph="$2"; _nf="$EXEC_NODES_FILE"
  _tot=$(awk 'NF { count++ } END { print count + 0 }' "$_nf" 2>/dev/null)
  _done=0
  while IFS=' ' read -r _nid _nip _ex || [ -n "$_nid" ]; do
    [ -z "$_ex" ] || continue
    [ -f "$_r/node_${_nid}/result" ] || continue
    grep -q '^state=ok$' "$_r/node_${_nid}/result" 2>/dev/null && _done=$((_done + 1))
  done < "$_nf"
  # Simulate merv_progress_update atomic JSON write
  printf '{"phase":"%s","done":%s,"total":%s}\n' "$_ph" "$_done" "$_tot" > "$TMPDIR/progress/p.tmp.$$"
  mv "$TMPDIR/progress/p.tmp.$$" "$TMPDIR/progress/p.json"
}

mac_hook_model() {
  _r="$1"; _ph="$2"
  _done=0
  for _d in "$_r"/node_*; do
    [ -d "$_d" ] || continue
    _nid=${_d##*/node_}
    mnj_result_validate "$_d/result" "$_nid" "$_ph" && _done=$((_done + 1))
  done
}

bench_loop() {
  _bl_name="$1"; _bl_n="$2"; _bl_cmd="$3"
  _t0=$("$REAL_PY" -c 'import time; print(time.monotonic_ns())')
  _bi=0
  while [ "$_bi" -lt "$_bl_n" ]; do
    eval "$_bl_cmd"
    _bi=$((_bi + 1))
  done
  _t1=$("$REAL_PY" -c 'import time; print(time.monotonic_ns())')
  "$REAL_PY" - "$_bl_name" "$_bl_n" "$_t0" "$_t1" <<'PY'
import sys
name, n, t0, t1 = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4])
total_ms = (t1 - t0) / 1e6
per_ms = total_ms / n
print(f'    {name:44s}: {per_ms:7.3f} ms/call  ({n} calls = {total_ms:7.1f} ms)')
PY
}

MNJ_POOL_ROOT="$MB_DIR/tmp/node_jobs/mb"
MNJ_POOL_PHASE="testphase"
FUTURE_DEADLINE=$(( $(date +%s) + 600 ))

# Warm relay cursor once so sync_hook_model reflects steady-state polling
SYNC_NODES_FILE="$MB_DIR/nodes2"
sync_hook_model "$MNJ_POOL_ROOT" testphase

printf '  [core pool primitives]\n'
bench_loop "mnj_result_validate (absent file)" 200 'mnj_result_validate "$MNJ_POOL_ROOT/node_2/result" 2 testphase || :'
bench_loop "mnj_result_validate (valid v2 file)" 100 'mnj_result_validate "$MNJ_POOL_ROOT/node_1/result" 1 testphase'
bench_loop "merv_process_identity_matches (live)" 60 'merv_process_identity_matches "$LIVE_PID" "$LIVE_START"'
bench_loop "mnj_child_identity_live (live)" 60 'mnj_child_identity_live "$MNJ_POOL_ROOT/node_2"'
bench_loop "mnj_child_identity_live (dead)" 60 'mnj_child_identity_live "$MNJ_POOL_ROOT/node_1" || :'
bench_loop "date +%s" 100 '_d=$(date +%s)'
bench_loop "read /proc/uptime (pure builtin)" 500 'IFS=" " read -r _u _r < /proc/uptime'

# Configure 1, 2, 5 active running slots (using LIVE_PID without result file)
mnj_slot_set 1 "$LIVE_PID" "$LIVE_START" "$MNJ_POOL_ROOT/node_2" 2 "$FUTURE_DEADLINE"
mnj_slot_set 2 '' '' '' '' ''
mnj_slot_set 3 '' '' '' '' ''
mnj_slot_set 4 '' '' '' '' ''
mnj_slot_set 5 '' '' '' '' ''
bench_loop "mnj_poll_slot (1 active, no result)" 60 'mnj_poll_slot 1'
bench_loop "mnj_pool_poll_all (1 active slot)" 60 'mnj_pool_poll_all'

mnj_slot_set 2 "$LIVE_PID" "$LIVE_START" "$MNJ_POOL_ROOT/node_3" 3 "$FUTURE_DEADLINE"
bench_loop "mnj_pool_poll_all (2 active slots)" 40 'mnj_pool_poll_all'

mnj_slot_set 3 "$LIVE_PID" "$LIVE_START" "$MNJ_POOL_ROOT/node_4" 4 "$FUTURE_DEADLINE"
mnj_slot_set 4 "$LIVE_PID" "$LIVE_START" "$MNJ_POOL_ROOT/node_5" 5 "$FUTURE_DEADLINE"
mnj_slot_set 5 "$LIVE_PID" "$LIVE_START" "$MNJ_POOL_ROOT/node_2" 2 "$FUTURE_DEADLINE"
bench_loop "mnj_pool_poll_all (5 active slots)" 30 'mnj_pool_poll_all'

printf '  [progress callback models]\n'
MNJ_POOL_PROGRESS_HOOK=""
bench_loop "mnj_pool_progress (hook unset)" 200 'mnj_pool_progress'
EXEC_NODES_FILE="$MB_DIR/nodes2"
MNJ_POOL_PROGRESS_HOOK=exec_hook_model
bench_loop "execute_nodes_progress_hook (2 nodes)" 40 'mnj_pool_progress'
EXEC_NODES_FILE="$MB_DIR/nodes5"
bench_loop "execute_nodes_progress_hook (5 nodes)" 40 'mnj_pool_progress'
MNJ_POOL_PROGRESS_HOOK=mac_hook_model
bench_loop "merv_mac_node_pool_progress (5 nodes)" 40 'mnj_pool_progress'
SYNC_NODES_FILE="$MB_DIR/nodes2"
MNJ_POOL_PROGRESS_HOOK=sync_hook_model
bench_loop "sync_pool_progress model (2 nodes)" 20 'mnj_pool_progress'
SYNC_NODES_FILE="$MB_DIR/nodes5"
sync_hook_model "$MNJ_POOL_ROOT" testphase
bench_loop "sync_pool_progress model (5 nodes)" 20 'mnj_pool_progress'
EOF
  chmod 700 "$_mb_dir/run_primitives.sh"
  run_in_shell "$_mb_dir/run_primitives.sh" "$_mb_dir" "$REAL_PY"
}

# Build a scenario runner script executed by Python os.wait4 (or strace)
build_scenario_runner() {
  _bsr_dir="$1"
  _bsr_nodes_spec="$2"   # e.g. "1:350,2:1450"
  _bsr_par="$3"
  _bsr_hook="$4"         # none | sync | exec
  _bsr_trace="$5"        # 0 | 1

  _bsr_nodes_file="$_bsr_dir/nodes"
  : > "$_bsr_nodes_file"
  _bsr_dur_map="$_bsr_dir/durations"
  : > "$_bsr_dur_map"
  for _pair in $(printf '%s' "$_bsr_nodes_spec" | tr ',' ' '); do
    _nid=${_pair%%:*}
    _dms=${_pair#*:}
    printf '%s 192.0.2.%s\n' "$_nid" "$_nid" >> "$_bsr_nodes_file"
    printf '%s %s\n' "$_nid" "$_dms" >> "$_bsr_dur_map"
  done

  cat > "$_bsr_dir/run_case.sh" <<EOF
#!/bin/sh
set -u
CASE_DIR="$_bsr_dir"
PAR="$_bsr_par"
HOOK_KIND="$_bsr_hook"
TRACE_ON="$_bsr_trace"
REAL_BB="$REAL_BB"
export MERV_BASE="\$CASE_DIR/addon"
if [ "$SHELL_MODE" != "busybox" ]; then
  export PATH="\$CASE_DIR/bin:\$PATH"
fi
. "\$MERV_BASE/settings/var_settings.sh"
. "\$MERV_BASE/settings/lib_node_jobs.sh"

POOL_ROOT="\$TMPDIR/node_jobs/run"
NODES_FILE="\$CASE_DIR/nodes"
DUR_FILE="\$CASE_DIR/durations"
export POOL_ROOT NODES_FILE DUR_FILE TRACE_ON REAL_BB

if [ "\$TRACE_ON" -eq 1 ]; then
  export BENCH_EVENT_LOG="\$CASE_DIR/events.log"
  : > "\$BENCH_EVENT_LOG"
fi

bench_handler() {
  _bh_id="\$1"
  _bh_ms=100
  while IFS=' ' read -r _k _v; do
    if [ "\$_k" = "\$_bh_id" ]; then _bh_ms="\$_v"; break; fi
  done < "\$DUR_FILE"
  if [ "\$TRACE_ON" -eq 1 ]; then
    IFS=' ' read -r _bh_u _bh_r < /proc/uptime 2>/dev/null || _bh_u="0.00"
    printf '%s|HANDLER_START|%s|%s\n' "\$_bh_u" "\$_bh_id" "\$_bh_ms" >> "\$BENCH_EVENT_LOG"
  fi
  # Write realistic small worker log lines when sync hook is active
  if [ "\$HOOK_KIND" = "sync" ] && [ -n "\${LOG_chan_vlan:-}" ]; then
    printf 'Sync NODE%s: start\n' "\$_bh_id" >> "\$LOG_chan_vlan"
    printf 'Sync NODE%s: cli start\n' "\$_bh_id" >> "\$LOG_chan_cli"
  fi
  _bh_us=\$((_bh_ms * 1000))
  "\$REAL_BB" usleep "\$_bh_us"
  if [ "\$HOOK_KIND" = "sync" ] && [ -n "\${LOG_chan_vlan:-}" ]; then
    printf 'Sync NODE%s: done\n' "\$_bh_id" >> "\$LOG_chan_vlan"
  fi
  if [ "\$TRACE_ON" -eq 1 ]; then
    IFS=' ' read -r _bh_u _bh_r < /proc/uptime 2>/dev/null || _bh_u="0.00"
    printf '%s|HANDLER_END|%s|%s\n' "\$_bh_u" "\$_bh_id" "\$_bh_ms" >> "\$BENCH_EVENT_LOG"
  fi
  return 0
}

sync_copy_view() {
  [ -f "\$1" ] || return 0
  _t="\$2.new.\$\$"
  cp "\$1" "\$_t" 2>/dev/null || { rm -f "\$_t"; return 1; }
  chmod 644 "\$_t" 2>/dev/null || { rm -f "\$_t"; return 1; }
  mv "\$_t" "\$2" 2>/dev/null || { rm -f "\$_t"; return 1; }
}

sync_progress_hook() {
  _r="\$1"; _ph="\$2"
  _vr="\$TMPDIR/logs/node_workers"; _jv="\$_vr/run"
  mkdir -p "\$_jv"; chmod 755 "\$_vr" "\$_jv"
  _j="\$_vr/.index.\$\$.new"
  printf '%s' '{"format_version":1,"jobs":[' > "\$_j"
  _first=1
  while IFS=' ' read -r _nid _nip _ex || [ -n "\$_nid" ]; do
    [ -z "\$_ex" ] || continue
    _nd="\$_r/node_\$_nid"; _vn="\$_jv/node_\$_nid"
    mkdir -p "\$_vn"; chmod 755 "\$_vn"
    sync_copy_view "\$_nd/cli.log" "\$_vn/cli.json"
    sync_copy_view "\$_nd/vlan.log" "\$_vn/vlan.json"
    sync_copy_view "\$_nd/stdout.log" "\$_vn/stdout.json"
    _st=running
    mnj_result_validate "\$_nd/result" "\$_nid" "\$_ph" && _st="\$MNJ_RESULT_STATE"
    [ "\$_first" -eq 1 ] || printf ',' >> "\$_j"
    printf '{"node_id":"%s","state":"%s"}' "\$_nid" "\$_st" >> "\$_j"
    _first=0
  done < "\$NODES_FILE"
  printf ']}\n' >> "\$_j"; chmod 644 "\$_j"; mv "\$_j" "\$_vr/index.json"
  while IFS=' ' read -r _nid _nip _ex || [ -n "\$_nid" ]; do
    [ -z "\$_ex" ] || continue
    _lg="\$_r/node_\$_nid/vlan.log"; _cu="\$_r/.vlan_cursor.node_\$_nid"
    [ -f "\$_lg" ] || continue
    _seen=\$(cat "\$_cu" 2>/dev/null || printf 0)
    _tot=\$(wc -l < "\$_lg" 2>/dev/null | tr -d ' ')
    if [ "\$_tot" -gt "\$_seen" ] 2>/dev/null; then
      _st_ln=\$((_seen + 1))
      sed -n "\${_st_ln},\${_tot}p" "\$_lg" >> "\$TMPDIR/logs/relayed_vlan.log"
      printf '%s\n' "\$_tot" > "\$_cu.new.\$\$" && mv "\$_cu.new.\$\$" "\$_cu"
    fi
  done < "\$NODES_FILE"
  while IFS=' ' read -r _nid _nip _ex || [ -n "\$_nid" ]; do
    [ -z "\$_ex" ] || continue
    mnj_result_validate "\$_r/node_\$_nid/result" "\$_nid" "\$_ph" >/dev/null 2>&1 || :
  done < "\$NODES_FILE"
  _now=\$(date +%s 2>/dev/null || printf 0)
}

exec_progress_hook() {
  _r="\$1"; _ph="\$2"
  _tot=\$(awk 'NF { count++ } END { print count + 0 }' "\$NODES_FILE" 2>/dev/null)
  _done=0
  while IFS=' ' read -r _nid _nip _ex || [ -n "\$_nid" ]; do
    [ -z "\$_ex" ] || continue
    [ -f "\$_r/node_\${_nid}/result" ] || continue
    grep -q '^state=ok\$' "\$_r/node_\${_nid}/result" 2>/dev/null && _done=\$((_done + 1))
  done < "\$NODES_FILE"
  printf '{"phase":"%s","done":%s,"total":%s}\n' "\$_ph" "\$_done" "\$_tot" > "\$TMPDIR/progress/p.tmp.\$\$"
  mv "\$TMPDIR/progress/p.tmp.\$\$" "\$TMPDIR/progress/p.json"
}

case "\$HOOK_KIND" in
  sync) MNJ_POOL_PROGRESS_HOOK=sync_progress_hook ;;
  exec) MNJ_POOL_PROGRESS_HOOK=exec_progress_hook ;;
  *) MNJ_POOL_PROGRESS_HOOK="" ;;
esac
export MNJ_POOL_PROGRESS_HOOK

mnj_pool_run "\$POOL_ROOT" bench "\$PAR" 60 "\$NODES_FILE" bench_handler
_rc=\$?
[ "\$_rc" -eq 0 ] || exit 10
[ "\${MNJ_POOL_ACTIVE:-1}" -eq 0 ] || exit 11
mnj_pool_state_unresolved && exit 12
while IFS=' ' read -r _nid _nip _ex || [ -n "\$_nid" ]; do
  [ -z "\$_ex" ] || continue
  mnj_result_validate "\$POOL_ROOT/node_\$_nid/result" "\$_nid" bench && [ "\$MNJ_RESULT_STATE" = ok ] || exit 13
done < "\$NODES_FILE"
exit 0
EOF
  chmod 700 "$_bsr_dir/run_case.sh"
}

# Section B: Minimally instrumented timing runs (unmodified lib_node_jobs.sh copy)
run_timing_suite() {
  _rts_variant="$1"
  printf '\n=== SECTION B: MINIMALLY INSTRUMENTED TIMING (shell=%s, variant=%s) ===\n' "$SHELL_MODE" "$_rts_variant"

  # Scenarios: name|nodes_spec|par|hook|reps|ideal_crit_ms
  _scenarios="
1node_short|1:350|2|none|$REPS|350
1node_med|1:2350|2|none|$REPS|2350
2node_staggered|1:350,2:1450|2|none|$REPS|1450
3node_queued_par2|1:350,2:1450,3:350|2|none|$REPS|1450
5node_active_par5|1:400,2:800,3:1200,4:1600,5:2350|5|none|$REPS|2350
2node_sync_hook|1:1350,2:2350|2|sync|$REPS|2350
2node_exec_hook|1:1350,2:2350|2|exec|$REPS|2350
2node_long|1:5300,2:6300|2|none|$LONG_REPS|6300
2node_long_sync_hook|1:5300,2:6300|2|sync|$LONG_REPS|6300
"
  printf '  %-22s %6s %8s %8s %9s %9s  %s\n' "scenario" "ideal" "wall_med" "excess" "cpu_med" "cpu_sys" "wall_runs_ms"
  for _sc in $_scenarios; do
    [ -n "$_sc" ] || continue
    _name=$(printf '%s' "$_sc" | cut -d'|' -f1)
    _spec=$(printf '%s' "$_sc" | cut -d'|' -f2)
    _par=$(printf '%s' "$_sc" | cut -d'|' -f3)
    _hook=$(printf '%s' "$_sc" | cut -d'|' -f4)
    _nreps=$(printf '%s' "$_sc" | cut -d'|' -f5)
    _ideal=$(printf '%s' "$_sc" | cut -d'|' -f6)

    _sc_dir="$WORK/timing_${_rts_variant}_${_name}"
    setup_isolated_base "$_sc_dir" "$_rts_variant"
    build_scenario_runner "$_sc_dir" "$_spec" "$_par" "$_hook" 0

    "$REAL_PY" - "$_name" "$_ideal" "$_nreps" "$_sc_dir" "$RUN_SHELL_BIN" "$RUN_SHELL_ARG" <<'PY'
import os, shutil, statistics, subprocess, sys, time

name, ideal, nreps, sc_dir, sh_bin, sh_arg = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5], sys.argv[6]
argv = [sh_bin, sh_arg, f'{sc_dir}/run_case.sh'] if sh_arg else [sh_bin, f'{sc_dir}/run_case.sh']

walls, cpu_tot, cpu_sys, rcs = [], [], [], []
for _ in range(nreps):
    # Clean per-run tmp/node_jobs/run and logs before each rep
    for sub in ('tmp/node_jobs/run', 'tmp/logs/node_workers/run'):
        p = os.path.join(sc_dir, sub)
        if os.path.exists(p):
            shutil.rmtree(p)
    for f in ('tmp/logs/relayed_vlan.log', 'tmp/progress/p.json'):
        p = os.path.join(sc_dir, f)
        if os.path.exists(p):
            os.remove(p)

    t0 = time.monotonic_ns()
    proc = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    _, status, ru = os.wait4(proc.pid, 0)
    t1 = time.monotonic_ns()
    out, err = proc.stdout.read(), proc.stderr.read()
    proc.stdout.close(); proc.stderr.close()
    rc = os.waitstatus_to_exitcode(status)
    rcs.append(rc)
    if rc != 0:
        sys.stderr.write(f'FAIL {name} rc={rc}: {err.decode(errors="replace")}\n')
        sys.exit(1)
    walls.append(int(round((t1 - t0) / 1e6)))
    cpu_tot.append(round((ru.ru_utime + ru.ru_stime) * 1000.0, 1))
    cpu_sys.append(round(ru.ru_stime * 1000.0, 1))

w_med = int(statistics.median(walls))
c_med = statistics.median(cpu_tot)
cs_med = statistics.median(cpu_sys)
print(f'  {name:22s} {ideal:6d} {w_med:8d} {w_med - ideal:+8d} {c_med:8.1f}ms {cs_med:8.1f}ms  {walls}')
PY
  done
}

# Section C: Detailed timeline breakdown + strace subprocess counts (separate from Section B!)
run_trace_suite() {
  _trs_variant="$1"
  printf '\n=== SECTION C: DETAILED TIMELINE & SUBPROCESS BREAKDOWN (shell=%s, variant=%s) ===\n' "$SHELL_MODE" "$_trs_variant"
  printf '  Note: Timeline uses zero-fork /proc/uptime (10ms monotonic resolution); strace runs separately.\n'

  _trace_cases="
1node_short|1:350|2|none
2node_staggered|1:350,2:1450|2|none
3node_queued_par2|1:350,2:1450,3:350|2|none
5node_active_par5|1:400,2:800,3:1200,4:1600,5:2350|5|none
2node_sync_hook|1:1350,2:2350|2|sync
2node_long_sync_hook|1:5300,2:6300|2|sync
"
  for _tc in $_trace_cases; do
    [ -n "$_tc" ] || continue
    _name=$(printf '%s' "$_tc" | cut -d'|' -f1)
    _spec=$(printf '%s' "$_tc" | cut -d'|' -f2)
    _par=$(printf '%s' "$_tc" | cut -d'|' -f3)
    _hook=$(printf '%s' "$_tc" | cut -d'|' -f4)

    _tc_dir="$WORK/trace_${_trs_variant}_${_name}"
    setup_isolated_base "$_tc_dir" "$_trs_variant"
    instrument_pool_copy "$_tc_dir/addon/settings/lib_node_jobs.sh"
    build_scenario_runner "$_tc_dir" "$_spec" "$_par" "$_hook" 1

    run_in_shell "$_tc_dir/run_case.sh" || { printf 'FAIL trace %s\n' "$_name" >&2; exit 1; }

    # Separate strace run on an UNINSTRUMENTED copy for exact subprocess/execve counts
    _st_log="$_tc_dir/strace.log"
    if [ -n "$REAL_STRACE" ]; then
      _st_dir="$WORK/strace_${_trs_variant}_${_name}"
      setup_isolated_base "$_st_dir" "$_trs_variant"
      build_scenario_runner "$_st_dir" "$_spec" "$_par" "$_hook" 0
      if [ -n "$RUN_SHELL_ARG" ]; then
        "$REAL_STRACE" -f -e trace=execve,clone,vfork,fork -o "$_st_log" "$RUN_SHELL_BIN" "$RUN_SHELL_ARG" "$_st_dir/run_case.sh" >/dev/null 2>&1 || :
      else
        "$REAL_STRACE" -f -e trace=execve,clone,vfork,fork -o "$_st_log" "$RUN_SHELL_BIN" "$_st_dir/run_case.sh" >/dev/null 2>&1 || :
      fi
    fi

    "$REAL_PY" - "$_name" "$_tc_dir/events.log" "$_st_log" <<'PY'
import os, re, sys
from collections import Counter

name, ev_path, st_path = sys.argv[1], sys.argv[2], sys.argv[3]
def parse_ms(s):
    sec, cs = s.split('.')
    return int(sec) * 1000 + int(cs.ljust(2, '0')[:2]) * 10

events = []
with open(ev_path) as f:
    for line in f:
        parts = line.rstrip('\n').split('|')
        events.append((parse_ms(parts[0]), parts[1], parts[2:]))

t0 = events[0][0]
pool_start = next(t for t, k, _ in events if k == 'POOL_START')
pool_end = next(t for t, k, _ in events if k == 'POOL_END')

poll_passes = sum(1 for _, k, _ in events if k == 'POLL_PASS_START')
progress_calls = sum(1 for _, k, _ in events if k == 'PROGRESS_START')

# Sum durations of paired parent events
def sum_pairs(start_k, end_k):
    total = 0
    count = 0
    cur = None
    details = []
    for t, k, args in events:
        if k == start_k:
            cur = (t, args)
        elif k == end_k and cur is not None:
            dt = t - cur[0]
            total += dt
            count += 1
            details.append((cur[1], args, dt))
            cur = None
    return count, total, details

poll_n, poll_ms, _ = sum_pairs('POLL_PASS_START', 'POLL_PASS_END')
prog_n, prog_ms, _ = sum_pairs('PROGRESS_START', 'PROGRESS_END')
slp_n, slp_ms, slp_det = sum_pairs('SLEEP_START', 'SLEEP_END')

disp_sleeps = [(int(end_a[1]), dt) for st_a, end_a, dt in slp_det if st_a[0] == 'dispatch']
settle_sleeps = [(int(end_a[1]), dt) for st_a, end_a, dt in slp_det if st_a[0] == 'settle']

# Per-node breakdown
nodes = {}
for t, k, args in events:
    if k in ('SLOT_WAIT_START', 'SLOT_WAIT_END', 'LAUNCH_START', 'LAUNCH_PUBLISHED',
             'WORKER_ENTER', 'HANDLER_FORK', 'HANDLER_START', 'HANDLER_END',
             'HANDLER_REAPED', 'RESULT_PUBLISHED', 'SLOT_DETECTED', 'SLOT_REAPED'):
        nid = args[0]
        nodes.setdefault(nid, {})[k] = t

print(f'\n  --- TRACE: {name} (pool_wall={pool_end - pool_start}ms) ---')
print(f'    poll_passes={poll_passes} (total_poll_ms~={poll_ms}ms), progress_calls={progress_calls} (total_prog_ms~={prog_ms}ms)')
print(f'    sleeps_total={slp_n} (elapsed~={slp_ms}ms) | dispatch_sleeps={len(disp_sleeps)} {disp_sleeps} | settle_sleeps={len(settle_sleeps)} {settle_sleeps}')
for nid in sorted(nodes, key=int):
    d = nodes[nid]
    sw = d.get('SLOT_WAIT_END', 0) - d.get('SLOT_WAIT_START', 0)
    par_launch = d.get('LAUNCH_PUBLISHED', 0) - d.get('LAUNCH_START', 0)
    wrk_start = d.get('HANDLER_START', 0) - d.get('LAUNCH_START', 0)
    handler = d.get('HANDLER_END', 0) - d.get('HANDLER_START', 0)
    pub = d.get('RESULT_PUBLISHED', 0) - d.get('HANDLER_END', 0)
    detect_lat = d.get('SLOT_DETECTED', 0) - d.get('RESULT_PUBLISHED', 0)
    reap = d.get('SLOT_REAPED', 0) - d.get('SLOT_DETECTED', 0)
    rel_l = d.get('LAUNCH_START', pool_start) - pool_start
    rel_r = d.get('SLOT_REAPED', pool_start) - pool_start
    print(f'    node_{nid}: [+launch={rel_l:4d}ms..+reap={rel_r:4d}ms] slot_wait={sw:4d}ms launch_pub={par_launch:3d}ms start_to_handler={wrk_start:3d}ms handler={handler:4d}ms res_pub={pub:3d}ms detect_lat={detect_lat:4d}ms reap={reap:3d}ms')

# Subprocess breakdown from strace (handles -f -o PID prefixes and unfinished/resumed lines)
if os.path.exists(st_path):
    execs = Counter()
    pending_exec = {}
    forks = 0
    def classify_exec(path_s, argv_s):
        prog = os.path.basename(path_s)
        if prog in ('busybox', 'exe'):
            am2 = re.findall(r'"([^"]+)"', argv_s)
            if am2:
                arg0 = os.path.basename(am2[0])
                if arg0 == 'busybox' and len(am2) > 1:
                    prog = f'bb:{am2[1]}'
                else:
                    prog = f'bb:{arg0}'
        return prog

    with open(st_path, errors='replace') as f:
        for line in f:
            pm = re.match(r'^(?:\[pid\s+(\d+)\]|(\d+))\s+(.*)$', line)
            pid = (pm.group(1) or pm.group(2)) if pm else 'main'
            body = pm.group(3) if pm else line
            if body.startswith('execve('):
                m = re.search(r'execve\("([^"]+)",\s*\[([^\]]*)\]', body)
                if m:
                    prog = classify_exec(m.group(1), m.group(2))
                    if '<unfinished ...>' in body:
                        pending_exec[pid] = prog
                    elif body.rstrip().endswith('= 0'):
                        execs[prog] += 1
            elif body.startswith('<... execve resumed>'):
                prog = pending_exec.pop(pid, None)
                if prog and body.rstrip().endswith('= 0'):
                    execs[prog] += 1
            elif (body.startswith('clone(') or body.startswith('clone3(') or
                  body.startswith('vfork(') or body.startswith('fork(')):
                if '= -1' not in body and '<unfinished ...>' not in body and ' = ' in body:
                    forks += 1
            elif (body.startswith('<... clone resumed>') or body.startswith('<... clone3 resumed>') or
                  body.startswith('<... vfork resumed>') or body.startswith('<... fork resumed>')):
                if '= -1' not in body and ' = ' in body:
                    forks += 1
    top_execs = ', '.join(f'{k}={v}' for k, v in execs.most_common(12))
    print(f'    strace: clones/forks={forks}, execves={sum(execs.values())} ({top_execs})')
PY
  done
}

# Execute requested sections
probe_interpreters

case "$RUN_MODE" in
  micro)
    run_microbenchmarks
    ;;
  timing)
    run_timing_suite "$VARIANT"
    ;;
  trace)
    run_trace_suite "$VARIANT"
    ;;
  candidates)
    for _v in baseline fixed250 adaptive_raw adaptive_throttled adaptive_full; do
      run_timing_suite "$_v"
    done
    for _v in baseline fixed250 adaptive_throttled adaptive_full; do
      run_trace_suite "$_v"
    done
    ;;
  all)
    run_microbenchmarks
    run_timing_suite "$VARIANT"
    run_trace_suite "$VARIANT"
    ;;
  *)
    printf 'Unknown --mode: %s\n' "$RUN_MODE" >&2
    exit 2
    ;;
esac

#!/bin/sh
# Standalone MerVLAN Emergency Repair.
# MerVLAN combined Update contract: owner-mutation-v1
# Standalone Repair does not source the installed addon.
set -u
LC_ALL=C; export LC_ALL
: "${MERV_BASE:=/jffs/addons/mervlan}"
: "${MERV_REPAIR_TMP_ROOT:=/tmp}"
: "${MERV_REPAIR_PROC_ROOT:=/proc}"
: "${MERV_REPAIR_OWNER_PROC_ROOT:=/proc}"
: "${MERV_REPAIR_LOCK:=/tmp/mervlan_tmp/locks/mervlan_maintenance.lock}"
: "${MERV_REPAIR_LEGACY_LOCK_ROOT:=/tmp/mervlan_tmp/locks}"
: "${MERV_REPAIR_ACTION_LOCK:=/tmp/mervlan_tmp/locks/mervlan_action.lock}"
: "${MERV_REPAIR_MANAGER_LOCK:=/tmp/mervlan_tmp/locks/mervlan_manager.lock}"
: "${MERV_REPAIR_BACKUP_ROOT:=/jffs/addons/mervlan_backups}"
: "${MERV_REPAIR_SNAPSHOT_BASE:=https://codeload.github.com/r80xcore/mervlan/tar.gz}"
: "${MERV_REPAIR_MEMINFO:=/proc/meminfo}"
: "${MERV_REPAIR_CURL:=curl}"
# Minimum resources that must remain available at BOTH preflight checkpoints.
# KiB: 32768 = 32 MiB, 65536 = 64 MiB, 8192 = 8 MiB.
REPAIR_MIN_AVAILABLE_KIB=32768
REPAIR_MIN_TMP_FREE_KIB=65536
REPAIR_MIN_DEST_FREE_KIB=8192
WORK= ACTION_LOCKED=0 MAINTENANCE_LOCKED=0 MANAGER_LOCKED=0
TX=0 COMMITTED=0 ROLLBACK_OK=0 PUBLISHED=0 VERIFIED=0
SELECTED= REPLACEMENTS=58 SELECTED_BYTES=0
ACTION_PARENT=0 ACTION_PARENT_PID= ACTION_PARENT_START= ACTION_PARENT_NONCE=
LOCK_START= LOCK_CREATED= ACTION_NONCE= MAINTENANCE_NONCE= MANAGER_NONCE=
LOCK_SEQ=0 JOURNAL_SEQ=0 BACKUP_ESTIMATE=0 TXN_ID= HANDOFF_START=
LOCK_ACQUIRE_REASON= OWNER_CHECK_FAILURE=
RUN_START=$(date +%s 2>/dev/null || printf '0')
START_ID= REF= SOURCE_KIND= SOURCE_ID= SOURCE_NAME= LOCAL_ARCHIVE= ROOT= COHORT= MANIFEST= STAGE= BACKUP= LEDGER= ARCHIVE=
BACKUP_ROOT= TXN_DIR= READY_FILE= INDEX_FILE= RECOVERY_HELPER= SOURCE_ROOT=
BACKUP_HASH_STYLE=
REPAIR_LOG_PREFIX= REPAIR_LOG_CAPTURE_FAILED=0 UPDATE_LOG_READY=0
REPAIR_CLI_LOG=/tmp/mervlan_tmp/logs/cli_output.log
REPAIR_VLAN_LOG=/tmp/mervlan_tmp/logs/vlan_manager.log
REPAIR_WEB_TOKEN=
repair_web_progress() {
  [ -n "$REPAIR_WEB_TOKEN" ] || return 0
  (
    TMPDIR=/tmp/mervlan_tmp MERV_PROGRESS_ROOT=/tmp/mervlan_tmp/progress
    unset LIB_PROGRESS_LOADED
    . "$MERV_REPAIR_UPDATE_WORK/settings/lib_progress.sh" &&
      merv_progress_phase "$REPAIR_WEB_TOKEN" updateref_repair 'MerVLAN Repair' "$1" "$2"
  ) >/dev/null 2>&1 || :
}
status() {
  local clock now stamp line bytes
  clock=$(date '+%s|%Y-%m-%d %H:%M:%S' 2>/dev/null) || clock="$RUN_START|"
  now=${clock%%|*}
  stamp=${clock#*|}
  case "$now" in ''|*[!0-9]*) now=$RUN_START; stamp= ;; esac
  line="${stamp:+$stamp }[mervlan-lean] $1 elapsed=$((now-RUN_START))s ${2:-}"
  printf '%s\n' "$line" >&2
  [ -z "${4:-}" ] || repair_web_progress "$1" "$4"
  if [ "${3:-}" = handoff-failure ]; then
    safe_chain "${REPAIR_VLAN_LOG%/*}" &&
      repair_log_append "$REPAIR_VLAN_LOG" "$line" ||
      logger -t mervlan "$line" || :
  elif [ "$UPDATE_LOG_READY" -eq 1 ]; then
    local sink_failed=0
    repair_log_append "$REPAIR_VLAN_LOG" "$line" || sink_failed=1
    case "$1" in
      PREFLIGHT) ;;
      BACKUP) repair_log_append "$REPAIR_CLI_LOG" "${line%% originalBytes=*}" || sink_failed=1 ;;
      *) repair_log_append "$REPAIR_CLI_LOG" "$line" || sink_failed=1 ;;
    esac
    if [ "$sink_failed" -eq 1 ]; then
      printf '%s\n' '[mervlan-lean] Repair log sink failed; status recorded on stderr' >&2
      logger -t mervlan "Repair log sink failed: $line" || :
    fi
  elif [ -n "$REPAIR_LOG_PREFIX" ]; then
    # The file spans bootstrap exec, so check the existing byte count.
    bytes=$(wc -c <"$REPAIR_LOG_PREFIX" 2>/dev/null) || bytes=65537
    if [ "$((bytes + ${#line} + 1))" -gt 65536 ] ||
       ! repair_log_append "$REPAIR_LOG_PREFIX" "$line"; then
      REPAIR_LOG_CAPTURE_FAILED=1
      printf '%s\n' '[mervlan-lean] Repair log capture failed: private transcript unavailable or exceeds 64 KiB' >&2
      logger -t mervlan "$line" || :
    fi
  fi
  return 0
}

repair_log_append() {
  [ ! -L "$1" ] && { [ ! -e "$1" ] || [ -f "$1" ]; } &&
    { printf '%s\n' "$2" >>"$1"; } 2>/dev/null
}
stop() { status ERROR "$*"; exit 1; }
stop_log_handoff() { status ERROR "$*" handoff-failure; exit 1; }
exists() { [ -e "$1" ] || [ -L "$1" ]; }
path_present() { exists "$1"; }
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
path_regular() { regular "$1"; }
# No symlinked ancestor or malformed filesystem path is trusted.
safe_chain() {
  case "$1" in /*) ;; *) return 1 ;; esac
  case "$1" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  rest=${1#/}; part=/
  while [ -n "$rest" ]; do
    case "$rest" in */*) component=${rest%%/*}; rest=${rest#*/} ;; *) component=$rest; rest= ;; esac
    [ -n "$component" ] || return 1
    part="$part$component"
    if exists "$part"; then
      [ ! -L "$part" ] && [ -d "$part" ] && [ -x "$part" ] || return 1
    fi
    part="$part/"
  done
}
# Parents for the allowlisted cohort can be created, but never via symlinks.
ensure_dir() {
  safe_chain "$1" || return 1
  rest=${1#/}; part=/
  while [ -n "$rest" ]; do
    case "$rest" in */*) component=${rest%%/*}; rest=${rest#*/} ;; *) component=$rest; rest= ;; esac
    part="$part$component"
    if ! exists "$part"; then mkdir "$part" || return 1; fi
    [ -d "$part" ] && [ ! -L "$part" ] || return 1
    part="$part/"
  done
}
valid_rel() {
  case "$1" in ''|/*|*..*|*//*|*' '*|*'\t'*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  case "$1" in .|./*|*/.|*/./*|*/..) return 1 ;; esac
}
valid_ref() {
  REF="${1:-}"
  [ "${#REF}" -eq 40 ] || return 1
  case "$REF" in *[!0123456789abcdef]*) return 1 ;; esac
  return 0
}
# Accept a deliberately small, URL-safe subset of Git ref names.
parse_source() {
  [ "$#" -ge 1 ] || return 1
  if [ "$1" = local ]; then
    [ "$#" -eq 2 ] || return 1
    LOCAL_ARCHIVE=$2
    case "$LOCAL_ARCHIVE" in /*) ;; *) return 1 ;; esac
    [ "${#LOCAL_ARCHIVE}" -le 1024 ] || return 1
    _ps_parent=${LOCAL_ARCHIVE%/*}; [ -n "$_ps_parent" ] || _ps_parent=/
    safe_chain "$_ps_parent" && regular "$LOCAL_ARCHIVE" || return 1
    _ps_bytes=$(wc -c <"$LOCAL_ARCHIVE") || return 1
    case "$_ps_bytes" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_ps_bytes" -gt 0 ] && [ "$_ps_bytes" -le 8388608 ] || return 1
    SOURCE_KIND=local
    return 0
  fi
  [ "$#" -eq 1 ] || return 1
  if valid_ref "$1"; then SOURCE_KIND=commit; SOURCE_ID=$REF; return 0; fi
  case "$1" in *[!A-Za-z0-9_./-]*|'') return 1 ;; esac
  if [ "${#1}" -ge 4 ]; then
    case "$1" in *[!0-9a-fA-F]*) : ;; *) return 1 ;; esac
  fi
  case "$1" in
    refs/heads/*|refs/tags/*) SOURCE_NAME=$1 ;;
    refs/*|*[!A-Za-z0-9_./-]*|'') return 1 ;;
    *) SOURCE_NAME=refs/heads/$1 ;;
  esac
  _ps_name=${SOURCE_NAME#refs/heads/}; _ps_name=${_ps_name#refs/tags/}
  [ "${#_ps_name}" -le 200 ] || return 1
  case "$_ps_name" in ''|-*|/*|*/|.*|*/.*|*..*|*//*|*.lock|*.lock/*|*.) return 1 ;; esac
  SOURCE_KIND=commit
}
# The allowlist is compiled into the trusted standalone engine, not loaded
# from potentially broken installed files or an untrusted source manifest.
write_contract() {
  cat >"$WORK/expected.manifest" <<'CONTRACT'
format=2
cohort=control-plane
0644 changelog.txt
0644 mervlan.asp
0644 www/index.html
0755 functions/collect_clients.sh
0755 functions/collect_local_clients.sh
0755 functions/device_support_mapper.sh
0755 functions/dropbear_sshkey_gen.sh
0755 functions/execute_nodes.sh
0755 functions/heal_event.sh
0755 functions/hw_probe.sh
0755 functions/mac_client_meta.sh
0755 functions/mac_refresh.sh
0755 functions/mervlan_backup.sh
0755 functions/mervlan_boot.sh
0755 functions/mervlan_boot_wrap.sh
0755 functions/mervlan_manager.sh
0755 functions/mervlan_node_runner.sh
0755 functions/mervlan_recover.sh
0755 functions/mervlan_trunk.sh
0755 functions/mervlan_wan.sh
0755 functions/post_apply_worker.sh
0755 functions/save_settings.sh
0755 functions/settings_reconcile.sh
0755 functions/service-event-handler.sh
0755 functions/ssh_hostkey_probe.sh
0755 functions/ssh_trust_action.sh
0755 functions/sync_nodes.sh
0755 functions/update_mervlan.sh
0644 functions/update_mervlan_repair.manifest
0755 functions/update_mervlan_repair.sh
0755 install.sh
0644 settings/lib_action_ack.sh
0644 settings/lib_action_lock.sh
0644 settings/lib_action_progress.sh
0644 settings/lib_action_runtime.sh
0644 settings/lib_br0_guard.sh
0644 settings/lib_debug.sh
0644 settings/lib_identity.sh
0644 settings/lib_json.sh
0644 settings/lib_maintenance_recovery.sh
0644 settings/lib_backup_state.sh
0644 settings/lib_mervqt.sh
0644 settings/lib_node_jobs.sh
0644 settings/lib_node_reconcile.sh
0644 settings/lib_settings_reconcile.sh
0644 settings/lib_owner_lock.sh
0644 settings/lib_progress.sh
0644 settings/lib_radio.sh
0644 settings/lib_ssh.sh
0644 settings/lib_ssh_trust.sh
0644 settings/lib_ssid_filter.sh
0644 settings/lib_stp.sh
0644 settings/lib_update_state.sh
0644 settings/log_settings.sh
0644 settings/mac_shield_snapshot.sh
0644 settings/var_settings.sh
0644 templates/mervlan_templates.sh
0755 uninstall.sh
CONTRACT
  sed '1,2d' "$WORK/expected.manifest" >"$COHORT"
}
# Read the kernel identity in the current shell so a scan does not fork for
# each stat probe. The command field may itself contain spaces and parentheses.
proc_identity() {
  local pid="$1" stat="$2/$1/stat" line after IFS=' '
  PROC_START= PROC_STATE=
  case "$pid" in [1-9]*) ;; *) return 1 ;; esac
  case "$pid" in *[!0-9]*) return 1 ;; esac
  regular "$stat" && IFS= read -r line 2>/dev/null <"$stat" || return 1
  case "$line" in "$pid ("*") "*) after=${line##*) } ;; *) return 1 ;; esac
  case "$after" in [RSDZTWtXxKPI]' '*) ;; *) return 1 ;; esac
  PROC_STATE=${after%% *}
  after=${after#* }
  case "$after" in *[!0-9\ -]*) return 1 ;; esac
  set -- $after
  case "${19:-}" in ''|*[!0-9]*) return 1 ;; esac
  case "${19}" in *[1-9]*) ;; *) return 1 ;; esac
  PROC_START=${19}
}
proc_start() (
  proc_identity "$1" "${2:-/proc}" && printf '%s\n' "$PROC_START"
)
owner_fields_read() {
  _ofr_file="$1"; OWNER_PID= OWNER_START= OWNER_NONCE= OWNER_CREATED= OWNER_HEARTBEAT=
  [ ! -L "$_ofr_file" ] && [ -f "$_ofr_file" ] && [ -r "$_ofr_file" ] || return 1
  _ofr_size=$(wc -c <"$_ofr_file" 2>/dev/null) || return 1
  _ofr_size=${_ofr_size#"${_ofr_size%%[! ]*}"}
  case "$_ofr_size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$_ofr_size" -gt 0 ] && [ "$_ofr_size" -le 512 ] || return 1
  LC_ALL=C grep -q '[^ -~]' "$_ofr_file" 2>/dev/null && return 1
  _ofr_n=0
  while IFS= read -r _ofr_line || [ -n "$_ofr_line" ]; do
    _ofr_n=$((_ofr_n + 1)); [ "$_ofr_n" -le 5 ] || return 1
    case "$_ofr_line" in
      pid=*) [ -z "$OWNER_PID" ] || return 1; OWNER_PID=${_ofr_line#pid=} ;;
      proc_start_time=*) [ -z "$OWNER_START" ] || return 1; OWNER_START=${_ofr_line#proc_start_time=} ;;
      owner_nonce=*) [ -z "$OWNER_NONCE" ] || return 1; OWNER_NONCE=${_ofr_line#owner_nonce=} ;;
      created=*) [ -z "$OWNER_CREATED" ] || return 1; OWNER_CREATED=${_ofr_line#created=} ;;
      heartbeat=*) [ -z "$OWNER_HEARTBEAT" ] || return 1; OWNER_HEARTBEAT=${_ofr_line#heartbeat=} ;;
      *) return 1 ;;
    esac
  done <"$_ofr_file"
  [ "$_ofr_n" -eq 5 ] || return 1
  case "$OWNER_PID:$OWNER_START:$OWNER_CREATED:$OWNER_HEARTBEAT" in *[!0-9:]*) return 1 ;; esac
  case "$OWNER_PID:$OWNER_START:$OWNER_CREATED:$OWNER_HEARTBEAT" in *::*|:*|*:) return 1 ;; esac
  for _ofr_num in "$OWNER_PID" "$OWNER_START" "$OWNER_CREATED" "$OWNER_HEARTBEAT"; do
    case "$_ofr_num" in *[1-9]*) : ;; *) return 1 ;; esac
  done
  case "$OWNER_NONCE" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
  [ "${#OWNER_NONCE}" -le 160 ] || return 1
  return 0
}
owner_record_matches() {
  _otm_lock="$1" _otm_pid="$2" _otm_start="$3" _otm_nonce="$4"
  [ ! -L "$_otm_lock" ] && [ -d "$_otm_lock" ] || return 1
  owner_fields_read "$_otm_lock/owner" || return 1
  [ "$OWNER_PID" = "$_otm_pid" ] && [ "$OWNER_START" = "$_otm_start" ] &&
    [ "$OWNER_NONCE" = "$_otm_nonce" ]
}
owner_tuple_matches() {
  owner_record_matches "$@" || return 1
  [ "$(proc_start "$OWNER_PID" "$MERV_REPAIR_OWNER_PROC_ROOT" 2>/dev/null)" = "$OWNER_START" ] &&
    kill -0 "$OWNER_PID" 2>/dev/null
}
lock_owner_state() {
  _los_lock="$1"
  [ ! -L "$_los_lock" ] && [ -d "$_los_lock" ] || return 1
  # The canonical v2 owner file is authoritative. Compatibility sidecars may
  # be absent or stale; they must not override a valid owner identity.
  owner_fields_read "$_los_lock/owner" || return 1
  _los_pid=$OWNER_PID _los_start=$OWNER_START
  _los_actual=$(proc_start "$_los_pid" "$MERV_REPAIR_OWNER_PROC_ROOT" 2>/dev/null)
  if [ -n "$_los_actual" ]; then
    [ "$_los_actual" = "$_los_start" ] || { LOCK_OWNER_STATE=reused; return 0; }
    kill -0 "$_los_pid" 2>/dev/null && LOCK_OWNER_STATE=live || LOCK_OWNER_STATE=unknown
    return 0
  fi
  if exists "$MERV_REPAIR_OWNER_PROC_ROOT/$_los_pid/stat" || kill -0 "$_los_pid" 2>/dev/null; then
    LOCK_OWNER_STATE=unknown
  else
    LOCK_OWNER_STATE=dead
  fi
  return 0
}
lock_quarantine_dead() {
  _lqd_lock="$1"
  lock_owner_state "$_lqd_lock" || return 1
  case "$LOCK_OWNER_STATE" in dead|reused) ;; *) return 1 ;; esac
  _lqd_state=$LOCK_OWNER_STATE _lqd_pid=$OWNER_PID _lqd_start=$OWNER_START
  _lqd_nonce=$OWNER_NONCE _lqd_created=$OWNER_CREATED _lqd_heartbeat=$OWNER_HEARTBEAT
  _lqd_parent=${_lqd_lock%/*} _lqd_base=${_lqd_lock##*/}
  LOCK_SEQ=$((LOCK_SEQ + 1))
  _lqd_quarantine="$_lqd_parent/.$_lqd_base.repair-stale.$$.$LOCK_SEQ"
  safe_chain "$_lqd_quarantine" && ! exists "$_lqd_quarantine" || return 1
  # The sibling rename preserves stale evidence. Recheck the exact owner and
  # process generation before and after moving it; ambiguity remains a refusal.
  lock_owner_state "$_lqd_lock" || return 1
  [ "$LOCK_OWNER_STATE" = "$_lqd_state" ] && [ "$OWNER_PID" = "$_lqd_pid" ] &&
    [ "$OWNER_START" = "$_lqd_start" ] && [ "$OWNER_NONCE" = "$_lqd_nonce" ] &&
    [ "$OWNER_CREATED" = "$_lqd_created" ] && [ "$OWNER_HEARTBEAT" = "$_lqd_heartbeat" ] || return 1
  mv "$_lqd_lock" "$_lqd_quarantine" 2>/dev/null || return 1
  if lock_owner_state "$_lqd_quarantine" &&
     { [ "$LOCK_OWNER_STATE" = dead ] || [ "$LOCK_OWNER_STATE" = reused ]; } &&
     [ "$OWNER_PID" = "$_lqd_pid" ] && [ "$OWNER_START" = "$_lqd_start" ] &&
     [ "$OWNER_NONCE" = "$_lqd_nonce" ] && [ "$OWNER_CREATED" = "$_lqd_created" ] &&
     [ "$OWNER_HEARTBEAT" = "$_lqd_heartbeat" ]; then
    return 0
  fi
  if ! exists "$_lqd_lock"; then mv "$_lqd_quarantine" "$_lqd_lock" 2>/dev/null || :; fi
  return 1
}
action_parent_check() {
  ACTION_PARENT=0
  if [ "${MERV_ACTION_LOCK_PARENT_HELD:-0}" != 1 ]; then
    case "${MERV_ACTION_LOCK_PARENT_PID:-}:${MERV_ACTION_LOCK_PARENT_START:-}:${MERV_ACTION_LOCK_PARENT_NONCE:-}" in
      ::) return 0 ;;
      *) return 1 ;;
    esac
  fi
  case "${MERV_ACTION_LOCK_PARENT_PID:-}:${MERV_ACTION_LOCK_PARENT_START:-}" in
    *[!0-9:]*|:*|*:) return 1 ;; esac
  case "${MERV_ACTION_LOCK_PARENT_NONCE:-}" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
  ACTION_PARENT_PID=$MERV_ACTION_LOCK_PARENT_PID
  ACTION_PARENT_START=$MERV_ACTION_LOCK_PARENT_START
  ACTION_PARENT_NONCE=$MERV_ACTION_LOCK_PARENT_NONCE
  _ap_lock="${MERV_ACTION_LOCK_PATH:-$MERV_REPAIR_ACTION_LOCK}"
  [ "$_ap_lock" = "$MERV_REPAIR_ACTION_LOCK" ] || return 1
  owner_tuple_matches "$_ap_lock" "$ACTION_PARENT_PID" "$ACTION_PARENT_START" "$ACTION_PARENT_NONCE" || return 1
  ACTION_PARENT=1
  return 0
}
write_lock_value() {
  _wlv_dir="$1" _wlv_name="$2" _wlv_value="$3"
  LOCK_SEQ=$((LOCK_SEQ + 1))
  _wlv_tmp="$_wlv_dir/.$_wlv_name.tmp.$$.$LOCK_SEQ"
  (umask 077; printf '%s\n' "$_wlv_value" >"$_wlv_tmp") 2>/dev/null || return 1
  chmod 600 "$_wlv_tmp" 2>/dev/null && mv -f "$_wlv_tmp" "$_wlv_dir/$_wlv_name" 2>/dev/null || {
    rm -f "$_wlv_tmp" 2>/dev/null || :
    return 1
  }
  return 0
}
# Keep this sibling guard compatible with lib_owner_lock.sh and Recovery.
# Never reclaim a guard left by an interrupted mutation.
repair_lock_mutate() {
  local guard="$1.mutation" wait="$2" rc=0
  shift 2
  if ! mkdir "$guard" 2>/dev/null; then
    if [ "$wait" != 1 ] || [ -L "$guard" ] || [ ! -d "$guard" ]; then
      LOCK_ACQUIRE_REASON=lock_mutation_guard_unavailable
      return 1
    fi
    sleep 1
    mkdir "$guard" 2>/dev/null || { LOCK_ACQUIRE_REASON=lock_mutation_guard_unavailable; return 1; }
  fi
  "$@" || rc=$?
  rmdir "$guard" 2>/dev/null || { LOCK_ACQUIRE_REASON=lock_mutation_guard_retained; return 1; }
  return "$rc"
}

lock_acquire_one() {
  _lao_lock="$1"
  LOCK_ACQUIRE_REASON=
  case "$_lao_lock" in
    */|*/.|*/./*|*..*|*[!A-Za-z0-9_./-]*) LOCK_ACQUIRE_REASON=unsafe_lock_path; return 1 ;;
  esac
  safe_chain "${_lao_lock%/*}" || { LOCK_ACQUIRE_REASON=unsafe_lock_path; return 1; }
  ensure_dir "${_lao_lock%/*}" || { LOCK_ACQUIRE_REASON=lock_parent_unavailable; return 1; }
  repair_lock_mutate "$_lao_lock" 0 lock_acquire_one_locked "$@"
}

lock_acquire_one_locked() {
  _lao_lock="$1" _lao_nonce="$2"
  _lao_attempt=0
  while ! mkdir "$_lao_lock" 2>/dev/null; do
    if ! exists "$_lao_lock"; then
      LOCK_ACQUIRE_REASON=lock_create_failed
      return 1
    fi
    [ ! -L "$_lao_lock" ] && [ -d "$_lao_lock" ] || {
      LOCK_ACQUIRE_REASON=lock_object_unsafe
      return 1
    }
    if ! lock_owner_state "$_lao_lock"; then
      if [ -L "$_lao_lock/owner" ] || { exists "$_lao_lock/owner" && [ ! -f "$_lao_lock/owner" ]; }; then
        LOCK_ACQUIRE_REASON=owner_object_unsafe
      elif exists "$_lao_lock/owner" && [ ! -r "$_lao_lock/owner" ]; then
        LOCK_ACQUIRE_REASON=owner_record_unreadable
      elif exists "$_lao_lock/owner"; then
        LOCK_ACQUIRE_REASON=owner_record_invalid
      else
        LOCK_ACQUIRE_REASON=owner_record_incomplete
      fi
      return 1
    fi
    case "$LOCK_OWNER_STATE" in
      dead|reused)
        lock_quarantine_dead "$_lao_lock" || { LOCK_ACQUIRE_REASON=stale_lock_quarantine_failed; return 1; }
        ;;
      live) LOCK_ACQUIRE_REASON=live_owner; return 1 ;;
      *) LOCK_ACQUIRE_REASON=owner_liveness_unknown; return 1 ;;
    esac
    _lao_attempt=$((_lao_attempt + 1))
    [ "$_lao_attempt" -lt 8 ] || { LOCK_ACQUIRE_REASON=stale_lock_retry_limit; return 1; }
  done
  chmod 700 "$_lao_lock" 2>/dev/null || {
    LOCK_ACQUIRE_REASON=lock_directory_mode_failed
    rmdir "$_lao_lock" 2>/dev/null || :
    return 1
  }
  for _lao_field in pid proc_start_time owner_nonce created heartbeat; do
    case "$_lao_field" in
      pid) _lao_value=$$ ;;
      proc_start_time) _lao_value=$LOCK_START ;;
      owner_nonce) _lao_value=$_lao_nonce ;;
      created|heartbeat) _lao_value=$LOCK_CREATED ;;
    esac
    write_lock_value "$_lao_lock" "$_lao_field" "$_lao_value" || {
      rm -f "$_lao_lock/pid" "$_lao_lock/proc_start_time" "$_lao_lock/owner_nonce" \
        "$_lao_lock/created" "$_lao_lock/heartbeat" 2>/dev/null || :
      rmdir "$_lao_lock" 2>/dev/null || :
      LOCK_ACQUIRE_REASON=compatibility_record_write_failed
      return 1
    }
  done
  _lao_tmp="$_lao_lock/.owner.tmp.$$.$LOCK_SEQ"
  (umask 077
    printf 'pid=%s\nproc_start_time=%s\nowner_nonce=%s\ncreated=%s\nheartbeat=%s\n' \
      "$$" "$LOCK_START" "$_lao_nonce" "$LOCK_CREATED" "$LOCK_CREATED" >"$_lao_tmp"
  ) 2>/dev/null || {
    rm -f "$_lao_tmp" 2>/dev/null || :
    LOCK_ACQUIRE_REASON=owner_record_write_failed
    return 1
  }
  chmod 600 "$_lao_tmp" 2>/dev/null && mv -f "$_lao_tmp" "$_lao_lock/owner" 2>/dev/null || {
    rm -f "$_lao_tmp" "$_lao_lock/pid" "$_lao_lock/proc_start_time" \
      "$_lao_lock/owner_nonce" "$_lao_lock/created" "$_lao_lock/heartbeat" 2>/dev/null || :
    rmdir "$_lao_lock" 2>/dev/null || :
    LOCK_ACQUIRE_REASON=owner_record_publish_failed
    return 1
  }
  if ! owner_tuple_matches "$_lao_lock" "$$" "$LOCK_START" "$_lao_nonce"; then
    LOCK_ACQUIRE_REASON=self_owner_verification_failed
    return 1
  fi
  return 0
}
lock_release_one() {
  # The release paths use the same validated paths as acquisition.
  repair_lock_mutate "$1" 1 lock_release_one_locked "$@"
}
lock_release_one_locked() {
  _lro_lock="$1" _lro_nonce="$2"
  owner_tuple_matches "$_lro_lock" "$$" "$LOCK_START" "$_lro_nonce" || return 1
  _lro_restore="$_lro_lock.owner.restore.$$.$LOCK_SEQ"
  exists "$_lro_restore" && return 1
  cp "$_lro_lock/owner" "$_lro_restore" && chmod 600 "$_lro_restore" || return 1
  rm -f "$_lro_lock/owner" "$_lro_lock/pid" "$_lro_lock/proc_start_time" \
    "$_lro_lock/owner_nonce" "$_lro_lock/created" "$_lro_lock/heartbeat" || {
      mv -f "$_lro_restore" "$_lro_lock/owner" 2>/dev/null || :
      return 1
    }
  if ! rmdir "$_lro_lock"; then
    if [ -d "$_lro_lock" ] && [ ! -L "$_lro_lock" ] && ! exists "$_lro_lock/owner"; then
      mv -f "$_lro_restore" "$_lro_lock/owner" 2>/dev/null || return 1
    else
      rm -f "$_lro_restore" 2>/dev/null || :
    fi
    return 1
  fi
  rm -f "$_lro_restore" 2>/dev/null || :
}
standalone_state_absent() {
  local path="$1" parent entries newline='
'
  ! exists "$path" || return 1
  parent=${path%/*}
  [ -n "$parent" ] || parent=/
  if [ "$parent" != / ] && ! exists "$parent"; then
    standalone_state_absent "$parent"
    return $?
  fi
  [ ! -L "$parent" ] && [ -d "$parent" ] && [ -r "$parent" ] && [ -x "$parent" ] || return 1
  entries=$(LC_ALL=C ls -a "$parent" 2>/dev/null) || return 1
  case "$newline$entries$newline" in *"$newline${path##*/}$newline"*) return 1 ;; esac
  ! exists "$path"
}

standalone_update_fence_clear() {
  local state="${MERV_BASE%/*}/mervlan_state" journal quiesce bytes paths path
  journal=$state/update.journal quiesce=$state/update.quiesce
  safe_chain "$state" || return 1
  if ! exists "$state"; then standalone_state_absent "$state"; return $?; fi
  [ -r "$state" ] && [ -x "$state" ] || return 1
  standalone_state_absent "$quiesce" || return 1
  standalone_state_absent "$journal" && return 0
  # Keep the emergency engine independent of installed shell code. Accept
  # only the ordinary writer's terminal record with no active safety state.
  regular "$journal" && [ -r "$journal" ] || return 1
  bytes=$(wc -c <"$journal") || return 1
  [ "$bytes" -gt 0 ] && [ "$bytes" -le 16384 ] &&
    [ "$(tr -d '\000' <"$journal" | wc -c)" = "$bytes" ] &&
    [ "$(wc -l <"$journal" | tr -d ' \t\r\n\v\f')" = 19 ] || return 1
  paths=$(LC_ALL=C awk '
    BEGIN {
      n = split("format run_id phase ref boot_enabled backup_ready quiesced activation_started nodes_touched detail tmp_base archive_path stage_path original_path jffs_stage_path jffs_old_path old_version new_version updated_epoch", keys, " ")
      for (i = 1; i <= n; i++) allowed[keys[i]] = 1
    }
    {
      eq = index($0, "=")
      key = substr($0, 1, eq - 1)
      value = substr($0, eq + 1)
      transaction_path = key ~ /^(stage_path|original_path|jffs_stage_path|jffs_old_path)$/
      if (!eq || !(key in allowed) || seen[key]++ ||
          (value !~ /^[A-Za-z0-9_.:\/-]+$/ && !(transaction_path && value == ""))) exit 1
      if ((key == "format" && value != "1") ||
          (key == "phase" && value != "completed") ||
          (key ~ /^(quiesced|activation_started)$/ && value != "0") ||
          (key ~ /^(boot_enabled|backup_ready|nodes_touched)$/ && value !~ /^[01]$/) ||
          (key == "updated_epoch" && value !~ /^[0-9]+$/)) exit 1
      if (transaction_path && value != "" && value != "none") print value
    }
    END { if (NR != n) exit 1 }
  ' "$journal") || return 1
  [ -n "$paths" ] || return 0
  # The completed marker cannot authorize Repair over residual Update trees.
  while IFS= read -r path; do
    safe_chain "$path" && standalone_state_absent "$path" || return 1
  done <<REPAIR_UPDATE_PATHS
$paths
REPAIR_UPDATE_PATHS
}

owner_ok() {
  OWNER_CHECK_FAILURE=
  standalone_update_fence_clear || { OWNER_CHECK_FAILURE=combined_update_recovery; return 1; }
  # The running shell cannot change generation during this check. Each
  # self-owned record must still match that identity and its own nonce.
  [ "$(proc_start "$$" "$MERV_REPAIR_OWNER_PROC_ROOT" 2>/dev/null)" = "$LOCK_START" ] || {
    OWNER_CHECK_FAILURE=proc_identity_invalid
    return 1
  }
  if [ "$ACTION_PARENT" -eq 1 ]; then
    owner_tuple_matches "$MERV_REPAIR_ACTION_LOCK" "$ACTION_PARENT_PID" "$ACTION_PARENT_START" "$ACTION_PARENT_NONCE" || {
      OWNER_CHECK_FAILURE=parent_action_owner_invalid
      return 1
    }
  elif [ "$ACTION_LOCKED" -eq 1 ]; then
    owner_record_matches "$MERV_REPAIR_ACTION_LOCK" "$$" "$LOCK_START" "$ACTION_NONCE" || {
      OWNER_CHECK_FAILURE=action_owner_invalid
      return 1
    }
  else
    OWNER_CHECK_FAILURE=action_lock_not_owned
    return 1
  fi
  [ "$MAINTENANCE_LOCKED" -eq 1 ] || { OWNER_CHECK_FAILURE=maintenance_lock_not_owned; return 1; }
  owner_record_matches "$MERV_REPAIR_LOCK" "$$" "$LOCK_START" "$MAINTENANCE_NONCE" || {
    OWNER_CHECK_FAILURE=maintenance_owner_invalid
    return 1
  }
  [ "$MANAGER_LOCKED" -eq 1 ] || { OWNER_CHECK_FAILURE=manager_lock_not_owned; return 1; }
  owner_record_matches "$MERV_REPAIR_MANAGER_LOCK" "$$" "$LOCK_START" "$MANAGER_NONCE" || {
    OWNER_CHECK_FAILURE=manager_owner_invalid
    return 1
  }
  return 0
}
admission_lock_failure() {
  if [ "$LOCK_ACQUIRE_REASON" = live_owner ]; then
    ADMISSION_BUSY_LOCK=$1
  else
    status ADMISSION "lock=$1 reason=$LOCK_ACQUIRE_REASON"
  fi
  return 1
}
# Kernel uptime is monotonic across wall-clock adjustments. Whole seconds are
# sufficient for the admission budget and fit target shell arithmetic.
admission_clock() {
  local uptime unused
  IFS=' ' read -r uptime unused </proc/uptime || return 1
  admission_now=${uptime%%.*}
  case "$admission_now" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
  [ "${#admission_now}" -le 9 ]
}
admission_time_left() {
  admission_clock && [ "$admission_now" -ge "$admission_start" ] || {
    status ADMISSION 'reason=clock_invalid'
    return 1
  }
  [ "$admission_now" -lt "$admission_deadline" ] || {
    status ADMISSION "reason=timeout admission_elapsed=$((admission_now-admission_start))s blocker=(${blocker:-none})"
    return 1
  }
}

# The same canonical v2 records used by ordinary Update. Never take or
# reclaim these runtime locks. Manager is checked with the admission owners.
admission_owners() {
  local lock parent
  for lock do
    parent=${lock%/*}
    if safe_chain "$parent" && { ! exists "$parent" || [ -r "$parent" ]; }; then
      exists "$lock" || continue
      if lock_owner_state "$lock"; then
        case "$LOCK_OWNER_STATE" in
          dead|reused) continue ;;
          live) blocker="lock=${lock##*/} reason=live_owner pid=$OWNER_PID"; continue ;;
        esac
      fi
      # Normal release may remove the record during the read.
      exists "$lock" || continue
    fi
    status ADMISSION "lock=${lock##*/} reason=owner_record_invalid"
    return 1
  done
}
abandoned_boot_handoff() {
  local path="$1" line run epoch pid size
  regular "$path" && [ -r "$path" ] || return 1
  size=$(wc -c <"$path") && [ "$size" -ge 67 ] && [ "$size" -le 128 ] || return 1
  IFS= read -r line <"$path" || return 1
  case "$line" in parent_run_id=boot-*-*) ;; *) return 1 ;; esac
  run=${line#parent_run_id=boot-}
  epoch=${run%-*} pid=${run##*-}
  case "$epoch" in ''|*[!0-9]*) return 1 ;; esac
  case "$pid" in ''|0*|*[!0-9]*) return 1 ;; esac
  printf 'parent_run_id=boot-%s-%s\nhandoff_id=pending\nwatchdog_state=abandoned\n' "$epoch" "$pid" |
    cmp -s - "$path"
}
retained_dhcp_failsafe() (
  local dir="$1" path field value owner run epoch suffix size
  local fields='owner_type run_id phase reason created_epoch owner_token_reference failed_interfaces expected_bridges observed_bridges missing_rules asus_work suggested_action ready'
  [ ! -L "$dir" ] && [ -d "$dir" ] && [ -r "$dir" ] && [ -x "$dir" ] || return 1
  case "${dir##*/}" in .*|*.pending|*[!A-Za-z0-9._-]*) return 1 ;; esac
  for path in "$dir"/* "$dir"/.[!.]* "$dir"/..?*; do
    exists "$path" || continue
    case " $fields " in *" ${path##*/} "*) ;; *) return 1 ;; esac
  done
  for field in $fields; do
    path="$dir/$field"
    regular "$path" && [ -r "$path" ] && size=$(wc -c <"$path") &&
      [ "$size" -le 4096 ] && IFS= read -r value <"$path" &&
      printf '%s\n' "$value" | cmp -s - "$path" || return 1
    case "$value" in ''|*[![:print:]]*) return 1 ;; esac
    case "$field" in
      owner_type)
        case "$value" in manager|heal|boot-watchdog|recovery) owner=$value ;; *) return 1 ;; esac ;;
      phase) case "$value" in mutating|handoff_wait) ;; *) return 1 ;; esac ;;
      run_id|reason|owner_token_reference)
        case "$value" in .|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
        if [ "$field" = run_id ]; then run=$value; fi ;;
      created_epoch) case "$value" in *[!0-9]*) return 1 ;; *) epoch=$value ;; esac ;;
      ready) [ "$value" = 1 ] || return 1 ;;
    esac
  done
  suffix="${dir##*/}"
  case "$suffix" in "$owner-$run-$epoch-"*) ;; *) return 1 ;; esac
  suffix=${suffix#"$owner-$run-$epoch-"}
  case "${suffix%%-*}" in ''|0*|*[!0-9]*) return 1 ;; esac
  case "$suffix" in
    *-*)
      suffix=${suffix#*-}
      case "$suffix" in
        *[!0-9.]*|.*|*.|*..*|*.*.*.*.*) return 1 ;;
        *.*.*.*) ;;
        *) return 1 ;;
      esac ;;
  esac
)
retained_dhcp_pending() (
  local path="$1" reason epoch source size
  regular "$path" && [ -r "$path" ] && size=$(wc -c <"$path") &&
    [ "$size" -le 4096 ] || return 1
  { IFS= read -r reason && IFS= read -r epoch && IFS= read -r source; } <"$path" || return 1
  case "$reason" in reason=*) reason=${reason#reason=} ;; *) return 1 ;; esac
  case "$reason" in ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
  case "$epoch" in requested_epoch=*) epoch=${epoch#requested_epoch=} ;; *) return 1 ;; esac
  case "$epoch" in ''|*[!0-9]*) return 1 ;; esac
  [ "$source" = source=dhcp-hold-reconcile ] &&
    printf 'reason=%s\nrequested_epoch=%s\nsource=dhcp-hold-reconcile\n' "$reason" "$epoch" |
      cmp -s - "$path"
)
retained_dhcp_clear_for_restore() {
  local hold="$1" path
  # This is read-only recognition of independently published evidence.
  # An owner, handoff, or unfinished publication still needs runtime settlement.
  for path in "$hold"/handoffs/* "$hold"/handoffs/.[!.]* "$hold"/handoffs/..?*; do
    if exists "$path"; then return 1; fi
  done
  for path in "$hold"/* "$hold"/.[!.]* "$hold"/..?*; do
    exists "$path" || continue
    case "${path##*/}" in
      owners|intents|failsafe|handoffs|faults) [ -d "$path" ] && [ ! -L "$path" ] || return 1 ;;
      recovery.pending) retained_dhcp_pending "$path" || return 1 ;;
      *) return 1 ;;
    esac
  done
  for path in "$hold"/failsafe/* "$hold"/failsafe/.[!.]* "$hold"/failsafe/..?*; do
    exists "$path" || continue
    retained_dhcp_failsafe "$path" || return 1
  done
}
admission_runtime_owners() {
  local runtime="$MERV_REPAIR_LEGACY_LOCK_ROOT" path hold="$MERV_REPAIR_LEGACY_LOCK_ROOT/dhcp_hold"
  admission_owners "$runtime/vlan_event.lock" "$runtime/observation/worker.lock" \
    "$runtime/mac_snapshot.lock" "$runtime/merv_boot_shield.transient.lock" || return 1
  [ -z "$blocker" ] || return 0
  # Standalone Recovery cannot source an installed DHCP or boot library.
  # Check the canonical hold publications without changing or retiring them.
  for path in "$runtime" "$hold" "$hold/owners" "$hold/failsafe" "$hold/intents" "$hold/handoffs"; do
    if ! safe_chain "$path" || { exists "$path" && [ ! -r "$path" ]; }; then
      status ADMISSION "guard=${path##*/} reason=guard_state_unverifiable"
      return 1
    fi
  done
  for path in "$runtime/merv_boot_shield.active" "$runtime/merv_boot_shield.ready" \
    "$runtime/merv_boot_shield.pid" "$runtime/merv_boot_shield.pid.start" \
    "$runtime/merv_dhcp_hold.active" "$runtime"/merv_dhcp_hold.active.tmp.* \
    "$hold/state.lock" "$hold"/.recovery.pending.tmp.* \
    "$hold"/owners/* "$hold"/owners/.[!.]* "$hold"/owners/..?* \
    "$hold"/intents/* "$hold"/intents/.[!.]* "$hold"/intents/..?*; do
    if exists "$path"; then
      blocker='reason=boot_or_dhcp_protection_active'
      return 0
    fi
  done
  for path in "$hold/recovery.pending" "$hold"/failsafe/* "$hold"/failsafe/.[!.]* "$hold"/failsafe/..?*; do
    exists "$path" || continue
    if [ "${1:-}" != restore ] || ! retained_dhcp_clear_for_restore "$hold"; then
      blocker='reason=boot_or_dhcp_protection_active'
      return 0
    fi
    break
  done
  path="$runtime/merv_boot_shield.handoff"
  if exists "$path"; then
    # Match the existing retirement contract. Only cold restoration can
    # proceed with this evidence, and it leaves the record untouched.
    if [ "${1:-}" != restore ] || exists "$runtime/merv_boot_shield.transient.lock" ||
       ! abandoned_boot_handoff "$path"; then
      blocker='reason=boot_or_dhcp_protection_active'
    else
      for path in "$hold/handoffs/"* "$hold/handoffs/".[!.]* "$hold/handoffs/"..?*; do
        if exists "$path"; then
          blocker='reason=boot_or_dhcp_protection_active'
          break
        fi
      done
    fi
  fi
  return 0
}
acquire_with_wait() {
  local admission_now admission_start admission_deadline blocker last_blocker= last_log=0
  local rc
  admission_clock || { status ADMISSION 'reason=clock_invalid'; return 1; }
  admission_start=$admission_now admission_deadline=$((admission_now + 120))
  standalone_update_fence_clear && prior_transactions_clear || {
    status ADMISSION 'reason=unresolved_transaction'
    return 1
  }
  while admission_time_left; do
    action_parent_check || { status ADMISSION 'reason=action_parent_invalid'; return 1; }
    blocker= rc=0
    admission_attempt || rc=$?
    if [ "$rc" -eq 0 ]; then
      status ADMISSION "action, maintenance and Manager ownership acquired admission_elapsed=$((admission_now-admission_start))s"
      return 0
    fi
    # Workers can depend on Action or Manager ownership. Drop our claims
    # before waiting. A delegated Action remains with its original parent.
    release && [ "$rc" -eq 2 ] || return 1
    admission_time_left || return 1
    if [ "$blocker" != "$last_blocker" ] || [ "$((admission_now-last_log))" -ge 15 ]; then
      status WAIT "admission_elapsed=$((admission_now-admission_start))s $blocker" '' \
        "Waiting for maintenance admission ($((admission_now-admission_start))s elapsed)…"
      last_blocker=$blocker last_log=$admission_now
    fi
    sleep 1 || return 1
  done
  return 1
}
admission_attempt() {
  if [ "$ACTION_PARENT" -eq 0 ]; then admission_owners "$MERV_REPAIR_ACTION_LOCK" || return 1; fi
  admission_owners "$MERV_REPAIR_LOCK" "$MERV_REPAIR_MANAGER_LOCK" && admission_runtime_owners || return 1
  [ -z "$blocker" ] || return 2
  scan_processes admission || return $?
  admission_time_left || return 1
  if ! acquire; then
    [ "$LOCK_ACQUIRE_REASON" = live_owner ] || return 1
    blocker="lock=$ADMISSION_BUSY_LOCK reason=live_owner"
    return 2
  fi
  # Heal checks maintenance under its lock. Observation checks Manager under
  # its worker lock before starting a generation. Recheck both before publishing.
  admission_runtime_owners || return 1
  [ -z "$blocker" ] || return 2
  scan_processes admission || return $?
  admission_time_left && owner_ok && prior_transactions_clear && admission_time_left
}
acquire() {
  LOCK_ACQUIRE_REASON=
  standalone_update_fence_clear || { status ADMISSION 'admission=combined_update_recovery'; return 1; }
  action_parent_check || { status ADMISSION 'admission=action_parent_invalid'; return 1; }
  LOCK_START=$(proc_start "$$" "$MERV_REPAIR_OWNER_PROC_ROOT") || {
    status ADMISSION 'admission=proc_identity_invalid'
    return 1
  }
  LOCK_CREATED=$(date +%s 2>/dev/null || printf '')
  case "$LOCK_CREATED" in
    ''|*[!0-9]*) status ADMISSION 'admission=clock_invalid'; return 1 ;;
  esac
  ACTION_NONCE="repair.$$.$LOCK_START.action"
  MAINTENANCE_NONCE="repair.$$.$LOCK_START.maintenance"
  MANAGER_NONCE="repair.$$.$LOCK_START.manager"
  if [ "$ACTION_PARENT" -eq 0 ]; then
    lock_acquire_one "$MERV_REPAIR_ACTION_LOCK" "$ACTION_NONCE" || {
      admission_lock_failure action
      return 1
    }
    ACTION_LOCKED=1
  fi
  lock_acquire_one "$MERV_REPAIR_LOCK" "$MAINTENANCE_NONCE" || {
    admission_lock_failure maintenance
    return 1
  }
  MAINTENANCE_LOCKED=1
  lock_acquire_one "$MERV_REPAIR_MANAGER_LOCK" "$MANAGER_NONCE" || {
    admission_lock_failure manager
    return 1
  }
  MANAGER_LOCKED=1
  owner_ok || {
    status ADMISSION "admission=self_owner_validation_failed reason=$OWNER_CHECK_FAILURE"
    return 1
  }
}
release() {
  _rel_rc=0
  if [ "$MANAGER_LOCKED" -eq 1 ]; then
    lock_release_one "$MERV_REPAIR_MANAGER_LOCK" "$MANAGER_NONCE" && MANAGER_LOCKED=0 || _rel_rc=1
  fi
  if [ "$MAINTENANCE_LOCKED" -eq 1 ]; then
    lock_release_one "$MERV_REPAIR_LOCK" "$MAINTENANCE_NONCE" && MAINTENANCE_LOCKED=0 || _rel_rc=1
  fi
  if [ "$ACTION_LOCKED" -eq 1 ]; then
    lock_release_one "$MERV_REPAIR_ACTION_LOCK" "$ACTION_NONCE" && ACTION_LOCKED=0 || _rel_rc=1
  fi
  return "$_rel_rc"
}
# Historical writer inventory (identical recognized basenames to accepted R1).
mutator() {
  case "$1" in
    "$MERV_BASE"/install.sh|"$MERV_BASE"/uninstall.sh|\
    "$MERV_BASE"/functions/update_mervlan.sh|"$MERV_BASE"/functions/mervlan_manager.sh|\
    "$MERV_BASE"/functions/sync_nodes.sh|"$MERV_BASE"/functions/execute_nodes.sh|\
    "$MERV_BASE"/functions/service-event-handler.sh|"$MERV_BASE"/functions/mervlan_backup.sh|\
    "$MERV_BASE"/functions/mervlan_recover.sh|"$MERV_BASE"/functions/mervlan_boot.sh|\
    "$MERV_BASE"/functions/mervlan_boot_wrap.sh|"$MERV_BASE"/functions/heal_event.sh|\
    "$MERV_BASE"/functions/save_settings.sh|"$MERV_BASE"/functions/hw_probe.sh|\
    "$MERV_BASE"/functions/dropbear_sshkey_gen.sh) return 0 ;; esac
  return 1
}
writer_basename() {
  case "${1##*/}" in
    install.sh|uninstall.sh|update_mervlan.sh|mervlan_manager.sh|\
    sync_nodes.sh|execute_nodes.sh|service-event-handler.sh|mervlan_backup.sh|mervlan_recover.sh|\
    mervlan_boot.sh|mervlan_boot_wrap.sh|heal_event.sh|\
    save_settings.sh|hw_probe.sh|dropbear_sshkey_gen.sh) return 0 ;;
  esac
  return 1
}
relative_candidate() {
  case "$1" in ''|/*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  writer_basename "$1"
}
# Strip harmless ./ components, including nested ones. Reject '..' and
# malformed candidates instead of assuming their resulting path is harmless.
normalize_relative() (
  rest=$1; output=
  case "$rest" in ''|/*|*..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  while [ -n "$rest" ]; do
    case "$rest" in */*) component=${rest%%/*}; rest=${rest#*/} ;;
      *) component=$rest; rest= ;; esac
    case "$component" in ''|.) : ;;
      *) if [ -n "$output" ]; then output="$output/$component";
         else output=$component; fi ;; esac
  done
  [ -n "$output" ] || return 1
  printf '%s\n' "$output"
)
readonly_dispatcher_action() {
  _rda_found=0
  while IFS= read -r _rda_arg || [ -n "$_rda_arg" ]; do
    case "$_rda_arg" in
      checkservice_vlanmgr|checkservice-vlanmgr|collectclients_vlanmgr|collectclients-vlanmgr|\
      collectclients_vlanmgr_pgt_*|collectclients-vlanmgr-pgt_*|clearclilog_vlanmgr|clearclilog-vlanmgr)
        _rda_found=1 ;;
    esac
  done <<EOF
$1
EOF
  [ "$_rda_found" -eq 1 ]
}
classify_process() {
  local entry="$1" pid="$2" start="$3" argv arg matched matched_count matched_arg noncanonical normalized cwd
  process_reason=cmdline_unreadable
  regular "$entry/cmdline" && [ -r "$entry/cmdline" ] || return 1
  # Read each PID only when its turn arrives, including ordinary processes.
  argv=$(tr '\000' '\n' 2>/dev/null <"$entry/cmdline") || return 1
  case "$argv" in *.sh*) ;; *) return 0 ;; esac
  matched=0; matched_count=0; matched_arg=; noncanonical=0
  # Absolute paths take priority; all other arguments are inspected
  # as relative candidates, including BARE filenames (the R1 regression).
  while IFS= read -r arg || [ -n "$arg" ]; do
    if ! mutator "$arg"; then
      case "$arg" in
        "$MERV_BASE"/*|/./*|/../*|/*/./*|/*/../*|//*|/*//*) writer_basename "$arg" || continue ;;
        *) continue ;;
      esac
      normalized=$(normalize_relative "${arg#/}") || {
        process_reason=ambiguous_absolute_writer; return 1;
      }
      mutator "/$normalized" || continue
      # Lexical equivalence can block a writer but cannot authenticate an
      # exception for a dispatcher reached through an alternate spelling.
      noncanonical=1
    fi
    matched=1; matched_count=$((matched_count+1)); matched_arg="$arg"
  done <<ARGS
$argv
ARGS
  if [ "$matched" -eq 0 ]; then
    while IFS= read -r arg || [ -n "$arg" ]; do
      relative_candidate "$arg" || continue
      process_reason=cwd_unverifiable
      [ -L "$entry/cwd" ] || return 1
      cwd=$(readlink "$entry/cwd" 2>/dev/null) || return 1
      safe_chain "$cwd" && [ -d "$cwd" ] && [ ! -L "$cwd" ] || return 1
      normalized=$(normalize_relative "$arg") || return 1
      if mutator "${cwd%/}/$normalized"; then
        matched=1; matched_count=$((matched_count+1)); matched_arg="${cwd%/}/$normalized"
      else
        # A known script basename under the addon with unexpected spelling
        # must not silently pass when it does not resolve to a known writer.
        case "$cwd" in "$MERV_BASE"|"$MERV_BASE"/*)
          process_reason=ambiguous_relative_writer; return 1 ;;
        esac
      fi
    done <<ARGS
$argv
ARGS
  fi
  [ "$matched" -eq 1 ] || return 0
  # Alternate path spellings can block a writer but grant no exception.
  if [ "$noncanonical" -eq 0 ] && [ "$matched_count" -eq 1 ] &&
     [ "$matched_arg" = "$MERV_BASE/functions/service-event-handler.sh" ]; then
    if [ "$ACTION_PARENT" -eq 1 ] && [ "$pid" = "$ACTION_PARENT_PID" ] &&
       [ "$start" = "$ACTION_PARENT_START" ]; then
      return 0
    fi
    readonly_dispatcher_action "$argv" && return 0
  fi
  return 2
}

scan_identity() {
  local pid="$1" entry="$MERV_REPAIR_PROC_ROOT/$1"
  proc_identity "$pid" "$MERV_REPAIR_PROC_ROOT" && return 0
  # A readable identity after a failed sample needs fresh classification.
  proc_identity "$pid" "$MERV_REPAIR_PROC_ROOT" && return 3
  if ! exists "$entry" && ! kill -0 "$pid" 2>/dev/null && ! exists "$entry"; then
    return 4
  fi
  status REFUSED "reason=process_identity_unverifiable pid=$pid"
  return 1
}
scan_processes_once() {
  local entry pid start probe rc process_reason writer=
  safe_chain "$MERV_REPAIR_PROC_ROOT" && [ -d "$MERV_REPAIR_PROC_ROOT" ] &&
    [ -r "$MERV_REPAIR_PROC_ROOT" ] && [ -x "$MERV_REPAIR_PROC_ROOT" ] || return 1
  for entry in "$MERV_REPAIR_PROC_ROOT"/[0-9]*; do
    if [ "${1:-}" = admission ]; then admission_time_left || return 1; fi
    pid=${entry##*/}
    case "$pid" in '[0-9]*') continue ;; esac
    case "$pid" in [1-9]*) ;; *) return 1 ;; esac
    case "$pid" in *[!0-9]*) return 1 ;; esac
    [ ! -L "$entry" ] || return 1
    probe=0
    scan_identity "$pid" || probe=$?
    case "$probe" in 0) ;; 4) continue ;; *) return "$probe" ;; esac
    case "$PROC_STATE" in Z|X|x) continue ;; esac
    start=$PROC_START rc=0
    classify_process "$entry" "$pid" "$start" || rc=$?
    if [ "$rc" -eq 2 ] && ! kill -0 "$pid" 2>/dev/null; then
      rc=1 process_reason=process_liveness_unverifiable
    fi
    probe=0
    scan_identity "$pid" || probe=$?
    case "$probe" in 0) ;; 4) continue ;; *) return "$probe" ;; esac
    [ "$PROC_START" = "$start" ] || return 3
    case "$PROC_STATE" in Z|X|x) continue ;; esac
    case "$rc" in
      0) ;;
      2) writer=${writer:-$pid} ;;
      *) status REFUSED "reason=$process_reason pid=$pid"; return 1 ;;
    esac
  done
  [ -n "$writer" ] || return 0
  if [ "${1:-}" = admission ]; then
    blocker="reason=recognized_writer pid=$writer"
    return 2
  fi
  status REFUSED "reason=recognized_writer pid=$writer"
  return 1
}
scan_processes() {
  local retry rc
  for retry in 1 2 3; do
    rc=0
    scan_processes_once "$@" || rc=$?
    [ "$rc" -eq 3 ] || return "$rc"
    if [ "${1:-}" = admission ]; then admission_time_left || return 1; fi
  done
  status REFUSED 'reason=process_generation_unstable'
  return 1
}
capacity_kib() {
  df -Pk "$1" 2>/dev/null | awk 'NR==2 {print $4}'
}
preflight() {
  available=$(awk '$1=="MemAvailable:" {print $2}' "$MERV_REPAIR_MEMINFO") || return 1
  case "$available" in ''|*[!0-9]*) return 1 ;; esac
  tmpfree=$(capacity_kib "$MERV_REPAIR_TMP_ROOT")
  flashfree=$(capacity_kib "$MERV_BASE")
  case "$tmpfree:$flashfree" in *[!0-9:]*|:*|*:) return 1 ;; esac
  status PREFLIGHT "MemAvailable=${available}KiB tmpFree=${tmpfree}KiB destFree=${flashfree}KiB" '' \
    "${1:-Checking memory and free space…}"
  [ "$available" -ge "$REPAIR_MIN_AVAILABLE_KIB" ] &&
    [ "$tmpfree" -ge "$REPAIR_MIN_TMP_FREE_KIB" ] &&
    [ "$flashfree" -ge "$REPAIR_MIN_DEST_FREE_KIB" ]
}
# Refuse unresolved workspaces from BOTH this engine and the accepted R1.
# A known pre-transaction workspace is harmless but is never deleted here.
prior_workspaces_clear() {
  for prior_root in "$MERV_REPAIR_TMP_ROOT" "${MERV_REPAIR_BOOTSTRAP_DIR:-$MERV_REPAIR_TMP_ROOT}"; do
    safe_chain "$prior_root" && [ -d "$prior_root" ] && [ ! -L "$prior_root" ] || return 1
    for pattern in mervlan_lean mervlan_repair; do
      for prior in "$prior_root"/"$pattern".*; do
        exists "$prior" || continue
        [ -d "$prior" ] && [ ! -L "$prior" ] && regular "$prior/.owner" || return 1
        case "$pattern" in
          mervlan_lean) grep -Fqx 'lean-repair-v1' "$prior/.owner" || return 1 ;;
          mervlan_repair) grep -Fqx 'mervlan-repair-workspace-v2' "$prior/.owner" || return 1 ;;
        esac
        if exists "$prior/ledger"; then
          regular "$prior/ledger" || return 1
          [ ! -s "$prior/ledger" ] || return 1
        fi
      done
    done
  done
}
create_work() {
  safe_chain "$MERV_REPAIR_TMP_ROOT" && [ -d "$MERV_REPAIR_TMP_ROOT" ] || return 1
  prior_workspaces_clear || return 1
  i=0 _cw_created=0
  while [ "$i" -lt 8 ]; do
    WORK="$MERV_REPAIR_TMP_ROOT/mervlan_lean.$RUN_START.$$.$i"
    if (umask 077; mkdir "$WORK") 2>/dev/null; then _cw_created=1; break; fi
    i=$((i+1))
  done
  [ "$_cw_created" -eq 1 ] || { WORK=; return 1; }
  [ -d "$WORK" ] && [ ! -L "$WORK" ] || return 1
  (umask 077; printf 'lean-repair-v1\n' >"$WORK/.owner") || return 1
  ARCHIVE="$WORK/snapshot.tar.gz"; STAGE="$WORK/stage"; BACKUP=""
  LEDGER=""; MANIFEST="$WORK/expected.manifest"; COHORT="$WORK/cohort"
  mkdir "$STAGE" "$WORK/extract" "$WORK/protected" || return 1
  write_contract
}
resolve_source() {
  [ -z "$SOURCE_ID" ] || { REF=$SOURCE_ID; return 0; }
  _rs_encoded=$(printf '%s' "${SOURCE_NAME#refs/}" | sed 's,/,%2F,g') || return 1
  # Cap streamed responses even on curl versions that only enforce
  # --max-filesize when the server supplies Content-Length. Record curl's
  # status separately because a POSIX pipeline reports only head's status.
  (
    "$MERV_REPAIR_CURL" -fsSL --proto '=https' --proto-redir '=https' \
      --connect-timeout 5 --max-time 18 --max-filesize 128 \
      -H 'Accept: application/vnd.github.sha' -H 'User-Agent: MerVLAN-Repair' \
      -o - "https://api.github.com/repos/r80xcore/mervlan/commits/$_rs_encoded"
    printf '%s\n' "$?" >"$WORK/ref.status"
  ) | head -c 129 >"$WORK/ref" || return 1
  regular "$WORK/ref.status" && [ "$(cat "$WORK/ref.status")" = 0 ] || return 1
  regular "$WORK/ref" || return 1
  _rs_bytes=$(wc -c <"$WORK/ref") || return 1
  [ "$_rs_bytes" = 40 ] || [ "$_rs_bytes" = 41 ] || return 1
  REF=$(cat "$WORK/ref") || return 1
  valid_ref "$REF" || return 1
  printf '%s' "$REF" >"$WORK/ref.expected" || return 1
  cmp -s "$WORK/ref" "$WORK/ref.expected" || {
    printf '%s\n' "$REF" >"$WORK/ref.expected" || return 1
    cmp -s "$WORK/ref" "$WORK/ref.expected" || return 1
  }
  SOURCE_ID=$REF
}
copy_local_archive() {
  _cla_parent=${LOCAL_ARCHIVE%/*}; [ -n "$_cla_parent" ] || _cla_parent=/
  safe_chain "$_cla_parent" && regular "$LOCAL_ARCHIVE" || return 1
  head -c 8388609 "$LOCAL_ARCHIVE" >"$ARCHIVE" || return 1
  regular "$ARCHIVE" || return 1
  _cla_bytes=$(wc -c <"$ARCHIVE") || return 1
  case "$_cla_bytes" in ''|*[!0-9]*) return 1 ;; esac
  [ "$_cla_bytes" -gt 0 ] && [ "$_cla_bytes" -le 8388608 ] || return 1
  SOURCE_ID=$(sha256_file "$ARCHIVE") || return 1
  status DOWNLOAD "local archive sha256=$SOURCE_ID compressedBytes=$_cla_bytes"
}
fetch_archive() {
  status DOWNLOAD "HTTPS source=$REF; connect<=5s attempt<=18s" '' 'Downloading the selected archive…'
  # One attempt: retries to stdout could concatenate distinct responses.
  ( "$MERV_REPAIR_CURL" -fsSL --proto '=https' --proto-redir '=https' \
      --connect-timeout 5 --max-time 18 --max-filesize 8388608 \
      -o - "$MERV_REPAIR_SNAPSHOT_BASE/$REF"
    printf '%s\n' "$?" >"$WORK/archive.status"
  ) | head -c 8388609 >"$ARCHIVE.part" || return 1
  regular "$WORK/archive.status" && [ "$(cat "$WORK/archive.status")" = 0 ] || return 1
  regular "$ARCHIVE.part" && [ -s "$ARCHIVE.part" ] || return 1
  bytes=$(wc -c <"$ARCHIVE.part") || return 1
  case "$bytes" in ''|*[!0-9]*) return 1 ;; esac
  [ "$bytes" -le 8388608 ] || return 1
  mv "$ARCHIVE.part" "$ARCHIVE" || return 1
  status DOWNLOAD "complete compressedBytes=$bytes"
}
validate_archive() {
  repair_web_progress ARCHIVE 'Validating the selected archive…'
  # Stream cap protects /tmp against a gzip bomb; tar still verifies CRC.
  expanded=$(gzip -dc "$ARCHIVE" 2>/dev/null | head -c 16777217 | wc -c) || return 1
  [ "$expanded" -le 16777216 ] || return 1
  tar -tzf "$ARCHIVE" >"$WORK/names" 2>"$WORK/archive.errors" || return 1
  tar -tvzf "$ARCHIVE" >"$WORK/details" 2>>"$WORK/archive.errors" || return 1
  grep -iq 'removing leading .* from member names' "$WORK/archive.errors" && return 1
  : >"$WORK/seen"; ROOT=; n=0
  while IFS= read -r member || [ -n "$member" ]; do
    case "$member" in */) member=${member%/} ;; esac
    valid_rel "$member" || return 1
    candidate=${member%%/*}
    case "$candidate" in mervlan-*) : ;; *) return 1 ;; esac
    [ -z "$ROOT" ] && ROOT=$candidate
    [ "$candidate" = "$ROOT" ] || return 1
    printf '%s\n' "$member" >>"$WORK/seen" || return 1
    n=$((n+1)); [ "$n" -le 4096 ] || return 1
  done <"$WORK/names"
  [ "$n" -ge 58 ] || return 1
  awk 'seen[$0]++ {exit 1}' "$WORK/seen" || return 1
  while IFS= read -r detail || [ -n "$detail" ]; do
    case "$detail" in -*|d*) : ;; *) return 1 ;; esac
    case "$detail" in *' -> '*|*' link to '*) return 1 ;; esac
  done <"$WORK/details"
  # Extract ONLY the embedded allowlist, never execute downloaded scripts.
  set --
  while IFS=' ' read -r mode relative; do
    case "$mode:$relative" in 0644:*|0755:*) : ;; *) return 1 ;; esac
    valid_rel "$relative" || return 1
    set -- "$@" "$ROOT/$relative"
  done <"$COHORT"
  tar -xzf "$ARCHIVE" -C "$WORK/extract" "$@" 2>/dev/null || return 1
  SOURCE_ROOT="$WORK/extract/$ROOT"
  actual_manifest="$SOURCE_ROOT/functions/update_mervlan_repair.manifest"
  regular "$actual_manifest" && cmp -s "$MANIFEST" "$actual_manifest" || return 1
  status ARCHIVE "validated members=$n uncompressedBytes=$expanded manifest=exact"
}
stage_files() {
  local size count mode relative from to this
  repair_web_progress STAGING 'Staging Repair files…'
  size=0; count=0
  while IFS=' ' read -r mode relative; do
    from="$SOURCE_ROOT/$relative"; to="$STAGE/$relative"
    safe_chain "${from%/*}" && regular "$from" && [ -s "$from" ] || return 1
    ensure_dir "${to%/*}" || return 1
    cp "$from" "$to" && chmod "$mode" "$to" || return 1
    case "$relative" in *.sh) sh -n "$to" >/dev/null 2>&1 || return 1 ;; esac
    regular "$to" && cmp -s "$from" "$to" || return 1
    this=$(wc -c <"$to") || return 1
    size=$((size+this)); [ "$size" -le 8388608 ] || return 1
    count=$((count+1))
  done <"$COHORT"
  [ "$count" -eq 58 ] || return 1
  STAGED_BYTES=$size STAGED_FILES=$count
  status STAGING "complete files=$count bytes=$size" '' "Staged $count files. Checking maintenance admission…"
}
mode_ok() {
  listing=$(LC_ALL=C ls -ld "$2" 2>/dev/null) || return 1
  perms=${listing%% *}
  case "$1:$perms" in 0755:-rwxr-xr-x|0644:-rw-r--r--) return 0 ;; esac
  return 1
}
mode_value() {
  _mv_path="$1"
  _mv_line=$(LC_ALL=C ls -ld "$_mv_path" 2>/dev/null) || return 1
  _mv_mode=${_mv_line%% *}
  [ "${#_mv_mode}" -eq 10 ] || return 1
  case "$_mv_mode" in [d-]?????????) printf '%s\n' "$_mv_mode" ;; *) return 1 ;; esac
}
mode_record_valid() {
  case "$1" in -[r-][w-][xsS-][r-][w-][xsS-][r-][w-][xtT-]) return 0 ;; *) return 1 ;; esac
}
sha_valid() {
  [ "${#1}" -eq 64 ] || return 1
  case "$1" in *[!0123456789abcdef]*) return 1 ;; esac
}
sha256_file() {
  _sf_path="$1" _sf_hash=""
  regular "$_sf_path" || return 1
  if type sha256sum >/dev/null 2>&1; then
    _sf_line=$(sha256sum "$_sf_path" 2>/dev/null) || return 1
    _sf_hash=${_sf_line%% *}
  elif type openssl >/dev/null 2>&1; then
    _sf_line=$(openssl dgst -sha256 "$_sf_path" 2>/dev/null) || return 1
    _sf_hash=${_sf_line##* }
  else
    return 1
  fi
  sha_valid "$_sf_hash" || return 1
  printf '%s\n' "$_sf_hash"
}
repair_test_fault() {
  [ "${MERV_REPAIR_TEST_ONLY:-0}" = 1 ] || return 1
  [ "${1:-}" = "${2:-}" ]
}
protected_files() {
  local original=${1:-$MERV_BASE}
  protected_relatives='settings/settings.json .ssh/vlan_manager .ssh/vlan_manager.pub
    tmp/mac_shield.db tmp/mac_shield_override.db tmp/client_name_override.db
    flags/.install_ok www/settings/hardware_profiles.json'
  for rel in $protected_relatives; do
    src="$original/$rel"; saved="$WORK/protected/$rel"
    if exists "$src"; then
      regular "$src" || return 1
      ensure_dir "${saved%/*}" || return 1
      cp -p "$src" "$saved" || return 1
      cmp -s "$src" "$saved" || return 1
      printf 'present %s\n' "$rel" >>"$WORK/protected.index" || return 1
    else
      printf 'absent %s\n' "$rel" >>"$WORK/protected.index" || return 1
    fi
  done
  chmod 600 "$WORK/protected.index" 2>/dev/null || return 1
}
protected_unchanged() {
  while IFS=' ' read -r _pu_state _pu_rel; do
    case "$_pu_state" in
      present) regular "$MERV_BASE/$_pu_rel" &&
        cmp -s "$WORK/protected/$_pu_rel" "$MERV_BASE/$_pu_rel" || return 1 ;;
      absent) exists "$MERV_BASE/$_pu_rel" && return 1 ;;
      *) return 1 ;;
    esac
  done <"$WORK/protected.index"
  return 0
}
new_transaction() {
  BACKUP_ROOT=${MERV_REPAIR_BACKUP_ROOT%/}
  case "$BACKUP_ROOT" in ''|/|*..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  case "$BACKUP_ROOT" in "$MERV_BASE"|"$MERV_BASE"/*) return 1 ;; esac
  safe_chain "$BACKUP_ROOT" || return 1
  ensure_dir "$BACKUP_ROOT" || return 1
  prior_transactions_clear || return 1
  _nt_now=$(date +%s 2>/dev/null || printf '')
  case "$_nt_now" in ''|*[!0-9]*) return 1 ;; esac
  _nt_try=0 _nt_created=0
  while [ "$_nt_try" -lt 16 ]; do
    TXN_ID="mervlan.repair.$_nt_now.$$.$_nt_try"
    TXN_DIR="$BACKUP_ROOT/$TXN_ID"
    if (umask 077; mkdir "$TXN_DIR") 2>/dev/null; then _nt_created=1; break; fi
    _nt_try=$((_nt_try + 1))
  done
  [ "$_nt_created" -eq 1 ] || { TXN_DIR= TXN_ID=; return 1; }
  [ -d "$TXN_DIR" ] && [ ! -L "$TXN_DIR" ] || return 1
  chmod 700 "$TXN_DIR" || return 1
  BACKUP="$TXN_DIR/original"
  INDEX_FILE="$TXN_DIR/index"
  READY_FILE="$TXN_DIR/READY"
  LEDGER="$TXN_DIR/journal"
  RECOVERY_HELPER="$TXN_DIR/recover.sh"
  mkdir "$BACKUP" || return 1
  chmod 700 "$BACKUP" || return 1
  cp -p "$0" "$RECOVERY_HELPER" 2>/dev/null || return 1
  chmod 700 "$RECOVERY_HELPER" || return 1
  cmp -s "$0" "$RECOVERY_HELPER" || return 1
  sh -n "$RECOVERY_HELPER" >/dev/null 2>&1 || return 1
  return 0
}
backup_capacity_check() {
  _bc_total=0
  while IFS=' ' read -r _bc_mode _bc_rel; do
    _bc_target="$MERV_BASE/$_bc_rel"
    safe_chain "${_bc_target%/*}" || return 1
    if exists "$_bc_target"; then
      regular "$_bc_target" || return 1
      _bc_size=$(wc -c <"$_bc_target" 2>/dev/null) || return 1
      _bc_size=${_bc_size#"${_bc_size%%[! ]*}"}
      case "$_bc_size" in ''|*[!0-9]*) return 1 ;; esac
      _bc_total=$((_bc_total + _bc_size))
      [ "$_bc_total" -le 8388608 ] || return 1
    fi
  done <"$COHORT"
  _bc_helper=$(wc -c <"$RECOVERY_HELPER" 2>/dev/null) || return 1
  _bc_helper=${_bc_helper#"${_bc_helper%%[! ]*}"}
  case "$_bc_helper" in ''|*[!0-9]*) return 1 ;; esac
  _bc_free=$(capacity_kib "$BACKUP_ROOT")
  case "$_bc_free" in ''|*[!0-9]*) return 1 ;; esac
  _bc_need=$(((_bc_total + _bc_helper + 65535) / 1024 + REPAIR_MIN_DEST_FREE_KIB))
  [ "$_bc_free" -ge "$_bc_need" ] || return 1
  BACKUP_ESTIMATE=$_bc_total
  return 0
}
choose_hash_style() {
  if [ -z "${BACKUP_HASH_STYLE:-}" ]; then
    if type sha256sum >/dev/null 2>&1; then
      BACKUP_HASH_STYLE=sum
    elif [ "$(openssl dgst -sha256 -r </dev/null 2>/dev/null)" = \
           'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 *stdin' ]; then
      BACKUP_HASH_STYLE=openssl
    else
      BACKUP_HASH_STYLE=individual
    fi
  fi
}
hash_batch() {
  case "$BACKUP_HASH_STYLE" in
    sum) sha256sum "$@" 2>/dev/null ;;
    openssl) openssl dgst -sha256 -r "$@" 2>/dev/null ;;
  esac
}
backup_payload_verify() {
  _bpv_count=0 _bpv_total=0
  _bpv_stage=${1:-} _bpv_expected=
  # The full output must match the ordered digests and exact allowlisted paths.
  choose_hash_style
  set --
  exec 3<"$INDEX_FILE" || return 1
  while IFS=' ' read -r _bpv_newmode _bpv_rel; do
    IFS='|' read -r _bpv_kind _bpv_oldmode _bpv_size _bpv_oldhash _bpv_newhash _bpv_path <&3 || { exec 3<&-; return 1; }
    [ "$_bpv_rel" = "$_bpv_path" ] && sha_valid "$_bpv_newhash" || { exec 3<&-; return 1; }
    if [ "$_bpv_stage" = verify-stage ]; then
      path_regular "$STAGE/$_bpv_rel" || { exec 3<&-; return 1; }
      _bpv_stage_hash=$(sha256_file "$STAGE/$_bpv_rel") || { exec 3<&-; return 1; }
      [ "$_bpv_stage_hash" = "$_bpv_newhash" ] || { exec 3<&-; return 1; }
    fi
    case "$_bpv_kind" in
      old)
        mode_record_valid "$_bpv_oldmode" || { exec 3<&-; return 1; }
        case "$_bpv_size" in ''|*[!0-9]*) exec 3<&-; return 1 ;; esac
        sha_valid "$_bpv_oldhash" || { exec 3<&-; return 1; }
        _bpv_saved="$BACKUP/$_bpv_rel"
        path_regular "$_bpv_saved" || { exec 3<&-; return 1; }
        case "$BACKUP_HASH_STYLE" in
          sum) _bpv_separator='  ' ;;
          openssl) _bpv_separator=' *' ;;
          individual)
            _bpv_saved_hash=$(sha256_file "$_bpv_saved") || { exec 3<&-; return 1; }
            [ "$_bpv_saved_hash" = "$_bpv_oldhash" ] || { exec 3<&-; return 1; } ;;
        esac
        if [ "$BACKUP_HASH_STYLE" != individual ]; then
          set -- "$@" "$_bpv_saved"
          _bpv_expected="$_bpv_expected$_bpv_oldhash$_bpv_separator$_bpv_saved
"
        fi
        _bpv_saved_size=$(wc -c <"$_bpv_saved" 2>/dev/null) || { exec 3<&-; return 1; }
        _bpv_saved_size=${_bpv_saved_size#"${_bpv_saved_size%%[! ]*}"}
        _bpv_saved_mode=$(mode_value "$_bpv_saved") || { exec 3<&-; return 1; }
        [ "$_bpv_saved_size" = "$_bpv_size" ] &&
          [ "$_bpv_saved_mode" = "$_bpv_oldmode" ] || { exec 3<&-; return 1; }
        _bpv_total=$((_bpv_total + _bpv_size))
        [ "$_bpv_total" -le 8388608 ] || { exec 3<&-; return 1; }
        ;;
      new)
        [ "$_bpv_oldmode" = - ] && [ "$_bpv_size" = 0 ] && [ "$_bpv_oldhash" = - ] || { exec 3<&-; return 1; }
        exists "$BACKUP/$_bpv_rel" && { exec 3<&-; return 1; }
        ;;
      *) exec 3<&-; return 1 ;;
    esac
    _bpv_count=$((_bpv_count + 1))
  done <"$COHORT"
  if IFS='|' read -r _bpv_extra <&3; then exec 3<&-; return 1; fi
  exec 3<&-
  [ "$_bpv_count" -eq 58 ] && [ "$_bpv_total" -le 8388608 ] || return 1
  if [ "$#" -gt 0 ]; then
    _bpv_actual=$(hash_batch "$@") || return 1
    [ "$_bpv_actual" = "${_bpv_expected%?}" ] || return 1
  fi
  return 0
}
journal_validate() {
  JOURNAL_STATE=
  [ -n "$LEDGER" ] && path_regular "$LEDGER" || return 1
  _jv_size=$(wc -c <"$LEDGER" 2>/dev/null | tr -d ' ') || return 1
  case "$_jv_size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$_jv_size" -le 16384 ] || return 1
  # BusyBox awk can treat a NUL as a record separator.
  tr -d '\000' <"$LEDGER" | cmp -s "$LEDGER" - || return 1
  # Index the embedded cohort once per validation. Exact record keys also
  # reject extra separators, whitespace and paths outside the contract.
  JOURNAL_STATE=$(awk '
    function reject() { invalid = 1; exit 1 }
    FILENAME == ARGV[1] {
      allowed["pending|" $2] = allowed["done|" $2] = 1
      next
    }
    FNR > 120 { reject() }
    FNR == 1 {
      if ($0 != "format=1") reject()
      next
    }
    /^state=(prepared|publishing|committed|rolled-back)$/ {
      state = substr($0, 7)
      next
    }
    {
      if (!($0 in allowed) || seen[$0]++) reject()
      if (substr($0, 1, 5) == "done|") completed++
    }
    END {
      if (invalid || state == "" ||
          (state == "committed" && completed != 58) ||
          (state == "prepared" && FNR != 2)) exit 1
      print state
    }
  ' "$COHORT" "$LEDGER" 2>/dev/null) || return 1
}
journal_append() {
  _ja_line="$1"
  journal_validate || return 1
  JOURNAL_SEQ=$((JOURNAL_SEQ + 1))
  _ja_tmp="$LEDGER.tmp.$$.$JOURNAL_SEQ"
  (umask 077
    cat "$LEDGER" || exit 1
    # Intent covers the complete verified index. Completion is emitted only
    # after all destinations have passed final verification and the data flush.
    _ja_record=
    case "$_ja_line" in
      state=publishing) printf '%s\n' "$_ja_line" || exit 1; _ja_record=pending ;;
      state=committed) _ja_record=done ;;
    esac
    if [ -n "$_ja_record" ]; then
      _ja_n=0
      while IFS=' ' read -r _ja_mode _ja_path; do
        printf '%s|%s\n' "$_ja_record" "$_ja_path" || exit 1
        _ja_n=$((_ja_n + 1))
      done <"$COHORT" || exit 1
      [ "$_ja_n" -eq 58 ] || exit 1
    fi
    if [ "$_ja_line" != state=publishing ]; then printf '%s\n' "$_ja_line"; fi
  ) >"$_ja_tmp" 2>/dev/null || { rm -f "$_ja_tmp" 2>/dev/null || :; return 1; }
  chmod 600 "$_ja_tmp" && mv -f "$_ja_tmp" "$LEDGER" 2>/dev/null || {
    rm -f "$_ja_tmp" 2>/dev/null || :
    return 1
  }
  return 0
}
backup_files() {
  repair_web_progress BACKUP 'Preparing a persistent Repair backup…'
  new_transaction || return 1
  printf 'format=1\nstate=prepared\n' >"$LEDGER" || return 1
  chmod 600 "$LEDGER" || return 1
  backup_capacity_check || return 1
  _bf_tmp="$INDEX_FILE.tmp.$$"
  (umask 077; : >"$_bf_tmp") || return 1
  _bf_total=0
  while IFS=' ' read -r _bf_newmode _bf_rel; do
    _bf_target="$MERV_BASE/$_bf_rel"; _bf_saved="$BACKUP/$_bf_rel"; _bf_new="$STAGE/$_bf_rel"
    _bf_newhash=$(sha256_file "$_bf_new") || return 1
    if [ "${FULL-0}" = 0 ]; then
      safe_chain "${_bf_target%/*}" || return 1
      IFS='|' read -r _bf_kind _bf_mode _bf_bytes _bf_digest _bf_source _bf_path _bf_selected <&5 || return 1
      [ "$_bf_path" = "$_bf_rel" ] && [ "$_bf_source" = "$_bf_newhash" ] || return 1
      if publication_selected "$_bf_rel"; then
        [ "$_bf_selected" = 1 ] || return 1
      else
        [ "$_bf_selected" = 0 ] || return 1
      fi
    fi
    if exists "$_bf_target"; then
      regular "$_bf_target" || return 1
      _bf_oldmode=$(mode_value "$_bf_target") || return 1
      _bf_size=$(wc -c <"$_bf_target" 2>/dev/null) || return 1
      _bf_size=${_bf_size#"${_bf_size%%[! ]*}"}
      case "$_bf_size" in ''|*[!0-9]*) return 1 ;; esac
      _bf_total=$((_bf_total + _bf_size)); [ "$_bf_total" -le 8388608 ] || return 1
      if [ "${FULL-0}" = 0 ] && [ "$_bf_digest" = "$_bf_newhash" ]; then
        cmp -s "$_bf_new" "$_bf_target" || return 1
        _bf_oldhash=$_bf_newhash
      else
        _bf_oldhash=$(sha256_file "$_bf_target") || return 1
      fi
      if [ "${FULL-0}" = 0 ]; then
        [ "$_bf_kind|$_bf_mode|$_bf_bytes|$_bf_digest" = "old|$_bf_oldmode|$_bf_size|$_bf_oldhash" ] || return 1
      fi
      ensure_dir "${_bf_saved%/*}" || return 1
      cp -p "$_bf_target" "$_bf_saved" || return 1
      cmp -s "$_bf_target" "$_bf_saved" || return 1
      [ "$(mode_value "$_bf_saved")" = "$_bf_oldmode" ] || return 1
      printf 'old|%s|%s|%s|%s|%s\n' "$_bf_oldmode" "$_bf_size" "$_bf_oldhash" "$_bf_newhash" "$_bf_rel" >>"$_bf_tmp" || return 1
    else
      if [ "${FULL-0}" = 0 ]; then
        [ "$_bf_kind|$_bf_mode|$_bf_bytes|$_bf_digest|$_bf_selected" = 'new|-|0|-|1' ] || return 1
      fi
      printf 'new|-|0|-|%s|%s\n' "$_bf_newhash" "$_bf_rel" >>"$_bf_tmp" || return 1
    fi
  done <"$COHORT"
  if [ "${FULL-0}" = 0 ]; then
    _bf_extra=
    if IFS= read -r _bf_extra <&5 || [ -n "$_bf_extra" ]; then return 1; fi
  fi
  chmod 600 "$_bf_tmp" && mv -f "$_bf_tmp" "$INDEX_FILE" || return 1
  backup_payload_verify || return 1
  if [ "${FULL-0}" = 0 ]; then
    # Catch changes to earlier entries during the copy loop, using the
    # independently verified backup as the byte-for-byte reference.
    selective_originals_match || return 1
  fi
  _bf_contract_hash=$(sha256_file "$MANIFEST") || return 1
  _bf_index_hash=$(sha256_file "$INDEX_FILE") || return 1
  _bf_helper_hash=$(sha256_file "$RECOVERY_HELPER") || return 1
  sync || return 1
  _bf_ready_tmp="$READY_FILE.tmp.$$"
  (umask 077
    printf 'format=1\ntxn_id=%s\ncontract_sha256=%s\nindex_sha256=%s\nrecovery_sha256=%s\nfile_count=58\n' \
      "$TXN_ID" "$_bf_contract_hash" "$_bf_index_hash" "$_bf_helper_hash" >"$_bf_ready_tmp"
  ) || return 1
  chmod 600 "$_bf_ready_tmp" && mv -f "$_bf_ready_tmp" "$READY_FILE" || return 1
  sync || return 1
  [ "$(cat "$READY_FILE" 2>/dev/null)" = "$(printf 'format=1\ntxn_id=%s\ncontract_sha256=%s\nindex_sha256=%s\nrecovery_sha256=%s\nfile_count=58' \
    "$TXN_ID" "$_bf_contract_hash" "$_bf_index_hash" "$_bf_helper_hash")" ] || return 1
  status BACKUP "persistent manifest backup ready originalBytes=$_bf_total id=$TXN_ID" '' \
    "Repair backup prepared. Preparing to replace $REPLACEMENTS files…"
}
backup_verify() {
  [ -d "$TXN_DIR" ] && [ ! -L "$TXN_DIR" ] && [ "$(mode_value "$TXN_DIR")" = drwx------ ] || return 1
  [ -d "$BACKUP" ] && [ ! -L "$BACKUP" ] && [ "$(mode_value "$BACKUP")" = drwx------ ] || return 1
  path_regular "$INDEX_FILE" && [ "$(mode_value "$INDEX_FILE")" = -rw------- ] || return 1
  path_regular "$RECOVERY_HELPER" && [ "$(mode_value "$RECOVERY_HELPER")" = -rwx------ ] || return 1
  path_regular "$READY_FILE" && [ "$(mode_value "$READY_FILE")" = -rw------- ] || return 1
  backup_payload_verify "$@" || return 1
  _bv_contract=$(sha256_file "$MANIFEST") || return 1
  _bv_index=$(sha256_file "$INDEX_FILE") || return 1
  _bv_helper=$(sha256_file "$RECOVERY_HELPER") || return 1
  _bv_expected=$(printf 'format=1\ntxn_id=%s\ncontract_sha256=%s\nindex_sha256=%s\nrecovery_sha256=%s\nfile_count=58\n' \
    "$TXN_ID" "$_bv_contract" "$_bv_index" "$_bv_helper")
  [ "$(cat "$READY_FILE" 2>/dev/null)" = "$_bv_expected" ] || return 1
  journal_validate || return 1
  return 0
}
prior_transactions_clear() {
  _ptc_root=${MERV_REPAIR_BACKUP_ROOT%/}
  case "$_ptc_root" in ''|/|"$MERV_BASE"|"$MERV_BASE"/*) return 1 ;; esac
  safe_chain "$_ptc_root" || return 1
  if ! exists "$_ptc_root"; then return 0; fi
  [ -d "$_ptc_root" ] && [ ! -L "$_ptc_root" ] || return 1
  [ -r "$_ptc_root" ] && [ -x "$_ptc_root" ] || return 1
  for _ptc_dir in "$_ptc_root"/mervlan.repair.*; do
    exists "$_ptc_dir" || continue
    [ ! -L "$_ptc_dir" ] && [ -d "$_ptc_dir" ] || return 1
    if ! path_present "$_ptc_dir/READY"; then
      # A prepared journal proves publication never started. Missing or
      # unreadable evidence is ambiguous and must block a new replacement.
      _ptc_saved_txn=$TXN_DIR _ptc_saved_id=$TXN_ID _ptc_saved_backup=$BACKUP
      _ptc_saved_index=$INDEX_FILE _ptc_saved_ready=$READY_FILE
      _ptc_saved_helper=$RECOVERY_HELPER _ptc_saved_ledger=$LEDGER
      TXN_DIR=$_ptc_dir TXN_ID=${_ptc_dir##*/} BACKUP=$_ptc_dir/original
      INDEX_FILE=$_ptc_dir/index READY_FILE=$_ptc_dir/READY
      RECOVERY_HELPER=$_ptc_dir/recover.sh LEDGER=$_ptc_dir/journal
      if ! path_regular "$LEDGER" || ! journal_validate || [ "$JOURNAL_STATE" != prepared ]; then
        TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
        INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
        RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
        return 1
      fi
      TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
      INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
      RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
      continue
    fi
    _ptc_saved_txn=$TXN_DIR _ptc_saved_id=$TXN_ID _ptc_saved_backup=$BACKUP
    _ptc_saved_index=$INDEX_FILE _ptc_saved_ready=$READY_FILE
    _ptc_saved_helper=$RECOVERY_HELPER _ptc_saved_ledger=$LEDGER
    TXN_DIR=$_ptc_dir TXN_ID=${_ptc_dir##*/} BACKUP=$_ptc_dir/original
    INDEX_FILE=$_ptc_dir/index READY_FILE=$_ptc_dir/READY
    RECOVERY_HELPER=$_ptc_dir/recover.sh LEDGER=$_ptc_dir/journal
    if ! path_regular "$LEDGER" || ! journal_validate; then
      TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
      INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
      RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
      return 1
    fi
    case "$JOURNAL_STATE" in prepared|committed|rolled-back) : ;;
      publishing)
        TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
        INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
        RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
        return 1 ;;
      *)
        TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
        INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
        RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
        return 1 ;;
    esac
    TXN_DIR=$_ptc_saved_txn TXN_ID=$_ptc_saved_id BACKUP=$_ptc_saved_backup
    INDEX_FILE=$_ptc_saved_index READY_FILE=$_ptc_saved_ready
    RECOVERY_HELPER=$_ptc_saved_helper LEDGER=$_ptc_saved_ledger
  done
  return 0
}
retention_candidate() {
  local path unexpected actual expected
  # Match the complete backup and the writer's exact terminal sequence. The
  # admission parser alone does not establish that a backup can be deleted.
  backup_verify && [ "$(mode_value "$LEDGER")" = -rw------- ] &&
    printf '%s\n' "$_bv_expected" | cmp -s - "$READY_FILE" || return 1
  tr -d '\000' <"$INDEX_FILE" | cmp -s - "$INDEX_FILE" || return 1
  case "$JOURNAL_STATE" in committed|rolled-back) ;; *) return 1 ;; esac
  {
    printf 'format=1\nstate=prepared\n'
    if [ "$JOURNAL_STATE" = committed ] || [ "$(wc -l <"$LEDGER")" -ne 3 ]; then
      printf 'state=publishing\n'
      awk '{ print "pending|" $2 }' "$COHORT" || return 1
      if [ "$JOURNAL_STATE" = committed ]; then
        awk '{ print "done|" $2 }' "$COHORT" || return 1
      fi
    fi
    printf 'state=%s\n' "$JOURNAL_STATE"
  } | cmp -s - "$LEDGER" || return 1
  for path in "$TXN_DIR"/* "$TXN_DIR"/.[!.]* "$TXN_DIR"/..?*; do
    exists "$path" || continue
    case "${path##*/}" in READY|index|journal|original|recover.sh) ;; *) return 1 ;; esac
  done
  # Reject unsafe names before reading the line-delimited inventory.
  # XT8 find supports -name and -print. Check types in the shell.
  unexpected=$(find "$BACKUP" -name '*[!A-Za-z0-9._-]*' -print) || return 1
  [ -z "$unexpected" ] || return 1
  actual=$(find "$BACKUP" -print) || return 1
  while IFS= read -r path; do
    [ ! -L "$path" ] && { [ -d "$path" ] || [ -f "$path" ]; } || return 1
  done <<REPAIR_BACKUP_INVENTORY
$actual
REPAIR_BACKUP_INVENTORY
  actual=$(printf '%s\n' "$actual" | sort) || return 1
  expected=$(awk -F '|' -v root="$BACKUP" '
    BEGIN { print root }
    NF!=6 { bad=1 }
    $1=="old" {
      dir=root "/" $6
      print dir
      while (sub("/[^/]+$", "", dir) && dir!=root)
        if (!seen[dir]++) print dir
    }
    END { if (bad || NR!=58) exit 1 }
  ' "$INDEX_FILE") || return 1
  expected=$(printf '%s\n' "$expected" | sort) || return 1
  [ "$actual" = "$expected" ]
}
retain_repair_backups() (
  local current="$TXN_DIR" path retired id pid_attempt incomplete=0
  owner_ok && safe_chain "$BACKUP_ROOT" && [ -d "$BACKUP_ROOT" ] &&
    [ -r "$BACKUP_ROOT" ] || return 1
  for path in "$BACKUP_ROOT"/.mervlan.repair-retired.*; do
    if exists "$path"; then incomplete=1; fi
  done
  for path in "$BACKUP_ROOT"/mervlan.repair.*; do
    [ "$path" != "$current" ] && exists "$path" || continue
    id=${path##*/mervlan.repair.}
    case "$id" in ''|*[!0-9.]*|.*|*.|*..*) continue ;; esac
    case "$id" in *.*.*.*) continue ;; *.*.*) ;; *) continue ;; esac
    pid_attempt=${id#*.}
    case "$pid_attempt" in 0*) continue ;; esac
    case "${pid_attempt#*.}" in [0-9]|1[0-5]) ;; *) continue ;; esac
    TXN_DIR=$path TXN_ID=${path##*/} BACKUP=$path/original
    INDEX_FILE=$path/index READY_FILE=$path/READY LEDGER=$path/journal RECOVERY_HELPER=$path/recover.sh
    retention_candidate || continue
    retired="$BACKUP_ROOT/.mervlan.repair-retired.$id"
    owner_ok || return 1
    # Flush the same-filesystem retirement before deleting any members. An
    # interrupted removal leaves only a noncanonical directory for inspection.
    if exists "$retired" || ! mv "$path" "$retired" || ! sync; then
      incomplete=1
      continue
    fi
    owner_ok || return 1
    if ! rm -rf "$retired" || exists "$retired"; then incomplete=1; fi
  done
  [ "$incomplete" -eq 0 ]
)
publication_selected() {
  [ "${FULL-0}" = 1 ] && return 0
  case "$SELECTED" in *"|$1|"*) return 0 ;; *) return 1 ;; esac
}
stage_hashes() {
  set --
  while IFS=' ' read -r _sh_mode _sh_rel; do
    regular "$STAGE/$_sh_rel" || return 1
    set -- "$@" "$STAGE/$_sh_rel"
  done <"$COHORT"
  if [ "$BACKUP_HASH_STYLE" = individual ]; then
    for _sh_path do
      _sh_hash=$(sha256_file "$_sh_path") || return 1
      printf '%s  %s\n' "$_sh_hash" "$_sh_path" || return 1
    done
  else
    hash_batch "$@"
  fi
}
select_publication() {
  local original=${1:-$MERV_BASE}
  REPLACEMENTS=0 SELECTED='|' SELECTED_BYTES=0
  choose_hash_style
  stage_hashes >"$WORK/stage.hashes" || return 1
  _sp_sep='  '
  if [ "$BACKUP_HASH_STYLE" = openssl ]; then _sp_sep=' *'; fi
  _sp_count=0
  while IFS=' ' read -r _sp_mode _sp_rel; do
    _sp_target="$original/$_sp_rel" _sp_source="$STAGE/$_sp_rel"
    IFS= read -r _sp_line <&6 || return 1
    _sp_newhash=${_sp_line%% *}
    sha_valid "$_sp_newhash" && [ "$_sp_line" = "$_sp_newhash$_sp_sep$_sp_source" ] || return 1
    printf '%s%s%s\n' "$_sp_newhash" "$_sp_sep" "$_sp_source" >&7 || return 1
    _sp_count=$((_sp_count + 1))
    safe_chain "${_sp_target%/*}" || return 1
    _sp_kind=new _sp_actual=- _sp_oldsize=0 _sp_oldhash=- _sp_selected=1 _sp_cmp=1
    if exists "$_sp_target"; then
      _sp_kind=old
      regular "$_sp_target" && [ -r "$_sp_target" ] || return 1
      _sp_actual=$(mode_value "$_sp_target") || return 1
      mode_record_valid "$_sp_actual" || return 1
      _sp_oldsize=$(wc -c <"$_sp_target") || return 1
      _sp_oldsize=${_sp_oldsize#"${_sp_oldsize%%[! ]*}"}
      case "$_sp_oldsize" in ''|*[!0-9]*) return 1 ;; esac
      [ "$_sp_oldsize" -le 8388608 ] || return 1
      _sp_cmp=0
      cmp -s "$_sp_source" "$_sp_target" || _sp_cmp=$?
      case "$_sp_cmp" in
        0) _sp_oldhash=$_sp_newhash ;;
        1) _sp_oldhash=$(sha256_file "$_sp_target") || return 1 ;;
        *) return 1 ;;
      esac
      case "$_sp_cmp:$_sp_mode:$_sp_actual" in
        0:0755:-rwxr-xr-x|0:0644:-rw-r--r--) _sp_selected=0 ;;
      esac
    fi
    [ "${FULL-0}" = 0 ] || _sp_selected=1
    printf '%s|%s|%s|%s|%s|%s|%s\n' "$_sp_kind" "$_sp_actual" "$_sp_oldsize" \
      "$_sp_oldhash" "$_sp_newhash" "$_sp_rel" "$_sp_selected" || return 1
    [ "$_sp_selected" -eq 1 ] || continue
    _sp_size=$_sp_oldsize
    if [ "$_sp_cmp" -ne 0 ]; then _sp_size=$(wc -c <"$_sp_source") || return 1; fi
    case "$_sp_size" in ''|*[!0-9]*) return 1 ;; esac
    SELECTED_BYTES=$((SELECTED_BYTES + _sp_size))
    SELECTED="$SELECTED$_sp_rel|"
    REPLACEMENTS=$((REPLACEMENTS + 1))
  done <"$COHORT" 6<"$WORK/stage.hashes" 7>"$WORK/stage.hashes.expected" >"$WORK/classified" || return 1
  # Shell read can discard binary bytes. Require the complete backend output
  # to match the validated records byte for byte before accepting selection.
  [ "$_sp_count" -eq 58 ] && cmp -s "$WORK/stage.hashes.expected" "$WORK/stage.hashes" || return 1
  status SELECT "files=$_sp_count replacements=$REPLACEMENTS bytes=$SELECTED_BYTES" '' \
    "Checked $_sp_count files and selected $REPLACEMENTS replacements."
}
selective_originals_match() {
  while IFS='|' read -r _som_kind _som_mode _som_size _som_oldhash _som_newhash _som_rel; do
    _som_target="$MERV_BASE/$_som_rel"
    valid_rel "$_som_rel" && safe_chain "${_som_target%/*}" || return 1
    case "$_som_kind" in
      old)
        regular "$_som_target" && regular "$BACKUP/$_som_rel" &&
          cmp -s "$BACKUP/$_som_rel" "$_som_target" &&
          [ "$(mode_value "$_som_target")" = "$_som_mode" ] || return 1 ;;
      new) if exists "$_som_target"; then return 1; fi ;;
      *) return 1 ;;
    esac
  done <"$INDEX_FILE"
}
record_original_state() {
  _ros_all=1
  exec 3<"$INDEX_FILE" || return 1
  while IFS=' ' read -r _ros_newmode _ros_rel; do
    IFS='|' read -r _ros_kind _ros_oldmode _ros_size _ros_oldhash _ros_newhash _ros_path <&3 || { exec 3<&-; return 1; }
    [ "$_ros_rel" = "$_ros_path" ] || { exec 3<&-; return 1; }
    _ros_target="$MERV_BASE/$_ros_rel"
    safe_chain "${_ros_target%/*}" || { exec 3<&-; return 1; }
    case "$_ros_kind" in
      old)
        if ! regular "$_ros_target" || [ "$(sha256_file "$_ros_target" 2>/dev/null)" != "$_ros_oldhash" ] ||
           [ "$(mode_value "$_ros_target" 2>/dev/null)" != "$_ros_oldmode" ]; then _ros_all=0; fi ;;
      new) exists "$_ros_target" && _ros_all=0 ;;
      *) exec 3<&-; return 1 ;;
    esac
  done <"$COHORT"
  exec 3<&-
  [ "$_ros_all" -eq 1 ]
}
restore_entry() {
  owner_ok || return 1
  _re_kind="$1" _re_oldmode="$2" _re_size="$3" _re_oldhash="$4" _re_newhash="$5" _re_rel="$6" _re_newmode="$7"
  _re_target="$MERV_BASE/$_re_rel"
  _re_publish="$_re_target.mervlan-repair.$TXN_ID.publish.part"
  _re_restore="$_re_target.mervlan-repair.$TXN_ID.restore.part"
  safe_chain "${_re_target%/*}" || return 1
  for _re_tmp in "$_re_publish" "$_re_restore"; do
    if exists "$_re_tmp"; then
      regular "$_re_tmp" || return 1
      case "$_re_tmp" in
        "$_re_publish")
          [ "$(sha256_file "$_re_tmp" 2>/dev/null)" = "$_re_newhash" ] &&
            mode_ok "$_re_newmode" "$_re_tmp" || return 1 ;;
        "$_re_restore")
          [ "$_re_kind" = old ] &&
            [ "$(sha256_file "$_re_tmp" 2>/dev/null)" = "$_re_oldhash" ] &&
            [ "$(mode_value "$_re_tmp" 2>/dev/null)" = "$_re_oldmode" ] || return 1 ;;
      esac
      rm -f "$_re_tmp" || return 1
      exists "$_re_tmp" && return 1
    fi
  done
  case "$_re_kind" in
    old)
      if regular "$_re_target" &&
         [ "$(sha256_file "$_re_target" 2>/dev/null)" = "$_re_oldhash" ] &&
         [ "$(mode_value "$_re_target" 2>/dev/null)" = "$_re_oldmode" ]; then
        return 0
      fi
      if exists "$_re_target"; then
        regular "$_re_target" || return 1
        [ "$(sha256_file "$_re_target" 2>/dev/null)" = "$_re_newhash" ] &&
          mode_ok "$_re_newmode" "$_re_target" || return 1
      fi
      ensure_dir "${_re_target%/*}" || return 1
      cp -p "$BACKUP/$_re_rel" "$_re_restore" 2>/dev/null || return 1
      [ "$(sha256_file "$_re_restore" 2>/dev/null)" = "$_re_oldhash" ] &&
        [ "$(mode_value "$_re_restore" 2>/dev/null)" = "$_re_oldmode" ] || return 1
      owner_ok || return 1
      sync || return 1
      mv -f "$_re_restore" "$_re_target" || return 1
      regular "$_re_target" && [ "$(sha256_file "$_re_target")" = "$_re_oldhash" ] &&
        [ "$(mode_value "$_re_target")" = "$_re_oldmode" ] || return 1
      ;;
    new)
      if exists "$_re_target"; then
        regular "$_re_target" || return 1
        [ "$(sha256_file "$_re_target" 2>/dev/null)" = "$_re_newhash" ] &&
          mode_ok "$_re_newmode" "$_re_target" || return 1
        owner_ok || return 1
        rm -f "$_re_target" || return 1
      fi
      exists "$_re_target" && return 1
      ;;
    *) return 1 ;;
  esac
  return 0
}
destination_states_known() {
  exec 3<"$INDEX_FILE" || return 1
  while IFS=' ' read -r _dsk_mode _dsk_rel; do
    IFS='|' read -r _dsk_kind _dsk_oldmode _dsk_size _dsk_oldhash _dsk_newhash _dsk_path <&3 || { exec 3<&-; return 1; }
    [ "$_dsk_rel" = "$_dsk_path" ] || { exec 3<&-; return 1; }
    _dsk_target="$MERV_BASE/$_dsk_rel"
    safe_chain "${_dsk_target%/*}" || { exec 3<&-; return 1; }
    _dsk_publish="$_dsk_target.mervlan-repair.$TXN_ID.publish.part"
    _dsk_restore="$_dsk_target.mervlan-repair.$TXN_ID.restore.part"
    if exists "$_dsk_publish"; then
      regular "$_dsk_publish" &&
        [ "$(sha256_file "$_dsk_publish" 2>/dev/null)" = "$_dsk_newhash" ] &&
        mode_ok "$_dsk_mode" "$_dsk_publish" || { exec 3<&-; return 1; }
    fi
    if exists "$_dsk_restore"; then
      [ "$_dsk_kind" = old ] && regular "$_dsk_restore" &&
        [ "$(sha256_file "$_dsk_restore" 2>/dev/null)" = "$_dsk_oldhash" ] &&
        [ "$(mode_value "$_dsk_restore" 2>/dev/null)" = "$_dsk_oldmode" ] || { exec 3<&-; return 1; }
    fi
    if exists "$_dsk_target"; then
      regular "$_dsk_target" || { exec 3<&-; return 1; }
      _dsk_hash=$(sha256_file "$_dsk_target" 2>/dev/null) || { exec 3<&-; return 1; }
      _dsk_actual_mode=$(mode_value "$_dsk_target" 2>/dev/null) || { exec 3<&-; return 1; }
      case "$_dsk_kind" in
        old)
          { [ "$_dsk_hash" = "$_dsk_oldhash" ] && [ "$_dsk_actual_mode" = "$_dsk_oldmode" ]; } ||
          { [ "$_dsk_hash" = "$_dsk_newhash" ] && mode_ok "$_dsk_mode" "$_dsk_target"; } || {
            exec 3<&-; return 1;
          } ;;
        new)
          [ "$_dsk_hash" = "$_dsk_newhash" ] && mode_ok "$_dsk_mode" "$_dsk_target" || {
            exec 3<&-; return 1;
          } ;;
        *) exec 3<&-; return 1 ;;
      esac
    else
      [ "$_dsk_kind" = old ] || [ "$_dsk_kind" = new ] || { exec 3<&-; return 1; }
    fi
  done <"$COHORT"
  exec 3<&-
  return 0
}
restore_transaction() {
  local blocker=
  owner_ok || return 1
  backup_verify || return 1
  case "$JOURNAL_STATE" in prepared|publishing|rolled-back) : ;;
    committed) return 1 ;;
    *) return 1 ;;
  esac
  destination_states_known || return 1
  owner_ok && admission_runtime_owners "${1:-}" && [ -z "$blocker" ] && scan_processes || return 1
  status ROLLBACK "restoring transaction=$TXN_ID" '' 'Restoring the original files after a Repair failure…'
  exec 3<"$INDEX_FILE" || return 1
  while IFS=' ' read -r _rt_newmode _rt_rel; do
    IFS='|' read -r _rt_kind _rt_oldmode _rt_size _rt_oldhash _rt_newhash _rt_path <&3 || { exec 3<&-; return 1; }
    [ "$_rt_rel" = "$_rt_path" ] || { exec 3<&-; return 1; }
    restore_entry "$_rt_kind" "$_rt_oldmode" "$_rt_size" "$_rt_oldhash" \
      "$_rt_newhash" "$_rt_rel" "$_rt_newmode" || { exec 3<&-; return 1; }
  done <"$COHORT"
  exec 3<&-
  record_original_state || return 1
  sync && owner_ok && admission_runtime_owners "${1:-}" && [ -z "$blocker" ] && scan_processes && owner_ok || return 1
  [ "$JOURNAL_STATE" = rolled-back ] || journal_append state=rolled-back || return 1
  sync || return 1
  ROLLBACK_OK=1 TX=0
  status ROLLBACK 'all manifest targets match original bytes, modes and absent states' '' \
    'Repair restored and verified the original files. Waiting for the Update result…'
  return 0
}
publish_batch() {
  # All siblings in the batch are verified and flushed before any rename.
  sync || return 1
  while [ "$#" -gt 0 ]; do
    _pu_mode=$1 _pu_rel=$2
    shift 2
    while :; do
      IFS='|' read -r _pu_kind _pu_oldmode _pu_size _pu_oldhash _pu_newhash _pu_path <&4 || return 1
      publication_selected "$_pu_path" && break
    done
    [ "$_pu_rel" = "$_pu_path" ] || return 1
    _pu_target="$MERV_BASE/$_pu_rel"
    _pu_tmp="$_pu_target.mervlan-repair.$TXN_ID.publish.part"
    safe_chain "${_pu_target%/*}" && regular "$_pu_tmp" &&
      cmp -s "$STAGE/$_pu_rel" "$_pu_tmp" && mode_ok "$_pu_mode" "$_pu_tmp" || return 1
    case "$_pu_kind" in
      old) regular "$_pu_target" && [ "$(sha256_file "$_pu_target" 2>/dev/null)" = "$_pu_oldhash" ] &&
             [ "$(mode_value "$_pu_target" 2>/dev/null)" = "$_pu_oldmode" ] || return 1 ;;
      new) if exists "$_pu_target"; then return 1; fi ;;
      *) return 1 ;;
    esac
    if repair_test_fault "${MERV_REPAIR_TEST_PAUSE_AT:-}" "$((PUBLISHED+1))"; then sleep 30; fi
    repair_test_fault "${MERV_REPAIR_TEST_FAIL_AT:-}" "$((PUBLISHED+1))" && return 1
    # One scan at the first rename, even when flash requires one-file batches.
    if [ "$PUBLISHED" -eq 0 ]; then owner_ok && scan_processes || return 1; fi
    owner_ok || return 1
    mv -f "$_pu_tmp" "$_pu_target" || return 1
    regular "$_pu_target" && [ "$(sha256_file "$_pu_target" 2>/dev/null)" = "$_pu_newhash" ] &&
      mode_ok "$_pu_mode" "$_pu_target" || return 1
    repair_test_fault "${MERV_REPAIR_TEST_FAIL_AFTER_AT:-}" "$((PUBLISHED+1))" && return 1
    PUBLISHED=$((PUBLISHED + 1))
    VERIFIED=$((VERIFIED + 1))
    if [ $((PUBLISHED % 10)) -eq 0 ] || [ "$PUBLISHED" -eq "$REPLACEMENTS" ]; then
      status PUBLISH "replaced=$PUBLISHED verified=$VERIFIED/$STAGED_FILES" '' \
        "Replaced and verified $VERIFIED of $REPLACEMENTS selected files."
    fi
  done
}
prepare_publication() {
  set --
  while IFS=' ' read -r _pb_mode _pb_rel; do
    IFS='|' read -r _pb_kind _pb_oldmode _pb_size _pb_oldhash _pb_newhash _pb_path <&3 || return 1
    [ "$_pb_rel" = "$_pb_path" ] || return 1
    publication_selected "$_pb_rel" || continue
    _pb_target="$MERV_BASE/$_pb_rel" _pb_source="$STAGE/$_pb_rel"
    safe_chain "${_pb_target%/*}" && ensure_dir "${_pb_target%/*}" || return 1
    _pb_tmp="$_pb_target.mervlan-repair.$TXN_ID.publish.part"
    exists "$_pb_tmp" && return 1
    cp "$_pb_source" "$_pb_tmp" && chmod "$_pb_mode" "$_pb_tmp" || return 1
    regular "$_pb_tmp" && [ "$(sha256_file "$_pb_tmp" 2>/dev/null)" = "$_pb_newhash" ] &&
      mode_ok "$_pb_mode" "$_pb_tmp" || return 1
    set -- "$@" "$_pb_mode" "$_pb_rel"
    if [ "$_pb_batch" -eq 1 ]; then
      publish_batch "$@" || return 1
      set --
    fi
  done <"$COHORT"
  if [ "$#" -gt 0 ]; then publish_batch "$@" || return 1; fi
  [ "$PUBLISHED" -eq "$REPLACEMENTS" ] && [ "$VERIFIED" -eq "$REPLACEMENTS" ]
}
publication() {
  publication_batch_size
  if [ "$_pb_batch" -eq 58 ]; then
    backup_verify || return 1
  else
    backup_verify verify-stage || return 1
  fi
  journal_append state=publishing || return 1
  TX=1
  sync || return 1
  prepare_publication 3<"$INDEX_FILE" 4<"$INDEX_FILE"
}
publication_batch_size() {
  # Preserve the ordinary flash floor and allow 1 MiB for batch metadata.
  # With less spare space, keep the original one-sibling footprint.
  _pb_batch=1
  if [ "$flashfree" -ge "$((REPAIR_MIN_DEST_FREE_KIB + 1024 + (SELECTED_BYTES + 1023) / 1024))" ]; then
    _pb_batch=58
  fi
}
final_verify() {
  repair_web_progress VERIFY "Verifying all $STAGED_FILES staged files against the installation…"
  owner_ok && scan_processes || return 1
  while IFS=' ' read -r _fv_mode _fv_rel; do
    _fv_target="$MERV_BASE/$_fv_rel" _fv_source="$STAGE/$_fv_rel"
    safe_chain "${_fv_target%/*}" && regular "$_fv_target" &&
      cmp -s "$_fv_source" "$_fv_target" && mode_ok "$_fv_mode" "$_fv_target" || return 1
  done <"$COHORT"
  protected_unchanged
}
rollback() {
  owner_ok || return 1
  restore_transaction
}
create_recovery_work() {
  safe_chain "$MERV_REPAIR_TMP_ROOT" && [ -d "$MERV_REPAIR_TMP_ROOT" ] || return 1
  _crw_now=$(date +%s 2>/dev/null || printf '')
  case "$_crw_now" in ''|*[!0-9]*) return 1 ;; esac
  _crw_try=0 _crw_created=0
  while [ "$_crw_try" -lt 16 ]; do
    WORK="$MERV_REPAIR_TMP_ROOT/mervlan_recovery.$_crw_now.$$.$_crw_try"
    if (umask 077; mkdir "$WORK") 2>/dev/null; then _crw_created=1; break; fi
    _crw_try=$((_crw_try + 1))
  done
  [ "$_crw_created" -eq 1 ] || { WORK=; return 1; }
  [ -d "$WORK" ] && [ ! -L "$WORK" ] || return 1
  chmod 700 "$WORK" || return 1
  printf 'mervlan-repair-recovery-v1\n' >"$WORK/.owner" || return 1
  chmod 600 "$WORK/.owner" || return 1
  MANIFEST="$WORK/expected.manifest" COHORT="$WORK/cohort"
  write_contract || return 1
}
recover_main() {
  local blocker=
  _rm_id="${2:-}"
  case "$_rm_id" in mervlan.repair.*) : ;; *) return 2 ;; esac
  case "$_rm_id" in *..*|*/*|*[!A-Za-z0-9._-]*) return 2 ;; esac
  test_roots_valid || return 2
  MERV_REPAIR_BACKUP_ROOT=${MERV_REPAIR_BACKUP_ROOT%/}
  TXN_ID=$_rm_id TXN_DIR="$MERV_REPAIR_BACKUP_ROOT/$_rm_id"
  BACKUP="$TXN_DIR/original" INDEX_FILE="$TXN_DIR/index"
  READY_FILE="$TXN_DIR/READY" LEDGER="$TXN_DIR/journal" RECOVERY_HELPER="$TXN_DIR/recover.sh"
  safe_chain "$MERV_BASE" && [ -d "$MERV_BASE" ] &&
    safe_chain "$MERV_REPAIR_BACKUP_ROOT" && safe_chain "$TXN_DIR" || return 1
  create_recovery_work || return 1
  action_parent_check || return 1
  scan_processes || return 1
  acquire || return 1
  admission_runtime_owners restore && [ -z "$blocker" ] || {
    status REFUSED "${blocker:-reason=runtime_admission_unverifiable}"
    return 1
  }
  scan_processes || return 1
  backup_verify || { status REFUSED 'backup is incomplete or corrupt'; return 1; }
  case "$JOURNAL_STATE" in
    committed) status REFUSED 'committed repair is not eligible for rollback'; return 1 ;;
    rolled-back)
      record_original_state || return 1
      ROLLBACK_OK=1
      status RECOVERY 'previous rollback verified'
      ;;
    prepared|publishing)
      restore_transaction restore || { status RECOVERY 'unknown or unsafe destination state; evidence retained'; return 1; }
      ;;
    *) return 1 ;;
  esac
  owner_ok || return 1
  release || return 1
  COMMITTED=1
  status RECOVERY 'manifest originals restored; persistent evidence retained'
  return 0
}
repair_handoff_write() {
  [ "$REPAIR_LOG_CAPTURE_FAILED" -eq 0 ] || stop 'Repair log capture failed before bootstrap handoff'
  _rhw_engine="$SOURCE_ROOT/functions/update_mervlan_repair.sh"
  regular "$_rhw_engine" || return 1
  cmp -s "$0" "$_rhw_engine" || {
    status REFUSED 'downloaded Repair executable does not match trusted bootstrap'
    return 1
  }
  HANDOFF_START=$(proc_start "$$" "$MERV_REPAIR_OWNER_PROC_ROOT") || return 1
  HANDOFF_FILE="$WORK/.handoff"
  _rhw_tmp="$HANDOFF_FILE.tmp.$$"
  (umask 077
    printf 'format=2\nkind=%s\nidentity=%s\nroot=%s\npid=%s\nproc_start_time=%s\nfull=%s\n' \
      "$SOURCE_KIND" "$SOURCE_ID" "$ROOT" "$$" "$HANDOFF_START" "${FULL-0}" >"$_rhw_tmp"
  ) || return 1
  chmod 600 "$_rhw_tmp" && mv -f "$_rhw_tmp" "$HANDOFF_FILE" || return 1
  # The same PID consumes this scratch handoff immediately, before any transaction.
  exec /bin/sh "$_rhw_engine" --continue "$WORK"
}
repair_handoff_adopt() {
  WORK="${2:-}"
  case "$WORK" in "$MERV_REPAIR_TMP_ROOT"/mervlan_lean.*) : ;; *) return 1 ;; esac
  safe_chain "$WORK" && [ -d "$WORK" ] && [ ! -L "$WORK" ] || return 1
  regular "$WORK/.owner" && [ "$(cat "$WORK/.owner" 2>/dev/null)" = lean-repair-v1 ] || return 1
  regular "$WORK/.handoff" && [ "$(mode_value "$WORK/.handoff")" = -rw------- ] || return 1
  _rha_n=0 REF= ROOT= SOURCE_KIND= SOURCE_ID= _rha_pid= _rha_start= _rha_full=
  while IFS= read -r _rha_line || [ -n "$_rha_line" ]; do
    _rha_n=$((_rha_n + 1)); [ "$_rha_n" -le 7 ] || return 1
    case "$_rha_line" in
      format=2) [ "$_rha_n" -eq 1 ] || return 1 ;;
      kind=*) [ "$_rha_n" -eq 2 ] || return 1; SOURCE_KIND=${_rha_line#kind=} ;;
      identity=*) [ "$_rha_n" -eq 3 ] || return 1; SOURCE_ID=${_rha_line#identity=} ;;
      root=*) [ "$_rha_n" -eq 4 ] || return 1; ROOT=${_rha_line#root=} ;;
      pid=*) [ "$_rha_n" -eq 5 ] || return 1; _rha_pid=${_rha_line#pid=} ;;
      proc_start_time=*) [ "$_rha_n" -eq 6 ] || return 1; _rha_start=${_rha_line#proc_start_time=} ;;
      full=*) [ "$_rha_n" -eq 7 ] || return 1; _rha_full=${_rha_line#full=} ;;
      *) return 1 ;;
    esac
  done <"$WORK/.handoff"
  [ "$_rha_n" -eq 7 ] && [ "$_rha_full" = "${FULL-0}" ] || return 1
  case "$SOURCE_KIND" in
    commit) valid_ref "$SOURCE_ID" || return 1 ;;
    local) sha_valid "$SOURCE_ID" || return 1 ;;
    *) return 1 ;;
  esac
  case "$ROOT" in mervlan-[A-Za-z0-9._-]*) : ;; *) return 1 ;; esac
  [ "$_rha_pid" = "$$" ] && [ "$(proc_start "$$" "$MERV_REPAIR_OWNER_PROC_ROOT" 2>/dev/null)" = "$_rha_start" ] || return 1
  ARCHIVE="$WORK/snapshot.tar.gz" STAGE="$WORK/stage" BACKUP= MANIFEST="$WORK/expected.manifest"
  COHORT="$WORK/cohort" SOURCE_ROOT="$WORK/extract/$ROOT"
  regular "$ARCHIVE" && [ ! -L "$SOURCE_ROOT" ] && [ -d "$SOURCE_ROOT" ] || return 1
  if [ "$SOURCE_KIND" = local ]; then
    [ "$(sha256_file "$ARCHIVE")" = "$SOURCE_ID" ] || return 1
  fi
  regular "$SOURCE_ROOT/functions/update_mervlan_repair.manifest" || return 1
  regular "$SOURCE_ROOT/functions/update_mervlan_repair.sh" || return 1
  cmp -s "$0" "$SOURCE_ROOT/functions/update_mervlan_repair.sh" || return 1
  write_contract || return 1
  cmp -s "$MANIFEST" "$SOURCE_ROOT/functions/update_mervlan_repair.manifest" || return 1
  [ -d "$STAGE" ] && [ ! -L "$STAGE" ] && [ -d "$WORK/protected" ] &&
    [ ! -L "$WORK/protected" ] || return 1
  return 0
}
test_roots_valid() {
  case "$MERV_BASE" in
    /jffs/addons/mervlan)
      [ "${MERV_REPAIR_TEST_ONLY:-0}" = 0 ] || return 1
      [ "$MERV_REPAIR_BACKUP_ROOT" = /jffs/addons/mervlan_backups ] || return 1
      [ "$MERV_REPAIR_SNAPSHOT_BASE" = https://codeload.github.com/r80xcore/mervlan/tar.gz ] || return 1
      ;;
    /tmp/mervlan_standalone_fixture.*/jffs/addons/mervlan)
      [ "${MERV_REPAIR_TEST_ONLY:-0}" = 1 ] || return 1
      case "$MERV_REPAIR_BACKUP_ROOT" in /tmp/mervlan_standalone_fixture.*/jffs/addons/mervlan_backups) : ;; *) return 1 ;; esac
      [ "$MERV_REPAIR_PROC_ROOT" != /proc ] && [ "$MERV_REPAIR_MEMINFO" != /proc/meminfo ] || return 1
      ;;
    *) return 1 ;;
  esac
  [ "${MERV_REPAIR_SNAPSHOT_BASE#https://}" != "$MERV_REPAIR_SNAPSHOT_BASE" ] || return 1
  return 0
}
sequential_work_valid() {
  case "$1" in /tmp/mervlan-sequential-update.*) ;; *) return 1 ;; esac
  case "${1#/tmp/mervlan-sequential-update.}" in ''|*/*) return 1 ;; esac
  safe_chain "$1" && [ "$(mode_value "$1")" = drwx------ ]
}
sequential_state_clear() {
  local state="${MERV_BASE%/*}/mervlan_state" path
  standalone_update_fence_clear && safe_chain "$MERV_REPAIR_BACKUP_ROOT" || return 1
  for path in "$state/target-runtime.started" "$state"/update.prepare.* \
    "$MERV_REPAIR_BACKUP_ROOT/.mervlan.recovery" \
    "$MERV_REPAIR_BACKUP_ROOT"/.mervlan.new.* "$MERV_REPAIR_BACKUP_ROOT"/.mervlan.old.*; do
    standalone_state_absent "$path" || return 1
  done
}
sequential_prepare() {
  local rel log
  sequential_work_valid "$MERV_REPAIR_UPDATE_WORK" &&
    [ "$ACTION_PARENT" -eq 1 ] && sequential_state_clear && prior_transactions_clear || return 1
  grep -Fqx '# MerVLAN sequential Update contract: 1' "$STAGE/functions/update_mervlan.sh" &&
    grep -Fqx '# MerVLAN combined Update contract: owner-mutation-v1' "$STAGE/settings/lib_owner_lock.sh" &&
    grep -Fqx "$ROOT/functions/update_mervlan_manager.sh" "$WORK/names" &&
    tar -xzf "$ARCHIVE" -C "$WORK/extract" "$ROOT/functions/update_mervlan_manager.sh" &&
    regular "$SOURCE_ROOT/functions/update_mervlan_manager.sh" &&
    cmp -s "$SOURCE_ROOT/functions/update_mervlan_manager.sh" "$MERV_REPAIR_UPDATE_WORK/launch.sh" || return 1
  # Files that interpret the already active hooks, runtime guards and boot
  # state must retain the qualified implementation during the Repair gap.
  for rel in functions/mervlan_boot.sh functions/mervlan_boot_wrap.sh functions/heal_event.sh \
    templates/mervlan_templates.sh settings/var_settings.sh settings/lib_mervqt.sh \
    settings/lib_action_lock.sh settings/lib_identity.sh settings/lib_json.sh \
    settings/lib_update_state.sh settings/lib_maintenance_recovery.sh \
    settings/log_settings.sh settings/mac_shield_snapshot.sh; do
    safe_chain "$MERV_BASE/${rel%/*}" && regular "$MERV_BASE/$rel" &&
      cmp -s "$MERV_BASE/$rel" "$STAGE/$rel" || { status REFUSED "runtime contract differs: $rel"; return 1; }
  done
  [ "$REPAIR_LOG_CAPTURE_FAILED" -eq 0 ] && regular "$REPAIR_LOG_PREFIX" &&
    [ -r "$REPAIR_LOG_PREFIX" ] || stop 'Repair log capture failed: incomplete private transcript'
  ensure_dir "${REPAIR_CLI_LOG%/*}" || stop 'Repair log sink failed: unsafe or unavailable log directory'
  for log in "$REPAIR_CLI_LOG" "$REPAIR_VLAN_LOG"; do
    { ! exists "$log" || regular "$log"; } && (umask 022; : >>"$log") ||
      stop 'Repair log sink failed: CLI or VLAN Manager log is unavailable'
  done
  case "${MERV_REPAIR_UPDATE_LOG_POLICY:-keep}" in
    keep) ;;
    clear)
      for log in "${REPAIR_CLI_LOG%/*}"/*.log; do
        [ ! -L "$log" ] || stop 'Repair log sink failed: unsafe managed log symlink'
      done
      # Use only the staged logger, in a shell isolated from Repair's owners.
      (
        MERV_BASE=$STAGE
        . "$STAGE/settings/log_settings.sh" &&
        log_clear_all
      ) || stop 'Repair log clearing failed: log history may be partially cleared' ;;
    *) stop 'Repair log clearing failed: invalid policy' ;;
  esac
  # Claim the prefix before appending, so Manager can relay an unclaimed
  # refusal but cannot duplicate a prefix after a partial sink write.
  mv "$REPAIR_LOG_PREFIX" "$MERV_REPAIR_UPDATE_WORK/repair-publishing.log" ||
    stop_log_handoff 'Repair log capture failed: could not claim private transcript'
  REPAIR_LOG_PREFIX=
  cat "$MERV_REPAIR_UPDATE_WORK/repair-publishing.log" >>"$REPAIR_VLAN_LOG" ||
    stop_log_handoff 'Repair log sink failed while replaying early diagnostics'
  rm -f "$MERV_REPAIR_UPDATE_WORK/repair-publishing.log" ||
    stop_log_handoff 'Repair log capture failed: could not remove published transcript'
  UPDATE_LOG_READY=1
  status ADMISSION "standalone Repair admitted for ${SOURCE_ID}" '' 'Repair admitted. Checking installed files…'
}
sequential_inventory() {
  local mode rel target digest
  regular "$1" || return 1
  while IFS=' ' read -r mode rel; do
    target="$MERV_BASE/$rel"
    valid_rel "$rel" && safe_chain "${target%/*}" &&
      mode_ok "$mode" "$target" && digest=$(sha256_file "$target") || return 1
    printf '%s %s\n' "$digest" "$rel"
  done <"$1"
}
sequential_proof() {
  [ -n "${MERV_REPAIR_UPDATE_WORK:-}" ] || return 0
  owner_ok && sequential_work_valid "$MERV_REPAIR_UPDATE_WORK" &&
    (umask 077; set -C
      cat "$COHORT" >"$MERV_REPAIR_UPDATE_WORK/cohort" &&
        sequential_inventory "$COHORT" >"$MERV_REPAIR_UPDATE_WORK/verified"
    )
}
repair_run() {
  action_parent_check || {
    status ADMISSION 'admission=action_parent_invalid'
    stop 'Repair admission refused: action lock parent is malformed or unauthenticated'
  }
  acquire_with_wait || stop 'Repair admission refused: action, maintenance or Manager ownership is unavailable'
  if [ -n "${MERV_REPAIR_UPDATE_WORK:-}" ]; then
    sequential_prepare || stop 'Repair runtime compatibility refused: incompatible previous runtime or unresolved maintenance'
  fi
  protected_files || stop 'protected-state snapshot failed'
  SELECTED_BYTES=$STAGED_BYTES
  if [ "${FULL-0}" = 0 ]; then
    owner_ok && prior_transactions_clear || stop 'ownership lost or previous transaction unresolved'
    select_publication || stop 'installed target classification failed'
    if [ "$REPLACEMENTS" -eq 0 ]; then
      preflight && final_verify && owner_ok || stop 'selective no-op verification failed'
      sequential_proof || stop 'could not record the verified Update inputs'
      release || stop 'ownership release failed'
      status SUCCESS "files=$STAGED_FILES replaced=0 verified no-op" '' \
        "Repair verified $STAGED_FILES files. No replacements were needed. Waiting for Update…"
      return 0
    fi
  fi
  if [ "${FULL-0}" = 0 ]; then
    backup_files 5<"$WORK/classified"
  else
    backup_files
  fi || stop 'persistent manifest backup failed; no installed files were replaced'
  preflight || stop 'resource preflight before publication failed'
  publication || stop 'publication failed; rollback will be attempted'
  final_verify || stop 'final content, mode, protected-state or owner verification failed'
  sequential_proof || stop 'could not record the verified Update inputs'
  sync || stop 'could not durably flush verified replacement files'
  owner_ok && journal_append state=committed || stop 'could not durably mark the verified repair committed'
  COMMITTED=1 TX=0
  sync || stop 'could not durably finish the Repair transaction'
  retain_repair_backups || status RETENTION 'cleanup incomplete; committed Repair backup retained'
  owner_ok || stop 'ownership changed before release'
  release || stop 'ownership release failed'
  status SUCCESS "files=$STAGED_FILES backup=$TXN_ID replaced=$PUBLISHED" '' "Repair verified $STAGED_FILES files and replaced $PUBLISHED. Waiting for Update…"
}
cleanup() {
  _cleanup_rc=$?
  trap - 0 HUP INT TERM
  if [ "$COMMITTED" -ne 1 ] && [ "$TX" -eq 1 ]; then
    if owner_ok; then rollback || { status RECOVERY 'synchronous rollback incomplete; persistent evidence retained'; _cleanup_rc=1; }
    else status RECOVERY 'owner identity changed; rollback skipped and persistent evidence retained'; _cleanup_rc=1; fi
  fi
  if [ "$MANAGER_LOCKED" -eq 1 ] || [ "$MAINTENANCE_LOCKED" -eq 1 ] || [ "$ACTION_LOCKED" -eq 1 ]; then
    release || { status ERROR 'lock release failed; inspect lock ownership'; _cleanup_rc=1; }
  fi
  if [ -n "${WORK:-}" ] && [ -d "$WORK" ] && [ ! -L "$WORK" ]; then
    case "$WORK" in
      "$MERV_REPAIR_TMP_ROOT"/mervlan_lean.*|"$MERV_REPAIR_TMP_ROOT"/mervlan_recovery.*)
        if [ "$_cleanup_rc" -eq 0 ] && { [ "$COMMITTED" -eq 1 ] || [ "$ROLLBACK_OK" -eq 1 ] || [ "$TX" -eq 0 ]; }; then
          rm -rf "$WORK" 2>/dev/null || { status EVIDENCE "temporary workspace retained=$WORK"; _cleanup_rc=1; }
        else
          status EVIDENCE "temporary workspace retained=$WORK"
        fi ;;
      *) status EVIDENCE 'temporary workspace path was not recognized'; _cleanup_rc=1 ;;
    esac
  fi
  exit "$_cleanup_rc"
}
main() {
  local web_token
  case "${1:-}" in
    recover|--check-repair-state|--check-update-input) ;;
    *)
      if [ -n "${MERV_REPAIR_UPDATE_WORK:-}" ]; then
        REPAIR_LOG_PREFIX="$MERV_REPAIR_UPDATE_WORK/diagnostics"
      fi ;;
  esac
  if [ -n "$REPAIR_LOG_PREFIX" ]; then
    sequential_work_valid "$MERV_REPAIR_UPDATE_WORK" && regular "$REPAIR_LOG_PREFIX" || {
      REPAIR_LOG_PREFIX=
      stop 'Repair log capture failed: invalid private transcript'
    }
    web_token=${MERV_REPAIR_WEB_TOKEN:-}
    web_token=${web_token%-repair}
    case "$web_token" in
      ''|*[!0-9a-f]*) ;;
      *)
        if [ "${#web_token}" -eq 12 ] && [ "${MERV_REPAIR_WEB_TOKEN:-}" = "$web_token-repair" ] &&
           safe_chain "$MERV_REPAIR_UPDATE_WORK/settings" &&
           regular "$MERV_REPAIR_UPDATE_WORK/settings/lib_progress.sh" &&
           safe_chain /tmp/mervlan_tmp/progress; then
          REPAIR_WEB_TOKEN=$MERV_REPAIR_WEB_TOKEN
        fi ;;
    esac
  fi
  if [ "${1:-}" != recover ]; then
    case "${FULL-0}" in 0|1) : ;; *) stop 'FULL must be 0 or 1' ;; esac
  fi
  case "${1:-}" in
    --check-repair-state)
      [ "$#" -eq 1 ] && test_roots_valid && create_recovery_work && prior_transactions_clear
      ;;
    --resolve-update-ref)
      [ "$#" -eq 2 ] && parse_source "$2" && [ "$SOURCE_KIND" = commit ] ||
        stop 'Repair resolver refused: invalid source selector'
      test_roots_valid && create_work || stop 'Repair resolver refused: private workspace unavailable'
      repair_web_progress RESOLVE 'Resolving the selected Update source…'
      resolve_source || stop 'Repair resolver failed: source lookup did not return a valid commit'
      printf '%s\n' "$SOURCE_ID"
      ;;
    --check-update-input)
      [ "$#" -eq 2 ] && test_roots_valid && sequential_work_valid "$2" || return 1
      COHORT="$2/cohort"
      regular "$COHORT" &&
        sequential_state_clear && prior_transactions_clear &&
        regular "$2/verified" &&
        (umask 077; set -C; sequential_inventory "$COHORT" >"$2/readback") &&
        cmp -s "$2/readback" "$2/verified"
      ;;
    recover) recover_main "$@"; return $? ;;
    --continue)
      test_roots_valid || stop 'unsafe runtime roots'
      repair_handoff_adopt "$@" || stop 'same-snapshot handoff is invalid'
      stage_files || stop 'trusted snapshot staging failed'
      repair_run
      ;;
    *)
      parse_source "$@" || stop 'invalid or unsafe source selector'
      test_roots_valid || stop 'unsafe runtime roots'
      safe_chain "$MERV_BASE" && [ -d "$MERV_BASE" ] || stop 'unsafe or missing addon directory'
      case "${FULL:-0}" in
        1) preflight 'Preparing Full Repair. Checking memory and free space…' ;;
        0) preflight 'Preparing Adaptive Repair. Checking memory and free space…' ;;
      esac || stop 'resource preflight failed'
      create_work || stop 'private workspace unavailable or earlier work remains unresolved'
      if [ "$SOURCE_KIND" = local ]; then
        copy_local_archive || stop 'local archive copy or digest failed'
      else
        resolve_source || stop 'source ref resolution failed'
        fetch_archive || stop 'bounded immutable snapshot download failed'
      fi
      validate_archive || stop 'incompatible source: archive or trusted manifest validation failed'
      repair_handoff_write
      ;;
  esac
}
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
main "$@"
exit $?

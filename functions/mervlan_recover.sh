#!/bin/sh
#
# ============================================================================ #
#                - File: mervlan_recover.sh || version="0.22"                 #
# ============================================================================ #
# Standalone emergency recovery from a validated persistent MerVLAN backup.    #
# This file must remain usable when /jffs/addons/mervlan is missing or broken.  #
# ============================================================================ #
# MerVLAN combined Update contract: owner-mutation-v1

: "${MERVLAN_RECOVERY_BACKUP_ROOT:=/jffs/addons/mervlan_backups}"
: "${MERVLAN_RECOVERY_ACTIVE_ROOT:=/jffs/addons/mervlan}"
: "${MERVLAN_RECOVERY_TMP_ROOT:=/tmp/mervlan_recovery}"
: "${MERVLAN_RECOVERY_STATE_ROOT:=/jffs/addons/mervlan_state}"
: "${MERVLAN_RECOVERY_TEST_MODE:=0}"

RECOVERY_WORK="$MERVLAN_RECOVERY_TMP_ROOT/restore.$$"
RECOVERY_WORK_OWNED=0
RECOVERY_STAGE="$RECOVERY_WORK/stage"
RECOVERY_ORIGINAL="$RECOVERY_WORK/original"
RECOVERY_TREE=""
RECOVERY_JFFS_STAGE="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$$"
RECOVERY_JFFS_OLD="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$$"
RECOVERY_LOCK="${MERVLAN_RECOVERY_LOCK_OVERRIDE:-${MERVLAN_MAINTENANCE_LOCK_OVERRIDE:-${LOCKDIR:-/tmp/mervlan_tmp/locks}/mervlan_maintenance.lock}}"
RECOVERY_LOCK_OWNED=0
RECOVERY_LOCK_NONCE=""
RECOVERY_LOCK_START=""
RECOVERY_NONCE_SEQ="${RECOVERY_NONCE_SEQ:-0}"
RECOVERY_OWNER_TMP_SEQ="${RECOVERY_OWNER_TMP_SEQ:-0}"
RECOVERY_PRESERVE_JFFS=0
RECOVERY_REPLACED=0
RECOVERY_ROLLING_BACK=0
RECOVERY_RECOVERY_REQUIRED=0
RECOVERY_DURABLE_RECOVERY_OWNED=0
RECOVERY_EXISTING_DURABLE_RECOVERY=0
RECOVERY_EXISTING_UPDATE_RECOVERY=0
RECOVERY_TRUST_MODE=legacy
RECOVERY_TRUST_PRESENT=0
RECOVERY_TRUST_FILE=""
RECOVERY_TRUST_ORIGINAL_PRESENT=0
RECOVERY_TRUST_ORIGINAL_FILE=""
RECOVERY_STATE_HELPER="${MERVLAN_RECOVERY_STATE_HELPER:-$MERVLAN_RECOVERY_BACKUP_ROOT/recovery_state.sh}"
RECOVERY_UPDATE_STATE_HELPER="${MERVLAN_RECOVERY_UPDATE_STATE_HELPER:-$MERVLAN_RECOVERY_BACKUP_ROOT/update_state.sh}"

recovery_log() { printf '[MerVLAN recovery] %s\n' "$*"; }
recovery_error() { printf '[MerVLAN recovery] ERROR: %s\n' "$*" >&2; }

recovery_now() {
  recovery_now_value=$(date +%s 2>/dev/null || printf '')
  recovery_positive_uint "$recovery_now_value" || return 1
  printf '%s\n' "$recovery_now_value"
}

# Recovery must remain usable when the installed settings tree is missing or
# damaged.  Its small v2 protocol copy is intentionally not a second generic
# ownership framework; normal maintenance uses settings/lib_owner_lock.sh.
recovery_positive_uint() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  case "$1" in *[1-9]*) return 0 ;; *) return 1 ;; esac
}

recovery_nonce_valid() {
  case "${1:-}" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
  [ "${#1}" -le 160 ]
}

# Resolve paths one component at a time without following symlinks. Recovery
# runs precisely when the installed control plane may be damaged, so neither
# an absent parent nor a dangling link may be hidden behind `-e`/`mkdir -p`.
recovery_path_chain_safe() {
  recovery_chain_path="${1:-}"
  case "$recovery_chain_path" in
    ''|*..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;;
    /*) : ;;
    *) return 1 ;;
  esac
  recovery_chain_current=/
  recovery_chain_rest=${recovery_chain_path#/}
  while [ -n "$recovery_chain_rest" ]; do
    case "$recovery_chain_rest" in
      */*) recovery_chain_component=${recovery_chain_rest%%/*}; recovery_chain_rest=${recovery_chain_rest#*/} ;;
      *) recovery_chain_component=$recovery_chain_rest; recovery_chain_rest='' ;;
    esac
    case "$recovery_chain_component" in ''|.|..) return 1 ;; esac
    recovery_chain_current="$recovery_chain_current$recovery_chain_component"
    if ls -ld "$recovery_chain_current" >/dev/null 2>&1; then
      [ ! -L "$recovery_chain_current" ] && [ -d "$recovery_chain_current" ] || return 1
    fi
    recovery_chain_current="$recovery_chain_current/"
  done
  return 0
}

recovery_path_parent_prepare() {
  recovery_prepare_path="${1:-}"
  recovery_prepare_parent=${recovery_prepare_path%/*}
  [ -n "$recovery_prepare_parent" ] || recovery_prepare_parent=/
  recovery_path_chain_safe "$recovery_prepare_parent" || return 1
  recovery_chain_current=/
  recovery_chain_rest=${recovery_prepare_parent#/}
  while [ -n "$recovery_chain_rest" ]; do
    case "$recovery_chain_rest" in
      */*) recovery_chain_component=${recovery_chain_rest%%/*}; recovery_chain_rest=${recovery_chain_rest#*/} ;;
      *) recovery_chain_component=$recovery_chain_rest; recovery_chain_rest='' ;;
    esac
    recovery_chain_current="$recovery_chain_current$recovery_chain_component"
    if ! ls -ld "$recovery_chain_current" >/dev/null 2>&1; then
      mkdir "$recovery_chain_current" 2>/dev/null || return 1
    fi
    [ ! -L "$recovery_chain_current" ] && [ -d "$recovery_chain_current" ] || return 1
    recovery_chain_current="$recovery_chain_current/"
  done
  return 0
}

recovery_path_absent_authoritative() {
  recovery_absent_path="${1:-}"
  [ -n "$recovery_absent_path" ] || return 1
  ls -ld "$recovery_absent_path" >/dev/null 2>&1 && return 1
  recovery_absent_parent=${recovery_absent_path%/*}
  [ -n "$recovery_absent_parent" ] || recovery_absent_parent=/
  [ ! -L "$recovery_absent_parent" ] && [ -d "$recovery_absent_parent" ] &&
    [ -r "$recovery_absent_parent" ] && [ -x "$recovery_absent_parent" ]
}

recovery_path_present() {
  ls -ld "${1:-}" >/dev/null 2>&1
}

recovery_lock_path_valid() {
  case "$RECOVERY_LOCK" in
    /tmp/mervlan_tmp/locks/mervlan_maintenance.lock|/tmp/mervlan_tmp/selftest.*/*) ;;
    *) return 1 ;;
  esac
  case "$RECOVERY_LOCK" in */|*..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  recovery_path_chain_safe "$RECOVERY_LOCK"
}

recovery_proc_start() {
  recovery_pid="$1"
  recovery_positive_uint "$recovery_pid" || return 1
  recovery_stat=$(cat "/proc/$recovery_pid/stat" 2>/dev/null) || return 1
  case "$recovery_stat" in *") "*) recovery_tail=${recovery_stat##*) } ;; *) return 1 ;; esac
  recovery_start=$(printf '%s\n' "$recovery_tail" | awk '{print $20}')
  recovery_positive_uint "$recovery_start" || return 1
  printf '%s\n' "$recovery_start"
}

recovery_owner_v2_read() {
  recovery_owner_file="$1"
  RECOVERY_OWNER_PID=''; RECOVERY_OWNER_START=''; RECOVERY_OWNER_NONCE=''
  RECOVERY_OWNER_CREATED=''; RECOVERY_OWNER_HEARTBEAT=''
  [ ! -L "$recovery_owner_file" ] && [ -f "$recovery_owner_file" ] || return 1
  [ -r "$recovery_owner_file" ] || return 1
  recovery_owner_size=$(wc -c < "$recovery_owner_file" 2>/dev/null | awk '{print $1}') || return 1
  case "$recovery_owner_size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$recovery_owner_size" -gt 0 ] 2>/dev/null && [ "$recovery_owner_size" -le 512 ] 2>/dev/null || return 1
  LC_ALL=C grep -q '[^ -~]' "$recovery_owner_file" 2>/dev/null && return 1
  recovery_seen_pid=0; recovery_seen_start=0; recovery_seen_nonce=0
  recovery_seen_created=0; recovery_seen_heartbeat=0; recovery_lines=0
  while IFS= read -r recovery_line || [ -n "$recovery_line" ]; do
    recovery_lines=$((recovery_lines + 1))
    case "$recovery_line" in
      pid=*) [ "$recovery_seen_pid" -eq 0 ] || return 1; recovery_seen_pid=1; recovery_pid=${recovery_line#pid=} ;;
      proc_start_time=*) [ "$recovery_seen_start" -eq 0 ] || return 1; recovery_seen_start=1; recovery_start=${recovery_line#proc_start_time=} ;;
      owner_nonce=*) [ "$recovery_seen_nonce" -eq 0 ] || return 1; recovery_seen_nonce=1; recovery_nonce=${recovery_line#owner_nonce=} ;;
      created=*) [ "$recovery_seen_created" -eq 0 ] || return 1; recovery_seen_created=1; recovery_created=${recovery_line#created=} ;;
      heartbeat=*) [ "$recovery_seen_heartbeat" -eq 0 ] || return 1; recovery_seen_heartbeat=1; recovery_heartbeat=${recovery_line#heartbeat=} ;;
      *) return 1 ;;
    esac
  done < "$recovery_owner_file" || return 1
  [ "$recovery_lines" -eq 5 ] && [ "$recovery_seen_pid" -eq 1 ] &&
    [ "$recovery_seen_start" -eq 1 ] && [ "$recovery_seen_nonce" -eq 1 ] &&
    [ "$recovery_seen_created" -eq 1 ] && [ "$recovery_seen_heartbeat" -eq 1 ] || return 1
  recovery_positive_uint "$recovery_pid" && recovery_positive_uint "$recovery_start" &&
    recovery_nonce_valid "$recovery_nonce" && recovery_positive_uint "$recovery_created" &&
    recovery_positive_uint "$recovery_heartbeat" || return 1
  RECOVERY_OWNER_PID="$recovery_pid"; RECOVERY_OWNER_START="$recovery_start"
  RECOVERY_OWNER_NONCE="$recovery_nonce"; RECOVERY_OWNER_CREATED="$recovery_created"
  RECOVERY_OWNER_HEARTBEAT="$recovery_heartbeat"
}

# This exact four-field compatibility reader belongs only to emergency
# maintenance recovery.  Do not migrate it to the generic owner library.
recovery_owner_legacy_read() {
  recovery_owner_file="$1"
  RECOVERY_OWNER_PID=''; RECOVERY_OWNER_START=''; RECOVERY_OWNER_NONCE=''; RECOVERY_OWNER_CREATED=''
  [ ! -L "$recovery_owner_file" ] && [ -f "$recovery_owner_file" ] || return 1
  [ -r "$recovery_owner_file" ] || return 1
  recovery_owner_size=$(wc -c < "$recovery_owner_file" 2>/dev/null | awk '{print $1}') || return 1
  case "$recovery_owner_size" in ''|*[!0-9]*) return 1 ;; esac
  [ "$recovery_owner_size" -gt 0 ] 2>/dev/null && [ "$recovery_owner_size" -le 512 ] 2>/dev/null || return 1
  LC_ALL=C grep -q '[^ -~]' "$recovery_owner_file" 2>/dev/null && return 1
  recovery_seen_pid=0; recovery_seen_start=0; recovery_seen_nonce=0; recovery_seen_created=0; recovery_lines=0
  while IFS= read -r recovery_line || [ -n "$recovery_line" ]; do
    recovery_lines=$((recovery_lines + 1))
    case "$recovery_line" in
      pid=*) [ "$recovery_seen_pid" -eq 0 ] || return 1; recovery_seen_pid=1; recovery_pid=${recovery_line#pid=} ;;
      start=*) [ "$recovery_seen_start" -eq 0 ] || return 1; recovery_seen_start=1; recovery_start=${recovery_line#start=} ;;
      nonce=*) [ "$recovery_seen_nonce" -eq 0 ] || return 1; recovery_seen_nonce=1; recovery_nonce=${recovery_line#nonce=} ;;
      created=*) [ "$recovery_seen_created" -eq 0 ] || return 1; recovery_seen_created=1; recovery_created=${recovery_line#created=} ;;
      *) return 1 ;;
    esac
  done < "$recovery_owner_file" || return 1
  [ "$recovery_lines" -eq 4 ] && [ "$recovery_seen_pid" -eq 1 ] &&
    [ "$recovery_seen_start" -eq 1 ] && [ "$recovery_seen_nonce" -eq 1 ] && [ "$recovery_seen_created" -eq 1 ] || return 1
  recovery_positive_uint "$recovery_pid" && recovery_positive_uint "$recovery_start" &&
    recovery_nonce_valid "$recovery_nonce" && recovery_positive_uint "$recovery_created" || return 1
  RECOVERY_OWNER_PID="$recovery_pid"; RECOVERY_OWNER_START="$recovery_start"
  RECOVERY_OWNER_NONCE="$recovery_nonce"; RECOVERY_OWNER_CREATED="$recovery_created"
}

recovery_lock_read() {
  RECOVERY_LOCK_FORMAT=''
  recovery_lock_path_valid || return 1
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] || return 1
  recovery_owner_v2_read "$RECOVERY_LOCK/owner" && { RECOVERY_LOCK_FORMAT=v2; return 0; }
  # A malformed v2 candidate may not silently fall through to legacy parsing.
  grep -q '^\(proc_start_time\|owner_nonce\|heartbeat\)=' "$RECOVERY_LOCK/owner" 2>/dev/null && return 1
  recovery_owner_legacy_read "$RECOVERY_LOCK/owner" && { RECOVERY_LOCK_FORMAT=legacy; return 0; }
  return 1
}

recovery_lock_owner_state() {
  recovery_lock_read || { printf 'malformed'; return 0; }
  recovery_actual_start=$(recovery_proc_start "$RECOVERY_OWNER_PID" 2>/dev/null) || recovery_actual_start=
  if recovery_positive_uint "$recovery_actual_start"; then
    [ "$recovery_actual_start" = "$RECOVERY_OWNER_START" ] || { printf 'reused'; return 0; }
    kill -0 "$RECOVERY_OWNER_PID" 2>/dev/null && { printf 'live'; return 0; }
    printf 'unknown'
  elif kill -0 "$RECOVERY_OWNER_PID" 2>/dev/null ||
       ! recovery_path_absent_authoritative "/proc/$RECOVERY_OWNER_PID"; then
    printf 'unknown'
  else
    printf 'dead'
  fi
}

recovery_lock_quarantine() {
  recovery_quarantine_reason="$1"; recovery_quarantine_attempt="$2"
  recovery_lock_path_valid || return 1
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] || return 1
  recovery_lock_read || return 1
  recovery_lock_state=$(recovery_lock_owner_state)
  case "$recovery_quarantine_reason:$recovery_lock_state" in
    dead:dead|reused:reused|dead:reused|reused:dead) ;;
    *) return 1 ;;
  esac
  recovery_now_value=$(recovery_now 2>/dev/null) || return 1
  recovery_quarantine="${RECOVERY_LOCK}.quarantine.${recovery_quarantine_reason}.$$.${recovery_now_value}.${recovery_quarantine_attempt}"
  recovery_path_chain_safe "$recovery_quarantine" &&
    recovery_path_absent_authoritative "$recovery_quarantine" || return 1
  mv "$RECOVERY_LOCK" "$recovery_quarantine" 2>/dev/null
}

recovery_nonce_next() {
  recovery_start=$(recovery_proc_start "$$" 2>/dev/null) || return 1
  case "$RECOVERY_NONCE_SEQ" in ''|*[!0-9]*) RECOVERY_NONCE_SEQ=0 ;; esac
  RECOVERY_NONCE_SEQ=$((RECOVERY_NONCE_SEQ + 1))
  recovery_now_value=$(recovery_now 2>/dev/null) || return 1
  RECOVERY_NEXT_NONCE="${recovery_now_value}.$$.${recovery_start}.${RECOVERY_NONCE_SEQ}"
  recovery_nonce_valid "$RECOVERY_NEXT_NONCE"
}

recovery_owner_v2_write_atomic() {
  recovery_write_pid="$1"; recovery_write_start="$2"; recovery_write_nonce="$3"
  recovery_write_created="$4"; recovery_write_heartbeat="$5"
  recovery_positive_uint "$recovery_write_pid" && recovery_positive_uint "$recovery_write_start" &&
    recovery_nonce_valid "$recovery_write_nonce" && recovery_positive_uint "$recovery_write_created" && recovery_positive_uint "$recovery_write_heartbeat" || return 1
  recovery_lock_path_valid || return 1
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] || return 1
  recovery_path_absent_authoritative "$RECOVERY_LOCK/owner" || return 1
  case "$RECOVERY_OWNER_TMP_SEQ" in ''|*[!0-9]*) RECOVERY_OWNER_TMP_SEQ=0 ;; esac
  RECOVERY_OWNER_TMP_SEQ=$((RECOVERY_OWNER_TMP_SEQ + 1))
  recovery_tmp="$RECOVERY_LOCK/.owner.tmp.$$.$RECOVERY_OWNER_TMP_SEQ"
  recovery_path_chain_safe "$recovery_tmp" || return 1
  recovery_path_absent_authoritative "$recovery_tmp" || return 1
  ( umask 077
    printf 'pid=%s\nproc_start_time=%s\nowner_nonce=%s\ncreated=%s\nheartbeat=%s\n' \
      "$recovery_write_pid" "$recovery_write_start" "$recovery_write_nonce" "$recovery_write_created" "$recovery_write_heartbeat" > "$recovery_tmp"
  ) 2>/dev/null || { rm -f "$recovery_tmp" 2>/dev/null; return 1; }
  chmod 600 "$recovery_tmp" 2>/dev/null || { rm -f "$recovery_tmp" 2>/dev/null; return 1; }
  recovery_owner_v2_read "$recovery_tmp" 2>/dev/null || { rm -f "$recovery_tmp" 2>/dev/null; return 1; }
  mv -f "$recovery_tmp" "$RECOVERY_LOCK/owner" 2>/dev/null || { rm -f "$recovery_tmp" 2>/dev/null; return 1; }
}

# Keep this sibling guard compatible with lib_owner_lock.sh and Repair.
# Never reclaim a guard left by an interrupted mutation.
recovery_lock_mutate() {
  local guard="$RECOVERY_LOCK.mutation" wait="$1" rc=0
  shift
  if ! mkdir "$guard" 2>/dev/null; then
    if [ "$wait" != 1 ] || [ -L "$guard" ] || [ ! -d "$guard" ]; then
      recovery_error "Recovery lock mutation guard unavailable: $guard"
      return 1
    fi
    sleep 1
    mkdir "$guard" 2>/dev/null || {
      recovery_error "Recovery lock mutation guard unavailable: $guard"
      return 1
    }
  fi
  "$@" || rc=$?
  rmdir "$guard" 2>/dev/null || {
    recovery_error "Recovery lock mutation guard retained: $guard"
    return 1
  }
  return "$rc"
}

recovery_acquire_lock() {
  recovery_lock_path_valid || { recovery_error "Unsafe recovery lock path; refusing to run."; return 1; }
  recovery_path_parent_prepare "$RECOVERY_LOCK" || {
    recovery_error "Recovery lock parent is unavailable or obstructed; refusing to run."
    return 1
  }
  recovery_lock_mutate 0 recovery_acquire_lock_locked
}

recovery_acquire_lock_locked() {
  recovery_attempt=0
  while ! mkdir "$RECOVERY_LOCK" 2>/dev/null; do
    recovery_lock_state=$(recovery_lock_owner_state)
    case "$recovery_lock_state" in
      live)
        recovery_error "Another MerVLAN update, backup, restore, or deletion is already running."
        return 1
        ;;
      dead|reused)
        recovery_lock_quarantine "$recovery_lock_state" "$recovery_attempt" || return 1
        recovery_attempt=$((recovery_attempt + 1))
        [ "$recovery_attempt" -lt 8 ] || return 1
        ;;
      malformed|unknown|*)
        recovery_error "Recovery lock owner metadata is unknown; refusing to reclaim it."
        return 1
        ;;
    esac
  done
  recovery_lock_start=$(recovery_proc_start "$$" 2>/dev/null) || {
    if ! rmdir "$RECOVERY_LOCK" 2>/dev/null; then recovery_error "Could not remove the unowned recovery lock directory"; fi
    return 1
  }
  recovery_nonce_next || {
    if ! rmdir "$RECOVERY_LOCK" 2>/dev/null; then recovery_error "Could not remove the failed recovery lock directory"; fi
    return 1
  }
  recovery_lock_now=$(recovery_now 2>/dev/null) || { rmdir "$RECOVERY_LOCK" 2>/dev/null || :; return 1; }
  recovery_owner_v2_write_atomic "$$" "$recovery_lock_start" "$RECOVERY_NEXT_NONCE" "$recovery_lock_now" "$recovery_lock_now" || {
    rm -f "$RECOVERY_LOCK/owner" 2>/dev/null || :
    if ! rmdir "$RECOVERY_LOCK" 2>/dev/null; then recovery_error "Could not remove the failed recovery lock directory"; fi
    return 1
  }
  RECOVERY_LOCK_NONCE="$RECOVERY_NEXT_NONCE"
  RECOVERY_LOCK_START="$recovery_lock_start"
  RECOVERY_LOCK_OWNED=1
  return 0
}

recovery_release_lock() {
  [ "$RECOVERY_LOCK_OWNED" = "1" ] || return 0
  recovery_lock_path_valid || return 1
  recovery_lock_mutate 1 recovery_release_lock_locked
}

recovery_release_lock_locked() {
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] || return 1
  [ ! -L "$RECOVERY_LOCK/owner" ] && [ -f "$RECOVERY_LOCK/owner" ] || return 1
  recovery_owner_v2_read "$RECOVERY_LOCK/owner" || return 1
  recovery_current_start=$(recovery_proc_start "$$" 2>/dev/null) || return 1
  [ "$RECOVERY_OWNER_PID" = "$$" ] && [ "$RECOVERY_OWNER_START" = "$recovery_current_start" ] && \
    [ -n "$RECOVERY_LOCK_NONCE" ] && [ "$RECOVERY_OWNER_NONCE" = "$RECOVERY_LOCK_NONCE" ] || return 1
  recovery_release_pid="$RECOVERY_OWNER_PID"
  recovery_release_start="$RECOVERY_OWNER_START"
  recovery_release_nonce="$RECOVERY_OWNER_NONCE"
  recovery_release_created="$RECOVERY_OWNER_CREATED"
  recovery_release_heartbeat="$RECOVERY_OWNER_HEARTBEAT"
  recovery_release_parent=${RECOVERY_LOCK%/*}
  [ ! -L "$recovery_release_parent" ] && [ -d "$recovery_release_parent" ] || return 1
  for recovery_sidecar in pid proc_start_time owner_nonce created heartbeat; do
    if ls -ld "$RECOVERY_LOCK/$recovery_sidecar" >/dev/null 2>&1; then
      [ ! -L "$RECOVERY_LOCK/$recovery_sidecar" ] && [ -f "$RECOVERY_LOCK/$recovery_sidecar" ] || return 1
    fi
  done
  case "$RECOVERY_OWNER_TMP_SEQ" in ''|*[!0-9]*) RECOVERY_OWNER_TMP_SEQ=0 ;; esac
  RECOVERY_OWNER_TMP_SEQ=$((RECOVERY_OWNER_TMP_SEQ + 1))
  recovery_restore="${RECOVERY_LOCK%/*}/.${RECOVERY_LOCK##*/}.owner.restore.$$.${RECOVERY_OWNER_TMP_SEQ}"
  recovery_path_chain_safe "$recovery_restore" || return 1
  recovery_path_absent_authoritative "$recovery_restore" || return 1
  cp -p "$RECOVERY_LOCK/owner" "$recovery_restore" 2>/dev/null || return 1
  recovery_owner_v2_read "$recovery_restore" 2>/dev/null || { rm -f "$recovery_restore" 2>/dev/null; return 1; }
  [ "$RECOVERY_OWNER_PID" = "$recovery_release_pid" ] &&
    [ "$RECOVERY_OWNER_START" = "$recovery_release_start" ] &&
    [ "$RECOVERY_OWNER_NONCE" = "$recovery_release_nonce" ] &&
    [ "$RECOVERY_OWNER_CREATED" = "$recovery_release_created" ] &&
    [ "$RECOVERY_OWNER_HEARTBEAT" = "$recovery_release_heartbeat" ] || {
      rm -f "$recovery_restore" 2>/dev/null || :
      return 1
    }
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] &&
    [ ! -L "$RECOVERY_LOCK/owner" ] && [ -f "$RECOVERY_LOCK/owner" ] || {
      rm -f "$recovery_restore" 2>/dev/null || :
      return 1
    }
  recovery_owner_v2_read "$RECOVERY_LOCK/owner" 2>/dev/null || {
    rm -f "$recovery_restore" 2>/dev/null || :
    return 1
  }
  [ "$RECOVERY_OWNER_PID" = "$recovery_release_pid" ] &&
    [ "$RECOVERY_OWNER_START" = "$recovery_release_start" ] &&
    [ "$RECOVERY_OWNER_NONCE" = "$recovery_release_nonce" ] &&
    [ "$RECOVERY_OWNER_CREATED" = "$recovery_release_created" ] &&
    [ "$RECOVERY_OWNER_HEARTBEAT" = "$recovery_release_heartbeat" ] || {
      rm -f "$recovery_restore" 2>/dev/null || :
      return 1
    }
  for recovery_sidecar in pid proc_start_time owner_nonce created heartbeat; do
    if ls -ld "$RECOVERY_LOCK/$recovery_sidecar" >/dev/null 2>&1; then
      [ ! -L "$RECOVERY_LOCK/$recovery_sidecar" ] && [ -f "$RECOVERY_LOCK/$recovery_sidecar" ] || {
        rm -f "$recovery_restore" 2>/dev/null || :
        return 1
      }
    fi
  done
  rm -f "$RECOVERY_LOCK/owner" 2>/dev/null || { rm -f "$recovery_restore" 2>/dev/null; return 1; }
  if ! rmdir "$RECOVERY_LOCK" 2>/dev/null; then
    if [ -d "$RECOVERY_LOCK" ] && [ ! -L "$RECOVERY_LOCK" ] &&
       ! ls -ld "$RECOVERY_LOCK/owner" >/dev/null 2>&1; then
      mv -f "$recovery_restore" "$RECOVERY_LOCK/owner" 2>/dev/null || return 1
    else
      rm -f "$recovery_restore" 2>/dev/null || :
      return 1
    fi
    return 1
  fi
  rm -f "$recovery_restore" 2>/dev/null || :
  RECOVERY_LOCK_OWNED=0
  RECOVERY_LOCK_NONCE=""
  RECOVERY_LOCK_START=""
}

# Export one authenticated child context for the entire Recovery transaction.
# The environment is only a transport for the exact owner tuple; every child
# still revalidates the live owner record before it mutates anything.
recovery_export_maintenance_context() {
  [ "$RECOVERY_LOCK_OWNED" = "1" ] || return 1
  recovery_lock_path_valid || return 1
  [ ! -L "$RECOVERY_LOCK" ] && [ -d "$RECOVERY_LOCK" ] || return 1
  [ ! -L "$RECOVERY_LOCK/owner" ] && [ -f "$RECOVERY_LOCK/owner" ] || return 1
  recovery_owner_v2_read "$RECOVERY_LOCK/owner" || return 1
  recovery_export_start="$RECOVERY_LOCK_START"
  recovery_export_nonce="$RECOVERY_LOCK_NONCE"
  recovery_positive_uint "$recovery_export_start" || return 1
  recovery_nonce_valid "$recovery_export_nonce" || return 1
  recovery_current_start=$(recovery_proc_start "$$" 2>/dev/null) || return 1
  [ "$RECOVERY_OWNER_PID" = "$$" ] || return 1
  [ "$RECOVERY_OWNER_START" = "$recovery_current_start" ] || return 1
  [ "$RECOVERY_OWNER_START" = "$recovery_export_start" ] || return 1
  [ "$RECOVERY_OWNER_NONCE" = "$recovery_export_nonce" ] || return 1
  MERV_MAINTENANCE_DELEGATED=1
  MERV_MAINTENANCE_DELEGATION_KIND=recovery
  MERV_RECOVERY_DELEGATION=1
  MERV_MAINTENANCE_OWNER_PID="$$"
  MERV_MAINTENANCE_OWNER_START="$recovery_export_start"
  MERV_MAINTENANCE_OWNER_NONCE="$recovery_export_nonce"
  MERVLAN_RECOVERY_LOCK_OVERRIDE="$RECOVERY_LOCK"
  export MERV_MAINTENANCE_DELEGATED MERV_MAINTENANCE_DELEGATION_KIND \
    MERV_RECOVERY_DELEGATION MERV_MAINTENANCE_OWNER_PID \
    MERV_MAINTENANCE_OWNER_START MERV_MAINTENANCE_OWNER_NONCE \
    MERVLAN_RECOVERY_LOCK_OVERRIDE
  return 0
}

recovery_path_size_kb() {
  recovery_size=$(du -sk "$1" 2>/dev/null | awk 'NR == 1 { print $1 }')
  case "$recovery_size" in ''|*[!0-9]*) recovery_size=0 ;; esac
  printf '%s' "$recovery_size"
}

recovery_require_space() {
  recovery_space_path="$1"
  recovery_required="$2"
  recovery_label="$3"
  recovery_stats=$(df -Pk "$recovery_space_path" 2>/dev/null | awk 'NR == 2 { print $2 "|" $4 }')
  recovery_total=${recovery_stats%%|*}
  recovery_available=${recovery_stats#*|}
  case "$recovery_total" in ''|*[!0-9]*) recovery_error "Could not measure $recovery_label space."; return 1 ;; esac
  case "$recovery_available" in ''|*[!0-9]*) recovery_error "Could not measure available $recovery_label space."; return 1 ;; esac
  recovery_reserve=$((recovery_total / 20))
  [ "$recovery_reserve" -ge 2048 ] || recovery_reserve=2048
  recovery_needed=$((recovery_required + recovery_reserve))
  if [ "$recovery_available" -lt "$recovery_needed" ]; then
    recovery_error "Not enough $recovery_label space: need ${recovery_needed} KB including reserve; ${recovery_available} KB is available."
    return 1
  fi
}

recovery_archive_id_valid() {
  case "$1" in ''|*/*|*..*|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) return 1 ;; esac
  printf '%s\n' "$1" | grep -Eq '^mervlan\.backup\.[A-Za-z0-9_-]+\.tar\.gz$|^mervlan\.manual\.backup\.[0-9]{8}-[0-9]{6}\.[A-Za-z0-9][A-Za-z0-9_-]{0,23}\.tar\.gz$'
}

recovery_path_safe() {
  case "$1" in
    "$MERVLAN_RECOVERY_TMP_ROOT"/restore.*|"$MERVLAN_RECOVERY_TMP_ROOT"/restore.*/*) return 0 ;;
    *) return 1 ;;
  esac
}

recovery_workspace_prepare() {
  recovery_path_chain_safe "$MERVLAN_RECOVERY_TMP_ROOT" || return 1
  recovery_path_parent_prepare "$RECOVERY_WORK" || return 1
  recovery_path_absent_authoritative "$RECOVERY_WORK" || return 1
  mkdir "$RECOVERY_WORK" 2>/dev/null || return 1
  RECOVERY_WORK_OWNED=1
  [ ! -L "$RECOVERY_WORK" ] && [ -d "$RECOVERY_WORK" ] || return 1
  chmod 700 "$RECOVERY_WORK" 2>/dev/null || return 1
}

recovery_load_durable_state() {
  MERV_MAINTENANCE_RECOVERY_ROOT="$MERVLAN_RECOVERY_BACKUP_ROOT"
  MERV_MAINTENANCE_RECOVERY_MARKER="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery"
  [ -r "$RECOVERY_STATE_HELPER" ] || return 1
  [ -n "${LIB_MAINTENANCE_RECOVERY_LOADED:-}" ] || . "$RECOVERY_STATE_HELPER" || return 1
}

# Recovery may run after the active tree was damaged, so use the atomically
# published copy beside the backup archive rather than trusting that tree.
recovery_update_digest() {
  local value
  [ ! -L "$1" ] && [ -f "$1" ] || return 1
  if type sha256sum >/dev/null 2>&1; then
    value=$(sha256sum "$1") || return 1
    printf '%s\n' "${value%% *}"
  else
    value=$(openssl dgst -sha256 "$1" 2>/dev/null) || return 1
    printf '%s\n' "${value##* }"
  fi
}

# Locate the metadata by reading only the bounded journal fields needed to
# verify the cache. The authenticated reader still validates the entire record.
recovery_combined_cache_inputs() {
  local record=$1 binding id meta digest values rest
  local recover original_state target_state original_maint target_maint
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  recovery_path_chain_safe "${record%/*}" && [ ! -L "$record" ] && [ -f "$record" ] &&
  [ "$(wc -c <"$record")" -le 4096 ] || return 1
  binding=$(LC_ALL=C awk '
    NR==1 && $0!="format=2" { bad=1 }
    NR==6 && /^backup_id=mervlan[.]backup[.][A-Za-z0-9_-]+[.]tar[.]gz$/ { id=substr($0,11) }
    NR==8 && /^backup_meta_sha256=[0-9a-f]+$/ && length($0)==83 { digest=substr($0,20) }
    END { if (bad || NR!=12 || !id || !digest) exit 1; print id, digest }
  ' "$record") || return 1
  id=${binding%% *}; meta="$MERVLAN_RECOVERY_BACKUP_ROOT/$id.meta"
  [ "$(recovery_update_digest "$meta")" = "${binding#* }" ] &&
  [ "$(wc -c <"$meta")" -le 1024 ] || return 1
  values=$(LC_ALL=C awk -F= '
    $1=="combined_recovery" {
      if (seen++ || NF!=2 || split($2, fields, ":")!=7) bad=1
      for (i=1; i<=7; i++) if (length(fields[i])!=64 || fields[i] !~ /^[0-9a-f]+$/) bad=1
      value=$2
    }
    END { if (bad) exit 1; if (seen) print value }
  ' "$meta") || return 1
  [ "$(recovery_update_digest "$meta")" = "${binding#* }" ] || return 1
  [ -n "$values" ] || return 2
  IFS=: read -r recover original_state target_state original_maint target_maint \
    RECOVERY_BOUND_TARGET_IDENTITY RECOVERY_BOUND_TARGET_OWNER rest <<MERV_CACHE_INPUTS
$values
MERV_CACHE_INPUTS
  [ "$(recovery_update_digest "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh")" = "$recover" ] &&
  { [ "${MERVLAN_RECOVERY_SOURCE_ONLY:-0}" = 1 ] || [ "$(recovery_update_digest "$0")" = "$recover" ]; } &&
  digest=$(recovery_update_digest "$RECOVERY_UPDATE_STATE_HELPER") &&
  { [ "$digest" = "$original_state" ] || [ "$digest" = "$target_state" ]; } &&
  digest=$(recovery_update_digest "$RECOVERY_STATE_HELPER") &&
  { [ "$digest" = "$original_maint" ] || [ "$digest" = "$target_maint" ]; }
}

recovery_load_update_state() {
  local header digest record quiesce cache_status=0
  RECOVERY_BOUND_TARGET_IDENTITY= RECOVERY_BOUND_TARGET_OWNER=
  MERV_STATE_ROOT="$MERVLAN_RECOVERY_STATE_ROOT"
  MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
  MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
  [ -r "$RECOVERY_UPDATE_STATE_HELPER" ] || return 1
  if [ -e "$MERV_UPDATE_JOURNAL" ] || [ -L "$MERV_UPDATE_JOURNAL" ]; then
    [ ! -L "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_JOURNAL" ] &&
    IFS= read -r header <"$MERV_UPDATE_JOURNAL" || return 1
    if [ "$header" != format=2 ] && grep -q '^combined_run=' "$MERV_UPDATE_JOURNAL"; then return 1; fi
    record=$MERV_UPDATE_JOURNAL
    if [ "$header" = format=1 ]; then
      digest=$(recovery_update_digest "$MERV_UPDATE_JOURNAL") || return 1
      quiesce=$(recovery_update_digest "$MERV_UPDATE_QUIESCE_FILE") || quiesce=
      if [ -n "$quiesce" ]; then
        record="$MERV_STATE_ROOT/update.prepare.$digest.$quiesce"
      fi
      if [ "${1:-}" != combined-independent ] &&
         { [ "$record" = "$MERV_UPDATE_JOURNAL" ] || recovery_path_absent_authoritative "$record"; }; then
        record=
      fi
    elif [ "$header" != format=2 ] &&
         { [ "$(grep -c '^format=' "$MERV_UPDATE_JOURNAL")" != 1 ] || ! grep -qx 'format=1' "$MERV_UPDATE_JOURNAL"; }; then
      return 1
    elif [ "$header" != format=2 ]; then
      record=
    fi
    if [ -n "$record" ]; then
      { [ -z "${LIB_UPDATE_STATE_LOADED:-}" ] || [ "${1:-}" = combined-live ]; } || return 1
      recovery_combined_cache_inputs "$record" || cache_status=$?
      case "$cache_status" in
        0) ;;
        2) # Legacy in-flight transaction written by the fixed RC3 controller.
          if [ "${1:-}" = combined-independent ] && [ "${MERVLAN_RECOVERY_SOURCE_ONLY:-0}" != 1 ]; then
            recovery_error "This transaction requires its original Recovery procedure and cached executable."
            return 1
          fi
          digest=$(recovery_update_digest "$RECOVERY_UPDATE_STATE_HELPER") || return 1
          case "$digest" in
            6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284|\
            d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16) ;;
            *) return 1 ;;
          esac
          [ "$(recovery_update_digest "$RECOVERY_STATE_HELPER")" = fc67fb7001d5823ffd413d9e60bd96853d819cf8f8ac9144cc06a64381a0ded4 ] || return 1
          ;;
        *) return 1 ;;
      esac
      # The standalone reader needs no owner library for classification.
      # In particular, never let its optional import reach the damaged tree.
      local MERV_BASE=/dev/null
    fi
  else
    case "${1:-}" in combined-live|combined-independent) return 1 ;; esac
    [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] && [ ! -L "$MERV_UPDATE_QUIESCE_FILE" ] || return 1
  fi
  [ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$RECOVERY_UPDATE_STATE_HELPER" || return 1
}

# Return 0 for a valid pending Update recovery or retirement, 1 for no requirement,
# and 2 for malformed durable Update state.  The latter must never be guessed
# away by an emergency Recovery invocation.
recovery_update_recovery_status() {
  merv_update_journal_state || :
  [ "${MERV_UPDATE_JOURNAL_STATE:-unknown}" != malformed ] || return 2
  merv_update_quiesce_state || :
  if [ "${MERV_UPDATE_JOURNAL_FORMAT:-}" = 2 ]; then
    [ "${MERV_UPDATE_QUIESCE_STATE:-unknown}" != malformed ] || return 2
    if [ "$MERV_UPDATE_QUIESCE_STATE" = active ]; then
      [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$MERV_UPDATE_COMBINED_RUN" ] || return 2
    fi
    local original="$MERVLAN_RECOVERY_BACKUP_ROOT/$MERV_UPDATE_COMBINED_BACKUP_ID"
    [ "$(recovery_update_digest "$original")" = "$MERV_UPDATE_COMBINED_BACKUP_SHA256" ] &&
    [ "$(recovery_update_digest "$original.meta")" = "$MERV_UPDATE_COMBINED_META_SHA256" ] || return 2
    return 0
  fi
  case "${MERV_UPDATE_QUIESCE_STATE:-absent}" in
    malformed) return 2 ;;
    active)
      [ "${MERV_UPDATE_JOURNAL_STATE:-absent}" != absent ] || return 2
      return 0 ;;
  esac
  case "${MERV_UPDATE_JOURNAL_STATE:-absent}" in
    active)
      if merv_update_journal_requires_safe_boot; then return 0; fi
      ;;
  esac
  return 1
}

# An Update journal is durable transaction truth.  On a successful explicit
# Recovery, retire only its exact recorded JFFS stages before clearing that
# journal; never glob unrelated interrupted transactions.
recovery_drop_update_recorded_stages() {
  for recovery_update_stage in \
    "$(merv_update_journal_get jffs_stage_path none)" \
    "$(merv_update_journal_get jffs_old_path none)"; do
    case "$recovery_update_stage" in
      none|'') continue ;;
      "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.new.*|"$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.old.*)
        if ls -ld "$recovery_update_stage" >/dev/null 2>&1; then
          [ ! -L "$recovery_update_stage" ] && [ -d "$recovery_update_stage" ] || return 1
          rm -rf "$recovery_update_stage" 2>/dev/null || return 1
        else
          recovery_path_absent_authoritative "$recovery_update_stage" || return 1
        fi
        ;;
      *) return 1 ;;
    esac
  done
  return 0
}

recovery_begin_durable_recovery() {
  merv_maintenance_recovery_write recovery prepared "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" || return 1
  RECOVERY_DURABLE_RECOVERY_OWNED=1
}

recovery_mark_durable_recovery_displaced() {
  [ "$RECOVERY_DURABLE_RECOVERY_OWNED" = "1" ] || return 0
  merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" || return 1
  merv_maintenance_recovery_transition recovery prepared displaced "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE"
}

recovery_clear_durable_recovery() {
  [ "$RECOVERY_DURABLE_RECOVERY_OWNED" = "1" ] || return 0
  merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" || return 1
  merv_maintenance_recovery_clear || return 1
  RECOVERY_DURABLE_RECOVERY_OWNED=0
}

recovery_activation_started() {
  [ "$RECOVERY_REPLACED" = "1" ] && return 0
  case "$RECOVERY_JFFS_OLD" in
    "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.old.*)
      [ ! -L "$RECOVERY_JFFS_OLD" ] && [ -d "$RECOVERY_JFFS_OLD" ] || return 1
      ;;
    *) return 1 ;;
  esac
  RECOVERY_REPLACED=1
  return 0
}

recovery_cleanup() {
  recovery_cleanup_rc=$?
  recovery_cleanup_failed=0
  if [ "$RECOVERY_RECOVERY_REQUIRED" = "1" ]; then
    RECOVERY_PRESERVE_JFFS=1
    recovery_cleanup_failed=1
    recovery_error "Recovery cleanup preserved work, recovery trees, and owner lock because rollback recovery remains incomplete"
  elif recovery_path_safe "$RECOVERY_WORK" && [ ! -L "$RECOVERY_WORK" ] && [ -d "$RECOVERY_WORK" ]; then
    if ! rm -rf "$RECOVERY_WORK" 2>/dev/null; then
      recovery_error "Could not remove recovery workspace $RECOVERY_WORK"
      recovery_cleanup_failed=1
    fi
  fi
  if [ "$RECOVERY_RECOVERY_REQUIRED" != "1" ] && [ "$RECOVERY_PRESERVE_JFFS" != "1" ]; then
    case "$RECOVERY_JFFS_STAGE" in
      "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.new.*)
        if [ -L "$RECOVERY_JFFS_STAGE" ] ||
           { ls -ld "$RECOVERY_JFFS_STAGE" >/dev/null 2>&1 && [ ! -d "$RECOVERY_JFFS_STAGE" ]; }; then
          recovery_error "Recovery activation stage is obstructed; preserving $RECOVERY_JFFS_STAGE"
          recovery_cleanup_failed=1
        elif ! rm -rf "$RECOVERY_JFFS_STAGE" 2>/dev/null; then
          recovery_error "Could not remove recovery activation stage $RECOVERY_JFFS_STAGE"
          recovery_cleanup_failed=1
        fi
        ;;
    esac
  fi
  if [ "$RECOVERY_DURABLE_RECOVERY_OWNED" = "1" ] && \
     merv_maintenance_recovery_read && \
     [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = "prepared" ] && \
     ! recovery_path_present "$MERV_MAINTENANCE_RECOVERY_OLD" && \
     ! recovery_path_present "$MERV_MAINTENANCE_RECOVERY_STAGE"; then
    recovery_clear_durable_recovery || recovery_cleanup_failed=1
  fi
  if [ "$RECOVERY_RECOVERY_REQUIRED" != "1" ] && [ "$RECOVERY_PRESERVE_JFFS" != "1" ] && [ "$RECOVERY_REPLACED" = "0" ]; then
    case "$RECOVERY_JFFS_OLD" in
      "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.old.*)
        if [ -L "$RECOVERY_JFFS_OLD" ] ||
           { ls -ld "$RECOVERY_JFFS_OLD" >/dev/null 2>&1 && [ ! -d "$RECOVERY_JFFS_OLD" ]; }; then
          recovery_error "Recovery rollback tree is obstructed; preserving $RECOVERY_JFFS_OLD"
          recovery_cleanup_failed=1
        elif ! rm -rf "$RECOVERY_JFFS_OLD" 2>/dev/null; then
          recovery_error "Could not remove recovery rollback tree $RECOVERY_JFFS_OLD"
          recovery_cleanup_failed=1
        fi
        ;;
    esac
  fi
  if [ "$RECOVERY_RECOVERY_REQUIRED" != "1" ] && ! recovery_release_lock; then
    recovery_error "Recovery cleanup could not release its owner lock"
    recovery_cleanup_failed=1
  fi
  [ "$recovery_cleanup_failed" -eq 0 ] || recovery_cleanup_rc=1
  return "$recovery_cleanup_rc"
}

recovery_mark_rollback_required() {
  RECOVERY_RECOVERY_REQUIRED=1
  RECOVERY_PRESERVE_JFFS=1
  if [ "$RECOVERY_DURABLE_RECOVERY_OWNED" = "1" ] && \
     ! recovery_mark_durable_recovery_displaced; then
    recovery_error "CRITICAL: durable Recovery metadata could not record the interrupted activation"
  fi
}

recovery_reconcile_stale_stages() {
  if type recovery_update_recovery_status >/dev/null 2>&1; then
    recovery_update_recovery_status
    recovery_update_state_rc=$?
    case "$recovery_update_state_rc" in
      0) recovery_log "An unresolved Update recovery record protects recovery trees."; return 0 ;;
      1) ;;
      *) recovery_error "Durable Update recovery metadata is malformed or unreadable; preserving recovery trees."; return 1 ;;
    esac
  fi
  merv_maintenance_recovery_read
  recovery_state_rc=$?
  case "$recovery_state_rc:${MERV_MAINTENANCE_RECOVERY_STATUS:-unknown}" in
    0:active)
      if [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = "prepared" ] && \
         merv_maintenance_recovery_path_absent_authoritative "$MERV_MAINTENANCE_RECOVERY_OLD" && \
         merv_maintenance_recovery_path_absent_authoritative "$MERV_MAINTENANCE_RECOVERY_STAGE" && \
         recovery_tree_valid "$MERVLAN_RECOVERY_ACTIVE_ROOT"; then
        merv_maintenance_recovery_clear || return 1
      elif [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = "prepared" ] && \
           merv_maintenance_recovery_path_absent_authoritative "$MERV_MAINTENANCE_RECOVERY_OLD" && \
           [ ! -L "$MERV_MAINTENANCE_RECOVERY_STAGE" ] &&
           [ -d "$MERV_MAINTENANCE_RECOVERY_STAGE" ] && \
           recovery_tree_valid "$MERVLAN_RECOVERY_ACTIVE_ROOT"; then
        rm -rf "$MERV_MAINTENANCE_RECOVERY_STAGE" 2>/dev/null && \
          merv_maintenance_recovery_clear || return 1
      else
        recovery_log "Durable ${MERV_MAINTENANCE_RECOVERY_KIND} recovery state is unresolved; preserving all recovery trees."
        return 0
      fi
      ;;
    1:absent) ;;
    *) recovery_error "Durable maintenance-recovery metadata is malformed or unreadable; preserving recovery trees."; return 1 ;;
  esac
  if ! recovery_tree_valid "$MERVLAN_RECOVERY_ACTIVE_ROOT"; then
    recovery_log "Active installation is incomplete; preserving all .mervlan.new/.mervlan.old recovery trees."
    return 0
  fi
  recovery_stale_failed=0
  for recovery_stale in "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.new.*; do
    ls -ld "$recovery_stale" >/dev/null 2>&1 || continue
    [ ! -L "$recovery_stale" ] && [ -d "$recovery_stale" ] || { recovery_error "Recovery stage is an unexpected object; preserving $recovery_stale"; recovery_stale_failed=1; continue; }
    if ! rm -rf "$recovery_stale" 2>/dev/null; then
      recovery_error "Could not remove stale recovery stage $recovery_stale"
      recovery_stale_failed=1
    fi
  done
  for recovery_stale in "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.old.*; do
    ls -ld "$recovery_stale" >/dev/null 2>&1 || continue
    [ ! -L "$recovery_stale" ] && [ -d "$recovery_stale" ] || { recovery_error "Recovery rollback tree is an unexpected object; preserving $recovery_stale"; recovery_stale_failed=1; continue; }
    if ! rm -rf "$recovery_stale" 2>/dev/null; then
      recovery_error "Could not remove stale recovery rollback tree $recovery_stale"
      recovery_stale_failed=1
    fi
  done
  [ "$recovery_stale_failed" -eq 0 ]
}

recovery_settings_valid() {
  recovery_settings="$1"
  [ -s "$recovery_settings" ] || return 1
  for recovery_key in General SSH Nodes SSH_USER SSH_PORT; do
    grep -q "\"${recovery_key}\"[[:space:]]*:" "$recovery_settings" 2>/dev/null || return 1
  done
  recovery_opens=$(tr -cd '{' < "$recovery_settings" 2>/dev/null | wc -c | tr -d ' \t\r\n\v\f')
  recovery_closes=$(tr -cd '}' < "$recovery_settings" 2>/dev/null | wc -c | tr -d ' \t\r\n\v\f')
  [ -n "$recovery_opens" ] && [ "$recovery_opens" = "$recovery_closes" ]
}

recovery_tree_valid() {
  recovery_root="$1"
  [ ! -L "$recovery_root" ] && [ -d "$recovery_root" ] || return 1
  for recovery_required in install.sh uninstall.sh changelog.txt mervlan.asp \
    functions/update_mervlan.sh functions/mervlan_boot.sh settings/settings.json www/index.html; do
    [ ! -L "$recovery_root/$recovery_required" ] && [ -f "$recovery_root/$recovery_required" ] || return 1
  done
  recovery_settings_valid "$recovery_root/settings/settings.json"
}

recovery_mac_identity() {
  local db=$1 parent
  parent=${db%/*}
  recovery_path_chain_safe "$parent" || return 1
  if recovery_path_present "$db"; then
    [ -r "$db" ] && recovery_update_digest "$db"
  elif recovery_path_absent_authoritative "$db" ||
       recovery_path_absent_authoritative "$parent"; then
    printf '%s\n' absent
  else
    return 1
  fi
}

recovery_validate_mac_payload() {
  local mac="$RECOVERY_TREE/.backup_state/mac" active checkpoint entry
  recovery_path_chain_safe "$mac" && [ -d "$mac" ] && [ -r "$mac" ] && [ -x "$mac" ] ||
    return 1
  [ ! -L "$mac/format" ] && [ -f "$mac/format" ] && [ -r "$mac/format" ] || return 1
  for entry in "$mac"/* "$mac"/.[!.]* "$mac"/..?*; do
    recovery_path_present "$entry" || continue
    case "$entry" in "$mac/format"|"$mac/active.db") ;; *) return 1 ;; esac
  done
  active=$(recovery_mac_identity "$mac/active.db") &&
  checkpoint=$(recovery_mac_identity "$RECOVERY_TREE/tmp/mac_shield.db") &&
  printf 'format=1\nactive=%s\ncheckpoint=%s\n' "$active" "$checkpoint" |
    cmp -s - "$mac/format" || return 1
  # Reserve the namespace and reject duplicate authoritative members.
  awk -v root="$recovery_archive_root/" '
    $0 == root "tmp/mac_shield.db" || index($0, root ".backup_state/mac") == 1 {
      if (seen[$0]++) exit 1
    }
  ' "$RECOVERY_WORK/archive.list"
}

# Validate the optional backup-only state with the same trust and node parsers
# used by the installed control plane.  Emergency Recovery can run without a
# live MerVLAN tree, so load the parsers from the already-extracted candidate in
# a subshell and bind them to a private trust root.  No canonical trust file is
# changed by validation.
recovery_validate_backup_state() {
  RECOVERY_TRUST_MODE=legacy
  RECOVERY_TRUST_PRESENT=0
  RECOVERY_TRUST_FILE=""
  RECOVERY_CHECK_STAGE=recovery-backup-state
  [ -d "$RECOVERY_TREE" ] || return 1
  [ -e "$RECOVERY_TREE/.backup_state" ] || [ -L "$RECOVERY_TREE/.backup_state" ] || return 0
  [ ! -L "$RECOVERY_TREE/.backup_state" ] && [ -d "$RECOVERY_TREE/.backup_state" ] || return 1
  if recovery_path_present "$RECOVERY_TREE/.backup_state/mac"; then
    case "${1:-}" in check|combined) ;; *)
      recovery_error "This backup requires the combined Update recovery procedure."
      return 1
    esac
    RECOVERY_CHECK_STAGE=recovery-mac-state
    recovery_validate_mac_payload &&
    mv "$RECOVERY_TREE/.backup_state/mac" "$RECOVERY_WORK/original-mac" || return 1
  fi
  # A live Update parent marks its preloaded library flags readonly. Use a
  # fresh shell so the isolated parser can bind the verified extracted tree.
  RECOVERY_CHECK_STAGE=recovery-state-parser
  /bin/sh -s "$RECOVERY_TREE" "$RECOVERY_WORK" >"$RECOVERY_WORK/backup-state.result" 2>/dev/null <<'MERV_BACKUP_STATE' || {
    RECOVERY_TREE=$1 RECOVERY_WORK=$2
    MERV_BASE="$RECOVERY_TREE"
    MERV_STATE_ROOT="$RECOVERY_WORK/trust-context"
    MERV_SSH_TRUST_TEST_MODE=0
    unset VAR_SETTINGS_LOADED LIB_JSON_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED LIB_BACKUP_STATE_LOADED
    unset MERV_SSH_TRUST_ROOT MERV_SSH_TRUST_FILE MERV_SSH_TRUST_PENDING_ROOT \
      MERV_SSH_TRUST_REQUESTS_ROOT MERV_SSH_TRUST_STAGING_ROOT \
      MERV_SSH_TRUST_QUARANTINE_ROOT MERV_SSH_TRUST_LOCK_PATH
    export MERV_BASE MERV_STATE_ROOT MERV_SSH_TRUST_TEST_MODE
    . "$RECOVERY_TREE/settings/var_settings.sh" || exit 1
    . "$RECOVERY_TREE/settings/lib_json.sh" || exit 1
    . "$RECOVERY_TREE/settings/lib_ssh.sh" || exit 1
    . "$RECOVERY_TREE/settings/lib_backup_state.sh" || exit 1
    merv_backup_state_validate_tree "$RECOVERY_TREE" \
      "$RECOVERY_TREE/settings/settings.json" "$RECOVERY_WORK" || exit 1
    printf 'format=%s\ntrust=%s\n' "$MERV_BACKUP_STATE_FORMAT" \
      "$MERV_BACKUP_STATE_TRUST_PRESENT"
MERV_BACKUP_STATE
    recovery_error "Backup contains an invalid MerVLAN backup-state payload."
    return 1
  }
  RECOVERY_TRUST_MODE=$(sed -n 's/^format=//p' "$RECOVERY_WORK/backup-state.result" 2>/dev/null)
  RECOVERY_TRUST_PRESENT=$(sed -n 's/^trust=//p' "$RECOVERY_WORK/backup-state.result" 2>/dev/null)
  case "$RECOVERY_TRUST_MODE:$RECOVERY_TRUST_PRESENT" in
    modern:1)
      RECOVERY_CHECK_STAGE=recovery-trust-copy
      RECOVERY_TRUST_FILE="$RECOVERY_WORK/target-trust.v1"
      _recovery_payload_trust="$RECOVERY_TREE/.backup_state/ssh_trust/known_hosts.v1"
      [ ! -L "$_recovery_payload_trust" ] && [ -f "$_recovery_payload_trust" ] || return 1
      cp -p "$_recovery_payload_trust" "$RECOVERY_TRUST_FILE" 2>/dev/null || return 1
      chmod 600 "$RECOVERY_TRUST_FILE" 2>/dev/null || return 1
      ;;
    modern:0) ;;
    *) recovery_error "Backup-state validation returned an unexpected format."; return 1 ;;
  esac
  RECOVERY_CHECK_STAGE=recovery-state-cleanup
  rm -rf "$RECOVERY_TREE/.backup_state" 2>/dev/null || {
    recovery_error "Could not remove backup-only state from the private recovery tree."
    return 1
  }
  return 0
}

recovery_prepare_trust_transaction() {
  RECOVERY_TRUST_ORIGINAL_PRESENT=0
  RECOVERY_TRUST_ORIGINAL_FILE=""
  _recovery_trust_file="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/known_hosts.v1"
  if [ -L "$_recovery_trust_file" ]; then return 1; fi
  if [ -f "$_recovery_trust_file" ]; then
    RECOVERY_TRUST_ORIGINAL_FILE="$RECOVERY_WORK/original-trust.v1"
    cp -p "$_recovery_trust_file" "$RECOVERY_TRUST_ORIGINAL_FILE" 2>/dev/null || return 1
    chmod 600 "$RECOVERY_TRUST_ORIGINAL_FILE" 2>/dev/null || return 1
    RECOVERY_TRUST_ORIGINAL_PRESENT=1
  elif [ -e "$_recovery_trust_file" ]; then
    return 1
  fi
  return 0
}

recovery_publish_target_trust() {
  _recovery_trust_file="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/known_hosts.v1"
  case "$RECOVERY_TRUST_MODE:$RECOVERY_TRUST_PRESENT" in
    legacy:0) return 0 ;;
    modern:1)
      [ ! -L "$RECOVERY_TRUST_FILE" ] && [ -f "$RECOVERY_TRUST_FILE" ] || return 1
      recovery_path_parent_prepare "$_recovery_trust_file" || return 1
      _recovery_trust_tmp="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/.restore-trust.$$.tmp"
      recovery_path_absent_authoritative "$_recovery_trust_tmp" || return 1
      cp -p "$RECOVERY_TRUST_FILE" "$_recovery_trust_tmp" 2>/dev/null || return 1
      chmod 600 "$_recovery_trust_tmp" 2>/dev/null || {
        rm -f "$_recovery_trust_tmp" 2>/dev/null || :
        return 1
      }
      mv -f "$_recovery_trust_tmp" "$_recovery_trust_file" 2>/dev/null || {
        rm -f "$_recovery_trust_tmp" 2>/dev/null || :
        return 1
      }
      ;;
    modern:0)
      [ ! -L "$_recovery_trust_file" ] || return 1
      if [ -e "$_recovery_trust_file" ] && ! rm -f "$_recovery_trust_file" 2>/dev/null; then return 1; fi
      ;;
    *) return 1 ;;
  esac
  return 0
}

recovery_restore_original_trust() {
  _recovery_trust_file="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/known_hosts.v1"
  if [ "$RECOVERY_TRUST_ORIGINAL_PRESENT" = "1" ]; then
    recovery_path_parent_prepare "$_recovery_trust_file" || return 1
    _recovery_trust_tmp="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/.restore-trust.$$.rollback"
    recovery_path_absent_authoritative "$_recovery_trust_tmp" || return 1
    cp -p "$RECOVERY_TRUST_ORIGINAL_FILE" "$_recovery_trust_tmp" 2>/dev/null || return 1
    chmod 600 "$_recovery_trust_tmp" 2>/dev/null || {
      rm -f "$_recovery_trust_tmp" 2>/dev/null || :
      return 1
    }
    mv -f "$_recovery_trust_tmp" "$_recovery_trust_file" 2>/dev/null || {
      rm -f "$_recovery_trust_tmp" 2>/dev/null || :
      return 1
    }
  else
    [ ! -L "$_recovery_trust_file" ] || return 1
    if [ -e "$_recovery_trust_file" ] && ! rm -f "$_recovery_trust_file" 2>/dev/null; then return 1; fi
  fi
  return 0
}

recovery_meta_value() {
  recovery_meta_file="$1"
  recovery_meta_key="$2"
  sed -n "s/^${recovery_meta_key}=//p" "$recovery_meta_file" 2>/dev/null | tail -n1
}

recovery_checksum_valid() {
  recovery_archive="$1"
  recovery_meta="${recovery_archive}.meta"
  [ ! -L "$recovery_meta" ] && [ -f "$recovery_meta" ] || {
    if [ "${MERVLAN_RECOVERY_CHECK_DIAGNOSTICS:-0}" = 1 ]; then
      recovery_log "Legacy backup without checksum metadata; using full archive validation." >&2
    else
      recovery_log "Legacy backup without checksum metadata; using full archive validation."
    fi
    return 0
  }
  type md5sum >/dev/null 2>&1 || {
    recovery_error "md5sum is unavailable; checksum cannot be verified."
    return 1
  }
  [ "$(recovery_meta_value "$recovery_meta" format)" = "1" ] || return 1
  [ "$(recovery_meta_value "$recovery_meta" archive)" = "${recovery_archive##*/}" ] || return 1
  [ "$(recovery_meta_value "$recovery_meta" algorithm)" = "md5" ] || return 1
  recovery_expected=$(recovery_meta_value "$recovery_meta" checksum)
  recovery_actual=$(md5sum "$recovery_archive" 2>/dev/null | awk 'NR == 1 { print $1 }')
  [ -n "$recovery_expected" ] && [ "$recovery_expected" = "$recovery_actual" ]
}

recovery_validate_archive() {
  recovery_archive="$1"
  RECOVERY_CHECK_STAGE=recovery-archive
  [ ! -L "$recovery_archive" ] && [ -f "$recovery_archive" ] || { recovery_error "Backup not found: $recovery_archive"; return 1; }
  RECOVERY_CHECK_STAGE=recovery-checksum
  recovery_checksum_valid "$recovery_archive" || { recovery_error "Backup checksum validation failed."; return 1; }
  RECOVERY_CHECK_STAGE=recovery-stage
  recovery_path_absent_authoritative "$RECOVERY_STAGE" || return 1
  mkdir "$RECOVERY_STAGE" 2>/dev/null || return 1
  [ ! -L "$RECOVERY_STAGE" ] && [ -d "$RECOVERY_STAGE" ] || return 1
  RECOVERY_CHECK_STAGE=recovery-verbose-list
  tar -tvzf "$recovery_archive" > "$RECOVERY_WORK/archive.verbose" 2>/dev/null || return 1
  RECOVERY_CHECK_STAGE=recovery-member-types
  awk '{ t=substr($0,1,1); if (t != "-" && t != "d") bad=1 } END { exit bad }' \
    "$RECOVERY_WORK/archive.verbose" || { recovery_error "Backup contains links or unsupported file types."; return 1; }
  RECOVERY_CHECK_STAGE=recovery-member-list
  tar -tzf "$recovery_archive" > "$RECOVERY_WORK/archive.list" 2>/dev/null || return 1
  [ -s "$RECOVERY_WORK/archive.list" ] || return 1
  RECOVERY_CHECK_STAGE=recovery-member-paths
  if grep -Eq '(^/|(^|/)\.\.(/|$)|[[:cntrl:]])' "$RECOVERY_WORK/archive.list" 2>/dev/null; then
    recovery_error "Backup contains an unsafe path."
    return 1
  fi
  RECOVERY_CHECK_STAGE=recovery-archive-root
  recovery_archive_root=$(awk -F/ 'NF { print $1; exit }' "$RECOVERY_WORK/archive.list")
  [ -n "$recovery_archive_root" ] || return 1
  awk -F/ -v root="$recovery_archive_root" 'NF && $1 != root { bad=1 } END { exit bad }' \
    "$RECOVERY_WORK/archive.list" || { recovery_error "Backup contains more than one root directory."; return 1; }
  RECOVERY_CHECK_STAGE=recovery-extract
  if [ "${2:-}" = combined ]; then
    recovery_combined_archive_space &&
    tar -xzpf "$recovery_archive" -C "$RECOVERY_STAGE" >/dev/null 2>&1 || return 1
  else
    tar -xzf "$recovery_archive" -C "$RECOVERY_STAGE" >/dev/null 2>&1 || return 1
  fi
  RECOVERY_CHECK_STAGE=recovery-tree
  RECOVERY_TREE="$RECOVERY_STAGE/$recovery_archive_root"
  recovery_tree_valid "$RECOVERY_TREE" || { recovery_error "Backup is missing required MerVLAN files or valid settings."; return 1; }
  if [ "${2:-}" = combined ]; then
    [ -f "$RECOVERY_TREE/.backup_state/mac/format" ] || return 1
  fi
  # The record and archive hashes already authenticate the MAC-only caller.
  # It needs no installed or archived shell code to materialize the data.
  if [ "${2:-}" = mac ]; then
    recovery_validate_mac_payload
  else
    recovery_validate_backup_state "${2:-}"
  fi
}

recovery_list() {
  recovery_count=0
  recovery_log "Available persistent backups:"
  for recovery_archive in "$MERVLAN_RECOVERY_BACKUP_ROOT"/mervlan.backup.*.tar.gz \
    "$MERVLAN_RECOVERY_BACKUP_ROOT"/mervlan.manual.backup.*.tar.gz; do
    [ ! -L "$recovery_archive" ] && [ -f "$recovery_archive" ] || continue
    recovery_archive_id_valid "${recovery_archive##*/}" || continue
    recovery_count=$((recovery_count + 1))
    printf '  %d) %s\n' "$recovery_count" "${recovery_archive##*/}"
  done
  [ "$recovery_count" -gt 0 ] || printf '  No backups found.\n'
}

recovery_boot_state() {
  if grep -q '"BOOT_ENABLED"[[:space:]]*:[[:space:]]*"1"' "$1/settings/settings.json" 2>/dev/null; then
    printf '1'
  else
    printf '0'
  fi
}

recovery_copy_tree() {
  recovery_source="$1"
  recovery_destination="$2"
  [ ! -L "$recovery_source" ] && [ -d "$recovery_source" ] || return 1
  recovery_path_parent_prepare "$recovery_destination" || return 1
  recovery_path_absent_authoritative "$recovery_destination" || return 1
  cp -pR "$recovery_source" "$recovery_destination" 2>/dev/null
}

recovery_displace_active_tree() {
  if [ ! -L "$MERVLAN_RECOVERY_ACTIVE_ROOT" ] && [ -d "$MERVLAN_RECOVERY_ACTIVE_ROOT" ]; then
    mv "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$RECOVERY_JFFS_OLD" 2>/dev/null || return 1
  fi
}

recovery_install_staged_tree() {
  RECOVERY_REPLACED=1
  mv "$RECOVERY_JFFS_STAGE" "$MERVLAN_RECOVERY_ACTIVE_ROOT" 2>/dev/null
}

recovery_reconcile() {
  recovery_target="$1"
  recovery_boot="$2"
  [ "$MERVLAN_RECOVERY_TEST_MODE" = "1" ] && return 0
  recovery_export_maintenance_context || {
    recovery_error "Could not authenticate the Recovery maintenance context."
    return 1
  }
  # Reconciliation invokes the installed tree's public maintenance entry
  # points.  The helper above revalidates and reuses this transaction's exact
  # owner tuple; it never creates a second delegation identity.
  chmod 755 "$recovery_target"/*.sh "$recovery_target"/functions/*.sh 2>/dev/null || return 1
  chmod 644 "$recovery_target"/settings/*.sh "$recovery_target"/www/*.css "$recovery_target"/www/*.html 2>/dev/null || return 1
  sh "$recovery_target/uninstall.sh" reinstall >/dev/null 2>&1 || return 1
  sh "$recovery_target/install.sh" reinstall >/dev/null 2>&1 || return 1
  if [ -x "$recovery_target/functions/hw_probe.sh" ] && ! sh "$recovery_target/functions/hw_probe.sh" >/dev/null 2>&1; then
    recovery_error "Restored hardware probe failed."
    return 1
  fi
  if [ "$recovery_boot" = "1" ]; then
    MERV_SKIP_NODE_SYNC=1 sh "$recovery_target/functions/mervlan_boot.sh" setupenable >/dev/null 2>&1 || return 1
    MERV_SKIP_NODE_SYNC=1 sh "$recovery_target/functions/mervlan_boot.sh" enable >/dev/null 2>&1 || return 1
  else
    MERV_SKIP_NODE_SYNC=1 sh "$recovery_target/functions/mervlan_boot.sh" setupenable >/dev/null 2>&1 || return 1
    MERV_SKIP_NODE_SYNC=1 sh "$recovery_target/functions/mervlan_boot.sh" disable >/dev/null 2>&1 || return 1
  fi
}

recovery_rollback() {
  [ "$RECOVERY_REPLACED" = "1" ] || return 1
  [ "$RECOVERY_ROLLING_BACK" = "0" ] || return 1
  RECOVERY_ROLLING_BACK=1
  recovery_error "Recovery activation failed; restoring the installation saved in RAM."
  case "$MERVLAN_RECOVERY_ACTIVE_ROOT" in /|/jffs|/jffs/addons|/tmp|'') recovery_mark_rollback_required; return 1 ;; esac
  rm -rf "$RECOVERY_JFFS_STAGE" 2>/dev/null || { recovery_mark_rollback_required; return 1; }
  if [ -d "$MERVLAN_RECOVERY_ACTIVE_ROOT" ] && ! mv "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$RECOVERY_JFFS_STAGE" 2>/dev/null; then
    recovery_mark_rollback_required
    return 1
  fi
  if [ -d "$RECOVERY_JFFS_OLD" ]; then
    mv "$RECOVERY_JFFS_OLD" "$MERVLAN_RECOVERY_ACTIVE_ROOT" 2>/dev/null || { recovery_mark_rollback_required; return 1; }
  else
    recovery_copy_tree "$RECOVERY_ORIGINAL" "$MERVLAN_RECOVERY_ACTIVE_ROOT" || { recovery_mark_rollback_required; return 1; }
  fi
  if ! rm -rf "$RECOVERY_JFFS_STAGE" 2>/dev/null; then
    recovery_mark_rollback_required
    return 1
  fi
  if ! recovery_restore_original_trust; then
    recovery_mark_rollback_required
    recovery_error "Recovery restored the original tree but could not restore the pre-recovery SSH trust database."
    return 1
  fi
  if ! recovery_reconcile "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$(recovery_boot_state "$MERVLAN_RECOVERY_ACTIVE_ROOT")"; then
    recovery_mark_rollback_required
    return 1
  fi
  RECOVERY_REPLACED=0
  if ! recovery_clear_durable_recovery; then
    recovery_mark_rollback_required
    return 1
  fi
  return 0
}

recovery_on_signal() {
  recovery_signal="$1"
  trap - INT TERM
  if recovery_activation_started && ! recovery_rollback; then
    recovery_mark_rollback_required
    recovery_error "Interrupted recovery rollback failed; recovery trees were preserved."
  fi
  recovery_cleanup
  exit "$recovery_signal"
}

recovery_restore() {
  recovery_id="$1"
  recovery_confirm="$2"
  recovery_archive_id_valid "$recovery_id" || { recovery_error "Invalid backup identifier."; return 1; }
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" || { recovery_error "Unsafe recovery backup path."; return 1; }
  recovery_path_chain_safe "$MERVLAN_RECOVERY_ACTIVE_ROOT" || { recovery_error "Unsafe recovery active path."; return 1; }
  recovery_path_chain_safe "$MERVLAN_RECOVERY_TMP_ROOT" || { recovery_error "Unsafe recovery temporary path."; return 1; }
  recovery_path_chain_safe "$MERVLAN_RECOVERY_STATE_ROOT" || { recovery_error "Unsafe recovery state path."; return 1; }
  recovery_archive="$MERVLAN_RECOVERY_BACKUP_ROOT/$recovery_id"
  recovery_load_update_state || { recovery_error "Durable Update recovery state is unavailable; refusing destructive recovery."; return 1; }
  recovery_update_recovery_status
  recovery_update_state_rc=$?
  if [ "${MERV_UPDATE_JOURNAL_FORMAT:-}" = 2 ]; then
    recovery_error "Combined Update state requires its dedicated recovery procedure. Journal and original backup retained."
    return 1
  fi
  case "$recovery_update_state_rc" in
    0) RECOVERY_EXISTING_UPDATE_RECOVERY=1 ;;
    1) RECOVERY_EXISTING_UPDATE_RECOVERY=0 ;;
    *) recovery_error "Durable Update recovery metadata is malformed or unreadable; inspect recovery state before retrying."; return 1 ;;
  esac
  recovery_load_durable_state || { recovery_error "Durable maintenance-recovery state is unavailable; refusing destructive recovery."; return 1; }
  merv_maintenance_recovery_read
  recovery_state_rc=$?
  case "$recovery_state_rc:${MERV_MAINTENANCE_RECOVERY_STATUS:-unknown}" in
    0:active) RECOVERY_EXISTING_DURABLE_RECOVERY=1 ;;
    1:absent) RECOVERY_EXISTING_DURABLE_RECOVERY=0 ;;
    *) recovery_error "Durable maintenance-recovery metadata is malformed or unreadable; inspect recovery trees before retrying."; return 1 ;;
  esac
  recovery_acquire_lock || return 1
  recovery_export_maintenance_context || {
    recovery_error "Could not authenticate the Recovery maintenance context."
    return 1
  }
  recovery_workspace_prepare || { recovery_error "Could not create an exclusive recovery workspace in /tmp."; return 1; }
  trap 'recovery_on_signal 130' INT
  trap 'recovery_on_signal 143' TERM
  recovery_log "Validating $recovery_id"
  recovery_validate_archive "$recovery_archive" || return 1
  if ! recovery_reconcile_stale_stages; then
    recovery_error "Stale recovery trees could not be reconciled; restore is blocked."
    return 1
  fi
  merv_maintenance_recovery_read
  recovery_state_rc=$?
  case "$recovery_state_rc:${MERV_MAINTENANCE_RECOVERY_STATUS:-unknown}" in
    1:absent) RECOVERY_EXISTING_DURABLE_RECOVERY=0 ;;
    0:active) ;;
    *) recovery_error "Durable maintenance-recovery metadata became malformed during validation."; return 1 ;;
  esac
  recovery_target_boot=$(recovery_boot_state "$RECOVERY_TREE")
  recovery_prepare_trust_transaction || { recovery_error "Could not preserve the current durable SSH trust database."; return 1; }
  if [ "$recovery_confirm" != "yes" ]; then
    printf 'Restore %s to %s? [y/N]: ' "$recovery_id" "$MERVLAN_RECOVERY_ACTIVE_ROOT"
    read recovery_answer
    case "$recovery_answer" in y|Y|yes|YES) ;; *) recovery_log "Recovery cancelled."; return 2 ;; esac
  fi
  recovery_current_kb=$(recovery_path_size_kb "$MERVLAN_RECOVERY_ACTIVE_ROOT")
  recovery_target_kb=$(recovery_path_size_kb "$RECOVERY_TREE")
  recovery_require_space "$MERVLAN_RECOVERY_TMP_ROOT" "$recovery_current_kb" "temporary recovery" || return 1
  recovery_require_space "$MERVLAN_RECOVERY_BACKUP_ROOT" "$recovery_target_kb" "JFFS activation staging" || return 1
  if [ ! -L "$MERVLAN_RECOVERY_ACTIVE_ROOT" ] && [ -d "$MERVLAN_RECOVERY_ACTIVE_ROOT" ]; then
    recovery_log "Saving the current installation temporarily in RAM."
    recovery_copy_tree "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$RECOVERY_ORIGINAL" || {
      recovery_error "Could not create the temporary rollback copy."
      return 1
    }
  fi
  recovery_path_parent_prepare "$RECOVERY_JFFS_STAGE" || return 1
  if ! recovery_path_absent_authoritative "$RECOVERY_JFFS_STAGE" ||
     ! recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD"; then
    RECOVERY_PRESERVE_JFFS=1
    recovery_error "A preserved activation tree uses this process slot. Nothing was removed; inspect the .mervlan.new/.mervlan.old directories first."
    return 1
  fi
  recovery_copy_tree "$RECOVERY_TREE" "$RECOVERY_JFFS_STAGE" || {
    recovery_error "Could not create the temporary JFFS activation stage."
    return 1
  }
  recovery_tree_valid "$RECOVERY_JFFS_STAGE" || {
    recovery_error "The temporary JFFS activation stage failed validation."
    return 1
  }
  if [ "$MERVLAN_RECOVERY_TEST_MODE" != "1" ] && [ -x "$MERVLAN_RECOVERY_ACTIVE_ROOT/functions/mervlan_boot.sh" ]; then
    if ! MERV_SKIP_NODE_SYNC=1 sh "$MERVLAN_RECOVERY_ACTIVE_ROOT/functions/mervlan_boot.sh" disable >/dev/null 2>&1; then
      recovery_error "Could not disable the current MerVLAN runtime before recovery activation."
      return 1
    fi
    if ! MERV_SKIP_NODE_SYNC=1 sh "$MERVLAN_RECOVERY_ACTIVE_ROOT/functions/mervlan_boot.sh" setupdisable >/dev/null 2>&1; then
      recovery_error "Could not remove the current MerVLAN hooks before recovery activation."
      return 1
    fi
  fi
  case "$MERVLAN_RECOVERY_ACTIVE_ROOT" in /|/jffs|/jffs/addons|/tmp|'') recovery_error "Unsafe active path."; return 1 ;; esac
  if [ "$RECOVERY_EXISTING_DURABLE_RECOVERY" = "0" ] && ! recovery_begin_durable_recovery; then
    RECOVERY_PRESERVE_JFFS=1
    recovery_error "Could not publish durable Recovery metadata before activation. No installation files were replaced."
    return 1
  fi
  recovery_displace_active_tree || return 1
  if ! recovery_mark_durable_recovery_displaced; then
    recovery_activation_started
    if ! recovery_rollback; then RECOVERY_PRESERVE_JFFS=1; fi
    return 1
  fi
  recovery_install_staged_tree || {
    if ! recovery_rollback; then RECOVERY_PRESERVE_JFFS=1; fi
    return 1
  }
  recovery_publish_target_trust || {
    if ! recovery_rollback; then RECOVERY_PRESERVE_JFFS=1; fi
    return 1
  }
  recovery_tree_valid "$MERVLAN_RECOVERY_ACTIVE_ROOT" || {
    if ! recovery_rollback; then RECOVERY_PRESERVE_JFFS=1; fi
    return 1
  }
  recovery_reconcile "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$recovery_target_boot" || {
    if ! recovery_rollback; then RECOVERY_PRESERVE_JFFS=1; fi
    return 1
  }
  RECOVERY_REPLACED=0
  if ! rm -rf "$RECOVERY_JFFS_OLD" 2>/dev/null; then
    RECOVERY_PRESERVE_JFFS=1
    recovery_error "Recovery completed, but the displaced installation could not be removed."
    return 1
  fi
  if [ "$RECOVERY_EXISTING_DURABLE_RECOVERY" = "1" ]; then
    if ! merv_maintenance_recovery_drop_recorded_stages; then
      recovery_mark_rollback_required
      recovery_error "Recovery completed, but the previously protected transaction could not be retired."
      return 1
    fi
  elif ! recovery_clear_durable_recovery; then
    recovery_mark_rollback_required
    recovery_error "Recovery completed, but durable Recovery metadata could not be cleared."
    return 1
  fi
  if [ "$RECOVERY_EXISTING_UPDATE_RECOVERY" = "1" ] && \
     { ! recovery_drop_update_recorded_stages || ! merv_update_quiesce_clear || ! merv_update_journal_clear; }; then
    recovery_mark_rollback_required
    recovery_error "Recovery completed, but the prior Update recovery record could not be cleared."
    return 1
  fi
  recovery_log "Main-router recovery completed successfully."
  recovery_log "Run MerVLAN node synchronization after confirming the main router."
  return 0
}

recovery_check() {
  recovery_id="$1"
  RECOVERY_CHECK_STAGE=recovery-id
  recovery_archive_id_valid "$recovery_id" || { recovery_error "Invalid backup identifier."; return 1; }
  RECOVERY_CHECK_STAGE=recovery-workspace
  recovery_workspace_prepare || return 1
  recovery_validate_archive "$MERVLAN_RECOVERY_BACKUP_ROOT/$recovery_id" check || return 1
  recovery_log "Backup validation passed: $recovery_id"
}

recovery_readonly_cleanup() {
  local rc=$?
  if [ "$RECOVERY_WORK_OWNED" = 1 ]; then
    recovery_path_safe "$RECOVERY_WORK" && [ ! -L "$RECOVERY_WORK" ] &&
    rm -rf "$RECOVERY_WORK" || return 1
  fi
  return "$rc"
}

# BEGIN M3 ORIGINAL RESTORATION
# The archive layout here is the reviewed Update backup, with one extracted
# tree, the active MAC payload, and the existing backup-state parser scratch.
recovery_combined_archive_space() {
  local size
  [ "$recovery_archive_root" = original ] || return 1
  size=$(LC_ALL=C awk '
    NR == FNR {
      if ($0 !~ /^original\/[A-Za-z0-9_.\/-]*$/ ||
          $0 ~ /\/\.?\.?\// || $0 ~ /\/\.?\.$/) exit 1
      path = $0
      sub(/\/$/, "", path)
      if (seen[path]++) exit 1
      members[FNR] = $0
      count++
      next
    }
    NF != 6 || $NF != members[FNR] || $3 !~ /^[0-9]+$/ ||
      length($3) > 9 || ($1 ~ /^d/) != ($NF ~ /\/$/) { exit 1 }
    {
      bytes += $3 + 4096
      if ($NF == "original/.backup_state/ssh_trust/known_hosts.v1") bytes += $3
      entries++
    }
    END {
      if (entries != count || count < 1 || bytes > 999999999) exit 1
      print int((bytes + 1023) / 1024)
    }
  ' "$RECOVERY_WORK/archive.list" "$RECOVERY_WORK/archive.verbose") || return 1
  recovery_require_space "$MERVLAN_RECOVERY_TMP_ROOT" "$size" "original extraction"
}

recovery_combined_profile() {
  local digest path
  while IFS= read -r path; do
    digest=$(recovery_update_digest "$RECOVERY_TREE/$path") &&
    /bin/sh -n "$RECOVERY_TREE/$path" || return 1
    printf '%s %s\n' "$digest" "$path"
  done <<MERV_ORIGINAL_FILES
settings/var_settings.sh
settings/log_settings.sh
settings/lib_identity.sh
settings/lib_owner_lock.sh
settings/lib_action_lock.sh
settings/lib_json.sh
settings/lib_ssh_trust.sh
settings/lib_ssh.sh
settings/lib_radio.sh
settings/lib_mervqt.sh
settings/lib_update_state.sh
settings/lib_action_ack.sh
settings/lib_node_reconcile.sh
settings/lib_node_jobs.sh
settings/lib_ssid_filter.sh
settings/lib_br0_guard.sh
settings/mac_shield_snapshot.sh
templates/mervlan_templates.sh
functions/mervlan_boot.sh
functions/hw_probe.sh
install.sh
MERV_ORIGINAL_FILES
}

recovery_combined_tree_matches() {
  local tree=$1 rel src dst left right
  [ ! -L "$tree" ] && [ -d "$tree" ] || return 1
  (cd "$tree" && find . -print) >"$RECOVERY_WORK/tree.actual" &&
  LC_ALL=C sort "$RECOVERY_WORK/tree.actual" >"$RECOVERY_WORK/tree.sorted" &&
  cmp -s "$RECOVERY_WORK/tree.expected" "$RECOVERY_WORK/tree.sorted" || return 1
  while IFS= read -r rel; do
    src=$RECOVERY_TREE/$rel dst=$tree/$rel
    left=$(LC_ALL=C ls -ld "$src") && right=$(LC_ALL=C ls -ld "$dst") &&
    [ "${left%% *}" = "${right%% *}" ] && [ ! -L "$dst" ] || return 1
    if [ -f "$src" ]; then cmp -s "$src" "$dst" || return 1; fi
  done <"$RECOVERY_WORK/tree.expected"
}

recovery_combined_original_owner_gone() {
  local actual
  if actual=$(recovery_proc_start "$original_pid"); then
    [ "$actual" != "$original_start" ]
  else
    recovery_path_absent_authoritative "/proc/$original_pid" &&
    ! kill -0 "$original_pid" 2>/dev/null
  fi
}

recovery_combined_authority() {
  [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal_digest" ] &&
  [ "$(recovery_mac_identity "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_digest" ] || return 1
  if [ "$activation" = 1 ]; then
    [ "$runtime" = finalize ] &&
    merv_update_combined_read "$MERV_UPDATE_JOURNAL" &&
    [ "$MERV_UPDATE_COMBINED_BINDING:$MERV_UPDATE_JOURNAL_ACTIVATION" = "$original_binding:$activation" ] &&
    recovery_combined_quiesce_matches && recovery_combined_original_valid &&
    recovery_combined_forward_slots_valid || return 1
    case "$MERV_UPDATE_COMBINED_STATE" in activation-started|recovery-required) ;; *) return 1 ;; esac
  fi
  if [ "$context" = live ]; then update_m3_rollback_authority "$runtime" || return 1; fi
  recovery_combined_exclusions
}

recovery_combined_fence_matches() {
  if [ "$runtime_fence_state" = absent ]; then
    recovery_path_absent_authoritative "$runtime_fence"
  elif [ ! -L "$runtime_fence" ] && [ -d "$runtime_fence" ]; then
    case "$runtime_fence_state" in
      empty) [ "$(ls -A "$runtime_fence")" = "" ] && recovery_path_absent_authoritative "$runtime_fence/boot" ;;
      recorded)
        [ ! -L "$runtime_fence/boot" ] && [ -f "$runtime_fence/boot" ] &&
        { [ "${target_retirement:-0}" != 1 ] || [ "$(ls -A "$runtime_fence")" = boot ]; } &&
        printf '%s|%s\n' "$runtime_fence_boot" "$original_binding" | cmp -s - "$runtime_fence/boot" ;;
      *) return 1 ;;
    esac
  else
    return 1
  fi
}

recovery_combined_boot_id_valid() {
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
}

recovery_combined_fence_admit() {
  local entries record bytes
  if [ "$context" = live ] && [ -n "${_m3_live_rollback:-}" ]; then
    # The controller checked its actual PID before entering this subshell.
    # Recheck the admitted transaction and exact fence here, before arming it.
    [ "$activation:$runtime:$terminal" = 1:finalize:0 ] &&
    [ "$runtime_fence" = "$MERV_STATE_ROOT/target-runtime.started" ] &&
    recovery_path_absent_authoritative "${UPDATE_MAINTENANCE_LOCK%/*}/vlan_event.lock" &&
    [ "$_m3_live_rollback" = "$original_pid|$original_start|$original_nonce|$run|$journal_digest|$(update_m3_runtime_fence_identity)" ] ||
      return 1
  fi
  recovery_path_absent_authoritative "$runtime_fence" && return 0
  case "$context:$activation:$runtime" in
    independent:1:finalize) ;;
    live:1:finalize) [ "${target_retirement:-0}" = 1 ] || [ -n "${_m3_live_rollback:-}" ] || return 1 ;;
    *) return 1 ;;
  esac
  [ ! -L "$runtime_fence" ] && [ -d "$runtime_fence" ] &&
  entries=$(ls -A "$runtime_fence") || return 1
  # An empty directory can mean retirement stopped between unlink and rmdir.
  # Before reconciliation it supplies no evidence about an R3C-1 worker.
  case "$entries:$terminal" in
    :1) runtime_fence_state=empty ;;
    boot:*)
      [ ! -L "$runtime_fence/boot" ] && [ -f "$runtime_fence/boot" ] &&
      bytes=$(wc -c <"$runtime_fence/boot") && [ "$bytes" -eq "$((${#original_binding} + 38))" ] &&
      IFS= read -r record <"$runtime_fence/boot" || return 1
      runtime_fence_boot=${record%%|*}
      recovery_combined_boot_id_valid "$runtime_fence_boot" &&
      [ "${record#*|}" = "$original_binding" ] &&
      IFS= read -r runtime_boot_id </proc/sys/kernel/random/boot_id &&
      recovery_combined_boot_id_valid "$runtime_boot_id" || return 1
      if [ "$runtime_fence_boot" = "$runtime_boot_id" ]; then
        if [ "$context" = independent ] && [ "${target_retirement:-0}" != 1 ]; then
          recovery_error "A target or Recovery worker may still be running. Reboot manually before retrying independent Recovery."
          return 1
        fi
      elif [ "$context" = live ]; then
        return 1
      fi
      runtime_fence_state=recorded ;;
    *)
      recovery_error "The runtime fence has no usable boot-generation record. Original Recovery is blocked."
      return 1 ;;
  esac
  recovery_combined_fence_matches
}

# Keep candidate creation local to the cached Recovery executable.
recovery_combined_private_candidate() {
  local kind=$1 prefix=$2 stamp attempt=0 path
  recovery_path_chain_safe "${prefix%/*}" && [ -d "${prefix%/*}" ] || return 1
  stamp=$(date +%s) || return 1
  case "$stamp" in ''|*[!0-9]*) return 1 ;; esac
  while [ "$attempt" -lt 8 ]; do
    path="$prefix.$stamp.$$.$attempt"
    if [ ! -e "$path" ] && [ ! -L "$path" ] && (
      umask 077
      if [ "$kind" = dir ]; then
        mkdir "$path"
      else
        set -C
        : >"$path"
      fi
    ) 2>/dev/null; then
      printf '%s\n' "$path"
      return 0
    fi
    attempt=$((attempt + 1))
  done
  return 1
}

recovery_combined_fence_arm() {
  local stage
  IFS= read -r runtime_boot_id </proc/sys/kernel/random/boot_id &&
  recovery_combined_boot_id_valid "$runtime_boot_id" &&
  recovery_combined_runtime_authority || return 1
  # Publish before starting any Recovery mutation. A later attempt needs a
  # new boot even if a failed runner released its Heal lock normally.
  (
    umask 077
    stage=$(recovery_combined_private_candidate dir "$runtime_fence.new") || exit 1
    trap '[ -z "$stage" ] || { rm -f "$stage/boot"; rmdir "$stage" 2>/dev/null || :; }' EXIT
    printf '%s|%s\n' "$runtime_boot_id" "$original_binding" >"$stage/boot" &&
    recovery_combined_fence_matches || exit 1
    if [ "$runtime_fence_state" = absent ]; then
      mv "$stage" "$runtime_fence" && stage=
    else
      mv -f "$stage/boot" "$runtime_fence/boot"
    fi
  ) || return 1
  runtime_fence_boot=$runtime_boot_id runtime_fence_state=recorded
  sync && recovery_combined_fence_matches
}

recovery_combined_exclusions() {
  local barrier status lock
  recovery_combined_fence_matches || return 1
  if [ "$context" = live ]; then
    lock=$UPDATE_MAINTENANCE_LOCK
  else
    recovery_combined_original_owner_gone && recovery_export_maintenance_context || return 1
    lock=$RECOVERY_LOCK
    for barrier in mervlan_action.lock mervlan_manager.lock; do
      # The frozen B0 reader probes dead PIDs in a plain assignment. Keep
      # errexit from aborting that probe before it can classify the owner.
      status=$(merv_owner_lock_state "${RECOVERY_LOCK%/*}/$barrier" /proc || :)
      case "$status" in absent|dead|reused) ;; *) return 1 ;; esac
    done
  fi
  # A runtime runner can still be returning from a firmware command after
  # the controller dies. Its existing local Heal lock fences a retry.
  status=$(merv_owner_lock_state "${lock%/*}/vlan_event.lock" /proc || :)
  case "$status" in absent|dead|reused) return 0 ;; *) return 1 ;; esac
}

recovery_combined_original_valid() {
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  [ "$(recovery_update_digest "$original_archive")" = "$backup_hash" ] &&
  [ "$(recovery_update_digest "$original_archive.meta")" = "$meta_hash" ]
}

recovery_combined_read_reconciled() {
  merv_update_combined_read "$1" &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$original_binding" ] &&
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = "reconciled:$activation" ] &&
  [ "$(recovery_update_digest "$1")" = "$2" ]
}

recovery_combined_set_replacement_slots() {
  local slot
  # The existing marker accepts decimal suffixes. Two digits per hex
  # character keep this slot disjoint from ordinary PID-named stages.
  slot=$(printf '%s\n' "$1" | LC_ALL=C awk '
    length($0) != 64 { exit 1 }
    { for (i = 1; i <= 64; i++) printf "%02d", index("0123456789abcdef", substr($0,i,1)) - 1 }
  ') || return 1
  RECOVERY_JFFS_OLD="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$slot"
  RECOVERY_JFFS_STAGE="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$slot"
}

recovery_combined_forward_slots_valid() {
  local path other
  [ "$activation" = 1 ] || return 0
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  [ -d "$MERVLAN_RECOVERY_BACKUP_ROOT" ] && [ -r "$MERVLAN_RECOVERY_BACKUP_ROOT" ] &&
  [ -x "$MERVLAN_RECOVERY_BACKUP_ROOT" ] || return 1
  for path in "$forward_stage" "$forward_old"; do
    recovery_path_chain_safe "$path" || return 1
    for other in "$RECOVERY_JFFS_STAGE" "$RECOVERY_JFFS_OLD" "$MERVLAN_RECOVERY_ACTIVE_ROOT" \
      "$MERVLAN_RECOVERY_STATE_ROOT" "$MERVLAN_RECOVERY_TMP_ROOT" "$active_mac"; do
      case "$other" in */|"$path"|"$path"/*) return 1 ;; esac
      case "$path" in "$other"/*) return 1 ;; esac
    done
    recovery_path_absent_authoritative "$path" ||
      { [ ! -L "$path" ] && [ -d "$path" ] && [ -r "$path" ] && [ -x "$path" ]; } || return 1
  done
}

recovery_combined_replacements_absent() {
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  recovery_path_absent_authoritative "$RECOVERY_JFFS_STAGE" &&
  recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD" || return 1
  [ "$activation" = 0 ] ||
    { recovery_path_absent_authoritative "$forward_stage" &&
      recovery_path_absent_authoritative "$forward_old"; }
}

recovery_combined_replacements_retired() {
  if [ "${target_retirement:-0}" = 1 ]; then
    recovery_path_absent_authoritative "$forward_stage" &&
    recovery_path_absent_authoritative "$forward_old" &&
    recovery_path_absent_authoritative "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery"
    return $?
  fi
  recovery_combined_replacements_absent &&
  recovery_path_absent_authoritative "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery"
}

recovery_combined_retirement_marker_valid() {
  local path
  if recovery_combined_replacements_retired; then return 0; fi
  merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" || return 1
  for path in "$RECOVERY_JFFS_STAGE" "$RECOVERY_JFFS_OLD"; do
    recovery_path_absent_authoritative "$path" || { [ ! -L "$path" ] && [ -d "$path" ]; } || return 1
  done
}

recovery_combined_quiesce_matches() {
  [ "$(recovery_mac_identity "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_digest" ] || return 1
  if [ "$quiesce_digest" = absent ]; then
    recovery_path_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE"
  else
    merv_update_quiesce_active &&
    [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$run" ]
  fi
}

recovery_combined_read_prepared() {
  merv_update_combined_read "$1" &&
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = prepared:0 ] &&
  [ "$(LC_ALL=C ls -ld "$1" | cut -c1-10)" = -rw------- ] &&
  [ "$(recovery_update_digest "$1")" = "$preparation_digest" ]
}

recovery_combined_preparation_matches() {
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" &&
  recovery_combined_quiesce_matches && recovery_combined_original_valid &&
  printf 'format=1\nrun_id=%s\ncreated_epoch=%s\n' "$run" \
    "$(sed -n 's/^created_epoch=//p' "$MERV_UPDATE_QUIESCE_FILE")" | cmp -s - "$MERV_UPDATE_QUIESCE_FILE" &&
  [ -r "$MERVLAN_RECOVERY_BACKUP_ROOT" ] && [ -x "$MERVLAN_RECOVERY_BACKUP_ROOT" ] &&
  merv_maintenance_recovery_direct_gate &&
  recovery_combined_read_prepared "$preparation" &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$original_binding" ] &&
  [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal_digest" ] &&
  [ "$(recovery_update_digest "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_digest" ]
}

# Both paths are in the checked journal directory. Only independent finalize
# can turn this evidence into a canonical prepared journal, under its own lock.
recovery_combined_promote_prepared() {
  [ "$context:$runtime" = independent:finalize ] && [ -n "$preparation" ] &&
  sync && recovery_combined_preparation_matches && recovery_combined_exclusions &&
  mv -f "$preparation" "$MERV_UPDATE_JOURNAL" && sync &&
  recovery_combined_read_prepared "$MERV_UPDATE_JOURNAL" &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$original_binding" ] || return 1
  journal_digest=$preparation_digest
  recovery_update_recovery_status && recovery_combined_authority
}

recovery_combined_no_replacement() {
  local path
  recovery_combined_replacements_absent &&
  [ -r "$MERVLAN_RECOVERY_BACKUP_ROOT" ] && [ -x "$MERVLAN_RECOVERY_BACKUP_ROOT" ] || return 1
  for path in "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.new.* "$MERVLAN_RECOVERY_BACKUP_ROOT"/.mervlan.old.*; do
    recovery_path_absent_authoritative "$path" || return 1
  done
  recovery_path_absent_authoritative "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery" ||
    { merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" &&
      [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = prepared ]; }
}

# The forward-operation predicate requires a live quiesce and an unresolved
# journal. Keep retirement bound to the same transaction and owner after
# each of those records changes.
recovery_combined_terminal_authority() {
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" &&
  recovery_combined_original_valid &&
  recovery_combined_quiesce_matches &&
  recovery_combined_forward_slots_valid || return 1
  if [ "${target_retirement:-0}" = 1 ]; then
    merv_update_combined_read "$MERV_UPDATE_JOURNAL" &&
    [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = target-committed:1 ] &&
    [ "$MERV_UPDATE_COMBINED_BINDING" = "$original_binding" ] &&
    [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal_digest" ] &&
    recovery_path_absent_authoritative "$forward_stage" &&
    recovery_path_absent_authoritative "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery" || return 1
    if ! recovery_path_absent_authoritative "$forward_old"; then
      [ "$quiesce_digest" != absent ] && [ "$runtime_fence_state" = recorded ] || return 1
    fi
    [ "$quiesce_digest" != absent ] || [ "$runtime_fence_state" = absent ] || return 1
  else
    recovery_combined_read_reconciled "$MERV_UPDATE_JOURNAL" "$journal_digest" || return 1
  fi
  if [ "$quiesce_digest" = absent ]; then
    recovery_combined_replacements_retired || return 1
  fi
  if [ "$context" = live ]; then
    [ "${UPDATE_MAINTENANCE_LOCK_OWNED:-0}:${UPDATE_NODES_TOUCHED:-0}" = 1:0 ] &&
    { [ "$activation" = 1 ] || [ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ]; } &&
    [ "${MERV_UPDATE_OWNER_PID:-}" = "$$" ] &&
    [ "$UPDATE_MAINTENANCE_LOCK" = "$(merv_update_maintenance_lock_path)" ] &&
    [ "$original_binding" = "$UPDATE_RUN_ID|$TMP_BASE|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE" ] &&
    update_m3_boot_controller_valid && merv_update_owner_context_valid &&
    update_m3_repair_barriers_valid || return 1
  fi
  recovery_combined_exclusions
}

recovery_combined_runtime_authority() {
  if [ "$terminal" = 1 ]; then
    recovery_combined_terminal_authority
  else
    recovery_combined_authority
  fi
}

# Called only at the current execution's verified runtime boundary.
recovery_combined_commit_reconciled() {
  local candidate digest
  [ "$runtime:$terminal:${runtime_verified:-0}" = finalize:0:1 ] && recovery_combined_authority &&
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" &&
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" &&
  [ "$MERV_UPDATE_COMBINED_BINDING:$MERV_UPDATE_JOURNAL_ACTIVATION" = "$original_binding:$activation" ] &&
  recovery_combined_original_valid &&
  merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" &&
  recovery_combined_retirement_marker_valid || return 1
  case "$MERV_UPDATE_COMBINED_STATE:$activation" in
    prepared:0|publication-possible:0|repair-verified:0|recovery-required:0|activation-started:1|recovery-required:1) ;;
    *) return 1 ;;
  esac
  candidate=$(recovery_combined_private_candidate file "$MERV_UPDATE_JOURNAL.reconciled") || return 1
  if ! { chmod 600 "$candidate" &&
         sed 's/^state=.*/state=reconciled/' "$MERV_UPDATE_JOURNAL" >"$candidate" &&
         digest=$(recovery_update_digest "$candidate") &&
         recovery_combined_read_reconciled "$candidate" "$digest" &&
         sync && recovery_combined_original_valid && recovery_combined_authority &&
         [ "$(recovery_update_digest "$candidate")" = "$digest" ] &&
         mv -f "$candidate" "$MERV_UPDATE_JOURNAL"; }; then
    rm -f "$candidate"
    return 1
  fi
  if ! { sync && recovery_combined_read_reconciled "$MERV_UPDATE_JOURNAL" "$digest"; }; then
    recovery_error "The reconciled journal was renamed, but durable readback could not be confirmed."
    return 1
  fi
  journal_digest=$digest
  terminal=1
}

recovery_combined_retire_reconciled() {
  local resuming=$1 path marker_present=1
  [ "$runtime:$terminal:${runtime_verified:-0}" = finalize:1:1 ] &&
  recovery_combined_terminal_authority && recovery_combined_retirement_marker_valid || return 1
  if recovery_combined_replacements_retired; then
    [ "$resuming" = 1 ] || return 1
    marker_present=0
  fi
  for path in "$RECOVERY_JFFS_STAGE" "$RECOVERY_JFFS_OLD" "$forward_stage" "$forward_old"; do
    [ -n "$path" ] || continue
    if recovery_path_absent_authoritative "$path"; then continue; fi
    recovery_combined_terminal_authority &&
    merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" &&
    [ ! -L "$path" ] && [ -d "$path" ] &&
    rm -rf "$path" && recovery_path_absent_authoritative "$path" || return 1
  done
  if [ "$marker_present" = 1 ]; then
    sync && recovery_combined_terminal_authority && recovery_combined_replacements_absent &&
    merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" &&
    merv_maintenance_recovery_clear && recovery_combined_replacements_retired || return 1
  fi
  RECOVERY_DURABLE_RECOVERY_OWNED=0
  recovery_combined_retire_records
}

recovery_combined_retire_records() {
  if [ "$runtime_fence_state" != absent ]; then
    sync && recovery_combined_terminal_authority && recovery_combined_replacements_retired &&
    rm -f "$runtime_fence/boot" && rmdir "$runtime_fence" || return 1
    runtime_fence_state=absent
    sync && recovery_combined_fence_matches || return 1
  fi
  if [ "$quiesce_digest" != absent ]; then
    sync && recovery_combined_terminal_authority && recovery_combined_replacements_retired &&
    rm -f "$MERV_UPDATE_QUIESCE_FILE" &&
    recovery_path_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" || return 1
    quiesce_digest=absent
  fi
  sync && recovery_combined_terminal_authority && recovery_combined_replacements_retired &&
  rm -f "$MERV_UPDATE_JOURNAL" || return 1
  if ! { sync && merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" &&
         recovery_path_absent_authoritative "$MERV_UPDATE_JOURNAL"; }; then
    recovery_error "Terminal journal unlink completed, but its durable absence could not be confirmed."
    return 1
  fi
}

# A committed target has no Recovery replacement or marker. Its only
# remaining replacement can be the PID-bound old slot from the forward swap.
recovery_retire_target() {
  local context="$1" runtime=finalize terminal=1 target_retirement=1 activation=1
  local journal_digest quiesce_digest original_binding original_archive run workspace archive_hash
  local id backup_hash meta_hash original_pid original_start original_nonce forward_stage forward_old
  local RECOVERY_JFFS_STAGE RECOVERY_JFFS_OLD
  local runtime_fence="$MERVLAN_RECOVERY_STATE_ROOT/target-runtime.started"
  local runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
  local MERV_BASE="$MERVLAN_RECOVERY_ACTIVE_ROOT" active_mac="$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db"
  local stat header rc=0
  recovery_path_chain_safe "$MERV_BASE" &&
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  recovery_path_chain_safe "$MERVLAN_RECOVERY_STATE_ROOT" || return 1
  if [ "$context" = independent ] &&
     recovery_path_absent_authoritative "$MERVLAN_RECOVERY_STATE_ROOT/update.journal"; then
    # A prior attempt may have stopped after the final unlink.
    sync &&
    recovery_path_absent_authoritative "$MERVLAN_RECOVERY_STATE_ROOT/update.journal" &&
    recovery_path_absent_authoritative "$MERVLAN_RECOVERY_STATE_ROOT/update.quiesce" &&
    recovery_path_absent_authoritative "$runtime_fence" &&
    recovery_log "No target retirement record is pending."
    return $?
  fi
  [ ! -L "$MERVLAN_RECOVERY_STATE_ROOT/update.journal" ] &&
  [ -f "$MERVLAN_RECOVERY_STATE_ROOT/update.journal" ] &&
  IFS= read -r header <"$MERVLAN_RECOVERY_STATE_ROOT/update.journal" && [ "$header" = format=2 ] &&
  recovery_load_update_state "combined-$context" &&
  journal_digest=$(recovery_update_digest "$MERV_UPDATE_JOURNAL") &&
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" &&
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = target-committed:1 ] &&
  quiesce_digest=$(recovery_mac_identity "$MERV_UPDATE_QUIESCE_FILE") || return 1
  original_binding=$MERV_UPDATE_COMBINED_BINDING
  IFS='|' read -r run workspace archive_hash id backup_hash meta_hash original_pid original_start original_nonce <<MERV_TARGET_COMMIT
$original_binding
MERV_TARGET_COMMIT
  original_archive="$MERVLAN_RECOVERY_BACKUP_ROOT/$id"
  forward_stage="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$original_pid"
  forward_old="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$original_pid"
  recovery_combined_set_replacement_slots "$meta_hash" || return 1

  case "$context" in
    live)
      [ "$journal_digest:$quiesce_digest" = "$2:$UPDATE_M3_RUNTIME_QUIESCE" ] || return 1 ;;
    independent)
      IFS= read -r stat </proc/self/stat && [ "${stat%% *}" = "$$" ] &&
      recovery_combined_original_owner_gone &&
      recovery_path_chain_safe "$MERV_BASE/settings" &&
      [ "$(recovery_update_digest "$MERV_BASE/settings/lib_identity.sh")" = "${RECOVERY_BOUND_TARGET_IDENTITY:-2d479150be7156e88e6d314fe3cd536c6181a46008a36ae1eee0427557baadc0}" ] &&
      [ "$(recovery_update_digest "$MERV_BASE/settings/lib_owner_lock.sh")" = "${RECOVERY_BOUND_TARGET_OWNER:-255c1d16a1b2e61e403d4dd31cbeda6e18681e3a9819506e9b6b40b59e59721e}" ] || return 1
      unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED
      . "$MERV_BASE/settings/lib_owner_lock.sh" && recovery_acquire_lock || return 1 ;;
    *) return 1 ;;
  esac
  # Flush any visible commit rename again before touching replacement data.
  if ! { sync && recovery_combined_fence_admit && recovery_combined_terminal_authority &&
         { recovery_path_absent_authoritative "$forward_old" ||
           { [ ! -L "$forward_old" ] && [ -d "$forward_old" ] && rm -rf "$forward_old" &&
             recovery_path_absent_authoritative "$forward_old"; }; } &&
         recovery_combined_retire_records; }; then
    recovery_error "Target retirement is incomplete. Preserve the committed target and retry retirement."
    rc=1
  fi
  if [ "$context" = independent ]; then recovery_release_lock || rc=1; fi
  return "$rc"
}

recovery_combined_active_mac() {
  local db=$1 expected=$2 src="$RECOVERY_WORK/original-mac/active.db" temp
  [ "$(recovery_mac_identity "$src")" = "$expected" ] || return 1
  if [ "$(recovery_mac_identity "$db")" = "$expected" ]; then return 0; fi
  recovery_path_chain_safe "${db%/*}" && [ ! -L "$db" ] || return 1
  if [ "$expected" = absent ]; then
    [ -f "$db" ] && [ ! -L "$db" ] &&
    recovery_combined_runtime_authority && rm -f "$db" || return 1
  else
    recovery_path_parent_prepare "$db" || return 1
    if recovery_path_present "$db"; then [ ! -L "$db" ] && [ -f "$db" ] || return 1; fi
    temp=$(recovery_combined_private_candidate file "${db%/*}/.mervlan-mac") || return 1
    if ! { cp -p "$src" "$temp" && [ "$(recovery_mac_identity "$temp")" = "$expected" ] &&
      recovery_combined_runtime_authority && mv -f "$temp" "$db"; }; then
      rm -f "$temp"
      return 1
    fi
  fi
  [ "$(recovery_mac_identity "$db")" = "$expected" ]
}

# Resume only the tree slots bound to this original backup.
# An already-installed, verified tree is reusable after displacement.
recovery_combined_replace() {
  local state_rc=0
  merv_maintenance_recovery_read || state_rc=$?
  case "$state_rc" in
    0) merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" || return 1 ;;
    1)
      recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD" &&
      recovery_path_absent_authoritative "$RECOVERY_JFFS_STAGE" &&
      recovery_combined_authority && recovery_begin_durable_recovery && sync || return 1
      MERV_MAINTENANCE_RECOVERY_PHASE=prepared ;;
    *) return 1 ;;
  esac
  RECOVERY_DURABLE_RECOVERY_OWNED=1
  if recovery_path_present "$RECOVERY_JFFS_OLD"; then
    [ ! -L "$RECOVERY_JFFS_OLD" ] && [ -d "$RECOVERY_JFFS_OLD" ] || return 1
  else
    recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD" || return 1
  fi
  if [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = displaced ] &&
     recovery_path_absent_authoritative "$RECOVERY_JFFS_STAGE" &&
     recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT"; then
    return 0
  fi
  if ! recovery_combined_tree_matches "$RECOVERY_JFFS_STAGE"; then
    if recovery_path_present "$RECOVERY_JFFS_STAGE"; then
      # Only an incomplete copy before displacement can be recreated.
      [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = prepared ] &&
      recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD" &&
      [ ! -L "$RECOVERY_JFFS_STAGE" ] && [ -d "$RECOVERY_JFFS_STAGE" ] &&
      recovery_combined_authority && rm -rf "$RECOVERY_JFFS_STAGE" || return 1
    fi
    recovery_combined_authority && recovery_copy_tree "$RECOVERY_TREE" "$RECOVERY_JFFS_STAGE" &&
    recovery_combined_tree_matches "$RECOVERY_JFFS_STAGE" || return 1
  fi
  sync && recovery_combined_authority || return 1
  if recovery_path_present "$MERVLAN_RECOVERY_ACTIVE_ROOT"; then
    [ ! -L "$MERVLAN_RECOVERY_ACTIVE_ROOT" ] && [ -d "$MERVLAN_RECOVERY_ACTIVE_ROOT" ] &&
    [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = prepared ] &&
    recovery_path_absent_authoritative "$RECOVERY_JFFS_OLD" &&
    recovery_displace_active_tree || return 1
  else
    recovery_path_absent_authoritative "$MERVLAN_RECOVERY_ACTIVE_ROOT" || return 1
  fi
  if [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = prepared ]; then
    recovery_combined_authority && recovery_mark_durable_recovery_displaced && sync || return 1
  fi
  recovery_combined_authority && recovery_install_staged_tree && sync
}

# Like the pre-swap original runner, this starts a clean shell and preloads
# the reviewed closure before allowing a fixed set of boot actions. Cold
# Recovery uses the verified extraction as its private source directory.
recovery_combined_runtime() {
  local stat worker generation lock pid start nonce
  recovery_combined_runtime_authority &&
  recovery_path_absent_authoritative "$RECOVERY_WORK/runtime.result" &&
  IFS= read -r stat </proc/self/stat || return 1
  worker=${stat%% *}
  generation=$(recovery_proc_start "$worker") || return 1
  if [ "$context" = live ]; then
    lock=$UPDATE_MAINTENANCE_LOCK pid=$MERV_UPDATE_OWNER_PID
    start=$MERV_UPDATE_OWNER_START nonce=$MERV_UPDATE_OWNER_NONCE
  else
    lock=$RECOVERY_LOCK pid=$$ start=$RECOVERY_LOCK_START nonce=$RECOVERY_LOCK_NONCE
  fi
  env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin \
    RUNTIME_PARENT="$worker" RUNTIME_PARENT_START="$generation" \
    RUNTIME_LOCK="$lock" RUNTIME_PID="$pid" RUNTIME_START="$start" RUNTIME_NONCE="$nonce" \
    RUNTIME_CONTEXT="$context" RUNTIME_ACTION_PID="${UPDATE_M3_REPAIR_ACTION_PID:-}" \
    RUNTIME_ACTION_START="${UPDATE_RC3_ACTION_BARRIER_START:-}" \
    RUNTIME_ACTION_NONCE="${UPDATE_RC3_ACTION_BARRIER_NONCE:-}" \
    RUNTIME_MANAGER_NONCE="${UPDATE_RC3_MANAGER_BARRIER_NONCE:-}" \
    RUNTIME_RUN="$run" RUNTIME_JOURNAL="$journal_digest" RUNTIME_QUIESCE="$quiesce_digest" \
    RUNTIME_BINDING="$original_binding" RUNTIME_RECONCILED="$terminal" RUNTIME_ACTIVATION="$activation" \
    RUNTIME_FENCE_BOOT="$runtime_fence_boot" _rr_profile="$original_profile" \
    MERV_STATE_ROOT="$MERVLAN_RECOVERY_STATE_ROOT" MERV_MAC_DB_ACTIVE="$active_mac" \
    /bin/sh -s "$RECOVERY_TREE" "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$RECOVERY_WORK" <<'MERV_ORIGINAL_RUNTIME' || return 1
_rr_tree=$1 _rr_live=$2 _rr_work=$3
_rr_fail() { printf '[MerVLAN recovery] Original runtime refused: %s\n' "$1" >&2; exit 1; }
_rr_hash() {
  local digest
  [ ! -L "$1" ] && [ -f "$1" ] || return 1
  if type sha256sum >/dev/null 2>&1; then
    digest=$(sha256sum "$1") || return 1
    printf '%s\n' "${digest%% *}"
  else
    digest=$(openssl dgst -sha256 "$1" 2>/dev/null) || return 1
    printf '%s\n' "${digest##* }"
  fi
}
IFS= read -r _rr_stat </proc/self/stat || _rr_fail parent
_rr_ppid=${_rr_stat##*) }
_rr_ppid=${_rr_ppid#* }
[ "${_rr_ppid%% *}" = "$RUNTIME_PARENT" ] || _rr_fail parent

while IFS=' ' read -r _rr_digest _rr_path; do
  [ "$(_rr_hash "$_rr_tree/$_rr_path")" = "$_rr_digest" ] || _rr_fail "$_rr_path"
done <<MERV_RUNTIME_PROFILE
$_rr_profile
MERV_RUNTIME_PROFILE
MERV_BASE=$_rr_live
. "$_rr_tree/settings/var_settings.sh" || _rr_fail paths
MERV_BASE=$_rr_tree
while IFS=' ' read -r _rr_digest _rr_path; do
  case "$_rr_path" in settings/var_settings.sh|templates/*|functions/*|install.sh) continue ;; esac
  . "$_rr_tree/$_rr_path" || _rr_fail "$_rr_path"
done <<MERV_RUNTIME_IMPORTS
$_rr_profile
MERV_RUNTIME_IMPORTS
MERV_BASE=$_rr_live
. "$_rr_tree/templates/mervlan_templates.sh" || _rr_fail templates

_rr_authority() {
  local barrier state
  merv_identity_matches "$RUNTIME_PARENT" "$RUNTIME_PARENT_START" &&
  merv_owner_v2_matches "$RUNTIME_LOCK" "$RUNTIME_PID" "$RUNTIME_START" "$RUNTIME_NONCE" /proc &&
  [ "$(_rr_hash "$MERV_UPDATE_JOURNAL")" = "$RUNTIME_JOURNAL" ] &&
  merv_update_journal_state &&
  [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_RUN:$MERV_UPDATE_JOURNAL_ACTIVATION" = "2:$RUNTIME_RUN:$RUNTIME_ACTIVATION" ] &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$RUNTIME_BINDING" ] || return 1
  case "$RUNTIME_RECONCILED:$MERV_UPDATE_JOURNAL_STATE" in
    0:active|1:completed) ;;
    *) return 1 ;;
  esac
  case "$RUNTIME_ACTIVATION:$MERV_UPDATE_COMBINED_STATE" in
    0:*|1:activation-started|1:recovery-required|1:reconciled) ;;
    *) return 1 ;;
  esac
  if [ "$RUNTIME_ACTIVATION" = 1 ]; then
    local fence="$MERV_STATE_ROOT/target-runtime.started"
    [ -n "$RUNTIME_FENCE_BOOT" ] && [ ! -L "$fence" ] && [ -d "$fence" ] &&
    [ ! -L "$fence/boot" ] && [ -f "$fence/boot" ] &&
    printf '%s|%s\n' "$RUNTIME_FENCE_BOOT" "$RUNTIME_BINDING" | cmp -s - "$fence/boot" || return 1
  fi
  if [ "$RUNTIME_QUIESCE" = absent ]; then
    [ "$RUNTIME_RECONCILED" = 1 ] &&
    merv_update_state_path_valid "$MERV_UPDATE_QUIESCE_FILE" &&
    merv_owner_lock_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" || return 1
  else
    [ "$(_rr_hash "$MERV_UPDATE_QUIESCE_FILE")" = "$RUNTIME_QUIESCE" ] &&
    merv_update_quiesce_active &&
    [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$RUNTIME_RUN" ] || return 1
  fi
  if [ -n "${_rr_event_nonce:-}" ]; then
    merv_owner_v2_matches "$_rr_event_lock" "$$" "$_rr_event_start" "$_rr_event_nonce" /proc || return 1
  fi
  case "$RUNTIME_CONTEXT" in
    live)
      merv_owner_v2_matches "${RUNTIME_LOCK%/*}/mervlan_action.lock" "$RUNTIME_ACTION_PID" \
        "$RUNTIME_ACTION_START" "$RUNTIME_ACTION_NONCE" /proc &&
      merv_owner_v2_matches "${RUNTIME_LOCK%/*}/mervlan_manager.lock" "$RUNTIME_PID" \
        "$RUNTIME_START" "$RUNTIME_MANAGER_NONCE" /proc ;;
    independent)
      for barrier in mervlan_action.lock mervlan_manager.lock; do
        state=$(merv_owner_lock_state "${RUNTIME_LOCK%/*}/$barrier" /proc || :)
        case "$state" in absent|dead|reused) ;; *) return 1 ;; esac
      done ;;
    *) return 1 ;;
  esac
}

_rr_file_equal() {
  [ ! -L "$1" ] && [ -f "$1" ] && [ ! -L "$2" ] && [ -f "$2" ] && cmp -s "$1" "$2"
}

_rr_file_slot() {
  [ ! -L "$1" ] && { [ -f "$1" ] || merv_owner_lock_absent_authoritative "$1"; }
}

_rr_publish_file() {
  local src=$1 dest=$2 tmp
  shift 2
  if _rr_file_equal "$src" "$dest" &&
     { [ "$#" = 0 ] || [ "$(LC_ALL=C ls -ld "$dest" | awk '{print $1}')" = -rw-r--r-- ]; }; then
    return 0
  fi
  [ ! -L "$src" ] && [ -f "$src" ] && merv_owner_lock_path_chain_safe "${dest%/*}" &&
  { [ -L "$dest" ] || _rr_file_slot "$dest"; } &&
  _rr_authority && merv_identity_nonce_next || return 1
  tmp="$dest.mervlan-new.$MERV_IDENTITY_NONCE"
  (umask 077; set -C; cat "$src" >"$tmp") || return 1
  if chmod 644 "$tmp" && _rr_file_equal "$src" "$tmp" && _rr_authority &&
     { [ ! -L "$dest" ] || rm -f "$dest"; } && _rr_file_slot "$dest" &&
     mv -f "$tmp" "$dest" && _rr_file_equal "$src" "$dest"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

_rr_projection_dirs() {
  local mode=$1 d
  for d in "$TMP_DIR" "$TMP_DIR/logs" "$TMP_DIR/logs/node_workers" "$TMP_DIR/locks" \
      "$TMP_DIR/progress" "$TMP_DIR/results" "$TMP_DIR/results/vlan_changes" "$TMP_DIR/results/client_collection" \
      "$PUBLIC_DIR" "$PUBLIC_DIR/settings" "$PUBLIC_DIR/docs" "$PUBLIC_DIR/diagrams" "$PUBLIC_DIR/images" \
      "$PUBLIC_DIR/vendor" "$PUBLIC_DIR/.ssh" "$PUBLIC_DIR/tmp/results" "$PUBLIC_DIR/tmp/logs"; do
    merv_owner_lock_path_chain_safe "$d" || return 1
    if [ "$mode" = verify ]; then [ -d "$d" ] || return 1; fi
  done
  if [ "$mode" = publish ]; then _rr_authority && create_dirs || return 1; fi
  for d in "$TMP_DIR/logs/cli_output.log" "$TMP_DIR/logs/vlan_manager.log" "$TMP_DIR/logs/boot_wrap.log"; do
    _rr_file_slot "$d" || return 1
    if [ "$mode" = verify ]; then [ -f "$d" ] || return 1; fi
  done
  if [ "$mode" = publish ]; then _rr_authority && create_logs preserve || return 1; fi
}

_rr_projection_assets() {
  local mode=$1 src dest public_key="$_rr_tree/.ssh/vlan_manager.pub"
  while IFS=' ' read -r src dest; do
    if [ "$mode" = publish ]; then
      _rr_publish_file "$_rr_tree/$src" "$PUBLIC_DIR/$dest" || return 1
    else
      _rr_file_equal "$_rr_tree/$src" "$PUBLIC_DIR/$dest" || return 1
    fi
  done <<'MERV_PROJECTION_ASSETS'
www/index.html index.html
www/vlan_index_style.css vlan_index_style.css
www/vlan_form_style.css vlan_form_style.css
www/help.html help.html
www/view_logs.html view_logs.html
www/settings/loading_actions.json settings/loading_actions.json
www/vendor/marked.umd.js vendor/marked.umd.js
www/vendor/github-markdown-dark.css vendor/github-markdown-dark.css
www/vendor/THIRD_PARTY_LICENSES.md vendor/THIRD_PARTY_LICENSES.json
docs/HELP.md docs/HELP.json
docs/diagrams/topology-1_local.svg diagrams/topology-1_local.svg
docs/diagrams/topology-2_aimesh.svg diagrams/topology-2_aimesh.svg
docs/diagrams/topology-3_standalone-ap.svg diagrams/topology-3_standalone-ap.svg
docs/diagrams/topology-4_node-to-main.svg diagrams/topology-4_node-to-main.svg
docs/images/mervlan_help.svg images/mervlan_help.svg
MERV_PROJECTION_ASSETS
  dest="$PUBLIC_DIR/settings/hardware_profiles.json"
  if [ "$mode" = publish ]; then _rr_publish_file "$_rr_work/hardware_profiles.json" "$dest" || return 1; fi
  _rr_file_equal "$_rr_work/hardware_profiles.json" "$dest" || return 1
  dest="$PUBLIC_DIR/.ssh/vlan_manager.json"
  if [ -e "$public_key" ] || [ -L "$public_key" ]; then
    if [ "$mode" = publish ]; then _rr_publish_file "$public_key" "$dest" mode || return 1; fi
    _rr_file_equal "$public_key" "$dest" &&
    [ "$(LC_ALL=C ls -ld "$dest" | awk '{print $1}')" = -rw-r--r-- ]
  else
    if [ "$mode" = publish ] && ! merv_owner_lock_absent_authoritative "$dest"; then
      { [ -L "$dest" ] || [ -f "$dest" ]; } && _rr_authority && rm -f "$dest" || return 1
    fi
    merv_owner_lock_absent_authoritative "$dest"
  fi
}

_rr_projection_links() {
  local mode=$1 target rel dest tmp
  while IFS=' ' read -r rel target; do
    dest="$PUBLIC_DIR/$rel"
    if [ -L "$dest" ] && [ "$(readlink "$dest")" = "$target" ]; then continue; fi
    [ "$mode" = publish ] && merv_owner_lock_path_chain_safe "${dest%/*}" &&
    { [ -L "$dest" ] || merv_owner_lock_absent_authoritative "$dest"; } &&
    _rr_authority && merv_identity_nonce_next || return 1
    tmp="$dest.mervlan-new.$MERV_IDENTITY_NONCE"
    merv_owner_lock_absent_authoritative "$tmp" && create_link "$target" "$tmp" || return 1
    if ! { [ -L "$tmp" ] && [ "$(readlink "$tmp")" = "$target" ] && _rr_authority &&
           { [ ! -L "$dest" ] || rm -f "$dest"; } &&
           merv_owner_lock_absent_authoritative "$dest" && mv -f "$tmp" "$dest" &&
           [ -L "$dest" ] && [ "$(readlink "$dest")" = "$target" ]; }; then
      rm -f "$tmp"
      return 1
    fi
  done <<MERV_PROJECTION_LINKS
settings/settings.json $SETTINGS_FILE
tmp/logs/cli_output.json $TMP_DIR/logs/cli_output.log
tmp/logs/vlan_manager.json $TMP_DIR/logs/vlan_manager.log
tmp/logs/boot_wrap.json $TMP_DIR/logs/boot_wrap.log
tmp/logs/node_workers $TMP_DIR/logs/node_workers
tmp/results/vlan_clients.json $TMP_DIR/results/vlan_clients.json
tmp/progress $TMP_DIR/progress
MERV_PROJECTION_LINKS
}

_rr_menu() {
  local mode=$1 file=$2 page=${3:-}
  LC_ALL=C awk -v mode="$mode" -v page="$page" '
    /index:[[:space:]]*"menu_[^"]+"/ { lan=($0 ~ /index:[[:space:]]*"menu_LAN"/); if (lan) lans++ }
    /tabName:[[:space:]]*"MerVLAN"/ {
      if ($0 !~ /^[[:space:]]*\{url: "user[0-9]+\.asp", tabName: "MerVLAN"\},[[:space:]]*$/) { bad=1; next }
      name=$0; sub(/^[^"]*"/,"",name); sub(/".*/,"",name)
      if (claim!="" && claim!=name) bad=1
      claim=name; entries++
      if (lan && name==page) exact++
      next
    }
    {
      line=$0; gsub(/[[:space:]]/,"",line)
      if (page!="" && (index(line,"url:\"" page "\"") || index(line,"url:\"/" page "\"") ||
          index(line,"url:\"/user/" page "\""))) bad=1
      if (lan && line ~ /^\{url:"NULL",tabName:"__INHERIT__"\},?$/) {
        ends++; lan=0
        if (mode=="render") print "{url: \"" page "\", tabName: \"MerVLAN\"},"
      }
      if (mode=="render") print
    }
    END {
      if (bad || lans!=1 || ends!=1 || (mode=="verify" && (entries!=1 || exact!=1))) exit 1
      if (mode=="scan") print claim
    }
  ' "$file"
}

_rr_page_valid() {
  case "$1" in *[!A-Za-z0-9.]*) return 1 ;; esac
  printf '%s\n' "$1" | LC_ALL=C grep -Eq '^user[0-9]+\.asp$'
}

_rr_page_owned() {
  local file=$1 source=$2
  _rr_file_slot "$file" &&
  { _rr_file_equal "$source" "$file" ||
    { grep -Eq '^[[:space:]]*<!-- mervlan\.asp version="[0-9.]+" -->$' "$file" &&
      grep -Fq '<title>Merlin VLAN Manager</title>' "$file" &&
      grep -Fq '"/user/mervlan/index.html?' "$file"; }; }
}

_rr_menu_mount_state() {
  # The temp file can have been renamed while its old inode is still bound.
  awk -v target="$_rr_menu_effective" '
    $5==target {
      count++
      if ($4 ~ /^(\/tmp)?\/menuTree\.js(\\040\(deleted\)|\/\/deleted)?$/) ours++
    }
    END {
      if (count==0) print "unmounted"
      else if (count==1 && ours==1) print "bound"
      else exit 1
    }
  ' /proc/self/mountinfo
}

_rr_projection_webui() {
  local mode=$1 current= generated= metadata= claim page version am_webui_page source entry other key value actual mounted digest
  _rr_file_slot "$CUSTOM_SETTINGS_FILE" && _rr_file_slot "$_rr_menu_generated" &&
  [ ! -L "$_rr_menu_effective" ] && [ -f "$_rr_menu_effective" ] || return 1
  current=$(_rr_menu scan "$_rr_menu_effective") || return 1
  if [ -f "$_rr_menu_generated" ]; then generated=$(_rr_menu scan "$_rr_menu_generated") || return 1; fi
  if [ -f "$CUSTOM_SETTINGS_FILE" ]; then
    metadata=$(awk '
      $1=="mervlan_page" { if (++n>1 || NF!=2 || $2 !~ /^user[0-9]+\.asp$/) bad=1; page=$2 }
      END { if (bad) exit 1; print page }
    ' "$CUSTOM_SETTINGS_FILE") || return 1
  fi
  claim=${current:-${generated:-$metadata}}
  for page in "$current" "$generated" "$metadata"; do
    [ -z "$page" ] || [ "$claim" = "$page" ] || return 1
  done

  source="$_rr_tree/mervlan.asp"
  [ ! -L "$source" ] && [ -f "$source" ] || return 1
  # A vacant registered slot can be restored under the same page name.
  # Keeping that reservation also makes partial menu publication retryable.
  page=$claim
  if [ "$mode" = publish ]; then
    # After reboot, Merlin may assign the persisted page number to another
    # addon. With no MerVLAN menu claim, allocate a new slot and leave it alone.
    if [ -n "${RUNTIME_FENCE_BOOT:-}" ] && [ -z "$current$generated" ] && [ -n "$page" ] &&
       ! merv_owner_lock_absent_authoritative "$_rr_www/$page" &&
       ! _rr_page_owned "$_rr_www/$page" "$source"; then
      page=
    fi
    if [ -z "$page" ]; then
      am_get_webui_page "$source" || return 1
      page=${am_webui_page:-}
      _rr_page_valid "$page" &&
      { merv_owner_lock_absent_authoritative "$_rr_www/$page" ||
        _rr_file_equal "$source" "$_rr_www/$page"; } || return 1
    elif ! merv_owner_lock_absent_authoritative "$_rr_www/$page"; then
      _rr_page_owned "$_rr_www/$page" "$source" || return 1
    fi
  fi
  _rr_page_valid "$page" && _rr_menu scan "$_rr_menu_effective" "$page" >/dev/null || return 1
  if [ -f "$_rr_menu_generated" ]; then _rr_menu scan "$_rr_menu_generated" "$page" >/dev/null || return 1; fi
  if [ -f "$CUSTOM_SETTINGS_FILE" ]; then
    awk -v page="$page" '$1!="mervlan_page" && $2==page { bad=1 } END { exit bad }' "$CUSTOM_SETTINGS_FILE" || return 1
  fi
  version=$(awk 'NF { print $NF; exit }' "$_rr_tree/changelog.txt") || return 1
  case "$version" in v*) ;; *) version=unknown ;; esac

  if [ "$mode" = publish ]; then
    mounted=$(_rr_menu_mount_state) || return 1
    entry=$_rr_menu_effective other=$_rr_menu_generated
    if [ -f "$_rr_menu_generated" ] && [ "$mounted" = unmounted ]; then
      entry=$_rr_menu_generated other=$_rr_menu_effective
    fi
    # Retain B0's menu source, but refuse a divergent copy if choosing that
    # source would discard another tab. A renamed bind still has its old tabs.
    if [ -f "$other" ]; then
      LC_ALL=C awk '
        /tabName:[[:space:]]*"MerVLAN"/ { next }
        /url[[:space:]]*:/ {
          sub(/^[[:space:]]*/, ""); sub(/[[:space:]]*$/, "")
          if (FNR==NR) count[$0]++; else if (--count[$0]<0) bad=1
        }
        END { exit bad }
      ' "$entry" "$other" || return 1
    fi
    digest=$(_rr_hash "$entry") && _rr_menu render "$entry" "$page" >"$_rr_work/menuTree.js" &&
    _rr_menu verify "$_rr_work/menuTree.js" "$page" &&
    _rr_publish_file "$source" "$_rr_www/$page" &&
    [ "$(_rr_hash "$entry")" = "$digest" ] &&
    _rr_publish_file "$_rr_work/menuTree.js" "$_rr_menu_generated" || return 1
    if [ ! "$_rr_menu_generated" -ef "$_rr_menu_effective" ]; then
      _rr_authority && [ "$(_rr_menu_mount_state)" = "$mounted" ] || return 1
      if [ "$mounted" = bound ]; then umount "$_rr_menu_effective" || return 1; fi
      _rr_authority && mount -o bind "$_rr_menu_generated" "$_rr_menu_effective" || return 1
    fi
    for key in mervlan_page mervlan_state mervlan_version; do
      case "$key" in mervlan_page) value=$page ;; mervlan_state) value=enabled ;; *) value=$version ;; esac
      if ! { actual=$(am_settings_get "$key" 2>/dev/null) && [ "$actual" = "$value" ]; }; then
        _rr_authority && am_settings_set "$key" "$value" || return 1
      fi
    done
  fi
  _rr_file_equal "$source" "$_rr_www/$page" &&
  mounted=$(_rr_menu_mount_state) && [ "$mounted" = bound ] &&
  [ "$_rr_menu_generated" -ef "$_rr_menu_effective" ] &&
  _rr_file_equal "$_rr_menu_generated" "$_rr_menu_effective" &&
  _rr_menu verify "$_rr_menu_generated" "$page" && _rr_menu verify "$_rr_menu_effective" "$page" &&
  actual=$(am_settings_get mervlan_page) && [ "$actual" = "$page" ] &&
  actual=$(am_settings_get mervlan_state) && [ "$actual" = enabled ] &&
  actual=$(am_settings_get mervlan_version) && [ "$actual" = "$version" ]
}

_rr_public_projection() {
  local mode=${1:-verify} TEST_RUN=0 TEST_WEBUI=0 TMP_DIR="$TMPDIR" PUBLIC_DIR
  local _rr_www=${PUBLIC_MERV_BASE%/*} INSTALL_EXTERNAL_WWW_PHYSICAL_ROOT
  merv_owner_lock_path_chain_safe "${_rr_www%/*}" &&
  install_external_webui_root_validate "$_rr_www" || return 1
  _rr_www=$INSTALL_EXTERNAL_WWW_PHYSICAL_ROOT
  PUBLIC_DIR="$_rr_www/${PUBLIC_MERV_BASE##*/}"
  _rr_projection_dirs "$mode" && _rr_projection_assets "$mode" && _rr_projection_links "$mode" &&
  _rr_projection_webui "$mode"
}

# Keep this admission contract in sync with combined Update.
_rr_hold_clear() {
  (
    local root=${MERV_DHCP_HOLD_STATE_ROOT:-} marker=${MERV_DHCP_HOLD_LEGACY_MARKER:-${LOCKDIR}/merv_dhcp_hold.active}
    local dir parent entry field status standard executable standard_ok=1 executable_ok=1
    merv_dhcp_hold_state_root_valid &&
    merv_dhcp_hold_valid_id "$MERV_DHCP_HOLD_CHAIN" || return 1
    # Check the nearest existing parent even when volatile directories are
    # missing after reboot. A symlink, obstruction or unreadable path is unknown.
    for dir in "${marker%/*}" "$root" "$root/owners" "$root/failsafe" "$root/handoffs" "$root/intents"; do
      merv_owner_lock_path_chain_safe "$dir" || return 1
      parent=$dir
      until [ -d "$parent" ]; do
        [ ! -L "$parent" ] && [ ! -e "$parent" ] || return 1
        parent=${parent%/*}
        [ -n "$parent" ] || return 1
      done
      [ -r "$parent" ] && [ -x "$parent" ] && ls -a "$parent" >/dev/null 2>&1 || return 1
    done
    case "${marker##*/}" in ''|.|..) return 1 ;; esac
    if [ -n "$RUNTIME_FENCE_BOOT" ]; then
      for entry in "$LOCKDIR"/merv_boot_shield.active "$LOCKDIR"/merv_boot_shield.ready \
          "$LOCKDIR"/merv_boot_shield.pid "$LOCKDIR"/merv_boot_shield.pid.start \
          "$LOCKDIR"/merv_boot_shield.handoff "$LOCKDIR"/merv_boot_shield.transient.lock; do
        merv_owner_lock_absent_authoritative "$entry" || return 1
      done
    fi
    for entry in "$marker" "$root/state.lock" "$root/recovery.pending" "$root"/.recovery.pending.tmp.* \
        "$root"/owners/* "$root"/owners/.[!.]* "$root"/owners/..?* \
        "$root"/failsafe/* "$root"/failsafe/.[!.]* "$root"/failsafe/..?* \
        "$root"/intents/* "$root"/intents/.[!.]* "$root"/intents/..?*; do
      [ ! -L "$entry" ] && [ ! -e "$entry" ] || return 1
    done
    for entry in "$root"/handoffs/* "$root"/handoffs/.[!.]* "$root"/handoffs/..?*; do
      if [ ! -L "$entry" ] && [ ! -e "$entry" ]; then continue; fi
      [ ! -L "$entry" ] && [ -d "$entry" ] && [ -r "$entry" ] && [ -x "$entry" ] || return 1
      for field in "$entry"/* "$entry"/.[!.]* "$entry"/..?*; do
        if [ ! -L "$field" ] && [ ! -e "$field" ]; then continue; fi
        [ ! -L "$field" ] && [ -f "$field" ] && [ -r "$field" ] || return 1
      done
      _merv_dhcp_handoff_load_locked "${entry##*/}" &&
      [ "$_MERV_DHCP_HANDOFF_STATE" = completed ] &&
      _merv_dhcp_handoff_ack_valid_locked "${entry##*/}" || return 1
    done
    status=$(merv_dhcp_hold_status) && merv_dhcp_hold_rules_absent || return 1
    printf '%s\n' "$status" | awk '
      $0=="desired=clear" { desired++; next }
      $0=="pending_recovery=no" { pending++; next }
      $0=="observed=chain=no drop_exact=0 chain_rules=0 forward_exact=0 forward_target=0 input_exact=0 input_target=0" { observed++; next }
      /^handoff .* state=completed failure_reason=none$/ { next }
      { bad=1 }
      END { exit !(desired==1 && pending==1 && observed==1 && !bad) }
    ' || return 1
    # XT8 --Lx lists rules without built-in policy declarations. Prefer
    # explicit standard evidence, but veto positive or conflicting evidence
    # in either view (including partial output from a failed query).
    standard=$(_merv_dhcp_ebtables -t filter -L 2>/dev/null) || standard_ok=0
    executable=$(_merv_dhcp_ebtables -t filter -L --Lx 2>/dev/null) || executable_ok=0
    printf '%s\n' "$standard" '__MERVLAN_LX__' "$executable" |
      awk -v hold="$MERV_DHCP_HOLD_CHAIN" -v std_ok="$standard_ok" -v lx_ok="$executable_ok" '
        BEGIN { view=1 }
        /^__MERVLAN_LX__$/ { if (++view != 2) bad=1; next }
        NF {
          lines[view]++
          for (i=1; i<=NF; i++) {
            word=$i; sub(/,$/, "", word)
            if (word==hold) bad=1
          }
        }
        /^Bridge table:/ && $0 !~ /^Bridge table: filter[[:space:]]*$/ { bad=1 }
        $1=="Bridge" && $2=="chain:" && ($3 ~ /^(INPUT|FORWARD)(,|$)/) {
          chain=$3; sub(/,$/, "", chain)
          if ($3!=chain "," || NF!=7 || $4!="entries:" || $5 !~ /^[0-9]+,$/ ||
              $6!="policy:" || $7 !~ /^(ACCEPT|DROP)$/) bad=1
          policy=$7
        }
        $1=="ebtables" && /[[:space:]]-P[[:space:]]+(INPUT|FORWARD)([[:space:]]|$)/ {
          chain=$5; policy=$6
          if (NF!=6 || $2!="-t" || $3!="filter" || $4!="-P" || policy !~ /^(ACCEPT|DROP)$/) bad=1
        }
        chain!="" {
          if (++seen[view,chain]!=1 || (chain in policies && policies[chain]!=policy)) bad=1
          policies[chain]=policy
          chain=""
        }
        END {
          standard=seen[1,"INPUT"]==1 && seen[1,"FORWARD"]==1
          executable=seen[2,"INPUT"]==1 && seen[2,"FORWARD"]==1
          if (std_ok && lines[1] && !standard) bad=1
          exit !(view==2 && !bad && ((std_ok && standard) || (lx_ok && executable)))
        }
      '
  ) || {
    printf '%s\n' '[MerVLAN Recovery] DHCP Hold verification rejected: clear state or filter-table evidence could not be confirmed.' >&2
    return 1
  }
}

_rr_hook() {
  local name=$1 file=$2 required=$3 template digest start end suffix variant
  [ ! -L "$file" ] && [ -f "$file" ] && [ -x "$file" ] || return 1
  start="### >>> MERVLAN START: ${file##*/} [tpl=$name.v"
  end="### <<< MERVLAN END: ${file##*/} [tpl=$name.v"
  if [ "$required" = 0 ]; then
    local rc=0
    LC_ALL=C grep -Fq -e "$start" -e "$end" "$file" || rc=$?
    [ "$rc" = 1 ]
    return
  fi
  variant=$(awk -v prefix="$start" '
    index($0,prefix)==1 { print substr($0,length(prefix)+1,1) }' "$file") || return 1
  case "$variant" in 1|2) ;; *) return 1 ;; esac
  template=$(tpl_path "$name" "$variant" "$file") || return 1
  digest=$(md5sum "$template") || return 1
  suffix=${template##*/}
  LC_ALL=C awk -v start="$start" -v end="$end" \
    -v suffix="${suffix#"$name.v"} md5=${digest%% *}]" '
    index($0,start)==1 { if ($0!=start suffix || inside || opened++) bad=1; inside=1; next }
    index($0,end)==1 { if ($0!=end suffix || !inside || closed++) bad=1; inside=0; next }
    inside { print }
    END { if (bad || opened!=1 || closed!=1 || inside) exit 1 }
  ' "$file" >"$_rr_work/hook.body" &&
  cmp -s "$template" "$_rr_work/hook.body"
}

_rr_boot() {
  local _rr_action=$1
  _rr_authority || exit 1
  merv_update_mutation_blocked() {
    [ "${ACTION:-}" = "$_rr_action" ] && _rr_authority && return 1
    return 0
  }
  # The original setting already has the requested value. Preserve its exact
  # bytes and avoid a settings rename or scratch file during an interruption.
  json_set_flag() {
    [ "$#" -eq 3 ] && [ "$1:$2:$3" = "BOOT_ENABLED:$_rr_enabled:$SETTINGS_FILE" ] &&
    cmp -s "$SETTINGS_FILE" "$_rr_tree/settings/settings.json" && _rr_authority
  }
  MERV_SKIP_NODE_SYNC=1
  set -- "$_rr_action" ''
  . "$_rr_boot_script"
}

_rr_boot_prepare() {
  local append='cat "$block_file" >> "$dest" || return 1'
  _rr_boot_script="$_rr_tree/functions/mervlan_boot.sh"
  [ -n "$RUNTIME_FENCE_BOOT" ] || return 0
  # Keep the frozen boot lifecycle. In this verified private copy, use the
  # boot script's existing same-directory staging path for a new block too.
  [ "$(grep -Fc "$append" "$_rr_boot_script")" = 1 ] &&
  sed '/^[[:blank:]]*cat "\$block_file" >> "\$dest" || return 1$/c\
      cp -p "$dest" "$tmp_new" \&\& cat "$block_file" >> "$tmp_new" \&\& mv -f "$tmp_new" "$dest" || return 1
' "$_rr_boot_script" >"$_rr_work/boot.sh" &&
  ! grep -Fq "$append" "$_rr_work/boot.sh" &&
  /bin/sh -n "$_rr_work/boot.sh" || return 1
  _rr_boot_script="$_rr_work/boot.sh"
}

# Keep the paired verifier identical to the one embedded in Update.
_merv_combined_inventory() {
  local standard executable rc=0
  standard=$(LC_ALL=C ebtables -t filter -L 2>/dev/null) &&
  executable=$(LC_ALL=C ebtables -t filter -L --Lx 2>/dev/null) || {
    printf '%s\n' 'ebtables inventory: listing acquisition failed' >&2
    return 1
  }
  # Standard supplies the built-in chains. --Lx may omit their policies
  # and may be empty after teardown. Compare evidence per chain, in order.
  printf '%s\n' "$standard" '__MERVLAN_LX__' "$executable" | LC_ALL=C awk '
    function builtin(c) { return c ~ /^(INPUT|FORWARD|OUTPUT)$/ }
    function rule(first, c, view,    i,j,n,a,t,s) {
      if ($first=="!") { s=" !"; first++ }
      if ($first !~ /^-[[:alpha:]]|^--[[:alpha:]]/ || c=="") { bad=1; return }
      for (i=first; i<=NF; i++) {
        t=$i
        if (t ~ /^(-j|--jump)$/ && (i==NF || $(i+1) ~ /^-/)) bad=1
        if (i>first && $(i-1) ~ /^(-s|-d|--mac-source|--mac-destination)$/) {
          n=split(t,a,":")
          for (j=1; j<=n && a[j] ~ /^[[:xdigit:]][[:xdigit:]]?$/; j++) {}
          if (n==6 && j==7) {
            t=""
            for (j=1; j<=n; j++)
              t=t (j==1 ? "" : ":") (length(a[j])==1 ? "0" : "") tolower(a[j])
          }
        }
        s=s " " t
      }
      rules[view,c,++count[view,c]]=s
      names[c]=1
    }
    /^__MERVLAN_LX__$/ { if (++lx!=1) bad=1; next }
    !NF { next }
    !lx && /^Bridge table: filter[[:space:]]*$/ { if (++table!=1) bad=1; next }
    !lx && /^Bridge chain:/ {
      chain=$3; sub(/,$/, "", chain)
      if (!table || NF!=7 || chain !~ /^[A-Za-z0-9_.:-]+$/ || $3!=chain "," ||
          $4!="entries:" || $5 !~ /^[0-9]+,$/ || $6!="policy:" ||
          $7 !~ /^(ACCEPT|DROP|RETURN)$/ || (builtin(chain) && $7=="RETURN") ||
          ++declared[0,chain]!=1) bad=1
      entries[chain]=$5+0; policy[chain]=$7; names[chain]=1
      next
    }
    !lx && ($1 ~ /^-/ || $1=="!") { rule(1,chain,0); next }
    lx && $1=="ebtables" && $2=="-t" && $3=="filter" && $5 ~ /^[A-Za-z0-9_.:-]+$/ {
      c=$5; names[c]=1
      if ($4=="-N" && NF==5 && !builtin(c) && ++declared[1,c]==1) next
      if ($4=="-P" && NF==6 && $6 ~ /^(ACCEPT|DROP|RETURN)$/ && !(c in lx_policy)) {
        lx_policy[c]=$6; next
      }
      if ($4=="-A" && NF>=6) { rule(6,c,1); next }
    }
    { bad=1 }
    END {
      if (bad || lx!=1 || table!=1 || !declared[0,"INPUT"] ||
          !declared[0,"FORWARD"] || !declared[0,"OUTPUT"]) exit 2
      for (c in names)
        if (!declared[0,c] || (!builtin(c) && !declared[1,c]) ||
            (c in lx_policy && lx_policy[c]!=policy[c])) exit 2
      for (c in names) {
        if (count[0,c]+0!=entries[c] || count[0,c]+0!=count[1,c]+0) exit 3
        for (i=1; i<=count[0,c]; i++) if (rules[0,c,i]!=rules[1,c,i]) exit 3
      }
    }
  ' || rc=$?
  case "$rc" in
    0) printf '%s\n' "$standard" ;;
    2) printf '%s\n' 'ebtables inventory: malformed or conflicting chain evidence' >&2; return 1 ;;
    *) printf '%s\n' 'ebtables inventory: conflicting rule identity or count' >&2; return 1 ;;
  esac
}

_merv_combined_parent_jumps() {
  merv_ebtables_verify_parent_jumps "$1" "$2" &&
  [ "$(merv_ebtables_rule_count_exact "$1" INPUT "-j $2")" = 1 ] &&
  [ "$(merv_ebtables_rule_count_exact "$1" FORWARD "-j $2")" = 1 ]
}

_merv_combined_chain_absent() {
  printf '%s\n' "$1" | awk -v chain="$2" '
    { for (i=1; i<=NF; i++) { word=$i; sub(/,$/, "", word); if (word==chain) bad=1 } }
    END { exit bad }'
}

# Import only reviewed definitions from the pinned installer.
sed -n '/^install_path_present() {$/,/^}$/p;
  /^install_path_chain_safe() {$/,/^}$/p;
  /^install_external_webui_root_validate() {$/,/^}$/p;
  /^create_dirs() {$/,/^}$/p;
  /^create_logs() {$/,/^}$/p;
  /^create_link() {$/,/^}$/p' "$_rr_tree/install.sh" >"$_rr_work/projection.sh" &&
. "$_rr_work/projection.sh" || _rr_fail 'projection helpers'
for _rr_helper in install_external_webui_root_validate create_dirs create_logs create_link; do
  type "$_rr_helper" >/dev/null 2>&1 || _rr_fail 'projection helpers'
done
# B0's catalog is generated from the probe's fixed model definitions.
# Compare a scratch copy without executing the probe's live settings writes.
sed -n '/^merv_generate_public_hardware_profiles() {$/,/^}$/p' "$_rr_tree/functions/hw_probe.sh" >"$_rr_work/catalog.sh" &&
/bin/sh -c 'MERV_BASE=$1 PUBLIC_SETTINGS_DIR=$2; . "$2/catalog.sh" && merv_generate_public_hardware_profiles' \
  recovery-catalog "$_rr_tree" "$_rr_work" || _rr_fail 'hardware catalog'
_rr_enabled=$(json_get_flag BOOT_ENABLED '' "$SETTINGS_FILE")
case "$_rr_enabled" in 1) _rr_action=enable ;; 0) _rr_action=disable ;; *) _rr_fail BOOT_ENABLED ;; esac
_rr_event_lock=${RUNTIME_LOCK%/*}/vlan_event.lock
_rr_authority && merv_owner_lock_acquire "$_rr_event_lock" 0 0 vlan_event || _rr_fail 'local Heal lock'
_rr_event_nonce=$MERV_LOCK_NONCE _rr_event_start=$MERV_LOCK_START
trap '_rr_status=$?; trap - EXIT
  merv_owner_lock_release "$_rr_event_lock" "$_rr_event_nonce" || _rr_status=1
  exit "$_rr_status"' EXIT
_rr_product=$(nvram get productid) && [ -n "$_rr_product" ] &&
_rr_file_equal "$SETTINGS_FILE" "$_rr_tree/settings/settings.json" &&
[ "$(json_get_flag IS_NODE '' "$SETTINGS_FILE")" = 0 ] &&
[ "$(json_get_flag PRODUCTID '' "$SETTINGS_FILE")" = "$_rr_product" ] &&
_rr_authority && _rr_hold_clear || _rr_fail 'original MAIN settings, hardware identity or DHCP Hold'
_rr_menu_generated=/tmp/menuTree.js
_rr_menu_effective=/www/require/modules/menuTree.js
for _rr_path in "$_rr_menu_generated" "$_rr_menu_effective" "$CUSTOM_SETTINGS_FILE"; do
  merv_owner_lock_path_chain_safe "${_rr_path%/*}" || _rr_fail 'WebUI path'
done
[ -r /usr/sbin/helper.sh ] && . /usr/sbin/helper.sh || _rr_fail 'Merlin helpers'
for _rr_helper in am_get_webui_page am_settings_get am_settings_set; do
  type "$_rr_helper" >/dev/null 2>&1 || _rr_fail 'Merlin helpers'
done
if ! _rr_public_projection; then
  _rr_authority && _rr_hold_clear && _rr_public_projection publish &&
  _rr_public_projection || _rr_fail 'public projection'
fi
merv_owner_lock_path_chain_safe "$SCRIPTS_DIR" || _rr_fail 'script directory'
for _rr_hook_path in "$SERVICES_START" "$SERVICE_EVENT_WRAPPER"; do
  [ ! -L "$_rr_hook_path" ] && [ ! -L "$_rr_hook_path.new" ] || _rr_fail 'script path'
  if [ -e "$_rr_hook_path" ]; then [ -f "$_rr_hook_path" ] || _rr_fail 'script path'; fi
  if [ -e "$_rr_hook_path.new" ]; then [ -f "$_rr_hook_path.new" ] || _rr_fail 'script scratch path'; fi
done
# The authenticated original libraries may require a preinitialized filter.
# Both boot actions leave this context in place for exact readback.
MAX_SSIDS=$(json_get_section_value Hardware MAX_SSIDS "$_rr_tree/settings/settings.json") &&
merv_is_uint "$MAX_SSIDS" && [ "$MAX_SSIDS" -gt 0 ] 2>/dev/null || _rr_fail 'original hardware SSID count'
_rr_pairs=$(merv_qt_expected_iface_vid_list) || _rr_fail 'managed interface mapping'
_rr_boot_prepare && _rr_authority && _rr_hold_clear || _rr_fail 'boot preparation, authority or DHCP Hold'
if [ -n "$RUNTIME_FENCE_BOOT" ]; then
  merv_qt_teardown || _rr_fail 'quarantine teardown'
fi
if [ -n "$_rr_pairs" ]; then
  merv_qt_ensure_expected_rules || _rr_fail quarantine
fi
_rr_hold_clear && _rr_boot setupenable >&2 &&
_rr_hold_clear && _rr_boot "$_rr_action" >&2 &&
_rr_authority && _rr_hold_clear || _rr_fail 'boot lifecycle or DHCP Hold'
_rr_hook "$TEMPLATE_SERVICES_ADDON" "$SERVICES_START" 1 &&
_rr_hook "$TEMPLATE_SERVICE_EVENT" "$SERVICE_EVENT_WRAPPER" 1 &&
_rr_hook "$TEMPLATE_SERVICES" "$SERVICES_START" "$_rr_enabled" || _rr_fail hooks
_rr_cru=$(merv_cmd cru) && _rr_cron=$("$_rr_cru" l) || _rr_fail cron
printf '%s\n' "$_rr_cron" | awk -v enabled="$_rr_enabled" -v path="$_rr_live/functions/heal_event.sh" '
  /mervlan_health/ || index($0, path " cron") {
    seen++
    if ($1=="*/5" && $2=="*" && $3=="*" && $4=="*" && $5=="*" && $6==path &&
        $7=="cron" && $8=="#mervlan_health#" && NF==8) exact++
  }
  END { exit !(enabled==1 ? seen==1 && exact==1 : seen==0) }
' || _rr_fail cron
_rr_dump=$(_merv_combined_inventory) || _rr_fail 'rule inventory'
if [ -n "$_rr_pairs" ] || ! _merv_combined_chain_absent "$_rr_dump" "$MERV_QT_CHAIN"; then
  [ -n "$_rr_pairs" ] || [ -z "$RUNTIME_FENCE_BOOT" ] || _rr_fail 'quarantine chain evidence'
  _merv_combined_parent_jumps "$_rr_dump" "$MERV_QT_CHAIN" || _rr_fail 'quarantine chain evidence'
  merv_qt_verify_exact "$_rr_dump" || _rr_fail 'quarantine rule identity'
fi
if [ "$_rr_enabled" = 1 ]; then
  _merv_combined_parent_jumps "$_rr_dump" "$MERV_MAC_CHAIN" || _rr_fail 'MAC Shield chain evidence'
  merv_mac_shield_verify_exact "$_rr_dump" || _rr_fail 'MAC Shield rule identity'
else
  _merv_combined_chain_absent "$_rr_dump" "$MERV_MAC_CHAIN" || _rr_fail 'MAC Shield chain evidence'
fi
_rr_authority && _rr_hold_clear && _rr_public_projection && _rr_authority ||
  _rr_fail 'final public projection, DHCP Hold or authority'
(umask 077; set -C
  printf 'runtime-verified|%s|%s|%s\n' "$RUNTIME_RUN" "$RUNTIME_JOURNAL" "$RUNTIME_NONCE" >"$_rr_work/runtime.result")
MERV_ORIGINAL_RUNTIME
  printf 'runtime-verified|%s|%s|%s\n' "$run" "$journal_digest" "$nonce" |
    cmp -s - "$RECOVERY_WORK/runtime.result" &&
  recovery_combined_runtime_authority
}

recovery_combined_restore_locked() {
  local mac="$RECOVERY_WORK/original-mac" expected_active expected_checkpoint expected_trust
  local size active_size trust_size trust active_fs backup_fs original_profile runtime_verified=0 resuming=$terminal
  if [ -n "$preparation" ]; then
    recovery_export_maintenance_context && recovery_combined_original_owner_gone &&
    recovery_combined_preparation_matches || return 1
  fi
  recovery_update_recovery_status &&
  [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal_digest" ] &&
  recovery_combined_quiesce_matches &&
  recovery_workspace_prepare &&
  recovery_validate_archive "$original_archive" combined &&
  [ "$RECOVERY_TRUST_MODE" = modern ] &&
  [ -f "$mac/format" ] && recovery_combined_original_valid &&
  original_profile=$(recovery_combined_profile) && recovery_combined_original_valid || return 1
  # Cold imports resolve against the validated original backup tree.
  if [ "$context" = independent ]; then
    local MERV_BASE="$RECOVERY_TREE"
    unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED
    . "$RECOVERY_TREE/settings/lib_owner_lock.sh" || return 1
  fi
  recovery_combined_fence_admit && recovery_combined_runtime_authority || return 1
  if [ "$terminal" = 1 ]; then
    # A visible rename may have outlived a failed flush. Flush and read the
    # exact record again before using it as the terminal fence.
    sync && recovery_combined_terminal_authority &&
    recovery_combined_retirement_marker_valid || return 1
  fi
  expected_active=$(recovery_mac_identity "$mac/active.db") &&
  expected_checkpoint=$(recovery_mac_identity "$RECOVERY_TREE/tmp/mac_shield.db") &&
  printf 'format=1\nactive=%s\ncheckpoint=%s\n' "$expected_active" "$expected_checkpoint" |
    cmp -s - "$mac/format" || return 1
  (cd "$RECOVERY_TREE" && find . -print) >"$RECOVERY_WORK/tree.relative" &&
  LC_ALL=C sort "$RECOVERY_WORK/tree.relative" >"$RECOVERY_WORK/tree.expected" || return 1
  trust="$MERVLAN_RECOVERY_STATE_ROOT/ssh_trust/known_hosts.v1"
  expected_trust=absent
  if [ "$RECOVERY_TRUST_PRESENT" = 1 ]; then
    expected_trust=$(recovery_update_digest "$RECOVERY_TRUST_FILE") || return 1
  fi
  if [ "$activation" = 1 ]; then
    recovery_combined_fence_arm || return 1
  fi
  if [ -n "$preparation" ]; then
    recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT" &&
    [ "$(recovery_mac_identity "$trust")" = "$expected_trust" ] &&
    recovery_combined_promote_prepared || return 1
  fi
  if [ "$terminal" = 1 ]; then
    # Persistent state must already match. The volatile MAC database and
    # runtime still need verification on this execution.
    recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT" &&
    [ "$(recovery_mac_identity "$trust")" = "$expected_trust" ] || return 1
  elif [ "$MERV_UPDATE_COMBINED_STATE" = prepared ] && recovery_combined_no_replacement &&
       recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT" &&
       [ "$(recovery_mac_identity "$trust")" = "$expected_trust" ]; then
    # A prepared marker with empty slots records the verified boundary and
    # remains retryable if volatile MAC or runtime reconciliation stops.
    recovery_combined_authority || return 1
    if recovery_path_absent_authoritative "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery"; then
      recovery_begin_durable_recovery || return 1
    fi
    sync && recovery_combined_authority && recovery_combined_no_replacement &&
    merv_maintenance_recovery_matches recovery "$RECOVERY_JFFS_OLD" "$RECOVERY_JFFS_STAGE" &&
    [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = prepared ] || return 1
    RECOVERY_DURABLE_RECOVERY_OWNED=1
  else
    [ -z "$preparation" ] || return 1
    recovery_path_parent_prepare "$active_mac" &&
    recovery_path_parent_prepare "$MERVLAN_RECOVERY_ACTIVE_ROOT" || return 1
    # Both installation renames must stay on the backup filesystem.
    active_fs=$(df -Pk "${MERVLAN_RECOVERY_ACTIVE_ROOT%/*}" | awk 'NR==2 && NF==6 {print $1, $6}')
    backup_fs=$(df -Pk "$MERVLAN_RECOVERY_BACKUP_ROOT" | awk 'NR==2 && NF==6 {print $1, $6}')
    [ -n "$active_fs" ] && [ "$active_fs" = "$backup_fs" ] || return 1
    size=$(recovery_path_size_kb "$RECOVERY_TREE")
    active_size=$(recovery_path_size_kb "$mac/active.db")
    trust_size=$(recovery_path_size_kb "$RECOVERY_TRUST_FILE")
    recovery_path_chain_safe "${trust%/*}" && [ ! -L "$trust" ] &&
    recovery_require_space "${active_mac%/*}" "$active_size" "active MAC staging" &&
    recovery_require_space "$MERVLAN_RECOVERY_BACKUP_ROOT" "$((size + active_size + trust_size))" "original installation staging" &&
    recovery_require_space "$MERVLAN_RECOVERY_STATE_ROOT" "$trust_size" "original trust staging" &&
    recovery_combined_replace &&
    recovery_combined_authority && recovery_publish_target_trust || return 1
  fi
  recovery_combined_active_mac "$active_mac" "$expected_active" &&
  recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT" &&
  [ "$(recovery_mac_identity "$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db")" = "$expected_checkpoint" ] &&
  [ "$(recovery_mac_identity "$active_mac")" = "$expected_active" ] &&
  [ "$(recovery_mac_identity "$trust")" = "$expected_trust" ] &&
  sync && recovery_update_recovery_status && recovery_combined_runtime_authority || return 1
  if [ "$runtime" != files ]; then
    recovery_combined_runtime &&
    recovery_combined_tree_matches "$MERVLAN_RECOVERY_ACTIVE_ROOT" &&
    [ "$(recovery_mac_identity "$MERVLAN_RECOVERY_ACTIVE_ROOT/tmp/mac_shield.db")" = "$expected_checkpoint" ] &&
    [ "$(recovery_mac_identity "$active_mac")" = "$expected_active" ] &&
    [ "$(recovery_mac_identity "$trust")" = "$expected_trust" ] &&
    sync && recovery_update_recovery_status && recovery_combined_runtime_authority || return 1
    runtime_verified=1
    if [ "$runtime" = finalize ]; then
      if [ "$terminal" = 0 ]; then recovery_combined_commit_reconciled || return 1; fi
      recovery_combined_retire_reconciled "$resuming"
      return $?
    fi
    # This result is local to this attempt. The format-2 journal and the
    # maintenance marker still describe unresolved Recovery.
    recovery_log "Original runtime verified under the unresolved journal."
    return 4
  fi
  recovery_error "Original installation and MAC verified; runtime reconciliation is still required."
  return 3
}

# Internal file/runtime modes are source-only. Status 3 reports verified files. Status 4 additionally
# reports verified runtime for this execution. Both retain Recovery evidence.
# Finalize returns zero after verified terminal retirement.
recovery_combined_restore() {
  local context=$1 active_mac=$2 runtime=${3:-files} journal_digest quiesce_digest original_archive rc=0
  local original_binding activation terminal=0 target_retirement=0
  local preparation= preparation_digest= forward_stage= forward_old=
  local run workspace archive_hash id backup_hash meta_hash original_pid original_start original_nonce stat path header
  local runtime_fence="$MERVLAN_RECOVERY_STATE_ROOT/target-runtime.started"
  local runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
  [ "${MERVLAN_RECOVERY_SOURCE_ONLY:-0}" = 1 ] || [ "$context:$runtime" = independent:finalize ] || return 1
  case "$context" in live|independent) ;; *) return 1 ;; esac
  case "$runtime" in files|runtime|finalize) ;; *) return 1 ;; esac
  case "$MERVLAN_RECOVERY_ACTIVE_ROOT" in /|/jffs|/jffs/addons|/tmp|'') return 1 ;; esac
  case "$active_mac" in "$MERVLAN_RECOVERY_ACTIVE_ROOT"|"$MERVLAN_RECOVERY_ACTIVE_ROOT"/*) return 1 ;; esac
  for path in "$MERVLAN_RECOVERY_ACTIVE_ROOT" "$MERVLAN_RECOVERY_STATE_ROOT" \
    "$MERVLAN_RECOVERY_BACKUP_ROOT" "$MERVLAN_RECOVERY_TMP_ROOT" "${active_mac%/*}"; do
    recovery_path_chain_safe "$path" || return 1
  done
  path="$MERVLAN_RECOVERY_STATE_ROOT/update.journal"
  [ ! -L "$path" ] && [ -f "$path" ] && IFS= read -r header <"$path" || return 1
  case "$header:$context:$runtime" in
    format=2:*|format=1:independent:finalize) ;;
    *) return 1 ;;
  esac
  [ ! -L "$active_mac" ] &&
  { [ "$context" = live ] || [ -z "${LIB_MAINTENANCE_RECOVERY_LOADED:-}" ]; } &&
  recovery_load_update_state "combined-$context" && recovery_load_durable_state &&
  journal_digest=$(recovery_update_digest "$MERV_UPDATE_JOURNAL") &&
  quiesce_digest=$(recovery_mac_identity "$MERV_UPDATE_QUIESCE_FILE") &&
  merv_update_journal_state &&
  [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal_digest" ] &&
  [ "$header" = "format=$MERV_UPDATE_JOURNAL_FORMAT" ] || return 1
  activation=$MERV_UPDATE_JOURNAL_ACTIVATION
  case "$header:$activation:$runtime" in
    format=1:0:finalize|format=2:0:*|format=2:1:finalize) ;;
    *) return 1 ;;
  esac
  if [ "$header" = format=1 ]; then
    case "$journal_digest$quiesce_digest" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#journal_digest}:${#quiesce_digest}" = 64:64 ] &&
    LC_ALL=C tr -d '\000' <"$MERV_UPDATE_JOURNAL" | cmp -s - "$MERV_UPDATE_JOURNAL" &&
    LC_ALL=C awk 'NR == 1 && $0 != "format=1" {exit 1}
      !($0 ~ "^[a-z_]+=[A-Za-z0-9._:/-]+$") {exit 1}
      /^boot_enabled=/ && $0 !~ /^boot_enabled=[01]$/ {exit 1}
      /^updated_epoch=/ && $0 !~ /^updated_epoch=[0-9]+$/ {exit 1}
      END {if (NR != 19) exit 1}' "$MERV_UPDATE_JOURNAL" &&
    [ "$(merv_update_journal_get phase ''):$(merv_update_journal_get backup_ready ''):$(merv_update_journal_get quiesced ''):$(merv_update_journal_get activation_started ''):$(merv_update_journal_get nodes_touched '')" = backup:1:1:0:0 ] || return 1
    preparation="$MERV_STATE_ROOT/update.prepare.$journal_digest.$quiesce_digest"
    preparation_digest=$(recovery_update_digest "$preparation") &&
    recovery_combined_read_prepared "$preparation" || return 1
  else
    case "$MERV_UPDATE_COMBINED_STATE:$activation" in
      prepared:0|publication-possible:0|repair-verified:0|recovery-required:0|activation-started:1|recovery-required:1)
        [ "$quiesce_digest" != absent ] || return 1 ;;
      reconciled:0|reconciled:1)
        [ "$runtime" = finalize ] || return 1
        terminal=1 ;;
      *) return 1 ;;
    esac
  fi
  original_binding=$MERV_UPDATE_COMBINED_BINDING
  IFS='|' read -r run workspace archive_hash id backup_hash meta_hash original_pid original_start original_nonce <<MERV_ORIGINAL
$original_binding
MERV_ORIGINAL
  original_archive="$MERVLAN_RECOVERY_BACKUP_ROOT/$id"
  recovery_combined_quiesce_matches && recovery_combined_original_valid || return 1
  if [ -n "$preparation" ]; then
    [ "$(merv_update_journal_get run_id '')" = "$run" ] &&
    [ "$(merv_update_journal_get tmp_base '')" = "$workspace" ] &&
    [ "$(merv_update_journal_get archive_path '')" = "$workspace/mervlan.tar.gz" ] &&
    [ "$(merv_update_journal_get original_path '')" = "$workspace/original" ] &&
    [ "$(merv_update_journal_get stage_path '')" = "$workspace/stage" ] &&
    [ "$(merv_update_journal_get detail '')" = "$original_archive" ] || return 1
    case "$(merv_update_journal_get jffs_stage_path '')" in
      none|"$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$original_pid") ;;
      *) return 1 ;;
    esac
    case "$(merv_update_journal_get jffs_old_path '')" in
      none|"$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$original_pid") ;;
      *) return 1 ;;
    esac
    recovery_combined_preparation_matches || return 1
  fi
  recovery_combined_set_replacement_slots "$meta_hash" || return 1
  if [ "$activation" = 1 ]; then
    forward_stage="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.new.$original_pid"
    forward_old="$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.old.$original_pid"
    recovery_combined_forward_slots_valid || return 1
  fi
  if [ "$context" = independent ]; then
    IFS= read -r stat </proc/self/stat && [ "${stat%% *}" = "$$" ] &&
    recovery_combined_original_owner_gone && recovery_acquire_lock || return 1
  else
    [ "$original_pid:$original_start:$original_nonce" = "$$:$MERV_UPDATE_OWNER_START:$MERV_UPDATE_OWNER_NONCE" ] || return 1
    if [ -n "${_m3_live_rollback:-}" ]; then
      # Fence admission follows archive verification in restore_locked.
      update_m3_rollback_authority "$runtime" || return 1
    else
      recovery_combined_runtime_authority || return 1
    fi
  fi
  recovery_combined_restore_locked || rc=$?
  if [ "$RECOVERY_WORK_OWNED" = 1 ] && ! recovery_readonly_cleanup; then
    if [ "$runtime" = finalize ]; then recovery_error "Recovery workspace cleanup could not be confirmed."; fi
    rc=1
  fi
  if [ "$context" = independent ] && ! recovery_release_lock; then
    if [ "$runtime" = finalize ]; then recovery_error "Recovery maintenance lock release could not be confirmed."; fi
    rc=1
  fi
  return "$rc"
}
# END M3 ORIGINAL RESTORATION

recovery_extract_original_mac() {
  local id=$1 out=$2 binding journal role source
  recovery_archive_id_valid "$id" || return 1
  [ "${out%/*}" = "$MERVLAN_RECOVERY_TMP_ROOT" ] || return 1
  case "${out##*/}" in original-mac.?*) ;; *) return 1 ;; esac
  recovery_path_chain_safe "$out" &&
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  recovery_path_chain_safe "$MERVLAN_RECOVERY_STATE_ROOT" &&
  recovery_load_update_state && recovery_update_recovery_status &&
  [ "${MERV_UPDATE_JOURNAL_FORMAT:-}" = 2 ] &&
  [ "$id" = "$MERV_UPDATE_COMBINED_BACKUP_ID" ] || return 1
  binding=$MERV_UPDATE_COMBINED_BINDING
  journal=$(recovery_update_digest "$MERV_UPDATE_JOURNAL") &&
  recovery_workspace_prepare && recovery_path_absent_authoritative "$out" &&
  recovery_validate_archive "$MERVLAN_RECOVERY_BACKUP_ROOT/$id" mac &&
  recovery_update_recovery_status &&
  [ "$binding" = "$MERV_UPDATE_COMBINED_BINDING" ] &&
  [ "$(recovery_update_digest "$MERV_UPDATE_JOURNAL")" = "$journal" ] || return 1
  (umask 077
    mkdir "$out" &&
    cp "$RECOVERY_TREE/.backup_state/mac/format" "$out/format" || exit 1
    for role in active checkpoint; do
      case "$role" in
        active) source=$RECOVERY_TREE/.backup_state/mac/active.db ;;
        checkpoint) source=$RECOVERY_TREE/tmp/mac_shield.db ;;
      esac
      if [ -f "$source" ]; then
        cp "$source" "$out/$role.db" && cmp -s "$source" "$out/$role.db" || exit 1
      fi
    done
  )
}

recovery_show_update_state() {
  local rc=0
  recovery_path_chain_safe "$MERVLAN_RECOVERY_BACKUP_ROOT" &&
  recovery_path_chain_safe "$MERVLAN_RECOVERY_STATE_ROOT" || return 2
  recovery_load_update_state || return 2
  recovery_update_recovery_status || rc=$?
  [ "$rc" -ne 2 ] || return 2
  if [ "${MERV_UPDATE_JOURNAL_FORMAT:-}" = 2 ]; then
    printf 'combined_state=%s\nbackup_id=%s\n' "$MERV_UPDATE_COMBINED_STATE" "$MERV_UPDATE_COMBINED_BACKUP_ID"
  else
    printf 'ordinary_update_recovery=%s\n' "$([ "$rc" -eq 0 ] && printf required || printf clear)"
  fi
}

recovery_usage() {
  cat <<'EOF'
Usage:
  recover.sh list
  recover.sh update-status
  recover.sh retire-target
  recover.sh restore-combined yes
  recover.sh check <archive-id>
  recover.sh extract-original-mac <archive-id> <new-original-mac.directory-in-recovery-tmp>
  recover.sh restore <archive-id> [yes]

The restore command replaces the main-router MerVLAN installation. It does not
promise power-loss atomicity. Validate the backup first and restore nodes after
the main router is confirmed working.
EOF
}

if [ "${MERVLAN_RECOVERY_SOURCE_ONLY:-0}" = "1" ]; then
  # Isolated protocol tests source the standalone implementation without
  # installing or loading any settings library.
  return 0 2>/dev/null || exit 0
fi

case "$1" in
  --mervlan-update-contract)
    if [ "$#" = 2 ]; then
      RECOVERY_TREE=$2
      recovery_combined_profile >/dev/null &&
      [ "$(grep -Fc 'cat "$block_file" >> "$dest" || return 1' "$RECOVERY_TREE/functions/mervlan_boot.sh")" = 1 ] || exit 1
    fi
    printf '%s\n' mervlan-update-recovery-v2 ;;
  list) recovery_list ;;
  update-status) recovery_show_update_state ;;
  retire-target) [ "$#" -eq 1 ] && recovery_retire_target independent ;;
  restore-combined)
    if [ "$#" -ne 2 ] || [ "$2" != yes ]; then
      recovery_error "Usage: recover.sh restore-combined yes"
      exit 2
    fi
    if [ -n "${LIB_UPDATE_STATE_LOADED+x}${LIB_MAINTENANCE_RECOVERY_LOADED+x}" ]; then
      recovery_error "Start combined Recovery in a clean shell without preloaded readers."
      exit 1
    fi
    if recovery_combined_restore independent /tmp/mervlan_tmp/mac_shield.db finalize; then
      recovery_log "Original installation and runtime verified. Combined Recovery completed."
    else
      recovery_error "Combined Recovery refused or incomplete. Review the diagnostics and run recover.sh update-status before retrying."
      exit 1
    fi
    ;;
  check)
    [ -n "$2" ] || { recovery_usage >&2; exit 1; }
    trap recovery_readonly_cleanup EXIT
    if recovery_check "$2"; then
      :
    else
      if [ "${MERVLAN_RECOVERY_CHECK_DIAGNOSTICS:-0}" = 1 ]; then
        printf '%s\n' "$RECOVERY_CHECK_STAGE"
      fi
      exit 1
    fi
    ;;
  extract-original-mac)
    trap recovery_readonly_cleanup EXIT
    [ "$#" -eq 3 ] && recovery_extract_original_mac "$2" "$3" ;;
  restore) [ -n "$2" ] || { recovery_usage >&2; exit 1; }; trap recovery_cleanup EXIT; recovery_restore "$2" "$3" ;;
  ''|-h|--help|help) recovery_usage ;;
  *) recovery_usage >&2; exit 1 ;;
esac

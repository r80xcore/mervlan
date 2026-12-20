#!/bin/sh
# Retire one exact, caller-pinned abandoned boot-shield handoff.
#
# Production dependency pins are the installed MAIN identities reviewed for
# this operation. The libraries are source-only here: their top-level code
# sets defaults/guards and defines functions; this helper deliberately does
# not source var_settings.sh, log_settings.sh, mervlan_boot_wrap.sh, or any
# boot/GUI/Manager code. The installed full-fence library is loaded explicitly
# and its canonical classifier remains mandatory. lib_mervqt.sh's optional
# lib_radio source is disabled because this transaction uses only its
# read-only DHCP status API.

_RETIRE_PARENT='boot-1704067245-2011'
_RETIRE_RECORD='parent_run_id=boot-1704067245-2011
handoff_id=pending
watchdog_state=abandoned'
_RETIRE_RECORD_BYTES=79
_RETIRE_TEST_MODE=0
_RETIRE_TEST_ROOT=''
_RETIRE_TEST_FAULT=''
_RETIRE_PS=ps
_RETIRE_ACTION_LOCK=''
_RETIRE_TRANSIENT_LOCK=''
_RETIRE_ACTION_NONCE=''
_RETIRE_TRANSIENT_NONCE=''
_RETIRE_ACTION_OWNED=0
_RETIRE_TRANSIENT_OWNED=0
_RETIRE_RESULT_PATH=''
_RETIRE_RESULT_OK=0
_RETIRE_RELEASE_FAILED=0

_retire_stop() {
  printf 'STOP: %s\n' "$*" >&2
  return 1
}

_retire_expected_hash() {
  case "$1" in
    lib_identity.sh)
      printf '%s\n' '2d479150be7156e88e6d314fe3cd536c6181a46008a36ae1eee0427557baadc0'
      ;;
    lib_owner_lock.sh)
      printf '%s\n' 'ddc75181dd6ae79b27dd8c90c0d2d31de213c1a3c7ea2badf4fd6525c70ca2e8'
      ;;
    lib_update_state.sh)
      printf '%s\n' '9bf42ed5fdf13bf480a7ebd538a5f40c3fb348a01c449d619eff651cf892af9f'
      ;;
    lib_full_fence.sh)
      printf '%s\n' '6749a264f2f0dbd2974307a122fa82bdff839ab169889cbb080f2d92ab17d7e1'
      ;;
    lib_mervqt.sh)
      printf '%s\n' '228b50adbdd3984f034fa164d7a34077744446d3c8db919f00b90b76c1d06994'
      ;;
    *) return 1 ;;
  esac
}

_retire_is_regular_nonsymlink() {
  [ -f "$1" ] && [ ! -L "$1" ]
}

_retire_hash_matches() {
  _rhm_path=$1
  _rhm_name=${_rhm_path##*/}
  _rhm_expected=$(_retire_expected_hash "$_rhm_name") || return 1
  _retire_is_regular_nonsymlink "$_rhm_path" || return 1
  _rhm_output=$(openssl dgst -sha256 "$_rhm_path" 2>/dev/null) || return 1
  _rhm_actual=$(printf '%s\n' "$_rhm_output" | awk '{print $NF}')
  [ "$_rhm_actual" = "$_rhm_expected" ]
}

_retire_setup_paths() {
  case "${MERVLAN_RC3_RETIRE_TEST_MODE:-0}" in
    1)
      _RETIRE_TEST_MODE=1
      _RETIRE_TEST_ROOT=${MERVLAN_RC3_RETIRE_TEST_ROOT:-}
      case "$_RETIRE_TEST_ROOT" in
        /tmp/mervlan_tmp/selftest.*) ;;
        *) _retire_stop 'test mode requires a private /tmp/mervlan_tmp/selftest.* root' || return 1 ;;
      esac
      case "$_RETIRE_TEST_ROOT" in
        *..*|*[!A-Za-z0-9_./-]*) _retire_stop 'test root contains an unsafe path component' || return 1 ;;
      esac
      [ -d /tmp ] && [ ! -L /tmp ] &&
        [ -d /tmp/mervlan_tmp ] && [ ! -L /tmp/mervlan_tmp ] || {
        _retire_stop 'test fixture parent is absent or linked'
        return 1
      }
      [ -d "$_RETIRE_TEST_ROOT" ] && [ ! -L "$_RETIRE_TEST_ROOT" ] || {
        _retire_stop 'test root is absent or is not a real directory'
        return 1
      }
      [ "$(_retire_file_mode "$_RETIRE_TEST_ROOT")" = 'drwx------' ] || {
        _retire_stop 'test root must be private mode 700'
        return 1
      }
      MERV_BASE="$_RETIRE_TEST_ROOT/addon"
      LOCKDIR="$_RETIRE_TEST_ROOT/locks"
      MERV_STATE_ROOT="$_RETIRE_TEST_ROOT/state"
      MERV_FULL_FENCE_PATH="$_RETIRE_TEST_ROOT/full_uninstall.lock"
      MERV_DHCP_HOLD_STATE_ROOT="$LOCKDIR/dhcp_hold"
      MERV_DHCP_HOLD_TEST_MODE=1
      MERV_DHCP_HOLD_TEST_ROOT="$_RETIRE_TEST_ROOT"
      MERV_DHCP_HOLD_EBTABLES="$_RETIRE_TEST_ROOT/bin/ebtables"
      _RETIRE_PS="$_RETIRE_TEST_ROOT/bin/ps"
      _RETIRE_TEST_FAULT=${MERVLAN_RC3_RETIRE_TEST_FAULT:-}
      unset MERV_FULL_FENCE_FAULT
      case "$_RETIRE_TEST_FAULT" in
        ''|release-rmdir) ;;
        full-fence-unobservable) MERV_FULL_FENCE_FAULT=path-unobservable ;;
        *) _retire_stop 'unsupported test fault selector' || return 1 ;;
      esac
      unset MERV_OWNER_LOCK_FAULT MERV_OWNER_LOCK_STATE_HOOK
      if [ "$_RETIRE_TEST_FAULT" = release-rmdir ]; then
        MERV_OWNER_LOCK_FAULT=release-rmdir
      fi
      [ -f "$MERV_DHCP_HOLD_EBTABLES" ] && [ ! -L "$MERV_DHCP_HOLD_EBTABLES" ] &&
        [ -d "$_RETIRE_TEST_ROOT/bin" ] && [ ! -L "$_RETIRE_TEST_ROOT/bin" ] &&
        [ -x "$MERV_DHCP_HOLD_EBTABLES" ] &&
        [ -f "$_RETIRE_PS" ] && [ ! -L "$_RETIRE_PS" ] && [ -x "$_RETIRE_PS" ] || {
        _retire_stop 'test-only DHCP or process probe is missing'
        return 1
      }
      ;;
    0)
      [ -z "${MERVLAN_RC3_RETIRE_TEST_ROOT:-}" ] &&
        [ -z "${MERVLAN_RC3_RETIRE_TEST_FAULT:-}" ] || {
        _retire_stop 'test-only variables are set outside test mode'
        return 1
      }
      _RETIRE_TEST_MODE=0
      MERV_BASE=/jffs/addons/mervlan
      LOCKDIR=/tmp/mervlan_tmp/locks
      MERV_STATE_ROOT=/jffs/addons/mervlan_state
      unset MERV_FULL_FENCE_PATH MERV_FULL_FENCE_FAULT
      MERV_DHCP_HOLD_STATE_ROOT="$LOCKDIR/dhcp_hold"
      MERV_DHCP_HOLD_TEST_MODE=0
      MERV_DHCP_HOLD_TEST_ROOT=''
      MERV_DHCP_HOLD_EBTABLES=''
      MERV_DHCP_HOLD_LEGACY_MARKER="$LOCKDIR/merv_dhcp_hold.active"
      _RETIRE_PS=ps
      _RETIRE_TEST_FAULT=''
      unset MERV_OWNER_LOCK_FAULT MERV_OWNER_LOCK_STATE_HOOK
      unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
      unset MERV_UPDATE_RECOVERY MERV_UPDATE_RECOVERY_RUN_ID MERV_UPDATE_RECOVERY_PARENT_PID MERV_UPDATE_RECOVERY_PARENT_START
      unset MERV_MAINTENANCE_SYNC MERV_MAINTENANCE_DELEGATION_KIND MERV_MAINTENANCE_DELEGATED
      unset MERV_BACKUP_DELEGATION MERV_RECOVERY_DELEGATION MERV_INSTALL_DELEGATION MERV_UNINSTALL_DELEGATION
      unset MERV_MAINTENANCE_OWNER_PID MERV_MAINTENANCE_OWNER_START MERV_MAINTENANCE_OWNER_NONCE
      unset MERVLAN_RECOVERY_LOCK_OVERRIDE MERV_UPDATE_MAINTENANCE_LOCK
      ;;
    *) _retire_stop 'test mode selector must be 0 or 1'; return 1 ;;
  esac

  MERV_UPDATE_JOURNAL="$MERV_STATE_ROOT/update.journal"
  MERV_UPDATE_QUIESCE_FILE="$MERV_STATE_ROOT/update.quiesce"
  MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$LOCKDIR/mervlan_maintenance.lock"
  MERV_DHCP_HOLD_LEGACY_MARKER="$LOCKDIR/merv_dhcp_hold.active"
  MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
  MERV_DHCP_HOLD_STATE_ROOT="$LOCKDIR/dhcp_hold"
  MERV_OWNER_LOCK_PUBLICATION_GRACE_SEC=10
  unset MERV_OWNER_LOCK_PROC_ROOT
  export MERV_BASE LOCKDIR MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
  export MERVLAN_MAINTENANCE_LOCK_OVERRIDE MERV_DHCP_HOLD_CHAIN
  export MERV_DHCP_HOLD_STATE_ROOT MERV_DHCP_HOLD_LEGACY_MARKER
  export MERV_FULL_FENCE_PATH MERV_FULL_FENCE_FAULT
  export MERV_DHCP_HOLD_TEST_MODE MERV_DHCP_HOLD_TEST_ROOT MERV_DHCP_HOLD_EBTABLES
}

_retire_require_tools() {
  for _rrt_tool in awk cat chmod cmp cp date grep ls mkdir mv openssl ps rm rmdir sed sleep tr wc; do
    type "$_rrt_tool" >/dev/null 2>&1 || {
      _retire_stop "required utility is unavailable: $_rrt_tool"
      return 1
    }
  done
  if [ "$_RETIRE_TEST_MODE" = 0 ]; then
    type ebtables >/dev/null 2>&1 || {
      _retire_stop 'required read-only DHCP inspection utility is unavailable: ebtables'
      return 1
    }
  fi
  return 0
}

_retire_check_dependency_identities() {
  _rcdi_settings="$MERV_BASE/settings"
  [ -d "$MERV_BASE" ] && [ ! -L "$MERV_BASE" ] &&
    [ -d "$_rcdi_settings" ] && [ ! -L "$_rcdi_settings" ] || {
    _retire_stop 'trusted settings directory is absent or unsafe'
    return 1
  }
  for _rcdi_name in lib_identity.sh lib_owner_lock.sh lib_full_fence.sh lib_update_state.sh lib_mervqt.sh; do
    _rcdi_file="$_rcdi_settings/$_rcdi_name"
    _retire_hash_matches "$_rcdi_file" || {
      _retire_stop "dependency is missing, linked, or has an unreviewed identity: $_rcdi_name"
      return 1
    }
  done
  return 0
}

_retire_source_dependencies() {
  # Prevent libraries from implicitly pulling self-test context or radio code.
  # Full-fence enforcement is the pinned installed classifier in both modes.
  LIB_SELFTEST_CONTEXT_LOADED=1
  if [ "$_RETIRE_TEST_MODE" = 1 ]; then
    MERV_SELFTEST_CONTEXT_ROOT="$_RETIRE_TEST_ROOT"
    merv_selftest_context_valid() {
      [ "$MERV_SELFTEST_CONTEXT_ROOT" = "$_RETIRE_TEST_ROOT" ] &&
        [ -d "$MERV_SELFTEST_CONTEXT_ROOT" ] && [ ! -L "$MERV_SELFTEST_CONTEXT_ROOT" ]
    }
    merv_selftest_context_path_allowed() {
      case "$1" in
        /proc|"$_RETIRE_TEST_ROOT"/*) return 0 ;;
        *) return 1 ;;
      esac
    }
  fi
  unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED LIB_FULL_FENCE_LOADED LIB_UPDATE_STATE_LOADED
  unset LIB_MERVQT_LOADED LIB_RADIO_LOADED
  . "$MERV_BASE/settings/lib_identity.sh" || return 1
  . "$MERV_BASE/settings/lib_owner_lock.sh" || return 1
  . "$MERV_BASE/settings/lib_full_fence.sh" || return 1
  . "$MERV_BASE/settings/lib_update_state.sh" || return 1
  # lib_mervqt conditionally loads radio helpers. This operation never uses
  # radio functions, so suppress that optional source even when lib_radio.sh
  # is installed; no code from that library is executed or depended on.
  LIB_RADIO_LOADED=retirement-dhcp-only
  . "$MERV_BASE/settings/lib_mervqt.sh" || return 1
  type merv_owner_lock_state >/dev/null 2>&1 &&
    type merv_owner_lock_acquire >/dev/null 2>&1 &&
    type merv_owner_lock_release >/dev/null 2>&1 &&
    type merv_owner_lock_owner_matches >/dev/null 2>&1 &&
    type merv_update_quiesce_state >/dev/null 2>&1 &&
    type merv_update_journal_state >/dev/null 2>&1 &&
    type merv_update_journal_requires_safe_boot >/dev/null 2>&1 &&
    type merv_update_full_fence_clear >/dev/null 2>&1 &&
    type merv_update_maintenance_lock_state >/dev/null 2>&1 &&
    type merv_update_mutation_blocked >/dev/null 2>&1 &&
    type merv_dhcp_hold_status >/dev/null 2>&1
}

_retire_lockdir_valid() {
  [ -n "$LOCKDIR" ] && [ -d "$LOCKDIR" ] && [ ! -L "$LOCKDIR" ] &&
    [ -r "$LOCKDIR" ] && [ -w "$LOCKDIR" ] && [ -x "$LOCKDIR" ]
}

_retire_file_mode() {
  LC_ALL=C ls -ld "$1" 2>/dev/null | awk 'NR == 1 { print $1; exit }'
}

_retire_record_valid() {
  _rrv_path="$LOCKDIR/merv_boot_shield.handoff"
  _retire_is_regular_nonsymlink "$_rrv_path" || return 1
  [ "$(_retire_file_mode "$_rrv_path")" = '-rw-------' ] || return 1
  _rrv_size=$(wc -c < "$_rrv_path" 2>/dev/null) || return 1
  case "$_rrv_size" in *[!0-9]*|'') return 1 ;; esac
  [ "$_rrv_size" -eq "$_RETIRE_RECORD_BYTES" ] 2>/dev/null || return 1
  printf '%s\n' "$_RETIRE_RECORD" | cmp - "$_rrv_path" >/dev/null 2>&1
}

_retire_path_absent() {
  _rpa_path=$1
  if ls -ld "$_rpa_path" >/dev/null 2>&1 ||
     [ -e "$_rpa_path" ] || [ -L "$_rpa_path" ]; then
    return 1
  fi
  [ -d "${_rpa_path%/*}" ] && [ -r "${_rpa_path%/*}" ] &&
    [ -x "${_rpa_path%/*}" ]
}

_retire_companions_absent() {
  for _rca_path in \
    "$LOCKDIR/merv_boot_shield.active" \
    "$LOCKDIR/merv_boot_shield.pid" \
    "$LOCKDIR/merv_boot_shield.pid.start" \
    "$LOCKDIR/merv_boot_shield.ready" \
    "$LOCKDIR/merv_dhcp_hold.active"; do
    _retire_path_absent "$_rca_path" || return 1
  done
  for _rca_path in "$LOCKDIR/merv_boot_shield.handoff.retired."*; do
    [ -e "$_rca_path" ] || [ -L "$_rca_path" ] || continue
    return 1
  done
  return 0
}

_retire_lock_absent() {
  _rla_state=$(merv_owner_lock_state "$1" 2>/dev/null) || return 1
  [ "$_rla_state" = absent ]
}

_retire_update_idle() {
  merv_update_quiesce_state >/dev/null 2>&1
  [ "${MERV_UPDATE_QUIESCE_STATE:-unknown}" = absent ] || return 1
  merv_update_journal_state >/dev/null 2>&1
  case "${MERV_UPDATE_JOURNAL_STATE:-unknown}" in absent|completed) ;; *) return 1 ;; esac
  merv_update_journal_requires_safe_boot && return 1
  [ "$?" -eq 1 ] || return 1
  type merv_update_full_fence_clear >/dev/null 2>&1 || return 1
  merv_update_full_fence_clear || return 1
  merv_update_maintenance_lock_state 2>/dev/null | grep -x absent >/dev/null 2>&1 || return 1
  merv_update_mutation_blocked
  _rui_rc=$?
  [ "$_rui_rc" -eq 1 ]
}

_retire_dhcp_tree_empty() {
  _rdte_root="$MERV_DHCP_HOLD_STATE_ROOT"
  if [ -L "$_rdte_root" ] || { [ -e "$_rdte_root" ] && [ ! -d "$_rdte_root" ]; }; then
    return 1
  fi
  [ ! -e "$MERV_DHCP_HOLD_LEGACY_MARKER" ] &&
    [ ! -L "$MERV_DHCP_HOLD_LEGACY_MARKER" ] || return 1
  [ ! -e "$_rdte_root/recovery.pending" ] &&
    [ ! -L "$_rdte_root/recovery.pending" ] || return 1
  [ -d "$_rdte_root" ] || return 0
  for _rdte_entry in "$_rdte_root"/* "$_rdte_root"/.[!.]* "$_rdte_root"/..?*; do
    [ -e "$_rdte_entry" ] || [ -L "$_rdte_entry" ] || continue
    _rdte_name=${_rdte_entry##*/}
    case "$_rdte_name" in faults|intents|owners|failsafe|handoffs)
      [ -d "$_rdte_entry" ] && [ ! -L "$_rdte_entry" ] || return 1
      for _rdte_child in "$_rdte_entry"/* "$_rdte_entry"/.[!.]* "$_rdte_entry"/..?*; do
        [ -e "$_rdte_child" ] || [ -L "$_rdte_child" ] || continue
        return 1
      done
      ;;
      *) return 1 ;;
    esac
  done
  return 0
}

_retire_dhcp_clear() {
  _rdc_status=$(merv_dhcp_hold_status 2>/dev/null) || return 1
  printf '%s\n' "$_rdc_status" | awk '
    BEGIN { desired=0; observed=0; pending=0; bad=0 }
    /^desired=clear$/ { desired++; next }
    /^observed=.+$/ { observed++; next }
    /^pending_recovery=no$/ { pending++; next }
    { bad=1 }
    END { exit !(desired == 1 && observed == 1 && pending == 1 && bad == 0) }
  '
}

_retire_processes_clear() {
  _rpc_output=$("$_RETIRE_PS" w 2>/dev/null) || return 1
  [ -n "$_rpc_output" ] || return 1
  printf '%s\n' "$_rpc_output" | awk '
    NR == 1 { if (index($0, "PID") == 0) bad=1; next }
    /mervlan_manager([.]sh)?([[:space:]]|$)/ { bad=1 }
    /heal_event([.]sh)?([[:space:]]|$)/ { bad=1 }
    /mervlan_boot_wrap[.]sh/ { bad=1 }
    /merv_boot_shield/ { bad=1 }
    /update_mervlan([.]sh)?/ { bad=1 }
    /update_mervlan_repair/ { bad=1 }
    /mervlan_repair/ { bad=1 }
    /apply_mervlan/ { bad=1 }
    /recover[.]sh/ { bad=1 }
    /service-event-handler[.]sh/ { bad=1 }
    /mervlan_sync_nodes/ { bad=1 }
    /mervlan_uninstall/ { bad=1 }
    END { exit bad }
  '
}

_retire_check_all() {
  _rca_action_owner=${1:-}
  _rca_transient_owner=${2:-}
  _retire_lockdir_valid || return 1
  _retire_record_valid || return 1
  _retire_companions_absent || return 1
  if [ -n "$_rca_action_owner" ]; then
    merv_owner_lock_owner_matches "$_RETIRE_ACTION_LOCK" "$_rca_action_owner" || return 1
  else
    _retire_lock_absent "$_RETIRE_ACTION_LOCK" || return 1
  fi
  _retire_lock_absent "$LOCKDIR/mervlan_manager.lock" || return 1
  _retire_lock_absent "$LOCKDIR/vlan_event.lock" || return 1
  _retire_lock_absent "$LOCKDIR/mervlan_maintenance.lock" || return 1
  if [ -n "$_rca_transient_owner" ]; then
    merv_owner_lock_owner_matches "$_RETIRE_TRANSIENT_LOCK" "$_rca_transient_owner" || return 1
  else
    _retire_lock_absent "$_RETIRE_TRANSIENT_LOCK" || return 1
  fi
  _retire_update_idle || return 1
  _retire_dhcp_tree_empty || return 1
  _retire_dhcp_clear || return 1
  _retire_processes_clear || return 1
  # Close changes made while DHCP/process state was being inspected.
  _retire_record_valid && _retire_companions_absent
}

_retire_cleanup() {
  _rc_cleanup_in=$?
  trap - 0 HUP INT TERM
  if [ "$_RETIRE_TRANSIENT_OWNED" = 1 ]; then
    if merv_owner_lock_owner_matches "$_RETIRE_TRANSIENT_LOCK" "$_RETIRE_TRANSIENT_NONCE"; then
      MERV_LOCK_NONCE=$_RETIRE_TRANSIENT_NONCE
      merv_owner_lock_release "$_RETIRE_TRANSIENT_LOCK" "$_RETIRE_TRANSIENT_NONCE" || {
        printf 'STOP: transient publication lock release failed; lock evidence retained\n' >&2
        _RETIRE_RELEASE_FAILED=1
      }
    else
      printf 'STOP: transient publication lock ownership changed; lock retained\n' >&2
      _RETIRE_RELEASE_FAILED=1
    fi
    _RETIRE_TRANSIENT_OWNED=0
  fi
  if [ "$_RETIRE_ACTION_OWNED" = 1 ]; then
    if merv_owner_lock_owner_matches "$_RETIRE_ACTION_LOCK" "$_RETIRE_ACTION_NONCE"; then
      MERV_LOCK_NONCE=$_RETIRE_ACTION_NONCE
      merv_owner_lock_release "$_RETIRE_ACTION_LOCK" "$_RETIRE_ACTION_NONCE" || {
        printf 'STOP: action lock release failed; lock evidence retained\n' >&2
        _RETIRE_RELEASE_FAILED=1
      }
    else
      printf 'STOP: action lock ownership changed; lock retained\n' >&2
      _RETIRE_RELEASE_FAILED=1
    fi
    _RETIRE_ACTION_OWNED=0
  fi
  if [ "$_RETIRE_RELEASE_FAILED" = 1 ]; then
    _rc_cleanup_in=1
  fi
  if [ "$_rc_cleanup_in" -eq 0 ] && [ "$_RETIRE_RESULT_OK" = 1 ]; then
    printf 'PASS: exact abandoned handoff retired; evidence preserved at %s\n' "$_RETIRE_RESULT_PATH"
  elif [ "$_rc_cleanup_in" -eq 0 ]; then
    _rc_cleanup_in=1
  fi
  exit "$_rc_cleanup_in"
}

_retire_run() {
  umask 077
  [ "$#" -eq 2 ] && [ "$1" = retire-abandoned-handoff ] &&
    [ "$2" = "$_RETIRE_PARENT" ] || {
    _retire_stop 'expected exactly: retire-abandoned-handoff boot-1704067245-2011'
    return 2
  }
  _retire_setup_paths || return 1
  _retire_require_tools || return 1
  _retire_check_dependency_identities || return 1
  _retire_source_dependencies || {
    _retire_stop 'pinned dependency initialization failed'
    return 1
  }
  _RETIRE_ACTION_LOCK="$LOCKDIR/mervlan_action.lock"
  _RETIRE_TRANSIENT_LOCK="$LOCKDIR/merv_boot_shield.transient.lock"
  _retire_lockdir_valid || {
    _retire_stop 'private lock directory is absent, unreadable, or not writable'
    return 1
  }
  _retire_check_all '' '' || {
    _retire_stop 'preflight found a changed, active, unknown, or unsafe state'
    return 1
  }

  merv_owner_lock_acquire "$_RETIRE_ACTION_LOCK" 0 0 boot-handoff-retire || {
    _retire_stop 'could not acquire the existing action lock'
    return 1
  }
  _RETIRE_ACTION_NONCE=${MERV_LOCK_NONCE:-}
  if [ -n "$_RETIRE_ACTION_NONCE" ] &&
     merv_owner_lock_owner_matches "$_RETIRE_ACTION_LOCK" "$_RETIRE_ACTION_NONCE"; then
    _RETIRE_ACTION_OWNED=1
  else
    _retire_stop 'action lock acquisition could not be authenticated'
    return 1
  fi

  merv_owner_lock_acquire "$_RETIRE_TRANSIENT_LOCK" 30 30 boot-shield-transient || {
    _retire_stop 'could not acquire the existing boot-shield transient lock'
    return 1
  }
  _RETIRE_TRANSIENT_NONCE=${MERV_LOCK_NONCE:-}
  if [ -n "$_RETIRE_TRANSIENT_NONCE" ] &&
     merv_owner_lock_owner_matches "$_RETIRE_TRANSIENT_LOCK" "$_RETIRE_TRANSIENT_NONCE"; then
    _RETIRE_TRANSIENT_OWNED=1
  else
    _retire_stop 'transient lock acquisition could not be authenticated'
    return 1
  fi

  _retire_check_all "$_RETIRE_ACTION_NONCE" "$_RETIRE_TRANSIENT_NONCE" || {
    _retire_stop 'under-lock recheck found changed, active, unknown, or unsafe state'
    return 1
  }
  _rr_epoch=$(date +%s 2>/dev/null) || {
    _retire_stop 'could not obtain a numeric retirement timestamp'
    return 1
  }
  case "$_rr_epoch" in ''|*[!0-9]*) _retire_stop 'retirement timestamp is not numeric'; return 1 ;; esac
  case "$$" in ''|*[!0-9]*) _retire_stop 'shell PID is not numeric'; return 1 ;; esac
  _RETIRE_RESULT_PATH="$LOCKDIR/merv_boot_shield.handoff.retired.$_rr_epoch.$$"
  _retire_path_absent "$_RETIRE_RESULT_PATH" || {
    _retire_stop 'unique retired-record destination is obstructed'
    return 1
  }
  _retire_record_valid && _retire_companions_absent || {
    _retire_stop 'handoff changed immediately before rename'
    return 1
  }
  mv "$LOCKDIR/merv_boot_shield.handoff" "$_RETIRE_RESULT_PATH" 2>/dev/null || {
    _retire_stop 'same-directory retirement rename failed; inspect both paths before retrying'
    return 1
  }
  if _retire_is_regular_nonsymlink "$_RETIRE_RESULT_PATH" &&
     [ "$(_retire_file_mode "$_RETIRE_RESULT_PATH")" = '-rw-------' ] &&
     [ "$(wc -c < "$_RETIRE_RESULT_PATH" 2>/dev/null)" = "$_RETIRE_RECORD_BYTES" ] &&
     printf '%s\n' "$_RETIRE_RECORD" | cmp - "$_RETIRE_RESULT_PATH" >/dev/null 2>&1 &&
     _retire_path_absent "$LOCKDIR/merv_boot_shield.handoff"; then
    _RETIRE_RESULT_OK=1
    return 0
  fi
  _retire_stop 'retired evidence did not verify; preserve it and inspect state'
  return 1
}

trap '_retire_cleanup' 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

_retire_run "$@"
_RETIRE_RUN_RC=$?
exit "$_RETIRE_RUN_RC"

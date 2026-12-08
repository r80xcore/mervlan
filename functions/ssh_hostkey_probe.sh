#!/bin/sh
# Bounded, non-mutating Dropbear first-contact probe.
#
# This is the only production path allowed to use one -y.  It runs in a fresh
# private HOME, requests -N (no remote command), waits only for Dropbear to
# publish the host key, then terminates the client before authentication can
# start a remote action.  The displayed fingerprint and the exact captured
# known-host key must match before the canonical tuple is returned.

: "${MERV_BASE:=/jffs/addons/mervlan}"
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh" || exit 2
[ -n "${LIB_JSON_LOADED:-}" ] || . "$MERV_BASE/settings/lib_json.sh" || exit 2
[ -n "${LIB_IDENTITY_LOADED:-}" ] || . "$MERV_BASE/settings/lib_identity.sh" || exit 2
[ -n "${LIB_SSH_TRUST_LOADED:-}" ] || . "$MERV_BASE/settings/lib_ssh_trust.sh" || exit 2

_shkp_node="${1:-}"
_shkp_host=$(merv_ssh_trust_normalize_host "${2:-}") || exit 2
_shkp_port=$(merv_ssh_trust_normalize_port "${3:-}") || exit 2
printf '%s\n' "$_shkp_node" | grep -Eq '^NODE[1-9][0-9]*@[A-Za-z0-9.:-]+$' || exit 2
# The node ID may be MAC-based or endpoint-based.  The parent worker already
# derived and validated it; this adapter only preserves that identity and never
# substitutes a browser- or probe-supplied node key.

_shkp_user=$(json_get_flag NODE_SSH_USER "__MISSING__" "$SETTINGS_FILE" 2>/dev/null)
[ "$_shkp_user" = "__MISSING__" ] || [ -n "$_shkp_user" ] || _shkp_user=""
[ -n "$_shkp_user" ] || _shkp_user=$(json_get_flag SSH_USER admin "$SETTINGS_FILE" 2>/dev/null)
[ -n "$_shkp_user" ] || _shkp_user=admin
case "$_shkp_user" in *[!A-Za-z0-9._-]*) exit 2 ;; esac

# The first-contact probe only needs an SSH identity to complete the client
# negotiation far enough for Dropbear to publish the server host key.  A
# permanent MerVLAN client key is intentionally not required for that bounded,
# non-mutating operation.  Preserve the old fail-closed behavior for any
# existing unsafe object: the ephemeral fallback is only for a genuinely
# absent permanent key.
_shkp_identity=""
_shkp_identity_temporary=0
case "${SSH_KEY:-}" in
  '') exit 3 ;;
  *)
    if [ -L "$SSH_KEY" ] || [ -e "$SSH_KEY" ]; then
      [ -f "$SSH_KEY" ] && [ ! -L "$SSH_KEY" ] || exit 3
      _shkp_identity="$SSH_KEY"
    else
      _shkp_identity_temporary=1
    fi
    ;;
esac

_shkp_client="${MERV_SSH_CLIENT:-dbclient}"
case "$_shkp_client" in *[!A-Za-z0-9_./-]*) exit 2 ;; esac
if merv_has merv_cmd; then
  _shkp_client_path=$(merv_cmd "$_shkp_client" 2>/dev/null) || exit 3
else
  _shkp_client_path="$_shkp_client"
  [ -x "$_shkp_client_path" ] || exit 3
fi

_shkp_keygen_path=""
if [ "$_shkp_identity_temporary" -eq 1 ]; then
  _shkp_keygen="${DROPBEARKEY:-}"
  case "$_shkp_keygen" in ''|*[!A-Za-z0-9_./-]*) exit 3 ;; esac
  if merv_has merv_cmd; then
    _shkp_keygen_path=$(merv_cmd "$_shkp_keygen" 2>/dev/null) || exit 3
  else
    _shkp_keygen_path="$_shkp_keygen"
    [ -x "$_shkp_keygen_path" ] || exit 3
  fi
fi

_shkp_root="${TMPDIR:-/tmp/mervlan_tmp}/ssh_hostkey_probe.$$"
case "$_shkp_root" in /tmp/mervlan_tmp/ssh_hostkey_probe.[0-9]*) ;; *) exit 2 ;; esac
mkdir -p "$_shkp_root/.ssh" 2>/dev/null || exit 4
chmod 700 "$_shkp_root" "$_shkp_root/.ssh" 2>/dev/null || exit 4
_shkp_pid=""
_shkp_start=""
_shkp_identity_failure=0
_shkp_usleep=""
merv_has merv_cmd && _shkp_usleep=$(merv_cmd usleep 2>/dev/null || printf '')
[ -n "$_shkp_usleep" ] || ! type usleep >/dev/null 2>&1 || _shkp_usleep="usleep"
_shkp_uptime_now() {
  IFS=' ' read -r _shkp_up _shkp_rest < /proc/uptime 2>/dev/null || return 1
  _shkp_now_sec="${_shkp_up%%.*}"
  _shkp_now_cs="${_shkp_up#*.}"
  [ "$_shkp_now_cs" != "$_shkp_up" ] || _shkp_now_cs="00"
  case "$_shkp_now_sec" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
  [ "${#_shkp_now_sec}" -le 9 ] || return 1
  case "$_shkp_now_cs" in [0-9][0-9]) ;; [0-9]) _shkp_now_cs="${_shkp_now_cs}0" ;; *) return 1 ;; esac
  _shkp_now_cs="${_shkp_now_cs#0}"
  [ -n "$_shkp_now_cs" ] || _shkp_now_cs=0
}
_shkp_wait_init() {
  _shkp_w_lim="$1"; _shkp_w_up=0; _shkp_w_sec=0; _shkp_w_ms=0; _shkp_w_id=0
  if _shkp_uptime_now; then
    _shkp_w_up=1; _shkp_w_t0_sec=$_shkp_now_sec; _shkp_w_t0_cs=$_shkp_now_cs
  fi
}
_shkp_wait_expired() {
  [ "$_shkp_w_sec" -ge "$_shkp_w_lim" ] && return 0
  [ "$_shkp_w_up" -eq 1 ] || return 1
  if ! _shkp_uptime_now; then _shkp_w_up=0; return 1; fi
  _shkp_dsec=$((_shkp_now_sec - _shkp_w_t0_sec))
  if [ "$_shkp_dsec" -lt 0 ]; then _shkp_w_up=0; return 1; fi
  [ "$_shkp_dsec" -gt "$_shkp_w_lim" ] && return 0
  [ "$_shkp_dsec" -eq "$_shkp_w_lim" ] && [ "$_shkp_now_cs" -ge "$_shkp_w_t0_cs" ]
}
_shkp_wait_step() {
  _shkp_step_ms=1000
  if [ -n "${_shkp_usleep:-}" ] && "$_shkp_usleep" "$1" 2>/dev/null; then
    _shkp_step_ms="$2"
  else
    _shkp_usleep=""
    sleep 1
  fi
  _shkp_w_ms=$((_shkp_w_ms + _shkp_step_ms))
  if [ "$_shkp_w_ms" -ge 1000 ]; then
    _shkp_w_sec=$((_shkp_w_sec + 1)); _shkp_w_ms=$((_shkp_w_ms - 1000))
  fi
  _shkp_w_id=$((_shkp_w_id + _shkp_step_ms))
}
_shkp_extract_display_fp() {
  _shkp_display=$(awk '{for (i=1; i<=NF; i++) if (substr($i,1,7)=="SHA256:") {print $i; exit}}' "$_shkp_root/client.stderr" 2>/dev/null)
  case "$_shkp_display" in *')') _shkp_display="${_shkp_display%)}" ;; esac
  [ -n "$_shkp_display" ] && merv_ssh_trust_fingerprint_valid "$_shkp_display"
}
_shkp_cleanup() {
  if [ -n "${_shkp_pid:-}" ] && [ -n "${_shkp_start:-}" ] &&
     kill -0 "$_shkp_pid" 2>/dev/null &&
     merv_identity_matches "$_shkp_pid" "$_shkp_start" 2>/dev/null; then
    kill "$_shkp_pid" 2>/dev/null || :
    _shkp_wait_init 1
    while kill -0 "$_shkp_pid" 2>/dev/null && ! _shkp_wait_expired; do
      _shkp_wait_step 50000 50
    done
    if kill -0 "$_shkp_pid" 2>/dev/null; then
      if merv_identity_matches "$_shkp_pid" "$_shkp_start" 2>/dev/null; then
        kill -9 "$_shkp_pid" 2>/dev/null || :
      else
        _shkp_identity_failure=1
      fi
    fi
  elif [ -n "${_shkp_pid:-}" ] && kill -0 "$_shkp_pid" 2>/dev/null; then
    # A live child whose start identity no longer matches might be a reused
    # PID.  Never signal or wait on it: preserve the workspace for recovery
    # instead of turning this bounded probe into an unbounded wait.
    _shkp_identity_failure=1
  fi
  [ "${_shkp_identity_failure:-0}" -eq 0 ] && [ -n "${_shkp_pid:-}" ] &&
    wait "$_shkp_pid" 2>/dev/null || :
  if [ "${_shkp_identity_failure:-0}" -eq 1 ]; then
    # The child could not be authenticated by PID/start identity. Preserve
    # its exact probe workspace and an explicit recovery marker instead of
    # silently removing state while an unknown child may still be running.
    printf '%s\n' "child-identity-unverifiable" > "$_shkp_root/recovery.pending" 2>/dev/null || :
    printf '%s\n' "[ERROR] SSH host-key probe retained recovery workspace $_shkp_root" >&2
  else
    rm -f "$_shkp_root/.ssh/known_hosts" "$_shkp_root/probe_identity" \
      "$_shkp_root/probe_identity.pub" \
      "$_shkp_root/client.stdout" "$_shkp_root/client.stderr" 2>/dev/null || :
    rmdir "$_shkp_root/.ssh" "$_shkp_root" 2>/dev/null || :
  fi
}
_shkp_signal_handling=0
_shkp_handle_signal() {
  _shkp_signal_status="$1"
  [ "${_shkp_signal_handling:-0}" -eq 0 ] || exit "$_shkp_signal_status"
  _shkp_signal_handling=1
  trap - INT TERM
  printf '%s\n' "[WARN] SSH host-key probe interrupted (rc=$_shkp_signal_status)" >&2
  exit "$_shkp_signal_status"
}
trap '_shkp_cleanup' EXIT
trap '_shkp_handle_signal 130' INT
trap '_shkp_handle_signal 143' TERM

if [ "$_shkp_identity_temporary" -eq 1 ]; then
  _shkp_identity="$_shkp_root/probe_identity"
  umask 077
  "$_shkp_keygen_path" -t ed25519 -f "$_shkp_identity" >/dev/null 2>&1 || exit 3
  [ -f "$_shkp_identity" ] && [ ! -L "$_shkp_identity" ] || exit 3
  chmod 600 "$_shkp_identity" 2>/dev/null || exit 3
  _shkp_mode=$(ls -ld "$_shkp_identity" 2>/dev/null | awk 'NR == 1 {print $1}')
  [ "$_shkp_mode" = "-rw-------" ] || exit 3
fi

_shkp_home="$_shkp_root"
export HOME="$_shkp_home"
# First-contact discovery is not an authenticated MerVLAN action, but it must
# still be noninteractive: do not allow a password/agent environment to turn
# a bounded host-key probe into an authentication prompt.
unset DROPBEAR_PASSWORD SSH_ASKPASS SSH_ASKPASS_ALWAYS DISPLAY SSH_AUTH_SOCK SSH_AGENT_PID
"$_shkp_client_path" -y -N -p "$_shkp_port" \
  -o BatchMode=yes -o PasswordAuthentication=no -i "$_shkp_identity" \
  "$_shkp_user@$_shkp_host" >"$_shkp_root/client.stdout" 2>"$_shkp_root/client.stderr" &
_shkp_pid=$!
_shkp_start=$(merv_identity_proc_start "$_shkp_pid" 2>/dev/null || printf '')
case "$_shkp_start" in
  ''|*[!0-9]*)
    _shkp_start=""
    _shkp_identity_failure=1
    printf '%s\n' "[ERROR] SSH host-key probe could not verify child process identity" >&2
    exit 4
    ;;
esac
_shkp_wait="${MERV_SSH_CONNECT_TIMEOUT:-10}"
case "$_shkp_wait" in ''|*[!0-9]*) _shkp_wait=10 ;; esac
[ "$_shkp_wait" -ge 1 ] 2>/dev/null || _shkp_wait=10
_shkp_wait_init "$_shkp_wait"
while :; do
  if [ -s "$_shkp_root/.ssh/known_hosts" ] && [ -s "$_shkp_root/client.stderr" ] && _shkp_extract_display_fp; then
    break
  fi
  kill -0 "$_shkp_pid" 2>/dev/null || break
  _shkp_wait_expired && break
  [ "$_shkp_w_id" -lt 1000 ] || { _shkp_w_id=0; merv_identity_matches "$_shkp_pid" "$_shkp_start" 2>/dev/null || break; }
  if [ "$_shkp_w_sec" -lt 1 ]; then _shkp_wait_step 50000 50; else _shkp_wait_step 100000 100; fi
done
if [ ! -s "$_shkp_root/.ssh/known_hosts" ]; then
  if grep -qi "Connection refused" "$_shkp_root/client.stderr" 2>/dev/null; then
    exit 11
  fi
  # ASUS Dropbear commonly reports an unreachable route as "Connect failed"
  # instead of the OpenSSH-style timeout text.  No known_hosts record exists
  # at this point, so this is a pre-session transport failure, not a
  # host-key/identity result.  Callers may therefore try their already-pinned
  # recovery endpoint; any key observed by the probe remains terminal below.
  if grep -qi "No route to host\|Network is unreachable\|timed out\|Connection timed out\|Connect failed\|Connection closed\|Connection reset\|Connection aborted" "$_shkp_root/client.stderr" 2>/dev/null; then
    exit 10
  fi
  exit 5
fi

_shkp_host_token="$_shkp_host"
[ "$_shkp_port" = 22 ] || _shkp_host_token="[$_shkp_host]:$_shkp_port"
_shkp_count=$(awk -v h="$_shkp_host_token" '$1==h {n++} END {print n+0}' "$_shkp_root/.ssh/known_hosts" 2>/dev/null)
[ "$_shkp_count" = 1 ] || exit 12
_shkp_record=$(awk -v h="$_shkp_host_token" '$1==h {print $2 "\t" $3; exit}' "$_shkp_root/.ssh/known_hosts" 2>/dev/null) || exit 12
_shkp_algorithm=$(printf '%s\n' "$_shkp_record" | awk -F '\t' '{print $1}')
_shkp_key=$(printf '%s\n' "$_shkp_record" | awk -F '\t' '{print $2}')
merv_ssh_trust_algorithm_valid "$_shkp_algorithm" || exit 12
merv_ssh_trust_key_valid "$_shkp_key" || exit 12
_shkp_extract_display_fp || exit 12
_shkp_derived=$(merv_ssh_trust_derive_fingerprint "$_shkp_algorithm" "$_shkp_key" 2>/dev/null) || exit 12
[ "$_shkp_display" = "$_shkp_derived" ] || exit 12

printf '%s\t%s\t%s\n' "$_shkp_algorithm" "$_shkp_key" "$_shkp_display"
exit 0

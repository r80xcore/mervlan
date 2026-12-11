#!/bin/sh
#              - File: lib_action_ack.sh || version="0.05"                    #
# Generic correlated action acknowledgements for MerVLAN UI operations.

[ -n "${LIB_ACTION_ACK_LOADED:-}" ] && return 0 2>/dev/null

: "${MERV_BASE:=/jffs/addons/mervlan}"
: "${PUBLIC_MERV_BASE:=/www/user/mervlan}"
: "${ACTION_ACK_FILE:=${PUBLIC_MERV_BASE}/tmp/results/action_result.json}"
: "${MERV_STATE_ROOT:=/jffs/addons/mervlan_state}"
: "${ACTION_ACK_INTERNAL_FILE:=$MERV_STATE_ROOT/action_ack.latest.json}"
: "${ACTION_ACK_DIR:=${PUBLIC_MERV_BASE}/tmp/results/actions}"
: "${ACTION_ACK_PENDING_DIR:=$MERV_STATE_ROOT/action_ack_pending}"

action_ack_sanitize_token() {
  printf '%s' "$1" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'
}

action_ack_token_valid() {
  case "${1:-}" in
    ''|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) return 1 ;;
  esac
  [ "${#1}" -le 96 ] 2>/dev/null
}

action_ack_sanitize_action() {
  printf '%s' "$1" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'
}

action_ack_json_escape() {
  # Add one transport newline for awk to consume.  Any newline already in the
  # value becomes a separate record and is emitted as the JSON escape "\\n";
  # this also preserves a trailing newline in the original shell value.
  printf '%s\n' "$1" | awk '
    BEGIN { ORS="" }
    {
      if (NR > 1) printf "\\n"
      gsub(/\\/, "\\\\")
      gsub(/"/, "\\\"")
      gsub(/\r/, "\\r")
      gsub(/\t/, "\\t")
      printf "%s", $0
    }
  '
}

# _action_ack_render <token> <action> <status> <result-json> <message> <warnings-json> [error-code]
_action_ack_render() {
  _aa_render_token="$1"
  _aa_render_action="$2"
  _aa_render_status="$3"
  _aa_render_result="$4"
  _aa_render_message="$5"
  _aa_render_warnings="$6"
  _aa_render_error_code="${7:-}"
  _aa_render_completed=$(date +%s 2>/dev/null || printf '0')
  case "$_aa_render_completed" in ''|*[!0-9]*) _aa_render_completed=0 ;; esac
  {
    printf '{"request_token":"%s","action":"%s","status":"%s","result":%s,"warnings":%s,"message":"%s","completed_at":%s' \
      "$(action_ack_json_escape "$_aa_render_token")" \
      "$(action_ack_json_escape "$_aa_render_action")" \
      "$_aa_render_status" "$_aa_render_result" "$_aa_render_warnings" \
      "$(action_ack_json_escape "$_aa_render_message")" "$_aa_render_completed"
    if [ -n "$_aa_render_error_code" ]; then
      printf ',"error_code":"%s"' "$(action_ack_json_escape "$_aa_render_error_code")"
    fi
    printf '}\n'
  }
}

_action_ack_atomic_copy() {
  _aa_source="$1"
  _aa_target="$2"
  _aa_mode="${3:-644}"
  _aa_parent="${_aa_target%/*}"
  _aa_seq="${ACTION_ACK_WRITE_SEQ:-0}"
  ACTION_ACK_WRITE_SEQ=$(( _aa_seq + 1 ))
  export ACTION_ACK_WRITE_SEQ
  _aa_tmp="${_aa_target}.tmp.$$.$ACTION_ACK_WRITE_SEQ"
  mkdir -p "$_aa_parent" 2>/dev/null || return 1
  ( umask 077; cp "$_aa_source" "$_aa_tmp" ) 2>/dev/null || {
    rm -f "$_aa_tmp" 2>/dev/null
    return 1
  }
  chmod "$_aa_mode" "$_aa_tmp" 2>/dev/null || {
    rm -f "$_aa_tmp" 2>/dev/null
    return 1
  }
  mv -f "$_aa_tmp" "$_aa_target" 2>/dev/null || {
    rm -f "$_aa_tmp" 2>/dev/null
    return 1
  }
  return 0
}

_action_ack_prune() {
  [ -d "$ACTION_ACK_DIR" ] || return 0
  _aa_keep=64
  _aa_count=0
  # Token names are restricted to shell-safe characters, so word splitting of
  # this controlled glob is safe on BusyBox ash. Keep this deliberately
  # conservative: failure to list or remove a result never blocks publication.
  for _aa_file in $(ls -1t "$ACTION_ACK_DIR"/*.json 2>/dev/null); do
    [ -f "$_aa_file" ] || continue
    _aa_count=$((_aa_count + 1))
    [ "$_aa_count" -le "$_aa_keep" ] && continue
    _aa_base=${_aa_file##*/}
    case "$_aa_base" in
      ''|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*|*.json.json) continue ;;
    esac
    rm -f "$_aa_file" 2>/dev/null || :
  done
  return 0
}

_action_ack_publish_json() {
  _aa_source="$1"
  _aa_token="$2"
  [ -f "$_aa_source" ] || return 1
  action_ack_token_valid "$_aa_token" || return 2
  mkdir -p "$ACTION_ACK_DIR" "${ACTION_ACK_FILE%/*}" "${ACTION_ACK_INTERNAL_FILE%/*}" 2>/dev/null || return 1
  _action_ack_atomic_copy "$_aa_source" "$ACTION_ACK_DIR/${_aa_token}.json" 644 || return 1
  _action_ack_atomic_copy "$_aa_source" "$ACTION_ACK_FILE" 644 || return 1
  _action_ack_atomic_copy "$_aa_source" "$ACTION_ACK_INTERNAL_FILE" 600 || return 1
  _action_ack_prune
  MERV_ACTION_ACK_PUBLISHED=1
  return 0
}

# The per-token copy is authoritative even if a later side copy failed.
action_ack_settings_sync_has_trust() {
  action_ack_token_valid "$1" || return 1
  IFS= read -r _aa_sst_record < "$ACTION_ACK_DIR/$1.json" || return 1
  case "${2:-syncsettings_vlanmgr}" in syncsettings_vlanmgr|sshtrustresume_vlanmgr) ;; *) return 1 ;; esac
  _aa_sst_prefix='{"request_token":"'"$1"'","action":"'"${2:-syncsettings_vlanmgr}"'","status":'
  case "$_aa_sst_record" in
    "$_aa_sst_prefix"'"ssh_trust_required","result":'*|"$_aa_sst_prefix"'"ssh_trust_pending","result":'*) return 0 ;;
  esac
  return 1
}

# Read a private settings-only result only after the worker has been reaped.
# Exit zero is compatible with either a verified transfer or a clean deferral.
action_ack_settings_sync_outcome() {
  [ -f "$1" ] && [ ! -L "$1" ] && action_ack_token_valid "$2" || return 1
  awk -v prefix='{"request_token":"'"$2"'","action":"syncsettings_vlanmgr","status":' -v rc="$3" '
    NR == 1 && index($0, prefix) == 1 {
      body = substr($0, length(prefix) + 1)
      if (body !~ /,"warnings":\[\],"message":"[A-Za-z0-9 .-]+","completed_at":[0-9]+}$/) next
      sub(/,"warnings":.*/, "", body)
      if (rc == 0 && body ~ /^"ok","result":\{"sync_outcome":"verified","verified_generation":(0|[1-9][0-9]*)(,"obligation_id":"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+")?\}$/) {
        sub(/^.*"verified_generation":/, "", body)
        if (body + 0 <= 2147483647) outcome = "verified"
      } else if ((rc == 0 || rc == 78) && body == "\"partial\",\"result\":{\"sync_outcome\":\"deferred\",\"verified_generation\":0}") {
        outcome = "deferred"
      } else if (rc != 0 && body == "\"error\",\"result\":{\"sync_outcome\":\"failed\",\"verified_generation\":0}") {
        outcome = "failed"
      } else if (body == "\"error\",\"result\":{\"sync_outcome\":\"unconfirmed\",\"verified_generation\":0}") {
        outcome = "unconfirmed"
      }
    }
    END { if (NR != 1 || outcome == "") exit 1; print outcome }
  ' "$1"
}

# action_ack_write <token> <action> <status> <result-json> <message> <warnings-json> [error-code]
action_ack_write() {
  _aa_token="$1"
  _aa_action=$(action_ack_sanitize_action "$2")
  _aa_status="$3"
  _aa_result="$4"
  [ -n "$_aa_result" ] || _aa_result='{}'
  _aa_message="$5"
  _aa_warnings="$6"
  [ -n "$_aa_warnings" ] || _aa_warnings='[]'
  _aa_error_code="${7:-}"

  # Tokenless CLI and legacy calls remain compatible, but do not publish a
  # result that could be mistaken for a correlated browser request.
  [ -n "$_aa_token" ] || return 0
  action_ack_token_valid "$_aa_token" || return 2
  if [ "${MERV_ACTION_ACK_STAGE:-0}" = 2 ] && [ "${MERV_SYNC_ACK_PRESERVE_TRUST:-0}" = 1 ] &&
     { action_ack_settings_sync_has_trust "$_aa_token" 2>/dev/null ||
       action_ack_settings_sync_has_trust "$_aa_token" sshtrustresume_vlanmgr 2>/dev/null; }; then
    MERV_ACTION_ACK_PUBLISHED=1
    return 0
  fi
  [ -n "$_aa_action" ] || _aa_action="unknown"
  case "$_aa_status" in ok|partial|busy|ssh_trust_required|ssh_trust_pending|expired|error) ;; *) return 2 ;; esac
  case "$_aa_result" in \{*\}|\[*\]) ;; *) return 2 ;; esac
  case "$_aa_warnings" in \[*\]) ;; *) return 2 ;; esac

  mkdir -p "$MERV_STATE_ROOT/action_ack_tmp" 2>/dev/null || return 1
  _aa_tmp="$MERV_STATE_ROOT/action_ack_tmp/ack.$$.$(date +%s 2>/dev/null || printf '0')"
  _action_ack_render "$_aa_token" "$_aa_action" "$_aa_status" "$_aa_result" "$_aa_message" "$_aa_warnings" "$_aa_error_code" > "$_aa_tmp" 2>/dev/null || {
    rm -f "$_aa_tmp" 2>/dev/null
    return 1
  }
  _action_ack_publish_json "$_aa_tmp" "$_aa_token"
  _aa_publish_rc=$?
  rm -f "$_aa_tmp" 2>/dev/null
  return "$_aa_publish_rc"
}

# Stage a Save result privately. The service-event dispatcher publishes it only
# after it has released the event/global locks, so a terminal Save ack cannot
# invite the browser to start a follow-up while the previous owner remains.
action_ack_stage_write() {
  _aa_token="$1"
  _aa_action=$(action_ack_sanitize_action "$2")
  _aa_status="$3"
  _aa_result="$4"; [ -n "$_aa_result" ] || _aa_result='{}'
  _aa_message="$5"
  _aa_warnings="$6"; [ -n "$_aa_warnings" ] || _aa_warnings='[]'
  _aa_error_code="${7:-}"
  [ -n "$_aa_token" ] || return 0
  action_ack_token_valid "$_aa_token" || return 2
  case "$_aa_status" in ok|partial|busy|ssh_trust_required|ssh_trust_pending|expired|error) ;; *) return 2 ;; esac
  case "$_aa_result" in \{*\}|\[*\]) ;; *) return 2 ;; esac
  case "$_aa_warnings" in \[*\]) ;; *) return 2 ;; esac
  mkdir -p "$ACTION_ACK_PENDING_DIR" 2>/dev/null || return 1
  _aa_stage_tmp="$ACTION_ACK_PENDING_DIR/.${_aa_token}.tmp.$$.$(date +%s 2>/dev/null || printf '0')"
  _aa_stage_file="$ACTION_ACK_PENDING_DIR/${_aa_token}.json"
  ( umask 077; _action_ack_render "$_aa_token" "$_aa_action" "$_aa_status" "$_aa_result" "$_aa_message" "$_aa_warnings" "$_aa_error_code" > "$_aa_stage_tmp" ) 2>/dev/null || {
    rm -f "$_aa_stage_tmp" 2>/dev/null
    return 1
  }
  chmod 600 "$_aa_stage_tmp" 2>/dev/null || { rm -f "$_aa_stage_tmp" 2>/dev/null; return 1; }
  mv -f "$_aa_stage_tmp" "$_aa_stage_file" 2>/dev/null || { rm -f "$_aa_stage_tmp" 2>/dev/null; return 1; }
  MERV_ACTION_ACK_STAGED=1
  return 0
}

action_ack_stage_ok() {
  _aa_wrapper_result="$3"; _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_stage_write "$1" "$2" ok "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings"
}

action_ack_stage_partial() {
  _aa_wrapper_result="$3"; _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_stage_write "$1" "$2" partial "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings"
}

action_ack_stage_error() {
  _aa_wrapper_result="$3"; _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_stage_write "$1" "$2" error "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings" "$6"
}

action_ack_publish_staged() {
  _aa_token="$1"
  action_ack_token_valid "$_aa_token" || return 2
  _aa_stage_file="$ACTION_ACK_PENDING_DIR/${_aa_token}.json"
  [ -f "$_aa_stage_file" ] || return 3
  _action_ack_publish_json "$_aa_stage_file" "$_aa_token"
  _aa_publish_rc=$?
  [ "$_aa_publish_rc" -eq 0 ] && rm -f "$_aa_stage_file" 2>/dev/null
  return "$_aa_publish_rc"
}

action_ack_discard_staged() {
  _aa_token="$1"
  action_ack_token_valid "$_aa_token" || return 2
  rm -f "$ACTION_ACK_PENDING_DIR/${_aa_token}.json" 2>/dev/null
  return 0
}

action_ack_ok() {
  _aa_wrapper_result="$3"
  _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_write "$1" "$2" ok "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings"
}

action_ack_partial() {
  _aa_wrapper_result="$3"
  _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_write "$1" "$2" partial "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings"
}

action_ack_error() {
  _aa_wrapper_result="$3"
  _aa_wrapper_warnings="$5"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_write "$1" "$2" error "$_aa_wrapper_result" "$4" "$_aa_wrapper_warnings" "$6"
}

action_ack_busy() {
  _aa_wrapper_result="${3-}"; _aa_wrapper_warnings="${5-}"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_write "$1" "$2" busy "$_aa_wrapper_result" "${4:-Another action is already running.}" "$_aa_wrapper_warnings" "${6:-action-lock-busy}"
}

# Publish one stable terminal result for an action-lock refusal.  merv_action
# lock_enter returns 3 for a verified live owner and 4 for malformed,
# unavailable, or unauthenticated ownership.  Keep the distinction visible to
# the browser while retaining the precise internal reason in result.class.
action_ack_lock_failure() {
  _aa_lf_token="${1:-}"
  _aa_lf_action="${2:-unknown}"
  _aa_lf_rc="${3:-4}"
  _aa_lf_scope="${4:-global}"
  _aa_lf_class="${MERV_ACTION_LOCK_LAST_FAILURE:-}"
  case "$_aa_lf_rc:$_aa_lf_class" in
    3:*|*:action-lock-busy)
      action_ack_busy "$_aa_lf_token" "$_aa_lf_action" \
        "{\"lock\":\"$(action_ack_json_escape "$_aa_lf_scope")\",\"class\":\"action-lock-busy\"}" \
        "Another action is already running; try again after it finishes." '[]' action-lock-busy
      ;;
    *:action-lock-parent-invalid)
      action_ack_error "$_aa_lf_token" "$_aa_lf_action" \
        "{\"lock\":\"$(action_ack_json_escape "$_aa_lf_scope")\",\"class\":\"action-lock-parent-invalid\"}" \
        "The action owner context was invalid; no work was started." '[]' action-lock-parent-invalid
      ;;
    *)
      action_ack_error "$_aa_lf_token" "$_aa_lf_action" \
        "{\"lock\":\"$(action_ack_json_escape "$_aa_lf_scope")\",\"class\":\"action-lock-owner-unknown\"}" \
        "The action owner could not be verified; no work was started." '[]' action-lock-owner-unknown
      ;;
  esac
}

action_ack_ssh_trust_required() {
  _aa_wrapper_result="${3-}"; _aa_wrapper_warnings="${5-}"
  [ -n "$_aa_wrapper_result" ] || _aa_wrapper_result='{}'
  [ -n "$_aa_wrapper_warnings" ] || _aa_wrapper_warnings='[]'
  action_ack_write "$1" "$2" ssh_trust_required "$_aa_wrapper_result" "${4:-SSH host-key verification is required before node changes.}" "$_aa_wrapper_warnings" ssh-trust-required
}

# NL1 uses the wire hex token directly (no decoding or persistent settings).
node_log_action_valid() {
  printf '%s\n' "$1" | grep -Eq '^pulllogs_vlanmgr_(n([1-9]|10)|clear)_vrt_[0-9a-f]{2,64}$' &&
    case "$1" in *[!a-z0-9_]*) return 1 ;; *) return 0 ;; esac
}

# Isolated volatile result: no parent creation, ordinary latest or JFFS writes.
# cd pins the existing directory even if the public projection is removed.
node_log_ack() (
  _nla_action="$1"; _nla_status="$2"; _nla_message="$3"
  node_log_action_valid "$_nla_action" || exit 2
  _nla_token=${_nla_action##*_vrt_}
  action_ack_token_valid "$_nla_token" || exit 2
  case "$_nla_status" in ok|busy|error) ;; *) exit 2 ;; esac
  ACTION_ACK_DIR="$PUBLIC_MERV_BASE/tmp/results/node_log_actions"
  [ -d "$ACTION_ACK_DIR" ] && [ ! -L "$ACTION_ACK_DIR" ] || exit 1
  cd "$ACTION_ACK_DIR" || exit 1
  [ -z "${4:-}" ] || [ "$4" -ef . ] || exit 1
  _nla_tmp=".${_nla_token}.tmp.$$"
  _nla_dest="${_nla_token}.json"
  [ ! -L "$_nla_dest" ] && { [ ! -e "$_nla_dest" ] || [ -f "$_nla_dest" ]; } || exit 1
  umask 077; set -C
  exec 3> "$_nla_tmp" || exit 1
  set +C
  trap 'rm -f "$_nla_tmp"' EXIT
  _action_ack_render "$_nla_token" "$_nla_action" "$_nla_status" '{}' "$_nla_message" '[]' '' >&3 || exit 1
  exec 3>&-
  chmod 644 "$_nla_tmp" && [ "$ACTION_ACK_DIR" -ef . ] && mv -f "$_nla_tmp" "$_nla_dest" || exit 1
  ACTION_ACK_DIR=.
  _action_ack_prune
)

LIB_ACTION_ACK_LOADED=1

#!/bin/sh
#
# ============================================================================ #
# MerVLAN transient web progress publication                                 #
# ============================================================================ #
#
# This library publishes machine-readable task state for the MerVLAN web UI.
# It is intentionally independent of the human-readable CLI/VLAN logs.
#
# Contract:
#   - status files are JSON and are never sourced as shell code;
#   - tokens are path-safe and bounded;
#   - writes are atomic within one directory;
#   - publication is best-effort and must not change an action's result;
#   - status files live under the transient TMPDIR tree, never settings.json.
#
[ -n "${LIB_PROGRESS_LOADED:-}" ] && return 0 2>/dev/null
LIB_PROGRESS_LOADED=1

: "${TMPDIR:=/tmp/mervlan_tmp}"
: "${MERV_PROGRESS_ROOT:=$TMPDIR/progress}"
: "${MERV_PROGRESS_RETENTION_SEC:=3600}"
: "${MERV_PROGRESS_STALE_SEC:=900}"
: "${MERV_PROGRESS_MAX_FILES:=64}"
: "${MERV_PROGRESS_QUARANTINE_MAX_FILES:=16}"

_MERV_PROGRESS_SEQ=0

# Reject relative paths, trailing slashes, empty/dot/parent components, and
# unexpected characters before any filesystem operation.
merv_progress_path_syntax_valid() {
    _mpps_path="${1:-}"
    case "$_mpps_path" in
        /*) ;;
        *) return 1 ;;
    esac
    case "$_mpps_path" in
        /|*/) return 1 ;;
        *//*|*[!A-Za-z0-9._/-]*) return 1 ;;
    esac
    _mpps_rest="${_mpps_path#/}"
    while [ -n "$_mpps_rest" ]; do
        case "$_mpps_rest" in
            */*)
                _mpps_comp="${_mpps_rest%%/*}"
                _mpps_rest="${_mpps_rest#*/}"
                ;;
            *)
                _mpps_comp="$_mpps_rest"
                _mpps_rest=""
                ;;
        esac
        case "$_mpps_comp" in
            ''|.|..) return 1 ;;
        esac
    done
    return 0
}

# Verify that no existing component along an absolute, syntax-validated path is
# a symlink (live or dangling) or a non-directory.
merv_progress_dir_safe() {
    _mpds_path="${1:-}"
    merv_progress_path_syntax_valid "$_mpds_path" || return 1
    _mpds_rest="${_mpds_path#/}"
    _mpds_cur=""
    while [ -n "$_mpds_rest" ]; do
        case "$_mpds_rest" in
            */*)
                _mpds_comp="${_mpds_rest%%/*}"
                _mpds_rest="${_mpds_rest#*/}"
                ;;
            *)
                _mpds_comp="$_mpds_rest"
                _mpds_rest=""
                ;;
        esac
        _mpds_cur="$_mpds_cur/$_mpds_comp"
        if [ -L "$_mpds_cur" ]; then
            return 1
        fi
        if [ -e "$_mpds_cur" ] && [ ! -d "$_mpds_cur" ]; then
            return 1
        fi
    done
    return 0
}

# Only permit the production progress directory, an explicitly test-scoped
# directory below /tmp/mervlan_tmp/selftest.<id>, or a boundary-checked
# $TMPDIR/progress tree rooted under /tmp or /var/tmp. This prevents an
# environment override or symlink from turning the helper into an arbitrary
# filesystem writer.
merv_progress_root_valid() {
    _mprv_root="${MERV_PROGRESS_ROOT:-}"
    merv_progress_path_syntax_valid "$_mprv_root" || return 1
    _mprv_approved=0
    case "$_mprv_root" in
        /tmp/mervlan_tmp/progress|/tmp/mervlan_tmp/progress/*)
            _mprv_approved=1
            ;;
        /tmp/mervlan_tmp/selftest.?*|/tmp/mervlan_tmp/selftest.?*/*)
            _mprv_approved=1
            ;;
    esac
    if [ "$_mprv_approved" -eq 0 ] && [ -n "${TMPDIR:-}" ]; then
        if merv_progress_path_syntax_valid "$TMPDIR"; then
            case "$TMPDIR" in
                /tmp/*|/var/tmp/*)
                    case "$_mprv_root" in
                        "$TMPDIR/progress"|"$TMPDIR/progress"/*)
                            _mprv_approved=1
                            ;;
                    esac
                    ;;
            esac
        fi
    fi
    [ "$_mprv_approved" -eq 1 ] || return 1
    merv_progress_dir_safe "$_mprv_root"
}

merv_progress_token_valid() {
    _merv_progress_token="${1:-}"
    [ -n "$_merv_progress_token" ] || return 1
    [ "${#_merv_progress_token}" -le 96 ] || return 1
    case "$_merv_progress_token" in
        *[!A-Za-z0-9._-]*) return 1 ;;
    esac
    return 0
}

merv_progress_action_valid() {
    _merv_progress_action="${1:-}"
    [ -n "$_merv_progress_action" ] || return 1
    [ "${#_merv_progress_action}" -le 128 ] || return 1
    case "$_merv_progress_action" in
        *[!A-Za-z0-9._-]*) return 1 ;;
    esac
    return 0
}

merv_progress_state_valid() {
    case "${1:-}" in
        starting|running|complete|failed|stale) return 0 ;;
        *) return 1 ;;
    esac
}

merv_progress_mode_valid() {
    case "${1:-}" in
        determinate|indeterminate|phase) return 0 ;;
        *) return 1 ;;
    esac
}

merv_progress_uint() {
    case "${1:-}" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

# JSON strings used by the progress contract are single-line user-facing
# messages. Remove control characters first, then escape backslashes/quotes.
merv_progress_json_escape() {
    printf '%s' "${1:-}" |
        tr -d '\000-\010\013\014\016-\037' |
        sed 's/\\/\\\\/g; s/"/\\"/g'
}

merv_progress_now() {
    date +%s 2>/dev/null || printf '0\n'
}

merv_progress_path() {
    merv_progress_root_valid || return 1
    merv_progress_token_valid "${1:-}" || return 1
    printf '%s/%s.json\n' "$MERV_PROGRESS_ROOT" "$1"
}

merv_progress_clamp_percent() {
    _merv_progress_percent="${1:-}"
    merv_progress_uint "$_merv_progress_percent" || {
        printf 'null\n'
        return 0
    }
    [ "$_merv_progress_percent" -le 100 ] 2>/dev/null || _merv_progress_percent=100
    printf '%s\n' "$_merv_progress_percent"
}

# Internal writer. Arguments:
#   token action label state mode phase current total percent message error
merv_progress_write() {
    _mpw_token="${1:-}"
    _mpw_action="${2:-}"
    _mpw_label="${3:-MerVLAN Loading}"
    _mpw_state="${4:-running}"
    _mpw_mode="${5:-indeterminate}"
    _mpw_phase="${6:-working}"
    _mpw_current="${7:-0}"
    _mpw_total="${8:-0}"
    _mpw_percent="${9:-}"
    _mpw_message="${10:-Working…}"
    _mpw_error="${11:-}"

    merv_progress_token_valid "$_mpw_token" || return 2
    merv_progress_action_valid "$_mpw_action" || return 2
    merv_progress_state_valid "$_mpw_state" || return 2
    merv_progress_mode_valid "$_mpw_mode" || return 2
    merv_progress_uint "$_mpw_current" || _mpw_current=0
    merv_progress_uint "$_mpw_total" || _mpw_total=0
    _mpw_percent="$(merv_progress_clamp_percent "$_mpw_percent")"
    merv_progress_root_valid || return 2
    mkdir -p "$MERV_PROGRESS_ROOT" 2>/dev/null || return 1
    merv_progress_dir_safe "$MERV_PROGRESS_ROOT" || return 2

    _mpw_path="$(merv_progress_path "$_mpw_token")" || return 2
    [ ! -L "$_mpw_path" ] && [ ! -d "$_mpw_path" ] || return 2
    _MERV_PROGRESS_SEQ=$((_MERV_PROGRESS_SEQ + 1))
    _mpw_tmp="${_mpw_path}.tmp.$$.$_MERV_PROGRESS_SEQ"
    [ ! -L "$_mpw_tmp" ] && [ ! -e "$_mpw_tmp" ] || return 1
    _mpw_now="$(merv_progress_now)"
    case "$_mpw_now" in ''|*[!0-9]*) _mpw_now=0 ;; esac
    _mpw_started="${MERV_ACTION_PROGRESS_STARTED_AT:-}"
    if [ -z "$_mpw_started" ] && [ -f "$_mpw_path" ] && [ ! -L "$_mpw_path" ]; then
        _mpw_started=$(sed -n 's/.*"started_at"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$_mpw_path" 2>/dev/null | head -n 1)
    fi
    case "$_mpw_started" in ''|*[!0-9]*) _mpw_started="$_mpw_now" ;; esac
    _mpw_owner_pid="${MERV_ACTION_PROGRESS_PID:-}"
    _mpw_owner_start="${MERV_ACTION_PROGRESS_OWNER_START:-}"
    _mpw_owner_nonce="${MERV_ACTION_PROGRESS_NONCE:-}"
    case "$_mpw_owner_pid" in ''|*[!0-9]*) _mpw_owner_pid=0 ;; esac
    case "$_mpw_owner_start" in ''|*[!0-9]*) _mpw_owner_start=0 ;; esac
    case "$_mpw_owner_nonce" in ''|*[!A-Za-z0-9._:-]*) _mpw_owner_nonce=unknown ;; esac
    _mpw_token_json="$(merv_progress_json_escape "$_mpw_token")"
    _mpw_action_json="$(merv_progress_json_escape "$_mpw_action")"
    _mpw_label_json="$(merv_progress_json_escape "$_mpw_label")"
    _mpw_phase_json="$(merv_progress_json_escape "$_mpw_phase")"
    _mpw_message_json="$(merv_progress_json_escape "$_mpw_message")"
    _mpw_error_json="$(merv_progress_json_escape "$_mpw_error")"
    _mpw_error_field=null
    [ -n "$_mpw_error_json" ] && _mpw_error_field="\"$_mpw_error_json\""

    (
        set -C
        {
            printf '{"format_version":2'
            printf ',"token":"%s"' "$_mpw_token_json"
            printf ',"action":"%s"' "$_mpw_action_json"
            printf ',"label":"%s"' "$_mpw_label_json"
            printf ',"state":"%s"' "$_mpw_state"
            printf ',"mode":"%s"' "$_mpw_mode"
            printf ',"phase":"%s"' "$_mpw_phase_json"
            printf ',"current":%s' "$_mpw_current"
            printf ',"total":%s' "$_mpw_total"
            printf ',"percent":%s' "$_mpw_percent"
            printf ',"message":"%s"' "$_mpw_message_json"
            printf ',"error":%s' "$_mpw_error_field"
            printf ',"started_at":%s,"owner_pid":%s,"owner_start":%s,"owner_nonce":"%s"' \
                "$_mpw_started" "$_mpw_owner_pid" "$_mpw_owner_start" "$_mpw_owner_nonce"
            printf ',"terminal_state":"%s","updated_at":%s}\n' "$_mpw_state" "$_mpw_now"
        } > "$_mpw_tmp"
    ) 2>/dev/null || {
        [ -L "$_mpw_tmp" ] || rm -f "$_mpw_tmp" 2>/dev/null || :
        return 1
    }

    chmod 644 "$_mpw_tmp" 2>/dev/null || {
        rm -f "$_mpw_tmp" 2>/dev/null || :
        return 1
    }

    mv -f "$_mpw_tmp" "$_mpw_path" 2>/dev/null || {
        rm -f "$_mpw_tmp" 2>/dev/null || :
        return 1
    }
    return 0
}

merv_progress_start() {
    merv_progress_write "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        starting "${4:-indeterminate}" starting 0 0 '' "${5:-Starting…}" ''
}

merv_progress_update() {
    merv_progress_write "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        "${4:-running}" "${5:-indeterminate}" "${6:-working}" \
        "${7:-0}" "${8:-0}" "${9:-}" "${10:-Working…}" "${11:-}"
}

merv_progress_phase() {
    merv_progress_update "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        running phase "${4:-working}" 0 0 '' "${5:-Working…}" ''
}

# Arguments: token action label phase current total message
merv_progress_item() {
    _mpi_current="${5:-0}"
    _mpi_total="${6:-0}"
    _mpi_percent=""
    if merv_progress_uint "$_mpi_current" && merv_progress_uint "$_mpi_total" &&
        [ "$_mpi_total" -gt 0 ] 2>/dev/null; then
        _mpi_percent=$((100 * _mpi_current / _mpi_total))
    fi
    merv_progress_update "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        running determinate "${4:-items}" "$_mpi_current" "$_mpi_total" \
        "$_mpi_percent" "${7:-Working…}" ''
}

merv_progress_complete() {
    merv_progress_write "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        complete determinate complete 1 1 100 "${4:-Complete}" ''
}

merv_progress_fail() {
    merv_progress_write "${1:-}" "${2:-}" "${3:-MerVLAN Loading}" \
        failed "${4:-indeterminate}" failed 0 0 '' "${5:-Action failed}" "${6:-Action failed}"
}

merv_progress_remove() {
    _mpr_path="$(merv_progress_path "${1:-}")" || return 2
    [ ! -L "$_mpr_path" ] && [ ! -d "$_mpr_path" ] || return 2
    rm -f "$_mpr_path" 2>/dev/null || return 1
    return 0
}

# Prune only JSON files directly beneath the validated dedicated root. The
# directory is never recursive and no caller-supplied glob is accepted.
merv_progress_prune() {
    merv_progress_root_valid || return 2
    merv_progress_uint "${MERV_PROGRESS_RETENTION_SEC:-}" || return 2
    merv_progress_uint "${MERV_PROGRESS_MAX_FILES:-}" || return 2
    merv_progress_uint "${MERV_PROGRESS_QUARANTINE_MAX_FILES:-}" || return 2
    _mpp_quarantine_dir="$MERV_PROGRESS_ROOT/quarantine"
    merv_progress_dir_safe "$_mpp_quarantine_dir" || return 2
    mkdir -p "$MERV_PROGRESS_ROOT" 2>/dev/null || return 1
    merv_progress_dir_safe "$MERV_PROGRESS_ROOT" || return 2
    merv_progress_dir_safe "$_mpp_quarantine_dir" || return 2
    _mpp_now=$(merv_progress_now); case "$_mpp_now" in ''|*[!0-9]*) return 2 ;; esac
    _mpp_count=0; _mpp_terminal_count=0; _mpp_quarantine=0
    _MERV_PROGRESS_SEQ=$((_MERV_PROGRESS_SEQ + 1))
    _mpp_index="$MERV_PROGRESS_ROOT/.prune.$$.$_MERV_PROGRESS_SEQ"
    _mpp_delete="${_mpp_index}.delete"
    [ ! -L "$_mpp_index" ] && [ ! -e "$_mpp_index" ] &&
        [ ! -L "$_mpp_delete" ] && [ ! -e "$_mpp_delete" ] || return 1
    ( umask 077; set -C; : > "$_mpp_index" && : > "$_mpp_delete" ) 2>/dev/null || {
        [ -L "$_mpp_index" ] || rm -f "$_mpp_index" 2>/dev/null || :
        [ -L "$_mpp_delete" ] || rm -f "$_mpp_delete" 2>/dev/null || :
        return 1
    }
    if [ -d "$_mpp_quarantine_dir" ]; then
        for _mpp_existing_q in "$_mpp_quarantine_dir"/*; do
            [ -e "$_mpp_existing_q" ] || continue
            _mpp_quarantine=$((_mpp_quarantine + 1))
        done
    fi
    for _mpp_file in "$MERV_PROGRESS_ROOT"/*.json; do
        [ -f "$_mpp_file" ] && [ ! -L "$_mpp_file" ] || continue
        _mpp_count=$((_mpp_count + 1))
        _mpp_state=$(sed -n 's/.*"state"[[:space:]]*:[[:space:]]*"\([A-Za-z]*\)".*/\1/p' "$_mpp_file" 2>/dev/null | head -n 1)
        _mpp_updated=$(sed -n 's/.*"updated_at"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$_mpp_file" 2>/dev/null | head -n 1)
        case "$_mpp_state:$_mpp_updated" in
            complete:*|failed:*|stale:*)
                case "$_mpp_updated" in ''|*[!0-9]*) continue ;; esac
                if [ "$_mpp_now" -ge "$(( _mpp_updated + MERV_PROGRESS_RETENTION_SEC ))" ] 2>/dev/null; then
                    rm -f "$_mpp_file" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                    _mpp_count=$((_mpp_count - 1))
                else
                    printf '%s\t%s\n' "$_mpp_updated" "${_mpp_file##*/}" >> "$_mpp_index" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                    _mpp_terminal_count=$((_mpp_terminal_count + 1))
                fi
                ;;
            *)
                # Running/unknown records are never deleted solely by age.
                # A malformed record is quarantined as a bounded exact child.
                case "$_mpp_state:$_mpp_updated" in
                    :*|*:''|*:*[!0-9]*)
                        if [ "$_mpp_quarantine" -lt "$MERV_PROGRESS_QUARANTINE_MAX_FILES" ]; then
                            merv_progress_dir_safe "$_mpp_quarantine_dir" || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 2; }
                            mkdir -p "$_mpp_quarantine_dir" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                            merv_progress_dir_safe "$_mpp_quarantine_dir" || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 2; }
                            _mpp_q="${_mpp_quarantine_dir}/${_mpp_file##*/}.$$.${_mpp_quarantine}"
                            [ ! -L "$_mpp_q" ] && [ ! -e "$_mpp_q" ] || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                            mv "$_mpp_file" "$_mpp_q" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                            _mpp_quarantine=$((_mpp_quarantine + 1))
                        fi
                        ;;
                esac
                ;;
        esac
    done
    # Keep only the newest bounded set of validated terminal records. Running,
    # unknown, and malformed records are never selected for this deletion pass.
    if [ "$_mpp_terminal_count" -gt "${MERV_PROGRESS_MAX_FILES:-0}" ] 2>/dev/null; then
        _mpp_excess=$((_mpp_terminal_count - MERV_PROGRESS_MAX_FILES))
        sort -n -k1,1 "$_mpp_index" 2>/dev/null | awk -v n="$_mpp_excess" 'NR <= n {print $2}' > "$_mpp_delete" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
        while IFS= read -r _mpp_name || [ -n "$_mpp_name" ]; do
            case "$_mpp_name" in
                *.json)
                    _mpp_target="$MERV_PROGRESS_ROOT/$_mpp_name"
                    [ -f "$_mpp_target" ] && [ ! -L "$_mpp_target" ] || continue
                    rm -f "$_mpp_target" 2>/dev/null || { rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || :; return 1; }
                    ;;
            esac
        done < "$_mpp_delete"
    fi
    rm -f "$_mpp_index" "$_mpp_delete" 2>/dev/null || return 1
    return 0
}

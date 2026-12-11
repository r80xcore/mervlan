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
#             - File: log_settings.sh || version="0.72.4"                   #
# ============================================================================ #
# - Purpose:    Define logging settings and environment variables used         #
#               throughout the MerVLAN addon. Enables colored output,          #
#               per-channel log files, and syslog integration.                 #
# ============================================================================ #
[ -n "${LOG_SETTINGS_LOADED:-}" ] && return 0 2>/dev/null

# ---- merv: portable `command -v` replacement ----
if ! type merv_has >/dev/null 2>&1; then
  merv_has() { type "$1" >/dev/null 2>&1; }
  merv_cmd() {
    _merv_c="$1"
    case "$_merv_c" in
      */*) [ -x "$_merv_c" ] && { printf '%s\n' "$_merv_c"; return 0; } ;;
    esac
    _merv_oldIFS="$IFS"; IFS=:
    for _merv_d in $PATH; do
      [ -z "$_merv_d" ] && _merv_d="."
      [ -x "$_merv_d/$_merv_c" ] && { IFS="$_merv_oldIFS"; printf '%s\n' "$_merv_d/$_merv_c"; return 0; }
    done
    IFS="$_merv_oldIFS"
    return 1
  }
fi
# ---- end shim ----

# ===================================================== Central settings setup #
: "${LOGROOT:=/tmp/mervlan_tmp/logs}"   # default dir for logs
: "${LOG_TAG:=mervlan}"             # syslog tag
: "${LOG_SYSLOG:=1}"                # 1 = send marked logs to syslog
: "${COLOR:=auto}"                  # auto | always | never

# ========================================================== Log trim settings #
# LOG_MAX_LINES and LOG_MAX_BYTES override the defaults for every log.
# Set either to 0 to disable its limit.
# Both limits apply; the newest complete lines within the tighter limit win.
# Periodic maintenance interval.  The existing health cron calls the cheap due
# gate every tick, but trimming runs at most once per interval.
: "${LOG_MAINT_INTERVAL:=86400}"
: "${LOG_MAINT_LOCK_STALE:=300}"

# ======================================================= Log channel settings #
# Default command names
: "${LOG_CMD_LOG:=log}"
: "${LOG_CMD_INFO:=info}"
: "${LOG_CMD_WARN:=warn}"
: "${LOG_CMD_ERROR:=error}" # auto-sends ERROR messages to syslog if used 
#                             with channel "vlan" and LOG_SYSLOG=1
# ========================================================== Override settings #
: "${LOG_chan_cli:=$LOGROOT/cli_output.log}"
: "${LOG_chan_vlan:=$LOGROOT/vlan_manager.log}"
: "${LOG_chan_boot:=$LOGROOT/boot_wrap.log}"
# A task must never send its CLI and VLAN records to the same physical file:
# `info -c cli,vlan` would otherwise duplicate every record.  Preserve the
# established defaults, but repair an unsafe caller override before logging.
if [ "$LOG_chan_cli" = "$LOG_chan_vlan" ]; then
    LOG_chan_vlan="$LOGROOT/vlan_manager.log"
    if [ "$LOG_chan_cli" = "$LOG_chan_vlan" ]; then
        LOG_chan_vlan="$LOGROOT/vlan_manager.task.log"
    fi
fi
# ============================================== End of Central settings setup #

# Log maintenance participates in the same owner-aware lock contract as all
# other mutating work.  Loading this small library here avoids a timestamp-only
# mutex in contexts that source log_settings before the main action libraries.
if [ -z "${LIB_ACTION_LOCK_LOADED:-}" ] && [ -f "${MERV_BASE:-/jffs/addons/mervlan}/settings/lib_action_lock.sh" ]; then
    . "${MERV_BASE:-/jffs/addons/mervlan}/settings/lib_action_lock.sh" 2>/dev/null || :
fi


# =========================== internals (do not edit) ======================== #

# color policy: TTY-aware per-FD
_log_use_color() {
    fd="$1"
    case "$COLOR" in
        always) return 0 ;;
        never)  return 1 ;;
        *)      [ -t "$fd" ] || return 1 ;;
    esac
}

# printf with optional color; $1=color code (31/32/33...), $2=text, $3=fd
_log_cprintln() {
    code="$1"; text="$2"; fd="${3:-1}"
    if _log_use_color "$fd"; then
        printf '\033[%sm%s\033[0m\n' "$code" "$text" >&"$fd"
    else
        printf '%s\n' "$text" >&"$fd"
    fi
}

# resolve channel -> filepath (uses per-channel overrides if set)
# Fallback: $LOGROOT/<channel>.log
_log_path_for_channel() {
    ch="$1"
    case "$ch" in
        cli)  printf '%s' "$LOG_chan_cli" ;;
        vlan) printf '%s' "$LOG_chan_vlan" ;;
        boot) printf '%s' "$LOG_chan_boot" ;;
        *)    printf '%s/%s.log' "$LOGROOT" "$ch" ;;
    esac
}

# ensure directory for a file exists; best-effort; silent on failure
_log_ensure_dir() {
    f="$1"
    case "$f" in
        */*) d="${f%/*}" ;;
        *)   d="." ;;
    esac
    [ -d "$d" ] || mkdir -p "$d" 2>/dev/null || :
}

# append one line to a channel (best-effort, silent)
_log_append_channel() {
    ch="$1"; line="$2"
    f=$(_log_path_for_channel "$ch")
    _log_ensure_dir "$f"
    { printf '%s\n' "$line" >>"$f"; } 2>/dev/null || :
}

# fan-out over comma-separated channels; default "vlan" if none
_log_for_each_channel() {
    list="$1"
    if [ -z "$list" ]; then
        set -- vlan
    else
        oldIFS=$IFS; IFS=,
        # shellcheck disable=SC2086
        set -- $list
        IFS=$oldIFS
    fi
    for ch in "$@"; do printf '%s\n' "$ch"; done
}

# ========================= Log trimming / rotation =========================== #
# Trims a single log file to LOG_MAX_LINES/LOG_MAX_BYTES (newest complete lines).
# Usage: _log_trim_file "/path/to/logfile"
_log_trim_file() {
    _ltf_file="$1"
    [ -z "$_ltf_file" ] && return 0
    [ -f "$_ltf_file" ] || return 0

    if [ "$_ltf_file" = "$LOG_chan_vlan" ]; then
        _ltf_lines="${LOG_MAX_LINES:-10000}"
        _ltf_bytes="${LOG_MAX_BYTES:-2097152}"
    else
        _ltf_lines="${LOG_MAX_LINES:-2000}"
        _ltf_bytes="${LOG_MAX_BYTES:-1048576}"
    fi
    case "$_ltf_lines" in ''|*[!0-9]*) _ltf_lines=0 ;; esac
    case "$_ltf_bytes" in ''|*[!0-9]*) _ltf_bytes=0 ;; esac
    [ "$_ltf_lines" -gt 0 ] 2>/dev/null || [ "$_ltf_bytes" -gt 0 ] 2>/dev/null || return 0

    _ltf_count=$(wc -l < "$_ltf_file" 2>/dev/null | tr -d ' \t\r\n\v\f')
    _ltf_size=$(wc -c < "$_ltf_file" 2>/dev/null | tr -d ' \t\r\n\v\f')
    case "$_ltf_count" in ''|*[!0-9]*) _ltf_count=0 ;; esac
    case "$_ltf_size" in ''|*[!0-9]*) _ltf_size=0 ;; esac
    _ltf_over=0
    [ "$_ltf_lines" -gt 0 ] 2>/dev/null && [ "$_ltf_count" -gt "$_ltf_lines" ] 2>/dev/null && _ltf_over=1
    [ "$_ltf_bytes" -gt 0 ] 2>/dev/null && [ "$_ltf_size" -gt "$_ltf_bytes" ] 2>/dev/null && _ltf_over=1
    [ "$_ltf_over" = "1" ] || return 0

    _ltf_tmp="${_ltf_file}.trim.$$"
    _ltf_byte_tmp="${_ltf_file}.bytes.$$"
    rm -f "$_ltf_tmp" "$_ltf_byte_tmp" 2>/dev/null || :
    if [ "$_ltf_lines" -gt 0 ] 2>/dev/null; then
        tail -n "$_ltf_lines" "$_ltf_file" > "$_ltf_tmp" 2>/dev/null || { rm -f "$_ltf_tmp"; return 1; }
    else
        cp "$_ltf_file" "$_ltf_tmp" 2>/dev/null || return 1
    fi

    _ltf_trimmed_size=$(wc -c < "$_ltf_tmp" 2>/dev/null | tr -d ' \t\r\n\v\f')
    case "$_ltf_trimmed_size" in ''|*[!0-9]*) _ltf_trimmed_size=0 ;; esac
    if [ "$_ltf_bytes" -gt 0 ] 2>/dev/null && [ "$_ltf_trimmed_size" -gt "$_ltf_bytes" ] 2>/dev/null; then
        if ! tail -c "$_ltf_bytes" "$_ltf_tmp" > "$_ltf_byte_tmp" 2>/dev/null; then
            rm -f "$_ltf_tmp" "$_ltf_byte_tmp" 2>/dev/null || :
            return 1
        fi
        # The byte window normally begins in the middle of a line.  Discard
        # that fragment so the retained log always starts with a complete line.
        sed '1d' "$_ltf_byte_tmp" > "$_ltf_tmp" 2>/dev/null || {
            rm -f "$_ltf_tmp" "$_ltf_byte_tmp" 2>/dev/null || :
            return 1
        }
    fi
    rm -f "$_ltf_byte_tmp" 2>/dev/null || :
    if mv -f "$_ltf_tmp" "$_ltf_file" 2>/dev/null; then
        chmod 644 "$_ltf_file" 2>/dev/null || :
        return 0
    fi
    rm -f "$_ltf_tmp" 2>/dev/null || :
    return 1
}

# Internal best-effort maintenance lock.  It prevents cron, boot, and a manual
# maintenance action from replacing the same log concurrently.
_log_maintenance_lock_acquire() {
    _lmla_lock="$LOGROOT/.maintenance.lock"
    mkdir -p "$LOGROOT" 2>/dev/null || return 1
    type merv_action_lock_enter >/dev/null 2>&1 || return 1
    # This is a separate lock from the dispatcher-owned action lock.
    merv_action_lock_enter "$_lmla_lock" self || return 1
    LOG_MAINT_LOCK_NONCE="${MERV_ACTION_LOCK_NONCE:-}"
    LOG_MAINT_LOCK_START="${MERV_ACTION_LOCK_START:-}"
    [ -n "$LOG_MAINT_LOCK_NONCE" ] && [ -n "$LOG_MAINT_LOCK_START" ] || {
        if ! merv_action_lock_release "$_lmla_lock" "$LOG_MAINT_LOCK_NONCE" "$LOG_MAINT_LOCK_START" 2>/dev/null; then
            printf '%s\n' "[ERROR] log maintenance lock cleanup failed; lock retained for recovery" >&2
        fi
        return 1
    }
    return 0
}

_log_maintenance_lock_release() {
    _lmlr_lock="$LOGROOT/.maintenance.lock"
    type merv_action_lock_release >/dev/null 2>&1 || return 1
    if ! merv_action_lock_release "$_lmlr_lock" "${LOG_MAINT_LOCK_NONCE:-}" "${LOG_MAINT_LOCK_START:-}" 2>/dev/null; then
        printf '%s\n' "[ERROR] log maintenance lock cleanup failed; lock retained for recovery" >&2
        return 1
    fi
    LOG_MAINT_LOCK_NONCE=""
    LOG_MAINT_LOCK_START=""
    return 0
}

# Trim every managed log file, including boot/custom channels, and record the
# successful maintenance time.  This function is intentionally silent.
log_maintain_all() {
    _log_maintenance_lock_acquire || return 0
    _lma_failed=0
    for _lma_file in "$LOGROOT"/*.log; do
        [ -f "$_lma_file" ] || continue
        _log_trim_file "$_lma_file" || _lma_failed=1
    done
    if [ "$_lma_failed" = "0" ]; then
        date +%s > "$LOGROOT/.last_maintenance" 2>/dev/null || :
    fi
    _log_maintenance_lock_release || _lma_failed=1
    [ "$_lma_failed" = "0" ]
}

# Compatibility name retained for existing callers.
log_trim_all() {
    log_maintain_all
}

# Cheap once-per-interval gate suitable for a five-minute health cron.
log_maintenance_due() {
    _lmd_now=$(date +%s 2>/dev/null || printf '0')
    _lmd_last=$(cat "$LOGROOT/.last_maintenance" 2>/dev/null || printf '0')
    _lmd_interval="${LOG_MAINT_INTERVAL:-86400}"
    case "$_lmd_now" in ''|*[!0-9]*) return 0 ;; esac
    case "$_lmd_last" in ''|*[!0-9]*) _lmd_last=0 ;; esac
    case "$_lmd_interval" in ''|*[!0-9]*) _lmd_interval=86400 ;; esac
    _lmd_age=$((_lmd_now - _lmd_last))
    if [ "$_lmd_age" -lt 0 ] 2>/dev/null || [ "$_lmd_age" -ge "$_lmd_interval" ] 2>/dev/null; then
        log_maintain_all
    fi
}

# Remove only worker-owned names in a pinned staging directory. No recursive
# deletion; cap the number of entries acted on in a damaged namespace.
_log_remove_node_stage_batches() (
    [ -d "$1" ] && [ ! -L "$1" ] && cd "$1" || exit 0
    _nl_count=0
    for _nl_batch in batch.*; do
        _nl_count=$((_nl_count + 1))
        [ "$_nl_count" -le 128 ] || break
        _nl_name=${_nl_batch#batch.}
        # The existing identity producer emits epoch.pid.start.sequence.
        case "$_nl_name" in ''|*[!0-9.]*|*..*|*.*.*.*.*) continue ;; esac
        case "$_nl_name" in [0-9]*.[0-9]*.[0-9]*.[0-9]*) ;; *) continue ;; esac
        [ -d "$_nl_batch" ] && [ ! -L "$_nl_batch" ] || continue
        for _nl_n in 1 2 3 4 5 6 7 8 9 10; do
            rm -f "$_nl_batch/NODE$_nl_n.json" 2>/dev/null || :
        done
        rmdir "$_nl_batch" 2>/dev/null || :
    done
)

# Invalidate the unique staging namespace before deleting published snapshots.
# If rename fails, unlink known staging files and remove empty directories.
# An open FD can still write but cannot publish an unlinked pathname. A second
# bounded pass covers a batch/file created during the first pass. Persistent
# filesystem errors or an obstructed namespace remain diagnostic-only.
_log_clear_node_cache() (
    [ -d "$LOGROOT" ] && [ ! -L "$LOGROOT" ] || exit 0
    cd "$LOGROOT" || exit 0
    _nl_restore=0
    if [ -d .node_logs_stage ] && [ ! -L .node_logs_stage ]; then
        _nl_seq=0
        while [ "$_nl_seq" -lt 16 ]; do
            _nl_old=".node_logs_clearing.$$.$_nl_seq"
            if [ ! -e "$_nl_old" ] && [ ! -L "$_nl_old" ]; then
                if mv .node_logs_stage "$_nl_old"; then
                    _nl_restore=1
                    _log_remove_node_stage_batches "$_nl_old"
                    rmdir "$_nl_old" 2>/dev/null || :
                fi
                break
            fi
            _nl_seq=$((_nl_seq + 1))
        done
        if [ "$_nl_restore" = 0 ]; then
            for _nl_pass in 1 2; do
                if rmdir .node_logs_stage 2>/dev/null; then
                    _nl_restore=1; break
                fi
                _log_remove_node_stage_batches .node_logs_stage
                if rmdir .node_logs_stage 2>/dev/null; then
                    _nl_restore=1; break
                fi
            done
        fi
    fi
    if [ -d node_logs ] && [ ! -L node_logs ]; then
        for _nl_slot in 1 2 3 4 5 6 7 8 9 10; do
            rm -f "node_logs/NODE$_nl_slot.json" 2>/dev/null || :
        done
    fi
    # Keep admission closed until snapshot removal is attempted. Restore only
    # the staging directory of the still-current runtime, never its parents.
    if [ "$_nl_restore" = 1 ] && [ "$LOGROOT" -ef . ]; then
        ( umask 077; mkdir .node_logs_stage ) || :
    fi
    exit 0
)

# Truncate managed logs in place so public symlinks remain valid.  The caller
# writes the first post-clear audit entry after this returns.
log_clear_all() {
    _log_maintenance_lock_acquire || return 1
    _lca_failed=0
    _log_clear_node_cache >/dev/null 2>&1 || :
    for _lca_file in "$LOGROOT"/*.log; do
        [ -f "$_lca_file" ] || continue
        : > "$_lca_file" 2>/dev/null || _lca_failed=1
        chmod 644 "$_lca_file" 2>/dev/null || :
    done
    if [ "$_lca_failed" = "0" ]; then
        date +%s > "$LOGROOT/.last_maintenance" 2>/dev/null || :
    fi
    _log_maintenance_lock_release || _lca_failed=1
    [ "$_lca_failed" = "0" ]
}

# --------------------------- public API impls --------------------------------

# Unmarked: file-only (good for watchdog). Usage:
#   log [-c ch1,ch2] "message"
log() {
    channels=""
    if [ "$1" = "-c" ] && [ -n "$2" ]; then channels="$2"; shift 2 || :; fi
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    line="$ts $*"
    for ch in $(_log_for_each_channel "$channels"); do
        _log_append_channel "$ch" "$line"
    done
    # no screen, no syslog
}

# Marked: screen + file (+ optional syslog). Usage:
#   info  [-c ch1,ch2] "message"
#   warn  [-c ch1,ch2] "message"
#   error [-c ch1,ch2] "message"
_info_warn_error() {
    level="$1"; shift || :
    channels=""
    if [ "$1" = "-c" ] && [ -n "$2" ]; then channels="$2"; shift 2 || :; fi
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    plain="[$level] $*"
    line="$ts $plain"

    # screen
    case "$level" in
        INFO)  fd=1; col=32 ;;  # green
        WARN)  fd=1; col=33 ;;  # yellow
        ERROR) fd=2; col=31 ;;  # red
        *)     fd=1; col=0  ;;
    esac
  # Only print to screen if the target fd is a TTY to avoid doubling when stdout/stderr is redirected
  if [ -t "$fd" ]; then
    if [ "$col" -eq 0 ]; then
      printf '%s\n' "$line" >&"$fd"
    else
      _log_cprintln "$col" "$line" "$fd"
    fi
  fi

    # file(s)
    for ch in $(_log_for_each_channel "$channels"); do
        _log_append_channel "$ch" "$line"
        # syslog (optional, per-channel with tag suffix)
        if [ "$LOG_SYSLOG" = 1 ] && [ "$level" = "ERROR" ] && [ "$ch" = "vlan" ] && merv_has logger; then
            case "$level" in
                ERROR) 
                    logger -t "${LOG_TAG}:${ch}" -p "user.err" -- "$*"
                    ;;
                # WARN and INFO cases removed - no syslog for them
            esac
        fi
    done
}

info()  { _info_warn_error INFO  "$@"; }
warn()  { _info_warn_error WARN  "$@"; }
error() { _info_warn_error ERROR "$@"; }

LOG_SETTINGS_LOADED=1
# ========================= end of log_settings ===============================

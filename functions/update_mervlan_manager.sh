#!/bin/sh
# MerVLAN sequential Update manager, version 0.6.
# The action lock spans the request. Each worker owns maintenance in turn.

: "${MERV_BASE:=/jffs/addons/mervlan}"
LOCKDIR=/tmp/mervlan_tmp/locks
action_lock="$LOCKDIR/mervlan_action.lock"
maintenance_lock="$LOCKDIR/mervlan_maintenance.lock"
updater="$MERV_BASE/functions/update_mervlan.sh"
repair="$MERV_BASE/functions/update_mervlan_repair.sh"
maintenance_nonce=
work=
work_dir=
child=
child_start=
action_mode=none

vlan_log=/tmp/mervlan_tmp/logs/vlan_manager.log
wait_message=
publish_diagnostics() {
    [ -n "$work_dir" ] && [ -n "$work" ] || return 0
    [ -e "$work/diagnostics" ] || [ -L "$work/diagnostics" ] || return 0
    # Refusal and EXIT cleanup share one publication attempt.
    work_dir=
    if [ -L "$work/diagnostics" ] || [ ! -f "$work/diagnostics" ] ||
       ! mv "$work/diagnostics" "$work/manager-publishing.log"; then
        manager_log 'Update log capture failed: could not claim private diagnostics.'
    elif ! manager_log_sink || ! cat "$work/manager-publishing.log" >>"$vlan_log"; then
        manager_log 'Update log sink failed while replaying diagnostics.'
    elif ! rm -f "$work/manager-publishing.log"; then
        manager_log 'Update log capture failed: could not remove published diagnostics.'
    fi
}
manager_log_sink() {
    type merv_owner_lock_path_chain_safe >/dev/null 2>&1 &&
        merv_owner_lock_path_chain_safe "${vlan_log%/*}" &&
        mkdir -p "${vlan_log%/*}" && [ ! -L "$vlan_log" ] &&
        { [ ! -e "$vlan_log" ] || [ -f "$vlan_log" ]; } &&
        (umask 022; : >>"$vlan_log") 2>/dev/null
}
manager_line() {
    local stamp
    stamp=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null) || stamp=
    printf '%s[MerVLAN Update] %s\n' "${stamp:+$stamp }" "$*"
}
manager_publish_line() {
    if ! manager_log_sink || ! printf '%s\n' "$1" >>"$vlan_log"; then
        logger -t mervlan "$1" || :
    fi
}
manager_log() {
    local line
    line=$(manager_line "$*")
    printf '%s\n' "$line" >&2
    manager_publish_line "$line"
}
refuse() {
    publish_diagnostics
    [ -z "$wait_message" ] || manager_publish_line "$wait_message"
    manager_log "$*"
    exit 1
}

if [ "${1:-}" = --start-repaired-update ]; then
    launch_work=$2
    shift 2
    [ "$0" = "$launch_work/launch.sh" ] && [ ! -L "$launch_work" ] &&
        [ "$(LC_ALL=C ls -ld "$launch_work" | cut -c1-10)" = drwx------ ] ||
        refuse 'Invalid private Update launch.'
    work=$launch_work
    # The previously admitted owner and identity code is used only to obtain
    # the lock. The fresh updater loads all of its own repaired libraries.
    . "$work/settings/lib_identity.sh" &&
    . "$work/settings/lib_owner_lock.sh" &&
    . "$work/settings/lib_action_lock.sh" &&
    merv_action_lock_parent_owned "$action_lock" || refuse 'Update action owner is no longer valid.'
    trap '
        if [ -n "$maintenance_nonce" ]; then
            merv_owner_lock_release "$maintenance_lock" "$maintenance_nonce" ||
                manager_log "Update launcher could not reconcile its owner."
        fi
    ' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    merv_owner_lock_acquire "$maintenance_lock" 1800 2 mervlan_maintenance ||
        refuse 'Another maintenance operation won admission. Repair completed and Update did not start.'
    maintenance_nonce=$MERV_LOCK_NONCE
    merv_owner_v2_matches "$maintenance_lock" "$$" "$MERV_LOCK_START" "$maintenance_nonce" &&
    /bin/sh "$work/repair.sh" --check-update-input "$work" &&
    merv_action_lock_parent_owned "$action_lock" ||
        refuse 'Repair completed, but the verified inputs or maintenance state changed before Update.'
    MERV_UPDATE_START_NONCE=$maintenance_nonce MERV_UPDATE_START_TIME=$MERV_LOCK_START
    export MERV_UPDATE_START_NONCE MERV_UPDATE_START_TIME
    exec /bin/sh "$updater" "$@"
fi

mode=
remaining=$#
while [ "$remaining" -gt 0 ]; do
    arg=$1
    shift
    remaining=$((remaining - 1))
    case "$arg" in
        --repair=*)
            [ -z "$mode" ] || refuse 'Duplicate Repair selector.'
            mode=${arg#--repair=}
            case "$mode" in off|adaptive|full) ;; *) refuse 'Invalid Repair selector.' ;; esac ;;
        --repair) refuse 'Invalid Repair selector.' ;;
        *) set -- "$@" "$arg" ;;
    esac
done
case "${mode:-off}" in off) exec /bin/sh "$updater" "$@" ;; esac

ref=
case "${1:-}" in
    local)
        [ "$#" -ge 2 ] && [ "$#" -le 3 ] || refuse 'Expected local archive and optional log policy.'
        archive=$2 log_policy=${3:---logs=keep}
        case "$archive" in /*) ;; *) refuse 'Local archive path must be absolute.' ;; esac ;;
    update)
        [ "$#" -le 3 ] || refuse 'Expected one source and optional log policy.'
        ref=${2:-main} log_policy=${3:---logs=keep}
        case "$ref" in legacy) refuse 'Repair requires an explicit source.' ;; esac
        archive= ;;
    backup|restore|inventory|undo) refuse 'Repair applies only to Update.' ;;
    *)
        [ "$#" -le 2 ] || refuse 'Expected one source and optional log policy.'
        ref=${1:-main} log_policy=${2:---logs=keep} archive= ;;
esac
case "$log_policy" in --logs=keep|keep) log_policy=keep ;; --logs=clear|clear) log_policy=clear ;; *) refuse 'Invalid log policy.' ;; esac
case "$mode" in adaptive) full=0 ;; full) full=1 ;; esac

# The WebUI supplies its existing action identity. A CLI manager acquires
# the same kind of lock and gives both workers the authenticated parent tuple.
unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED LIB_ACTION_LOCK_LOADED
. "$MERV_BASE/settings/lib_action_lock.sh" || refuse 'Action ownership is unavailable. Use standalone Repair if the installed libraries are damaged.'
enter_update_action() {
    local started= uptime unused now
    case "${MERV_ACTION_LOCK_PARENT_HELD:-0}:${MERV_ACTION_LOCK_PARENT_PID:-}:${MERV_ACTION_LOCK_PARENT_START:-}:${MERV_ACTION_LOCK_PARENT_NONCE:-}" in
        1:*) merv_action_lock_enter "$action_lock"; return $? ;;
        0:::) ;;
        *) return 1 ;;
    esac
    merv_action_lock_enter "$action_lock" && return 0
    while merv_owner_lock_state "$action_lock" >/dev/null; do
        case "$MERV_OWNER_LOCK_STATE" in
            live) ;;
            absent|dead|reused)
                # The owner may have released before the first recheck.
                if [ -z "$started" ]; then
                    merv_action_lock_enter "$action_lock"
                    return $?
                fi
                ;;
            *) return 1 ;;
        esac
        IFS=' ' read -r uptime unused </proc/uptime || return 1
        now=${uptime%%.*}
        case "$now" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
        [ "${#now}" -le 9 ] || return 1
        if [ -z "$started" ]; then
            started=$now
            wait_message=$(manager_line 'Waiting for a verified action owner to release admission.')
            printf '%s\n' "$wait_message" >&2
        fi
        [ "$now" -ge "$started" ] || return 1
        [ "$((now - started))" -lt 120 ] || refuse 'Timed out waiting for the action owner after 120 seconds.'
        if [ "$MERV_OWNER_LOCK_STATE" != live ]; then
            merv_action_lock_enter "$action_lock" && return 0
            # Another owner can win after the idle check. Only a verified
            # live owner justifies waiting again.
            merv_owner_lock_state "$action_lock" >/dev/null &&
                [ "$MERV_OWNER_LOCK_STATE" = live ] || return 1
        fi
        sleep 1 || return 1
    done
    return 1
}
enter_update_action || refuse 'Another action owns admission or its owner is unverifiable.'
action_mode=$MERV_ACTION_LOCK_MODE action_nonce=$MERV_ACTION_LOCK_NONCE action_start=$MERV_ACTION_LOCK_START
cleanup() {
    cleanup_status=$?
    trap - EXIT
    publish_diagnostics
    if [ -n "$work" ]; then
        if [ -e "$work/diagnostics" ] || [ -L "$work/diagnostics" ] ||
           [ -f "$work/repair-publishing.log" ] || [ -f "$work/manager-publishing.log" ]; then
            manager_log "Update diagnostic evidence retained in $work."
        else
            rm -rf "$work" || cleanup_status=1
        fi
    fi
    merv_action_lock_leave "$action_lock" "$action_nonce" "$action_start" "$action_mode" ||
        { manager_log 'Update action-owner cleanup failed.'; cleanup_status=1; }
    exit "$cleanup_status"
}
interrupt() {
    trap '' HUP INT TERM
    if [ -n "$child" ]; then
        if [ -n "$child_start" ] && merv_identity_matches "$child" "$child_start"; then
            kill -TERM "$child" 2>/dev/null || :
        fi
        wait "$child" 2>/dev/null || :
    fi
    publish_diagnostics
    manager_log "Sequential Update interrupted (status $1)."
    exit "$1"
}
trap cleanup EXIT
trap 'interrupt 129' HUP
trap 'interrupt 130' INT
trap 'interrupt 143' TERM
merv_action_lock_export_child_context || refuse 'Could not export the authenticated action owner.'

work_epoch=$(date +%s) || refuse 'Cannot allocate private Update inputs.'
case "$work_epoch" in ''|*[!0-9]*) refuse 'Invalid workspace clock.' ;; esac
work_dir=/tmp/mervlan-sequential-update.$$.$work_epoch
(umask 077; mkdir "$work_dir") || refuse 'Cannot allocate private Update inputs.'
work=$work_dir
(umask 077; set -C
    {
        if [ -n "$wait_message" ]; then printf '%s\n' "$wait_message"; fi
        manager_line "Starting $mode Repair and Update (logs=$log_policy)."
    } >"$work/diagnostics"
) || refuse 'Update log capture failed: could not initialize private diagnostics.'
wait_message=
merv_owner_lock_path_chain_safe "$MERV_BASE/functions" &&
    [ ! -L "$repair" ] && [ -f "$repair" ] &&
    mkdir "$work/settings" && cp "$0" "$work/launch.sh" && cp "$repair" "$work/repair.sh" ||
    refuse 'Could not prepare the trusted Repair bootstrap.'
for library in lib_identity.sh lib_owner_lock.sh lib_action_lock.sh; do
    [ ! -L "$MERV_BASE/settings/$library" ] &&
    cp "$MERV_BASE/settings/$library" "$work/settings/$library" || refuse 'Could not prepare the owner reader.'
done

# Snapshot the optional writer alongside the bootstrap. Repair receives a
# separate progress token and can publish only milestones under that token.
repair_token=
case "${MERV_PROGRESS_TOKEN:-}" in
    ''|*[!0-9a-f]*) ;;
    *)
        if [ "$action_mode" = parent ] && [ "${#MERV_PROGRESS_TOKEN}" -eq 12 ] &&
           merv_owner_lock_path_chain_safe "$MERV_BASE/settings" &&
           [ -f "$MERV_BASE/settings/lib_progress.sh" ] && [ ! -L "$MERV_BASE/settings/lib_progress.sh" ] &&
           cp "$MERV_BASE/settings/lib_progress.sh" "$work/settings/lib_progress.sh"; then
            repair_token="$MERV_PROGRESS_TOKEN-repair"
        fi ;;
esac

if [ -n "$archive" ]; then
    archive_parent=${archive%/*}
    merv_owner_lock_path_chain_safe "${archive_parent:-/}" && [ ! -L "$archive" ] &&
    [ -f "$archive" ] && (umask 077; head -c 8388609 "$archive" >"$work/source.tar.gz") ||
        refuse 'Could not freeze the local archive.'
    set -- local "$work/source.tar.gz"
else
    commit=$(env -i MERV_REPAIR_UPDATE_WORK="$work" MERV_REPAIR_WEB_TOKEN="$repair_token" \
        PATH=/sbin:/bin:/usr/sbin:/usr/bin MERV_BASE="$MERV_BASE" \
        /bin/sh "$work/repair.sh" --resolve-update-ref "$ref") || refuse 'Could not resolve the selected commit.'
    [ "${#commit}" -eq 40 ] || refuse 'Invalid source commit.'
    case "$commit" in *[!0-9a-f]*) refuse 'Invalid source commit.' ;; esac
    # The resolver already validated the selector. Keep its original class
    # for filtering while both workers acquire the exact commit.
    case "$ref" in refs/*|"$commit") ;; *) ref=refs/heads/$ref ;; esac
    set -- "$commit"
fi

run_worker() {
    env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERV_BASE="$MERV_BASE" \
        MERV_ACTION_LOCK_PARENT_HELD=1 MERV_ACTION_LOCK_PARENT_PID="$MERV_ACTION_LOCK_PARENT_PID" \
        MERV_ACTION_LOCK_PARENT_START="$MERV_ACTION_LOCK_PARENT_START" \
        MERV_ACTION_LOCK_PARENT_NONCE="$MERV_ACTION_LOCK_PARENT_NONCE" "$@" &
    child=$!
    child_start=$(merv_identity_proc_start "$child" 2>/dev/null) || child_start=
    worker_status=0
    wait "$child" || worker_status=$?
    child= child_start=
    return "$worker_status"
}

run_worker FULL="$full" MERV_REPAIR_UPDATE_WORK="$work" MERV_REPAIR_UPDATE_LOG_POLICY="$log_policy" \
    MERV_REPAIR_WEB_TOKEN="$repair_token" \
    /bin/sh "$work/repair.sh" "$@" || refuse 'Repair did not complete successfully. Update did not start.'
if [ "$1" != local ]; then set -- update "$1"; fi
run_worker MERV_UPDATE_PAYLOAD_REF="$ref" \
    /bin/sh "$work/launch.sh" --start-repaired-update "$work" "$@" --logs=keep

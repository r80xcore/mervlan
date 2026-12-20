#!/bin/sh
# Durable backend reconciliation for successful MAIN Save node settings.
# Periodic due is a single best-effort wake. A correlated Save can wait for
# short-lived contention, using the dispatcher for each supervised attempt.

: "${MERV_BASE:=/jffs/addons/mervlan}"
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh" || exit 75
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh" || exit 75
[ -n "${LIB_JSON_LOADED:-}" ] || . "$MERV_BASE/settings/lib_json.sh" || exit 75
[ -n "${LIB_SETTINGS_RECONCILE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_settings_reconcile.sh" || exit 75
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_owner_lock.sh" 2>/dev/null || exit 75
[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || exit 75

reconcile_due() {
    merv_settings_reconcile_due || return 0
    merv_update_mutation_blocked && return 0
    _sr_action_lock="${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}"
    case "$(merv_owner_lock_state "$_sr_action_lock" 2>/dev/null || printf unknown)" in
        absent|dead|reused) ;;
        *) return 0 ;;
    esac
    ( trap - EXIT INT TERM; exec </dev/null >/dev/null 2>&1; exec sh "$0" run "$MERV_SETTINGS_RECONCILE_EXPECT" ) &
    return 0
}

reconcile_run() {
    merv_settings_reconcile_due "${1:-}" || return 0
    merv_update_mutation_blocked && return 0
    if merv_settings_reconcile_id_valid "$MERV_SETTINGS_RECONCILE_EXPECT"; then
        case "$(merv_owner_lock_state "$LOCKDIR/settings-auto.$MERV_SETTINGS_RECONCILE_EXPECT.lock" 2>/dev/null || printf unknown)" in
            absent|dead|reused) ;;
            *) return 0 ;;
        esac
    fi
    MERV_SETTINGS_AUTO_EXPECT="$MERV_SETTINGS_RECONCILE_EXPECT"
    export MERV_SETTINGS_AUTO_EXPECT
    exec sh "$MERV_BASE/functions/sync_nodes.sh" --settings-only
}

reconcile_run_wait() {
    _sr_expected="$1"
    _sr_token="$2"
    merv_settings_reconcile_id_valid "$_sr_expected" || return 2
    [ -n "${LIB_ACTION_ACK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_action_ack.sh" || return 75
    action_ack_token_valid "$_sr_token" || return 2
    # This lease coalesces wakes. It authorizes no settings or NODE mutation.
    _sr_lock="$LOCKDIR/settings-auto.$_sr_expected.lock"
    merv_owner_lock_acquire "$_sr_lock" 0 0 settings-auto || return 75
    _sr_nonce="$MERV_LOCK_NONCE"
    trap 'merv_owner_lock_release "$_sr_lock" "$_sr_nonce" >/dev/null 2>&1 || :' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    _sr_started=$(date +%s 2>/dev/null) || return 75
    merv_settings_reconcile_uint_valid "$_sr_started" 2147483347 || return 75
    _sr_deadline=$((_sr_started + 300))
    _sr_recheck_seconds=10
    _sr_message="Automatic settings synchronization remains queued for periodic retry."
    while :; do
        merv_settings_reconcile_due "$_sr_expected"
        case "$?" in
            0)
                merv_update_mutation_blocked && return 75
                MERV_SETTINGS_AUTO_EXPECT="$_sr_expected" MERV_SETTINGS_AUTO_TOKEN="$_sr_token" \
                    sh "$MERV_BASE/functions/service-event-handler.sh" syncsettings_vlanmgr
                # 76 is private dispatcher proof of busy admission or reaped
                # deferral. No generic nonzero exit is safe to retry.
                case "$?" in
                    0) return 0 ;;
                    76) ;;
                    *)
                        # A side-copy failure may leave a valid per-token
                        # receipt. Only fill a missing result after dispatch exits.
                        if [ ! -e "$ACTION_ACK_DIR/$_sr_token.json" ]; then
                            action_ack_error "$_sr_token" syncsettings_vlanmgr \
                                '{"sync_outcome":"unconfirmed","verified_generation":0}' \
                                "Router synchronization settlement could not be confirmed." '[]' || :
                        fi
                        return 75
                        ;;
                esac
                ;;
            2) ;;
            *) _sr_message="Automatic synchronization is no longer eligible for this Save."; break ;;
        esac
        _sr_now=$(date +%s 2>/dev/null) || return 75
        merv_settings_reconcile_uint_valid "$_sr_now" || return 75
        [ "$_sr_now" -ge "$_sr_started" ] && [ "$_sr_now" -lt "$_sr_deadline" ] || break
        _sr_wait=$((_sr_deadline - _sr_now))
        [ "$_sr_wait" -le "$_sr_recheck_seconds" ] || _sr_wait="$_sr_recheck_seconds"
        sleep "$_sr_wait" || return 75
        _sr_now=$(date +%s 2>/dev/null) || return 75
        merv_settings_reconcile_uint_valid "$_sr_now" || return 75
        [ "$_sr_now" -ge "$_sr_started" ] && [ "$_sr_now" -lt "$_sr_deadline" ] || break
    done
    action_ack_partial "$_sr_token" syncsettings_vlanmgr '{"sync_outcome":"deferred","verified_generation":0}' "$_sr_message" '[]'
}

# Every wake is independent of the action or Heal process that launched it.
unset MERV_ACTION_LOCK_PARENT_HELD MERV_ACTION_LOCK_PARENT_PID \
    MERV_ACTION_LOCK_PARENT_START MERV_ACTION_LOCK_PARENT_NONCE \
    MERV_PROGRESS_TOKEN MERV_ACTION_ACK_STAGE MERV_SETTINGS_AUTO_TOKEN \
    MERV_SYNC_TRUST_RESUME MERV_SYNC_PROGRESS_ACTION

case "${1:-due}" in
    due) reconcile_due ;;
    run) reconcile_run "${2:-}" ;;
    run-wait) reconcile_run_wait "${2:-}" "${3:-}" ;;
    *) exit 2 ;;
esac

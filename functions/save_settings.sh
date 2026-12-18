#!/bin/sh
#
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
#               - File: save_settings.sh || version="0.63"                     #
# ============================================================================ #
# - Purpose:    Save current vlanmgr_* settings from custom_settings.txt into  #
#               settings.json (persistent storage) and public settings.json.   #
#               Also ensures custom_settings.txt has correct header line.      #
# ============================================================================ #
#                                                                              #
# ================================================== MerVLAN environment setup #
: "${MERV_BASE:=/jffs/addons/mervlan}"
: "${MERV_STATE_ROOT:=/jffs/addons/mervlan_state}"
if { [ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -z "${LOG_SETTINGS_LOADED:-}" ]; } || \
   { [ -z "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ]; }; then
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_JSON_LOADED
fi
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_JSON_LOADED:-}" ] || . "$MERV_BASE/settings/lib_json.sh"
[ -n "${LIB_IDENTITY_LOADED:-}" ] || . "$MERV_BASE/settings/lib_identity.sh" 2>/dev/null || exit 1
[ -n "${LIB_SSH_LOADED:-}" ] || . "$MERV_BASE/settings/lib_ssh.sh" 2>/dev/null || :
[ -n "${LIB_ACTION_ACK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_action_ack.sh" 2>/dev/null || :
[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" 2>/dev/null || :
if [ -f "$MERV_BASE/settings/lib_settings_reconcile.sh" ]; then
    . "$MERV_BASE/settings/lib_settings_reconcile.sh" 2>/dev/null || exit 75
fi
if [ -f "$MERV_BASE/settings/lib_update_state.sh" ]; then
    . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || exit 75
fi
if type merv_update_mutation_blocked >/dev/null 2>&1 && merv_update_mutation_blocked; then
    error -c vlan "save_settings.sh: Update maintenance is active; refusing a concurrent settings mutation"
    exit 75
fi
merv_action_progress_init() { :; }
merv_action_progress_complete() { :; }
if [ -f "$MERV_BASE/settings/lib_action_progress.sh" ]; then
    . "$MERV_BASE/settings/lib_action_progress.sh" 2>/dev/null || :
fi
merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "save_vlanmgr" "Save Settings" \
    "Saving settings..."
_save_candidate_dir=""
_save_candidate=""
_save_batch=""
_save_local_committed=0
_save_action_lock_trap_installed=0
_save_pending_direct_ack=0
_save_pending_direct_ack_fn=""
_save_pending_direct_ack_result=""
_save_pending_direct_ack_msg=""
_save_pending_direct_ack_warn=""
_save_pending_direct_prog_fn=""
_save_pending_direct_prog_msg=""
_save_cleanup_candidate() {
    [ -n "${_save_batch:-}" ] && rm -f "${_save_batch}" 2>/dev/null || :
    [ -n "${_save_candidate:-}" ] && rm -f "${_save_candidate}" 2>/dev/null || :
    [ -n "${_save_candidate_dir:-}" ] && rmdir "${_save_candidate_dir}" 2>/dev/null || :
}
_save_signal_handling=0
_save_handle_signal() {
    _save_signal_status="$1"
    [ "${_save_signal_handling:-0}" -eq 0 ] || exit "$_save_signal_status"
    _save_signal_handling=1
    trap - INT TERM
    if type merv_action_progress_fail >/dev/null 2>&1; then
        merv_action_progress_fail "Settings save interrupted; no success result was published"
    fi
    printf '%s\n' "[WARN] save-settings interrupted (rc=$_save_signal_status); stopping before normal completion" >&2
    exit "$_save_signal_status"
}
trap '_save_handle_signal 130' INT
trap '_save_handle_signal 143' TERM
if [ -f "$MERV_BASE/settings/lib_action_lock.sh" ]; then
    . "$MERV_BASE/settings/lib_action_lock.sh" 2>/dev/null || exit 1
    _save_action_lock_path="${MERV_ACTION_LOCK_PATH:-${LOCKDIR:-/tmp/mervlan_tmp/locks}/mervlan_action.lock}"
    merv_action_lock_enter "$_save_action_lock_path"
    _save_action_lock_rc=$?
    if [ "$_save_action_lock_rc" -ne 0 ]; then
        _save_lock_message="The settings save could not start because its action lock could not be acquired."
        if [ "$_save_action_lock_rc" -eq 3 ]; then
            _save_lock_message="Another configuration action is already running; the settings save was not started."
        fi
        merv_action_progress_fail "$_save_lock_message"
        if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_lock_failure >/dev/null 2>&1; then
            action_ack_lock_failure "$MERV_PROGRESS_TOKEN" save_vlanmgr "$_save_action_lock_rc" global >/dev/null 2>&1 || :
        fi
        exit 75
    fi
    _save_action_lock_mode="${MERV_ACTION_LOCK_MODE:-none}"
    _save_action_lock_nonce="$MERV_ACTION_LOCK_NONCE"; _save_action_lock_start="$MERV_ACTION_LOCK_START"
    _save_release_lock() {
        _save_exit_rc=$?
        _save_cleanup_failed=0
        if ! merv_action_lock_leave "$_save_action_lock_path" "$_save_action_lock_nonce" "$_save_action_lock_start" "$_save_action_lock_mode" >/dev/null 2>&1; then
            _save_cleanup_failed=1
            printf '%s\n' "[ERROR] save-settings action-lock cleanup failed; lock retained for recovery" >&2
            if [ "$_save_exit_rc" -eq 0 ]; then
                if [ "${_save_local_committed:-0}" -eq 1 ]; then
                    merv_action_progress_fail "Settings were saved, but action-lock cleanup failed; recovery is required."
                    if [ "${MERV_ACTION_ACK_STAGE:-0}" != "1" ] &&
                       [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_error >/dev/null 2>&1; then
                        action_ack_error "$MERV_PROGRESS_TOKEN" save_vlanmgr \
                            "{\"local_saved\":\"1\",\"node_sync\":\"${_save_node_sync_status:-unknown}\"}" \
                            "Settings were saved, but backend action-lock cleanup failed; recovery is required." \
                            '["action-lock-cleanup-failed"]' action-lock-cleanup-failed >/dev/null 2>&1 || :
                    fi
                else
                    merv_action_progress_fail "Settings save cleanup failed; recovery is required."
                fi
                _save_exit_rc=75
            fi
        fi
        _save_cleanup_candidate
        if [ "$_save_cleanup_failed" -eq 0 ] && [ "$_save_exit_rc" -eq 0 ] && [ "${_save_pending_direct_ack:-0}" -eq 1 ]; then
            if [ -n "${_save_pending_direct_ack_fn:-}" ]; then
                "$_save_pending_direct_ack_fn" "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
                    "$_save_pending_direct_ack_result" \
                    "$_save_pending_direct_ack_msg" \
                    "$_save_pending_direct_ack_warn" >/dev/null 2>&1 || :
            fi
            if [ -n "${_save_pending_direct_prog_fn:-}" ]; then
                "$_save_pending_direct_prog_fn" "$_save_pending_direct_prog_msg"
            fi
        fi
        return "$_save_exit_rc"
    }
    _save_action_lock_trap_installed=1
    trap '_save_release_lock; _save_exit_final=$?; trap - EXIT; exit "$_save_exit_final"' EXIT
    if ! merv_action_lock_export_child_context; then
        merv_action_progress_fail "The settings save could not export action-lock context."
        if [ "${MERV_ACTION_ACK_STAGE:-0}" != "1" ] &&
           [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_error >/dev/null 2>&1; then
            action_ack_error "$MERV_PROGRESS_TOKEN" save_vlanmgr \
                '{"local_saved":"0","node_sync":"skipped"}' \
                "The settings save could not export action-lock context." \
                '["action-lock-export-failed"]' action-lock-export-failed >/dev/null 2>&1 || :
        fi
        exit 75
    fi
fi
# =========================================== End of MerVLAN environment setup #
# ============================================================================ #
#                                    HELPERS                                   #
# Utility functions for managing custom_settings.txt and ensuring correct      #
# header lines before JSON conversion. These helpers ensure the file is in     #
# a consistent state before we begin extracting and converting settings.       #
# ============================================================================ #

# ============================================================================ #
# ensure_custom_settings_header                                                #
# Verify and update the first line of custom_settings_file with the version    #
# from changelog. Creates file if missing, replaces old header if present.     #
# ============================================================================ #
ensure_custom_settings_header() {
    # custom_settings.txt is an external Merlin-owned transport file.  It is
    # never rewritten by MerVLAN; the locked ledger capture below is the only
    # durable fallback copy.
    [ -f "${CUSTOM_SETTINGS_FILE}" ] || return 1
    return 0
}

# ============================================================================ #
# sort_vlanmgr_block_in_custom_settings                                        #
# Sort only lines starting with "vlanmgr_" alphabetically, directly in        #
# custom_settings.txt.                                                        #
#                                                                             #
# Guarantees:                                                                 #
# - First line (header) preserved as-is (already ensured by                   #
#   ensure_custom_settings_header).                                           #
# - Only lines that START with "vlanmgr_" are reordered.                      #
# - All other lines are kept byte-for-byte and in their original order.       #
# - No third-party or user lines are modified or deleted.                     #
# ============================================================================ #
sort_vlanmgr_block_in_custom_settings() {
    # If file doesn't exist, nothing to do
    [ -f "${CUSTOM_SETTINGS_FILE}" ] || return 0
    return 0

    : <<'MERV_LEGACY_NOOP'
        tail -n +2 "${CUSTOM_SETTINGS_FILE}" 2>/dev/null | while IFS= read -r line; do
            case "${line}" in
                vlanmgr_*) : ;;          # our keys → already re-emitted sorted above
                *) printf '%s\n' "$line" ;;
            esac
        done
    :

    :
MERV_LEGACY_NOOP
}

# ============================================================================ #
#                               INITIALIZATION                                 #
# Create required directories, prepare temporary files, and validate the       #
# custom_settings_file before processing. This ensures all paths are ready     #
# and the file structure is correct for the conversion pipeline.               #
# ============================================================================ #

info -c vlan "save_settings.sh: start"

# Detect ETH port capacity from Hardware section if not already set
if [ -z "${MAX_ETH_PORTS:-}" ]; then
    if [ -f "$HW_SETTINGS_FILE" ]; then
        MAX_ETH_PORTS="$(json_get_hw_int "MAX_ETH_PORTS" "" "$HW_SETTINGS_FILE" 2>/dev/null)"
    fi
fi

# Detect TRUNK port capacity (mirrors ETH/LAN unless overridden)
if [ -z "${MAX_TRUNK_PORTS:-}" ]; then
    if [ -n "${MAX_ETH_PORTS:-}" ]; then
        MAX_TRUNK_PORTS="$MAX_ETH_PORTS"
    else
        MAX_TRUNK_PORTS=8
    fi
fi

# Clamp to supported range (1-8)
case "$MAX_TRUNK_PORTS" in
    ''|*[!0-9]*) MAX_TRUNK_PORTS=8 ;;
esac
[ "$MAX_TRUNK_PORTS" -lt 1 ] && MAX_TRUNK_PORTS=1
[ "$MAX_TRUNK_PORTS" -gt 8 ] && MAX_TRUNK_PORTS=8

info -c vlan "save_settings.sh: MAX_ETH_PORTS=${MAX_ETH_PORTS:-unset}, MAX_TRUNK_PORTS=$MAX_TRUNK_PORTS"

# Create settings directory; abort if it fails
mkdir -p "${SETTINGSDIR}" || {
    error -c vlan "save_settings.sh: ERROR can't mkdir ${SETTINGSDIR}"
    exit 1
}

# Create results directory for temporary files; abort if it fails
mkdir -p "${RESULTDIR}" || {
    error -c vlan "save_settings.sh: ERROR can't mkdir ${RESULTDIR}"
    exit 1
}

# Initialize temporary file paths with PID suffix to avoid collisions on concurrent runs
TMP_KV="${RESULTDIR}/vlanmgr_kv.$$"
TMP_SORTED="${RESULTDIR}/vlanmgr_sorted.$$"
TMP_JSON="${RESULTDIR}/vlanmgr_json.$$"

# Claim a nonce-bearing same-directory staging namespace atomically.  The
# process nonce is required; PID alone is not sufficient for collision safety
# after a fast restart or PID reuse.
if ! merv_identity_nonce_next 2>/dev/null || [ -z "${MERV_IDENTITY_NONCE:-}" ]; then
    error -c vlan "save_settings.sh: could not create a unique settings transaction identity"
    exit 1
fi
_save_candidate_dir="${SETTINGSDIR}/.settings.json.save.${MERV_IDENTITY_NONCE}"
if ! ( umask 077; mkdir "${_save_candidate_dir}" 2>/dev/null ); then
    error -c vlan "save_settings.sh: settings transaction namespace is already claimed"
    exit 1
fi
_save_candidate="${_save_candidate_dir}/candidate.json"

_save_payload_abort() {
    error -c vlan "$1"
    rm -f "${TMP_KV:-}" "${TMP_SORTED:-}" "${TMP_JSON:-}" "${TMP_OVERRIDE:-}" "${TMP_CLIENTMETA:-}" "${TMP_NORMAL:-}" "${_tmp_kv_filtered:-}" "${_save_batch:-}" "${_save_candidate:-}"
    exit 1
}

# Truncate temporary files to empty state (use printf, not special builtin ':',
# so a redirection failure runs _save_payload_abort in POSIX shells like dash).
{ printf '' > "${TMP_KV}" && printf '' > "${TMP_SORTED}" && printf '' > "${TMP_JSON}"; } 2>/dev/null ||
    _save_payload_abort "save_settings.sh: failed to initialize temporary payload files"

# Every setter below targets this same-filesystem candidate.  The
# authoritative settings file is not touched until the single final rename
# after all setters and validation have succeeded.
if [ -e "${SETTINGS_FILE}" ]; then
    [ -f "${SETTINGS_FILE}" ] || {
        error -c vlan "save_settings.sh: authoritative settings path is not a regular file"
        exit 1
    }
    cp -p "${SETTINGS_FILE}" "${_save_candidate}" 2>/dev/null || {
        error -c vlan "save_settings.sh: failed to stage authoritative settings"
        rm -f "${_save_candidate}"
        exit 1
    }
else
    printf '{\n}\n' > "${_save_candidate}" || {
        error -c vlan "save_settings.sh: failed to create staged settings"
        rm -f "${_save_candidate}"
        exit 1
    }
fi
chmod 600 "${_save_candidate}" 2>/dev/null || {
    error -c vlan "save_settings.sh: failed to set staged settings mode"
    rm -f "${_save_candidate}"
    exit 1
}
json_validate_file "${_save_candidate}" 2>/dev/null || {
    error -c vlan "save_settings.sh: authoritative settings are invalid; refusing mutation"
    rm -f "${_save_candidate}"
    exit 1
}

# Locked legacy fallback ledger.  Capture the external transport exactly once
# before parsing it; no MerVLAN code rewrites or sorts the Merlin-owned file.
if [ ! -f "${CUSTOM_SETTINGS_FILE}" ]; then
    error -c vlan "save_settings.sh: external custom settings transport is unavailable"
    rm -f "${_save_candidate}" 2>/dev/null
    exit 1
fi
mkdir -p "${MERV_STATE_ROOT}/ledgers" 2>/dev/null || { rm -f "${_save_candidate}" 2>/dev/null; exit 1; }
_save_ledger_tmp="${MERV_STATE_ROOT}/ledgers/custom_settings.$$"
( umask 077; cp "${CUSTOM_SETTINGS_FILE}" "$_save_ledger_tmp" ) 2>/dev/null || { rm -f "$_save_ledger_tmp" "${_save_candidate}" 2>/dev/null; exit 1; }
chmod 600 "$_save_ledger_tmp" 2>/dev/null || { rm -f "$_save_ledger_tmp" "${_save_candidate}" 2>/dev/null; exit 1; }
mv -f "$_save_ledger_tmp" "${MERV_STATE_ROOT}/ledgers/custom_settings.latest" 2>/dev/null || { rm -f "$_save_ledger_tmp" "${_save_candidate}" 2>/dev/null; exit 1; }

# Ensure custom_settings_file has correct version header
ensure_custom_settings_header

# Sort only our vlanmgr_* block inside custom_settings.txt
sort_vlanmgr_block_in_custom_settings

# Abort if custom_settings_file still doesn't exist after header ensure
if [ ! -f "${CUSTOM_SETTINGS_FILE}" ]; then
    error -c vlan "save_settings.sh: ${CUSTOM_SETTINGS_FILE} not found even after ensure_custom_settings_header, abort"
    rm -f "${_save_candidate}" 2>/dev/null
    exit 1
fi

# ============================================================================ #
# STEP 1: Extract vlanmgr_* keys, SAVE_SCOPE, strip transport metadata,        #
# filter by scope, and sort once into TMP_SORTED.                              #
# ============================================================================ #

SAVE_SCOPE=$(awk -v out="${TMP_KV}" '
    /^vlanmgr_/ {
        sp = index($0, " ")
        if (sp > 0) {
            key = substr($0, 9, sp - 9)
            val = substr($0, sp + 1)
        } else {
            key = substr($0, 9)
            val = ""
        }
        if (key == "SAVE_SCOPE") {
            if (!scope_seen) { scope = val; scope_seen = 1 }
            next
        }
        if (key == "progress_token" || key == "action_request_token" || key ~ /^sshtrust_[A-Za-z0-9_]*$/) {
            next
        }
        # Keep a tab-padded interval invalid after the shell splits the staged TSV.
        if (key == "HEAL_CRON_MINUTES" && val ~ /\t/) val = ""
        printf "%s\t%s\n", key, val > out
        wrote = 1
    }
    END {
        if (wrote && close(out) != 0) exit 1
        if (scope_seen) print scope
    }
' "${CUSTOM_SETTINGS_FILE}") ||
    _save_payload_abort "save_settings.sh: failed to extract payload from ${CUSTOM_SETTINGS_FILE}"
case "$SAVE_SCOPE" in
    normal|wan_native|override|clientmeta|full) :;;
    *) SAVE_SCOPE="full" ;; # backward-compatible: old UI sends no SAVE_SCOPE
esac
info -c vlan "save_settings.sh: SAVE_SCOPE=$SAVE_SCOPE"

# ============================================================================ #
# STEP 1.6 / STEP 2: Scope filter and sort once                                #
# Keep only the keys relevant to this save scope so stale vlanmgr_* lines in   #
# custom_settings.txt cannot bleed into another section on scoped saves.       #
# Check filter and sort status separately (POSIX sh has no pipefail).          #
# ============================================================================ #
_tmp_kv_filtered="${TMP_KV}.filtered.${MERV_IDENTITY_NONCE}"
case "$SAVE_SCOPE" in
    normal)
        # Keep VLAN/node/SSID/trunk/general keys; drop OVERRIDE_* and ClientMeta.
        awk -F'\t' '
            $1 !~ /^OVERRIDE_/ &&
            $1 != "MAC_SHIELD_OVERRIDES" &&
            $1 != "CLIENT_NAME_OVERRIDES" { print }
        ' "${TMP_KV}" > "${_tmp_kv_filtered}" ||
            _save_payload_abort "save_settings.sh: failed to filter normal payload"
        ;;
    wan_native)
        # Narrow supported transport-endpoint save used by controlled WAN
        # transitions. It cannot synthesize absent trunk/SSID keys or trigger
        # node sync from a partial payload.
        awk -F'\t' '$1 ~ /^WAN_NATIVE_(MAIN|NODE([1-9]|10))$/ || $1 == "MAIN_WAN_NATIVE_IP" || $1 == "MAIN_ASUS_IP" || $1 == "PERSISTENT_DEBUG_LOGGING" { print }' \
            "${TMP_KV}" > "${_tmp_kv_filtered}" ||
            _save_payload_abort "save_settings.sh: failed to filter wan_native payload"
        ;;
    override)
        # Keep only OVERRIDE_* keys.
        awk -F'\t' '$1 ~ /^OVERRIDE_/ { print }' "${TMP_KV}" > "${_tmp_kv_filtered}" ||
            _save_payload_abort "save_settings.sh: failed to filter override payload"
        ;;
    clientmeta)
        # Keep only ClientMeta keys.
        awk -F'\t' '$1 == "MAC_SHIELD_OVERRIDES" || $1 == "CLIENT_NAME_OVERRIDES" { print }' \
            "${TMP_KV}" > "${_tmp_kv_filtered}" ||
            _save_payload_abort "save_settings.sh: failed to filter clientmeta payload"
        ;;
    full)
        cp "${TMP_KV}" "${_tmp_kv_filtered}" ||
            _save_payload_abort "save_settings.sh: failed to stage full payload for sorting"
        ;;
esac
sort -k1,1 "${_tmp_kv_filtered}" > "${TMP_SORTED}" ||
    _save_payload_abort "save_settings.sh: failed to sort filtered payload"
rm -f "${_tmp_kv_filtered}"

# Capture the node-relevant settings state before this save mutates the
# persistent file. The digest deliberately ignores main-router/WebUI-only
# settings so changing only those values does not cause an unnecessary node
# settings transfer. Missing/unavailable state remains conservative: it will
# require synchronization after the save.
_save_node_sync_before_digest=""
case "$SAVE_SCOPE" in
    normal|full|override)
        if [ -f "${SETTINGS_FILE}" ]; then
            _save_node_sync_before_digest=$(merv_settings_node_sync_digest "${SETTINGS_FILE}" 2>/dev/null) ||
                _save_node_sync_before_digest="unavailable"
            _save_auto_sync_before=$(json_get_flag "AUTO_SYNC_SETTINGS" "0" "${SETTINGS_FILE}" 2>/dev/null)
        else
            _save_node_sync_before_digest="missing"
            _save_auto_sync_before="0"
        fi
        ;;
esac

# ============================================================================ #
# STEP 2.5: Enforce ETHn_VLAN / trunkn safety                                  #
# Prevents a port from being both an access VLAN and a trunk simultaneously.    #
# ============================================================================ #
enforce_trunk_eth_exclusivity() {
    local TMP_FINAL idx val tmp_idx CONFIG_MAX_TRUNK_PORTS
    local TRUNK1 TRUNK2 TRUNK3 TRUNK4 TRUNK5 TRUNK6 TRUNK7 TRUNK8
    local ETH1 ETH2 ETH3 ETH4 ETH5 ETH6 ETH7 ETH8
    local TRUNK1_FINAL TRUNK2_FINAL TRUNK3_FINAL TRUNK4_FINAL TRUNK5_FINAL TRUNK6_FINAL TRUNK7_FINAL TRUNK8_FINAL
    local ETH1_FINAL ETH2_FINAL ETH3_FINAL ETH4_FINAL ETH5_FINAL ETH6_FINAL ETH7_FINAL ETH8_FINAL
    local FORCE_ETH1 FORCE_ETH2 FORCE_ETH3 FORCE_ETH4 FORCE_ETH5 FORCE_ETH6 FORCE_ETH7 FORCE_ETH8
    local FORCE_TRUNK1 FORCE_TRUNK2 FORCE_TRUNK3 FORCE_TRUNK4 FORCE_TRUNK5 FORCE_TRUNK6 FORCE_TRUNK7 FORCE_TRUNK8

    TMP_FINAL="${RESULTDIR}/vlanmgr_final.$$"
    CONFIG_MAX_TRUNK_PORTS=0

    TRUNK1=0; TRUNK2=0; TRUNK3=0; TRUNK4=0
    TRUNK5=0; TRUNK6=0; TRUNK7=0; TRUNK8=0
    ETH1=""; ETH2=""; ETH3=""; ETH4=""
    ETH5=""; ETH6=""; ETH7=""; ETH8=""

    _save_tab=$(printf '\t')
    while IFS="$_save_tab" read -r key val; do
        case "$key" in
            TRUNK1|trunk1) TRUNK1="$val" ;;
            TRUNK2|trunk2) TRUNK2="$val" ;;
            TRUNK3|trunk3) TRUNK3="$val" ;;
            TRUNK4|trunk4) TRUNK4="$val" ;;
            TRUNK5|trunk5) TRUNK5="$val" ;;
            TRUNK6|trunk6) TRUNK6="$val" ;;
            TRUNK7|trunk7) TRUNK7="$val" ;;
            TRUNK8|trunk8) TRUNK8="$val" ;;
            TAGGED_TRUNK[1-8])
                tmp_idx="${key#TAGGED_TRUNK}"
                case "$tmp_idx" in
                    ''|*[!0-9]*) : ;;
                    *)
                        if [ "$tmp_idx" -gt "$CONFIG_MAX_TRUNK_PORTS" ]; then
                            CONFIG_MAX_TRUNK_PORTS="$tmp_idx"
                        fi
                        ;;
                esac
                ;;
            UNTAGGED_TRUNK[1-8])
                tmp_idx="${key#UNTAGGED_TRUNK}"
                case "$tmp_idx" in
                    ''|*[!0-9]*) : ;;
                    *)
                        if [ "$tmp_idx" -gt "$CONFIG_MAX_TRUNK_PORTS" ]; then
                            CONFIG_MAX_TRUNK_PORTS="$tmp_idx"
                        fi
                        ;;
                esac
                ;;
            ETH1_VLAN) ETH1="$val" ;;
            ETH2_VLAN) ETH2="$val" ;;
            ETH3_VLAN) ETH3="$val" ;;
            ETH4_VLAN) ETH4="$val" ;;
            ETH5_VLAN) ETH5="$val" ;;
            ETH6_VLAN) ETH6="$val" ;;
            ETH7_VLAN) ETH7="$val" ;;
            ETH8_VLAN) ETH8="$val" ;;
        esac
    done < "${TMP_SORTED}"

    if [ "$CONFIG_MAX_TRUNK_PORTS" -gt 0 ] && [ "$CONFIG_MAX_TRUNK_PORTS" -lt "$MAX_TRUNK_PORTS" ]; then
        info -c vlan "save_settings.sh: configured trunk keys cap MAX_TRUNK_PORTS to $CONFIG_MAX_TRUNK_PORTS"
        MAX_TRUNK_PORTS="$CONFIG_MAX_TRUNK_PORTS"
    fi

    TRUNK1_FINAL="$TRUNK1"; TRUNK2_FINAL="$TRUNK2"; TRUNK3_FINAL="$TRUNK3"; TRUNK4_FINAL="$TRUNK4"
    TRUNK5_FINAL="$TRUNK5"; TRUNK6_FINAL="$TRUNK6"; TRUNK7_FINAL="$TRUNK7"; TRUNK8_FINAL="$TRUNK8"
    ETH1_FINAL="$ETH1"; ETH2_FINAL="$ETH2"; ETH3_FINAL="$ETH3"; ETH4_FINAL="$ETH4"
    ETH5_FINAL="$ETH5"; ETH6_FINAL="$ETH6"; ETH7_FINAL="$ETH7"; ETH8_FINAL="$ETH8"

    FORCE_ETH1=0; FORCE_ETH2=0; FORCE_ETH3=0; FORCE_ETH4=0
    FORCE_ETH5=0; FORCE_ETH6=0; FORCE_ETH7=0; FORCE_ETH8=0
    FORCE_TRUNK1=0; FORCE_TRUNK2=0; FORCE_TRUNK3=0; FORCE_TRUNK4=0
    FORCE_TRUNK5=0; FORCE_TRUNK6=0; FORCE_TRUNK7=0; FORCE_TRUNK8=0

    if [ "$TRUNK1" = "1" ]; then
        if [ -n "$ETH1" ] && [ "$ETH1" != "none" ]; then
            ETH1_FINAL="none"
            FORCE_ETH1=1
        fi
    else
        if [ -n "$ETH1" ] && [ "$ETH1" != "none" ]; then
            if [ "$TRUNK1" != "0" ]; then
                FORCE_TRUNK1=1
            fi
            TRUNK1_FINAL="0"
        fi
    fi

    if [ "$TRUNK2" = "1" ]; then
        if [ -n "$ETH2" ] && [ "$ETH2" != "none" ]; then
            ETH2_FINAL="none"
            FORCE_ETH2=1
        fi
    else
        if [ -n "$ETH2" ] && [ "$ETH2" != "none" ]; then
            if [ "$TRUNK2" != "0" ]; then
                FORCE_TRUNK2=1
            fi
            TRUNK2_FINAL="0"
        fi
    fi

    if [ "$TRUNK3" = "1" ]; then
        if [ -n "$ETH3" ] && [ "$ETH3" != "none" ]; then
            ETH3_FINAL="none"
            FORCE_ETH3=1
        fi
    else
        if [ -n "$ETH3" ] && [ "$ETH3" != "none" ]; then
            if [ "$TRUNK3" != "0" ]; then
                FORCE_TRUNK3=1
            fi
            TRUNK3_FINAL="0"
        fi
    fi

    if [ "$TRUNK4" = "1" ]; then
        if [ -n "$ETH4" ] && [ "$ETH4" != "none" ]; then
            ETH4_FINAL="none"
            FORCE_ETH4=1
        fi
    else
        if [ -n "$ETH4" ] && [ "$ETH4" != "none" ]; then
            if [ "$TRUNK4" != "0" ]; then
                FORCE_TRUNK4=1
            fi
            TRUNK4_FINAL="0"
        fi
    fi

    if [ "$TRUNK5" = "1" ]; then
        if [ -n "$ETH5" ] && [ "$ETH5" != "none" ]; then
            ETH5_FINAL="none"
            FORCE_ETH5=1
        fi
    else
        if [ -n "$ETH5" ] && [ "$ETH5" != "none" ]; then
            if [ "$TRUNK5" != "0" ]; then
                FORCE_TRUNK5=1
            fi
            TRUNK5_FINAL="0"
        fi
    fi

    if [ "$TRUNK6" = "1" ]; then
        if [ -n "$ETH6" ] && [ "$ETH6" != "none" ]; then
            ETH6_FINAL="none"
            FORCE_ETH6=1
        fi
    else
        if [ -n "$ETH6" ] && [ "$ETH6" != "none" ]; then
            if [ "$TRUNK6" != "0" ]; then
                FORCE_TRUNK6=1
            fi
            TRUNK6_FINAL="0"
        fi
    fi

    if [ "$TRUNK7" = "1" ]; then
        if [ -n "$ETH7" ] && [ "$ETH7" != "none" ]; then
            ETH7_FINAL="none"
            FORCE_ETH7=1
        fi
    else
        if [ -n "$ETH7" ] && [ "$ETH7" != "none" ]; then
            if [ "$TRUNK7" != "0" ]; then
                FORCE_TRUNK7=1
            fi
            TRUNK7_FINAL="0"
        fi
    fi

    if [ "$TRUNK8" = "1" ]; then
        if [ -n "$ETH8" ] && [ "$ETH8" != "none" ]; then
            ETH8_FINAL="none"
            FORCE_ETH8=1
        fi
    else
        if [ -n "$ETH8" ] && [ "$ETH8" != "none" ]; then
            if [ "$TRUNK8" != "0" ]; then
                FORCE_TRUNK8=1
            fi
            TRUNK8_FINAL="0"
        fi
    fi

    if [ "$FORCE_ETH1" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk1=1, forcing ETH1_VLAN=none"
    fi
    if [ "$FORCE_ETH2" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk2=1, forcing ETH2_VLAN=none"
    fi
    if [ "$FORCE_ETH3" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk3=1, forcing ETH3_VLAN=none"
    fi
    if [ "$FORCE_ETH4" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk4=1, forcing ETH4_VLAN=none"
    fi
    if [ "$FORCE_ETH5" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk5=1, forcing ETH5_VLAN=none"
    fi
    if [ "$FORCE_ETH6" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk6=1, forcing ETH6_VLAN=none"
    fi
    if [ "$FORCE_ETH7" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk7=1, forcing ETH7_VLAN=none"
    fi
    if [ "$FORCE_ETH8" -eq 1 ]; then
        info -c vlan "save_settings.sh: trunk8=1, forcing ETH8_VLAN=none"
    fi

    if [ "$FORCE_TRUNK1" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH1_VLAN!=none, forcing trunk1=0"
    fi
    if [ "$FORCE_TRUNK2" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH2_VLAN!=none, forcing trunk2=0"
    fi
    if [ "$FORCE_TRUNK3" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH3_VLAN!=none, forcing trunk3=0"
    fi
    if [ "$FORCE_TRUNK4" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH4_VLAN!=none, forcing trunk4=0"
    fi
    if [ "$FORCE_TRUNK5" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH5_VLAN!=none, forcing trunk5=0"
    fi
    if [ "$FORCE_TRUNK6" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH6_VLAN!=none, forcing trunk6=0"
    fi
    if [ "$FORCE_TRUNK7" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH7_VLAN!=none, forcing trunk7=0"
    fi
    if [ "$FORCE_TRUNK8" -eq 1 ]; then
        info -c vlan "save_settings.sh: ETH8_VLAN!=none, forcing trunk8=0"
    fi

    _save_eth_rc=0
    {
        while IFS="$_save_tab" read -r key val; do
            case "$key" in
                ETH1_VLAN) val="$ETH1_FINAL" ;;
                ETH2_VLAN) val="$ETH2_FINAL" ;;
                ETH3_VLAN) val="$ETH3_FINAL" ;;
                ETH4_VLAN) val="$ETH4_FINAL" ;;
                ETH5_VLAN) val="$ETH5_FINAL" ;;
                ETH6_VLAN) val="$ETH6_FINAL" ;;
                ETH7_VLAN) val="$ETH7_FINAL" ;;
                ETH8_VLAN) val="$ETH8_FINAL" ;;
                TRUNK1|trunk1) continue ;;
                TRUNK2|trunk2) continue ;;
                TRUNK3|trunk3) continue ;;
                TRUNK4|trunk4) continue ;;
                TRUNK5|trunk5) continue ;;
                TRUNK6|trunk6) continue ;;
                TRUNK7|trunk7) continue ;;
                TRUNK8|trunk8) continue ;;
            esac
            printf '%s\t%s\n' "$key" "$val" || { _save_eth_rc=1; break; }
        done < "${TMP_SORTED}"

        if [ "$_save_eth_rc" -eq 0 ]; then
            idx=1
            while [ "$idx" -le "$MAX_TRUNK_PORTS" ]; do
                case "$idx" in
                    1) val="$TRUNK1_FINAL" ;;
                    2) val="$TRUNK2_FINAL" ;;
                    3) val="$TRUNK3_FINAL" ;;
                    4) val="$TRUNK4_FINAL" ;;
                    5) val="$TRUNK5_FINAL" ;;
                    6) val="$TRUNK6_FINAL" ;;
                    7) val="$TRUNK7_FINAL" ;;
                    8) val="$TRUNK8_FINAL" ;;
                    *) val="0" ;;
                esac
                printf 'TRUNK%s\t%s\n' "$idx" "$val" || { _save_eth_rc=1; break; }
                idx=$((idx + 1))
            done
        fi
    } > "$TMP_FINAL" || _save_eth_rc=1

    if [ "$_save_eth_rc" -ne 0 ] || ! sort -k1,1 "$TMP_FINAL" > "${TMP_SORTED}"; then
        rm -f "$TMP_FINAL"
        return 1
    fi
    rm -f "$TMP_FINAL"
}

# Only meaningful for normal/full saves; override and clientmeta payloads
# contain no ETH*/TRUNK* keys so the enforcer would be a no-op and could
# synthesise unwanted defaults on a metadata-only save.
case "$SAVE_SCOPE" in
    normal|full) enforce_trunk_eth_exclusivity || _save_payload_abort "save_settings.sh: failed to enforce ETH/TRUNK exclusivity" ;;
    *) : ;; # skip for override / clientmeta
esac

# ============================================================================ #
# STEP 2.8: Separate Hardware_Override keys from normal flat keys              #
# Override keys use the flat convention OVERRIDE_<TARGET>_<FIELD> and must be  #
# written into the nested Hardware_Override section via json_set_section2_value#
# instead of flat json_set_flag. Split them into a separate file here.         #
#                                                                             #
# ClientMeta keys (MAC_SHIELD_OVERRIDES, CLIENT_NAME_OVERRIDES) are likewise  #
# routed into the nested "ClientMeta" section via json_set_section_value. This #
# avoids json_set_flag's flat-append path landing the key inside an unrelated #
# nested object on installs where the section is missing.                      #
# ============================================================================ #

TMP_OVERRIDE="${RESULTDIR}/vlanmgr_override.$$"
TMP_CLIENTMETA="${RESULTDIR}/vlanmgr_clientmeta.$$"
TMP_NORMAL="${RESULTDIR}/vlanmgr_normal.$$"
{ printf '' > "${TMP_OVERRIDE}" && printf '' > "${TMP_CLIENTMETA}" && printf '' > "${TMP_NORMAL}"; } 2>/dev/null ||
    _save_payload_abort "save_settings.sh: failed to initialize split payload files"

awk -F '\t' -v fo="${TMP_OVERRIDE}" -v fc="${TMP_CLIENTMETA}" -v fn="${TMP_NORMAL}" '
    $1 ~ /^OVERRIDE_/ { print > fo; wo = 1; next }
    $1 == "MAC_SHIELD_OVERRIDES" || $1 == "CLIENT_NAME_OVERRIDES" { print > fc; wc = 1; next }
    { print > fn; wn = 1 }
    END {
        if ((wo && close(fo) != 0) || (wc && close(fc) != 0) || (wn && close(fn) != 0)) exit 1
    }
' "${TMP_SORTED}" ||
    _save_payload_abort "save_settings.sh: failed to split payload by section"

# Replace TMP_SORTED with normal-only keys for staged batch assembly
mv "${TMP_NORMAL}" "${TMP_SORTED}" ||
    _save_payload_abort "save_settings.sh: failed to replace sorted normal payload"

# Structured settings keep General-owned keys inside the General object.  The
# generic flat merge can update an existing nested key, but would append a
# missing key at the document root.  Seed these newer General settings in the
# correct section first so older installations migrate without losing shape.
save_candidate_is_empty_object() {
    awk '
        {
            line=$0
            gsub(/[[:space:]]/, "", line)
            if (line == "{") open_seen=1
            else if (line == "}") close_seen=1
            else if (line == "{}") { open_seen=1; close_seen=1 }
            else if (line != "") invalid=1
        }
        END { exit !(open_seen && close_seen && !invalid) }
    ' "${_save_candidate}" 2>/dev/null
}

seed_general_section_if_missing() {
    local _sg_refresh
    if grep -q '"General"[[:space:]]*:' "${_save_candidate}" 2>/dev/null; then
        return 0
    fi
    _sg_seed_tmp="${_save_candidate}.generalseed.${MERV_IDENTITY_NONCE}"
    if save_candidate_is_empty_object; then
        if printf '%s\n' \
            '{' \
            '  "General": {' \
            '    "_description": "Global addon flags and behavior toggles",' \
            '    "AUTO_SYNC_SETTINGS": "1",' \
            '    "HTML_CLIENT_REFRESH_MINUTES": "0",' \
            '    "NODE_PARALLELISM": "2",' \
            '    "BOOT_RC_TIMEOUT": "45"' \
            '  }' \
            '}' > "${_sg_seed_tmp}" 2>/dev/null &&
           mv "${_sg_seed_tmp}" "${_save_candidate}" 2>/dev/null; then
            return 0
        fi
        rm -f "${_sg_seed_tmp}" 2>/dev/null
        return 1
    fi
    # Keep a saved interval when migrating a legacy flat settings file.
    _sg_refresh=$(json_get_scalar HTML_CLIENT_REFRESH_MINUTES "${_save_candidate}")
    case "$_sg_refresh" in ''|*[!0-9]*) _sg_refresh=0 ;; esac
    if awk -v refresh="$_sg_refresh" '
            BEGIN { seeded=0 }
            {
                if (!seeded && $0 ~ /^[[:space:]]*[{][[:space:]]*[}][[:space:]]*$/) {
                    print "{"
                    print "  \"General\": {"
                    print "    \"_description\": \"Global addon flags and behavior toggles\","
                    print "    \"AUTO_SYNC_SETTINGS\": \"1\","
                    print "    \"HTML_CLIENT_REFRESH_MINUTES\": \"" refresh "\","
                    print "    \"NODE_PARALLELISM\": \"2\","
                    print "    \"BOOT_RC_TIMEOUT\": \"45\""
                    print "  }"
                    print "}"
                    seeded=1
                    next
                }
                print
                if (!seeded && $0 ~ /^[[:space:]]*[{][[:space:]]*$/) {
                    print "  \"General\": {"
                    print "    \"_description\": \"Global addon flags and behavior toggles\","
                    print "    \"AUTO_SYNC_SETTINGS\": \"1\","
                    print "    \"HTML_CLIENT_REFRESH_MINUTES\": \"" refresh "\","
                    print "    \"NODE_PARALLELISM\": \"2\","
                    print "    \"BOOT_RC_TIMEOUT\": \"45\""
                    print "  },"
                    seeded=1
                }
            }
            END { if (!seeded) exit 1 }
        ' "${_save_candidate}" > "${_sg_seed_tmp}" 2>/dev/null && [ -s "${_sg_seed_tmp}" ] &&
        mv "${_sg_seed_tmp}" "${_save_candidate}" 2>/dev/null; then
        return 0
    fi
    rm -f "${_sg_seed_tmp}" 2>/dev/null
    return 1
}

is_general_setting_key() {
    case "${1:-}" in
        BOOT_ENABLED|PAUSE|ENABLE_STP|DRY_RUN|EXPERIMENTAL|ENABLE_NATIVE_SSID|AUTO_SYNC_SETTINGS|HTML_CLIENT_REFRESH_MINUTES|NODE_PARALLELISM|BOOT_RC_TIMEOUT|HEAL_CRON_MINUTES)
            return 0 ;;
        *) return 1 ;;
    esac
}

# Migration is independent of whether this particular scoped Save included the
# new control.  This prevents an existing sectioned installation from retaining
# a missing Boot RC policy until the user happens to edit that one field.
seed_general_boot_rc_timeout_default() {
    _sgbrt_value=$(json_get_section_value "General" "BOOT_RC_TIMEOUT" "${_save_candidate}" 2>/dev/null || printf '')
    [ -n "$_sgbrt_value" ] && return 0
    seed_general_section_if_missing || return 1
    json_batch_append "${_save_batch}" scalar "General" "" "BOOT_RC_TIMEOUT" "45" || return 1
}

# NODE_PARALLELISM is a bounded MAIN-local scheduler control.  Unlike the
# runtime resolver, the Save backend must reject an explicitly supplied value
# outside 1..5 so malformed configuration cannot be persisted or propagated.
validate_node_parallelism_kv() {
    _vnpp_key="$1"
    _vnpp_value="$2"
    [ "$_vnpp_key" = "NODE_PARALLELISM" ] || return 0
    case "$_vnpp_value" in
        1|2|3|4|5) return 0 ;;
        *) return 1 ;;
    esac
}

# BOOT_RC_TIMEOUT is node-relevant boot policy.  Save rejects malformed values
# rather than relying on the manager's defensive runtime normalization.
validate_boot_rc_timeout_kv() {
    _vbrt_key="$1"
    _vbrt_value="$2"
    [ "$_vbrt_key" = "BOOT_RC_TIMEOUT" ] || return 0
    case "$_vbrt_value" in
        0|5|6|7|8|9|[1-9][0-9]|1[01][0-9]|120) return 0 ;;
        *) return 1 ;;
    esac
}

# WAN Native values are normal-scope settings but live in VLAN.WAN_Native in
# sectioned settings. Validate them before mutation and seed the subsection on
# upgrades so the generic flat merger never appends these keys at document root.
validate_wan_native_kv() {
    _vwn_key="$1"
    _vwn_value="$2"
    case "$_vwn_key" in
        PERSISTENT_DEBUG_LOGGING)
            case "$_vwn_value" in
                1|true|TRUE|yes|YES|on|ON|enabled|ENABLED) return 0 ;;
                0|false|FALSE|no|NO|off|OFF|disabled|DISABLED|'') return 0 ;;
                *) return 1 ;;
            esac
            ;;
        WAN_NATIVE_MAIN|WAN_NATIVE_NODE[1-9]|WAN_NATIVE_NODE10) ;;
        MAIN_WAN_NATIVE_IP|MAIN_ASUS_IP)
            case "$_vwn_value" in ''|none|NONE) return 0 ;; esac
            printf '%s\n' "$_vwn_value" | awk -F. 'NF==4 { for (i=1;i<=4;i++) if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1; exit 0 } { exit 1 }'
            return $?
            ;;
        WAN_NATIVE_*) return 1 ;;
        *) return 0 ;;
    esac
    case "$_vwn_value" in
        ''|none|NONE|asus|ASUS) return 0 ;;
        *[!0-9]*) return 1 ;;
    esac
    [ "$_vwn_value" -ge 2 ] 2>/dev/null && [ "$_vwn_value" -le 4094 ] 2>/dev/null
}

seed_wan_native_section_if_missing() {
    grep -q '"VLAN"[[:space:]]*:[[:space:]]*{' "${_save_candidate}" 2>/dev/null || return 2
    if grep -q '"WAN_Native"[[:space:]]*:[[:space:]]*{' "${_save_candidate}" 2>/dev/null; then
        # Schema upgrades previously had the subsection but not the explicit
        # MAIN DHCP endpoint.  Check the three defaults with the existing
        # getters and queue any missing ones through the shared batch.
        _vwn_main_ip="$(json_get_section2_value "VLAN" "WAN_Native" "MAIN_WAN_NATIVE_IP" "${_save_candidate}" 2>/dev/null)"
        [ -n "$_vwn_main_ip" ] || json_batch_append "${_save_batch}" scalar "VLAN" "WAN_Native" "MAIN_WAN_NATIVE_IP" "none" || return 1
        _vwn_main_asus_ip="$(json_get_section2_value "VLAN" "WAN_Native" "MAIN_ASUS_IP" "${_save_candidate}" 2>/dev/null)"
        [ -n "$_vwn_main_asus_ip" ] || json_batch_append "${_save_batch}" scalar "VLAN" "WAN_Native" "MAIN_ASUS_IP" "none" || return 1
        _vwn_persist="$(json_get_section2_value "VLAN" "WAN_Native" "PERSISTENT_DEBUG_LOGGING" "${_save_candidate}" 2>/dev/null)"
        [ -n "$_vwn_persist" ] || json_batch_append "${_save_batch}" scalar "VLAN" "WAN_Native" "PERSISTENT_DEBUG_LOGGING" "0" || return 1
        return 0
    fi
    _vwn_seed_tmp="${_save_candidate}.wanseed.${MERV_IDENTITY_NONCE}"
    awk '
        BEGIN { inserted=0 }
        {
            print
            if (!inserted && $0 ~ /"VLAN"[[:space:]]*:[[:space:]]*[{]/) {
                print "    \"WAN_Native\": {"
                print "      \"_description\": \"Optional native VLAN tag for the WAN/uplink per device; none keeps ASUS untagged behavior\","
                print "      \"WAN_NATIVE_MAIN\": \"none\","
                print "      \"MAIN_WAN_NATIVE_IP\": \"none\","
                print "      \"MAIN_ASUS_IP\": \"none\","
                print "      \"PERSISTENT_DEBUG_LOGGING\": \"0\","
                print "      \"WAN_NATIVE_NODE1\": \"none\","
                print "      \"WAN_NATIVE_NODE2\": \"none\","
                print "      \"WAN_NATIVE_NODE3\": \"none\","
                print "      \"WAN_NATIVE_NODE4\": \"none\","
                print "      \"WAN_NATIVE_NODE5\": \"none\","
                print "      \"WAN_NATIVE_NODE6\": \"none\","
                print "      \"WAN_NATIVE_NODE7\": \"none\","
                print "      \"WAN_NATIVE_NODE8\": \"none\","
                print "      \"WAN_NATIVE_NODE9\": \"none\","
                print "      \"WAN_NATIVE_NODE10\": \"none\""
                print "    },"
                inserted=1
            }
        }
        END { if (!inserted) exit 1 }
    ' "${_save_candidate}" > "${_vwn_seed_tmp}" 2>/dev/null &&
    json_validate_file "${_vwn_seed_tmp}" 2>/dev/null &&
    mv "${_vwn_seed_tmp}" "${_save_candidate}" 2>/dev/null && return 0
    rm -f "${_vwn_seed_tmp}" 2>/dev/null
    return 1
}

# The configured NODE<n> address remains the ASUS/recovery address.  Store the
# optional WAN Native management address beside it in Nodes, not as a second
# logical node.  Flat legacy files retain a flat key until their normal
# structured migration; sectioned files never gain an accidental root key.
validate_wan_native_endpoint_kv() {
    _vwne_key="$1"; _vwne_value="$2"
    case "$_vwne_key" in NODE[1-9]_WAN_NATIVE_IP|NODE10_WAN_NATIVE_IP|MAIN_WAN_NATIVE_IP|MAIN_ASUS_IP) ;; *) return 0 ;; esac
    case "$_vwne_value" in ''|none|NONE) return 0 ;; esac
    printf '%s\n' "$_vwne_value" | awk -F. 'NF==4 { for (i=1;i<=4;i++) if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1; exit 0 } { exit 1 }'
}

# A configured NODE<n> value is its ASUS/default management endpoint. Empty
# and `none` are unconfigured forms; every other submitted value must be a
# strict IPv4 address before the candidate can become authoritative.
validate_node_endpoint_kv() {
    _vne_key="$1"; _vne_value="$2"
    case "$_vne_key" in NODE[1-9]|NODE10) ;; *) return 0 ;; esac
    case "$_vne_value" in ''|none|NONE) return 0 ;; esac
    printf '%s\n' "$_vne_value" | awk -F. 'NF==4 { for (i=1;i<=4;i++) if ($i !~ /^[0-9]+$/ || $i < 0 || $i > 255) exit 1; exit 0 } { exit 1 }'
}

# Roles live with the durable node identity and are accepted by both normal
# and WAN-Native save scopes.  Missing legacy keys are interpreted by the
# shared reader as standalone; an explicitly supplied invalid value fails
# before the candidate settings file can be published.
validate_node_role_kv() {
    _vnrole_key="$1"; _vnrole_value="$2"
    case "$_vnrole_key" in NODE[1-9]_ROLE|NODE10_ROLE) ;; *) return 0 ;; esac
    case "$_vnrole_value" in aimesh|standalone) return 0 ;; *) return 1 ;; esac
}

seed_hardware_override_if_missing() {
    _sho_target="$1"
    _sho_key="$2"
    if grep -q '"Hardware_Override"[[:space:]]*:' "${_save_candidate}" 2>/dev/null; then
        # An existing section may still lack this target.  The batch writer and
        # post-batch verifier require the exact target/key to be observable.
        return 0
    fi
    _sho_seed_tmp="${_save_candidate}.hwseed.${MERV_IDENTITY_NONCE}"
    if save_candidate_is_empty_object; then
        if printf '%s\n' \
            '{' \
            '  "Hardware_Override": {' \
            '    "_description": "Optional manual WAN/LAN eth mapping override per device (MAIN and NODE1-NODE10)",' \
            "    \"${_sho_target}\": {" \
            '      "MAP_OVERRIDE": "0",' \
            '      "OVERRIDE_WAN": "eth0",' \
            '      "OVERRIDE_MAX_ETH_PORTS": "0",' \
            '      "OVERRIDE_LAN1": "none",' \
            '      "OVERRIDE_LAN2": "none",' \
            '      "OVERRIDE_LAN3": "none",' \
            '      "OVERRIDE_LAN4": "none",' \
            '      "OVERRIDE_LAN5": "none",' \
            '      "OVERRIDE_LAN6": "none",' \
            '      "OVERRIDE_LAN7": "none",' \
            '      "OVERRIDE_LAN8": "none"' \
            '    }' \
            '  }' \
            '}' > "${_sho_seed_tmp}" 2>/dev/null &&
           mv "${_sho_seed_tmp}" "${_save_candidate}" 2>/dev/null; then
            return 0
        fi
        rm -f "${_sho_seed_tmp}" 2>/dev/null
        return 1
    fi
    if awk -v target="$_sho_target" '
            BEGIN { seeded=0 }
            {
                if (!seeded && $0 ~ /^[[:space:]]*[{][[:space:]]*[}][[:space:]]*$/) {
                    print "{"
                    print "  \"Hardware_Override\": {"
                    print "    \"_description\": \"Optional manual WAN/LAN eth mapping override per device (MAIN and NODE1-NODE10)\","
                    print "    \"" target "\": {"
                    print "      \"MAP_OVERRIDE\": \"0\","
                    print "      \"OVERRIDE_WAN\": \"eth0\","
                    print "      \"OVERRIDE_MAX_ETH_PORTS\": \"0\","
                    print "      \"OVERRIDE_LAN1\": \"none\","
                    print "      \"OVERRIDE_LAN2\": \"none\","
                    print "      \"OVERRIDE_LAN3\": \"none\","
                    print "      \"OVERRIDE_LAN4\": \"none\","
                    print "      \"OVERRIDE_LAN5\": \"none\","
                    print "      \"OVERRIDE_LAN6\": \"none\","
                    print "      \"OVERRIDE_LAN7\": \"none\","
                    print "      \"OVERRIDE_LAN8\": \"none\""
                    print "    }"
                    print "  }"
                    print "}"
                    seeded=1
                    next
                }
                print
                if (!seeded && $0 ~ /^[[:space:]]*[{][[:space:]]*$/) {
                    print "  \"Hardware_Override\": {"
                    print "    \"_description\": \"Optional manual WAN/LAN eth mapping override per device (MAIN and NODE1-NODE10)\","
                    print "    \"" target "\": {"
                    print "      \"MAP_OVERRIDE\": \"0\","
                    print "      \"OVERRIDE_WAN\": \"eth0\","
                    print "      \"OVERRIDE_MAX_ETH_PORTS\": \"0\","
                    print "      \"OVERRIDE_LAN1\": \"none\","
                    print "      \"OVERRIDE_LAN2\": \"none\","
                    print "      \"OVERRIDE_LAN3\": \"none\","
                    print "      \"OVERRIDE_LAN4\": \"none\","
                    print "      \"OVERRIDE_LAN5\": \"none\","
                    print "      \"OVERRIDE_LAN6\": \"none\","
                    print "      \"OVERRIDE_LAN7\": \"none\","
                    print "      \"OVERRIDE_LAN8\": \"none\""
                    print "    }"
                    print "  },"
                    seeded=1
                }
            }
            END { if (!seeded) exit 1 }
        ' "${_save_candidate}" > "${_sho_seed_tmp}" 2>/dev/null && [ -s "${_sho_seed_tmp}" ] &&
        mv "${_sho_seed_tmp}" "${_save_candidate}" 2>/dev/null; then
        return 0
    fi
    rm -f "${_sho_seed_tmp}" 2>/dev/null
    return 1
}

_save_stage_abort() {
    error -c vlan "$1"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}" "${_save_batch}" "${_save_candidate}"
    exit 1
}

# Verify every sectioned scalar write queued in the batch against the staged
# candidate in one pass (supports both pretty-printed and compact JSON).
verify_staged_batch_sections() {
    _vsbs_batch="$1"; _vsbs_file="$2"
    [ -f "$_vsbs_batch" ] && [ -f "$_vsbs_file" ] || return 1
    [ -s "$_vsbs_batch" ] || return 0
    LC_ALL=C awk -v batch_file="$_vsbs_batch" '
        function unesc_batch(s,    out, c) {
            if (!index(s, "\\")) return s
            out = ""
            while (match(s, /\\/)) {
                out = out substr(s, 1, RSTART - 1); c = substr(s, RSTART + 1, 1)
                if (c == "") { bad = 1; return "" }
                s = substr(s, RSTART + 2)
                if (c == "\\") out = out "\\"
                else if (c == "n") out = out "\n"
                else if (c == "r") out = out "\r"
                else if (c == "t") out = out "\t"
                else if (c == "b") out = out "\b"
                else if (c == "f") out = out "\f"
                else { bad = 1; return "" }
            }
            return out s
        }
        function hex4(s,    i, n) { for (i = 1; i <= 4; i++) n = n * 16 + index("0123456789abcdef", substr(s, i, 1)) - 1; return n }
        function utf8(n) {
            if (n < 128) return sprintf("%c", n)
            if (n < 2048) return sprintf("%c%c", 192 + int(n / 64), 128 + n % 64)
            if (n < 65536) return sprintf("%c%c%c", 224 + int(n / 4096), 128 + int(n / 64) % 64, 128 + n % 64)
            return sprintf("%c%c%c%c", 240 + int(n / 262144), 128 + int(n / 4096) % 64, 128 + int(n / 64) % 64, 128 + n % 64)
        }
        function unesc_json(s,    i, c, n, low, out) {
            s = substr(s, 2, length(s) - 2)
            if (!index(s, "\\")) return s
            out = ""
            for (i = 1; i <= length(s); i++) {
                c = substr(s, i, 1)
                if (c == "\\") {
                    c = substr(s, ++i, 1)
                    if (c == "\"" || c == "\\" || c == "/") out = out c
                    else if (c == "b") out = out "\b"
                    else if (c == "f") out = out "\f"
                    else if (c == "n") out = out "\n"
                    else if (c == "r") out = out "\r"
                    else if (c == "t") out = out "\t"
                    else if (c == "u") {
                        n = hex4(tolower(substr(s, i + 1, 4))); i += 4
                        if (n >= 55296 && n <= 56319 && substr(s, i + 1, 2) == "\\u") {
                            low = hex4(tolower(substr(s, i + 3, 4)))
                            if (low >= 56320 && low <= 57343) { n = 65536 + (n - 55296) * 1024 + low - 56320; i += 6 }
                        }
                        out = out utf8(n)
                    } else out = out c
                } else out = out c
            }
            return out
        }
        FILENAME == batch_file {
            if (split($0, f, "\t") != 5) { bad = 1; exit 1 }
            if (f[1] == "scalar" && f[2] != "") {
                want[unesc_batch(f[2]) SUBSEP unesc_batch(f[3]) SUBSEP unesc_batch(f[4])] = unesc_batch(f[5])
                if (bad) exit 1
                need = 1
            }
            next
        }
        !json_started { json_started = 1; if (!need) exit 0; depth = 0; sec1 = ""; sec2 = "" }
        {
            line = $0; i = 1; len = length(line)
            while (i <= len) {
                rest = substr(line, i); c = substr(rest, 1, 1)
                if (match(rest, /^[ \t\r]+/)) { i += RLENGTH; continue }
                if (c == "\"") {
                    if (!match(rest, /^"([^"\\]|\\(["\\\/bfnrt]|u[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]))*"/)) { bad = 1; exit 1 }
                    tok = unesc_json(substr(rest, 1, RLENGTH)); i += RLENGTH
                    if (depth >= 1 && ctype[depth] == "{") {
                        if (state[depth] == "key") last_key[depth] = tok
                        else if (state[depth] == "val") {
                            if (depth == 2) { p = sec1 SUBSEP "" SUBSEP last_key[2]; if ((p in want) && !(p in got)) got[p] = tok }
                            else if (depth == 3) { p = sec1 SUBSEP sec2 SUBSEP last_key[3]; if ((p in want) && !(p in got)) got[p] = tok }
                            state[depth] = "comma"
                        }
                    }
                } else if (c == "{") {
                    if (depth == 1 && ctype[1] == "{") sec1 = last_key[1]
                    else if (depth == 2 && ctype[2] == "{") sec2 = last_key[2]
                    depth++; ctype[depth] = "{"; state[depth] = "key"; i++
                } else if (c == "}") {
                    if (depth == 2) sec1 = ""; else if (depth == 3) sec2 = ""
                    depth--; if (depth >= 1 && ctype[depth] == "{") state[depth] = "comma"; i++
                } else if (c == "[") { depth++; ctype[depth] = "["; state[depth] = "val"; i++
                } else if (c == "]") { depth--; if (depth >= 1 && ctype[depth] == "{") state[depth] = "comma"; i++
                } else if (c == ":") { if (depth >= 1 && ctype[depth] == "{") state[depth] = "val"; i++
                } else if (c == ",") { if (depth >= 1 && ctype[depth] == "{") state[depth] = "key"; i++
                } else if (match(rest, /^[-+0-9.eEtruefalsn]+/)) {
                    if (depth >= 1 && ctype[depth] == "{" && state[depth] == "val") state[depth] = "comma"
                    i += RLENGTH
                } else { bad = 1; exit 1 }
            }
        }
        END {
            if (bad) exit 1
            if (!need) exit 0
            for (p in want) if (!(p in got) || got[p] != want[p]) exit 1
            exit 0
        }
    ' "$_vsbs_batch" "$_vsbs_file"
}

_save_tab=$(printf '\t')
_save_batch="${RESULTDIR}/vlanmgr_batch.${MERV_IDENTITY_NONCE}"
printf '' > "${_save_batch}" 2>/dev/null || _save_stage_abort "save_settings.sh: failed to create staged batch file"

# Validate all bounded/structured settings in a single pass before any section
# seeding or JSON mutation occurs.
_save_heal_cron_in_payload=
while IFS="$_save_tab" read -r _vne_key _vne_value; do
    case "$_vne_key" in
        NODE_PARALLELISM)
            validate_node_parallelism_kv "$_vne_key" "$_vne_value" ||
                _save_stage_abort "save_settings.sh: invalid NODE_PARALLELISM='$_vne_value' (expected integer 1-5)" ;;
        BOOT_RC_TIMEOUT)
            validate_boot_rc_timeout_kv "$_vne_key" "$_vne_value" ||
                _save_stage_abort "save_settings.sh: invalid BOOT_RC_TIMEOUT='$_vne_value' (expected 0 or integer 5-120)" ;;
        HEAL_CRON_MINUTES)
            case "$_vne_value" in
                5|10|15|30|45|60) _save_heal_cron_in_payload=$_vne_value ;;
                *) _save_stage_abort "save_settings.sh: invalid HEAL_CRON_MINUTES (expected 5, 10, 15, 30, 45 or 60)" ;;
            esac ;;
        WAN_NATIVE_*|MAIN_WAN_NATIVE_IP|MAIN_ASUS_IP|PERSISTENT_DEBUG_LOGGING)
            validate_wan_native_kv "$_vne_key" "$_vne_value" ||
                _save_stage_abort "save_settings.sh: invalid WAN Native setting $_vne_key=$_vne_value (use none or VLAN 2-4094)" ;;
        NODE[1-9]_WAN_NATIVE_IP|NODE10_WAN_NATIVE_IP)
            validate_wan_native_endpoint_kv "$_vne_key" "$_vne_value" ||
                _save_stage_abort "save_settings.sh: invalid WAN Native management endpoint $_vne_key=$_vne_value" ;;
        NODE[1-9]|NODE10)
            if ! validate_node_endpoint_kv "$_vne_key" "$_vne_value"; then
                _save_stage_abort "save_settings.sh: invalid node management address $_vne_key (use none or IPv4)"
            fi ;;
        NODE[1-9]_ROLE|NODE10_ROLE)
            validate_node_role_kv "$_vne_key" "$_vne_value" ||
                _save_stage_abort "save_settings.sh: invalid node role $_vne_key=$_vne_value (use aimesh or standalone)" ;;
    esac
done < "${TMP_SORTED}"

# ============================================================================ #
# STEP 3: Assemble one ordered batch across General, VLAN.WAN_Native, Nodes,   #
# normal flat keys, Hardware_Override, and ClientMeta, then apply once.        #
# ============================================================================ #

_save_has_general=0
grep -q '"General"[[:space:]]*:' "${_save_candidate}" 2>/dev/null && _save_has_general=1
_save_general_scope=0
case "${SAVE_SCOPE:-full}" in normal|wan_native|full) _save_general_scope=1 ;; esac
_save_boot_rc_in_payload=0

_save_has_vlan=0
if grep -q '"VLAN"[[:space:]]*:[[:space:]]*{' "${_save_candidate}" 2>/dev/null; then
    _save_has_vlan=1
    seed_wan_native_section_if_missing || _save_stage_abort "save_settings.sh: failed to seed VLAN.WAN_Native settings section"
fi

_save_has_nodes=0
grep -q '"Nodes"[[:space:]]*:[[:space:]]*{' "${_save_candidate}" 2>/dev/null && _save_has_nodes=1

# Queue General, VLAN.WAN_Native, Nodes, and remaining flat KV edits into one
# batch.  Retain both the structured General edit and the flat edit so
# previously migrated files with legacy root General keys stay in sync and
# ambiguous nested General keys preserve fail-closed refusal.
while IFS="$_save_tab" read -r _sk_key _sk_val; do
    [ -n "$_sk_key" ] || continue
    if [ "$_save_general_scope" -eq 1 ] && is_general_setting_key "$_sk_key"; then
        if [ "$_save_has_general" -eq 0 ]; then
            seed_general_section_if_missing || _save_stage_abort "save_settings.sh: failed to seed General setting $_sk_key"
            _save_has_general=1
        fi
        [ "$_sk_key" = "BOOT_RC_TIMEOUT" ] && _save_boot_rc_in_payload=1
        json_batch_append "${_save_batch}" scalar "General" "" "$_sk_key" "$_sk_val" ||
            _save_stage_abort "save_settings.sh: failed to queue General setting $_sk_key"
        json_batch_append "${_save_batch}" scalar "" "" "$_sk_key" "$_sk_val" ||
            _save_stage_abort "save_settings.sh: failed to queue General flat setting $_sk_key"
        continue
    fi
    if [ "$_save_has_vlan" -eq 1 ]; then
        case "$_sk_key" in
            WAN_NATIVE_MAIN|WAN_NATIVE_NODE[1-9]|WAN_NATIVE_NODE10|MAIN_WAN_NATIVE_IP|MAIN_ASUS_IP|PERSISTENT_DEBUG_LOGGING)
                case "$_sk_key" in
                    PERSISTENT_DEBUG_LOGGING)
                        case "$_sk_val" in 1|true|TRUE|yes|YES|on|ON|enabled|ENABLED) _sk_val="1" ;; *) _sk_val="0" ;; esac ;;
                    *) case "$_sk_val" in ''|NONE|asus|ASUS) _sk_val="none" ;; esac ;;
                esac
                json_batch_append "${_save_batch}" scalar "VLAN" "WAN_Native" "$_sk_key" "$_sk_val" ||
                    _save_stage_abort "save_settings.sh: failed to stage $_sk_key in VLAN.WAN_Native"
                continue ;;
        esac
    fi
    if [ "$_save_has_nodes" -eq 1 ]; then
        case "$_sk_key" in
            NODE[1-9]_WAN_NATIVE_IP|NODE10_WAN_NATIVE_IP)
                case "$_sk_val" in '') _sk_val=none ;; esac
                json_batch_append "${_save_batch}" scalar "Nodes" "" "$_sk_key" "$_sk_val" ||
                    _save_stage_abort "save_settings.sh: failed to stage $_sk_key in Nodes"
                continue ;;
            NODE[1-9]_ROLE|NODE10_ROLE)
                json_batch_append "${_save_batch}" scalar "Nodes" "" "$_sk_key" "$_sk_val" ||
                    _save_stage_abort "save_settings.sh: failed to stage $_sk_key in Nodes"
                continue ;;
        esac
    fi
    json_batch_append "${_save_batch}" scalar "" "" "$_sk_key" "$_sk_val" ||
        _save_stage_abort "save_settings.sh: failed to queue setting $_sk_key"
done < "${TMP_SORTED}"

if [ "$_save_general_scope" -eq 1 ] && [ "$_save_boot_rc_in_payload" -eq 0 ]; then
    seed_general_boot_rc_timeout_default || _save_stage_abort "save_settings.sh: failed to migrate General.BOOT_RC_TIMEOUT"
fi

# STEP 3.5: Queue Hardware_Override keys (OVERRIDE_<TARGET>_<FIELD>)
if [ -s "${TMP_OVERRIDE}" ]; then
    _ovr_fail=0
    _save_has_hw_override=0
    grep -q '"Hardware_Override"[[:space:]]*:' "${_save_candidate}" 2>/dev/null && _save_has_hw_override=1
    while IFS="$_save_tab" read -r okey oval; do
        _ovr_rest="${okey#OVERRIDE_}"
        case "$_ovr_rest" in
            MAIN_*) _ovr_target="MAIN"; _ovr_field="${_ovr_rest#MAIN_}" ;;
            NODE[0-9]*_*)
                _ovr_num="${_ovr_rest#NODE}"; _ovr_num="${_ovr_num%%_*}"
                _ovr_field="${_ovr_rest#NODE${_ovr_num}_}"
                case "$_ovr_num" in ''|*[!0-9]*)
                    warn -c vlan "save_settings.sh: unrecognised override key: $okey"; _ovr_fail=1; continue ;; esac
                if [ "$_ovr_num" -lt 1 ] || [ "$_ovr_num" -gt "${MERV_MAX_NODES:-10}" ]; then
                    warn -c vlan "save_settings.sh: override node out of range: $okey"; _ovr_fail=1; continue
                fi
                _ovr_target="NODE${_ovr_num}" ;;
            *) warn -c vlan "save_settings.sh: unrecognised override key: $okey"; _ovr_fail=1; continue ;;
        esac
        case "$_ovr_field" in
            MAP_OVERRIDE) _ovr_json_key="MAP_OVERRIDE" ;;
            *)            _ovr_json_key="OVERRIDE_${_ovr_field}" ;;
        esac
        if [ "$_save_has_hw_override" -eq 0 ]; then
            seed_hardware_override_if_missing "$_ovr_target" "$_ovr_json_key" || {
                warn -c vlan "save_settings.sh: failed to seed Hardware_Override.$_ovr_target"; _ovr_fail=1; continue; }
            _save_has_hw_override=1
        fi
        json_batch_append "${_save_batch}" scalar "Hardware_Override" "$_ovr_target" "$_ovr_json_key" "$oval" || {
            warn -c vlan "save_settings.sh: failed to queue Hardware_Override.$_ovr_target.$_ovr_json_key"; _ovr_fail=1; }
    done < "${TMP_OVERRIDE}"
    [ "$_ovr_fail" = "0" ] || _save_stage_abort "save_settings.sh: Hardware_Override setter failed; authoritative settings unchanged"
fi

# STEP 3.6: Queue ClientMeta keys (MAC_SHIELD_OVERRIDES / CLIENT_NAME_OVERRIDES)
if [ -s "${TMP_CLIENTMETA}" ]; then
    if ! grep -q '"ClientMeta"[[:space:]]*:' "${_save_candidate}" 2>/dev/null; then
        warn -c vlan "save_settings.sh: ClientMeta section missing — seeding it before write"
        _cm_seed_tmp="${_save_candidate}.cmseed.${MERV_IDENTITY_NONCE}"
        if save_candidate_is_empty_object; then
            printf '%s\n' '{' '  "ClientMeta": {' \
                '    "_description": "MAC shield override and client display name configuration",' \
                '    "MAC_SHIELD_OVERRIDES": "",' '    "CLIENT_NAME_OVERRIDES": ""' '  }' '}' \
                > "${_cm_seed_tmp}" 2>/dev/null && mv "${_cm_seed_tmp}" "${_save_candidate}" 2>/dev/null || {
                rm -f "${_cm_seed_tmp}" 2>/dev/null; _save_stage_abort "save_settings.sh: failed to seed ClientMeta section"; }
        elif awk 'BEGIN{seeded=0}{print;if(!seeded&&$0~/^[[:space:]]*[{][[:space:]]*$/){print "  \"ClientMeta\": {";print "    \"_description\": \"MAC shield override and client display name configuration\",";print "    \"MAC_SHIELD_OVERRIDES\": \"\",";print "    \"CLIENT_NAME_OVERRIDES\": \"\"";print "  },";seeded=1}}' \
            "${_save_candidate}" > "${_cm_seed_tmp}" 2>/dev/null && [ -s "${_cm_seed_tmp}" ] &&
            mv "${_cm_seed_tmp}" "${_save_candidate}" 2>/dev/null; then
            :
        else
            rm -f "${_cm_seed_tmp}" 2>/dev/null
            _save_stage_abort "save_settings.sh: failed to seed ClientMeta section"
        fi
    fi
    _cm_fail=0
    while IFS="$_save_tab" read -r cmkey cmval; do
        [ -n "$cmkey" ] || continue
        json_batch_append "${_save_batch}" scalar "ClientMeta" "" "$cmkey" "$cmval" || {
            warn -c vlan "save_settings.sh: failed to queue ClientMeta.$cmkey"; _cm_fail=1; }
    done < "${TMP_CLIENTMETA}"
    [ "$_cm_fail" = "0" ] || _save_stage_abort "save_settings.sh: ClientMeta setter failed; authoritative settings unchanged"
fi

# Apply the complete ordered settings batch in one parse and at most one
# intermediate candidate publication, then verify every staged structured key.
if [ -s "${_save_batch}" ]; then
    json_apply_batch "${_save_batch}" "${_save_candidate}" ||
        _save_stage_abort "save_settings.sh: failed to stage settings update"
    verify_staged_batch_sections "${_save_batch}" "${_save_candidate}" ||
        _save_stage_abort "save_settings.sh: staged settings verification failed; authoritative settings unchanged"
fi

[ -s "${TMP_OVERRIDE}" ] && info -c vlan "save_settings.sh: Hardware_Override keys applied"
[ -s "${TMP_CLIENTMETA}" ] && info -c vlan "save_settings.sh: ClientMeta keys applied"

if type merv_node_validate_wan_native_management >/dev/null 2>&1 &&
   ! merv_node_validate_wan_native_management "${_save_candidate}"; then
    _save_stage_abort "save_settings.sh: ${MERV_SSH_LAST_DETAIL:-WAN Native node management endpoint validation failed}"
fi

rm -f "${_save_batch}"
rm -f "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}"

chmod 600 "${_save_candidate}" 2>/dev/null || {
    error -c vlan "save_settings.sh: failed to set staged settings mode"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}" "${_save_candidate}"
    exit 1
}
json_validate_file "${_save_candidate}" 2>/dev/null || {
    error -c vlan "save_settings.sh: staged settings failed JSON validation"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}" "${_save_candidate}"
    exit 1
}

# The shared digest excludes MAIN-only settings by line. Give the validated
# Heal member its own line when a compact settings file puts other keys there.
if [ -n "$_save_heal_cron_in_payload" ]; then
    LC_ALL=C awk '
        match($0, /(^|[{,])[[:blank:]]*"HEAL_CRON_MINUTES"[[:blank:]]*:[[:blank:]]*"[0-9]+"[[:blank:]]*,?/) {
            end = RSTART + RLENGTH
            start = index(substr($0, RSTART, RLENGTH), "\"HEAL_CRON_MINUTES\"") + RSTART - 1
            before = substr($0, 1, start - 1)
            after = substr($0, end)
            if (before ~ /[^[:blank:]]/ || after ~ /[^[:space:]]/) {
                if (before ~ /[^[:blank:]]/) sub(/[[:blank:]]*$/, "\n    ", before)
                $0 = before substr($0, start, end - start) (after ~ /[^[:space:]]/ ? "\n" : "") after
            }
        }
        { print }
    ' "${_save_candidate}" > "${TMP_JSON}" ||
        _save_stage_abort "save_settings.sh: failed to format staged Heal interval"
    if ! cmp -s "${TMP_JSON}" "${_save_candidate}" &&
       [ "$(json_get_section_value_strict General HEAL_CRON_MINUTES "${SETTINGS_FILE}" 2>/dev/null)" != "$_save_heal_cron_in_payload" ]; then
        cat "${TMP_JSON}" > "${_save_candidate}" && json_validate_file "${_save_candidate}" ||
            _save_stage_abort "save_settings.sh: failed to stage formatted Heal interval"
    fi
fi

_save_node_sync_required="yes"
if [ -n "${_save_node_sync_before_digest}" ] && [ -f "${_save_candidate}" ]; then
    _save_node_sync_after_digest=$(merv_settings_node_sync_digest "${_save_candidate}" 2>/dev/null) ||
        _save_node_sync_after_digest="unavailable"
    if [ "${_save_node_sync_before_digest}" != "missing" ] &&
       [ "${_save_node_sync_before_digest}" != "unavailable" ] &&
       [ "${_save_node_sync_after_digest}" != "unavailable" ] &&
       [ "${_save_node_sync_before_digest}" = "${_save_node_sync_after_digest}" ]; then
        _save_node_sync_required="no"
        info -c vlan "save_settings.sh: only main-router/WebUI-local settings changed"
    fi
fi
_save_auto_sync_after=$(json_get_flag "AUTO_SYNC_SETTINGS" "0" "${_save_candidate}" 2>/dev/null)
_save_auto_sync_changed=no
case "$SAVE_SCOPE" in
    normal|full)
        [ "${_save_auto_sync_before:-0}" = "${_save_auto_sync_after:-0}" ] || _save_auto_sync_changed=yes
        ;;
esac

# ============================================================================ #
# STEP 4: Convert to pretty JSON format                                        #
# Build a properly formatted JSON object from sorted key-value pairs. Escape   #
# special characters (backslashes, quotes) and add comma separators between    #
# entries. The last entry has no trailing comma (valid JSON).                  #
# If the settings file is structured, preserve that structure in the public    #
# JSON by copying the updated settings.json instead of flattening.             #
# ============================================================================ #

if ! cp "${_save_candidate}" "${TMP_JSON}" 2>/dev/null; then
    error -c vlan "save_settings.sh: failed to prepare public settings artifact"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${_save_candidate}"
    exit 1
fi
cmp -s "${_save_candidate}" "${TMP_JSON}" 2>/dev/null || {
    error -c vlan "save_settings.sh: public settings artifact did not match validated candidate"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${_save_candidate}"
    exit 1
}

# One authoritative commit for this logical Save.  All failures above leave
# the previous settings bytes untouched.
if ! mv -f "${_save_candidate}" "${SETTINGS_FILE}" 2>/dev/null; then
    error -c vlan "save_settings.sh: authoritative settings commit failed"
    rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}" "${_save_candidate}"
    exit 1
fi
_save_local_committed=1
info -c vlan "save_settings.sh: updated ${SETTINGS_FILE}"

# ============================================================================ #
# ============================================================================ #
# STEP 5: Install public (UI-fetchable) copy                                   #
# Copy the JSON to the web-accessible public directory so the iframe can       #
# fetch settings/settings.json. World-readable (644) permissions allow the UI  #
# to load settings without special access. Warns if the public dir is missing  #
# ============================================================================ #

_save_public_status="ok"
_save_public_reason=""
if [ -n "${PUBLIC_MERV_BASE}" ]; then
    if ! mkdir -p "${PUBLIC_SETTINGS_DIR}" 2>/dev/null; then
        _save_public_status="failed"
        _save_public_reason="public settings directory could not be created"
    elif [ -L "${PUBLIC_SETTINGS_FILE}" ]; then
        # Installer deployments use a symlink to the authoritative file.  Do
        # not cp through it: the single authoritative mv above is the commit.
        if ! cmp -s "${TMP_JSON}" "${PUBLIC_SETTINGS_FILE}" 2>/dev/null; then
            _save_public_status="failed"
            _save_public_reason="public settings symlink does not expose the committed bytes"
        elif ! chmod 644 "${PUBLIC_SETTINGS_FILE}" 2>/dev/null; then
            _save_public_status="failed"
            _save_public_reason="public settings permissions could not be published"
        fi
    elif ! cp "${TMP_JSON}" "${PUBLIC_SETTINGS_FILE}" 2>/dev/null; then
        _save_public_status="failed"
        _save_public_reason="public settings copy failed"
    elif ! chmod 644 "${PUBLIC_SETTINGS_FILE}" 2>/dev/null; then
        _save_public_status="failed"
        _save_public_reason="public settings permissions could not be published"
    fi
else
    _save_public_status="failed"
    _save_public_reason="no public settings directory is configured"
fi

if [ "$_save_public_status" = "ok" ]; then
    info -c vlan,cli "Settings saved!"
else
    warn -c vlan,cli "save_settings.sh: local settings committed, but $_save_public_reason"
fi

# ============================================================================ #
# STEP 6: Publish backend-owned node convergence, then optionally accelerate #
# it with an immediate Sync.  A paused marker is still durable while automatic #
# synchronization is disabled.                                                 #
# ============================================================================ #

_save_node_sync_status="skipped"
_save_node_sync_generation=0
_save_sync_fields=""
if [ "$_save_public_status" != "ok" ]; then
    _save_node_sync_status="skipped-public-failure"
fi
if [ "${SAVE_SCOPE:-full}" != "clientmeta" ] && [ "${SAVE_SCOPE:-full}" != "wan_native" ]; then
    _auto_sync_flag=$(json_get_flag "AUTO_SYNC_SETTINGS" "" "${SETTINGS_FILE}" 2>/dev/null)
    _nodes_configured=""
    for _n_idx in 1 2 3 4 5 6 7 8 9 10; do
        _nip=$(json_get_section_value "Nodes" "NODE${_n_idx}" "${SETTINGS_FILE}" 2>/dev/null)
        [ -n "$_nip" ] || _nip=$(json_get_flag "NODE${_n_idx}" "" "${SETTINGS_FILE}" 2>/dev/null)
        [ -n "$_nip" ] || _nip=$(json_get_flag "NODE${_n_idx}_IP" "" "${SETTINGS_FILE}" 2>/dev/null)
        if [ -n "$_nip" ] && [ "$_nip" != "none" ]; then
            _nodes_configured="$_nip"
            break
        fi
    done

    _should_auto_sync="no"
    if [ -n "$_nodes_configured" ] && \
       { [ "$_auto_sync_flag" = "1" ] || [ "$_auto_sync_flag" = "true" ] || [ "$_auto_sync_flag" = "yes" ]; }; then
        _should_auto_sync="yes"
    elif [ -z "$_auto_sync_flag" ] && [ -n "$_nodes_configured" ]; then
        if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type merv_settings_reconcile_auto_enabled >/dev/null 2>&1; then
            if merv_settings_reconcile_auto_enabled; then _should_auto_sync=yes; fi
        elif type ssh_keys_effectively_installed >/dev/null 2>&1 && ssh_keys_effectively_installed 2>/dev/null; then
            _should_auto_sync="yes"
        fi
    fi

    if { [ -n "$_nodes_configured" ] && { [ "${_save_node_sync_required:-yes}" = "yes" ] || [ "$_save_auto_sync_changed" = yes ]; }; } || \
       { [ -z "$_nodes_configured" ] && [ "${_save_node_sync_required:-yes}" = "yes" ]; }; then
        # Authoritative local commit begins convergence ownership independently
        # of public WebUI publication. The durable marker is the handoff to a
        # browser/reconciliation-owned settings-only sync.
        _save_reconcile_published="no"
        _save_node_list_digest=""
        if type merv_settings_reconcile_normalize_current >/dev/null 2>&1; then
            if merv_settings_reconcile_normalize_current publish; then
                _save_reconcile_published="yes"
            fi
        fi

        # Expose only correlation metadata, never settings or topology digests.
        if [ "$_save_reconcile_published" = "yes" ] && merv_settings_reconcile_read; then
            _save_node_sync_generation="$MERV_SETTINGS_RECONCILE_GENERATION"
        fi

        if [ "$_save_reconcile_published" != "yes" ]; then
            _save_node_sync_status="failed"
            warn -c vlan,cli "save_settings.sh: node settings intent could not be durably published; local settings saved"
        elif [ -z "$_nodes_configured" ]; then
            # A current empty target set is vacuously converged. In
            # particular, final-node removal clears any older marker rather
            # than reporting an imaginary pending generation.
            _save_node_sync_status="skipped-no-nodes"
        elif [ "$_save_public_status" != ok ]; then
            if [ "$_should_auto_sync" = yes ]; then _save_node_sync_status="pending"; else _save_node_sync_status="paused"; fi
            info -c vlan,cli "Node settings convergence is durable; public settings publication failed"
        elif [ "$_should_auto_sync" != yes ]; then
            _save_node_sync_status="paused"
            info -c vlan,cli "Node settings convergence is paused while automatic synchronization is disabled"
        elif [ -n "${MERV_PROGRESS_TOKEN:-}" ]; then
            # The dispatcher owns the follow-up once it has settled Save.
            _save_node_sync_status="pending"
            info -c vlan,cli "Node settings auto-sync queued after local save"
        else
            # Direct/CLI Save retains its historical immediate follow-up, but
            # only after the durable intent exists.  A failed start therefore
            # leaves the current generation available for reconciliation.
            info -c vlan,cli "Auto-syncing settings to nodes..."
            if ! MERV_ACTION_LOCK_PARENT_HELD=1 MERV_PROGRESS_TOKEN="" \
               sh "$MERV_BASE/functions/sync_nodes.sh" --settings-only; then
                _save_node_sync_status="failed"
                warn -c vlan,cli "⚠️ Node settings auto-sync completed with warnings; local settings saved"
            elif merv_settings_reconcile_read; then
                _save_node_sync_status="deferred"
                info -c vlan,cli "Node settings synchronization was deferred; current settings remain pending"
            else
                _save_node_sync_status="ok"
                info -c vlan,cli "✓ Node settings auto-sync complete"
            fi
        fi
    elif [ "$_should_auto_sync" = "yes" ]; then
        _save_node_sync_status="skipped-local-only"
        info -c vlan,cli "Skipping node settings auto-sync; only main-router/WebUI-local settings changed"
    fi
fi

# Publish a correlated terminal result when the browser supplied a save token.
# A node-sync failure is partial: the local settings file is still valid and
# must not be reported as a failed local save.
if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_partial >/dev/null 2>&1 && type action_ack_ok >/dev/null 2>&1; then
    _save_ack_partial=action_ack_partial
    _save_ack_ok=action_ack_ok
    if [ "${MERV_ACTION_ACK_STAGE:-0}" = "1" ] && type action_ack_stage_partial >/dev/null 2>&1 && type action_ack_stage_ok >/dev/null 2>&1; then
        _save_ack_partial=action_ack_stage_partial
        _save_ack_ok=action_ack_stage_ok
    fi
    if [ "$_save_node_sync_generation" -gt 0 ] && [ -n "${MERV_SETTINGS_RECONCILE_ID:-}" ]; then
        _save_sync_fields=",\"obligation_id\":\"$MERV_SETTINGS_RECONCILE_ID\""
        case "$SAVE_SCOPE:$_save_node_sync_status:${MERV_SETTINGS_RECONCILE_STATUS:-}:$_save_ack_ok" in
            normal:pending:pending:action_ack_stage_ok|full:pending:pending:action_ack_stage_ok|            normal:pending:retry:action_ack_stage_ok|full:pending:retry:action_ack_stage_ok)
                _save_sync_fields="$_save_sync_fields,\"sync_token\":\"auto.$_save_action_lock_nonce\""
                ;;
        esac
    fi
    _save_ack_scope=",\"save_scope\":\"$SAVE_SCOPE\""
    _save_ack_result="{\"local_saved\":\"1\",\"node_sync\":\"$_save_node_sync_status\",\"node_sync_generation\":\"$_save_node_sync_generation\"$_save_ack_scope$_save_sync_fields}"
    _save_final_ack_fn="$_save_ack_ok"
    _save_final_ack_result="$_save_ack_result"
    _save_final_ack_msg="Settings saved successfully."
    _save_final_ack_warn='[]'
    if [ "$_save_public_status" != "ok" ]; then
        _save_final_ack_fn="$_save_ack_partial"
        _save_final_ack_result="{\"local_saved\":\"1\",\"public_settings\":\"failed\",\"node_sync\":\"$_save_node_sync_status\",\"node_sync_generation\":\"$_save_node_sync_generation\"$_save_ack_scope$_save_sync_fields}"
        _save_final_ack_msg="Settings saved locally, but public settings publication failed: $_save_public_reason"
        _save_final_ack_warn='["public-settings-publication-failed"]'
    elif [ "$_save_node_sync_status" = "failed" ]; then
        _save_final_ack_fn="$_save_ack_partial"
        _save_final_ack_msg="Settings saved locally; node settings synchronization failed."
        _save_final_ack_warn='["node-settings-sync-failed"]'
    elif [ "$_save_node_sync_status" = "pending" ] || [ "$_save_node_sync_status" = "deferred" ] || [ "$_save_node_sync_status" = "paused" ]; then
        _save_final_ack_msg="Settings saved successfully; node settings synchronization is ${_save_node_sync_status}."
    fi
    if [ "$_save_public_status" != "ok" ]; then
        _save_final_prog_fn="merv_action_progress_fail"
        _save_final_prog_msg="Settings saved locally, but public settings publication failed."
    elif [ "$_save_node_sync_status" = "failed" ]; then
        _save_final_prog_fn="merv_action_progress_complete"
        _save_final_prog_msg="Settings saved locally; node sync failed."
    else
        _save_final_prog_fn="merv_action_progress_complete"
        _save_final_prog_msg="Settings save complete."
    fi
    if [ "${MERV_ACTION_ACK_STAGE:-0}" = "1" ] || [ "${_save_action_lock_trap_installed:-0}" -ne 1 ]; then
        "$_save_final_ack_fn" "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
            "$_save_final_ack_result" \
            "$_save_final_ack_msg" \
            "$_save_final_ack_warn" >/dev/null 2>&1 || :
        "$_save_final_prog_fn" "$_save_final_prog_msg"
    else
        _save_pending_direct_ack=1
        _save_pending_direct_ack_fn="$_save_final_ack_fn"
        _save_pending_direct_ack_result="$_save_final_ack_result"
        _save_pending_direct_ack_msg="$_save_final_ack_msg"
        _save_pending_direct_ack_warn="$_save_final_ack_warn"
        _save_pending_direct_prog_fn="$_save_final_prog_fn"
        _save_pending_direct_prog_msg="$_save_final_prog_msg"
    fi
fi

# ============================================================================ #
# CLEANUP                                                                      #
# Remove all temporary files used during the conversion process. These files   #
# contain intermediate key-value and JSON data and are no longer needed after  #
# the persistent and public copies have been installed successfully.           #
# ============================================================================ #

# Delete temporary work files (no longer needed after installation)
rm -f "${TMP_KV}" "${TMP_SORTED}" "${TMP_JSON}"

# Signal successful completion to parent script
exit 0

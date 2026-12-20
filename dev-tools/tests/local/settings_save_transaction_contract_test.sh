#!/bin/sh
# GROUP=SETTINGS CORE
# COLLISION=0
# Focused R3 source contracts for staged settings durability and draft truth.

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
BASE_DIR=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
SAVE_FILE="$BASE_DIR/functions/save_settings.sh"
UI_FILE="$BASE_DIR/www/index.html"

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

grep -Fq 'merv_identity_nonce_next' "$SAVE_FILE" || fail 'transaction nonce generation missing'
grep -Fq '_save_candidate_dir="${SETTINGSDIR}/.settings.json.save.${MERV_IDENTITY_NONCE}"' "$SAVE_FILE" || fail 'nonce-bearing candidate namespace missing'
grep -Fq 'mkdir "${_save_candidate_dir}"' "$SAVE_FILE" || fail 'candidate namespace is not atomically claimed'
grep -Fq '_save_cleanup_candidate' "$SAVE_FILE" || fail 'candidate cleanup helper missing'
! grep -Fq '.settings.json.save.$$' "$SAVE_FILE" || fail 'candidate namespace relies on PID-only uniqueness'
grep -Fq 'json_apply_batch "${_save_batch}" "${_save_candidate}"' "$SAVE_FILE" || fail 'batched setters do not target candidate'
grep -Fq 'seed_general_section_if_missing' "$SAVE_FILE" || fail 'missing General migration helper absent'
grep -Fq 'seed_hardware_override_if_missing' "$SAVE_FILE" || fail 'missing Hardware_Override migration helper absent'
grep -Fq 'save_candidate_is_empty_object' "$SAVE_FILE" || fail 'formatted-empty candidate handling absent'
grep -Fq 'verify_staged_batch_sections "${_save_batch}" "${_save_candidate}"' "$SAVE_FILE" || fail 'post-batch structured setter verification absent'
grep -Fq 'json_batch_append "${_save_batch}" scalar "General" "" "$_sk_key" "$_sk_val"' "$SAVE_FILE" || fail 'General setter is not staged in batch'
grep -Fq 'json_batch_append "${_save_batch}" scalar "Hardware_Override" "$_ovr_target" "$_ovr_json_key" "$oval"' "$SAVE_FILE" || fail 'Hardware Override setter is not staged'
grep -Fq 'MAIN_WAN_NATIVE_IP' "$SAVE_FILE" || fail 'MAIN WAN Native endpoint is not staged as a structured setting'
grep -Fq 'MAIN_WAN_NATIVE_IP' "$UI_FILE" || fail 'MAIN WAN Native endpoint is not serialized by the UI'
grep -Fq 'MAIN_ASUS_IP' "$SAVE_FILE" || fail 'MAIN ASUS endpoint is not staged as a structured setting'
grep -Fq 'MAIN_ASUS_IP' "$UI_FILE" || fail 'MAIN ASUS endpoint is not serialized by the UI'
grep -Fq 'out.vlanmgr_MAIN_WAN_NATIVE_IP' "$UI_FILE" || fail 'MAIN WAN Native endpoint is not submitted in normal save payload'
grep -Fq 'out.vlanmgr_MAIN_ASUS_IP' "$UI_FILE" || fail 'MAIN ASUS endpoint is not submitted in normal save payload'
grep -Fq 'wan_native)' "$SAVE_FILE" || fail 'narrow WAN Native save scope is absent'
grep -Fq 'MAIN_ASUS_IP" || $1 == "PERSISTENT_DEBUG_LOGGING"' "$SAVE_FILE" || fail 'narrow WAN Native scope is not restricted to transport keys'
grep -Fq 'PERSISTENT_DEBUG_LOGGING' "$SAVE_FILE" || fail 'persistent WAN debug setting is not staged as a structured setting'
grep -Fq 'PERSISTENT_DEBUG_LOGGING' "$UI_FILE" || fail 'persistent WAN debug setting is not serialized by the UI'
grep -Fq 'json_batch_append "${_save_batch}" scalar "ClientMeta" "" "$cmkey" "$cmval"' "$SAVE_FILE" || fail 'ClientMeta setter is not staged'
grep -Fq 'json_validate_file "${_save_candidate}"' "$SAVE_FILE" || fail 'candidate validation missing'
grep -Fq 'mv -f "${_save_candidate}" "${SETTINGS_FILE}"' "$SAVE_FILE" || fail 'single authoritative candidate commit missing'
grep -Fq 'elif [ -L "${PUBLIC_SETTINGS_FILE}" ]; then' "$SAVE_FILE" || fail 'public symlink publication guard missing'
grep -Fq '_save_public_status="failed"' "$SAVE_FILE" || fail 'public publication failure is not represented'
grep -Fq 'public-settings-publication-failed' "$SAVE_FILE" || fail 'public publication failure acknowledgement missing'

# Normal Save retains the draft until acknowledgement, then clears it before
# reloading the authoritative settings so the final visible form is populated.
# A structured partial acknowledgement can still prove MAIN persistence (for
# example public publication failed while durable node convergence is pending),
# so it must not be flattened into a false failed Save.
save_line=$(grep -n "Clearing form fields" "$UI_FILE" | tail -n 1 | cut -d: -f1)
ack_line=$(grep -n "waitForVerifiedActionResult" "$UI_FILE" | tail -n 1 | cut -d: -f1)
reload_line=$(grep -n "const reloaded = await loadSettings()" "$UI_FILE" | tail -n 1 | cut -d: -f1)
[ "$save_line" -gt "$ack_line" ] || fail 'normal Save clears draft before acknowledgement'
[ "$save_line" -lt "$reload_line" ] || fail 'normal Save does not clear draft before authoritative reload'
grep -Fq "function normalizeSettingsSaveAcknowledgement(verifiedAck)" "$UI_FILE" || fail 'structured Save acknowledgement parser missing'
grep -Fq "function unwrapVerifiedActionAcknowledgement(verifiedAck)" "$UI_FILE" || fail 'verified Save wrapper unwrapping helper missing'
grep -Fq "const result = acknowledgement ? acknowledgement.result : {};" "$UI_FILE" || fail 'Save acknowledgement does not explicitly unwrap the action payload'
grep -Fq "wrapperStatus !== acknowledgementStatus" "$UI_FILE" || fail 'Save acknowledgement accepts mismatched verified-wrapper state'
grep -Fq "String(result.local_saved || '') !== '1'" "$UI_FILE" || fail 'Save acknowledgement no longer requires authoritative MAIN persistence'
grep -Fq "publicSettings: result.public_settings === 'failed' ? 'failed' : 'ok'" "$UI_FILE" || fail 'public publication failure is not kept separate from node convergence'
grep -Fq "nodeSyncStatus: result.node_sync ? String(result.node_sync) : 'ok'" "$UI_FILE" || fail 'node convergence status is not preserved from structured acknowledgement'
reject_line=$(grep -n "if (!acknowledged.ok)" "$UI_FILE" | tail -n 1 | cut -d: -f1)
[ "$reject_line" -lt "$save_line" ] || fail 'unconfirmed MAIN Save can reach draft clearing'
grep -Fq "Client metadata apply did not reach a terminal refresh; keeping the editor draft." "$UI_FILE" || fail 'ClientMeta timeout does not retain draft'

# N4: Explicit EXIT propagation and trap-before-export ordering in save_settings.sh.
grep -Fq "trap '_save_release_lock; _save_exit_final=\$?; trap - EXIT; exit \"\$_save_exit_final\"' EXIT" "$SAVE_FILE" || fail 'save_settings.sh EXIT trap does not explicitly propagate _save_release_lock'
_save_trap_line=$(grep -n "_save_action_lock_trap_installed=1" "$SAVE_FILE" | head -n 1 | cut -d: -f1)
_save_export_line=$(grep -n "merv_action_lock_export_child_context" "$SAVE_FILE" | head -n 1 | cut -d: -f1)
[ -n "$_save_trap_line" ] && [ -n "$_save_export_line" ] && [ "$_save_trap_line" -lt "$_save_export_line" ] || \
    fail 'save_settings.sh must install EXIT trap before merv_action_lock_export_child_context'

printf 'SETTINGS_SAVE_TRANSACTION_CONTRACT_OK\n'

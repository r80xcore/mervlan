#!/bin/sh
# GROUP=SETTINGS CORE
# COLLISION=8
# Runtime R3 fault-injection fixture.  The setter and finalization snippets
# are extracted verbatim from save_settings.sh; only JSON/log/sync operations
# are stubbed so this test exercises the production transaction seam.

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
BASE_DIR=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
SAVE_FILE="$BASE_DIR/functions/save_settings.sh"
export BASE_DIR
ROOT="${TMPDIR:-/tmp}/mervlan-save-transaction-runtime.$$"
mkdir -p "$ROOT/settings" "$ROOT/public/settings" "$ROOT/bin"
trap 'rm -rf "$ROOT"' 0 1 2 3 15

AUTH="$ROOT/settings/settings.json"
OLD="$ROOT/old.json"
CAND="$ROOT/settings/candidate.json"
TMP_KV="$ROOT/tmp.kv"
TMP_SORTED="$ROOT/tmp.sorted"
TMP_JSON="$ROOT/tmp.public.json"
TMP_OVERRIDE="$ROOT/tmp.override"
TMP_CLIENTMETA="$ROOT/tmp.clientmeta"
TMP_NORMAL="$ROOT/tmp.normal"
STATUS="$ROOT/status"
PUBLIC_SETTINGS_DIR="$ROOT/public/settings"
PUBLIC_SETTINGS_FILE="$PUBLIC_SETTINGS_DIR/settings.json"
SETTINGS_FILE="$AUTH"
SETTINGSDIR="$ROOT/settings"
RESULTDIR="$ROOT"
MERV_MAX_NODES=10
MERV_IDENTITY_NONCE='runtime.1.1.1'
MERV_STATE_ROOT="$ROOT/state"
PUBLIC_MERV_BASE="$ROOT/public"
SAVE_SCOPE=full

printf '%s\n' '{"General":{"AUTO_SYNC_SETTINGS":"1"},"Hardware_Override":{"MAIN":{"MAP_OVERRIDE":"0"}},"ClientMeta":{"MAC_SHIELD_OVERRIDES":"","CLIENT_NAME_OVERRIDES":""}}' > "$OLD"

# Pull exact production snippets.  The test must fail if the source markers
# move or either seam becomes empty.
SETTERS="$ROOT/setters.sh"
FINALIZE="$ROOT/finalize.sh"
sed -n '/^save_candidate_is_empty_object() {/,/^rm -f "${TMP_OVERRIDE}" "${TMP_CLIENTMETA}" "${TMP_NORMAL}"/p' "$SAVE_FILE" > "$SETTERS"
awk '
    /^chmod 600 "\$[{]_save_candidate[}]"/ { seen++; if (seen == 2) emit=1 }
    emit { print }
    emit && /^# STEP 6/ { exit }
' "$SAVE_FILE" | sed '$d' > "$FINALIZE"
[ -s "$SETTERS" ] || { printf 'FAIL: setter seam extraction\n' >&2; exit 1; }
[ -s "$FINALIZE" ] || { printf 'FAIL: finalization seam extraction\n' >&2; exit 1; }

log_noop() { :; }

run_setter_case() {
    case_name="$1"
    fault="$2"
    cp "$OLD" "$AUTH"
    cp "$AUTH" "$CAND"
    : > "$TMP_KV"; : > "$TMP_JSON"; : > "$TMP_OVERRIDE"; : > "$TMP_CLIENTMETA"; : > "$TMP_NORMAL"
    case "$case_name" in
        normal|normal_noop)
            SAVE_SCOPE=normal
            printf 'AUTO_SYNC_SETTINGS\t0\n' > "$TMP_SORTED"
            ;;
        override|override_noop)
            SAVE_SCOPE=override
            printf 'OVERRIDE_MAIN_MAP_OVERRIDE\t1\n' > "$TMP_OVERRIDE"
            : > "$TMP_SORTED"
            ;;
        clientmeta)
            SAVE_SCOPE=clientmeta
            printf 'MAC_SHIELD_OVERRIDES\tAA:BB:CC:DD:EE:FF\n' > "$TMP_CLIENTMETA"
            : > "$TMP_SORTED"
            ;;
    esac
    _save_candidate="$CAND"
    export case_name fault SAVE_SCOPE AUTH CAND SETTINGS_FILE SETTINGSDIR RESULTDIR
    export _save_candidate MERV_IDENTITY_NONCE SETTERS
    export TMP_KV TMP_SORTED TMP_JSON TMP_OVERRIDE TMP_CLIENTMETA TMP_NORMAL
    set +e
    sh -c '
        . "$BASE_DIR/settings/lib_json.sh"
        error() { :; }; warn() { :; }; info() { :; }
        json_apply_batch() {
            case "$fault" in
                normal|general|override|clientmeta) return 1 ;;
                noop) return 0 ;;
            esac
            printf "%s\n" '\''{"new":"batch"}'\'' > "$2"
        }
        . "$SETTERS"
    '
    rc=$?
    set -e
    [ "$rc" -ne 0 ] || { printf 'FAIL: %s setter fault unexpectedly succeeded\n' "$case_name" >&2; exit 1; }
    cmp -s "$AUTH" "$OLD" || { printf 'FAIL: %s setter changed authoritative bytes\n' "$case_name" >&2; exit 1; }
}

run_setter_case normal normal
run_setter_case override override
run_setter_case clientmeta clientmeta
run_setter_case normal_noop noop
run_setter_case override_noop noop

run_missing_section_case() {
    section="$1"
    cp "$OLD" "$AUTH"
    : > "$TMP_KV"; : > "$TMP_JSON"; : > "$TMP_OVERRIDE"; : > "$TMP_CLIENTMETA"; : > "$TMP_NORMAL"
    if [ "$section" = general ]; then
        cat > "$CAND" <<'EOF'
{
  "ClientMeta": {
    "MAC_SHIELD_OVERRIDES": "",
    "CLIENT_NAME_OVERRIDES": ""
  }
}
EOF
        SAVE_SCOPE=normal
        printf 'AUTO_SYNC_SETTINGS\t0\n' > "$TMP_SORTED"
    else
        cat > "$CAND" <<'EOF'
{
  "General": {
    "AUTO_SYNC_SETTINGS": "1"
  }
}
EOF
        SAVE_SCOPE=override
        printf 'OVERRIDE_MAIN_MAP_OVERRIDE\t1\n' > "$TMP_OVERRIDE"
        : > "$TMP_SORTED"
    fi
    _save_candidate="$CAND"
    export section SAVE_SCOPE _save_candidate MERV_IDENTITY_NONCE SETTERS
    export TMP_KV TMP_SORTED TMP_JSON TMP_OVERRIDE TMP_CLIENTMETA TMP_NORMAL
    set +e
    sh -c '
        . "$BASE_DIR/settings/lib_json.sh"
        error() { :; }; warn() { :; }; info() { :; }
        json_apply_kv_file() { :; }
        . "$SETTERS"
    '
    rc=$?
    set -e
    [ "$rc" -eq 0 ] || { printf 'FAIL: missing %s section migration failed\n' "$section" >&2; exit 1; }
    if [ "$section" = general ]; then
        grep -q '"General"' "$CAND" || { printf 'FAIL: General section was not seeded\n' >&2; exit 1; }
        grep -q '"AUTO_SYNC_SETTINGS": "0"' "$CAND" || { printf 'FAIL: General value was not verified\n' >&2; exit 1; }
    else
        grep -q '"Hardware_Override"' "$CAND" || { printf 'FAIL: Hardware_Override section was not seeded\n' >&2; exit 1; }
        grep -q '"MAP_OVERRIDE": "1"' "$CAND" || { printf 'FAIL: Hardware_Override value was not verified\n' >&2; exit 1; }
    fi
    cmp -s "$AUTH" "$OLD" || { printf 'FAIL: missing %s migration touched authoritative bytes\n' "$section" >&2; exit 1; }
}

run_missing_section_case general
run_missing_section_case hardware

run_empty_candidate_case() {
    section="$1"
    cp "$OLD" "$AUTH"
    printf '{\n}\n' > "$CAND"
    : > "$TMP_KV"; : > "$TMP_SORTED"; : > "$TMP_OVERRIDE"; : > "$TMP_CLIENTMETA"; : > "$TMP_NORMAL"
    case "$section" in
        general)
            SAVE_SCOPE=normal
            printf 'AUTO_SYNC_SETTINGS\t0\n' > "$TMP_SORTED"
            ;;
        hardware)
            SAVE_SCOPE=override
            printf 'OVERRIDE_MAIN_MAP_OVERRIDE\t1\n' > "$TMP_OVERRIDE"
            ;;
        clientmeta)
            SAVE_SCOPE=clientmeta
            printf 'MAC_SHIELD_OVERRIDES\tAA:BB:CC:DD:EE:FF\n' > "$TMP_CLIENTMETA"
            ;;
    esac
    _save_candidate="$CAND"
    export SAVE_SCOPE _save_candidate MERV_IDENTITY_NONCE SETTERS
    export TMP_KV TMP_SORTED TMP_JSON TMP_OVERRIDE TMP_CLIENTMETA TMP_NORMAL
    set +e
    sh -c '
        . "$BASE_DIR/settings/lib_json.sh"
        error() { :; }; warn() { :; }; info() { :; }
        json_apply_kv_file() { :; }
        . "$SETTERS"
        json_validate_file "$CAND"
    '
    rc=$?
    set -e
    [ "$rc" -eq 0 ] || { printf 'FAIL: formatted-empty %s migration produced invalid JSON\n' "$section" >&2; exit 1; }
    case "$section" in
        general) grep -q '"AUTO_SYNC_SETTINGS": "0"' "$CAND" || { printf 'FAIL: formatted-empty General value missing\n' >&2; exit 1; } ;;
        hardware) grep -q '"MAP_OVERRIDE": "1"' "$CAND" || { printf 'FAIL: formatted-empty Hardware_Override value missing\n' >&2; exit 1; } ;;
        clientmeta) grep -q '"MAC_SHIELD_OVERRIDES": "AA:BB:CC:DD:EE:FF"' "$CAND" || { printf 'FAIL: formatted-empty ClientMeta value missing\n' >&2; exit 1; } ;;
    esac
    cmp -s "$AUTH" "$OLD" || { printf 'FAIL: formatted-empty %s migration touched authoritative bytes\n' "$section" >&2; exit 1; }
}

run_empty_candidate_case general
run_empty_candidate_case hardware
run_empty_candidate_case clientmeta

run_finalize_case() {
    fault="$1"
    expect_rc="$2"
    public_fault="${3:-0}"
    cp "$OLD" "$AUTH"
    printf '%s\n' '{"new":"committed"}' > "$CAND"
    : > "$TMP_KV"; : > "$TMP_SORTED"; : > "$TMP_JSON"
    rm -f "$PUBLIC_SETTINGS_FILE" "$STATUS"
    _save_candidate="$CAND"
    export fault public_fault AUTH CAND SETTINGS_FILE SETTINGSDIR RESULTDIR STATUS
    export _save_candidate FINALIZE
    export TMP_KV TMP_SORTED TMP_JSON TMP_OVERRIDE TMP_CLIENTMETA TMP_NORMAL
    export PUBLIC_MERV_BASE PUBLIC_SETTINGS_DIR PUBLIC_SETTINGS_FILE
    set +e
    sh -c '
        error() { :; }; warn() { :; }; info() { :; }
        merv_settings_node_sync_digest() { return 1; }
        json_validate_file() { [ "$fault" != validate ]; }
        chmod() { [ "$fault" = chmod ] && return 1; command chmod "$@"; }
        mv() { [ "$fault" = rename ] && return 1; command mv "$@"; }
        cp() {
            if [ "$public_fault" = 1 ] && [ "$2" = "$PUBLIC_SETTINGS_FILE" ]; then return 1; fi
            command cp "$@"
        }
        . "$FINALIZE"
        printf "%s\n" "${_save_public_status:-unset}" > "$STATUS"
    '
    rc=$?
    set -e
    if [ "$expect_rc" = 0 ]; then
        [ "$rc" -eq 0 ] || { printf 'FAIL: finalization unexpectedly failed (%s)\n' "$fault" >&2; exit 1; }
    else
        [ "$rc" -ne 0 ] || { printf 'FAIL: finalization fault unexpectedly succeeded (%s)\n' "$fault" >&2; exit 1; }
    fi
    if [ "$expect_rc" = 0 ]; then
        [ "$(cat "$AUTH")" = '{"new":"committed"}' ] || { printf 'FAIL: committed bytes are not all-new (%s)\n' "$fault" >&2; exit 1; }
    else
        cmp -s "$AUTH" "$OLD" || { printf 'FAIL: pre-commit fault changed authoritative bytes (%s)\n' "$fault" >&2; exit 1; }
    fi
}

run_finalize_case validate 1
run_finalize_case chmod 1
run_finalize_case rename 1
run_finalize_case none 0 0

# Publication failure is post-commit: bytes are new, status is failed, and
# the production Step 6 guard must not invoke node synchronization.
run_finalize_case none 0 1
[ "$(cat "$STATUS")" = failed ] || { printf 'FAIL: publication failure was not truthful\n' >&2; exit 1; }
[ ! -e "$ROOT/node-sync-called" ] || { printf 'FAIL: node sync ran after publication failure\n' >&2; exit 1; }

# N4: Real save_settings.sh cleanup/finalization paths (direct self-owned,
# failed child-context export, existing failure + cleanup failure, and
# dispatcher-owned staged acknowledgement).
run_n4_save_case() {
    _n4_name="$1"
    _n4_mode="$2"
    _n4_dir="$ROOT/n4_${_n4_name}"
    mkdir -p "$_n4_dir/settings" "$_n4_dir/functions" "$_n4_dir/results" "$_n4_dir/locks" "$_n4_dir/public/settings" "$_n4_dir/state" "$_n4_dir/tmp"
    cp "$BASE_DIR/functions/save_settings.sh" "$_n4_dir/functions/save_settings.sh"
    cp "$BASE_DIR/settings/lib_json.sh" "$_n4_dir/settings/lib_json.sh"
    cp "$BASE_DIR/settings/lib_identity.sh" "$_n4_dir/settings/lib_identity.sh"
    printf '{\n  "General": {\n    "DEBUG": "0"\n  }\n}\n' > "$_n4_dir/settings/settings.json"
    if [ "$_n4_mode" != "missing_custom" ]; then
        printf 'vlanmgr_SAVE_SCOPE clientmeta\nvlanmgr_MAC_SHIELD_OVERRIDES \n' > "$_n4_dir/custom_settings.txt"
    fi
    cat > "$_n4_dir/settings/var_settings.sh" <<EOF
VAR_SETTINGS_LOADED=1
TMPDIR="$_n4_dir/tmp"
LOCKDIR="$_n4_dir/locks"
RESULTDIR="$_n4_dir/results"
SETTINGSDIR="$_n4_dir/settings"
SETTINGS_FILE="$_n4_dir/settings/settings.json"
HW_SETTINGS_FILE="$_n4_dir/settings/settings.json"
CUSTOM_SETTINGS_FILE="$_n4_dir/custom_settings.txt"
PUBLIC_MERV_BASE="$_n4_dir/public"
PUBLIC_SETTINGS_DIR="$_n4_dir/public/settings"
PUBLIC_SETTINGS_FILE="$_n4_dir/public/settings/settings.json"
MERV_STATE_ROOT="$_n4_dir/state"
export TMPDIR LOCKDIR RESULTDIR SETTINGSDIR SETTINGS_FILE HW_SETTINGS_FILE CUSTOM_SETTINGS_FILE PUBLIC_MERV_BASE PUBLIC_SETTINGS_DIR PUBLIC_SETTINGS_FILE MERV_STATE_ROOT
EOF
    cat > "$_n4_dir/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
info() { :; }; warn() { :; }; error() { :; }
EOF
    cat > "$_n4_dir/settings/lib_ssh.sh" <<'EOF'
LIB_SSH_LOADED=1
EOF
    cat > "$_n4_dir/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
EOF
    cat > "$_n4_dir/settings/lib_settings_reconcile.sh" <<'EOF'
LIB_SETTINGS_RECONCILE_LOADED=1
EOF
    cat > "$_n4_dir/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF
    cat > "$_n4_dir/settings/lib_action_ack.sh" <<EOF
LIB_ACTION_ACK_LOADED=1
action_ack_ok() { printf 'direct_ok|%s|%s\n' "\$3" "\$4" >> "$_n4_dir/acks.log"; }
action_ack_partial() { printf 'direct_partial|%s|%s\n' "\$3" "\$4" >> "$_n4_dir/acks.log"; }
action_ack_error() { printf 'direct_error|%s|%s|%s\n' "\$3" "\$4" "\$6" >> "$_n4_dir/acks.log"; }
action_ack_stage_ok() { printf 'stage_ok|%s|%s\n' "\$3" "\$4" >> "$_n4_dir/acks.log"; }
action_ack_stage_partial() { printf 'stage_partial|%s|%s\n' "\$3" "\$4" >> "$_n4_dir/acks.log"; }
EOF
    cat > "$_n4_dir/settings/lib_action_progress.sh" <<EOF
LIB_ACTION_PROGRESS_LOADED=1
merv_action_progress_init() { :; }
merv_action_progress_complete() { printf 'complete|%s\n' "\$1" >> "$_n4_dir/progress.log"; }
merv_action_progress_fail() { printf 'fail|%s\n' "\$1" >> "$_n4_dir/progress.log"; }
EOF
    cat > "$_n4_dir/settings/lib_action_lock.sh" <<EOF
LIB_ACTION_LOCK_LOADED=1
merv_action_lock_enter() {
    MERV_ACTION_LOCK_MODE="\${TEST_LOCK_MODE:-self}"
    MERV_ACTION_LOCK_NONCE="n4-nonce"
    MERV_ACTION_LOCK_START="123"
    printf 'enter\n' >> "$_n4_dir/lock.log"
    return 0
}
merv_action_lock_export_child_context() {
    printf 'export\n' >> "$_n4_dir/lock.log"
    [ "\${TEST_FAIL_EXPORT:-0}" = 1 ] && return 1
    return 0
}
merv_action_lock_leave() {
    printf 'leave|%s\n' "\$4" >> "$_n4_dir/lock.log"
    [ "\${TEST_FAIL_LEAVE:-0}" = 1 ] && return 1
    return 0
}
EOF
}

# N4a: Direct self-owned Save with lock cleanup failure after successful persistence.
run_n4_save_case direct_cleanup_fail ok
set +e
MERV_BASE="$ROOT/n4_direct_cleanup_fail" MERV_PROGRESS_TOKEN="tok.n4a" TEST_FAIL_LEAVE=1 \
    sh "$ROOT/n4_direct_cleanup_fail/functions/save_settings.sh" >/dev/null 2>&1
_rc=$?
set -e
[ "$_rc" -eq 75 ] || { printf 'FAIL: direct Save cleanup failure exited %s, expected 75\n' "$_rc" >&2; exit 1; }
grep -Fq 'direct_error|{"local_saved":"1","node_sync":"skipped"}|' "$ROOT/n4_direct_cleanup_fail/acks.log" || { printf 'FAIL: missing cleanup error ack\n' >&2; exit 1; }
grep -Fq '|action-lock-cleanup-failed' "$ROOT/n4_direct_cleanup_fail/acks.log" || { printf 'FAIL: missing cleanup error code\n' >&2; exit 1; }
! grep -Fq 'direct_ok|' "$ROOT/n4_direct_cleanup_fail/acks.log" || { printf 'FAIL: direct Save published ok before cleanup\n' >&2; exit 1; }
! grep -Fq 'complete|' "$ROOT/n4_direct_cleanup_fail/progress.log" || { printf 'FAIL: direct Save published progress complete before cleanup\n' >&2; exit 1; }
grep -Fq 'fail|Settings were saved, but action-lock cleanup failed' "$ROOT/n4_direct_cleanup_fail/progress.log" || { printf 'FAIL: missing cleanup progress fail\n' >&2; exit 1; }

# N4b: Failed child-context export must still run merv_action_lock_leave (no lock leak).
run_n4_save_case export_fail ok
set +e
MERV_BASE="$ROOT/n4_export_fail" MERV_PROGRESS_TOKEN="tok.n4b" TEST_FAIL_EXPORT=1 \
    sh "$ROOT/n4_export_fail/functions/save_settings.sh" >/dev/null 2>&1
_rc=$?
set -e
[ "$_rc" -eq 75 ] || { printf 'FAIL: export failure exited %s, expected 75\n' "$_rc" >&2; exit 1; }
grep -Fq 'leave|self' "$ROOT/n4_export_fail/lock.log" || { printf 'FAIL: export failure leaked acquired Action lock\n' >&2; exit 1; }

# N4c: Existing pre-commit failure + lock cleanup failure preserves original rc=1
# and must not claim local_saved="1".
run_n4_save_case precommit_and_cleanup_fail missing_custom
set +e
MERV_BASE="$ROOT/n4_precommit_and_cleanup_fail" MERV_PROGRESS_TOKEN="tok.n4c" TEST_FAIL_LEAVE=1 \
    sh "$ROOT/n4_precommit_and_cleanup_fail/functions/save_settings.sh" >/dev/null 2>&1
_rc=$?
set -e
[ "$_rc" -eq 1 ] || { printf 'FAIL: pre-commit + cleanup failure exited %s, expected 1\n' "$_rc" >&2; exit 1; }
[ ! -f "$ROOT/n4_precommit_and_cleanup_fail/acks.log" ] || ! grep -Fq '"local_saved":"1"' "$ROOT/n4_precommit_and_cleanup_fail/acks.log" || { printf 'FAIL: pre-commit failure falsely claimed local_saved=1\n' >&2; exit 1; }

# N4d: Dispatcher-owned staged Save stages ack without direct publication.
run_n4_save_case dispatcher_staged ok
set +e
MERV_BASE="$ROOT/n4_dispatcher_staged" MERV_PROGRESS_TOKEN="tok.n4d" MERV_ACTION_ACK_STAGE=1 TEST_LOCK_MODE=parent \
    sh "$ROOT/n4_dispatcher_staged/functions/save_settings.sh" >/dev/null 2>&1
_rc=$?
set -e
[ "$_rc" -eq 0 ] || { printf 'FAIL: dispatcher staged Save exited %s\n' "$_rc" >&2; exit 1; }
grep -Fq 'stage_ok|{"local_saved":"1"' "$ROOT/n4_dispatcher_staged/acks.log" || { printf 'FAIL: dispatcher Save did not stage ok ack\n' >&2; exit 1; }
! grep -Fq 'direct_ok|' "$ROOT/n4_dispatcher_staged/acks.log" || { printf 'FAIL: dispatcher Save published direct ok instead of staging\n' >&2; exit 1; }

printf 'SETTINGS_SAVE_TRANSACTION_RUNTIME_OK\n'

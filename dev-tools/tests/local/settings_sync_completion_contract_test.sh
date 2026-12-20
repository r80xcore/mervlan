#!/bin/sh
# GROUP=SETTINGS NODES CORE WEBUI SSH
# COLLISION=2 5
# Exercise production Sync cleanup and service-event publication in isolated host state.

set -u
BASE=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-sync-completion.XXXXXX") || exit 1
trap 'rm -rf "$ROOT"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assertions=0
check() {
    label=$1
    shift
    assertions=$((assertions + 1))
    "$@" || fail "$label"
}
absent() { [ ! -e "$1" ]; }
has() { grep -Fq -- "$1" "$2"; }
before() {
    first=$(grep -n -x "$1" "$TIMELINE" | head -n 1 | cut -d: -f1)
    second=$(grep -n -x "$2" "$TIMELINE" | head -n 1 | cut -d: -f1)
    [ -n "$first" ] && [ -n "$second" ] && [ "$first" -lt "$second" ]
}

MERV_BASE="$ROOT/runtime"
mkdir -p "$MERV_BASE/functions" "$MERV_BASE/settings" "$ROOT/bin" || exit 1
cp "$BASE/settings/lib_identity.sh" "$MERV_BASE/settings/" || exit 1
if [ -n "${MERV_TEST_WORKER_SHELL:-}" ]; then
    ln -s "$MERV_TEST_WORKER_SHELL" "$ROOT/bin/sh" || exit 1
    PATH="$ROOT/bin:$PATH"
    export PATH
fi
export MERV_BASE BASE ROOT
sed -n '/^dispatch_if_executable() {$/,/^}$/p' "$BASE/functions/service-event-handler.sh" > "$ROOT/dispatch.sh"
sed -n '/^sync_settings_reconcile_finish() {$/,/^}$/p; /^sync_stage_outcome() {$/,/^}$/p; /^_cleanup_sync_tmp() {$/,/^}$/p' \
    "$BASE/functions/sync_nodes.sh" > "$ROOT/cleanup.sh"
sed -n '/^SYNC_ACK_STAGE=0$/,/^SYNC_DEFERRED=0$/p' "$BASE/functions/sync_nodes.sh" > "$ROOT/enable.sh"
sed -n '/^sync_settings_reconcile_capture() {$/,/^}$/p' "$BASE/functions/sync_nodes.sh" > "$ROOT/capture.sh"
sed -n '/^# Automatic wakes are conditional/,/^# ====/{ /^# ====/!p; }' \
    "$BASE/functions/sync_nodes.sh" > "$ROOT/auto-gate.sh"

sed -n '/^get_node_ips() {$/,/^# Probe and validate the complete configured set/p' "$BASE/functions/sync_nodes.sh" |
    sed '$d' > "$ROOT/discovery.sh"
sed -n '/^    _sync_trust_rc=\$?$/,/^    \[ -s "\$_sync_endpoint_map" \] || {/p' "$BASE/functions/sync_nodes.sh" |
    sed '$d' > "$ROOT/trust-call.sh"
sed -n '/^trust_probe_silent_on_verified() {$/,/^}$/p' "$BASE/functions/ssh_trust_action.sh" > "$ROOT/trust-policy.sh"
check 'production worker cleanup extracts' test -s "$ROOT/cleanup.sh"
check 'production stage authorization extracts' test -s "$ROOT/enable.sh"
check 'production nested trust call extracts' test -s "$ROOT/trust-call.sh"
. "$ROOT/dispatch.sh"

# Trace real ACK atomic writes. Inject failure only at the latest-result copy,
# after the per-token result is visible.
cat > "$ROOT/trace-mv.sh" <<'SH'
mv() {
    case "$3" in
        "$ACTION_ACK_FILE")
            [ "${FAIL_SIDE_COPY:-0}" -eq 0 ] || return 1
            ;;
        "$ACTION_ACK_DIR/"*)
            command mv "$@" || return 1
            printf '%s\n' public-per-token >> "$TIMELINE"
            return 0
            ;;
        "$ACTION_ACK_PENDING_DIR/"*)
            command mv "$@" || return 1
            printf '%s\n' private-stage >> "$TIMELINE"
            return 0
            ;;
    esac
    command mv "$@"
}
SH

cat > "$MERV_BASE/functions/sync_nodes.sh" <<'SH'
#!/bin/sh
. "$BASE/settings/lib_action_ack.sh"
. "$BASE/settings/lib_settings_reconcile.sh"
. "$ROOT/trace-mv.sh"
. "$ROOT/cleanup.sh"
warn() { :; }
error() { :; }
sync_pool_state_unresolved() {
    [ "$SCENARIO" = worker-cleanup ] || { [ "$SCENARIO" = failed-abort ] && [ "${abort_attempted:-0}" = 0 ]; }
}
mnj_pool_abort_active() { abort_attempted=1; return 1; }
merv_owner_lock_release() { printf '%s\n' worker-lock-release >> "$TIMELINE"; }
merv_node_list_digest() { printf '%s\n' cksum:nodes; }
merv_settings_node_sync_digest() { printf '%s\n' md5:settings; }
MERV_ACTION_PROGRESS_ENABLED=0
SETTINGS_ONLY=1
[ "$1" != --full ] || SETTINGS_ONLY=0
_sync_action_lock_mode=parent
[ "$SCENARIO" != unauthenticated ] || _sync_action_lock_mode=self
. "$ROOT/enable.sh"
DRY_RUN=no
SYNC_RECONCILE_ACTIVE=1
SYNC_RECONCILE_VERIFIED=1
SYNC_ACK_TRANSFER_VERIFIED=1
SYNC_RECONCILE_GENERATION=1
SYNC_RECONCILE_SETTINGS_DIGEST=md5:settings
SYNC_RECONCILE_CURRENT_NODE_LIST_DIGEST=cksum:nodes
SYNC_RECONCILE_NODE_LIST_DIGEST=cksum:nodes
SYNC_RECONCILE_ATTEMPT=0
SYNC_LOCK_ACQUIRED=1
SYNC_LOCK="$MERV_STATE_ROOT/sync.lock"
SYNC_LOCK_NONCE=test-sync-owner
case "$SCENARIO" in
    auto-cleared|auto-superseded|auto-paused|auto-future)
        SETTINGS_FILE="$TMPDIR/settings.json"
        json_get_flag() { printf '1\n'; }
        merv_update_mutation_blocked() { return 1; }
        merv_maintenance_sync_context_valid() { return 1; }
        merv_owner_lock_state() { printf 'absent\n'; }
        merv_node_list() { printf '1 192.0.2.10\n'; }
        LOCKDIR="$TMPDIR/locks"
        SYNC_RECONCILE_ACTIVE=0
        SYNC_LOCK_ACQUIRED=0
        case "$SCENARIO" in
            auto-cleared) ;;
            auto-paused|auto-future)
                auto_status=paused auto_epoch=0
                [ "$SCENARIO" != auto-future ] || { auto_status=retry; auto_epoch=2147483647; }
                merv_settings_reconcile_publish md5:settings cksum:nodes "$auto_status" 0 "$auto_epoch" || exit 92
                MERV_SETTINGS_AUTO_EXPECT="$MERV_SETTINGS_RECONCILE_ID"
                ;;
            *) merv_settings_reconcile_publish md5:settings cksum:nodes pending 0 0 || exit 92 ;;
        esac
        . "$ROOT/capture.sh"
        trap '_cleanup_sync_tmp' EXIT
        . "$ROOT/auto-gate.sh"
        printf '%s\n' reached-transfer-gate >> "$TIMELINE"
        exit 93
        ;;
    inventory-*)
        SETTINGS_FILE="$TMPDIR/settings.json"
        . "$BASE/settings/lib_json.sh"
        dbg_log() { :; }
        dbg_var() { :; }
        merv_action_progress_phase() { :; }
        merv_action_progress_complete() { printf '%s\n' empty-inventory-exit >> "$TIMELINE"; }
        merv_action_progress_fail() { printf '%s\n' unconfirmed-inventory-exit >> "$TIMELINE"; }
        case "$SCENARIO" in
            inventory-missing) ;;
            inventory-empty) printf '%s\n' '{"Nodes":{}}' > "$SETTINGS_FILE" ;;
            inventory-unavailable) printf '%s\n' '{"General":{}}' > "$SETTINGS_FILE" ;;
            inventory-malformed) printf '%s\n' '{"Nodes":{' > "$SETTINGS_FILE" ;;
            inventory-shape) printf '%s\n' '{"Nodes":[]}' > "$SETTINGS_FILE" ;;
            inventory-duplicate) printf '%s\n' '{"Nodes":{"NODE1":"none","N\u004fDE1":"none"}}' > "$SETTINGS_FILE" ;;
            inventory-address) printf '%s\n' '{"Nodes":{"NODE1":"192.168.1.2"}}' > "$SETTINGS_FILE" ;;
            inventory-invalid) printf '%s\n' '{"Nodes":{"NODE1":"256.1.1.1"}}' > "$SETTINGS_FILE" ;;
            inventory-slot-object) printf '%s\n' '{"Nodes":{"NODE1":{}}}' > "$SETTINGS_FILE" ;;
            inventory-legacy) printf '%s\n' '{"NODE1":"","NODE10_IP":"none"}' > "$SETTINGS_FILE" ;;
            *) printf '%s\n' '{"General":{"AUTO_SYNC_SETTINGS":"1"},"Nodes":{"NODE1":"none","NODE2":""}}' > "$SETTINGS_FILE" ;;
        esac
        case "$SCENARIO" in
            inventory-empty|inventory-legacy) ;;
            inventory-matching|inventory-tokenless|inventory-full)
                marker_digest=$(merv_settings_node_sync_digest "$SETTINGS_FILE") || exit 92
                merv_settings_reconcile_publish "$marker_digest" cksum:nodes pending 0 0 || exit 92
                ;;
            *) merv_settings_reconcile_publish md5:prior-settings cksum:nodes pending 0 0 || exit 92 ;;
        esac
        SYNC_RECONCILE_ACTIVE=0
        SYNC_RECONCILE_VERIFIED=0
        SYNC_ACK_TRANSFER_VERIFIED=0
        . "$ROOT/capture.sh"
        sync_settings_reconcile_capture
        trap '_cleanup_sync_tmp' EXIT
        . "$ROOT/discovery.sh"
        exit 93
        ;;
esac
case "$SCENARIO" in
    no-transfer) SYNC_ACK_TRANSFER_VERIFIED=0 ;;
    missing) exit 0 ;;
    invalid)
        action_ack_stage_ok "$MERV_PROGRESS_TOKEN" sync_vlanmgr '{"sync_outcome":"verified","verified_generation":1}' 'Wrong action.' '[]'
        exit 0
        ;;
    bad-exit)
        action_ack_stage_ok "$MERV_PROGRESS_TOKEN" syncsettings_vlanmgr '{"sync_outcome":"verified","verified_generation":1}' 'Verified.' '[]'
        exit 1
        ;;
    unavailable) : ;;
    *) merv_settings_reconcile_publish md5:settings cksum:nodes running 0 0 || exit 92 ;;
esac
SYNC_RECONCILE_ID="${MERV_SETTINGS_RECONCILE_ID:-}"
if [ "$SCENARIO" = superseded ]; then
    merv_settings_reconcile_publish md5:new-settings cksum:nodes pending 0 0 || exit 92
fi
trap '_cleanup_sync_tmp' EXIT
case "$SCENARIO" in
    deferred|auto-deferred|resume-deferred)
        SYNC_RECONCILE_ACTIVE=0
        SYNC_RECONCILE_VERIFIED=0
        SYNC_DEFERRED=1
        SYNC_LOCK_ACQUIRED=0
        ;;
    failed)
        SYNC_RECONCILE_VERIFIED=0
        exit 1
        ;;
    trust-required|trust-pending|probe-verified)
        SYNC_RECONCILE_VERIFIED=0
        SYNC_PROGRESS_ACTION=syncsettings_vlanmgr
        _sync_trust_file="$TMPDIR/trust"
        false
        . "$ROOT/trust-call.sh"
        exit 93
        ;;
    interrupted)
        trap 'exit 143' TERM
        kill -TERM "$DISPATCHER_PID"
        while :; do sleep 0.1; done
        ;;
esac
exit 0
SH

cat > "$MERV_BASE/functions/ssh_trust_action.sh" <<'SH'
#!/bin/sh
. "$BASE/settings/lib_action_ack.sh"
. "$ROOT/trace-mv.sh"
. "$ROOT/trust-policy.sh"
case "$1" in
    resume)
        case "$SCENARIO" in
            resume-deferred)
                MERV_SYNC_TRUST_RESUME=1 MERV_SYNC_PROGRESS_ACTION=sshtrustresume_vlanmgr
                export MERV_SYNC_TRUST_RESUME MERV_SYNC_PROGRESS_ACTION
                exec sh "$MERV_BASE/functions/sync_nodes.sh" --settings-only
                ;;
        esac
        ;;
esac
case "$SCENARIO" in
    probe-verified)
        if trust_probe_silent_on_verified; then
            printf '%s\n' probe-silent >> "$TIMELINE"
            exit 0
        fi
        action_ack_ok "$2" "$MERV_SSH_TRUST_ACK_ACTION" '{"nodes":[]}' 'Probe verified.' '[]'
        ;;
    *)
        if ! action_ack_write "$2" "$MERV_SSH_TRUST_ACK_ACTION" "ssh_trust_${SCENARIO#trust-}" \
            '{"pending_id":"p.test-request"}' 'Review the requested keys.' '[]'; then
            action_ack_error "$2" sshtrustprobe_vlanmgr '{}' 'Probe fallback.' '[]' ssh-trust-error
            exit 75
        fi
        ;;
esac
SH
cat > "$MERV_BASE/functions/save_settings.sh" <<'SH'
#!/bin/sh
. "$BASE/settings/lib_action_ack.sh"
. "$ROOT/trace-mv.sh"
[ "$SCENARIO" != save-failed ] || exit 1
case "$SCENARIO" in
    save-legacy) : ;;
    save-no-work) action_ack_stage_ok "$MERV_PROGRESS_TOKEN" save_vlanmgr '{"local_saved":"1","node_sync":"skipped-local-only"}' 'Saved.' '[]' ;;
    save-intent-failed)
        action_ack_stage_partial "$MERV_PROGRESS_TOKEN" save_vlanmgr \
            '{"local_saved":"1","node_sync":"failed","node_sync_generation":"0","save_scope":"normal"}' \
            'Settings saved locally; node settings intent was not published.' '[]'
        ;;
    save-normal)
        action_ack_stage_ok "$MERV_PROGRESS_TOKEN" save_vlanmgr \
            '{"local_saved":"1","node_sync":"pending","node_sync_generation":"1","save_scope":"normal","obligation_id":"123.12.321.1","sync_token":"auto.123.12.321.2"}' \
            'Settings saved; node synchronization is queued.' '[]'
        ;;
    save-legacy-receipt)
        action_ack_stage_ok "$MERV_PROGRESS_TOKEN" save_vlanmgr \
            '{"local_saved":"1","node_sync":"pending","node_sync_generation":"1","obligation_id":"123.12.321.1"}' \
            'Legacy pending Save.' '[]'
        ;;
    save-apmo)
        action_ack_stage_partial "$MERV_PROGRESS_TOKEN" save_vlanmgr \
            '{"local_saved":"1","public_settings":"failed","node_sync":"pending","node_sync_generation":"1","obligation_id":"123.12.321.1","save_scope":"override"}' \
            'WebUI publication failed.' '[]'
        ;;
    *)
        action_ack_stage_partial "$MERV_PROGRESS_TOKEN" save_vlanmgr \
            '{"local_saved":"1","public_settings":"failed","node_sync":"pending","node_sync_generation":"1","save_scope":"full","obligation_id":"123.12.321.1","sync_token":"auto.123.12.321.2"}' \
            'WebUI publication failed.' '[]'
        ;;
esac
SH
cat > "$MERV_BASE/functions/settings_reconcile.sh" <<'SH'
#!/bin/sh
[ -z "${MERV_PROGRESS_TOKEN:-}${MERV_ACTION_LOCK_PARENT_HELD:-}" ] || exit 93
printf '%s\n' "$*" >> "$TIMELINE"
SH
logger() { :; }
merv_action_progress_init() { :; }
merv_action_progress_fail() { :; }
get_progress_action_token() { printf '%s\n' "$TOKEN"; }
get_progress_request_token() { :; }
get_verified_action_token() { printf '%s\n' "$TOKEN"; }
merv_identity_nonce_valid() { [ "$1" = test-global-owner ]; }
merv_action_lock_enter() {
    MERV_ACTION_LOCK_MODE=self
    MERV_ACTION_LOCK_START=1
    case "$1" in
        "$MERV_ACTION_LOCK_PATH")
            case "$SCENARIO" in admission|auto-busy) return 3 ;; esac
            case "$SCENARIO" in
                save-*) MERV_ACTION_LOCK_NONCE=123.12.321.2 ;;
                *) MERV_ACTION_LOCK_NONCE=test-global-owner ;;
            esac
            ;;
        *) MERV_ACTION_LOCK_NONCE=test-event-owner ;;
    esac
}
merv_action_lock_export_child_context() {
    MERV_ACTION_LOCK_PARENT_HELD=1
    MERV_ACTION_LOCK_PARENT_PID=$$
    MERV_ACTION_LOCK_PARENT_START=1
    MERV_ACTION_LOCK_PARENT_NONCE=test-global-owner
}
merv_identity_proc_start() { [ "$SCENARIO" != identity ] || return 1; printf '%s\n' 1; }
merv_identity_matches() { kill -0 "$1" 2>/dev/null; }
merv_action_lock_leave() {
    case "$1" in
        "$MERV_ACTION_LOCK_PATH")
            printf '%s\n' global-release >> "$TIMELINE"
            case "$SCENARIO" in release|save-cleanup-failed) return 1 ;; esac
            return 0
            ;;
        *) printf '%s\n' event-release >> "$TIMELINE"; [ "$SCENARIO" != event-release ] ;;
    esac
}
wait() {
    command wait "$@"
    wait_rc=$?
    [ "$SCENARIO" != lost-wait ] || return 127
    [ "$wait_rc" -ge 128 ] || printf '%s\n' reaped >> "$TIMELINE"
    return "$wait_rc"
}

run_case() {
    SCENARIO=$1
    case_root="$ROOT/$SCENARIO"
    TIMELINE="$case_root/timeline"
    ACK="$case_root/public/actions/$TOKEN.json"
    PENDING="$case_root/pending"
    mkdir -p "$case_root/tmp" || exit 1
    : > "$TIMELINE"
    result_rc=0
    SCENARIO="$SCENARIO" TIMELINE="$TIMELINE" ACTION_ACK_DIR="${ACK%/*}" ACTION_ACK_PENDING_DIR="$PENDING" \
        ACTION_ACK_FILE="$case_root/public/latest.json" ACTION_ACK_INTERNAL_FILE="$case_root/state/latest.json" \
        MERV_SETTINGS_RECONCILE_PUBLIC_ROOT="$case_root/public" MERV_STATE_ROOT="$case_root/state" \
        TMPDIR="$case_root/tmp" FAIL_SIDE_COPY="$2" \
        sh -c '
            . "$BASE/settings/lib_action_ack.sh"
            . "$ROOT/trace-mv.sh"
            . "$ROOT/dispatch-stubs.sh"
            DISPATCHER_PID=$$
            TOKEN=test-sync-token
            LOCKDIR="$TMPDIR/locks"
            MERV_ACTION_LOCK_PATH="$LOCKDIR/global.lock"
            RAW=syncsettings_vlanmgr_pgt_test
            arg=--settings-only
            export DISPATCHER_PID
            case "$SCENARIO" in
                collision)
                    ACTION_ACK_PENDING_DIR="$ACTION_ACK_PENDING_DIR/sync.test-global-owner" \
                        action_ack_stage_ok "$TOKEN" syncsettings_vlanmgr \
                        "{\"sync_outcome\":\"verified\",\"verified_generation\":1}" "Previous worker." "[]"
                    ;;
                tokenless|inventory-tokenless) get_progress_action_token() { :; }; RAW=syncsettings_vlanmgr ;;
                full|inventory-full) RAW=sync_vlanmgr_pgt_test; arg=--full ;;
            esac
            case "$SCENARIO" in
                auto-*)
                    RAW=syncsettings_vlanmgr
                    MERV_SETTINGS_AUTO_EXPECT=123.12.321.1 MERV_SETTINGS_AUTO_TOKEN="$TOKEN"
                    export MERV_SETTINGS_AUTO_EXPECT MERV_SETTINGS_AUTO_TOKEN
                    ;;
                save-*)
                    RAW=save_vlanmgr_pgt_test
                    [ "$SCENARIO" != save-legacy ] || RAW=save_vlanmgr
                    dispatch_if_executable "$MERV_BASE/functions/save_settings.sh"
                    save_rc=$?
                    command wait
                    exit "$save_rc"
                    ;;
                resume-*)
                    RAW=sshtrustresume_vlanmgr_vrt_test
                    dispatch_if_executable "$MERV_BASE/functions/ssh_trust_action.sh" resume "$TOKEN"
                    exit $?
                    ;;
            esac
            dispatch_if_executable "$MERV_BASE/functions/sync_nodes.sh" "$arg"
        ' || result_rc=$?
}

# Make stubs available to the isolated dispatcher process, including its real
# signal handler. POSIX shell functions are intentionally not inherited.
sed -n '/^logger() {/,/^run_case() {/p' "$0" | sed '$d' > "$ROOT/dispatch-stubs.sh"
printf '\n. "%s"\n' "$ROOT/dispatch.sh" >> "$ROOT/dispatch-stubs.sh"
TOKEN=test-sync-token

run_case verified 0
check 'clean dispatcher exit' test "$result_rc" -eq 0
check 'verified exact identity' has '"status":"ok","result":{"sync_outcome":"verified","verified_generation":1,"obligation_id":"' "$ACK"
check 'worker cleanup precedes staging' before worker-lock-release private-stage
check 'stage precedes worker reap' before private-stage reaped
check 'reap precedes event release' before reaped event-release
check 'reap precedes global release' before reaped global-release
check 'event release precedes ACK' before event-release public-per-token
check 'global release precedes ACK' before global-release public-per-token
check 'normal stage removed' absent "$PENDING/sync.test-global-owner"

for scenario in inventory-empty inventory-legacy inventory-matching inventory-nonmatching; do
    run_case "$scenario" 0
    generation=0
    [ "$scenario" != inventory-matching ] || generation=1
    check "$scenario runs the real early no-node exit" has empty-inventory-exit "$TIMELINE"
    check "$scenario settles with the supported generation" has \
        "\"status\":\"ok\",\"result\":{\"sync_outcome\":\"verified\",\"verified_generation\":$generation" "$ACK"
    check "$scenario describes the no-work outcome" has 'No configured nodes. Nothing to synchronize.' "$ACK"
    check "$scenario publishes after dispatcher release" before global-release public-per-token
done
for scenario in inventory-missing inventory-unavailable inventory-malformed inventory-shape inventory-duplicate inventory-address inventory-invalid inventory-slot-object; do
    run_case "$scenario" 0
    check "$scenario cannot verify an empty node set" has '"status":"error","result":{"sync_outcome":"unconfirmed","verified_generation":0}' "$ACK"
    check "$scenario preserves the pending generation" has 'status=pending' "$ROOT/$scenario/state/settings_reconcile.state"
    check "$scenario reports uncertain inventory" has unconfirmed-inventory-exit "$TIMELINE"
done
for scenario in inventory-tokenless inventory-full; do
    run_case "$scenario" 0
    check "$scenario retains the early no-node exit" has empty-inventory-exit "$TIMELINE"
    check "$scenario retains a zero exit status" test "$result_rc" -eq 0
    check "$scenario publishes no settings-only acknowledgement" absent "$ACK"
    check "$scenario retains the existing no-node marker clear" absent "$ROOT/$scenario/state/settings_reconcile.state"
done

run_case deferred 0
check 'deferral preserves zero exit' test "$result_rc" -eq 0
check 'deferral is a settled partial with no verified generation' has '"status":"partial","result":{"sync_outcome":"deferred","verified_generation":0}' "$ACK"
check 'deferral retains protected generation' has 'generation=1' "$ROOT/deferred/state/settings_reconcile.state"
for scenario in unavailable superseded; do
    run_case "$scenario" 0
    check "$scenario transfer with no verified generation" has '"status":"ok","result":{"sync_outcome":"verified","verified_generation":0}' "$ACK"
done

run_case failed 0
check 'worker failure preserves nonzero exit' test "$result_rc" -eq 1
check 'failure is settled after cleanup' has '"status":"error","result":{"sync_outcome":"failed","verified_generation":0}' "$ACK"
check 'failure acknowledgement follows global release' before global-release public-per-token
for scenario in worker-cleanup failed-abort no-transfer; do
    run_case "$scenario" 0
    check "$scenario may still exit zero" test "$result_rc" -eq 0
    check "$scenario reports unconfirmed" has '"status":"error","result":{"sync_outcome":"unconfirmed","verified_generation":0}' "$ACK"
done

for scenario in release event-release identity lost-wait interrupted missing invalid bad-exit collision unauthenticated tokenless full; do
    run_case "$scenario" 0
    check "$scenario never publishes an ordinary result" absent "$ACK"
    case "$scenario" in
        collision) check 'stale stage remains distinct from this request' has 'Previous worker.' "$PENDING/sync.test-global-owner/$TOKEN.json" ;;
        *) check "$scenario discards its private stage" absent "$PENDING/sync.test-global-owner" ;;
    esac
    case "$scenario" in
        release|event-release|identity) check "$scenario refuses clean dispatcher exit" test "$result_rc" -eq 75 ;;
        interrupted) check 'signal returns interrupted status' test "$result_rc" -eq 143 ;;
    esac
done

run_case admission 0
check 'admission refusal keeps the correlated busy result' has '"status":"busy"' "$ACK"
check 'admission refusal never creates a private stage' absent "$PENDING/sync.test-global-owner"

run_case secondary 1
check 'per-token result survives secondary failure' has '"sync_outcome":"verified"' "$ACK"
check 'secondary copy failed after publication' absent "$ROOT/secondary/public/latest.json"
check 'secondary failure never republishes contradictory result' test "$(grep -c -x public-per-token "$TIMELINE")" -eq 1

for scenario in trust-required trust-pending; do
    run_case "$scenario" 1
    check "$scenario challenge survives failed side copy and fallbacks" has '"pending_id":"p.test-request"' "$ACK"
    check "$scenario preserves the trust status" has "\"status\":\"ssh_trust_${scenario#trust-}\"" "$ACK"
    check "$scenario never republishes the challenge" test "$(grep -c -x public-per-token "$TIMELINE")" -eq 1
done

run_case probe-verified 0
check 'verified nested probe was silent' has probe-silent "$TIMELINE"
check 'probe success cannot turn failed preflight into successful Sync' has '"sync_outcome":"failed"' "$ACK"
check 'probe-only success never published' test "$(grep -c -x public-per-token "$TIMELINE")" -eq 1

run_case save-pending 0
check 'MAIN receipt keeps public warning and authoritative scope' has '"public_settings":"failed"' "$ACK"
check 'MAIN receipt keeps the public warning message' has 'WebUI publication failed.' "$ACK"
check 'ordinary Save receipt retains its backend scope' has '"save_scope":"full"' "$ACK"
check 'ordinary Save hands off a distinct token' has '"sync_token":"auto.123.12.321.2"' "$ACK"
check 'one backend run-wait starts for the correlated Save' test "$(grep -c '^run-wait ' "$TIMELINE")" -eq 1
check 'one backend run-wait starts after verified Save settlement' before public-per-token 'run-wait 123.12.321.1 auto.123.12.321.2'
check 'Save releases global ownership before wake' before global-release 'run-wait 123.12.321.1 auto.123.12.321.2'
run_case save-apmo 0
check 'APMO pending Save receipt retains its explicit scope' has '"save_scope":"override"' "$ACK"
check 'APMO public warning remains visible' has '"public_settings":"failed"' "$ACK"
check 'APMO public warning message remains visible' has 'WebUI publication failed.' "$ACK"
check 'APMO Save launches no immediate due or coordinator follow-up' test "$(grep -Ec '^(due|run-wait )' "$TIMELINE" || :)" -eq 0
run_case save-normal 0
check 'scoped ordinary Save keeps its explicit scope' has '"save_scope":"normal"' "$ACK"
check 'scoped ordinary Save uses its correlated backend follow-up' test "$(grep -c -x 'run-wait 123.12.321.1 auto.123.12.321.2' "$TIMELINE")" -eq 1
for scenario in save-no-work save-failed save-intent-failed save-cleanup-failed; do
    run_case "$scenario" 0
    check "$scenario starts no reconciliation follow-up" test "$(grep -Ec '^(due|run-wait )' "$TIMELINE" || :)" -eq 0
    case "$scenario" in
        save-cleanup-failed) check 'unresolved Save cleanup refuses success' test "$result_rc" -eq 75 ;;
        save-failed) check 'failed Save remains a failed worker result' test "$result_rc" -eq 1 ;;
    esac
done
run_case save-legacy 0
check 'legacy tokenless Save retains generic due servicing' test "$(grep -c -x due "$TIMELINE")" -eq 1
check 'legacy tokenless Save does not start a correlated coordinator' test "$(grep -c '^run-wait ' "$TIMELINE" || :)" -eq 0
run_case save-legacy-receipt 0
check 'legacy pending receipt without scope retains due servicing' test "$(grep -c -x due "$TIMELINE")" -eq 1

for scenario in auto-busy auto-deferred auto-future; do
    run_case "$scenario" 0
    check "$scenario is returned privately for eligible retry" test "$result_rc" -eq 76
    check "$scenario never publishes an intermediate result" absent "$ACK"
done
for scenario in auto-cleared auto-superseded auto-paused; do
    run_case "$scenario" 0
    check "$scenario stops before transfer" test "$(grep -c reached-transfer-gate "$TIMELINE")" -eq 0
    check "$scenario settles as deferred" has '"sync_outcome":"deferred"' "$ACK"
    check "$scenario settles after release" before global-release public-per-token
done
run_case resume-deferred 0
check 'settings-only resume is settled under the resume action' has '"action":"sshtrustresume_vlanmgr","status":"partial"' "$ACK"
check 'settings-only resume cannot claim success from a deferred zero exit' has '"sync_outcome":"deferred"' "$ACK"
check 'resume settles after ownership release' before global-release public-per-token

printf 'SETTINGS_SYNC_COMPLETION_CONTRACT_OK (%s assertions)\n' "$assertions"

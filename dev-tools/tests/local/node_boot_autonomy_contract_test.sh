#!/bin/sh
# GROUP=BOOT NODES
# COLLISION=8
# Exercise real settings parsing and hook writes. Device operations are fixtures.
set -eu

REPO=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
BOOT_SOURCE=${BOOT_SOURCE:-$REPO/functions/mervlan_boot.sh}
TEST_ROOT=$(mktemp -d /tmp/mervlan-node-boot.XXXXXX)
trap 'rm -rf "$TEST_ROOT"' 0
trap 'exit 1' HUP INT TERM
umask 077

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

cat > "$TEST_ROOT/cru" <<'CRU'
#!/bin/sh
printf '%s\n' "$*" >> "$CRON_STATE.calls"
case "$1" in
    a) printf '%s # %s\n' "$3" "$2" > "$CRON_STATE" ;;
    d) [ ! -e "$CRON_STATE.keep" ] && : > "$CRON_STATE" ;;
    l) cat "$CRON_STATE" ;;
    *) exit 2 ;;
esac
CRU
chmod 700 "$TEST_ROOT/cru"

reset_fixture() {
    FIXTURE="$TEST_ROOT/$1"
    mkdir -p "$FIXTURE"/active/functions "$FIXTURE"/scripts "$FIXTURE"/tmp "$FIXTURE"/locks
    printf '#!/bin/sh\n# user services hook\n' > "$FIXTURE/scripts/services-start"
    printf '#!/bin/sh\n# user event hook\n' > "$FIXTURE/scripts/service-event"
    : > "$FIXTURE/active/functions/service-event-handler.sh"
    cp "$BOOT_SOURCE" "$FIXTURE/active/functions/mervlan_boot.sh"
    : > "$FIXTURE/cron"
    NODE_FLAG=1
}

set_boot_setting() {
    {
        printf '{\n  "General": {\n    "IS_NODE": "%s"' "$NODE_FLAG"
        if [ "$#" -gt 0 ]; then
            printf ',\n    "BOOT_ENABLED": %s' "$1"
        fi
        printf '\n  }\n}\n'
    } > "$FIXTURE/settings.json"
}

run_boot_action() (
    # Match the production entry point's shell options.
    set +eu
    MERV_NODE_CONTEXT="$1"
    shift
    MERV_BASE="$FIXTURE/active"
    SCRIPTS_DIR="$FIXTURE/scripts"
    SETTINGS_FILE="$FIXTURE/settings.json"
    SETTINGSDIR="$FIXTURE"
    PUBLIC_SETTINGS_FILE="$FIXTURE/public-settings.json"
    SERVICES_START="$SCRIPTS_DIR/services-start"
    SERVICE_EVENT_WRAPPER="$SCRIPTS_DIR/service-event"
    LOCKDIR="$FIXTURE/locks"
    TMPDIR="$FIXTURE/tmp"
    TEMPLATE_LIB="$REPO/templates/mervlan_templates.sh"
    TEMPLATE_SERVICES=services-start
    TEMPLATE_SERVICES_ADDON=services-start-addon
    TEMPLATE_SERVICE_EVENT=service-event
    BOOT_SCRIPT="$MERV_BASE/functions/mervlan_boot.sh"
    SERVICE_EVENT_HANDLER="$MERV_BASE/functions/service-event-handler.sh"
    MERV_MAC_DB_ACTIVE="$FIXTURE/mac-active"
    MERV_MAC_DB_JFFS="$FIXTURE/mac-persistent"
    MERV_DISABLE_LOCKS=1
    MERV_FORCE_LOCAL=0
    MERV_SKIP_NODE_SYNC=0
    CRON_STATE="$FIXTURE/cron"
    export CRON_STATE
    VAR_SETTINGS_LOADED=1 LOG_SETTINGS_LOADED=1 LIB_SSH_LOADED=1
    LIB_OWNER_LOCK_LOADED=1 LIB_MERVQT_LOADED=1 LIB_ACTION_LOCK_LOADED=1
    LIB_UPDATE_STATE_LOADED=1 LIB_NODE_RECONCILE_LOADED=1 LIB_ACTION_ACK_LOADED=1
    unset LIB_JSON_LOADED MERV_TEMPLATE_LIB_LOADED

    info() { :; }
    warn() { printf '%s\n' "$*" >&2; }
    error() { printf '%s\n' "$*" >&2; }
    merv_has() { [ "$1" = cru ]; }
    merv_cmd() { [ "$1" = cru ] && printf '%s\n' "$TEST_ROOT/cru"; }
    merv_action_lock_enter_mutation() { MERV_ACTION_LOCK_MODE=fixture; }
    merv_node_reconcile_clear() { return 0; }
    merv_ssh_preflight_configured_nodes() { return 0; }
    get_node_ssh_user() { printf '%s\n' fixture; }
    get_node_ssh_port() { printf '%s\n' 22; }
    merv_ssh_skip_log() { :; }
    merv_ssh_exec() {
        printf '%s\n' "$1" >> "$FIXTURE/ssh.calls"
        [ "$3" = "cd '$MERV_BASE/functions' && MERV_NODE_CONTEXT=1 sh ./mervlan_boot.sh 'nodeenable'" ] || return 1
        (FIXTURE="$TEST_ROOT/remote-$1"; run_boot_action 1 nodeenable)
    }
    merv_mac_best_db() { :; }
    ebt_mac_shield_init_and_apply() { printf 'apply\n' >> "$FIXTURE/shield.calls"; }
    ebt_mac_shield_teardown() { printf 'teardown\n' >> "$FIXTURE/shield.calls"; }
    ebtables() { :; }
    merv_qt_teardown() { :; }
    nvram() { fail 'unexpected NVRAM operation'; }
    ssh() { fail 'unexpected SSH operation'; }

    . "$REPO/settings/lib_json.sh"
    . "$BOOT_SCRIPT" "$@"
)

assert_count() {
    count=$(grep -Fc "$2" "$1") || [ "$?" -eq 1 ] || fail "cannot read $1"
    [ "$count" = "$3" ] || fail "expected $3 occurrences of $2 in $1, got $count"
}

assert_manager() {
    assert_count "$FIXTURE/scripts/services-start" '### >>> MERVLAN START: services-start [tpl=services-start.v' "$1"
    for mode in shield manager cron; do
        assert_count "$FIXTURE/scripts/services-start" "mervlan_boot_wrap.sh $mode" "$1"
    done
}

assert_baseline() {
    assert_count "$FIXTURE/scripts/services-start" 'mervlan_boot_wrap.sh install' "$1"
    assert_count "$FIXTURE/scripts/service-event" '### >>> MERVLAN START: service-event [tpl=service-event.v' "$1"
    assert_count "$FIXTURE/scripts/services-start" '# user services hook' 1
    assert_count "$FIXTURE/scripts/service-event" '# user event hook' 1
}

test_direct() {
    reset_fixture direct
    set_boot_setting '"1"'
    run_boot_action 0 nodeenable || fail 'local standalone NODE setup'
    assert_manager 1
    assert_baseline 1
    cp "$FIXTURE/scripts/services-start" "$FIXTURE/expected"
    run_boot_action 1 nodeenable || fail 'repeated AiMesh NODE setup'
    cmp "$FIXTURE/expected" "$FIXTURE/scripts/services-start" || fail 'repeated setup changed the hook'
    sed -n '/MERVLAN START: services-start \[tpl=services-start\.v/,/MERVLAN END: services-start \[tpl=services-start\.v/p' \
        "$FIXTURE/expected" >> "$FIXTURE/scripts/services-start"
    run_boot_action 1 nodeenable || fail 'manager deduplication'
    assert_manager 1
    printf '%s\n' '# user hook after manager' >> "$FIXTURE/scripts/services-start"
    set_boot_setting '"0"'
    run_boot_action 1 nodeenable || fail 'direct disabled transition'
    assert_manager 0
    assert_baseline 1
    assert_count "$FIXTURE/scripts/services-start" '# user hook after manager' 1
    [ ! -e "$FIXTURE/cron.calls" ] && [ ! -e "$FIXTURE/shield.calls" ] ||
        fail 'direct setup changed immediate cron or shield state'
    reset_fixture disabled
    set_boot_setting '"0"'
    run_boot_action 1 nodeenable || fail 'fresh disabled setup'
    assert_manager 0
    assert_baseline 1
}

test_unknown() {
    reset_fixture unknown
    set_boot_setting '"1"'
    run_boot_action 1 enable || fail 'seed active manager hook'
    cp "$FIXTURE/scripts/services-start" "$FIXTURE/expected"
    for invalid in missing-file unreadable missing-key wrong-type wrong-value broken-json conflicting duplicate-empty; do
        case "$invalid" in
            missing-file) rm "$FIXTURE/settings.json" ;;
            unreadable) set_boot_setting '"0"'; chmod 000 "$FIXTURE/settings.json"
                [ ! -r "$FIXTURE/settings.json" ] || fail 'run the fixture as an unprivileged user' ;;
            missing-key) chmod 600 "$FIXTURE/settings.json"; set_boot_setting ;;
            wrong-type) set_boot_setting 0 ;;
            wrong-value) set_boot_setting '"unknown"' ;;
            broken-json) printf '{\n"BOOT_ENABLED": "0"\n' > "$FIXTURE/settings.json" ;;
            conflicting) printf '{\n"BOOT_ENABLED": "0",\n"BOOT_ENABLED": "1"\n}\n' > "$FIXTURE/settings.json" ;;
            duplicate-empty) printf '{\n"BOOT_ENABLED": "0",\n"BOOT_ENABLED": ""\n}\n' > "$FIXTURE/settings.json" ;;
        esac
        run_boot_action 1 nodeenable && fail "accepted $invalid BOOT_ENABLED"
        cmp "$FIXTURE/expected" "$FIXTURE/scripts/services-start" || fail "changed manager hook for $invalid"
    done
}

test_failures() {
    reset_fixture errors
    set_boot_setting '"1"'
    run_boot_action 1 nodeenable --local || fail 'seed baseline hooks'
    run_boot_action 1 enable || fail 'seed manager hook'
    sed '/MERVLAN END: services-start \[tpl=services-start\.v/d' "$FIXTURE/scripts/services-start" > "$FIXTURE/corrupt"
    cp "$FIXTURE/corrupt" "$FIXTURE/scripts/services-start"
    run_boot_action 1 nodeenable && fail 'reported success after manager insertion failure'
    cmp "$FIXTURE/corrupt" "$FIXTURE/scripts/services-start" || fail 'changed unmatched manager block'
    set_boot_setting '"0"'
    run_boot_action 1 nodeenable && fail 'reported success after manager removal failure'
    cmp "$FIXTURE/corrupt" "$FIXTURE/scripts/services-start" || fail 'deleted unmatched manager block'
}

test_staged() {
    reset_fixture staged
    set_boot_setting '"1"'
    run_boot_action 1 nodeenable --local || fail 'staged baseline setup'
    assert_baseline 1
    assert_manager 0
    [ ! -e "$FIXTURE/cron.calls" ] || fail 'baseline touched cron'
    run_boot_action 1 enable || fail 'explicit enable'
    assert_manager 1
    assert_count "$FIXTURE/cron" 'heal_event.sh cron' 1
    assert_count "$FIXTURE/shield.calls" apply 1
    set_boot_setting '"0"'
    run_boot_action 1 nodeenable --local || fail 'staged baseline refresh'
    assert_manager 1
    run_boot_action 1 disable || fail 'explicit disable'
    assert_manager 0
    assert_baseline 1
    assert_count "$FIXTURE/cron" 'heal_event.sh cron' 0
    assert_count "$FIXTURE/shield.calls" teardown 1
    run_boot_action 1 enable || fail 'seed complete cleanup'
    : > "$FIXTURE/cron.keep"
    run_boot_action 1 nodedisable --local && fail 'nodedisable accepted retained cron'
    assert_manager 1
    assert_baseline 1
    rm "$FIXTURE/cron.keep"
    run_boot_action 1 nodedisable --local || fail 'nodedisable cleanup'
    run_boot_action 1 nodedisable --local || fail 'repeated nodedisable cleanup'
    assert_manager 0
    assert_baseline 0
    assert_count "$FIXTURE/cron" 'heal_event.sh cron' 0
}

test_ssh() {
    reset_fixture remote-1
    set_boot_setting '"1"'
    run_boot_action 1 nodeenable --local || fail 'seed remote baseline'
    run_boot_action 1 enable || fail 'seed remote manager hook'
    sed '/MERVLAN END: services-start \[tpl=services-start\.v/d' "$FIXTURE/scripts/services-start" > "$FIXTURE/corrupt"
    cp "$FIXTURE/corrupt" "$FIXTURE/scripts/services-start"
    set_boot_setting '"0"'
    reset_fixture remote-2
    set_boot_setting '"1"'
    reset_fixture main
    NODE_FLAG=0
    set_boot_setting '"0"'
    run_boot_action 0 nodeenable --local && fail 'node setup accepted MAIN without NODE context'
    run_boot_action 0 nodeenable || fail 'no configured nodes'
    assert_manager 0
    assert_baseline 0
    printf '{\n"IS_NODE": "0",\n"NODE2": "192.0.2.2"\n}\n' > "$FIXTURE/settings.json"
    run_boot_action 0 nodeenable || fail 'ordinary Install propagation'
    (FIXTURE="$TEST_ROOT/remote-2"; assert_manager 1; assert_baseline 1) ||
        fail 'ordinary Install did not provision autonomous node boot'
    : > "$FIXTURE/ssh.calls"
    printf '{\n"IS_NODE": "0",\n"NODE1": "192.0.2.1",\n"NODE2": "192.0.2.2"\n}\n' > "$FIXTURE/settings.json"
    run_boot_action 0 nodeenable && fail 'MAIN suppressed the remote nodeenable failure'
    [ "$(cat "$FIXTURE/ssh.calls")" = "$(printf '1\n2')" ] || fail 'MAIN did not process both nodes'
    assert_baseline 0
    FIXTURE="$TEST_ROOT/remote-2"
    assert_manager 1
    assert_baseline 1
    FIXTURE="$TEST_ROOT/remote-1"
    assert_baseline 1
    cmp "$FIXTURE/corrupt" "$FIXTURE/scripts/services-start" || fail 'failed remote update changed manager hook'
}

[ "$#" -gt 0 ] || set -- direct unknown failures staged ssh
for test_case do
    case "$test_case" in
        direct|unknown|failures|staged|ssh) "test_$test_case" ;;
        *) fail "unknown case $test_case" ;;
    esac
    printf 'PASS: %s\n' "$test_case"
done
printf 'NODE_BOOT_AUTONOMY_CONTRACT_OK\n'

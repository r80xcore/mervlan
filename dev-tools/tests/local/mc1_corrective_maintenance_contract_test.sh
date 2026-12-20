#!/bin/sh
# GROUP=CORE SETTINGS HARDWARE SSH NODES MAC_SHIELD BOOT
# COLLISION=5
# Exercise MC1 entry points with local router-path and transport fixtures.
set -eu

REPO=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
ROOT=$(mktemp -d /tmp/mervlan-mc1.XXXXXX)
trap 'rm -rf "$ROOT"' 0
trap 'exit 1' HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

mkdir -p "$ROOT/bin" "$ROOT/scripts" "$ROOT/logs" "$ROOT/locks" "$ROOT/state" "$ROOT/tmp"
shell_path=$(readlink "/proc/$$/exe")
ln -s "$shell_path" "$ROOT/bin/sh"
case "${shell_path##*/}" in
    busybox*) ln -s "$shell_path" "$ROOT/bin/awk"; ln -s "$shell_path" "$ROOT/bin/sed" ;;
esac
export ROOT REPO
export PATH="$ROOT/bin:$PATH" LOGROOT="$ROOT/logs" LOG_SYSLOG=0
export SCRIPTS_DIR="$ROOT/scripts" LOCKDIR="$ROOT/locks" MERV_STATE_ROOT="$ROOT/state"
export MERV_BASE="$ROOT/mervlan"
unset MERV_NODE_CONTEXT MERV_SKIP_NODE_SYNC
SETTINGS_FILE="$MERV_BASE/settings/settings.json"

cat > "$ROOT/bin/cru" <<'CRU'
#!/bin/sh
case "$1" in
    a) [ ! -e "$ROOT/cron-failure" ] && printf '%s\n' "$3" > "$ROOT/cron" ;;
    d) : > "$ROOT/cron" ;;
    l) cat "$ROOT/cron" ;;
esac
CRU
cat > "$ROOT/bin/nvram" <<'NVRAM'
#!/bin/sh
case "$*" in
    'get productid') printf '%s\n' RT-AX95Q ;;
    'get wan_ifname') printf '%s\n' eth0 ;;
esac
NVRAM
chmod 700 "$ROOT/bin/cru" "$ROOT/bin/nvram"

make_cohort() {
    mkdir -p "$1/settings" "$1/functions"
    ln -s "$REPO/templates" "$1/templates"
    for lib in lib_json lib_identity lib_owner_lock lib_action_lock lib_update_state lib_radio lib_node_reconcile lib_ssh_trust lib_action_ack lib_settings_reconcile log_settings; do
        ln -s "$REPO/settings/$lib.sh" "$1/settings/$lib.sh"
    done
    cat > "$1/settings/var_settings.sh" <<'VARS'
VAR_SETTINGS_LOADED=1
MERV_DISABLE_LOCKS=1 # Hook-file locks are incidental; Action admission is real.
TMPDIR="$ROOT/tmp"
SETTINGSDIR="$MERV_BASE/settings"
readonly SETTINGS_FILE="$SETTINGSDIR/settings.json"
HW_SETTINGS_FILE="$SETTINGS_FILE"
PUBLIC_SETTINGS_FILE="$ROOT/public-settings.json"
PUBLIC_SETTINGS_DIR="$ROOT"
BOOT_SCRIPT="$MERV_BASE/functions/mervlan_boot.sh"
VLAN_MANAGER="$MERV_BASE/functions/mervlan_manager.sh"
SERVICE_EVENT_HANDLER="$MERV_BASE/functions/service-event-handler.sh"
SERVICE_EVENT_WRAPPER="$SCRIPTS_DIR/service-event"
SERVICES_START="$SCRIPTS_DIR/services-start"
TEMPLATE_LIB="$MERV_BASE/templates/mervlan_templates.sh"
TEMPLATE_SERVICES=services-start
TEMPLATE_SERVICES_ADDON=services-start-addon
TEMPLATE_SERVICE_EVENT=service-event
VARS
    cat > "$1/settings/lib_mervqt.sh" <<'QT'
LIB_MERVQT_LOADED=1
merv_mac_best_db() { :; }
ebt_mac_shield_init_and_apply() { :; }
ebt_mac_shield_teardown() { :; }
QT
    cat > "$1/settings/lib_ssh.sh" <<'SSH'
. "$REPO/settings/lib_ssh.sh"
merv_ssh_hostkey_probe() {
    printf '%s\n' "$1" >> "$ROOT/trust-probes"
    if [ "$1" = 1 ]; then
        MERV_SSH_TRUST_LAST_STATUS=verified
        return 0
    fi
    MERV_SSH_TRUST_LAST_REASON=ssh-trust-required
    return 6
}
merv_ssh_exec() { printf 'unexpected SSH\n' >> "$ROOT/trust-probes"; return 1; }
SSH
    cp "$REPO/functions/mervlan_boot.sh" "$REPO/functions/hw_probe.sh" "$1/functions/"
    touch "$1/functions/mervlan_manager.sh" "$1/functions/service-event-handler.sh"
}

write_settings() {
    printf '{\n  "IS_NODE": "%s",\n  "BOOT_ENABLED"  :  "%s",\n  "SSH_KEYS_INSTALLED": "1",\n  "NODE1": "192.0.2.1",\n  "NODE2": "192.0.2.2",\n  "Hardware": {\n    "PRODUCTID": "Unknown",\n    "MAX_ETH_PORTS": "0"\n  }\n}\n' "$1" "$2" > "$3"
}
boot() { sh "$MERV_BASE/functions/mervlan_boot.sh" "$@"; }
expect_rc() {
    expected=$1; shift
    actual=0
    "$@" || actual=$?
    [ "$actual" -eq "$expected" ] || fail "expected rc=$expected, got $actual from $*"
}
mode_is() { [ "$(stat -c %a "$1")" = "$2" ] || fail "wrong mode on $1 (expected $2)"; }
manager_hook() { grep -Fq 'mervlan_boot_wrap.sh manager' "$SCRIPTS_DIR/services-start"; }

make_cohort "$MERV_BASE"
write_settings 1 1 "$SETTINGS_FILE"
boot nodeenable || fail 'direct NODE setup'
manager_hook || fail 'direct NODE manager hook missing'
[ ! -e "$ROOT/trust-probes" ] || fail 'direct NODE ran fleet preflight'

write_settings 0 1 "$SETTINGS_FILE"
cp "$SCRIPTS_DIR/services-start" "$ROOT/services.before"
expect_rc 1 boot disable
[ "$(cat "$ROOT/trust-probes")" = "$(printf '1\n2')" ] || fail 'MAIN did not preflight the complete fleet'
cmp -s "$ROOT/services.before" "$SCRIPTS_DIR/services-start" || fail 'MAIN changed hooks before trust'
: > "$ROOT/trust-probes"
MERV_SKIP_NODE_SYNC=1 boot nodeenable || fail 'explicit fleet skip'
[ ! -s "$ROOT/trust-probes" ] || fail 'explicit fleet skip reached trust or transport'
write_settings 1 1 "$SETTINGS_FILE"
sed -i 's/"IS_NODE": "1",/"IS_NODE": "1",\n  "IS_NODE": 0,/' "$SETTINGS_FILE"
expect_rc 1 boot nodeenable
[ "$(cat "$ROOT/trust-probes")" = "$(printf '1\n2')" ] || fail 'ambiguous role skipped preflight'
printf 'PASS: direct NODE, MAIN fleet trust, ambiguous role\n'

write_settings 1 1 "$SETTINGS_FILE"
chmod 644 "$SETTINGS_FILE"
ln "$SETTINGS_FILE" "$ROOT/settings.before"
: > "$ROOT/public-settings.json"
boot enable || fail 'same-state enable'
[ "$SETTINGS_FILE" -ef "$ROOT/settings.before" ] || fail 'no-op replaced authoritative settings'
grep -qF '"BOOT_ENABLED"  :  "1"' "$SETTINGS_FILE" || fail 'no-op reformatted authoritative settings'
cmp -s "$ROOT/public-settings.json" "$SETTINGS_FILE" || fail 'public copy did not converge'
boot disable && ! manager_hook || fail 'disable transition'
grep -q '"BOOT_ENABLED"[[:space:]]*:[[:space:]]*"0"' "$SETTINGS_FILE" || fail 'disable did not persist'
boot enable && manager_hook || fail 'enable transition'
grep -q '"BOOT_ENABLED"[[:space:]]*:[[:space:]]*"1"' "$SETTINGS_FILE" || fail 'enable did not persist'
sed -i '/BOOT_ENABLED/d' "$SETTINGS_FILE"
boot enable || fail 'missing BOOT_ENABLED'
grep -qF '"BOOT_ENABLED": "1"' "$SETTINGS_FILE" || fail 'missing BOOT_ENABLED was not written'
sed -i 's/"BOOT_ENABLED": "1"/"BOOT_ENABLED": "unknown"/' "$SETTINGS_FILE"
boot disable || fail 'malformed string repair'
grep -qF '"BOOT_ENABLED": "0"' "$SETTINGS_FILE" || fail 'malformed string was not repaired'
sed -i 's/"BOOT_ENABLED": "0"/"BOOT_ENABLED": "0", "BOOT_ENABLED": "1"/' "$SETTINGS_FILE"
cp "$SETTINGS_FILE" "$ROOT/ambiguous.before"
boot enable
cmp -s "$ROOT/ambiguous.before" "$SETTINGS_FILE" || fail 'ambiguous BOOT_ENABLED was rewritten'
grep -Fq 'Failed to persist BOOT_ENABLED=1' "$LOGROOT/vlan_manager.log" || fail 'persistence failure was lost'
printf 'PASS: authoritative no-op, public convergence, transitions and invalid settings\n'

(
    . "$REPO/settings/lib_json.sh"
    . "$REPO/settings/lib_ssh.sh"
    SSH_KEY="$ROOT/key" SSH_PUBKEY="$ROOT/key.pub"
    write_settings 1 1 "$SETTINGS_FILE"
    expect_rc 1 ssh_keys_effectively_installed
    [ "$(json_get_flag SSH_KEYS_INSTALLED)" = 1 ] || fail 'NODE cleared inherited flag'
    json_set_flag SSH_KEYS_INSTALLED 0
    touch "$SSH_KEY" "$SSH_PUBKEY"
    ssh_keys_effectively_installed || fail 'NODE ignored local keys'
    [ "$(json_get_flag SSH_KEYS_INSTALLED)" = 0 ] || fail 'NODE wrote local key state'
    json_set_flag IS_NODE 0
    ssh_keys_effectively_installed || fail 'MAIN ignored local keys'
    [ "$(json_get_flag SSH_KEYS_INSTALLED)" = 1 ] || fail 'MAIN did not reconcile installed keys'
    rm "$SSH_KEY" "$SSH_PUBKEY"
    expect_rc 1 ssh_keys_effectively_installed
    [ "$(json_get_flag SSH_KEYS_INSTALLED)" = 0 ] || fail 'MAIN did not reconcile missing keys'
    MERV_SSH_CONTEXT_SETTINGS_FILE="$ROOT/candidate.json"
    MERV_SSH_CONTEXT_KEY="$ROOT/candidate.key"
    MERV_SSH_CONTEXT_PUBKEY="$ROOT/candidate.pub"
    MERV_SSH_CONTEXT_READONLY=1
    write_settings 0 1 "$MERV_SSH_CONTEXT_SETTINGS_FILE"
    json_set_flag SSH_KEYS_INSTALLED 0 "$MERV_SSH_CONTEXT_SETTINGS_FILE"
    cp "$MERV_SSH_CONTEXT_SETTINGS_FILE" "$ROOT/candidate.before"
    touch "$MERV_SSH_CONTEXT_KEY" "$MERV_SSH_CONTEXT_PUBKEY"
    ssh_keys_effectively_installed || fail 'candidate key context ignored'
    cmp -s "$MERV_SSH_CONTEXT_SETTINGS_FILE" "$ROOT/candidate.before" || fail 'candidate was mutated'
    [ "$(json_get_flag SSH_KEYS_INSTALLED)" = 0 ] || fail 'candidate mutated active settings'
)
printf 'PASS: NODE and MAIN key status, read-only candidate\n'

(
    # Execute the production tail of manager main with a recording worker.
    unset MERV_OBS_NO_AUTOSTART
    export TRACE="$ROOT/observation"
    FUNCDIR="$ROOT/worker"
    mkdir "$FUNCDIR"
    cat > "$FUNCDIR/post_apply_worker.sh" <<'WORKER'
printf '%s|%s\n' "${MERV_OBS_NO_AUTOSTART:-0}" "$*" >> "$TRACE"
exit "${REQUEST_RC:-0}"
WORKER
    manager="$REPO/functions/mervlan_manager.sh"
    eval "dispatch() {
$(sed -n '/^MERV_MANAGER_MODE="normal"$/,/^done$/p' "$manager")
$(sed -n '/^  # Summary: display final configuration status$/,/^}$/p' "$manager")"
    show_configuration_summary() { :; }
    info() { :; }
    warn() { printf '%s\n' "$*" >> "$TRACE"; }
    MERV_IS_NODE=1 DRY_RUN=no
    dispatch boot
    dispatch
    REQUEST_RC=1 dispatch boot
    [ "$(cat "$TRACE")" = "$(printf '1|request snapshot\n0|request snapshot\n1|request snapshot\n-c cli,vlan Node post-apply snapshot request failed')" ] ||
        fail 'unexpected production NODE dispatch'
)
printf 'PASS: manager dispatch queues snapshot only, with autostart only for normal Apply\n'

(
    sync="$REPO/functions/sync_nodes.sh"
    # Localize only the hardcoded device roots in the production functions.
    for fn in set_node_flag_remote sync_node_boot_reconcile_body activate_staged_node activate_staged_node_settings_only; do
        eval "$(sed -n "/^$fn()/,/^}/p" "$sync" |
            sed "s@/jffs/addons/mervlan_backups@$ROOT/backups@g; s@/www/user/mervlan/settings@$ROOT/public@g")"
    done
    eval "$(sed -n '/^FILES_TO_COPY_CHMOD_644="$/,/^"$/p' "$sync")"
    case " $(printf '%s' "$FILES_TO_COPY_CHMOD_644" | tr '\n' ' ') " in
        *' settings/settings.json '*) ;;
        *) fail 'settings missing from full-sync permission manifest' ;;
    esac
    FILES_TO_COPY_CHMOD=
    FILES_TO_COPY_CHMOD_644=settings/settings.json
    DRY_RUN=no
    merv_ssh_exec() { (umask 000; sh -c "$3"); }
    dbg_log() { :; }; dbg_var() { :; }; info() { :; }
    REMOTE_MERV_BASE="$ROOT/backups/.mervlan.new.fixture"
    make_cohort "$REMOTE_MERV_BASE"
    write_settings 1 1 "$REMOTE_MERV_BASE/settings/settings.json"
    chmod 666 "$REMOTE_MERV_BASE/settings/settings.json"
    set_node_flag_remote 192.0.2.1 1 || fail 'staged node flags'
    mode_is "$REMOTE_MERV_BASE/settings/settings.json" 644
    activate_staged_node 192.0.2.1 1 "$REMOTE_MERV_BASE" "$ROOT/backups/.mervlan.old.fixture" ||
        fail "full staged activation: ${MERV_SSH_LAST_DETAIL:-}"
    printf '%s\n' "$SYNC_NODE_ACTIVATION_OUTPUT" | grep -qx 'PRODUCTID=RT-AX95Q' || fail "real hardware probe did not publish: $SYNC_NODE_ACTIVATION_OUTPUT"
    mode_is "$SETTINGS_FILE" 644
    mkdir -p "$REMOTE_MERV_BASE/settings"
    write_settings 1 0 "$REMOTE_MERV_BASE/settings/settings.json"
    chmod 666 "$REMOTE_MERV_BASE/settings/settings.json"
    activate_staged_node_settings_only 192.0.2.1 1 "$REMOTE_MERV_BASE" || fail 'settings-only activation'
    mode_is "$SETTINGS_FILE" 600
    # Match the post-sync Updater boot command even with a permissive SSH umask.
    (umask 000; MERV_NODE_CONTEXT=1 boot disable) || fail 'post-sync boot reconciliation'
    mode_is "$SETTINGS_FILE" 600
    # A real transition also preserves the existing safe mode.
    (umask 000; MERV_NODE_CONTEXT=1 boot enable) || fail 'post-sync boot transition'
    mode_is "$SETTINGS_FILE" 600
)
printf 'PASS: full and settings-only active modes, hardware probe, boot reconciliation and transition\n'

(
    owner_pid=
    trap '[ -z "$owner_pid" ] || { : > "$ROOT/release"; wait "$owner_pid" || :; }' 0
    . "$REPO/settings/log_settings.sh"
    . "$REPO/settings/lib_update_state.sh"
    wrapper="$REPO/functions/mervlan_boot_wrap.sh"
    eval "$(sed -n '/^_merv_boot_maintenance_lock_state()/,/^}/p; /^_mode_cron()/,/^}/p' "$wrapper")"
    _is_update_recovery_or_safe_boot_active() { return 1; }
    BOOT_SCRIPT="$ROOT/bin/boot"
    printf '#!/bin/sh\nexec sh "$MERV_BASE/functions/mervlan_boot.sh" "$@"\n' > "$BOOT_SCRIPT"
    chmod 700 "$BOOT_SCRIPT"
    sh -c '
        . "$REPO/settings/lib_action_lock.sh"
        merv_action_lock_enter || exit 1
        : > "$ROOT/ready"
        while [ ! -e "$ROOT/release" ]; do sleep 0.02; done
        merv_action_lock_leave
    ' &
    owner_pid=$!
    attempts=0
    while [ ! -e "$ROOT/ready" ] && [ "$attempts" -lt 100 ]; do
        sleep 0.02
        attempts=$((attempts + 1))
    done
    [ -e "$ROOT/ready" ] || fail 'could not start live Action owner'
    : > "$LOG_chan_vlan"
    MERV_BOOT_CRON_WAIT_SEC=0 expect_rc 75 _mode_cron
    ! grep -Fq "Boot action 'cronenable' refused" "$LOG_chan_vlan" || fail 'expected busy error was logged'
    grep -Fq 'Cron action admission remained unavailable' "$LOG_chan_boot" || fail 'timeout missing'
    tries=0
    sleep() {
        tries=$((tries + 1))
        if [ "$tries" -eq 2 ]; then
            : > "$ROOT/release"
            wait "$owner_pid" || fail 'Action owner release'
            owner_pid=
        fi
    }
    _mode_cron || fail 'cron did not recover from contention'
    [ "$tries" -eq 2 ] || fail 'cron did not retry live contention twice'
    [ "$(grep -Fc 'Cron waiting for action admission' "$LOG_chan_boot")" -eq 1 ] || fail 'waiting log count'
    grep -Fq 'cronenable completed (rc=0)' "$LOG_chan_boot" || fail 'success not logged'
    ! grep -Fq "Boot action 'cronenable' refused" "$LOG_chan_vlan" || fail 'retry emitted refusal errors'
    MERV_ACTION_LOCK_PARENT_HELD=1 MERV_BOOT_CRON_WAIT_SEC=0 expect_rc 75 _mode_cron
    grep -Fq "Boot action 'cronenable' refused" "$LOG_chan_vlan" || fail 'genuine admission error hidden'
    : > "$ROOT/cron"
    : > "$ROOT/cron-failure"
    expect_rc 1 _mode_cron
    grep -Fq 'cronenable failed (rc=1)' "$LOG_chan_boot" || fail 'cron execution failure missing'
    [ ! -e "$LOGROOT/boot.log" ] || fail 'boot channel split across two logs'
)
printf 'PASS: cron retry and timeout logs, genuine admission and cron failures, unified boot routing\n'

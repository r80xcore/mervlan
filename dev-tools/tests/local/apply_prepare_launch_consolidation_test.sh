#!/bin/sh
# GROUP=SETTINGS SSH NODES HARDWARE
# COLLISION=0
# PRIORITY=1
# R3-M3a-P1-Lean focused contract test for Apply preparation and launch consolidation.
# Exercises real functions/execute_nodes.sh, settings/lib_ssh.sh,
# settings/lib_ssh_trust.sh, settings/lib_json.sh, settings/lib_node_jobs.sh,
# and functions/mervlan_node_runner.sh in an isolated workspace with reached
# fault injections. No real network or router contact is made.

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ROOT="/tmp/mervlan_tmp/selftest.apply-prep-launch.$$"
umask 077
mkdir -p "$ROOT" || exit 1
trap 'chmod -R u+rwX "$ROOT" 2>/dev/null || :; rm -rf "$ROOT"' 0 1 2 3 15

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}
pass() {
    printf 'PASS: %s\n' "$1"
}
assert_eq() {
    [ "$1" = "$2" ] || fail "$3 (got='$1' expected='$2')"
}

REAL_PY=$(command -v python3 2>/dev/null || printf '')
[ -n "$REAL_PY" ] || fail 'python3 is required for deterministic key fixture setup'

# Non-secret deterministic synthetic Ed25519 public key material.
NODE1_HOSTKEY_ALG="ssh-ed25519"
NODE1_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"
NODE2_HOSTKEY_ALG="ssh-ed25519"
NODE2_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIC"
CLIENT_PUBKEY_LINE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMD mervlan-test-fixture"

NODE1_ASUS="192.0.2.101"
NODE1_WAN="198.51.100.101"
NODE1_MAC="AA:BB:CC:DD:EE:01"
NODE2_ASUS="192.0.2.102"
NODE2_MAC="AA:BB:CC:DD:EE:02"

derive_fp() {
    "$REAL_PY" - "$1" <<'PY'
import base64, hashlib, sys
raw = base64.b64decode(sys.argv[1])
fp = base64.b64encode(hashlib.sha256(raw).digest()).decode('ascii').rstrip('=')
print('SHA256:' + fp)
PY
}

NODE1_FP=$(derive_fp "$NODE1_HOSTKEY_B64")
NODE2_FP=$(derive_fp "$NODE2_HOSTKEY_B64")

BIN_DIR="$ROOT/bin"
mkdir -p "$BIN_DIR" || exit 1

# Controlled ping shim with reached fault injection via PING_FAIL_IPS / PING_FAIL_FIRST_N.
cat > "$BIN_DIR/ping" <<'EOF'
#!/bin/sh
target=""
for a in "$@"; do target="$a"; done
[ -n "${TEST_PING_LOG:-}" ] && printf '%s\n' "$target" >> "$TEST_PING_LOG"
case " ${TEST_PING_FAIL_IPS:-} " in
    *" $target "*) exit 1 ;;
esac
if [ -n "${TEST_PING_FAIL_COUNTER:-}" ] && [ -n "${TEST_PING_FAIL_FIRST_N:-}" ]; then
    n=$(cat "$TEST_PING_FAIL_COUNTER" 2>/dev/null || printf '0')
    n=$((n + 1))
    printf '%s\n' "$n" > "$TEST_PING_FAIL_COUNTER"
    if [ "$n" -le "$TEST_PING_FAIL_FIRST_N" ]; then
        exit 1
    fi
fi
exit 0
EOF
chmod 700 "$BIN_DIR/ping"

# Fail-closed wget stub.
cat > "$BIN_DIR/wget" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod 700 "$BIN_DIR/wget"

# Fake dropbearkey.
cat > "$BIN_DIR/dropbearkey" <<EOF
#!/bin/sh
printf 'Public key portion is:\n%s\nFingerprint: sha1!! 00:11:22:33\n' '$CLIENT_PUBKEY_LINE'
exit 0
EOF
chmod 700 "$BIN_DIR/dropbearkey"

# Fake dbclient with host-key check, remote command classification, virtual node
# filesystem mapping, and reached fault injection hooks.
cat > "$BIN_DIR/dbclient" <<EOF
#!/bin/sh
set -u
_probe=0
_target=""
_cmd=""
_expect=0
for _a in "\$@"; do
    if [ "\$_expect" -eq 1 ]; then _expect=0; continue; fi
    case "\$_a" in
        -y) _probe=1 ;;
        -N) ;;
        -p|-i|-o) _expect=1 ;;
        *@*) [ -z "\$_target" ] && _target="\$_a" || _cmd="\$_a" ;;
        *) [ -n "\$_target" ] && [ -z "\$_cmd" ] && _cmd="\$_a" ;;
    esac
done
_host="\${_target#*@}"

if [ "\$_probe" -eq 1 ]; then
    [ -n "\${TEST_DB_LOG:-}" ] && printf 'probe|%s|hostkey\n' "\$_host" >> "\$TEST_DB_LOG"
    case "\$_host" in
        '$NODE1_ASUS'|'$NODE1_WAN') _alg='$NODE1_HOSTKEY_ALG'; _b64='$NODE1_HOSTKEY_B64'; _fp='$NODE1_FP' ;;
        '$NODE2_ASUS') _alg='$NODE2_HOSTKEY_ALG'; _b64='$NODE2_HOSTKEY_B64'; _fp='$NODE2_FP' ;;
        *) printf 'Connect failed\n' >&2; exit 1 ;;
    esac
    mkdir -p "\$HOME/.ssh" 2>/dev/null || exit 1
    printf '%s %s %s\n' "\$_host" "\$_alg" "\$_b64" > "\$HOME/.ssh/known_hosts"
    printf "Host '%s' key accepted unconditionally.\n(ssh-ed25519 fingerprint %s)\n" "\$_host" "\$_fp" >&2
    sleep 2
    exit 0
fi

_purpose="other"
case "\$_cmd" in
    'echo connected') _purpose="auth_test" ;;
    *'MERV_JFFS_DIR_READY'*) _purpose="jffs_dir_consolidated" ;;
    *'json_extract_hardware_section'*) _purpose="hw_extract" ;;
    *'SETTINGS_PUBLISHED'*) _purpose="stream_settings" ;;
    *'MERV_LAUNCH_MISSING_MANAGER'*) _purpose="launch_consolidated" ;;
    *'mervlan_node_runner.sh'\'' status '*) _purpose="runner_status" ;;
    *'mervlan_node_runner.sh'\'' cancel '*) _purpose="runner_cancel" ;;
esac

[ -n "\${TEST_DB_LOG:-}" ] && printf 'auth|%s|%s\n' "\$_host" "\$_purpose" >> "\$TEST_DB_LOG"

if [ ! -s "\$HOME/.ssh/known_hosts" ] || ! grep -Fq "\$_host " "\$HOME/.ssh/known_hosts" 2>/dev/null; then
    printf 'Host key mismatch for %s\n' "\$_host" >&2
    exit 1
fi

# Reached fault injection hooks.
case "\${TEST_DB_FAULT:-}:\$_host:\$_purpose" in
    host-key-mismatch:'$NODE1_WAN':*)
        printf 'Host key mismatch for %s\n' "\$_host" >&2
        exit 1
        ;;
    publickey-rejected:'$NODE1_WAN':*)
        printf 'Public key authentication failed\n' >&2
        exit 1
        ;;
    auth-test-fail:*:auth_test)
        printf 'Remote closed the connection\n' >&2
        exit 1
        ;;
    launch-refused:*:launch_consolidated)
        printf 'Connection refused\n' >&2
        exit 1
        ;;
    launch-timeout:*:launch_consolidated)
        exit 124
        ;;
    launch-raw-override:*:launch_consolidated)
        [ -n "\${TEST_DB_RAW_FILE:-}" ] && cat "\$TEST_DB_RAW_FILE"
        exit "\${TEST_DB_RAW_RC:-0}"
        ;;
    jffs-raw-override:*:jffs_dir_consolidated)
        [ -n "\${TEST_DB_RAW_FILE:-}" ] && cat "\$TEST_DB_RAW_FILE"
        exit "\${TEST_DB_RAW_RC:-0}"
        ;;
esac

case "\$_host" in
    '$NODE1_ASUS'|'$NODE1_WAN') _ndir="\$TEST_NODES_ROOT/node1" ;;
    '$NODE2_ASUS') _ndir="\$TEST_NODES_ROOT/node2" ;;
    *) printf 'No route to host\n' >&2; exit 1 ;;
esac

if [ -n "\${TEST_MAIN_BASE:-}" ]; then
    _mapped=\$(printf '%s' "\$_cmd" | sed -e "s|/jffs/addons/mervlan|\$_ndir/jffs/addons/mervlan|g" -e "s|\$TEST_MAIN_BASE|\$_ndir/jffs/addons/mervlan|g")
else
    _mapped=\$(printf '%s' "\$_cmd" | sed "s|/jffs/addons/mervlan|\$_ndir/jffs/addons/mervlan|g")
fi

env -i \
    PATH="\$_ndir/bin:/usr/bin:/bin" \
    HOME="\$_ndir/home" \
    MERV_BASE="\$_ndir/jffs/addons/mervlan" \
    MERV_NODE_STATUS_ROOT="\$_ndir/status" \
    MERV_STATE_ROOT="\$_ndir/state" \
    /bin/sh -c "\$_mapped"
EOF
chmod 700 "$BIN_DIR/dbclient"

# Build canonical trust DB containing NODE1 and NODE2.
TRUST_TEMPLATE="$ROOT/trust_template.v1"
(
    _t="$ROOT/trust_build"
    mkdir -p "$_t/pending" "$_t/requests" "$_t/staging" "$_t/quarantine" || exit 1
    unset LIB_SSH_TRUST_LOADED
    export MERV_BASE="$REPO"
    export MERV_STATE_ROOT="$ROOT"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_t"
    export MERV_SSH_TRUST_FILE="$_t/known_hosts.v1"
    export MERV_SSH_TRUST_PENDING_ROOT="$_t/pending"
    export MERV_SSH_TRUST_REQUESTS_ROOT="$_t/requests"
    export MERV_SSH_TRUST_STAGING_ROOT="$_t/staging"
    export MERV_SSH_TRUST_QUARANTINE_ROOT="$_t/quarantine"
    export MERV_SSH_TRUST_LOCK_PATH="$_t/state.lock"
    . "$REPO/settings/lib_ssh_trust.sh" || exit 1
    merv_ssh_trust_init || exit 1
    _s1=$(merv_ssh_trust_stage_record 1 "$NODE1_MAC" "$NODE1_ASUS" 22 "$NODE1_HOSTKEY_ALG" "$NODE1_HOSTKEY_B64" "$NODE1_FP") || exit 1
    merv_ssh_trust_publish_stage "$_s1" || exit 1
    _s2=$(merv_ssh_trust_stage_record 2 "$NODE2_MAC" "$NODE2_ASUS" 22 "$NODE2_HOSTKEY_ALG" "$NODE2_HOSTKEY_B64" "$NODE2_FP") || exit 1
    merv_ssh_trust_publish_stage "$_s2" || exit 1
    cp "$_t/known_hosts.v1" "$TRUST_TEMPLATE"
) || fail 'could not create canonical trust DB fixture'

setup_node() {
    _sn_dir="$1" _sn_id="$2" _sn_model="$3" _sn_mgr_rc="${4:-0}" _sn_mgr_sleep="${5:-0}"
    rm -rf "$_sn_dir"
    mkdir -p \
        "$_sn_dir/jffs/addons/mervlan/settings" \
        "$_sn_dir/jffs/addons/mervlan/functions" \
        "$_sn_dir/status" "$_sn_dir/state" "$_sn_dir/tmp/logs" "$_sn_dir/tmp/locks" \
        "$_sn_dir/tmp/results" "$_sn_dir/home" "$_sn_dir/bin" || exit 1
    cp "$REPO"/settings/*.sh "$_sn_dir/jffs/addons/mervlan/settings/"
    cp "$REPO/functions/mervlan_node_runner.sh" "$_sn_dir/jffs/addons/mervlan/functions/"
    chmod 755 "$_sn_dir/jffs/addons/mervlan/functions/mervlan_node_runner.sh"
    sed \
        -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$_sn_dir/tmp\"|" \
        -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$_sn_dir/scripts\"|" \
        -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$_sn_dir/www\"|" \
        "$REPO/settings/var_settings.sh" > "$_sn_dir/jffs/addons/mervlan/settings/var_settings.sh"

    cat > "$_sn_dir/jffs/addons/mervlan/functions/mervlan_manager.sh" <<EOF
#!/bin/sh
[ "$_sn_mgr_sleep" -gt 0 ] 2>/dev/null && sleep "$_sn_mgr_sleep"
exit $_sn_mgr_rc
EOF
    chmod 755 "$_sn_dir/jffs/addons/mervlan/functions/mervlan_manager.sh"

    cat > "$_sn_dir/jffs/addons/mervlan/settings/settings.json" <<EOF
{
  "General": {
    "IS_NODE": "1",
    "NODE_ID": "$_sn_id"
  },
  "Hardware": {
    "MODEL": "$_sn_model",
    "MAX_SSIDS": "8"
  }
}
EOF
    cat > "$_sn_dir/bin/nvram" <<'EOF'
#!/bin/sh
case "${1:-}:${2:-}" in
    get:jffs2_on|get:jffs2_scripts) printf '1\n'; exit 0 ;;
esac
exit 0
EOF
    chmod 755 "$_sn_dir/bin/nvram"
}

write_main_settings() {
    _wms_file="$1" _wms_mode="$2"
    case "$_wms_mode" in
        asus1)
            cat > "$_wms_file" <<EOF
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none",
    "NODE_PARALLELISM": "2"
  },
  "SSH": {
    "SSH_USER": "admin",
    "SSH_PORT": "22",
    "NODE_SSH_USER": "admin",
    "NODE_SSH_PORT": "22",
    "SSH_KEYS_INSTALLED": "1"
  },
  "Nodes": {
    "NODE1": "$NODE1_ASUS",
    "AUTO_NODE1_MAC": "$NODE1_MAC"
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20"
    },
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "10,20"
    }
  },
  "Hardware": {
    "MODEL": "MAIN_ROUTER",
    "MAX_SSIDS": "4"
  }
}
EOF
            ;;
        wan1)
            cat > "$_wms_file" <<EOF
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none",
    "NODE_PARALLELISM": "2"
  },
  "SSH": {
    "SSH_USER": "admin",
    "SSH_PORT": "22",
    "NODE_SSH_USER": "admin",
    "NODE_SSH_PORT": "22",
    "SSH_KEYS_INSTALLED": "1"
  },
  "Nodes": {
    "NODE1": "$NODE1_ASUS",
    "AUTO_NODE1_MAC": "$NODE1_MAC",
    "NODE1_ROLE": "standalone",
    "NODE1_WAN_NATIVE_IP": "$NODE1_WAN"
  },
  "VLAN": {
    "WAN_Native": {
      "WAN_NATIVE_NODE1": "190"
    },
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20"
    },
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "10,20"
    }
  },
  "Hardware": {
    "MODEL": "MAIN_ROUTER",
    "MAX_SSIDS": "4"
  }
}
EOF
            ;;
        two_nodes)
            cat > "$_wms_file" <<EOF
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none",
    "NODE_PARALLELISM": "2"
  },
  "SSH": {
    "SSH_USER": "admin",
    "SSH_PORT": "22",
    "NODE_SSH_USER": "admin",
    "NODE_SSH_PORT": "22",
    "SSH_KEYS_INSTALLED": "1"
  },
  "Nodes": {
    "NODE1": "$NODE1_ASUS",
    "AUTO_NODE1_MAC": "$NODE1_MAC",
    "NODE2": "$NODE2_ASUS",
    "AUTO_NODE2_MAC": "$NODE2_MAC"
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20"
    },
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "10,20"
    }
  },
  "Hardware": {
    "MODEL": "MAIN_ROUTER",
    "MAX_SSIDS": "4"
  }
}
EOF
            ;;
    esac
}

# Create a fresh isolated case environment and source production libraries +
# extracted execute_nodes.sh functions.
init_case() {
    CASE_DIR="$ROOT/case_$1"
    _ic_mode="$2"
    rm -rf "$CASE_DIR"
    mkdir -p \
        "$CASE_DIR/main/settings" "$CASE_DIR/main/functions" "$CASE_DIR/main/.ssh" \
        "$CASE_DIR/tmp/logs" "$CASE_DIR/tmp/locks" "$CASE_DIR/tmp/results" \
        "$CASE_DIR/tmp/dbclient_home" "$CASE_DIR/tmp/node_jobs/work/ssh" \
        "$CASE_DIR/state/ssh_trust/pending" "$CASE_DIR/state/ssh_trust/requests" \
        "$CASE_DIR/state/ssh_trust/staging" "$CASE_DIR/state/ssh_trust/quarantine" \
        "$CASE_DIR/nodes" || exit 1

    cp "$REPO"/settings/*.sh "$CASE_DIR/main/settings/"
    cp "$REPO"/functions/*.sh "$CASE_DIR/main/functions/"
    chmod 755 "$CASE_DIR/main/functions"/*.sh
    sed \
        -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$CASE_DIR/tmp\"|" \
        -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$CASE_DIR/scripts\"|" \
        -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$CASE_DIR/www\"|" \
        -e "s|readonly DROPBEARKEY=\"/usr/bin/dropbearkey\"|readonly DROPBEARKEY=\"$BIN_DIR/dropbearkey\"|" \
        "$REPO/settings/var_settings.sh" > "$CASE_DIR/main/settings/var_settings.sh"
    sed "s|/root/.ssh/authorized_keys|$CASE_DIR/authorized_keys|g" \
        "$REPO/functions/execute_nodes.sh" > "$CASE_DIR/main/functions/execute_nodes.sh"
    sed -e "s|ping -c 1|$BIN_DIR/ping -c 1|g" -e "s|wget -T3|$BIN_DIR/wget -T3|g" \
        "$REPO/settings/lib_ssh.sh" > "$CASE_DIR/main/settings/lib_ssh.sh"
    sed "s|/tmp/mervlan_tmp/ssh_hostkey_probe.\[0-9\]\*|$CASE_DIR/tmp/ssh_hostkey_probe.[0-9]*|g" \
        "$REPO/functions/ssh_hostkey_probe.sh" > "$CASE_DIR/main/functions/ssh_hostkey_probe.sh"
    chmod 755 "$CASE_DIR/main/functions/execute_nodes.sh" "$CASE_DIR/main/functions/ssh_hostkey_probe.sh"
    printf '#!/bin/sh\nexit 0\n' > "$CASE_DIR/main/functions/post_apply_worker.sh"
    chmod 755 "$CASE_DIR/main/functions/post_apply_worker.sh"

    printf 'DUMMY-KEY\n' > "$CASE_DIR/main/.ssh/vlan_manager"
    chmod 600 "$CASE_DIR/main/.ssh/vlan_manager"
    printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$CASE_DIR/main/.ssh/vlan_manager.pub"
    printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$CASE_DIR/authorized_keys"
    cp "$TRUST_TEMPLATE" "$CASE_DIR/state/ssh_trust/known_hosts.v1"
    chmod 600 "$CASE_DIR/state/ssh_trust/known_hosts.v1"
    write_main_settings "$CASE_DIR/main/settings/settings.json" "$_ic_mode"

    setup_node "$CASE_DIR/nodes/node1" 1 "ZenWiFi_XT8_NODE1" 0 0
    if [ "$_ic_mode" = "two_nodes" ]; then
        setup_node "$CASE_DIR/nodes/node2" 2 "ZenWiFi_XT8_NODE2" 0 0
    fi

    TEST_DB_LOG="$CASE_DIR/db.log"
    TEST_PING_LOG="$CASE_DIR/ping.log"
    TEST_MSG_LOG="$CASE_DIR/msg.log"
    : > "$TEST_DB_LOG"
    : > "$TEST_PING_LOG"
    : > "$TEST_MSG_LOG"
}

run_in_case() {
    _ric_body="$1"
    (
        set +u
        unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
              LIB_JSON_LOADED LIB_MERVQT_LOADED LIB_NODE_JOBS_LOADED LIB_IDENTITY_LOADED \
              MERV_SSH_TRUST_VALIDATED_FILE MERV_SSH_TRUST_VALIDATED_DIGEST \
              MERV_SSH_TRUST_FIND_CACHE_NODE MERV_SSH_TRUST_FIND_CACHE_DIGEST \
              MERV_SSH_SKIP_PING MERV_SSH_SYNC_ENDPOINT_MAP MERV_NODE_ENDPOINT_SELECTED \
              SETTINGS_FILE TMPDIR
        export PATH="$BIN_DIR:/usr/bin:/bin"
        export MERV_BASE="$CASE_DIR/main"
        export MERV_STATE_ROOT="$CASE_DIR/state"
        export MERV_SSH_TRUST_TEST_MODE=1
        export MERV_SSH_TRUST_ROOT="$CASE_DIR/state/ssh_trust"
        export MERV_SSH_TRUST_FILE="$CASE_DIR/state/ssh_trust/known_hosts.v1"
        export MERV_SSH_TRUST_PENDING_ROOT="$CASE_DIR/state/ssh_trust/pending"
        export MERV_SSH_TRUST_REQUESTS_ROOT="$CASE_DIR/state/ssh_trust/requests"
        export MERV_SSH_TRUST_STAGING_ROOT="$CASE_DIR/state/ssh_trust/staging"
        export MERV_SSH_TRUST_QUARANTINE_ROOT="$CASE_DIR/state/ssh_trust/quarantine"
        export MERV_SSH_TRUST_LOCK_PATH="$CASE_DIR/state/ssh_trust/state.lock"
        export MERV_SSH_HOME="$CASE_DIR/tmp/dbclient_home"
        export MERV_SSH_CLIENT="$BIN_DIR/dbclient"
        export MERV_SSH_CAPABILITY_PROVEN=1
        export MERV_SSH_RETRY_DELAY=0
        export MERV_NODE_JOB_DIR="$CASE_DIR/tmp/node_jobs/work"
        export MERV_SSH_TMPDIR="$CASE_DIR/tmp/node_jobs/work/ssh"
        export MERV_NODE_MARKER_POLL_SEC=1
        export MERV_NODE_COMPLETION_MAX_SEC=15
        export TEST_NODES_ROOT="$CASE_DIR/nodes"
        export TEST_MAIN_BASE="$CASE_DIR/main"
        export TEST_DB_LOG TEST_PING_LOG TEST_MSG_LOG
        export APPLY_RUN_ID="1700000001-99"

        . "$MERV_BASE/settings/var_settings.sh"
        . "$MERV_BASE/settings/lib_json.sh"
        . "$MERV_BASE/settings/lib_mervqt.sh"
        . "$MERV_BASE/settings/lib_node_jobs.sh"
        . "$MERV_BASE/settings/lib_ssh.sh"

        info()  { shift; shift; printf 'INFO: %s\n' "$*" >> "$TEST_MSG_LOG"; }
        warn()  { shift; shift; printf 'WARN: %s\n' "$*" >> "$TEST_MSG_LOG"; }
        error() { shift; shift; printf 'ERROR: %s\n' "$*" >> "$TEST_MSG_LOG"; }

        for _fn in test_ssh_connection execute_stream_settings sync_settings_conf_for_node \
                   verify_node_completion execute_status_valid fetch_node_runner_logs \
                   execute_vlan_manager_on_node execute_prepare_job execute_launch_job; do
            eval "$(awk -v fn="$_fn" '
                $0 ~ ("^" fn "\\(\\)") { p=1; start=NR }
                p { print; if ($0 ~ /^}$/ || (NR == start && $0 ~ /}[[:space:]]*$/)) exit }
            ' "$REPO/functions/execute_nodes.sh")"
        done

        eval "$_ric_body"
    )
}

# ============================================================================ #
# 1. Healthy ASUS endpoint: exact session/precheck counts + exact projection   #
# ============================================================================ #
init_case 1_asus asus1
run_in_case '
    execute_prepare_job 1 "'"$NODE1_ASUS"'" || exit 11
    execute_launch_job 1 "'"$NODE1_ASUS"'" || exit 12
' || fail 'case 1 healthy ASUS prepare+launch failed'

assert_eq "$(grep -c '^auth|' "$TEST_DB_LOG")" 5 'case 1 total prep+launch auth sessions'
assert_eq "$(grep -c "|auth_test$" "$TEST_DB_LOG")" 1 'case 1 auth_test session'
assert_eq "$(grep -c "|jffs_dir_consolidated$" "$TEST_DB_LOG")" 1 'case 1 consolidated JFFS+dir session'
assert_eq "$(grep -c "|hw_extract$" "$TEST_DB_LOG")" 1 'case 1 separate Hardware acquisition session'
assert_eq "$(grep -c "|stream_settings$" "$TEST_DB_LOG")" 1 'case 1 stream session'
assert_eq "$(grep -c "|launch_consolidated$" "$TEST_DB_LOG")" 1 'case 1 consolidated launch session'
assert_eq "$(wc -l < "$TEST_PING_LOG" | tr -d " ")" 6 'case 1 prep+launch precheck/ping count'

NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
run_in_case '
    json_validate_file "'"$NODE1_SET"'" || exit 21
    [ "$(json_get_flag IS_NODE unknown "'"$NODE1_SET"'")" = 1 ] || exit 22
    [ "$(json_get_flag NODE_ID unknown "'"$NODE1_SET"'")" = 1 ] || exit 23
    [ "$(json_get_flag TRUNK1 unknown "'"$NODE1_SET"'")" = 0 ] || exit 24
    [ "$(json_get_flag TAGGED_TRUNK1 unknown "'"$NODE1_SET"'")" = "none" ] || exit 25
    [ "$(json_get_hw_value MODEL unknown "'"$NODE1_SET"'")" = "ZenWiFi_XT8_NODE1" ] || exit 26
    verify_node_completion 1 "'"$NODE1_ASUS"'" || exit 27
' || fail 'case 1 projected settings or completion verification failed'

if find "$CASE_DIR/tmp/node_jobs/work" \( -name 'settings.*' -o -name 'launch.out' \) | grep -q .; then
    fail 'case 1 left temporary prepare/launch files behind'
fi
if ! grep -rq '^phase=node-auth-test$' "$CASE_DIR/tmp/node_jobs/work/ssh_forensics" 2>/dev/null; then
    fail 'case 1 missing initial auth-test forensic diagnostic'
fi
pass '1. Healthy ASUS endpoint: 5 auth sessions, 6 prechecks, exact projection & verified completion'

# ============================================================================ #
# 2. Healthy WAN Native endpoint                                               #
# ============================================================================ #
init_case 2_wan wan1
run_in_case '
    execute_prepare_job 1 "'"$NODE1_ASUS"'" || exit 11
    execute_launch_job 1 "'"$NODE1_ASUS"'" || exit 12
' || fail 'case 2 healthy WAN Native prepare+launch failed'

assert_eq "$(grep -c "^auth|${NODE1_WAN}|" "$TEST_DB_LOG")" 5 'case 2 all 5 sessions used WAN Native'
assert_eq "$(grep -c "^auth|${NODE1_ASUS}|" "$TEST_DB_LOG")" 0 'case 2 zero sessions on ASUS when WAN healthy'
grep -Fq "Published verified settings.json on NODE1 ($NODE1_WAN)" "$TEST_MSG_LOG" ||
    fail 'case 2 did not propagate selected WAN Native endpoint to log'
pass '2. Healthy WAN Native endpoint uses WAN Native exclusively and propagates selected endpoint'

# ============================================================================ #
# 3. Unreachable preferred WAN Native with permitted ASUS fallback             #
# ============================================================================ #
init_case 3_wan_fallback wan1
TEST_PING_FAIL_IPS="$NODE1_WAN" run_in_case '
    export TEST_PING_FAIL_IPS
    execute_prepare_job 1 "'"$NODE1_ASUS"'" || exit 11
    execute_launch_job 1 "'"$NODE1_ASUS"'" || exit 12
' || fail 'case 3 WAN Native fallback to ASUS failed'

grep -Fqx "$NODE1_WAN" "$TEST_PING_LOG" || fail 'case 3 did not attempt WAN Native ping first'
assert_eq "$(grep -c "^auth|${NODE1_WAN}|" "$TEST_DB_LOG")" 0 'case 3 opened SSH to unreachable WAN'
assert_eq "$(grep -c "^auth|${NODE1_ASUS}|" "$TEST_DB_LOG")" 5 'case 3 all 5 sessions fell back to ASUS'
grep -Fq "Published verified settings.json on NODE1 ($NODE1_ASUS)" "$TEST_MSG_LOG" ||
    fail 'case 3 did not propagate ASUS fallback endpoint'
pass '3. Unreachable preferred WAN Native falls back cleanly to ASUS recovery'

# ============================================================================ #
# 4. Trust and auth failures without prohibited fallback                       #
# ============================================================================ #
for _fault in host-key-mismatch publickey-rejected; do
    init_case "4_${_fault}" wan1
    rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
    if TEST_DB_FAULT="$_fault" run_in_case '
        export TEST_DB_FAULT
        execute_prepare_job 1 "'"$NODE1_ASUS"'"
    '; then
        fail "case 4 ($_fault) unexpectedly succeeded"
    fi
    assert_eq "$(grep -c "^auth|${NODE1_WAN}|auth_test$" "$TEST_DB_LOG")" 1 "case 4 ($_fault) WAN attempt count"
    assert_eq "$(grep -c "^auth|${NODE1_ASUS}|" "$TEST_DB_LOG")" 0 "case 4 ($_fault) prohibited ASUS fallback occurred"
    assert_eq "$(grep -c '|jffs_dir_consolidated$' "$TEST_DB_LOG")" 0 "case 4 ($_fault) reached JFFS+dir after auth failure"
    assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 "case 4 ($_fault) reached Hardware extract after auth failure"
    [ ! -d "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings" ] ||
        fail "case 4 ($_fault) mutated remote directory"
done
pass '4. Trust (host-key-mismatch) and auth (publickey-rejected) failures block fallback and remote mutation'

# ============================================================================ #
# 5. Failed initial authenticated test with no remote mutation                 #
# ============================================================================ #
init_case 5_auth_fail asus1
rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
if TEST_DB_FAULT=auth-test-fail run_in_case '
    export TEST_DB_FAULT
    execute_prepare_job 1 "'"$NODE1_ASUS"'"
'; then
    fail 'case 5 failed auth test unexpectedly succeeded'
fi
assert_eq "$(grep -c '^auth|' "$TEST_DB_LOG")" 1 'case 5 only auth_test should run'
assert_eq "$(grep -c '|auth_test$' "$TEST_DB_LOG")" 1 'case 5 auth_test reached'
[ ! -d "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings" ] ||
    fail 'case 5 mutated remote settings dir after failed auth test'
grep -rq '^phase=node-auth-test$' "$CASE_DIR/tmp/node_jobs/work/ssh_forensics" 2>/dev/null ||
    fail 'case 5 did not retain forensic diagnostic for failed auth test'
pass '5. Failed initial authenticated test prevents remote mutation and captures forensic diagnostic'

# ============================================================================ #
# 6. JFFS disabled, unknown, and query-failed with no directory mutation       #
# ============================================================================ #
for _jcase in disabled unknown query_fail; do
    init_case "6_jffs_${_jcase}" asus1
    rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
    case "$_jcase" in
        disabled)
            cat > "$CASE_DIR/nodes/node1/bin/nvram" <<'EOF'
#!/bin/sh
case "${2:-}" in jffs2_on) printf '1\n' ;; jffs2_scripts) printf '0\n' ;; esac
exit 0
EOF
            ;;
        unknown)
            cat > "$CASE_DIR/nodes/node1/bin/nvram" <<'EOF'
#!/bin/sh
case "${2:-}" in jffs2_on) printf '1\n' ;; jffs2_scripts) printf 'unknown_val\n' ;; esac
exit 0
EOF
            ;;
        query_fail)
            cat > "$CASE_DIR/nodes/node1/bin/nvram" <<'EOF'
#!/bin/sh
exit 1
EOF
            ;;
    esac
    chmod 755 "$CASE_DIR/nodes/node1/bin/nvram"
    if run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"'; then
        fail "case 6 ($_jcase) unexpectedly succeeded"
    fi
    [ ! -d "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings" ] ||
        fail "case 6 ($_jcase) created settings dir before JFFS check passed"
    assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 "case 6 ($_jcase) reached Hardware extract"
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 "case 6 ($_jcase) streamed settings"
    case "$_jcase" in
        disabled) grep -Fq 'JFFS is not fully enabled' "$TEST_MSG_LOG" || fail 'case 6 disabled log mismatch' ;;
        unknown) grep -Fq 'unknown jffs2_on/jffs2_scripts' "$TEST_MSG_LOG" || fail 'case 6 unknown log mismatch' ;;
        query_fail) grep -Fq 'Failed to determine JFFS status' "$TEST_MSG_LOG" || fail 'case 6 query_fail log mismatch' ;;
    esac
done
pass '6. JFFS disabled, unknown, and query-failed are distinguished with zero directory mutation'

# ============================================================================ #
# 7. Directory creation failure                                                #
# ============================================================================ #
init_case 7_dir_fail asus1
rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
printf 'blocker\n' > "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
if run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"'; then
    fail 'case 7 dir failure unexpectedly succeeded'
fi
grep -Fq 'Failed to create directory' "$TEST_MSG_LOG" || fail 'case 7 missing dir failure diagnostic'
assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 'case 7 reached Hardware extract after dir failure'
assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 'case 7 streamed settings after dir failure'
pass '7. Remote settings directory creation failure is detected and halts before hardware/stream'

# ============================================================================ #
# 8. Original separate Hardware acquisition: existing, absent, and malformed   #
# ============================================================================ #
# 8a. Missing settings.json (fresh node, dir also absent -> created cleanly)
init_case 8a_missing_file asus1
rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"' || fail 'case 8a missing settings.json failed'
assert_eq "$(grep -c '|jffs_dir_consolidated$' "$TEST_DB_LOG")" 1 'case 8a jffs+dir session'
assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 1 'case 8a separate hw_extract session'
NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
run_in_case '
    json_validate_file "'"$NODE1_SET"'" || exit 1
    [ "$(json_get_flag IS_NODE unknown "'"$NODE1_SET"'")" = 1 ] || exit 2
    [ "$(json_get_hw_value MODEL unknown "'"$NODE1_SET"'")" = "MAIN_ROUTER" ] || exit 3
' || fail 'case 8a projection mismatch'

# 8b. Valid settings.json with no Hardware section
init_case 8b_absent_hw asus1
printf '{\n  "General": {\n    "IS_NODE": "1"\n  }\n}\n' > "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"' || fail 'case 8b absent Hardware failed'
NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
run_in_case '
    json_validate_file "'"$NODE1_SET"'" || exit 1
    [ "$(json_get_flag NODE_ID unknown "'"$NODE1_SET"'")" = 1 ] || exit 2
' || fail 'case 8b projection mismatch'

# 8c. Existing canonical Hardware followed by another key (trailing comma)
init_case 8c_existing_hw_comma asus1
cat > "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json" <<'EOF'
{
  "Hardware": {
    "MODEL": "XT8_COMMA_NODE1",
    "MAX_SSIDS": "6"
  },
  "General": {
    "IS_NODE": "1"
  }
}
EOF
run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"' || fail 'case 8c existing Hardware with trailing comma failed'
NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
run_in_case '
    json_validate_file "'"$NODE1_SET"'" || exit 1
    [ "$(json_get_hw_value MODEL unknown "'"$NODE1_SET"'")" = "XT8_COMMA_NODE1" ] || exit 2
    [ "$(json_get_hw_value MAX_SSIDS unknown "'"$NODE1_SET"'")" = "6" ] || exit 3
    [ "$(json_get_flag TAGGED_TRUNK1 unknown "'"$NODE1_SET"'")" = "none" ] || exit 4
' || fail 'case 8c Hardware preservation failed'

# 8d. Canonical malformed/truncated Hardware (original fail-closed cases where
# "Hardware": is present, plus unreadable file). Inherited non-canonical JSON
# limitations of lib_json.sh are documented separately and not claimed resolved.
for _mcase in trunc_in_hw non_object_hw; do
    init_case "8d_${_mcase}" asus1
    NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
    case "$_mcase" in
        trunc_in_hw) printf '{\n  "Hardware": {\n    "MODEL": "XT8"\n' > "$NODE1_SET" ;;
        non_object_hw) printf '{\n  "Hardware": "corrupt"\n}\n' > "$NODE1_SET" ;;
    esac
    cp "$NODE1_SET" "$CASE_DIR/before.json"
    if run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"'; then
        fail "case 8d ($_mcase) accepted malformed/truncated Hardware"
    fi
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 "case 8d ($_mcase) streamed settings"
    cmp -s "$CASE_DIR/before.json" "$NODE1_SET" || fail "case 8d ($_mcase) modified remote settings"
done

if [ "$(id -u)" -ne 0 ]; then
    init_case 8d_unreadable asus1
    NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
    chmod 000 "$NODE1_SET"
    if run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"'; then
        fail 'case 8d unreadable settings.json unexpectedly succeeded'
    fi
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 'case 8d unreadable streamed settings'
    chmod 600 "$NODE1_SET" 2>/dev/null || :
fi

# 8e. Full production MerVLAN settings.json template preserves node Hardware
init_case 8e_full_mervlan_settings asus1
NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
cp "$REPO/settings/settings.json" "$NODE1_SET"
"$REAL_PY" - "$NODE1_SET" <<'PY'
import json, sys
p = sys.argv[1]
with open(p, 'r') as f:
    d = json.load(f)
d['General']['IS_NODE'] = '1'
d['General']['NODE_ID'] = '1'
d['Hardware']['MODEL'] = 'ZenWiFi_XT8_FULL'
d['Hardware']['PRODUCTID'] = 'ZenWiFi_XT8'
d['Hardware']['MAX_ETH_PORTS'] = '3'
d['Hardware']['MAX_SSIDS'] = '12'
d['Hardware']['WAN_IF'] = 'eth0'
d['Hardware']['ETH_PORTS'] = ['eth1', 'eth2', 'eth3']
with open(p, 'w') as f:
    json.dump(d, f, indent=2)
    f.write('\n')
PY
run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"' ||
    fail 'case 8e full production MerVLAN settings.json failed'
run_in_case '
    json_validate_file "'"$NODE1_SET"'" || exit 1
    [ "$(json_get_hw_value MODEL unknown "'"$NODE1_SET"'")" = "ZenWiFi_XT8_FULL" ] || exit 2
    [ "$(json_get_hw_value PRODUCTID unknown "'"$NODE1_SET"'")" = "ZenWiFi_XT8" ] || exit 3
    [ "$(json_get_hw_value MAX_ETH_PORTS unknown "'"$NODE1_SET"'")" = "3" ] || exit 4
    [ "$(json_get_hw_value WAN_IF unknown "'"$NODE1_SET"'")" = "eth0" ] || exit 5
    [ "$(json_get_flag IS_NODE unknown "'"$NODE1_SET"'")" = "1" ] || exit 6
    [ "$(json_get_flag NODE_ID unknown "'"$NODE1_SET"'")" = "1" ] || exit 7
    [ "$(json_get_flag TAGGED_TRUNK1 unknown "'"$NODE1_SET"'")" = "none" ] || exit 8
' || fail 'case 8e full production MerVLAN settings.json Hardware preservation mismatch'
pass '8. Separate original Hardware acquisition preserves canonical/full Hardware and rejects canonical corruption'

# ============================================================================ #
# 9. Failed, empty, duplicated, noisy, and nonzero JFFS+dir response validation#
# ============================================================================ #
for _fcase in empty dup_ok dup_err unknown_err leading_noise trailing_noise nonzero_with_ok; do
    init_case "9_jffs_${_fcase}" asus1
    NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
    cp "$NODE1_SET" "$CASE_DIR/before.json"
    RAW_F="$CASE_DIR/raw.out"
    RAW_RC=0
    case "$_fcase" in
        empty) : > "$RAW_F" ;;
        dup_ok) printf 'MERV_JFFS_DIR_READY\nMERV_JFFS_DIR_READY\n' > "$RAW_F" ;;
        dup_err) printf 'MERV_JFFS_ERR=dir_failed\nMERV_JFFS_ERR=dir_failed\n' > "$RAW_F" ;;
        unknown_err) printf 'MERV_JFFS_ERR=bogus_code\n' > "$RAW_F" ;;
        leading_noise) printf 'MOTD\nMERV_JFFS_DIR_READY\n' > "$RAW_F" ;;
        trailing_noise) printf 'MERV_JFFS_DIR_READY\nEXTRA\n' > "$RAW_F" ;;
        nonzero_with_ok) printf 'MERV_JFFS_DIR_READY\n' > "$RAW_F"; RAW_RC=1 ;;
    esac
    if TEST_DB_FAULT=jffs-raw-override TEST_DB_RAW_FILE="$RAW_F" TEST_DB_RAW_RC="$RAW_RC" run_in_case '
        export TEST_DB_FAULT TEST_DB_RAW_FILE TEST_DB_RAW_RC
        sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"
    '; then
        fail "case 9 ($_fcase) accepted invalid JFFS+dir response"
    fi
    assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 "case 9 ($_fcase) reached Hardware extract"
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 "case 9 ($_fcase) streamed settings"
    cmp -s "$CASE_DIR/before.json" "$NODE1_SET" || fail "case 9 ($_fcase) modified remote settings"
    if find "$CASE_DIR/tmp/node_jobs/work" -name 'settings.*' | grep -q .; then
        fail "case 9 ($_fcase) left temporary files behind"
    fi
done
pass '9. Failed, empty, duplicated, noisy, and nonzero JFFS+dir responses rejected fail-closed'

# ============================================================================ #
# 10. Missing Manager vs failed SSH transport + pre-command retry budget       #
# ============================================================================ #
# 10a. Confirmed missing Manager
init_case 10a_missing_mgr asus1
rm -f "$CASE_DIR/nodes/node1/jffs/addons/mervlan/functions/mervlan_manager.sh"
if run_in_case 'execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"'; then
    fail 'case 10a missing manager unexpectedly succeeded'
fi
assert_eq "$(grep -c '|launch_consolidated$' "$TEST_DB_LOG")" 1 'case 10a launch session count'
grep -Fq 'VLAN manager script missing' "$TEST_MSG_LOG" || fail 'case 10a missing manager log absent'
grep -Fq "Run 'Sync Nodes'" "$TEST_MSG_LOG" || fail 'case 10a missing Sync Nodes guidance'
[ -z "$(ls -A "$CASE_DIR/nodes/node1/status" 2>/dev/null)" ] || fail 'case 10a runner created status despite missing manager'

# 10b. Failed SSH transport (Connection refused) must NOT be misreported as missing Manager
init_case 10b_ssh_refused asus1
if TEST_DB_FAULT=launch-refused run_in_case '
    export TEST_DB_FAULT
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
'; then
    fail 'case 10b SSH refused unexpectedly succeeded'
fi
grep -Fq 'Failed to execute VLAN manager' "$TEST_MSG_LOG" || fail 'case 10b missing generic launch failure log'
if grep -Fq 'VLAN manager script missing' "$TEST_MSG_LOG"; then
    fail 'case 10b misreported SSH transport failure as missing Manager'
fi

# 10c. Pre-command reachability retry budget preserved (ping fails 2x, succeeds on 3rd)
init_case 10c_retry_budget asus1
CTR_FILE="$CASE_DIR/ping_ctr"
printf '0\n' > "$CTR_FILE"
TEST_PING_FAIL_COUNTER="$CTR_FILE" TEST_PING_FAIL_FIRST_N=2 run_in_case '
    export TEST_PING_FAIL_COUNTER TEST_PING_FAIL_FIRST_N
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
' || fail 'case 10c pre-command 3-attempt reachability budget was shortened'
assert_eq "$(wc -l < "$TEST_PING_LOG" | tr -d ' ')" 3 'case 10c expected 3 ping precheck attempts'
assert_eq "$(grep -c '|launch_consolidated$' "$TEST_DB_LOG")" 1 'case 10c expected exactly 1 dbclient launch'
pass '10. Missing Manager vs SSH transport failure distinguished; 3-attempt pre-command reachability budget retained'

# ============================================================================ #
# 11. Successful runner start & terminal failure handling                      #
# ============================================================================ #
# 11a. Immediate manager failure -> runner reports "failed" (exit 0) -> launch MUST fail
init_case 11a_immediate_fail asus1
setup_node "$CASE_DIR/nodes/node1" 1 "ZenWiFi_XT8_NODE1" 7 0
if run_in_case 'execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"'; then
    # Wait: if the manager had not finished yet when runner returned "started",
    # verify_node_completion MUST catch terminal failure. Handle both races deterministically:
    if run_in_case 'verify_node_completion 1 "'"$NODE1_ASUS"'"'; then
        fail 'case 11a failing manager passed both launch and verify_node_completion'
    fi
fi

# 11b. Deterministic "failed" runner response on stdout with rc=0 MUST fail launch directly
init_case 11b_launch_failed_state asus1
printf 'failed\n' > "$CASE_DIR/raw.out"
if TEST_DB_FAULT=launch-raw-override TEST_DB_RAW_FILE="$CASE_DIR/raw.out" TEST_DB_RAW_RC=0 run_in_case '
    export TEST_DB_FAULT TEST_DB_RAW_FILE TEST_DB_RAW_RC
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
'; then
    fail 'case 11b accepted "failed" state as launch success'
fi

# 11c. Deterministic "complete" runner response on stdout with rc=0 succeeds launch
init_case 11c_launch_complete_state asus1
printf 'complete\n' > "$CASE_DIR/raw.out"
TEST_DB_FAULT=launch-raw-override TEST_DB_RAW_FILE="$CASE_DIR/raw.out" TEST_DB_RAW_RC=0 run_in_case '
    export TEST_DB_FAULT TEST_DB_RAW_FILE TEST_DB_RAW_RC
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
' || fail 'case 11c rejected valid "complete" runner response'

# 11d. Malformed/empty/duplicated launch responses with rc=0 MUST fail
for _lraw in empty dup_started garbage; do
    init_case "11d_${_lraw}" asus1
    case "$_lraw" in
        empty) : > "$CASE_DIR/raw.out" ;;
        dup_started) printf 'started\nstarted\n' > "$CASE_DIR/raw.out" ;;
        garbage) printf 'unexpected_banner\n' > "$CASE_DIR/raw.out" ;;
    esac
    if TEST_DB_FAULT=launch-raw-override TEST_DB_RAW_FILE="$CASE_DIR/raw.out" TEST_DB_RAW_RC=0 run_in_case '
        export TEST_DB_FAULT TEST_DB_RAW_FILE TEST_DB_RAW_RC
        execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
    '; then
        fail "case 11d ($_lraw) accepted invalid launch response"
    fi
done

# 11e. Delayed manager failure: runner returns "started", then verify_node_completion catches "failed"
init_case 11e_delayed_fail asus1
setup_node "$CASE_DIR/nodes/node1" 1 "ZenWiFi_XT8_NODE1" 5 1
run_in_case 'execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"' || fail 'case 11e started launch failed'
if run_in_case 'verify_node_completion 1 "'"$NODE1_ASUS"'"'; then
    fail 'case 11e verify_node_completion accepted terminal failure'
fi
pass '11. Runner started/complete acceptance, immediate/delayed failure rejection, and malformed launch rejection'

# ============================================================================ #
# 12. Ambiguous launch timeout: exactly ONE remote launch attempt              #
# ============================================================================ #
init_case 12_launch_timeout wan1
if TEST_DB_FAULT=launch-timeout run_in_case '
    export TEST_DB_FAULT
    MERV_SSH_RETRIES=3
    MERV_SSH_EXEC_RETRY_SAFE=1
    export MERV_SSH_RETRIES MERV_SSH_EXEC_RETRY_SAFE
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
    _rc=$?
    [ "${MERV_SSH_LAST_REASON:-}" = "session-timeout" ] || exit 99
    exit "$_rc"
'; then
    fail 'case 12 ambiguous launch timeout unexpectedly succeeded'
else
    [ "$?" -ne 99 ] || fail 'case 12 did not classify timeout as session-timeout'
fi
assert_eq "$(grep -c '^auth|' "$TEST_DB_LOG")" 1 'case 12 ambiguous launch timeout must execute dbclient exactly once'
assert_eq "$(grep -c "^auth|${NODE1_WAN}|launch_consolidated$" "$TEST_DB_LOG")" 1 'case 12 timeout occurred on preferred endpoint'
assert_eq "$(grep -c "^auth|${NODE1_ASUS}|" "$TEST_DB_LOG")" 0 'case 12 prohibited fallback after ambiguous timeout'
pass '12. Ambiguous launch timeout executes exactly 1 remote launch attempt with zero replay/fallback'

# ============================================================================ #
# 13. All-node preparation barrier: no launch before every NODE prepares OK    #
# ============================================================================ #
init_case 13_barrier two_nodes
# Disable JFFS on NODE2 so NODE1 succeeds prepare and NODE2 fails prepare.
cat > "$CASE_DIR/nodes/node2/bin/nvram" <<'EOF'
#!/bin/sh
case "${2:-}" in jffs2_on) printf '1\n' ;; jffs2_scripts) printf '0\n' ;; esac
exit 0
EOF
chmod 755 "$CASE_DIR/nodes/node2/bin/nvram"

(
    unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
          LIB_JSON_LOADED LIB_MERVQT_LOADED LIB_NODE_JOBS_LOADED LIB_ACTION_LOCK_LOADED \
          LIB_OWNER_LOCK_LOADED LIB_ACTION_ACK_LOADED LIB_ACTION_PROGRESS_LOADED \
          LIB_ACTION_RUNTIME_LOADED LIB_UPDATE_STATE_LOADED MERV_SSH_SKIP_PING \
          SETTINGS_FILE TMPDIR
    export PATH="$BIN_DIR:/usr/bin:/bin"
    export MERV_BASE="$CASE_DIR/main"
    export MERV_STATE_ROOT="$CASE_DIR/state"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$CASE_DIR/state/ssh_trust"
    export MERV_SSH_TRUST_FILE="$CASE_DIR/state/ssh_trust/known_hosts.v1"
    export MERV_SSH_TRUST_PENDING_ROOT="$CASE_DIR/state/ssh_trust/pending"
    export MERV_SSH_TRUST_REQUESTS_ROOT="$CASE_DIR/state/ssh_trust/requests"
    export MERV_SSH_TRUST_STAGING_ROOT="$CASE_DIR/state/ssh_trust/staging"
    export MERV_SSH_TRUST_QUARANTINE_ROOT="$CASE_DIR/state/ssh_trust/quarantine"
    export MERV_SSH_TRUST_LOCK_PATH="$CASE_DIR/state/ssh_trust/state.lock"
    export MERV_SSH_HOME="$CASE_DIR/tmp/dbclient_home"
    export MERV_SSH_CLIENT="$BIN_DIR/dbclient"
    export MERV_SSH_CAPABILITY_PROVEN=1
    export MERV_SSH_RETRY_DELAY=0
    export TEST_NODES_ROOT="$CASE_DIR/nodes"
    export TEST_MAIN_BASE="$CASE_DIR/main"
    export LOG_chan_cli="$CASE_DIR/tmp/logs/cli_output.log"
    export LOG_chan_vlan="$CASE_DIR/tmp/logs/vlan_manager.log"
    export TEST_DB_LOG TEST_PING_LOG
    _exec_exe=$(readlink "/proc/$$/exe" 2>/dev/null || printf '/bin/sh')
    case "${_exec_exe##*/}" in
        busybox*) "$_exec_exe" sh "$MERV_BASE/functions/execute_nodes.sh" nodesonly >"$CASE_DIR/exec.out" 2>"$CASE_DIR/exec.err" ;;
        *) "$_exec_exe" "$MERV_BASE/functions/execute_nodes.sh" nodesonly >"$CASE_DIR/exec.out" 2>"$CASE_DIR/exec.err" ;;
    esac
) && fail 'case 13 partial preparation unexpectedly exited 0'

grep -Fq 'Node preparation was not complete for the configured set; refusing partial mutation' "$CASE_DIR/tmp/logs/cli_output.log" ||
    fail 'case 13 missing all-node preparation barrier diagnostic'
assert_eq "$(grep -c "^auth|${NODE1_ASUS}|stream_settings$" "$TEST_DB_LOG")" 1 'case 13 NODE1 should have completed prepare'
assert_eq "$(grep -c "^auth|${NODE2_ASUS}|stream_settings$" "$TEST_DB_LOG")" 0 'case 13 NODE2 should not have streamed settings'
assert_eq "$(grep -c '|launch_consolidated$' "$TEST_DB_LOG")" 0 'case 13 launched a node despite partial prepare failure'
[ -z "$(ls -A "$CASE_DIR/nodes/node1/status" 2>/dev/null)" ] || fail 'case 13 NODE1 launched despite NODE2 prepare failure'
[ -z "$(ls -A "$CASE_DIR/nodes/node2/status" 2>/dev/null)" ] || fail 'case 13 NODE2 launched despite prepare failure'
pass '13. All-node preparation barrier blocks all launches when any required NODE fails prepare'

# ============================================================================ #
# 14. R1: JFFS normalization (tr) emits valid '1' then exits nonzero           #
# ============================================================================ #
for _tr_fail_on in 1 2; do
    init_case "14_tr_fail_${_tr_fail_on}" asus1
    rm -rf "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings"
    TR_CTR="$CASE_DIR/tr.ctr"
    TR_HITS="$CASE_DIR/tr.hits"
    printf '0\n' > "$TR_CTR"
    : > "$TR_HITS"
    cat > "$CASE_DIR/nodes/node1/bin/tr" <<EOF
#!/bin/sh
n=\$(cat '$TR_CTR' 2>/dev/null || printf '0')
n=\$((n + 1))
printf '%s\n' "\$n" > '$TR_CTR'
if [ "\$n" -eq $_tr_fail_on ]; then
    printf 'hit_%s\n' "\$n" >> '$TR_HITS'
    printf '1'
    exit 9
fi
exec /usr/bin/tr "\$@"
EOF
    chmod 755 "$CASE_DIR/nodes/node1/bin/tr"
    if run_in_case 'sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"'; then
        fail "case 14 (tr fail on call $_tr_fail_on) unexpectedly succeeded"
    fi
    grep -Fqx "hit_${_tr_fail_on}" "$TR_HITS" || fail "case 14 (call $_tr_fail_on) tr fault was not reached"
    [ ! -d "$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings" ] ||
        fail "case 14 (call $_tr_fail_on) created settings dir after failed JFFS normalization"
    assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 "case 14 (call $_tr_fail_on) reached Hardware extract"
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 "case 14 (call $_tr_fail_on) streamed settings"
    grep -Fq 'Failed to determine JFFS status' "$TEST_MSG_LOG" ||
        fail "case 14 (call $_tr_fail_on) missing JFFS acquisition-failure diagnostic"
done
pass '14. JFFS normalization failure (tr emits 1, exits 9) blocks mkdir and publication'

# ============================================================================ #
# 15. Failed JFFS-response acquisition (cat fails after output)                #
# ============================================================================ #
for _cmode in partial complete; do
    init_case "15_cat_fail_${_cmode}" asus1
    NODE1_SET="$CASE_DIR/nodes/node1/jffs/addons/mervlan/settings/settings.json"
    cp "$NODE1_SET" "$CASE_DIR/before.json"
    FAULT_LOG="$CASE_DIR/fault.log"
    : > "$FAULT_LOG"
    if TEST_FAULT_LOG="$FAULT_LOG" TEST_CAT_MODE="$_cmode" run_in_case '
        export TEST_FAULT_LOG TEST_CAT_MODE
        cat() {
            case "$*" in
                *"settings.jffs"*)
                    printf "cat_fault_%s\n" "$TEST_CAT_MODE" >> "$TEST_FAULT_LOG"
                    if [ "$TEST_CAT_MODE" = partial ]; then
                        printf "MERV_JFFS_DIR"
                    else
                        printf "MERV_JFFS_DIR_READY\n"
                    fi
                    return 9
                    ;;
            esac
            command cat "$@"
        }
        sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"
    '; then
        fail "case 15 ($_cmode) accepted failed JFFS-response read"
    fi
    grep -Fqx "cat_fault_${_cmode}" "$FAULT_LOG" || fail "case 15 ($_cmode) cat fault was not reached"
    grep -Fq 'Failed to read JFFS readiness response' "$TEST_MSG_LOG" ||
        fail "case 15 ($_cmode) missing read-failure diagnostic"
    assert_eq "$(grep -c '|hw_extract$' "$TEST_DB_LOG")" 0 "case 15 ($_cmode) reached Hardware extract"
    assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 "case 15 ($_cmode) streamed settings"
    cmp -s "$CASE_DIR/before.json" "$NODE1_SET" || fail "case 15 ($_cmode) modified remote settings"
    [ ! -e "$CASE_DIR/tmp/node_jobs/work/settings.jffs" ] ||
        fail "case 15 ($_cmode) left settings.jffs behind"
done
pass '15. Failed JFFS-response acquisition (partial and complete output + rc=9) fails closed and cleans up'

# ============================================================================ #
# 16. Failed local output-file creation preserves caller survival & cleanup    #
# ============================================================================ #
# 16a. settings.jffs creation failure
init_case 16a_jffs_out_fail asus1
mkdir -p "$CASE_DIR/tmp/node_jobs/work/settings.jffs"
run_in_case '
    sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"
    printf "SURVIVED=%s\n" "$?" > "'"$CASE_DIR"'/survived"
' || fail 'case 16a subshell aborted unexpectedly'
assert_eq "$(cat "$CASE_DIR/survived" 2>/dev/null || printf '')" 'SURVIVED=1' 'case 16a caller must survive with rc=1'
assert_eq "$(grep -c '^auth|' "$TEST_DB_LOG")" 0 'case 16a opened SSH despite failed JFFS response staging'

# 16b. settings.hardware creation failure (with existing remote Hardware)
init_case 16b_hw_out_fail asus1
mkdir -p "$CASE_DIR/tmp/node_jobs/work/settings.hardware"
run_in_case '
    sync_settings_conf_for_node 1 "'"$NODE1_ASUS"'"
    printf "SURVIVED=%s\n" "$?" > "'"$CASE_DIR"'/survived"
' || fail 'case 16b subshell aborted unexpectedly'
assert_eq "$(cat "$CASE_DIR/survived" 2>/dev/null || printf '')" 'SURVIVED=1' 'case 16b caller must survive with rc=1'
assert_eq "$(grep -c '|stream_settings$' "$TEST_DB_LOG")" 0 'case 16b streamed settings after hardware buffer failure'
[ ! -e "$CASE_DIR/tmp/node_jobs/work/settings.jffs" ] || fail 'case 16b left settings.jffs behind'

# 16c. launch.out creation failure
init_case 16c_launch_out_fail asus1
mkdir -p "$CASE_DIR/tmp/node_jobs/work/launch.out"
run_in_case '
    execute_vlan_manager_on_node 1 "'"$NODE1_ASUS"'"
    printf "SURVIVED=%s\n" "$?" > "'"$CASE_DIR"'/survived"
' || fail 'case 16c subshell aborted unexpectedly'
assert_eq "$(cat "$CASE_DIR/survived" 2>/dev/null || printf '')" 'SURVIVED=1' 'case 16c caller must survive with rc=1'
assert_eq "$(grep -c '^auth|' "$TEST_DB_LOG")" 0 'case 16c opened SSH despite failed launch staging'
grep -Fq 'Failed to stage launch response' "$TEST_MSG_LOG" || fail 'case 16c missing launch staging diagnostic'
pass '16. Failed local output-file creation preserves caller survival, blocks mutation, and cleans up'

printf 'APPLY_PREPARE_LAUNCH_CONSOLIDATION_CONTRACT_OK\n'

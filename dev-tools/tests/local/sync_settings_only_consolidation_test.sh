#!/bin/sh
# GROUP=NODES SSH SETTINGS
# COLLISION=0
# PRIORITY=1
# R3-M3a-P2 focused contract test for Settings-only Sync transfer/verification
# consolidation. Exercises real functions/sync_nodes.sh, settings/lib_ssh.sh,
# settings/lib_ssh_trust.sh, settings/lib_json.sh, and settings/lib_node_jobs.sh
# in isolated virtual-node workspaces with reached fault injections.
# Full Sync also verifies distribution of the manual emergency cleaner.
# No real network or router contact is made.

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
ROOT="/tmp/mervlan_tmp/selftest.sync-settings-p2.$$"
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
REAL_OPENSSL=$(command -v openssl 2>/dev/null || printf '')
[ -n "$REAL_PY" ] || fail 'python3 is required for deterministic test fixture setup'
[ -n "$REAL_OPENSSL" ] || fail 'openssl is required for trust DB and digest fallback checks'

# Use the active shell interpreter for sub-invocations (covers both Dash and BusyBox ash).
ACTIVE_SH=$(readlink "/proc/$$/exe" 2>/dev/null || command -v sh)
case "${ACTIVE_SH##*/}" in
    busybox*) RUN_SH="$ACTIVE_SH sh" ;;
    *) RUN_SH="$ACTIVE_SH" ;;
esac

FAULT_HITS="$ROOT/fault_hits.log"
: > "$FAULT_HITS"

# Non-secret deterministic synthetic Ed25519 public key material.
NODE1_HOSTKEY_ALG="ssh-ed25519"
NODE1_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"
NODE2_HOSTKEY_ALG="ssh-ed25519"
NODE2_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIC"
CLIENT_PUBKEY_LINE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMD mervlan-p2-fixture"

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

cat > "$BIN_DIR/ping" <<'EOF'
#!/bin/sh
target=""
for a in "$@"; do target="$a"; done
[ -n "${TEST_PING_LOG:-}" ] && printf '%s\n' "$target" >> "$TEST_PING_LOG"
exit 0
EOF
chmod 700 "$BIN_DIR/ping"

cat > "$BIN_DIR/wget" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod 700 "$BIN_DIR/wget"

cat > "$BIN_DIR/dropbearkey" <<EOF
#!/bin/sh
printf 'Public key portion is:\n%s\nFingerprint: sha1!! 00:11:22:33\n' '$CLIENT_PUBKEY_LINE'
exit 0
EOF
chmod 700 "$BIN_DIR/dropbearkey"

# Instrumented dbclient shim with strict known_hosts check, remote command
# classification, virtual node root rewriting, and reached fault injections.
cat > "$BIN_DIR/dbclient" <<EOF
#!/bin/sh
set -u
_py='$REAL_PY'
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
    *'nvram get jffs2_on'*'SYNC_STAGE_READY'*) _purpose="jffs_stage_prepare" ;;
    *'json_extract_hardware_section'*) _purpose="hw_extract" ;;
    *'SYNC_SETTINGS_STAGED_OK'*) _purpose="stream_verified_settings" ;;
    *'cat > '*'&& mv '*) _purpose="stream_file_legacy" ;;
    *'tar -xf -'*) _purpose="batch_tar" ;;
    *'SYNC_BATCH_EXACT_OK'*) _purpose="verify_batch_manifest" ;;
    *'STAGED_SETTINGS_OK'*) _purpose="activate_settings_only" ;;
    *'STAGED_NODE_OK'*) _purpose="activate_full_staged" ;;
    *'ensure_node_flag'*) _purpose="set_node_flag_and_chmod" ;;
    *'rm -rf '*) _purpose="cleanup_remote_stage" ;;
esac

if [ ! -s "\$HOME/.ssh/known_hosts" ] || ! grep -Fq "\$_host " "\$HOME/.ssh/known_hosts" 2>/dev/null; then
    [ -n "\${TEST_DB_LOG:-}" ] && printf 'auth_reject|%s|%s\n' "\$_host" "\$_purpose" >> "\$TEST_DB_LOG"
    printf 'Host key mismatch for %s\n' "\$_host" >&2
    exit 1
fi

[ -n "\${TEST_DB_LOG:-}" ] && printf 'auth|%s|%s\n' "\$_host" "\$_purpose" >> "\$TEST_DB_LOG"

case "\$_host" in
    '$NODE1_ASUS'|'$NODE1_WAN') _ndir="\$TEST_NODES_ROOT/node1" ;;
    '$NODE2_ASUS') _ndir="\$TEST_NODES_ROOT/node2" ;;
    *) printf 'No route to host\n' >&2; exit 1 ;;
esac

_mapped=\$(printf '%s' "\$_cmd" | "\$_py" -c "
import re, sys
s = sys.stdin.read()
node, main_base, main_tmp = sys.argv[1], sys.argv[2], sys.argv[3]
pairs = [
    ('/jffs/addons/mervlan_backups', node + '/jffs/addons/mervlan_backups'),
    ('/jffs/addons/mervlan_state', node + '/jffs/addons/mervlan_state'),
    ('/jffs/addons/mervlan', node + '/jffs/addons/mervlan'),
    ('/jffs/scripts', node + '/jffs/scripts'),
    ('/www/user/mervlan', node + '/www/user/mervlan'),
]
if main_base:
    pairs.append((main_base, node + '/jffs/addons/mervlan'))
if main_tmp:
    pairs.append((main_tmp, node + '/tmp'))
pairs.sort(key=lambda kv: len(kv[0]), reverse=True)
mapping = dict(pairs)
pat = re.compile('|'.join(re.escape(k) for k, _ in pairs))
sys.stdout.write(pat.sub(lambda m: mapping[m.group(0)], s))
" "\$_ndir" "\${TEST_MAIN_BASE:-}" "\${TEST_MAIN_TMP:-}")

_fault="\${TEST_DB_FAULT:-}"
_fault_host="\${TEST_DB_FAULT_HOST:-*}"
_fault_match=0
if [ -n "\$_fault" ]; then
    case "\$_host" in
        \$_fault_host) _fault_match=1 ;;
    esac
fi

_hit() {
    [ -n "\${TEST_FAULT_HITS:-}" ] && printf 'HIT:%s\n' "\$1" >> "\$TEST_FAULT_HITS"
}

_run_remote() {
    env -i \
        PATH="\$_ndir/bin:/usr/bin:/bin" \
        HOME="\$_ndir/home" \
        MERV_BASE="\$_ndir/jffs/addons/mervlan" \
        SCRIPTS_DIR="\$_ndir/jffs/scripts" \
        MERV_STATE_ROOT="\$_ndir/jffs/addons/mervlan_state" \
        /bin/sh -c "\$1"
}

if [ "\$_fault_match" -eq 1 ]; then
    case "\$_fault:\$_purpose" in
        source-error:stream_verified_settings)
            _hit source-error
            { head -c 20; return 1; } | _run_remote "\$_mapped"
            exit 1
            ;;
        short-transfer:stream_verified_settings)
            _hit short-transfer
            head -c 30 | _run_remote "\$_mapped"
            exit \$?
            ;;
        corrupt-transfer:stream_verified_settings)
            _hit corrupt-transfer
            sed 's/"MODEL"/"MODXL"/' | _run_remote "\$_mapped"
            exit \$?
            ;;
        no-digest-tool:stream_verified_settings)
            _hit no-digest-tool
            _wrap="type() { case \"\\\$1\" in sha256sum|md5sum|openssl) return 1 ;; esac; command -v \"\\\$1\" >/dev/null 2>&1; }; \$_mapped"
            _run_remote "\$_wrap"
            exit \$?
            ;;
        digest-tool-fail:stream_verified_settings)
            _hit digest-tool-fail
            _wrap="sha256sum() { return 1; }; md5sum() { return 1; }; openssl() { return 1; }; \$_mapped"
            _run_remote "\$_wrap"
            exit \$?
            ;;
        missing-receipt:stream_verified_settings)
            _hit missing-receipt
            cat >/dev/null
            exit 0
            ;;
        malformed-receipt-noise:stream_verified_settings)
            _hit malformed-receipt-noise
            cat >/dev/null
            printf 'banner noise\nSYNC_SETTINGS_STAGED_OK\n'
            exit 0
            ;;
        malformed-receipt-extra:stream_verified_settings)
            _hit malformed-receipt-extra
            cat >/dev/null
            printf 'SYNC_SETTINGS_STAGED_OK extra\n'
            exit 0
            ;;
        nonzero-with-receipt:stream_verified_settings)
            _hit nonzero-with-receipt
            cat >/dev/null
            printf 'SYNC_SETTINGS_STAGED_OK\n'
            exit 1
            ;;
        stage-target-dir:stream_verified_settings)
            _hit stage-target-dir
            _tpath=\$(printf '%s\n' "\$_mapped" | sed -n "s/.*target='\([^']*\)'.*/\1/p")
            [ -n "\$_tpath" ] && mkdir -p "\$_tpath"
            _run_remote "\$_mapped"
            exit \$?
            ;;
        interrupt-activation:activate_settings_only)
            _hit interrupt-activation
            printf 'Connection closed during activation\n' >&2
            exit 1
            ;;
    esac
fi

_run_remote "\$_mapped"
EOF
chmod 700 "$BIN_DIR/dbclient"

# Build canonical trust DB containing NODE1 (ASUS), NODE1 (WAN) optional, and NODE2 (ASUS).
build_trust_db() {
    _btd_out="$1"
    _btd_n1_ip="$2"
    _btd_cnt="$3"
    _t="$ROOT/trust_build_${_btd_cnt}_${_btd_n1_ip}"
    rm -rf "$_t"
    mkdir -p "$_t/pending" "$_t/requests" "$_t/staging" "$_t/quarantine" || exit 1
    (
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
        _s1=$(merv_ssh_trust_stage_record 1 "$NODE1_MAC" "$_btd_n1_ip" 22 "$NODE1_HOSTKEY_ALG" "$NODE1_HOSTKEY_B64" "$NODE1_FP") || exit 1
        merv_ssh_trust_publish_stage "$_s1" || exit 1
        if [ "$_btd_cnt" -ge 2 ]; then
            _s2=$(merv_ssh_trust_stage_record 2 "$NODE2_MAC" "$NODE2_ASUS" 22 "$NODE2_HOSTKEY_ALG" "$NODE2_HOSTKEY_B64" "$NODE2_FP") || exit 1
            merv_ssh_trust_publish_stage "$_s2" || exit 1
        fi
        cp "$_t/known_hosts.v1" "$_btd_out"
    ) || fail "could not build trust DB for $_btd_n1_ip"
}

TRUST_1NODE="$ROOT/trust_1node.v1"
TRUST_2NODE="$ROOT/trust_2node.v1"
build_trust_db "$TRUST_1NODE" "$NODE1_ASUS" 1
build_trust_db "$TRUST_2NODE" "$NODE1_ASUS" 2

setup_virtual_node() {
    _svn_dir="$1"
    _svn_id="$2"
    _svn_pub_mode="${3:-symlink}"
    rm -rf "$_svn_dir"
    mkdir -p \
        "$_svn_dir/jffs/addons/mervlan/settings" \
        "$_svn_dir/jffs/addons/mervlan/functions" \
        "$_svn_dir/jffs/addons/mervlan/templates" \
        "$_svn_dir/jffs/addons/mervlan_backups" \
        "$_svn_dir/jffs/addons/mervlan_state" \
        "$_svn_dir/jffs/scripts" \
        "$_svn_dir/www/user/mervlan/settings" \
        "$_svn_dir/tmp/logs" "$_svn_dir/tmp/locks" "$_svn_dir/tmp/results" \
        "$_svn_dir/home" "$_svn_dir/bin" || exit 1

    cp "$REPO"/settings/*.sh "$_svn_dir/jffs/addons/mervlan/settings/"
    cp "$REPO/functions/mervlan_node_runner.sh" "$_svn_dir/jffs/addons/mervlan/functions/"
    chmod 755 "$_svn_dir/jffs/addons/mervlan/functions/mervlan_node_runner.sh"

    sed \
        -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$_svn_dir/tmp\"|" \
        -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$_svn_dir/jffs/scripts\"|" \
        -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$_svn_dir/www/user/mervlan\"|" \
        "$REPO/settings/var_settings.sh" > "$_svn_dir/jffs/addons/mervlan/settings/var_settings.sh"

    printf '#!/bin/sh\n### >>> MERVLAN START: services-start [tpl=services-start-addon.v1]\n### >>> MERVLAN START: services-start [tpl=services-start.v1]\n' \
        > "$_svn_dir/jffs/scripts/services-start"
    printf '#!/bin/sh\n### >>> MERVLAN START: service-event [tpl=service-event.v1]\n' \
        > "$_svn_dir/jffs/scripts/service-event"
    chmod 755 "$_svn_dir/jffs/scripts/services-start" "$_svn_dir/jffs/scripts/service-event"

    cat > "$_svn_dir/jffs/addons/mervlan/settings/settings.json" <<EOF
{
  "General": {
    "IS_NODE": "1",
    "NODE_ID": "$_svn_id",
    "BOOT_ENABLED": "1",
    "DRY_RUN": "no"
  },
  "Hardware": {
    "MODEL": "ZenWiFi_XT8_NODE${_svn_id}",
    "PRODUCTID": "ZenWiFi_XT8",
    "MAX_ETH_PORTS": "3",
    "MAX_SSIDS": "12",
    "LAN_PORT_LABEL_OVERRIDES": ""
  }
}
EOF
    chmod 600 "$_svn_dir/jffs/addons/mervlan/settings/settings.json"
    if [ "$_svn_pub_mode" = "regular" ]; then
        printf '{"legacy":"copy"}\n' > "$_svn_dir/www/user/mervlan/settings/settings.json"
        chmod 644 "$_svn_dir/www/user/mervlan/settings/settings.json"
    else
        ln -sf "$_svn_dir/jffs/addons/mervlan/settings/settings.json" \
            "$_svn_dir/www/user/mervlan/settings/settings.json"
    fi

    cat > "$_svn_dir/bin/nvram" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "get" ]; then
    case "${2:-}" in
        jffs2_on|jffs2_scripts) printf '1\n'; exit 0 ;;
    esac
fi
exit 0
EOF
    chmod 755 "$_svn_dir/bin/nvram"
}

setup_case_env() {
    _sc_dir="$1"
    _sc_nodes="$2"
    _sc_trust="$3"
    _sc_wan_native="${4:-0}"
    _sc_saved_dry="${5:-no}"
    _sc_pub_mode="${6:-symlink}"

    rm -rf "$_sc_dir"
    mkdir -p \
        "$_sc_dir/merv_base/settings" \
        "$_sc_dir/merv_base/functions" \
        "$_sc_dir/merv_base/templates" \
        "$_sc_dir/merv_base/EMERG" \
        "$_sc_dir/merv_base/.ssh" \
        "$_sc_dir/tmp/logs" "$_sc_dir/tmp/locks" "$_sc_dir/tmp/results" \
        "$_sc_dir/tmp/node_jobs" "$_sc_dir/tmp/dbclient_home" \
        "$_sc_dir/state/ssh_trust/pending" \
        "$_sc_dir/state/ssh_trust/requests" \
        "$_sc_dir/state/ssh_trust/staging" \
        "$_sc_dir/state/ssh_trust/quarantine" \
        "$_sc_dir/nodes" || exit 1

    cp "$REPO"/settings/*.sh "$_sc_dir/merv_base/settings/"
    cp "$REPO"/functions/*.sh "$_sc_dir/merv_base/functions/"
    cp "$REPO"/templates/*.sh "$_sc_dir/merv_base/templates/"
    cp "$REPO/EMERG/mervlan_full_cleanup.sh" "$_sc_dir/merv_base/EMERG/" || fail 'copy emergency cleaner fixture'
    chmod 755 "$_sc_dir/merv_base/functions"/*.sh

    cat > "$_sc_dir/merv_base/functions/mervlan_boot.sh" <<'EOF'
#!/bin/sh
case "${1:-}" in
    report) printf 'addon=node-on event=active boot=1 cron=present\n' ;;
esac
exit 0
EOF
    cat > "$_sc_dir/merv_base/functions/hw_probe.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod 755 "$_sc_dir/merv_base/functions/mervlan_boot.sh" "$_sc_dir/merv_base/functions/hw_probe.sh"

    sed \
        -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$_sc_dir/tmp\"|" \
        -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$_sc_dir/scripts\"|" \
        -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$_sc_dir/www\"|" \
        -e "s|readonly DROPBEARKEY=\"/usr/bin/dropbearkey\"|readonly DROPBEARKEY=\"$BIN_DIR/dropbearkey\"|" \
        "$REPO/settings/var_settings.sh" > "$_sc_dir/merv_base/settings/var_settings.sh"

    sed -e "s|/root/.ssh/authorized_keys|$_sc_dir/authorized_keys|g" \
        -e "s|ping -c 1|$BIN_DIR/ping -c 1|g" \
        "$REPO/functions/sync_nodes.sh" > "$_sc_dir/merv_base/functions/sync_nodes.sh"
    sed -e "s|ping -c 1|$BIN_DIR/ping -c 1|g" \
        -e "s|wget -T3|$BIN_DIR/wget -T3|g" \
        "$REPO/settings/lib_ssh.sh" > "$_sc_dir/merv_base/settings/lib_ssh.sh"
    sed "s|/tmp/mervlan_tmp/ssh_hostkey_probe.\[0-9\]\*|$_sc_dir/tmp/ssh_hostkey_probe.[0-9]*|g" \
        "$REPO/functions/ssh_hostkey_probe.sh" > "$_sc_dir/merv_base/functions/ssh_hostkey_probe.sh"
    chmod 755 "$_sc_dir/merv_base/functions/sync_nodes.sh" "$_sc_dir/merv_base/functions/ssh_hostkey_probe.sh"

    "$REAL_PY" - "$REPO/settings/settings.json" "$_sc_dir/merv_base/settings/settings.json" \
        "$_sc_nodes" "$NODE1_ASUS" "$NODE1_MAC" "$NODE2_ASUS" "$NODE2_MAC" \
        "$_sc_wan_native" "$NODE1_WAN" "$_sc_saved_dry" <<'PY'
import json, sys
src, dst, cnt, ip1, mac1, ip2, mac2, wan_en, wan_ip, saved_dry = sys.argv[1:]
cnt = int(cnt)
with open(src, 'r') as f:
    d = json.load(f)
d['General']['DRY_RUN'] = saved_dry
d['General']['NODE_PARALLELISM'] = '2'
d['General']['BOOT_ENABLED'] = '1'
d['SSH']['SSH_USER'] = 'admin'
d['SSH']['SSH_PORT'] = '22'
d['SSH']['NODE_SSH_USER'] = 'admin'
d['SSH']['NODE_SSH_PORT'] = '22'
d['SSH']['SSH_KEYS_INSTALLED'] = '1'
d['Nodes']['NODE1'] = ip1
d['Nodes']['AUTO_NODE1_MAC'] = mac1
if wan_en == '1':
    d['Nodes']['NODE1_WAN_NATIVE_IP'] = wan_ip
    d['VLAN'].setdefault('WAN_Native', {})['WAN_NATIVE_NODE1'] = '190'
if cnt >= 2:
    d['Nodes']['NODE2'] = ip2
    d['Nodes']['AUTO_NODE2_MAC'] = mac2
else:
    d['Nodes']['NODE2'] = 'none'
    d['Nodes'].pop('AUTO_NODE2_MAC', None)
d['VLAN']['Trunks']['TRUNK1'] = '1'
d['VLAN']['Trunks']['TAGGED_TRUNK1'] = '10,20'
d['VLAN']['Pool']['VLAN_01'] = '10'
d['VLAN']['Pool']['VLAN_02'] = '20'
with open(dst, 'w') as f:
    json.dump(d, f, indent=2)
    f.write('\n')
PY

    printf 'DUMMY-DROPBEAR-PRIVATE-KEY-FIXTURE\n' > "$_sc_dir/merv_base/.ssh/vlan_manager"
    chmod 600 "$_sc_dir/merv_base/.ssh/vlan_manager"
    printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$_sc_dir/merv_base/.ssh/vlan_manager.pub"
    chmod 644 "$_sc_dir/merv_base/.ssh/vlan_manager.pub"
    printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$_sc_dir/authorized_keys"
    chmod 600 "$_sc_dir/authorized_keys"

    cp "$_sc_trust" "$_sc_dir/state/ssh_trust/known_hosts.v1"
    chmod 600 "$_sc_dir/state/ssh_trust/known_hosts.v1"

    setup_virtual_node "$_sc_dir/nodes/node1" 1 "$_sc_pub_mode"
    if [ "$_sc_nodes" -ge 2 ]; then
        setup_virtual_node "$_sc_dir/nodes/node2" 2 "$_sc_pub_mode"
    fi
}

run_sync_case() {
    _rsc_dir="$1"
    _rsc_fault="${2:-}"
    _rsc_fault_host="${3:-*}"
    shift 3
    : > "$_rsc_dir/db.log"
    : > "$_rsc_dir/ping.log"
    (
        unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
            LIB_JSON_LOADED LIB_MERVQT_LOADED LIB_NODE_JOBS_LOADED LIB_ACTION_LOCK_LOADED \
            LIB_OWNER_LOCK_LOADED LIB_ACTION_ACK_LOADED LIB_ACTION_PROGRESS_LOADED \
            LIB_ACTION_RUNTIME_LOADED LIB_UPDATE_STATE_LOADED LIB_SETTINGS_RECONCILE_LOADED \
            MERV_SSH_TRUST_VALIDATED_FILE MERV_SSH_TRUST_VALIDATED_DIGEST \
            MERV_SSH_TRUST_FIND_CACHE_NODE MERV_SSH_TRUST_FIND_CACHE_DIGEST \
            MERV_SSH_PREFLIGHT_ENDPOINT_MAP MERV_SSH_SYNC_ENDPOINT_MAP MERV_SSH_SKIP_PING \
            SETTINGS_FILE TMPDIR DRY_RUN
        export PATH="$BIN_DIR:/usr/bin:/bin"
        export MERV_BASE="$_rsc_dir/merv_base"
        export MERV_STATE_ROOT="$_rsc_dir/state"
        export MERV_SSH_TRUST_TEST_MODE=1
        export MERV_SSH_TRUST_ROOT="$_rsc_dir/state/ssh_trust"
        export MERV_SSH_TRUST_FILE="$_rsc_dir/state/ssh_trust/known_hosts.v1"
        export MERV_SSH_TRUST_PENDING_ROOT="$_rsc_dir/state/ssh_trust/pending"
        export MERV_SSH_TRUST_REQUESTS_ROOT="$_rsc_dir/state/ssh_trust/requests"
        export MERV_SSH_TRUST_STAGING_ROOT="$_rsc_dir/state/ssh_trust/staging"
        export MERV_SSH_TRUST_QUARANTINE_ROOT="$_rsc_dir/state/ssh_trust/quarantine"
        export MERV_SSH_TRUST_LOCK_PATH="$_rsc_dir/state/ssh_trust/state.lock"
        export MERV_SSH_HOME="$_rsc_dir/tmp/dbclient_home"
        export MERV_SSH_CLIENT="$BIN_DIR/dbclient"
        export MERV_SSH_CAPABILITY_PROVEN=1
        export TEST_NODES_ROOT="$_rsc_dir/nodes"
        export TEST_MAIN_BASE="$_rsc_dir/merv_base"
        export TEST_MAIN_TMP="$_rsc_dir/tmp"
        export TEST_DB_LOG="$_rsc_dir/db.log"
        export TEST_PING_LOG="$_rsc_dir/ping.log"
        export TEST_DB_FAULT="$_rsc_fault"
        export TEST_DB_FAULT_HOST="$_rsc_fault_host"
        export TEST_FAULT_HITS="$FAULT_HITS"
        $RUN_SH "$MERV_BASE/functions/sync_nodes.sh" "$@" >"$_rsc_dir/stdout.log" 2>"$_rsc_dir/stderr.log"
    )
}

assert_no_workspace_leaks() {
    _awl_dir="$1"
    _awl_label="$2"
    if ls -d "$_awl_dir/tmp/dbclient_home"/ssh_op.* >/dev/null 2>&1; then
        fail "$_awl_label: leftover ssh_op workspace"
    fi
    if ls -d "$_awl_dir/state/ssh_trust/staging"/fp.* >/dev/null 2>&1; then
        fail "$_awl_label: leftover fp staging workspace"
    fi
    if find "$_awl_dir/tmp" -name 'merv_sync_expected_*' -o -name 'settings_prepared_node*' -o -name 'remote_hw_node*' 2>/dev/null | grep -q .; then
        fail "$_awl_label: leftover main temp/breadcrumb file"
    fi
    if find "$_awl_dir/nodes" \( -name 'settings.json.tmp.*' -o -name 'settings.json.sync.*' \) 2>/dev/null | grep -q .; then
        fail "$_awl_label: leftover remote settings temp file"
    fi
}

# ============================================================================
# 1. Exact payload preservation, 5-session count, symlink & legacy public copy
# ============================================================================
C1="$ROOT/case1_exact_symlink"
setup_case_env "$C1" 1 "$TRUST_1NODE" 0 no symlink
pub1="$C1/nodes/node1/www/user/mervlan/settings/settings.json"
link_inode=$(stat -c %i "$pub1")
run_sync_case "$C1" "" "*" --settings-only || fail 'case1: settings-only sync failed'

assert_eq 1 "$(grep -c '^probe|' "$C1/db.log")" 'case1: hostkey probe count'
assert_eq 5 "$(grep -c '^auth|' "$C1/db.log")" 'case1: authenticated SSH session count'
assert_eq 0 "$(grep -c '^auth_reject|' "$C1/db.log")" 'case1: rejected auth count'
assert_eq 1 "$(wc -l < "$C1/ping.log" | tr -d ' ')" 'case1: post-auth ping count'
assert_eq 0 "$(grep -c '|verify_batch_manifest$' "$C1/db.log")" 'case1: separate verify_batch_manifest must not run'
assert_eq "auth_test,jffs_stage_prepare,hw_extract,stream_verified_settings,activate_settings_only" \
    "$(awk -F'|' '$1=="auth"{print $3}' "$C1/db.log" | paste -sd, -)" \
    'case1: exact ordered auth session sequence'

n1set="$C1/nodes/node1/jffs/addons/mervlan/settings/settings.json"
grep -q '"IS_NODE"[[:space:]]*:[[:space:]]*"1"' "$n1set" || fail 'case1: missing IS_NODE=1'
grep -q '"NODE_ID"[[:space:]]*:[[:space:]]*"1"' "$n1set" || fail 'case1: missing NODE_ID=1'
grep -q '"MODEL"[[:space:]]*:[[:space:]]*"ZenWiFi_XT8_NODE1"' "$n1set" || fail 'case1: lost NODE1 Hardware'
grep -q '"TRUNK1"[[:space:]]*:[[:space:]]*"0"' "$n1set" || fail 'case1: missing disabled TRUNK1'
grep -q '"TAGGED_TRUNK1"[[:space:]]*:[[:space:]]*"none"' "$n1set" || fail 'case1: missing TAGGED_TRUNK1'
assert_eq 600 "$(stat -c %a "$n1set")" 'case1: active settings mode'
[ -L "$pub1" ] || fail 'case1: public settings symlink was replaced'
assert_eq "$link_inode" "$(stat -c %i "$pub1")" 'case1: public symlink inode preserved'
if ls -d "$C1/nodes/node1/jffs/addons/mervlan_backups"/.mervlan.new.* >/dev/null 2>&1; then
    fail 'case1: staging directory left behind'
fi
assert_no_workspace_leaks "$C1" 'case1'
pass 'case1-exact-payload-5-sessions-symlink'

C1B="$ROOT/case1b_legacy_public_copy"
setup_case_env "$C1B" 1 "$TRUST_1NODE" 0 no regular
run_sync_case "$C1B" "" "*" --settings-only || fail 'case1b: settings-only sync failed'
pub1b="$C1B/nodes/node1/www/user/mervlan/settings/settings.json"
n1bset="$C1B/nodes/node1/jffs/addons/mervlan/settings/settings.json"
[ ! -L "$pub1b" ] || fail 'case1b: regular public copy unexpectedly became symlink'
assert_eq 644 "$(stat -c %a "$pub1b")" 'case1b: legacy public copy mode'
cmp -s "$n1bset" "$pub1b" || fail 'case1b: public copy differs from canonical settings'
assert_no_workspace_leaks "$C1B" 'case1b'
pass 'case1b-legacy-regular-public-copy'

# ============================================================================
# 2. Reached stream/transfer/digest/receipt/staging/activation fault injections
# ============================================================================
for fault in \
    source-error \
    short-transfer \
    corrupt-transfer \
    no-digest-tool \
    digest-tool-fail \
    missing-receipt \
    malformed-receipt-noise \
    malformed-receipt-extra \
    nonzero-with-receipt \
    stage-target-dir; do
    CF="$ROOT/case_fault_${fault}"
    setup_case_env "$CF" 1 "$TRUST_1NODE" 0 no symlink
    nset="$CF/nodes/node1/jffs/addons/mervlan/settings/settings.json"
    cp "$nset" "$CF/node1.before"
    if run_sync_case "$CF" "$fault" "*" --settings-only; then
        fail "fault-$fault: settings-only sync unexpectedly succeeded"
    fi
    cmp -s "$CF/node1.before" "$nset" || fail "fault-$fault: live NODE1 settings were modified"
    assert_eq 0 "$(grep -c '|activate_settings_only$' "$CF/db.log")" "fault-$fault: activation must not run"
    assert_eq 1 "$(grep -c '|cleanup_remote_stage$' "$CF/db.log")" "fault-$fault: failed stage must be cleaned up"
    if ls -d "$CF/nodes/node1/jffs/addons/mervlan_backups"/.mervlan.new.* >/dev/null 2>&1; then
        fail "fault-$fault: remote stage left behind after cleanup"
    fi
    assert_no_workspace_leaks "$CF" "fault-$fault"
    pass "fault-$fault-rejected-and-cleaned"
done

# ============================================================================
# 3. Interrupted activation (after verified staging succeeded)
# ============================================================================
C3="$ROOT/case3_interrupt_activation"
setup_case_env "$C3" 1 "$TRUST_1NODE" 0 no symlink
cp "$C3/nodes/node1/jffs/addons/mervlan/settings/settings.json" "$C3/node1.before"
if run_sync_case "$C3" "interrupt-activation" "*" --settings-only; then
    fail 'case3: interrupted activation unexpectedly succeeded'
fi
assert_eq 1 "$(grep -c '|stream_verified_settings$' "$C3/db.log")" 'case3: verified stream should have completed'
assert_eq 1 "$(grep -c '|activate_settings_only$' "$C3/db.log")" 'case3: activation should have been attempted'
assert_eq 1 "$(grep -c '|cleanup_remote_stage$' "$C3/db.log")" 'case3: failed activation must clean stage'
cmp -s "$C3/node1.before" "$C3/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case3: live settings changed'
if ls -d "$C3/nodes/node1/jffs/addons/mervlan_backups"/.mervlan.new.* >/dev/null 2>&1; then
    fail 'case3: stage left behind after interrupted activation'
fi
assert_no_workspace_leaks "$C3" 'case3'
pass 'case3-interrupted-activation-cleaned'

# ============================================================================
# 4. Blocked staging via pre-existing Recovery slot
# ============================================================================
C4="$ROOT/case4_recovery_slot_blocked"
setup_case_env "$C4" 1 "$TRUST_1NODE" 0 no symlink
mkdir -p "$C4/nodes/node1/jffs/addons/mervlan_backups/.mervlan.recovery"
printf 'keep-recovery\n' > "$C4/nodes/node1/jffs/addons/mervlan_backups/.mervlan.recovery/marker"
cp "$C4/nodes/node1/jffs/addons/mervlan/settings/settings.json" "$C4/node1.before"
if run_sync_case "$C4" "" "*" --settings-only; then
    fail 'case4: sync unexpectedly succeeded with recovery slot present'
fi
assert_eq 2 "$(grep -c '^auth|' "$C4/db.log")" 'case4: must stop right after jffs_stage_prepare'
assert_eq 0 "$(grep -c '|hw_extract$' "$C4/db.log")" 'case4: hw_extract must not run'
assert_eq 0 "$(grep -c '|stream_verified_settings$' "$C4/db.log")" 'case4: stream must not run'
assert_eq 0 "$(grep -c '|cleanup_remote_stage$' "$C4/db.log")" 'case4: must not remove recovery slot'
[ -f "$C4/nodes/node1/jffs/addons/mervlan_backups/.mervlan.recovery/marker" ] || fail 'case4: recovery marker removed'
cmp -s "$C4/node1.before" "$C4/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case4: live settings modified'
assert_no_workspace_leaks "$C4" 'case4'
pass 'case4-recovery-slot-blocked-staging'

# ============================================================================
# 5. Direct unit faults on sync_stream_verified_settings:
#    - disappearing source after contract (0 SSH sessions)
#    - wrong expected size / wrong expected digest
#    - invalid/traversal target path (0 SSH sessions)
#    - OpenSSL SHA-256 fallback & MD5 fallback on both sender and receiver
# ============================================================================
C5="$ROOT/case5_direct_unit"
mkdir -p "$C5/stage/settings" "$C5/hash-bin"
printf '{"General":{"IS_NODE":"1","NODE_ID":"1"}}\n' > "$C5/prepared.json"
(
    unset LIB_NODE_JOBS_LOADED LIB_JSON_LOADED LIB_MERVQT_LOADED LIB_IDENTITY_LOADED
    MERV_BASE="$REPO"
    VAR_SETTINGS_LOADED=1
    LIB_OWNER_LOCK_LOADED=1
    LIB_RADIO_LOADED=1
    . "$REPO/settings/lib_identity.sh"
    . "$REPO/settings/lib_mervqt.sh"
    . "$REPO/settings/lib_json.sh"
    . "$REPO/settings/lib_node_jobs.sh"
    eval "$(sed -n '/^sync_stream_verified_settings()/,/^}/p' "$REPO/functions/sync_nodes.sh")"

    : > "$C5/stream_calls"
    merv_ssh_stream_stdin() {
        printf 'call|%s|%s\n' "$1" "$2" >> "$C5/stream_calls"
        _cmd="$3"
        if [ -n "${HIDE_HASH_UTILS:-}" ]; then
            _cmd="type() { case \",$HIDE_HASH_UTILS,\" in *\",\$1,\"*) return 1 ;; esac; command -v \"\$1\" >/dev/null 2>&1; }; $_cmd"
        fi
        /bin/sh -c "$_cmd"
    }

    # 5a. Invalid / traversal target paths -> 0 SSH calls
    if sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "relative/settings.json"; then
        fail 'case5a: accepted relative target'
    fi
    if sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "/tmp/../etc/settings.json"; then
        fail 'case5a: accepted traversal target'
    fi
    assert_eq 0 "$(wc -l < "$C5/stream_calls" | tr -d ' ')" 'case5a: invalid target opened SSH'

    # 5b. Disappearing source after mnj_settings_file_contract -> 0 SSH calls
    cp "$C5/prepared.json" "$C5/disappear.json"
    (
        _orig_contract=$(sed -n '/^mnj_settings_file_contract()/,/^}/p' "$REPO/settings/lib_node_jobs.sh")
        mnj_settings_file_contract() {
            eval "_inner_${_orig_contract}"
            _inner_mnj_settings_file_contract "$@" || return 1
            printf 'HIT:source-disappeared\n' >> "$FAULT_HITS"
            rm -f "$1"
        }
        if sync_stream_verified_settings 1 192.0.2.1 "$C5/disappear.json" "$C5/stage/settings/settings.json" 2>/dev/null; then
            fail 'case5b: accepted disappearing source'
        fi
    )
    assert_eq 0 "$(wc -l < "$C5/stream_calls" | tr -d ' ')" 'case5b: disappearing source opened SSH'
    [ ! -e "$C5/stage/settings/settings.json" ] || fail 'case5b: target created on missing source'

    # 5c. Wrong expected size -> rejected on receiver, temp removed, target not created
    (
        _orig_contract=$(sed -n '/^mnj_settings_file_contract()/,/^}/p' "$REPO/settings/lib_node_jobs.sh")
        mnj_settings_file_contract() {
            eval "_inner_${_orig_contract}"
            _inner_mnj_settings_file_contract "$@" || return 1
            MNJ_SETTINGS_SIZE=$((MNJ_SETTINGS_SIZE + 1))
            printf 'HIT:wrong-size-contract\n' >> "$FAULT_HITS"
        }
        if sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "$C5/stage/settings/settings.json"; then
            fail 'case5c: accepted wrong size contract'
        fi
    )
    [ ! -e "$C5/stage/settings/settings.json" ] || fail 'case5c: target created on wrong size'
    if ls "$C5/stage/settings"/settings.json.tmp.* >/dev/null 2>&1; then fail 'case5c: temp leaked'; fi

    # 5d. Wrong expected digest -> rejected on receiver, temp removed, target not created
    (
        _orig_contract=$(sed -n '/^mnj_settings_file_contract()/,/^}/p' "$REPO/settings/lib_node_jobs.sh")
        mnj_settings_file_contract() {
            eval "_inner_${_orig_contract}"
            _inner_mnj_settings_file_contract "$@" || return 1
            if [ "$MNJ_SETTINGS_ALGO" = md5 ]; then
                MNJ_SETTINGS_DIGEST="00000000000000000000000000000000"
            else
                MNJ_SETTINGS_DIGEST="0000000000000000000000000000000000000000000000000000000000000000"
            fi
            printf 'HIT:wrong-digest-contract\n' >> "$FAULT_HITS"
        }
        if sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "$C5/stage/settings/settings.json"; then
            fail 'case5d: accepted wrong digest contract'
        fi
    )
    [ ! -e "$C5/stage/settings/settings.json" ] || fail 'case5d: target created on wrong digest'
    if ls "$C5/stage/settings"/settings.json.tmp.* >/dev/null 2>&1; then fail 'case5d: temp leaked'; fi

    # 5e. OpenSSL SHA-256 and md5sum fallback providers (works under Dash and BusyBox standalone)
    for applet in wc cat sed sh rm mv cmp grep; do
        _bin=$(env PATH=/usr/bin:/bin /bin/sh -c "command -v $applet") || fail "case5e: missing $applet"
        ln -sf "$_bin" "$C5/hash-bin/$applet"
    done
    cat > "$C5/hash-bin/openssl" <<EOF
#!/bin/sh
printf 'openssl\n' >> '$C5/hash_hits'
exec '$REAL_OPENSSL' "\$@"
EOF
    chmod 700 "$C5/hash-bin/openssl"
    REAL_MD5=$(env PATH=/usr/bin:/bin /bin/sh -c 'command -v md5sum') || fail 'case5e: missing md5sum'
    cat > "$C5/hash-bin/md5sum" <<EOF
#!/bin/sh
printf 'md5sum\n' >> '$C5/hash_hits'
exec '$REAL_MD5' "\$@"
EOF
    chmod 700 "$C5/hash-bin/md5sum"
    : > "$C5/hash_hits"

    (
        PATH="$C5/hash-bin"
        type() {
            case ",${HIDE_HASH_UTILS:-}," in *",$1,"*) return 1 ;; esac
            command -v "$1" >/dev/null 2>&1
        }
        md5sum() {
            printf 'md5sum\n' >> "$C5/hash_hits"
            "$REAL_MD5" "$@"
        }
        HIDE_HASH_UTILS=sha256sum,md5sum sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "$C5/stage/settings/settings.json" ||
            fail 'case5e: openssl sha256 fallback failed'
        assert_eq sha256 "$MNJ_SETTINGS_ALGO" 'case5e: openssl fallback algo'
        cmp -s "$C5/prepared.json" "$C5/stage/settings/settings.json" || fail 'case5e: openssl payload mismatch'
        [ "$(grep -c '^openssl$' "$C5/hash_hits")" -ge 2 ] || fail 'case5e: openssl fallback not reached on sender+receiver'
        printf 'HIT:openssl-fallback\n' >> "$FAULT_HITS"

        rm -f "$C5/stage/settings/settings.json"
        _ssl_before=$(grep -c '^openssl$' "$C5/hash_hits")
        HIDE_HASH_UTILS=sha256sum sync_stream_verified_settings 1 192.0.2.1 "$C5/prepared.json" "$C5/stage/settings/settings.json" ||
            fail 'case5e: md5sum fallback failed'
        assert_eq md5 "$MNJ_SETTINGS_ALGO" 'case5e: md5 fallback algo'
        assert_eq 32 "${#MNJ_SETTINGS_DIGEST}" 'case5e: md5 digest length'
        cmp -s "$C5/prepared.json" "$C5/stage/settings/settings.json" || fail 'case5e: md5 payload mismatch'
        assert_eq "$_ssl_before" "$(grep -c '^openssl$' "$C5/hash_hits")" 'case5e: md5 path unexpectedly called openssl'
        [ "$(grep -c '^md5sum$' "$C5/hash_hits")" -ge 2 ] || fail 'case5e: md5sum fallback not reached on sender+receiver'
        printf 'HIT:md5-fallback\n' >> "$FAULT_HITS"
    )
) || exit 1
pass 'case5-direct-unit-source-size-digest-openssl-md5'

# ============================================================================
# 6. Endpoint pinning (WAN-native) + post-auth ping skip policy
# ============================================================================
C6="$ROOT/case6_endpoint_pin"
setup_case_env "$C6" 1 "$TRUST_1NODE" 1 no symlink
run_sync_case "$C6" "" "*" --settings-only || fail 'case6: WAN-native pinned settings-only sync failed'
assert_eq 1 "$(grep -c "^probe|${NODE1_WAN}|hostkey$" "$C6/db.log")" 'case6: preflight must probe WAN endpoint'
assert_eq 5 "$(grep -c "^auth|${NODE1_WAN}|" "$C6/db.log")" 'case6: all 5 auth sessions must target pinned WAN endpoint'
assert_eq 0 "$(grep -c "|${NODE1_ASUS}|" "$C6/db.log")" 'case6: canonical ASUS IP must never be contacted when WAN pinned'
assert_eq 1 "$(grep -c "^${NODE1_WAN}$" "$C6/ping.log")" 'case6: single pre-auth ping on WAN endpoint'
assert_eq 1 "$(wc -l < "$C6/ping.log" | tr -d ' ')" 'case6: post-auth ping skip preserved'
assert_no_workspace_leaks "$C6" 'case6'
pass 'case6-endpoint-pinning-and-ping-policy'

# ============================================================================
# 7. Dry-run behavior (explicit --dry-run vs saved DRY_RUN=yes control plane)
# ============================================================================
C7A="$ROOT/case7a_explicit_dry_run"
setup_case_env "$C7A" 1 "$TRUST_1NODE" 0 no symlink
cp "$C7A/nodes/node1/jffs/addons/mervlan/settings/settings.json" "$C7A/node1.before"
run_sync_case "$C7A" "" "*" --settings-only --dry-run || fail 'case7a: explicit dry-run failed'
assert_eq 1 "$(grep -c '^auth|' "$C7A/db.log")" 'case7a: dry-run performs only auth_test'
assert_eq 0 "$(grep -c '|stream_verified_settings$' "$C7A/db.log")" 'case7a: dry-run must not stream'
assert_eq 0 "$(grep -c '|activate_settings_only$' "$C7A/db.log")" 'case7a: dry-run must not activate'
cmp -s "$C7A/node1.before" "$C7A/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case7a: dry-run changed settings'
assert_no_workspace_leaks "$C7A" 'case7a'
pass 'case7a-explicit-dry-run'

C7B="$ROOT/case7b_saved_dry_run_control_plane"
setup_case_env "$C7B" 1 "$TRUST_1NODE" 0 yes symlink
run_sync_case "$C7B" "" "*" --settings-only || fail 'case7b: control-plane settings-only sync failed'
assert_eq 5 "$(grep -c '^auth|' "$C7B/db.log")" 'case7b: saved DRY_RUN=yes still runs 5-session control-plane sync'
grep -q '"TRUNK1"[[:space:]]*:[[:space:]]*"0"' "$C7B/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case7b: settings not synchronized'
assert_no_workspace_leaks "$C7B" 'case7b'
pass 'case7b-saved-dry-run-control-plane'

# ============================================================================
# 8. Parallel 2-NODE isolation (NODE1 succeeds while NODE2 hits corrupt-transfer)
# ============================================================================
C8="$ROOT/case8_parallel_isolation"
setup_case_env "$C8" 2 "$TRUST_2NODE" 0 no symlink
cp "$C8/nodes/node2/jffs/addons/mervlan/settings/settings.json" "$C8/node2.before"
if run_sync_case "$C8" "corrupt-transfer" "$NODE2_ASUS" --settings-only; then
    fail 'case8: parallel sync with corrupt NODE2 unexpectedly returned 0'
fi
assert_eq 5 "$(grep -c "^auth|${NODE1_ASUS}|" "$C8/db.log")" 'case8: NODE1 completed 5 auth sessions'
assert_eq 1 "$(grep -c "^auth|${NODE1_ASUS}|activate_settings_only$" "$C8/db.log")" 'case8: NODE1 activated'
assert_eq 0 "$(grep -c "^auth|${NODE2_ASUS}|activate_settings_only$" "$C8/db.log")" 'case8: NODE2 must not activate'
assert_eq 1 "$(grep -c "^auth|${NODE2_ASUS}|cleanup_remote_stage$" "$C8/db.log")" 'case8: NODE2 failed stage cleaned'
grep -q '"NODE_ID"[[:space:]]*:[[:space:]]*"1"' "$C8/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case8: NODE1 identity'
grep -q '"MODEL"[[:space:]]*:[[:space:]]*"ZenWiFi_XT8_NODE1"' "$C8/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case8: NODE1 hardware'
grep -q '"TRUNK1"[[:space:]]*:[[:space:]]*"0"' "$C8/nodes/node1/jffs/addons/mervlan/settings/settings.json" || fail 'case8: NODE1 payload'
cmp -s "$C8/node2.before" "$C8/nodes/node2/jffs/addons/mervlan/settings/settings.json" || fail 'case8: NODE2 live settings modified'
if ls -d "$C8/nodes/node1/jffs/addons/mervlan_backups"/.mervlan.new.* "$C8/nodes/node2/jffs/addons/mervlan_backups"/.mervlan.new.* >/dev/null 2>&1; then
    fail 'case8: leftover stage on NODE1 or NODE2'
fi
assert_no_workspace_leaks "$C8" 'case8'
pass 'case8-parallel-2node-isolation'

# ============================================================================
# 9. Full Sync behavior unchanged (8 auth sessions, manifest verify, perms)
# ============================================================================
C9="$ROOT/case9_full_sync_unchanged"
setup_case_env "$C9" 1 "$TRUST_1NODE" 0 no symlink
run_sync_case "$C9" "" "*" || fail 'case9: full sync failed'
assert_eq 1 "$(grep -c '^probe|' "$C9/db.log")" 'case9: full sync probe count'
assert_eq 8 "$(grep -c '^auth|' "$C9/db.log")" 'case9: full sync auth count unchanged'
assert_eq 0 "$(grep -c '|stream_verified_settings$' "$C9/db.log")" 'case9: full sync must not use settings-only stream path'
assert_eq "auth_test,jffs_stage_prepare,batch_tar,hw_extract,stream_file_legacy,verify_batch_manifest,set_node_flag_and_chmod,activate_full_staged" \
    "$(awk -F'|' '$1=="auth"{print $3}' "$C9/db.log" | paste -sd, -)" \
    'case9: exact full sync ordered auth session sequence'
n9set="$C9/nodes/node1/jffs/addons/mervlan/settings/settings.json"
grep -q '"IS_NODE"[[:space:]]*:[[:space:]]*"1"' "$n9set" || fail 'case9: full sync IS_NODE'
grep -q '"NODE_ID"[[:space:]]*:[[:space:]]*"1"' "$n9set" || fail 'case9: full sync NODE_ID'
grep -q '"MODEL"[[:space:]]*:[[:space:]]*"ZenWiFi_XT8_NODE1"' "$n9set" || fail 'case9: full sync NODE1 hardware'
grep -q '"TRUNK1"[[:space:]]*:[[:space:]]*"0"' "$n9set" || fail 'case9: full sync TRUNK1'
assert_eq 755 "$(stat -c %a "$C9/nodes/node1/jffs/addons/mervlan/functions/mervlan_manager.sh")" 'case9: full sync executable mode'
assert_eq 644 "$(stat -c %a "$C9/nodes/node1/jffs/addons/mervlan/settings/lib_json.sh")" 'case9: full sync library mode'
node_cleaner="$C9/nodes/node1/jffs/addons/mervlan/EMERG/mervlan_full_cleanup.sh"
cmp -s "$REPO/EMERG/mervlan_full_cleanup.sh" "$node_cleaner" || fail 'case9: full sync emergency cleaner bytes'
assert_eq 755 "$(stat -c %a "$node_cleaner")" 'case9: full sync emergency cleaner mode'
assert_no_workspace_leaks "$C9" 'case9'
pass 'case9-full-sync-unchanged'

# ============================================================================
# Verify EVERY fault injection was actually reached (no skipped coverage)
# ============================================================================
for expected_hit in \
    source-error \
    short-transfer \
    corrupt-transfer \
    no-digest-tool \
    digest-tool-fail \
    missing-receipt \
    malformed-receipt-noise \
    malformed-receipt-extra \
    nonzero-with-receipt \
    stage-target-dir \
    interrupt-activation \
    source-disappeared \
    wrong-size-contract \
    wrong-digest-contract \
    openssl-fallback \
    md5-fallback; do
    _cnt=$(grep -cx "HIT:${expected_hit}" "$FAULT_HITS" 2>/dev/null || printf '0')
    [ "$_cnt" -ge 1 ] || fail "fault injection '$expected_hit' was NEVER reached"
done
printf 'FAULT_HITS_SUMMARY:'
sort "$FAULT_HITS" | uniq -c | awk '{printf " %s=%s", $2, $1}'
printf '\nSYNC_SETTINGS_ONLY_CONSOLIDATION_TEST_PASS shell=%s\n' "${ACTIVE_SH##*/}"

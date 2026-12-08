#!/bin/sh
# R3-M3a isolated host profiling harness for MerVLAN SSH and NODE preparation.
# Profiles unmodified production execute_nodes.sh, sync_nodes.sh, lib_ssh.sh,
# lib_ssh_trust.sh, lib_node_jobs.sh, and mervlan_node_runner.sh in a private
# temporary workspace with executable SSH/device substitutes. No real network
# or router contact is made and no repository production files are modified.
#
# Usage:
#   sh dev-tools/experiments/rc3-m3a-ssh-node-profile.sh [--reps N] [--shell sh|busybox]

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd) || exit 1
REPS=3
SHELL_MODE="sh"
TRACE_ONLY=0
ONLY_SPEC=""
PAR_OVERRIDE=""
ISOLATE_SSH_HOME=0
SKIP_SENS=0
SKIP_TRACE=0
SKIP_0MS=0
DELAY_LIST="250 500"
QUALIFY_MODE=0
QUALIFY_FAILURES=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --reps) REPS="${2:-3}"; shift 2 ;;
    --shell) SHELL_MODE="${2:-sh}"; shift 2 ;;
    --trace-only) TRACE_ONLY=1; shift ;;
    --only) ONLY_SPEC="${2:-}"; shift 2 ;;
    --par) PAR_OVERRIDE="${2:-}"; shift 2 ;;
    --isolate-ssh-home) ISOLATE_SSH_HOME=1; shift ;;
    --skip-sens) SKIP_SENS=1; shift ;;
    --skip-trace) SKIP_TRACE=1; shift ;;
    --skip-0ms) SKIP_0MS=1; shift ;;
    --delays) DELAY_LIST=$(printf '%s' "${2:-250}" | tr ',' ' '); shift 2 ;;
    --qualify) QUALIFY_MODE=1; shift ;;
    *) printf 'Unknown argument: %s\n' "$1" >&2; exit 2 ;;
  esac
done

spec_selected() {
  [ -z "$ONLY_SPEC" ] && return 0
  case ",$ONLY_SPEC," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

REAL_SH=$(command -v sh)
REAL_BB=$(command -v busybox 2>/dev/null || printf '')
REAL_PY=$(command -v python3 2>/dev/null || printf '')
REAL_OPENSSL=$(command -v openssl 2>/dev/null || printf '')

[ -n "$REAL_PY" ] || { printf 'ERROR: python3 required for host profiling metrics\n' >&2; exit 1; }
[ -n "$REAL_OPENSSL" ] || { printf 'ERROR: openssl required for trust DB digest\n' >&2; exit 1; }

if [ "$SHELL_MODE" = "busybox" ]; then
  [ -n "$REAL_BB" ] || { printf 'ERROR: busybox not found\n' >&2; exit 1; }
  RUN_SH="$REAL_BB sh"
else
  RUN_SH="$REAL_SH"
fi

WORK="/tmp/mervlan_tmp/selftest.m3a-profile.$$"
umask 077
mkdir -p "$WORK" || exit 1
cleanup_work() {
  if [ "$QUALIFY_MODE" -eq 1 ] && [ "$QUALIFY_FAILURES" -gt 0 ]; then
    printf 'QUALIFY_FAILURE_EVIDENCE_RETAINED=%s failures=%s\n' "$WORK" "$QUALIFY_FAILURES" >&2
    return 0
  fi
  rm -rf "$WORK"
}
trap 'cleanup_work' 0 1 2 3 15

# Synthetic Ed25519 public key material (deterministic, non-secret test fixture)
# Valid OpenSSH ssh-ed25519 wire format (type="ssh-ed25519" + 32-byte pubkey)
NODE1_HOSTKEY_ALG="ssh-ed25519"
NODE1_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"
NODE2_HOSTKEY_ALG="ssh-ed25519"
NODE2_HOSTKEY_B64="AAAAC3NzaC1lZDI1NTE5AAAAIAICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIC"
CLIENT_PUBKEY_LINE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMD mervlan-profile-fixture"

NODE1_IP="192.168.50.101"
NODE1_MAC="AA:BB:CC:DD:EE:01"
NODE2_IP="192.168.50.102"
NODE2_MAC="AA:BB:CC:DD:EE:02"

now_ms() {
  "$REAL_PY" -c 'import time; print(int(time.monotonic()*1000))'
}

derive_fp() {
  "$REAL_PY" - "$1" <<'PY'
import base64, hashlib, sys
raw = base64.b64decode(sys.argv[1])
fp = base64.b64encode(hashlib.sha256(raw).digest()).decode('ascii').rstrip('=')
print('SHA256:' + fp)
PY
}

NODE1_HOSTKEY_FP=$(derive_fp "$NODE1_HOSTKEY_B64")
NODE2_HOSTKEY_FP=$(derive_fp "$NODE2_HOSTKEY_B64")

build_shims() {
  _bs_bin="$1"
  mkdir -p "$_bs_bin" || exit 1

  # Fake ping (never touches real network)
  cat > "$_bs_bin/ping" <<'EOF'
#!/bin/sh
if [ -n "${MERV_PROFILE_EVENT_LOG:-}" ]; then
  printf 'EXT|ping|%s\n' "$*" >> "$MERV_PROFILE_EVENT_LOG"
fi
if [ -n "${MERV_PROFILE_PING_LOG:-}" ]; then
  printf 'ping|%s\n' "$*" >> "$MERV_PROFILE_PING_LOG"
fi
exit 0
EOF
  chmod 700 "$_bs_bin/ping"

  # Fail-closed wget stub (prevents any accidental network call via BusyBox wget)
  cat > "$_bs_bin/wget" <<'EOF'
#!/bin/sh
printf 'BLOCKED_WGET:%s\n' "$*" >&2
exit 1
EOF
  chmod 700 "$_bs_bin/wget"

  # Fake dropbearkey (simulates ASUSWRT dropbearkey -y -f)
  cat > "$_bs_bin/dropbearkey" <<EOF
#!/bin/sh
if [ -n "\${MERV_PROFILE_EVENT_LOG:-}" ]; then
  printf 'EXT|dropbearkey|%s\n' "\$*" >> "\$MERV_PROFILE_EVENT_LOG"
fi
printf 'Public key portion is:\n%s\nFingerprint: sha1!! 00:11:22:33\n' '$CLIENT_PUBKEY_LINE'
exit 0
EOF
  chmod 700 "$_bs_bin/dropbearkey"

  # Instrumented openssl wrapper (delegates to real openssl; logs only when event log is set)
  cat > "$_bs_bin/openssl" <<EOF
#!/bin/sh
if [ -n "\${MERV_PROFILE_EVENT_LOG:-}" ]; then
  printf 'EXT|openssl|%s\n' "\$1 \${2:-}" >> "\$MERV_PROFILE_EVENT_LOG"
fi
exec '$REAL_OPENSSL' "\$@"
EOF
  chmod 700 "$_bs_bin/openssl"

  # Fake dbclient: executes remote commands inside isolated virtual node root
  cat > "$_bs_bin/dbclient" <<EOF
#!/bin/sh
set -u
_py='$REAL_PY'
_ev="\${MERV_PROFILE_EVENT_LOG:-}"
_db_log="\${MERV_PROFILE_DBCLIENT_LOG:-}"
_delay="\${MERV_PROFILE_SSH_DELAY_MS:-0}"
_nodes_root="\${MERV_PROFILE_NODES_ROOT:?}"

_probe=0
_target=""
_cmd=""
_expect_arg=0
for _arg in "\$@"; do
  if [ "\$_expect_arg" -eq 1 ]; then
    _expect_arg=0
    continue
  fi
  case "\$_arg" in
    -y) _probe=1 ;;
    -N) ;;
    -p|-i|-o) _expect_arg=1 ;;
    *@*)
      if [ -z "\$_target" ]; then
        _target="\$_arg"
      else
        _cmd="\$_arg"
      fi
      ;;
    *)
      if [ -n "\$_target" ] && [ -z "\$_cmd" ]; then
        _cmd="\$_arg"
      fi
      ;;
  esac
done

_host="\${_target#*@}"

# Apply optional synthetic SSH handshake/RTT latency (explicitly labeled in reports)
if [ "\$_delay" -gt 0 ] 2>/dev/null; then
  "\$_py" -c "import time; time.sleep(\$_delay / 1000.0)"
fi

if [ "\$_probe" -eq 1 ]; then
  if [ -n "\$_db_log" ]; then
    printf 'probe|%s|hostkey_probe\n' "\$_host" >> "\$_db_log"
  fi
  if [ -n "\$_ev" ]; then
    _ts=\$("\$_py" -c 'import time; print(int(time.monotonic()*1000))')
    printf 'DBCLIENT|probe|%s|%s|hostkey_probe\n' "\$_ts" "\$_host" >> "\$_ev"
  fi
  case "\$_host" in
    '$NODE1_IP') _alg='$NODE1_HOSTKEY_ALG'; _b64='$NODE1_HOSTKEY_B64'; _fp='$NODE1_HOSTKEY_FP' ;;
    '$NODE2_IP') _alg='$NODE2_HOSTKEY_ALG'; _b64='$NODE2_HOSTKEY_B64'; _fp='$NODE2_HOSTKEY_FP' ;;
    *) printf 'Connect failed\n' >&2; exit 1 ;;
  esac
  mkdir -p "\$HOME/.ssh" 2>/dev/null || exit 1
  printf '%s %s %s\n' "\$_host" "\$_alg" "\$_b64" > "\$HOME/.ssh/known_hosts"
  printf 'Host '\''%s'\'' key accepted unconditionally.\n(ssh-ed25519 fingerprint %s)\n' "\$_host" "\$_fp" >&2
  # Real dbclient -N stays open briefly until ssh_hostkey_probe.sh kills it
  # Wait up to 3s or exit on TERM
  sleep 3
  exit 0
fi

# Classify remote command purpose before known_hosts validation so every
# attempted authenticated dbclient call is counted even on failure.
_purpose="other"
case "\$_cmd" in
  'echo connected') _purpose="auth_test_echo" ;;
  *'nvram get jffs2_on'*'SYNC_STAGE_READY'*) _purpose="sync_jffs_and_stage_prepare" ;;
  *'nvram get jffs2_on'*) _purpose="jffs_readiness_check" ;;
  'mkdir -p '*) _purpose="remote_settings_dir_mkdir" ;;
  *'json_extract_hardware_section'*) _purpose="remote_hardware_extract" ;;
  *'SETTINGS_PUBLISHED'*) _purpose="execute_stream_verify_publish_settings" ;;
  *'test -f '*'mervlan_manager.sh'*) _purpose="launch_manager_exists_check" ;;
  *'mervlan_node_runner.sh'\'' start '*) _purpose="launch_node_runner_start" ;;
  *'mervlan_node_runner.sh'\'' status '*) _purpose="status_node_runner_poll" ;;
  *'cat > '*'&& mv '*) _purpose="sync_stream_file" ;;
  *'tar -xf -'*) _purpose="sync_batch_tar_stream" ;;
  *'SYNC_BATCH_EXACT_OK'*) _purpose="sync_verify_batch_manifest" ;;
  *'STAGED_SETTINGS_OK'*) _purpose="sync_activate_settings_only" ;;
  *'STAGED_NODE_OK'*) _purpose="sync_activate_full_staged" ;;
  *'ensure_node_flag'*) _purpose="sync_set_node_flag_and_chmod" ;;
  *'rm -rf '*) _purpose="cleanup_remote_stage" ;;
esac

# Authenticated command or stream: verify pinned known_hosts exists in private HOME
if [ ! -s "\$HOME/.ssh/known_hosts" ] || ! grep -Fq "\$_host " "\$HOME/.ssh/known_hosts" 2>/dev/null; then
  if [ -n "\$_db_log" ]; then
    printf 'auth_reject|%s|%s\n' "\$_host" "\$_purpose" >> "\$_db_log"
  fi
  if [ -n "\$_ev" ]; then
    _ts=\$("\$_py" -c 'import time; print(int(time.monotonic()*1000))')
    printf 'DBCLIENT|auth_reject|%s|%s|%s\n' "\$_ts" "\$_host" "\$_purpose" >> "\$_ev"
  fi
  printf 'Host key mismatch for %s\n' "\$_host" >&2
  exit 1
fi

_node_dir="\$_nodes_root/\$_host"
if [ ! -d "\$_node_dir" ]; then
  if [ -n "\$_db_log" ]; then
    printf 'auth_noroute|%s|%s\n' "\$_host" "\$_purpose" >> "\$_db_log"
  fi
  if [ -n "\$_ev" ]; then
    _ts=\$("\$_py" -c 'import time; print(int(time.monotonic()*1000))')
    printf 'DBCLIENT|auth_noroute|%s|%s|%s\n' "\$_ts" "\$_host" "\$_purpose" >> "\$_ev"
  fi
  printf 'No route to host\n' >&2
  exit 1
fi

if [ -n "\$_db_log" ]; then
  printf 'auth|%s|%s\n' "\$_host" "\$_purpose" >> "\$_db_log"
fi
if [ -n "\$_ev" ]; then
  _ts=\$("\$_py" -c 'import time; print(int(time.monotonic()*1000))')
  printf 'DBCLIENT|auth|%s|%s|%s\n' "\$_ts" "\$_host" "\$_purpose" >> "\$_ev"
fi

# Rewrite router paths inside remote command to target virtual node root
_mapped_cmd=\$(printf '%s' "\$_cmd" | "\$_py" -c "
import sys
s = sys.stdin.read()
node = sys.argv[1]
main_base = sys.argv[2]
main_tmp = sys.argv[3]
# Order matters: longer prefixes first
s = s.replace('/jffs/addons/mervlan_backups', node + '/jffs/addons/mervlan_backups')
s = s.replace('/jffs/addons/mervlan_state', node + '/jffs/addons/mervlan_state')
s = s.replace('/jffs/addons/mervlan', node + '/jffs/addons/mervlan')
s = s.replace('/jffs/scripts', node + '/jffs/scripts')
s = s.replace('/www/user/mervlan', node + '/www/user/mervlan')
if main_base:
    s = s.replace(main_base, node + '/jffs/addons/mervlan')
if main_tmp:
    s = s.replace(main_tmp, node + '/tmp')
sys.stdout.write(s)
" "\$_node_dir" "\${MERV_PROFILE_MAIN_BASE:-}" "\${MERV_PROFILE_MAIN_TMP:-}")

# Execute mapped command in clean remote-node environment
env -i \
  PATH="\$_node_dir/bin:/usr/bin:/bin" \
  HOME="\$_node_dir/home" \
  MERV_BASE="\$_node_dir/jffs/addons/mervlan" \
  SCRIPTS_DIR="\$_node_dir/jffs/scripts" \
  MERV_NODE_STATUS_ROOT="\$_node_dir/status" \
  MERV_STATE_ROOT="\$_node_dir/jffs/addons/mervlan_state" \
  /bin/sh -c "\$_mapped_cmd"
EOF
  chmod 700 "$_bs_bin/dbclient"
}

setup_virtual_node() {
  _svn_root="$1"
  _svn_id="$2"
  _svn_ip="$3"
  _svn_dir="$_svn_root/$_svn_ip"
  rm -rf "$_svn_dir"
  mkdir -p \
    "$_svn_dir/jffs/addons/mervlan/settings" \
    "$_svn_dir/jffs/addons/mervlan/functions" \
    "$_svn_dir/jffs/addons/mervlan/templates" \
    "$_svn_dir/jffs/addons/mervlan_backups" \
    "$_svn_dir/jffs/addons/mervlan_state" \
    "$_svn_dir/jffs/scripts" \
    "$_svn_dir/www/user/mervlan/settings" \
    "$_svn_dir/tmp/logs" \
    "$_svn_dir/tmp/locks" \
    "$_svn_dir/tmp/results" \
    "$_svn_dir/status" \
    "$_svn_dir/home" \
    "$_svn_dir/bin" || exit 1

  # Copy real node runtime libraries
  cp "$REPO"/settings/*.sh "$_svn_dir/jffs/addons/mervlan/settings/"
  cp "$REPO/functions/mervlan_node_runner.sh" "$_svn_dir/jffs/addons/mervlan/functions/"
  chmod 755 "$_svn_dir/jffs/addons/mervlan/functions/mervlan_node_runner.sh"

  # Minimal valid Asuswrt boot hook markers for Full Sync reconciliation fixture
  printf '#!/bin/sh\n### >>> MERVLAN START: services-start [tpl=services-start-addon.v1]\n### >>> MERVLAN START: services-start [tpl=services-start.v1]\n' \
    > "$_svn_dir/jffs/scripts/services-start"
  printf '#!/bin/sh\n### >>> MERVLAN START: service-event [tpl=service-event.v1]\n' \
    > "$_svn_dir/jffs/scripts/service-event"
  chmod 755 "$_svn_dir/jffs/scripts/services-start" "$_svn_dir/jffs/scripts/service-event"

  # Isolated var_settings.sh on virtual node (maps TMPDIR/PUBLIC paths to node root)
  sed \
    -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$_svn_dir/tmp\"|" \
    -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$_svn_dir/jffs/scripts\"|" \
    -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$_svn_dir/www/user/mervlan\"|" \
    "$REPO/settings/var_settings.sh" > "$_svn_dir/jffs/addons/mervlan/settings/var_settings.sh"

  # Fast stub mervlan_manager.sh on virtual node
  cat > "$_svn_dir/jffs/addons/mervlan/functions/mervlan_manager.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod 755 "$_svn_dir/jffs/addons/mervlan/functions/mervlan_manager.sh"

  # Node-owned settings.json with distinct Hardware section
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
  ln -sf "$_svn_dir/jffs/addons/mervlan/settings/settings.json" \
    "$_svn_dir/www/user/mervlan/settings/settings.json"

  # Fake nvram on virtual node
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

setup_main_env() {
  _sme_dir="$1"
  _sme_node_count="$2"
  _sme_trace="$3"

  rm -rf "$_sme_dir"
  mkdir -p \
    "$_sme_dir/merv_base/settings" \
    "$_sme_dir/merv_base/functions" \
    "$_sme_dir/merv_base/templates" \
    "$_sme_dir/merv_base/.ssh" \
    "$_sme_dir/tmp/logs" \
    "$_sme_dir/tmp/locks" \
    "$_sme_dir/tmp/results" \
    "$_sme_dir/tmp/node_jobs" \
    "$_sme_dir/tmp/dbclient_home" \
    "$_sme_dir/state/ssh_trust/pending" \
    "$_sme_dir/state/ssh_trust/requests" \
    "$_sme_dir/state/ssh_trust/staging" \
    "$_sme_dir/state/ssh_trust/quarantine" \
    "$_sme_dir/nodes" || exit 1

  cp "$REPO"/settings/*.sh "$_sme_dir/merv_base/settings/"
  cp "$REPO"/functions/*.sh "$_sme_dir/merv_base/functions/"
  cp "$REPO"/templates/*.sh "$_sme_dir/merv_base/templates/"
  chmod 755 "$_sme_dir/merv_base/functions"/*.sh

  # Fast no-op stubs for non-profiled post-apply phase / node boot
  cat > "$_sme_dir/merv_base/functions/post_apply_worker.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
  cat > "$_sme_dir/merv_base/functions/mervlan_boot.sh" <<'EOF'
#!/bin/sh
case "${1:-}" in
  report) printf 'addon=node-on event=active boot=1 cron=present\n' ;;
esac
exit 0
EOF
  cat > "$_sme_dir/merv_base/functions/hw_probe.sh" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod 755 \
    "$_sme_dir/merv_base/functions/post_apply_worker.sh" \
    "$_sme_dir/merv_base/functions/mervlan_boot.sh" \
    "$_sme_dir/merv_base/functions/hw_probe.sh"

  # Isolate var_settings.sh paths into $_sme_dir (production repo untouched)
  sed \
    -e "s|readonly TMPDIR=\"/tmp/mervlan_tmp\"|readonly TMPDIR=\"$_sme_dir/tmp\"|" \
    -e "s|readonly SCRIPTS_DIR=\"/jffs/scripts\"|readonly SCRIPTS_DIR=\"$_sme_dir/scripts\"|" \
    -e "s|readonly PUBLIC_MERV_BASE=\"/www/user/mervlan\"|readonly PUBLIC_MERV_BASE=\"$_sme_dir/www\"|" \
    -e "s|readonly DROPBEARKEY=\"/usr/bin/dropbearkey\"|readonly DROPBEARKEY=\"$WORK/bin/dropbearkey\"|" \
    "$REPO/settings/var_settings.sh" > "$_sme_dir/merv_base/settings/var_settings.sh"

  # Patch only /root/.ssh/authorized_keys check, ssh_hostkey_probe TMPDIR
  # boundary, and bare ping/wget invocations (so BusyBox standalone applets
  # cannot bypass the isolated substitutes or touch the network) in private copies.
  sed "s|/root/.ssh/authorized_keys|$_sme_dir/authorized_keys|g" \
    "$REPO/functions/execute_nodes.sh" > "$_sme_dir/merv_base/functions/execute_nodes.sh"
  sed -e "s|/root/.ssh/authorized_keys|$_sme_dir/authorized_keys|g" \
      -e "s|ping -c 1|$WORK/bin/ping -c 1|g" \
    "$REPO/functions/sync_nodes.sh" > "$_sme_dir/merv_base/functions/sync_nodes.sh"
  sed -e "s|ping -c 1|$WORK/bin/ping -c 1|g" \
      -e "s|wget -T3|$WORK/bin/wget -T3|g" \
    "$REPO/settings/lib_ssh.sh" > "$_sme_dir/merv_base/settings/lib_ssh.sh"
  sed "s|/tmp/mervlan_tmp/ssh_hostkey_probe.\[0-9\]\*|$_sme_dir/tmp/ssh_hostkey_probe.[0-9]*|g" \
    "$REPO/functions/ssh_hostkey_probe.sh" > "$_sme_dir/merv_base/functions/ssh_hostkey_probe.sh"
  chmod 755 \
    "$_sme_dir/merv_base/functions/execute_nodes.sh" \
    "$_sme_dir/merv_base/functions/sync_nodes.sh" \
    "$_sme_dir/merv_base/functions/ssh_hostkey_probe.sh"

  # Add lightweight phase timestamp markers (only 2-line prints, zero logic changes)
  "$REAL_PY" - "$_sme_dir/merv_base/functions/execute_nodes.sh" "$_sme_dir/merv_base/functions/sync_nodes.sh" <<'PY'
import sys

def inject(path, pairs):
    txt = open(path, 'r').read()
    for needle, ins in pairs:
        assert needle in txt, f'needle not found in {path}: {needle}'
        txt = txt.replace(needle, ins, 1)
    open(path, 'w').write(txt)

inject(sys.argv[1], [
    ('merv_ssh_preflight_node_set "$_exec_trust_file"',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|preflight_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|preflight\\n" >> "$MERV_PROFILE_EVENT_LOG"\nmerv_ssh_preflight_node_set "$_exec_trust_file"'),
    ('info -c cli,vlan "--- Phase 1: Preparing nodes ---"',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|prepare_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|prepare\\n" >> "$MERV_PROFILE_EVENT_LOG"\ninfo -c cli,vlan "--- Phase 1: Preparing nodes ---"'),
    ('info -c cli,vlan "--- Phase 2: Executing on all routers in parallel ---"',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|launch_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|launch\\n" >> "$MERV_PROFILE_EVENT_LOG"\ninfo -c cli,vlan "--- Phase 2: Executing on all routers in parallel ---"'),
    ('info -c cli,vlan "--- Phase 3: Verifying node completions ---"',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|status_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|status\\n" >> "$MERV_PROFILE_EVENT_LOG"\ninfo -c cli,vlan "--- Phase 3: Verifying node completions ---"'),
    ('info -c cli,vlan "=== Execution Summary ==="',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|summary|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|summary\\n" >> "$MERV_PROFILE_EVENT_LOG"\ninfo -c cli,vlan "=== Execution Summary ==="'),
])

inject(sys.argv[2], [
    ('merv_ssh_preflight_node_set "$_sync_trust_file" "$SETTINGS_FILE"',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|preflight_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|preflight\\n" >> "$MERV_PROFILE_EVENT_LOG"\nmerv_ssh_preflight_node_set "$_sync_trust_file" "$SETTINGS_FILE"'),
    ('MNJ_POOL_PROGRESS_HOOK=sync_pool_progress',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|pool_start|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|worker_pool\\n" >> "$MERV_PROFILE_EVENT_LOG"\nMNJ_POOL_PROGRESS_HOOK=sync_pool_progress'),
    ('MNJ_POOL_PROGRESS_HOOK=""',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|pool_end|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|settlement\\n" >> "$MERV_PROFILE_EVENT_LOG"\nMNJ_POOL_PROGRESS_HOOK=""'),
    ('info -c cli,vlan "=== Synchronization Complete ==="',
     '[ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "PHASE|summary|%s\\n" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n[ -n "${MERV_PROFILE_EVENT_LOG:-}" ] && printf "PHASE|summary\\n" >> "$MERV_PROFILE_EVENT_LOG"\ninfo -c cli,vlan "=== Synchronization Complete ==="'),
])
PY

  # Also add worker-internal timing markers in private copy of execute_nodes.sh / sync_nodes.sh
  # (records exact worker handler start/end without touching mnj_pool_run polling)
  "$REAL_PY" - "$_sme_dir/merv_base/functions/execute_nodes.sh" "$_sme_dir/merv_base/functions/sync_nodes.sh" <<'PY'
import sys

p1 = sys.argv[1]
t1 = open(p1).read()
t1 = t1.replace(
    'execute_prepare_job() {\n    _epj_id="$1" _epj_ip="$2"',
    'execute_prepare_job() {\n    _epj_id="$1" _epj_ip="$2"\n    [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|prepare_start|%s|%s\\n" "$_epj_id" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"'
)
t1 = t1.replace(
    '    sync_settings_conf_for_node "$_epj_id" "$_epj_ip"\n}',
    '    sync_settings_conf_for_node "$_epj_id" "$_epj_ip"\n    _epj_rc=$?\n    [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|prepare_end|%s|%s\\n" "$_epj_id" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n    return $_epj_rc\n}'
)
t1 = t1.replace(
    'execute_launch_job() { execute_vlan_manager_on_node "$1" "$2"; }',
    'execute_launch_job() { [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|launch_start|%s|%s\\n" "$1" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"; execute_vlan_manager_on_node "$1" "$2"; _elj_rc=$?; [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|launch_end|%s|%s\\n" "$1" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"; return $_elj_rc; }'
)
open(p1, 'w').write(t1)

p2 = sys.argv[2]
t2 = open(p2).read()
t2 = t2.replace(
    'sync_node_worker() {\n    node_id="$1"',
    'sync_node_worker() {\n    node_id="$1"\n    [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|sync_start|%s|%s\\n" "$node_id" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"'
)
t2 = t2.replace(
    '    info -c cli,vlan "--- Completed node: $node_ip (NODE${node_id}) ---"\n    echo ""\n    return 0\n}',
    '    info -c cli,vlan "--- Completed node: $node_ip (NODE${node_id}) ---"\n    echo ""\n    [ -n "${MERV_PROFILE_PHASE_LOG:-}" ] && printf "WORKER|sync_end|%s|%s\\n" "$node_id" "$(python3 -c \'import time; print(int(time.monotonic()*1000))\')" >> "$MERV_PROFILE_PHASE_LOG"\n    return 0\n}'
)
open(p2, 'w').write(t2)
PY

  # Optional profiling-only per-worker MERV_SSH_BASE_HOME isolation (used ONLY when
  # explicitly requested via --isolate-ssh-home to measure 2-node parallel Apply
  # scaling cleanly after documenting the unmodified lib_ssh.sh:1128 race).
  if [ "$ISOLATE_SSH_HOME" -eq 1 ]; then
    "$REAL_PY" - "$_sme_dir/merv_base/settings/lib_node_jobs.sh" <<'PY'
import sys
p = sys.argv[1]
t = open(p).read()
needle = 'MERV_NODE_JOB_DIR="$MNJ_WORK_DIR"; MERV_SSH_TMPDIR="$MNJ_WORK_DIR/ssh"'
repl = needle + '\n  MERV_SSH_BASE_HOME="$MNJ_WORK_DIR/ssh"; MERV_SSH_HOME="$MNJ_WORK_DIR/ssh"; export MERV_SSH_BASE_HOME MERV_SSH_HOME'
assert needle in t
open(p, 'w').write(t.replace(needle, repl, 1))
PY
  fi

  # In trace mode ONLY, inject function-call instrumentation after library loads
  if [ "$_sme_trace" -eq 1 ]; then
    "$REAL_PY" - \
      "$_sme_dir/merv_base/settings/lib_ssh.sh" \
      "$_sme_dir/merv_base/settings/lib_ssh_trust.sh" \
      "$_sme_dir/merv_base/settings/lib_json.sh" \
      "$_sme_dir/merv_base/settings/lib_node_jobs.sh" \
      "$_sme_dir/merv_base/functions/sync_nodes.sh" <<'PY'
import re, sys

def instrument_file(path, fn_names):
    txt = open(path, 'r').read()
    for name in fn_names:
        pat = re.compile(rf'(^{re.escape(name)}\(\)\s*\{{)', re.M)
        def repl(m):
            return m.group(1) + f'\n  [ -n "${{MERV_PROFILE_EVENT_LOG:-}}" ] && printf "FN|{name}|%s\\n" "${{1:-}}" >> "$MERV_PROFILE_EVENT_LOG"'
        txt, n = pat.subn(repl, txt)
    open(path, 'w').write(txt)

instrument_file(sys.argv[1], [
    'merv_ssh_precheck', 'merv_ssh_test', 'merv_ssh_exec', 'merv_ssh_exec_endpoint',
    'merv_node_resolve_endpoint', 'merv_node_endpoint_candidates',
    'merv_node_endpoint_is_configured', 'merv_ssh_sync_endpoint_pin',
    'merv_ssh_stream_stdin', 'merv_ssh_stream_file',
    'merv_ssh_prepare_known_host', 'merv_ssh_precheck_trust_current',
    'merv_ssh_precheck_trust_restore', 'merv_ssh_write_forensic',
    'ssh_keys_effectively_installed', 'get_node_ssh_user', 'get_node_ssh_port',
    'merv_ssh_node_mac', '_merv_ping_ok', 'merv_ssh_client_run', '_merv_timeout_run'
])
instrument_file(sys.argv[2], [
    'merv_ssh_hostkey_probe', 'merv_ssh_require_verified_node',
    'merv_ssh_trust_find', 'merv_ssh_trust_validate_db',
    'merv_ssh_trust_file_digest', 'merv_ssh_trust_find_cache_restore',
    'merv_ssh_trust_find_cache_store', 'merv_ssh_trust_derive_fingerprint',
    'merv_ssh_preflight_node_set'
])
instrument_file(sys.argv[3], [
    'json_get_flag', 'json_get_section_value', 'json_validate_file',
    'json_apply_batch', 'json_replace_hardware_section', 'json_reset_trunks_section'
])
instrument_file(sys.argv[4], [
    'mnj_pool_run', 'mnj_prepare_node_settings', 'mnj_settings_file_contract',
    'mnj_result_validate', 'mnj_pool_progress'
])
instrument_file(sys.argv[5], [
    'sync_publish_worker_log_view', 'sync_relay_worker_progress',
    'sync_progress_pool_update', 'sync_worker_log_archive',
    'sync_prune_private_worker_jobs', 'prepare_remote_sync_stage',
    'copy_file_to_node', 'sync_verify_batch_manifest',
    'activate_staged_node_settings_only'
])
PY
  fi

  # Generate realistic 16KB settings.json from repository template
  "$REAL_PY" - "$REPO/settings/settings.json" "$_sme_dir/merv_base/settings/settings.json" "$_sme_node_count" \
    "$NODE1_IP" "$NODE1_MAC" "$NODE2_IP" "$NODE2_MAC" <<'PY'
import json, sys
src, dst, count, ip1, mac1, ip2, mac2 = sys.argv[1:]
count = int(count)
with open(src, 'r') as f:
    d = json.load(f)
d['General']['DRY_RUN'] = 'no'
d['General']['NODE_PARALLELISM'] = '2'
d['General']['BOOT_ENABLED'] = '1'
d['SSH']['SSH_USER'] = 'admin'
d['SSH']['SSH_PORT'] = '22'
d['SSH']['NODE_SSH_USER'] = 'admin'
d['SSH']['NODE_SSH_PORT'] = '22'
d['SSH']['SSH_KEYS_INSTALLED'] = '1'
d['Nodes']['NODE1'] = ip1
d['Nodes']['AUTO_NODE1_MAC'] = mac1
if count >= 2:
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

  # Key pair + authorized_keys fixture
  printf 'DUMMY-DROPBEAR-PRIVATE-KEY-FIXTURE\n' > "$_sme_dir/merv_base/.ssh/vlan_manager"
  chmod 600 "$_sme_dir/merv_base/.ssh/vlan_manager"
  printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$_sme_dir/merv_base/.ssh/vlan_manager.pub"
  chmod 644 "$_sme_dir/merv_base/.ssh/vlan_manager.pub"
  printf '%s\n' "$CLIENT_PUBKEY_LINE" > "$_sme_dir/authorized_keys"
  chmod 600 "$_sme_dir/authorized_keys"

  # Copy canonical pre-enrolled known_hosts.v1 trust database
  cp "$WORK/trust_${_sme_node_count}.v1" "$_sme_dir/state/ssh_trust/known_hosts.v1"
  chmod 600 "$_sme_dir/state/ssh_trust/known_hosts.v1"

  # Set up virtual remote nodes
  setup_virtual_node "$_sme_dir/nodes" 1 "$NODE1_IP"
  if [ "$_sme_node_count" -ge 2 ]; then
    setup_virtual_node "$_sme_dir/nodes" 2 "$NODE2_IP"
  fi
}

build_canonical_trust_dbs() {
  for _cnt in 1 2; do
    _troot="$WORK/trust_build_${_cnt}"
    mkdir -p "$_troot/pending" "$_troot/requests" "$_troot/staging" "$_troot/quarantine" || exit 1
    (
      unset LIB_SSH_TRUST_LOADED
      export MERV_BASE="$REPO"
      export MERV_STATE_ROOT="$WORK"
      export MERV_SSH_TRUST_TEST_MODE=1
      export MERV_SSH_TRUST_ROOT="$_troot"
      export MERV_SSH_TRUST_FILE="$_troot/known_hosts.v1"
      export MERV_SSH_TRUST_PENDING_ROOT="$_troot/pending"
      export MERV_SSH_TRUST_REQUESTS_ROOT="$_troot/requests"
      export MERV_SSH_TRUST_STAGING_ROOT="$_troot/staging"
      export MERV_SSH_TRUST_QUARANTINE_ROOT="$_troot/quarantine"
      export MERV_SSH_TRUST_LOCK_PATH="$_troot/state.lock"
      . "$REPO/settings/lib_ssh_trust.sh" || exit 1
      merv_ssh_trust_init || exit 1
      _st=$(merv_ssh_trust_stage_record 1 "$NODE1_MAC" "$NODE1_IP" 22 "$NODE1_HOSTKEY_ALG" "$NODE1_HOSTKEY_B64" "$NODE1_HOSTKEY_FP") || exit 1
      merv_ssh_trust_publish_stage "$_st" || exit 1
      if [ "$_cnt" -ge 2 ]; then
        _st=$(merv_ssh_trust_stage_record 2 "$NODE2_MAC" "$NODE2_IP" 22 "$NODE2_HOSTKEY_ALG" "$NODE2_HOSTKEY_B64" "$NODE2_HOSTKEY_FP") || exit 1
        merv_ssh_trust_publish_stage "$_st" || exit 1
      fi
    ) || { printf 'ERROR: failed building canonical trust DB (%s nodes)\n' "$_cnt" >&2; exit 1; }
    cp "$_troot/known_hosts.v1" "$WORK/trust_${_cnt}.v1" || exit 1
    chmod 600 "$WORK/trust_${_cnt}.v1"
  done
}

run_workload_once() {
  _rw_kind="$1"       # apply | sync-settings | sync-full
  _rw_nodes="$2"      # 1 | 2
  _rw_trace="$3"      # 0 | 1
  _rw_delay="$4"      # ms
  _rw_run_dir="$5"

  setup_main_env "$_rw_run_dir" "$_rw_nodes" "$_rw_trace"

  _ev_log=""
  if [ "$_rw_trace" -eq 1 ]; then
    _ev_log="$_rw_run_dir/events.log"
    : > "$_ev_log"
  fi
  _db_log="$_rw_run_dir/dbclient_attempts.log"
  : > "$_db_log"
  _ping_log="$_rw_run_dir/ping_calls.log"
  : > "$_ping_log"
  _ph_log="$_rw_run_dir/phases.log"
  : > "$_ph_log"

  _t0=$(now_ms)
  _rc=0
  (
    unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
      LIB_JSON_LOADED LIB_MERVQT_LOADED LIB_NODE_JOBS_LOADED LIB_ACTION_LOCK_LOADED \
      LIB_OWNER_LOCK_LOADED LIB_ACTION_ACK_LOADED LIB_ACTION_PROGRESS_LOADED \
      LIB_ACTION_RUNTIME_LOADED LIB_UPDATE_STATE_LOADED LIB_SETTINGS_RECONCILE_LOADED \
      MERV_SSH_TRUST_VALIDATED_FILE MERV_SSH_TRUST_VALIDATED_DIGEST \
      MERV_SSH_TRUST_FIND_CACHE_NODE MERV_SSH_TRUST_FIND_CACHE_DIGEST \
      MERV_SSH_PREFLIGHT_ENDPOINT_MAP MERV_SSH_SYNC_ENDPOINT_MAP MERV_SSH_SKIP_PING \
      SETTINGS_FILE TMPDIR
    export PATH="$WORK/bin:/usr/bin:/bin"
    export MERV_BASE="$_rw_run_dir/merv_base"
    export MERV_STATE_ROOT="$_rw_run_dir/state"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_rw_run_dir/state/ssh_trust"
    export MERV_SSH_TRUST_FILE="$_rw_run_dir/state/ssh_trust/known_hosts.v1"
    export MERV_SSH_TRUST_PENDING_ROOT="$_rw_run_dir/state/ssh_trust/pending"
    export MERV_SSH_TRUST_REQUESTS_ROOT="$_rw_run_dir/state/ssh_trust/requests"
    export MERV_SSH_TRUST_STAGING_ROOT="$_rw_run_dir/state/ssh_trust/staging"
    export MERV_SSH_TRUST_QUARANTINE_ROOT="$_rw_run_dir/state/ssh_trust/quarantine"
    export MERV_SSH_TRUST_LOCK_PATH="$_rw_run_dir/state/ssh_trust/state.lock"
    export MERV_SSH_HOME="$_rw_run_dir/tmp/dbclient_home"
    export MERV_SSH_CLIENT="$WORK/bin/dbclient"
    export MERV_SSH_CAPABILITY_PROVEN=1
    export MERV_PROFILE_NODES_ROOT="$_rw_run_dir/nodes"
    export MERV_PROFILE_MAIN_BASE="$_rw_run_dir/merv_base"
    export MERV_PROFILE_MAIN_TMP="$_rw_run_dir/tmp"
    export MERV_PROFILE_SSH_DELAY_MS="$_rw_delay"
    export MERV_PROFILE_EVENT_LOG="$_ev_log"
    export MERV_PROFILE_DBCLIENT_LOG="$_db_log"
    export MERV_PROFILE_PING_LOG="$_ping_log"
    export MERV_PROFILE_PHASE_LOG="$_ph_log"
    export MERV_NODE_MARKER_POLL_SEC=1
    if [ -n "$PAR_OVERRIDE" ]; then
      export MERV_NODE_PARALLELISM="$PAR_OVERRIDE"
    fi

    case "$_rw_kind" in
      apply)
        $RUN_SH "$MERV_BASE/functions/execute_nodes.sh" nodesonly >"$_rw_run_dir/stdout.log" 2>"$_rw_run_dir/stderr.log"
        ;;
      sync-settings)
        $RUN_SH "$MERV_BASE/functions/sync_nodes.sh" --settings-only >"$_rw_run_dir/stdout.log" 2>"$_rw_run_dir/stderr.log"
        ;;
      sync-full)
        $RUN_SH "$MERV_BASE/functions/sync_nodes.sh" >"$_rw_run_dir/stdout.log" 2>"$_rw_run_dir/stderr.log"
        ;;
    esac
  )
  _rc=$?
  _t1=$(now_ms)
  _elapsed=$((_t1 - _t0))

  # Verify expected post-conditions on virtual node(s)
  _verify="OK"
  for _check_ip in "$NODE1_IP" $( [ "$_rw_nodes" -ge 2 ] && printf '%s' "$NODE2_IP" ); do
    _nset="$_rw_run_dir/nodes/$_check_ip/jffs/addons/mervlan/settings/settings.json"
    if ! grep -q '"IS_NODE"[[:space:]]*:[[:space:]]*"1"' "$_nset" 2>/dev/null; then
      _verify="FAIL:missing-IS_NODE($_check_ip)"
    elif ! grep -q '"TRUNK1"[[:space:]]*:[[:space:]]*"1"' "$_nset" 2>/dev/null; then
      _verify="FAIL:missing-TRUNK1($_check_ip)"
    elif ! grep -q 'ZenWiFi_XT8_NODE' "$_nset" 2>/dev/null; then
      _verify="FAIL:lost-hardware($_check_ip)"
    fi
    if [ "$_rw_kind" = "apply" ]; then
      if ! grep -rq '^state=complete$' "$_rw_run_dir/nodes/$_check_ip/status" 2>/dev/null; then
        _verify="FAIL:missing-runner-complete($_check_ip)"
      fi
    elif [ "$_rw_kind" = "sync-settings" ]; then
      # Staging dir must be cleaned up after activation
      if ls -d "$_rw_run_dir/nodes/$_check_ip/jffs/addons/mervlan_backups"/.mervlan.new.* >/dev/null 2>&1; then
        _verify="FAIL:leftover-stage($_check_ip)"
      fi
    fi
  done
  if [ "$_verify" = "OK" ]; then
    if ls -d "$_rw_run_dir/tmp/dbclient_home"/ssh_op.* >/dev/null 2>&1; then
      _verify="FAIL:leftover-ssh_op"
    elif ls -d "$_rw_run_dir/state/ssh_trust/staging"/fp.* >/dev/null 2>&1; then
      _verify="FAIL:leftover-fp-staging"
    elif grep -q '^auth_reject|' "$_db_log" 2>/dev/null; then
      _verify="FAIL:dbclient-auth-reject"
    elif [ ! -s "$_db_log" ]; then
      _verify="FAIL:no-dbclient-attempts"
    elif [ ! -s "$_ping_log" ]; then
      _verify="FAIL:ping-shim-not-reached"
    fi
  fi

  if [ "$_rc" -ne 0 ] || [ "$_verify" != "OK" ]; then
    {
      printf 'DEBUG_FAIL kind=%s nodes=%s rc=%s verify=%s\n' "$_rw_kind" "$_rw_nodes" "$_rc" "$_verify"
      tail -n 20 "$_rw_run_dir/stdout.log" "$_rw_run_dir/stderr.log" 2>/dev/null || :
      find "$_rw_run_dir/tmp/node_jobs" -maxdepth 6 \( -name "cli.log" -o -name "stdout.log" -o -name "result" -o -name "attempt.*.log" \) 2>/dev/null | sort | while IFS= read -r _df; do
        printf '  --- %s ---\n' "$_df"
        tail -n 15 "$_df" 2>/dev/null || :
      done
    } >&2
  fi

  printf 'RUN|%s|%s|%s|%s|%s|%s|%s\n' "$_rw_kind" "$_rw_nodes" "$_rw_delay" "$_rc" "$_elapsed" "$_verify" "$_rw_run_dir"
}

summarize_trace() {
  _st_label="$1"
  _st_dir="$2"
  "$REAL_PY" - "$_st_label" "$_st_dir/events.log" "$_st_dir/phases.log" <<'PY'
import sys
from collections import Counter

label, ev_path, ph_path = sys.argv[1:]
fn_counts = Counter()
ext_counts = Counter()
phase_fn = {}
phase_ext = {}
phase_db = {}
db_calls = []
cur_phase = 'init'

with open(ev_path) as f:
    for line in f:
        parts = line.rstrip('\n').split('|')
        if parts[0] == 'PHASE':
            cur_phase = parts[1]
        elif parts[0] == 'FN':
            fn_counts[parts[1]] += 1
            phase_fn.setdefault(cur_phase, Counter())[parts[1]] += 1
        elif parts[0] == 'EXT':
            ext_counts[parts[1]] += 1
            phase_ext.setdefault(cur_phase, Counter())[parts[1]] += 1
            if parts[1] == 'openssl':
                ext_counts['openssl:' + parts[2].strip()] += 1
                phase_ext.setdefault(cur_phase, Counter())['openssl:' + parts[2].strip()] += 1
        elif parts[0] == 'DBCLIENT':
            db_calls.append((parts[1], int(parts[2]), parts[3], parts[4], cur_phase))
            phase_db.setdefault(cur_phase, Counter())[parts[1]] += 1

print(f'\n=== TRACE: {label} ===')
auth_calls = [c for c in db_calls if c[0] == 'auth']
probe_calls = [c for c in db_calls if c[0] == 'probe']
reject_calls = [c for c in db_calls if c[0] in ('auth_reject', 'auth_noroute')]
print(f'dbclient total={len(db_calls)} (hostkey_probes={len(probe_calls)}, auth_sessions={len(auth_calls)}, rejected={len(reject_calls)})')
print('Per-phase summary:')
for ph in list(dict.fromkeys([c[4] for c in db_calls] + list(phase_fn.keys()))):
    pf = phase_fn.get(ph, Counter())
    pe = phase_ext.get(ph, Counter())
    pd = phase_db.get(ph, Counter())
    print(f'  [{ph}] dbclient(probe={pd["probe"]},auth={pd["auth"]}) precheck={pf["merv_ssh_precheck"]} resolve={pf["merv_node_resolve_endpoint"]} cands={pf["merv_node_endpoint_candidates"]} ping={pe["ping"]} known_host={pf["merv_ssh_prepare_known_host"]} trust_find={pf["merv_ssh_trust_find"]} trust_val={pf["merv_ssh_trust_validate_db"]} trust_dig={pf["merv_ssh_trust_file_digest"]} forensic={pf["merv_ssh_write_forensic"]} json_flag={pf["json_get_flag"]} json_sec={pf["json_get_section_value"]} openssl={pe["openssl"]}')
print('Total key function counts:')
keys = [
    'merv_ssh_preflight_node_set', 'merv_ssh_hostkey_probe',
    'merv_ssh_precheck', 'merv_node_resolve_endpoint', 'merv_node_endpoint_candidates',
    'merv_ssh_sync_endpoint_pin', 'merv_ssh_test', 'merv_ssh_exec',
    'merv_ssh_exec_endpoint', 'merv_ssh_stream_stdin', 'merv_ssh_stream_file',
    'merv_ssh_client_run', '_merv_ping_ok', 'merv_ssh_prepare_known_host',
    'merv_ssh_precheck_trust_current', 'merv_ssh_precheck_trust_restore',
    'merv_ssh_require_verified_node', 'merv_ssh_trust_validate_db',
    'merv_ssh_trust_find', 'merv_ssh_trust_find_cache_restore',
    'merv_ssh_trust_find_cache_store', 'merv_ssh_trust_file_digest',
    'merv_ssh_trust_derive_fingerprint', 'merv_ssh_write_forensic',
    'ssh_keys_effectively_installed', 'get_node_ssh_user', 'get_node_ssh_port',
    'merv_ssh_node_mac', 'json_get_flag', 'json_get_section_value',
    'json_validate_file', 'mnj_prepare_node_settings', 'mnj_settings_file_contract',
    'mnj_pool_run', 'mnj_pool_progress', 'mnj_result_validate',
    'sync_publish_worker_log_view', 'sync_relay_worker_progress', 'sync_progress_pool_update'
]
for k in keys:
    if fn_counts[k]:
        print(f'  {k}: {fn_counts[k]}')
print('External command counts:')
for k in sorted(ext_counts):
    print(f'  {k}: {ext_counts[k]}')
print('Ordered dbclient transactions:')
t0 = db_calls[0][1] if db_calls else 0
for i, (kind, ts, host, purpose, ph) in enumerate(db_calls, 1):
    print(f'  {i:2d}. [+{ts-t0:5d}ms] ({ph:12s}) {kind:5s} {host} -> {purpose}')
PY
}

summarize_timed() {
  _smt_label="$1"
  shift
  "$REAL_PY" - "$_smt_label" "$@" <<'PY'
import statistics, sys

label = sys.argv[1]
runs = sys.argv[2:]
totals, rcs, verifies = [], [], []
db_totals, db_probes, db_auths, db_rejects, ping_counts = [], [], [], [], []
phase_spans = {}
worker_spans = {}

for r in runs:
    _tag, kind, nodes, delay, rc, elapsed, verify, rdir = r.split('|')
    totals.append(int(elapsed))
    rcs.append(int(rc))
    verifies.append(verify)
    _dt = _dp = _da = _dr = _pc = 0
    try:
        with open(rdir + '/dbclient_attempts.log') as f:
            for line in f:
                k = line.split('|', 1)[0]
                if not k:
                    continue
                _dt += 1
                if k == 'probe':
                    _dp += 1
                elif k == 'auth':
                    _da += 1
                else:
                    _dr += 1
    except FileNotFoundError:
        pass
    try:
        with open(rdir + '/ping_calls.log') as f:
            _pc = sum(1 for line in f if line.strip())
    except FileNotFoundError:
        pass
    db_totals.append(_dt)
    db_probes.append(_dp)
    db_auths.append(_da)
    db_rejects.append(_dr)
    ping_counts.append(_pc)
    p = {}
    w = {}
    with open(rdir + '/phases.log') as f:
        for line in f:
            parts = line.rstrip('\n').split('|')
            if parts[0] == 'PHASE':
                p[parts[1]] = int(parts[2])
            elif parts[0] == 'WORKER':
                w[(parts[1], parts[2])] = int(parts[3])
    # Compute phase intervals
    if kind == 'apply':
        pairs = [
            ('preflight', 'preflight_start', 'prepare_start'),
            ('prepare_pool', 'prepare_start', 'launch_start'),
            ('launch_pool', 'launch_start', 'status_start'),
            ('status_pool', 'status_start', 'summary'),
        ]
        for name, a, b in pairs:
            if a in p and b in p:
                phase_spans.setdefault(name, []).append(p[b] - p[a])
        # Critical-path worker time (max across nodes in phase)
        for pfx in ('prepare', 'launch'):
            durs = []
            for nid in ('1', '2'):
                if (f'{pfx}_start', nid) in w and (f'{pfx}_end', nid) in w:
                    durs.append(w[(f'{pfx}_end', nid)] - w[(f'{pfx}_start', nid)])
            if durs:
                worker_spans.setdefault(f'{pfx}_worker_max', []).append(max(durs))
                # Overhead = pool wall time minus critical-path worker duration
                pool_key = f'{pfx}_pool'
                if pool_key in phase_spans:
                    ov = phase_spans[pool_key][-1] - max(durs)
                    worker_spans.setdefault(f'{pfx}_pool_poll_overhead', []).append(ov)
    else:
        pairs = [
            ('preflight', 'preflight_start', 'pool_start'),
            ('sync_pool', 'pool_start', 'pool_end'),
            ('settlement', 'pool_end', 'summary'),
        ]
        for name, a, b in pairs:
            if a in p and b in p:
                phase_spans.setdefault(name, []).append(p[b] - p[a])
        durs = []
        for nid in ('1', '2'):
            if ('sync_start', nid) in w and ('sync_end', nid) in w:
                durs.append(w[('sync_end', nid)] - w[('sync_start', nid)])
        if durs:
            worker_spans.setdefault('sync_worker_max', []).append(max(durs))
            if 'sync_pool' in phase_spans:
                ov = phase_spans['sync_pool'][-1] - max(durs)
                worker_spans.setdefault('sync_pool_poll_overhead', []).append(ov)

med = int(statistics.median(totals))
print(f'\n--- TIMED ({len(runs)} reps): {label} ---')
print(f'  total_ms: median={med} (runs={totals}) rc={rcs} verify={set(verifies)}')
print(f'  dbclient_attempts: total={db_totals} probes={db_probes} auth={db_auths} rejected={db_rejects} ping_shim={ping_counts}')
for k, vals in phase_spans.items():
    print(f'  phase.{k}_ms: median={int(statistics.median(vals))} (runs={vals})')
for k, vals in worker_spans.items():
    print(f'  detail.{k}_ms: median={int(statistics.median(vals))} (runs={vals})')
PY
}

build_shims "$WORK/bin"
build_canonical_trust_dbs

printf 'R3-M3a Profiling Harness | shell=%s | reps=%s | par=%s | isolate_ssh_home=%s | repo=%s\n' \
  "$SHELL_MODE" "$REPS" "${PAR_OVERRIDE:-settings}" "$ISOLATE_SSH_HOME" "$REPO"

record_run_outcome() {
  _rro_line="$1"
  _rro_rc=$(printf '%s' "$_rro_line" | awk -F'|' '{print $5}')
  _rro_ver=$(printf '%s' "$_rro_line" | awk -F'|' '{print $7}')
  if [ "${_rro_rc:-1}" -ne 0 ] || [ "${_rro_ver:-FAIL}" != "OK" ]; then
    QUALIFY_FAILURES=$((QUALIFY_FAILURES + 1))
  fi
}

# 1. Instrumented trace runs (exact call counts & remote command ordering)
if [ "$SKIP_TRACE" -eq 0 ]; then
  for spec in "apply:1:Apply_1node" "apply:2:Apply_2node" "sync-settings:1:SyncSettingsOnly_1node" "sync-settings:2:SyncSettingsOnly_2node" "sync-full:1:SyncFull_1node"; do
    _k=${spec%%:*}; _rest=${spec#*:}; _n=${_rest%%:*}; _lbl=${_rest#*:}
    spec_selected "$_k:$_n" || continue
    _res=$(run_workload_once "$_k" "$_n" 1 0 "$WORK/trace_${_lbl}")
    record_run_outcome "$_res"
    printf '%s\n' "$_res"
    summarize_trace "$_lbl" "$WORK/trace_${_lbl}"
  done
fi

if [ "$TRACE_ONLY" -eq 1 ]; then
  if [ "$QUALIFY_MODE" -eq 1 ] && [ "$QUALIFY_FAILURES" -gt 0 ]; then exit 1; fi
  exit 0
fi

# 2. Uninstrumented timed runs (0ms synthetic SSH delay = pure host + fixed polling)
if [ "$SKIP_0MS" -eq 0 ]; then
  for spec in "apply:1:Apply_1node_0ms" "apply:2:Apply_2node_0ms" "sync-settings:1:SyncSettingsOnly_1node_0ms" "sync-settings:2:SyncSettingsOnly_2node_0ms"; do
    _k=${spec%%:*}; _rest=${spec#*:}; _n=${_rest%%:*}; _lbl=${_rest#*:}
    spec_selected "$_k:$_n" || continue
    _runs=""
    _i=1
    while [ "$_i" -le "$REPS" ]; do
      _r=$(run_workload_once "$_k" "$_n" 0 0 "$WORK/timed_${_lbl}_r${_i}")
      record_run_outcome "$_r"
      _runs="$_runs $_r"
      _i=$((_i + 1))
    done
    summarize_timed "$_lbl [HOST_BASELINE_0MS]" $_runs
  done
fi

if [ "$SKIP_SENS" -eq 1 ]; then
  if [ "$QUALIFY_MODE" -eq 1 ] && [ "$QUALIFY_FAILURES" -gt 0 ]; then exit 1; fi
  exit 0
fi

# 3. Synthetic SSH latency sensitivity analysis (explicitly labeled synthetic)
for delay in $DELAY_LIST; do
  for spec in "apply:1:Apply_1node_${delay}ms" "apply:2:Apply_2node_${delay}ms" "sync-settings:1:SyncSettingsOnly_1node_${delay}ms" "sync-settings:2:SyncSettingsOnly_2node_${delay}ms"; do
    _k=${spec%%:*}; _rest=${spec#*:}; _n=${_rest%%:*}; _lbl=${_rest#*:}
    spec_selected "$_k:$_n" || continue
    _runs=""
    _i=1
    while [ "$_i" -le "$REPS" ]; do
      _r=$(run_workload_once "$_k" "$_n" 0 "$delay" "$WORK/sens_${_lbl}_r${_i}")
      record_run_outcome "$_r"
      _runs="$_runs $_r"
      _i=$((_i + 1))
    done
    summarize_timed "$_lbl [SYNTHETIC_SSH_DELAY_${delay}MS]" $_runs
  done
done

if [ "$QUALIFY_MODE" -eq 1 ]; then
  printf '\nQUALIFY_SUMMARY failures=%s shell=%s isolate_ssh_home=%s\n' "$QUALIFY_FAILURES" "$SHELL_MODE" "$ISOLATE_SSH_HOME"
  [ "$QUALIFY_FAILURES" -eq 0 ] || exit 1
fi

#!/bin/sh
# GROUP=OBSERVATION NODES SSH VLAN
# COLLISION=1
# Exercise MAIN collection and real NODE coordinators across a local SSH fixture.
set -u

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
TMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-client-identity.XXXXXX") || exit 1
FAKE_BASE="$TMP_ROOT/addon"
mkdir -p "$FAKE_BASE/settings" "$FAKE_BASE/functions" "$TMP_ROOT/bin" || exit 1
trap 'rm -rf "$TMP_ROOT"' EXIT HUP INT TERM

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
assert_contains() { grep -Fq -- "$2" "$1" || fail "$3"; }

cat > "$FAKE_BASE/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
TMPDIR="$TEST_RUNTIME/tmp"
LOCKDIR="$TEST_RUNTIME/locks"
COLLECTDIR="$TEST_RUNTIME/client_collection"
RESULTDIR="$TEST_RUNTIME/results"
OUT_FINAL="$RESULTDIR/vlan_clients.json"
FUNCDIR="$MERV_BASE/functions"
export TMPDIR LOCKDIR COLLECTDIR RESULTDIR OUT_FINAL FUNCDIR
merv_proc_start_time() { printf '%s\n' 1; }
merv_process_identity_matches() { return 1; }
case "$0" in
  */post_apply_worker.sh)
    printf 'init:%s:%s\n' "$$" "$*" >> "$TEST_TRACE"
    printf '%s\n' 'coordinator stdout'
    printf '%s\n' 'coordinator stderr' >&2
    MERV_NODE_ID=1
    MAX_SSIDS=1
    MERV_DHCP_HOLD_STATE_ROOT="$TEST_RUNTIME/dhcp"
    LIB_ACTION_ACK_LOADED=1
    LIB_SSID_FILTER_LOADED=1
    LIB_MAC_SHIELD_SNAPSHOT_LOADED=1
    merv_cap_ssids() { printf '%s\n' "$1"; }
    ssid_filter_init() { :; }
    merv_mac_is_main() { return 1; }
    ;;
esac
EOF

cat > "$FAKE_BASE/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
LOG_chan_cli="$TEST_RUNTIME/cli.log"
LOG_chan_vlan="$TEST_RUNTIME/vlan.log"
export LOG_chan_cli LOG_chan_vlan
info() { :; }
warn() { :; }
error() { :; }
EOF

cat > "$FAKE_BASE/settings/lib_json.sh" <<'EOF'
LIB_JSON_LOADED=1
json_validate_file() { grep -q '"router"' "$1"; }
merv_is_valid_node_id() { [ "$1" = 1 ]; }
EOF

cat > "$FAKE_BASE/settings/lib_ssh.sh" <<'EOF'
LIB_SSH_LOADED=1
merv_node_list() { printf '%s\n' '1 192.168.186.201'; }
get_node_ssh_user() { printf '%s\n' admin; }
get_node_ssh_port() { printf '%s\n' 22; }
ssh_keys_effectively_installed() { return 0; }
merv_node_resolve_endpoint() {
  printf 'resolve:%s:%s\n' "$1" "$2" >> "$TEST_TRACE"
  printf '%s\n' 192.168.190.201
}
merv_ssh_precheck() { printf 'precheck:%s:%s\n' "$1" "$2" >> "$TEST_TRACE"; return 0; }
merv_ssh_skip_log() { printf 'skip:%s:%s\n' "$1" "$2" >> "$TEST_TRACE"; }
merv_ssh_preflight_node_set() { return 0; }
merv_ssh_exec() {
  printf 'exec:%s:%s:%s\n' "$1" "$2" "$3" >> "$TEST_TRACE"
  # The shared wrapper receives the configured identity, resolves the selected
  # transport internally, and connects to the WAN-Native endpoint.
  printf 'connect:%s:%s\n' "$1" 192.168.190.201 >> "$TEST_TRACE"
  PATH="$TEST_REMOTE_BIN:$PATH" sh -c "$3" > "$TEST_RUNTIME/ssh-result" 2>&1
  _test_ssh_rc=$?
  printf 'remote-rc:%s\n' "$_test_ssh_rc" >> "$TEST_TRACE"
  cat "$TEST_RUNTIME/ssh-result"
  return "$_test_ssh_rc"
}
EOF

cat > "$FAKE_BASE/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_proc_start_time() { merv_identity_proc_start "$1" "${2:-/proc}"; }
merv_process_identity_matches() { merv_identity_matches "$1" "$2" "${3:-/proc}"; }
merv_lock_acquire() { return 0; }
merv_lock_release() { return 0; }
merv_lock_state() { printf '%s\n' inactive; }
EOF

cat > "$FAKE_BASE/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF

cat > "$FAKE_BASE/functions/collect_local_clients.sh" <<'EOF'
#!/bin/sh
if [ -n "$1" ]; then
  printf '%s' '{"router":"Main Router","vlans":[]}' > "$1"
else
  printf 'local-identity:%s:%s\n' "$2" "$3" >> "$TEST_TRACE"
  [ "$TEST_NODE_MODE" != combined-failure ] || exit 1
  printf '{"router":"%s","vlans":[]}\n' "$2" > "$COLLECTDIR/clients_local.json"
fi
EOF
chmod 700 "$FAKE_BASE/functions/collect_local_clients.sh"

# Keep the bounded pool and coordinator ownership implementations real.
for library in lib_node_jobs lib_identity lib_owner_lock; do
  cp "$ROOT/settings/$library.sh" "$FAKE_BASE/settings/" || exit 1
done

TEST_REMOTE_BIN="$TMP_ROOT/bin"
MERV_BASE="$FAKE_BASE"
SSH_KEY="$TMP_ROOT/id"
SSH_PUBKEY="$TMP_ROOT/id.pub"
export TEST_REMOTE_BIN MERV_BASE SSH_KEY SSH_PUBKEY
: > "$SSH_KEY"
: > "$SSH_PUBKEY"

case "${1:-}" in
  busybox) remote_shell="$(/bin/sh -c 'command -v busybox') ash" || exit 1 ;;
  dash) remote_shell=$(/bin/sh -c 'command -v dash') || exit 1 ;;
  *) remote_shell=/bin/sh ;;
esac
printf '#!/bin/sh\nexec %s "$@"\n' "$remote_shell" > "$TEST_REMOTE_BIN/sh"
chmod 700 "$TEST_REMOTE_BIN/sh" || exit 1

coordinator="$FAKE_BASE/functions/post_apply_worker.sh"
install_coordinator() {
  { printf '#!%s\n' "$remote_shell"; sed '1d' "$1"; } > "$coordinator" &&
    chmod 700 "$coordinator"
}

legacy_source=${2:-"$TMP_ROOT/legacy-worker.sh"}
if [ "$#" -lt 2 ]; then
  # Standalone fixture runs can model the older interface without Git history.
  sed '/^[[:space:]]*request-wait)/d' "$ROOT/functions/post_apply_worker.sh" > "$legacy_source" || exit 1
fi

previous='{"router":"previous public inventory","vlans":[]}'
expected_json='{"router":"192.168.186.201","vlans":[]}'
for scenario in combined legacy combined-failure missing invalid malformed; do
  TEST_NODE_MODE="$scenario"
  TEST_RUNTIME="$TMP_ROOT/$scenario"
  TEST_TRACE="$TEST_RUNTIME/trace"
  export TEST_NODE_MODE TEST_RUNTIME TEST_TRACE
  mkdir -p "$TEST_RUNTIME/tmp" "$TEST_RUNTIME/results" "$TEST_RUNTIME/client_collection" || exit 1
  printf '%s\n' "$previous" > "$TEST_RUNTIME/results/vlan_clients.json"
  printf '%s\n' '{"router":"stale NODE","vlans":[]}' > "$TEST_RUNTIME/client_collection/clients_local.json"

  case "$scenario" in
    combined|combined-failure) install_coordinator "$ROOT/functions/post_apply_worker.sh" || exit 1 ;;
    legacy) install_coordinator "$legacy_source" || exit 1 ;;
    missing) rm -f "$coordinator" || exit 1 ;;
    invalid) printf '#!/bin/sh\nexit 0\n' > "$coordinator" ;;
    malformed) printf 'case "$1" in\n  request-wait) :\n' > "$coordinator" ;;
  esac

  rc=0
  "$TEST_REMOTE_BIN/sh" "$ROOT/functions/collect_clients.sh" || rc=$?
  [ "$(grep -c '^exec:' "$TEST_TRACE")" -eq 1 ] || fail "$scenario did not use exactly one SSH execution"
  assert_contains "$TEST_TRACE" 'resolve:1:192.168.186.201' 'resolver must receive configured ASUS identity'
  assert_contains "$TEST_TRACE" 'precheck:1:192.168.190.201' 'precheck must use selected WAN-Native transport'
  assert_contains "$TEST_TRACE" 'exec:1:192.168.186.201:' 'SSH wrapper must retain configured identity argument'
  assert_contains "$TEST_TRACE" 'connect:1:192.168.190.201' 'collection must connect through the WAN-Native transport'
  state="$TEST_RUNTIME/locks/observation/request.state"
  finished="$TEST_RUNTIME/results/vlan_clients.json"
  case "$scenario" in
    combined|legacy)
      [ "$rc" -eq 0 ] || fail "$scenario collection exited $rc"
      [ "$(cat "$TEST_RUNTIME/ssh-result")" = "$expected_json" ] || fail "$scenario returned unexpected remote stdout"
      assert_contains "$finished" "$expected_json" 'published artifact must retain configured ASUS identity'
      assert_contains "$state" 'collection_completed_generation=1' 'collection generation did not settle'
      ;;
    *)
      [ "$rc" -ne 0 ] && [ ! -s "$TEST_RUNTIME/ssh-result" ] && [ "$(cat "$finished")" = "$previous" ] ||
        fail "$scenario returned or published stale JSON"
      ;;
  esac

  case "$scenario" in
    combined|combined-failure) actions=$(printf '%s\n' 'request-wait 120 collect' run) ;;
    legacy) actions=$(printf '%s\n' 'request collect' 'run-wait 120' run) ;;
    *) actions= ;;
  esac
  [ "$(sed -n 's/^init:[0-9][0-9]*://p' "$TEST_TRACE")" = "$actions" ] || fail "$scenario unexpected coordinator actions"
  init_count=$(sed -n 's/^init:\([0-9][0-9]*\):.*/\1/p' "$TEST_TRACE" | sort -u | awk 'END {print NR}')
  [ "$init_count" -eq "$(grep -c '^init:' "$TEST_TRACE")" ] || fail "$scenario reused a coordinator PID"
  if [ -n "$actions" ]; then
    assert_contains "$TEST_TRACE" 'local-identity:192.168.186.201:192.168.186.201' 'NODE collector did not receive configured identity'
    assert_contains "$state" 'collection_requested_generation=1' 'expected exactly one generation request'
  else
    [ ! -e "$state" ] || fail "$scenario unexpectedly published a generation"
  fi
  if [ "$scenario" = combined-failure ]; then
    assert_contains "$TEST_TRACE" 'remote-rc:1' 'expected terminal combined collection failure'
    assert_contains "$state" 'collection_completed_generation=0' 'failed generation advanced'
  fi
  if find "$TEST_RUNTIME/tmp/node_jobs" -mindepth 1 -maxdepth 1 -print 2>/dev/null | grep -q .; then
    fail "$scenario left a private bounded-pool workspace behind"
  fi
  printf 'PASS %s (%s coordinator initializations, one SSH execution)\n' "$scenario" "$init_count"
done

# N3a: Local scratch cleanup failure after valid output JSON exists must exit
# nonzero and be rejected by the merged caller.
# Place a directory at mac_own_ifaces.lst so `rm -f` fails genuinely even with
# collect_local_clients.sh resetting PATH.
N3_LOCAL_RT="$TMP_ROOT/n3_local_cleanup"
mkdir -p "$N3_LOCAL_RT/tmp" "$N3_LOCAL_RT/results" "$N3_LOCAL_RT/client_collection/mac_own_ifaces.lst" "$N3_LOCAL_RT/sys" || exit 1
_n3_local_out="$N3_LOCAL_RT/results/local_out.json"
_n3_local_rc=0
TEST_RUNTIME="$N3_LOCAL_RT" MERV_SYS_CLASS_NET_ROOT="$N3_LOCAL_RT/sys" \
  "$TEST_REMOTE_BIN/sh" "$ROOT/functions/collect_local_clients.sh" "$_n3_local_out" "Main Router" "192.168.1.1" >/dev/null 2>&1 || _n3_local_rc=$?
[ "$_n3_local_rc" -ne 0 ] || fail "collect_local_clients.sh exited 0 despite scratch cleanup failure"
[ -s "$_n3_local_out" ] || fail "collect_local_clients.sh did not publish JSON before cleanup failure"
grep -q '"router"' "$_n3_local_out" || fail "collect_local_clients.sh output invalid"

# Verify merged collect_clients.sh treats a nonzero local collector (even with
# valid JSON output) as a failed input.
N3_MERGED_LOCAL_RT="$TMP_ROOT/n3_merged_local_fail"
mkdir -p "$N3_MERGED_LOCAL_RT/tmp" "$N3_MERGED_LOCAL_RT/results" "$N3_MERGED_LOCAL_RT/client_collection" || exit 1
cat > "$FAKE_BASE/functions/collect_local_clients.sh" <<'EOF'
#!/bin/sh
printf '%s\n' '{"router":"Main Router","vlans":[]}' > "$1"
exit 1
EOF
chmod 700 "$FAKE_BASE/functions/collect_local_clients.sh"
install_coordinator "$ROOT/functions/post_apply_worker.sh" || exit 1
_n3_ml_rc=0
TEST_NODE_MODE="combined" TEST_RUNTIME="$N3_MERGED_LOCAL_RT" TEST_TRACE="$N3_MERGED_LOCAL_RT/trace" \
  "$TEST_REMOTE_BIN/sh" "$ROOT/functions/collect_clients.sh" >/dev/null 2>&1 || _n3_ml_rc=$?
[ "$_n3_ml_rc" -ne 0 ] || fail "collect_clients.sh succeeded despite nonzero collect_local_clients.sh"
[ ! -e "$N3_MERGED_LOCAL_RT/results/vlan_clients.json" ] || \
  fail "collect_clients.sh published JSON from nonzero collect_local_clients.sh"

# N3b: Merged lock cleanup failure after valid OUT_FINAL exists must exit
# nonzero and leave the observation coordinator generation incomplete.
N3_MERGED_CLEAN_RT="$TMP_ROOT/n3_merged_lock_fail"
mkdir -p "$N3_MERGED_CLEAN_RT/tmp" "$N3_MERGED_CLEAN_RT/results" "$N3_MERGED_CLEAN_RT/client_collection" "$N3_MERGED_CLEAN_RT/locks" || exit 1
cat > "$FAKE_BASE/functions/collect_local_clients.sh" <<'EOF'
#!/bin/sh
if [ -n "$1" ]; then
  printf '%s\n' '{"router":"Main Router","vlans":[]}' > "$1"
else
  printf '{"router":"%s","vlans":[]}\n' "$2" > "$COLLECTDIR/clients_local.json"
fi
EOF
chmod 700 "$FAKE_BASE/functions/collect_local_clients.sh"
cp "$ROOT/functions/collect_clients.sh" "$FAKE_BASE/functions/collect_clients.sh" || exit 1
chmod 700 "$FAKE_BASE/functions/collect_clients.sh" || exit 1
cat > "$FAKE_BASE/settings/lib_mervqt.sh" <<'EOF'
LIB_MERVQT_LOADED=1
merv_proc_start_time() { merv_identity_proc_start "$1" "${2:-/proc}"; }
merv_process_identity_matches() { merv_identity_matches "$1" "$2" "${3:-/proc}"; }
merv_lock_acquire() { MERV_LOCK_NONCE=test-nonce; return 0; }
merv_lock_release() { [ "${TEST_FAIL_COLLECT_LOCK_RELEASE:-0}" = 1 ] && return 1; return 0; }
merv_lock_state() { printf '%s\n' inactive; }
EOF

_n3_merged_rc=0
TEST_FAIL_COLLECT_LOCK_RELEASE=1 TEST_NODE_MODE="combined" \
  TEST_RUNTIME="$N3_MERGED_CLEAN_RT" TEST_TRACE="$N3_MERGED_CLEAN_RT/trace" \
  "$TEST_REMOTE_BIN/sh" "$FAKE_BASE/functions/collect_clients.sh" >/dev/null 2>&1 || _n3_merged_rc=$?
[ "$_n3_merged_rc" -ne 0 ] || fail "collect_clients.sh exited 0 despite lock cleanup failure"
[ -s "$N3_MERGED_CLEAN_RT/results/vlan_clients.json" ] || fail "collect_clients.sh did not publish OUT_FINAL before cleanup failure"

# Verify post_apply_worker.sh leaves the collection generation incomplete when
# collect_clients.sh fails cleanup after publishing OUT_FINAL.
N3_OBS_RT="$TMP_ROOT/n3_obs_incomplete"
mkdir -p "$N3_OBS_RT/tmp" "$N3_OBS_RT/results" "$N3_OBS_RT/client_collection" "$N3_OBS_RT/locks" "$N3_OBS_RT/node_rt/tmp" "$N3_OBS_RT/node_rt/results" "$N3_OBS_RT/node_rt/client_collection" "$N3_OBS_RT/node_rt/locks" || exit 1
_n3_obs_rc=0
TEST_FAIL_COLLECT_LOCK_RELEASE=1 TEST_NODE_MODE="combined" \
  TEST_RUNTIME="$N3_OBS_RT" TEST_TRACE="$N3_OBS_RT/trace" MERV_OBS_NO_AUTOSTART=1 \
  "$TEST_REMOTE_BIN/sh" "$coordinator" request collect >/dev/null 2>&1 || fail "n3 obs request failed"
cat > "$N3_OBS_RT/run_collect.sh" <<EOF
#!/bin/sh
# Clear MERV_OBS_COLLECTION_CMD so the remote node's coordinator runs its own
# local collector instead of recursing, and use a separate runtime dir so the
# single-host fixture does not contend on the main coordinator's worker.lock.
unset MERV_OBS_COLLECTION_CMD
TEST_RUNTIME="$N3_OBS_RT/node_rt" exec "$TEST_REMOTE_BIN/sh" "$FAKE_BASE/functions/collect_clients.sh"
EOF
chmod 700 "$N3_OBS_RT/run_collect.sh"
TEST_FAIL_COLLECT_LOCK_RELEASE=1 TEST_NODE_MODE="combined" \
  TEST_RUNTIME="$N3_OBS_RT" TEST_TRACE="$N3_OBS_RT/trace" \
  MERV_OBS_COLLECTION_CMD="$N3_OBS_RT/run_collect.sh" \
  "$TEST_REMOTE_BIN/sh" "$coordinator" run >/dev/null 2>&1 || _n3_obs_rc=$?
[ "$_n3_obs_rc" -ne 0 ] || fail "post_apply_worker.sh exited 0 despite collect_clients.sh cleanup failure"
assert_contains "$N3_OBS_RT/locks/observation/request.state" 'collection_completed_generation=0' 'failed collection generation must remain incomplete'
[ -s "$N3_OBS_RT/node_rt/results/vlan_clients.json" ] || fail "expected published OUT_FINAL evidence"

printf '%s\n' 'CLIENT_COLLECTION_IDENTITY_CONTRACT_OK'

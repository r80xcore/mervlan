#!/bin/sh
# GROUP=OBSERVATION WEBUI
# COLLISION=1 2 8
# Focused contract test for observation blocker and resume diagnostics.
set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
umask 077
TEST_PARENT="${TMPDIR:-/tmp}/mervlan_tmp"
mkdir -p "$TEST_PARENT" || exit 1
TEST_ROOT=$(mktemp -d "$TEST_PARENT/selftest.observation-blocker.XXXXXX") || exit 1

# Route both explicit sh invocations and the worker's self-exec through
# the selected shell when qualifying the contract on a Linux host.
WORKER_SHEBANG='#!/bin/sh'
case "${1:-}" in
  dash|busybox)
    _shell_path=$(/bin/sh -c 'command -v "$1"' sh "$1") || exit 1
    if [ "$1" = busybox ]; then
      WORKER_SHEBANG="#!$_shell_path ash"
    else
      WORKER_SHEBANG="#!$_shell_path"
    fi
    mkdir "$TEST_ROOT/bin" || exit 1
    if [ "$1" = busybox ]; then
      printf '#!/bin/sh\nexec "%s" ash "$@"\n' "$_shell_path" >"$TEST_ROOT/bin/sh"
    else
      printf '#!/bin/sh\nexec "%s" "$@"\n' "$_shell_path" >"$TEST_ROOT/bin/sh"
    fi
    chmod 700 "$TEST_ROOT/bin/sh" || exit 1
    PATH="$TEST_ROOT/bin:$PATH"
    export PATH
    ;;
esac

cleanup() {
  rm -rf "$TEST_ROOT"
}
trap cleanup 0 1 2 3 15

fail() {
  printf '%s\n' "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  _acl_needle=$1
  _acl_file=$2
  grep -F "$_acl_needle" "$_acl_file" >/dev/null 2>&1 ||
    fail "expected '$_acl_needle' in $_acl_file"
}

assert_not_contains() {
  _acn_needle=$1
  _acn_file=$2
  if grep -F "$_acn_needle" "$_acn_file" >/dev/null 2>&1; then
    fail "did not expect '$_acn_needle' in $_acn_file"
  fi
}

line_number() {
  _aln_needle=$1
  _aln_file=$2
  grep -n -F "$_aln_needle" "$_aln_file" 2>/dev/null |
    head -n 1 | cut -d: -f1
}

setup_case() {
  _sc_name=$1
  _sc_root="$TEST_ROOT/$_sc_name"
  mkdir -p "$_sc_root/settings" "$_sc_root/functions" \
    "$_sc_root/tmp" "$_sc_root/locks" "$_sc_root/results" \
    "$_sc_root/config-locks" "$_sc_root/dhcp/owners" ||
    fail "unable to create fixture $_sc_name"

  { printf '%s\n' "$WORKER_SHEBANG"; sed '1d' "$BASE_DIR/functions/post_apply_worker.sh"; } \
    >"$_sc_root/functions/post_apply_worker.sh" ||
    fail "unable to copy observation worker for $_sc_name"
  chmod 700 "$_sc_root/functions/post_apply_worker.sh" ||
    fail "unable to mark observation worker executable for $_sc_name"
  cp "$BASE_DIR/functions/mac_refresh.sh" "$_sc_root/functions/mac_refresh.sh" ||
    fail "unable to copy MAC refresh entrypoint for $_sc_name"
  chmod 700 "$_sc_root/functions/mac_refresh.sh" ||
    fail "unable to mark MAC refresh entrypoint executable for $_sc_name"
  cat >"$_sc_root/functions/ssh_trust_action.sh" <<'EOF'
#!/bin/sh
printf '%s\n' trust-probe >>"$MERV_TEST_ROOT/timeline"
exit 0
EOF
  chmod 700 "$_sc_root/functions/ssh_trust_action.sh" ||
    fail "unable to mark trust probe fixture executable for $_sc_name"

  cat >"$_sc_root/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
LOG_SETTINGS_LOADED=1
LIB_JSON_LOADED=1
LIB_ACTION_ACK_LOADED=1
LIB_IDENTITY_LOADED=1
LIB_OWNER_LOCK_LOADED=1
LIB_MERVQT_LOADED=1
LIB_UPDATE_STATE_LOADED=1
LIB_ACTION_PROGRESS_LOADED=1
LIB_SSID_FILTER_LOADED=1
LIB_MAC_SHIELD_SNAPSHOT_LOADED=1
LIB_PROGRESS_LOADED=1

: "${MERV_TEST_ROOT:?}"
printf '%s %s\n' "${1:-status}" "$$" >>"$MERV_TEST_ROOT/initializations"
TMPDIR="$MERV_TEST_ROOT/tmp"
LOCKDIR="$MERV_TEST_ROOT/locks"
RESULTDIR="$MERV_TEST_ROOT/results"
MERV_OBSERVATION_ROOT="$MERV_TEST_ROOT/observation"
MERV_OBSERVATION_CONFIG_LOCKDIR="$MERV_TEST_ROOT/config-locks"
MERV_DHCP_HOLD_TEST_MODE=1
MERV_DHCP_HOLD_TEST_ROOT="$MERV_TEST_ROOT"
MERV_DHCP_HOLD_STATE_ROOT="$MERV_TEST_ROOT/dhcp"
SETTINGS_FILE="$MERV_TEST_ROOT/settings/settings.json"
HW_SETTINGS_FILE="$MERV_TEST_ROOT/settings/hw.json"
MAX_SSIDS=1
MERV_NODE_ID=${MERV_TEST_ROLE:-main}
MERV_PROGRESS_TOKEN=${MERV_TEST_PROGRESS_TOKEN:-}
export TMPDIR LOCKDIR RESULTDIR MERV_OBSERVATION_ROOT
export MERV_OBSERVATION_CONFIG_LOCKDIR MERV_DHCP_HOLD_TEST_MODE
export MERV_DHCP_HOLD_TEST_ROOT MERV_DHCP_HOLD_STATE_ROOT
export SETTINGS_FILE HW_SETTINGS_FILE MAX_SSIDS MERV_NODE_ID
export MERV_PROGRESS_TOKEN

merv_progress_update() {
  printf 'progress-update %s %s\n' "$6" "$9" >>"$MERV_TEST_ROOT/timeline"
}

merv_action_progress_init() { :; }
merv_action_progress_phase() { :; }
merv_action_progress_update() { :; }
merv_action_progress_complete() { :; }
merv_action_progress_fail() { :; }

info() {
  if [ "${1:-}" = '-c' ]; then
    shift 2
  fi
  printf '[INFO] %s\n' "$*" >>"$MERV_TEST_ROOT/observation.log"
  printf '%s\n' "$*" >>"$MERV_TEST_ROOT/timeline"
}
warn() { printf '[WARN] %s\n' "$*" >>"$MERV_TEST_ROOT/observation.log"; }
error() { printf '[ERROR] %s\n' "$*" >>"$MERV_TEST_ROOT/observation.log"; }

merv_cap_ssids() { printf '%s\n' "$1"; }
ssid_filter_init() { :; }
merv_update_mutation_blocked() { [ -f "$MERV_TEST_ROOT/update-active" ]; }
merv_mac_is_main() { [ "$MERV_NODE_ID" = main ]; }
merv_node_list_digest() { printf '%s\n' cksum:1.2; }
merv_identity_nonce_next() {
  MERV_IDENTITY_NONCE="fixture.$$"
  return 0
}
merv_dhcp_hold_test_root_valid() { return 0; }

merv_lock_state() {
  if [ -d "$1" ]; then
    printf '%s\n' active
  else
    printf '%s\n' idle
  fi
}

merv_owner_lock_state() {
  if [ "$1" = "$MERV_TEST_ROOT/observation/worker.lock" ] &&
     [ -f "$MERV_TEST_ROOT/worker-busy" ]; then
    printf '%s\n' live
  elif [ -d "$1" ]; then
    printf '%s\n' live
  else
    printf '%s\n' absent
  fi
}

merv_owner_lock_acquire() {
  _mola_lock=$1
  if [ "$_mola_lock" = "$MERV_TEST_ROOT/observation/request.lock" ] &&
     [ "${MERV_TEST_SCENARIO:-}" = manual-request-failure ]; then
    return 1
  fi
  if [ "$_mola_lock" = "$MERV_TEST_ROOT/observation/worker.lock" ] &&
     [ -f "$MERV_TEST_ROOT/worker-busy" ]; then
    return 1
  fi
  mkdir -p "$_mola_lock" || return 1
  MERV_LOCK_NONCE=fixture
  MERV_LOCK_START=1
  return 0
}

merv_owner_lock_release() {
  rmdir "$1" 2>/dev/null || return 1
  if [ "$1" = "$MERV_OBSERVATION_ROOT/request.lock" ]; then
    case "${MERV_TEST_SCENARIO:-}" in
      manual) printf '%s\n' request-published >>"$MERV_TEST_ROOT/timeline" ;;
      maintenance-after-request) : >"$MERV_TEST_ROOT/update-active" ;;
      fresh-target)
        if grep -Fqx 'collection_requested_generation=1' "$MERV_OBSERVATION_ROOT/request.state"; then
          sed -e 's/^collection_requested_generation=1$/collection_requested_generation=2/' \
            -e 's/^collection_completed_generation=0$/collection_completed_generation=1/' \
            "$MERV_OBSERVATION_ROOT/request.state" >"$MERV_TEST_ROOT/concurrent.state" &&
            command mv "$MERV_TEST_ROOT/concurrent.state" "$MERV_OBSERVATION_ROOT/request.state"
        fi
        ;;
    esac
  fi
  return 0
}

mv() {
  if [ "${MERV_TEST_SCENARIO:-}" = publish-failure ] &&
     [ "$2" = "$MERV_OBSERVATION_ROOT/request.state" ]; then
    return 1
  fi
  command mv "$@"
}

sleep() {
  if [ "${MERV_TEST_SLEEP_SCENARIO:-}" = clear-blocker-after-defer ] &&
     [ ! -f "$MERV_TEST_ROOT/sleep-fired" ]; then
    : >"$MERV_TEST_ROOT/sleep-fired"
    rmdir "$MERV_TEST_ROOT/config-locks/mervlan_manager.lock" 2>/dev/null || :
  elif [ "${MERV_TEST_SLEEP_SCENARIO:-}" = complete-before-retry ] &&
       [ ! -f "$MERV_TEST_ROOT/sleep-fired" ]; then
    : >"$MERV_TEST_ROOT/sleep-fired"
    {
      printf 'snapshot_requested_generation=1\n'
      printf 'snapshot_completed_generation=1\n'
      printf 'collection_requested_generation=0\n'
      printf 'collection_completed_generation=0\n'
    } >"$MERV_TEST_ROOT/observation/request.state"
    {
      printf 'format_version=2\n'
      printf 'worker_nonce=fixture.complete-before-retry\n'
      printf 'status=ok\n'
      printf 'exit_code=0\n'
      printf 'snapshot_completed=1\n'
      printf 'collection_completed=0\n'
      printf 'updated_epoch=1\n'
    } >"$MERV_TEST_ROOT/observation/worker.result"
  elif [ "${MERV_TEST_SCENARIO:-}" = fresh-target ]; then
    rm -f "$MERV_TEST_ROOT/worker-busy"
  fi
  command sleep "$@"
}
EOF

  cat >"$_sc_root/snapshot_cmd" <<'EOF'
#!/bin/sh
printf '%s\n' snapshot-action >>"$MERV_TEST_ROOT/timeline"
printf 'snapshot-reset=%s\n' "$OBS_SNAPSHOT_RESET_CURRENT" >>"$MERV_TEST_ROOT/timeline"
sleep "${MERV_TEST_SNAPSHOT_DELAY:-0}"
exit "${MERV_TEST_SNAPSHOT_RC:-0}"
EOF
  cat >"$_sc_root/collection_cmd" <<'EOF'
#!/bin/sh
[ ! -d "$MERV_OBSERVATION_ROOT/request.lock" ] || exit 91
[ -d "$MERV_OBSERVATION_ROOT/worker.lock" ] || exit 92
printf '%s\n' collection-action >>"$MERV_TEST_ROOT/timeline"
printf 'collection:%s:%s:%s:%s\n' "${0##*/}" "${2:-}" "${3:-}" \
  "${MERV_OBS_TRUST_GATE_DIGEST:-}" >>"$MERV_TEST_ROOT/timeline"
case "${MERV_TEST_SCENARIO:-}" in
  collection-failure) exit 1 ;;
  TERM|INT)
    worker=$(awk '$1 == "run" { print $2 }' "$MERV_TEST_ROOT/initializations")
    kill -s "$MERV_TEST_SCENARIO" "$worker" || exit 93
    ;;
esac
exit 0
EOF
  cp "$_sc_root/collection_cmd" "$_sc_root/functions/collect_clients.sh" &&
    cp "$_sc_root/collection_cmd" "$_sc_root/functions/collect_local_clients.sh" ||
    fail "unable to install role-specific collection fixtures for $_sc_name"
  chmod 700 "$_sc_root/snapshot_cmd" "$_sc_root/collection_cmd" ||
    fail "unable to mark observation fixtures executable for $_sc_name"
}

run_worker() {
  _rw_root=$1
  shift
  _rw_collection="$_rw_root/collection_cmd"
  [ -z "${MERV_TEST_ROLE:-}" ] || _rw_collection=""
  MERV_BASE="$_rw_root" \
  MERV_TEST_ROOT="$_rw_root" \
  MERV_TEST_SLEEP_SCENARIO="${MERV_TEST_SLEEP_SCENARIO:-}" \
  MERV_TEST_SCENARIO="${MERV_TEST_SCENARIO:-}" \
  MERV_TEST_SNAPSHOT_DELAY="${MERV_TEST_SNAPSHOT_DELAY:-0}" \
  MERV_TEST_SNAPSHOT_RC="${MERV_TEST_SNAPSHOT_RC:-0}" \
  MERV_TEST_ROLE="${MERV_TEST_ROLE:-}" \
  MERV_TEST_PROGRESS_TOKEN="${MERV_TEST_PROGRESS_TOKEN:-}" \
  MERV_MAC_REFRESH_PROGRESS="${MERV_MAC_REFRESH_PROGRESS:-0}" \
  MERV_OBS_NO_AUTOSTART="${MERV_TEST_NO_AUTOSTART:-1}" \
  MERV_OBS_SNAPSHOT_CMD="$_rw_root/snapshot_cmd" \
  MERV_OBS_COLLECTION_CMD="$_rw_collection" \
    sh "$_rw_root/functions/post_apply_worker.sh" "$@"
}

run_rc() {
  _rr_expected=$1
  _rr_root=$2
  shift 2
  _rr_actual=0
  run_worker "$_rr_root" "$@" >"$_rr_root/worker.output" 2>&1 ||
    _rr_actual=$?
  if [ "$_rr_actual" -ne "$_rr_expected" ]; then
    cat "$_rr_root/worker.output" >&2
    fail "$_rr_root $* returned $_rr_actual, expected $_rr_expected"
  fi
}

run_manual_refresh() {
  _rmr_root=$1 _rmr_wait=$2 _rmr_delay=$3 _rmr_snapshot_rc=$4
  _rmr_scenario=${5:-manual}
  _rmr_rc=0
  MERV_BASE="$_rmr_root" \
  MERV_TEST_ROOT="$_rmr_root" \
  MERV_TEST_ROLE=main \
  MERV_TEST_SCENARIO="$_rmr_scenario" \
  MERV_TEST_PROGRESS_TOKEN=manual-token \
  MERV_TEST_SNAPSHOT_DELAY="$_rmr_delay" \
  MERV_TEST_SNAPSHOT_RC="$_rmr_snapshot_rc" \
  MERV_OBS_AUTOSTART_WAIT_SEC="$_rmr_wait" \
  MERV_OBS_SNAPSHOT_CMD="$_rmr_root/snapshot_cmd" \
  MERV_OBS_COLLECTION_CMD="$_rmr_root/collection_cmd" \
    sh "$_rmr_root/functions/mac_refresh.sh" >"$_rmr_root/manual.output" 2>&1 || _rmr_rc=$?
  printf '%s\n' "$_rmr_rc" >"$_rmr_root/manual.rc"
}

if [ "${2:-}" = focused ]; then
  setup_case manual-snapshot-success
  _root="$TEST_ROOT/manual-snapshot-success"
  run_manual_refresh "$_root" 5 2 0
  [ "$(cat "$_root/manual.rc")" -eq 0 ] || fail 'manual snapshot success returned failure'
  [ "$(awk '{print $1}' "$_root/initializations")" = "$(printf 'status\nrequest-wait\nrun\nstatus')" ] || \
    fail 'manual refresh did not use one combined coordinator plus its independent worker and status read'
  [ "$(awk '{print $2}' "$_root/initializations" | sort -u | wc -l)" -eq 4 ] || \
    fail 'manual entrypoint, combined coordinator, independent worker, and status did not use separate processes'
  _published_line=$(line_number request-published "$_root/timeline")
  _preflight_line=$(line_number 'progress-update preflight 15' "$_root/timeline")
  [ -n "$_published_line" ] && [ -n "$_preflight_line" ] && \
    [ "$_preflight_line" -gt "$_published_line" ] || \
    fail '15% worker-start progress did not follow successful request publication'
  assert_contains 'MAC Refresh: rebuilding MAC Shield snapshot' "$_root/observation.log"
  _duration=$(sed -n 's/^.*MAC Refresh: MAC Shield snapshot completed (\([0-9][0-9]*\)s).*$/\1/p' \
    "$_root/observation.log")
  case "$_duration" in ''|*[!0-9]*) fail "snapshot elapsed duration was not measured: $_duration" ;; esac
  [ "$_duration" -ge 2 ] || fail "snapshot elapsed duration $_duration did not include the two-second execution"
  _start_line=$(line_number 'MAC Refresh: rebuilding MAC Shield snapshot' "$_root/timeline")
  _exec_line=$(line_number snapshot-action "$_root/timeline")
  [ "$((_exec_line - _start_line))" -eq 1 ] || fail 'snapshot start log was not at its execution boundary'
  _complete_line=$(line_number 'MAC Refresh: MAC Shield snapshot completed' "$_root/timeline")
  _collect_line=$(line_number collection-action "$_root/timeline")
  [ -n "$_complete_line" ] && [ -n "$_collect_line" ] && \
    [ "$_complete_line" -lt "$_collect_line" ] || fail 'snapshot completion log did not precede collection'
  printf '%s\n' 'PASS: manual snapshot logs actual execution and measured elapsed duration'

  setup_case manual-request-failure
  _root="$TEST_ROOT/manual-request-failure"
  run_manual_refresh "$_root" 5 0 0 manual-request-failure
  [ "$(cat "$_root/manual.rc")" -eq 1 ] || fail 'request publication failure returned the wrong status'
  assert_contains 'failed to publish observation generations' "$_root/observation.log"
  assert_not_contains request-published "$_root/timeline"
  assert_not_contains 'progress-update preflight 15' "$_root/timeline"
  [ "$(awk '{print $1}' "$_root/initializations")" = "$(printf 'status\nrequest-wait')" ] || \
    fail 'request failure launched a worker or final status coordinator'
  printf '%s\n' 'PASS: request failure keeps the 15% stage unpublished'

  setup_case manual-snapshot-failure
  _root="$TEST_ROOT/manual-snapshot-failure"
  run_manual_refresh "$_root" 5 0 1
  [ "$(cat "$_root/manual.rc")" -eq 1 ] || fail 'snapshot failure returned the wrong status'
  assert_contains 'MAC Refresh: rebuilding MAC Shield snapshot' "$_root/observation.log"
  assert_not_contains 'MAC Refresh: MAC Shield snapshot completed' "$_root/observation.log"
  assert_contains 'MAC Refresh: deferred/failed (rc=1)' "$_root/observation.log"
  assert_not_contains collection-action "$_root/timeline"
  printf '%s\n' 'PASS: failed snapshot logs its start but no successful completion'

  setup_case manual-snapshot-deferred
  _root="$TEST_ROOT/manual-snapshot-deferred"
  mkdir "$_root/config-locks/mervlan_manager.lock" || fail 'could not install deferral lock'
  run_manual_refresh "$_root" 0 0 0
  [ "$(cat "$_root/manual.rc")" -eq 75 ] || fail 'deferred snapshot returned the wrong status'
  assert_not_contains 'MAC Refresh: rebuilding MAC Shield snapshot' "$_root/observation.log"
  assert_not_contains 'MAC Refresh: MAC Shield snapshot completed' "$_root/observation.log"
  assert_contains 'MAC Refresh: deferred/failed (rc=75)' "$_root/observation.log"
  assert_not_contains snapshot-action "$_root/timeline"
  printf '%s\n' 'PASS: deferred snapshot logs no execution or completion'

  setup_case background-snapshot
  _root="$TEST_ROOT/background-snapshot"
  MERV_MAC_REFRESH_PROGRESS=0 run_rc 0 "$_root" request snapshot
  MERV_MAC_REFRESH_PROGRESS=0 run_rc 0 "$_root" run
  assert_not_contains 'MAC Refresh: rebuilding MAC Shield snapshot' "$_root/observation.log"
  assert_not_contains 'MAC Refresh: MAC Shield snapshot completed' "$_root/observation.log"
  printf '%s\n' 'PASS: background snapshot logging remains unchanged'

  setup_case focused-node
  _root="$TEST_ROOT/focused-node"
  MERV_TEST_ROLE=1 MERV_OBS_CLIENT_ROUTER=192.0.2.11 \
    run_rc 0 "$_root" request-wait 3 collect
  [ "$(awk '{print $1}' "$_root/initializations")" = "$(printf 'request-wait\nrun')" ] || \
    fail 'NODE request-wait did not retain an independent run worker'
  [ "$(awk '{print $2}' "$_root/initializations" | sort -u | wc -l)" -eq 2 ] || \
    fail 'NODE combined request-wait reused one coordinator process'
  assert_contains 'collection:collect_local_clients.sh:192.0.2.11:192.0.2.11:' "$_root/timeline"
  printf '%s\n' 'PASS: NODE combined request-wait behavior is preserved'

  printf '%s\n' 'FOCUSED_OBSERVATION_CASES_OK'
  exit 0
fi

# Use the observation fixture's shell routing and locks with the real MAIN
# snapshot, trust records and collector. Only hardware and remote I/O are fake.
grant_case() (
  scenario=$1 age=$2 max_age=$3 expected_probes=$4 expected_rc=${5:-0}
  setup_case "$scenario"
  root="$TEST_ROOT/$scenario"
  export MERV_BASE="$root" MERV_TEST_ROOT="$root" MERV_TEST_GRANT_AGE="$age"
  export MERV_TEST_SCENARIO="$scenario" MERV_TEST_PUBLIC_KEY="$TEST_ROOT/host.pub"
  export MERV_OBS_TRUST_GATE_MAX_AGE_SEC="$max_age" MERV_OBS_NO_AUTOSTART=1
  unset MERV_OBS_TRUST_GATE_DIGEST MERV_OBS_TRUST_GATE_EPOCH
  sources=$BASE_DIR
  case "$scenario" in original*) sources=${MERV_TEST_PREFLIGHT_BASELINE:?} ;; esac
  for lib in lib_action_lock lib_identity lib_json lib_ssh_trust; do
    ln -s "$BASE_DIR/settings/$lib.sh" "$root/settings/$lib.sh" || fail "link $lib"
  done
  snapshot_sources=$sources
  [ "$scenario" != old-snapshot-producer ] || snapshot_sources=${MERV_TEST_PREFLIGHT_R1:?}
  ln -s "$snapshot_sources/settings/mac_shield_snapshot.sh" "$root/settings/mac_shield_snapshot.sh" || fail snapshot
  sed 's/^merv_ssh_preflight_grant_fresh()/fixture_grant_fresh()/' "$sources/settings/lib_ssh.sh" >"$root/settings/lib_ssh.sh" || fail ssh
  { printf '%s\n' "$WORKER_SHEBANG"; sed '1d' "$sources/functions/post_apply_worker.sh"; } >"$root/functions/post_apply_worker.sh" || fail worker
  cp "$BASE_DIR/functions/collect_clients.sh" "$root/functions/collect_clients.sh" || fail collector
  role=standalone main_wan=none node_wan=none wan_address=none expected_endpoint=192.0.2.1
  case "$scenario" in
    alternate|aimesh-*|standalone-wan-*|recovery-only) wan_address=192.0.2.101 ;;
  esac
  case "$scenario" in
    aimesh-enabled) role=aimesh main_wan=190 expected_endpoint=$wan_address ;;
    aimesh-disabled) role=aimesh node_wan=190 ;;
    standalone-wan-enabled) node_wan=190 expected_endpoint=$wan_address ;;
    standalone-wan-disabled) main_wan=190 ;;
    recovery-only) node_wan=190 ;;
  esac
  cat >"$root/settings/settings.json" <<SETTINGS
{
  "General": {
    "NODE_SSH_PORT": "22",
    "SSH_KEYS_INSTALLED": "1"
  },
  "VLAN": {
    "WAN_Native": {
      "WAN_NATIVE_MAIN": "$main_wan",
      "WAN_NATIVE_NODE1": "$node_wan"
    }
  },
  "Nodes": {
    "NODE1": "192.0.2.1",
    "NODE1_ROLE": "$role",
    "NODE1_WAN_NATIVE_IP": "$wan_address",
    "NODE2": "192.0.2.2",
    "AUTO_NODE1_MAC": "aa:bb:cc:dd:ee:01",
    "AUTO_NODE2_MAC": "aa:bb:cc:dd:ee:02"
  }
}
SETTINGS
  test_port=22
  case "$scenario" in
    port) sed -i 's/"NODE_SSH_PORT": "22"/"NODE_SSH_PORT": "2222"/' "$root/settings/settings.json"
          test_port=2222 ;;
    fleet) sed -i '/"NODE1":/d; /"NODE2":/a\    "NODE1": "192.0.2.1",' "$root/settings/settings.json" ;;
    pin-expiry) export MERV_SSH_TRUST_TTL_SEC=30 ;;
  esac
  printf '%s\n' 10000 >"$root/clock"
  : >"$root/trace"
  cat >>"$root/settings/var_settings.sh" <<'SETUP'
unset LIB_JSON_LOADED
. "$MERV_BASE/settings/lib_json.sh"
export MERV_STATE_ROOT="$MERV_TEST_ROOT/state"
export MERV_SSH_HOSTKEY_PROBE_CMD="$MERV_TEST_ROOT/probe"
export MERV_SSH_BASE_HOME="$MERV_TEST_ROOT/tmp"
export MERV_SSH_RETRIES=1 MERV_MAX_NODES=2
export SSH_KEY="$MERV_TEST_ROOT/id" SSH_PUBKEY="$MERV_TEST_PUBLIC_KEY"
. "$MERV_BASE/settings/lib_ssh.sh"
unset LIB_MAC_SHIELD_SNAPSHOT_LOADED
LIB_ACTION_LOCK_LOADED=1
LIB_NODE_JOBS_LOADED=1
. "$MERV_BASE/settings/mac_shield_snapshot.sh"
MERV_MAC_SNAPSHOT_VERBOSE=0
MERV_MAC_DB_ACTIVE="$MERV_TEST_ROOT/active.db"
MERV_MAC_DB_JFFS="$MERV_TEST_ROOT/jffs.db"
FUNCDIR="$MERV_BASE/functions"
COLLECTDIR="$MERV_TEST_ROOT/clients" OUT_FINAL="$RESULTDIR/client.json"
LOG_chan_cli="$MERV_TEST_ROOT/cli.log"
merv_proc_start_time() { printf '%s\n' 1; }
merv_process_identity_matches() { return 1; }
merv_mac_snapshot_preconditions_ok() { "$MERV_TEST_HOST_DATE" +%s%N >"$MERV_TEST_ROOT/snapshot-start"; }
merv_mac_node_operation_lock_enter() { :; }
merv_mac_node_operation_lock_leave() { :; }
_merv_ping_ok() { [ "$MERV_TEST_SCENARIO:$1" != recovery-only:192.0.2.101 ]; }
nvram() { printf '%s\n' 192.0.2.254; }
date() {
  if [ "${1:-}" = +%s ]; then cat "$MERV_TEST_ROOT/clock"; else "$MERV_TEST_HOST_DATE" "$@"; fi
}
merv_ssh_preflight_grant_fresh() {
  case "$0" in */collect_clients.sh) ;; *) fixture_grant_fresh; return $? ;; esac
  start_ns=$("$MERV_TEST_HOST_DATE" +%s%N)
  printf '%s\n' "$start_ns" >"$MERV_TEST_ROOT/collection-start"
  fixture_grant_fresh; grant_rc=$?
  end_ns=$("$MERV_TEST_HOST_DATE" +%s%N)
  epoch=${MERV_OBS_TRUST_GATE_EPOCH:-$(date +%s)}
  printf 'grant age=%s had_epoch=%s rc=%s ms=%s\n' "$(( $(date +%s) - epoch ))" "${MERV_OBS_TRUST_GATE_EPOCH:+yes}" \
    "$grant_rc" "$(( (end_ns - start_ns) / 1000000 ))" >>"$MERV_TEST_ROOT/trace"
  return "$grant_rc"
}
merv_mac_build_snapshot() {
  end_ns=$("$MERV_TEST_HOST_DATE" +%s%N)
  printf 'snapshot-admission ms=%s\n' "$(( (end_ns - $(cat "$MERV_TEST_ROOT/snapshot-start")) / 1000000 ))" >>"$MERV_TEST_ROOT/trace"
  printf '%s\n' "$((10000 + MERV_TEST_GRANT_AGE))" >"$MERV_TEST_ROOT/clock"
  case "$MERV_TEST_SCENARIO" in
    config) sed -i 's/aa:bb:cc:dd:ee:01/aa:bb:cc:dd:ee:09/' "$SETTINGS_FILE" ;;
    revoke) sed -i '3d' "$MERV_SSH_TRUST_FILE" ;;
    defer) mkdir "$MERV_OBSERVATION_CONFIG_LOCKDIR/vlan_event.lock" ;;
    newer-generation) sed -i 's/^collection_requested_generation=1$/collection_requested_generation=2/' "$MERV_OBSERVATION_ROOT/request.state" ;;
  esac
  : >"$1"
  printf '0\n'
}
merv_ssh_client_run() {
  [ "$3" = -i ] && [ "$4" = "$SSH_KEY" ] && [ -s "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts" ] || return 1
  if [ "$MERV_TEST_SCENARIO:${5#*@}" = recovery-only:192.0.2.101 ]; then
    printf 'Connection refused\n' >&2
    return 1
  fi
  printf 'authenticated-command\n' >>"$MERV_TEST_ROOT/trace"
  printf 'authenticated-endpoint %s\n' "${5#*@}" >>"$MERV_TEST_ROOT/trace"
  case "$MERV_TEST_SCENARIO" in
    auth-fail) printf 'Permission denied\n' >&2; return 1 ;;
    hostkey-fail) printf 'Host key mismatch\n' >&2; return 1 ;;
  esac
  printf '{"router":"%s","vlans":[]}\n' "${5#*@}"
}
mnj_pool_run() {
  while read -r slot addr; do
    work="$1/node_$slot"
    mkdir -p "$work" || return 1
    case "$0" in
      */collect_clients.sh) MERV_NODE_JOB_DIR="$work" "$6" "$slot" "$addr" || return 1 ;;
      *) : >"$work/payload" ;;
    esac
  done <"$5"
}
mnj_result_validate() { MNJ_RESULT_STATE=ok; }
SETUP
  cat >"$root/probe" <<'PROBE'
#!/bin/sh
printf 'probe %s %s\n' "$2" "$3" >>"$MERV_TEST_ROOT/trace"
case "$MERV_TEST_SCENARIO:$2" in
  snapshot-fail:*|partial-snapshot:192.0.2.2) exit 12 ;;
  recovery-only:192.0.2.101) exit 10 ;;
esac
awk '{printf "%s\t%s\n",$1,$2}' "$MERV_TEST_PUBLIC_KEY"
PROBE
  cat >"$root/functions/collect_local_clients.sh" <<'LOCAL'
now_ns=$("$MERV_TEST_HOST_DATE" +%s%N)
start_ns=$(cat "$MERV_TEST_ROOT/collection-start")
printf 'collection-admission ms=%s\n' "$(( (now_ns - start_ns) / 1000000 ))" >>"$MERV_TEST_ROOT/trace"
printf '{"router":"Main Router","vlans":[]}\n' >"$1"
LOCAL
  chmod 700 "$root/probe" || fail probe
  : >"$root/id"
  trust_dir="$root/state/ssh_trust"
  if [ -f "$TEST_ROOT/pins-$test_port" ]; then
    mkdir -p "$trust_dir/staging" && cp "$TEST_ROOT/pins-$test_port" "$trust_dir/known_hosts.v1" || fail 'copy trust fixture'
  else
    sh -c '
      . "$MERV_BASE/settings/var_settings.sh"
      key=$(cut -d " " -f 2 "$SSH_PUBKEY") || exit 1
      fp=$(ssh-keygen -lf "$SSH_PUBKEY" | cut -d " " -f 2) || exit 1
      for slot in 1 2; do
        stage=$(merv_ssh_trust_stage_record "$slot" "aa:bb:cc:dd:ee:0$slot" "192.0.2.$slot" "$1" ssh-ed25519 "$key" "$fp") || exit 1
        merv_ssh_trust_publish_stage "$stage" || exit 1
      done
    ' sh "$test_port" >"$root/seed.log" 2>&1 || { cat "$root/seed.log"; fail 'seed trust'; }
    cp "$trust_dir/known_hosts.v1" "$TEST_ROOT/pins-$test_port" || fail 'save trust fixture'
  fi
  case "$scenario" in
    inherited)
      MERV_OBS_TRUST_GATE_DIGEST=$(sh -c '. "$MERV_BASE/settings/var_settings.sh"; merv_node_list_digest') || fail 'legacy grant'
      export MERV_OBS_TRUST_GATE_DIGEST MERV_OBS_TRUST_GATE_EPOCH=10000 ;;
    old-snapshot-grant)
      digest=$(sh -c '. "$MERV_BASE/settings/var_settings.sh"; merv_ssh_snapshot_preferred_digest') || fail 'snapshot grant digest'
      export MERV_OBS_TRUST_GATE_DIGEST="snapshot:${digest#*:}" MERV_OBS_TRUST_GATE_EPOCH=10000 ;;
  esac

  worker="$root/functions/post_apply_worker.sh"
  rc=0
  case "$scenario" in
    standalone-snapshot) sh "$worker" request snapshot >"$root/run.log" 2>&1 && sh "$worker" run >>"$root/run.log" 2>&1 || rc=$? ;;
    standalone-collection|old-snapshot-grant) sh "$root/functions/collect_clients.sh" >"$root/run.log" 2>&1 || rc=$? ;;
    *)
      sh "$worker" request snapshot collect >"$root/run.log" 2>&1 || fail request
      sh "$worker" run >>"$root/run.log" 2>&1 || rc=$?
      if [ "$scenario" = defer ]; then
        [ "$rc" -eq 75 ] && [ "$(grep -c '^probe ' "$root/trace")" -eq 2 ] || fail 'snapshot did not defer collection'
        rmdir "$root/config-locks/vlan_event.lock" || fail 'release config blocker'
        rc=0
        sh "$worker" run >>"$root/run.log" 2>&1 || rc=$?
      fi
      ;;
  esac
  probes=$(grep -c '^probe ' "$root/trace")
  if [ "$rc" -ne "$expected_rc" ] || [ "$probes" -ne "$expected_probes" ]; then
    cat "$root/run.log" "$root/timeline" "$root/trace" >&2
    fail "$scenario returned $rc with $probes probes, expected $expected_rc and $expected_probes"
  fi
  case "$scenario" in
    standalone-snapshot|snapshot-fail|partial-snapshot|config|revoke|port|pin-expiry) ;;
    auth-fail|hostkey-fail)
      [ "$(grep -c '^authenticated-command$' "$root/trace")" -ge 1 ] || fail 'missing independent SSH failure'
      assert_contains 'grant age=15 had_epoch=yes rc=0' "$root/trace"
      [ ! -e "$root/results/client.json" ] || fail 'published failed inventory'
      ;;
    *) [ "$(grep -c '^authenticated-command$' "$root/trace")" -eq 2 ] &&
       [ -s "$root/results/client.json" ] || fail 'missing authenticated inventory' ;;
  esac
  case "$scenario" in
    alternate|aimesh-*|standalone-wan-*)
      [ "$(grep '^probe ' "$root/trace" | head -n 1)" = "probe $expected_endpoint 22" ] || fail 'incorrect preferred probe'
      assert_contains 'grant age=15 had_epoch=yes rc=0' "$root/trace"
      grep -Fqx "authenticated-endpoint $expected_endpoint" "$root/trace" || fail 'incorrect authenticated endpoint' ;;
    recovery-only)
      order=$(sed -n 's/^probe \([^ ]*\) 22$/\1/p' "$root/trace" | paste -sd ',' -)
      [ "$order" = '192.0.2.101,192.0.2.1,192.0.2.2,192.0.2.101,192.0.2.1,192.0.2.2' ] || fail 'incorrect recovery order'
      assert_contains 'grant age=0 had_epoch= rc=1' "$root/trace"
      grep -Fqx 'authenticated-endpoint 192.0.2.1' "$root/trace" || fail 'recovery SSH did not reach ASUS endpoint' ;;
    old-snapshot-grant) assert_contains 'grant age=0 had_epoch=yes rc=1' "$root/trace" ;;
    old-snapshot-producer) assert_contains 'grant age=0 had_epoch= rc=1' "$root/trace" ;;
  esac
  [ ! -e "$root/observation/worker.lock" ] || fail 'retained worker lock'
  if [ "$scenario" != standalone-collection ] && [ "$scenario" != old-snapshot-grant ]; then
    state="$root/observation/request.state"
    case "$scenario" in
      snapshot-fail|partial-snapshot) assert_contains 'snapshot_completed_generation=0' "$state" ;;
      *) assert_contains 'snapshot_completed_generation=1' "$state" ;;
    esac
    if [ "$expected_rc" -ne 0 ] || [ "$scenario" = standalone-snapshot ]; then
      assert_contains 'collection_completed_generation=0' "$state"
    elif [ "$scenario" = newer-generation ]; then
      assert_contains 'collection_completed_generation=2' "$state"
    else
      assert_contains 'collection_completed_generation=1' "$state"
    fi
  fi
  printf 'PASS %s probes=%s rc=%s %s\n' "$scenario" "$probes" "$rc" \
    "$(grep -E '^(snapshot-admission|grant|collection-admission) ' "$root/trace" | paste -sd ' ' -)"
)

if [ "${2:-}" = grants ] || [ "${2:-}" = grant-policy ]; then
  MERV_TEST_HOST_DATE=$(/bin/sh -c 'command -v date') || exit 1
  case "$("$MERV_TEST_HOST_DATE" +%s%N)" in ''|*[!0-9]*) fail 'host date requires nanosecond formatting' ;; esac
  export MERV_TEST_HOST_DATE
  ssh-keygen -q -t ed25519 -N '' -f "$TEST_ROOT/host" || exit 1
  if [ "$2" = grant-policy ]; then
    grant_case scoped-limit 120 '' 2 &&
    grant_case scoped-expiry 121 '' 4 &&
    grant_case explicit-limit 31 30 4 &&
    grant_case inherited 45 '' 2 || exit 1
    printf '%s\n' 'SNAPSHOT_COLLECTION_GRANT_POLICY_OK'
    exit 0
  fi
  if [ -n "${MERV_TEST_PREFLIGHT_BASELINE:-}" ]; then grant_case original 15 '' 4 || exit 1; fi
  if [ -n "${MERV_TEST_PREFLIGHT_R1:-}" ]; then grant_case old-snapshot-producer 15 '' 4 || exit 1; fi
  grant_case fresh 15 '' 2 &&
  grant_case alternate 15 '' 2 &&
  grant_case aimesh-enabled 15 '' 2 &&
  grant_case aimesh-disabled 15 '' 2 &&
  grant_case standalone-wan-enabled 15 '' 2 &&
  grant_case standalone-wan-disabled 15 '' 2 &&
  grant_case recovery-only 15 '' 6 &&
  grant_case old-snapshot-grant 0 '' 2 &&
  grant_case limit30 30 30 2 &&
  grant_case expired30 31 30 4 &&
  grant_case fresh120 45 120 2 &&
  grant_case limit120 120 120 2 &&
  grant_case expired120 121 120 4 &&
  grant_case invalidmax 45 300 4 &&
  grant_case standalone-snapshot 0 '' 2 &&
  grant_case standalone-collection 0 '' 2 &&
  grant_case config 15 '' 3 1 &&
  grant_case revoke 15 '' 3 1 &&
  grant_case pin-expiry 31 120 3 1 &&
  grant_case port 15 '' 3 1 &&
  grant_case fleet 15 '' 4 &&
  grant_case defer 15 '' 4 &&
  grant_case newer-generation 15 '' 4 &&
  grant_case inherited 45 '' 2 &&
  grant_case auth-fail 15 '' 2 1 &&
  grant_case hostkey-fail 15 '' 2 1 &&
  grant_case snapshot-fail 15 '' 1 1 &&
  grant_case partial-snapshot 15 '' 2 1 || exit 1
  printf '%s\n' 'SNAPSHOT_COLLECTION_PREFLIGHT_CONTRACT_OK'
  exit 0
fi

# Case 1: manager lock blocks both pending operations.
setup_case vlan-manager
_root="$TEST_ROOT/vlan-manager"
run_worker "$_root" request snapshot collect >/dev/null 2>&1 ||
  fail 'manager fixture request failed'
mkdir -p "$_root/config-locks/mervlan_manager.lock" || fail 'manager lock fixture failed'
run_rc 75 "$_root" run
assert_contains \
  'Observation: queued: MAC snapshot + client collection pending; blocked by VLAN manager' \
  "$_root/observation.log"
assert_not_contains 'configuration mutation active; generations remain pending' \
  "$_root/observation.log"
printf '%s\n' 'PASS: VLAN manager blocker diagnostic and rc=75'

# Case 2: event lock blocks only a pending collection.
setup_case vlan-event
_root="$TEST_ROOT/vlan-event"
run_worker "$_root" request collect >/dev/null 2>&1 ||
  fail 'event fixture request failed'
mkdir -p "$_root/config-locks/vlan_event.lock" || fail 'event lock fixture failed'
run_rc 75 "$_root" run
assert_contains \
  'Observation: queued: client collection pending; blocked by VLAN event' \
  "$_root/observation.log"
printf '%s\n' 'PASS: VLAN event blocker diagnostic and rc=75'

# Case 3: a ready mutating DHCP owner is reported with its existing owner type.
setup_case dhcp-mutating
_root="$TEST_ROOT/dhcp-mutating"
mkdir -p "$_root/dhcp/owners/manager-owner" || fail 'mutating owner fixture failed'
printf '%s\n' 1 >"$_root/dhcp/owners/manager-owner/ready"
printf '%s\n' manager >"$_root/dhcp/owners/manager-owner/owner_type"
printf '%s\n' mutating >"$_root/dhcp/owners/manager-owner/phase"
run_worker "$_root" request snapshot >/dev/null 2>&1 ||
  fail 'mutating owner request failed'
run_rc 75 "$_root" run
assert_contains \
  'Observation: queued: MAC snapshot pending; blocked by DHCP owner: manager (mutating)' \
  "$_root/observation.log"
printf '%s\n' 'PASS: DHCP mutating owner diagnostic'

# Case 4: a ready handoff owner remains a blocker and is named compactly.
setup_case dhcp-handoff
_root="$TEST_ROOT/dhcp-handoff"
mkdir -p "$_root/dhcp/owners/manager-owner" || fail 'handoff owner fixture failed'
printf '%s\n' 1 >"$_root/dhcp/owners/manager-owner/ready"
printf '%s\n' manager >"$_root/dhcp/owners/manager-owner/owner_type"
printf '%s\n' handoff_wait >"$_root/dhcp/owners/manager-owner/phase"
run_worker "$_root" request snapshot collect >/dev/null 2>&1 ||
  fail 'handoff owner request failed'
run_rc 75 "$_root" run
assert_contains \
  'blocked by DHCP owner: manager (handoff_wait)' "$_root/observation.log"
printf '%s\n' 'PASS: DHCP handoff owner diagnostic'

# Case 5: a deferred run retries after the blocker clears and logs resume
# before either fixture action starts.
setup_case resume
_root="$TEST_ROOT/resume"
run_worker "$_root" request snapshot collect >/dev/null 2>&1 ||
  fail 'resume fixture request failed'
mkdir -p "$_root/config-locks/mervlan_manager.lock" || fail 'resume lock fixture failed'
MERV_TEST_SLEEP_SCENARIO=clear-blocker-after-defer
run_rc 0 "$_root" run-wait 3
unset MERV_TEST_SLEEP_SCENARIO
assert_contains \
  'Observation: queued: MAC snapshot + client collection pending; blocked by VLAN manager' \
  "$_root/timeline"
assert_contains 'Observation: blocker cleared; resuming queued work' "$_root/timeline"
_resume_count=$(grep -F -c 'Observation: blocker cleared; resuming queued work' \
  "$_root/observation.log")
[ "$_resume_count" -eq 1 ] || fail "resume log count=$_resume_count"
_queued_line=$(line_number \
  'Observation: queued: MAC snapshot + client collection pending; blocked by VLAN manager' \
  "$_root/timeline")
_resume_line=$(line_number 'Observation: blocker cleared; resuming queued work' "$_root/timeline")
_snapshot_line=$(line_number snapshot-action "$_root/timeline")
_collection_line=$(line_number collection-action "$_root/timeline")
[ -n "$_queued_line" ] && [ -n "$_resume_line" ] &&
  [ -n "$_snapshot_line" ] && [ -n "$_collection_line" ] ||
  fail 'resume ordering markers are incomplete'
[ "$_queued_line" -lt "$_resume_line" ] &&
  [ "$_resume_line" -lt "$_snapshot_line" ] &&
  [ "$_snapshot_line" -lt "$_collection_line" ] ||
  fail 'resume log did not precede queued fixture work'
printf '%s\n' 'PASS: resume diagnostic is emitted once before queued work'

# Case 6: repeated defer attempts may repeat the queued line but never claim
# that the blocker cleared.
setup_case still-blocked
_root="$TEST_ROOT/still-blocked"
run_worker "$_root" request snapshot >/dev/null 2>&1 ||
  fail 'still-blocked fixture request failed'
mkdir -p "$_root/config-locks/mervlan_manager.lock" || fail 'still-blocked lock fixture failed'
MERV_TEST_SLEEP_SCENARIO=none
run_rc 75 "$_root" run-wait 2
unset MERV_TEST_SLEEP_SCENARIO
_queued_count=$(grep -F -c 'Observation: queued: MAC snapshot pending; blocked by VLAN manager' \
  "$_root/observation.log")
[ "$_queued_count" -ge 2 ] || fail "expected repeated queued logs, count=$_queued_count"
assert_not_contains 'Observation: blocker cleared; resuming queued work' \
  "$_root/observation.log"
printf '%s\n' 'PASS: still-blocked retries repeat queued diagnostics without resume'

# Case 7: if another worker completes the target before retry ownership, the
# retry exits without claiming that it resumed work.
setup_case no-remaining-work
_root="$TEST_ROOT/no-remaining-work"
run_worker "$_root" request snapshot >/dev/null 2>&1 ||
  fail 'no-work fixture request failed'
mkdir -p "$_root/config-locks/mervlan_manager.lock" || fail 'no-work lock fixture failed'
MERV_TEST_SLEEP_SCENARIO=complete-before-retry
run_rc 0 "$_root" run-wait 3
unset MERV_TEST_SLEEP_SCENARIO
assert_contains 'Observation: queued: MAC snapshot pending; blocked by VLAN manager' \
  "$_root/observation.log"
assert_not_contains 'Observation: blocker cleared; resuming queued work' \
  "$_root/observation.log"
assert_not_contains snapshot-action "$_root/timeline"
printf '%s\n' 'PASS: no remaining work does not emit resume diagnostic'

# Case 8: the actual cron branch, EXIT cleanup, and observation commands run
# together. Hardware probes and the slow pruning call are fixture functions.
setup_case delayed-cron-prune
_root="$TEST_ROOT/delayed-cron-prune"
_heal="$BASE_DIR/functions/heal_event.sh"
cat >>"$_root/settings/var_settings.sh" <<'EOF'
unset LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED
. "$MERV_TEST_SOURCE/settings/lib_identity.sh"
. "$MERV_TEST_SOURCE/settings/lib_owner_lock.sh"
MERV_OBSERVATION_CONFIG_LOCKDIR="$LOCKDIR"
merv_lock_state() {
  case "$(merv_owner_lock_state "$1")" in
    live) printf '%s\n' active ;;
    absent) printf '%s\n' idle ;;
    *) printf '%s\n' unknown ;;
  esac
}
EOF
cat >"$_root/cron.sh" <<'EOF'
. "$MERV_BASE/settings/var_settings.sh"
EVENT=cron
LOCK="$LOCKDIR/vlan_event.lock"
HEAL_DHCP_TOKEN=""
HEAL_IFACE_VID_CACHE_ENABLED=0
ebtables() { :; }
restore_merv_qt_shield() { info qt-restore; }
restore_merv_mac_shield() { info mac-restore; }
check_vlan_config_fast() { info fast-check; }
log_health_if_needed() { :; }
json_get_flag() { printf '%s\n' "$2"; }
merv_mac_build_expected_iface_vid() { :; }
check_wl_iface_placements() { info placement-check; }
merv_nvram_inventory_invalidate() { rm -f "$MERV_TEST_ROOT/heal-cache"; info exit-cache-cleanup; }
fixture_ms() { awk '{printf "%.0f\n", $1 * 1000}' /proc/uptime; }
rmdir() {
  command rmdir "$@" || return $?
  if [ "$1" = "$LOCK" ]; then
    fixture_ms >"$MERV_TEST_ROOT/lock.end"
  fi
}
merv_nvram_inventory_prune_stale() {
  [ ! -d "$LOCK" ] || info prune-held-event-lock
  fixture_ms >"$MERV_TEST_ROOT/prune.start"
  info prune-start
  command sleep "$MERV_TEST_PRUNE_DELAY"
  fixture_ms >"$MERV_TEST_ROOT/prune.end"
  info prune-end
}
merv_owner_lock_acquire "$LOCK" 180 0 vlan_event || exit 1
fixture_ms >"$MERV_TEST_ROOT/lock.start"
HEAL_LOCK_ACQUIRED=1
HEAL_LOCK_NONCE="$MERV_LOCK_NONCE"
trap heal_cleanup_on_exit EXIT
: >"$MERV_TEST_ROOT/heal-cache"
EOF
sed -n '/^# BEGIN MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT/,/^# END MERVLAN_HEAL_EXIT_CLEANUP_CONTRACT/p;
        /^if \[ "$EVENT" = "cron" \]; then$/,/^fi$/p' "$_heal" >>"$_root/cron.sh"
export MERV_TEST_SOURCE="$BASE_DIR"
run_worker "$_root" request snapshot snapshot >/dev/null || fail 'unable to queue earlier snapshots'
for _generation in 3 4; do
  _delay=0
  [ "$_generation" -ne 3 ] || _delay=3
  MERV_BASE="$_root" MERV_TEST_ROOT="$_root" MERV_TEST_PRUNE_DELAY="$_delay" \
    MERV_OBS_SNAPSHOT_CMD="$_root/snapshot_cmd" \
    sh "$_root/cron.sh" || fail 'production cron did not exit successfully'
  [ ! -d "$_root/locks/vlan_event.lock" ] || fail 'Heal left its event lock behind'
  [ ! -e "$_root/heal-cache" ] || fail 'Heal skipped exit cache cleanup'
  if [ "$_generation" -eq 3 ]; then
    _lock_start=$(cat "$_root/lock.start")
    _lock_end=$(cat "$_root/lock.end")
    _prune_start=$(cat "$_root/prune.start")
    _prune_end=$(cat "$_root/prune.end")
    printf 'TIMING: event ownership=%sms prune=%sms release-to-prune=%sms\n' \
      "$((_lock_end - _lock_start))" "$((_prune_end - _prune_start))" \
      "$((_prune_start - _lock_end))"
    [ "$((_prune_end - _prune_start))" -gt 1000 ] || fail 'pruning delay did not exceed one second'
  fi
  _attempts=0
  while :; do
    _status=$(run_worker "$_root" status) || fail 'unable to read observation status'
    if printf '%s\n' "$_status" | grep -Fxq "snapshot requested=$_generation completed=$_generation pending=0" &&
       printf '%s\n' "$_status" | grep -Fxq 'worker=idle'; then
      break
    fi
    _attempts=$((_attempts + 1))
    if [ "$_attempts" -ge 20 ]; then
      cat "$_root/timeline" >&2
      fail "cron snapshot generation $_generation did not settle"
    fi
    sleep 0.1
  done
  if [ "$_generation" -eq 3 ]; then
    _prune_line=$(line_number prune-start "$_root/timeline")
    for _check in qt-restore mac-restore fast-check placement-check exit-cache-cleanup; do
      [ "$(line_number "$_check" "$_root/timeline")" -lt "$_prune_line" ] ||
        fail "$_check did not precede pruning"
    done
    assert_not_contains prune-held-event-lock "$_root/timeline"
    printf '%s\n' 'PASS: delayed pruning ran after event lock release'
  fi
done
[ "$(grep -Fxc snapshot-action "$_root/timeline")" -eq 2 ] || fail 'cron did not coalesce earlier snapshot requests'
run_worker "$_root" status | grep -Fxq 'collection requested=0 completed=0 pending=0' ||
  fail 'cron requested client collection'
printf '%s\n' 'PASS: repeated cron dispatch settled all snapshot generations with two snapshot calls'

exercise_request_wait() (
  scenario=$1 mode=$2
  setup_case "$scenario-$mode"
  root="$TEST_ROOT/$scenario-$mode"
  wait_sec=3 request_rc=0 terminal_rc=0 completed=1 requested=1
  set -- collect
  case "$scenario" in
    healthy-node)
      export MERV_TEST_ROLE=1 MERV_OBS_CLIENT_ROUTER=192.0.2.11
      ;;
    healthy-main)
      export MERV_TEST_ROLE=main MERV_TEST_PROGRESS_TOKEN=fixture
      export MERV_OBS_TRUST_GATE_EPOCH=123 MERV_OBS_TRUST_GATE_DIGEST=cksum:9.9
      printf '#!/bin/sh\nprintf "trust-probe\\n" >>"$MERV_TEST_ROOT/timeline"\n' \
        >"$root/functions/ssh_trust_action.sh" || fail 'cannot install trust probe fixture'
      ;;
    pending)
      run_rc 0 "$root" request snapshot collect
      set -- snapshot-reset snapshot collect
      completed=2 requested=2
      ;;
    fresh-target)
      : >"$root/worker-busy"
      completed=2 requested=2
      ;;
    retry|expiry)
      mkdir "$root/config-locks/mervlan_manager.lock" || fail 'cannot install configuration blocker'
      if [ "$scenario" = retry ]; then
        MERV_TEST_SLEEP_SCENARIO=clear-blocker-after-defer
      else
        wait_sec=2 terminal_rc=75 completed=0
      fi
      ;;
    publish-failure) request_rc=2 terminal_rc=2 requested=0 completed=0 ;;
    collection-failure) terminal_rc=1 completed=0 ;;
    maintenance-before-request)
      : >"$root/update-active"
      request_rc=75 terminal_rc=75 requested=0 completed=0
      ;;
    maintenance-after-request) terminal_rc=75 completed=0 ;;
    TERM) terminal_rc=143 completed=0 ;;
    INT) terminal_rc=130 completed=0 ;;
  esac
  MERV_TEST_SCENARIO=$scenario
  : >"$root/initializations"
  : >"$root/timeline"
  if [ "$mode" = split ]; then
    run_rc "$request_rc" "$root" request "$@"
    [ "$request_rc" != 0 ] || run_rc "$terminal_rc" "$root" run-wait "$wait_sec"
  else
    MERV_TEST_NO_AUTOSTART=0 run_rc "$terminal_rc" "$root" request-wait "$wait_sec" "$@"
  fi
  [ ! -d "$root/observation/request.lock" ] && [ ! -d "$root/observation/worker.lock" ] ||
    fail "$scenario $mode retained lock ownership"
  if [ "$requested" = 0 ]; then
    [ ! -e "$root/observation/request.state" ] || fail "$scenario $mode published a request"
    [ "$(wc -l <"$root/initializations")" -eq 1 ] || fail "$scenario $mode launched a wait or worker"
  else
    assert_contains "collection_requested_generation=$requested" "$root/observation/request.state"
    assert_contains "collection_completed_generation=$completed" "$root/observation/request.state"
  fi
  case "$scenario" in
    healthy-node|healthy-main)
      if [ "$mode" = split ]; then
        expected=$(printf 'request\nrun-wait\nrun')
      else
        expected=$(printf 'request-wait\nrun')
      fi
      [ "$(awk '{print $1}' "$root/initializations")" = "$expected" ] &&
        [ "$(awk '{print $2}' "$root/initializations" | sort -u | wc -l)" -eq "$(wc -l <"$root/initializations")" ] ||
        fail "$scenario $mode did not initialize the expected distinct coordinator processes"
      if [ "$scenario" = healthy-main ]; then
        assert_contains trust-probe "$root/timeline"
        assert_contains 'collection:collect_clients.sh:::cksum:9.9' "$root/timeline"
      else
        assert_contains 'collection:collect_local_clients.sh:192.0.2.11:192.0.2.11:' "$root/timeline"
      fi
      ;;
    pending)
      [ "$(grep -Fxc snapshot-action "$root/timeline")" -eq 1 ] &&
        [ "$(grep -Fxc collection-action "$root/timeline")" -eq 1 ] &&
        [ "$(line_number snapshot-action "$root/timeline")" -lt "$(line_number collection-action "$root/timeline")" ] &&
        [ ! -e "$root/observation/snapshot.reset.generation" ] || fail "$mode did not coalesce snapshot and collection"
      assert_contains 'snapshot-reset=1' "$root/timeline"
      assert_contains 'snapshot_completed_generation=3' "$root/observation/request.state"
      ;;
    fresh-target|retry|expiry)
      [ "$(grep -c '^run ' "$root/initializations")" -ge 2 ] || fail "$scenario $mode did not retry"
      if [ "$scenario" = expiry ]; then
        assert_contains 'blocked by VLAN manager' "$root/timeline"
        assert_not_contains collection-action "$root/timeline"
      fi
      ;;
    collection-failure)
      set -- "$root/observation/faults/collection-1-"*
      [ "$#" -eq 1 ] && [ -f "$1" ] || fail "$mode did not record the collection fault"
      ;;
    maintenance-after-request)
      assert_contains 'Update maintenance is active' "$root/worker.output"
      assert_not_contains 'run ' "$root/initializations"
      ;;
  esac
)

for _scenario in healthy-node healthy-main pending fresh-target retry expiry publish-failure \
  collection-failure maintenance-before-request maintenance-after-request TERM INT; do
  exercise_request_wait "$_scenario" split && exercise_request_wait "$_scenario" combined || exit 1
  _split_state="$TEST_ROOT/$_scenario-split/observation/request.state"
  _combined_state="$TEST_ROOT/$_scenario-combined/observation/request.state"
  if [ -e "$_split_state" ] || [ -e "$_combined_state" ]; then
    cmp -s "$_split_state" "$_combined_state" || fail "$_scenario diverged from split observation state"
  fi
  if [ "$_scenario" != expiry ]; then
    cmp -s "$TEST_ROOT/$_scenario-split/timeline" "$TEST_ROOT/$_scenario-combined/timeline" ||
      fail "$_scenario diverged from split execution order"
  fi
  printf 'PASS: request-wait matches split for %s\n' "$_scenario"
done
printf '%s\n' 'PASS: healthy MAIN and NODE each initialize 3 split processes versus 2 combined'

setup_case invalid-request-wait
_root="$TEST_ROOT/invalid-request-wait"
run_rc 1 "$_root" request
run_rc 1 "$_root" request collect bogus
run_rc 2 "$_root" request-wait
for _bad_wait in '' -1 08 1s 2147483648; do
  run_rc 2 "$_root" request-wait "$_bad_wait" collect
done
run_rc 1 "$_root" request-wait 1
run_rc 1 "$_root" request-wait 1 collect bogus
[ ! -e "$_root/observation/request.state" ] || fail 'invalid arguments published a generation'
assert_not_contains 'run ' "$_root/initializations"
printf '%s\n' 'PASS: invalid request-wait arguments stop before publication or worker launch'

printf '%s\n' 'OBSERVATION_BLOCKER_LOGGING_CONTRACT_OK'

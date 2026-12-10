#!/bin/sh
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

  cat >"$_sc_root/settings/var_settings.sh" <<'EOF'
VAR_SETTINGS_LOADED=1
LOG_SETTINGS_LOADED=1
LIB_JSON_LOADED=1
LIB_ACTION_ACK_LOADED=1
LIB_IDENTITY_LOADED=1
LIB_OWNER_LOCK_LOADED=1
LIB_MERVQT_LOADED=1
LIB_UPDATE_STATE_LOADED=1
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

info() {
  if [ "${1:-}" = '-c' ]; then
    shift 2
  fi
  printf '[INFO] %s\n' "$*" >>"$MERV_TEST_ROOT/observation.log"
  printf '%s\n' "$*" >>"$MERV_TEST_ROOT/timeline"
}
warn() { :; }
error() { :; }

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

merv_owner_lock_acquire() {
  _mola_lock=$1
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
exit 0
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
  MERV_TEST_ROLE="${MERV_TEST_ROLE:-}" \
  MERV_TEST_PROGRESS_TOKEN="${MERV_TEST_PROGRESS_TOKEN:-}" \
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

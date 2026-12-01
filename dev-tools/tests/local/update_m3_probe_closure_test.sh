#!/bin/sh
# Real child shell and audited sources, with no network client or router.
set -eu
if [ "${1:-}" != --private-fixture ]; then
  repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
  root=/tmp/mervlan-m3-probe-test.$$
  private=/tmp/mervlan-update-controller.$$.123456789
  (umask 077; mkdir "$root" && mkdir "$private") || exit 1
  cp "$0" "$root/entry.sh"
  cp "$root/entry.sh" "$private/controller.sh"
  case "$(readlink "/proc/$$/exe")" in
    *busybox*) exec busybox sh "$private/controller.sh" --private-fixture "$root" "$repo" "$private" busybox ;;
    *) exec dash "$private/controller.sh" --private-fixture "$root" "$repo" "$private" dash ;;
  esac
fi
root=$2 repo=$3 _update_private_dir=$4 shell_kind=$5
_update_private_source=$root/entry.sh
_update_private_handoff=1
trap 'rm -rf "$root" "$_update_private_dir"' EXIT HUP INT TERM
# Reconstruct the exact original used by the private controller.
frozen=$root/frozen-b0
b0=$repo/dev-tools/tests/local/fixtures/b0
mkdir "$frozen"
git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 | tar -xf - -C "$frozen"
(cd "$frozen" && /usr/bin/patch -s -p1 <"$b0/source.patch" &&
  /usr/bin/sha256sum -c "$b0/SHA256SUMS" >/dev/null)
mkdir -p "$root/addon/settings" "$root/addon/functions" "$root/addon/.ssh" "$root/tmp"
for f in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh lib_node_jobs.sh mac_shield_snapshot.sh; do
  cp "$frozen/settings/$f" "$root/addon/settings/$f"
done
cp "$frozen/functions/ssh_hostkey_probe.sh" "$root/addon/functions/ssh_hostkey_probe.sh"
chmod 700 "$root/addon/functions/ssh_hostkey_probe.sh"
cp "$repo/settings/settings.json" "$root/addon/settings/settings.json"
: > "$root/addon/.ssh/vlan_manager"
sed -n '/^# BEGIN M3 PARENT INITIALIZATION$/,/^# END M3 PARENT INITIALIZATION$/p' "$repo/functions/update_mervlan.sh" > "$root/helpers"
sed -n '/^# BEGIN M3 PARENT LATE LIBRARIES$/,/^# END M3 PARENT LATE LIBRARIES$/p' "$repo/functions/update_mervlan.sh" >> "$root/helpers"
sed -n '/^# BEGIN M3 PRIVATE SSH PROBE$/,/^# END M3 PRIVATE SSH PROBE$/p' "$repo/functions/update_mervlan.sh" >> "$root/helpers"
sed -n '/^update_preflight_nodes_with_retry() {/,/^}$/p' "$repo/functions/update_mervlan.sh" >> "$root/helpers"
MERV_BASE=$root/addon TMP_DIR=$root/tmp TMP_BASE=$root/tmp/updates.$$ MERV_STATE_ROOT=$root/live-state
export MERV_BASE MERV_STATE_ROOT
(umask 077; mkdir "$TMP_BASE")
. "$root/helpers"
fail() { echo "FAIL: $*" >&2; exit 1; }
reject() { if "$@"; then fail "unexpected success: $*"; fi; }
update_m3_parent_initialize || fail parent-initialization
UPDATE_M3_ORIGINAL_PROBE_SHA256=$(update_m3_sha256 "$MERV_BASE/functions/ssh_hostkey_probe.sh")
readonly UPDATE_M3_ORIGINAL_PROBE_SHA256
update_m3_parent_late_prepare || fail parent-late
env MERV_BASE="$MERV_BASE" LIB_SSH_TRUST_LOADED= MERV_SSH_HOSTKEY_PROBE_CMD= \
  dash -c '. "$MERV_BASE/settings/lib_ssh_trust.sh"; [ "$MERV_SSH_HOSTKEY_PROBE_CMD" = "$MERV_BASE/functions/ssh_hostkey_probe.sh" ]' || fail 'ordinary probe default'

# Use the real settings resolver, trust adapter, endpoint fallback and Update
# retry loop. Only reachability and the ordinary remote probe are synthetic.
sed -e 's/"NODE1": "none"/"NODE1": "192.0.2.2"/' \
    -e 's/"NODE1_WAN_NATIVE_IP": "none"/"NODE1_WAN_NATIVE_IP": "192.0.2.1"/' \
    -e 's/"WAN_NATIVE_NODE1": "none"/"WAN_NATIVE_NODE1": "10"/' \
    "$SETTINGS_FILE" > "$root/node-settings"
printf '1 192.0.2.2 none\n' > "$root/nodes"
[ "$(merv_node_endpoint_candidates 1 "$root/node-settings")" = "$(printf '192.0.2.1\n192.0.2.2')" ] || fail 'synthetic endpoint settings'
cp "$root/node-settings" "$SETTINGS_FILE"
M3_PROBE_LOG=$root/probe-calls M3_PING_LOG=$root/ping-calls
export M3_PROBE_LOG M3_PING_LOG
_merv_ping_ok() { printf '%s\n' "$1" >> "$M3_PING_LOG"; [ "${PING_MODE:-second-up}" = second-up ] && [ "$1" = 192.0.2.2 ]; }
cat > "$root/ordinary-probe" <<'PROBE'
#!/bin/sh
printf '%s\n' "$2" >> "$M3_PROBE_LOG"
case "$M3_PROBE_CASE" in
  local) exit 2 ;;
  transport10) [ "$2" = 192.0.2.1 ] && exit 10; exit 2 ;;
  transport11) [ "$2" = 192.0.2.1 ] && exit 11; exit 2 ;;
  observed12) exit 12 ;;
  malformed) printf 'invalid\n'; exit 0 ;;
  mismatch) printf 'ssh-ed25519\t%s\t%s\n' "$M3_KEY1" "$M3_FP2"; exit 0 ;;
  changed) printf 'ssh-ed25519\t%s\t%s\n' "$M3_KEY2" "$M3_FP2"; exit 0 ;;
esac
exit 2
PROBE
MERV_SSH_HOSTKEY_PROBE_CMD=$root/ordinary-probe
MERV_NODE_SSH_PORT=22
M3_PROBE_CASE=local; export M3_PROBE_CASE
: > "$M3_PROBE_LOG"; : > "$M3_PING_LOG"
rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_LAST_REASON:-}" = 7:probe-failed ] && [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 2 ] || fail 'ordinary exit 2 fallback'
M3_PROBE_CASE=observed12; export M3_PROBE_CASE
: > "$M3_PROBE_LOG"; : > "$M3_PING_LOG"
rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_LAST_REASON:-}" = 7:probe-key-invalid ] &&
  [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] && [ ! -s "$M3_PING_LOG" ] || fail 'ordinary observed-key classification'
for kind in 10 11; do
  M3_PROBE_CASE=transport$kind; export M3_PROBE_CASE
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 22 none 192.0.2.2 >/dev/null 2>&1 || rc=$?
  case "$kind:$rc:${MERV_SSH_TRUST_LAST_REASON:-}" in 10:10:unreachable|11:11:refused) ;; *) fail "transport $kind classification" ;; esac
  : > "$M3_PROBE_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc" = 7 ] && [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 2 ] || fail "transport $kind fallback"
done
ssh-keygen -q -t ed25519 -N '' -f "$root/key1" >/dev/null 2>&1 || fail 'synthetic key1'
ssh-keygen -q -t ed25519 -N '' -f "$root/key2" >/dev/null 2>&1 || fail 'synthetic key2'
M3_KEY1=$(cut -d ' ' -f 2 "$root/key1.pub") M3_KEY2=$(cut -d ' ' -f 2 "$root/key2.pub")
merv_ssh_trust_init >/dev/null 2>&1 || fail 'synthetic trust initialization'
M3_FP1=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$M3_KEY1") || fail 'fixture fingerprint1'
M3_FP2=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$M3_KEY2") || fail 'fixture fingerprint2'
export M3_KEY1 M3_KEY2 M3_FP2
_stage=$(merv_ssh_trust_stage_record 1 none 192.0.2.2 22 ssh-ed25519 "$M3_KEY1" "$M3_FP1") || fail 'synthetic trust stage'
merv_ssh_trust_publish_stage "$_stage" >/dev/null 2>&1 || fail 'synthetic trust publish'
for kind in malformed mismatch changed; do
  M3_PROBE_CASE=$kind; export M3_PROBE_CASE
  : > "$M3_PROBE_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  case "$kind:$rc:${MERV_SSH_LAST_REASON:-}" in malformed:7:probe-malformed|mismatch:7:probe-malformed|changed:8:key-or-endpoint-changed) ;; *) fail "$kind trust classification rc=$rc reason=${MERV_SSH_LAST_REASON:-}" ;; esac
  [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] || fail "$kind attempted alternate"
done
original_probe=$MERV_BASE/functions/ssh_hostkey_probe.sh
# Confirm ordinary exit 2 through the original probe itself: its missing
# library is a synthetic local failure and the old fallback remains active.
mv "$MERV_BASE/settings/lib_identity.sh" "$root/ordinary-identity"
(
  MERV_SSH_HOSTKEY_PROBE_CMD=$original_probe
  sh() { printf '%s\n' "$3" >> "$M3_PROBE_LOG"; env VAR_SETTINGS_LOADED= LIB_JSON_LOADED= LIB_IDENTITY_LOADED= LIB_SSH_TRUST_LOADED= /bin/sh "$@"; }
  : > "$M3_PROBE_LOG"; : > "$M3_PING_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc:${MERV_SSH_LAST_REASON:-}" = 7:probe-failed ] && [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 2 ]
) || fail 'ordinary real-probe exit 2 fallback'
mv "$root/ordinary-identity" "$MERV_BASE/settings/lib_identity.sh"
private_probe=$_update_private_dir/ssh-probe
clean_private() { rm -rf "$private_probe"; }
expect_prepare_refusal() { if update_m3_probe_prepare; then return 1; fi; [ "${UPDATE_M3_PROBE_READY:-0}" = 0 ]; }

mv "$original_probe" "$root/probe.saved"
( expect_prepare_refusal ) || fail 'missing original probe'
clean_private
mkdir "$original_probe"
( expect_prepare_refusal ) || fail 'nonregular original probe'
clean_private
rmdir "$original_probe"
ln -s "$root/probe.saved" "$original_probe"
( expect_prepare_refusal ) || fail 'symlink original probe'
clean_private
rm "$original_probe"; mv "$root/probe.saved" "$original_probe"
for f in var_settings.sh lib_json.sh lib_identity.sh lib_ssh_trust.sh; do
  mv "$MERV_BASE/settings/$f" "$root/library.saved"
  ( expect_prepare_refusal ) || fail "missing $f"
  clean_private
  ln -s "$root/library.saved" "$MERV_BASE/settings/$f"
  ( expect_prepare_refusal ) || fail "symlink $f"
  clean_private
  rm "$MERV_BASE/settings/$f"; mv "$root/library.saved" "$MERV_BASE/settings/$f"
done
( cp() { return 1; }; expect_prepare_refusal ) || fail 'copy failure'
clean_private
( cmp() { return 1; }; expect_prepare_refusal ) || fail 'comparison failure'
clean_private
( cp() { /bin/cp "$@" || return 1; printf '\n# changed\n' >> "$1"; }; expect_prepare_refusal ) || fail 'changed source'
cp "$frozen/functions/ssh_hostkey_probe.sh" "$original_probe"
clean_private
printf '\n# unapproved\n' >> "$MERV_BASE/settings/var_settings.sh"
( expect_prepare_refusal ) || fail 'unapproved var settings'
cp "$repo/settings/var_settings.sh" "$MERV_BASE/settings/var_settings.sh"
clean_private
printf '\n. "$MERV_BASE/settings/unavailable.sh"\n' >> "$original_probe"
( expect_prepare_refusal ) || fail 'unapproved probe import'
cp "$frozen/functions/ssh_hostkey_probe.sh" "$original_probe"
clean_private
( MERV_SSH_TEST_PROBE_FILE="$root/shortcut"; expect_prepare_refusal ) || fail 'test shortcut accepted'
clean_private

# A caller-supplied alternative is replaced by the verified launcher.
printf '#!/bin/sh\necho escaped > "%s/alternate-ran"\n' "$root" > "$root/alternate"
chmod 700 "$root/alternate"
MERV_SSH_HOSTKEY_PROBE_CMD=$root/alternate
update_m3_probe_prepare || fail private-preparation
[ "$MERV_SSH_HOSTKEY_PROBE_CMD" = "$private_probe/launcher.sh" ] && [ "$UPDATE_M3_PROBE_READY" = 1 ] || fail private-selection
sed 's/"NODE_SSH_USER": "admin"/"NODE_SSH_USER": "fixtureuser"/' "$MERV_BASE/settings/settings.json" > "$root/settings.new"
mv "$root/settings.new" "$MERV_BASE/settings/settings.json"
for f in var_settings.sh lib_json.sh lib_identity.sh lib_ssh_trust.sh; do
  cmp -s "$frozen/settings/$f" "$private_probe/settings/$f" || fail "private identity $f"
  printf 'echo escaped > "%s/replacement-ran"\n' "$root" > "$MERV_BASE/settings/$f"
done
cmp -s "$frozen/functions/ssh_hostkey_probe.sh" "$private_probe/probe.sh" || fail 'private probe identity'
printf 'echo escaped > "%s/replacement-probe-ran"\n' "$root" > "$original_probe"

# Exit at the nonexistent client before a network process or /tmp probe root.
MERV_SSH_CLIENT="$root/no-such-client"; export MERV_SSH_CLIENT
run_child() {
  if [ "$shell_kind" = busybox ]; then busybox sh -x "$MERV_SSH_HOSTKEY_PROBE_CMD" "$@"; else dash -x "$MERV_SSH_HOSTKEY_PROBE_CMD" "$@"; fi
}
rc=0
env VAR_SETTINGS_LOADED=1 LIB_JSON_LOADED=1 LIB_IDENTITY_LOADED=1 LIB_SSH_TRUST_LOADED=1 \
  "$([ "$shell_kind" = busybox ] && printf /bin/busybox || printf /bin/dash)" \
  $([ "$shell_kind" = busybox ] && printf 'sh -x' || printf '%s' '-x') \
  "$MERV_SSH_HOSTKEY_PROBE_CMD" 'NODE1@192.0.2.1' 192.0.2.1 2222 >"$root/out" 2>"$root/trace" || rc=$?
[ "$rc" = 3 ] || fail "child initialization or client refusal rc=$rc"
grep -Fq "SETTINGS_FILE=$MERV_BASE/settings/settings.json" "$root/trace" || fail 'live settings path'
grep -Fq "SSH_KEY=$MERV_BASE/.ssh/vlan_manager" "$root/trace" || fail 'live identity path'
grep -Fq "$MERV_STATE_ROOT/ssh_trust/known_hosts.v1" "$root/trace" || fail 'live trust path'
grep -Fq '_shkp_node=NODE1@192.0.2.1' "$root/trace" || fail 'node argument'
grep -Fq '_shkp_host=192.0.2.1' "$root/trace" || fail 'host argument'
grep -Fq '_shkp_port=2222' "$root/trace" || fail 'port argument'
grep -Fq '_shkp_user=fixtureuser' "$root/trace" || fail 'live settings content'
[ ! -e "$root/replacement-ran" ] && [ ! -e "$root/replacement-probe-ran" ] && [ ! -e "$root/alternate-ran" ] || fail 'replacement code ran'

# Exercise a complete private probe using only a fake Dropbear client. Its
# synthetic key and fingerprint are generated above; no network is contacted.
cat > "$root/fake-dbclient" <<'CLIENT'
#!/bin/sh
printf '%s\n' "$*" > "$M3_CLIENT_ARGS"
printf '%s\n' "$$" > "$M3_CLIENT_PID"
printf '%s\n' "$HOME" > "$M3_CLIENT_HOME"
case "${M3_CLIENT_MODE:-success}" in
  unreachable) printf 'Connect failed\n' >&2; sleep 1; exit 1 ;;
  refused) printf 'Connection refused\n' >&2; sleep 1; exit 1 ;;
  norecord) sleep 1; exit 1 ;;
esac
port=22 host=''
while [ "$#" -gt 0 ]; do
  case "$1" in -p) port=$2; shift 2; continue ;; *@*) host=${1#*@} ;; esac
  shift
done
token=$host
[ "$port" = 22 ] || token="[$host]:$port"
algorithm=ssh-ed25519 key=$M3_KEY1 fingerprint=${M3_CLIENT_FP:-$M3_FP1}
case "${M3_CLIENT_MODE:-success}" in
  badkey) key='!invalid' ;;
  badalgorithm) algorithm=ssh-unknown ;;
  badfingerprint) fingerprint=invalid ;;
  derivefailure) key=AB== ;;
esac
printf '%s %s %s\n' "$token" "$algorithm" "$key" > "$HOME/.ssh/known_hosts" || exit 1
[ "${M3_CLIENT_MODE:-success}" != duplicate ] || printf '%s %s %s\n' "$token" "$algorithm" "$key" >> "$HOME/.ssh/known_hosts"
printf 'host key fingerprint %s\n' "$fingerprint" >&2
child=''
stop() { [ -z "$child" ] || kill "$child" 2>/dev/null || :; exit 0; }
trap stop INT TERM
while :; do sleep 1 & child=$!; wait "$child"; done
CLIENT
chmod 700 "$root/fake-dbclient"
M3_CLIENT_ARGS=$root/client-args M3_CLIENT_PID=$root/client-pid M3_CLIENT_HOME=$root/client-home
MERV_SSH_CLIENT=$root/fake-dbclient MERV_SSH_CONNECT_TIMEOUT=3
export M3_CLIENT_ARGS M3_CLIENT_PID M3_CLIENT_HOME M3_FP1 MERV_SSH_CLIENT MERV_SSH_CONNECT_TIMEOUT
rc=0; probe_output=$(run_child 'NODE1@192.0.2.2:2222' 192.0.2.1 2222 2>"$root/success-trace") || rc=$?
[ "$rc" = 0 ] && [ "$probe_output" = "$(printf 'ssh-ed25519\t%s\t%s' "$M3_KEY1" "$M3_FP1")" ] || fail "private probe success rc=$rc"
grep -Fq 'fixtureuser@192.0.2.1' "$M3_CLIENT_ARGS" || fail 'private client endpoint or live username'
grep -Fq "$MERV_BASE/.ssh/vlan_manager" "$M3_CLIENT_ARGS" || fail 'private client live identity'
rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 22 none 192.0.2.2 >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_TRUST_LAST_STATUS:-}" = 0:verified ] || fail "private adapter verified success rc=$rc"
# Actual private launcher and probe, with only the Dropbear transport faked.
sh() { [ "$1" != "$MERV_SSH_HOSTKEY_PROBE_CMD" ] || printf '%s\n' "$3" >> "$M3_PROBE_LOG"; /bin/sh "$@"; }
for M3_CLIENT_MODE in unreachable refused; do
  export M3_CLIENT_MODE
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 22 none 192.0.2.2 >/dev/null 2>&1 || rc=$?
  case "$M3_CLIENT_MODE:$rc:${MERV_SSH_TRUST_LAST_REASON:-}" in unreachable:10:unreachable|refused:11:refused) ;; *) fail "private transport $M3_CLIENT_MODE rc=$rc reason=${MERV_SSH_TRUST_LAST_REASON:-}" ;; esac
  : > "$M3_PROBE_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc:${MERV_SSH_LAST_REASON:-}" = 4:unreachable ] && [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 2 ] || fail "private transport fallback $M3_CLIENT_MODE"
done
# No-record status 5 remains ambiguous and retains the legacy fallback.
M3_CLIENT_MODE=norecord PING_MODE=all-down; export M3_CLIENT_MODE
rc=0; run_child 'NODE1@192.0.2.2:2222' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
[ "$rc" = 5 ] || fail "no-record status rc=$rc"
rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 22 none 192.0.2.2 >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_TRUST_LAST_REASON:-}" = 7:probe-failed ] || fail 'no-record adapter classification'
: > "$M3_PROBE_LOG"
rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_LAST_REASON:-}" = 4:unreachable ] && [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 2 ] || fail 'no-record fallback'

# Post-observation failures are terminal even if ICMP says the endpoint is
# down. The real private probe returns 12; the adapter must not try endpoint 2.
MERV_NODE_SSH_PORT=2222 PING_MODE=all-down
for M3_CLIENT_MODE in mismatch badkey badalgorithm badfingerprint duplicate derivefailure; do
  export M3_CLIENT_MODE
  if [ "$M3_CLIENT_MODE" = mismatch ]; then M3_CLIENT_FP=$M3_FP2; export M3_CLIENT_FP; else unset M3_CLIENT_FP; fi
  rc=0; run_child 'NODE1@192.0.2.2:2222' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
  [ "$rc" = 12 ] || fail "observed $M3_CLIENT_MODE probe rc=$rc"
  _m3_client=$(cat "$M3_CLIENT_PID"); _m3_home=$(cat "$M3_CLIENT_HOME")
  ! kill -0 "$_m3_client" 2>/dev/null && [ ! -e "$_m3_home" ] || fail "observed $M3_CLIENT_MODE cleanup"
  : > "$M3_PROBE_LOG"; : > "$M3_PING_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc:${MERV_SSH_LAST_REASON:-}:${MERV_SSH_TRUST_LAST_STATUS:-}" = 7:probe-key-invalid:probe-failed ] &&
    [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] && [ ! -s "$M3_PING_LOG" ] || fail "observed $M3_CLIENT_MODE fallback rc=$rc reason=${MERV_SSH_LAST_REASON:-}"
  if [ "$M3_CLIENT_MODE" = mismatch ]; then
    MERV_UPDATE_NODE_RETRY_MAX_SEC=2 MERV_UPDATE_NODE_RETRY_INTERVAL_SEC=1
    sleep() { printf 'retry\n' >> "$root/key-retry-calls"; }
    : > "$M3_PROBE_LOG"; : > "$root/key-retry-calls"
    rc=0; update_preflight_nodes_with_retry >/dev/null 2>&1 || rc=$?
    [ "$rc:${MERV_SSH_LAST_REASON:-}" = 1:probe-key-invalid ] &&
      [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] && [ ! -s "$root/key-retry-calls" ] || fail 'Update retried fingerprint mismatch'
    unset -f sleep
  fi
done
unset M3_CLIENT_FP
# The unchanged cleanup routine must retain recovery evidence when a child
# cannot be authenticated. This isolated fault injection never signals a PID.
sed -n '/^_shkp_cleanup() {/,/^}/p' "$frozen/functions/ssh_hostkey_probe.sh" > "$root/cleanup-function"
(
  . "$root/cleanup-function"
  _shkp_root=$root/recovery-simulation _shkp_pid=12345 _shkp_start=1 _shkp_identity_failure=0
  mkdir -p "$_shkp_root/.ssh"
  printf keep > "$_shkp_root/.ssh/known_hosts"
  merv_identity_matches() { return 1; }
  kill() { [ "$1" = -0 ]; }
  _shkp_cleanup >/dev/null 2>&1
  [ "$(cat "$_shkp_root/recovery.pending")" = child-identity-unverifiable ] &&
    [ "$(cat "$_shkp_root/.ssh/known_hosts")" = keep ]
) || fail 'unverifiable child recovery evidence removed'
MERV_NODE_SSH_PORT=22
unset -f sh
M3_CLIENT_MODE=success; export M3_CLIENT_MODE
MERV_SSH_CLIENT="$root/no-such-client"; export MERV_SSH_CLIENT

chmod 755 "$private_probe/settings"
rc=0; run_child 'NODE1@192.0.2.1' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail 'unsafe private directory classification'
chmod 700 "$private_probe/settings"
mv "$private_probe/settings/lib_identity.sh" "$root/private-identity"
rc=0; run_child 'NODE1@192.0.2.1' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail 'missing child library classification'
rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 2222 none >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_TRUST_LAST_REASON:-}" = 7:probe-local-failed ] || fail "child initialization mapped to rc=$rc reason=${MERV_SSH_TRUST_LAST_REASON:-}"
# Count calls to the actual private launcher, not a substitute adapter. The
# missing private library makes that verified launcher return status 2.
sh() { [ "$1" != "$MERV_SSH_HOSTKEY_PROBE_CMD" ] || printf '%s\n' "$3" >> "$M3_PROBE_LOG"; /bin/sh "$@"; }
for PING_MODE in second-up all-down; do
  : > "$M3_PROBE_LOG"; : > "$M3_PING_LOG"
  rc=0; merv_ssh_preflight_node_set "$root/nodes" "$root/node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc:${MERV_SSH_LAST_REASON:-}" = 7:probe-local-failed ] || fail "private $PING_MODE classification rc=$rc reason=${MERV_SSH_LAST_REASON:-}"
  [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] && [ ! -s "$M3_PING_LOG" ] || fail "private $PING_MODE attempted fallback"
done
MERV_UPDATE_NODE_RETRY_MAX_SEC=2 MERV_UPDATE_NODE_RETRY_INTERVAL_SEC=1
sleep() { printf 'retry\n' >> "$root/retry-calls"; }
: > "$M3_PROBE_LOG"; : > "$root/retry-calls"
rc=0; update_preflight_nodes_with_retry >/dev/null 2>&1 || rc=$?
[ "$rc:${MERV_SSH_LAST_REASON:-}" = 1:probe-local-failed ] &&
  [ "$(wc -l < "$M3_PROBE_LOG" | tr -d ' ')" = 1 ] && [ ! -s "$root/retry-calls" ] || fail 'Update retried local probe failure'
unset -f sh sleep
mv "$root/private-identity" "$private_probe/settings/lib_identity.sh"
printf '\n. "$MERV_BASE/settings/unavailable.sh"\n' >> "$private_probe/probe.sh"
rc=0; run_child 'NODE1@192.0.2.1' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail 'changed private probe classification'
rm "$private_probe/probe.sh"
rc=0; run_child 'NODE1@192.0.2.1' 192.0.2.1 2222 >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fail 'missing private probe classification'
rm "$private_probe/launcher.sh"
rc=0; merv_ssh_hostkey_probe 1 192.0.2.1 2222 none >/dev/null 2>&1 || rc=$?
[ "$rc" = 7 ] || fail "missing private launcher mapped to rc=$rc"
[ ! -e "$root/replacement-ran" ] && [ ! -e "$root/replacement-probe-ran" ] && [ ! -e "$root/alternate-ran" ] || fail 'fallback executed'
echo 'PASS: private exit-2 terminal, observed-key failures, ordinary fallback and transport cases'
echo 'PASS: M3 private SSH probe closure'

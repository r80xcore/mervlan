#!/bin/sh
# GROUP=SSH
# COLLISION=2 8
# PRIORITY=1
# Focused regression coverage for the bounded first-contact SSH host-key
# probe.  The fixture exercises functions/ssh_hostkey_probe.sh itself; it does
# not use the trust-library probe-file shortcut.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd) || exit 1
TEST_ROOT="/tmp/mervlan_tmp/selftest.ssh-hostkey-probe.$$"
umask 077
mkdir -p /tmp/mervlan_tmp || exit 1
mkdir "$TEST_ROOT" || exit 1
trap 'rm -rf "$TEST_ROOT"' 0 1 2 3 15

ok() { printf 'PASS: %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

PROBE_BASE="$TEST_ROOT/probe-base"
mkdir -p "$PROBE_BASE/functions" "$PROBE_BASE/settings" "$PROBE_BASE/.ssh" || fail fixture-root
for _probe_file in \
  functions/ssh_hostkey_probe.sh \
  settings/lib_json.sh settings/lib_identity.sh settings/lib_ssh_trust.sh; do
  cp "$BASE_DIR/$_probe_file" "$PROBE_BASE/$_probe_file" || fail fixture-copy
done

# Keep the production probe script unchanged while giving this disposable
# fixture a test-only Dropbear key generator.  The real source's var_settings
# contract remains in force; only its configured executable path is replaced
# inside the fixture tree.
FAKE_KEYGEN="$TEST_ROOT/fake-dropbearkey"
FAKE_CLIENT="$TEST_ROOT/fake-dbclient"
FAKE_KEYGEN_LOG="$TEST_ROOT/keygen.calls"
FAKE_KEYGEN_PUB_LOG="$TEST_ROOT/keygen.pub.calls"
FAKE_IDENTITY_LOG="$TEST_ROOT/client.identity"
FAKE_MODE_LOG="$TEST_ROOT/client.mode"
FAKE_ARGS_LOG="$TEST_ROOT/client.args"
FAKE_KNOWN_HOSTS_LOG="$TEST_ROOT/client.known_hosts"
FAKE_FINGERPRINT_LOG="$TEST_ROOT/client.fingerprint"
HOST_KEY_FILE="$TEST_ROOT/host-key"
HOST_KEY_PUB="$HOST_KEY_FILE.pub"

printf '%s\n' '#!/bin/sh' \
  'printf "%s\n" "$*" >> "$FAKE_KEYGEN_LOG"' \
  'if [ "${FAKE_KEYGEN_MODE:-ok}" = fail ]; then' \
  '  exit 17' \
  'fi' \
  '_out=""' \
  'while [ "$#" -gt 0 ]; do' \
  '  case "$1" in' \
  '    -f) [ "$#" -ge 2 ] || exit 2; _out="$2"; shift 2 ;;' \
  '    *) shift ;;' \
  '  esac' \
  'done' \
  '[ -n "$_out" ] || exit 2' \
  'printf "%s\n" ephemeral-test-identity > "$_out"' \
  'printf "%s\n" ephemeral-test-identity.pub > "$_out.pub"' \
  'printf "%s\n" "$_out.pub" >> "$FAKE_KEYGEN_PUB_LOG"' \
  > "$FAKE_KEYGEN" || fail keygen-fixture
chmod 700 "$FAKE_KEYGEN" || fail keygen-mode

printf '%s\n' '#!/bin/sh' \
  'printf "%s\n" "$*" > "$FAKE_ARGS_LOG"' \
  '_identity=""' \
  'while [ "$#" -gt 0 ]; do' \
  '  case "$1" in' \
  '    -i|-p) [ "$#" -ge 2 ] || exit 2; if [ "$1" = "-i" ]; then _identity="$2"; fi; shift 2 ;;' \
  '    *) shift ;;' \
  '  esac' \
  'done' \
  '[ -n "$_identity" ] && [ -f "$_identity" ] || exit 12' \
  'printf "%s\n" "$_identity" > "$FAKE_IDENTITY_LOG"' \
  'ls -ld "$_identity" 2>/dev/null | awk '\''NR == 1 {print $1}'\'' > "$FAKE_MODE_LOG"' \
  'mkdir -p "$HOME/.ssh" || exit 13' \
  'printf "%s ssh-ed25519 %s\n" "$FAKE_PROBE_HOST" "$FAKE_PROBE_KEY" > "$HOME/.ssh/known_hosts"' \
  'cp "$HOME/.ssh/known_hosts" "$FAKE_KNOWN_HOSTS_LOG"' \
  'printf "%s\n" "dbclient: host key fingerprint $FAKE_PROBE_FP" >&2' \
  'printf "%s\n" "$FAKE_PROBE_FP" > "$FAKE_FINGERPRINT_LOG"' \
  '_fake_sleep=""' \
  '_fake_stop() { [ -n "${_fake_sleep:-}" ] && kill "$_fake_sleep" 2>/dev/null || :; exit 0; }' \
  'trap _fake_stop INT TERM' \
  'while :; do sleep 1 & _fake_sleep=$!; wait "$_fake_sleep"; done' \
  > "$FAKE_CLIENT" || fail client-fixture
chmod 700 "$FAKE_CLIENT" || fail client-mode

sed "s|readonly DROPBEARKEY=\"/usr/bin/dropbearkey\"|readonly DROPBEARKEY=\"$FAKE_KEYGEN\"|" \
  "$BASE_DIR/settings/var_settings.sh" > "$PROBE_BASE/settings/var_settings.sh" || fail settings-fixture
printf '%s\n' '{' '  "NODE_SSH_USER": "admin",' '  "SSH_KEYS_INSTALLED": "0"' '}' > "$PROBE_BASE/settings/settings.json" || fail settings-json

ssh-keygen -q -t ed25519 -N '' -f "$HOST_KEY_FILE" >/dev/null 2>&1 || fail host-key-generation
HOST_KEY=$(awk '{print $2; exit}' "$HOST_KEY_PUB") || fail host-key-read

# Use the production trust fingerprint helper only to construct the fake
# server response.  No key material is printed by this test.
export MERV_BASE="$BASE_DIR"
export MERV_SSH_TRUST_TEST_MODE=1
export MERV_SSH_TRUST_ROOT="$TEST_ROOT/state/ssh_trust"
export MERV_SSH_TRUST_FILE="$MERV_SSH_TRUST_ROOT/known_hosts.v1"
export MERV_SSH_TRUST_PENDING_ROOT="$MERV_SSH_TRUST_ROOT/pending"
export MERV_SSH_TRUST_REQUESTS_ROOT="$MERV_SSH_TRUST_ROOT/requests"
export MERV_SSH_TRUST_STAGING_ROOT="$MERV_SSH_TRUST_ROOT/staging"
export MERV_SSH_TRUST_QUARANTINE_ROOT="$MERV_SSH_TRUST_ROOT/quarantine"
export MERV_SSH_TRUST_LOCK_PATH="$MERV_SSH_TRUST_ROOT/state.lock"
. "$BASE_DIR/settings/lib_ssh_trust.sh" || fail trust-library
mkdir -p "$MERV_SSH_TRUST_STAGING_ROOT" || fail trust-staging-root
HOST_FP=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$HOST_KEY") || fail host-fingerprint
mkdir -p "$TEST_ROOT/state/ssh_trust/staging" || fail probe-staging-root

export FAKE_KEYGEN_LOG FAKE_KEYGEN_PUB_LOG FAKE_IDENTITY_LOG FAKE_MODE_LOG FAKE_ARGS_LOG FAKE_KNOWN_HOSTS_LOG FAKE_FINGERPRINT_LOG
export FAKE_PROBE_HOST=198.51.100.10
export FAKE_PROBE_KEY="$HOST_KEY"
export FAKE_PROBE_FP="$HOST_FP"
export MERV_SSH_CLIENT="$FAKE_CLIENT"
export MERV_SSH_CONNECT_TIMEOUT=3

run_probe() {
  MERV_BASE="$PROBE_BASE" \
  MERV_STATE_ROOT="$TEST_ROOT/state" \
  MERV_SSH_TRUST_TEST_MODE=1 \
  MERV_SSH_CLIENT="$FAKE_CLIENT" \
  FAKE_KEYGEN_LOG="$FAKE_KEYGEN_LOG" \
  FAKE_KEYGEN_PUB_LOG="$FAKE_KEYGEN_PUB_LOG" \
  FAKE_IDENTITY_LOG="$FAKE_IDENTITY_LOG" \
  FAKE_MODE_LOG="$FAKE_MODE_LOG" \
  FAKE_ARGS_LOG="$FAKE_ARGS_LOG" \
  FAKE_KNOWN_HOSTS_LOG="$FAKE_KNOWN_HOSTS_LOG" \
  FAKE_FINGERPRINT_LOG="$FAKE_FINGERPRINT_LOG" \
  FAKE_PROBE_HOST="$FAKE_PROBE_HOST" \
  FAKE_PROBE_KEY="$FAKE_PROBE_KEY" \
  FAKE_PROBE_FP="$FAKE_PROBE_FP" \
  FAKE_KEYGEN_MODE="${FAKE_KEYGEN_MODE:-ok}" \
  sh "$PROBE_BASE/functions/ssh_hostkey_probe.sh" \
    'NODE1@198.51.100.10:22' 198.51.100.10 22
}

probe_workspace_gone() {
  [ -n "${1:-}" ] || return 1
  [ ! -e "$(dirname "$1")" ] && [ ! -L "$(dirname "$1")" ]
}

: > "$FAKE_KEYGEN_LOG"
: > "$FAKE_KEYGEN_PUB_LOG"
rm -f "$FAKE_IDENTITY_LOG" "$FAKE_MODE_LOG" "$FAKE_ARGS_LOG"
SETTINGS_DIGEST_BEFORE=$(sha256sum "$PROBE_BASE/settings/settings.json") || fail settings-digest-before
FAKE_KEYGEN_MODE=ok
_probe_output=$(run_probe 2>"$TEST_ROOT/absent.stderr")
_probe_rc=$?
if [ "$_probe_rc" -ne 0 ]; then
  printf 'DEBUG: absent probe rc=%s stderr=%s\n' "$_probe_rc" "$(sed -n '1,8p' "$TEST_ROOT/absent.stderr" 2>/dev/null)" >&2
  [ -f "$FAKE_IDENTITY_LOG" ] && printf 'DEBUG: client identity=%s mode=%s args=%s known_hosts=%s fingerprint=%s\n' "$(cat "$FAKE_IDENTITY_LOG")" "$(cat "$FAKE_MODE_LOG" 2>/dev/null)" "$(cat "$FAKE_ARGS_LOG" 2>/dev/null)" "$(cat "$FAKE_KNOWN_HOSTS_LOG" 2>/dev/null)" "$(cat "$FAKE_FINGERPRINT_LOG" 2>/dev/null)" >&2
  fail absent-key-probe
fi
printf '%s' "$_probe_output" | awk -F '\t' -v k="$HOST_KEY" -v f="$HOST_FP" \
  '$1 == "ssh-ed25519" && $2 == k && $3 == f {ok=1} END {exit ok ? 0 : 1}' || fail absent-key-tuple
[ -s "$FAKE_KEYGEN_LOG" ] || fail absent-key-not-generated
_probe_identity=$(cat "$FAKE_IDENTITY_LOG") || fail absent-key-identity-log
case "$_probe_identity" in /tmp/mervlan_tmp/ssh_hostkey_probe.*/probe_identity) ;; *) fail absent-key-not-ephemeral ;; esac
[ -s "$FAKE_KEYGEN_PUB_LOG" ] || fail absent-key-pub-not-generated
_probe_pub_identity=$(cat "$FAKE_KEYGEN_PUB_LOG") || fail absent-key-pub-log
[ "$_probe_pub_identity" = "$_probe_identity.pub" ] || fail absent-key-pub-path
[ ! -e "$_probe_pub_identity" ] || fail absent-key-pub-leaked
[ "$_probe_identity" != "$PROBE_BASE/.ssh/vlan_manager" ] || fail absent-key-used-permanent
[ "$(cat "$FAKE_MODE_LOG")" = "-rw-------" ] || fail absent-key-permissions
grep -Fq -- '-y -N' "$FAKE_ARGS_LOG" || fail absent-key-bounded-flags
probe_workspace_gone "$_probe_identity" || fail absent-key-workspace-cleanup
[ ! -e "$PROBE_BASE/.ssh/vlan_manager" ] || fail absent-key-created-permanent
[ ! -e "$MERV_SSH_TRUST_FILE" ] || fail absent-key-created-trust
SETTINGS_DIGEST_AFTER=$(sha256sum "$PROBE_BASE/settings/settings.json") || fail settings-digest-after
[ "$SETTINGS_DIGEST_BEFORE" = "$SETTINGS_DIGEST_AFTER" ] || fail absent-key-settings-mutated
ok absent-permanent-key-uses-ephemeral-identity

# A real permanent key keeps the old path and does not invoke key generation.
printf '%s\n' permanent-test-identity > "$PROBE_BASE/.ssh/vlan_manager" || fail permanent-key-create
chmod 600 "$PROBE_BASE/.ssh/vlan_manager" || fail permanent-key-mode
: > "$FAKE_KEYGEN_LOG"
: > "$FAKE_KEYGEN_PUB_LOG"
rm -f "$FAKE_IDENTITY_LOG" "$FAKE_MODE_LOG" "$FAKE_ARGS_LOG"
_probe_output=$(run_probe 2>"$TEST_ROOT/permanent.stderr")
_probe_rc=$?
[ "$_probe_rc" -eq 0 ] || fail permanent-key-probe
[ "$(cat "$FAKE_IDENTITY_LOG")" = "$PROBE_BASE/.ssh/vlan_manager" ] || fail permanent-key-not-used
[ ! -s "$FAKE_KEYGEN_LOG" ] || fail permanent-key-regenerated
[ ! -s "$FAKE_KEYGEN_PUB_LOG" ] || fail permanent-key-generated-sidecar
ok permanent-key-path-unchanged

# An existing symlink or directory is suspicious and must not trigger the
# absent-key fallback.
rm -f "$PROBE_BASE/.ssh/vlan_manager" || fail unsafe-key-remove
printf '%s\n' unsafe-target > "$TEST_ROOT/unsafe-target" || fail unsafe-target
ln -s "$TEST_ROOT/unsafe-target" "$PROBE_BASE/.ssh/vlan_manager" || fail unsafe-symlink
: > "$FAKE_KEYGEN_LOG"
: > "$FAKE_KEYGEN_PUB_LOG"
rm -f "$FAKE_IDENTITY_LOG"
run_probe >/dev/null 2>&1
[ "$?" -eq 3 ] || fail unsafe-symlink-result
[ ! -s "$FAKE_KEYGEN_LOG" ] || fail unsafe-symlink-keygen
[ ! -e "$FAKE_IDENTITY_LOG" ] || fail unsafe-symlink-client
rm -f "$PROBE_BASE/.ssh/vlan_manager" || fail unsafe-symlink-remove
mkdir "$PROBE_BASE/.ssh/vlan_manager" || fail unsafe-directory
run_probe >/dev/null 2>&1
[ "$?" -eq 3 ] || fail unsafe-directory-result
rm -rf "$PROBE_BASE/.ssh/vlan_manager" || fail unsafe-directory-remove
ok unsafe-existing-key-fails-closed

# Key generation failure is terminal and leaves no probe workspace.
: > "$FAKE_KEYGEN_LOG"
: > "$FAKE_KEYGEN_PUB_LOG"
rm -f "$FAKE_IDENTITY_LOG"
FAKE_KEYGEN_MODE=fail run_probe >/dev/null 2>&1
[ "$?" -eq 3 ] || fail keygen-failure-result
[ ! -e "$FAKE_IDENTITY_LOG" ] || fail keygen-failure-client
_keygen_identity=$(awk '{print $NF}' "$FAKE_KEYGEN_LOG" 2>/dev/null | tail -n 1)
[ -z "$_keygen_identity" ] || probe_workspace_gone "$_keygen_identity" || fail keygen-failure-cleanup
[ ! -s "$FAKE_KEYGEN_PUB_LOG" ] || fail keygen-failure-generated-sidecar
ok temporary-key-generation-failure

# A host-key/fingerprint mismatch remains terminal even though the temporary
# identity allowed the transport to reach the first-contact capture point.
FAKE_PROBE_FP=SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
rm -f "$FAKE_IDENTITY_LOG" "$FAKE_MODE_LOG" "$FAKE_ARGS_LOG" "$FAKE_KEYGEN_PUB_LOG"
run_probe >/dev/null 2>&1
[ "$?" -eq 12 ] || fail host-key-mismatch-result
_mismatch_identity=$(cat "$FAKE_IDENTITY_LOG" 2>/dev/null || printf '')
[ -n "$_mismatch_identity" ] && probe_workspace_gone "$_mismatch_identity" || fail host-key-mismatch-client-cleanup
[ ! -e "$_mismatch_identity.pub" ] || fail host-key-mismatch-pub-cleanup
ok host-key-mismatch-fails-closed
FAKE_PROBE_FP="$HOST_FP"

# Exercise the trust-library adapter with the production probe command and no
# MERV_SSH_TEST_PROBE_FILE.  This is the no-permanent-key modern-preflight
# regression, not the older trust-file mock path.
rm -f "$MERV_SSH_TRUST_FILE"
merv_ssh_trust_init >/dev/null 2>&1 || fail adapter-trust-init
_stage=$(merv_ssh_trust_stage_record 1 none 198.51.100.10 22 ssh-ed25519 "$HOST_KEY" "$HOST_FP") || fail adapter-trust-stage
merv_ssh_trust_publish_stage "$_stage" >/dev/null 2>&1 || fail adapter-trust-publish
env MERV_BASE="$PROBE_BASE" MERV_STATE_ROOT="$TEST_ROOT/state" \
  MERV_SSH_TRUST_TEST_MODE=1 MERV_SSH_CLIENT="$FAKE_CLIENT" \
  MERV_SSH_CAPABILITY_PROVEN=1 MERV_SSH_HOSTKEY_PROBE_CMD="$PROBE_BASE/functions/ssh_hostkey_probe.sh" \
  MERV_SSH_TRUST_ROOT="$MERV_SSH_TRUST_ROOT" MERV_SSH_TRUST_FILE="$MERV_SSH_TRUST_FILE" \
  MERV_SSH_TRUST_PENDING_ROOT="$MERV_SSH_TRUST_PENDING_ROOT" \
  MERV_SSH_TRUST_REQUESTS_ROOT="$MERV_SSH_TRUST_REQUESTS_ROOT" \
  MERV_SSH_TRUST_STAGING_ROOT="$MERV_SSH_TRUST_STAGING_ROOT" \
  MERV_SSH_TRUST_QUARANTINE_ROOT="$MERV_SSH_TRUST_QUARANTINE_ROOT" \
  MERV_SSH_TRUST_LOCK_PATH="$MERV_SSH_TRUST_LOCK_PATH" \
  FAKE_KEYGEN_LOG="$FAKE_KEYGEN_LOG" FAKE_IDENTITY_LOG="$FAKE_IDENTITY_LOG" \
  FAKE_KEYGEN_PUB_LOG="$FAKE_KEYGEN_PUB_LOG" \
  FAKE_MODE_LOG="$FAKE_MODE_LOG" FAKE_ARGS_LOG="$FAKE_ARGS_LOG" \
  FAKE_PROBE_HOST="$FAKE_PROBE_HOST" FAKE_PROBE_KEY="$FAKE_PROBE_KEY" \
  FAKE_PROBE_FP="$HOST_FP" FAKE_KEYGEN_MODE=ok \
  sh -s <<'ADAPTER_TEST'
. "$MERV_BASE/settings/var_settings.sh" || exit 1
. "$MERV_BASE/settings/lib_json.sh" || exit 1
. "$MERV_BASE/settings/lib_identity.sh" || exit 1
. "$MERV_BASE/settings/lib_ssh_trust.sh" || exit 1
unset MERV_SSH_TEST_PROBE_FILE
merv_ssh_hostkey_probe 1 198.51.100.10 22 none
exit $?
ADAPTER_TEST
[ "$?" -eq 0 ] || fail adapter-uses-production-probe
ok modern-preflight-uses-no-key-production-probe

# The authenticated SSH precheck retains its permanent-key gate.  Establish a
# valid trust record, then verify a fresh/no-key installation is rejected before
# any authenticated client invocation can occur.
AUTH_BASE="$TEST_ROOT/auth-base"
mkdir -p "$AUTH_BASE/settings" "$AUTH_BASE/.ssh" || fail auth-fixture-root
for _auth_file in settings/var_settings.sh settings/lib_json.sh settings/lib_identity.sh settings/lib_ssh_trust.sh settings/lib_ssh.sh; do
  cp "$BASE_DIR/$_auth_file" "$AUTH_BASE/$_auth_file" || fail auth-fixture-copy
done
printf '%s\n' '{"SSH_KEYS_INSTALLED":"0"}' > "$AUTH_BASE/settings/settings.json" || fail auth-settings
AUTH_TRUST_ROOT="$TEST_ROOT/auth-state/ssh_trust"
MERV_SSH_TRUST_ROOT="$AUTH_TRUST_ROOT"
MERV_SSH_TRUST_FILE="$AUTH_TRUST_ROOT/known_hosts.v1"
MERV_SSH_TRUST_PENDING_ROOT="$AUTH_TRUST_ROOT/pending"
MERV_SSH_TRUST_REQUESTS_ROOT="$AUTH_TRUST_ROOT/requests"
MERV_SSH_TRUST_STAGING_ROOT="$AUTH_TRUST_ROOT/staging"
MERV_SSH_TRUST_QUARANTINE_ROOT="$AUTH_TRUST_ROOT/quarantine"
MERV_SSH_TRUST_LOCK_PATH="$AUTH_TRUST_ROOT/state.lock"
merv_ssh_trust_init >/dev/null 2>&1 || fail auth-trust-init
_auth_stage=$(merv_ssh_trust_stage_record 1 none 198.51.100.10 22 ssh-ed25519 "$HOST_KEY" "$HOST_FP") || fail auth-trust-stage
merv_ssh_trust_publish_stage "$_auth_stage" >/dev/null 2>&1 || fail auth-trust-publish
env MERV_BASE="$AUTH_BASE" MERV_STATE_ROOT="$TEST_ROOT/auth-state" \
  MERV_SSH_TRUST_TEST_MODE=1 MERV_SSH_SKIP_PING=1 \
  MERV_SSH_TRUST_ROOT="$AUTH_TRUST_ROOT" MERV_SSH_TRUST_FILE="$AUTH_TRUST_ROOT/known_hosts.v1" \
  MERV_SSH_TRUST_PENDING_ROOT="$AUTH_TRUST_ROOT/pending" \
  MERV_SSH_TRUST_REQUESTS_ROOT="$AUTH_TRUST_ROOT/requests" \
  MERV_SSH_TRUST_STAGING_ROOT="$AUTH_TRUST_ROOT/staging" \
  MERV_SSH_TRUST_QUARANTINE_ROOT="$AUTH_TRUST_ROOT/quarantine" \
  MERV_SSH_TRUST_LOCK_PATH="$AUTH_TRUST_ROOT/state.lock" \
  sh -s <<'AUTH_TEST'
. "$MERV_BASE/settings/lib_ssh.sh" || exit 1
merv_ssh_node_mac() { printf '%s\n' none; }
get_node_ssh_port() { printf '%s\n' 22; }
get_node_ssh_user() { printf '%s\n' admin; }
merv_ssh_precheck 1 198.51.100.10
[ "$?" -ne 0 ] || exit 2
[ "${MERV_SSH_LAST_REASON:-}" = ssh-keys-missing ] || exit 3
exit 0
AUTH_TEST
[ "$?" -eq 0 ] || fail authenticated-ssh-permanent-key-gate
ok authenticated-ssh-still-requires-permanent-key

# Focused R3-M3a-P3 timing, lifecycle, signal, identity-fault, and short-sleep
# fallback coverage.  Uses a permanent key inside PROBE_BASE so measurements
# isolate host-key acquisition and cleanup waits.
printf '%s\n' permanent-test-identity > "$PROBE_BASE/.ssh/vlan_manager" || fail p3-permanent-key
chmod 600 "$PROBE_BASE/.ssh/vlan_manager" || fail p3-permanent-key-mode

now_ms() { awk '{printf "%.0f\n", $1 * 1000}' /proc/uptime; }

PROBE_SH_EXE=$(readlink "/proc/$$/exe" 2>/dev/null || printf '')
case "$PROBE_SH_EXE" in
  */busybox) PROBE_SH_MODE="busybox" ;;
  *) PROBE_SH_MODE="dash"; PROBE_SH_EXE="${PROBE_SH_EXE:-/bin/sh}" ;;
esac
printf 'INFO: p3_outer_interpreter=%s mode=%s\n' "$PROBE_SH_EXE" "$PROBE_SH_MODE"

BB_BIN=""
for _bb_cand in /usr/bin/busybox /bin/busybox; do
  [ -x "$_bb_cand" ] && { BB_BIN="$_bb_cand"; break; }
done
[ -n "$BB_BIN" ] || fail busybox-unavailable-for-usleep-shim

USLEEP_BIN="$TEST_ROOT/usleep-bin"
mkdir -p "$USLEEP_BIN" || fail usleep-bin-dir
FAKE_USLEEP_LOG="$TEST_ROOT/usleep.calls"
cat > "$USLEEP_BIN/usleep" <<EOF
#!/bin/sh
printf '%s\n' "\${1:-}" >> "\$FAKE_USLEEP_LOG"
case "\${FAKE_USLEEP_MODE:-ok}" in
  ok)
    exec '$BB_BIN' usleep "\$@"
    ;;
  fail)
    exit 127
    ;;
  fail-after-2)
    _n=\$(wc -l < "\$FAKE_USLEEP_LOG" 2>/dev/null | tr -d '[:space:]')
    [ "\${_n:-0}" -le 2 ] && exec '$BB_BIN' usleep "\$@"
    exit 1
    ;;
esac
exit 1
EOF
chmod 700 "$USLEEP_BIN/usleep" || fail usleep-shim-mode

P3_CLIENT="$TEST_ROOT/p3-fake-dbclient"
P3_PID_LOG="$TEST_ROOT/p3.client.pid"
P3_HOME_LOG="$TEST_ROOT/p3.client.home"
P3_SHELL_LOG="$TEST_ROOT/p3.client.shell"
P3_EVENT_LOG="$TEST_ROOT/p3.client.events"
cat > "$P3_CLIENT" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" > "\$P3_PID_LOG"
printf '%s\n' "\$HOME" > "\$P3_HOME_LOG"
readlink "/proc/\$PPID/exe" > "\$P3_SHELL_LOG" 2>/dev/null || :
_p3_sleep=""
_p3_term() {
  printf 'TERM_RECEIVED\n' >> "\$P3_EVENT_LOG"
  [ -n "\${_p3_sleep:-}" ] && kill "\$_p3_sleep" 2>/dev/null || :
  if [ "\${P3_TERM_DELAY_US:-0}" -gt 0 ] 2>/dev/null; then
    '$BB_BIN' usleep "\$P3_TERM_DELAY_US"
    printf 'GRACEFUL_TERM_EXIT\n' >> "\$P3_EVENT_LOG"
  fi
  exit 0
}
if [ "\${P3_IGNORE_TERM:-0}" -eq 1 ]; then
  trap '' TERM
  printf 'TERM_IGNORED_ARMED\n' >> "\$P3_EVENT_LOG"
else
  trap _p3_term INT TERM
fi
if [ "\${P3_DELAY_US:-0}" -gt 0 ] 2>/dev/null; then
  '$BB_BIN' usleep "\$P3_DELAY_US"
fi
case "\${P3_MODE:-publish}" in
  publish)
    mkdir -p "\$HOME/.ssh" || exit 13
    printf '%s ssh-ed25519 %s\n' "\$FAKE_PROBE_HOST" "\$FAKE_PROBE_KEY" > "\$HOME/.ssh/known_hosts"
    printf 'dbclient: host key fingerprint %s\n' "\$FAKE_PROBE_FP" >&2
    printf 'PUBLISHED\n' >> "\$P3_EVENT_LOG"
    ;;
  staggered)
    mkdir -p "\$HOME/.ssh" || exit 13
    printf '%s ssh-ed25519 %s\n' "\$FAKE_PROBE_HOST" "\$FAKE_PROBE_KEY" > "\$HOME/.ssh/known_hosts"
    printf 'dbclient: host key accepted unconditionally (awaiting fingerprint)\n' >&2
    printf 'STAGGER_DIAG\n' >> "\$P3_EVENT_LOG"
    '$BB_BIN' usleep "\${P3_STAGGER_US:-250000}"
    printf 'dbclient: host key fingerprint %s\n' "\$FAKE_PROBE_FP" >&2
    printf 'STAGGER_FP\n' >> "\$P3_EVENT_LOG"
    ;;
  malformed-fp)
    mkdir -p "\$HOME/.ssh" || exit 13
    printf '%s ssh-ed25519 %s\n' "\$FAKE_PROBE_HOST" "\$FAKE_PROBE_KEY" > "\$HOME/.ssh/known_hosts"
    printf 'dbclient: Connect failed (SHA256:short)\n' >&2
    printf 'MALFORMED_FP_REACHED\n' >> "\$P3_EVENT_LOG"
    ;;
  refused)
    printf 'dbclient: Connection refused\n' >&2
    printf 'EARLY_EXIT_REFUSED\n' >> "\$P3_EVENT_LOG"
    exit 1
    ;;
  unreachable)
    printf 'dbclient: Connect failed: No route to host\n' >&2
    printf 'EARLY_EXIT_UNREACHABLE\n' >> "\$P3_EVENT_LOG"
    exit 1
    ;;
  hang)
    printf 'HANG_READY\n' >> "\$P3_EVENT_LOG"
    ;;
esac
if [ "\${P3_IGNORE_TERM:-0}" -eq 1 ]; then
  while :; do '$BB_BIN' usleep 100000; done
else
  while :; do sleep 1 & _p3_sleep=\$!; wait "\$_p3_sleep"; done
fi
EOF
chmod 700 "$P3_CLIENT" || fail p3-client-mode

p3_assert_interpreter() {
  _pai_exe=$(cat "$P3_SHELL_LOG" 2>/dev/null || printf '')
  [ -n "$_pai_exe" ] || fail "$1-missing-probe-interpreter"
  if [ "$PROBE_SH_MODE" = "busybox" ]; then
    case "$_pai_exe" in */busybox) ;; *) fail "$1-wrong-interpreter(got=$_pai_exe expected=busybox)" ;; esac
  else
    case "$_pai_exe" in */busybox) fail "$1-wrong-interpreter(got=$_pai_exe expected=dash)" ;; esac
  fi
}

p3_assert_child_settled() {
  _pac_pid=$(cat "$P3_PID_LOG" 2>/dev/null || printf '')
  [ -n "$_pac_pid" ] || fail "$1-missing-child-pid"
  if kill -0 "$_pac_pid" 2>/dev/null; then
    kill -9 "$_pac_pid" 2>/dev/null || :
    fail "$1-child-still-alive"
  fi
  _pac_home=$(cat "$P3_HOME_LOG" 2>/dev/null || printf '')
  [ -n "$_pac_home" ] || fail "$1-missing-child-home"
  [ ! -e "$_pac_home" ] && [ ! -L "$_pac_home" ] || fail "$1-workspace-leaked"
  p3_assert_interpreter "$1"
}

p3_run() {
  _p3_path="$1"; _p3_timeout="$2"; _p3_usleep_mode="$3"
  _p3_mode="$4"; _p3_delay_us="$5"; _p3_ignore_term="$6"
  _p3_base="${7:-$PROBE_BASE}"
  : > "$FAKE_USLEEP_LOG"
  : > "$P3_EVENT_LOG"
  rm -f "$P3_PID_LOG" "$P3_HOME_LOG" "$P3_SHELL_LOG"
  (
    export PATH="$_p3_path" \
      MERV_BASE="$_p3_base" \
      MERV_STATE_ROOT="$TEST_ROOT/state" \
      MERV_SSH_TRUST_TEST_MODE=1 \
      MERV_SSH_CLIENT="$P3_CLIENT" \
      MERV_SSH_CONNECT_TIMEOUT="$_p3_timeout" \
      FAKE_USLEEP_LOG="$FAKE_USLEEP_LOG" \
      FAKE_USLEEP_MODE="$_p3_usleep_mode" \
      FAKE_PROBE_HOST="$FAKE_PROBE_HOST" \
      FAKE_PROBE_KEY="$HOST_KEY" \
      FAKE_PROBE_FP="$HOST_FP" \
      P3_PID_LOG="$P3_PID_LOG" \
      P3_HOME_LOG="$P3_HOME_LOG" \
      P3_SHELL_LOG="$P3_SHELL_LOG" \
      P3_EVENT_LOG="$P3_EVENT_LOG" \
      P3_MODE="$_p3_mode" \
      P3_DELAY_US="$_p3_delay_us" \
      P3_IGNORE_TERM="$_p3_ignore_term" \
      P3_STAGGER_US="${P3_STAGGER_US:-}" \
      P3_TERM_DELAY_US="${P3_TERM_DELAY_US:-}" \
      FAULT_ID_MODE="${FAULT_ID_MODE:-}" \
      FAULT_ID_LOG="${FAULT_ID_LOG:-}"
    if [ "$PROBE_SH_MODE" = "busybox" ]; then
      exec "$PROBE_SH_EXE" sh "$_p3_base/functions/ssh_hostkey_probe.sh" \
        'NODE1@198.51.100.10:22' 198.51.100.10 22
    else
      exec /bin/sh "$_p3_base/functions/ssh_hostkey_probe.sh" \
        'NODE1@198.51.100.10:22' 198.51.100.10 22
    fi
  )
}

# 1. Healthy early key acquisition and prompt termination (short-sleep path).
_t0=$(now_ms)
_out=$(p3_run "$USLEEP_BIN:$PATH" 3 ok publish 80000 0 2>"$TEST_ROOT/p3_early.stderr")
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail p3-early-rc
printf '%s' "$_out" | awk -F '\t' -v k="$HOST_KEY" -v f="$HOST_FP" \
  '$1 == "ssh-ed25519" && $2 == k && $3 == f {ok=1} END {exit ok ? 0 : 1}' || fail p3-early-tuple
[ -s "$FAKE_USLEEP_LOG" ] || fail p3-early-usleep-not-reached
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-early-term-not-received
p3_assert_child_settled p3-early
[ "$_dt" -lt 1000 ] || fail "p3-early-too-slow(${_dt}ms)"
printf 'INFO: p3_probe_actual_interpreter=%s\n' "$(cat "$P3_SHELL_LOG")"
ok healthy-early-key-acquisition-and-prompt-termination

# 1b. Staggered publication: known_hosts + non-fingerprint diagnostic first,
# followed by complete valid fingerprint shortly afterward.  Must not reject
# prematurely with rc=12; malformed fingerprint with observed known_hosts must
# still remain terminal rc=12 (never endpoint fallback).
_t0=$(now_ms)
_out=$(P3_STAGGER_US=250000 p3_run "$USLEEP_BIN:$PATH" 3 ok staggered 0 0 2>"$TEST_ROOT/p3_stagger.stderr")
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail "p3-stagger-rc($_rc)"
printf '%s' "$_out" | awk -F '\t' -v k="$HOST_KEY" -v f="$HOST_FP" \
  '$1 == "ssh-ed25519" && $2 == k && $3 == f {ok=1} END {exit ok ? 0 : 1}' || fail p3-stagger-tuple
grep -Fqx 'STAGGER_DIAG' "$P3_EVENT_LOG" || fail p3-stagger-diag-not-reached
grep -Fqx 'STAGGER_FP' "$P3_EVENT_LOG" || fail p3-stagger-fp-not-reached
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-stagger-term-not-received
[ "$(wc -l < "$FAKE_USLEEP_LOG" | tr -d '[:space:]')" -ge 2 ] || fail p3-stagger-did-not-wait
p3_assert_child_settled p3-stagger
[ "$_dt" -ge 200 ] && [ "$_dt" -lt 1500 ] || fail "p3-stagger-timing-bound(${_dt}ms)"

p3_run "$USLEEP_BIN:$PATH" 1 ok malformed-fp 0 0 >/dev/null 2>"$TEST_ROOT/p3_malformed.stderr"
_rc=$?
[ "$_rc" -eq 12 ] || fail "p3-malformed-fp-rc($_rc)"
grep -Fqx 'MALFORMED_FP_REACHED' "$P3_EVENT_LOG" || fail p3-malformed-fp-not-reached
p3_assert_child_settled p3-malformed
ok staggered-publication-and-malformed-fp-terminal

# 2. Delayed publication (>1s exercises 50ms->100ms polling backoff before timeout).
_t0=$(now_ms)
_out=$(p3_run "$USLEEP_BIN:$PATH" 4 ok publish 1200000 0 2>"$TEST_ROOT/p3_delayed.stderr")
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail p3-delayed-rc
printf '%s' "$_out" | awk -F '\t' -v k="$HOST_KEY" -v f="$HOST_FP" \
  '$1 == "ssh-ed25519" && $2 == k && $3 == f {ok=1} END {exit ok ? 0 : 1}' || fail p3-delayed-tuple
grep -Fqx '50000' "$FAKE_USLEEP_LOG" || fail p3-delayed-missing-50ms
grep -Fqx '100000' "$FAKE_USLEEP_LOG" || fail p3-delayed-missing-100ms-backoff
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-delayed-term-not-received
p3_assert_child_settled p3-delayed
[ "$_dt" -ge 1100 ] && [ "$_dt" -lt 2800 ] || fail "p3-delayed-timing-bound(${_dt}ms)"
ok delayed-publication-before-timeout

# 3. Timeout preserves exact configured bound (not shortened or multiplied).
_t0=$(now_ms)
p3_run "$USLEEP_BIN:$PATH" 2 ok hang 0 0 >/dev/null 2>"$TEST_ROOT/p3_timeout.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 5 ] || fail "p3-timeout-rc($_rc)"
grep -Fqx 'HANG_READY' "$P3_EVENT_LOG" || fail p3-timeout-hang-not-reached
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-timeout-term-not-received
p3_assert_child_settled p3-timeout
[ "$_dt" -ge 1800 ] && [ "$_dt" -lt 3500 ] || fail "p3-timeout-bound(${_dt}ms)"
ok timeout-preserves-configured-bound

# 4. Early child exit (Connection refused -> rc 11, Connect failed -> rc 10).
_t0=$(now_ms)
p3_run "$USLEEP_BIN:$PATH" 5 ok refused 80000 0 >/dev/null 2>"$TEST_ROOT/p3_refused.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 11 ] || fail "p3-refused-rc($_rc)"
grep -Fqx 'EARLY_EXIT_REFUSED' "$P3_EVENT_LOG" || fail p3-refused-not-reached
p3_assert_child_settled p3-refused
[ "$_dt" -lt 1000 ] || fail "p3-refused-too-slow(${_dt}ms)"

_t0=$(now_ms)
p3_run "$USLEEP_BIN:$PATH" 5 ok unreachable 80000 0 >/dev/null 2>"$TEST_ROOT/p3_unreach.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 10 ] || fail "p3-unreach-rc($_rc)"
grep -Fqx 'EARLY_EXIT_UNREACHABLE' "$P3_EVENT_LOG" || fail p3-unreach-not-reached
p3_assert_child_settled p3-unreach
[ "$_dt" -lt 1000 ] || fail "p3-unreach-too-slow(${_dt}ms)"
ok early-child-exit-classifications

# 5. TERM-resistant child respects ~1s grace window then escalates to SIGKILL.
_t0=$(now_ms)
_out=$(p3_run "$USLEEP_BIN:$PATH" 3 ok publish 0 1 2>"$TEST_ROOT/p3_resist.stderr")
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail "p3-resist-rc($_rc)"
printf '%s' "$_out" | awk -F '\t' -v k="$HOST_KEY" -v f="$HOST_FP" \
  '$1 == "ssh-ed25519" && $2 == k && $3 == f {ok=1} END {exit ok ? 0 : 1}' || fail p3-resist-tuple
grep -Fqx 'TERM_IGNORED_ARMED' "$P3_EVENT_LOG" || fail p3-resist-not-armed
p3_assert_child_settled p3-resist
[ "$_dt" -ge 900 ] && [ "$_dt" -lt 2500 ] || fail "p3-resist-grace-bound(${_dt}ms)"
ok term-resistant-child-escalates-to-kill

# 6. Interruption (SIGTERM) during acquisition cleans up child and workspace promptly.
: > "$FAKE_USLEEP_LOG"
: > "$P3_EVENT_LOG"
rm -f "$P3_PID_LOG" "$P3_HOME_LOG" "$P3_SHELL_LOG"
(
  export PATH="$USLEEP_BIN:$PATH" \
    MERV_BASE="$PROBE_BASE" MERV_STATE_ROOT="$TEST_ROOT/state" \
    MERV_SSH_TRUST_TEST_MODE=1 MERV_SSH_CLIENT="$P3_CLIENT" \
    MERV_SSH_CONNECT_TIMEOUT=6 FAKE_USLEEP_LOG="$FAKE_USLEEP_LOG" \
    FAKE_USLEEP_MODE=ok FAKE_PROBE_HOST="$FAKE_PROBE_HOST" \
    FAKE_PROBE_KEY="$HOST_KEY" FAKE_PROBE_FP="$HOST_FP" \
    P3_PID_LOG="$P3_PID_LOG" P3_HOME_LOG="$P3_HOME_LOG" \
    P3_SHELL_LOG="$P3_SHELL_LOG" P3_EVENT_LOG="$P3_EVENT_LOG" \
    P3_MODE=hang P3_DELAY_US=0 P3_IGNORE_TERM=0
  if [ "$PROBE_SH_MODE" = "busybox" ]; then
    exec "$PROBE_SH_EXE" sh "$PROBE_BASE/functions/ssh_hostkey_probe.sh" \
      'NODE1@198.51.100.10:22' 198.51.100.10 22
  else
    exec /bin/sh "$PROBE_BASE/functions/ssh_hostkey_probe.sh" \
      'NODE1@198.51.100.10:22' 198.51.100.10 22
  fi
) >"$TEST_ROOT/p3_int.stdout" 2>"$TEST_ROOT/p3_int.stderr" &
_int_probe_pid=$!
_wait_ready=0
while [ "$_wait_ready" -lt 40 ]; do
  grep -Fqx 'HANG_READY' "$P3_EVENT_LOG" 2>/dev/null && break
  "$BB_BIN" usleep 50000
  _wait_ready=$((_wait_ready + 1))
done
grep -Fqx 'HANG_READY' "$P3_EVENT_LOG" || { kill -9 "$_int_probe_pid" 2>/dev/null || :; fail p3-int-never-ready; }
_t0=$(now_ms)
kill -TERM "$_int_probe_pid" 2>/dev/null || fail p3-int-send-term
wait "$_int_probe_pid"
_int_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_int_rc" -eq 143 ] || fail "p3-int-rc($_int_rc)"
grep -Fq '[WARN] SSH host-key probe interrupted (rc=143)' "$TEST_ROOT/p3_int.stderr" || fail p3-int-warn-missing
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-int-child-term-missing
p3_assert_child_settled p3-int
[ ! -e "/tmp/mervlan_tmp/ssh_hostkey_probe.$_int_probe_pid" ] || fail p3-int-workspace-leaked
[ "$_dt" -lt 1000 ] || fail "p3-int-too-slow(${_dt}ms)"
ok interruption-cleans-up-child-and-workspace

# 7. Unverifiable process identity retains recovery workspace and never signals child.
FAULT_ID_BASE="$TEST_ROOT/fault-id-base"
cp -r "$PROBE_BASE" "$FAULT_ID_BASE" || fail fault-id-copy
FAULT_ID_LOG="$TEST_ROOT/fault-id.log"
cat >> "$FAULT_ID_BASE/settings/lib_identity.sh" <<'EOF'
merv_identity_proc_start() {
  if [ "${FAULT_ID_MODE:-}" = "start-fail" ]; then
    printf 'FAULT_START_FAIL_REACHED\n' >> "$FAULT_ID_LOG"
    return 1
  fi
  _mi_pid="${1:-$$}"
  _mi_root="${2:-/proc}"
  merv_identity_positive_uint "$_mi_pid" || return 1
  _mi_line=$(cat "$_mi_root/$_mi_pid/stat" 2>/dev/null) || return 1
  case "$_mi_line" in *") "*) _mi_tail=${_mi_line##*) } ;; *) return 1 ;; esac
  _mi_start=$(printf '%s\n' "$_mi_tail" | awk '{print $20}')
  merv_identity_positive_uint "$_mi_start" || return 1
  printf '%s\n' "$_mi_start"
}
merv_identity_matches() {
  if [ "${FAULT_ID_MODE:-}" = "match-fail" ]; then
    printf 'FAULT_MATCH_FAIL_REACHED\n' >> "$FAULT_ID_LOG"
    return 1
  fi
  if [ "${FAULT_ID_MODE:-}" = "post-term-fail" ]; then
    _fm_n=$(wc -l < "$FAULT_ID_LOG" 2>/dev/null | tr -d '[:space:]')
    if [ "${_fm_n:-0}" -ge 1 ]; then
      printf 'FAULT_MATCH_POST_FAIL\n' >> "$FAULT_ID_LOG"
      return 1
    fi
    printf 'FAULT_MATCH_PRE_OK\n' >> "$FAULT_ID_LOG"
  fi
  if [ "${FAULT_ID_MODE:-}" = "transient-mid-fail" ]; then
    _fm_now=$(awk '{printf "%.0f\n", $1 * 1000}' /proc/uptime)
    if [ ! -s "$FAULT_ID_LOG" ]; then
      printf 'FAULT_TRANSIENT_PRE_OK %s\n' "$_fm_now" >> "$FAULT_ID_LOG"
    else
      _fm_t0=$(awk 'NR == 1 {print $2}' "$FAULT_ID_LOG" 2>/dev/null)
      _fm_age=$(( _fm_now - ${_fm_t0:-0} ))
      if [ "$_fm_age" -ge 100 ] && [ "$_fm_age" -lt 850 ]; then
        printf 'FAULT_TRANSIENT_MID_FAIL %s\n' "$_fm_age" >> "$FAULT_ID_LOG"
        return 1
      fi
      printf 'FAULT_TRANSIENT_FINAL_OK %s\n' "$_fm_age" >> "$FAULT_ID_LOG"
    fi
  fi
  _mi_pid="$1"
  _mi_expected="$2"
  merv_identity_positive_uint "$_mi_pid" || return 1
  merv_identity_positive_uint "$_mi_expected" || return 1
  _mi_actual=$(merv_identity_proc_start "$_mi_pid" "${3:-/proc}") || return 1
  [ "$_mi_actual" = "$_mi_expected" ] || return 1
  [ "${3:-/proc}" != "/proc" ] || kill -0 "$_mi_pid" 2>/dev/null
}
EOF

# 7a: Startup identity capture failure -> exit 4, recovery workspace retained, child not signaled.
: > "$FAULT_ID_LOG"
FAULT_ID_MODE=start-fail FAULT_ID_LOG="$FAULT_ID_LOG" \
  p3_run "$USLEEP_BIN:$PATH" 2 ok hang 0 0 "$FAULT_ID_BASE" >/dev/null 2>"$TEST_ROOT/p3_id_start.stderr"
_rc=$?
_wait_pid=0
while [ ! -s "$P3_PID_LOG" ] && [ "$_wait_pid" -lt 10 ]; do
  "$BB_BIN" usleep 20000
  _wait_pid=$((_wait_pid + 1))
done
_unv_pid=$(cat "$P3_PID_LOG" 2>/dev/null || printf '')
_unv_alive=0
[ -n "$_unv_pid" ] && kill -0 "$_unv_pid" 2>/dev/null && _unv_alive=1
[ -n "$_unv_pid" ] && kill -9 "$_unv_pid" 2>/dev/null || :
_unv_ws=$(awk '/retained recovery workspace / {print $NF; exit}' "$TEST_ROOT/p3_id_start.stderr" 2>/dev/null)
[ "$_rc" -eq 4 ] || fail "p3-id-start-rc($_rc)"
grep -Fqx 'FAULT_START_FAIL_REACHED' "$FAULT_ID_LOG" || fail p3-id-start-fault-not-reached
[ "$_unv_alive" -eq 1 ] || fail p3-id-start-signaled-child
grep -Fq 'TERM_RECEIVED' "$P3_EVENT_LOG" && fail p3-id-start-sent-term
[ -n "$_unv_ws" ] && [ -f "$_unv_ws/recovery.pending" ] || fail p3-id-start-no-recovery-marker
grep -Fqx 'child-identity-unverifiable' "$_unv_ws/recovery.pending" || fail p3-id-start-bad-marker
rm -rf "$_unv_ws"

# 7b: Cleanup identity mismatch (simulated PID reuse) -> never signals or waits on child, retains workspace.
: > "$FAULT_ID_LOG"
FAULT_ID_MODE=match-fail FAULT_ID_LOG="$FAULT_ID_LOG" \
  p3_run "$USLEEP_BIN:$PATH" 2 ok publish 0 0 "$FAULT_ID_BASE" >/dev/null 2>"$TEST_ROOT/p3_id_match.stderr"
_rc=$?
_unv_pid=$(cat "$P3_PID_LOG" 2>/dev/null || printf '')
_unv_alive=0
[ -n "$_unv_pid" ] && kill -0 "$_unv_pid" 2>/dev/null && _unv_alive=1
[ -n "$_unv_pid" ] && kill -9 "$_unv_pid" 2>/dev/null || :
_unv_ws=$(awk '/retained recovery workspace / {print $NF; exit}' "$TEST_ROOT/p3_id_match.stderr" 2>/dev/null)
[ "$_rc" -eq 0 ] || fail "p3-id-match-rc($_rc)"
grep -Fqx 'FAULT_MATCH_FAIL_REACHED' "$FAULT_ID_LOG" || fail p3-id-match-fault-not-reached
[ "$_unv_alive" -eq 1 ] || fail p3-id-match-signaled-child
grep -Fq 'TERM_RECEIVED' "$P3_EVENT_LOG" && fail p3-id-match-sent-term
[ -n "$_unv_ws" ] && [ -f "$_unv_ws/recovery.pending" ] || fail p3-id-match-no-recovery-marker
grep -Fqx 'child-identity-unverifiable' "$_unv_ws/recovery.pending" || fail p3-id-match-bad-marker
rm -rf "$_unv_ws"
ok unverifiable-child-identity-retains-recovery-workspace

# 7c: Identity matches before TERM, then becomes unverifiable afterward while
# child remains live -> bounded wait (never hangs in wait), no SIGKILL sent,
# recovery.pending written and workspace retained.
: > "$FAULT_ID_LOG"
_t0=$(now_ms)
FAULT_ID_MODE=post-term-fail FAULT_ID_LOG="$FAULT_ID_LOG" \
  p3_run "$USLEEP_BIN:$PATH" 3 ok publish 0 1 "$FAULT_ID_BASE" >/dev/null 2>"$TEST_ROOT/p3_id_post.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
_unv_pid=$(cat "$P3_PID_LOG" 2>/dev/null || printf '')
_unv_alive=0
[ -n "$_unv_pid" ] && kill -0 "$_unv_pid" 2>/dev/null && _unv_alive=1
[ -n "$_unv_pid" ] && kill -9 "$_unv_pid" 2>/dev/null || :
_unv_ws=$(awk '/retained recovery workspace / {print $NF; exit}' "$TEST_ROOT/p3_id_post.stderr" 2>/dev/null)
[ "$_rc" -eq 0 ] || fail "p3-id-post-rc($_rc)"
grep -Fqx 'FAULT_MATCH_PRE_OK' "$FAULT_ID_LOG" || fail p3-id-post-pre-ok-missing
grep -Fqx 'FAULT_MATCH_POST_FAIL' "$FAULT_ID_LOG" || fail p3-id-post-fail-not-reached
grep -Fqx 'TERM_IGNORED_ARMED' "$P3_EVENT_LOG" || fail p3-id-post-term-not-armed
[ "$_unv_alive" -eq 1 ] || fail p3-id-post-killed-unverifiable-child
[ "$_dt" -ge 900 ] && [ "$_dt" -lt 2800 ] || fail "p3-id-post-bound(${_dt}ms)"
[ -n "$_unv_ws" ] && [ -f "$_unv_ws/recovery.pending" ] || fail p3-id-post-no-recovery-marker
grep -Fqx 'child-identity-unverifiable' "$_unv_ws/recovery.pending" || fail p3-id-post-bad-marker
p3_assert_interpreter p3-id-post
rm -rf "$_unv_ws"
ok post-term-unverifiable-identity-retains-recovery-workspace

# 7d: Cleanup grace window is not shortened by intermediate identity checks:
# - A child that exits gracefully on TERM after 500ms completes without SIGKILL.
# - A TERM-resistant child receives the full ~1s grace window before SIGKILL
#   even when intermediate identity checks (100..850ms) would fail.
: > "$FAULT_ID_LOG"
_t0=$(now_ms)
P3_TERM_DELAY_US=500000 FAULT_ID_MODE=transient-mid-fail FAULT_ID_LOG="$FAULT_ID_LOG" \
  p3_run "$USLEEP_BIN:$PATH" 3 ok publish 0 0 "$FAULT_ID_BASE" >/dev/null 2>"$TEST_ROOT/p3_grace_exit.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail "p3-grace-exit-rc($_rc)"
grep -Fqx 'TERM_RECEIVED' "$P3_EVENT_LOG" || fail p3-grace-exit-no-term
grep -Fqx 'GRACEFUL_TERM_EXIT' "$P3_EVENT_LOG" || fail p3-grace-exit-killed-early
p3_assert_child_settled p3-grace-exit
[ "$_dt" -ge 450 ] && [ "$_dt" -lt 1500 ] || fail "p3-grace-exit-bound(${_dt}ms)"

: > "$FAULT_ID_LOG"
_t0=$(now_ms)
FAULT_ID_MODE=transient-mid-fail FAULT_ID_LOG="$FAULT_ID_LOG" \
  p3_run "$USLEEP_BIN:$PATH" 3 ok publish 0 1 "$FAULT_ID_BASE" >/dev/null 2>"$TEST_ROOT/p3_grace_kill.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
[ "$_rc" -eq 0 ] || fail "p3-grace-kill-rc($_rc)"
grep -q '^FAULT_TRANSIENT_PRE_OK ' "$FAULT_ID_LOG" || fail p3-grace-kill-pre-ok-missing
grep -q '^FAULT_TRANSIENT_FINAL_OK ' "$FAULT_ID_LOG" || fail p3-grace-kill-final-ok-missing
grep -q '^FAULT_TRANSIENT_MID_FAIL ' "$FAULT_ID_LOG" && fail p3-grace-kill-unexpected-mid-check
p3_assert_child_settled p3-grace-kill
[ "$_dt" -ge 900 ] && [ "$_dt" -lt 2500 ] || fail "p3-grace-kill-bound(${_dt}ms)"
ok cleanup-grace-window-preserved-without-premature-kill

# 8. Failing and missing short-sleep support falls back cleanly to sleep 1 without multiplying timeout.
# 8a: Immediate usleep failure latches after 1 attempt and completes 1s timeout cleanly.
_t0=$(now_ms)
p3_run "$USLEEP_BIN:$PATH" 1 fail hang 0 0 >/dev/null 2>"$TEST_ROOT/p3_usleep_fail.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
_calls=$(wc -l < "$FAKE_USLEEP_LOG" | tr -d '[:space:]')
[ "$_rc" -eq 5 ] || fail "p3-usleep-fail-rc($_rc)"
[ "$_calls" -eq 1 ] || fail "p3-usleep-fail-not-latched(calls=$_calls)"
p3_assert_child_settled p3-usleep-fail
[ "$_dt" -ge 900 ] && [ "$_dt" -lt 3500 ] || fail "p3-usleep-fail-bound(${_dt}ms)"

# 8b: Mid-wait usleep failure (succeeds twice, then fails) latches and preserves 2s timeout bound.
_t0=$(now_ms)
p3_run "$USLEEP_BIN:$PATH" 2 fail-after-2 hang 0 0 >/dev/null 2>"$TEST_ROOT/p3_usleep_mid.stderr"
_rc=$?
_dt=$(( $(now_ms) - _t0 ))
_calls=$(wc -l < "$FAKE_USLEEP_LOG" | tr -d '[:space:]')
[ "$_rc" -eq 5 ] || fail "p3-usleep-mid-rc($_rc)"
[ "$_calls" -eq 3 ] || fail "p3-usleep-mid-not-latched(calls=$_calls)"
p3_assert_child_settled p3-usleep-mid
[ "$_dt" -ge 1800 ] && [ "$_dt" -lt 4500 ] || fail "p3-usleep-mid-bound(${_dt}ms)"

# 8c: Truly absent usleep provider (native Dash PATH without usleep).
if ! type usleep >/dev/null 2>&1; then
  _t0=$(now_ms)
  p3_run "$PATH" 1 ok hang 0 0 >/dev/null 2>"$TEST_ROOT/p3_usleep_absent.stderr"
  _rc=$?
  _dt=$(( $(now_ms) - _t0 ))
  [ "$_rc" -eq 5 ] || fail "p3-usleep-absent-rc($_rc)"
  p3_assert_child_settled p3-usleep-absent
  [ "$_dt" -ge 900 ] && [ "$_dt" -lt 3500 ] || fail "p3-usleep-absent-bound(${_dt}ms)"
fi
ok missing-and-failing-short-sleep-fallback

printf 'SSH_HOSTKEY_PROBE_REGRESSION_OK\n'

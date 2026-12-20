#!/bin/sh
# GROUP=SSH
# COLLISION=2
# PRIORITY=3
# Focused deterministic workspace isolation and ownership tests for:
#   - Defect A: settings/lib_ssh.sh merv_ssh_prepare_known_host()
#   - Defect B: settings/lib_ssh_trust.sh merv_ssh_trust_derive_fingerprint()
#
# Runs cleanly under Dash (/bin/sh) and BusyBox ash, including baseline
# negative controls that demonstrate the original defects under the same
# deterministic interleaving conditions.

set -u

BASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd) || exit 1
BASELINE_COMMIT="8abb4352792fe18f426b32174754154e68d4aae9"

TEST_ROOT="/tmp/mervlan_tmp/selftest.ssh-ws-iso.$$"
umask 077
rm -rf "$TEST_ROOT" 2>/dev/null || :
mkdir -p "$TEST_ROOT" || exit 1
trap 'chmod -R u+rwx "$TEST_ROOT" 2>/dev/null || :; rm -rf "$TEST_ROOT" 2>/dev/null || :' 0 1 2 3 15

REAL_MKDIR=$(command -v mkdir)
REAL_CHMOD=$(command -v chmod)
REAL_MV=$(command -v mv)
REAL_RM=$(command -v rm)
REAL_RMDIR=$(command -v rmdir)
REAL_BASE64=$(command -v base64)
REAL_OPENSSL=$(command -v openssl)
REAL_SHA256SUM=$(command -v sha256sum)
REAL_PY=$(command -v python3 2>/dev/null || printf '')

PASS_COUNT=0

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

ok() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'PASS: %s\n' "$*"
}

wait_for_file() {
  _wff_path="$1"
  _wff_ticks="${2:-100}"
  _wff_i=0
  while [ "$_wff_i" -lt "$_wff_ticks" ]; do
    [ -e "$_wff_path" ] && return 0
    if [ -n "$REAL_PY" ]; then
      "$REAL_PY" -c 'import time; time.sleep(0.05)'
    else
      sleep 1
    fi
    _wff_i=$((_wff_i + 1))
  done
  return 1
}

perm_octal() {
  stat -c '%a' "$1" 2>/dev/null
}

# Three distinct valid synthetic OpenSSH ssh-ed25519 public keys
KEY_A="AAAAC3NzaC1lZDI1NTE5AAAAIAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEB"
KEY_B="AAAAC3NzaC1lZDI1NTE5AAAAIAICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgIC"
KEY_C="AAAAC3NzaC1lZDI1NTE5AAAAIAMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMDAwMD"

# Independently calculate expected SHA-256 fingerprints without calling
# merv_ssh_trust_derive_fingerprint().
calc_expected_fp() {
  if [ -n "$REAL_PY" ]; then
    "$REAL_PY" - "$1" <<'PY'
import base64, hashlib, sys
raw = base64.b64decode(sys.argv[1])
fp = base64.b64encode(hashlib.sha256(raw).digest()).decode('ascii').rstrip('=')
print('SHA256:' + fp)
PY
  else
    _cef_b64=$(printf '%s' "$1" | "$REAL_BASE64" -d | "$REAL_OPENSSL" dgst -sha256 -binary | "$REAL_BASE64" | tr -d '\r\n=') || return 1
    printf 'SHA256:%s\n' "$_cef_b64"
  fi
}

EXPECTED_FP_A=$(calc_expected_fp "$KEY_A") || fail calc-fp-a
EXPECTED_FP_B=$(calc_expected_fp "$KEY_B") || fail calc-fp-b
EXPECTED_FP_C=$(calc_expected_fp "$KEY_C") || fail calc-fp-c
[ "$EXPECTED_FP_A" != "$EXPECTED_FP_B" ] || fail distinct-fps-ab
[ "$EXPECTED_FP_B" != "$EXPECTED_FP_C" ] || fail distinct-fps-bc

# Prepare baseline (pre-fix) production libraries for negative controls.
# Prefer the exact git baseline commit when available; fall back to an
# isolated patched copy reproducing the exact pre-fix defective logic if git
# history is absent (e.g., exported tarball).
BASELINE_DIR="$TEST_ROOT/baseline_src"
mkdir -p "$BASELINE_DIR" || fail baseline-dir
BASELINE_SOURCE="embedded-fallback"
if command -v git >/dev/null 2>&1 &&
   git -C "$BASE_DIR" rev-parse --verify "${BASELINE_COMMIT}^{commit}" >/dev/null 2>&1; then
  git -C "$BASE_DIR" show "${BASELINE_COMMIT}:settings/lib_ssh.sh" > "$BASELINE_DIR/lib_ssh.sh" || fail git-show-lib-ssh
  git -C "$BASE_DIR" show "${BASELINE_COMMIT}:settings/lib_ssh_trust.sh" > "$BASELINE_DIR/lib_ssh_trust.sh" || fail git-show-lib-ssh-trust
  BASELINE_SOURCE="git:${BASELINE_COMMIT}"
else
  cp "$BASE_DIR/settings/lib_ssh.sh" "$BASELINE_DIR/lib_ssh.sh" || fail copy-lib-ssh
  cp "$BASE_DIR/settings/lib_ssh_trust.sh" "$BASELINE_DIR/lib_ssh_trust.sh" || fail copy-lib-ssh-trust
  cat >> "$BASELINE_DIR/lib_ssh.sh" <<'EOF_PREFIX_A'
merv_ssh_prepare_known_host() {
  _mskh_node="$1"; _mskh_host="$2"; _mskh_port="$3"; _mskh_mac="$4"
  _mskh_canonical=$(merv_ssh_canonical_endpoint "$_mskh_node" "$_mskh_host") || return 1
  _mskh_node_id=$(merv_ssh_trust_node_id "$_mskh_node" "$_mskh_mac" "$_mskh_canonical" "$_mskh_port") || return 1
  if merv_ssh_precheck_trust_current "$_mskh_node_id" "$_mskh_host" "$_mskh_port" "$_mskh_mac"; then
    merv_ssh_precheck_trust_restore
  else
    merv_ssh_trust_find "$_mskh_node_id" || return 1
  fi
  [ -z "${MERV_SSH_KNOWN_HOME:-}" ] || merv_ssh_release_known_host || return 1
  [ -n "${MERV_SSH_BASE_HOME:-}" ] || merv_ssh_prepare_client_home || return 1
  _mskh_base="$MERV_SSH_BASE_HOME"
  case "$_mskh_base" in /*) ;; *) return 1 ;; esac
  case "$_mskh_base" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
  case "${MERV_SSH_KNOWN_HOME_SEQ:-}" in ''|*[!0-9]*) MERV_SSH_KNOWN_HOME_SEQ=0 ;; esac
  _mskh_try=0
  while [ "$_mskh_try" -lt 100 ]; do
    MERV_SSH_KNOWN_HOME_SEQ=$((MERV_SSH_KNOWN_HOME_SEQ + 1))
    _mskh_home="$_mskh_base/ssh_op.$$.${MERV_SSH_KNOWN_HOME_SEQ}"
    if mkdir "$_mskh_home" 2>/dev/null && mkdir "$_mskh_home/.ssh" 2>/dev/null; then
      break
    fi
    rm -rf "$_mskh_home" 2>/dev/null || :
    _mskh_try=$((_mskh_try + 1))
  done
  [ -d "$_mskh_home/.ssh" ] || return 1
  chmod 700 "$_mskh_home" "$_mskh_home/.ssh" 2>/dev/null || { rm -rf "$_mskh_home" 2>/dev/null || :; return 1; }
  _mskh_tmp="$_mskh_home/.ssh/known_hosts.tmp.$$.$MERV_SSH_KNOWN_HOME_SEQ"
  _mskh_host_token="$_mskh_host"
  [ "$_mskh_port" = 22 ] || _mskh_host_token="[$_mskh_host]:$_mskh_port"
  ( umask 077; printf '%s %s %s\n' "$_mskh_host_token" "$SSH_TRUST_ALGORITHM" "$SSH_TRUST_PUBLIC_KEY" > "$_mskh_tmp" ) 2>/dev/null || { rm -rf "$_mskh_home" 2>/dev/null || :; return 1; }
  chmod 600 "$_mskh_tmp" 2>/dev/null || { rm -rf "$_mskh_home" 2>/dev/null || :; return 1; }
  mv -f "$_mskh_tmp" "$_mskh_home/.ssh/known_hosts" 2>/dev/null || { rm -rf "$_mskh_home" 2>/dev/null || :; return 1; }
  MERV_SSH_KNOWN_HOME="$_mskh_home"
  MERV_SSH_HOME="$_mskh_home"
  HOME="$_mskh_home"
  export MERV_SSH_KNOWN_HOME MERV_SSH_HOME HOME
  return 0
}
EOF_PREFIX_A
  cat >> "$BASELINE_DIR/lib_ssh_trust.sh" <<'EOF_PREFIX_B'
merv_ssh_trust_derive_fingerprint() {
  _mstfp_alg="$1"; _mstfp_key="$2"
  merv_ssh_trust_algorithm_valid "$_mstfp_alg" && merv_ssh_trust_key_valid "$_mstfp_key" || return 1
  merv_ssh_trust_root_valid || return 1
  merv_ssh_trust_path_valid "$MERV_SSH_TRUST_STAGING_ROOT" || return 1
  [ -d "$MERV_SSH_TRUST_STAGING_ROOT" ] || return 1
  _mstfp_has_base64=0; merv_has base64 && _mstfp_has_base64=1
  _mstfp_has_openssl=0; merv_has openssl && _mstfp_has_openssl=1
  [ "$_mstfp_has_base64" -eq 1 ] || [ "$_mstfp_has_openssl" -eq 1 ] || return 1
  _mstfp_file="$MERV_SSH_TRUST_STAGING_ROOT/fingerprint.$$"
  if [ "$_mstfp_has_base64" -eq 1 ]; then
    printf '%s' "$_mstfp_key" | base64 -d > "$_mstfp_file" 2>/dev/null || { _merv_ssh_trust_cleanup_fp_files "$_mstfp_file"; return 1; }
  else
    printf '%s' "$_mstfp_key" | openssl base64 -d -A > "$_mstfp_file" 2>/dev/null || { _merv_ssh_trust_cleanup_fp_files "$_mstfp_file"; return 1; }
  fi
  [ -s "$_mstfp_file" ] || { _merv_ssh_trust_cleanup_fp_files "$_mstfp_file"; return 1; }
  _mstfp_digest="$MERV_SSH_TRUST_STAGING_ROOT/digest.$$"
  openssl dgst -sha256 -binary "$_mstfp_file" > "$_mstfp_digest" 2>/dev/null || { _merv_ssh_trust_cleanup_fp_files "$_mstfp_file" "$_mstfp_digest"; return 1; }
  _mstfp_b64=$(base64 "$_mstfp_digest" 2>/dev/null | tr -d '\r\n=') || { _merv_ssh_trust_cleanup_fp_files "$_mstfp_file" "$_mstfp_digest"; return 1; }
  _merv_ssh_trust_cleanup_fp_files "$_mstfp_file" "$_mstfp_digest" >/dev/null 2>&1 || return 1
  [ -n "$_mstfp_b64" ] || return 1
  printf 'SHA256:%s\n' "$_mstfp_b64"
}
EOF_PREFIX_B
fi

# Build a reusable enrolled 2-node trust database in $TEST_ROOT/trust_fixture
setup_trust_fixture() {
  _stf_root="$1"
  rm -rf "$_stf_root" 2>/dev/null || :
  mkdir -p "$_stf_root/pending" "$_stf_root/requests" "$_stf_root/staging" "$_stf_root/quarantine" || fail stf-mkdir
  (
    unset LIB_SSH_TRUST_LOADED
    export MERV_BASE="$BASE_DIR"
    export MERV_STATE_ROOT="$TEST_ROOT"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_stf_root"
    export MERV_SSH_TRUST_FILE="$_stf_root/known_hosts.v1"
    export MERV_SSH_TRUST_PENDING_ROOT="$_stf_root/pending"
    export MERV_SSH_TRUST_REQUESTS_ROOT="$_stf_root/requests"
    export MERV_SSH_TRUST_STAGING_ROOT="$_stf_root/staging"
    export MERV_SSH_TRUST_QUARANTINE_ROOT="$_stf_root/quarantine"
    export MERV_SSH_TRUST_LOCK_PATH="$_stf_root/state.lock"
    . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
    merv_ssh_trust_init || exit 1
    _st1=$(merv_ssh_trust_stage_record 1 "AA:BB:CC:DD:EE:01" "192.168.50.101" 22 ssh-ed25519 "$KEY_A" "$EXPECTED_FP_A") || exit 1
    merv_ssh_trust_publish_stage "$_st1" || exit 1
    _st2=$(merv_ssh_trust_stage_record 2 "AA:BB:CC:DD:EE:02" "192.168.50.102" 2222 ssh-ed25519 "$KEY_B" "$EXPECTED_FP_B") || exit 1
    merv_ssh_trust_publish_stage "$_st2" || exit 1
  ) || fail setup-trust-fixture
}

TRUST_FIXTURE="$TEST_ROOT/trust_fixture"
setup_trust_fixture "$TRUST_FIXTURE"

# Helper to load a specific lib_ssh.sh + lib_ssh_trust.sh pair inside a subshell
load_ssh_env() {
  _lse_lib_ssh="$1"
  _lse_lib_trust="$2"
  _lse_case_dir="$3"
  mkdir -p "$_lse_case_dir/home" "$_lse_case_dir/job/ssh" "$_lse_case_dir/trust/pending" \
    "$_lse_case_dir/trust/requests" "$_lse_case_dir/trust/staging" "$_lse_case_dir/trust/quarantine" || return 1
  cp "$TRUST_FIXTURE/known_hosts.v1" "$_lse_case_dir/trust/known_hosts.v1" || return 1
  chmod 600 "$_lse_case_dir/trust/known_hosts.v1" || return 1
  unset LIB_SSH_LOADED LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_VALIDATED_FILE MERV_SSH_TRUST_VALIDATED_DIGEST \
    MERV_SSH_TRUST_FIND_CACHE_NODE MERV_SSH_TRUST_FIND_CACHE_DIGEST \
    MERV_SSH_PRECHECK_TRUST_DIGEST MERV_SSH_PRECHECK_TRUST_NODE \
    MERV_SSH_KNOWN_HOME MERV_SSH_BASE_HOME MERV_SSH_KNOWN_HOME_SEQ MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_lse_case_dir"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_lse_case_dir/trust"
  export MERV_SSH_TRUST_FILE="$_lse_case_dir/trust/known_hosts.v1"
  export MERV_SSH_TRUST_PENDING_ROOT="$_lse_case_dir/trust/pending"
  export MERV_SSH_TRUST_REQUESTS_ROOT="$_lse_case_dir/trust/requests"
  export MERV_SSH_TRUST_STAGING_ROOT="$_lse_case_dir/trust/staging"
  export MERV_SSH_TRUST_QUARANTINE_ROOT="$_lse_case_dir/trust/quarantine"
  export MERV_SSH_TRUST_LOCK_PATH="$_lse_case_dir/trust/state.lock"
  export MERV_SSH_HOME="$_lse_case_dir/home"
  export MERV_NODE_JOB_DIR="$_lse_case_dir/job"
  export MERV_SSH_TMPDIR="$_lse_case_dir/job/ssh"
  . "$_lse_lib_trust" || return 1
  . "$_lse_lib_ssh" || return 1
  # Stub endpoint canonicalizer so prepare_known_host uses the supplied host directly
  merv_ssh_canonical_endpoint() { printf '%s\n' "$2"; }
}

# ============================================================================
# PART 1: DEFECT A — known_hosts workspace ownership
# ============================================================================

# Shared deterministic sibling-subshell interleaving driver for Defect A.
# mode=candidate expects full isolation & preservation; mode=baseline expects
# reproduction of the original deletion defect.
run_known_host_interleaving() {
  _rkhi_mode="$1"
  _rkhi_lib_ssh="$2"
  _rkhi_lib_trust="$3"
  _rkhi_dir="$TEST_ROOT/kh_interleave_${_rkhi_mode}"

  (
    load_ssh_env "$_rkhi_lib_ssh" "$_rkhi_lib_trust" "$_rkhi_dir" || exit 1
    _sync="$_rkhi_dir/sync"
    mkdir -p "$_sync" || exit 1
    MERV_SSH_KNOWN_HOME_SEQ=0

    # Worker A: acquires known_hosts for NODE1, signals a_ready, waits for b_released
    (
      merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01 || {
        printf 'A_PREPARE_FAIL\n' > "$_sync/a_status"
        : > "$_sync/a_ready"
        exit 1
      }
      printf '%s\n' "$MERV_SSH_KNOWN_HOME" > "$_sync/a_home"
      printf '%s\n' "$$" > "$_sync/a_pid"
      : > "$_sync/a_ready"
      wait_for_file "$_sync/b_released" 100 || { printf 'A_WAIT_TIMEOUT\n' > "$_sync/a_status"; exit 1; }

      if [ ! -d "$MERV_SSH_KNOWN_HOME/.ssh" ] || [ ! -f "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts" ]; then
        printf 'A_WORKSPACE_MISSING\n' > "$_sync/a_status"
        exit 1
      fi
      _a_kh=$(cat "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts" 2>/dev/null)
      _a_exp="192.168.50.101 ssh-ed25519 $KEY_A"
      if [ "$_a_kh" != "$_a_exp" ]; then
        printf 'A_CONTENT_MISMATCH:%s\n' "$_a_kh" > "$_sync/a_status"
        exit 1
      fi
      _a_p1=$(perm_octal "$MERV_SSH_KNOWN_HOME")
      _a_p2=$(perm_octal "$MERV_SSH_KNOWN_HOME/.ssh")
      _a_p3=$(perm_octal "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts")
      if [ "$_a_p1" != "700" ] || [ "$_a_p2" != "700" ] || [ "$_a_p3" != "600" ]; then
        printf 'A_PERM_BAD:%s:%s:%s\n' "$_a_p1" "$_a_p2" "$_a_p3" > "$_sync/a_status"
        exit 1
      fi
      _a_saved_home="$MERV_SSH_KNOWN_HOME"
      merv_ssh_release_known_host || { printf 'A_RELEASE_FAIL\n' > "$_sync/a_status"; exit 1; }
      if [ -e "$_a_saved_home" ]; then
        printf 'A_LEFTOVER\n' > "$_sync/a_status"
        exit 1
      fi
      if [ -n "${MERV_SSH_KNOWN_HOME:-}" ] || [ "$HOME" != "$MERV_SSH_BASE_HOME" ] || [ "$MERV_SSH_HOME" != "$MERV_SSH_BASE_HOME" ]; then
        printf 'A_HOME_RESTORE_BAD\n' > "$_sync/a_status"
        exit 1
      fi
      printf 'OK\n' > "$_sync/a_status"
      exit 0
    ) &
    _pid_a=$!

    # Worker B: waits for a_ready, allocates for NODE2 (same $$ and seq=0!),
    # verifies own workspace, releases own workspace, signals b_released.
    (
      wait_for_file "$_sync/a_ready" 100 || { printf 'B_WAIT_TIMEOUT\n' > "$_sync/b_status"; : > "$_sync/b_released"; exit 1; }
      printf '%s\n' "$$" > "$_sync/b_pid"
      if ! merv_ssh_prepare_known_host 2 192.168.50.102 2222 AA:BB:CC:DD:EE:02; then
        printf 'B_PREPARE_FAIL\n' > "$_sync/b_status"
        : > "$_sync/b_released"
        exit 1
      fi
      printf '%s\n' "$MERV_SSH_KNOWN_HOME" > "$_sync/b_home"
      _b_kh=$(cat "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts" 2>/dev/null)
      _b_exp="[192.168.50.102]:2222 ssh-ed25519 $KEY_B"
      if [ "$_b_kh" != "$_b_exp" ]; then
        printf 'B_CONTENT_MISMATCH:%s\n' "$_b_kh" > "$_sync/b_status"
        : > "$_sync/b_released"
        exit 1
      fi
      _b_p1=$(perm_octal "$MERV_SSH_KNOWN_HOME")
      _b_p2=$(perm_octal "$MERV_SSH_KNOWN_HOME/.ssh")
      _b_p3=$(perm_octal "$MERV_SSH_KNOWN_HOME/.ssh/known_hosts")
      if [ "$_b_p1" != "700" ] || [ "$_b_p2" != "700" ] || [ "$_b_p3" != "600" ]; then
        printf 'B_PERM_BAD:%s:%s:%s\n' "$_b_p1" "$_b_p2" "$_b_p3" > "$_sync/b_status"
        : > "$_sync/b_released"
        exit 1
      fi
      _b_saved_home="$MERV_SSH_KNOWN_HOME"
      merv_ssh_release_known_host || { printf 'B_RELEASE_FAIL\n' > "$_sync/b_status"; : > "$_sync/b_released"; exit 1; }
      if [ -e "$_b_saved_home" ] || [ -n "${MERV_SSH_KNOWN_HOME:-}" ] || [ "$HOME" != "$MERV_SSH_BASE_HOME" ]; then
        printf 'B_CLEANUP_BAD\n' > "$_sync/b_status"
        : > "$_sync/b_released"
        exit 1
      fi
      printf 'OK\n' > "$_sync/b_status"
      : > "$_sync/b_released"
      exit 0
    ) &
    _pid_b=$!

    wait "$_pid_a"; _rc_a=$?
    wait "$_pid_b"; _rc_b=$?

    _a_pid=$(cat "$_sync/a_pid" 2>/dev/null || printf '')
    _b_pid=$(cat "$_sync/b_pid" 2>/dev/null || printf '')
    [ -n "$_a_pid" ] && [ "$_a_pid" = "$_b_pid" ] || { printf 'PID_NOT_SHARED:%s:%s\n' "$_a_pid" "$_b_pid" >&2; exit 2; }

    _a_home=$(cat "$_sync/a_home" 2>/dev/null || printf '')
    _b_home=$(cat "$_sync/b_home" 2>/dev/null || printf '')
    _a_st=$(cat "$_sync/a_status" 2>/dev/null || printf 'MISSING')
    _b_st=$(cat "$_sync/b_status" 2>/dev/null || printf 'MISSING')

    if [ "$_rkhi_mode" = "baseline" ]; then
      # Original defect MUST reproduce: Worker B's failed mkdir ran rm -rf on Worker A's active workspace!
      [ "$_a_st" = "A_WORKSPACE_MISSING" ] || {
        printf 'BASELINE_EXPECTED_A_WORKSPACE_MISSING got a_st=%s b_st=%s a_home=%s b_home=%s\n' \
          "$_a_st" "$_b_st" "$_a_home" "$_b_home" >&2
        exit 1
      }
      exit 0
    fi

    [ "$_rc_a" -eq 0 ] && [ "$_rc_b" -eq 0 ] && [ "$_a_st" = "OK" ] && [ "$_b_st" = "OK" ] || {
      printf 'CANDIDATE_INTERLEAVE_FAIL rc_a=%s rc_b=%s a_st=%s b_st=%s\n' "$_rc_a" "$_rc_b" "$_a_st" "$_b_st" >&2
      exit 1
    }
    [ -n "$_a_home" ] && [ -n "$_b_home" ] && [ "$_a_home" != "$_b_home" ] || {
      printf 'CANDIDATE_SAME_HOME a=%s b=%s\n' "$_a_home" "$_b_home" >&2
      exit 1
    }
    exit 0
  )
}

run_known_host_interleaving baseline "$BASELINE_DIR/lib_ssh.sh" "$BASELINE_DIR/lib_ssh_trust.sh" || fail baseline-kh-interleave
ok "baseline-negative-control-known-host-interleave ($BASELINE_SOURCE)"

run_known_host_interleaving candidate "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" || fail candidate-kh-interleave
ok candidate-known-host-interleave-and-release

# Defect A: Existing candidate directory and sentinel contents remain unchanged
(
  _d="$TEST_ROOT/kh_sentinel"
  load_ssh_env "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" "$_d" || exit 1
  MERV_SSH_KNOWN_HOME_SEQ=0
  _occ="$MERV_SSH_BASE_HOME/ssh_op.$$.1"
  mkdir -p "$_occ/.ssh" || exit 1
  printf 'SENTINEL_KEEP_ME\n' > "$_occ/sentinel" || exit 1
  printf '192.0.2.99 ssh-ed25519 SENTINELKEY\n' > "$_occ/.ssh/known_hosts" || exit 1
  chmod 750 "$_occ" || exit 1
  merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01 || exit 1
  [ "$MERV_SSH_KNOWN_HOME" = "$MERV_SSH_BASE_HOME/ssh_op.$$.2" ] || exit 1
  [ "$(cat "$_occ/sentinel")" = "SENTINEL_KEEP_ME" ] || exit 1
  [ "$(cat "$_occ/.ssh/known_hosts")" = "192.0.2.99 ssh-ed25519 SENTINELKEY" ] || exit 1
  [ "$(perm_octal "$_occ")" = "750" ] || exit 1
  merv_ssh_release_known_host || exit 1
  [ -f "$_occ/sentinel" ] && [ ! -e "$MERV_SSH_BASE_HOME/ssh_op.$$.2" ] || exit 1
) || fail candidate-kh-sentinel-preserved
ok candidate-known-host-sentinel-preserved

# Defect A: All 100 candidate names occupied (baseline negative control + candidate)
run_known_host_exhaustion() {
  _rkhe_mode="$1"
  _rkhe_lib_ssh="$2"
  _rkhe_lib_trust="$3"
  _rkhe_dir="$TEST_ROOT/kh_exhaust_${_rkhe_mode}"

  (
    load_ssh_env "$_rkhe_lib_ssh" "$_rkhe_lib_trust" "$_rkhe_dir" || exit 1
    MERV_SSH_KNOWN_HOME_SEQ=0
    _i=1
    while [ "$_i" -le 100 ]; do
      _cand="$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}"
      mkdir -p "$_cand/.ssh" || exit 1
      printf 'OCCUPIED_%s\n' "$_i" > "$_cand/.ssh/known_hosts" || exit 1
      printf 'TAG_%s\n' "$_i" > "$_cand/sentinel" || exit 1
      _i=$((_i + 1))
    done

    merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01
    _prep_rc=$?

    if [ "$_rkhe_mode" = "baseline" ]; then
      # Original defect deletes candidates during the loop (re-creating or failing
      # destructively) or steals the 100th occupied workspace! Verify destruction/mutation occurred.
      _mutated=0
      _i=1
      while [ "$_i" -le 100 ]; do
        _cand="$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}"
        if [ ! -f "$_cand/sentinel" ] || [ "$(cat "$_cand/.ssh/known_hosts" 2>/dev/null)" != "OCCUPIED_${_i}" ]; then
          _mutated=1
          break
        fi
        _i=$((_i + 1))
      done
      [ "$_mutated" -eq 1 ] || { printf 'BASELINE_EXHAUSTION_DID_NOT_MUTATE rc=%s\n' "$_prep_rc" >&2; exit 1; }
      exit 0
    fi

    [ "$_prep_rc" -ne 0 ] || { printf 'CANDIDATE_EXHAUSTION_UNEXPECTED_SUCCESS\n' >&2; exit 1; }
    [ -z "${MERV_SSH_KNOWN_HOME:-}" ] || exit 1
    [ "$HOME" = "$MERV_SSH_BASE_HOME" ] && [ "$MERV_SSH_HOME" = "$MERV_SSH_BASE_HOME" ] || exit 1
    # Caller failure-path release must be a safe no-op and never remove an unacquired candidate
    merv_ssh_release_known_host || exit 1
    _i=1
    while [ "$_i" -le 100 ]; do
      _cand="$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}"
      [ -f "$_cand/sentinel" ] && [ "$(cat "$_cand/sentinel")" = "TAG_${_i}" ] || exit 1
      [ -f "$_cand/.ssh/known_hosts" ] && [ "$(cat "$_cand/.ssh/known_hosts")" = "OCCUPIED_${_i}" ] || exit 1
      _i=$((_i + 1))
    done
    exit 0
  )
}

run_known_host_exhaustion baseline "$BASELINE_DIR/lib_ssh.sh" "$BASELINE_DIR/lib_ssh_trust.sh" || fail baseline-kh-exhaustion
ok "baseline-negative-control-known-host-100-exhaustion ($BASELINE_SOURCE)"

run_known_host_exhaustion candidate "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" || fail candidate-kh-exhaustion
ok candidate-known-host-100-exhaustion

# Defect A (allocation-exhaustion false-acquisition): when candidate 100 exists
# with .ssh/ and cannot be removed (base dir 0500, inner .ssh 0700), baseline's
# final `[ -d "$_mskh_home/.ssh" ]` falsely succeeds and overwrites candidate 100's
# known_hosts; candidate explicitly requires atomic mkdir acquisition and fails closed.
run_known_host_false_acquire() {
  _rfa_mode="$1"
  _rfa_lib_ssh="$2"
  _rfa_lib_trust="$3"
  _rfa_dir="$TEST_ROOT/kh_false_acq_${_rfa_mode}"
  (
    load_ssh_env "$_rfa_lib_ssh" "$_rfa_lib_trust" "$_rfa_dir" || exit 1
    MERV_SSH_KNOWN_HOME_SEQ=0
    _i=1
    while [ "$_i" -le 100 ]; do
      _cand="$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}"
      mkdir -p "$_cand/.ssh" || exit 1
      printf 'PINNED_%s\n' "$_i" > "$_cand/.ssh/known_hosts" || exit 1
      chmod 700 "$_cand/.ssh" || exit 1
      chmod 500 "$_cand" || exit 1
      _i=$((_i + 1))
    done
    merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01
    _rc=$?
    _last_kh=$(cat "$MERV_SSH_BASE_HOME/ssh_op.$$.100/.ssh/known_hosts" 2>/dev/null || printf '')
    _last_perm=$(perm_octal "$MERV_SSH_BASE_HOME/ssh_op.$$.100")
    chmod 700 "$MERV_SSH_BASE_HOME"/ssh_op.$$.* 2>/dev/null || :
    if [ "$_rfa_mode" = "baseline" ]; then
      # Baseline falsely succeeds and hijacks/overwrites occupied ssh_op.$$.100!
      [ "$_rc" -eq 0 ] && [ "$_last_kh" = "192.168.50.101 ssh-ed25519 $KEY_A" ] || {
        printf 'BASELINE_FALSE_ACQUIRE_DID_NOT_REPRODUCE rc=%s last_kh=%s\n' "$_rc" "$_last_kh" >&2
        exit 1
      }
      exit 0
    fi
    [ "$_rc" -ne 0 ] && [ -z "${MERV_SSH_KNOWN_HOME:-}" ] && [ "$_last_kh" = "PINNED_100" ] && [ "$_last_perm" = "500" ] || {
      printf 'CANDIDATE_FALSE_ACQUIRE_FAIL rc=%s known_home=%s last_kh=%s perm=%s\n' "$_rc" "${MERV_SSH_KNOWN_HOME:-}" "$_last_kh" "$_last_perm" >&2
      exit 1
    }
    exit 0
  )
}

run_known_host_false_acquire baseline "$BASELINE_DIR/lib_ssh.sh" "$BASELINE_DIR/lib_ssh_trust.sh" || fail baseline-kh-false-acquire
ok "baseline-negative-control-known-host-exhaustion-false-acquire ($BASELINE_SOURCE)"

run_known_host_false_acquire candidate "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" || fail candidate-kh-false-acquire
ok candidate-known-host-exhaustion-no-false-acquire

# Defect A: Failed inner-directory creation (.ssh), chmod failure, and mv publication failure
# Uses executable wrappers + thin forwarding functions so BusyBox standalone applets
# cannot bypass fault injection, and verifies every fault injection was reached.
FAULT_LOG="$TEST_ROOT/fault_hits.log"
: > "$FAULT_LOG"

WRAP_BIN="$TEST_ROOT/wrap_bin"
mkdir -p "$WRAP_BIN" || fail wrap-bin

cat > "$WRAP_BIN/mkdir" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "inner_ssh_mkdir" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */ssh_op.*/.ssh)
        printf 'HIT:inner_ssh_mkdir\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
if [ "\${MERV_FAULT_MODE:-}" = "fp_mkdir_fail" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */fp.*)
        printf 'HIT:fp_mkdir_fail\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
exec '$REAL_MKDIR' "\$@"
EOF
chmod 700 "$WRAP_BIN/mkdir"

cat > "$WRAP_BIN/chmod" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "kh_chmod_tmp" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */.ssh/known_hosts.tmp.*)
        printf 'HIT:kh_chmod_tmp\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
exec '$REAL_CHMOD' "\$@"
EOF
chmod 700 "$WRAP_BIN/chmod"

cat > "$WRAP_BIN/mv" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "kh_mv_publish" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */.ssh/known_hosts)
        printf 'HIT:kh_mv_publish\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
exec '$REAL_MV' "\$@"
EOF
chmod 700 "$WRAP_BIN/mv"

cat > "$WRAP_BIN/rm" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "fp_cleanup_rm" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */fp.*/digest)
        printf 'HIT:fp_cleanup_rm\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
exec '$REAL_RM' "\$@"
EOF
chmod 700 "$WRAP_BIN/rm"

cat > "$WRAP_BIN/rmdir" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "fp_cleanup_rmdir" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */fp.*)
        printf 'HIT:fp_cleanup_rmdir\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
exec '$REAL_RMDIR' "\$@"
EOF
chmod 700 "$WRAP_BIN/rmdir"

cat > "$WRAP_BIN/base64" <<EOF
#!/bin/sh
case "\${MERV_FAULT_MODE:-}" in
  fp_decode_fail)
    for _a in "\$@"; do
      case "\$_a" in
        -d|-D)
          printf 'HIT:fp_decode_fail\n' >> "$FAULT_LOG"
          exit 1
          ;;
      esac
    done
    ;;
  fp_canon_mismatch)
    for _a in "\$@"; do
      case "\$_a" in
        */fp.*/fingerprint)
          printf 'HIT:fp_canon_mismatch\n' >> "$FAULT_LOG"
          printf 'AAAA\n'
          exit 0
          ;;
      esac
    done
    ;;
  fp_encode_fail)
    for _a in "\$@"; do
      case "\$_a" in
        */fp.*/digest)
          printf 'HIT:fp_encode_fail\n' >> "$FAULT_LOG"
          exit 1
          ;;
      esac
    done
    ;;
esac
exec '$REAL_BASE64' "\$@"
EOF
chmod 700 "$WRAP_BIN/base64"

cat > "$WRAP_BIN/openssl" <<EOF
#!/bin/sh
if [ "\${MERV_FAULT_MODE:-}" = "fp_digest_fail" ] && [ "\${1:-}" = "dgst" ]; then
  for _a in "\$@"; do
    case "\$_a" in
      */fp.*/fingerprint)
        printf 'HIT:fp_digest_fail\n' >> "$FAULT_LOG"
        exit 1
        ;;
    esac
  done
fi
if [ "\${MERV_FP_OVERLAP_ROLE:-}" = "A" ] && [ "\${1:-}" = "dgst" ] && [ "\${2:-}" = "-sha256" ]; then
  printf 'HIT:fp_overlap_pause_%s\n' "\${MERV_FP_OVERLAP_TAG:-unknown}" >> "$FAULT_LOG"
  : > "\${MERV_FP_BARRIER_DIR:?}/a_before_dgst"
  _i=0
  while [ "\$_i" -lt 100 ]; do
    [ -e "\${MERV_FP_BARRIER_DIR}/b_done" ] && break
    if [ -n "$REAL_PY" ]; then
      "$REAL_PY" -c 'import time; time.sleep(0.05)'
    else
      sleep 1
    fi
    _i=\$((_i + 1))
  done
fi
exec '$REAL_OPENSSL' "\$@"
EOF
chmod 700 "$WRAP_BIN/openssl"

cat > "$WRAP_BIN/sha256sum" <<EOF
#!/bin/sh
case "\${MERV_FAULT_MODE:-}" in
  fp_sha256sum_nonzero_after_valid)
    printf 'HIT:fp_sha256sum_nonzero_after_valid\n' >> "$FAULT_LOG"
    '$REAL_SHA256SUM' "\$@"
    exit 9
    ;;
  fp_sha256sum_nonhex_64)
    printf 'HIT:fp_sha256sum_nonhex_64\n' >> "$FAULT_LOG"
    printf 'zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz  %s\n' "\${1:-}"
    exit 0
    ;;
  fp_sha256sum_digest_create_fail)
    printf 'HIT:fp_sha256sum_digest_create_fail\n' >> "$FAULT_LOG"
    _wdir=\$(dirname -- "\$1")
    printf '' > "\$_wdir/digest" && '$REAL_CHMOD' 400 "\$_wdir/digest" || exit 1
    exec '$REAL_SHA256SUM' "\$@"
    ;;
  fp_sha256sum_success)
    printf 'HIT:fp_sha256sum_success\n' >> "$FAULT_LOG"
    exec '$REAL_SHA256SUM' "\$@"
    ;;
esac
exec '$REAL_SHA256SUM' "\$@"
EOF
chmod 700 "$WRAP_BIN/sha256sum"

# Helper to install BusyBox-safe forwarding functions to our executable wrappers
bind_wrappers() {
  mkdir() { "$WRAP_BIN/mkdir" "$@"; }
  chmod() { "$WRAP_BIN/chmod" "$@"; }
  mv() { "$WRAP_BIN/mv" "$@"; }
  rm() { "$WRAP_BIN/rm" "$@"; }
  rmdir() { "$WRAP_BIN/rmdir" "$@"; }
  base64() { "$WRAP_BIN/base64" "$@"; }
  openssl() { "$WRAP_BIN/openssl" "$@"; }
  sha256sum() { "$WRAP_BIN/sha256sum" "$@"; }
}

# Inner .ssh mkdir failure cleans ONLY acquired outer dir and preserves occupied candidate
(
  _d="$TEST_ROOT/kh_inner_mkdir_fail"
  load_ssh_env "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" "$_d" || exit 1
  MERV_SSH_KNOWN_HOME_SEQ=0
  _occ="$MERV_SSH_BASE_HOME/ssh_op.$$.1"
  "$REAL_MKDIR" -p "$_occ/.ssh" || exit 1
  printf 'KEEP_OCCUPIED\n' > "$_occ/sentinel" || exit 1
  export MERV_FAULT_MODE="inner_ssh_mkdir"
  bind_wrappers
  if merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01; then
    exit 1
  fi
  [ -z "${MERV_SSH_KNOWN_HOME:-}" ] || exit 1
  [ "$HOME" = "$MERV_SSH_BASE_HOME" ] || exit 1
  [ ! -e "$MERV_SSH_BASE_HOME/ssh_op.$$.2" ] || exit 1
  [ "$(cat "$_occ/sentinel")" = "KEEP_OCCUPIED" ] || exit 1
) || fail candidate-kh-inner-mkdir-fail
grep -Fq 'HIT:inner_ssh_mkdir' "$FAULT_LOG" || fail fault-not-reached-inner-mkdir
ok candidate-known-host-inner-mkdir-failure

# Publication chmod failure cleans ONLY acquired dir
(
  _d="$TEST_ROOT/kh_chmod_fail"
  load_ssh_env "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" "$_d" || exit 1
  MERV_SSH_KNOWN_HOME_SEQ=0
  export MERV_FAULT_MODE="kh_chmod_tmp"
  bind_wrappers
  if merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01; then
    exit 1
  fi
  [ -z "${MERV_SSH_KNOWN_HOME:-}" ] || exit 1
  [ "$HOME" = "$MERV_SSH_BASE_HOME" ] || exit 1
  [ ! -e "$MERV_SSH_BASE_HOME/ssh_op.$$.1" ] || exit 1
) || fail candidate-kh-chmod-fail
grep -Fq 'HIT:kh_chmod_tmp' "$FAULT_LOG" || fail fault-not-reached-kh-chmod
ok candidate-known-host-chmod-failure

# Publication mv failure cleans ONLY acquired dir
(
  _d="$TEST_ROOT/kh_mv_fail"
  load_ssh_env "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" "$_d" || exit 1
  MERV_SSH_KNOWN_HOME_SEQ=0
  export MERV_FAULT_MODE="kh_mv_publish"
  bind_wrappers
  if merv_ssh_prepare_known_host 1 192.168.50.101 22 AA:BB:CC:DD:EE:01; then
    exit 1
  fi
  [ -z "${MERV_SSH_KNOWN_HOME:-}" ] || exit 1
  [ "$HOME" = "$MERV_SSH_BASE_HOME" ] || exit 1
  [ ! -e "$MERV_SSH_BASE_HOME/ssh_op.$$.1" ] || exit 1
) || fail candidate-kh-mv-fail
grep -Fq 'HIT:kh_mv_publish' "$FAULT_LOG" || fail fault-not-reached-kh-mv
ok candidate-known-host-mv-failure

# Defect A: No SSH attempt (dbclient) after failed workspace acquisition across
# merv_ssh_exec_endpoint, merv_ssh_stream_file, and merv_ssh_stream_stdin
(
  _d="$TEST_ROOT/kh_no_ssh_after_fail"
  load_ssh_env "$BASE_DIR/settings/lib_ssh.sh" "$BASE_DIR/settings/lib_ssh_trust.sh" "$_d" || exit 1
  _dbc_log="$_d/dbclient_calls.log"
  : > "$_dbc_log"
  cat > "$_d/fake_dbclient" <<EOF
#!/bin/sh
printf 'DBCLIENT_CALLED:%s\n' "\$*" >> "$_dbc_log"
exit 0
EOF
  chmod 700 "$_d/fake_dbclient"
  printf 'DUMMY_KEY\n' > "$_d/ssh_key"
  chmod 600 "$_d/ssh_key"
  printf 'payload\n' > "$_d/payload.txt"

  export MERV_SSH_CLIENT="$_d/fake_dbclient"
  export MERV_SSH_SKIP_PING=1
  export MERV_SSH_CAPABILITY_PROVEN=1
  export SSH_KEY="$_d/ssh_key"
  merv_ssh_context_key_file() { printf '%s\n' "$_d/ssh_key"; }
  merv_ssh_node_mac() { printf 'AA:BB:CC:DD:EE:01\n'; }
  get_node_ssh_port() { printf '22\n'; }
  get_node_ssh_user() { printf 'admin\n'; }
  ssh_keys_effectively_installed() { return 0; }
  merv_node_resolve_endpoint() { printf '%s\n' "$2"; }

  # Occupy all 100 candidate slots for this shell PID
  MERV_SSH_KNOWN_HOME_SEQ=0
  _i=1
  while [ "$_i" -le 100 ]; do
    mkdir -p "$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}/.ssh" || exit 1
    printf 'KEEP_%s\n' "$_i" > "$MERV_SSH_BASE_HOME/ssh_op.$$.${_i}/keep" || exit 1
    _i=$((_i + 1))
  done

  merv_ssh_exec_endpoint 1 192.168.50.101 "echo hi" >/dev/null 2>&1
  _rc1=$?
  [ "$_rc1" -eq 5 ] || exit 1
  [ "${MERV_SSH_LAST_REASON:-}" = "known-host-publication-failed" ] || exit 1

  MERV_SSH_KNOWN_HOME_SEQ=0
  merv_ssh_stream_file 1 192.168.50.101 "$_d/payload.txt" "/tmp/remote_target" >/dev/null 2>&1
  _rc2=$?
  [ "$_rc2" -eq 5 ] || exit 1

  MERV_SSH_KNOWN_HOME_SEQ=0
  printf 'hi\n' | merv_ssh_stream_stdin 1 192.168.50.101 "cat >/dev/null" >/dev/null 2>&1
  _rc3=$?
  [ "$_rc3" -eq 5 ] || exit 1

  # Zero dbclient invocations must have occurred
  [ ! -s "$_dbc_log" ] || { cat "$_dbc_log" >&2; exit 1; }
  # Occupied candidates must still be intact
  [ "$(cat "$MERV_SSH_BASE_HOME/ssh_op.$$.1/keep")" = "KEEP_1" ] || exit 1
  [ "$(cat "$MERV_SSH_BASE_HOME/ssh_op.$$.100/keep")" = "KEEP_100" ] || exit 1
) || fail candidate-no-ssh-after-failed-acquisition
ok candidate-no-ssh-attempt-after-failed-acquisition

# ============================================================================
# PART 2: DEFECT B — fingerprint workspace isolation
# ============================================================================

# Deterministic overlap immediately before SHA-256 digest generation.
# Suspends Worker A at `openssl dgst -sha256 -binary`, lets sibling Worker B
# complete and clean up, then resumes Worker A.
run_fp_overlap() {
  _rfpo_mode="$1"
  _rfpo_lib_trust="$2"
  _rfpo_dir="$TEST_ROOT/fp_overlap_${_rfpo_mode}"
  mkdir -p "$_rfpo_dir/trust/staging" "$_rfpo_dir/barrier" || return 1

  (
    unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
    export MERV_BASE="$BASE_DIR"
    export MERV_STATE_ROOT="$_rfpo_dir"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_rfpo_dir/trust"
    export MERV_SSH_TRUST_STAGING_ROOT="$_rfpo_dir/trust/staging"
    export MERV_FP_BARRIER_DIR="$_rfpo_dir/barrier"
    export MERV_FP_OVERLAP_TAG="$_rfpo_mode"
    . "$_rfpo_lib_trust" || exit 1
    bind_wrappers
    MERV_SSH_TRUST_FP_SEQ=0

    # Worker A: pauses immediately before openssl dgst -sha256 -binary
    (
      export MERV_FP_OVERLAP_ROLE="A"
      printf '%s\n' "$$" > "$_rfpo_dir/barrier/a_pid"
      _fp_a=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>"$_rfpo_dir/a.err")
      _rc_a=$?
      printf '%s\n' "$_rc_a" > "$_rfpo_dir/barrier/a_rc"
      printf '%s\n' "$_fp_a" > "$_rfpo_dir/barrier/a_fp"
      exit 0
    ) &
    _pid_a=$!

    # Worker B: waits until Worker A is suspended before digest, then completes & cleans up
    (
      unset MERV_FP_OVERLAP_ROLE
      wait_for_file "$_rfpo_dir/barrier/a_before_dgst" 100 || { : > "$_rfpo_dir/barrier/b_done"; exit 1; }
      printf '%s\n' "$$" > "$_rfpo_dir/barrier/b_pid"
      _fp_b=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_B" 2>"$_rfpo_dir/b.err")
      _rc_b=$?
      printf '%s\n' "$_rc_b" > "$_rfpo_dir/barrier/b_rc"
      printf '%s\n' "$_fp_b" > "$_rfpo_dir/barrier/b_fp"
      if [ "$_rfpo_mode" = "candidate" ]; then
        # Verify Worker A's private workspace still exists intact after Worker B cleaned up
        [ -s "$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.1/fingerprint" ] || printf 'A_DIR_MISSING\n' > "$_rfpo_dir/barrier/b_check"
        [ ! -e "$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.2" ] || printf 'B_DIR_LEFTOVER\n' > "$_rfpo_dir/barrier/b_check"
      fi
      : > "$_rfpo_dir/barrier/b_done"
      exit 0
    ) &
    _pid_b=$!

    wait "$_pid_a"
    wait "$_pid_b"

    _a_pid=$(cat "$_rfpo_dir/barrier/a_pid" 2>/dev/null || printf '')
    _b_pid=$(cat "$_rfpo_dir/barrier/b_pid" 2>/dev/null || printf '')
    [ -n "$_a_pid" ] && [ "$_a_pid" = "$_b_pid" ] || exit 2

    _a_rc=$(cat "$_rfpo_dir/barrier/a_rc" 2>/dev/null || printf '99')
    _b_rc=$(cat "$_rfpo_dir/barrier/b_rc" 2>/dev/null || printf '99')
    _a_fp=$(cat "$_rfpo_dir/barrier/a_fp" 2>/dev/null || printf '')
    _b_fp=$(cat "$_rfpo_dir/barrier/b_fp" 2>/dev/null || printf '')

    if [ "$_rfpo_mode" = "baseline" ]; then
      # Original defect MUST reproduce: Worker A fails (nonzero rc) because Worker B deleted fingerprint.$$
      [ "$_b_rc" -eq 0 ] && [ "$_b_fp" = "$EXPECTED_FP_B" ] || exit 1
      [ "$_a_rc" -ne 0 ] || {
        printf 'BASELINE_FP_OVERLAP_UNEXPECTEDLY_PASSED a_fp=%s\n' "$_a_fp" >&2
        exit 1
      }
      exit 0
    fi

    [ "$_a_rc" -eq 0 ] && [ "$_b_rc" -eq 0 ] || {
      printf 'CANDIDATE_FP_OVERLAP_FAIL a_rc=%s b_rc=%s\n' "$_a_rc" "$_b_rc" >&2
      exit 1
    }
    [ "$_a_fp" = "$EXPECTED_FP_A" ] && [ "$_b_fp" = "$EXPECTED_FP_B" ] || {
      printf 'CANDIDATE_FP_MISMATCH a=%s(exp %s) b=%s(exp %s)\n' "$_a_fp" "$EXPECTED_FP_A" "$_b_fp" "$EXPECTED_FP_B" >&2
      exit 1
    }
    [ ! -e "$_rfpo_dir/barrier/b_check" ] || { cat "$_rfpo_dir/barrier/b_check" >&2; exit 1; }
    _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
    [ -z "$_left" ] || { printf 'CANDIDATE_FP_LEFTOVERS:%s\n' "$_left" >&2; exit 1; }
    exit 0
  )
}

run_fp_overlap baseline "$BASELINE_DIR/lib_ssh_trust.sh" || fail baseline-fp-overlap
grep -Fq 'HIT:fp_overlap_pause_baseline' "$FAULT_LOG" || fail fault-not-reached-fp-overlap-baseline
ok "baseline-negative-control-fingerprint-overlap ($BASELINE_SOURCE)"

run_fp_overlap candidate "$BASE_DIR/settings/lib_ssh_trust.sh" || fail candidate-fp-overlap
grep -Fq 'HIT:fp_overlap_pause_candidate' "$FAULT_LOG" || fail fault-not-reached-fp-overlap-candidate
ok candidate-fingerprint-overlap-isolation

# Defect B: Nested command substitutions AND separate concurrent processes
(
  _d="$TEST_ROOT/fp_nested_and_procs"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1

  # Nested command substitutions
  _nested=$(printf '%s|%s' \
    "$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A")" \
    "$(printf '%s|%s' "$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_B")" "$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_C")")") || exit 1
  [ "$_nested" = "${EXPECTED_FP_A}|${EXPECTED_FP_B}|${EXPECTED_FP_C}" ] || exit 1

  # Separate concurrent processes (distinct PIDs)
  sh -c '. "$1"; merv_ssh_trust_derive_fingerprint ssh-ed25519 "$2"' _ "$BASE_DIR/settings/lib_ssh_trust.sh" "$KEY_A" > "$_d/p1.out" &
  _p1=$!
  sh -c '. "$1"; merv_ssh_trust_derive_fingerprint ssh-ed25519 "$2"' _ "$BASE_DIR/settings/lib_ssh_trust.sh" "$KEY_B" > "$_d/p2.out" &
  _p2=$!
  sh -c '. "$1"; merv_ssh_trust_derive_fingerprint ssh-ed25519 "$2"' _ "$BASE_DIR/settings/lib_ssh_trust.sh" "$KEY_C" > "$_d/p3.out" &
  _p3=$!
  wait "$_p1" && wait "$_p2" && wait "$_p3" || exit 1
  [ "$(cat "$_d/p1.out")" = "$EXPECTED_FP_A" ] || exit 1
  [ "$(cat "$_d/p2.out")" = "$EXPECTED_FP_B" ] || exit 1
  [ "$(cat "$_d/p3.out")" = "$EXPECTED_FP_C" ] || exit 1
  _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
  [ -z "$_left" ] || exit 1
) || fail candidate-fp-nested-and-procs
ok candidate-fingerprint-nested-cmdsub-and-separate-procs

# Defect B: Collision/exhaustion (all 100 fp.$$.1..100 occupied) and allocation failure
(
  _d="$TEST_ROOT/fp_exhaust_and_alloc"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
  MERV_SSH_TRUST_FP_SEQ=0
  _i=1
  while [ "$_i" -le 100 ]; do
    mkdir "$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.${_i}" || exit 1
    printf 'FP_OCC_%s\n' "$_i" > "$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.${_i}/sentinel" || exit 1
    _i=$((_i + 1))
  done
  _out=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>/dev/null)
  _rc=$?
  [ "$_rc" -ne 0 ] && [ -z "$_out" ] || exit 1
  _i=1
  while [ "$_i" -le 100 ]; do
    [ "$(cat "$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.${_i}/sentinel")" = "FP_OCC_${_i}" ] || exit 1
    _i=$((_i + 1))
  done
) || fail candidate-fp-100-exhaustion
ok candidate-fingerprint-100-exhaustion

(
  _d="$TEST_ROOT/fp_mkdir_fail"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
  export MERV_FAULT_MODE="fp_mkdir_fail"
  bind_wrappers
  _out=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>/dev/null)
  _rc=$?
  [ "$_rc" -ne 0 ] && [ -z "$_out" ] || exit 1
  _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
  [ -z "$_left" ] || exit 1
) || fail candidate-fp-mkdir-fail
grep -Fq 'HIT:fp_mkdir_fail' "$FAULT_LOG" || fail fault-not-reached-fp-mkdir
ok candidate-fingerprint-allocation-failure

# Defect B: Decode, canonical-mismatch, digest, and encoding failures
for _fmode in fp_decode_fail fp_canon_mismatch fp_digest_fail fp_encode_fail; do
  (
    _d="$TEST_ROOT/fp_fault_${_fmode}"
    mkdir -p "$_d/trust/staging" || exit 1
    unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
    export MERV_BASE="$BASE_DIR"
    export MERV_STATE_ROOT="$_d"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_d/trust"
    export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
    . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
    export MERV_FAULT_MODE="$_fmode"
    bind_wrappers
    _out=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>/dev/null)
    _rc=$?
    [ "$_rc" -ne 0 ] && [ -z "$_out" ] || exit 1
    _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
    [ -z "$_left" ] || exit 1
  ) || fail "candidate-fp-fault-${_fmode}"
  grep -Fq "HIT:${_fmode}" "$FAULT_LOG" || fail "fault-not-reached-${_fmode}"
  ok "candidate-fingerprint-fault-${_fmode}"
done

# Defect B: Cleanup failures (rm failure AND rmdir failure) must fail closed with
# NO fingerprint emitted on stdout and error message on stderr.
for _cmode in fp_cleanup_rm fp_cleanup_rmdir; do
  (
    _d="$TEST_ROOT/fp_fault_${_cmode}"
    mkdir -p "$_d/trust/staging" || exit 1
    unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
    export MERV_BASE="$BASE_DIR"
    export MERV_STATE_ROOT="$_d"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_d/trust"
    export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
    . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
    export MERV_FAULT_MODE="$_cmode"
    bind_wrappers
    _out=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>"$_d/err.log")
    _rc=$?
    [ "$_rc" -ne 0 ] || exit 1
    [ -z "$_out" ] || { printf 'UNEXPECTED_FP_ON_CLEANUP_FAIL:%s\n' "$_out" >&2; exit 1; }
    grep -Fq '[ERROR] SSH trust fingerprint staging cleanup failed; evidence retained' "$_d/err.log" || exit 1
  ) || fail "candidate-fp-cleanup-${_cmode}"
  grep -Fq "HIT:${_cmode}" "$FAULT_LOG" || fail "fault-not-reached-${_cmode}"
  ok "candidate-fingerprint-cleanup-fail-${_cmode}"
done

# Defect B: Fallback paths (base64+openssl, openssl-only without base64,
# base64+sha256sum without openssl, and missing digest tool failure) + zero leftovers
(
  _d="$TEST_ROOT/fp_fallbacks"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1

  # 1. Default (base64 + openssl)
  _fp1=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A") || exit 1
  [ "$_fp1" = "$EXPECTED_FP_A" ] || exit 1

  # 2. OpenSSL-only fallback (no base64)
  merv_has() { [ "${1:-}" = base64 ] && return 1; type "$1" >/dev/null 2>&1; }
  _fp2=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_B") || exit 1
  [ "$_fp2" = "$EXPECTED_FP_B" ] || exit 1

  # 3. base64 + sha256sum fallback (no openssl)
  merv_has() { [ "${1:-}" = openssl ] && return 1; type "$1" >/dev/null 2>&1; }
  _fp3=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_C") || exit 1
  [ "$_fp3" = "$EXPECTED_FP_C" ] || exit 1

  # 4. Neither openssl nor sha256sum (must fail closed & clean up workspace)
  merv_has() {
    case "${1:-}" in openssl|sha256sum) return 1 ;; esac
    type "$1" >/dev/null 2>&1
  }
  _fp4=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>/dev/null)
  _rc4=$?
  [ "$_rc4" -ne 0 ] && [ -z "$_fp4" ] || exit 1

  _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
  [ -z "$_left" ] || { printf 'FALLBACK_LEFTOVERS:%s\n' "$_left" >&2; exit 1; }
) || fail candidate-fp-fallbacks
ok candidate-fingerprint-base64-openssl-sha256sum-fallbacks

# Defect B (R3-M3a-F1-R1): sha256sum fallback fault injections and positive control
# 1. sha256sum emits a complete valid 64-hex digest then exits 9
# 2. sha256sum emits a malformed non-hexadecimal 64-character digest and exits 0
for _smode in fp_sha256sum_nonzero_after_valid fp_sha256sum_nonhex_64; do
  (
    _d="$TEST_ROOT/fp_fault_${_smode}"
    mkdir -p "$_d/trust/staging" || exit 1
    unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
    export MERV_BASE="$BASE_DIR"
    export MERV_STATE_ROOT="$_d"
    export MERV_SSH_TRUST_TEST_MODE=1
    export MERV_SSH_TRUST_ROOT="$_d/trust"
    export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
    . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
    export MERV_FAULT_MODE="$_smode"
    bind_wrappers
    merv_has() { [ "${1:-}" = openssl ] && return 1; type "$1" >/dev/null 2>&1; }
    _out=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" 2>/dev/null)
    _rc=$?
    [ "$_rc" -ne 0 ] && [ -z "$_out" ] || exit 1
    _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
    [ -z "$_left" ] || exit 1
  ) || fail "candidate-fp-${_smode}"
  grep -Fq "HIT:${_smode}" "$FAULT_LOG" || fail "fault-not-reached-${_smode}"
  ok "candidate-fingerprint-${_smode}"
done

# 3. Failed digest-file creation under sha256sum fallback: must clean up
#    workspace, emit empty stdout, return nonzero, AND preserve caller survival
#    (directly invoked, not wrapped in command substitution).
(
  _d="$TEST_ROOT/fp_fault_digest_create"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
  export MERV_FAULT_MODE="fp_sha256sum_digest_create_fail"
  bind_wrappers
  merv_has() { [ "${1:-}" = openssl ] && return 1; type "$1" >/dev/null 2>&1; }
  _caller_survived=0
  merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_A" > "$_d/out" 2>"$_d/err"
  _rc=$?
  _caller_survived=1
  [ "$_caller_survived" -eq 1 ] || exit 1
  [ "$_rc" -ne 0 ] || exit 1
  [ ! -s "$_d/out" ] || exit 1
  _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
  [ -z "$_left" ] || { printf 'DIGEST_CREATE_LEFTOVERS:%s\n' "$_left" >&2; exit 1; }
) || fail candidate-fp-sha256sum-digest-create-fail
grep -Fq 'HIT:fp_sha256sum_digest_create_fail' "$FAULT_LOG" || fail fault-not-reached-fp_sha256sum_digest_create_fail
ok candidate-fingerprint-fp_sha256sum_digest_create_fail

# 4. Successful sha256sum fallback through wrapper returns independently expected FP
(
  _d="$TEST_ROOT/fp_sha256sum_success"
  mkdir -p "$_d/trust/staging" || exit 1
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1
  export MERV_FAULT_MODE="fp_sha256sum_success"
  bind_wrappers
  merv_has() { [ "${1:-}" = openssl ] && return 1; type "$1" >/dev/null 2>&1; }
  _fp=$(merv_ssh_trust_derive_fingerprint ssh-ed25519 "$KEY_C") || exit 1
  [ "$_fp" = "$EXPECTED_FP_C" ] || exit 1
  _left=$(find "$MERV_SSH_TRUST_STAGING_ROOT" -mindepth 1 2>/dev/null)
  [ -z "$_left" ] || exit 1
) || fail candidate-fp-sha256sum-success
grep -Fq 'HIT:fp_sha256sum_success' "$FAULT_LOG" || fail fault-not-reached-fp_sha256sum_success
ok candidate-fingerprint-fp_sha256sum_success

# Defect B: Staging retention compatibility — merv_ssh_trust_prune_pending must NOT
# prune or quarantine an active fp.$$.N workspace directory.
(
  _d="$TEST_ROOT/fp_retention"
  setup_trust_fixture "$_d/trust"
  unset LIB_SSH_TRUST_LOADED MERV_SSH_TRUST_FP_SEQ
  export MERV_BASE="$BASE_DIR"
  export MERV_STATE_ROOT="$_d"
  export MERV_SSH_TRUST_TEST_MODE=1
  export MERV_SSH_TRUST_ROOT="$_d/trust"
  export MERV_SSH_TRUST_FILE="$_d/trust/known_hosts.v1"
  export MERV_SSH_TRUST_PENDING_ROOT="$_d/trust/pending"
  export MERV_SSH_TRUST_REQUESTS_ROOT="$_d/trust/requests"
  export MERV_SSH_TRUST_STAGING_ROOT="$_d/trust/staging"
  export MERV_SSH_TRUST_QUARANTINE_ROOT="$_d/trust/quarantine"
  export MERV_SSH_TRUST_LOCK_PATH="$_d/trust/state.lock"
  export MERV_SSH_TRUST_MAX_STAGING=0
  . "$BASE_DIR/settings/lib_ssh_trust.sh" || exit 1

  _active="$MERV_SSH_TRUST_STAGING_ROOT/fp.$$.1"
  mkdir -p "$_active" || exit 1
  printf 'ACTIVE_FP_INPUT\n' > "$_active/fingerprint" || exit 1
  merv_ssh_trust_prune_pending >/dev/null 2>&1 || exit 1
  [ -d "$_active" ] && [ "$(cat "$_active/fingerprint")" = "ACTIVE_FP_INPUT" ] || exit 1
) || fail candidate-fp-staging-retention-compat
ok candidate-fingerprint-staging-retention-compat

printf 'FAULT_HITS_SUMMARY:'
sort "$FAULT_LOG" | uniq -c | while read -r _cnt _tag; do
  printf ' %s=%s' "$_tag" "$_cnt"
done
printf '\n'
printf 'SSH_WORKSPACE_ISOLATION_TEST_PASS checks=%s baseline=%s\n' "$PASS_COUNT" "$BASELINE_SOURCE"
exit 0

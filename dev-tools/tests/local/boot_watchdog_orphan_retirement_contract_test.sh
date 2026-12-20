#!/bin/sh
# GROUP=BOOT VLAN CORE
# COLLISION=4 5
# PRIORITY=1
# Run the complete one-shot executable against private synthetic state.
set -u

# Queue workers select the helper interpreter. Direct runs cover both.
refusals='wrong-state wrong-handoff wrong-parent extra-line missing-final-newline
    duplicate-field unknown-field wrong-mode symlink-record directory-record
    companion-active companion-symlink active-manager active-heal active-watchdog
    active-update active-recovery action-lock-obstruction manager-lock-obstruction
    heal-lock-obstruction maintenance-lock-obstruction transient-lock-obstruction
    active-manager-owner quiesce-active journal-malformed dhcp-legacy-hold dhcp-owner
    dhcp-failsafe dhcp-handoff dhcp-recovery-pending dhcp-unknown-root-entry
    dhcp-ebtables-failure missing-owner-library missing-full-fence-library
    missing-ebtables-probe
    missing-identity-library missing-update-state-library missing-mervqt-library
    missing-process-probe symlink-test-bin dependency-mismatch
    full-fence-dependency-mismatch active-full-fence malformed-full-fence
    full-fence-unobservable
    under-lock-state-change bad-args'
case "$#:${1:-}" in
  0:) engines='dash busybox' ;;
  1:--list-cases) printf '%s\n' success $refusals release-rmdir; exit $? ;;
  1:dash|1:busybox) engines=$1 ;;
  *) exit 2 ;;
esac

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
HELPER="$TEST_DIR/mervlan_rc3_retire_handoff_once.sh"
FIXTURE_LIB_DIR="$TEST_DIR/fixtures/rc3-retirement"
EXPECTED_PARENT=boot-1704067245-2011
TEST_ROOT_BASE="/tmp/mervlan_tmp/selftest.rc3-retire.$$"
TEST_ROOT="$TEST_ROOT_BASE"
LOG_DIR=''
CASE_DIR=''
RUN_LOG=''
RUN_RC=0
PASS_COUNT=0
FAIL_COUNT=0
umask 077

mkdir -p /tmp/mervlan_tmp || exit 1
_suffix=0
while ! mkdir "$TEST_ROOT" 2>/dev/null; do
  _suffix=$((_suffix + 1))
  TEST_ROOT="$TEST_ROOT_BASE.$_suffix"
done
LOG_DIR="$TEST_ROOT/logs"
mkdir "$LOG_DIR" || exit 1
_cleanup() {
  if [ "${MERV_KEEP_TEST_ROOT:-0}" = 1 ] && [ "$FAIL_COUNT" -ne 0 ]; then
    printf 'PRESERVED_TEST_EVIDENCE: %s\n' "$TEST_ROOT" >&2
  else
    rm -rf "$TEST_ROOT"
  fi
}
trap _cleanup 0 1 2 3 15

pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf 'FAIL: %s\n' "$1" >&2; }

_new_fixture() {
  _nf_name=$1
  CASE_DIR="$TEST_ROOT/$_nf_name"
  mkdir -p "$CASE_DIR/addon/settings" "$CASE_DIR/locks" "$CASE_DIR/state" \
    "$CASE_DIR/bin" "$CASE_DIR/locks/dhcp_hold/faults" \
    "$CASE_DIR/locks/dhcp_hold/intents" "$CASE_DIR/locks/dhcp_hold/owners" \
    "$CASE_DIR/locks/dhcp_hold/failsafe" "$CASE_DIR/locks/dhcp_hold/handoffs" || return 1
  chmod 700 "$CASE_DIR" "$CASE_DIR/addon" "$CASE_DIR/addon/settings" \
    "$CASE_DIR/locks" "$CASE_DIR/state" "$CASE_DIR/bin" || return 1
  for _nf_lib in lib_identity.sh lib_owner_lock.sh lib_full_fence.sh lib_update_state.sh lib_mervqt.sh; do
    cp "$FIXTURE_LIB_DIR/$_nf_lib" "$CASE_DIR/addon/settings/$_nf_lib" || return 1
  done
  cat > "$CASE_DIR/addon/settings/lib_radio.sh" <<'RADIO'
: > "${MERVLAN_RC3_RETIRE_TEST_ROOT}/radio-sourced"
LIB_RADIO_LOADED=1
RADIO
  chmod 600 "$CASE_DIR/addon/settings/lib_radio.sh" || return 1
  printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned\n' \
    "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" || return 1
  chmod 600 "$CASE_DIR/locks/merv_boot_shield.handoff" || return 1
  printf 'fixture-unrelated\n' > "$CASE_DIR/unrelated.txt" || return 1
  printf '  PID USER STAT COMMAND\n  1 admin S init\n' > "$CASE_DIR/ps.out" || return 1
  cat > "$CASE_DIR/bin/ps" <<'PS'
#!/bin/sh
[ "${1:-}" = w ] || exit 1
cat "$MERVLAN_RC3_RETIRE_TEST_ROOT/ps.out"
PS
  cat > "$CASE_DIR/bin/ebtables" <<'EBT'
#!/bin/sh
_chain=${4:-}
_root=${MERVLAN_RC3_RETIRE_TEST_ROOT:-}
if [ "${MERV_TEST_CASE:-}" = under-lock-state-change ] &&
   [ "$_chain" = MERV_DHCP_HOLD ] &&
   [ -d "$_root/locks/mervlan_action.lock" ] &&
   [ -d "$_root/locks/merv_boot_shield.transient.lock" ] &&
   [ ! -e "$_root/state-change-injected" ]; then
  printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=starting\n' \
    'boot-1704067245-2011' > "$_root/locks/merv_boot_shield.handoff"
  chmod 600 "$_root/locks/merv_boot_shield.handoff"
  : > "$_root/state-change-injected"
fi
case "$_chain" in
  MERV_DHCP_HOLD)
    if [ "${MERV_TEST_CASE:-}" = dhcp-ebtables-failure ]; then exit 2; fi
    exit 1
    ;;
  FORWARD|INPUT)
    if [ "${MERV_TEST_CASE:-}" = dhcp-ebtables-failure ]; then exit 2; fi
    printf 'Bridge chain: %s, entries: 0, policy: ACCEPT\n' "$_chain"
    exit 0
    ;;
  *) exit 1 ;;
esac
EBT
  chmod 700 "$CASE_DIR/bin/ps" "$CASE_DIR/bin/ebtables" || return 1
  return 0
}

_run_helper() {
  _rh_shell=$1
  _rh_case=$2
  _rh_fault=${3:-}
  [ "$_rh_case" = full-fence-unobservable ] && _rh_fault=full-fence-unobservable
  RUN_LOG="$LOG_DIR/$_rh_shell-$_rh_case.out"
  RUN_RC=0
  case "$_rh_shell" in
    dash)
      MERVLAN_RC3_RETIRE_TEST_MODE=1 \
      MERVLAN_RC3_RETIRE_TEST_ROOT="$CASE_DIR" \
      MERVLAN_RC3_RETIRE_TEST_FAULT="$_rh_fault" \
      MERV_TEST_CASE="$_rh_case" \
        dash "$HELPER" retire-abandoned-handoff "$EXPECTED_PARENT" >"$RUN_LOG" 2>&1 || RUN_RC=$?
      ;;
    busybox)
      MERVLAN_RC3_RETIRE_TEST_MODE=1 \
      MERVLAN_RC3_RETIRE_TEST_ROOT="$CASE_DIR" \
      MERVLAN_RC3_RETIRE_TEST_FAULT="$_rh_fault" \
      MERV_TEST_CASE="$_rh_case" \
        busybox ash "$HELPER" retire-abandoned-handoff "$EXPECTED_PARENT" >"$RUN_LOG" 2>&1 || RUN_RC=$?
      ;;
  esac
}

_objects() { (CDPATH= cd -- "$1" && find . -print | LC_ALL=C sort); }
_files() { (CDPATH= cd -- "$1" && find . -type f -print | LC_ALL=C sort); }
_directories() { (CDPATH= cd -- "$1" && find . -type d -print | LC_ALL=C sort); }
# One private scratch file per serial case loop. Check find and its batched
# hash commands before sorting so two failed snapshots cannot compare equal.
_hashes() {
  _hash_root=$1
  shift
  (CDPATH= cd -- "$_hash_root" && find . -type f "$@" -exec sha256sum {} +) \
    > "$LOG_DIR/snapshot.raw" || { fail "snapshot hash failed"; exit 1; }
  LC_ALL=C sort "$LOG_DIR/snapshot.raw" || { fail "snapshot sort failed"; exit 1; }
}
_hashes_except_record() {
  _hashes "$1" ! -path ./locks/merv_boot_shield.handoff \
    ! -path './locks/merv_boot_shield.handoff.retired.*' ! -path ./state-change-injected
}
_hashes_all() { _hashes "$1"; }
_retired_count() {
  _rc_dir=$1
  set -- "$_rc_dir/locks/merv_boot_shield.handoff.retired."*
  [ -f "$1" ] || { printf '0\n'; return; }
  [ "$#" -eq 1 ] || { printf '%s\n' "$#"; return; }
  printf '1\n'
}
_save_snapshot() {
  _ss_label=$1
  _objects "$CASE_DIR" > "$LOG_DIR/$_ss_label.objects"
  _files "$CASE_DIR" > "$LOG_DIR/$_ss_label.files"
  _directories "$CASE_DIR" > "$LOG_DIR/$_ss_label.dirs"
  _hashes_all "$CASE_DIR" > "$LOG_DIR/$_ss_label.hashes"
  _hashes_except_record "$CASE_DIR" > "$LOG_DIR/$_ss_label.hashes-nonrecord"
}
_unchanged_snapshot() {
  _us_label=$1
  _objects "$CASE_DIR" > "$LOG_DIR/$_us_label.after.objects"
  _directories "$CASE_DIR" > "$LOG_DIR/$_us_label.after.dirs"
  _hashes_all "$CASE_DIR" > "$LOG_DIR/$_us_label.after.hashes"
  cmp "$LOG_DIR/$_us_label.objects" "$LOG_DIR/$_us_label.after.objects" >/dev/null 2>&1 &&
    cmp "$LOG_DIR/$_us_label.dirs" "$LOG_DIR/$_us_label.after.dirs" >/dev/null 2>&1 &&
    cmp "$LOG_DIR/$_us_label.hashes" "$LOG_DIR/$_us_label.after.hashes" >/dev/null 2>&1
}

_seed_live_manager_owner() {
  (
    MERV_BASE="$CASE_DIR/addon"
    . "$MERV_BASE/settings/lib_identity.sh" || exit 81
    . "$MERV_BASE/settings/lib_owner_lock.sh" || exit 82
    merv_owner_lock_acquire "$CASE_DIR/locks/mervlan_manager.lock" 0 0 fixture-manager
  )
}

_seed_active_full_fence() {
  _saf_path="$CASE_DIR/full_uninstall.lock"
  mkdir "$_saf_path" || return 1
  chmod 700 "$_saf_path" || return 1
  _saf_line=$(cat "/proc/$$/stat") || return 1
  case "$_saf_line" in *") "*) _saf_tail=${_saf_line##*) } ;; *) return 1 ;; esac
  _saf_start=$(printf '%s\n' "$_saf_tail" | awk '{print $20}')
  case "$_saf_start" in ''|*[!0-9]*|0) return 1 ;; esac
  _saf_epoch=$(date +%s) || return 1
  case "$_saf_epoch" in ''|*[!0-9]*|0) return 1 ;; esac
  printf 'pid=%s\nproc_start_time=%s\nowner_nonce=fixture.active_fence\ncreated=%s\nheartbeat=%s\n' \
    "$$" "$_saf_start" "$_saf_epoch" "$_saf_epoch" > "$_saf_path/owner" || return 1
  chmod 600 "$_saf_path/owner"
}

_prepare_refusal() {
  case "$1" in
    wrong-state)
      printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=starting\n' "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    wrong-handoff)
      printf 'parent_run_id=%s\nhandoff_id=unknown\nwatchdog_state=abandoned\n' "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    wrong-parent)
      printf 'parent_run_id=boot-1704067245-9999\nhandoff_id=pending\nwatchdog_state=abandoned\n' > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    extra-line)
      printf 'unexpected=x\n' >> "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    missing-final-newline)
      printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned' "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    duplicate-field)
      printf 'parent_run_id=%s\nhandoff_id=pending\nhandoff_id=pending\nwatchdog_state=abandoned\n' "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    unknown-field)
      printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned\nextra=x\n' "$EXPECTED_PARENT" > "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    wrong-mode)
      chmod 644 "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    symlink-record)
      rm "$CASE_DIR/locks/merv_boot_shield.handoff"
      ln -s ../unrelated.txt "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    directory-record)
      rm "$CASE_DIR/locks/merv_boot_shield.handoff"
      mkdir "$CASE_DIR/locks/merv_boot_shield.handoff" ;;
    companion-active)
      : > "$CASE_DIR/locks/merv_boot_shield.active" ;;
    companion-symlink)
      ln -s ../unrelated.txt "$CASE_DIR/locks/merv_boot_shield.ready" ;;
    active-manager)
      printf '  PID USER STAT COMMAND\n  42 admin S sh /jffs/addons/mervlan/functions/mervlan_manager.sh apply\n' > "$CASE_DIR/ps.out" ;;
    active-heal)
      printf '  PID USER STAT COMMAND\n  44 admin S sh /jffs/addons/mervlan/functions/heal_event.sh event\n' > "$CASE_DIR/ps.out" ;;
    active-watchdog)
      printf '  PID USER STAT COMMAND\n  43 admin S sh /jffs/addons/mervlan/functions/mervlan_boot_wrap.sh shield-watchdog\n' > "$CASE_DIR/ps.out" ;;
    active-update)
      printf '  PID USER STAT COMMAND\n  46 admin S sh /jffs/addons/mervlan/functions/update_mervlan.sh\n' > "$CASE_DIR/ps.out" ;;
    active-recovery)
      printf '  PID USER STAT COMMAND\n  47 admin S sh /jffs/addons/mervlan_backups/recover.sh restore\n' > "$CASE_DIR/ps.out" ;;
    action-lock-obstruction)
      : > "$CASE_DIR/locks/mervlan_action.lock" ;;
    manager-lock-obstruction)
      : > "$CASE_DIR/locks/mervlan_manager.lock" ;;
    heal-lock-obstruction)
      : > "$CASE_DIR/locks/vlan_event.lock" ;;
    maintenance-lock-obstruction)
      : > "$CASE_DIR/locks/mervlan_maintenance.lock" ;;
    transient-lock-obstruction)
      : > "$CASE_DIR/locks/merv_boot_shield.transient.lock" ;;
    active-manager-owner)
      _seed_live_manager_owner || return 1 ;;
    quiesce-active)
      printf 'format=1\nrun_id=fixture-quiesced\ncreated_epoch=1\n' > "$CASE_DIR/state/update.quiesce" ;;
    journal-malformed)
      printf 'format=1\nphase=unknown\n' > "$CASE_DIR/state/update.journal" ;;
    dhcp-legacy-hold)
      : > "$CASE_DIR/locks/merv_dhcp_hold.active" ;;
    dhcp-owner)
      mkdir "$CASE_DIR/locks/dhcp_hold/owners/fixture" ;
      : > "$CASE_DIR/locks/dhcp_hold/owners/fixture/ready" ;;
    dhcp-failsafe)
      mkdir "$CASE_DIR/locks/dhcp_hold/failsafe/fixture" ;
      : > "$CASE_DIR/locks/dhcp_hold/failsafe/fixture/ready" ;;
    dhcp-handoff)
      mkdir "$CASE_DIR/locks/dhcp_hold/handoffs/fixture" ;
      : > "$CASE_DIR/locks/dhcp_hold/handoffs/fixture/ready" ;;
    dhcp-recovery-pending)
      : > "$CASE_DIR/locks/dhcp_hold/recovery.pending" ;;
    dhcp-unknown-root-entry)
      : > "$CASE_DIR/locks/dhcp_hold/unrecognized.state" ;;
    dhcp-ebtables-failure) : ;;
    missing-owner-library)
      rm "$CASE_DIR/addon/settings/lib_owner_lock.sh" ;;
    missing-full-fence-library)
      rm "$CASE_DIR/addon/settings/lib_full_fence.sh" ;;
    missing-identity-library)
      rm "$CASE_DIR/addon/settings/lib_identity.sh" ;;
    missing-update-state-library)
      rm "$CASE_DIR/addon/settings/lib_update_state.sh" ;;
    missing-mervqt-library)
      rm "$CASE_DIR/addon/settings/lib_mervqt.sh" ;;
    full-fence-dependency-mismatch)
      printf '\n# fixture identity mutation\n' >> "$CASE_DIR/addon/settings/lib_full_fence.sh" ;;
    missing-ebtables-probe)
      rm "$CASE_DIR/bin/ebtables" ;;
    missing-process-probe)
      rm "$CASE_DIR/bin/ps" ;;
    symlink-test-bin)
      mv "$CASE_DIR/bin" "$CASE_DIR/external-bin" &&
        ln -s external-bin "$CASE_DIR/bin" || return 1 ;;
    dependency-mismatch)
      printf '\n# local identity mutation\n' >> "$CASE_DIR/addon/settings/lib_mervqt.sh" ;;
    active-full-fence)
      _seed_active_full_fence || return 1 ;;
    malformed-full-fence)
      mkdir "$CASE_DIR/full_uninstall.lock" && chmod 755 "$CASE_DIR/full_uninstall.lock" || return 1 ;;
    full-fence-unobservable) : ;;
    under-lock-state-change) : ;;
    bad-args) : ;;
    *) return 1 ;;
  esac
  [ "$1" = wrong-state ] || [ "$1" = wrong-handoff ] ||
    [ "$1" = wrong-parent ] || [ "$1" = missing-final-newline ] ||
    [ "$1" = duplicate-field ] || [ "$1" = unknown-field ] ||
    [ "$1" = extra-line ] || [ "$1" = wrong-mode ] || :
  [ ! -L "$CASE_DIR/locks/merv_boot_shield.handoff" ] &&
    [ -f "$CASE_DIR/locks/merv_boot_shield.handoff" ] &&
    [ "$1" != wrong-mode ] && chmod 600 "$CASE_DIR/locks/merv_boot_shield.handoff" 2>/dev/null || :
  return 0
}

_expect_success() {
  _es_shell=$1
  _es_name="$1-success"
  _new_fixture "$_es_name" || { fail "$_es_shell setup success"; return; }
  _save_snapshot "$_es_name"
  _run_helper "$_es_shell" success
  set -- "$CASE_DIR/locks/merv_boot_shield.handoff.retired."*
  _es_retired=$1
  if [ "$RUN_RC" -ne 0 ] || [ "$#" -ne 1 ] || [ ! -f "$_es_retired" ] ||
     [ -L "$_es_retired" ] || [ -e "$CASE_DIR/locks/merv_boot_shield.handoff" ] ||
     [ "$(LC_ALL=C ls -ld "$_es_retired" | awk '{print $1}')" != '-rw-------' ] ||
     [ "$(wc -c < "$_es_retired")" -ne 79 ] ||
     ! printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned\n' "$EXPECTED_PARENT" | cmp - "$_es_retired" >/dev/null 2>&1 ||
     [ -e "$CASE_DIR/locks/mervlan_action.lock" ] ||
     [ -e "$CASE_DIR/locks/merv_boot_shield.transient.lock" ] ||
     [ ! -f "$CASE_DIR/addon/settings/lib_radio.sh" ] ||
     [ -e "$CASE_DIR/radio-sourced" ] ||
     [ "$(cat "$CASE_DIR/unrelated.txt")" != fixture-unrelated ]; then
    fail "$_es_shell complete helper positive retirement or lock release"
    return
  fi
  _files "$CASE_DIR" > "$LOG_DIR/$_es_name.after.files"
  (CDPATH= cd -- "$CASE_DIR" && find . -type d -print | LC_ALL=C sort) > "$LOG_DIR/$_es_name.after.dirs"
  _es_retired_relative=${_es_retired#"$CASE_DIR"/}
  {
    grep -Fxv './locks/merv_boot_shield.handoff' "$LOG_DIR/$_es_name.files"
    printf './%s\n' "$_es_retired_relative"
  } | LC_ALL=C sort > "$LOG_DIR/$_es_name.expected.files"
  _hashes_except_record "$CASE_DIR" > "$LOG_DIR/$_es_name.after.hashes-nonrecord"
  if ! cmp "$LOG_DIR/$_es_name.expected.files" "$LOG_DIR/$_es_name.after.files" >/dev/null 2>&1 ||
     ! cmp "$LOG_DIR/$_es_name.dirs" "$LOG_DIR/$_es_name.after.dirs" >/dev/null 2>&1 ||
     ! cmp "$LOG_DIR/$_es_name.hashes-nonrecord" "$LOG_DIR/$_es_name.after.hashes-nonrecord" >/dev/null 2>&1; then
    fail "$_es_shell positive run changed an unrelated fixture path or file"
    return
  fi
  pass "$_es_shell complete helper: exact evidence archived, mode retained, only intended file changed, locks released"
}

_expect_refusal() {
  _er_shell=$1
  _er_case=$2
  _er_name="$_er_shell-$_er_case"
  _new_fixture "$_er_name" || { fail "$_er_name setup"; return; }
  _prepare_refusal "$_er_case" || { fail "$_er_name scenario setup"; return; }
  _save_snapshot "$_er_name"
  if [ "$_er_case" = bad-args ]; then
    RUN_LOG="$LOG_DIR/$_er_name.out"
    RUN_RC=0
    if [ "$_er_shell" = dash ]; then
      MERVLAN_RC3_RETIRE_TEST_MODE=1 MERVLAN_RC3_RETIRE_TEST_ROOT="$CASE_DIR" \
        dash "$HELPER" wrong-mode "$EXPECTED_PARENT" >"$RUN_LOG" 2>&1 || RUN_RC=$?
    else
      MERVLAN_RC3_RETIRE_TEST_MODE=1 MERVLAN_RC3_RETIRE_TEST_ROOT="$CASE_DIR" \
        busybox ash "$HELPER" wrong-mode "$EXPECTED_PARENT" >"$RUN_LOG" 2>&1 || RUN_RC=$?
    fi
  else
    _run_helper "$_er_shell" "$_er_case"
  fi
  if [ "$RUN_RC" -eq 0 ] || ! grep -q '^STOP:' "$RUN_LOG"; then
    fail "$_er_name unsafe state was accepted or lacked a refusal diagnostic"
    return
  fi
  if [ "$_er_case" = under-lock-state-change ]; then
    [ "$(cat "$CASE_DIR/locks/merv_boot_shield.handoff")" = \
      "$(printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=starting' "$EXPECTED_PARENT")" ] &&
      [ -f "$CASE_DIR/state-change-injected" ] &&
      [ "$(_retired_count "$CASE_DIR")" = 0 ] || {
      fail "$_er_name did not refuse and preserve the changed source record"
      return
    }
    _objects "$CASE_DIR" > "$LOG_DIR/$_er_name.after.objects"
    _directories "$CASE_DIR" > "$LOG_DIR/$_er_name.after.dirs"
    {
      cat "$LOG_DIR/$_er_name.objects"
      printf './state-change-injected\n'
    } | LC_ALL=C sort > "$LOG_DIR/$_er_name.expected.objects"
    _hashes_except_record "$CASE_DIR" > "$LOG_DIR/$_er_name.after.hashes-nonrecord"
    if ! cmp "$LOG_DIR/$_er_name.expected.objects" "$LOG_DIR/$_er_name.after.objects" >/dev/null 2>&1 ||
       ! cmp "$LOG_DIR/$_er_name.dirs" "$LOG_DIR/$_er_name.after.dirs" >/dev/null 2>&1 ||
       ! cmp "$LOG_DIR/$_er_name.hashes-nonrecord" "$LOG_DIR/$_er_name.after.hashes-nonrecord" >/dev/null 2>&1 ||
       [ -e "$CASE_DIR/locks/mervlan_action.lock" ] ||
       [ -e "$CASE_DIR/locks/merv_boot_shield.transient.lock" ]; then
      fail "$_er_name changed unrelated fixture state or leaked owned locks"
      return
    fi
    pass "$_er_name injected under-lock handoff change detected; source retained and locks released"
    return
  fi
  if [ "$_er_case" = active-manager-owner ]; then
    [ -f "$CASE_DIR/locks/mervlan_manager.lock/owner" ] || {
      fail "$_er_name did not preserve the competing canonical owner"
      return
    }
  fi
  if [ "$_er_case" = symlink-record ] || [ "$_er_case" = companion-symlink ]; then
    [ -L "$CASE_DIR/locks/merv_boot_shield.handoff" ] || [ -L "$CASE_DIR/locks/merv_boot_shield.ready" ] || {
      fail "$_er_name did not preserve the symlink obstruction"
      return
    }
  fi
  _unchanged_snapshot "$_er_name" || {
    fail "$_er_name changed fixture state despite refusal"
    return
  }
  case "$_er_case" in
    action-lock-obstruction|manager-lock-obstruction|heal-lock-obstruction|maintenance-lock-obstruction|transient-lock-obstruction|active-manager-owner) ;;
    *)
      [ ! -e "$CASE_DIR/locks/mervlan_action.lock" ] &&
        [ ! -e "$CASE_DIR/locks/merv_boot_shield.transient.lock" ] || {
        fail "$_er_name leaked an owned action/transient lock"
        return
      }
      ;;
  esac
  pass "$_er_name complete helper refused without modifying fixture evidence"
}

_expect_release_failure() {
  _rf_shell=$1
  _rf_name="$_rf_shell-release-rmdir"
  _new_fixture "$_rf_name" || { fail "$_rf_name setup"; return; }
  _save_snapshot "$_rf_name"
  _run_helper "$_rf_shell" release-failure release-rmdir
  set -- "$CASE_DIR/locks/merv_boot_shield.handoff.retired."*
  if [ "$RUN_RC" -eq 0 ] || [ "$#" -ne 1 ] || [ ! -f "$1" ] ||
     [ ! -f "$CASE_DIR/locks/mervlan_action.lock/owner" ] ||
     [ ! -f "$CASE_DIR/locks/merv_boot_shield.transient.lock/owner" ] ||
     [ -e "$CASE_DIR/locks/merv_boot_shield.handoff" ] ||
     [ "$(cat "$CASE_DIR/unrelated.txt")" != fixture-unrelated ] ||
     ! grep -q 'lock release failed' "$RUN_LOG"; then
    fail "$_rf_name did not report and preserve failed canonical release state"
    return
  fi
  pass "$_rf_name canonical release failure returned failure and retained only owned lock evidence"
}

for _shell in $engines; do
  if [ "$_shell" = busybox ] && ! busybox ash -c ':' >/dev/null 2>&1; then
    fail 'BusyBox ash is required for the fixture'
    continue
  fi
  for _case in success $refusals release-rmdir; do
    _before=$PASS_COUNT
    case "$_case" in
      success) _expect_success "$_shell" ;;
      release-rmdir) _expect_release_failure "$_shell" ;;
      *) _expect_refusal "$_shell" "$_case" ;;
    esac
    if [ "$PASS_COUNT" -ne "$((_before + 1))" ]; then
      [ "$FAIL_COUNT" -ne 0 ] || fail "$_shell-$_case missing or duplicate result"
    elif [ "$#" -eq 1 ]; then
      printf 'PASS test_retire_%s_%s\n' "$_shell" "$_case"
    fi
  done
done

if [ "$FAIL_COUNT" -eq 0 ]; then
  [ "$#" -eq 0 ] || exit 0
  printf 'RETIRE_HANDOFF_STANDALONE_CONTRACT_OK: %s case(s), Dash + BusyBox ash\n' "$PASS_COUNT"
  exit 0
fi
printf 'RETIRE_HANDOFF_STANDALONE_CONTRACT_FAILED: %s failure(s), %s pass(es)\n' \
  "$FAIL_COUNT" "$PASS_COUNT" >&2
exit 1

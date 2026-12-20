#!/bin/sh
# GROUP=REPAIR CORE
# COLLISION=0
# Confirm Repair inspects process argv sequentially and repeats admission scans.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
ENGINE="${1:-$ROOT/functions/update_mervlan_repair.sh}"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-repair-sequential.XXXXXX")
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

awk '
  /^trap cleanup 0$/ { boundary = 1 }
  /^main "\$@"$/ { if (!boundary) exit 1; entry++ }
  !boundary { print }
  END { if (entry != 1) exit 1 }
' "$ENGINE" >"$WORK/functions.sh" || fail 'could not isolate Repair function definitions'
awk '
  /^publish_batch\(\) \{$/ { batch = 1 }
  batch && /^}/ { batch = 0 }
  batch && /scan_processes/ {
    if (!index($0, "[ \"$PUBLISHED\" -eq 0 ]")) exit 1
    scan = NR
    scans++
  }
  batch && $0 == "    owner_ok || return 1" { owner = NR }
  batch && index($0, "mv -f \"$_pu_tmp\" \"$_pu_target\"") { rename = NR }
  END { if (scans != 1 || !owner || !rename || !(scan < owner && owner < rename)) exit 1 }
' "$ENGINE" ||
  fail 'publication does not scan before the first rename and recheck ownership for every rename'
sed -n '/^if ! type merv_update_mutation_blocked/,/^# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT/{ /^# END MERVLAN_HEAL_INITIAL_ADMISSION_CONTRACT/d; p; }' \
  "$ROOT/functions/heal_event.sh" >"$WORK/heal-guard.sh"
[ -s "$WORK/heal-guard.sh" ] || fail 'could not isolate Heal maintenance guard'

cat >"$WORK/driver.sh" <<'DRIVER'
#!/bin/sh
set -u
export LC_ALL=C
phase=$1
fixture=$2
live_pid=$$
MERV_BASE="$fixture/addon"
MERV_REPAIR_PROC_ROOT="$fixture/proc"
MERV_REPAIR_OWNER_PROC_ROOT=/proc
MERV_REPAIR_ACTION_LOCK="$fixture/locks/mervlan_action.lock"
MERV_REPAIR_LOCK="$fixture/locks/mervlan_maintenance.lock"
MERV_REPAIR_MANAGER_LOCK="$fixture/locks/mervlan_manager.lock"
MERV_REPAIR_LEGACY_LOCK_ROOT="$fixture/locks"
MERV_REPAIR_BACKUP_ROOT="$fixture/backups"
export MERV_BASE MERV_REPAIR_PROC_ROOT MERV_REPAIR_OWNER_PROC_ROOT
export MERV_REPAIR_ACTION_LOCK MERV_REPAIR_LOCK MERV_REPAIR_MANAGER_LOCK MERV_REPAIR_LEGACY_LOCK_ROOT
. "$4"

fail() { printf 'FAIL: %s %s\n' "$phase" "$*" >&2; exit 1; }
early="$MERV_REPAIR_PROC_ROOT/1/cmdline"
late="$MERV_REPAIR_PROC_ROOT/$live_pid/cmdline"
triggered="$fixture/triggered"
mkdir -p "${early%/*}" "${late%/*}" "$MERV_BASE" "$fixture/locks" || exit 1
cp /proc/1/stat "${early%/*}/stat" || exit 1
cp "/proc/$$/stat" "${late%/*}/stat" || exit 1
chmod 600 "${late%/*}/stat" || exit 1
# This substring must not be treated as an exact legacy writer argument.
printf 'worker\000prefix_heal_event.sh_suffix\000' >"$early"
printf 'ordinary\000' >"$late"
printf '/bin/sh\000%s/functions/./heal_event.sh\000' "$MERV_BASE" >"$fixture/mutator"

scan_fault=
gone_pid=99999999
gone="$MERV_REPAIR_PROC_ROOT/$gone_pid"
fixture_stat() {
  awk -v pid="$1" -v start="$2" 'BEGIN {
    printf "%s (fixture (writer)) S", pid
    for (i = 1; i <= 18; i++) printf " 0"
    print " " start
  }'
}
tr() {
  if [ /dev/stdin -ef "$gone/cmdline" ]; then
    case "$scan_fault" in
      exit-cmdline) rm -r "$gone"; return 2 ;;
      zombie-cmdline) sed 's/)) S /)) Z /' "$gone/stat" >"$fixture/zombie"
        mv "$fixture/zombie" "$gone/stat"; return 2 ;;
    esac
  fi
  if [ /dev/stdin -ef "$late" ]; then
    case "$scan_fault" in
      new-generation|generation-churn)
        if [ "$scan_fault" = generation-churn ] || [ ! -e "$fixture/reused" ]; then
          command tr "$@" &&
            awk '{ $NF++; print }' "$fixture/generation" >"${late%/*}/stat" &&
            cp "${late%/*}/stat" "$fixture/generation" &&
            cp "$fixture/mutator" "$late" &&
            : >"$fixture/reused"
          return $?
        fi ;;
      live-read-error) printf 'ordinary'; return 2 ;;
      slow-scan) printf '120\n' >"$fixture/clock" ;;
    esac
  fi
  if [ "$scan_fault" = post-writer ] && [ -d "$MERV_REPAIR_LOCK" ] &&
     [ /dev/stdin -ef "$early" ] && [ ! -e "$fixture/post-writer" ]; then
    cp "$fixture/mutator" "$late" && : >"$fixture/post-writer" || return 2
  fi
  if [ "${1:-}" = '\000' ] && [ "${2:-}" = '\n' ] &&
      [ "${SCAN_PHASE:-}" = "$phase" ] &&
      [ /dev/stdin -ef "$early" ] && [ ! -e "$triggered" ]; then
    cp "$fixture/mutator" "$late" && : >"$triggered" || return 2
  fi
  command tr "$@"
}
readlink() {
  if [ "$scan_fault" = exit-cwd ] && [ "$1" = "$gone/cwd" ]; then
    rm -r "$gone"
    return 1
  fi
  command readlink "$@"
}
kill() {
  if [ "$scan_fault" = exit-liveness ] && [ "$1:$2" = "-0:$gone_pid" ]; then
    [ ! -d "$gone" ] || rm -r "$gone"
    return 1
  fi
  command kill "$@"
}

rc=0
if [ "$phase" != initial ]; then acquire || fail 'could not acquire fixture ownership'; fi
scan_processes || rc=$?
[ -e "$triggered" ] || fail 'scanner did not inspect the later PID after the early ordinary PID'
[ "$rc" -eq 1 ] || fail "expected recognized writer refusal, got rc=$rc"
case "$phase" in
  initial) : ;;
  post_acquisition|publication)
    owner_ok || fail 'fixture owner changed during the scan'
    release || fail 'fixture owner release failed' ;;
  *) fail 'unknown fixture phase' ;;
esac
[ ! -e "$MERV_REPAIR_ACTION_LOCK" ] || [ "$phase" = initial ] || fail 'action lock retained'
printf 'PASS: %s inspected later mutator and refused\n' "$phase"

# Observe each variant against the current PID and canonical fixture cwd.
ln -s "$MERV_BASE" "${late%/*}/cwd"
mkdir -p "$MERV_BASE/functions"
for argument in "$MERV_BASE/functions/heal_event.sh" "$MERV_BASE/functions/./heal_event.sh" \
  "/./${MERV_BASE#/}/./functions/././heal_event.sh" "$MERV_BASE/functions/../functions/heal_event.sh" \
  "$MERV_BASE/functions//heal_event.sh"; do
  printf '/bin/sh\000%s\000' "$argument" >"$late"
  if scan_processes; then fail "scanner accepted absolute candidate $argument"; fi
done
for argument in 'functions/heal_event.sh' './functions/./heal_event.sh' '../heal_event.sh'; do
  printf '/bin/sh\000%s\000' "$argument" >"$late"
  if scan_processes; then fail "scanner accepted relative candidate $argument"; fi
done
rm "${late%/*}/cwd"
ln -s "$MERV_BASE/functions" "${late%/*}/cwd"
printf '/bin/sh\000heal_event.sh\000' >"$late"
if scan_processes; then fail 'scanner accepted a bare writer'; fi
printf '/bin/sh\000%s/functions/service-event-handler.sh\000collectclients_vlanmgr\000' "$MERV_BASE" >"$late"
scan_processes || fail 'recognized read-only dispatcher was refused'
printf '/bin/sh\000%s/functions/./service-event-handler.sh\000collectclients_vlanmgr\000' "$MERV_BASE" >"$late"
if scan_processes; then fail 'alternate spelling granted a dispatcher exception'; fi
printf '/bin/sh\000%s/functions/service-event-handler.sh\000collectclients_vlanmgr\000%s/functions/./heal_event.sh\000' "$MERV_BASE" "$MERV_BASE" >"$late"
if scan_processes; then fail 'dispatcher exception masked an alternate writer'; fi
printf '/bin/sh\000%s/other/./unknown.sh\000' "$fixture" >"$late"
scan_processes || fail 'unknown script outside the addon was refused'
printf 'ordinary\000' >"$late"
scan_processes || fail 'ordinary processes were refused'
for scan_fault in exit-cmdline exit-cwd exit-liveness zombie-cmdline; do
  mkdir "$gone"
  fixture_stat "$gone_pid" 100 >"$gone/stat"
  ln -s "$MERV_BASE/functions" "$gone/cwd"
  case "$scan_fault" in
    exit-cwd) printf '/bin/sh\000heal_event.sh\000' >"$gone/cmdline" ;;
    *) cp "$fixture/mutator" "$gone/cmdline" ;;
  esac
  scan_processes || fail "$scan_fault refused a confirmed process exit"
  if [ "$scan_fault" = zombie-cmdline ]; then
    grep -q ')) Z ' "$gone/stat" || fail 'unreaped exit was not exercised'
    rm -r "$gone"
  else
    [ ! -e "$gone" ] || fail "$scan_fault was not exercised"
  fi
done
scan_fault=new-generation
fixture_stat "$live_pid" 300 >"${late%/*}/stat"
cp "${late%/*}/stat" "$fixture/generation"
if scan_processes 2>"$fixture/scan.log"; then fail 'reused PID bypassed writer classification'; fi
grep -q 'reason=recognized_writer' "$fixture/scan.log" || fail 'new process generation was not classified'
scan_fault=generation-churn
if scan_processes 2>"$fixture/scan.log"; then fail 'perpetual PID reuse was admitted'; fi
grep -q 'reason=process_generation_unstable' "$fixture/scan.log" || fail 'unstable PID was not bounded'
scan_fault=live-read-error
printf 'ordinary\000' >"$late"
if scan_processes; then fail 'scanner accepted a partial read for a live PID'; fi
scan_fault=
printf 'malformed\n' >"${late%/*}/stat"
if scan_processes; then fail 'scanner accepted malformed stat for a live ordinary PID'; fi
cp "/proc/$$/stat" "${late%/*}/stat"
printf 'PASS: %s reconciles exits and generations and refuses live read errors\n' "$phase"
rm "$late"
if scan_processes; then fail 'scanner accepted missing cmdline'; fi
ln -s "$early" "$late"
if scan_processes; then fail 'scanner accepted symlinked cmdline'; fi
rm "$late"
printf 'ordinary\000' >"$late"
chmod 000 "$late"
if [ ! -r "$late" ] && scan_processes; then fail 'scanner accepted unreadable cmdline'; fi
chmod 600 "$late"
: >"$MERV_REPAIR_PROC_ROOT/900bad"
if scan_processes; then fail 'scanner accepted a malformed proc entry'; fi

[ "$phase" = initial ] || exit 0
rm "$MERV_REPAIR_PROC_ROOT/900bad"
waits=0 transient=0
clock=0 clock_step=1
admission_clock() {
  if [ -e "$fixture/clock" ]; then IFS= read -r clock <"$fixture/clock"; fi
  admission_now=$clock
}
sleep() {
  [ "$1" = 1 ] || fail 'unexpected admission delay'
  { [ "$ACTION_PARENT" -eq 1 ] || [ ! -e "$MERV_REPAIR_ACTION_LOCK" ]; } &&
    [ ! -e "$MERV_REPAIR_LOCK" ] &&
    [ ! -e "$MERV_REPAIR_MANAGER_LOCK" ] || fail 'Repair waited while holding ownership'
  printf '%s\n' retry >>"$fixture/retries"
  waits=$((waits + 1))
  clock=$((clock + clock_step))
  if [ "$transient" -eq 1 ]; then printf 'ordinary\000' >"$late"; fi
  if [ -n "${runtime_release:-}" ]; then lock_release_one "$runtime_release" fixture-runtime || exit 1; fi
}
acquire_with_wait && owner_ok && release || fail 'uncontended admission failed'
[ "$waits" -eq 0 ] || fail 'uncontended admission slept'

transient=1
cp "$fixture/mutator" "$late"
acquire_with_wait && owner_ok && release || fail 'transient writer did not clear on rescan'
[ "$waits" -eq 1 ] || fail 'transient writer did not exercise the wait'

waits=0 transient=0
clock_step=30
cp "$fixture/mutator" "$late"
if acquire_with_wait; then fail 'persistent writer admitted'; fi
[ "$waits" -eq 4 ] || fail "persistent writer used $waits retries"

waits=0
mkdir "$MERV_REPAIR_LOCK"
printf 'invalid\n' >"$MERV_REPAIR_LOCK/owner"
if acquire_with_wait; then fail 'writer masked malformed ownership'; fi
[ "$waits" -eq 0 ] && grep -Fxq invalid "$MERV_REPAIR_LOCK/owner" ||
  fail 'malformed owner was retried or replaced'
rm -r "$MERV_REPAIR_LOCK"

mkdir -p "$MERV_REPAIR_BACKUP_ROOT/mervlan.repair.unresolved"
if acquire_with_wait; then fail 'writer masked unresolved Repair transaction'; fi
[ "$waits" -eq 0 ] || fail 'unresolved transaction was retried'
rmdir "$MERV_REPAIR_BACKUP_ROOT/mervlan.repair.unresolved"

: >"$fixture/retries"
rm "${late%/*}/stat"
if (acquire_with_wait); then fail 'writer with unavailable identity admitted'; fi
[ ! -s "$fixture/retries" ] || fail 'unverifiable writer was retried'
cp "/proc/$$/stat" "${late%/*}/stat"
cp "$early" "$fixture/early"
rm "$early"
if (acquire_with_wait); then fail 'writer masked unreadable process state'; fi
[ ! -s "$fixture/retries" ] || fail 'unreadable process state was retried'
cp "$fixture/early" "$early"
printf 'ordinary\000' >"$late"

printf 'installed unchanged\n' >"$MERV_BASE/installed"
cp "$MERV_BASE/installed" "$fixture/before"
assert_refusal() {
  [ ! -e "$MERV_REPAIR_ACTION_LOCK" ] && [ ! -e "$MERV_REPAIR_LOCK" ] &&
    [ ! -e "$MERV_REPAIR_MANAGER_LOCK" ] && cmp -s "$fixture/before" "$MERV_BASE/installed" ||
    fail 'refusal left Repair ownership or changed the installed file'
}
clock=0 waits=0 scan_fault=slow-scan
if acquire_with_wait 2>"$fixture/admission.log"; then fail 'admitted after scan exhausted budget'; fi
grep -q 'reason=timeout admission_elapsed=120s' "$fixture/admission.log" &&
  [ "$waits" -eq 0 ] || fail 'scan time was not included in the budget'
assert_refusal
rm "$fixture/clock"
clock=0 scan_fault=post-writer transient=1
acquire_with_wait && owner_ok && release || fail 'writer appearing after acquisition did not drain'
[ "$waits" -eq 1 ] && [ -f "$fixture/post-writer" ] || fail 'post-acquisition writer did not force a wait'
scan_fault= transient=0

for parent_mode in standalone manager; do
  if [ "$parent_mode" = manager ]; then
    lock_acquire_one "$MERV_REPAIR_ACTION_LOCK" fixture-parent || fail 'could not create Manager action owner'
    MERV_ACTION_LOCK_PARENT_HELD=1 MERV_ACTION_LOCK_PARENT_PID=$$
    MERV_ACTION_LOCK_PARENT_START=$LOCK_START MERV_ACTION_LOCK_PARENT_NONCE=fixture-parent
    printf '/bin/sh\000%s/functions/service-event-handler.sh\000update_vlanmgr\000' "$MERV_BASE" >"$late"
  fi
  for rel in vlan_event.lock observation/worker.lock mac_snapshot.lock merv_boot_shield.transient.lock; do
    runtime_release="$MERV_REPAIR_LEGACY_LOCK_ROOT/$rel"
    lock_acquire_one "$runtime_release" fixture-runtime || fail "could not claim $rel"
    waits=0 clock=0 scan_fault=live-read-error
    # The bad live read must be seen only after the runtime lock drains.
    acquire_with_wait 2>"$fixture/admission.log" && fail "admitted with unreadable proc after $rel drained"
    grep -q "lock=${rel##*/} reason=live_owner" "$fixture/admission.log" &&
      [ "$waits" -eq 1 ] && [ ! -e "$runtime_release" ] || fail "did not wait cheaply for $rel"
    lock_acquire_one "$runtime_release" fixture-runtime || fail "could not reclaim $rel for retry"
    waits=0 clock=0 scan_fault=
    acquire_with_wait && owner_ok && release || fail "$parent_mode did not admit after $rel drained"
    [ "$waits" -eq 1 ] || fail "$parent_mode did not exercise a $rel wait"
  done
  if [ "$parent_mode" = manager ]; then
    cmp -s "$fixture/before" "$MERV_BASE/installed" &&
      owner_tuple_matches "$MERV_REPAIR_ACTION_LOCK" "$$" "$LOCK_START" fixture-parent &&
      [ ! -e "$MERV_REPAIR_LOCK" ] && [ ! -e "$MERV_REPAIR_MANAGER_LOCK" ] ||
      fail 'Repair disturbed the authenticated Manager action parent or installed file'
    MERV_ACTION_LOCK_PARENT_NONCE=wrong
    if acquire_with_wait; then fail 'invalid Manager handoff was admitted'; fi
    lock_release_one "$MERV_REPAIR_ACTION_LOCK" fixture-parent || fail 'could not release Manager fixture'
    unset MERV_ACTION_LOCK_PARENT_HELD MERV_ACTION_LOCK_PARENT_PID MERV_ACTION_LOCK_PARENT_START MERV_ACTION_LOCK_PARENT_NONCE
  fi
done
runtime_release=
heal="$MERV_REPAIR_LEGACY_LOCK_ROOT/vlan_event.lock"
lock_acquire_one "$heal" fixture-runtime || fail 'could not create persistent Heal owner'
waits=0 clock=0
if acquire_with_wait 2>"$fixture/admission.log"; then fail 'Heal admitted after timeout'; fi
[ "$waits" -eq 4 ] && grep -q 'reason=timeout admission_elapsed=120s' "$fixture/admission.log" &&
  owner_tuple_matches "$heal" "$$" "$LOCK_START" fixture-runtime || fail 'timeout changed Heal ownership or budget'
assert_refusal
lock_release_one "$heal" fixture-runtime || fail 'could not release persistent Heal fixture'
mkdir "$heal"
printf 'malformed\n' >"$heal/owner"
waits=0
if acquire_with_wait; then fail 'unknown Heal owner was admitted'; fi
[ "$waits" -eq 0 ] && grep -qx malformed "$heal/owner" || fail 'unknown Heal owner was retried or replaced'
assert_refusal
rm -r "$heal"

if [ "$phase" = initial ]; then
  (
    INDEX_FILE="$fixture/restore-index" COHORT="$fixture/restore-cohort"
    printf 'old|0755|1|old|new|entry\n' >"$INDEX_FILE"
    printf '0755 entry\n' >"$COHORT"
    JOURNAL_STATE=publishing TX=1
    ownership=1 restored=0 settled=0 scans=0
    owner_ok() { [ "$ownership" -eq 1 ]; }
    backup_verify() { :; }
    destination_states_known() { :; }
    restore_entry() { restored=1; }
    record_original_state() { :; }
    scan_processes() { scans=$((scans + 1)); }
    sync() { ownership=0; }
    journal_append() { settled=1; }
    lock_acquire_one "$heal" fixture-runtime || fail 'could not own Heal lock for restoration test'
    if restore_transaction; then fail 'rollback admitted a live Heal owner'; fi
    [ "$restored:$settled:$TX:$ROLLBACK_OK:$scans" = 0:0:1:0:0 ] || fail 'rollback touched live runtime state'
    lock_release_one "$heal" fixture-runtime || fail 'could not release Heal lock after refusal'
    if restore_transaction; then fail 'rollback settled with lost ownership'; fi
    [ "$restored:$settled:$TX:$ROLLBACK_OK:$scans" = 1:0:1:0:1 ] || fail 'rollback lost its recovery fence'
    ownership=1 restored=0 scans=0
    sync() { :; }
    restore_transaction && [ "$restored:$settled:$TX:$ROLLBACK_OK:$scans" = 1:1:0:1:2 ] ||
      fail 'synchronous rollback did not scan exactly at the two restoration boundaries'
  ) || exit 1
  for width in 1 2; do
    (
      MERV_BASE="$fixture/publish-$width" STAGE="$fixture/stage-$width"
      TXN_ID=fixture FULL=1 PUBLISHED=0 VERIFIED=0 REPLACEMENTS=2 STAGED_FILES=2 scans=0 checks=0
      mkdir "$MERV_BASE" "$STAGE"
      : >"$fixture/publish-index-$width"
      for target in first second; do
        printf '%s\n' "$target" >"$STAGE/$target"
        chmod 755 "$STAGE/$target"
        digest=$(sha256_file "$STAGE/$target") || fail 'could not hash publication fixture'
        printf 'new|-|0|-|%s|%s\n' "$digest" "$target" >>"$fixture/publish-index-$width"
        cp -p "$STAGE/$target" "$MERV_BASE/$target.mervlan-repair.$TXN_ID.publish.part"
      done
      sync() { :; }
      owner_ok() { checks=$((checks + 1)); }
      scan_processes() { scans=$((scans + 1)); }
      exec 4<"$fixture/publish-index-$width"
      if [ "$width" -eq 1 ]; then
        publish_batch 0755 first && publish_batch 0755 second || fail 'one-file fixture publication'
      else
        publish_batch 0755 first 0755 second || fail 'batched fixture publication'
      fi
      [ "$PUBLISHED:$VERIFIED:$scans:$checks" = 2:2:1:3 ] &&
        cmp -s "$STAGE/first" "$MERV_BASE/first" && cmp -s "$STAGE/second" "$MERV_BASE/second" ||
        fail 'publication did not scan once or recheck ownership for each rename'
    ) || exit 1
  done
fi

for marker in active handoff; do
  guard="$MERV_REPAIR_LEGACY_LOCK_ROOT/merv_boot_shield.$marker"
  case "$marker" in
    active) : >"$guard" ;;
    handoff) printf 'parent_run_id=boot-1704067245-2011\nhandoff_id=pending\nwatchdog_state=abandoned\n' >"$guard" ;;
  esac
  waits=0 clock=0
  if acquire_with_wait 2>"$fixture/admission.log"; then fail "new Repair admitted boot $marker"; fi
  grep -q 'reason=boot_or_dhcp_protection_active' "$fixture/admission.log" &&
    [ "$waits" -eq 4 ] && [ -f "$guard" ] || fail "Repair did not wait while preserving boot $marker"
  assert_refusal
  rm "$guard"
done

# Run the installed Heal predicate with the real v2 record from Repair.
mkdir "$MERV_BASE/settings"
for lib in lib_identity.sh lib_owner_lock.sh lib_update_state.sh; do
  cp "$3/settings/$lib" "$MERV_BASE/settings/" || exit 1
done
MERV_STATE_ROOT="$fixture/mervlan_state"
MERV_UPDATE_MAINTENANCE_LOCK="$MERV_REPAIR_LOCK"
. "$MERV_BASE/settings/lib_update_state.sh"
! merv_update_mutation_blocked || fail 'Heal guard blocked before Repair acquired maintenance'
printf 'ordinary\000' >"$late"
acquire_with_wait || fail 'could not claim maintenance for Heal deferral test'
(
  info() { printf '%s\n' "$*" >"$fixture/heal.log"; }
  error() { fail "$*"; }
  . "$5"
  fail 'a new Heal passed the maintenance gate'
) && grep -q 'Heal deferred' "$fixture/heal.log" || fail 'running Repair did not defer new Heal'
release || fail 'Repair did not release maintenance after Heal deferral'
! merv_update_mutation_blocked || fail 'Heal remained blocked after Repair released maintenance'
assert_refusal
printf '%s\n' 'PASS: timed admission, Heal and observation drain, post-lock retry, and authenticated Manager handoff'
printf '%s\n' 'PASS: uncontended, transient, persistent and fail-closed admission'
DRIVER

failures=0
shell_run=0
run_shell() {
  shell_run=$((shell_run + 1))
  printf 'Repair sequential scan using %s\n' "$*"
  for phase in initial post_acquisition publication; do
    _case="$WORK/$phase.$shell_run"
    if ! env -i PATH="$PATH" SCAN_PHASE="$phase" "$@" "$WORK/driver.sh" \
        "$phase" "$_case" "$ROOT" "$WORK/functions.sh" "$WORK/heal-guard.sh"; then failures=1; fi
  done
}
run_shell /bin/sh
if command -v busybox >/dev/null 2>&1; then run_shell busybox ash; else printf '%s\n' 'BusyBox ash unavailable'; fi
[ "$failures" -eq 0 ] || exit 1
printf 'REPAIR_SEQUENTIAL_SCAN_CONTRACT_OK\n'

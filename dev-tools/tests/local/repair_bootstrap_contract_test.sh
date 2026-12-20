#!/bin/sh
# GROUP=REPAIR RECOVERY CORE
# COLLISION=0
# PRIORITY=1
# Isolated standalone source and publication checks.
set -eu
if [ -n "${MERVLAN_TEST_TMPDIR:-}" ]; then export TMPDIR="$MERVLAN_TEST_TMPDIR"; fi
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
REPAIR="$ROOT/functions/update_mervlan_repair.sh"
MANIFEST="$ROOT/functions/update_mervlan_repair.manifest"
WORK=$(mktemp -d /tmp/mervlan_standalone_fixture.m2.XXXXXX)
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
TAG_OBJECT=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
REMOTE="$WORK/remote/mervlan-fixture"
mkdir -p "$REMOTE"
while IFS=' ' read -r mode path; do
  case "$mode" in format=*|cohort=*|\#*|'') continue ;; esac
  case "$path" in */*) mkdir -p "$REMOTE/${path%/*}" ;; esac
  cp "$ROOT/$path" "$REMOTE/$path"
  chmod "$mode" "$REMOTE/$path"
done <"$MANIFEST"
tar -czf "$WORK/archive.tar.gz" -C "$WORK/remote" mervlan-fixture
cat >"$WORK/curl" <<'CURL'
#!/bin/sh
out= url=
printf '%s\n' "$*" >>"$CURL_LOG"
while [ "$#" -gt 0 ]; do
  case "$1" in -o) out=$2; shift 2 ;; https://*) url=$1; shift ;; *) shift ;; esac
done
if [ "$out" = - ]; then out=/dev/stdout; fi
if [ "${FIXTURE_FAIL_REF:-0}" = 1 ]; then
  printf '%s' "$FIXTURE_SHA" >"$out"
  exit 22
fi
case "$url" in
  https://api.github.com/*/commits/tags%2Fexample)
    # Model the commit endpoint peeling an annotated tag object.
    [ "$FIXTURE_SHA" != "$FIXTURE_TAG_OBJECT" ] || exit 1
    printf '%s' "$FIXTURE_SHA" >"$out" ;;
  https://api.github.com/*) printf '%s' "$FIXTURE_SHA" >"$out" ;;
  https://repair.test/snapshot/*)
    case "${ARCHIVE_CASE:-valid}" in
      oversized) head -c 8388610 /dev/zero >"$out" || :; exit 0 ;;
      exact) head -c 8388608 /dev/zero >"$out" ;;
      partial) printf partial >"$out"; exit 22 ;;
      *) cp "$FIXTURE_ARCHIVE" "$out" ;;
    esac ;;
  *) exit 1 ;;
esac
CURL
chmod 700 "$WORK/curl"
mkdir "$WORK/bin"
HOST_TR=$(/bin/sh -c 'command -v tr')
HOST_MV=$(/bin/sh -c 'command -v mv')
HOST_DF=$(/bin/sh -c 'command -v df')
HOST_RM=$(/bin/sh -c 'command -v rm')
HOST_FIND=$(/bin/sh -c 'command -v find')
cat >"$WORK/bin/tr" <<'TR'
#!/bin/sh
if [ "$#" -eq 2 ] && [ "$1" = '\000' ] && [ "$2" = '\n' ]; then
  printf '.\n' >>"$P2R3_CASE/scans" || exit 1
  if [ "$(wc -l <"$P2R3_CASE/scans")" = "$P2R3_WRITER_SCAN" ]; then
    printf '%s/functions/heal_event.sh\n' "$MERV_BASE"
    exit 0
  fi
fi
exec "$P2R3_HOST_TR" "$@"
TR
cat >"$WORK/bin/df" <<'DF'
#!/bin/sh
if [ "$#" -eq 2 ] && [ "$1" = -Pk ] && [ "$2" = "$MERV_BASE" ] && [ -n "$P2R3_FLASH" ]; then
  printf 'Filesystem 1024-blocks Used Available Capacity Mounted\nfixture 262144 0 %s 0%% fixture\n' "$P2R3_FLASH"
  exit 0
fi
exec "$P2R3_HOST_DF" "$@"
DF
cat >"$WORK/bin/mv" <<'MV'
#!/bin/sh
case "${1:-}:${2:-}:${3:-}" in
  -f:"$MERV_BASE"/*.mervlan-repair.*.publish.part:"$MERV_BASE"/*)
    if [ ! -s "$P2R3_CASE/first-batch" ]; then
      find "$MERV_BASE" -name '*.mervlan-repair.*.publish.part' | wc -l >"$P2R3_CASE/first-batch"
    fi
    "$P2R3_HOST_MV" "$@" || exit 1
    printf '.\n' >>"$P2R3_CASE/renames" || exit 1
    if [ "$P2R3_LOSE_OWNER" = 1 ] && [ ! -e "$P2R3_CASE/lost-maintenance" ]; then
      "$P2R3_HOST_MV" "$MERV_REPAIR_LOCK" "$P2R3_CASE/lost-maintenance" || exit 1
    fi
    exit 0 ;;
  -f:*.repair.*.tmp.*:*/journal)
    "$P2R3_HOST_MV" "$@" || exit 1
    if [ -d "$P2R3_CASE/late-backups" ] && [ "$(tail -n 1 "$3")" = state=committed ]; then
      for record in "$P2R3_CASE"/late-backups/*; do
        "$P2R3_HOST_MV" "$record" "$MERV_REPAIR_BACKUP_ROOT/" || exit 1
      done
      rmdir "$P2R3_CASE/late-backups" || exit 1
    fi
    exit 0 ;;
  */mervlan.repair.*:*/.mervlan.repair-retired.*:)
    "$P2R3_HOST_MV" "$@" || exit 1
    if [ "$P3_RETENTION_FAULT" = lose-owner ]; then
      "$P2R3_HOST_MV" "$MERV_REPAIR_LOCK" "$P2R3_CASE/lost-maintenance" || exit 1
    fi
    exit 0 ;;
esac
exec "$P2R3_HOST_MV" "$@"
MV
cat >"$WORK/bin/rm" <<'RM'
#!/bin/sh
case "$P3_RETENTION_FAULT:${1:-}:${2:-}" in
  partial-delete:-rf:*/.mervlan.repair-retired.*)
    "$P3_HOST_RM" -f "$2/READY"
    exit 1 ;;
esac
exec "$P3_HOST_RM" "$@"
RM
cat >"$WORK/bin/find" <<'FIND'
#!/bin/sh
case "$1" in
  "$MERV_REPAIR_BACKUP_ROOT"/mervlan.repair.*/original)
    printf '.\n' >>"$P2R3_CASE/retention-find" || exit 1 ;;
esac
for arg do
  case "$arg" in '('|')'|'!'|-o|-type) exit 2 ;; esac
done
exec "$P3_HOST_FIND" "$@"
FIND
chmod 700 "$WORK/bin/tr" "$WORK/bin/df" "$WORK/bin/mv" "$WORK/bin/rm" "$WORK/bin/find"
prepare() {
  CASE="$WORK/$1"; BASE="$CASE/jffs/addons/mervlan"; BACKUP="$CASE/jffs/addons/mervlan_backups"
  mkdir -p "$BASE" "$BACKUP" "$CASE/tmp" "$CASE/proc" "$CASE/locks"
  cp -R "$REMOTE"/. "$BASE"/
  mkdir "$CASE/proc/$$"
  cp "/proc/$$/stat" "$CASE/proc/$$/stat"
  printf 'fixture-worker\000' >"$CASE/proc/$$/cmdline"
  printf 'MemAvailable: 400000 kB\n' >"$CASE/meminfo"
  : >"$CASE/curl.log"
}
run_repair() {
  case "${REPAIR_TEST_SHELL:-dash}" in
    busybox)
      # Some host ash builds dispatch applets ahead of PATH. Route the
      # scanner's tr through the same witness while keeping the real entrypoint.
      set -- busybox ash -c 'tr() { "$P3_TR_WRAPPER" "$@"; }; . "$0"' "$REPAIR" "$@" ;;
    *) set -- /bin/sh "$REPAIR" "$@" ;;
  esac
  : >"$CASE/scans"; : >"$CASE/renames"; : >"$CASE/first-batch"
  env PATH="$WORK/bin:$PATH" P2R3_CASE="$CASE" P2R3_HOST_TR="$HOST_TR" P2R3_HOST_MV="$HOST_MV" P2R3_HOST_DF="$HOST_DF" \
    P3_HOST_RM="$HOST_RM" P3_HOST_FIND="$HOST_FIND" P3_TR_WRAPPER="$WORK/bin/tr" \
    P3_RETENTION_FAULT="${FIXTURE_RETENTION_FAULT:-none}" \
    P2R3_FLASH="${FIXTURE_FLASH:-}" P2R3_LOSE_OWNER="${FIXTURE_LOSE_OWNER:-0}" P2R3_WRITER_SCAN="${FIXTURE_WRITER_SCAN:-none}" \
    MERV_BASE="$BASE" MERV_REPAIR_TEST_ONLY=1 \
    MERV_REPAIR_TMP_ROOT="$CASE/tmp" MERV_REPAIR_PROC_ROOT="$CASE/proc" \
    MERV_REPAIR_MEMINFO="$CASE/meminfo" MERV_REPAIR_BACKUP_ROOT="$BACKUP" \
    MERV_REPAIR_LOCK="$CASE/locks/mervlan_maintenance.lock" \
    MERV_REPAIR_ACTION_LOCK="$CASE/locks/mervlan_action.lock" \
    MERV_REPAIR_MANAGER_LOCK="$CASE/locks/mervlan_manager.lock" \
    MERV_REPAIR_LEGACY_LOCK_ROOT="$CASE/locks" \
    MERV_REPAIR_SNAPSHOT_BASE=https://repair.test/snapshot \
    MERV_REPAIR_CURL="$WORK/curl" CURL_LOG="$CASE/curl.log" \
    FIXTURE_SHA="$SHA" FIXTURE_TAG_OBJECT="$TAG_OBJECT" FIXTURE_FAIL_REF="${FAIL_REF:-0}" ARCHIVE_CASE="${ARCHIVE_CASE:-valid}" \
    FIXTURE_ARCHIVE="${ARCHIVE_OVERRIDE:-$WORK/archive.tar.gz}" \
    ${MODE_ARG:-} ${FAULT_ARG:-} "$@" >"$CASE/out" 2>&1
}
assert_scans() {
  actual_scans=$(wc -l <"$CASE/scans")
  [ "$actual_scans" -eq "$1" ] || fail "${CASE##*/}: expected $1 scans, saw $actual_scans"
}
for selector in pre_v0.53.29-RC3-repair-test refs/heads/pre_v0.53.29-RC3-repair-test refs/tags/example; do
  prepare "case$(printf '%s' "$selector" | tr / _)"
  run_repair "$selector" || { cat "$CASE/out"; fail "selector $selector"; }
  [ "$(wc -l <"$CASE/curl.log")" -eq 2 ] || fail 'expected one resolution and one download'
  case "$selector" in
    refs/heads/*|refs/tags/*) expected=${selector#refs/} ;;
    *) expected=heads/$selector ;;
  esac
  expected=$(printf '%s' "$expected" | sed 's,/,%2F,g')
  grep -Fq "/commits/$expected" "$CASE/curl.log" || fail 'wrong ref namespace'
  grep -Fq 'Accept: application/vnd.github.sha' "$CASE/curl.log" || fail 'commit SHA media type missing'
  grep -Fq "https://repair.test/snapshot/$SHA" "$CASE/curl.log" || fail 'archive not pinned'
  grep -Fq 'replaced=0 verified no-op' "$CASE/out" || fail 'adaptive default not a no-op'
  assert_scans 3
done
pass 'branch, explicit branch and tag resolve once and default to no-op'
prepare commit
run_repair "$SHA" || { cat "$CASE/out"; fail 'commit'; }
[ "$(wc -l <"$CASE/curl.log")" -eq 1 ] || fail 'commit performed ref resolution'
pass 'commit skips resolution'
prepare offline
printf '# damage\n' >>"$BASE/functions/update_mervlan.sh"
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'offline'; }
[ ! -s "$CASE/curl.log" ] || fail 'offline contacted curl'
grep -Fq "sha256=$(sha256sum "$WORK/archive.tar.gz" | awk '{print $1}')" "$CASE/out" || fail 'offline digest identity'
grep -Fq 'replaced=1 ' "$CASE/out" || fail 'adaptive damage count'
cmp -s "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh" || fail 'damage not repaired'
assert_scans 4
pass 'offline digest and selective repair without network'
prepare full
MODE_ARG=FULL=1
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'full'; }
unset MODE_ARG
grep -Fq 'replaced=58 ' "$CASE/out" || fail 'full publication count'
[ "$(cat "$CASE/first-batch")" -eq 58 ] && [ "$(wc -l <"$CASE/renames")" -eq 58 ] || fail 'full did not publish a 58-file batch'
assert_scans 4
pass 'explicit full publishes all targets'
prepare single
printf '# first damage\n' >>"$BASE/functions/update_mervlan.sh"
printf '# second damage\n' >>"$BASE/functions/mervlan_boot.sh"
FIXTURE_FLASH=8192 run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'one-file batches'; }
[ "$(cat "$CASE/first-batch")" -eq 1 ] && [ "$(wc -l <"$CASE/renames")" -eq 2 ] || fail 'low flash did not use one-file batches'
assert_scans 4
pass 'two one-file batches share one publication scan'

prepare late-writer
printf '# original damage\n' >>"$BASE/functions/update_mervlan.sh"
cp "$BASE/functions/update_mervlan.sh" "$CASE/original"
if FIXTURE_WRITER_SCAN=3 run_repair local "$WORK/archive.tar.gz"; then fail 'writer appearing after admission was accepted'; fi
grep -q 'reason=recognized_writer' "$CASE/out" && [ ! -s "$CASE/renames" ] &&
  cmp -s "$CASE/original" "$BASE/functions/update_mervlan.sh" || fail 'first publication scan missed the writer'
assert_scans 5

prepare ownership-loss
for target in functions/update_mervlan.sh functions/mervlan_boot.sh; do
  printf '# original damage\n' >>"$BASE/$target"
done
cp "$BASE/functions/update_mervlan.sh" "$CASE/update-before"
cp "$BASE/functions/mervlan_boot.sh" "$CASE/boot-before"
if FIXTURE_LOSE_OWNER=1 run_repair local "$WORK/archive.tar.gz"; then fail 'published after ownership loss'; fi
[ "$(wc -l <"$CASE/renames")" -eq 1 ] && grep -q 'rollback skipped' "$CASE/out" || fail 'ownership loss did not stop publication'
assert_scans 3
set -- "$BACKUP"/mervlan.repair.*
[ "$#" -eq 1 ] && grep -qx 'state=publishing' "$1/journal" || fail 'interrupted publication lost its recovery fence'
REPAIR="$1/recover.sh" run_repair recover "${1##*/}" || { cat "$CASE/out"; fail 'cold recovery after ownership loss'; }
cmp -s "$CASE/update-before" "$BASE/functions/update_mervlan.sh" && cmp -s "$CASE/boot-before" "$BASE/functions/mervlan_boot.sh" ||
  fail 'cold Recovery did not restore both original files'
assert_scans 4
pass 'ownership loss stops the next file and cold Recovery restores the originals'
prepare rollback
printf '# original damage\n' >>"$BASE/functions/update_mervlan.sh"
cp "$BASE/functions/update_mervlan.sh" "$CASE/original"
original_mode=$(stat -c %a "$BASE/functions/update_mervlan.sh")
FAULT_ARG=MERV_REPAIR_TEST_FAIL_AFTER_AT=1
if run_repair local "$WORK/archive.tar.gz"; then fail 'injected failure succeeded'; fi
unset FAULT_ARG
cmp -s "$CASE/original" "$BASE/functions/update_mervlan.sh" || fail 'rollback did not restore original'
[ "$(stat -c %a "$BASE/functions/update_mervlan.sh")" = "$original_mode" ] || fail 'rollback did not restore mode'
! grep -Fq '] SUCCESS ' "$CASE/out" || fail 'failure reported success'
assert_scans 5
pass 'failure after first publication restores original'
set -- "$BACKUP"/mervlan.repair.*
[ "$#" -eq 1 ] && [ -f "$1/recover.sh" ] || fail 'persistent rollback helper missing'
transaction=$1
sed '/^state=rolled-back$/d' "$transaction/journal" >"$CASE/publishing"
mkdir "$CASE/bin"
cat >"$CASE/bin/ps" <<'PS'
#!/bin/sh
# Other parallel host tests can run their own Manager and boot wrappers.
# Keep the real BusyBox header and processes for this simulated router only.
[ -n "${P2R3_CASE:-}" ] && [ "$#" -eq 1 ] && [ "$1" = w ] || exit 1
snapshot=$(busybox ps "$@") || exit 1
[ -n "$snapshot" ] || exit 1
if [ -f "$P2R3_CASE/fixture-manager" ]; then
  snapshot="$snapshot
999999 admin sh $P2R3_CASE/jffs/addons/mervlan/functions/mervlan_manager.sh apply"
  : >"$P2R3_CASE/manager-observed" || exit 1
fi
printf '%s\n' "$snapshot" | awk -v root="$P2R3_CASE/" 'NR == 1 || index($0, root)'
PS
cat >"$CASE/bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2:$3" = '-t:filter:-L' ] || exit 2
case "$4" in
  INPUT|FORWARD) printf 'Bridge chain: %s, entries: 0, policy: ACCEPT\n' "$4" ;;
  *) exit 1 ;;
esac
EBTABLES
chmod 700 "$CASE/bin/ps" "$CASE/bin/ebtables"
parent_run=boot-1704067245-2011
printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned\n' "$parent_run" >"$CASE/abandoned"
run_retirement() {
  _retire_script="$BASE/functions/mervlan_boot_wrap.sh"
  if [ "$1" = busybox ]; then
    # Native ash can dispatch both env and ps internally, ignoring PATH.
    # Redirect just this probe in a private copy of the restored wrapper.
    [ "$(grep -Fc 'exec env ps w ' "$_retire_script")" = 1 ] || fail 'unexpected retirement probe'
    sed 's@exec env ps w @exec "$P2R3_CASE/bin/ps" w @' "$_retire_script" >"$CASE/retire.sh" ||
      fail 'could not isolate the BusyBox retirement probe'
    _retire_script="$CASE/retire.sh"
  fi
  PATH="$CASE/bin:$PATH" VAR_SETTINGS_LOADED=1 LOCKDIR="$CASE/locks" TMPDIR="$CASE/tmp" \
    LOGDIR="$CASE/logs" LOGROOT="$CASE/logs" LOG_SYSLOG=0 MERV_STATE_ROOT="$CASE/state" \
    MERV_DHCP_HOLD_STATE_ROOT="$CASE/locks/dhcp_hold" MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD \
    REPAIR="$_retire_script" REPAIR_TEST_SHELL=$1 run_repair retire-abandoned-handoff "${2:-$parent_run}"
}
for shell in dash busybox; do
  cp "$CASE/publishing" "$transaction/journal"
  cp -p "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh"
  rm "$BASE/settings/lib_update_state.sh" "$BASE/settings/lib_owner_lock.sh"
  mkdir -p "$CASE/locks/dhcp_hold/owners/fixture"
  : >"$CASE/locks/dhcp_hold/owners/fixture/ready"
  if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
    fail "$shell Recovery admitted an active DHCP hold"
  fi
  grep -q 'reason=boot_or_dhcp_protection_active' "$CASE/out" &&
    cmp -s "$CASE/publishing" "$transaction/journal" &&
    cmp -s "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh" ||
    fail "$shell Recovery changed the active transaction on refusal"
  rm "$CASE/locks/dhcp_hold/owners/fixture/ready"
  rmdir "$CASE/locks/dhcp_hold/owners/fixture"
  for marker in dhcp_hold/state.lock dhcp_hold/recovery.pending dhcp_hold/failsafe/fixture merv_boot_shield.handoff; do
    case "$marker" in
      */state.lock|*/failsafe/*) mkdir -p "$CASE/locks/$marker" ;;
      merv_boot_shield.handoff)
        { cat "$CASE/abandoned"; printf '\n'; } >"$CASE/locks/$marker" ;;
      *) : >"$CASE/locks/$marker" ;;
    esac
    if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
      fail "$shell Recovery admitted unresolved $marker"
    fi
    grep -q 'reason=boot_or_dhcp_protection_active' "$CASE/out" &&
      [ -e "$CASE/locks/$marker" ] && cmp -s "$CASE/publishing" "$transaction/journal" ||
      fail "$shell refusal changed protection evidence or the Repair journal"
    # Set aside synthetic obstructions before checking independent file restoration.
    mv "$CASE/locks/$marker" "$CASE/$shell-${marker##*/}"
  done
  cp "$CASE/abandoned" "$CASE/locks/merv_boot_shield.handoff"
  if run_retirement "$shell"; then fail "$shell boot retirement bypassed the publishing journal"; fi
  grep -q 'settle the interrupted standalone Repair first' "$CASE/out" || fail "$shell boot fence did not report the dependency"
  : >"$CASE/locks/merv_boot_shield.active"
  if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
    fail "$shell Recovery admitted an abandoned handoff alongside active boot protection"
  fi
  mv "$CASE/locks/merv_boot_shield.active" "$CASE/$shell-boot-active"
  : >"$CASE/locks/dhcp_hold/recovery.pending"
  if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
    fail "$shell abandoned handoff overrode DHCP recovery evidence"
  fi
  cmp -s "$CASE/abandoned" "$CASE/locks/merv_boot_shield.handoff" &&
    [ -f "$CASE/locks/dhcp_hold/recovery.pending" ] && cmp -s "$CASE/publishing" "$transaction/journal" ||
    fail "$shell refusal altered the handoff or pending DHCP recovery"
  mv "$CASE/locks/dhcp_hold/recovery.pending" "$CASE/$shell-coexisting-recovery.pending"
  printf '/bin/sh\000%s/functions/heal_event.sh\000' "$BASE" >"$CASE/proc/$$/cmdline"
  if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
    fail "$shell abandoned handoff bypassed a recognized live writer"
  fi
  grep -q 'reason=recognized_writer' "$CASE/out" || fail "$shell live writer did not trigger a scanner refusal"
  printf 'fixture-worker\000' >"$CASE/proc/$$/cmdline"
  REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}" ||
    { cat "$CASE/out"; fail "$shell independent Recovery"; }
  grep -qx 'state=rolled-back' "$transaction/journal" &&
    cmp -s "$CASE/original" "$BASE/functions/update_mervlan.sh" &&
    cmp -s "$REMOTE/settings/lib_update_state.sh" "$BASE/settings/lib_update_state.sh" &&
    cmp -s "$REMOTE/settings/lib_owner_lock.sh" "$BASE/settings/lib_owner_lock.sh" || fail "$shell restoration differed"
  cmp -s "$CASE/abandoned" "$CASE/locks/merv_boot_shield.handoff" || fail "$shell Recovery changed the abandoned record"
  # Settlement alone must not permit retirement while a local Manager is present.
  : >"$CASE/fixture-manager"
  if run_retirement "$shell"; then fail "$shell retirement admitted a fixture Manager"; fi
  [ -f "$CASE/manager-observed" ] &&
    cmp -s "$CASE/abandoned" "$CASE/locks/merv_boot_shield.handoff" ||
    fail "$shell Manager refusal did not observe the process and preserve the handoff"
  rm "$CASE/fixture-manager" "$CASE/manager-observed"
  run_retirement "$shell" || { cat "$CASE/out"; fail "$shell production handoff retirement after settlement"; }
  set -- "$CASE/locks/merv_boot_shield.handoff.retired."*
  [ "$#" -eq 1 ] && cmp -s "$CASE/abandoned" "$1" && [ ! -e "$CASE/locks/merv_boot_shield.handoff" ] ||
    fail "$shell retirement did not preserve the exact handoff"
  mv "$1" "$CASE/$shell-retired"
  for var_parent in boot-1704067245-412 boot-1704067245-24123; do
    printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned\n' "$var_parent" >"$CASE/abandoned-$var_parent"
    cp "$CASE/publishing" "$transaction/journal"
    cp -p "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh"
    { cat "$CASE/abandoned-$var_parent"; printf '\n'; } >"$CASE/locks/merv_boot_shield.handoff"
    if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
      fail "$shell Recovery admitted trailing-newline abandoned handoff for $var_parent"
    fi
    printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned' "$var_parent" >"$CASE/locks/merv_boot_shield.handoff"
    if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
      fail "$shell Recovery admitted missing-newline abandoned handoff for $var_parent"
    fi
    cp "$CASE/abandoned-$var_parent" "$CASE/locks/merv_boot_shield.handoff"
    REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}" ||
      { cat "$CASE/out"; fail "$shell Recovery rejected valid variable-length abandoned handoff $var_parent"; }
    cmp -s "$CASE/abandoned-$var_parent" "$CASE/locks/merv_boot_shield.handoff" ||
      fail "$shell Recovery altered variable-length abandoned handoff $var_parent"
    printf 'parent_run_id=%s\nhandoff_id=pending\nwatchdog_state=abandoned' "$var_parent" >"$CASE/locks/merv_boot_shield.handoff"
    if run_retirement "$shell" "$var_parent"; then
      fail "$shell production handoff retirement accepted missing-newline $var_parent"
    fi
    cp "$CASE/abandoned-$var_parent" "$CASE/locks/merv_boot_shield.handoff"
    run_retirement "$shell" "$var_parent" ||
      { cat "$CASE/out"; fail "$shell production handoff retirement rejected valid $var_parent"; }
    set -- "$CASE/locks/merv_boot_shield.handoff.retired."*
    [ "$#" -eq 1 ] && cmp -s "$CASE/abandoned-$var_parent" "$1" && [ ! -e "$CASE/locks/merv_boot_shield.handoff" ] ||
      fail "$shell variable-length retirement did not preserve exact $var_parent"
    mv "$1" "$CASE/$shell-retired-$var_parent"
  done
done
pass 'persistent Recovery refuses DHCP Hold and restores files with installed libraries unavailable under Dash and BusyBox'
pass 'stale publications fail closed and the production boot wrapper retires exact abandoned handoffs (3-, 4-, and 5-digit PIDs) after Repair settlement'

# Use the existing isolated ebtables backend with production DHCP lease and
# settlement functions. Keep its command log to detect even transient writes.
(
PATH="$CASE/bin:$PATH"
FAKE_EBTABLES_STATE="$CASE/firewall"
export PATH FAKE_EBTABLES_STATE
awk "/^cat > .* <<'FAKE_EBTABLES'/{copy=1; next} /^FAKE_EBTABLES$/{exit} copy" \
  "$ROOT/dev-tools/tests/router/mervlan_selftest.sh" >"$CASE/bin/ebtables"
[ -s "$CASE/bin/ebtables" ] || fail 'could not isolate fake ebtables'
cat >"$CASE/dhcp-driver" <<'DHCP'
set -eu
. "$MERV_BASE/settings/lib_mervqt.sh"
info() { :; }
warn() { :; }
error() { :; }
observe_healthy() { printf 'healthy\n'; }
case "$1" in
  failsafe)
    merv_dhcp_hold_acquire manager p3-repair-test
    merv_dhcp_hold_mark_mutating "$MERV_DHCP_HOLD_TOKEN"
    MERV_DHCP_FAILSAFE_FAILED_INTERFACES='wl0.1 wl1.1' \
      MERV_DHCP_FAILSAFE_MISSING_RULES="$(merv_dhcp_hold_rules_observed)" \
      merv_dhcp_hold_abandon "$MERV_DHCP_HOLD_TOKEN" final-verification-failed
    merv_dhcp_hold_rules_present
    ;;
  pending)
    merv_dhcp_state_lock_acquire
    _merv_dhcp_queue_recovery_locked settle-verification-failed
    merv_dhcp_state_lock_release "$MERV_DHCP_STATE_LOCK_NONCE"
    ;;
  settle)
    merv_dhcp_hold_acquire manager p3-settlement-test
    token=$MERV_DHCP_HOLD_TOKEN
    merv_dhcp_hold_mark_mutating "$token"
    if merv_dhcp_hold_clear_failsafes "$token" p3-placement-verified; then exit 1; fi
    merv_dhcp_hold_wait_stable observe_healthy : 1 1
    merv_dhcp_hold_mark_verified "$token" p3-placement-verified
    merv_dhcp_hold_clear_failsafes "$token" p3-placement-verified
    merv_dhcp_hold_release "$token"
    merv_dhcp_hold_rules_absent
    ;;
esac
DHCP
run_dhcp() {
  case "$shell" in
    dash) set -- dash "$CASE/dhcp-driver" "$@" ;;
    busybox) set -- busybox ash "$CASE/dhcp-driver" "$@" ;;
  esac
  env PATH="$CASE/bin:$PATH" MERV_BASE="$BASE" LOCKDIR="$CASE/locks" \
    MERV_DHCP_HOLD_STATE_ROOT="$hold" MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD \
    MERV_DHCP_SETTLE_TICK_CMD=: FAKE_EBTABLES_STATE="$CASE/firewall" "$@" >"$CASE/dhcp.out" 2>&1 ||
    { cat "$CASE/dhcp.out"; fail "$shell production DHCP fixture"; }
}
hold="$CASE/locks/dhcp_hold"
mkdir -p "$CASE/firewall/chains"
: >"$CASE/firewall/chains/INPUT"; : >"$CASE/firewall/chains/FORWARD"
for shell in dash busybox; do
  for evidence in failsafe pending; do
    run_dhcp "$evidence"
    cp "$CASE/publishing" "$transaction/journal"
    cp -p "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh"
    rm "$BASE/settings/lib_mervqt.sh"
    if [ "$evidence" = failsafe ]; then
      for incomplete in .recovery.pending.tmp.123 intents/.claim handoffs/requested; do
        : >"$hold/$incomplete"
        if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
          fail "$shell accepted $incomplete alongside a retained failsafe"
        fi
        [ -f "$hold/$incomplete" ] && cmp -s "$CASE/publishing" "$transaction/journal" ||
          fail "$shell refusal changed the protection or Repair journal"
        rm "$hold/$incomplete"
      done
      set -- "$hold"/failsafe/*
      canonical=$1
      for invalid in 123 "heal-${canonical##*/}"; do
        renamed="$hold/failsafe/$invalid"
        mv "$canonical" "$renamed"
        if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
          fail "$shell accepted failsafe directory $invalid with a mismatched identity"
        fi
        grep -q 'reason=boot_or_dhcp_protection_active' "$CASE/out" &&
          cmp -s "$CASE/publishing" "$transaction/journal" &&
          [ -f "$renamed/ready" ] || fail "$shell did not preserve the refused failsafe or transaction"
        mv "$renamed" "$canonical"
      done
      mv "$1/ready" "$CASE/ready"
      ln -s "$CASE/ready" "$1/ready"
      if REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}"; then
        fail "$shell accepted a symlinked failsafe field"
      fi
      rm "$1/ready"; mv "$CASE/ready" "$1/ready"
    fi
    cp -pR "$hold" "$CASE/hold.before"
    cp -pR "$CASE/firewall" "$CASE/firewall.before"
    REPAIR="$transaction/recover.sh" REPAIR_TEST_SHELL=$shell run_repair recover "${transaction##*/}" ||
      { cat "$CASE/out"; fail "$shell independent Recovery with production $evidence evidence"; }
    assert_scans 4
    grep -qx 'state=rolled-back' "$transaction/journal" &&
      cmp -s "$CASE/original" "$BASE/functions/update_mervlan.sh" &&
      cmp -s "$REMOTE/settings/lib_mervqt.sh" "$BASE/settings/lib_mervqt.sh" &&
      diff -r "$CASE/hold.before" "$hold" && diff -r "$CASE/firewall.before" "$CASE/firewall" ||
      fail "$shell restoration or protection changed unexpectedly with $evidence"
    rm -rf "$CASE/hold.before" "$CASE/firewall.before"
    run_dhcp settle
    [ ! -e "$hold/recovery.pending" ] && [ -z "$(ls -A "$hold/failsafe")" ] ||
      fail "$shell verified settlement left DHCP evidence behind"
  done
done
pass 'cold Recovery preserves production DHCP failsafe and pending evidence and firewall rules until verified settlement'
)

copy_transaction() {
  cp -pR "$1" "$2"
  sed -i "s/^txn_id=.*/txn_id=${2##*/}/" "$2/READY"
}
rolled_back=$transaction
prepare retention
run_repair local "$WORK/archive.tar.gz" || fail 'retention no-op fixture'
[ -z "$(ls -A "$BACKUP")" ] || fail 'empty adaptive no-op created a backup'
printf '# first repair\n' >>"$BASE/functions/update_mervlan.sh"
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'retention initial commit'; }
set -- "$BACKUP"/mervlan.repair.*
[ "$#" -eq 1 ] && [ -f "$1/READY" ] || fail 'missing first committed backup'
first=$1
copy_transaction "$first" "$BACKUP/mervlan.repair.1.1.0"
copy_transaction "$rolled_back" "$BACKUP/mervlan.repair.2.1.0"
mkdir "$CASE/late-backups" "$BACKUP/.mervlan.recovery" "$BACKUP/mervlan.repair.unknown"
printf 'format=1\nstate=prepared\n' >"$BACKUP/mervlan.repair.unknown/journal"
for path in mervlan.backup.20261204-000000.tar.gz mervlan.manual.backup.20261204.tar.gz recover.sh; do
  printf 'keep\n' >"$BACKUP/$path"
done
for id in 3 4 5 6 7 9 10; do copy_transaction "$first" "$CASE/late-backups/mervlan.repair.$id.1.0"; done
sed -i '/^done|/d;s/^state=committed$/state=rolled-back/' "$CASE/late-backups/mervlan.repair.3.1.0/journal"
sed -i '/^state=publishing$/d' "$CASE/late-backups/mervlan.repair.3.1.0/journal"
sed -i '/^done|/d;/^state=committed$/d' "$CASE/late-backups/mervlan.repair.4.1.0/journal"
printf 'garbage\nstate=rolled-back\n' >>"$CASE/late-backups/mervlan.repair.5.1.0/journal"
ln -s "$BACKUP/recover.sh" "$CASE/late-backups/mervlan.repair.6.1.0/original/extra"
printf 'keep\n' >"$CASE/late-backups/mervlan.repair.7.1.0/original/extra"
ln -s "$BACKUP/.mervlan.recovery" "$CASE/late-backups/mervlan.repair.8.1.0"
mkfifo "$CASE/late-backups/mervlan.repair.9.1.0/original/fifo"
unsafe_name=$(printf 'unsafe\nname')
: >"$CASE/late-backups/mervlan.repair.10.1.0/original/$unsafe_name"
printf '# second repair\n' >>"$BASE/functions/update_mervlan.sh"
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'retention second commit'; }
assert_scans 4
[ -s "$CASE/retention-find" ] || fail 'retention did not use the restricted find fixture'
for removed in "$first" "$BACKUP"/mervlan.repair.[12].1.0; do
  [ ! -e "$removed" ] || fail "settled backup survived cleanup: $removed"
done
current=$(sed -n 's/.* SUCCESS .*backup=\([^ ]*\).*/\1/p' "$CASE/out")
[ -f "$BACKUP/$current/READY" ] || fail 'retention removed current backup'
for id in 3 4 5 6 7 8 9 10; do [ -e "$BACKUP/mervlan.repair.$id.1.0" ] || fail "removed unverified backup $id"; done
[ -p "$BACKUP/mervlan.repair.9.1.0/original/fifo" ] &&
  [ -f "$BACKUP/mervlan.repair.10.1.0/original/$unsafe_name" ] || fail 'retention changed unsupported members'
for path in mervlan.backup.20261204-000000.tar.gz mervlan.manual.backup.20261204.tar.gz recover.sh; do
  grep -qx keep "$BACKUP/$path" || fail "retention changed $path"
done
[ -d "$BACKUP/.mervlan.recovery" ] && [ -d "$BACKUP/mervlan.repair.unknown" ] ||
  fail 'retention changed independent Recovery or an unexpected transaction name'
mkdir "$CASE/unverified"
mv "$BACKUP"/mervlan.repair.[3-9].1.0 "$BACKUP"/mervlan.repair.10.1.0 "$CASE/unverified/"

printf '# third repair\n' >>"$BASE/functions/update_mervlan.sh"
FIXTURE_RETENTION_FAULT=partial-delete run_repair local "$WORK/archive.tar.gz" ||
  { cat "$CASE/out"; fail 'partial retention deletion invalidated commit'; }
grep -q '] RETENTION .*cleanup incomplete' "$CASE/out" &&
  [ ! -e "$BACKUP/$current" ] && [ -d "$BACKUP/.mervlan.repair-retired.${current#mervlan.repair.}" ] ||
  fail 'failed cleanup left a partially deleted canonical transaction or hid a failure'
current=$(sed -n 's/.* SUCCESS .*backup=\([^ ]*\).*/\1/p' "$CASE/out")
before=$(ls -A "$BACKUP")
run_repair local "$WORK/archive.tar.gz" || fail 'retention remnant blocked adaptive no-op'
assert_scans 3
[ "$(ls -A "$BACKUP")" = "$before" ] || fail 'adaptive no-op touched backups'

printf '# fourth repair\n' >>"$BASE/functions/update_mervlan.sh"
if FIXTURE_RETENTION_FAULT=lose-owner run_repair local "$WORK/archive.tar.gz"; then
  fail 'success reported after loss of maintenance ownership'
fi
grep -q '] RETENTION .*cleanup incomplete' "$CASE/out" &&
  grep -qx state=committed "$BACKUP"/mervlan.repair.[0-9]*/journal &&
  [ -f "$BACKUP/.mervlan.repair-retired.${current#mervlan.repair.}/READY" ] ||
  fail 'ownership loss allowed deletion or invalidated durable commit'
printf '# fifth repair\n' >>"$BASE/functions/update_mervlan.sh"
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'retention repeat after interruption'; }
set -- "$BACKUP"/mervlan.repair.[0-9]*
[ "$#" -eq 1 ] && grep -qx state=committed "$1/journal" || fail 'repeated retention lost the latest commit'
pass 'standalone retention verifies settled backups, retires before deletion, and preserves uncertain and unrelated records'
prepare invalid
for selector in '' refs/unknown/x 'bad..ref' '-bad' abcdef abcdef0123456789ABCDEF0123456789abcdef01 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; do
  if run_repair "$selector"; then fail "invalid selector $selector"; fi
done
[ ! -s "$CASE/curl.log" ] || fail 'invalid selector reached network'
MODE_ARG=FULL=invalid
if run_repair "$SHA"; then fail 'invalid mode'; fi
unset MODE_ARG
if run_repair local relative.tar.gz; then fail 'relative archive'; fi
ln -s "$WORK/archive.tar.gz" "$WORK/link.tar.gz"
if run_repair local "$WORK/link.tar.gz"; then fail 'symlink archive'; fi
ln -s "$WORK" "$WORK/linkdir"
if run_repair local "$WORK/linkdir/archive.tar.gz"; then fail 'symlink ancestor'; fi
truncate -s 8388609 "$WORK/oversized.tar.gz"
if run_repair local "$WORK/oversized.tar.gz"; then fail 'oversized archive'; fi
pass 'invalid selectors, paths and modes fail before network'
prepare malformed
SHA=bad
if run_repair refs/tags/example; then fail 'malformed resolution'; fi
[ "$(wc -l <"$CASE/curl.log")" -eq 1 ] || fail 'malformed resolution triggered fallback'
prepare oversized_ref
SHA=$(printf '%0200d' 0)
if run_repair refs/tags/example; then fail 'oversized resolution'; fi
[ "$(wc -l <"$CASE/curl.log")" -eq 1 ] || fail 'oversized resolution triggered fallback'
SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
prepare failed_ref
FAIL_REF=1
if run_repair refs/heads/example; then fail 'failed resolution with valid-looking response'; fi
unset FAIL_REF
[ "$(wc -l <"$CASE/curl.log")" -eq 1 ] || fail 'failed resolution triggered fallback'
pass 'failed, malformed and oversized resolution fails without archive fallback'
printf '\n# different engine\n' >>"$REMOTE/functions/update_mervlan_repair.sh"
tar -czf "$WORK/mismatch.tar.gz" -C "$WORK/remote" mervlan-fixture
cp "$REPAIR" "$REMOTE/functions/update_mervlan_repair.sh"
chmod 755 "$REMOTE/functions/update_mervlan_repair.sh"
prepare mismatch
ARCHIVE_OVERRIDE="$WORK/mismatch.tar.gz"
if run_repair refs/heads/moved; then fail 'engine mismatch'; fi
unset ARCHIVE_OVERRIDE
grep -Fq 'does not match trusted bootstrap' "$CASE/out" || fail 'engine mismatch diagnostic'
cmp -s "$REPAIR" "$BASE/functions/update_mervlan_repair.sh" || fail 'mismatch published'
pass 'moved branch or differing executable refuses publication'
printf '\n# different manifest\n' >>"$REMOTE/functions/update_mervlan_repair.manifest"
tar -czf "$WORK/incompatible.tar.gz" -C "$WORK/remote" mervlan-fixture
cp "$MANIFEST" "$REMOTE/functions/update_mervlan_repair.manifest"
chmod 644 "$REMOTE/functions/update_mervlan_repair.manifest"
prepare incompatible
ARCHIVE_OVERRIDE="$WORK/incompatible.tar.gz"
if run_repair "$SHA"; then fail 'incompatible manifest'; fi
unset ARCHIVE_OVERRIDE
grep -Fq 'incompatible source' "$CASE/out" || fail 'incompatible source diagnostic'
cmp -s "$REPAIR" "$BASE/functions/update_mervlan_repair.sh" || fail 'incompatible source published'
pass 'incompatible manifest refuses publication'
sed '/^trap cleanup 0/,$d' "$REPAIR" >"$WORK/helpers"
(
  fixture_work=$WORK
  fixture_manifest=$MANIFEST
  MERV_REPAIR_TMP_ROOT="$WORK/handoff-root"
  mkdir -p "$MERV_REPAIR_TMP_ROOT/mervlan_lean.test/extract/mervlan-fixture/functions" \
    "$MERV_REPAIR_TMP_ROOT/mervlan_lean.test/stage" "$MERV_REPAIR_TMP_ROOT/mervlan_lean.test/protected"
  . "$WORK/helpers"
  hand="$MERV_REPAIR_TMP_ROOT/mervlan_lean.test"
  printf 'lean-repair-v1\n' >"$hand/.owner"
  cp "$fixture_work/archive.tar.gz" "$hand/snapshot.tar.gz"
  cp "$0" "$hand/extract/mervlan-fixture/functions/update_mervlan_repair.sh"
  cp "$fixture_manifest" "$hand/extract/mervlan-fixture/functions/"
  digest=$(sha256_file "$hand/snapshot.tar.gz")
  started=$(proc_start "$$" "$MERV_REPAIR_OWNER_PROC_ROOT")
  (umask 077; printf 'format=2\nkind=local\nidentity=%s\nroot=mervlan-fixture\npid=%s\nproc_start_time=%s\nfull=0\n' "$digest" "$$" "$started" >"$hand/.handoff")
  repair_handoff_adopt --continue "$hand" || exit 1
  printf x >>"$hand/snapshot.tar.gz"
  if repair_handoff_adopt --continue "$hand"; then exit 1; fi
) || fail 'local handoff identity verification'
pass 'local handoff accepts its digest and rejects a changed snapshot'
(
  fixture_work=$WORK
  MERV_REPAIR_TMP_ROOT="$WORK/collisions"
  mkdir -p "$MERV_REPAIR_TMP_ROOT"
  . "$fixture_work/helpers"
  RUN_START=123456
  date() { printf '123456\n'; }
  i=0
  while [ "$i" -lt 8 ]; do
    dir="$MERV_REPAIR_TMP_ROOT/mervlan_lean.$RUN_START.$$.$i"
    mkdir "$dir"
    printf 'lean-repair-v1\n' >"$dir/.owner"
    printf 'keep\n' >"$dir/sentinel"
    i=$((i+1))
  done
  if create_work; then exit 1; fi
  [ -z "$WORK" ] || exit 1
  [ "$(cat "$dir/sentinel")" = keep ] || exit 1
  i=0
  while [ "$i" -lt 16 ]; do
    dir="$MERV_REPAIR_TMP_ROOT/mervlan_recovery.123456.$$.$i"
    mkdir "$dir"
    printf 'keep\n' >"$dir/sentinel"
    i=$((i+1))
  done
  if create_recovery_work; then exit 1; fi
  [ -z "$WORK" ] && [ "$(cat "$dir/sentinel")" = keep ] || exit 1
  MERV_BASE="$fixture_work/installed"
  MERV_REPAIR_BACKUP_ROOT="$fixture_work/collision-backups"
  mkdir -p "$MERV_REPAIR_BACKUP_ROOT"
  i=0
  while [ "$i" -lt 16 ]; do
    dir="$MERV_REPAIR_BACKUP_ROOT/mervlan.repair.123456.$$.$i"
    mkdir "$dir"
    printf 'keep\n' >"$dir/sentinel"
    i=$((i+1))
  done
  saved_mode=$(stat -c %a "$dir")
  prior_transactions_clear() { return 0; }
  if new_transaction; then exit 1; fi
  [ -z "$TXN_DIR" ] && [ -z "$TXN_ID" ] || exit 1
  [ "$(stat -c %a "$dir")" = "$saved_mode" ] && [ "$(cat "$dir/sentinel")" = keep ] || exit 1
) || fail 'workspace collision adopted an existing directory'
pass 'exhausted workspace and backup names preserve existing directories'
for archive_case in oversized exact partial; do
  prepare "transfer_$archive_case"
  ARCHIVE_CASE=$archive_case
  if run_repair "$SHA"; then fail "$archive_case archive accepted"; fi
  unset ARCHIVE_CASE
  set -- "$CASE/tmp"/mervlan_lean.*
  [ "$#" -eq 1 ] && [ -d "$1" ] || fail 'missing private transfer evidence'
  if [ "$archive_case" = exact ]; then transfer_file="$1/snapshot.tar.gz"; else transfer_file="$1/snapshot.tar.gz.part"; fi
  bytes=$(wc -c <"$transfer_file")
  case "$archive_case" in
    oversized) [ "$bytes" -eq 8388609 ] && [ "$(cat "$1/archive.status")" = 0 ] || fail 'oversized archive cap or status' ;;
    exact) [ "$bytes" -eq 8388608 ] && [ "$(cat "$1/archive.status")" = 0 ] && grep -Fq 'incompatible source' "$CASE/out" || fail 'exact cap validation' ;;
    partial) [ "$bytes" -eq 7 ] && [ "$(cat "$1/archive.status")" = 22 ] || fail 'partial status' ;;
  esac
  [ ! -e "$1/snapshot.tar.gz" ] || [ "$archive_case" = exact ] || fail 'failed transfer promoted'
  [ -z "$(ls -A "$CASE/locks")" ] && [ -z "$(ls -A "$BACKUP")" ] || fail 'transfer reached ownership or backup'
  ! grep -Fq '] ADMISSION ' "$CASE/out" || fail 'transfer reached admission'
  cmp -s "$REMOTE/functions/update_mervlan.sh" "$BASE/functions/update_mervlan.sh" || fail 'transfer published'
  pass "archive $archive_case bytes=$bytes refused before publication"
done
mkdir "$WORK/bootstrap-bin"
cat >"$WORK/bootstrap-bin/curl" <<'CURL'
#!/bin/sh
case "$BOOT_CASE" in
 empty) exit 0 ;;
 oversized) printf '#!/bin/sh\nprintf executed >"%s"\n' "$BOOT_MARKER"; head -c 1048578 /dev/zero || :; exit 0 ;;
 partial) printf '#!/bin/sh\nprintf executed >"%s"\n' "$BOOT_MARKER"; exit 22 ;;
 valid) printf '#!/bin/sh\nprintf executed >"%s"\n' "$BOOT_MARKER" ;;
esac
CURL
chmod 700 "$WORK/bootstrap-bin/curl"
awk '
  /^##### Standalone Repair$/ { section=1; next }
  section && /^#/ { exit }
  section && /^```sh$/ { code=1; next }
  code && /^```$/ { closed=1; exit }
  code && /^D=\/tmp\/mervlan-bootstrap\./ { $0="D=\"$BOOT_DIR\""; redirected++ }
  code { print }
  END { exit !(closed && redirected == 1) }
' "$ROOT/docs/HELP.md" >"$WORK/bootstrap-command" || fail 'could not isolate documented Standalone Repair bootstrap'
for boot_case in empty oversized partial valid; do
  BOOT_DIR="$WORK/bootstrap_$boot_case" BOOT_MARKER="$WORK/boot_marker_$boot_case" BOOT_CASE=$boot_case
  export BOOT_DIR BOOT_MARKER BOOT_CASE
  if PATH="$WORK/bootstrap-bin:$PATH" /bin/sh "$WORK/bootstrap-command" >"$WORK/boot.out" 2>&1; then rc=0; else rc=$?; fi
  bytes=$(wc -c <"$BOOT_DIR/repair.sh")
  [ "$bytes" -le 1048577 ] || fail 'bootstrap exceeded cap'
  if [ "$boot_case" = valid ]; then
    [ "$rc" -eq 0 ] && [ "$(cat "$BOOT_DIR/status")" = 0 ] && [ -f "$BOOT_MARKER" ] || fail 'valid bootstrap not executed'
  else
    [ "$rc" -ne 0 ] && [ ! -e "$BOOT_MARKER" ] || fail "$boot_case bootstrap executed or succeeded"
    case "$boot_case" in empty) [ "$bytes" -eq 0 ] && [ "$(cat "$BOOT_DIR/status")" = 0 ] ;; oversized) [ "$bytes" -eq 1048577 ] && [ "$(cat "$BOOT_DIR/status")" = 0 ] ;; partial) [ "$bytes" -gt 0 ] && [ "$(cat "$BOOT_DIR/status")" = 22 ] ;; esac || fail 'bootstrap evidence'
  fi
  pass "bootstrap $boot_case bytes=$bytes rc=$rc"
done
printf 'REPAIR_BOOTSTRAP_CONTRACT_OK\n'

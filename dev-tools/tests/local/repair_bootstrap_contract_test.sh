#!/bin/sh
# Isolated standalone source and publication checks.
set -eu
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
prepare() {
  CASE="$WORK/$1"; BASE="$CASE/jffs/addons/mervlan"; BACKUP="$CASE/jffs/addons/mervlan_backups"
  mkdir -p "$BASE" "$BACKUP" "$CASE/tmp" "$CASE/proc" "$CASE/locks"
  cp -R "$REMOTE"/. "$BASE"/
  printf 'MemAvailable: 400000 kB\n' >"$CASE/meminfo"
  : >"$CASE/curl.log"
}
run_repair() {
  env MERV_BASE="$BASE" MERV_REPAIR_TEST_ONLY=1 \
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
    ${MODE_ARG:-} ${FAULT_ARG:-} /bin/sh "$REPAIR" "$@" >"$CASE/out" 2>&1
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
pass 'offline digest and selective repair without network'
prepare full
MODE_ARG=FULL=1
run_repair local "$WORK/archive.tar.gz" || { cat "$CASE/out"; fail 'full'; }
unset MODE_ARG
grep -Fq 'replaced=58 ' "$CASE/out" || fail 'full publication count'
pass 'explicit full publishes all targets'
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
pass 'failure after first publication restores original'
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
awk '/^#### Emergency Update Repair$/ { section=1; next } section && /^```sh$/ { code=1; next } code && /^```$/ { exit } code { print }' "$ROOT/docs/HELP.md" | sed 's@D=/tmp/mervlan-bootstrap\..*@D="$BOOT_DIR"@' >"$WORK/bootstrap-command"
[ "$(wc -l <"$WORK/bootstrap-command")" -eq 3 ] || fail 'could not extract documented bootstrap'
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

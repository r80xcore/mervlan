#!/bin/sh
# GROUP=CORE RECOVERY REPAIR
# COLLISION=5
# Real shell processes with lock lifecycle checkpoints in a disposable root.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
case "${1:-}" in
  '') dash "$0" dash && busybox ash "$0" ash; exit $? ;;
  dash) shell=$(command -v dash) ;;
  ash) shell=$(command -v busybox) ;;
  *) exit 2 ;;
esac
mkdir -p /tmp/mervlan_tmp
root=$(mktemp -d /tmp/mervlan_tmp/selftest.owner-mutation.XXXXXX)
worker=
trap 'rc=$?; if [ -n "$worker" ]; then kill "$worker" 2>/dev/null || :; wait "$worker" 2>/dev/null || :; fi
  if [ "$rc" -eq 0 ]; then rm -rf "$root"; else printf "Retained fixture %s\n" "$root" >&2; fi' EXIT
trap 'exit 1' HUP INT TERM
cp "$repo/functions/mervlan_recover.sh" "$root/recover.sh"
# Import the unchanged standalone functions without running the CLI dispatcher.
sed '/^trap cleanup 0$/,$d' "$repo/functions/update_mervlan_repair.sh" >"$root/repair-functions"
cat >"$root/await" <<'AWAIT'
await() {
  local attempts=0
  until [ -f "$1" ]; do
    [ "$attempts" -lt 250 ] || { printf 'Timed out waiting for %s\n' "$1" >&2; return 1; }
    attempts=$((attempts + 1))
    sleep 0.02
  done
}
AWAIT
. "$root/await"
cat >"$root/actor" <<'ACTOR'
set -eu
repo=$1 root=$2 lock=$3 kind=$4 mode=$5 control=$6
. "$root/await"
export MERV_BASE="$root/missing-install"
export MERVLAN_RECOVERY_SOURCE_ONLY=1 MERVLAN_RECOVERY_TEST_MODE=1
export MERVLAN_RECOVERY_LOCK_OVERRIDE="$lock"
case "$kind" in
  ordinary)
    . "$repo/settings/lib_identity.sh"
    . "$repo/settings/lib_owner_lock.sh"
    acquire() { merv_owner_lock_acquire "$lock" 0 0 synthetic; }
    release() { merv_owner_lock_release "$lock" "$MERV_LOCK_NONCE"; }
    ;;
  recovery)
    . "$root/recover.sh"
    acquire() { recovery_acquire_lock; }
    release() { recovery_release_lock; }
    ;;
  repair)
    . "$root/repair-functions"
    LOCK_START=$(proc_start "$$" /proc)
    LOCK_CREATED=$(date +%s)
    acquire() { lock_acquire_one "$lock" "fixture.$$.$LOCK_START"; }
    release() { lock_release_one "$lock" "fixture.$$.$LOCK_START"; }
    ;;
esac
# Use BusyBox filesystem applets even when driving the actors with Dash.
mkdir() { busybox mkdir "$@"; }
rmdir() {
  if [ "$mode:$1" = "release:$lock" ]; then
    [ -d "$lock" ] && [ ! -e "$lock/owner" ] || return 1
    : >"$control.release"
    await "$control.finish" || return 1
  fi
  busybox rmdir "$@"
}
mv() {
  case "$mode:$1:${3:-}" in
    stale:"$lock":)
      : >"$control.before"
      await "$control.rename" || return 1
      busybox mv "$@" || return 1
      : >"$control.after"
      await "$control.publish"
      ;;
    publish-fail:-f:"$lock/owner")
      : >"$control.publishing"
      await "$control.finish" || return 1
      return 1
      ;;
    *) busybox mv "$@" ;;
  esac
}
acquire || exit 1
cp "$lock/owner" "$control.owner"
case "$mode" in
  abandon) exit 0 ;;
  stale|hold) await "$control.finish" ;;
esac
release
ACTOR
case "$1" in dash) set -- "$shell" ;; ash) set -- "$shell" ash ;; esac
actor() {
  local kind=$1 mode=$2 control=$3
  shift 3
  exec "$@" "$root/actor" "$repo" "$root" "$lock" "$kind" "$mode" "$control"
}
denied() {
  local kind=$1 rc=0
  shift
  (actor "$kind" normal "$case_dir/denied-$kind" "$@") >"$case_dir/deny-$kind.log" 2>&1 || rc=$?
  if [ "$rc" -ne 1 ] || [ -e "$case_dir/denied-$kind.owner" ]; then
    printf '%s did not refuse %s cleanly (exit %s)\n' "$kind" "$lock" "$rc" >&2
    exit 1
  fi
}
new_case() {
  case_dir="$root/$1"
  mkdir "$case_dir"
  lock="$case_dir/mervlan_maintenance.lock"
  control="$case_dir/control"
}
deny_all() {
  for contender in ordinary recovery repair; do denied "$contender" "$@"; done
}
stop_worker() {
  : >"$control.finish"
  wait "$worker"
  worker=
}

for winner in ordinary recovery repair; do
  new_case "stale-$winner"
  (actor ordinary abandon "$case_dir/abandoned" "$@")
  (actor "$winner" stale "$control" "$@") &
  worker=$!
  await "$control.before"
  [ -d "$lock.mutation" ]
  deny_all "$@"
  cmp -s "$case_dir/abandoned.owner" "$lock/owner"
  : >"$control.rename"
  await "$control.after"
  [ ! -e "$lock" ] && [ -d "$lock.mutation" ] || exit 1
  deny_all "$@"
  [ ! -e "$lock" ]
  : >"$control.publish"
  await "$control.owner"
  deny_all "$@"
  kill -0 "$worker"
  cmp -s "$control.owner" "$lock/owner"
  # Ignore the live canonical owner when checking retained evidence.
  find "$case_dir" -mindepth 2 -name owner ! -path "$lock/owner" -print >"$case_dir/evidence"
  [ "$(wc -l <"$case_dir/evidence")" -eq 1 ]
  cmp -s "$(cat "$case_dir/evidence")" "$case_dir/abandoned.owner"
  stop_worker
  [ ! -e "$lock" ] && [ ! -e "$lock.mutation" ] || exit 1

  new_case "publication-$winner"
  (actor "$winner" publish-fail "$control" "$@") &
  worker=$!
  await "$control.publishing"
  [ -d "$lock.mutation" ] && [ ! -e "$lock/owner" ] || exit 1
  deny_all "$@"
  : >"$control.finish"
  rc=0
  wait "$worker" || rc=$?
  worker=
  [ "$rc" -eq 1 ]
  [ ! -e "$lock" ] && [ ! -e "$lock.mutation" ] || exit 1
  (actor "$winner" normal "$control" "$@")

  new_case "release-$winner"
  (actor "$winner" release "$control" "$@") &
  worker=$!
  await "$control.release"
  deny_all "$@"
  [ -d "$lock" ] && [ -d "$lock.mutation" ] && [ ! -e "$lock/owner" ] || exit 1
  stop_worker
  (actor "$winner" normal "$control" "$@")
done
printf '%s\n' 'PASS all three entrants serialize stale retirement, fresh publication, live ownership, failed publication and release'

for winner in ordinary recovery repair; do
  new_case "reused-$winner"
  (actor ordinary hold "$control" "$@") &
  worker=$!
  await "$control.owner"
  # A valid record with this live PID and an earlier process generation.
  sed 's/^proc_start_time=.*/proc_start_time=1/' "$control.owner" >"$lock/owner"
  [ "$(sed -n 's/^proc_start_time=//p' "$control.owner")" != 1 ]
  (actor "$winner" normal "$case_dir/recovered" "$@")
  [ ! -e "$lock" ] && [ ! -e "$lock.mutation" ] || exit 1
  kill -KILL "$worker"
  wait "$worker" 2>/dev/null || :
  worker=
done

new_case ambiguous
mkdir "$lock"
deny_all "$@"
[ -d "$lock" ] && [ ! -e "$lock.mutation" ] || exit 1
printf 'pid=invalid\n' >"$lock/owner"
deny_all "$@"
[ "$(cat "$lock/owner")" = pid=invalid ] && [ ! -e "$lock.mutation" ] || exit 1

new_case interrupted
(actor ordinary abandon "$case_dir/abandoned" "$@")
(actor recovery stale "$control" "$@") &
worker=$!
await "$control.before"
: >"$control.rename"
await "$control.after"
kill -KILL "$worker"
wait "$worker" 2>/dev/null || :
worker=
[ ! -e "$lock" ] && [ -d "$lock.mutation" ] || exit 1
deny_all "$@"
[ ! -e "$lock" ] && [ -d "$lock.mutation" ] || exit 1
cmp -s "$lock".quarantine.dead.*/owner "$case_dir/abandoned.owner"
# Simulate quiescent reconciliation after all mutation actors have exited.
rmdir "$lock.mutation"
(actor repair normal "$case_dir/reconciled" "$@")
printf '%s\n' 'PASS reused owners recover, ambiguous claims remain untouched, and interruption retains a blocking guard'

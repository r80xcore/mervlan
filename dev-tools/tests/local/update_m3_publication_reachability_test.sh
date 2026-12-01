#!/bin/sh
# Host-only. Never call either Repair main or any hardware handler.
# Recovery admission stops before lock acquisition. The publisher uses copies.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d /tmp/mervlan-m3-reachability.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
shell=$(readlink "/proc/$$/exe")
case "$shell" in *busybox*) ln -s "$shell" "$root/ash"; shell=$root/ash ;; esac
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
base=f84b598929aa7fd5ce96b3500dfeb5113e576e05
engine=$repo/functions/update_mervlan_repair.sh
fixture=$repo/dev-tools/tests/local/fixtures/pre-4b2
mkdir -p "$root/old" "$root/target/mervlan-fixture" "$root/backups"
for rel in functions/mervlan_boot_wrap.sh settings/lib_update_state.sh functions/mervlan_recover.sh; do
  git -C "$repo" show "$base:$rel" >"$root/old/${rel##*/}"
done
b0=$repo/dev-tools/tests/local/fixtures/b0
git -C "$repo" show "$base:functions/update_mervlan_repair.sh" >"$root/old/update_mervlan_repair.sh"
awk '/^diff --git / { selected=($3 == "a/functions/update_mervlan_repair.sh") }
     selected { print }' "$b0/source.patch" >"$root/b0-engine.patch"
/usr/bin/patch -s "$root/old/update_mervlan_repair.sh" <"$root/b0-engine.patch"
[ "$(sha256sum "$root/old/update_mervlan_repair.sh" | cut -d ' ' -f1)" = cc4e471bee78fe407a48f8d2ae3e31b39d18bef2344ba8b12944640181905caf ]
/usr/bin/patch -s "$root/old/mervlan_boot_wrap.sh" <"$fixture/boot-wrap.patch"
/usr/bin/patch -s "$root/old/update_mervlan_repair.sh" <"$fixture/repair-engine.patch"
( CDPATH= cd "$root/old" && sha256sum -c <<'HASHES'
d14602fb568ca141b902052a4947a5041cc326e28e04d77c25a87e91cd0f930b  mervlan_boot_wrap.sh
bf49fe73c0be9de81260b7ab5e0f5e6fc5627cb6221f61cd1b8fe35eea246cf4  lib_update_state.sh
1c073d88b7c329584431b4f48499f550fb7c8e06d5420016ea831f677686dbf9  mervlan_recover.sh
b0eb237b3b56a8d53dc9ba2f52461ee8a5163b5b9d867a61bfbd442420e9917e  update_mervlan_repair.sh
HASHES
)
# Keep the current target tree and the cached Recovery reader as distinct
# generations. The frozen B0 patch supplies the reader pinned by Recovery.
mkdir -p "$root/frozen-b0"
git -C "$repo" archive "$base" | tar -x -C "$root/frozen-b0"
/usr/bin/patch -s -p1 -d "$root/frozen-b0" <"$repo/dev-tools/tests/local/fixtures/b0/source.patch"
( CDPATH= cd "$root/frozen-b0" && sha256sum -c "$repo/dev-tools/tests/local/fixtures/b0/SHA256SUMS" >/dev/null )
for generation in old target; do
  case "$generation" in old) source=$root/old/update_mervlan_repair.sh ;; *) source=$engine ;; esac
  sed '/^main() {/,$d' "$source" >"$root/$generation-functions"
  grep -q '^publish_batch() {' "$root/$generation-functions" || fail 'function boundary'
done
target=$root/target/mervlan-fixture
original=$root/original
mkdir "$original"
[ "$(sha256sum "$repo/functions/update_mervlan_repair.manifest" | cut -d ' ' -f1)" = 3475336656abe00c73d86526f7a385ff7b7328abd9c2a4d3b58f008e40d30c15 ]
sed '1,2d' "$repo/functions/update_mervlan_repair.manifest" >"$root/cohort"
while IFS=' ' read -r mode rel; do
  case "$rel" in */*) mkdir -p "$target/${rel%/*}" "$original/${rel%/*}" ;; esac
  cp "$repo/$rel" "$target/$rel"
  chmod "$mode" "$target/$rel"
  # Use the exact original entrypoints where we have their identities.
  # The other fixture files come from the pinned checkout baseline.
  case "$rel" in
    functions/mervlan_boot_wrap.sh|functions/mervlan_recover.sh|functions/update_mervlan_repair.sh|settings/lib_update_state.sh)
      cp "$root/old/${rel##*/}" "$original/$rel" ;;
    *) git -C "$repo" show "$base:$rel" >"$original/$rel" ;;
  esac
  chmod "$mode" "$original/$rel"
done <"$root/cohort"
tar -czf "$root/target.tar.gz" -C "$root/target" mervlan-fixture
mkdir "$root/frozen"
tar -xzf "$root/target.tar.gz" -C "$root/frozen"
(cd "$root/frozen/mervlan-fixture" && sha256sum functions/mervlan_boot_wrap.sh \
  settings/lib_update_state.sh functions/mervlan_recover.sh) >"$root/target-identities"
(cd "$target" && sha256sum -c "$root/target-identities")
[ "$(sh "$root/frozen/mervlan-fixture/functions/mervlan_recover.sh" --mervlan-update-contract)" = mervlan-update-recovery-v2 ]
cat >"$root/critical" <<'PATHS'
functions/mervlan_boot_wrap.sh
settings/lib_update_state.sh
functions/update_mervlan_repair.sh
functions/mervlan_recover.sh
PATHS
# Build the expected rename traces independently of the controller's plan.
awk 'NR == FNR { rank[$0] = NR; next }
     $2 in rank { first[rank[$2]] = $0; next }
     { rest[++n] = $0 }
     END { for (i = 1; i <= 4; i++) print first[i]
           for (i = 1; i <= n; i++) print rest[i] }' "$root/critical" "$root/cohort" >"$root/expected-order"
for fn in update_m3_sha256 update_m3_publication_plan; do
  sed -n "/^$fn() {/,/^}/p" "$repo/functions/update_mervlan.sh"
done >"$root/plan-functions"
"$shell" -ec '
  . "$1/plan-functions"
  STAGE_DIR=$2
  UPDATE_M3_SHA256_PROVIDER=sum
  UPDATE_M3_MANIFEST_SHA256=$(update_m3_sha256 "$1/frozen/mervlan-fixture/functions/update_mervlan_repair.manifest")
  update_m3_publication_plan
' plan "$root" "$target" >"$root/ordered"
cmp -s "$root/expected-order" "$root/ordered" || fail 'controller replacement order'
cut -d ' ' -f2 "$root/ordered" >"$root/full"
while IFS= read -r rel; do
  if ! cmp -s "$original/$rel" "$target/$rel"; then printf '%s\n' "$rel"; fi
done <"$root/full" >"$root/adaptive"
[ "$(wc -l <"$root/adaptive")" -gt 4 ] && [ "$(wc -l <"$root/adaptive")" -lt 58 ]
printf '%s\n' '{"General":{},"SSH":{},"Nodes":{},"SSH_USER":"admin","SSH_PORT":"22"}' >"$root/original/settings/settings.json"
backup_id=mervlan.backup.fixture.tar.gz
archive=$root/backups/$backup_id
tar -czf "$archive" -C "$root" original
printf 'format=1\narchive=%s\nalgorithm=md5\nchecksum=%s\n' "$backup_id" "$(md5sum "$archive" | cut -d ' ' -f1)" >"$archive.meta"
cp "$root/frozen/mervlan-fixture/functions/mervlan_recover.sh" "$root/backups/recover.sh"
cp "$root/frozen-b0/settings/lib_update_state.sh" "$root/backups/update_state.sh"
cp "$repo/settings/lib_maintenance_recovery.sh" "$root/backups/recovery_state.sh"
chmod 700 "$root/backups/recover.sh"
chmod 600 "$root/backups/update_state.sh" "$root/backups/recovery_state.sh"
combined_recovery=$(
  sha256sum "$root/backups/recover.sh" "$root/backups/update_state.sh" "$target/settings/lib_update_state.sh" \
    "$root/backups/recovery_state.sh" "$repo/settings/lib_maintenance_recovery.sh" \
    "$target/settings/lib_identity.sh" "$target/settings/lib_owner_lock.sh" | cut -d ' ' -f1 | paste -sd :
)
printf 'combined_recovery=%s\n' "$combined_recovery" >>"$archive.meta"
sha256sum "$archive" "$archive.meta" >"$root/backup.sha256"
cached() {
  MERVLAN_RECOVERY_ACTIVE_ROOT="${4:-$root/original}" MERVLAN_RECOVERY_BACKUP_ROOT="$root/backups" \
    MERVLAN_RECOVERY_TMP_ROOT="$root/recovery" MERVLAN_RECOVERY_STATE_ROOT="$1" \
    "$shell" "$root/backups/recover.sh" "${2:-update-status}" "${3:-}"
}
cached "$root/no-journal" check "$backup_id" >/dev/null
cat >"$root/transaction.sh" <<'TRANSACTION'
# Call in the actual synthetic Update owner process.
transaction() {
  local path="$1" run tmp input lock
  MERV_BASE=/dev/null MERV_STATE_ROOT=$path/state
  MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal
  MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
  LOCKDIR=$path/locks MERVLAN_BACKUP_DIR=$root/backups
  MERV_UPDATE_MAINTENANCE_LOCK=$LOCKDIR/mervlan_maintenance.lock
  run=fixture-$$ tmp=$path/updates.$$ input=$path/updates.$$/mervlan.tar.gz
  mkdir -p "$tmp" "$LOCKDIR"
  cp "$root/target.tar.gz" "$input"
  . "$repo/settings/lib_identity.sh"
  . "$repo/settings/lib_owner_lock.sh"
  . "$repo/settings/lib_update_state.sh"
  for lock in mervlan_action mervlan_manager mervlan_maintenance; do
    merv_owner_lock_acquire "$LOCKDIR/$lock.lock" 0 0 fixture || return 1
  done
  MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
  MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
  merv_update_quiesce_begin "$run"
  merv_update_journal_write "$run" backup ref 0 1 1 0 0 "$archive" \
    "$tmp" "$input" "$tmp/stage" "$tmp/original"
  set -- "$run" "$tmp" "$(merv_update_combined_hash "$input")" "$backup_id" \
    "$(merv_update_combined_hash "$archive")" "$(merv_update_combined_hash "$archive.meta")"
  merv_update_combined_transition prepared "$@" || return 1
  cp "$MERV_UPDATE_JOURNAL" "$path/prepared"
  merv_update_combined_transition publication-possible "$@" || return 1
  cp "$MERV_UPDATE_JOURNAL" "$path/intent"
  merv_update_combined_transition recovery-required "$@" || return 1
  cp "$MERV_UPDATE_JOURNAL" "$path/recovery-required"
  cp "$path/intent" "$MERV_UPDATE_JOURNAL"
}
TRANSACTION
. "$root/transaction.sh"
transaction "$root/live"
"$shell" -ec '
  repo=$1 root=$2 archive=$3 backup_id=$4
  . "$root/transaction.sh"
  transaction "$root/dead"
' dead-owner "$repo" "$root" "$archive" "$backup_id"

# Exact wrappers and reader functions with only hardware and path inputs
# fenced. Fallbacks are visible through harmless install/cron sentinels.
bootroot=$root/boot
mkdir -p "$bootroot/addon/settings" "$bootroot/addon/functions" "$bootroot/logs"
cat >"$bootroot/addon/settings/var_settings.sh" <<'ENV'
printf 'imports\n' >>"$FIX_BOOT/trace"
TMPDIR="$FIX_BOOT"
LOGDIR="$FIX_BOOT/logs"
LOCKDIR="$FIX_OWNER/locks"
SETTINGS_FILE="$FIX_BOOT/settings.json"
BOOT_SCRIPT="$MERV_BASE/functions/mervlan_boot.sh"
. "$FIX_REPO/settings/lib_identity.sh"
. "$FIX_REPO/settings/lib_owner_lock.sh"
ENV
printf '%s\n' 'info() { :; }' 'warn() { :; }' 'error() { :; }' >"$bootroot/addon/settings/log_settings.sh"
printf '%s\n' 'json_get_flag() { printf "0\n"; }' >"$bootroot/addon/settings/lib_json.sh"
printf ':\n' >"$bootroot/addon/settings/lib_mervqt.sh"
for rel in install.sh functions/mervlan_boot.sh functions/mervlan_manager.sh; do
  printf '%s\n' '#!/bin/sh' 'printf "mutator %s\n" "$0" >>"$FIX_BOOT/trace"' >"$bootroot/addon/$rel"
  chmod 700 "$bootroot/addon/$rel"
done
run_boot() {
  MERV_BASE="$bootroot/addon" MERV_STATE_ROOT="$bootroot/state" \
    FIX_REPO="$repo" FIX_BOOT="$bootroot" FIX_OWNER="$root/$2" \
    "$shell" -c '
      mkdir() { case "$*" in "-p /tmp/mervlan_tmp/logs") return 0 ;; esac; /bin/mkdir "$@"; }
      . "$0"
    ' "$bootroot/addon/functions/mervlan_boot_wrap.sh" "$1"
}
mkdir "$bootroot/state"
runs=0
for wrapper in old new; do
  case "$wrapper" in old) source=$root/old/mervlan_boot_wrap.sh ;; new) source=$target/functions/mervlan_boot_wrap.sh ;; esac
  cp "$source" "$bootroot/addon/functions/"
  for reader in old new; do
    case "$reader" in old) source=$root/old/lib_update_state.sh ;; new) source=$target/settings/lib_update_state.sh ;; esac
    cp "$source" "$bootroot/addon/settings/"
    for phase in prepared intent; do
      for owner in live dead; do
        cp "$root/$owner/$phase" "$bootroot/state/update.journal"
        for quiesce in retained missing malformed; do
          case "$quiesce" in
            retained) cp "$root/$owner/state/update.quiesce" "$bootroot/state/update.quiesce" ;;
            missing) rm -f "$bootroot/state/update.quiesce" ;;
            malformed) printf 'damaged\n' >"$bootroot/state/update.quiesce" ;;
          esac
          for action in install manager shield cron; do
            : >"$bootroot/trace"
            rc=0
            run_boot "$action" "$owner" >"$bootroot/output" 2>&1 || rc=$?
            expected=75
            if [ "$wrapper:$action" = old:shield ]; then expected=0; fi
            [ "$rc" -eq "$expected" ] || { cat "$bootroot/output" >&2; fail "$wrapper/$reader $phase $owner $quiesce $action rc=$rc"; }
            if grep -q '^mutator ' "$bootroot/trace"; then fail 'boot mutator dispatched'; fi
            case "$wrapper" in
              old) grep -qx imports "$bootroot/trace" || fail 'legacy preamble not exercised' ;;
              new) [ ! -s "$bootroot/trace" ] || fail 'new fence imported installed code' ;;
            esac
            runs=$((runs+1))
          done
        done
      done
    done
    printf 'PASS boot wrapper=%s reader=%s all phases, owners, quiesce states and actions\n' "$wrapper" "$reader"
  done
done
[ "$runs" = 192 ]

# Use the installed candidate's real admission functions with only the
# canonical paths relocated, and stop at the first standalone lock decision.
sed "s|^  local state=.* journal quiesce bytes |  local state=$root/admission/state journal quiesce bytes |" \
  "$root/target-functions" >"$root/candidate-admit.sh"
grep -Fq "local state=$root/admission/state " "$root/candidate-admit.sh" || fail 'candidate state relocation'
sed -n '/^  repairmain_vlanmgr|repairmain_vlanmgr_pgt_\*)/,/^    ;;/p;
        /^  repairdev_vlanmgr|repairdev_vlanmgr_pgt_\*)/,/^    ;;/p' \
  "$repo/functions/service-event-handler.sh" >"$root/repair-events"
sed -n '/^install_maintenance_admit() {/,/^}/p' "$repo/install.sh" >"$root/installer-admit"
sed -n '/^if ! type merv_update_mutation_blocked/,/^fi$/p' \
  "$repo/functions/mervlan_manager.sh" >"$root/manager-admit"
cat >"$root/entrypoints.sh" <<'ENTRYPOINTS'
set -eu
root=$1 owner=$2 entry=$3 backup=$4
MERV_BASE=$root/target/mervlan-fixture MERV_STATE_ROOT=$root/admission/state LOCKDIR=$root/$owner/locks
case "$entry" in
  repair|repairmain_vlanmgr|repairdev_vlanmgr_pgt_probe)
    . "$root/candidate-admit.sh"
    action_parent_check() { exit 88; }
    if [ "$entry" = repair ]; then acquire; exit $?; fi
    dispatch_if_executable() {
      [ "$1" = /jffs/addons/mervlan/functions/update_mervlan_repair.sh ] || exit 89
      case "$entry:$2" in repairmain_vlanmgr:main|repairdev_vlanmgr_pgt_probe:dev) ;; *) exit 89 ;; esac
      acquire
    }
    . "$root/event-case.sh" ;;
  repair-owner)
    . "$root/candidate-admit.sh"
    if owner_ok; then exit 89; fi
    [ "$OWNER_CHECK_FAILURE" = combined_update_recovery ] && exit 1
    exit 88 ;;
  recovery)
    MERVLAN_RECOVERY_SOURCE_ONLY=1 MERVLAN_RECOVERY_BACKUP_ROOT=$root/backups
    MERVLAN_RECOVERY_ACTIVE_ROOT=$MERV_BASE MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
    MERVLAN_RECOVERY_TMP_ROOT=$root/recovery
    . "$MERV_BASE/functions/mervlan_recover.sh"
    recovery_acquire_lock() { exit 88; }
    recovery_restore "$backup" no || exit $? ;;
  manager|installer)
    . "$MERV_BASE/settings/lib_update_state.sh"
    if [ "$entry" = manager ]; then
      info() { :; }
      merv_action_progress_fail() { :; }
      . "$root/manager-admit"
      exit 88
    fi
    . "$root/installer-admit"
    MODE=reinstall MERV_MAINTENANCE_ENTRY_REQUIRED=1
    install_bootstrap_full_fresh_context() { return 1; }
    merv_owner_lock_acquire() { exit 88; }
    install_maintenance_admit ;;
esac
ENTRYPOINTS
{ printf 'case "$entry" in\n'; cat "$root/repair-events"; printf '*) exit 89 ;;\nesac\n'; } >"$root/event-case.sh"
mkdir -p "$root/admission/state" "$root/recovery"
cp "$target/functions/mervlan_boot_wrap.sh" "$bootroot/addon/functions/"
cp "$target/settings/lib_update_state.sh" "$bootroot/addon/settings/"
for owner in live dead; do
  for phase in prepared intent recovery-required malformed unreadable; do
    case "$phase" in
      malformed) printf 'format=2\ncombined_run=broken\n' >"$root/admission/state/update.journal" ;;
      unreadable) cp "$root/$owner/prepared" "$root/admission/state/update.journal" ;;
      *) cp "$root/$owner/$phase" "$root/admission/state/update.journal" ;;
    esac
    cp "$root/admission/state/update.journal" "$bootroot/state/update.journal"
    if [ "$phase" = unreadable ]; then
      chmod 000 "$root/admission/state/update.journal" "$bootroot/state/update.journal"
    fi
    for quiesce in retained missing; do
      case "$quiesce" in
        retained)
          cp "$root/$owner/state/update.quiesce" "$root/admission/state/update.quiesce"
          cp "$root/$owner/state/update.quiesce" "$bootroot/state/update.quiesce" ;;
        missing) rm -f "$root/admission/state/update.quiesce" "$bootroot/state/update.quiesce" ;;
      esac
      for entry in repair repair-owner recovery manager installer repairmain_vlanmgr repairdev_vlanmgr_pgt_probe; do
        rc=0
        "$shell" "$root/entrypoints.sh" "$root" "$owner" "$entry" "$backup_id" >"$root/entrypoint.log" 2>&1 || rc=$?
        case "$entry" in manager) expected=75 ;; *) expected=1 ;; esac
        [ "$rc" = "$expected" ] ||
          { cat "$root/entrypoint.log" >&2; fail "candidate $phase $owner $quiesce $entry rc=$rc"; }
      done
      : >"$bootroot/trace"
      rc=0
      run_boot install "$owner" >"$bootroot/output" 2>&1 || rc=$?
      [ "$rc" = 75 ] && [ ! -s "$bootroot/trace" ] || fail "candidate $phase $owner $quiesce boot"
    done
    chmod 600 "$root/admission/state/update.journal" "$bootroot/state/update.journal"
  done
done
printf 'PASS candidate direct and service admission for valid, malformed and unreadable journal files\n'

# Exercise actual standalone admission for authoritative absence and
# ordinary Update, and refusal for obstructions or unobservable paths.
state=$root/admission/state
journal=$state/update.journal
quiesce=$state/update.quiesce
repair_gate() {
  rc=0
  "$shell" "$root/entrypoints.sh" "$root" dead repair "$backup_id" >"$root/entrypoint.log" 2>&1 || rc=$?
  [ "$rc" = "$1" ] || { cat "$root/entrypoint.log" >&2; fail "standalone $2 rc=$rc expected=$1"; }
}
rm -f "$journal" "$quiesce"
rmdir "$state"
repair_gate 88 missing-state-root
mkdir "$state"
repair_gate 88 clean
MERV_BASE=/dev/null MERV_STATE_ROOT=$state MERV_UPDATE_JOURNAL=$journal MERV_UPDATE_QUIESCE_FILE=$quiesce   "$shell" -c '
    . "$1/settings/lib_update_state.sh"
    merv_update_quiesce_begin b0-fixture &&
      merv_update_journal_write b0-fixture backup ref 0 1 1 0 0 "$2"
  ' ordinary "$repo" "$archive"
repair_gate 1 active-format1
rm "$quiesce"
repair_gate 1 active-format1-without-quiesce
MERV_BASE=/dev/null MERV_STATE_ROOT=$state MERV_UPDATE_JOURNAL=$journal MERV_UPDATE_QUIESCE_FILE=$quiesce \
  "$shell" -c '
    . "$1/settings/lib_update_state.sh"
    merv_update_journal_write b0-fixture completed ref 0 1 0 0 0 "$2"
  ' ordinary "$repo" "$archive"
repair_gate 88 completed-format1
{ printf '\000'; cat "$journal"; } >"$state/nul-journal"
mv "$state/nul-journal" "$journal"
repair_gate 1 binary-format1
printf 'format=1\n' >"$journal"
repair_gate 1 incomplete-format1
cp "$root/dead/prepared" "$journal"
chmod 000 "$state"
repair_gate 1 inaccessible-state-directory
chmod 700 "$state"
cmp -s "$root/dead/prepared" "$journal" || fail 'inaccessible journal changed'
rm "$journal"
mkfifo "$journal"
repair_gate 1 journal-fifo
rm "$journal"
ln -s nonexistent "$quiesce"
repair_gate 1 marker-symlink
rm "$quiesce"
rmdir "$state"
mkdir "$root/other-state"
ln -s "$root/other-state" "$state"
repair_gate 1 state-directory-symlink
rm "$state"
printf 'PASS standalone clean and ordinary admission, malformed and obstructed state refusal\n'

# Reach the real old standalone admission after an actual exited transaction
# owner. The only substitution is the checkpoint immediately on admission.
# The service handler uses the same action-lock helper and exports its owner
# tuple before dispatch; exercise that form as well as blocked live ownership.
cat >"$root/legacy-admit.sh" <<'LEGACY'
set -eu
repo=$1 root=$2 transaction=$3
MERV_BASE=$root/original
MERV_REPAIR_PROC_ROOT=$transaction/empty-proc
MERV_REPAIR_ACTION_LOCK=$transaction/locks/mervlan_action.lock
MERV_REPAIR_LOCK=$transaction/locks/mervlan_maintenance.lock
MERV_REPAIR_MANAGER_LOCK=$transaction/locks/mervlan_manager.lock
mkdir -p "$MERV_REPAIR_PROC_ROOT"
. "$root/old-functions"
MERV_REPAIR_TMP_ROOT=$transaction
parse_source local "$root/legacy-local.tar.gz"
create_work
copy_local_archive
validate_archive
cmp -s "$SOURCE_ROOT/functions/update_mervlan_repair.sh" "$root/old/update_mervlan_repair.sh"
stage_files
protected_files() { printf '%s\n' 'REACHED_POST_ACQUISITION'; exit 88; }
repair_run
LEGACY
mkdir "$root/legacy-source"
cp -pR "$root/original" "$root/legacy-source/mervlan-fixture"
tar -czf "$root/legacy-local.tar.gz" -C "$root/legacy-source" mervlan-fixture
export MERV_REPAIR_OWNER_PROC_ROOT=/proc
rc=0
"$shell" "$root/legacy-admit.sh" "$repo" "$root" "$root/live" >"$root/legacy-live.log" 2>&1 || rc=$?
[ "$rc" -ne 0 ] && [ "$rc" -ne 88 ] || fail 'legacy contender passed live owner'
# Authentic event-owned action lock from the same library as the service hook.
for phase in prepared intent; do
cp -pR "$root/dead" "$root/legacy-$phase"
cp "$root/dead/$phase" "$root/legacy-$phase/state/update.journal"
"$shell" -c '
  repo=$1 root=$2 shell=$3 legacy=$4
  MERV_BASE=$root/original LOCKDIR=$legacy/locks
  . "$repo/settings/lib_identity.sh" && . "$repo/settings/lib_owner_lock.sh" &&
    . "$repo/settings/lib_action_lock.sh" || exit 91
  merv_action_lock_enter "$LOCKDIR/mervlan_action.lock" || {
    printf "Action lock refused: %s\n" "$MERV_ACTION_LOCK_LAST_FAILURE" >&2
    exit 92
  }
  merv_action_lock_export_child_context || exit 93
  result=0
  "$shell" "$root/legacy-admit.sh" "$repo" "$root" "$legacy" || result=$?
  [ "$result" = 88 ]
' service-owner "$repo" "$root" "$shell" "$root/legacy-$phase" >"$root/legacy-dead.log" 2>&1 || {
  cat "$root/legacy-dead.log" >&2; fail 'legacy admission witness'
}
grep -qx REACHED_POST_ACQUISITION "$root/legacy-dead.log" || fail 'missing admission checkpoint'
cmp -s "$root/dead/$phase" "$root/legacy-$phase/state/update.journal" || fail 'journal changed'
printf 'PASS reproduced legacy standalone admission after owner exit with retained %s\n' "$phase"
done

# Ordinary Update replaces the installed engine but leaves per-transaction
# recovery helpers outside that tree. Exercise the old copy up to the first
# archive verification call, without constructing or running a rollback.
cp -pR "$root/dead" "$root/retained-helper"
mkdir -p "$root/retained-helper/backups/mervlan.repair.prior" "$root/retained-helper/empty-proc"
sed '/^main() {/,$d' "$root/old/update_mervlan_repair.sh" \
  >"$root/retained-helper/backups/mervlan.repair.prior/recover.sh"
rc=0
"$shell" -c '
  root=$1 work=$root/retained-helper
  MERV_BASE=$root/target/mervlan-fixture MERV_REPAIR_BACKUP_ROOT=$work/backups
  MERV_REPAIR_PROC_ROOT=$work/empty-proc MERV_REPAIR_OWNER_PROC_ROOT=/proc
  MERV_REPAIR_TMP_ROOT=$work
  MERV_REPAIR_ACTION_LOCK=$work/locks/mervlan_action.lock
  MERV_REPAIR_LOCK=$work/locks/mervlan_maintenance.lock
  MERV_REPAIR_MANAGER_LOCK=$work/locks/mervlan_manager.lock
  . "$work/backups/mervlan.repair.prior/recover.sh"
  test_roots_valid() { [ "$MERV_BASE" = "$root/target/mervlan-fixture" ]; }
  backup_verify() { exit 88; }
  recover_main recover mervlan.repair.prior
' retained-helper "$root" >"$root/retained-helper.log" 2>&1 || rc=$?
[ "$rc" = 88 ] || { cat "$root/retained-helper.log" >&2; fail "retained helper rc=$rc"; }
printf 'PASS reproduced old per-transaction Recovery admission beside the newer installed tree\n'
mkdir "$root/legacy-check"
tar -xzf "$archive" -C "$root/legacy-check"
diff -r "$root/original" "$root/legacy-check/original" >/dev/null || fail 'original changed'

# Run direct Recovery admission up to a pre-lock sentinel. Both executables
# have the same verified new cache reader and the same original backup.
for phase in prepared intent; do
for recovery in "$root/old/mervlan_recover.sh" "$root/backups/recover.sh"; do
  rc=0
  MERVLAN_RECOVERY_SOURCE_ONLY=1 MERVLAN_RECOVERY_BACKUP_ROOT="$root/backups" \
    MERVLAN_RECOVERY_ACTIVE_ROOT="$root/original" MERVLAN_RECOVERY_STATE_ROOT="$root/legacy-$phase/state" \
    MERVLAN_RECOVERY_TMP_ROOT="$root/recovery" "$shell" -c '
      . "$1"
      recovery_acquire_lock() { [ "${RECOVERY_EXISTING_UPDATE_RECOVERY:-}" = 1 ] && exit 88; exit 89; }
      recovery_restore "$2" no
    ' recovery-admission "$recovery" "$backup_id" >"$root/recovery-admission.log" 2>&1 || rc=$?
  case "$recovery:$rc" in
    "$root/old/mervlan_recover.sh:88") : ;;
    "$root/backups/recover.sh:1")
      grep -q 'dedicated recovery procedure' "$root/recovery-admission.log" || fail 'unexpected cached refusal' ;;
    *) cat "$root/recovery-admission.log" >&2; fail "Recovery admission $recovery rc=$rc" ;;
  esac
done
printf 'PASS old direct Recovery reached pre-lock sentinel with %s and cached Recovery refused ordinary restore\n' "$phase"
done

# The file publisher is independent of the future authorization API. Use its
# real staging, selector, batching and verification functions, with explicit
# synthetic authorization in the worker below. No standalone lifecycle.
cat >"$root/publish.sh" <<'PUBLISHER'
set -eu
repo=$1 root=$2 work=$3 fault=$4 FULL=$5
MERV_BASE=$work/installed SOURCE_ROOT=$root/frozen/mervlan-fixture
MERV_REPAIR_PROC_ROOT=$work/empty-proc MERV_UPDATE_MAINTENANCE_LOCK=$root/live/locks/mervlan_maintenance.lock
MERV_STATE_ROOT=$work/state MERV_UPDATE_JOURNAL=$work/state/update.journal MERV_UPDATE_QUIESCE_FILE=$work/state/update.quiesce
. "$root/target-functions"
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
WORK=$work STAGE=$root/verified-stage COHORT=$work/cohort INDEX_FILE=$work/index TXN_ID=fixture
mkdir -p "$work/empty-proc" "$MERV_STATE_ROOT"
cp -pR "$root/original" "$MERV_BASE"
cp "$root/live/intent" "$MERV_UPDATE_JOURNAL"
cp "$root/live/state/update.quiesce" "$MERV_UPDATE_QUIESCE_FILE"
merv_owner_v2_read "$MERV_UPDATE_MAINTENANCE_LOCK"
owner_pid=$MERV_OWNER_V2_PID owner_start=$MERV_OWNER_V2_PROC_START_TIME owner_nonce=$MERV_OWNER_V2_NONCE
owner_ok() {
  merv_owner_v2_matches "$MERV_UPDATE_MAINTENANCE_LOCK" "$owner_pid" "$owner_start" "$owner_nonce" /proc &&
  merv_update_quiesce_active && merv_update_journal_state &&
  [ "$MERV_UPDATE_JOURNAL_FORMAT:${MERV_UPDATE_COMBINED_STATE:-}" = 2:publication-possible ] &&
  cmp -s "$MERV_UPDATE_JOURNAL" "$root/live/intent"
}
# Use the real selector and aligned index for the complete cohort.
cp "$root/ordered" "$COHORT"
select_publication || exit 80
cut -d '|' -f1-6 "$work/classified" >"$INDEX_FILE"
if [ "$FULL" = 1 ]; then REPLACEMENTS=58; fi
while IFS= read -r rel; do
  case "$SELECTED" in *"|$rel|"*) ;; *) exit 81 ;; esac
done <"$root/critical"
_pb_batch=1
case "$fault" in
  adaptive|full|partial-reader-batch|inside-batch|before-reader|after-reader) _pb_batch=58 ;;
esac
cp() {
  # A fault can expose partial bytes in the sibling, never the destination.
  case "$fault:$2" in
    partial-copy:*.publish.part|partial-reader-batch:*/lib_update_state.sh.*.publish.part)
      printf partial >"$2"; return 1 ;;
    wrong-reader-bytes:*/lib_update_state.sh.*.publish.part)
      printf partial >"$2"; return 0 ;;
  esac
  /bin/cp "$@"
}
mv() {
  case "$1:$2" in -f:*.publish.part) ;; *) /bin/mv "$@"; return $? ;; esac
  case "$fault:$3" in
    failed-rename:*mervlan_boot_wrap.sh) return 1 ;;
    first-term:*mervlan_boot_wrap.sh) kill -TERM "$$" ;;
    before-reader:*lib_update_state.sh) kill -TERM "$$" ;;
  esac
  /bin/mv "$@" || return 1
  printf '%s\n' "${3#"$MERV_BASE/"}" >>"$work/renames"
  case "$fault:$3" in
    first-kill:*mervlan_boot_wrap.sh|after-reader:*lib_update_state.sh|after-engine:*update_mervlan_repair.sh) kill -KILL "$$" ;;
    between-batches:*mervlan_boot_wrap.sh|inside-batch:*lib_update_state.sh)
      printf 'malformed\n' >"$MERV_UPDATE_JOURNAL" ;;
  esac
}
trap 'exit 143' TERM
MERV_REPAIR_TEST_ONLY=1
case "$fault" in
  before-first) MERV_REPAIR_TEST_FAIL_AT=1 ;;
  after-first) MERV_REPAIR_TEST_FAIL_AFTER_AT=1 ;;
  bad-journal) printf 'format=7\n' >"$MERV_UPDATE_JOURNAL" ;;
  bad-owner) owner_start=1 ;;
esac
if prepare_publication 3<"$INDEX_FILE" 4<"$INDEX_FILE"; then
  protected_unchanged() { cmp -s "$root/original/settings/settings.json" "$MERV_BASE/settings/settings.json"; }
  final_verify || exit 82
  exit 0
fi
exit 1
PUBLISHER

# stage_files validates all 58 exact files once. Physical fault cases reuse
# that stage, then exercise the real copier, sync, rename and post-verifier.
"$shell" -ec '
  root=$1
  . "$root/target-functions"
  SOURCE_ROOT=$root/frozen/mervlan-fixture STAGE=$root/verified-stage COHORT=$root/cohort
  stage_files
' stage "$root"
"$shell" -ec '
  root=$1
  . "$root/target-functions"
  FULL=0 WORK=$root/no-op MERV_BASE=$root/no-op/live MERV_REPAIR_PROC_ROOT=$root/no-op/proc
  STAGE=$root/verified-stage COHORT=$root/ordered INDEX_FILE=$root/no-op/index
  mkdir -p "$WORK" "$MERV_REPAIR_PROC_ROOT"
  cp -pR "$STAGE" "$MERV_BASE"
  owner_ok() { return 0; }
  protected_files
  select_publication
  [ "$REPLACEMENTS" = 0 ]
  cut -d "|" -f1-6 "$WORK/classified" >"$INDEX_FILE"
  _pb_batch=58
  prepare_publication 3<"$INDEX_FILE" 4<"$INDEX_FILE"
  final_verify
  [ "$PUBLISHED:$VERIFIED" = 0:0 ]
' no-op "$root"
printf '%s\n' 'PASS shared Adaptive publisher verifies an unchanged cohort without renames'
for run in adaptive:0 full:1 partial-copy:0 partial-reader-batch:1 wrong-reader-bytes:0 before-first:0 \
  failed-rename:0 after-first:0 first-term:1 first-kill:1 before-reader:1 after-reader:1 after-engine:0 \
  between-batches:0 inside-batch:1 bad-journal:0 bad-owner:0; do
  name=${run%:*} mode=${run#*:} work=$root/case-$name
  mkdir "$work"
  rc=0
  "$shell" "$root/publish.sh" "$repo" "$root" "$work" "$name" "$mode" >"$work/log" 2>&1 || rc=$?
  case "$name" in
    adaptive|full) expected=$(wc -l <"$root/$name") code=0 ;;
    before-reader|first-term) expected=0 code=143; [ "$name" != before-reader ] || expected=1 ;;
    first-kill) expected=1 code=137 ;;
    after-reader) expected=2 code=137 ;;
    after-engine) expected=3 code=137 ;;
    wrong-reader-bytes|after-first|between-batches) expected=1 code=1 ;;
    inside-batch) expected=2 code=1 ;;
    *) expected=0 code=1 ;;
  esac
  [ "$rc" = "$code" ] || { cat "$work/log" >&2; fail "$name exit=$rc expected=$code"; }
  case "$mode" in 0) plan=adaptive ;; 1) plan=full ;; esac
  head -n "$expected" "$root/$plan" >"$work/expected"
  if [ "$expected" = 0 ]; then
    [ ! -e "$work/renames" ] || fail "$name unexpectedly renamed a file"
  else
    cmp -s "$work/expected" "$work/renames" || fail "$name incorrect rename prefix"
  fi
  while IFS=' ' read -r mode rel; do
    if grep -qxF "$rel" "$work/expected"; then source=$target; else source=$root/original; fi
    cmp -s "$source/$rel" "$work/installed/$rel" || fail "$name visible destination $rel"
    case "$mode:$(stat -c %a "$work/installed/$rel")" in
      0755:755|0644:644) : ;; *) fail "$name changed mode of $rel" ;;
    esac
  done <"$root/cohort"
  case "$name" in
    partial-copy) part=functions/mervlan_boot_wrap.sh ;;
    partial-reader-batch|wrong-reader-bytes) part=settings/lib_update_state.sh ;;
    *) part= ;;
  esac
  if [ -n "$part" ]; then
    [ "$(cat "$work/installed/$part.mervlan-repair.fixture.publish.part")" = partial ] ||
      fail "$name partial sibling not exercised"
  fi
  if [ "$name" = partial-reader-batch ]; then
    cmp -s "$target/functions/mervlan_boot_wrap.sh" \
      "$work/installed/functions/mervlan_boot_wrap.sh.mervlan-repair.fixture.publish.part" ||
      fail 'batch never prepared complete wrapper sibling'
  fi
  # Re-run boot admission on the actual files left visible at this prefix.
  # Dead locks and absent quiesce exercise the journal without either backup fence.
  cp "$work/installed/functions/mervlan_boot_wrap.sh" "$bootroot/addon/functions/"
  cp "$work/installed/settings/lib_update_state.sh" "$bootroot/addon/settings/"
  cp "$work/state/update.journal" "$bootroot/state/update.journal"
  rm -f "$bootroot/state/update.quiesce"
  : >"$bootroot/trace"
  rc=0
  run_boot install dead >"$bootroot/output" 2>&1 || rc=$?
  [ "$rc" = 75 ] && ! grep -q '^mutator ' "$bootroot/trace" || fail "$name boot admission"
  # These are the installed reader predicates used by Manager and Installer.
  MERV_BASE="$work/installed" MERV_STATE_ROOT="$bootroot/state" LOCKDIR="$root/dead/locks" \
    "$shell" -c '
      . "$MERV_BASE/settings/lib_update_state.sh"
      merv_update_mutation_blocked && ! merv_update_direct_admission_gate
    ' reader-gates || fail "$name Manager or Installer admission"
  case "$name" in
    bad-journal|between-batches|inside-batch)
      if cached "$work/state" update-status '' "$work/installed" >/dev/null 2>&1; then
        fail 'Recovery accepted damaged journal'
      fi ;;
    *) [ "$(cached "$work/state" update-status '' "$work/installed")" = \
         "$(printf 'combined_state=publication-possible\nbackup_id=%s' "$backup_id")" ] ||
         fail "$name cached Recovery" ;;
  esac
  cached "$work/state" check "$backup_id" "$work/installed" >/dev/null || fail "$name original backup check"
  sha256sum -c "$root/backup.sha256" >/dev/null
  printf 'PASS publisher %s verified visible prefix=%s\n' "$name" "$expected"
done

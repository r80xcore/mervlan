#!/bin/sh
# Focused R3C-1 Recovery exclusion against a copy of an accepted P1 fixture.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
source_fixture=${1:-}
[ -d "$source_fixture" ] || exit 2
work=$(mktemp -d /tmp/mervlan-m3-r3c-recovery.XXXXXX)
descendant=
synthetic_controller=
cleanup() {
  rc=$?
  [ -z "$descendant" ] || kill "$descendant" 2>/dev/null || :
  [ -z "$synthetic_controller" ] || kill "$synthetic_controller" 2>/dev/null || :
  rm -rf "$work"
  exit "$rc"
}
trap cleanup EXIT HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

cp -a "$source_fixture" "$work/fixture"
root=$work/fixture
active=$root/jffs/addons/mervlan
backups=$root/jffs/addons/mervlan_backups
state=$root/state
locks=$work/locks/recovery
runtime_mac=$root/runtime/mac_shield.db
mkdir -p "$locks" "$root/recovery-tmp"
MERV_BASE=$active LOCKDIR=$locks MERV_STATE_ROOT=$state
MERV_UPDATE_JOURNAL=$state/update.journal MERV_UPDATE_QUIESCE_FILE=$state/update.quiesce
MERVLAN_RECOVERY_ACTIVE_ROOT=$active MERVLAN_RECOVERY_BACKUP_ROOT=$backups
MERVLAN_RECOVERY_STATE_ROOT=$state MERVLAN_RECOVERY_TMP_ROOT=$root/recovery-tmp
RECOVERY_LOCK=$locks/mervlan_maintenance.lock RECOVERY_LOCK_OWNED=0
UPDATE_MAINTENANCE_LOCK=$locks/mervlan_maintenance.lock
RECOVERY_JFFS_STAGE=$backups/.mervlan.new.p2stage RECOVERY_JFFS_OLD=$backups/.mervlan.old.p2stage
active_mac=$runtime_mac
MERVLAN_RECOVERY_SOURCE_ONLY=1
export MERV_BASE LOCKDIR MERV_STATE_ROOT MERV_UPDATE_JOURNAL MERV_UPDATE_QUIESCE_FILE
export MERVLAN_RECOVERY_ACTIVE_ROOT MERVLAN_RECOVERY_BACKUP_ROOT MERVLAN_RECOVERY_STATE_ROOT
export MERVLAN_RECOVERY_TMP_ROOT RECOVERY_LOCK RECOVERY_LOCK_OWNED RECOVERY_JFFS_STAGE RECOVERY_JFFS_OLD UPDATE_MAINTENANCE_LOCK active_mac

. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
test_boot_id=11111111-1111-4111-8111-111111111111
printf '%s\n' "$test_boot_id" >"$state/test-boot-id"
sed 's|</proc/sys/kernel/random/boot_id|<"$MERVLAN_RECOVERY_STATE_ROOT/test-boot-id"|g' \
  "$backups/recover.sh" >"$work/recover.private.sh"
[ "$(grep -Fc 'test-boot-id' "$work/recover.private.sh")" = 2 ] || fail 'private Recovery boot-ID relocation count changed'
. "$work/recover.private.sh"

# Keep a valid transaction record bound to a live synthetic controller whose
# child models an outstanding firmware command.
busybox ash -c 'sleep 60 & echo "$!" >"$1"; wait' p2-synthetic-controller "$work/descendant.pid" &
synthetic_controller=$!
attempt=0
while [ ! -s "$work/descendant.pid" ] && [ "$attempt" -lt 50 ]; do
  sleep 0.1
  attempt=$((attempt + 1))
done
[ -s "$work/descendant.pid" ] || fail 'synthetic firmware descendant did not start'
IFS= read -r descendant <"$work/descendant.pid"
original_start=$(merv_identity_proc_start "$synthetic_controller") || fail 'synthetic controller generation unavailable'
descendant_start=$(merv_identity_proc_start "$descendant") || fail 'synthetic firmware worker generation unavailable'
mkdir -p "$locks/vlan_event.lock"
nonce="r3c.worker.$descendant.$descendant_start"
printf 'format=2\npid=%s\nstart=%s\nnonce=%s\ncreated=%s\n' \
  "$descendant" "$descendant_start" "$nonce" "$(date +%s)" >"$locks/vlan_event.lock/owner"
chmod 700 "$locks/vlan_event.lock"
chmod 600 "$locks/vlan_event.lock/owner"
child_stat=$(cat "/proc/$descendant/stat") || fail 'synthetic descendant process record unavailable'
child_tail=${child_stat##*) }
child_parent=$(printf '%s\n' "$child_tail" | awk '{print $2}')
[ "$child_parent" = "$synthetic_controller" ] || fail 'synthetic firmware process was not a controller child'
original_pid=$synthetic_controller
original_nonce=p2-orphan.$original_pid.$original_start
tmp_base=$root/tmp/updates.$original_pid
mkdir -p "$tmp_base"
sed -e "s|^tmp_base=.*|tmp_base=$tmp_base|" \
  -e "s/^owner_pid=.*/owner_pid=$original_pid/" \
  -e "s/^owner_start=.*/owner_start=$original_start/" \
  -e "s/^owner_nonce=.*/owner_nonce=$original_nonce/" \
  "$MERV_UPDATE_JOURNAL" >"$work/journal.new"
mv "$work/journal.new" "$MERV_UPDATE_JOURNAL"
chmod 600 "$MERV_UPDATE_JOURNAL"

kill -TERM "$synthetic_controller" 2>/dev/null || fail 'could not terminate synthetic controller'
wait "$synthetic_controller" 2>/dev/null || :
synthetic_controller=
kill -0 "$descendant" 2>/dev/null || fail 'synthetic firmware descendant did not survive controller termination'
printf '%s\n' 'PASS controller terminated while synthetic firmware descendant survived'

merv_update_combined_read "$MERV_UPDATE_JOURNAL" || fail 'synthetic combined journal did not parse'
run=$MERV_UPDATE_COMBINED_RUN
original_binding=$MERV_UPDATE_COMBINED_BINDING
backup_id=$MERV_UPDATE_COMBINED_BACKUP_ID
backup_hash=$MERV_UPDATE_COMBINED_BACKUP_SHA256
meta_hash=$MERV_UPDATE_COMBINED_META_SHA256
original_archive=$backups/$backup_id
journal_digest=$(recovery_update_digest "$MERV_UPDATE_JOURNAL")
quiesce_digest=$(recovery_mac_identity "$MERV_UPDATE_QUIESCE_FILE")
activation=1 runtime=finalize terminal=0
runtime_fence=$state/target-runtime.started
runtime_fence_state=recorded runtime_fence_boot=$test_boot_id
mkdir -p "$runtime_fence"
printf '%s|%s\n' "$runtime_fence_boot" "$original_binding" >"$runtime_fence/boot"
printf '%s|%s\n' "$runtime_fence_boot" "$original_binding" | cmp -s - "$runtime_fence/boot" || fail 'recorded runtime fence was not bound to the synthetic transaction'
forward_stage=$backups/.mervlan.new.$original_pid
forward_old=$backups/.mervlan.old.$original_pid
recovery_combined_original_owner_gone || fail 'terminated synthetic controller still appeared live'
update_m3_rollback_authority() { return 0; }
recovery_export_maintenance_context() { return 0; }

evidence_before=$work/evidence.before
sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
  "$original_archive" "$original_archive.meta" "$backups/recover.sh" \
  "$backups/update_state.sh" "$backups/recovery_state.sh" >"$evidence_before"
expect_refuse() {
  name=$1
  if recovery_combined_authority; then fail "$name unexpectedly authorized Recovery"
  else rc=$?; fi
  [ "$rc" -ne 0 ] || fail "$name returned zero"
  printf 'PASS %s refused rc=%s\n' "$name" "$rc"
}
expect_fence_refuse() {
  name=$1
  if recovery_combined_fence_matches; then fail "$name unexpectedly matched the recorded fence"; fi
  printf 'PASS %s rejected by recorded-fence verification\n' "$name"
}

context=live
expect_refuse 'live combined Recovery at runtime fence'
context=independent
kill -0 "$descendant" 2>/dev/null || fail 'firmware descendant exited before independent refusal'
expect_refuse 'independent combined Recovery after controller death at runtime fence'
if recovery_combined_fence_admit; then fail 'same-boot independent Recovery passed fence admission'
else rc=$?; [ "$rc" -ne 0 ] || fail 'same-boot Recovery fence admission returned zero'; fi
printf '%s\n' 'PASS same-boot independent Recovery refused by recorded fence'
saved_binding=$original_binding
original_binding="$saved_binding.wrong"
if recovery_combined_fence_admit; then fail 'wrong transaction binding passed fence admission'; fi
original_binding=$saved_binding
printf '%s\n' 'PASS wrong transaction binding refused'
recorded_boot=$runtime_fence_boot
printf '%s\n' 22222222-2222-4222-8222-222222222222 >"$state/test-boot-id"
recovery_combined_fence_admit || fail 'previous-boot independent Recovery admission failed'
[ "$runtime_fence_state:$runtime_fence_boot" = "recorded:$recorded_boot" ] || fail 'previous-boot admission lost the recorded binding'
printf '%s|%s\n' "$recorded_boot" "$original_binding" | cmp -s - "$runtime_fence/boot" || fail 'previous-boot admission accepted the wrong transaction record'
printf '%s\n' 'PASS previous-boot independent Recovery admitted exact transaction binding'
printf '%s|%s\n' malformed "$original_binding" >"$runtime_fence/boot"
if recovery_combined_fence_admit; then fail 'malformed boot ID passed fence admission'; fi
printf '%s|%s\n' "$recorded_boot" "$original_binding" >"$runtime_fence/boot"
mv "$runtime_fence/boot" "$work/fence.boot.saved"
if recovery_combined_fence_admit; then fail 'missing fence record passed admission'; fi
mv "$work/fence.boot.saved" "$runtime_fence/boot"
: >"$runtime_fence/unexpected-entry"
if recovery_combined_fence_admit; then fail 'unexpected fence entry passed admission'; fi
rm -f "$runtime_fence/unexpected-entry"
mv "$runtime_fence" "$work/fence.directory.saved"
ln -s "$work/fence.directory.saved" "$runtime_fence"
if recovery_combined_fence_admit; then fail 'symlinked fence directory passed admission'; fi
rm -f "$runtime_fence"
mv "$work/fence.directory.saved" "$runtime_fence"
printf '%s\n' "$recorded_boot" >"$state/test-boot-id"
runtime_fence_state=absent runtime_fence_boot= runtime_boot_id=
if recovery_combined_fence_admit; then fail 'same-boot retry passed after admission checks'; fi
printf '%s\n' 'PASS same-boot retry remained refused after prior-boot admission'
printf '%s\n' 'PASS malformed ID, missing record, unexpected entry and symlink refused'
sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
  "$original_archive" "$original_archive.meta" "$backups/recover.sh" \
  "$backups/update_state.sh" "$backups/recovery_state.sh" >"$work/evidence.after-fence"
cmp -s "$evidence_before" "$work/evidence.after-fence" || fail 'runtime-fence refusals changed rollback evidence'

fence=$state/target-runtime.started
[ -d "$fence" ] && [ ! -L "$fence" ] || fail 'runtime fence missing in accepted fixture'
mv "$fence" "$work/fence.saved"
runtime_fence_state=absent runtime_fence_boot=
kill -TERM "$descendant" 2>/dev/null || fail 'could not end synthetic firmware worker'
wait "$descendant" 2>/dev/null || :
descendant=
rm -rf "$locks/vlan_event.lock"

sed -e 's/^state=activation-started$/state=repair-verified/' \
  -e 's/^activation_started=1$/activation_started=0/' \
  "$MERV_UPDATE_JOURNAL" >"$work/journal.pre-runtime"
mv "$work/journal.pre-runtime" "$MERV_UPDATE_JOURNAL"
chmod 600 "$MERV_UPDATE_JOURNAL"
merv_update_combined_read "$MERV_UPDATE_JOURNAL" || fail 'pre-runtime combined journal did not parse'
original_binding=$MERV_UPDATE_COMBINED_BINDING
activation=$MERV_UPDATE_JOURNAL_ACTIVATION
journal_digest=$(recovery_update_digest "$MERV_UPDATE_JOURNAL")
[ "$MERV_UPDATE_COMBINED_STATE:$activation" = repair-verified:0 ] ||
  fail 'no-fence positive control is not pre-runtime repair-verified state'
sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
  "$original_archive" "$original_archive.meta" "$backups/recover.sh" \
  "$backups/update_state.sh" "$backups/recovery_state.sh" >"$work/evidence.pre-runtime"
if recovery_combined_authority; then
  printf '%s\n' 'PASS pre-runtime independent combined Recovery remained available without a runtime fence'
else fail 'pre-runtime Recovery authority refused without a runtime fence'; fi

runtime_fence_state=recorded runtime_fence_boot=$test_boot_id
printf malformed >"$fence"
expect_fence_refuse 'malformed regular-file runtime fence'
rm -f "$fence"
printf '%s|%s\n' "$runtime_fence_boot" "$original_binding" >"$work/fence.saved/boot"
ln -s "$work/fence.saved" "$fence"
expect_fence_refuse 'symlinked runtime fence'
rm -f "$fence"

# An absent fence under an obstructed state-root path is unknown and refuses.
mv "$state" "$work/state.real"
ln -s "$work/state.real" "$state"
if recovery_combined_exclusions; then fail 'obstructed runtime fence parent was treated as absent'; fi
printf '%s\n' 'PASS obstructed runtime fence parent refused'
rm -f "$state"
mv "$work/state.real" "$state"
mv "$work/fence.saved" "$state/target-runtime.started"

sha256sum "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
  "$original_archive" "$original_archive.meta" "$backups/recover.sh" \
  "$backups/update_state.sh" "$backups/recovery_state.sh" >"$work/evidence.after"
cmp -s "$work/evidence.pre-runtime" "$work/evidence.after" || fail 'rollback evidence changed during refusal checks'
[ -z "$descendant" ] || fail 'synthetic firmware worker was not retired before the pre-runtime control'
printf '%s\n' 'PASS rollback evidence intact across fence and no-fence checks'
exit 0

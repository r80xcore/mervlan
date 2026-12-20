#!/bin/sh
# GROUP=REPAIR UPDATE CORE
# COLLISION=0
# Compare production admission functions without creating locks or publishing.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d "${MERVLAN_TEST_TMPDIR:-${TMPDIR:-/tmp}}/mervlan-repair-residual.XXXXXX")
trap 'chmod u+rwx "$root/blocked" "$root/mervlan_state" 2>/dev/null || :; rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

MERV_BASE=$root/mervlan
MERV_STATE_ROOT=$root/mervlan_state
MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal
MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
mkdir "$MERV_BASE" "$MERV_STATE_ROOT" "$root/leftover" "$root/blocked"
printf 'transaction evidence\n' >"$root/leftover/evidence"

sed '/^main() {/,$d' "$repo/functions/update_mervlan_repair.sh" >"$root/repair-functions"
. "$root/repair-functions"
. "$repo/settings/lib_update_state.sh"

write_journal() {
  merv_update_journal_write residual-fixture "$1" ref 0 1 0 0 0 none none none \
    "${2:-none}" "${3:-none}" "${4:-none}" "${5:-none}"
}

# The first action-parent call is evidence that real acquire() admitted the
# journal. Stop there, before any lock acquisition or filesystem mutation.
action_parent_check() { repair=allow; return 1; }
compare() {
  local scenario="$1" expected="$2" ordinary=refuse repair=refuse
  if merv_update_direct_admission_gate; then ordinary=allow; fi
  if acquire >"$root/repair.log" 2>&1; then fail "$scenario unexpectedly acquired locks"; fi
  [ "$ordinary:$repair" = "$expected:$expected" ] ||
    fail "$scenario ordinary=$ordinary standalone=$repair expected=$expected"
  printf 'PASS %s ordinary=%s standalone=%s\n' "$scenario" "$ordinary" "$repair"
}

# Luna's exact reproducer comes first so the test fails on the B0 engine.
write_journal completed "$root/leftover"
compare residual-stage refuse
for field in original_path jffs_stage_path jffs_old_path; do
  case "$field" in
    original_path) set -- none "$root/leftover" none none ;;
    jffs_stage_path) set -- none none "$root/leftover" none ;;
    jffs_old_path) set -- none none none "$root/leftover" ;;
  esac
  write_journal completed "$@"
  compare "residual-$field" refuse
done
write_journal completed "$root/leftover" "$root/leftover/evidence"
compare multiple-leftovers refuse
write_journal completed "$root/leftover/evidence"
compare regular-file refuse

ln -s "$root/does-not-exist" "$root/link"
write_journal completed "$root/link"
compare dangling-symlink refuse
write_journal completed "$root/link/child"
compare symlink-parent refuse
write_journal completed "$root/leftover/evidence/child"
compare regular-file-parent refuse
write_journal completed "$root/blocked/hidden/missing"
chmod 000 "$root/blocked"
if [ -x "$root/blocked" ]; then
  printf 'SKIP permission cases require a non-root fixture user\n'
else
  compare inaccessible-path-parent refuse
fi
chmod 700 "$root/blocked"

for kind in relative traversal double-slash invalid-character; do
  case "$kind" in
    relative) path=relative ;;
    traversal) path=$root/../missing ;;
    double-slash) path=$root//missing ;;
    invalid-character) path=$root/missing:invalid ;;
  esac
  write_journal completed "$path"
  compare "unsafe-path-$kind" refuse
done
write_journal completed
compare all-none allow
sed -e 's/^stage_path=.*/stage_path=/' -e 's/^original_path=.*/original_path=/' \
  -e 's/^jffs_stage_path=.*/jffs_stage_path=/' -e 's/^jffs_old_path=.*/jffs_old_path=/' \
  "$MERV_UPDATE_JOURNAL" >"$root/empty-paths"
mv "$root/empty-paths" "$MERV_UPDATE_JOURNAL"
compare all-empty allow

write_journal completed "$root/stage" "$root/missing/original" \
  "$root/jffs-stage" "$root/missing/nested/jffs-old"
compare all-verified-absent allow

# Exercise the production repeated fence with harmless owner-proof stubs.
proc_start() { printf '123\n'; }
owner_record_matches() { return 0; }
LOCK_START=123 ACTION_PARENT=0 ACTION_LOCKED=1 MAINTENANCE_LOCKED=1 MANAGER_LOCKED=1
ACTION_NONCE=action MAINTENANCE_NONCE=maintenance MANAGER_NONCE=manager
owner_ok || fail 'owner must pass before the stage appears'
mkdir "$root/stage"
if owner_ok; then fail 'owner admitted after the stage appeared'; fi
[ "$OWNER_CHECK_FAILURE" = combined_update_recovery ] || fail 'owner failed for an unrelated reason'
compare stage-appeared refuse
[ -d "$root/stage" ] && [ "$(cat "$root/leftover/evidence")" = 'transaction evidence' ] ||
  fail 'transaction evidence changed'

write_journal backup
compare active-ordinary refuse
write_journal completed
merv_update_quiesce_begin residual-fixture
compare quiesce-present refuse
rm "$MERV_UPDATE_QUIESCE_FILE"
printf 'format=1\nphase=completed\n' >"$MERV_UPDATE_JOURNAL"
compare truncated-journal refuse
digest=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
cat >"$MERV_UPDATE_JOURNAL" <<COMBINED
format=2
combined_run=residual-fixture
state=publication-possible
tmp_base=$root/updates.$$
archive_sha256=$digest
backup_id=mervlan.backup.fixture.tar.gz
backup_sha256=$digest
backup_meta_sha256=$digest
owner_pid=$$
owner_start=123
owner_nonce=fixture
activation_started=0
COMBINED
merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_FORMAT" = 2 ] ||
  fail 'combined fixture did not pass the format-2 parser'
compare unsupported-journal refuse
chmod 000 "$MERV_STATE_ROOT"
if [ ! -x "$MERV_STATE_ROOT" ]; then compare inaccessible-state-directory refuse; fi
chmod 700 "$MERV_STATE_ROOT"
rm "$MERV_UPDATE_JOURNAL"
compare empty-state-directory allow
rmdir "$MERV_STATE_ROOT"
compare absent-state-directory allow

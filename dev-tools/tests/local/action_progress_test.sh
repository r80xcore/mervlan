#!/bin/sh
# GROUP=CORE WEBUI
# COLLISION=8
# Isolated tests for settings/lib_action_progress.sh. This test writes only
# beneath /tmp/mervlan_tmp/selftest.action-progress.<pid>.

set -u
TEST_ROOT="/tmp/mervlan_tmp/selftest.action-progress.$$"
TEST_SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)" || exit 2
: "${MERV_BASE:=$(CDPATH= cd -- "$TEST_SCRIPT_DIR/../../.." 2>/dev/null && pwd)}"
export MERV_BASE
export MERV_PROGRESS_ROOT="$TEST_ROOT/progress"
mkdir -p "$TEST_ROOT" || exit 2

cleanup() { rm -rf "$TEST_ROOT"; }
trap cleanup EXIT INT TERM

. "$MERV_BASE/settings/lib_action_progress.sh" || exit 2

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$1"; }

TOKEN="action-test.$$"
merv_action_progress_init "$TOKEN" sync_vlanmgr "Sync Nodes" "Preparing..." || fail 'initialization'
[ "${MERV_ACTION_PROGRESS_ENABLED:-0}" = 1 ] || fail 'initialization enables publication'
pass 'shared initialization'

merv_action_progress_update sync 1 2 50 'Halfway through synchronization' || fail 'update publication'
PATH_JSON="$MERV_PROGRESS_ROOT/$TOKEN.json"
grep -Fq '"state":"running"' "$PATH_JSON" || fail 'running state'
grep -Fq '"percent":50' "$PATH_JSON" || fail 'percentage publication'
pass 'shared update publication'

merv_action_progress_complete 'Synchronization complete' || fail 'completion publication'
grep -Fq '"state":"complete"' "$PATH_JSON" || fail 'complete state'
pass 'shared completion publication'

# N6: Progress path containment, symlink rejection, quarantine containment,
# and outside-sentinel preservation.
OUTSIDE="$TEST_ROOT/outside"
mkdir -p "$OUTSIDE" || exit 2
printf 'keep-me\n' > "$OUTSIDE/sentinel.json" || exit 2

# Reject ambiguous components (dot, parent, double-slash, relative, trailing slash)
# and sibling prefixes outside approved roots.
SIB_TMP="/tmp/mervlan-n6-sib.$$"
mkdir -p "$SIB_TMP/progress_sibling" || exit 2
trap 'rm -rf "$TEST_ROOT" "$SIB_TMP"' EXIT INT TERM
for _bad in \
  "relative/progress" \
  "$TEST_ROOT/progress/" \
  "$TEST_ROOT/progress//sub" \
  "$TEST_ROOT/progress/./sub" \
  "$TEST_ROOT/progress/../outside" \
  "/tmp/mervlan_tmp/progress_sibling" \
  "/tmp/mervlan_tmp/selftest." \
  "$SIB_TMP/progress_sibling"
do
  TMPDIR="$SIB_TMP" MERV_PROGRESS_ROOT="$_bad" merv_progress_start sentinel sync_vlanmgr "Bad" indeterminate "Bad" 2>/dev/null && fail "accepted bad root: $_bad"
  TMPDIR="$SIB_TMP" MERV_PROGRESS_ROOT="$_bad" merv_progress_remove sentinel 2>/dev/null && fail "remove accepted bad root: $_bad"
  TMPDIR="$SIB_TMP" MERV_PROGRESS_ROOT="$_bad" merv_progress_prune 2>/dev/null && fail "prune accepted bad root: $_bad"
done
[ "$(cat "$OUTSIDE/sentinel.json")" = "keep-me" ] || fail 'outside sentinel mutated by bad roots'
pass 'rejects ambiguous components and sibling prefixes'

# Reject symlink and dangling symlink components in MERV_PROGRESS_ROOT
ln -s "$OUTSIDE" "$TEST_ROOT/sym_live" || exit 2
ln -s "$TEST_ROOT/nonexistent_target" "$TEST_ROOT/sym_dangling" || exit 2
printf 'not-a-dir\n' > "$TEST_ROOT/regular_file" || exit 2
for _sym in "$TEST_ROOT/sym_live" "$TEST_ROOT/sym_live/sub" "$TEST_ROOT/sym_dangling" "$TEST_ROOT/regular_file" "$TEST_ROOT/regular_file/sub"; do
  MERV_PROGRESS_ROOT="$_sym" merv_progress_start sentinel sync_vlanmgr "Sym" indeterminate "Sym" 2>/dev/null && fail "write accepted unsafe chain: $_sym"
  MERV_PROGRESS_ROOT="$_sym" merv_progress_remove sentinel 2>/dev/null && fail "remove accepted unsafe chain: $_sym"
  MERV_PROGRESS_ROOT="$_sym" merv_progress_prune 2>/dev/null && fail "prune accepted unsafe chain: $_sym"
done
[ "$(cat "$OUTSIDE/sentinel.json")" = "keep-me" ] || fail 'outside sentinel mutated by symlink root'
pass 'rejects live/dangling symlink and non-directory components'

# Reject redirected quarantine child during prune and leave outside sentinel intact
QROOT="$TEST_ROOT/qtest"
mkdir -p "$QROOT" || exit 2
ln -s "$OUTSIDE" "$QROOT/quarantine" || exit 2
printf '{broken-json\n' > "$QROOT/malformed.json" || exit 2
MERV_PROGRESS_ROOT="$QROOT" merv_progress_prune 2>/dev/null && fail 'prune accepted symlinked quarantine'
[ -f "$QROOT/malformed.json" ] || fail 'malformed record was moved into redirected quarantine'
[ ! -e "$OUTSIDE/malformed.json"* ] || fail 'outside directory received quarantined file'
[ "$(cat "$OUTSIDE/sentinel.json")" = "keep-me" ] || fail 'outside sentinel mutated by redirected quarantine'
pass 'rejects redirected quarantine child'

# Reject pre-existing symlink at record target
SROOT="$TEST_ROOT/symrec"
mkdir -p "$SROOT" || exit 2
ln -s "$OUTSIDE/sentinel.json" "$SROOT/sentinel.json" || exit 2
MERV_PROGRESS_ROOT="$SROOT" merv_progress_start sentinel sync_vlanmgr "SymRec" indeterminate "SymRec" 2>/dev/null && fail 'write followed symlinked record'
MERV_PROGRESS_ROOT="$SROOT" merv_progress_remove sentinel 2>/dev/null && fail 'remove accepted symlinked record'
[ "$(cat "$OUTSIDE/sentinel.json")" = "keep-me" ] || fail 'outside sentinel overwritten via symlinked record'
pass 'rejects pre-existing symlinked record'

# Approved production-shaped ($TMPDIR/progress under /tmp) still supports full lifecycle
PRODTMP="$TEST_ROOT/prod_tmp"
mkdir -p "$PRODTMP" || exit 2
TMPDIR="$PRODTMP" MERV_PROGRESS_ROOT="$PRODTMP/progress" merv_progress_start ok1 sync_vlanmgr "Prod" determinate "Start" || fail 'prod-shaped start'
TMPDIR="$PRODTMP" MERV_PROGRESS_ROOT="$PRODTMP/progress" merv_progress_update ok1 sync_vlanmgr "Prod" running determinate work 1 2 50 "Half" "" || fail 'prod-shaped update'
TMPDIR="$PRODTMP" MERV_PROGRESS_ROOT="$PRODTMP/progress" merv_progress_complete ok1 sync_vlanmgr "Prod" "Done" || fail 'prod-shaped complete'
printf '{broken\n' > "$PRODTMP/progress/bad.json" || exit 2
TMPDIR="$PRODTMP" MERV_PROGRESS_ROOT="$PRODTMP/progress" merv_progress_prune || fail 'prod-shaped prune'
[ -d "$PRODTMP/progress/quarantine" ] || fail 'prod-shaped prune did not quarantine malformed record'
TMPDIR="$PRODTMP" MERV_PROGRESS_ROOT="$PRODTMP/progress" merv_progress_remove ok1 || fail 'prod-shaped remove'
[ ! -e "$PRODTMP/progress/ok1.json" ] || fail 'prod-shaped remove did not delete record'
pass 'approved production-shaped root supports start/update/complete/prune/remove'

printf 'shared action progress tests: PASS\n'

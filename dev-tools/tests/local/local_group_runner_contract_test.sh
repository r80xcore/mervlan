#!/bin/sh
# GROUP=CORE
# COLLISION=0
# Exercise the maintained runner using only synthetic tests in a private tree.
set -eu
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-group-runner.XXXXXX")
trap 'rm -rf "$ROOT"' 0
trap 'exit 1' HUP INT TERM
FIX="$ROOT/tests with spaces"
mkdir "$FIX"
cp "$TEST_DIR/run_all.sh" "$TEST_DIR/run_queue.py" "$FIX/"
printf '1 FIRST Test lock one\n2 SECOND Test lock two\n' >"$FIX/collisions.conf"
OUT="$ROOT/output"
LOG="$ROOT/run_all.log"
MODE=${1:-sh}
case "$MODE" in sh|dash|busybox) ;; *) exit 2 ;; esac
COUNT=0

run_gate() {
    EXPECTED=$1; shift
    RC=0
    case "$MODE" in
        sh) PATH="${GATE_PATH:-$PATH}" MERVLAN_TEST_LOG="${GATE_LOG:-$LOG}" MERVLAN_TEST_FORCE_UI="${GATE_UI:-0}" sh "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
        dash) PATH="${GATE_PATH:-$PATH}" MERVLAN_TEST_LOG="${GATE_LOG:-$LOG}" MERVLAN_TEST_FORCE_UI="${GATE_UI:-0}" dash "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
        busybox) PATH="${GATE_PATH:-$PATH}" MERVLAN_TEST_LOG="${GATE_LOG:-$LOG}" MERVLAN_TEST_FORCE_UI="${GATE_UI:-0}" busybox ash "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
    esac
    if [ "$RC" != "$EXPECTED" ]; then
        cat "$OUT" >&2
        printf 'FAIL: expected exit %s, got %s (%s)\n' "$EXPECTED" "$RC" "$*" >&2
        exit 1
    fi
    COUNT=$((COUNT + 1))
}
require() { grep -Fxq "$1" "$OUT" || { cat "$OUT" >&2; printf 'FAIL: missing %s\n' "$1" >&2; exit 1; }; }
require_in() { grep -Fxq "$2" "$1" || { cat "$1" >&2; printf 'FAIL: missing %s in %s\n' "$2" "$1" >&2; exit 1; }; }
require_sub() { grep -Fq "$1" "$OUT" || { cat "$OUT" >&2; printf 'FAIL: missing substring %s\n' "$1" >&2; exit 1; }; }
reject() { if grep -Fq "$1" "$OUT"; then cat "$OUT" >&2; printf 'FAIL: unexpected %s\n' "$1" >&2; exit 1; fi; }
no_test_run() { reject 'RUN:'; reject 'LOCAL_TEST_SUMMARY'; reject 'LOCAL_TEST_GROUP_SUMMARY'; reject 'LOCAL_TEST_RERUN_SUMMARY'; }
no_execution() { no_test_run; reject 'LOCAL_TEST_METADATA_SUMMARY'; }

cat >"$FIX/a_test.sh" <<'SH'
#!/bin/sh
# GROUP=UPDATE REPAIR
# COLLISION=0
printf 'RUN:a\n'
SH
cat >"$FIX/b_test.sh" <<'SH'
#!/bin/sh
# GROUP=SETTINGS
# COLLISION=0
printf 'RUN:b\n'
SH
cat >"$FIX/c_test.mjs" <<'JS'
// GROUP=WEBUI UPDATE
// COLLISION=0
console.log('RUN:c');
JS
cat >"$FIX/update_sequential_contract_test.sh" <<'SH'
#!/bin/sh
# GROUP=UPDATE
# COLLISION=0
printf 'RUN:sequential:%s\n' "$1"
if [ -n "${2:-}" ]; then printf 'PASS %s\n' "$2"; fi
SH
cat >"$FIX/update_m3_terminal_reconciliation_test.sh" <<'SH'
#!/bin/sh
# GROUP=RECOVERY
# COLLISION=0
printf 'RUN:recovery:%s\n' "${1:-all}"
SH
for name in update_r1a_controller_test.sh rc3_manager_publication_barrier_contract_test.sh deep_audit_old.sh helper.sh; do
    printf '#!/bin/sh\necho RUN:excluded\nexit 1\n' >"$FIX/$name"
done
mkdir "$FIX/nested"
printf '#!/bin/sh\necho RUN:excluded\nexit 1\n' >"$FIX/nested/hidden_test.sh"

run_gate 0 --check-metadata
require 'LOCAL_TEST_METADATA_SUMMARY tests=5 errors=0'
no_test_run
run_gate 2 --check-metadata --group UPDATE; no_execution
run_gate 2 --group UPDATE --check-metadata; no_execution
run_gate 2 --check-metadata --check-metadata; no_execution
run_gate 0
require 'LOCAL_TEST_SUMMARY shell=4 node=1 failures=0 skips=0'
reject 'FAILED_TESTS:'
require 'RUN:sequential:dash'; require 'RUN:sequential:busybox'
[ "$(grep -Fxc 'RUN:recovery:all' "$OUT")" -eq 2 ]
require 'RUN:recovery:independent'; reject 'RUN:excluded'
reject 'LOCAL_TEST_GROUP_SUMMARY'
run_gate 0 --group REPAIR
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=1 node=0 failures=0 skips=4'
reject 'FAILED_TESTS:'
require 'RUN:a'; reject 'RUN:b'; reject 'RUN:c'; reject 'RUN:sequential'; reject 'RUN:recovery'
run_gate 0 --group UPDATE --group REPAIR --group UPDATE
require 'LOCAL_TEST_GROUP_SUMMARY groups="UPDATE REPAIR" shell=2 node=1 failures=0 skips=2'
[ "$(grep -Fxc 'RUN:a' "$OUT")" -eq 1 ]
require 'RUN:c'; require 'RUN:sequential:dash'; require 'RUN:sequential:busybox'; reject 'RUN:excluded'
run_gate 0 --group WEBUI
require 'LOCAL_TEST_GROUP_SUMMARY groups="WEBUI" shell=0 node=1 failures=0 skips=4'
require 'RUN:c'; reject 'RUN:a'
run_gate 0 --group RECOVERY
require 'LOCAL_TEST_GROUP_SUMMARY groups="RECOVERY" shell=1 node=0 failures=0 skips=4'
require 'RUN:recovery:independent'
run_gate 0 --group CORE --group SETTINGS --group HARDWARE --group VLAN --group MAC_SHIELD --group OBSERVATION --group BOOT --group HEAL --group SSH --group NODES --group INSTALL --group UPDATE --group REPAIR --group RECOVERY --group WEBUI
require 'LOCAL_TEST_GROUP_SUMMARY groups="CORE SETTINGS HARDWARE VLAN MAC_SHIELD OBSERVATION BOOT HEAL SSH NODES INSTALL UPDATE REPAIR RECOVERY WEBUI" shell=4 node=1 failures=0 skips=0'
run_gate 2 --group UNKNOWN; no_execution
run_gate 2 --group; no_execution
run_gate 2 --unexpected; no_execution
run_gate 2 --group SSH; no_execution

# An unclassified test must still run in complete mode, but block filtered mode.
printf '#!/bin/sh\necho RUN:unclassified\n' >"$FIX/z_test.sh"
run_gate 2 --check-metadata
require 'LOCAL_TEST_METADATA_SUMMARY tests=6 errors=1'
no_test_run
run_gate 0
require 'RUN:unclassified'; require 'LOCAL_TEST_SUMMARY shell=5 node=1 failures=0 skips=0'
run_gate 2 --group REPAIR; no_execution
for metadata in '# GROUP=' '# GROUP=SETTINGS INVALID' '# GROUP=SETTINGS;echo BAD' '// GROUP=SETTINGS' '# GROUP =SETTINGS' '# GROUP=SETTINGS\n# GROUP=REPAIR' '# GROUP=SETTINGS SETTINGS'; do
    printf '#!/bin/sh\n# COLLISION=0\n%b\necho RUN:invalid\n' "$metadata" >"$FIX/z_test.sh"
    run_gate 2 --group REPAIR; no_execution
    run_gate 2 --check-metadata
    require 'LOCAL_TEST_METADATA_SUMMARY tests=6 errors=1'
    no_test_run
done
printf '#!/bin/sh\n# COLLISION=0\n# x\n# x\n# x\n# x\n# x\n# x\n# x\n# x\n# GROUP=REPAIR\necho RUN:late\n' >"$FIX/z_test.sh"
run_gate 2 --group REPAIR; no_execution
run_gate 2 --check-metadata
require 'LOCAL_TEST_METADATA_SUMMARY tests=6 errors=1'
no_test_run
rm "$FIX/z_test.sh"
printf '// GROUP=UPDATE UNKNOWN\n// COLLISION=0\nconsole.log("RUN:invalid");\n' >"$FIX/z_test.mjs"
run_gate 2 --group REPAIR; no_execution
rm "$FIX/z_test.mjs"

# Metadata-only validation must reject an empty maintained inventory.
SAVED_FIX=$FIX
EMPTY_FIX="$ROOT/empty"
mkdir "$EMPTY_FIX"
cp "$FIX/run_all.sh" "$FIX/collisions.conf" "$EMPTY_FIX/"
FIX=$EMPTY_FIX
run_gate 2 --check-metadata
require 'ERROR: maintained test inventory is empty'
require 'LOCAL_TEST_METADATA_SUMMARY tests=0 errors=1'
no_test_run
FIX=$SAVED_FIX

printf '#!/bin/sh\n# GROUP=REPAIR\n# COLLISION=0\necho RUN:fail\nexit 7\n' >"$FIX/z_test.sh"
run_gate 1 --group REPAIR --q=2
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=2 node=0 failures=1 skips=4'
require 'FAILED_TESTS:'
require '  - z_test.sh (exit 7)'
require 'RUN:fail'; require 'RUN:a'
printf '// GROUP=REPAIR\n// COLLISION=0\nconsole.log("RUN:node-fail"); process.exit(9);\n' >"$FIX/z_test.mjs"
run_gate 1
require 'LOCAL_TEST_SUMMARY shell=5 node=2 failures=2 skips=0'
require 'FAILED_TESTS:'
require '  - z_test.sh (exit 7)'
require '  - z_test.mjs (exit 9)'
rm "$FIX/z_test.sh"
run_gate 1 --group REPAIR
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=1 node=1 failures=1 skips=4'
require 'FAILED_TESTS:'
require '  - z_test.mjs (exit 9)'
reject '  - z_test.sh'
require 'RUN:node-fail'
rm "$FIX/z_test.mjs"

# A shell-only filtered run must not require Node; a selected JS test must.
mkdir "$ROOT/no-node"
for tool in sh dash busybox dirname awk; do
    ln -s "$(command -v "$tool")" "$ROOT/no-node/$tool"
done
GATE_PATH="$ROOT/no-node"
run_gate 0 --group REPAIR
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=1 node=0 failures=0 skips=4'
reject 'FAILED_TESTS:'
run_gate 2 --group UPDATE
no_execution
require 'ERROR: Node.js is required for selected tests'
run_gate 1
require 'LOCAL_TEST_SUMMARY shell=4 node=0 failures=1 skips=0'
require 'FAIL: Node.js is required for the complete local gate'
require 'FAILED_TESTS:'
require '  - Node.js missing (required for complete local gate)'
require "LOG_FILE=$LOG"
require 'RUN:a'; reject 'RUN:c'
# --rerun refuses non-file failures (e.g. missing Node.js) fail-closed.
run_gate 2 --rerun
require 'ERROR: failed entry in log is not a runnable test file: Node.js missing (required for complete local gate)'
no_test_run
unset GATE_PATH

# Default logging, --nolog, and log preservation across --check-metadata / errors.
rm -f "$LOG"
run_gate 0 --group REPAIR --nolog
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=1 node=0 failures=0 skips=4'
reject 'LOG_FILE='
[ ! -e "$LOG" ] || { printf 'FAIL: --nolog created %s\n' "$LOG" >&2; exit 1; }

run_gate 2 --rerun
require "ERROR: no readable previous log file for --rerun: $LOG"
no_test_run

run_gate 2 --rerun --group REPAIR; no_execution
run_gate 2 --group REPAIR --rerun; no_execution
run_gate 2 --rerun --check-metadata; no_execution
run_gate 2 --check-metadata --nolog; no_execution
run_gate 2 --check-metadata --plain; no_execution
run_gate 2 --rerun --rerun; no_execution

# Refuse to write log through a symlink.
ln -s "$ROOT/symlink-target" "$ROOT/bad.log"
GATE_LOG="$ROOT/bad.log" run_gate 2 --group REPAIR
require "ERROR: refusing to write log through symlink: $ROOT/bad.log"
[ ! -e "$ROOT/symlink-target" ] || { printf 'FAIL: symlink target was created\n' >&2; exit 1; }
rm -f "$ROOT/bad.log"

# Repeatable --rerun workflow: 2 fail -> fix 1 -> 1 fails -> --nolog rerun -> fix last -> 0 fail -> nothing to rerun.
printf '#!/bin/sh\n# GROUP=REPAIR\n# COLLISION=0\nprintf "RUN:z-fail\\n"\nexit 7\n' >"$FIX/z_test.sh"
printf '// GROUP=REPAIR\n// COLLISION=0\nconsole.log("RUN:node-fail"); process.exit(9);\n' >"$FIX/z_test.mjs"
run_gate 1
require 'LOCAL_TEST_SUMMARY shell=5 node=2 failures=2 skips=0'
require "LOG_FILE=$LOG"
require_in "$LOG" 'RUN:z-fail'
require_in "$LOG" 'RUN:node-fail'
require_in "$LOG" '  - z_test.sh (exit 7)'
require_in "$LOG" '  - z_test.mjs (exit 9)'

# --check-metadata must not overwrite the recorded failure log.
run_gate 0 --check-metadata
require_in "$LOG" '  - z_test.sh (exit 7)'

# Fix z_test.sh; first --rerun executes only z_test.sh and z_test.mjs, shrinking failures to z_test.mjs.
printf '#!/bin/sh\n# GROUP=REPAIR\n# COLLISION=0\nprintf "RUN:z-fixed\\n"\n' >"$FIX/z_test.sh"
run_gate 1 --rerun --q=2
require 'RERUN_FAILED tests=2'
require 'RUN:z-fixed'; require 'RUN:node-fail'
reject 'RUN:a'; reject 'RUN:b'; reject 'RUN:c'
require 'LOCAL_TEST_RERUN_SUMMARY shell=1 node=1 failures=1 skips=0'
require 'FAILED_TESTS:'
require '  - z_test.mjs (exit 9)'
reject '  - z_test.sh'
require "LOG_FILE=$LOG"
require_in "$LOG" 'LOCAL_TEST_RERUN_SUMMARY shell=1 node=1 failures=1 skips=0'
require_in "$LOG" '  - z_test.mjs (exit 9)'

# --rerun --nolog runs only z_test.mjs and leaves the log intact.
run_gate 1 --rerun --nolog
require 'RERUN_FAILED tests=1'
require 'RUN:node-fail'; reject 'RUN:z-fixed'
reject 'LOG_FILE='
require 'LOCAL_TEST_RERUN_SUMMARY shell=0 node=1 failures=1 skips=0'

# Fix z_test.mjs; next --rerun passes and clears FAILED_TESTS from the log.
printf '// GROUP=REPAIR\n// COLLISION=0\nconsole.log("RUN:node-fixed");\n' >"$FIX/z_test.mjs"
run_gate 0 --rerun
require 'RERUN_FAILED tests=1'
require 'RUN:node-fixed'; reject 'RUN:z-fixed'
require 'LOCAL_TEST_RERUN_SUMMARY shell=0 node=1 failures=0 skips=0'
reject 'FAILED_TESTS:'
require "LOG_FILE=$LOG"

# Subsequent --rerun sees clean passing log and exits 0 with nothing to rerun.
run_gate 0 --rerun
require "No failed tests recorded in $LOG; nothing to rerun."
no_test_run

# --rerun rejects incomplete logs without a completed summary.
printf '== partial run ==\n' >"$LOG"
run_gate 2 --rerun
require "ERROR: log file has no completed run summary: $LOG"
no_test_run

# --rerun rejects deleted failed test files fail-closed.
printf 'LOCAL_TEST_SUMMARY shell=1 node=0 failures=1 skips=0\nFAILED_TESTS:\n  - missing_test.sh (exit 1)\n' >"$LOG"
run_gate 2 --rerun
require 'ERROR: failed test from log no longer exists: missing_test.sh'
no_test_run

# Live dashboard mode renders progress/preliminary counts and logs full output; --plain disables it.
printf '#!/bin/sh\n# GROUP=REPAIR\n# COLLISION=0\nprintf "RUN:ui-line\\twith-tab\\n"\nexit 5\n' >"$FIX/z_test.sh"
rm -f "$FIX/z_test.mjs"
GATE_UI=1 run_gate 1
require_sub 'MerVLAN Full Test Suite'
require_sub 'Currently running: 001/006'
require_sub 'Output: RUN:ui-line with-tab'
require_sub '] 100%'
reject 'left)'
require_sub 'Preliminary Results'
require_sub 'Reported Pass: 005'
require_sub 'Reported Fail: 001'
require_sub 'Reported Skip: 000'
require_sub 'Elapsed Time:  '
require 'LOCAL_TEST_SUMMARY shell=5 node=1 failures=1 skips=0'
require 'FAILED_TESTS:'
require '  - z_test.sh (exit 5)'
require "LOG_FILE=$LOG"
require_in "$LOG" 'RUN:a'
require_in "$LOG" '  - z_test.sh (exit 5)'
grep -Eq '^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\] == .*/a_test\.sh ==$' "$LOG" || { cat "$LOG" >&2; printf 'FAIL: missing timestamped test start in log\n' >&2; exit 1; }
grep -Eq '^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\] == COMPLETED \(elapsed [0-9]{2}:[0-9]{2}(:[0-9]{2})?\) ==$' "$LOG" || { cat "$LOG" >&2; printf 'FAIL: missing timestamped completion in log\n' >&2; exit 1; }

GATE_UI=1 run_gate 1 --plain --group REPAIR
reject 'MerVLAN Group Test Suite'
reject 'Preliminary Results'
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=2 node=0 failures=1 skips=4'
require '  - z_test.sh (exit 5)'
printf 'sleep 0.3\n' >>"$FIX/a_test.sh"
GATE_UI=1 run_gate 1 --group REPAIR --q=2
require_sub 'MerVLAN Group Test Suite'
require_sub 'Worker_1 running: 001/002 a_test.sh'
require_sub 'Worker_2 running: 002/002 z_test.sh'
require_sub 'Output: RUN:a'
require_sub ']  50%'
require_sub 'Reported Fail: 001'
require_sub 'Reported Skip: 004'
require_sub '] 100%'
require_in "$LOG" 'RUN:a'
require_in "$LOG" '  - z_test.sh (exit 5)'
GATE_UI=1 run_gate 1 --group REPAIR --q=2 --plain
reject 'Worker_1'
reject 'Preliminary Results'
require 'RUN:a'
rm -f "$FIX/z_test.sh"

# Independent fixtures exercise admission with a rendezvous, not elapsed times.
for bad in 0 21 -1 01 1.5 '' x; do
    run_gate 2 "--q=$bad"; no_execution
done
run_gate 2 --q=2 --q=3; no_execution
run_gate 2 --q=2 --check-metadata; no_execution
run_gate 0 --q=1 --group UPDATE
require 'RUN:sequential:dash'
run_gate 0 --q=20 --nolog
require 'RUN:sequential:busybox'
require 'RUN:recovery:independent'
require 'LOCAL_TEST_SUMMARY shell=4 node=1 failures=0 skips=0'
for bad in '' '# COLLISION=' '# COLLISION=3' '# COLLISION=01' '# COLLISION=1 1' '# COLLISION=0 2' '# COLLISION=EXCLUSIVE 1' '# COLLISION=1\n# COLLISION=2' '// COLLISION=0'; do
    printf '# GROUP=SETTINGS\n%b\necho RUN:invalid\n' "$bad" >"$FIX/z_test.sh"
    run_gate 2 --q=2 --group REPAIR; no_execution
    run_gate 2 --check-metadata; no_test_run
done
rm "$FIX/z_test.sh"
for bad in '# PRIORITY=' '# PRIORITY=0' '# PRIORITY=4' '# PRIORITY=01' '# PRIORITY=1 2' '# PRIORITY=1;echo BAD' '# PRIORITY =1' '# PRIORITY=2\n# PRIORITY=1' '// PRIORITY=1'; do
    printf '# GROUP=SETTINGS\n# COLLISION=0\n%b\necho RUN:invalid\n' "$bad" >"$FIX/z_test.sh"
    run_gate 2 --check-metadata; no_test_run
    run_gate 2 --q=2 --group REPAIR; no_execution
done
rm "$FIX/z_test.sh"

# Separate the simulated invocations from any enclosing queue job.
unset MERVLAN_TEST_TMPDIR
# Check coordinator launch order independently of worker completion order.
for name in p0 p3 p2a p2b; do
    {
        # p2b has a waiting peer and should lead p2a within tier 2.
        case "$name" in p2b|p3) id=2 ;; *) id=0 ;; esac
        printf '# GROUP=SSH\n# COLLISION=%s\n' "$id"
        case "$name" in p3) echo '# PRIORITY=3' ;; p2*) echo '# PRIORITY=2' ;; esac
        echo 'if [ -n "${MERVLAN_TEST_TMPDIR:-}" ]; then'
        echo '    mkdir "$MERVLAN_TEST_TMPDIR/claim" || exit 24'
        echo '    echo "JOB:$MERVLAN_TEST_TMPDIR"'
        echo 'fi'
        printf 'echo RUN:%s\n' "$name"
    } >"$FIX/${name}_test.sh"
done
cat >"$FIX/p1_test.mjs" <<'JS'
// GROUP=SSH
// COLLISION=0
// PRIORITY=1
import {mkdirSync} from "node:fs";
const job = process.env.MERVLAN_TEST_TMPDIR;
if (job) {
    mkdirSync(job + "/claim");
    console.log("JOB:" + job);
}
console.log("RUN:p1");
JS
run_gate 0 --group SSH --q=2
sed -n 's/^JOB://p' "$OUT" | sort -u >"$ROOT/jobs"
[ "$(wc -l <"$ROOT/jobs")" -eq 5 ]
while IFS= read -r job; do [ ! -e "$job" ]; done <"$ROOT/jobs"
[ "$(awk '$3=="START" {print $4}' "$LOG" | paste -sd ' ' -)" = 'p1_test.mjs p2b_test.sh p2a_test.sh p3_test.sh p0_test.sh' ]
run_gate 0 --group SSH --q=1
! grep -q '^JOB:' "$OUT" || exit 1
[ "$(grep '^RUN:p' "$OUT" | paste -sd ' ' -)" = 'RUN:p0 RUN:p2a RUN:p2b RUN:p3 RUN:p1' ]
rm "$FIX"/p*_test.sh "$FIX/p1_test.mjs"
printf '2 DUP Duplicate ID\n' >>"$FIX/collisions.conf"
run_gate 2 --q=2; no_execution
run_gate 2 --check-metadata; no_test_run
printf '1 FIRST Test lock one\n2 SECOND Test lock two\n' >"$FIX/collisions.conf"

export BARRIER="$ROOT/barrier"
mkdir "$BARRIER"
cat >"$FIX/d_test.sh" <<'SH'
# GROUP=CORE
# COLLISION=1 2
# PRIORITY=1
set -e
mkdir "$BARRIER/held"
i=0
while [ ! -f "$BARRIER/ready" ]; do
    i=$((i+1))
    [ "$i" -lt 100 ] || exit 8
    sleep 0.05
done
rmdir "$BARRIER/held"
touch "$BARRIER/done"
SH
cat >"$FIX/e_test.sh" <<'SH'
# GROUP=CORE
# COLLISION=2
# PRIORITY=1
[ -f "$BARRIER/done" ] || exit 9
touch "$BARRIER/second"
SH
cat >"$FIX/f_test.sh" <<'SH'
# GROUP=CORE
# COLLISION=0
# PRIORITY=3
i=0
while [ ! -d "$BARRIER/held" ]; do
    i=$((i+1))
    [ "$i" -lt 100 ] || exit 10
    sleep 0.05
done
touch "$BARRIER/ready"
SH
cat >"$FIX/g_test.sh" <<'SH'
# GROUP=CORE
# COLLISION=EXCLUSIVE
# PRIORITY=1
[ -f "$BARRIER/second" ] && [ -f "$BARRIER/done" ] || exit 11
echo RUN:exclusive
SH
cat >"$FIX/h_test.sh" <<'SH'
# GROUP=CORE
# COLLISION=0
[ -f "$BARRIER/ready" ] || exit 12
SH
run_gate 0 --group CORE --q=2
require 'RUN:exclusive'
require 'LOCAL_TEST_GROUP_SUMMARY groups="CORE" shell=5 node=0 failures=0 skips=5'
require_in "$LOG" 'RUN:exclusive'

# Two idle slots must resume together when one job releases both IDs.
cat >"$FIX/i_test.sh" <<'SH'
# GROUP=VLAN
# COLLISION=1 2
sleep 0.3
touch "$BARRIER/released"
SH
for id in 1 2; do
    {
        printf '# GROUP=VLAN\n# COLLISION=%s\nid=%s\n' "$id" "$id"
        cat <<'SH'
[ -f "$BARRIER/released" ] || exit 13
touch "$BARRIER/job$id"
i=0
while [ ! -f "$BARRIER/job$((3-id))" ]; do
    i=$((i+1))
    [ "$i" -lt 100 ] || exit 14
    sleep 0.05
done
SH
    } >"$FIX/j${id}_test.sh"
done
GATE_UI=1 run_gate 0 --group VLAN --q=3
require_sub 'Queue: 2 pending | blocked by IDs 1,2'
require_sub 'Worker_2 running: 003/003 j2_test.sh'
require_sub 'Queue: empty, finishing active tests'
require_in "$LOG" 'Queue: 2 pending | blocked by IDs 1,2'
require 'LOCAL_TEST_GROUP_SUMMARY groups="VLAN" shell=3 node=0 failures=0 skips=10'

# Shards share one file result, hold the parent's IDs and use the same queue.
printf '7 REPAIR_FIXTURE Test repair resource\n' >>"$FIX/collisions.conf"
cat >"$FIX/update_sequential_contract_test.sh" <<'SH'
# GROUP=HARDWARE
# COLLISION=0
# PRIORITY=1
printf 'RUN:engine:%s\n' "$1"
if [ -n "${MERVLAN_TEST_TMPDIR:-}" ]; then
    [ -d "$MERVLAN_TEST_TMPDIR" ] || exit 21
    mkdir "$MERVLAN_TEST_TMPDIR/same-name" || exit 22
    printf '%s\n' "$MERVLAN_TEST_TMPDIR" >>"$BARRIER/scratch"
fi
if [ "$1" = dash ] && [ -n "${2:-}" ]; then
    [ -z "${MERVLAN_TEST_NAMES:-}" ] || exit 23
    if [ "$2" = test_dash_admission ] && [ -f "$BARRIER/missing" ]; then exit 0; fi
    if [ "$2" = test_dash_ordinary ] && [ -f "$BARRIER/duplicate" ]; then printf 'PASS %s\n' "$2"; fi
    printf 'PASS %s\n' "$2"
fi
sleep 0.3
if [ "$1" = busybox ] && [ -f "$BARRIER/fail-engine" ]; then exit 17; fi
SH
cat >"$FIX/update_repair_contract_test.sh" <<'SH'
# GROUP=HARDWARE
# COLLISION=7
# PRIORITY=2
if [ "${1:-}" = --list-cases ]; then
    printf '%s\n' test_a test_b test_c test_d test_e test_f test_g test_h
    if [ -f "$BARRIER/bad-list" ]; then echo test_a; fi
    exit 0
fi
printf 'RUN:cases:%s\n' "${MERVLAN_TEST_NAMES:-all}"
[ -n "${MERVLAN_TEST_NAMES:-}" ] || exit 0
IFS=,
for name in $MERVLAN_TEST_NAMES; do
    if [ "$name" = test_h ]; then sleep 0.4; fi
    if [ "$name" = test_b ] && [ -f "$BARRIER/omit" ]; then continue; fi
    printf 'PASS %s\n' "$name"
    touch "$BARRIER/$name"
done
SH
cat >"$FIX/other_repair_test.sh" <<'SH'
# GROUP=HARDWARE
# COLLISION=7
for case_name in a b c d e f g h; do
    [ -f "$BARRIER/test_$case_name" ] || exit 19
done
echo RUN:peer
SH
GATE_UI=1 run_gate 0 --group HARDWARE --q=6
for group in ordinary adaptive admission recovery; do
    require_in "$LOG" "PASS test_dash_$group"
    require_in "$LOG" "SHARD START [Dash $group] update_sequential_contract_test.sh"
done
[ "$(sort -u "$BARRIER/scratch" | wc -l)" -eq 5 ]
while IFS= read -r scratch; do [ ! -e "$scratch" ]; done <"$BARRIER/scratch"
require_sub '[BusyBox] update_sequential_contract_test.sh'
require_sub '[4/4] update_repair_contract_test.sh'
require_sub 'Reported Pass: 003'
require_in "$LOG" 'RUN:peer'
[ "$(grep -c '^PASS test_[a-h]$' "$LOG")" -eq 8 ]
[ "$(grep -c '^SHARD DONE ' "$LOG")" -eq 9 ]
[ "$(grep -c '^DONE ' "$LOG")" -eq 3 ]
run_gate 0 --group HARDWARE --q=1
require 'RUN:cases:all'
require 'RUN:engine:dash'
require 'RUN:engine:busybox'
reject 'SHARD START'
touch "$BARRIER/omit" "$BARRIER/fail-engine"
run_gate 1 --group HARDWARE --q=2
require_sub 'incomplete or duplicate case results'
require '  - update_repair_contract_test.sh (exit 1)'
require '  - update_sequential_contract_test.sh (exit 17)'
[ "$(grep -c '^SHARD DONE ' "$OUT")" -eq 9 ]
rm "$BARRIER/omit" "$BARRIER/fail-engine"
run_gate 0 --rerun --q=2
require 'LOCAL_TEST_RERUN_SUMMARY shell=2 node=0 failures=0 skips=0'
reject 'RUN:peer'
[ "$(grep -c '^PASS test_[a-h]$' "$OUT")" -eq 8 ]
[ "$(grep -c '^PASS test_dash_' "$OUT")" -eq 4 ]
for fault in missing duplicate; do
    touch "$BARRIER/$fault"
    run_gate 1 --group HARDWARE --q=2
    require_sub 'incomplete or duplicate case results'
    require '  - update_sequential_contract_test.sh (exit 1)'
    rm "$BARRIER/$fault"
done
touch "$BARRIER/bad-list"
run_gate 2 --group HARDWARE --q=4
require_sub 'invalid Repair case inventory'
no_test_run

# The watchdog siblings own both IDs until both engines finish.
rm "$BARRIER/bad-list"
printf '4 BOOT_TIMING Boot\n5 OWNER_TIMING Owners\n' >>"$FIX/collisions.conf"
watchdog=boot_watchdog_orphan_retirement_contract_test.sh
cat >"$FIX/$watchdog" <<'SH'
# GROUP=BOOT
# COLLISION=4 5
# PRIORITY=1
case ${1:-} in
  --list-cases) awk 'BEGIN { for (i=1;i<=49;i++) print i }'; exit 0 ;;
  dash|busybox) ;;
  *) echo RUN:both; exit 0 ;;
esac
if [ "$1" = busybox ]; then
    sleep 0.3
    if [ -f "$BARRIER/short" ]; then exit 0; fi
fi
awk -v engine="$1" 'BEGIN { for (i=1;i<=49;i++) print "PASS test_retire_" engine "_" i }'
touch "$BARRIER/finished-$1"
SH
for id in 4 5; do
    {
        printf '# GROUP=BOOT\n# COLLISION=%s\n' "$id"
        echo '[ -f "$BARRIER/finished-dash" ] && [ -f "$BARRIER/finished-busybox" ] || exit 31'
        echo 'echo RUN:watchdog-peer'
    } >"$FIX/watchdog_peer${id}_test.sh"
done
run_gate 0 --group BOOT --q=3
[ "$(grep -c '^PASS test_retire_' "$OUT")" -eq 98 ]
[ "$(grep -c '^RUN:watchdog-peer' "$OUT")" -eq 2 ]
run_gate 0 --group BOOT --q=1
require 'RUN:both'
touch "$BARRIER/short"
run_gate 1 --group BOOT --q=2
require "  - $watchdog (exit 1)"
rm "$BARRIER/short"
run_gate 0 --rerun --q=2
reject 'RUN:watchdog-peer'
[ "$(grep -c '^PASS test_retire_' "$OUT")" -eq 98 ]

printf 'LOCAL_GROUP_RUNNER_CONTRACT_PASS cases=%s shell=%s\n' "$COUNT" "$MODE"

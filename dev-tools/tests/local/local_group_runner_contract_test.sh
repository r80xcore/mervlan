#!/bin/sh
# GROUP=CORE
# Exercise the maintained runner using only synthetic tests in a private tree.
set -eu
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-group-runner.XXXXXX")
trap 'rm -rf "$ROOT"' 0
trap 'exit 1' HUP INT TERM
FIX="$ROOT/tests with spaces"
mkdir "$FIX"
cp "$TEST_DIR/run_all.sh" "$FIX/run_all.sh"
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
printf 'RUN:a\n'
SH
cat >"$FIX/b_test.sh" <<'SH'
#!/bin/sh
# GROUP=SETTINGS
printf 'RUN:b\n'
SH
cat >"$FIX/c_test.mjs" <<'JS'
// GROUP=WEBUI UPDATE
console.log('RUN:c');
JS
cat >"$FIX/update_sequential_contract_test.sh" <<'SH'
#!/bin/sh
# GROUP=UPDATE
printf 'RUN:sequential:%s\n' "$1"
SH
cat >"$FIX/update_m3_terminal_reconciliation_test.sh" <<'SH'
#!/bin/sh
# GROUP=RECOVERY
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
    printf '#!/bin/sh\n%b\necho RUN:invalid\n' "$metadata" >"$FIX/z_test.sh"
    run_gate 2 --group REPAIR; no_execution
    run_gate 2 --check-metadata
    require 'LOCAL_TEST_METADATA_SUMMARY tests=6 errors=1'
    no_test_run
done
printf '#!/bin/sh\n# x\n# x\n# x\n# x\n# x\n# x\n# x\n# x\n# x\n# GROUP=REPAIR\necho RUN:late\n' >"$FIX/z_test.sh"
run_gate 2 --group REPAIR; no_execution
run_gate 2 --check-metadata
require 'LOCAL_TEST_METADATA_SUMMARY tests=6 errors=1'
no_test_run
rm "$FIX/z_test.sh"
printf '// GROUP=UPDATE UNKNOWN\nconsole.log("RUN:invalid");\n' >"$FIX/z_test.mjs"
run_gate 2 --group REPAIR; no_execution
rm "$FIX/z_test.mjs"

# Metadata-only validation must reject an empty maintained inventory.
SAVED_FIX=$FIX
EMPTY_FIX="$ROOT/empty"
mkdir "$EMPTY_FIX"
cp "$FIX/run_all.sh" "$EMPTY_FIX/run_all.sh"
FIX=$EMPTY_FIX
run_gate 2 --check-metadata
require 'ERROR: maintained test inventory is empty'
require 'LOCAL_TEST_METADATA_SUMMARY tests=0 errors=1'
no_test_run
FIX=$SAVED_FIX

printf '#!/bin/sh\n# GROUP=REPAIR\necho RUN:fail\nexit 7\n' >"$FIX/z_test.sh"
run_gate 1 --group REPAIR
require 'LOCAL_TEST_GROUP_SUMMARY groups="REPAIR" shell=2 node=0 failures=1 skips=4'
require 'FAILED_TESTS:'
require '  - z_test.sh (exit 7)'
require 'RUN:fail'; require 'RUN:a'
printf '// GROUP=REPAIR\nconsole.log("RUN:node-fail"); process.exit(9);\n' >"$FIX/z_test.mjs"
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
printf '#!/bin/sh\n# GROUP=REPAIR\nprintf "RUN:z-fail\\n"\nexit 7\n' >"$FIX/z_test.sh"
printf '// GROUP=REPAIR\nconsole.log("RUN:node-fail"); process.exit(9);\n' >"$FIX/z_test.mjs"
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
printf '#!/bin/sh\n# GROUP=REPAIR\nprintf "RUN:z-fixed\\n"\n' >"$FIX/z_test.sh"
run_gate 1 --rerun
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
printf '// GROUP=REPAIR\nconsole.log("RUN:node-fixed");\n' >"$FIX/z_test.mjs"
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
printf '#!/bin/sh\n# GROUP=REPAIR\nprintf "RUN:ui-line\\twith-tab\\n"\nexit 5\n' >"$FIX/z_test.sh"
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
rm -f "$FIX/z_test.sh"

printf 'LOCAL_GROUP_RUNNER_CONTRACT_PASS cases=%s shell=%s\n' "$COUNT" "$MODE"

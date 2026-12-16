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
MODE=${1:-sh}
case "$MODE" in sh|dash|busybox) ;; *) exit 2 ;; esac
COUNT=0

run_gate() {
    EXPECTED=$1; shift
    RC=0
    case "$MODE" in
        sh) PATH="${GATE_PATH:-$PATH}" sh "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
        dash) PATH="${GATE_PATH:-$PATH}" dash "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
        busybox) PATH="${GATE_PATH:-$PATH}" busybox ash "$FIX/run_all.sh" "$@" >"$OUT" 2>&1 || RC=$? ;;
    esac
    if [ "$RC" != "$EXPECTED" ]; then
        cat "$OUT" >&2
        printf 'FAIL: expected exit %s, got %s (%s)\n' "$EXPECTED" "$RC" "$*" >&2
        exit 1
    fi
    COUNT=$((COUNT + 1))
}
require() { grep -Fxq "$1" "$OUT" || { cat "$OUT" >&2; printf 'FAIL: missing %s\n' "$1" >&2; exit 1; }; }
reject() { if grep -Fq "$1" "$OUT"; then cat "$OUT" >&2; printf 'FAIL: unexpected %s\n' "$1" >&2; exit 1; fi; }
no_test_run() { reject 'RUN:'; reject 'LOCAL_TEST_SUMMARY'; reject 'LOCAL_TEST_GROUP_SUMMARY'; }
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
require 'RUN:a'; reject 'RUN:c'

printf 'LOCAL_GROUP_RUNNER_CONTRACT_PASS cases=%s shell=%s\n' "$COUNT" "$MODE"

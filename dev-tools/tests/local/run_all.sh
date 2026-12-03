#!/bin/sh
# Maintained local regression gate. Historical deep_audit_*.sh fixtures are
# intentionally excluded; they do not match the *_test.sh glob.

set -u

# shellcheck disable=SC1007
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAILURES=0
SKIPS=0
SHELL_COUNT=0
NODE_COUNT=0
trap 'exit 1' HUP INT TERM
run_shell_cases() {
	case "${1##*/}" in
		update_sequential_contract_test.sh)
			dash "$1" dash && busybox ash "$1" busybox ;;
		update_m3_terminal_reconciliation_test.sh)
			dash "$1" && busybox ash "$1" && busybox ash "$1" independent ;;
		*) sh "$1" ;;
	esac
}

run_test() {
	_test_path=$1
	printf '%s\n' "== $_test_path =="
	run_shell_cases "$_test_path"
	_test_rc=$?
	[ "$_test_rc" -eq 0 ] && return 0
	printf 'FAIL: %s (exit %s)\n' "$_test_path" "$_test_rc" >&2
	FAILURES=$((FAILURES + 1))
	return 0
}

for _test_path in "$TEST_DIR"/*_test.sh; do
	[ -f "$_test_path" ] || continue
	# Native-reference fixtures remain available for reproducing retired M3
	# forward runs. Keep testing the independent Recovery reader and retire path.
	case "${_test_path##*/}" in
		update_m3_terminal_reconciliation_test.sh) ;;
		update_m3_*|update_r1a_controller_test.sh|rc3_manager_publication_barrier_contract_test.sh) continue ;;
	esac
	SHELL_COUNT=$((SHELL_COUNT + 1))
	run_test "$_test_path"
done
if type node >/dev/null 2>&1; then
	for _test_path in "$TEST_DIR"/*_test.mjs; do
		[ -f "$_test_path" ] || continue
		NODE_COUNT=$((NODE_COUNT + 1))
		printf '%s\n' "== $_test_path =="
		node "$_test_path"
		_test_rc=$?
		if [ "$_test_rc" -ne 0 ]; then
			printf 'FAIL: %s (exit %s)\n' "$_test_path" "$_test_rc" >&2
			FAILURES=$((FAILURES + 1))
		fi
	done
else
	printf '%s\n' 'FAIL: Node.js is required for the complete local gate' >&2
	FAILURES=$((FAILURES + 1))
fi

printf 'LOCAL_TEST_SUMMARY shell=%s node=%s failures=%s skips=%s\n' \
	"$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS"
[ "$FAILURES" -eq 0 ]

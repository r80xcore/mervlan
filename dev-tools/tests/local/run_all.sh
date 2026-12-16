#!/bin/sh
# Maintained local regression gate. Historical deep_audit_*.sh fixtures are
# intentionally excluded; they do not match the *_test.sh glob.

set -u

# Group selection is optional. No arguments retain the complete gate.
valid_group() {
	case "$1" in
		CORE|SETTINGS|HARDWARE|VLAN|MAC_SHIELD|OBSERVATION|BOOT|HEAL|SSH|NODES|INSTALL|UPDATE|REPAIR|RECOVERY|WEBUI) return 0 ;;
		*) return 1 ;;
	esac
}

REQUESTED_GROUPS=""
CHECK_METADATA=0
while [ "$#" -gt 0 ]; do
	if [ "$1" = --check-metadata ]; then
		if [ "$CHECK_METADATA" -ne 0 ] || [ -n "$REQUESTED_GROUPS" ] || [ "$#" -ne 1 ]; then
			printf '%s\n' 'Usage: run_all.sh [--group GROUP]... | --check-metadata' >&2
			exit 2
		fi
		CHECK_METADATA=1
		shift
		continue
	fi
	if [ "$CHECK_METADATA" -ne 0 ] || [ "$1" != --group ] || [ "$#" -lt 2 ]; then
		printf '%s\n' 'Usage: run_all.sh [--group GROUP]... | --check-metadata' >&2
		exit 2
	fi
	if ! valid_group "$2"; then
		printf 'ERROR: unknown test group: %s\n' "$2" >&2
		exit 2
	fi
	case " $REQUESTED_GROUPS " in
		*" $2 "*) ;;
		*) REQUESTED_GROUPS="${REQUESTED_GROUPS:+$REQUESTED_GROUPS }$2" ;;
	esac
	shift 2
done

# shellcheck disable=SC1007
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAILURES=0
FAILED_TESTS=""
NL='
'
SKIPS=0
SHELL_COUNT=0
NODE_COUNT=0
trap 'exit 1' HUP INT TERM

record_failure() {
	FAILURES=$((FAILURES + 1))
	FAILED_TESTS="${FAILED_TESTS}  - $1${NL}"
}

print_failed_tests() {
	[ -n "$FAILED_TESTS" ] || return 0
	printf 'FAILED_TESTS:\n%s' "$FAILED_TESTS"
}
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
	record_failure "${_test_path##*/} (exit $_test_rc)"
	return 0
}

# Return 0 for a match, 1 for valid nonmatching metadata, 2 for invalid
# metadata. Read only the first ten lines as data; never source the test.
match_group() {
	case "$1" in
		*_test.sh) _mg_prefix='# GROUP=' ;;
		*_test.mjs) _mg_prefix='// GROUP=' ;;
		*) return 2 ;;
	esac
	_mg_tags=$(awk -v prefix="$_mg_prefix" '
		NR > 10 { exit }
		/^[ \t]*(#|\/\/)[ \t]*GROUP([ \t=]|$)/ {
			count++
			if (index($0, prefix) != 1) invalid=1
			else tags=substr($0, length(prefix)+1)
		}
		END {
			sub(/^[ \t]+/, "", tags)
			sub(/[ \t]+$/, "", tags)
			if (count != 1 || invalid || tags !~ /^[A-Z_]+([ \t]+[A-Z_]+)*$/) exit 1
			print tags
		}' "$1") || {
		printf 'ERROR: missing or invalid GROUP metadata: %s\n' "$1" >&2
		return 2
	}
	_mg_match=1
	_mg_seen=""
	# The parser permits only uppercase group tokens and whitespace.
	for _mg_tag in $_mg_tags; do
		if ! valid_group "$_mg_tag"; then
			printf 'ERROR: unknown GROUP metadata %s: %s\n' "$_mg_tag" "$1" >&2
			return 2
		fi
		case " $_mg_seen " in
			*" $_mg_tag "*)
				printf 'ERROR: duplicate GROUP metadata %s: %s\n' "$_mg_tag" "$1" >&2
				return 2 ;;
		esac
		_mg_seen="${_mg_seen:+$_mg_seen }$_mg_tag"
		case " $REQUESTED_GROUPS " in
			*" $_mg_tag "*) _mg_match=0 ;;
		esac
	done
	return "$_mg_match"
}

# Keep the historical exclusions identical for all inventory operations.
maintained_test() {
	[ -f "$1" ] || return 1
	case "${1##*/}" in
		update_r1a_controller_test.sh|rc3_manager_publication_barrier_contract_test.sh) return 1 ;;
	esac
	return 0
}

run_node_test() {
	NODE_COUNT=$((NODE_COUNT + 1))
	printf '%s\n' "== $1 =="
	node "$1"
	_test_rc=$?
	if [ "$_test_rc" -ne 0 ]; then
		printf 'FAIL: %s (exit %s)\n' "$1" "$_test_rc" >&2
		record_failure "${1##*/} (exit $_test_rc)"
	fi
}

if [ "$CHECK_METADATA" -eq 1 ]; then
	_metadata_tests=0
	_metadata_errors=0
	for _test_path in "$TEST_DIR"/*_test.sh "$TEST_DIR"/*_test.mjs; do
		maintained_test "$_test_path" || continue
		_metadata_tests=$((_metadata_tests + 1))
		match_group "$_test_path"
		case "$?" in
			0|1) ;;
			*) _metadata_errors=$((_metadata_errors + 1)) ;;
		esac
	done
	if [ "$_metadata_tests" -eq 0 ]; then
		printf '%s\n' 'ERROR: maintained test inventory is empty' >&2
		_metadata_errors=1
	fi
	printf 'LOCAL_TEST_METADATA_SUMMARY tests=%s errors=%s\n' "$_metadata_tests" "$_metadata_errors"
	[ "$_metadata_errors" -eq 0 ] || exit 2
	exit 0
fi

if [ -n "$REQUESTED_GROUPS" ]; then
	# Preflight the entire maintained inventory before executing any test.
	# Positional parameters hold the selected paths without a temporary list.
	_metadata_errors=0
	_need_node=0
	for _test_path in "$TEST_DIR"/*_test.sh "$TEST_DIR"/*_test.mjs; do
		maintained_test "$_test_path" || continue
		match_group "$_test_path"
		case "$?" in
			0)
				set -- "$@" "$_test_path"
				case "$_test_path" in *_test.mjs) _need_node=1 ;; esac
				;;
			1) SKIPS=$((SKIPS + 1)) ;;
			*) _metadata_errors=$((_metadata_errors + 1)) ;;
		esac
	done
	if [ "$_metadata_errors" -ne 0 ]; then
		printf 'ERROR: filtered gate refused; invalid metadata in %s maintained tests\n' "$_metadata_errors" >&2
		exit 2
	fi
	if [ "$#" -eq 0 ]; then
		printf 'ERROR: no maintained tests match groups: %s\n' "$REQUESTED_GROUPS" >&2
		exit 2
	fi
	if [ "$_need_node" -eq 1 ] && ! type node >/dev/null 2>&1; then
		printf '%s\n' 'ERROR: Node.js is required for selected tests' >&2
		exit 2
	fi
	printf 'SELECTED_GROUPS=%s tests=%s\n' "$REQUESTED_GROUPS" "$#"
	for _test_path do
		case "$_test_path" in
			*_test.sh) SHELL_COUNT=$((SHELL_COUNT + 1)); run_test "$_test_path" ;;
			*_test.mjs) run_node_test "$_test_path" ;;
		esac
	done
	printf 'LOCAL_TEST_GROUP_SUMMARY groups="%s" shell=%s node=%s failures=%s skips=%s\n' \
		"$REQUESTED_GROUPS" "$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS"
	print_failed_tests
	[ "$FAILURES" -eq 0 ]
	exit "$?"
fi

for _test_path in "$TEST_DIR"/*_test.sh; do
	maintained_test "$_test_path" || continue
	SHELL_COUNT=$((SHELL_COUNT + 1))
	run_test "$_test_path"
done
if type node >/dev/null 2>&1; then
	for _test_path in "$TEST_DIR"/*_test.mjs; do
		[ -f "$_test_path" ] || continue
		run_node_test "$_test_path"
	done
else
	printf '%s\n' 'FAIL: Node.js is required for the complete local gate' >&2
	record_failure 'Node.js missing (required for complete local gate)'
fi

printf 'LOCAL_TEST_SUMMARY shell=%s node=%s failures=%s skips=%s\n' \
	"$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS"
print_failed_tests
[ "$FAILURES" -eq 0 ]

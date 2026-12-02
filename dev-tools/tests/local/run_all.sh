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
GATE_TMP=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-local-gate.XXXXXX") || exit 1
trap 'rm -rf "$GATE_TMP"' EXIT
trap 'exit 1' HUP INT TERM
R3C_FIXTURE=

run_fixture() {
	printf '%s\n' "+ sh $*"
	sh "$@" >"$GATE_TMP/fixture.log" 2>&1
	_fixture_rc=$?
	cat "$GATE_TMP/fixture.log"
	[ "$_fixture_rc" -eq 0 ] || return "$_fixture_rc"
	_fixture_line=$(sed -n 's/^R3A_FIXTURE_RETAINED=//p' "$GATE_TMP/fixture.log")
	IFS=' ' read -r FIXTURE_ROOT FIXTURE_LOCKS _fixture_extra <<EOF
$_fixture_line
EOF
	case "$FIXTURE_ROOT:$FIXTURE_LOCKS:$_fixture_extra" in
		/tmp/mervlan_standalone_fixture.b0.*:/tmp/mervlan_tmp/selftest.mervlan-b0.*:) ;;
		*) return 1 ;;
	esac
	[ -d "$FIXTURE_ROOT" ] && [ -d "$FIXTURE_LOCKS" ]
}

run_shell_cases() {
	case "${1##*/}" in
		update_m3_activation_cold_recovery_test.sh)
			for _engine in dash busybox; do
				M3_PUBLIC_COLD_RECOVERY=1 run_fixture "$TEST_DIR/update_m3_r3a_target_assembly_test.sh" "$_engine" present activation || return
				# The live-rollback part of the producer has already retired
				# its own transaction. Both cold cases consume snapshots.
				cp -a "$FIXTURE_ROOT/r3b-independent" "$FIXTURE_ROOT/r3b-between" &&
				cp -a "$FIXTURE_LOCKS/r3b-controller" "$FIXTURE_LOCKS/r3b-between" &&
				sed -i "s|^tmp_base=$FIXTURE_ROOT/r3b-independent/|tmp_base=$FIXTURE_ROOT/r3b-between/|" "$FIXTURE_ROOT/r3b-between/state/update.journal" || return
				sh "$1" "$_engine" "$FIXTURE_ROOT/r3b-between" "$FIXTURE_LOCKS/r3b-between" between || return
				sh "$1" "$_engine" "$FIXTURE_ROOT/r3b-independent" "$FIXTURE_LOCKS/r3b-controller" installed || return
			done ;;
		update_m3_baseline_test.sh)
			sh "$1" || return
			_baseline_test=$1
			for _engine in dash busybox; do
				[ "$_engine" = dash ] && set -- dash "$_baseline_test" || set -- busybox ash "$_baseline_test"
				"$@" migration-update &&
					"$@" migration-repair &&
					"$@" interrupted-preparation independent finalize &&
					"$@" teardown-ok independent finalize-interrupt || return
			done ;;
		update_m3_activation_fault_test.sh|update_m3_p2_authority_test.sh)
			sh "$1" dash && sh "$1" busybox ;;
		update_m3_r2c_hold_clear_test.sh|update_m3_target_fleet_contract_test.sh)
			dash "$1" && busybox ash "$1" ;;
		update_m3_r3a_target_assembly_test.sh)
			sh "$1" dash present qualification && sh "$1" busybox absent qualification ;;
		update_m3_r3c_admission_test.sh)
			for _engine in dash busybox; do
				for _mode in all lean readiness; do
					sh "$1" "$_engine" "$_mode" || return
				done
				M3_R3C_STALE_REPLAY_ONLY=1 sh "$1" "$_engine" all || return
			done ;;
		update_m3_r3c_runtime_test.sh)
			_runtime_status=0
			M3_R3C_FAILURE_SCENARIO=none sh "$1" dash present activation || _runtime_status=1
			if M3_R3C_FAILURE_SCENARIO=none run_fixture "$1" busybox absent activation; then
				R3C_FIXTURE=$FIXTURE_ROOT
			else
				_runtime_status=1
			fi
			M3_R3C_FAILURE_SCENARIO=preflight sh "$1" dash present activation || _runtime_status=1
			M3_R3C_FAILURE_SCENARIO=verify sh "$1" busybox absent activation || _runtime_status=1
			return "$_runtime_status" ;;
		update_m3_r3c_recovery_exclusion_test.sh)
			[ -n "$R3C_FIXTURE" ] || {
				printf '%s\n' 'Recovery exclusion requires the successful BusyBox target-runtime fixture' >&2
				return 1
			}
			dash "$1" "$R3C_FIXTURE" && busybox ash "$1" "$R3C_FIXTURE" ;;
		*) sh "$1" ;;
	esac
}

run_test() {
	_test_path=$1
	printf '%s\n' "== $_test_path =="
	run_shell_cases "$_test_path"
	_test_rc=$?
	case "${_test_path##*/}:$_test_rc" in
		update_m3_repeatable_target_test.sh:77)
			SKIPS=$((SKIPS + 1))
			printf 'INCONCLUSIVE: %s (exit 77)\n' "$_test_path"
			return 0 ;;
	esac
	[ "$_test_rc" -eq 0 ] && return 0
	printf 'FAIL: %s (exit %s)\n' "$_test_path" "$_test_rc" >&2
	FAILURES=$((FAILURES + 1))
	return 0
}

for _test_path in "$TEST_DIR"/*_test.sh; do
	[ -f "$_test_path" ] || continue
	case "${_test_path##*/}" in
		update_m3_r3c_recovery_exclusion_test.sh) continue ;; # Requires the runtime producer.
	esac
	SHELL_COUNT=$((SHELL_COUNT + 1))
	run_test "$_test_path"
done
if [ -f "$TEST_DIR/update_m3_r3c_recovery_exclusion_test.sh" ]; then
	SHELL_COUNT=$((SHELL_COUNT + 1))
	run_test "$TEST_DIR/update_m3_r3c_recovery_exclusion_test.sh"
fi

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

#!/bin/sh
# GROUP=REPAIR UPDATE RECOVERY
# COLLISION=0
# PRIORITY=3
set -eu
if [ -n "${MERVLAN_TEST_TMPDIR:-}" ]; then export TMPDIR="$MERVLAN_TEST_TMPDIR"; fi
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)
# Retain the candidate success and rollback checks. The native M3 fixture
# can still invoke the historical Update parent from its reference checkout.
MERV_TEST_CANDIDATE_ONLY=1 MERV_TEST_PARENT_ONLY=0 \
MERV_TEST_ENGINE="$ROOT/dev-tools/experiments/rc3-lean-repair-luna/candidates/update_mervlan_repair_RC3_coordinated.sh" \
	python3 "$ROOT/dev-tools/experiments/rc3-lean-repair-luna/tests/test_coordinated_candidate.py"

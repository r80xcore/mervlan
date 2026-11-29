#!/bin/sh
# Focused local gate for standalone Repair and its private verifier imports.
# Ordinary Update selectors are covered by update_r1a_controller_test.sh.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
REPAIR="$ROOT/functions/update_mervlan_repair.sh"
MANIFEST="$ROOT/functions/update_mervlan_repair.manifest"
FOCUSED="$ROOT/dev-tools/experiments/rc3-lean-repair-luna/tests/test_standalone_persistent_repair.py"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[ "$(sha256sum "$MANIFEST" | awk '{print $1}')" = \
  3475336656abe00c73d86526f7a385ff7b7328abd9c2a4d3b58f008e40d30c15 ] &&
  [ "$(awk 'NR > 2 && NF == 2 { n++ } END { print n+0 }' "$MANIFEST")" -eq 58 ] ||
  fail 'Repair manifest must retain the trusted 58-entry contract'

check_repair_imports() {
  # Allow precisely the checked loop in update_child_verify. Delegation
  # tests exercise the digest values, parent authority and private handoff.
  LC_ALL=C awk '
    function next_line(    line) {
      if (getline line != 1) exit 1
      sub(/^[[:space:]]+/, "", line)
      return line
    }
    function expect(wanted) {
      if (next_line() != wanted) exit 1
    }
    function expect_pin(name, suffix,    row, digest) {
      row = next_line()
      if (index(row, name ":") != 1) exit 1
      digest = substr(row, length(name) + 2, 64)
      if (length(digest) != 64 || digest !~ /^[0-9a-f]+$/ || row != name ":" digest suffix) exit 1
    }
    /^update_child_verify\(\) \{$/ { verifier = 1 }
    /^}$/ { verifier = 0 }
    {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (line ~ /^#/) next
      if (verifier && line == "for pair in \\") {
        if (++blocks != 1) exit 1
        expect_pin("lib_identity.sh", " \\")
        expect_pin("lib_owner_lock.sh", " \\")
        expect_pin("lib_update_state.sh", "; do")
        expect("file=$controller/parent/settings/${pair%%:*}")
        expect("[ \"$(sha256_file \"$file\")\" = \"${pair#*:}\" ] || return 1")
        expect("done")
        expect("for file in lib_identity.sh lib_owner_lock.sh lib_update_state.sh; do")
        expect(". \"$controller/parent/settings/$file\" || return 1")
        expect("done")
        next
      }
      if (line ~ /(^|[;&|(){}])[[:space:]]*((if|then|do|else|elif|!|command|builtin)[[:space:]]+)*(\.|source)([[:space:]]|$)/) exit 1
    }
    END { if (blocks != 1) exit 1 }
  ' "$1"
}

check_repair_imports "$REPAIR" || fail 'unexpected or unverified Repair source import'
# Counterexamples are passed as text to the checker and never executed.
if { cat "$REPAIR"; printf '%s\n' 'if :; then . "$MERV_BASE/settings/var_settings.sh"; fi'; } |
  check_repair_imports -; then
  fail 'import checker allowed an installed library on the standalone path'
fi
if sed 's|\. "$controller/parent/settings/\$file"|. "$controller/parent/settings/extra.sh"|' "$REPAIR" |
  check_repair_imports -; then
  fail 'import checker allowed an unpinned verifier library'
fi
pass 'standalone imports refused and only the digest-checked private verifier imports allowed'

grep -Fq 'READY_FILE="$TXN_DIR/READY"' "$REPAIR" || fail 'persistent backup readiness marker missing'
grep -Fq 'recover) recover_main "$@"; return $? ;;' "$REPAIR" || fail 'independent recovery entrypoint missing'
grep -Fq 'journal_append state=committed' "$REPAIR" || fail 'durable transaction journal missing'
pass 'standalone Repair retains the approved cohort, persistent recovery and durable completion'

python3 "$FOCUSED"

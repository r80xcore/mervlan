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
  # Allow only the ordered verification and import block in update_child_verify.
  # Delegation tests exercise the digest values, parent authority and private handoff.
  LC_ALL=C awk '
    function next_line(    line) {
      if (getline line != 1) exit 1
      sub(/^[[:space:]]+/, "", line)
      return line
    }
    function expect(wanted) {
      if (next_line() != wanted) exit 1
    }
    /^update_child_verify\(\) \{$/ { verifier = 1 }
    /^}$/ { verifier = 0 }
    {
      line = $0
      sub(/^[[:space:]]+/, "", line)
      if (line ~ /^#/) next
      if (verifier && line == "update_child_authority_valid &&") {
        if (++blocks != 1) exit 1
        expect("[ -z \"${LIB_IDENTITY_LOADED+x}${LIB_OWNER_LOCK_LOADED+x}${LIB_UPDATE_STATE_LOADED+x}\" ] || return 1")
        expect("[ \"$(sha256_file \"$controller/parent/settings/lib_identity.sh\")\" = \"$identity\" ] &&")
        expect("[ \"$(sha256_file \"$controller/parent/settings/lib_owner_lock.sh\")\" = \"$owner\" ] &&")
        expect("[ \"$(sha256_file \"$controller/parent/settings/lib_update_state.sh\")\" = \"$reader\" ] || return 1")
        expect("for file in lib_identity.sh lib_owner_lock.sh lib_update_state.sh; do")
        expect(". \"$controller/parent/settings/$file\" || return 1")
        expect("done")
        expect("update_child_authority_valid &&")
        expect("merv_update_quiesce_active && merv_update_journal_active &&")
        expect("[ \"$(sed -n \047s/^run_id=//p\047 \"$MERV_UPDATE_QUIESCE_FILE\")\" = \"$du_run\" ] || return 1")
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
pass 'import checker rejected an installed library on the standalone path'

reject_import_variant() {
  variant=$(LC_ALL=C awk -v original="$2" -v replacement="$3" '
    { source = source "\n" $0 }
    END {
      source = source "\n"
      original = "\n" original "\n"
      start = index(source, original)
      if (!start || index(substr(source, start + length(original) - 1), original)) exit 1
      printf "%s%s%s", substr(source, 2, start - 1), replacement, substr(source, start + length(original) - 1)
    }
  ' "$REPAIR") || fail "could not apply exactly one source edit for $1"
  [ "$2" != "$3" ] || fail "source edit did not change $1"
  if printf '%s\n' "$variant" | check_repair_imports -; then
    fail "import checker allowed $1"
  fi
  pass "import checker rejected $1"
}

authority='  update_child_authority_valid &&'
guard='  [ -z "${LIB_IDENTITY_LOADED+x}${LIB_OWNER_LOCK_LOADED+x}${LIB_UPDATE_STATE_LOADED+x}" ] || return 1'
reader_digest='  [ "$(sha256_file "$controller/parent/settings/lib_update_state.sh")" = "$reader" ] || return 1'
active='  merv_update_quiesce_active && merv_update_journal_active &&'
reject_import_variant 'missing pre-import authority validation' "$authority
$guard" "$guard"
reject_import_variant 'missing inherited-loaded guard' "$guard" '  : || return 1'
reject_import_variant 'incorrectly bound reader digest' "$reader_digest" \
  '  [ "$(sha256_file "$controller/parent/settings/lib_update_state.sh")" = "$owner" ] || return 1'
reject_import_variant 'import before all reader digest checks' "$reader_digest" \
  '  . "$controller/parent/settings/lib_identity.sh" || return 1
'"$reader_digest"
reject_import_variant 'an unverified verifier library' '    . "$controller/parent/settings/$file" || return 1' \
  '    . "$controller/parent/settings/extra.sh" || return 1'
reject_import_variant 'missing post-import authority validation' "$authority
$active" "$active"
pass 'standalone imports refused and only the digest-checked private verifier imports allowed'

grep -Fq 'READY_FILE="$TXN_DIR/READY"' "$REPAIR" || fail 'persistent backup readiness marker missing'
grep -Fq 'recover) recover_main "$@"; return $? ;;' "$REPAIR" || fail 'independent recovery entrypoint missing'
grep -Fq 'journal_append state=committed' "$REPAIR" || fail 'durable transaction journal missing'
pass 'standalone Repair retains the approved cohort, persistent recovery and durable completion'

python3 "$FOCUSED"

#!/bin/sh
# GROUP=SETTINGS CORE
# COLLISION=0
# Local JSON publisher regression contract. Uses jq as an independent reader.
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$repo/settings/lib_json.sh"

root=$(mktemp -d /tmp/merv-json-r2a.XXXXXX)
trap 'rm -rf "$root"' 0
trap 'exit 1' HUP INT TERM
file="$root/settings.json"
original="$root/original"
mode_of() { stat -c '%a:%u:%g' "$1"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
unchanged() {
    cmp -s "$file" "$original" || fail 'original bytes changed after failure'
}
reject() {
    if "$@"; then fail "unexpected success from $1"; fi
}
check() { jq -e "$@" "$file" >/dev/null || fail "JSON assertion: $*"; }

# Cover scalar and multiline array replacement, compact objects, distinct
# repeated section names, and insertion after a non-string final member.
cat > "$file" <<'JSON'
{
  "number": -1.5e+2,
  "numeric_only_at_end": 17,
  "flat": "old\" value",
  "list": [
    "closing ]",
    {"untouched": true}
  ],
  "nested": {"S": {"B": {"k": "unrelated"}}, "NODE1": {"enabled": true}},
  "Nodes": {"NODE1": "old"},
  "S": {"B": {"k": 31, "more": [4, {"brace": "{ } ]"}]}, "empty": {}},
  "unrelated": {"values": [true, false, null], "escapes": "\u00e5"},
  "end": 99
}
JSON
cp "$file" "$original"
chmod 600 "$file"
original_mode=$(mode_of "$file")
special='amp& slash/ at@ backslash\n quote" { [ ] } å'
special_lines=$(printf '%s\tline\r\nnext' "$special")
json_set_flag flat "$special" "$file"
json_set_flag number 20 "$file"
json_set_flag NODE1 "changed" "$file"
json_set_flag new "inserted" "$file"
json_set_array list 'a& b@ c\n d" *' "$file"
json_set_array new_list 'eth0 eth1' "$file"
json_set_array empty_list '' "$file"
json_set_section_value S text "$special_lines" "$file"
json_set_section2_value S B k "$special" "$file"
json_set_section2_value S B insert 'yes' "$file"
json_set_section2_value S empty first 'one' "$file"

check --arg special "$special" --arg lines "$special_lines" --slurpfile before "$original" '
    .flat == $special and .number == "20" and .new == "inserted" and
    .list == ["a&", "b@", "c\\n", "d\"", "*"] and .new_list == ["eth0", "eth1"] and .empty_list == [] and
    .Nodes.NODE1 == "changed" and .S.text == $lines and .S.B.k == $special and
    .S.B.insert == "yes" and .S.empty.first == "one" and
    .nested == $before[0].nested and .unrelated == $before[0].unrelated and
    .S.B.more == $before[0].S.B.more and .numeric_only_at_end == 17 and .end == 99'
[ "$(mode_of "$file")" = "$original_mode" ] || fail '0600 or ownership changed'
inode=$(stat -c %i "$file")
json_set_flag flat "$special" "$file"
[ "$(stat -c %i "$file")" = "$inode" ] || fail 'unchanged value was republished'

# Strict status and argument checks still apply and setters share publication.
json_set_flag_strict flat "$special" "$file"
json_set_section_value_ext S text "$special" "$file"
json_set_section2_value_ext S B k 'extended' "$file"
check --arg special "$special" '.flat == $special and .S.text == $special and .S.B.k == "extended"'
cp "$file" "$original"
rc=0
json_set_section_value_ext S absent x "$file" || rc=$?
[ "$rc" -eq 1 ] || fail 'extended missing key status'
rc=0
json_set_flag_ext 'invalid key' x "$file" || rc=$?
[ "$rc" -eq 2 ] || fail 'extended invalid argument status'
reject json_set_flag_ext flat "$special_lines" "$file"
reject json_set_section_value missing k v "$file"
reject json_set_section2_value S absent k v "$file"
unchanged

# A Hardware block copied between different member positions must leave
# valid input for the next settings edit and preserve its literal escapes.
hw="$root/hardware.json"
printf '%s\n' '{' '  "Hardware": {' '    "MODEL": "node\\name"' '  }' '}' > "$hw"
printf '%s\n' '{' '  "Hardware": {' '    "MODEL": "main"' '  } ,' '  "keep": 42' '}' > "$file"
json_replace_hardware_section "$hw" "$file"
json_set_flag after x "$file"
check '. == {"Hardware":{"MODEL":"node\\name"},"keep":42,"after":"x"}'
cp "$file" "$hw"
printf '%s\n' '{' '  "keep": 42,' '  "Hardware": {' '    "MODEL": "main"' '  }' '}' > "$file"
json_replace_hardware_section "$hw" "$file"
json_set_flag after x "$file"
check '. == {"Hardware":{"MODEL":"node\\name"},"keep":42,"after":"x"}'

# Defaults are staged with the first update or published alone when requested.
file="$root/init/new.json"
reject ensure_json_store "$file" '{"bad":'
[ ! -e "$file" ] || fail 'invalid defaults created a file'
reject json_set_flag new x "$file" '{"bad":1,}'
[ ! -e "$file" ] || fail 'invalid setter defaults created a file'
ensure_json_store "$file" '{"seed":[8],"number":55}'
check '.seed == [8] and .number == 55'
: > "$file"
chmod 644 "$file"
original_mode=$(mode_of "$file")
reject ensure_json_store "$file" '{"bad":1}{"extra":2}'
[ ! -s "$file" ] || fail 'invalid defaults replaced empty file'
json_set_flag inserted x "$file" '{"seed":[8],"number":55}'
check '.inserted == "x" and .seed == [8] and .number == 55'
[ "$(mode_of "$file")" = "$original_mode" ] || fail '0644 or ownership changed'
json_set_flag_ext inserted y "$file"
check '.inserted == "y" and .seed == [8] and .number == 55'
[ "$(mode_of "$file")" = "$original_mode" ] || fail 'extended writer changed 0644 or ownership'
rm "$file"
ensure_json_store "$file"
check '. == {}'

# A complete JSON prefix alone is insufficient. Neither parse failures nor
# failed input/output operations may reach the destination or leave scratch.
for invalid in '{"k":"old","truncated":[' '{"k":"old","bad":"\q"}' '{"k":"old"} []'; do
    printf '%s' "$invalid" > "$file"
    cp "$file" "$original"
    reject json_set_flag k new "$file"
    unchanged
done
printf '{"k":"old"}\000\n' > "$file"
cp "$file" "$original"
reject json_validate_file "$file"
reject json_set_flag k new "$file"
unchanged

printf '%s' '{"k":"old"}' > "$file"
cp "$file" "$original"
(
    tr() { printf '%s' '{"k":"old"}'; return 1; }
    reject json_set_flag k new "$file"
)
(
    awk() { printf '%s' '{"k":"partial"'; }
    reject json_set_flag k new "$file" 2>/dev/null
)
(
    printf() {
        if [ "$1" = '%s' ]; then
            command printf '%s' '{"k":'
            return 1
        fi
        command printf "$@"
    }
    reject json_set_flag k new "$file"
)
chmod 640 "$file"
(
    chmod() { return 1; }
    reject json_set_flag k new "$file"
)
(
    mv() { return 1; }
    reject json_set_flag k new "$file"
)
unchanged
json_set_flag k new "$file"
check '.k == "new"'
printf '%s' '{"k\u0065y":1,"\u00e5":2,"\uD83D\uDE00":3}' > "$file"
json_set_flag key x "$file"
json_set_flag å y "$file"
json_set_flag 😀 z "$file"
check '. == {"key":"x","å":"y","😀":"z"}'
# Count raw aliases too, since jq collapses duplicate object keys.
[ "$(tr -cd ':' < "$file")" = ':::' ] || fail 'escaped key alias was duplicated'

printf '%s' '{"root":"old","S":{"root":"unrelated","ambiguous":"first"},"T":{"ambiguous":"second"}}' > "$file"
json_set_flag root new "$file"
check '.root == "new" and .S.root == "unrelated"'
cp "$file" "$original"
reject json_set_flag ambiguous x "$file"
unchanged

ln -s init/new.json "$root/link"
ln -s missing.json "$root/dangling"
cp "$file" "$original"
reject json_set_flag k change "$root/link"
reject ensure_json_store "$root/link"
reject json_set_array k x "$root/dangling"
reject ensure_json_store "$root/dangling"
[ -L "$root/link" ] && [ -L "$root/dangling" ] && [ ! -e "$root/missing.json" ] || fail 'symlink changed'
unchanged

# A concurrent reservation (including a stale PID name) belongs to its owner.
mkdir "$root/init/.json.$$.0"
json_set_flag k again "$file"
[ -d "$root/init/.json.$$.0" ] || fail 'existing reservation was removed'
rmdir "$root/init/.json.$$.0"

# Full reservation exhaustion (0..9 occupied) must fail without removing any
# pre-existing colliding directories.
i=0
while [ "$i" -lt 10 ]; do
    mkdir "$root/init/.json.$$.$i"
    printf 'keep-%s\n' "$i" > "$root/init/.json.$$.$i/marker"
    i=$((i + 1))
done
cp "$file" "$original"
reject json_set_flag k exhausted "$file"
unchanged
i=0
while [ "$i" -lt 10 ]; do
    [ -f "$root/init/.json.$$.$i/marker" ] || fail "colliding reservation $i was removed"
    rm -rf "$root/init/.json.$$.$i"
    i=$((i + 1))
done

# Caller global and function-local `work` (and `_json_cleanup_work`) sentinel
# directories must remain intact across success, no-op, malformed-input, and
# write/permission/rename failures, while private `.json.*` dirs are cleaned.
# Note: modern host Dash and BusyBox ash 1.37.0 do not reproduce the BusyBox
# 1.25.1 local-unwinding-before-EXIT-trap defect; native XT8 qualification is
# still required for that scoping behavior.
sentinel_g="$root/sentinel-global"
sentinel_l="$root/sentinel-local"
sentinel_c="$root/sentinel-cleanup-var"
mkdir -p "$sentinel_g" "$sentinel_l" "$sentinel_c"
printf 'keep-global\n' > "$sentinel_g/keep"
printf 'keep-local\n' > "$sentinel_l/keep"
printf 'keep-cleanup\n' > "$sentinel_c/keep"

work="$sentinel_g"
_json_cleanup_work="$sentinel_c"
printf '%s\n' '{"k":"start"}' > "$file"
chmod 640 "$file"
json_set_flag k updated "$file"
check '.k == "updated"'
[ "$work" = "$sentinel_g" ] && [ -f "$sentinel_g/keep" ] || fail 'caller global work sentinel lost after success'
[ "$_json_cleanup_work" = "$sentinel_c" ] && [ -f "$sentinel_c/keep" ] || fail 'caller cleanup-var sentinel lost after success'
[ -z "$(find "$root" -name '.json.*')" ] || fail 'private dir remained after global-work success'

# No-op with caller global work set
json_set_flag k updated "$file"
[ -f "$sentinel_g/keep" ] || fail 'caller global work sentinel lost after no-op'

# Malformed input with caller global work set
cp "$file" "$original"
printf '%s' '{"k":' > "$file"
reject json_set_flag k bad "$file"
[ -f "$sentinel_g/keep" ] || fail 'caller global work sentinel lost after malformed input'
cp "$original" "$file"

# Write, chmod, and mv failures with caller global work set
(
    printf() {
        if [ "$1" = '%s' ]; then return 1; fi
        command printf "$@"
    }
    reject json_set_flag k fail_write "$file"
)
(
    chmod() { return 1; }
    reject json_set_flag k fail_chmod "$file"
)
(
    mv() { return 1; }
    reject json_set_flag k fail_mv "$file"
)
unchanged
[ -f "$sentinel_g/keep" ] || fail 'caller global work sentinel lost after failure'
[ -z "$(find "$root" -name '.json.*')" ] || fail 'private dir remained after failure'

# Caller function-local `work` sentinel preservation
run_with_local_work() {
    local work="$sentinel_l"
    local _json_cleanup_work="$sentinel_c"
    json_set_flag k from_local "$file"
    [ "$work" = "$sentinel_l" ] && [ -f "$sentinel_l/keep" ] || fail 'caller local work sentinel lost after success'
    [ "$_json_cleanup_work" = "$sentinel_c" ] && [ -f "$sentinel_c/keep" ] || fail 'caller local cleanup-var sentinel lost'
    (
        mv() { return 1; }
        reject json_set_flag k from_local_fail "$file"
    )
    [ "$work" = "$sentinel_l" ] && [ -f "$sentinel_l/keep" ] || fail 'caller local work sentinel lost after failure'
}
run_with_local_work
check '.k == "from_local"'
[ -f "$sentinel_g/keep" ] && [ -f "$sentinel_l/keep" ] && [ -f "$sentinel_c/keep" ] || fail 'sentinel lost after local-work helper'
unset work _json_cleanup_work

# Paths with spaces, apostrophes, dollar signs, and shell metacharacters must
# be handled literally without executing syntax and must clean up `.json.*`.
pwn_marker="$root/pwned"
meta_dir="$root/dir with 'quote' \$HOME \$(touch $pwn_marker); semi"
meta_file="$meta_dir/sub 'file' \$x.json"
mkdir -p "$meta_dir"
printf '%s\n' '{"k":"before"}' > "$meta_file"
chmod 600 "$meta_file"
meta_mode=$(mode_of "$meta_file")
json_set_flag k "after" "$meta_file"
[ ! -e "$pwn_marker" ] || fail 'shell metacharacter in path was executed'
jq -e '.k == "after"' "$meta_file" >/dev/null || fail 'metacharacter path update failed'
[ "$(mode_of "$meta_file")" = "$meta_mode" ] || fail 'metacharacter path mode changed'
[ -z "$(find "$meta_dir" -name '.json.*')" ] || fail 'private dir remained in metacharacter path'
(
    mv() { return 1; }
    reject json_set_flag k "fail_meta" "$meta_file"
)
[ ! -e "$pwn_marker" ] || fail 'shell metacharacter in path was executed on failure'
jq -e '.k == "after"' "$meta_file" >/dev/null || fail 'metacharacter path changed on failure'
[ -z "$(find "$meta_dir" -name '.json.*')" ] || fail 'private dir remained in metacharacter path after failure'

# R3: verify EXIT trap binds the exact literal private directory path with no
# deferred variable references, survives mutating all cleanup variables before
# exit, and preserves nested function-local and colliding scratch variables on
# both relative and absolute target paths.
trap_log="$root/trap.log"
sentinel_n1="$root/sentinel-nested-outer"
sentinel_n2="$root/sentinel-nested-inner"
sentinel_q="$root/sentinel-quoted"
sentinel_r="$root/sentinel-rest"
mkdir -p "$sentinel_n1" "$sentinel_n2" "$sentinel_q" "$sentinel_r"
printf 'outer\n' > "$sentinel_n1/keep"
printf 'inner\n' > "$sentinel_n2/keep"
printf 'quoted\n' > "$sentinel_q/keep"
printf 'rest\n' > "$sentinel_r/keep"

# Structural + runtime assertion: inspect the live EXIT trap inside mv() and
# clobber every candidate cleanup variable to point at disposable sentinels
# before the subshell exits.
(
    work="$sentinel_g"
    cleanup_quoted="'$sentinel_q'"
    cleanup_rest="$sentinel_r"
    _json_cleanup_work="$sentinel_c"
    mv() {
        trap > "$trap_log"
        # Simulate BusyBox 1.25.1 unwinding / clobbering every variable name
        work="$sentinel_g"
        cleanup_quoted="'$sentinel_q'"
        cleanup_rest="$sentinel_r"
        _json_cleanup_work="$sentinel_c"
        command mv "$@"
    }
    json_set_flag k "trap_checked" "$file"
)
check '.k == "trap_checked"'
grep -Eq 'rm -rf -- .*\.json\.[0-9]+\.[0-9]+' "$trap_log" || fail 'EXIT trap did not bind literal private .json dir'
! grep -Eq '\$(work|cleanup_quoted|cleanup_rest|_json_cleanup_work|\{)' "$trap_log" || fail 'EXIT trap still contains deferred variable reference'
[ -f "$sentinel_g/keep" ] && [ -f "$sentinel_q/keep" ] && [ -f "$sentinel_r/keep" ] && [ -f "$sentinel_c/keep" ] || fail 'clobbered cleanup variable sentinel deleted'
[ -z "$(find "$root" -name '.json.*')" ] || fail 'private dir remained after trap inspection'

# Nested function-local + colliding scratch variables on relative and absolute paths
r3_rel_dir="$root/r3-rel"
mkdir -p "$r3_rel_dir"
printf '%s\n' '{"k":"rel0"}' > "$r3_rel_dir/rel.json"
printf '%s\n' '{"k":"abs0"}' > "$r3_rel_dir/abs.json"

run_nested_inner() {
    local work="$sentinel_n2"
    local cleanup_quoted="'$sentinel_q'"
    local cleanup_rest="$sentinel_r"
    local _json_cleanup_work="$sentinel_c"
    # Relative target (success and injected mv failure)
    (
        cd "$r3_rel_dir"
        json_set_flag k "rel1" "rel.json"
        (
            mv() { return 1; }
            reject json_set_flag k "rel_fail" "rel.json"
        )
    )
    # Absolute target (success and injected mv failure)
    json_set_flag k "abs1" "$r3_rel_dir/abs.json"
    (
        mv() { return 1; }
        reject json_set_flag k "abs_fail" "$r3_rel_dir/abs.json"
    )
    [ "$work" = "$sentinel_n2" ] && [ "$cleanup_quoted" = "'$sentinel_q'" ] && [ "$cleanup_rest" = "$sentinel_r" ] || fail 'inner local vars changed'
}

run_nested_outer() {
    local work="$sentinel_n1"
    local cleanup_quoted="'$sentinel_q'"
    local cleanup_rest="$sentinel_r"
    local _json_cleanup_work="$sentinel_c"
    run_nested_inner
    [ "$work" = "$sentinel_n1" ] && [ "$cleanup_quoted" = "'$sentinel_q'" ] && [ "$cleanup_rest" = "$sentinel_r" ] || fail 'outer local vars changed'
}

work="$sentinel_g"
cleanup_quoted="'$sentinel_q'"
cleanup_rest="$sentinel_r"
_json_cleanup_work="$sentinel_c"
run_nested_outer
jq -e '.k == "rel1"' "$r3_rel_dir/rel.json" >/dev/null || fail 'nested relative target update failed'
jq -e '.k == "abs1"' "$r3_rel_dir/abs.json" >/dev/null || fail 'nested absolute target update failed'
[ "$work" = "$sentinel_g" ] && [ "$cleanup_quoted" = "'$sentinel_q'" ] && [ "$cleanup_rest" = "$sentinel_r" ] || fail 'global vars changed'
[ -f "$sentinel_g/keep" ] && [ -f "$sentinel_n1/keep" ] && [ -f "$sentinel_n2/keep" ] && [ -f "$sentinel_q/keep" ] && [ -f "$sentinel_r/keep" ] && [ -f "$sentinel_c/keep" ] || fail 'sentinel deleted during nested-scope test'
[ -z "$(find "$r3_rel_dir" -name '.json.*')" ] || fail 'private dir remained in nested-scope dir'
unset work cleanup_quoted cleanup_rest _json_cleanup_work

[ -z "$(find "$root" -name '.json.*')" ] || fail 'temporary files remain'

printf '%s\n' 'PASS: JSON settings reliability'

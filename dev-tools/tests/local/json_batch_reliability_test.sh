#!/bin/sh
# GROUP=SETTINGS CORE
# COLLISION=0
# Focused regression and differential tests for shared batch JSON updates
# (json_apply_kv_file, json_batch_append, json_apply_batch). Uses jq as an
# independent JSON reader.
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$repo/settings/lib_json.sh"

root=$(mktemp -d /tmp/merv-json-batch.XXXXXX)
trap 'rm -rf "$root"' 0
trap 'exit 1' HUP INT TERM

file="$root/settings.json"
original="$root/original.json"
seq_file="$root/sequential.json"
batch_file="$root/ops.batch"
kv_file="$root/ops.kv"

mode_of() { stat -c '%a:%u:%g' "$1"; }
inode_of() { stat -c '%i' "$1"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
unchanged() {
    cmp -s "$file" "$original" || fail "original bytes changed after failure ($*)"
}
reject() {
    if "$@"; then fail "unexpected success from $*"; fi
}
check() { jq -e "$@" "$file" >/dev/null || fail "JSON assertion: $*"; }

# ---------------------------------------------------------------------------
# 1. Differential parity: sequential setters vs json_apply_batch
#    Covers flat, section, subsection, arrays, empty objects, repeated edits,
#    special/delimiter chars, escaping, and insertion after non-string tail.
# ---------------------------------------------------------------------------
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
cp "$file" "$seq_file"
chmod 600 "$file"
original_mode=$(mode_of "$file")

special='amp& slash/ at@ backslash\n quote" { [ ] } å 😀'
special_lines=$(printf '%s\tline\r\nnext\b\f\\tail' "$special")
# Craft a value that tries to spoof a second batch record via raw newlines/tabs.
spoof_val=$(printf 'safe\nscalar\t\t\tINJECTED\towned\tmore')

# Apply sequentially to seq_file
json_set_flag flat "$special" "$seq_file"
json_set_flag flat "$special" "$seq_file"
json_set_flag number 20 "$seq_file"
json_set_flag NODE1 "mid" "$seq_file"
json_set_flag NODE1 "changed" "$seq_file"
json_set_flag new "first" "$seq_file"
json_set_flag new "inserted" "$seq_file"
json_set_flag spoof "$spoof_val" "$seq_file"
json_set_array list 'a& b@ c\n d" *' "$seq_file"
json_set_array new_list 'eth0 eth1' "$seq_file"
json_set_array empty_list '' "$seq_file"
json_set_section_value S text "$special_lines" "$seq_file"
json_set_section2_value S B k "$special" "$seq_file"
json_set_section2_value S B insert 'yes' "$seq_file"
json_set_section2_value S empty first 'one' "$seq_file"
json_set_section2_value S empty second 'two' "$seq_file"
json_set_section2_value S empty first 'one_updated' "$seq_file"

# Apply the exact same sequence as a single atomic batch to file
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" flat "$special"
json_batch_append "$batch_file" scalar "" "" flat "$special"
json_batch_append "$batch_file" scalar "" "" number "20"
json_batch_append "$batch_file" scalar "" "" NODE1 "mid"
json_batch_append "$batch_file" scalar "" "" NODE1 "changed"
json_batch_append "$batch_file" scalar "" "" new "first"
json_batch_append "$batch_file" scalar "" "" new "inserted"
json_batch_append "$batch_file" scalar "" "" spoof "$spoof_val"
json_batch_append "$batch_file" array "" "" list 'a& b@ c\n d" *'
json_batch_append "$batch_file" array "" "" new_list 'eth0 eth1'
json_batch_append "$batch_file" array "" "" empty_list ''
json_batch_append "$batch_file" scalar S "" text "$special_lines"
json_batch_append "$batch_file" scalar S B k "$special"
json_batch_append "$batch_file" scalar S B insert "yes"
json_batch_append "$batch_file" scalar S empty first "one"
json_batch_append "$batch_file" scalar S empty second "two"
json_batch_append "$batch_file" scalar S empty first "one_updated"

json_apply_batch "$batch_file" "$file"

cmp -s "$file" "$seq_file" || fail 'batch output diverged from sequential setters'
check --arg special "$special" --arg lines "$special_lines" --arg spoof "$spoof_val" --slurpfile before "$original" '
    .flat == $special and .number == "20" and .new == "inserted" and .spoof == $spoof and
    (has("INJECTED") | not) and
    .list == ["a&", "b@", "c\\n", "d\"", "*"] and .new_list == ["eth0", "eth1"] and .empty_list == [] and
    .Nodes.NODE1 == "changed" and .S.text == $lines and .S.B.k == $special and
    .S.B.insert == "yes" and .S.empty.first == "one_updated" and .S.empty.second == "two" and
    .nested == $before[0].nested and .unrelated == $before[0].unrelated and
    .S.B.more == $before[0].S.B.more and .numeric_only_at_end == 17 and .end == 99'
[ "$(mode_of "$file")" = "$original_mode" ] || fail '0600 or ownership changed after batch'

# ---------------------------------------------------------------------------
# 2. All-unchanged batch and restore-to-original batch skip publication
# ---------------------------------------------------------------------------
inode=$(inode_of "$file")
json_apply_batch "$batch_file" "$file"
[ "$(inode_of "$file")" = "$inode" ] || fail 'all-unchanged batch republished file'

: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" NODE1 "temp_override"
json_batch_append "$batch_file" scalar "" "" NODE1 "changed"
json_batch_append "$batch_file" scalar S B insert "temp"
json_batch_append "$batch_file" scalar S B insert "yes"
json_batch_append "$batch_file" array "" "" new_list 'eth9'
json_batch_append "$batch_file" array "" "" new_list 'eth0 eth1'
json_apply_batch "$batch_file" "$file"
[ "$(inode_of "$file")" = "$inode" ] || fail 'restore-to-original batch republished file'

# Empty batch on valid existing file is a no-op (no publication)
: > "$batch_file"
json_apply_batch "$batch_file" "$file"
[ "$(inode_of "$file")" = "$inode" ] || fail 'empty batch republished valid file'

# ---------------------------------------------------------------------------
# 3. Single-parse and single-publication verification
# ---------------------------------------------------------------------------
parse_log="$root/parse.log"
pub_log="$root/pub.log"
: > "$parse_log"
: > "$pub_log"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" number "21"
json_batch_append "$batch_file" scalar "" "" NODE1 "node-one"
json_batch_append "$batch_file" scalar S B k "updated-k"
json_batch_append "$batch_file" array "" "" new_list 'eth2 eth3'
(
    awk() { printf '1\n' >> "$parse_log"; command awk "$@"; }
    mv() { printf '1\n' >> "$pub_log"; command mv "$@"; }
    json_apply_batch "$batch_file" "$file"
)
[ "$(wc -l < "$parse_log" | tr -d '[:space:]')" = "1" ] || fail 'batch invoked awk more than once'
[ "$(wc -l < "$pub_log" | tr -d '[:space:]')" = "1" ] || fail 'batch published more than once'
check '.number == "21" and .Nodes.NODE1 == "node-one" and .S.B.k == "updated-k" and .new_list == ["eth2", "eth3"]'

# ---------------------------------------------------------------------------
# 4. json_apply_kv_file differential parity, tab-handling, and realistic settings
# ---------------------------------------------------------------------------
cp "$repo/settings/settings.json" "$file"
cp "$repo/settings/settings.json" "$seq_file"
chmod 644 "$file"
original_mode=$(mode_of "$file")

# Generate realistic normal-scope scalar keys from settings.json (excluding
# Hardware, Hardware_Override, Limits, and ClientMeta) with 4 changes.
awk '
    function delta(s,    t) { t=s; gsub(/[^{}]/,"",t); return gsub(/\{/,"&",t)-gsub(/\}/,"&",t) }
    BEGIN { depth=0; sec="" }
    {
        line=$0
        if (depth==1 && line ~ /^[[:space:]]*"[^"]+"[[:space:]]*:[[:space:]]*\{/) {
            sec=line; sub(/^[[:space:]]*"/, "", sec); sub(/".*$/, "", sec)
        }
        if (sec != "Hardware" && sec != "Hardware_Override" && sec != "Limits" && sec != "ClientMeta" &&
            line ~ /^[[:space:]]*"[A-Za-z0-9_.-]+"[[:space:]]*:[[:space:]]*"[^"]*"[[:space:]]*,?[[:space:]]*$/) {
            k=line; sub(/^[[:space:]]*"/, "", k); sub(/".*$/, "", k)
            if (k !~ /^_/) {
                v=line; sub(/^[^:]*:[[:space:]]*"/, "", v); sub(/".*$/, "", v)
                if (k == "BOOT_ENABLED") v = "1"
                else if (k == "NODE_PARALLELISM") v = "4"
                else if (k == "SSID_01") v = "GuestNet"
                else if (k == "TRUNK1") v = "1"
                printf "%s\t%s\n", k, v
            }
        }
        depth += delta(line)
        if (depth <= 1) sec=""
    }
' "$file" > "$kv_file"
kv_count=$(wc -l < "$kv_file" | tr -d '[:space:]')
[ "$kv_count" -ge 200 ] || fail "expected >=200 realistic keys, got $kv_count"

: > "$parse_log"
: > "$pub_log"
(
    awk() { printf '1\n' >> "$parse_log"; command awk "$@"; }
    mv() { printf '1\n' >> "$pub_log"; command mv "$@"; }
    json_apply_kv_file "$kv_file" "$file"
)
[ "$(wc -l < "$parse_log" | tr -d '[:space:]')" = "1" ] || fail 'kv_file invoked awk more than once'
[ "$(wc -l < "$pub_log" | tr -d '[:space:]')" = "1" ] || fail 'kv_file published more than once'
check '.General.BOOT_ENABLED == "1" and .General.NODE_PARALLELISM == "4" and .WiFi.SSIDs.SSID_01 == "GuestNet" and .VLAN.Trunks.TRUNK1 == "1"'
[ "$(mode_of "$file")" = "$original_mode" ] || fail '0644 or ownership changed after kv_file'

# All-unchanged 247-key kv_file skips publication
inode=$(inode_of "$file")
json_apply_kv_file "$kv_file" "$file"
[ "$(inode_of "$file")" = "$inode" ] || fail 'all-unchanged kv_file republished settings.json'

# KV edge cases: leading/trailing/multiple tabs, internal tab in value,
# empty value, missing trailing newline, blank/tab-only lines, spaces preserved.
printf '%s\n' '{"a":"1","b":"2","c":"3","d":"4","e":"5"}' > "$file"
cp "$file" "$seq_file"
tab=$(printf '\t')
printf '%s\n%s\n%s\n%s\n%s\n%s\n%s' \
    "${tab}a${tab}lead" \
    "b${tab}${tab}multi" \
    "c${tab}x${tab}y${tab}" \
    "d${tab}  padded  " \
    "${tab}${tab}" \
    "e" \
    "f${tab}no_nl" > "$kv_file"
json_apply_kv_file "$kv_file" "$file"
# Run baseline sequential semantics on seq_file
while IFS="$tab" read -r _k _v || [ -n "$_k" ]; do
    [ -n "$_k" ] || continue
    json_set_flag "$_k" "${_v:-}" "$seq_file"
done < "$kv_file"
cmp -s "$file" "$seq_file" || fail 'kv_file edge cases diverged from sequential read semantics'
check --arg xy "x${tab}y" '.a == "lead" and .b == "multi" and .c == $xy and .d == "  padded  " and .e == "" and .f == "no_nl"'

# Missing/empty kv_file path returns 0 without creating target
rm -f "$root/no-target.json"
json_apply_kv_file "" "$root/no-target.json"
json_apply_kv_file "$root/does-not-exist.kv" "$root/no-target.json"
[ ! -e "$root/no-target.json" ] || fail 'missing kv_file created target'

# Missing batch_file fails closed without creating target
reject json_apply_batch "" "$root/no-target.json"
reject json_apply_batch "$root/does-not-exist.batch" "$root/no-target.json"
[ ! -e "$root/no-target.json" ] || fail 'missing batch_file created target'

# ---------------------------------------------------------------------------
# 5. Structural and overlapping edits that could invalidate recorded positions
# ---------------------------------------------------------------------------
# 5a. Edit last member of nested object + insert into nested + insert into outer + insert into root
printf '%s\n' '{"S":{"B":{"last":"old"}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" scalar S B last "new_last"
json_batch_append "$batch_file" scalar S B added_b1 "1"
json_batch_append "$batch_file" scalar S B added_b2 "2"
json_batch_append "$batch_file" scalar S "" added_s "3"
json_batch_append "$batch_file" scalar "" "" added_root "4"
json_apply_batch "$batch_file" "$file"

json_set_section2_value S B last "new_last" "$seq_file"
json_set_section2_value S B added_b1 "1" "$seq_file"
json_set_section2_value S B added_b2 "2" "$seq_file"
json_set_section_value S added_s "3" "$seq_file"
json_set_flag added_root "4" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'nested last-member + multi-level insert diverged from sequential'

# 5b. Edit inside an array's nested object, then replace the whole array
printf '%s\n' '{"list":[{"untouched":true}],"keep":"1"}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" untouched "false"
json_batch_append "$batch_file" array "" "" list "x y"
json_apply_batch "$batch_file" "$file"

json_set_flag untouched "false" "$seq_file"
json_set_array list "x y" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'inner-edit then array-replace diverged from sequential'
check '.list == ["x", "y"] and .keep == "1" and (has("untouched") | not)'

# 5c. Replace array containing nested object, then flat-edit key that was inside it
printf '%s\n' '{"list":[{"untouched":true}],"keep":"1"}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" list "x y"
json_batch_append "$batch_file" scalar "" "" untouched "root_now"
json_apply_batch "$batch_file" "$file"

json_set_array list "x y" "$seq_file"
json_set_flag untouched "root_now" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'array-replace then flat-edit diverged from sequential'
check '.list == ["x", "y"] and .untouched == "root_now"'

# 5d. Array-replace resolves ambiguity by removing one of two nested copies
printf '%s\n' '{"arr":[{"k":"1"}],"S":{"k":"2"}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" arr "clean"
json_batch_append "$batch_file" scalar "" "" k "updated"
json_apply_batch "$batch_file" "$file"

json_set_array arr "clean" "$seq_file"
json_set_flag k "updated" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'ambiguity-clearing array-replace diverged from sequential'
check '.arr == ["clean"] and .S.k == "updated"'

# 5e. Insert key into section S, then flat-update that newly inserted key
printf '%s\n' '{"S":{"existing":"1"}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" scalar S "" fresh "v1"
json_batch_append "$batch_file" scalar "" "" fresh "v2"
json_apply_batch "$batch_file" "$file"

json_set_section_value S fresh "v1" "$seq_file"
json_set_flag fresh "v2" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'section-insert then flat-update diverged from sequential'
check '.S.fresh == "v2" and (has("fresh") | not)'

# 5f. Insert same key into two sections S and T, then flat-edit -> must fail as ambiguous
printf '%s\n' '{"S":{},"T":{}}' > "$file"
cp "$file" "$original"
: > "$batch_file"
json_batch_append "$batch_file" scalar S "" dup "1"
json_batch_append "$batch_file" scalar T "" dup "2"
json_batch_append "$batch_file" scalar "" "" dup "3"
reject json_apply_batch "$batch_file" "$file"
unchanged "ambiguous newly inserted flat key"

# 5g. Replace root object S with array, then attempt section edit on S -> must fail atomically
printf '%s\n' '{"S":{"k":"1"},"other":"ok"}' > "$file"
cp "$file" "$original"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" S "a b"
json_batch_append "$batch_file" scalar S "" k "2"
reject json_apply_batch "$batch_file" "$file"
unchanged "section edit after object replaced by array"

# 5h. Scalar replaced by array, then scalar edit on same key -> must fail atomically
printf '%s\n' '{"k":"1"}' > "$file"
cp "$file" "$original"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" k "a b"
json_batch_append "$batch_file" scalar "" "" k "back_to_scalar"
reject json_apply_batch "$batch_file" "$file"
unchanged "scalar edit after array conversion"

# 5i. Insert array into nested S, then flat scalar of same key inserts at root (matching sequential)
printf '%s\n' '{"S":{}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array S "" item "a b"
json_batch_append "$batch_file" scalar "" "" item "root_scalar"
json_apply_batch "$batch_file" "$file"

json_set_flag item "root_scalar" "$seq_file"
# Wait: sequential equivalent puts S.item=["a","b"] first via single _json_update_store array S "" item "a b"
printf '%s\n' '{"S":{}}' > "$seq_file"
_json_update_store "$seq_file" "" array S "" item "a b"
json_set_flag item "root_scalar" "$seq_file"
cmp -s "$file" "$seq_file" || fail 'nested array insert then flat scalar diverged from sequential'
check '.S.item == ["a", "b"] and .item == "root_scalar"'

# ---------------------------------------------------------------------------
# 6. Duplicate-key and escaped-alias contract
# ---------------------------------------------------------------------------
printf '%s' '{"k\u0065y":1,"\u00e5":2,"\uD83D\uDE00":3,"unused":{"d":1,"d":2}}' > "$file"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" key "x"
json_batch_append "$batch_file" scalar "" "" "å" "y"
json_batch_append "$batch_file" scalar "" "" "😀" "z"
json_apply_batch "$batch_file" "$file"
check '.key == "x" and .["å"] == "y" and .["😀"] == "z"'
# Ensure aliased keys were updated in place, not duplicated
[ "$(tr -cd ':' < "$file")" = '::::::' ] || fail 'escaped key alias was duplicated in batch'

# Escaped alias duplicate in target object must fail atomically
printf '%s' '{"k\u0065y":1,"key":2,"other":"old"}' > "$file"
cp "$file" "$original"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" other "new"
json_batch_append "$batch_file" scalar "" "" key "x"
reject json_apply_batch "$batch_file" "$file"
unchanged "escaped alias duplicate"

# ---------------------------------------------------------------------------
# 7. Invalid edits at start, middle, and end -> atomic byte-identical rollback
# ---------------------------------------------------------------------------
printf '%s\n' '{"a":"1","b":"2","c":"3","S":{"k":"old"},"T":{"amb":"1"},"U":{"amb":"2"},"arr":["x"]}' > "$file"
cp "$file" "$original"

# First op invalid (missing section)
: > "$batch_file"
json_batch_append "$batch_file" scalar Missing "" k "v"
json_batch_append "$batch_file" scalar "" "" a "changed"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch invalid first op"

# Middle op invalid (existing op on missing key)
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" a "changed"
json_batch_append "$batch_file" existing S "" absent "v"
json_batch_append "$batch_file" scalar "" "" b "changed"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch invalid middle op"

# Last op invalid (scalar on array)
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" a "changed"
json_batch_append "$batch_file" scalar "" "" b "changed"
json_batch_append "$batch_file" scalar "" "" arr "not_array"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch invalid last op"

# json_apply_kv_file atomic failure on invalid first / middle / last key
printf 'amb\tbad\na\tchanged\n' > "$kv_file"
reject json_apply_kv_file "$kv_file" "$file"
unchanged "kv invalid first op"

printf 'a\tchanged\narr\tbad\nb\tchanged\n' > "$kv_file"
reject json_apply_kv_file "$kv_file" "$file"
unchanged "kv invalid middle op"

ctrl=$(printf '\001')
printf 'a\tchanged\nb\tchanged\nc\tbad%schar\n' "$ctrl" > "$kv_file"
reject json_apply_kv_file "$kv_file" "$file"
unchanged "kv invalid last op (control char)"

# ---------------------------------------------------------------------------
# 8. Malformed batch records & argument validation
# ---------------------------------------------------------------------------
reject json_batch_append "$batch_file"
reject json_batch_append "" scalar "" "" k v
reject json_batch_append "$batch_file" bogus "" "" k v
reject json_batch_append "$batch_file" scalar "" sub_without_sec k v
reject json_batch_append "$batch_file" scalar "" "" "" v

cp "$file" "$original"
# Too few fields
printf 'scalar\t\t\ta\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch 4 fields"
# Too many fields (unescaped tab in value)
printf 'scalar\t\t\ta\tx\ty\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch 6 fields"
# Unescaped newline splitting record
printf 'scalar\t\t\ta\tline1\nline2\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch unescaped newline"
# Stray blank line
printf 'scalar\t\t\ta\t1\n\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch blank line"
# Unknown escape sequence
printf 'scalar\t\t\ta\t\\q\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch unknown escape"
# Trailing lone backslash
printf 'scalar\t\t\ta\tbad\\\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch trailing backslash"
# Embedded NUL byte in batch file
printf 'scalar\t\t\ta\tx\000y\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch NUL byte"
# Embedded STX (\002) byte in batch file
printf 'scalar\t\t\ta\tx\002y\n' > "$batch_file"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch STX byte"
# Raw disallowed control byte in value appended via json_batch_append
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" a "ok"
json_batch_append "$batch_file" scalar "" "" b "bad${ctrl}ctrl"
reject json_apply_batch "$batch_file" "$file"
unchanged "batch disallowed control char"

# ---------------------------------------------------------------------------
# 9. Initialization with missing / empty target and valid / invalid defaults
# ---------------------------------------------------------------------------
init_file="$root/init/batch.json"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" added "yes"
reject json_apply_batch "$batch_file" "$init_file" '{"bad":'
[ ! -e "$init_file" ] || fail 'invalid defaults created file via json_apply_batch'

json_apply_batch "$batch_file" "$init_file" '{"seed":"ok"}'
file="$init_file"
check '.seed == "ok" and .added == "yes"'

# Empty 0-byte target initialized with defaults + mode preserved
: > "$init_file"
chmod 640 "$init_file"
original_mode=$(mode_of "$init_file")
: > "$kv_file"
printf 'k1\tv1\n' > "$kv_file"
json_apply_kv_file "$kv_file" "$init_file" '{"seed":"from_kv"}'
check '.seed == "from_kv" and .k1 == "v1"'
[ "$(mode_of "$init_file")" = "$original_mode" ] || fail '0640 mode changed on empty-file kv init'

# Empty kv_file on non-existent target still seeds defaults (matches ensure_json_store)
rm -f "$init_file"
: > "$kv_file"
json_apply_kv_file "$kv_file" "$init_file" '{"seeded":1}'
check '. == {"seeded":1}'

# existing op in batch on non-existent file with empty defaults fails without creating file
rm -f "$init_file"
: > "$batch_file"
json_batch_append "$batch_file" existing S "" k "v"
reject json_apply_batch "$batch_file" "$init_file"
[ ! -e "$init_file" ] || fail 'failed existing batch created target file'

# ---------------------------------------------------------------------------
# 10. Malformed/incomplete reads, incomplete render, publication failure, symlinks
# ---------------------------------------------------------------------------
file="$root/faults.json"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" k "new"
printf 'k\tnew\n' > "$kv_file"

for invalid in '{"k":"old","truncated":[' '{"k":"old","bad":"\q"}' '{"k":"old"} []'; do
    printf '%s' "$invalid" > "$file"
    cp "$file" "$original"
    reject json_apply_batch "$batch_file" "$file"
    unchanged "malformed json batch"
    reject json_apply_kv_file "$kv_file" "$file"
    unchanged "malformed json kv"
done
printf '{"k":"old"}\000\n' > "$file"
cp "$file" "$original"
reject json_apply_batch "$batch_file" "$file"
unchanged "NUL json batch"

printf '%s' '{"k":"old"}' > "$file"
cp "$file" "$original"
chmod 640 "$file"

# Incomplete JSON read (first tr fails)
(
    tr() { printf '%s' '{"k":"old"}'; return 1; }
    reject json_apply_batch "$batch_file" "$file"
)
unchanged "incomplete JSON read"

# Incomplete batch read (first tr succeeds for JSON, second tr fails for batch)
tr_count="$root/tr_count"
: > "$tr_count"
(
    tr() {
        printf '1\n' >> "$tr_count"
        if [ "$(wc -l < "$tr_count" | command tr -d '[:space:]')" = "2" ]; then
            printf 'scalar\t\t\tk\tnew\n'
            return 1
        fi
        command tr "$@"
    }
    reject json_apply_batch "$batch_file" "$file"
)
unchanged "incomplete batch read"

# Incomplete render (missing MERV_JSON_COMPLETE)
(
    awk() { printf '%s' '{"k":"partial"'; }
    reject json_apply_batch "$batch_file" "$file" 2>/dev/null
)
unchanged "missing completion marker"

# Candidate write failure (printf), chmod failure, mv failure
(
    printf() {
        if [ "$1" = '%s' ]; then
            command printf '%s' '{"k":'
            return 1
        fi
        command printf "$@"
    }
    reject json_apply_batch "$batch_file" "$file"
)
(
    chmod() { return 1; }
    reject json_apply_batch "$batch_file" "$file"
)
(
    mv() { return 1; }
    reject json_apply_batch "$batch_file" "$file"
)
unchanged "candidate write/chmod/mv failures"

# Live and dangling leaf symlinks refused for both batch and kv
ln -s faults.json "$root/live_link"
ln -s nonexistent.json "$root/dangling_link"
reject json_apply_batch "$batch_file" "$root/live_link"
reject json_apply_batch "$batch_file" "$root/dangling_link"
reject json_apply_kv_file "$kv_file" "$root/live_link"
reject json_apply_kv_file "$kv_file" "$root/dangling_link"
[ -L "$root/live_link" ] && [ -L "$root/dangling_link" ] && [ ! -e "$root/nonexistent.json" ] || fail 'symlink modified'
unchanged "symlink refusal"

# ---------------------------------------------------------------------------
# 11. R1 regressions: object-to-array flat index (A1/A2) and existing-only
#     initialization semantics (B), with pinned historical v0.59 comparison
# ---------------------------------------------------------------------------
V059_COMMIT="8abb4352792fe18f426b32174754154e68d4aae9"
v059_lib=""
ref_label="current-library sequential parity (historical v0.59 commit $V059_COMMIT unavailable)"
if type git >/dev/null 2>&1 && git -C "$repo" cat-file -e "${V059_COMMIT}:settings/lib_json.sh" 2>/dev/null; then
    git -C "$repo" show "${V059_COMMIT}:settings/lib_json.sh" > "$root/lib_json_v059.sh"
    v059_lib="$root/lib_json_v059.sh"
    ref_label="historical v0.59 ($V059_COMMIT)"
fi
run_ref_seq() {
    # Run sequential _json_update_store / setter snippet against the pinned
    # historical v0.59 commit when available; otherwise run current-library
    # sequential parity and report that fallback clearly via $ref_label.
    _rv_lib="${v059_lib:-$repo/settings/lib_json.sh}"
    _rv_tgt="$1"
    _rv_code="$2"
    (
        LIB_JSON_LOADED=""
        . "$_rv_lib"
        tgt="$_rv_tgt"
        eval "$_rv_code"
    )
}

# A1: object-to-array conversion followed by flat array lookup
file="$root/r1_a1.json"
printf '%s\n' '{"S":{"k":{"x":"1"}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array S "" k first
json_batch_append "$batch_file" array "" "" k second
json_apply_batch "$batch_file" "$file"
check '. == {"S":{"k":["second"]}}'
run_ref_seq "$seq_file" '
    _json_update_store "$tgt" "" array S "" k first
    json_set_array k second "$tgt"
'
cmp -s "$file" "$seq_file" || fail "A1 output diverged from $ref_label"

# A1 (depth 2) + descendant tombstone: inner x is removed and inserted at root
printf '%s\n' '{"S":{"B":{"k":{"x":"1"}}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array S B k first
json_batch_append "$batch_file" scalar "" "" x root_x
json_batch_append "$batch_file" array "" "" k second
json_apply_batch "$batch_file" "$file"
check '.S.B.k == ["second"] and .x == "root_x"'
run_ref_seq "$seq_file" '
    _json_update_store "$tgt" "" array S B k first
    json_set_flag x root_x "$tgt"
    json_set_array k second "$tgt"
'
cmp -s "$file" "$seq_file" || fail "A1 depth-2 + tombstone output diverged from $ref_label"

# A2: object-to-array conversion creating flat ambiguity must fail atomically
file="$root/r1_a2.json"
printf '%s\n' '{"S":{"k":{"x":"1"}},"T":{"k":["existing"]}}' > "$file"
cp "$file" "$original"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array S "" k first
json_batch_append "$batch_file" array "" "" k second
reject json_apply_batch "$batch_file" "$file"
unchanged "A2 object-to-array flat ambiguity"
# Confirm reference rejects the second op with rc=2 after the first op runs
rc=0
run_ref_seq "$seq_file" '
    _json_update_store "$tgt" "" array S "" k first &&
    _json_update_store "$tgt" "" array "" "" k second
' || rc=$?
[ "$rc" -eq 2 ] || fail "expected $ref_label A2 ambiguity rc=2, got $rc"

# Originally object-valued properties stay excluded while still objects
file="$root/r1_still_obj.json"
printf '%s\n' '{"S":{"k":{"x":"1"}},"T":{"k":["existing"]}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" k second
json_apply_batch "$batch_file" "$file"
check '.S.k == {"x":"1"} and .T.k == ["second"]'
run_ref_seq "$seq_file" 'json_set_array k second "$tgt"'
cmp -s "$file" "$seq_file" || fail "still-object exclusion (with array sibling) diverged from $ref_label"

printf '%s\n' '{"S":{"k":{"x":"1"}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" k second
json_apply_batch "$batch_file" "$file"
check '.S.k == {"x":"1"} and .k == ["second"]'
run_ref_seq "$seq_file" 'json_set_array k second "$tgt"'
cmp -s "$file" "$seq_file" || fail "still-object exclusion (flat array insert) diverged from $ref_label"

printf '%s\n' '{"S":{"k":{"x":"1"}},"T":{"k":{"y":"2"}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" k val
json_apply_batch "$batch_file" "$file"
check '.S.k == {"x":"1"} and .T.k == {"y":"2"} and .k == "val"'
run_ref_seq "$seq_file" 'json_set_flag k val "$tgt"'
cmp -s "$file" "$seq_file" || fail "still-object exclusion (two objects + flat scalar) diverged from $ref_label"

# Descendant tombstone when outer object containing nested object is replaced
file="$root/r1_tombstone.json"
printf '%s\n' '{"S":{"inner":{"k":{"x":"1"}}}}' > "$file"
cp "$file" "$seq_file"
: > "$batch_file"
json_batch_append "$batch_file" array "" "" S gone
json_batch_append "$batch_file" array "" "" k at_root
json_apply_batch "$batch_file" "$file"
check '.S == ["gone"] and .k == ["at_root"]'
run_ref_seq "$seq_file" '
    json_set_array S gone "$tgt"
    json_set_array k at_root "$tgt"
'
cmp -s "$file" "$seq_file" || fail "outer object replace + nested tombstone diverged from $ref_label"

# Finding B: existing-only first op must not initialize missing or empty targets
# even when defaults contain the requested key.
b_missing="$root/r1_b_missing.json"
b_empty="$root/r1_b_empty.json"
rm -f "$b_missing"
: > "$b_empty"

: > "$batch_file"
json_batch_append "$batch_file" existing "" "" k changed
reject json_apply_batch "$batch_file" "$b_missing" '{"k":"default"}'
[ ! -e "$b_missing" ] || fail 'existing-only batch created missing target with matching defaults'
rc=0
_json_update_store "$b_missing" '{"k":"default"}' batch "" "" "$batch_file" "" || rc=$?
[ "$rc" -eq 1 ] || fail "expected missing existing-only batch rc=1, got $rc"
[ ! -e "$b_missing" ] || fail 'existing-only _json_update_store created missing target'

reject json_apply_batch "$batch_file" "$b_empty" '{"k":"default"}'
[ -f "$b_empty" ] && [ ! -s "$b_empty" ] || fail 'existing-only batch modified 0-byte target with matching defaults'
rc=0
_json_update_store "$b_empty" '{"k":"default"}' batch "" "" "$batch_file" "" || rc=$?
[ "$rc" -eq 2 ] || fail "expected empty existing-only batch rc=2, got $rc"
[ -f "$b_empty" ] && [ ! -s "$b_empty" ] || fail 'existing-only _json_update_store modified 0-byte target'

# existing-first followed by a scalar op must still fail without initializing
: > "$batch_file"
json_batch_append "$batch_file" existing "" "" k changed
json_batch_append "$batch_file" scalar "" "" other "1"
reject json_apply_batch "$batch_file" "$b_missing" '{"k":"default"}'
[ ! -e "$b_missing" ] || fail 'existing-first mixed batch created missing target'
reject json_apply_batch "$batch_file" "$b_empty" '{"k":"default"}'
[ -f "$b_empty" ] && [ ! -s "$b_empty" ] || fail 'existing-first mixed batch modified empty target'

# Successful initializing op followed by existing ops in the same batch succeeds
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" init yes
json_batch_append "$batch_file" existing "" "" k changed
json_batch_append "$batch_file" existing S "" a "2"
json_apply_batch "$batch_file" "$b_missing" '{"k":"default","S":{"a":"1"}}'
file="$b_missing"
check '.init == "yes" and .k == "changed" and .S.a == "2"'

chmod 640 "$b_empty"
original_mode=$(mode_of "$b_empty")
: > "$batch_file"
json_batch_append "$batch_file" array "" "" arr "x y"
json_batch_append "$batch_file" existing "" "" k changed
json_batch_append "$batch_file" existing S "" a "2"
json_apply_batch "$batch_file" "$b_empty" '{"k":"default","S":{"a":"1"}}'
file="$b_empty"
check '.arr == ["x","y"] and .k == "changed" and .S.a == "2"'
[ "$(mode_of "$b_empty")" = "$original_mode" ] || fail '0640 mode changed on empty-file init+existing batch'

# Scalar-inserting op with empty defaults followed by existing op on inserted key
rm -f "$b_missing"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" k first
json_batch_append "$batch_file" existing "" "" k second
json_apply_batch "$batch_file" "$b_missing"
file="$b_missing"
check '. == {"k":"second"}'

# Empty batch on missing and empty targets still seeds defaults
rm -f "$b_missing"
: > "$b_empty"
: > "$batch_file"
json_apply_batch "$batch_file" "$b_missing" '{"k":"seeded"}'
file="$b_missing"
check '. == {"k":"seeded"}'
json_apply_batch "$batch_file" "$b_empty" '{"k":"seeded_empty"}'
file="$b_empty"
check '. == {"k":"seeded_empty"}'

# ---------------------------------------------------------------------------
# 12. R2 regressions: caller `work` sentinel preservation, metacharacter paths,
#     and private dir cleanup on batch success and failure paths
# ---------------------------------------------------------------------------
# Note: modern host Dash and BusyBox ash 1.37.0 do not reproduce the BusyBox
# 1.25.1 local-unwinding-before-EXIT-trap defect; native XT8 qualification is
# still required for that scoping behavior.
r2_sentinel_g="$root/r2-sentinel-global"
r2_sentinel_l="$root/r2-sentinel-local"
mkdir -p "$r2_sentinel_g" "$r2_sentinel_l"
printf 'keep-g\n' > "$r2_sentinel_g/keep"
printf 'keep-l\n' > "$r2_sentinel_l/keep"

r2_pwn="$root/r2_pwned"
r2_meta_dir="$root/batch dir 'q' \$HOME \$(touch $r2_pwn); end"
r2_meta_file="$r2_meta_dir/target 'a' \$b.json"
mkdir -p "$r2_meta_dir"
printf '%s\n' '{"a":"1","b":"2"}' > "$r2_meta_file"
chmod 600 "$r2_meta_file"
r2_mode=$(mode_of "$r2_meta_file")

work="$r2_sentinel_g"
: > "$batch_file"
json_batch_append "$batch_file" scalar "" "" a "updated"
json_batch_append "$batch_file" scalar "" "" b "done"
json_apply_batch "$batch_file" "$r2_meta_file"
[ ! -e "$r2_pwn" ] || fail 'batch metacharacter path executed shell syntax'
[ "$work" = "$r2_sentinel_g" ] && [ -f "$r2_sentinel_g/keep" ] || fail 'caller global work sentinel lost in batch'
[ "$(mode_of "$r2_meta_file")" = "$r2_mode" ] || fail 'batch metacharacter path mode changed'
file="$r2_meta_file"
check '.a == "updated" and .b == "done"'
[ -z "$(find "$r2_meta_dir" -name '.json.*')" ] || fail 'batch private dir remained in metacharacter path'

# Pre-existing colliding reservation in metacharacter path stays intact
mkdir "$r2_meta_dir/.json.$$.0"
printf 'keep-col\n' > "$r2_meta_dir/.json.$$.0/marker"
printf 'a\tfrom_kv\n' > "$kv_file"
json_apply_kv_file "$kv_file" "$r2_meta_file"
check '.a == "from_kv" and .b == "done"'
[ -f "$r2_meta_dir/.json.$$.0/marker" ] || fail 'colliding reservation removed during kv update'
rm -rf "$r2_meta_dir/.json.$$.0"

# Function-local + nested-local + colliding scratch variables + relative/absolute
# targets and write/chmod/mv failure cleanup on batch path
r2_sentinel_outer="$root/r2-sentinel-outer"
r2_sentinel_q="$root/r2-sentinel-quoted"
r2_sentinel_r="$root/r2-sentinel-rest"
mkdir -p "$r2_sentinel_outer" "$r2_sentinel_q" "$r2_sentinel_r"
printf 'keep-outer\n' > "$r2_sentinel_outer/keep"
printf 'keep-q\n' > "$r2_sentinel_q/keep"
printf 'keep-r\n' > "$r2_sentinel_r/keep"
r2_rel_dir="$root/r2-rel"
mkdir -p "$r2_rel_dir"
printf '%s\n' '{"a":"0","b":"0"}' > "$r2_rel_dir/rel.json"
r2_fail_batch="$root/r2_rel_fail.batch"
: > "$r2_fail_batch"
json_batch_append "$r2_fail_batch" scalar "" "" a "fail_change"

run_batch_local_work() {
    local work="$r2_sentinel_l"
    local cleanup_quoted="'$r2_sentinel_q'"
    local cleanup_rest="$r2_sentinel_r"
    local _json_cleanup_work="$r2_sentinel_outer"
    cp "$r2_meta_file" "$original"
    (
        cd "$r2_rel_dir"
        json_apply_batch "$batch_file" "rel.json"
        (
            mv() { return 1; }
            reject json_apply_batch "$r2_fail_batch" "rel.json"
        )
    )
    (
        printf() {
            if [ "$1" = '%s' ]; then return 1; fi
            command printf "$@"
        }
        reject json_apply_batch "$batch_file" "$r2_meta_file"
    )
    (
        chmod() { return 1; }
        reject json_apply_batch "$batch_file" "$r2_meta_file"
    )
    (
        mv() { return 1; }
        reject json_apply_batch "$batch_file" "$r2_meta_file"
    )
    [ "$work" = "$r2_sentinel_l" ] && [ -f "$r2_sentinel_l/keep" ] || fail 'caller local work sentinel lost on batch failure'
    [ "$cleanup_quoted" = "'$r2_sentinel_q'" ] && [ "$cleanup_rest" = "$r2_sentinel_r" ] || fail 'caller local scratch vars changed'
    unchanged "batch failure cleanup with local work"
}
run_batch_nested_work() {
    local work="$r2_sentinel_outer"
    local cleanup_quoted="'$r2_sentinel_q'"
    local cleanup_rest="$r2_sentinel_r"
    run_batch_local_work
    [ "$work" = "$r2_sentinel_outer" ] && [ -f "$r2_sentinel_outer/keep" ] || fail 'caller outer local work sentinel lost'
}
cleanup_quoted="'$r2_sentinel_q'"
cleanup_rest="$r2_sentinel_r"
run_batch_nested_work
jq -e '.a == "updated" and .b == "done"' "$r2_rel_dir/rel.json" >/dev/null || fail 'batch relative target failed'
[ ! -e "$r2_pwn" ] || fail 'batch metacharacter path executed shell syntax on failure'
[ -f "$r2_sentinel_g/keep" ] && [ -f "$r2_sentinel_l/keep" ] && [ -f "$r2_sentinel_outer/keep" ] && [ -f "$r2_sentinel_q/keep" ] && [ -f "$r2_sentinel_r/keep" ] || fail 'batch sentinel missing'
unset work cleanup_quoted cleanup_rest

# No leftover scratch directories
[ -z "$(find "$root" -name '.json.*')" ] || fail 'temporary .json.* scratch remained'

printf '%s\n' "PASS: JSON batch reliability (reference: $ref_label)"

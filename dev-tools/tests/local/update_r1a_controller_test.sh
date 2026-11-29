#!/bin/sh
# Isolated prelude tests: never source or execute the real Update workflow.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=/tmp/mervlan-r1a-test.$$
(umask 077; mkdir "$root") || exit 1
trap 'rm -rf "$root"' EXIT HUP INT TERM
mkdir "$root/bin" "$root/private"
case "$(readlink "/proc/$$/exe")" in *busybox*) R1A_USE_BUSYBOX=1 ;; esac
if [ "${R1A_USE_BUSYBOX:-0}" = 1 ]; then
  printf '%s\n' '#!/bin/sh' 'exec busybox sh "$@"' > "$root/test-sh"
  chmod 700 "$root/test-sh"
  test_sh=$root/test-sh
else
  test_sh=/bin/dash
fi
awk '/^# BEGIN R1A CONTROLLER PRELUDE$/{on=1} on{print} /^# END R1A CONTROLLER PRELUDE$/{exit}' \
  "$repo/functions/update_mervlan.sh" | sed "s|/tmp/mervlan-update-controller|$root/private/mervlan-update-controller|g; s|\[ ! -L /tmp \] \&\& \[ -d /tmp \]|[ ! -L $root/private ] \&\& [ -d $root/private ]|; s|exec /bin/sh |exec $test_sh |; s|date +%s|printf 123456789|" > "$root/prelude"
[ -s "$root/prelude" ]
{
  cat "$root/prelude"
  # Stop at the entry to the real shared argument parser.
  cat <<'DISPATCH'
if [ "$_update_private_handoff" = 1 ]; then
  printf 'private:%s:%s\n' "$$" "$0"
  printf 'mode:%s\n' "$_update_repair_mode"
  printf 'arg:<%s>\n' "$@"
  exit 23
fi
printf 'ordinary:%s\n' "$*"
DISPATCH
} > "$root/fixture"

fail() { echo "FAIL: $*" >&2; exit 1; }
expect_refusal() {
  if "$@" >"$root/out" 2>"$root/err"; then fail "unexpected success: $*"; fi
  [ ! -s "$root/out" ] || fail "refusal reached ordinary workflow: $*"
}

out=$("$test_sh" "$root/fixture" update dev --logs=clear)
[ "$out" = 'ordinary:update dev --logs=clear' ] || fail 'ordinary arguments'
out=$("$test_sh" "$root/fixture" update --repair=off dev --logs=clear)
[ "$out" = 'ordinary:update dev --logs=clear' ] || fail 'explicit off arguments'
out=$("$test_sh" "$root/fixture" update --repair-extra)
[ "$out" = 'ordinary:update --repair-extra' ] || fail 'unrelated argument rejected'
for position in after before middle; do
  case "$position" in
    after) set -- update --repair ;;
    before) set -- --repair update ;;
    middle) set -- update --repair --logs=clear ;;
  esac
  expect_refusal "$test_sh" "$root/fixture" "$@"
  grep -q 'Invalid Repair selector' "$root/err" || fail "$position bare selector diagnostic"
  [ ! -s "$root/out" ] || fail "$position bare selector reached ordinary workflow"
  [ -z "$(ls -A "$root/private")" ] || fail "$position bare selector created a controller"
done
expect_refusal "$test_sh" "$root/fixture" update --repair=
[ ! -s "$root/out" ] || fail 'empty selector reached ordinary workflow'
expect_refusal "$test_sh" "$root/fixture" --repair=bogus
expect_refusal "$test_sh" "$root/fixture" --repair=off --repair=full
expect_refusal "$test_sh" "$root/fixture" --mervlan-private-controller bad bad

# The wrapper prints its PID, then execs the fixture; the probe prints the PID
# after the private exec. A second transition would collide and fail.
"$test_sh" -c 'printf "parent:%s\n" "$$"; exec "$2" "$1" update "ref with spaces" "" --logs=clear --repair=adaptive' sh "$root/fixture" "$test_sh" > "$root/out" 2> "$root/err" && fail 'private dispatch must retain its exit status'
[ "$?" = 23 ] || fail 'private dispatch exit status'
parent=$(sed -n 's/^parent://p' "$root/out")
private=$(sed -n 's/^private:\([0-9]*\):.*/\1/p' "$root/out")
[ -n "$parent" ] && [ "$parent" = "$private" ] || fail 'exec PID'
[ "$(grep -c '^private:' "$root/out")" = 1 ] || fail 'single transition'
dir="$root/private/mervlan-update-controller.$parent.123456789"
[ ! -e "$dir" ] || fail 'private refusal cleanup'
sed -n '/^arg:/p' "$root/out" > "$root/args"
printf '%s\n' 'arg:<update>' 'arg:<ref with spaces>' 'arg:<>' 'arg:<--logs=clear>' > "$root/expected-args"
cmp -s "$root/args" "$root/expected-args" || fail 'private argument context'

# Exercise the scan after an otherwise verified private handoff too.
"$test_sh" -c 'd="$1/mervlan-update-controller.$$.123456789"; (umask 077; mkdir "$d"); cp "$2" "$d/controller.sh"; exec "$3" "$d/controller.sh" --mervlan-private-controller "$d" "$2" update --repair' sh "$root/private" "$root/fixture" "$test_sh" > "$root/out" 2> "$root/err" && fail 'private bare selector accepted'
grep -q 'Invalid Repair selector' "$root/err" || fail 'private bare selector diagnostic'
[ ! -s "$root/out" ] || fail 'private bare selector reached ordinary workflow'

for mode in adaptive full; do
  rc=0
  "$test_sh" "$root/fixture" update "--repair=$mode" >"$root/out" 2>"$root/err" || rc=$?
  [ "$rc" = 23 ] && grep -Fqx "mode:$mode" "$root/out" || fail "$mode private dispatch"
  if grep -q '^ordinary:' "$root/out"; then fail "$mode reached ordinary workflow"; fi
done

# Predict the path in the same process that execs the prelude.
"$test_sh" -c 'd="$1/mervlan-update-controller.$$.123456789"; mkdir "$d"; echo keep > "$d/sentinel"; exec "$3" "$2" --repair=full' sh "$root/private" "$root/fixture" "$test_sh" >"$root/out" 2>"$root/err" && fail collision
grep -q 'exclusively allocate' "$root/err" || fail 'collision refusal'
sentinel=$(find "$root/private" -name sentinel -print)
[ "$(cat "$sentinel")" = keep ] || fail 'collision contents changed'

ln -s "$root/fixture" "$root/link"
expect_refusal "$test_sh" "$root/link" --repair=full
grep -q 'Unsafe Update controller' "$root/err" || fail 'unsafe source refusal'
{ printf '%s\n' 'mkdir() { /bin/mkdir "$1" && /bin/chmod 755 "$1" && printf keep > "$1/sentinel"; }'; cat "$root/fixture"; } > "$root/unsafe-dir"
expect_refusal "$test_sh" "$root/unsafe-dir" --repair=full
grep -q 'Could not verify' "$root/err" || fail 'unsafe directory refusal'
[ "$(find "$root/private" -name sentinel -type f | wc -l | tr -d ' ')" = 2 ] || fail 'unsafe directory contents changed'
{ printf '%s\n' 'cp() { return 1; }'; cat "$root/fixture"; } > "$root/copy-fail"
expect_refusal "$test_sh" "$root/copy-fail" --repair=full
grep -q 'Could not verify' "$root/err" || fail 'copy failure'
{ printf '%s\n' 'cmp() { return 1; }'; cat "$root/fixture"; } > "$root/compare-fail"
expect_refusal "$test_sh" "$root/compare-fail" --repair=full
grep -q 'Could not verify' "$root/err" || fail 'verification failure'
echo 'PASS: R1A controller and selector'

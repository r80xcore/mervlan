#!/bin/sh
# NL1-R1 native capability probe: run with the router's actual /bin/sh and PATH.
# No MerVLAN source, settings, service commands, credentials or network access.
# All writes are confined to an exclusively created private /tmp directory.
LC_ALL=C; export LC_ALL
umask 077
probe=; seq=0; failed=0
while [ "$seq" -lt 16 ]; do
    candidate=/tmp/mervlan-nl1-probe.$$.$seq
    if mkdir "$candidate" 2>/dev/null; then probe=$candidate; break; fi
    seq=$((seq+1))
done
[ -n "$probe" ] || { printf '%s\n' 'STOP: could not reserve private fixture'; exit 1; }
cleanup() { cd / || :; rm -rf "$probe"; }
trap 'cleanup' EXIT
trap 'exit 1' HUP INT TERM
cd "$probe" || exit 1
result() {
    if [ "$1" = 0 ]; then printf 'PASS: %s\n' "$2"
    else printf 'FAIL: %s\n' "$2"; failed=1; fi
}
printf '%s\n' 'NL1 native capability probe (private fixtures only)'
printf 'Kernel: '; uname -sr 2>/dev/null || :
busybox 2>/dev/null | head -n 1

# Actual byte/line options, comparison, NUL detection, C-locale AWK lengths.
printf 'one\ntwo\n' > text
[ "$(head -c 3 text)" = one ] && [ "$(tail -c 4 text)" = two ] &&
    [ "$(head -n 1 text)" = one ] && [ "$(tail -n +2 text)" = two ] &&
    [ "$(wc -c < text)" -eq 8 ]
result "$?" 'head/tail byte and line options; wc -c'
printf 'a\000b\n' > binary
printf 'ab\n' > expected
tr -d '\000' < binary > clean && cmp -s clean expected && ! cmp -s binary clean
result "$?" 'separate NUL stripping and cmp -s'
printf '\303\245\n' > bytes
[ "$(awk '{n+=length($0)+1} END{print n}' bytes)" = 3 ] && [ "$(wc -c < bytes)" -eq 3 ]
result "$?" 'AWK C-locale byte length'
mkdir listed && : > listed/.hidden && : > listed/123-4 &&
    [ "$(ls -1a listed | wc -l)" -eq 4 ] && [ -f listed/123-4 ] && [ ! -L listed/123-4 ]
result "$?" 'bounded-listing primitives and file predicates'
epoch=$(date +%s 2>/dev/null)
case "$epoch" in ''|*[!0-9]*) result 1 'numeric epoch' ;; *) result 0 'numeric epoch' ;; esac
digest=$(openssl dgst -sha256 text 2>/dev/null); digest_rc=$?
digest=${digest##* }
case "$digest" in ''|*[!0-9a-fA-F]*) result 1 'OpenSSL SHA-256 on synthetic bytes' ;;
    *) [ "$digest_rc" -eq 0 ] && [ "${#digest}" -eq 64 ]; result "$?" 'OpenSSL SHA-256 on synthetic bytes' ;;
esac

# Directory FD identity: existing, renamed, and replaced by a new directory.
probe_identity() {
    [ -d identity ] && [ ! -L identity ] && [ identity -ef "/proc/$$/fd/8" ] &&
        mv identity retired && mkdir identity && [ retired -ef "/proc/$$/fd/8" ] &&
        [ ! identity -ef "/proc/$$/fd/8" ] && ln -s retired link &&
        [ -L link ] && [ link -ef retired ]
}
mkdir identity && probe_identity 8< identity
result "$?" 'directory -ef and /proc/$$/fd identity across rename/replacement'

# Exclusive FD: an existing file cannot be reopened/truncated by noclobber.
# Subshell contains any fatal special-builtin redirection error.
( set -C; exec 3> exclusive || exit 1; printf 'original\n' >&3 ) 2>/dev/null
first=$?
( set -C; exec 3> exclusive || exit 1; printf 'overwritten\n' >&3 ) 2>/dev/null
second=$?
[ "$first" -eq 0 ] && [ "$second" -ne 0 ] && [ "$(cat exclusive)" = original ]
result "$?" 'noclobber exclusive FD; existing file unchanged'

# Two child shells race for the same pathname. Exactly one must acquire it.
( set -C; exec 3> race || exit 1; printf 'A\n' >&3 ) 2>/dev/null & p1=$!
( set -C; exec 3> race || exit 1; printf 'B\n' >&3 ) 2>/dev/null & p2=$!
wait "$p1"; a=$?; wait "$p2"; b=$?
if { [ "$a" -eq 0 ] && [ "$b" -ne 0 ] && [ "$(cat race)" = A ]; } ||
   { [ "$b" -eq 0 ] && [ "$a" -ne 0 ] && [ "$(cat race)" = B ]; }; then
    result 0 'exclusive-open concurrent contenders'
else result 1 'exclusive-open concurrent contenders'; fi

# An open FD survives unlink but cannot restore its original path; rmdir
# prevents later batch creation from an already pinned, deleted directory.
mkdir stage cache && (
    cd stage || exit 1
    set -C; exec 3> NODE1.json || exit 1; set +C
    rm -f NODE1.json && printf 'late\n' >&3 && [ ! -e NODE1.json ] &&
        rmdir ../stage && ! mkdir batch 2>/dev/null
)
result "$?" 'unlink open FD and remove pinned staging directory'
mkdir stage && printf 'snapshot\n' > stage/NODE1.json &&
    mv -f stage/NODE1.json cache/ && [ "$(cat cache/NODE1.json)" = snapshot ] &&
    [ ! -e stage/NODE1.json ]
result "$?" 'same-filesystem fixed snapshot rename'

# Existing worker uses EXIT, without depending on a vanished local variable.
( trap 'printf done > trap-result' EXIT; exit 7 ); trap_rc=$?
[ "$trap_rc" -eq 7 ] && [ "$(cat trap-result)" = done ]
result "$?" 'EXIT trap and original exit status'

# Test worker's exact child-only ulimit -f 800. 324 KiB is the accepted
# content cap (331776 bytes); oversized write must fail at 400 or 800 KiB.
# Limit the generator itself to 800 KiB + 1 even if ulimit is ineffective.
parent_before=$(ulimit -f 2>/dev/null); parent_rc=$?
( ulimit -c 0 && ulimit -f 800 && head -c 331776 /dev/zero ) > within 2>/dev/null
within_rc=$?; within_bytes=$(wc -c < within)
( ulimit -c 0 && ulimit -f 800 && head -c 819201 /dev/zero ) > limited 2>/dev/null
limit_rc=$?; limit_bytes=$(wc -c < limited)
parent_after=$(ulimit -f 2>/dev/null)
printf 'File limit: within_rc=%s within_bytes=%s over_rc=%s over_bytes=%s parent_before=%s parent_after=%s\n' \
    "$within_rc" "$within_bytes" "$limit_rc" "$limit_bytes" "$parent_before" "$parent_after"
[ "$parent_rc" -eq 0 ] && [ "$within_rc" -eq 0 ] && [ "$within_bytes" -eq 331776 ] &&
    [ "$limit_rc" -ne 0 ] && { [ "$limit_bytes" -eq 409600 ] || [ "$limit_bytes" -eq 819200 ]; } &&
    [ "$parent_before" = "$parent_after" ]
result "$?" 'child-only file-size limit and observed byte unit'

if [ "$failed" = 0 ]; then printf '%s\n' 'NL1_CAPABILITY_PASS'; else printf '%s\n' 'NL1_CAPABILITY_STOP'; fi
exit "$failed"

#!/bin/sh
#
# ============================================================================ #
#                                                                              #
#   /$$      /$$                     /$$    /$$ /$$        /$$$$$$  /$$   /$$  #
#  | $$$    /$$$                    | $$   | $$| $$       /$$__  $$| $$$ | $$  #
#  | $$$$  /$$$$  /$$$$$$   /$$$$$$ | $$   | $$| $$      | $$  \ $$| $$$$| $$  #
#  | $$ $$/$$ $$ /$$__  $$ /$$__  $$|  $$ / $$/| $$      | $$$$$$$$| $$ $$ $$  #
#  | $$  $$$| $$| $$$$$$$$| $$  \__/ \  $$ $$/ | $$      | $$__  $$| $$  $$$$  #
#  | $$\  $ | $$| $$_____/| $$        \  $$$/  | $$      | $$  | $$| $$\  $$$  #
#  | $$ \/  | $$|  $$$$$$$| $$         \  $/   | $$$$$$$$| $$  | $$| $$ \  $$  #
#  |__/     |__/ \_______/|__/          \_/    |________/|__/  |__/|__/  \__/  #
#                                                                              #
# ============================================================================ #
#               - File: pull_node_logs.sh || version="0.01"                    #
# ============================================================================ #
# ============================================================================ #
# - Purpose:    Retrieve and cache logs from configured nodes on MAIN.
#               Manual, read-only retrieval using existing authenticated SSH.
#               Operates independently of ordinary MerVLAN action locks.
# ============================================================================ #
#
# =================================================== Snapshot format contract #
#
# Shared with www/view_logs.html.
# ASCII control lines; raw text bodies; LC_ALL=C byte counts.
#
# NL1 manual <slot> <configured-ip> <mac|none> <port> <fingerprint> <epoch>
# NL1
# @NL1 <apply|manager|boot> <state> <run-id|-> <complete|failed|->
# <raw body followed by one mandatory separator newline>
# @NL1 end <section> <ok|unavailable>
#
# Sections must appear in order: apply, manager, boot.
# The snapshot ends with @NL1 done and a final newline.
#
# @NL1 at the beginning of a body line is reserved; collisions reject the pull.
# Shortened bodies contain bounded tails. The viewer discards the first line
# because it may be partial. An unavailable footer discards the section body.
#
# ================================================== MerVLAN environment setup #

nl_remote_command() {
    printf 'slot=%s\n' "$1"
    cat <<'REMOTE'
LC_ALL=C; export LC_ALL
root=/tmp/mervlan_tmp
runs=$root/results/node_runs
runner=/jffs/addons/mervlan/functions/mervlan_node_runner.sh
safe_dir() { [ -d "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] && [ -x "$1" ]; }
safe_file() { [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ]; }
# Only this read-only command runs on NODE. Never create a remote file.
empty_section() { printf '@NL1 %s %s - -\n\n@NL1 end %s ok\n' "$1" "$2" "$1"; }
# Status content is bounded before parsing. The sentinel preserves trailing
# newlines and detects NUL loss in shells that strip NUL from substitution.
read_status() {
    safe_file "$1" || return 1
    sz=$(head -c 4097 "$1" | wc -c) || return 1
    [ "$sz" -le 4096 ] 2>/dev/null || return 1
    record=$(head -c 4097 "$1" && printf x) || return 1
    [ "${#record}" -eq "$((sz+1))" ] || return 1
    record=${record%x}
    [ "$(printf '%s' "$record" | awk 'END {print NR}')" -le 20 ] || return 1
}
# Screen only the fields needed for ranking. Canonical full validation is
# performed on the winner. An invalid winner never promotes an older run.
rank_status() {
    printf '%s' "$record" | awk -F= -v run="$1" -v slot="$slot" '
      NF != 2 || seen[$1]++ {bad=1}
      {v[$1]=$2}
      END {
        if (bad || v["format_version"]!="1" || v["run_id"]!=run || v["node_id"]!=slot) exit 1
        s=v["started_epoch"]; e=v["completed_epoch"]; x=v["exit_code"]; t=v["state"]
        if (s!~/^[0-9]+$/ || e!~/^[0-9]+$/ || length(s)>12 || length(e)>12 || s+0<1 || e+0<s+0) exit 1
        if (t=="complete" && x=="0" || t=="failed" && x~/^[0-9]+$/ && length(x)<=3 && x+0>0 && x+0<=255) printf "%.0f %s\n", e+0, t
        else exit 1
      }'
}
# No shell glob expansion of an unbounded run tree. The listing is capped in
# the consumer; a missing successful producer sentinel means incomplete scan.
latest_apply() {
    safe_dir "$root" && safe_dir "$root/results" || return 2
    if [ ! -e "$runs" ] && [ ! -L "$runs" ]; then return 1; fi
    safe_dir "$runs" || return 2
    listing=$( (ls -1a "$runs"; printf '@NL1-LIST=%s\n' "$?") | head -n 132 ) || return 2
    entries=0; candidates=0; best_epoch=0; best_run=; best_record=; best_state=; tie=0; ended=0
    while IFS= read -r entry; do
        [ "$ended" = 0 ] || return 2
        case "$entry" in
            .|..) continue ;;
            @NL1-LIST=0) ended=1; continue ;;
            @NL1-LIST=*) return 2 ;;
        esac
        entries=$((entries+1)); [ "$entries" -le 128 ] || return 2
        case "$entry" in ''|*[!0-9-]*|*-*-*) continue ;; esac
        case "$entry" in [0-9]*-[0-9]*) ;; *) continue ;; esac
        [ "${#entry}" -le 40 ] || continue
        d=$runs/$entry; f=$d/node_$slot.status
        safe_dir "$d" || continue
        [ -e "$f" ] || [ -L "$f" ] || continue
        candidates=$((candidates+1)); [ "$candidates" -le 64 ] || return 2
        safe_file "$d/vlan.log" && read_status "$f" || continue
        rank=$(rank_status "$entry") || continue
        epoch=${rank% *}; state=${rank#* }
        if [ "$epoch" -gt "$best_epoch" ]; then
            best_epoch=$epoch; best_run=$entry; best_record=$record; best_state=$state; tie=0
        elif [ "$epoch" -eq "$best_epoch" ]; then tie=1; fi
    done <<EOF
$listing
EOF
    [ "$ended" = 1 ] && [ "$tie" = 0 ] || return 2
    [ -n "$best_run" ] || return 1
    best_dir=$runs/$best_run; best_status=$best_dir/node_$slot.status
    safe_dir "$best_dir" && safe_file "$best_dir/vlan.log" && read_status "$best_status" &&
        [ "$record" = "$best_record" ] && [ -f "$runner" ] && [ ! -L "$runner" ] &&
        sh "$runner" status "$best_run" "$slot" >/dev/null 2>&1 || return 2
    read_status "$best_status" && [ "$record" = "$best_record" ] || return 2
    return 0
}
section() {
    name=$1; file=$2; limit=$3; run=$4; result=$5
    if ! safe_dir "${file%/*}"; then empty_section "$name" unavailable; return; fi
    if [ ! -e "$file" ] && [ ! -L "$file" ]; then
        if [ "$name" = apply ]; then empty_section "$name" unavailable; else empty_section "$name" missing; fi
        return
    fi
    if ! safe_file "$file"; then empty_section "$name" unavailable; return; fi
    size=$(wc -c < "$file") || { empty_section "$name" unavailable; return; }
    case "$size" in ''|*[!0-9]*) empty_section "$name" unavailable; return ;; esac
    state=ok
    [ "$size" -ne 0 ] || state=empty
    [ "$size" -le "$limit" ] || state=shortened
    printf '@NL1 %s %s %s %s\n' "$name" "$state" "$run" "$result" || return 1
    end=ok
    if [ "$state" != empty ]; then
        tail -c "$limit" "$file" || end=unavailable
    fi
    safe_file "$file" || end=unavailable
    after=$(wc -c < "$file" 2>/dev/null) || end=unavailable
    if [ "$state" != shortened ] && [ "${after:-0}" -gt "$limit" ] 2>/dev/null; then end=unavailable; fi
    if [ "$name" = apply ]; then
        safe_dir "$runs" && safe_dir "$best_dir" && read_status "$best_status" &&
            [ "$record" = "$best_record" ] && [ "$after" = "$size" ] || end=unavailable
    fi
    printf '\n@NL1 end %s %s\n' "$name" "$end"
}
printf 'NL1\n' || exit 1
latest_apply; rc=$?
case "$rc" in
    0) section apply "$best_dir/vlan.log" 131072 "$best_run" "$best_state" || exit 1 ;;
    1) empty_section apply missing || exit 1 ;;
    *) empty_section apply unavailable || exit 1 ;;
esac
if safe_dir "$root" && safe_dir "$root/logs"; then
    section manager "$root/logs/vlan_manager.log" 131072 - - || exit 1
    section boot "$root/logs/boot_wrap.log" 65536 - - || exit 1
else
    empty_section manager unavailable && empty_section boot unavailable || exit 1
fi
printf '@NL1 done\n'
REMOTE
}

# Validate framing independently of remote exit status. AWK is byte-oriented
# in the C locale; NUL rejection is separate because old AWK can truncate it.
nl_validate_frame() {
    LC_ALL=C awk '
      function fail(){bad=1;exit 1}
      BEGIN {names[1]="apply";names[2]="manager";names[3]="boot";i=1;mode=0}
      NR==1 {if($0!="NL1")fail();next}
      mode==2 {if(i!=4 || $0!="@NL1 done")fail();mode=3;next}
      mode==3 {fail()}
      mode==0 {
        if(NF!=5 || $1!="@NL1" || $2!=names[i] || $3!~/^(ok|shortened|empty|missing|unavailable)$/ || $0!=$1" "$2" "$3" "$4" "$5)fail()
        state=$3
        if(i==1 && state!~/^(missing|unavailable)$/){if($4!~/^[0-9]+-[0-9]+$/ || length($4)>40 || $5!~/^(complete|failed)$/)fail()}
        else if($4!="-" || $5!="-")fail()
        bytes=0;mode=1;next
      }
      mode==1 && /^@NL1/ {
        if(NF!=4 || $0!=$1" "$2" "$3" "$4 || $1!="@NL1" || $2!="end" || $3!=names[i] || $4!~/^(ok|unavailable)$/)fail()
        n=bytes-1;limit=(i==3?65536:131072)
        if(n<0 || n>limit || (state~/^(empty|missing|unavailable)$/ && n!=0) || ($4=="ok" && state~/^(ok|shortened)$/ && n==0))fail()
        i++;mode=(i==4?2:0);next
      }
      mode==1 {bytes+=length($0)+1;next}
      END {if(bad || mode!=3)exit 1}
    ' "$1"
}

nl_dir() { [ -d "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] && [ -x "$1" ]; }
nl_main_identity() {
    [ "${MERV_NODE_CONTEXT:-0}" = 0 ] && [ ! -e "$MERV_BASE/.is_node" ] && [ ! -L "$MERV_BASE/.is_node" ] &&
    [ -s "$SETTINGS_FILE" ] && [ ! -L "$SETTINGS_FILE" ] &&
    [ "$(json_get_section_value General IS_NODE "$SETTINGS_FILE")" = 0 ]
}
nl_admit() {
    nl_main_identity && nl_dir "${LOGROOT%/*}" && nl_dir "$LOGROOT" && nl_dir "$LOGROOT/node_logs" &&
    nl_dir "$LOGROOT/.node_logs_stage" && [ -L "$PUBLIC_MERV_BASE/tmp/logs/node_logs" ] &&
    [ "$PUBLIC_MERV_BASE/tmp/logs/node_logs" -ef "$LOGROOT/node_logs" ] &&
    nl_dir "$PUBLIC_MERV_BASE/tmp/results/node_log_actions" || return 1
    case "$(merv_update_maintenance_lock_state 2>/dev/null)" in absent|dead|reused) ;; *) return 1 ;; esac
    merv_update_direct_admission_gate && merv_maintenance_recovery_direct_gate
}
# Configuration and pin are independently read before and after the transfer.
# No settings repair, key enrollment, host-key bypass or remote mutation.
nl_target_identity() {
    nl_nodes=$(merv_node_list "$SETTINGS_FILE") || return 1
    nl_ip=$(printf '%s\n' "$nl_nodes" | awk -v n="$nl_slot" '$1==n {print $2}') || return 1
    merv_node_valid_ipv4 "$nl_ip" || return 1
    nl_mac=$(merv_ssh_node_mac "$nl_slot" "$SETTINGS_FILE") || return 1
    nl_port=$(get_node_ssh_port "$SETTINGS_FILE") || return 1
    [ -f "$MERV_SSH_TRUST_FILE" ] && [ ! -L "$MERV_SSH_TRUST_FILE" ] || return 1
    nl_before_digest=$(merv_ssh_trust_file_digest "$MERV_SSH_TRUST_FILE") || return 1
    merv_ssh_require_verified_node "$nl_slot" "$nl_ip" "$nl_port" "$nl_mac" "$nl_ip" || return 1
    nl_fp=$SSH_TRUST_FINGERPRINT
    merv_ssh_trust_fingerprint_valid "$nl_fp" || return 1
    nl_pin_digest=$(merv_ssh_trust_file_digest "$MERV_SSH_TRUST_FILE") || return 1
    [ "$nl_before_digest" = "$nl_pin_digest" ] || return 1
    nl_identity="$nl_ip $nl_mac $nl_port $nl_fp $nl_pin_digest"
}

nl_finish() {
    # All paths are invocation-owned and outside the app runtime except batch.
    if [ -n "${nl_batch:-}" ]; then
        nl_physical=$(pwd -P 2>/dev/null) || nl_physical=
        case "$nl_physical" in
            "$nl_batch"|"$LOGROOT"/.node_logs_clearing.*/"$nl_name")
                if [ "$nl_physical" -ef . ]; then
                    rm -f "NODE$nl_slot.json" 2>/dev/null || :
                    cd / || :
                    rmdir "$nl_physical" 2>/dev/null || :
                fi ;;
        esac
    fi
    if [ -n "${nl_private:-}" ]; then rm -rf "$nl_private" 2>/dev/null || :; fi
    if [ -n "${nl_nonce:-}" ]; then merv_owner_lock_release "$nl_lock" "$nl_nonce" >/dev/null 2>&1 || :; fi
    # Do not publish into a replacement runtime. The directory FD identifies
    # the projection that existed at admission (native /proc FD check needed).
    if [ "$PUBLIC_MERV_BASE/tmp/results/node_log_actions" -ef "/proc/$$/fd/8" ]; then
        node_log_ack "$nl_action" "$nl_status" "$nl_message" "/proc/$$/fd/8" >/dev/null 2>&1 || :
    fi
}
nl_fail() { nl_message=$1; exit 1; }

nl_run() {
    umask 077
    : "${MERV_BASE:=/jffs/addons/mervlan}"
    : "${PUBLIC_MERV_BASE:=/www/user/mervlan}"
    : "${LOGROOT:=/tmp/mervlan_tmp/logs}"
    SETTINGS_FILE="$MERV_BASE/settings/settings.json"
    case "$1:$#" in
        manual:3) nl_slot=$2; nl_token=$3; nl_target=n$nl_slot ;;
        clear:2) nl_slot=; nl_token=$2; nl_target=clear ;;
        *) return 2 ;;
    esac
    nl_action=pulllogs_vlanmgr_${nl_target}_vrt_$nl_token
    . "$MERV_BASE/settings/lib_action_ack.sh" || return 1
    node_log_action_valid "$nl_action" || return 2
    . "$MERV_BASE/settings/lib_json.sh" || return 1
    . "$MERV_BASE/settings/lib_owner_lock.sh" || return 1
    . "$MERV_BASE/settings/lib_update_state.sh" || return 1
    . "$MERV_BASE/settings/lib_maintenance_recovery.sh" || return 1
    nl_main_identity || return 1
    nl_dir "$PUBLIC_MERV_BASE/tmp/results/node_log_actions" || return 1
    exec 8< "$PUBLIC_MERV_BASE/tmp/results/node_log_actions" || return 1
    nl_status=error; nl_message='Node log diagnostic interrupted; cached logs unchanged where possible.'
    nl_batch=; nl_private=; nl_nonce=
    trap 'nl_finish' EXIT
    trap 'exit 1' INT TERM
    nl_admit || nl_fail 'Node log cache unavailable or lifecycle maintenance active.'
    cd "$LOGROOT" || nl_fail 'Node log runtime unavailable.'
    nl_lock=/tmp/mervlan_node_logs.lock
    if ! merv_owner_lock_acquire "$nl_lock" 0 0 node_logs; then
        nl_status=busy; nl_fail 'Node log diagnostic busy or owner unavailable.'
    fi
    nl_nonce=$MERV_LOCK_NONCE
    nl_admit && [ "$LOGROOT" -ef . ] || nl_fail 'Node log runtime changed.'
    if [ "$nl_target" = clear ]; then
        nl_clear_failed=0
        for nl_n in 1 2 3 4 5 6 7 8 9 10; do
            nl_admit && [ "$LOGROOT" -ef . ] || nl_fail 'Cache runtime changed during Clear.'
            rm -f "node_logs/NODE$nl_n.json" || nl_clear_failed=1
        done
        [ "$nl_clear_failed" = 0 ] || nl_fail 'Could not clear all cached logs.'
        nl_status=ok; nl_message='All local node log snapshots cleared.'; return 0
    fi
    # Stage in an already-existing parent; pin its cwd before creating batch.
    cd .node_logs_stage || nl_fail 'Node log staging unavailable.'
    [ "$LOGROOT/.node_logs_stage" -ef . ] || nl_fail 'Node log staging invalidated.'
    nl_name=batch.$nl_nonce
    mkdir "$nl_name" || nl_fail 'Could not reserve node log staging.'
    cd "$nl_name" || nl_fail 'Node log staging invalidated.'
    nl_batch=$LOGROOT/.node_logs_stage/$nl_name
    [ "$nl_batch" -ef . ] || nl_fail 'Node log staging invalidated.'
    set -C
    exec 3> "NODE$nl_slot.json" || nl_fail 'Could not open private staging file.'
    set +C
    nl_private=/tmp/mervlan_node_logs.$nl_nonce
    mkdir "$nl_private" || { nl_private=; nl_fail 'Could not reserve private SSH workspace.'; }
    MERV_NODE_JOB_DIR=$nl_private; MERV_SSH_TMPDIR=$nl_private/ssh; MERV_SSH_HOME=$nl_private/home
    MERV_SSH_CONTEXT_READONLY=1; MERV_SSH_CONTEXT_SETTINGS_FILE=$SETTINGS_FILE
    SSH_KEY=$MERV_BASE/.ssh/vlan_manager; SSH_PUBKEY=$MERV_BASE/.ssh/vlan_manager.pub
    export MERV_NODE_JOB_DIR MERV_SSH_TMPDIR MERV_SSH_HOME MERV_SSH_CONTEXT_READONLY MERV_SSH_CONTEXT_SETTINGS_FILE SSH_KEY SSH_PUBKEY
    . "$MERV_BASE/settings/lib_ssh.sh" || nl_fail 'SSH library unavailable.'
    nl_target_identity || nl_fail 'Node is not configured or pinned SSH trust unavailable.'
    nl_original=$nl_identity
    nl_admit && [ "$nl_batch" -ef . ] || nl_fail 'Node log staging invalidated.'
    nl_command=$(nl_remote_command "$nl_slot") || nl_fail 'Could not construct diagnostic.'
    # Capture producer status explicitly. The child-only file limit bounds
    # the existing timeout fallback stdout/stderr spool as well as local data.
    # 800 units = 400 KiB (512-byte units) or 800 KiB (1024-byte units).
    (
        exec 3>&- 8<&-
        if ulimit -f 800; then
            merv_ssh_stream_stdin "$nl_slot" "$nl_ip" "$nl_command" </dev/null
            nl_ssh_rc=$?
        else nl_ssh_rc=125; fi
        printf '%s %s\n' "$nl_ssh_rc" "${SSH_TRUST_FINGERPRINT:-}" > "$nl_private/producer.rc"
    ) 2>/dev/null | head -c 331777 > "$nl_private/capture"
    nl_consumer=$?
    [ "$nl_consumer" = 0 ] && [ -f "$nl_private/producer.rc" ] &&
        [ "$(cat "$nl_private/producer.rc")" = "0 $nl_fp" ] || nl_fail 'SSH or local capture failed; previous cache retained.'
    nl_capture=$nl_private/capture
    nl_bytes=$(wc -c < "$nl_capture") || nl_fail 'Could not measure capture.'
    [ "$nl_bytes" -le 331776 ] || nl_fail 'Node log transfer exceeded limit.'
    tr -d '\000' < "$nl_capture" > "$nl_private/no-nul" && cmp -s "$nl_capture" "$nl_private/no-nul" || nl_fail 'Invalid binary or unreadable node log frame.'
    [ "$(tail -c 1 "$nl_capture"; printf x)" = "$(printf '\nx')" ] && nl_validate_frame "$nl_capture" || nl_fail 'Invalid or incomplete node log frame.'
    nl_epoch=$(date +%s) || nl_fail 'Could not timestamp snapshot.'
    case "$nl_epoch" in ''|*[!0-9]*) nl_fail 'Invalid timestamp.' ;; esac
    printf 'NL1 manual %s %s %s %s %s %s\n' "$nl_slot" "$nl_ip" "$nl_mac" "$nl_port" "$nl_fp" "$nl_epoch" >&3 &&
        cat "$nl_capture" >&3 || nl_fail 'Could not write staging snapshot.'
    exec 3>&-
    # All writes used the exclusive FD. Recheck the same batch, byte count,
    # provenance, projection and admission before the same-filesystem rename.
    [ "$nl_batch" -ef . ] && [ -f "NODE$nl_slot.json" ] && [ ! -L "NODE$nl_slot.json" ] || nl_fail 'Node log staging invalidated.'
    nl_header=$(printf 'NL1 manual %s %s %s %s %s %s\n' "$nl_slot" "$nl_ip" "$nl_mac" "$nl_port" "$nl_fp" "$nl_epoch")
    [ "$(wc -c < "NODE$nl_slot.json")" -eq "$((nl_bytes+${#nl_header}+1))" ] &&
        [ "$(head -n 1 "NODE$nl_slot.json")" = "$nl_header" ] &&
        tail -n +2 "NODE$nl_slot.json" > "$nl_private/staged-body" && cmp -s "$nl_capture" "$nl_private/staged-body" || nl_fail 'Staging verification failed.'
    nl_target_identity && [ "$nl_original" = "$nl_identity" ] || nl_fail 'Node configuration or pinned trust changed.'
    nl_admit && [ "$nl_batch" -ef . ] || nl_fail 'Node log staging invalidated.'
    nl_dest=$LOGROOT/node_logs/NODE$nl_slot.json
    [ ! -L "$nl_dest" ] && { [ ! -e "$nl_dest" ] || [ -f "$nl_dest" ]; } || nl_fail 'Unsafe cache destination.'
    chmod 644 "NODE$nl_slot.json" || nl_fail 'Could not set cache permissions.'
    # Source is the original absolute batch path, not the still-open cwd.
    # Destination is explicitly the directory; mv cannot nest inside NODEn.json.
    mv -f "$nl_batch/NODE$nl_slot.json" "$LOGROOT/node_logs/" || nl_fail 'Cache publication refused or invalidated.'
    nl_status=ok; nl_message='Historical node logs cached.'
}

# Functions are sourceable for isolated focused fixtures only; normal execution
# always enters nl_run. Tests extract the function region, not a runtime switch.
nl_run "$@"

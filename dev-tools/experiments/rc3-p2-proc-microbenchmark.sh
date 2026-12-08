#!/bin/sh
# Read-only scanner component timings. Run with the device's /bin/sh.
set +x
export LC_ALL=C
rounds=${1:-1}
case "$rounds" in [1-9]|[12][0-9]|30) ;; *) printf 'Use 1 to 30 rounds.\n' >&2; exit 2 ;; esac
[ "$#" -le 1 ] || exit 2
# Match Repair's trap setup without running any cleanup or touching state.
trap ':' 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

regular() { [ -f "$1" ] && [ ! -L "$1" ]; }

# Keep this parser in sync with proc_identity in the published Repair baseline.
proc_identity() {
  local pid="$1" stat="$2/$1/stat" line after IFS=' '
  PROC_START= PROC_STATE=
  case "$pid" in [1-9]*) ;; *) return 1 ;; esac
  case "$pid" in *[!0-9]*) return 1 ;; esac
  regular "$stat" && IFS= read -r line 2>/dev/null <"$stat" || return 1
  case "$line" in "$pid ("*") "*) after=${line##*) } ;; *) return 1 ;; esac
  case "$after" in [RSDZTWtXxKPI]' '*) ;; *) return 1 ;; esac
  PROC_STATE=${after%% *}
  after=${after#* }
  case "$after" in *[!0-9\ -]*) return 1 ;; esac
  set -- $after
  case "${19:-}" in ''|*[!0-9]*) return 1 ;; esac
  case "${19}" in *[1-9]*) ;; *) return 1 ;; esac
  PROC_START=${19}
}

read_clock() {
  IFS=' ' read -r uptime idle </proc/uptime || return 1
  seconds=${uptime%.*} fraction=${uptime#*.}
  case "$seconds" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
  case "$fraction" in [0-9][0-9]) ;; *) return 1 ;; esac
  centiseconds=$((1${fraction} - 100))
}

# Some BusyBox awk builds split on both LF and NUL with the default RS.
# Explicit getline checks its status even after a potentially relevant record.
awk_program='BEGIN { while ((rc = getline) > 0) print $0; if (rc < 0) exit 2 }'
probe_reader() {
  case "$mode" in
    tr_capture) tr '\000' '\n' ;;
    tr_exec) exec tr '\000' '\n' ;;
    awk_capture) awk "$awk_program" ;;
  esac
}

fixture() {
  case "$1" in
    empty) : ;;
    mixed) printf '\000/bin/sh\000\000two words\000line\n\nnext\000\\\t\377\000007\000heal_event.sh\000\000' ;;
    long) printf '%8191s\000%4096s\n\000service-event-handler.sh\000tail' x y ;;
    unterminated) printf '/bin/sh\000heal_event.sh' ;;
  esac
}

probe() {
  actual=$(printf 'one\000two\000' | probe_reader) || return 1
  [ "$actual" = 'one
two' ] || return 1
  for sample in empty mixed long unterminated; do
    expected=$(fixture "$sample" | tr '\000' '\n') || return 1
    actual=$(fixture "$sample" | probe_reader) || return 1
    [ "$actual" = "$expected" ] || return 1
  done
  # ENOTDIR on open and EISDIR on read. A successful empty read passed above.
  if actual=$(probe_reader </dev/null/cmdline) || actual=$(probe_reader </proc); then
    return 1
  fi
}

# Count possible classification work after a successful full read. A writer
# must contain one of these literal names even after ./ or cwd normalization.
count_possible_writers() {
  case "$argv" in *.sh*) sh_hits=$((sh_hits + 1)) ;; *) return ;; esac
  case "$argv" in
    *install.sh*|*uninstall.sh*|*update_mervlan.sh*|*mervlan_manager.sh*|\
    *sync_nodes.sh*|*execute_nodes.sh*|*service-event-handler.sh*|*mervlan_backup.sh*|\
    *mervlan_recover.sh*|*mervlan_boot.sh*|*mervlan_boot_wrap.sh*|*heal_event.sh*|\
    *save_settings.sh*|*hw_probe.sh*|*dropbear_sshkey_gen.sh*) name_hits=$((name_hits + 1)) ;;
  esac
}

skip_exec=0 skip_awk=0
for mode in tr_capture tr_exec awk_capture; do
  if probe 2>/dev/null; then
    printf 'probe=%s result=pass\n' "$mode"
  else
    printf 'probe=%s result=fail\n' "$mode"
    case "$mode" in tr_exec) skip_exec=1 ;; awk_capture) skip_awk=1 ;; esac
  fi
done

for mode in loop subshell_empty tr_empty cat_empty cat_proc tr_direct tr_capture tr_exec awk_capture identity_pair; do
  case "$mode" in
    tr_exec) [ "$skip_exec" -eq 0 ] || continue ;;
    awk_capture) [ "$skip_awk" -eq 0 ] || continue ;;
  esac
  samples=0 failed=0 skipped=0 sh_hits=0 name_hits=0 round=0
  read_clock || exit 1
  started_seconds=$seconds started_centiseconds=$centiseconds
  while [ "$round" -lt "$rounds" ]; do
    for entry in /proc/[0-9]*; do
      pid=${entry##*/}
      cmdline=$entry/cmdline
      if ! regular "$cmdline" || [ ! -r "$cmdline" ]; then
        skipped=$((skipped + 1))
        continue
      fi
      samples=$((samples + 1))
      rc=0
      case "$mode" in
        loop) : ;;
        subshell_empty) argv=$(printf '') ;;
        tr_empty) tr '\000' '\n' </dev/null >/dev/null ;;
        cat_empty) cat </dev/null >/dev/null ;;
        cat_proc) cat <"$cmdline" >/dev/null ;;
        tr_direct) tr '\000' '\n' <"$cmdline" >/dev/null ;;
        tr_capture) argv=$(tr '\000' '\n' 2>/dev/null <"$cmdline") ;;
        tr_exec) argv=$(exec tr '\000' '\n' 2>/dev/null <"$cmdline") ;;
        awk_capture) argv=$(awk "$awk_program" 2>/dev/null <"$cmdline") ;;
        identity_pair) proc_identity "$pid" /proc && proc_identity "$pid" /proc ;;
      esac 2>/dev/null || rc=$?
      if [ "$rc" -ne 0 ]; then
        failed=$((failed + 1))
        continue
      fi
      case "$mode" in tr_capture|tr_exec|awk_capture) count_possible_writers ;; esac
    done
    round=$((round + 1))
  done
  read_clock || exit 1
  elapsed_ms=$(((seconds - started_seconds) * 1000 + (centiseconds - started_centiseconds) * 10))
  printf 'mode=%s rounds=%s elapsed_ms=%s samples=%s failed=%s skipped=%s sh_hits=%s name_hits=%s\n' \
    "$mode" "$rounds" "$elapsed_ms" "$samples" "$failed" "$skipped" "$sh_hits" "$name_hits"
done

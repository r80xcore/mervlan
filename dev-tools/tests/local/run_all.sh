#!/bin/sh
# Maintained local regression gate. Historical deep_audit_*.sh fixtures are
# intentionally excluded; they do not match the *_test.sh glob.

set -u

run_shell_cases() {
	case "${1##*/}" in
		update_sequential_contract_test.sh)
			dash "$1" dash && busybox ash "$1" busybox ;;
		update_m3_terminal_reconciliation_test.sh)
			dash "$1" && busybox ash "$1" && busybox ash "$1" independent ;;
		*) sh "$1" ;;
	esac
}

# Keep the historical exclusions identical for all inventory operations.
maintained_test() {
	[ -f "$1" ] || return 1
	case "${1##*/}" in
		update_r1a_controller_test.sh|rc3_manager_publication_barrier_contract_test.sh) return 1 ;;
	esac
	return 0
}

# Private worker entry point. Keep interpreter variants in one dispatch table.
if [ "$#" -eq 2 ] && [ "$1" = --queue-shell-case ]; then
	case "$2" in */*|"" ) exit 2 ;; *_test.sh) ;; *) exit 2 ;; esac
	_worker_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 2
	maintained_test "$_worker_dir/$2" || exit 2
	run_shell_cases "$_worker_dir/$2"
	exit "$?"
fi

usage() {
	printf '%s\n' 'Usage: run_all.sh [--q=1..20] [--group GROUP]... [--nolog] [--plain] | --rerun [--q=1..20] [--nolog] [--plain] | --check-metadata' >&2
	exit 2
}

# Group selection is optional. No arguments retain the complete gate.
valid_group() {
	case "$1" in
		CORE|SETTINGS|HARDWARE|VLAN|MAC_SHIELD|OBSERVATION|BOOT|HEAL|SSH|NODES|INSTALL|UPDATE|REPAIR|RECOVERY|WEBUI) return 0 ;;
		*) return 1 ;;
	esac
}

JOBS=1
QUEUE_DIR=""
QUEUE_PID=""
QUEUE_SET=0
REQUESTED_GROUPS=""
CHECK_METADATA=0
RERUN=0
LOG_ENABLED=1
PLAIN_MODE=0
LOG_FILE=${MERVLAN_TEST_LOG:-/tmp/mervlan_run_all.log}

while [ "$#" -gt 0 ]; do
	case "$1" in
		--q=*)
			[ "$QUEUE_SET" -eq 0 ] || usage
			JOBS=${1#--q=}
			case "$JOBS" in [1-9]|1[0-9]|20) ;; *) usage ;; esac
			QUEUE_SET=1
			shift
			;;
		--check-metadata)
			[ "$QUEUE_SET" -eq 0 ] || usage
			if [ "$CHECK_METADATA" -ne 0 ] || [ -n "$REQUESTED_GROUPS" ] || [ "$RERUN" -ne 0 ] || \
				[ "$LOG_ENABLED" -ne 1 ] || [ "$PLAIN_MODE" -ne 0 ] || [ "$#" -ne 1 ]; then
				usage
			fi
			CHECK_METADATA=1
			shift
			;;
		--group)
			if [ "$CHECK_METADATA" -ne 0 ] || [ "$RERUN" -ne 0 ] || [ "$#" -lt 2 ]; then
				usage
			fi
			if ! valid_group "$2"; then
				printf 'ERROR: unknown test group: %s\n' "$2" >&2
				exit 2
			fi
			case " $REQUESTED_GROUPS " in
				*" $2 "*) ;;
				*) REQUESTED_GROUPS="${REQUESTED_GROUPS:+$REQUESTED_GROUPS }$2" ;;
			esac
			shift 2
			;;
		--rerun)
			if [ "$CHECK_METADATA" -ne 0 ] || [ "$RERUN" -ne 0 ] || [ -n "$REQUESTED_GROUPS" ]; then
				usage
			fi
			RERUN=1
			shift
			;;
		--nolog)
			if [ "$CHECK_METADATA" -ne 0 ]; then
				usage
			fi
			LOG_ENABLED=0
			shift
			;;
		--plain)
			if [ "$CHECK_METADATA" -ne 0 ]; then
				usage
			fi
			PLAIN_MODE=1
			shift
			;;
		*)
			usage
			;;
	esac
done

# shellcheck disable=SC1007
TEST_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
FAILURES=0
PASSED=0
FAILED_TESTS=""
NL='
'
SKIPS=0
SHELL_COUNT=0
NODE_COUNT=0
TOTAL_TESTS=0
CURRENT_INDEX=0
UI_LIVE=0
UI_DRAWN=0
UI_CURSOR_HIDDEN=0
UI_TITLE=""
UI_COLS=78
UI_BAR_WIDTH=50
START_TIME=0
_NOW_SEC=0
_ELAPSED_STR="00:00"
RC_MARKER="__MERVLAN_RUN_ALL_RC_${$}_"

now_sec() {
	if [ -r /proc/uptime ] && read -r _ns_up _ </proc/uptime 2>/dev/null; then
		_ns_val=${_ns_up%%.*}
		case "$_ns_val" in
			''|*[!0-9]*) ;;
			*) _NOW_SEC=$_ns_val; return 0 ;;
		esac
	fi
	_ns_val=$(date +%s 2>/dev/null || busybox date +%s 2>/dev/null || printf '0\n')
	case "$_ns_val" in
		''|*[!0-9]*) _NOW_SEC=0 ;;
		*) _NOW_SEC=$_ns_val ;;
	esac
}

format_elapsed() {
	_fe_sec=$1
	[ "$_fe_sec" -lt 0 ] && _fe_sec=0
	_fe_h=$((_fe_sec / 3600))
	_fe_m=$(((_fe_sec % 3600) / 60))
	_fe_s=$((_fe_sec % 60))
	if [ "$_fe_h" -gt 0 ]; then
		_ELAPSED_STR=$(printf '%02d:%02d:%02d' "$_fe_h" "$_fe_m" "$_fe_s")
	else
		_ELAPSED_STR=$(printf '%02d:%02d' "$_fe_m" "$_fe_s")
	fi
}

log_timestamp() {
	date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || busybox date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf '0000-00-00 00:00:00\n'
}

ui_cleanup() {
	if [ -n "$QUEUE_PID" ]; then
		kill -TERM "$QUEUE_PID" 2>/dev/null || :
		wait "$QUEUE_PID" 2>/dev/null || :
		QUEUE_PID=""
	fi
	if [ -n "$QUEUE_DIR" ]; then
		rm -rf -- "$QUEUE_DIR"
		QUEUE_DIR=""
	fi
	if [ "$UI_CURSOR_HIDDEN" -eq 1 ]; then
		printf '\033[?25h'
		UI_CURSOR_HIDDEN=0
	fi
	if [ -n "${SHIM_BIN_DIR:-}" ] && [ -d "$SHIM_BIN_DIR" ]; then
		rm -rf -- "$SHIM_BIN_DIR" 2>/dev/null || :
		SHIM_BIN_DIR=""
	fi
}

SHIM_BIN_DIR=""
setup_atomic_mkdir_shim() {
	case "$(mkdir --version 2>/dev/null || printf '')" in
		*[Uu][Uu][Tt][Ii][Ll][Ss]*) ;;
		*) return 0 ;;
	esac
	_ams_mkdir_bin=""
	if [ -x /usr/bin/gnumkdir ]; then
		_ams_mkdir_bin=/usr/bin/gnumkdir
	elif type busybox >/dev/null 2>&1; then
		_ams_mkdir_bin=busybox
	else
		return 0
	fi
	_ams_try=0
	while [ "$_ams_try" -lt 20 ]; do
		_ams_cand="${TMPDIR:-/tmp}/mervlan-run-all-bin.$$.$_ams_try"
		if [ "$_ams_mkdir_bin" = busybox ]; then
			(umask 077; busybox mkdir "$_ams_cand") 2>/dev/null && { SHIM_BIN_DIR="$_ams_cand"; break; }
		else
			(umask 077; "$_ams_mkdir_bin" "$_ams_cand") 2>/dev/null && { SHIM_BIN_DIR="$_ams_cand"; break; }
		fi
		_ams_try=$((_ams_try + 1))
	done
	[ -n "$SHIM_BIN_DIR" ] || return 0
	if [ "$_ams_mkdir_bin" = busybox ]; then
		printf '#!/bin/sh\nexec busybox mkdir "$@"\n' >"$SHIM_BIN_DIR/mkdir" && chmod 700 "$SHIM_BIN_DIR/mkdir" || return 0
	else
		ln -s "$_ams_mkdir_bin" "$SHIM_BIN_DIR/mkdir" || return 0
	fi
	PATH="$SHIM_BIN_DIR:$PATH"
	export PATH
}

trap 'ui_cleanup' 0
trap 'trap "" HUP INT TERM; ui_cleanup; [ "$UI_LIVE" -eq 1 ] && printf "\n"; exit 1' HUP INT TERM

init_log() {
	[ "$LOG_ENABLED" -eq 1 ] || return 0
	if [ -L "$LOG_FILE" ]; then
		printf 'ERROR: refusing to write log through symlink: %s\n' "$LOG_FILE" >&2
		exit 2
	fi
	if ! : >"$LOG_FILE"; then
		printf 'ERROR: unable to write log file: %s\n' "$LOG_FILE" >&2
		exit 2
	fi
}

log_line() {
	[ "$LOG_ENABLED" -eq 1 ] || return 0
	printf '%s\n' "$1" >>"$LOG_FILE"
}

record_failure() {
	FAILURES=$((FAILURES + 1))
	FAILED_TESTS="${FAILED_TESTS}  - $1${NL}"
}

print_failed_tests() {
	[ -n "$FAILED_TESTS" ] || return 0
	printf 'FAILED_TESTS:\n%s' "$FAILED_TESTS"
	if [ "$LOG_ENABLED" -eq 1 ]; then
		printf 'FAILED_TESTS:\n%s' "$FAILED_TESTS" >>"$LOG_FILE"
	fi
}

truncate_line() {
	_tl_text=$1
	_tl_max=$2
	[ "$_tl_max" -lt 4 ] && _tl_max=4
	case "$_tl_text" in
		*[[:cntrl:]]*)
			_TL_OUT=$(printf '%s\n' "$_tl_text" | awk -v max="$_tl_max" '
				{
					gsub(/\033\[[0-9;]*[A-Za-z]/, "")
					gsub(/[\001-\037\177]/, " ")
					gsub(/^[ ]+/, "")
					if (length($0) > max) print substr($0, 1, max - 3) "..."
					else print $0
				}')
			;;
		*)
			if [ "${#_tl_text}" -gt "$_tl_max" ]; then
				_TL_OUT=$(printf '%s\n' "$_tl_text" | awk -v max="$_tl_max" '
					{
						if (length($0) > max) print substr($0, 1, max - 3) "..."
						else print $0
					}')
			else
				_TL_OUT=$_tl_text
			fi
			;;
	esac
}

build_bar() {
	_bb_filled=$1
	_bb_empty=$2
	_bb_out=""
	while [ "$_bb_filled" -ge 8 ]; do
		_bb_out="${_bb_out}########"
		_bb_filled=$((_bb_filled - 8))
	done
	while [ "$_bb_filled" -gt 0 ]; do
		_bb_out="${_bb_out}#"
		_bb_filled=$((_bb_filled - 1))
	done
	while [ "$_bb_empty" -ge 8 ]; do
		_bb_out="${_bb_out}--------"
		_bb_empty=$((_bb_empty - 8))
	done
	while [ "$_bb_empty" -gt 0 ]; do
		_bb_out="${_bb_out}-"
		_bb_empty=$((_bb_empty - 1))
	done
	UI_BAR=$_bb_out
}

ui_init() {
	UI_TITLE=$1
	now_sec
	START_TIME=$_NOW_SEC
	if [ "$PLAIN_MODE" -eq 0 ] && { [ -t 1 ] || [ "${MERVLAN_TEST_FORCE_UI:-0}" = 1 ]; }; then
		UI_LIVE=1
		_cols=""
		if [ -t 1 ] && type stty >/dev/null 2>&1; then
			_stty_sz=$(stty size 2>/dev/null || true)
			_cols=${_stty_sz#* }
		fi
		case "$_cols" in
			''|*[!0-9]*) UI_COLS=78 ;;
			*)
				UI_COLS=$((_cols - 2))
				[ "$UI_COLS" -lt 50 ] && UI_COLS=50
				[ "$UI_COLS" -gt 120 ] && UI_COLS=120
				;;
		esac
		UI_BAR_WIDTH=$((UI_COLS - 8))
		[ "$UI_BAR_WIDTH" -lt 20 ] && UI_BAR_WIDTH=20
		[ "$UI_BAR_WIDTH" -gt 60 ] && UI_BAR_WIDTH=60
		printf '\033[?25l'
		UI_CURSOR_HIDDEN=1
	else
		UI_LIVE=0
	fi
}

ui_draw() {
	[ "$UI_LIVE" -eq 1 ] || return 0
	_ud_status=$1
	_ud_output=$2
	_ud_done=$((PASSED + FAILURES))
	if [ "$TOTAL_TESTS" -gt 0 ]; then
		_ud_pct=$((_ud_done * 100 / TOTAL_TESTS))
		[ "$_ud_pct" -gt 100 ] && _ud_pct=100
	else
		_ud_pct=100
	fi
	_ud_filled=$((_ud_pct * UI_BAR_WIDTH / 100))
	_ud_empty=$((UI_BAR_WIDTH - _ud_filled))
	build_bar "$_ud_filled" "$_ud_empty"
	now_sec
	format_elapsed "$((_NOW_SEC - START_TIME))"

	truncate_line "$UI_TITLE" "$UI_COLS"
	_ud_title=$_TL_OUT
	truncate_line "$_ud_status" "$UI_COLS"
	_ud_status=$_TL_OUT
	truncate_line "$_ud_output" "$((UI_COLS - 8))"
	_ud_output=$_TL_OUT

	[ "$UI_DRAWN" -eq 1 ] && printf '\033[9A'
	printf '\r\033[K%s\n' "$_ud_title"
	printf '\r\033[K%s\n' "$_ud_status"
	printf '\r\033[KOutput: %s\n' "$_ud_output"
	printf '\r\033[K[%s] %3d%%\n' "$UI_BAR" "$_ud_pct"
	printf '\r\033[KPreliminary Results\n'
	printf '\r\033[KReported Pass: %03d\n' "$PASSED"
	printf '\r\033[KReported Fail: %03d\n' "$FAILURES"
	printf '\r\033[KReported Skip: %03d\n' "$SKIPS"
	printf '\r\033[KElapsed Time:  %s\n' "$_ELAPSED_STR"
	UI_DRAWN=1
}

ui_update_output() {
	[ "$UI_LIVE" -eq 1 ] || return 0
	truncate_line "$1" "$((UI_COLS - 8))"
	if [ -n "$_TL_OUT" ]; then
		printf '\033[7A\r\033[KOutput: %s\033[7B\r' "$_TL_OUT"
	fi
	now_sec
	if [ "$_NOW_SEC" != "${_UI_LAST_SEC:-}" ]; then
		_UI_LAST_SEC=$_NOW_SEC
		format_elapsed "$((_NOW_SEC - START_TIME))"
		printf '\033[1A\r\033[KElapsed Time:  %s\033[1B\r' "$_ELAPSED_STR"
	fi
}

ui_finish() {
	[ "$UI_LIVE" -eq 1 ] || return 0
	ui_draw "$(printf 'Completed: %03d/%03d' "$TOTAL_TESTS" "$TOTAL_TESTS")" 'Done.'
	ui_cleanup
	printf '\n'
}

print_summary() {
	_ps_line=$1
	ui_finish
	if [ "$LOG_ENABLED" -eq 1 ]; then
		now_sec
		format_elapsed "$((_NOW_SEC - START_TIME))"
		log_line "[$(log_timestamp)] == COMPLETED (elapsed $_ELAPSED_STR) =="
	fi
	printf '%s\n' "$_ps_line"
	log_line "$_ps_line"
	print_failed_tests
	if [ "$LOG_ENABLED" -eq 1 ]; then
		printf 'LOG_FILE=%s\n' "$LOG_FILE"
	fi
}

run_stream_target() {
	_rst_kind=$1
	_rst_path=$2
	if [ "$UI_LIVE" -eq 0 ] && [ "$LOG_ENABLED" -eq 0 ]; then
		if [ "$_rst_kind" = shell ]; then
			run_shell_cases "$_rst_path"
		else
			node "$_rst_path"
		fi
		return "$?"
	fi

	_rst_log_target=/dev/null
	[ "$LOG_ENABLED" -eq 1 ] && _rst_log_target=$LOG_FILE

	{
		if [ "$_rst_kind" = shell ]; then
			run_shell_cases "$_rst_path" 2>&1
		else
			node "$_rst_path" 2>&1
		fi
		printf '%s%s\n' "$RC_MARKER" "$?"
	} | {
		_rc=1
		while IFS= read -r _line; do
			case "$_line" in
				*"$RC_MARKER"*)
					_tail=${_line##*"$RC_MARKER"}
					case "$_tail" in
						''|*[!0-9]*) ;;
						*)
							_prefix=${_line%"$RC_MARKER"*}
							if [ -n "$_prefix" ]; then
								[ "$LOG_ENABLED" -eq 1 ] && printf '%s\n' "$_prefix" >&3
								if [ "$UI_LIVE" -eq 1 ]; then
									ui_update_output "$_prefix"
								else
									printf '%s\n' "$_prefix"
								fi
							fi
							_rc=$_tail
							continue
							;;
					esac
					;;
			esac
			[ "$LOG_ENABLED" -eq 1 ] && printf '%s\n' "$_line" >&3
			if [ "$UI_LIVE" -eq 1 ]; then
				ui_update_output "$_line"
			else
				printf '%s\n' "$_line"
			fi
		done
		exit "$_rc"
	} 3>>"$_rst_log_target"
	return "$?"
}

run_case() {
	_rc_kind=$1
	_rc_path=$2
	CURRENT_INDEX=$((CURRENT_INDEX + 1))
	if [ "$_rc_kind" = shell ]; then
		SHELL_COUNT=$((SHELL_COUNT + 1))
	else
		NODE_COUNT=$((NODE_COUNT + 1))
	fi

	if [ "$UI_LIVE" -eq 1 ]; then
		ui_draw "$(printf 'Currently running: %03d/%03d %s' "$CURRENT_INDEX" "$TOTAL_TESTS" "${_rc_path##*/}")" '(running...)'
	else
		printf '%s\n' "== $_rc_path =="
	fi
	if [ "$LOG_ENABLED" -eq 1 ]; then
		log_line "[$(log_timestamp)] == $_rc_path =="
	fi

	run_stream_target "$_rc_kind" "$_rc_path"
	_test_rc=$?
	if [ "$_test_rc" -eq 0 ]; then
		PASSED=$((PASSED + 1))
		return 0
	fi
	if [ "$UI_LIVE" -eq 0 ]; then
		printf 'FAIL: %s (exit %s)\n' "$_rc_path" "$_test_rc" >&2
	fi
	log_line "FAIL: $_rc_path (exit $_test_rc)"
	record_failure "${_rc_path##*/} (exit $_test_rc)"
	return 0
}

# Return 0 for a match, 1 for valid nonmatching metadata, 2 for invalid
# metadata. Read only the first ten lines as data; never source the test.
match_group() {
	case "$1" in
		*_test.sh) _mg_prefix='# GROUP=' ;;
		*_test.mjs) _mg_prefix='// GROUP=' ;;
		*) return 2 ;;
	esac
	_mg_tags=$(awk -v prefix="$_mg_prefix" -v ids="$RESOURCE_IDS" '
		BEGIN {
			pp=prefix
			sub(/GROUP=/,"PRIORITY=",pp)
			rank=4
			cp=prefix
			sub(/GROUP=/,"COLLISION=",cp)
			n=split(ids,a)
			for (i=1;i<=n;i++) allowed[a[i]]=1
		}
		NR > 10 { exit }
		/^[ \t]*(#|\/\/)[ \t]*PRIORITY([ \t=]|$)/ {
			if (++pc > 1 || index($0, pp) != 1) invalid=1
			rank=substr($0,length(pp)+1)
			sub(/[ \t]+$/,"",rank)
			if (rank !~ /^[123]$/) invalid=1
		}
		/^[ \t]*(#|\/\/)[ \t]*COLLISION([ \t=]|$)/ {
			cc++
			if (index($0, cp) != 1) invalid=1
			res=substr($0,length(cp)+1)
			sub(/^[ \t]+/,"",res)
			sub(/[ \t]+$/,"",res)
			if (res!="0" && res!="EXCLUSIVE") {
				if (res !~ /^[1-9][0-9]*([ \t]+[1-9][0-9]*)*$/) invalid=1
				n=split(res,r)
				for(i=1;i<=n;i++) if (!(r[i] in allowed) || seen[r[i]]++) invalid=1
			}
		}
		/^[ \t]*(#|\/\/)[ \t]*GROUP([ \t=]|$)/ {
			count++
			if (index($0, prefix) != 1) invalid=1
			else tags=substr($0, length(prefix)+1)
		}
		END {
			sub(/^[ \t]+/, "", tags)
			sub(/[ \t]+$/, "", tags)
			if (cc != 1 || count != 1 || invalid || tags !~ /^[A-Z_]+([ \t]+[A-Z_]+)*$/) exit 1
			print rank ":" res ":" tags
		}' "$1") || {
		printf 'ERROR: missing or invalid GROUP, COLLISION or PRIORITY metadata: %s\n' "$1" >&2
		return 2
	}
	_mg_priority=${_mg_tags%%:*}
	_mg_tags=${_mg_tags#*:}
	_mg_resources=${_mg_tags%%:*}
	_mg_tags=${_mg_tags#*:}
	_mg_match=1
	_mg_seen=""
	# The parser permits only uppercase group tokens and whitespace.
	for _mg_tag in $_mg_tags; do
		if ! valid_group "$_mg_tag"; then
			printf 'ERROR: unknown GROUP metadata %s: %s\n' "$_mg_tag" "$1" >&2
			return 2
		fi
		case " $_mg_seen " in
			*" $_mg_tag "*)
				printf 'ERROR: duplicate GROUP metadata %s: %s\n' "$_mg_tag" "$1" >&2
				return 2 ;;
		esac
		_mg_seen="${_mg_seen:+$_mg_seen }$_mg_tag"
		case " $REQUESTED_GROUPS " in
			*" $_mg_tag "*) _mg_match=0 ;;
		esac
	done
	return "$_mg_match"
}

if [ "$JOBS" -gt 1 ] || [ "$CHECK_METADATA" -eq 1 ] || [ -n "$REQUESTED_GROUPS" ]; then
	RESOURCE_IDS=$(awk '
		/^[ \t]*(#|$)/ { next }
		NF < 3 || $1 !~ /^[1-9][0-9]*$/ || $2 !~ /^[A-Z][A-Z0-9_]*$/ ||
			id[$1]++ || name[$2]++ { exit 1 }
		{ print $1; n++ }
		END { if (!n) exit 1 }
	' "$TEST_DIR/collisions.conf") || {
		printf '%s\n' 'ERROR: invalid or missing collision registry' >&2
		exit 2
	}
fi

if [ "$JOBS" -gt 1 ]; then
	command -v python3 >/dev/null && [ -r "$TEST_DIR/run_queue.py" ] || {
		printf '%s\n' 'ERROR: parallel mode requires python3 and run_queue.py' >&2
		exit 2
	}
	QUEUE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/mervlan-queue.XXXXXXXX") || exit 2
fi

# Validate the complete inventory once, including tests outside the filter.
if [ "$CHECK_METADATA" -eq 1 ] || [ "$JOBS" -gt 1 ] || [ -n "$REQUESTED_GROUPS" ]; then
	_need_node=0
	_metadata_tests=0
	_metadata_errors=0
	for _test_path in "$TEST_DIR"/*_test.sh "$TEST_DIR"/*_test.mjs; do
		maintained_test "$_test_path" || continue
		_metadata_tests=$((_metadata_tests + 1))
		match_group "$_test_path"
		_match=$?
		case "$_match" in
			0|1)
				if [ "$_match" -eq 0 ]; then
					set -- "$@" "$_test_path"
					case "$_test_path" in *_test.mjs) _need_node=1 ;; esac
				elif [ -n "$REQUESTED_GROUPS" ]; then
					SKIPS=$((SKIPS + 1))
				fi
				if [ "$JOBS" -gt 1 ]; then
					printf '%s:%s\n' "$_mg_priority" "$_mg_resources" >"$QUEUE_DIR/${_test_path##*/}" || exit 2
				fi
				;;
			*) _metadata_errors=$((_metadata_errors + 1)) ;;
		esac
	done
	if [ "$_metadata_tests" -eq 0 ]; then
		printf '%s\n' 'ERROR: maintained test inventory is empty' >&2
		_metadata_errors=1
	fi
	if [ "$CHECK_METADATA" -eq 1 ]; then
		printf 'LOCAL_TEST_METADATA_SUMMARY tests=%s errors=%s\n' "$_metadata_tests" "$_metadata_errors"
		[ "$_metadata_errors" -eq 0 ] || exit 2
		exit 0
	fi
	if [ "$_metadata_errors" -ne 0 ]; then
		printf 'ERROR: invalid metadata in %s maintained tests\n' "$_metadata_errors" >&2
		exit 2
	fi
fi

run_selected() {
	if [ "$JOBS" -eq 1 ]; then
		for _test_path do
			case "$_test_path" in
				*_test.sh) run_case shell "$_test_path" ;;
				*_test.mjs) run_case node "$_test_path" ;;
			esac
		done
		return
	fi

	_queue_log=""
	[ "$LOG_ENABLED" -eq 0 ] || _queue_log=$LOG_FILE
	_queue_title=""
	[ "$UI_LIVE" -eq 0 ] || _queue_title=$UI_TITLE
	python3 "$TEST_DIR/run_queue.py" "$JOBS" "$QUEUE_DIR" "$_queue_log" "$_queue_title" "$SKIPS" "$@" &
	QUEUE_PID=$!
	wait "$QUEUE_PID"
	_queue_rc=$?
	QUEUE_PID=""
	[ "$_queue_rc" -eq 0 ] || exit 2
	# Results are returned in selection order, independent of completion order.
	for _test_path do
		case "$_test_path" in
			*_test.sh) SHELL_COUNT=$((SHELL_COUNT + 1)) ;;
			*_test.mjs) NODE_COUNT=$((NODE_COUNT + 1)) ;;
		esac
		IFS= read -r _rc <"$QUEUE_DIR/${_test_path##*/}.rc" || exit 2
		case "$_rc" in
			0) PASSED=$((PASSED + 1)) ;;
			''|*[!0-9]*) exit 2 ;;
			*) record_failure "${_test_path##*/} (exit $_rc)" ;;
		esac
	done
}

setup_atomic_mkdir_shim

if [ "$RERUN" -eq 1 ]; then
	if [ ! -f "$LOG_FILE" ] || [ ! -r "$LOG_FILE" ]; then
		printf 'ERROR: no readable previous log file for --rerun: %s\n' "$LOG_FILE" >&2
		exit 2
	fi
	_rerun_items=$(awk '
		/^LOCAL_TEST_(GROUP_|RERUN_)?SUMMARY / {
			has_summary = 1
			in_failed = 0
			n = 0
			next
		}
		/^FAILED_TESTS:$/ {
			if (has_summary) {
				in_failed = 1
				n = 0
			}
			next
		}
		in_failed {
			if ($0 ~ /^  - /) {
				items[++n] = substr($0, 5)
			} else {
				in_failed = 0
			}
		}
		END {
			if (!has_summary) exit 3
			for (i = 1; i <= n; i++) print items[i]
		}' "$LOG_FILE")
	_rerun_rc=$?
	if [ "$_rerun_rc" -eq 3 ]; then
		printf 'ERROR: log file has no completed run summary: %s\n' "$LOG_FILE" >&2
		exit 2
	elif [ "$_rerun_rc" -ne 0 ]; then
		printf 'ERROR: unable to read failed tests from log: %s\n' "$LOG_FILE" >&2
		exit 2
	fi
	if [ -z "$_rerun_items" ]; then
		printf 'No failed tests recorded in %s; nothing to rerun.\n' "$LOG_FILE"
		exit 0
	fi

	set --
	_rerun_seen=""
	_need_node=0
	_ifs_set=0
	if [ "${IFS+set}" = set ]; then
		_ifs_set=1
		_old_ifs=$IFS
	fi
	set -f
	IFS=$NL
	for _item in $_rerun_items; do
		if [ "$_ifs_set" -eq 1 ]; then IFS=$_old_ifs; else unset IFS; fi
		set +f
		[ -n "$_item" ] || continue
		_name=${_item%% (exit *}
		case "$_name" in
			*/*|*[[:space:]]*)
				printf 'ERROR: failed entry in log is not a runnable test file: %s\n' "$_item" >&2
				exit 2 ;;
			*_test.sh|*_test.mjs) ;;
			*)
				printf 'ERROR: failed entry in log is not a runnable test file: %s\n' "$_item" >&2
				exit 2 ;;
		esac
		_test_path="$TEST_DIR/$_name"
		if ! maintained_test "$_test_path"; then
			printf 'ERROR: failed test from log no longer exists: %s\n' "$_name" >&2
			exit 2
		fi
		case " $_rerun_seen " in
			*" $_name "*) continue ;;
		esac
		_rerun_seen="${_rerun_seen:+$_rerun_seen }$_name"
		set -- "$@" "$_test_path"
		case "$_name" in *_test.mjs) _need_node=1 ;; esac
	done
	if [ "$_ifs_set" -eq 1 ]; then IFS=$_old_ifs; else unset IFS; fi
	set +f

	if [ "$#" -eq 0 ]; then
		printf 'No failed tests recorded in %s; nothing to rerun.\n' "$LOG_FILE"
		exit 0
	fi
	if [ "$_need_node" -eq 1 ] && ! type node >/dev/null 2>&1; then
		printf '%s\n' 'ERROR: Node.js is required for selected tests' >&2
		exit 2
	fi

	TOTAL_TESTS=$#
	init_log
	ui_init 'MerVLAN Rerun Failed Tests'
	if [ "$UI_LIVE" -eq 0 ]; then
		printf 'RERUN_FAILED tests=%s\n' "$#"
	fi
	log_line "RERUN_FAILED tests=$#"
	run_selected "$@"
	print_summary "$(printf 'LOCAL_TEST_RERUN_SUMMARY shell=%s node=%s failures=%s skips=%s' \
		"$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS")"
	[ "$FAILURES" -eq 0 ]
	exit "$?"
fi

if [ -n "$REQUESTED_GROUPS" ]; then
	if [ "$#" -eq 0 ]; then
		printf 'ERROR: no maintained tests match groups: %s\n' "$REQUESTED_GROUPS" >&2
		exit 2
	fi
	if [ "$_need_node" -eq 1 ] && ! type node >/dev/null 2>&1; then
		printf '%s\n' 'ERROR: Node.js is required for selected tests' >&2
		exit 2
	fi

	TOTAL_TESTS=$#
	init_log
	ui_init "MerVLAN Group Test Suite ($REQUESTED_GROUPS)"
	if [ "$UI_LIVE" -eq 0 ]; then
		printf 'SELECTED_GROUPS=%s tests=%s\n' "$REQUESTED_GROUPS" "$#"
	fi
	log_line "SELECTED_GROUPS=$REQUESTED_GROUPS tests=$#"
	run_selected "$@"
	print_summary "$(printf 'LOCAL_TEST_GROUP_SUMMARY groups="%s" shell=%s node=%s failures=%s skips=%s' \
		"$REQUESTED_GROUPS" "$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS")"
	[ "$FAILURES" -eq 0 ]
	exit "$?"
fi

_have_node=0
type node >/dev/null 2>&1 && _have_node=1
for _test_path in "$TEST_DIR"/*_test.sh; do
	maintained_test "$_test_path" || continue
	set -- "$@" "$_test_path"
done
if [ "$_have_node" -eq 1 ]; then
	for _test_path in "$TEST_DIR"/*_test.mjs; do
		maintained_test "$_test_path" || continue
		set -- "$@" "$_test_path"
	done
fi

TOTAL_TESTS=$#
init_log
ui_init 'MerVLAN Full Test Suite'

run_selected "$@"
if [ "$_have_node" -eq 0 ]; then
	if [ "$UI_LIVE" -eq 0 ]; then
		printf '%s\n' 'FAIL: Node.js is required for the complete local gate' >&2
	fi
	log_line 'FAIL: Node.js is required for the complete local gate'
	record_failure 'Node.js missing (required for complete local gate)'
fi

print_summary "$(printf 'LOCAL_TEST_SUMMARY shell=%s node=%s failures=%s skips=%s' \
	"$SHELL_COUNT" "$NODE_COUNT" "$FAILURES" "$SKIPS")"
[ "$FAILURES" -eq 0 ]

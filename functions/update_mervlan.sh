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
#                - File: update_mervlan.sh || version="0.113"                  #
# ============================================================================ #
# - Purpose:    Update the MerVLAN addon in-place while preserving user data.  #
#                                                                              #
# ============================================================================ #
# BEGIN R1A CONTROLLER PRELUDE
# Pin the combined controller before loading installed libraries.
update_m3_cleanup_controller() {
	[ "${_update_private_handoff:-0}" = 1 ] || return 0
	[ "$0" = "$_update_private_dir/controller.sh" ] &&
	[ ! -L "$_update_private_dir" ] && [ -d "$_update_private_dir" ] &&
	[ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
	rm -rf "$_update_private_dir"
}

_update_private_handoff=0
if [ "${1:-}" = "--mervlan-private-controller" ]; then
	[ "$#" -ge 4 ] || { echo "Invalid Update controller handoff" >&2; exit 1; }
	_update_private_dir=$2
	_update_private_source=$3
	case "$_update_private_dir" in
		/tmp/mervlan-update-controller."$$".*) ;;
		*) echo "Invalid Update controller handoff" >&2; exit 1 ;;
	esac
	_update_private_stamp=${_update_private_dir#"/tmp/mervlan-update-controller.$$."}
	case "$_update_private_stamp" in ''|*[!0-9]*) echo "Invalid Update controller handoff" >&2; exit 1 ;; esac
	[ "$0" = "$_update_private_dir/controller.sh" ] &&
		[ ! -L "$_update_private_dir" ] && [ -d "$_update_private_dir" ] &&
		[ ! -L "$0" ] && [ -f "$0" ] && [ -r "$0" ] &&
		[ ! -L "$_update_private_source" ] && [ -f "$_update_private_source" ] &&
		[ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
		cmp -s "$0" "$_update_private_source" || {
		echo "Unverifiable Update controller handoff" >&2; exit 1;
	}
	shift 3
	_update_private_handoff=1
fi

_update_repair_mode=off
_update_repair_seen=0
# Inspect without changing the argument vector; the private exec receives it intact.
for _update_arg do
	case "$_update_arg" in
		--repair) echo "Invalid Repair selector" >&2; exit 1 ;;
		--repair=*)
			[ "$_update_repair_seen" = 0 ] || { echo "Duplicate Repair selector" >&2; exit 1; }
			_update_repair_seen=1
			_update_repair_mode=${_update_arg#--repair=}
			case "$_update_repair_mode" in off|adaptive|full) ;; *) echo "Invalid Repair selector" >&2; exit 1 ;; esac
			;;
		*) ;;
	esac
done
if [ "$_update_private_handoff" = 1 ]; then
	[ "$_update_repair_seen" = 1 ] && [ "$_update_repair_mode" != off ] || {
		echo "Invalid Update controller handoff selector" >&2; exit 1;
	}
	trap 'update_m3_cleanup_controller' EXIT
	# Preparation will check the original script again after the normal cd.
	case "$_update_private_source" in
		/*) ;;
		*) _update_private_source="$(pwd -P)/$_update_private_source" || exit 1 ;;
	esac
elif [ "$_update_repair_mode" != off ]; then
	[ ! -L /tmp ] && [ -d /tmp ] && [ ! -L "$0" ] && [ -f "$0" ] && [ -r "$0" ] || {
		echo "Unsafe Update controller source or temporary root" >&2; exit 1;
	}
	_update_private_stamp=$(date +%s 2>/dev/null) || { echo "Cannot allocate Update controller" >&2; exit 1; }
	case "$_update_private_stamp" in ''|*[!0-9]*) echo "Cannot allocate Update controller" >&2; exit 1 ;; esac
	_update_private_dir=/tmp/mervlan-update-controller.$$.${_update_private_stamp}
	if ! (umask 077; mkdir "$_update_private_dir") 2>/dev/null; then
		echo "Cannot exclusively allocate Update controller directory" >&2; exit 1
	fi
	[ ! -L "$_update_private_dir" ] && [ -d "$_update_private_dir" ] &&
		[ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
		cp "$0" "$_update_private_dir/controller.sh" &&
		[ ! -L "$_update_private_dir/controller.sh" ] &&
		[ -f "$_update_private_dir/controller.sh" ] &&
		cmp -s "$0" "$_update_private_dir/controller.sh" || {
		# Only remove a copy still proven equal to our source; never recurse.
		if [ ! -L "$_update_private_dir" ] && [ -d "$_update_private_dir" ] &&
		   [ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ]; then
			if [ ! -L "$_update_private_dir/controller.sh" ] && [ -f "$_update_private_dir/controller.sh" ] &&
			   cmp -s "$0" "$_update_private_dir/controller.sh"; then
				rm -f "$_update_private_dir/controller.sh" 2>/dev/null || :
			fi
			rmdir "$_update_private_dir" 2>/dev/null || :
		fi
		echo "Could not verify private Update controller" >&2; exit 1;
	}
	# Do not remove this directory here: the re-executed shell still reads the
	# script. An interrupted handoff leaves its private directory for inspection.
	exec /bin/sh "$_update_private_dir/controller.sh" --mervlan-private-controller "$_update_private_dir" "$0" "$@"
	echo "Could not execute private Update controller" >&2
	exit 1
fi
# The shared CLI parser receives the existing arguments without the selector.
for _update_arg do
	shift
	case "$_update_arg" in --repair=*) ;; *) set -- "$@" "$_update_arg" ;; esac
done
# END R1A CONTROLLER PRELUDE
# BEGIN M3 PARENT INITIALIZATION
# A failure after sourcing any library requires terminating the operation.
UPDATE_M3_PARENT_INITIALIZED=0
update_m3_sha256_init() {
	# Select from the same system PATH as the clean target launcher.
	local line provider PATH=/sbin:/bin:/usr/sbin:/usr/bin
	if type sha256sum >/dev/null 2>&1; then
		line=$(printf abc | sha256sum 2>/dev/null) || return 1
		line=${line%% *}
		provider=sum
	elif type openssl >/dev/null 2>&1; then
		line=$(printf abc | openssl dgst -sha256 2>/dev/null) || return 1
		line=${line##* }
		provider=openssl
	else
		return 1
	fi
	[ "$line" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] || return 1
	UPDATE_M3_SHA256_PROVIDER=$provider
	readonly UPDATE_M3_SHA256_PROVIDER
}

update_m3_sha256() {
	local value
	[ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
	case "${UPDATE_M3_SHA256_PROVIDER:-}" in
		sum) value=$(sha256sum "$1" 2>/dev/null) && value=${value%% *} || return 1 ;;
		openssl) value=$(openssl dgst -sha256 "$1" 2>/dev/null) && value=${value##* } || return 1 ;;
		*) return 1 ;;
	esac
	[ "${#value}" -eq 64 ] || return 1
	case "$value" in *[!0123456789abcdef]*) return 1 ;; esac
	printf '%s\n' "$value"
}

update_m3_parent_late_valid() {
	[ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LIB_IDENTITY_LOADED:-}" ] &&
	[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] && [ -n "${LIB_ACTION_LOCK_LOADED:-}" ] &&
	[ -n "${LIB_JSON_LOADED:-}" ] && [ -n "${LIB_SSH_LOADED:-}" ] &&
	[ -n "${LIB_SSH_TRUST_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ] &&
	[ -n "${LIB_RADIO_LOADED:-}" ] && [ -n "${LIB_BACKUP_STATE_LOADED:-}" ] &&
	[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] && [ -n "${LIB_MAINTENANCE_RECOVERY_LOADED:-}" ] &&
	[ -n "${LIB_MERVQT_LOADED:-}" ] || return 1
	for _m3pl_fn in merv_identity_matches merv_owner_lock_acquire merv_action_lock_enter \
		json_get_section_value merv_settings_merge_preserved merv_ssh_exec \
		merv_ssh_preflight_node_lines merv_is_wl_base_radio merv_backup_state_prepare_tree \
		merv_update_journal_write merv_update_combined_read merv_update_combined_transition \
		merv_maintenance_recovery_write merv_dhcp_hold_status \
		info warn error; do
		type "$_m3pl_fn" >/dev/null 2>&1 || return 1
	done
}

# Ordered identities captured before the installed operating environment runs.
update_m3_parent_profile() {
	[ -n "${UPDATE_M3_PARENT_PROFILE:-}" ] &&
	printf '%s\n' "$UPDATE_M3_PARENT_PROFILE"
}

update_m3_parent_initialize() {
	[ "${UPDATE_M3_PARENT_INITIALIZED:-0}" = 0 ] && [ "${_update_private_handoff:-0}" = 1 ] || return 1
	case "${_update_private_dir:-}" in /tmp/mervlan-update-controller."$$".*) ;; *) return 1 ;; esac
	_m3pi_stamp=${_update_private_dir#"/tmp/mervlan-update-controller.$$."}
	case "$_m3pi_stamp" in ''|*[!0-9]*) return 1 ;; esac
	[ "$0" = "$_update_private_dir/controller.sh" ] && [ ! -L "$_update_private_dir" ] &&
	[ -d "$_update_private_dir" ] && [ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
	[ ! -L "$0" ] && [ -f "$0" ] && [ ! -L "${_update_private_source:-}" ] &&
	[ -f "$_update_private_source" ] && cmp -s "$0" "$_update_private_source" || return 1
	: "${MERV_BASE:=/jffs/addons/mervlan}"
	[ ! -L "$MERV_BASE" ] && [ -d "$MERV_BASE" ] && [ ! -L "$MERV_BASE/settings" ] && [ -d "$MERV_BASE/settings" ] || return 1
	# A fresh controller must not use inherited markers or preexisting functions.
	for _m3pi_fn in merv_has merv_identity_matches merv_owner_lock_acquire merv_action_lock_enter \
		json_get_section_value merv_settings_merge_preserved merv_ssh_exec merv_ssh_preflight_node_lines \
		merv_is_wl_base_radio merv_backup_state_prepare_tree merv_update_journal_write \
		merv_maintenance_recovery_write merv_dhcp_hold_status mnj_pool_run merv_mac_push_db_to_nodes; do
		if type "$_m3pi_fn" >/dev/null 2>&1; then return 1; fi
	done
	unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED \
		LIB_ACTION_LOCK_LOADED LIB_JSON_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
		LIB_RADIO_LOADED LIB_BACKUP_STATE_LOADED LIB_MERVQT_LOADED LIB_UPDATE_STATE_LOADED \
		LIB_MAINTENANCE_RECOVERY_LOADED LIB_NODE_JOBS_LOADED LIB_MAC_SHIELD_SNAPSHOT_LOADED
	update_m3_sha256_init || { echo 'SHA-256 provider unavailable or self-test failed' >&2; return 1; }
	_m3pi_dir="$_update_private_dir/parent"
	(umask 077; mkdir "$_m3pi_dir" && mkdir "$_m3pi_dir/settings") 2>/dev/null || return 1
	_m3pi_files='var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh'
	for _m3pi_file in $_m3pi_files; do
		_m3pi_source="$MERV_BASE/settings/$_m3pi_file"
		[ ! -L "$_m3pi_source" ] && [ -f "$_m3pi_source" ] && [ -r "$_m3pi_source" ] || return 1
		_m3pi_size=$(wc -c <"$_m3pi_source" 2>/dev/null | tr -d '[:space:]') || return 1
		case "$_m3pi_size" in ''|*[!0-9]*) return 1 ;; esac
		[ "${#_m3pi_size}" -le 7 ] && [ "$_m3pi_size" -gt 0 ] && [ "$_m3pi_size" -le 1048576 ] || return 1
		cp "$_m3pi_source" "$_m3pi_dir/settings/$_m3pi_file" || return 1
		[ ! -L "$_m3pi_dir/settings/$_m3pi_file" ] && [ -f "$_m3pi_dir/settings/$_m3pi_file" ] &&
		cmp -s "$_m3pi_source" "$_m3pi_dir/settings/$_m3pi_file" || return 1
	done
	# Capture the installed identities once, then check all private copies.
	UPDATE_M3_PARENT_PROFILE=$(
		for file in $_m3pi_files; do
			digest=$(update_m3_sha256 "$MERV_BASE/settings/$file") &&
			[ "$(update_m3_sha256 "$_m3pi_dir/settings/$file")" = "$digest" ] || exit 1
			printf '%s parent settings/%s\n' "$digest" "$file"
		done
	) || return 1
	readonly UPDATE_M3_PARENT_PROFILE
	# var_settings binds paths to live data. Other imports resolve any implicit
	# library source against the private closure, never the installed tree.
	. "$_m3pi_dir/settings/var_settings.sh" || return 1
	_m3pi_live_base=$MERV_BASE
	MERV_BASE=$_m3pi_dir
	for _m3pi_file in lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh; do
		if ! . "$_m3pi_dir/settings/$_m3pi_file"; then MERV_BASE=$_m3pi_live_base; return 1; fi
	done
	MERV_BASE=$_m3pi_live_base
	update_m3_parent_late_valid || return 1
	UPDATE_M3_PARENT_INITIALIZED=1
	readonly UPDATE_M3_PARENT_INITIALIZED
}

update_m3_bind_original_publication() {
	local file digest
	merv_owner_lock_path_chain_safe "$MERV_BASE/functions" &&
	merv_owner_lock_path_chain_safe "$MERV_BASE/settings" || return 1
	UPDATE_M3_ORIGINAL_PUBLICATION=$(
		for file in functions/update_mervlan.sh functions/update_mervlan_repair.manifest \
			functions/mervlan_boot_wrap.sh settings/lib_update_state.sh functions/mervlan_recover.sh \
			functions/update_mervlan_repair.sh functions/mervlan_manager.sh \
			functions/service-event-handler.sh install.sh; do
			[ -s "$MERV_BASE/$file" ] && digest=$(update_m3_sha256 "$MERV_BASE/$file") || exit 1
			# This wrapper fences format 2 even between Repair renames and reboot.
			if [ "$file" = functions/mervlan_boot_wrap.sh ]; then
				[ "$digest" = eaa9504849390f5caf56edc172210ed59169cfc78919934dc0b2bd47e48ecb5c ] || exit 1
			fi
			printf '%s %s\n' "$digest" "$file"
		done
	) || return 1
	readonly UPDATE_M3_ORIGINAL_PUBLICATION
}

update_m3_publication_original_valid() {
	local original=${1:-$UPDATE_ORIGINAL_DIR} file digest
	[ -n "${UPDATE_M3_ORIGINAL_PUBLICATION:-}" ] &&
	merv_owner_lock_path_chain_safe "$original/functions" &&
	merv_owner_lock_path_chain_safe "$original/settings" || return 1
	while IFS=' ' read -r digest file; do
		[ "$(update_m3_sha256 "$original/$file")" = "$digest" ] || return 1
	done <<M3_ORIGINAL_PUBLICATION
$UPDATE_M3_ORIGINAL_PUBLICATION
M3_ORIGINAL_PUBLICATION
	{ [ "$#" -eq 1 ] && [ "$original" = "$MERV_BASE" ] || update_m3_trees_equal "$original" "$MERV_BASE"; }
}
# END M3 PARENT INITIALIZATION
# ================================================== MerVLAN environment setup #
: "${MERV_BASE:=/jffs/addons/mervlan}"
if [ "$_update_private_handoff" = 1 ] && ! update_m3_parent_initialize; then
	echo "Combined Update refused: installed parent generation is unsupported or could not be authenticated" >&2
	exit 1
fi
if { [ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -z "${LOG_SETTINGS_LOADED:-}" ]; } || \
   { [ -z "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LOG_SETTINGS_LOADED:-}" ]; }; then
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_JSON_LOADED LIB_SSH_LOADED LIB_OWNER_LOCK_LOADED
fi
[ -n "${VAR_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/var_settings.sh"
[ -n "${LOG_SETTINGS_LOADED:-}" ] || . "$MERV_BASE/settings/log_settings.sh"
[ -n "${LIB_ACTION_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_action_lock.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the action-lock classifier; refusing update"
  exit 1
}
[ -n "${LIB_JSON_LOADED:-}" ] || . "$MERV_BASE/settings/lib_json.sh"
[ -n "${LIB_SSH_LOADED:-}" ] || . "$MERV_BASE/settings/lib_ssh.sh"
[ -n "${LIB_BACKUP_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_backup_state.sh" 2>/dev/null || {
	error -c cli,vlan "Unable to load the backup-state library; refusing update"
	exit 1
}
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] || . "$MERV_BASE/settings/lib_owner_lock.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the owner-lock library; refusing update"
  exit 1
}
[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" 2>/dev/null || {
  error -c cli,vlan "Unable to load the DHCP/L2 safety library; refusing update"
  exit 1
}
[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] || . "$MERV_BASE/settings/lib_update_state.sh" 2>/dev/null || {
	error -c cli,vlan "Unable to load the Update lifecycle state library; refusing update"
	exit 1
}
[ -n "${LIB_MAINTENANCE_RECOVERY_LOADED:-}" ] || . "$MERV_BASE/settings/lib_maintenance_recovery.sh" 2>/dev/null || {
	error -c cli,vlan "Unable to load the maintenance-recovery library; refusing update"
	exit 1
}
# =========================================== End of MerVLAN environment setup #
if ! cd /tmp 2>/dev/null && ! cd / 2>/dev/null; then
  error -c cli,vlan "Unable to enter a safe temporary directory; refusing update"
  exit 1
fi
if [ -f /usr/sbin/helper.sh ] && ! . /usr/sbin/helper.sh; then
  error -c cli,vlan "Unable to load the router helper library; refusing update"
  exit 1
fi
SSH_NODE_USER=$(get_node_ssh_user)
SSH_NODE_PORT=$(get_node_ssh_port)

update_html_version() {
	_update_html_file="$1"
	_update_html_version=""
	[ -f "$_update_html_file" ] || return 1
	_update_html_version=$(sed -n 's/.*index\.html version="\([^"]*\)".*/\1/p' \
		"$_update_html_file" 2>/dev/null | head -n 1 | tr -d '\r\n')
	[ -n "$_update_html_version" ] || return 1
	case "$_update_html_version" in
		v*) printf '%s\n' "$_update_html_version" ;;
		*) printf 'v%s\n' "$_update_html_version" ;;
	esac
}

update_changelog_version() {
	_update_changelog_file="$1"
	_update_changelog_version=""
	[ -f "$_update_changelog_file" ] || return 1
	_update_changelog_version=$(sed -n 's/^[[:space:]]*mervlan[[:space:]]*\(v[0-9][^[:space:]]*\).*/\1/p' \
		"$_update_changelog_file" 2>/dev/null | head -n 1 | tr -d '\r\n')
	[ -n "$_update_changelog_version" ] || return 1
	printf '%s\n' "$_update_changelog_version"
}

update_channel_label() {
	if [ "${UPDATE_SOURCE:-remote}" = "local" ]; then
		printf '%s\n' 'local archive'
		return 0
	fi
	case "${CHANNEL:-main}" in
		main|main_direct|refs/tags/*) printf '%s\n' 'stable branch' ;;
		dev|refs/heads/dev) printf '%s\n' 'development branch' ;;
		*) printf '%s\n' 'custom branch' ;;
	esac
}

# Run one update child with captured diagnostics while preserving its exact
# return code.  The helper deliberately logs a stage label rather than the
# full command line, so credentials or signed URLs passed as arguments are not
# copied into the router log.  The child output itself is replayed because
# install/rollback scripts often put the actionable reason on stderr.
UPDATE_STEP_SEQ=0
run_update_step() {
	_update_step_name="$1"
	shift
	_update_step_dir="${MERV_UPDATE_STEP_DIR:-/tmp}"
	_update_step_seq=$((UPDATE_STEP_SEQ + 1))
	UPDATE_STEP_SEQ="$_update_step_seq"
	_update_step_capture="$_update_step_dir/mervlan_update_step.${_update_step_seq}.$$"
	mkdir -p "$_update_step_dir" 2>/dev/null || return 1
	: > "$_update_step_capture" 2>/dev/null || return 1
	info -c cli,vlan "Update step start: $_update_step_name"
	"$@" >"$_update_step_capture" 2>&1
	_update_step_rc=$?
	if [ -s "$_update_step_capture" ]; then
		while IFS= read -r _update_step_line; do
			# Avoid replaying common inline credential fields if a child emits one.
			_update_step_safe=$(printf '%s\n' "$_update_step_line" | sed \
				-e 's/[Pp]assword=[^ ]*/password=<redacted>/g' \
				-e 's/[Tt]oken=[^ ]*/token=<redacted>/g')
			info -c cli,vlan "Update step [$_update_step_name]: $_update_step_safe"
		done < "$_update_step_capture"
	fi
	rm -f "$_update_step_capture" 2>/dev/null || \
		warn -c cli,vlan "Update step [$_update_step_name]: capture cleanup failed"
	if [ "$_update_step_rc" -eq 0 ]; then
		info -c cli,vlan "Update step complete: $_update_step_name rc=0"
	else
		error -c cli,vlan "Update step failed: $_update_step_name rc=$_update_step_rc"
	fi
	return "$_update_step_rc"
}

# ========================================================================== #
# GLOBAL UPDATE STATE FLAGS                                                  #
# ========================================================================== #

# Original boot enabled state before teardown (0/1)
PRE_BOOT_ENABLED="0"

# Set to 1 once pre-update teardown of hooks has been performed
TEARDOWN_DONE="0"

# Set to 1 once the temporary full-tree rollback copy has been validated.
BACKUP_READY="0"

# Set to 1 once we start performing destructive operations on $MERV_BASE
DESTRUCTIVE_TOUCHED="0"

# Set to 1 when the main MAC DB was successfully preserved before teardown
MAC_DB_BACKUP_PRESENT="0"

# Non-fatal remote/hardware/reconciliation failures are accumulated so the
# caller sees a truthful partial-success result instead of a clean success.
UPDATE_PARTIAL="0"

# Serialize updates with manual backup, deletion, and restore operations.
UPDATE_MAINTENANCE_LOCK="${MERVLAN_MAINTENANCE_LOCK_OVERRIDE:-${LOCKDIR:-/tmp/mervlan_tmp/locks}/mervlan_maintenance.lock}"
UPDATE_MAINTENANCE_LOCK_OWNED="0"
UPDATE_MAINTENANCE_LOCK_NONCE=""
UPDATE_MAINTENANCE_LOCK_START=""
UPDATE_SIGNAL_HANDLING="0"
UPDATE_ACTIVATION_STARTED="0"
UPDATE_PRESERVE_TMP="0"
UPDATE_PRESERVE_JFFS="0"
UPDATE_NODES_TOUCHED="0"
UPDATE_RUNTIME_RESTORED="0"
UPDATE_JFFS_STAGE=""
UPDATE_JFFS_OLD=""
UPDATE_POOL_ABORT_FAILED="0"
UPDATE_RECOVERY_REQUIRED="0"
# Set readonly only after the private controller and Update owner are checked.
UPDATE_M3_PREPARATION_ENTERED="0"
UPDATE_M3_RETIRABLE_PREPARATION_FAILURE=0
UPDATE_M3_RUNTIME_ATTEMPTED=0
UPDATE_M3_TARGET_RETIRED=0
UPDATE_M3_FLEET=none
UPDATE_M3_ORIGINAL_RESTORED=0
UPDATE_M3_LIFECYCLE_STARTED=0
[ "$_update_private_handoff" = 0 ] || UPDATE_PRESERVE_TMP=1
UPDATE_M3_PREPUBLICATION_READY="0"
UPDATE_M3_REPAIR_INPUT_ATTEMPTED="0"
UPDATE_M3_REPAIR_INPUT_READY="0"
UPDATE_RUN_ID="update-$(date +%s 2>/dev/null || echo 0)-$$"
UPDATE_QUIESCE_ACTIVE="0"
UPDATE_SUCCESS_FINALIZING="0"
UPDATE_RC3_REPAIR_MODE="0"
UPDATE_RC3_REPAIR_ENGINE=""
UPDATE_RC3_REPAIR_REF=""
UPDATE_RC3_REPAIR_BACKUP_PATH=""
UPDATE_RC3_REPAIR_RESULT_FILE=""
UPDATE_RC3_REPAIR_CHILD_ACTIVE="0"
UPDATE_RC3_REPAIR_INPUT=""
UPDATE_RC3_MANAGER_BARRIER_PATH=""
UPDATE_RC3_MANAGER_BARRIER_NONCE=""
UPDATE_RC3_MANAGER_BARRIER_OWNED="0"
UPDATE_RC3_ACTION_BARRIER_PATH=""
UPDATE_RC3_ACTION_BARRIER_NONCE=""
UPDATE_RC3_ACTION_BARRIER_START=""
UPDATE_RC3_ACTION_BARRIER_MODE="none"
UPDATE_RC3_ACTION_BARRIER_RELEASE="0"
UPDATE_RC3_REPAIR_SHA256="587c002f36d1191bbcde4959a0c6d5256494abac522d82af2b8d85d0746856a1"
UPDATE_JFFS_RESERVE_KB="${MERV_UPDATE_JFFS_RESERVE_KB:-5120}"
case "$UPDATE_JFFS_RESERVE_KB" in
	''|*[!0-9]*|0) UPDATE_JFFS_RESERVE_KB="5120" ;;
esac

update_record_phase() {
	_update_phase="$1"
	_update_journal_archive="${UPDATE_RC3_REPAIR_BACKUP_PATH:-$ARCHIVE}"
	[ -n "${UPDATE_RUN_ID:-}" ] || return 0
	if ! merv_update_journal_write \
		"$UPDATE_RUN_ID" "$_update_phase" "${GITHUB_REF:-${CHANNEL:-unknown}}" \
		"${PRE_BOOT_ENABLED:-0}" "${BACKUP_READY:-0}" \
		"${UPDATE_QUIESCE_ACTIVE:-0}" "${UPDATE_ACTIVATION_STARTED:-0}" \
		"${UPDATE_NODES_TOUCHED:-0}" "${2:-none}" \
		"${TMP_BASE:-none}" "${_update_journal_archive:-none}" "${STAGE_DIR:-none}" \
		"${UPDATE_ORIGINAL_DIR:-none}" "${UPDATE_JFFS_STAGE:-none}" \
		"${UPDATE_JFFS_OLD:-none}" "${OLD_VERSION:-unknown}" "${NEW_VERSION:-unknown}"; then
		error -c cli,vlan "Update journal write failed at phase $_update_phase"
		return 1
	fi
	return 0
}

update_wait_for_runtime_idle() {
	_update_idle_max="${1:-${MERV_UPDATE_QUIESCE_WAIT_SEC:-180}}"
	_update_idle_elapsed=0
	case "$_update_idle_max" in ''|*[!0-9]*) return 1 ;; esac
	# This is a safety gate, not a best-effort status display.  If the
	# classifiers are unavailable, the updater cannot prove that runtime work
	# and DHCP/observation handoffs are idle, so it must stop before teardown.
	type merv_owner_lock_state >/dev/null 2>&1 || {
		error -c cli,vlan "Update cannot quiesce safely: runtime lock classifier is unavailable"
		return 1
	}
	type merv_observation_wait_idle >/dev/null 2>&1 || {
		error -c cli,vlan "Update cannot quiesce safely: observation idle classifier is unavailable"
		return 1
	}
	type merv_dhcp_hold_status >/dev/null 2>&1 || {
		error -c cli,vlan "Update cannot quiesce safely: DHCP handoff classifier is unavailable"
		return 1
	}
	type merv_update_maintenance_lock_state >/dev/null 2>&1 || {
		error -c cli,vlan "Update cannot quiesce safely: maintenance lock classifier is unavailable"
		return 1
	}
	_update_maintenance_owned=0
	if type merv_update_owner_context_valid >/dev/null 2>&1 &&
	   merv_update_owner_context_valid; then
		_update_maintenance_owned=1
	elif type merv_maintenance_delegation_valid >/dev/null 2>&1 &&
	     merv_maintenance_delegation_valid; then
		_update_maintenance_owned=1
	fi
	while :; do
		_update_busy="0"
		# The Update parent may inspect the runtime while holding its own
		# authenticated maintenance owner.  Every other caller must classify
		# the exact lock path non-followingly; obstructions and unverifiable
		# records remain busy rather than looking absent through a symlink.
		if [ "$_update_maintenance_owned" -ne 1 ]; then
			_update_maintenance_state=$(merv_update_maintenance_lock_state 2>/dev/null)
			_update_maintenance_state_rc=$?
			[ "$_update_maintenance_state_rc" -eq 0 ] || {
				error -c cli,vlan "Update cannot classify the maintenance owner state"
				return 1
			}
			[ -n "$_update_maintenance_state" ] || {
				error -c cli,vlan "Update received an empty maintenance owner state"
				return 1
			}
			case "$_update_maintenance_state" in
				absent|dead|reused) ;;
				*) _update_busy="1" ;;
			esac
		fi
		for _update_lock in \
			"$LOCKDIR/mervlan_manager.lock" \
			"$LOCKDIR/vlan_event.lock" \
			"$LOCKDIR/execute_nodes.lock" \
			"$LOCKDIR/client_collect.lock" \
			"$LOCKDIR/sync_nodes.lock" \
			"$LOCKDIR/mac_client_meta.lock" \
			"$LOCKDIR/mac_snapshot.lock" \
			"$LOCKDIR/observation/worker.lock"
			do
			ls -ld "$_update_lock" >/dev/null 2>&1 || continue
			_update_lock_state=$(merv_owner_lock_state "$_update_lock" 2>/dev/null)
			_update_lock_state_rc=$?
			[ "$_update_lock_state_rc" -eq 0 ] || {
				error -c cli,vlan "Update cannot classify runtime lock $_update_lock"
				return 1
			}
			case "$_update_lock_state" in
				live) _update_busy="1" ;;
				dead|reused) : ;;
				*) error -c cli,vlan "Update cannot classify runtime lock $_update_lock"; return 1 ;;
				esac
		done
		# The service-event global action lock uses the canonical owner record, but
		# its parent-delegation policy is action-specific. Presence is therefore
		# treated as busy and allowed to drain, while malformed/stale state cannot
		# be mistaken for an idle runtime.
		if ls -ld "$LOCKDIR/mervlan_action.lock" >/dev/null 2>&1; then
			if ! merv_action_lock_parent_owned "$LOCKDIR/mervlan_action.lock"; then
				_update_busy="1"
			fi
		fi
		if ! merv_observation_wait_idle 0 >/dev/null 2>&1; then
			_update_busy="1"
		fi
		# A dangling marker is an obstruction, not an idle runtime. Keep the
		# quiesce gate busy until the marker can be classified authoritatively.
		for _update_shield_marker in \
			"$LOCKDIR/merv_boot_shield.active" \
			"$LOCKDIR/merv_boot_shield.ready" \
			"$LOCKDIR/merv_boot_shield.handoff" \
			"$LOCKDIR/merv_boot_shield.transient.lock" \
			"$LOCKDIR/merv_dhcp_hold.active"
		do
			# ls -ld observes directories, devices, regular files, and dangling
			# links without following them; every such object is busy/unknown.
			if ls -ld "$_update_shield_marker" >/dev/null 2>&1; then
				_update_busy="1"
			fi
		done
		if [ "$_update_busy" = "0" ]; then
			_update_dhcp_status=$(merv_dhcp_hold_status 2>/dev/null)
			_update_dhcp_status_rc=$?
			[ "$_update_dhcp_status_rc" -eq 0 ] || _update_busy="1"
			printf '%s\n' "$_update_dhcp_status" | grep -q '^desired=hold$' && _update_busy="1"
		fi
		[ "$_update_busy" = "0" ] && return 0
		[ "$_update_idle_elapsed" -lt "$_update_idle_max" ] || {
			error -c cli,vlan "Update quiesce timed out after ${_update_idle_max}s while runtime protection was active"
			return 1
		}
		[ $((_update_idle_elapsed % 10)) -eq 0 ] &&
			info -c cli,vlan "Update waiting for active manager/guard work to finish (${_update_idle_elapsed}s/${_update_idle_max}s)"
		sleep 2
		_update_idle_elapsed=$((_update_idle_elapsed + 2))
	done
}

update_preflight_nodes_with_retry() {
	_update_node_max="${MERV_UPDATE_NODE_RETRY_MAX_SEC:-300}"
	_update_node_interval="${MERV_UPDATE_NODE_RETRY_INTERVAL_SEC:-15}"
	case "$_update_node_max" in ''|*[!0-9]*) _update_node_max=300 ;; esac
	case "$_update_node_interval" in ''|*[!0-9]*) _update_node_interval=15 ;; esac
	[ "$_update_node_interval" -gt 0 ] 2>/dev/null || _update_node_interval=1
	_update_node_elapsed=0
	_update_node_attempt=1
	while :; do
		if "${1:-merv_ssh_preflight_configured_nodes}"; then
			info -c cli,vlan "Update node preflight passed on attempt $_update_node_attempt"
			return 0
		fi
		_update_node_reason="${MERV_SSH_LAST_REASON:-${MERV_SSH_TRUST_LAST_REASON:-preflight-failed}}"
		_update_node_detail="${MERV_SSH_LAST_DETAIL:-${MERV_SSH_TRUST_LAST_REASON:-complete node preflight failed}}"
		case "$_update_node_reason" in
			unreachable|timeout|refused|no-route)
				if [ "$_update_node_elapsed" -ge "$_update_node_max" ] 2>/dev/null; then
					error -c cli,vlan "Update node preflight exhausted its ${_update_node_max}s retry window: $_update_node_detail"
					return 1
				fi
				_update_node_sleep=$((_update_node_max - _update_node_elapsed))
				[ "$_update_node_interval" -lt "$_update_node_sleep" ] && _update_node_sleep="$_update_node_interval"
				info -c cli,vlan "Update node preflight transient failure ($_update_node_reason); retrying in ${_update_node_sleep}s (elapsed ${_update_node_elapsed}s/${_update_node_max}s)"
				sleep "$_update_node_sleep"
				_update_node_elapsed=$((_update_node_elapsed + _update_node_sleep))
				_update_node_attempt=$((_update_node_attempt + 1))
				;;
			*)
				error -c cli,vlan "Update node preflight stopped without retry: $_update_node_detail (reason=$_update_node_reason)"
				return 1
				;;
		esac
	done
}

restore_update_original_tree() {
	case "$MERV_BASE" in /|/jffs|/jffs/addons|/tmp|'') return 1 ;; esac
	if [ -n "${UPDATE_JFFS_OLD:-}" ] && [ -d "$UPDATE_JFFS_OLD" ]; then
		if [ -d "$MERV_BASE" ]; then
			[ -n "${UPDATE_JFFS_STAGE:-}" ] || return 1
			if ! rm -rf "$UPDATE_JFFS_STAGE" 2>/dev/null; then return 1; fi
			mv "$MERV_BASE" "$UPDATE_JFFS_STAGE" 2>/dev/null || return 1
		fi
		if ! mv "$UPDATE_JFFS_OLD" "$MERV_BASE" 2>/dev/null; then
			if [ -d "$UPDATE_JFFS_STAGE" ] && ! mv "$UPDATE_JFFS_STAGE" "$MERV_BASE" 2>/dev/null; then
				UPDATE_PRESERVE_JFFS="1"
			fi
			return 1
		fi
		if ! rm -rf "$UPDATE_JFFS_STAGE" 2>/dev/null; then
			UPDATE_PRESERVE_JFFS="1"
			return 1
		fi
	elif [ -n "${UPDATE_ORIGINAL_DIR:-}" ] && [ -d "$UPDATE_ORIGINAL_DIR" ]; then
		if [ -d "$MERV_BASE" ] && ! rm -rf "$MERV_BASE" 2>/dev/null; then return 1; fi
		cp -pR "$UPDATE_ORIGINAL_DIR" "$MERV_BASE" 2>/dev/null || return 1
	else
		return 1
	fi
	[ -f "$MERV_BASE/settings/settings.json" ] || return 1
	if [ -x "$MERV_BASE/uninstall.sh" ] && [ -x "$MERV_BASE/install.sh" ]; then
		run_update_step "rollback public uninstall" env MERV_UPDATE_OWNER=1 sh "$MERV_BASE/uninstall.sh" reinstall || return 1
		run_update_step "rollback public install" env MERV_UPDATE_OWNER=1 sh "$MERV_BASE/install.sh" reinstall || return 1
	fi
	if [ -x "$MERV_BASE/functions/mervlan_boot.sh" ]; then
		run_update_step "rollback setupenable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$MERV_BASE/functions/mervlan_boot.sh" setupenable || return 1
		if [ "${PRE_BOOT_ENABLED:-0}" = "1" ]; then
			run_update_step "rollback enable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$MERV_BASE/functions/mervlan_boot.sh" enable || return 1
		else
			run_update_step "rollback disable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$MERV_BASE/functions/mervlan_boot.sh" disable || return 1
		fi
	fi
	UPDATE_ACTIVATION_STARTED="0"
	UPDATE_RUNTIME_RESTORED="1"
	return 0
}

# ========================================================================== #
# CENTRAL FAILURE / ROLLBACK HANDLER                                         #
# ========================================================================== #
update_mark_recovery_required() {
	UPDATE_RECOVERY_REQUIRED="1"
	UPDATE_PRESERVE_TMP="1"
	UPDATE_PRESERVE_JFFS="1"
}

update_m3_preparation_unresolved() {
	# Only the authenticated coordinator can set this readonly marker. Do not
	# discard evidence if the owner or run later becomes inconsistent.
	[ "${UPDATE_M3_PREPARATION_ENTERED:-0}:${UPDATE_M3_TARGET_RETIRED:-0}:${UPDATE_M3_ORIGINAL_RESTORED:-0}" = 1:0:0 ]
}

fail_update() {
	block="$1"
	shift
	detail="$*"

	if [ "${_update_private_handoff:-0}" = 1 ]; then
		# The combined controller never uses the ordinary rollback or journal.
		error -c cli,vlan "Combined Update failed in stage $block. $detail"
		exit 1
	fi

	if [ "${UPDATE_M3_TARGET_RETIRED:-0}" = 1 ]; then
		[ -z "$detail" ] || error -c cli,vlan "$detail"
		exit 1
	fi

	# Rejected pre-admission invocations are not allowed to write an Update
	# journal, quiesce state, rollback marker, or recovery result belonging to a
	# different transaction. The canonical owner is the lifecycle authority.
	if [ "${UPDATE_MAINTENANCE_LOCK_OWNED:-0}" != "1" ]; then
		[ -n "$detail" ] && error -c cli,vlan "$detail"
		error -c cli,vlan "Update rejected before maintenance admission; no lifecycle state was changed"
		exit 1
	fi

	restored_tree="0"
	restore_attempted="0"
	_update_m3_preserve_failure=0
	if update_m3_preparation_unresolved; then
		# Retain the journal and original identity at its current boundary.
		_update_m3_preserve_failure=1
		update_mark_recovery_required
	else
		update_record_phase "failed-$block" "${detail:-none}" || UPDATE_PRESERVE_JFFS="1"
	fi

	[ -n "$detail" ] && error -c cli,vlan "$detail"

	if [ "$_update_m3_preserve_failure" != 1 ] && [ "$DESTRUCTIVE_TOUCHED" = "1" ] && [ "$BACKUP_READY" = "1" ] && \
	   { { [ -n "${UPDATE_JFFS_OLD:-}" ] && [ -d "$UPDATE_JFFS_OLD" ]; } || \
	     { [ -n "${UPDATE_ORIGINAL_DIR:-}" ] && [ -d "$UPDATE_ORIGINAL_DIR" ]; }; }; then
	restore_attempted="1"
		info -c cli,vlan "Restoring the pre-update MerVLAN installation"
		if restore_update_original_tree; then
			restored_tree="1"
		else
			update_mark_recovery_required
		fi
	fi

	# Restore the main MAC DB if it was preserved before teardown.
	# Do this before re-applying hooks so the DB exists when nodeenable runs.
	if [ "$_update_m3_preserve_failure" != 1 ] && [ "${MAC_DB_BACKUP_PRESENT:-0}" = "1" ] && type restore_main_mac_db_after_update >/dev/null 2>&1; then
		if ! restore_main_mac_db_after_update; then
			UPDATE_PRESERVE_TMP="1"
			error -c cli,vlan "Rollback could not restore the preserved main MAC Shield database"
		fi
	fi

	# restore_update_original_tree performs the public/runtime reconciliation.
	# Do not run install/uninstall a second time here: duplicate reprovisioning
	# was both unnecessary and disruptive on embedded routers.

	# A successful tree rollback already reconciled the main router exactly once.
	# Only repair the pre-swap tree here when teardown happened without a swap.
	if [ "$_update_m3_preserve_failure" != 1 ] && [ "$restored_tree" != "1" ] && [ "$TEARDOWN_DONE" = "1" ] && \
	   [ -n "${BOOT_SCRIPT:-}" ] && [ -x "$BOOT_SCRIPT" ]; then
		_update_recovery_hooks_ok=1
		info -c cli,vlan "Re-applying MerVLAN hooks to original state"
		if ! run_update_step "rollback main setupenable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" setupenable; then
			UPDATE_PRESERVE_TMP="1"
			_update_recovery_hooks_ok=0
			error -c cli,vlan "Rollback could not reapply the original main hooks"
		fi
		if [ "$PRE_BOOT_ENABLED" = "1" ]; then
			if ! run_update_step "rollback main enable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" enable; then
				UPDATE_PRESERVE_TMP="1"
				_update_recovery_hooks_ok=0
				error -c cli,vlan "Rollback could not restore the original enabled boot state"
			fi
		else
			if ! run_update_step "rollback main disable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" disable; then
				UPDATE_PRESERVE_TMP="1"
				_update_recovery_hooks_ok=0
				error -c cli,vlan "Rollback could not restore the original disabled boot state"
			fi
		fi
		[ "$_update_recovery_hooks_ok" = "1" ] && UPDATE_RUNTIME_RESTORED="1"
	fi

	# If any node activation was attempted, put configured nodes back on the
	# restored source tree as well. The sync implementation stages and verifies
	# each node independently; an unreachable node keeps its last working tree.
	if [ "$restored_tree" = "1" ] && [ "$UPDATE_NODES_TOUCHED" = "1" ] && \
	   ssh_keys_effectively_installed && has_configured_nodes && [ -x "$MERV_BASE/functions/sync_nodes.sh" ]; then
		info -c cli,vlan "Rolling configured nodes back to the restored main-router version"
		if ! run_update_step "rollback node synchronization" env MERV_UPDATE_OWNER=1 MERV_MAINTENANCE_SYNC=1 sh "$MERV_BASE/functions/sync_nodes.sh"; then
			UPDATE_PRESERVE_TMP="1"
			error -c cli,vlan "Rollback could not synchronize the restored tree to every configured node"
		fi
		if [ "$PRE_BOOT_ENABLED" = "1" ]; then
			if ! run_update_step "rollback node enable" env MERV_UPDATE_OWNER=1 sh "$MERV_BASE/functions/mervlan_boot.sh" enable; then
				UPDATE_PRESERVE_TMP="1"
				error -c cli,vlan "Rollback could not restore enabled boot state on every configured node"
			fi
		else
			if ! run_update_step "rollback node disable" env MERV_UPDATE_OWNER=1 sh "$MERV_BASE/functions/mervlan_boot.sh" disable; then
				UPDATE_PRESERVE_TMP="1"
				error -c cli,vlan "Rollback could not restore disabled boot state on every configured node"
			fi
		fi
	fi

	# Now safe to remove the temporary user-data backup
	if [ "$_update_m3_preserve_failure" != 1 ] && [ -n "$BACKUP_DIR" ] && [ -d "$BACKUP_DIR" ] && ! rm -rf "$BACKUP_DIR" 2>/dev/null; then
		UPDATE_PRESERVE_TMP="1"
		error -c cli,vlan "Rollback could not remove the temporary user-data backup at $BACKUP_DIR"
	fi
	if [ "$UPDATE_RECOVERY_REQUIRED" != "1" ] && \
	   { [ "$restored_tree" = "1" ] || [ "$TEARDOWN_DONE" != "1" ] || [ "$UPDATE_RUNTIME_RESTORED" = "1" ]; }; then
		if merv_update_quiesce_clear; then
			UPDATE_QUIESCE_ACTIVE="0"
			# A recovered failure must not depend on another JFFS write. When the
			# original failure was low space, rewriting a recovered phase can fail
			# and leave the previous active journal blocking heal forever. The
			# completed rollback is the durable recovery fact; remove the journal
			# directly and retain it only if that removal itself fails.
			if merv_update_journal_clear; then
				info -c cli,vlan "Update recovery completed; lifecycle journal cleared"
			else
				UPDATE_PRESERVE_JFFS="1"
				error -c cli,vlan "Update recovery completed but lifecycle journal cleanup failed"
			fi
		else
			UPDATE_PRESERVE_JFFS="1"
			error -c cli,vlan "Update failure left the maintenance-quiesce marker in place"
		fi
	fi

	if [ "$restored_tree" = "1" ]; then
		error -c cli,vlan "Update failed in stage: $block (backup restored)"
	elif [ "$restore_attempted" = "1" ]; then
		UPDATE_PRESERVE_TMP="1"
		error -c cli,vlan "Update failed in stage: $block (backup restore failed)"
	elif [ "$_update_m3_preserve_failure" = 1 ]; then
		error -c cli,vlan "Update preparation failed in stage: $block (recovery evidence retained)"
	else
		error -c cli,vlan "Update failed in stage: $block (no backup restore needed)"
	fi
	type log_maintain_all >/dev/null 2>&1 && log_maintain_all
	exit 1
}
# ========================================================================== #
# PATHS & CONSTANTS                                                          #
# ========================================================================== #

# Central temporary root for MerVLAN operations (RAM)
readonly TMP_DIR="${MERVLAN_TMP_ROOT_OVERRIDE:-/tmp/mervlan_tmp}"
readonly TMP_BASE="$TMP_DIR/updates.$$"

readonly ARCHIVE="$TMP_BASE/mervlan.tar.gz"
readonly RAW_ARCHIVE="$TMP_BASE/mervlan.tar"
readonly STAGE_DIR="$TMP_BASE/stage"
readonly BACKUP_DIR="$TMP_BASE/backup"
readonly UPDATE_ORIGINAL_DIR="$TMP_BASE/original"
readonly UPDATE_BACKUP_SOURCE_DIR="$TMP_BASE/preupdate-source"
readonly SYNC_SCRIPT="$FUNCDIR/sync_nodes.sh"

# Staging directory for node MAC shield db files during node updates (RAM)
readonly NODE_DB_STAGE="$TMP_DIR/node_db_stage"

# Persistent backup root on flash (for rollback archives)
# Example (default): /jffs/addons/mervlan_backups
MERVLAN_BACKUP_DIR="${MERV_BASE%/*}/mervlan_backups"
UPDATE_JFFS_STAGE="$MERVLAN_BACKUP_DIR/.mervlan.new.$$"
UPDATE_JFFS_OLD="$MERVLAN_BACKUP_DIR/.mervlan.old.$$"
MERV_MAINTENANCE_RECOVERY_ROOT="$MERVLAN_BACKUP_DIR"
MERV_MAINTENANCE_RECOVERY_MARKER="$MERVLAN_BACKUP_DIR/.mervlan.recovery"
[ -n "${LIB_MAINTENANCE_RECOVERY_LOADED:-}" ] || . "$MERV_BASE/settings/lib_maintenance_recovery.sh" 2>/dev/null || {
	error -c cli,vlan "Unable to load durable maintenance-recovery state; refusing update"
	exit 1
}
readonly UPDATE_UNDO_ROOT="${MERVLAN_UNDO_DIR_OVERRIDE:-$TMP_DIR/undo}"
readonly UPDATE_UNDO_MARKER="$UPDATE_UNDO_ROOT/update.meta"

update_remove_jffs_stage() {
	_update_stage_path="$1"
	[ -n "$_update_stage_path" ] || return 0
	case "$_update_stage_path" in
		"$MERVLAN_BACKUP_DIR"/.mervlan.new.*|"$MERVLAN_BACKUP_DIR"/.mervlan.old.*)
			if ! ls -ld "$_update_stage_path" >/dev/null 2>&1; then
				[ -d "$MERVLAN_BACKUP_DIR" ] && [ -r "$MERVLAN_BACKUP_DIR" ] && [ -x "$MERVLAN_BACKUP_DIR" ] || return 1
				return 0
			fi
			[ ! -L "$_update_stage_path" ] && [ -d "$_update_stage_path" ] || return 1
			rm -rf "$_update_stage_path" 2>/dev/null
			;;
		*) return 1 ;;
	esac
}

update_path_absent_authoritative() {
	_update_absent_path="$1"
	ls -ld "$_update_absent_path" >/dev/null 2>&1 && return 1
	_update_absent_parent=${_update_absent_path%/*}
	[ -n "$_update_absent_parent" ] || _update_absent_parent=/
	while :; do
		if ls -ld "$_update_absent_parent" >/dev/null 2>&1; then
			[ ! -L "$_update_absent_parent" ] && [ -d "$_update_absent_parent" ] &&
				[ -r "$_update_absent_parent" ] && [ -x "$_update_absent_parent" ] || return 1
			return 0
		fi
		[ "$_update_absent_parent" != / ] || return 1
		_update_absent_parent=${_update_absent_parent%/*}
		[ -n "$_update_absent_parent" ] || _update_absent_parent=/
	done
}

update_cleanup_files() {
	_update_cleanup_file_failed=0
	for _update_cleanup_file in "$@"; do
		[ -n "$_update_cleanup_file" ] || continue
		if ! ls -ld "$_update_cleanup_file" >/dev/null 2>&1; then
			update_path_absent_authoritative "$_update_cleanup_file" || {
				warn -c cli,vlan "Could not classify missing update temporary file $_update_cleanup_file"
				_update_cleanup_file_failed=1
			}
			continue
		fi
		[ ! -L "$_update_cleanup_file" ] && [ -f "$_update_cleanup_file" ] || {
			warn -c cli,vlan "Unexpected update temporary path object $_update_cleanup_file"
			_update_cleanup_file_failed=1
			continue
		}
		if ! rm -f "$_update_cleanup_file" 2>/dev/null; then
			warn -c cli,vlan "Could not remove update temporary file $_update_cleanup_file"
			_update_cleanup_file_failed=1
		fi
	done
	[ "$_update_cleanup_file_failed" -eq 0 ]
}

update_cleanup_tree() {
	_update_cleanup_tree_path="$1"
	[ -n "$_update_cleanup_tree_path" ] || return 0
	if ! ls -ld "$_update_cleanup_tree_path" >/dev/null 2>&1; then
		update_path_absent_authoritative "$_update_cleanup_tree_path" || return 1
		return 0
	fi
	[ ! -L "$_update_cleanup_tree_path" ] && [ -d "$_update_cleanup_tree_path" ] || return 1
	if ! rm -rf "$_update_cleanup_tree_path" 2>/dev/null; then
		warn -c cli,vlan "Could not remove update temporary tree $_update_cleanup_tree_path"
		return 1
	fi
	return 0
}

# Keep the downloaded source snapshot separate from the addon payload.  Git
# branches contain developer documentation, test fixtures, evidence, and
# historical archives that must never become part of the JFFS activation tree.
# Development refs may carry only the two executable router-side tools used by
# the explicit development Sync Nodes workflow.
update_filter_source_tree() {
	_update_payload_root="$1"
	_update_payload_keep="$TMP_BASE/.dev-tools-keep.$$"
	[ -d "$_update_payload_root" ] || return 1
	UPDATE_PAYLOAD_DEV_TOOLS="0"
	_update_keep_dev_tools="0"
	# Remote refs retain the historical branch policy: development/custom
	# branches may carry the two router-side tools, while main and every tag
	# remain runtime-only payloads. Local archives have no trustworthy ref
	# variable (and codeload root names are not stable), so qualify them from
	# the staged target's validated development changelog version. An arbitrary
	# local tarball therefore cannot opt into developer tooling merely by being
	# supplied through the local CLI.
	if [ "${UPDATE_SOURCE:-remote}" = "remote" ] &&
	   [ "${GITHUB_REF:-}" != "refs/heads/main" ] &&
	   [ "${GITHUB_REF#refs/tags/}" = "${GITHUB_REF}" ]; then
		_update_keep_dev_tools="1"
	elif [ "${UPDATE_SOURCE:-remote}" = "local" ]; then
		_update_local_version=$(update_changelog_version "$_update_payload_root/changelog.txt" 2>/dev/null || printf '')
		case "$_update_local_version" in
			v*-dev|v*-dev.*|v*-dev-*)
				_update_keep_dev_tools="1"
				;;
		esac
	fi
	if [ "$_update_keep_dev_tools" = "1" ]; then
		mkdir -p "$_update_payload_keep/dev-tools/tests/router" \
			"$_update_payload_keep/dev-tools/safety" 2>/dev/null || return 1
		if [ -f "$_update_payload_root/dev-tools/tests/router/mervlan_selftest.sh" ]; then
			cp -p "$_update_payload_root/dev-tools/tests/router/mervlan_selftest.sh" \
				"$_update_payload_keep/dev-tools/tests/router/mervlan_selftest.sh" 2>/dev/null || return 1
			UPDATE_PAYLOAD_DEV_TOOLS="1"
		fi
		if [ -f "$_update_payload_root/dev-tools/safety/mervlan_live_test_guard.sh" ]; then
			cp -p "$_update_payload_root/dev-tools/safety/mervlan_live_test_guard.sh" \
				"$_update_payload_keep/dev-tools/safety/mervlan_live_test_guard.sh" 2>/dev/null || return 1
			UPDATE_PAYLOAD_DEV_TOOLS="1"
		fi
	fi
	rm -rf "$_update_payload_root/dev-tools" \
		"$_update_payload_root/.agent" "$_update_payload_root/.agents" \
		"$_update_payload_root/.github/copilot-instructions.md" \
		"$_update_payload_root/functions/sync_nodes.sh.bak" \
		"$_update_payload_root/functions/wireless_backhaul.sh" \
		"$_update_payload_root/roadmap.txt" \
		"$_update_payload_root/puppeteer-config.json" 2>/dev/null || return 1
	if [ "$UPDATE_PAYLOAD_DEV_TOOLS" = "1" ]; then
		cp -pR "$_update_payload_keep/dev-tools" "$_update_payload_root/dev-tools" 2>/dev/null || return 1
	fi
	rm -rf "$_update_payload_keep" 2>/dev/null || return 1
	return 0
}

update_tree_valid() {
	_update_tree="$1"
	ls -ld "$_update_tree" >/dev/null 2>&1 && [ ! -L "$_update_tree" ] && [ -d "$_update_tree" ] || return 1
	for _update_required in install.sh uninstall.sh changelog.txt mervlan.asp \
		functions/update_mervlan.sh functions/mervlan_boot.sh \
		functions/mervlan_wan.sh \
		settings/settings.json www/index.html
	do
		[ ! -L "$_update_tree/$_update_required" ] && [ -f "$_update_tree/$_update_required" ] || return 1
	done
	[ -x "$_update_tree/functions/mervlan_wan.sh" ] || return 1
	return 0
}

# CORE STAGE VALIDATOR BEGIN
# Core payload validation is deliberately shared by the normal activation path
# and local-archive regression harnesses. Optional files remain informational.
update_stage_core_valid() {
	_update_stage_root="$1"
	_update_stage_missing=0
	[ ! -L "$_update_stage_root" ] && [ -d "$_update_stage_root" ] || return 1
	for _update_stage_required in $CORE_STAGE_FILES; do
		if [ -L "$_update_stage_root/$_update_stage_required" ] || [ ! -f "$_update_stage_root/$_update_stage_required" ]; then
			warn -c cli,vlan "Missing core file in stage: $_update_stage_required"
			_update_stage_missing=1
		fi
	done
	for _update_stage_dir in $CORE_STAGE_DIRS; do
		if [ -L "$_update_stage_root/$_update_stage_dir" ] || [ ! -d "$_update_stage_root/$_update_stage_dir" ]; then
			warn -c cli,vlan "Missing core directory in stage: $_update_stage_dir/"
			_update_stage_missing=1
		fi
	done
	[ "$_update_stage_missing" -eq 0 ]
}
# CORE STAGE VALIDATOR END

update_reconcile_stale_stages() {
	if merv_update_journal_requires_safe_boot; then
		warn -c cli,vlan "An incomplete or malformed Update recovery record protects staged trees; recovery is required before another Update"
		return 1
	fi
	merv_maintenance_recovery_read
	_update_recovery_state_rc=$?
	case "$_update_recovery_state_rc:${MERV_MAINTENANCE_RECOVERY_STATUS:-unknown}" in
		0:active)
			# A prepared marker with no displaced old tree is the one known
			# abandoned pre-activation state shared with Backup/Recovery.
			_update_recovery_old_absent=0
			if ! ls -ld "$MERV_MAINTENANCE_RECOVERY_OLD" >/dev/null 2>&1 &&
			   [ -d "$MERV_MAINTENANCE_RECOVERY_ROOT" ] &&
			   [ -r "$MERV_MAINTENANCE_RECOVERY_ROOT" ] &&
			   [ -x "$MERV_MAINTENANCE_RECOVERY_ROOT" ]; then
				_update_recovery_old_absent=1
			fi
			if [ "$MERV_MAINTENANCE_RECOVERY_PHASE" = "prepared" ] && \
			   [ "$_update_recovery_old_absent" -eq 1 ] && \
			   [ ! -L "$MERV_MAINTENANCE_RECOVERY_STAGE" ] && \
			   [ -d "$MERV_MAINTENANCE_RECOVERY_STAGE" ] && \
			   update_tree_valid "$MERV_BASE"; then
				if ! update_remove_jffs_stage "$MERV_MAINTENANCE_RECOVERY_STAGE" || \
				   ! merv_maintenance_recovery_clear; then
					warn -c cli,vlan "Could not retire an abandoned pre-activation maintenance stage; Update is blocked"
					return 1
				fi
			else
				warn -c cli,vlan "An unresolved ${MERV_MAINTENANCE_RECOVERY_KIND} recovery transaction protects staged trees; use $MERVLAN_BACKUP_DIR/recover.sh before updating"
				return 1
			fi
			;;
		1:absent) ;;
		*)
			warn -c cli,vlan "Durable maintenance-recovery metadata is malformed or unreadable; preserving recovery trees"
			return 1
			;;
	esac
	if ! update_tree_valid "$MERV_BASE"; then
		warn -c cli,vlan "Active installation is incomplete; preserving all .mervlan.new/.mervlan.old recovery trees"
		return 1
	fi
	# Unknown stage trees belong to an interrupted or foreign transaction. A
	# successor Update may not consume them merely because the active tree looks
	# complete; preserve the exact evidence and require explicit recovery.
	for _update_stale in "$MERVLAN_BACKUP_DIR"/.mervlan.new.*; do
		ls -ld "$_update_stale" >/dev/null 2>&1 || continue
		warn -c cli,vlan "An unbound update stage is present; preserving $_update_stale for explicit recovery"
		return 1
	done
	for _update_stale in "$MERVLAN_BACKUP_DIR"/.mervlan.old.*; do
		ls -ld "$_update_stale" >/dev/null 2>&1 || continue
		warn -c cli,vlan "An unbound rollback tree is present; preserving $_update_stale for explicit recovery"
		return 1
	done
	return 0
}

update_activation_started() {
	[ "$UPDATE_ACTIVATION_STARTED" = "1" ] && return 0
	case "$UPDATE_JFFS_OLD" in
		"$MERVLAN_BACKUP_DIR"/.mervlan.old.*) [ ! -L "$UPDATE_JFFS_OLD" ] && [ -d "$UPDATE_JFFS_OLD" ] || return 1 ;;
		*) return 1 ;;
	esac
	UPDATE_ACTIVATION_STARTED="1"
	DESTRUCTIVE_TOUCHED="1"
	return 0
}

update_path_size_kb() {
	_update_size=$(du -sk "$1" 2>/dev/null | awk 'NR == 1 { print $1 }')
	case "$_update_size" in ''|*[!0-9]*) _update_size=0 ;; esac
	printf '%s' "$_update_size"
}

# BEGIN MERVLAN_UPDATE_PRIOR_WORKSPACE_CONTRACT
UPDATE_PRIOR_TMP_PATH=""
UPDATE_PRIOR_TMP_SIZE="unknown"
update_prior_tmp_workspaces_clear() {
	if [ ! -e "$TMP_DIR" ] && [ ! -L "$TMP_DIR" ]; then
		return 0
	fi
	if [ ! -d "$TMP_DIR" ] || [ -L "$TMP_DIR" ]; then
		UPDATE_PRIOR_TMP_PATH="$TMP_DIR"
		UPDATE_PRIOR_TMP_SIZE="unknown"
		UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	for _update_prior_tmp in "$TMP_DIR"/updates.*; do
		[ -e "$_update_prior_tmp" ] || [ -L "$_update_prior_tmp" ] || continue
		UPDATE_PRIOR_TMP_PATH="$_update_prior_tmp"
		if [ -d "$_update_prior_tmp" ] && [ ! -L "$_update_prior_tmp" ]; then
			UPDATE_PRIOR_TMP_SIZE=$(update_path_size_kb "$_update_prior_tmp")
			case "$UPDATE_PRIOR_TMP_SIZE" in ''|*[!0-9]*|0) UPDATE_PRIOR_TMP_SIZE="unknown" ;; esac
		else
			UPDATE_PRIOR_TMP_SIZE="unknown"
		fi
		UPDATE_PRESERVE_TMP="1"
		return 1
	done
	return 0
}
# END MERVLAN_UPDATE_PRIOR_WORKSPACE_CONTRACT

update_fs_stats_kb() {
	_update_path="$1"
	while [ ! -e "$_update_path" ] && [ "$_update_path" != "/" ]; do
		_update_path=${_update_path%/*}
		[ -n "$_update_path" ] || _update_path=/
	done
	df -Pk "$_update_path" 2>/dev/null | awk 'NR == 2 { print $2 "|" $4 }'
}

update_require_space_kb() {
	local failure=
	_update_path="$1"
	_update_required="$2"
	_update_label="$3"
	_update_reserve="${4:-}"
	_update_stats=$(update_fs_stats_kb "$_update_path")
	_update_total=${_update_stats%%|*}
	_update_available=${_update_stats#*|}
	case "$_update_available" in ''|*[!0-9]*) failure="Could not determine available space for $_update_label" ;; esac
	case "$_update_total" in ''|*[!0-9]*) failure="Could not determine total space for $_update_label" ;; esac
	if [ -n "$failure" ]; then
		if [ "${5:-}" = return ]; then error -c cli,vlan "$failure"; return 1; fi
		fail_update space "$failure"
	fi
	if [ -z "$_update_reserve" ]; then
		case "$_update_path" in
			/jffs|/jffs/*) _update_reserve="$UPDATE_JFFS_RESERVE_KB" ;;
			*)
				_update_reserve=$((_update_total / 20))
				[ "$_update_reserve" -ge 2048 ] || _update_reserve=2048
				;;
		esac
	fi
	_update_needed=$((_update_required + _update_reserve))
	[ "$_update_available" -ge "$_update_needed" ] && return 0
	failure="Insufficient $_update_label space: need ${_update_needed} KB including reserve ${_update_reserve} KB, available ${_update_available} KB"
	if [ "${5:-}" = return ]; then error -c cli,vlan "$failure"; return 1; fi
	fail_update space "$failure"
}

update_check_jffs_health() {
	_update_jffs_path="${MERV_BASE%/*}"
	[ -d "$_update_jffs_path" ] || return 1
	_update_jffs_stats=$(update_fs_stats_kb "$_update_jffs_path")
	_update_jffs_available=${_update_jffs_stats#*|}
	case "$_update_jffs_available" in ''|*[!0-9]*) return 1 ;; esac
	if [ "${MERV_TEST_MODE:-0}" != "1" ] && [ -r /proc/mounts ]; then
		_update_jffs_fs=$(awk '$2 == "/jffs" { print $3; exit }' /proc/mounts 2>/dev/null)
		case "$_update_jffs_fs" in
			jffs2|ubifs|overlay) ;;
			'') warn -c cli,vlan "JFFS mount entry was not visible; continuing with path and write checks" ;;
			*) warn -c cli,vlan "JFFS mount reports filesystem=$_update_jffs_fs; continuing with path and write checks" ;;
		esac
	fi
	mkdir -p "$MERV_STATE_ROOT" 2>/dev/null || return 1
	_update_jffs_probe="$MERV_STATE_ROOT/.update-jffs-health.$$"
	printf 'health=%s\n' "$(date +%s 2>/dev/null || printf '0')" > "$_update_jffs_probe" 2>/dev/null || return 1
	grep -q '^health=' "$_update_jffs_probe" 2>/dev/null || { rm -f "$_update_jffs_probe" 2>/dev/null || :; return 1; }
	rm -f "$_update_jffs_probe" 2>/dev/null || return 1
	if type dmesg >/dev/null 2>&1; then
	_update_jffs_warning=$(dmesg 2>/dev/null | grep -i 'jffs2' | grep -i 'crc\|error\|bad' | tail -n 3 | tr '\n' ';')
		[ -z "$_update_jffs_warning" ] || warn -c cli,vlan "Historical/current JFFS kernel warnings detected; inspect before Update: $_update_jffs_warning"
	fi
	return 0
}

update_checksum_value() {
	type md5sum >/dev/null 2>&1 || return 1
	md5sum "$1" 2>/dev/null | awk 'NR == 1 { print $1 }'
}

update_prepare_archive_metadata() {
	_update_meta_archive="$1"
	_update_meta_id="$2"
	_update_meta_output="$3"
	case "$_update_meta_id" in mervlan.backup.*.tar.gz) ;; *) return 1 ;; esac
	_update_meta_checksum=$(update_checksum_value "$_update_meta_archive") || return 1
	case "$_update_meta_checksum" in ''|*[!0123456789abcdefABCDEF]*) return 1 ;; esac
	[ "${#_update_meta_checksum}" -eq 32 ] || return 1
	{
		printf 'format=1\n'
		printf 'archive=%s\n' "$_update_meta_id"
		printf 'algorithm=md5\n'
		printf 'checksum=%s\n' "$_update_meta_checksum"
		printf 'created=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo unknown)"
		if [ "${4:-}" = mac ]; then
			printf 'combined_recovery=%s\n' "$UPDATE_M3_RECOVERY_IDENTITIES"
		fi
	} > "$_update_meta_output" 2>/dev/null || return 1
	chmod 600 "$_update_meta_output" 2>/dev/null || return 1
}

create_durable_preupdate_backup() {
	local _update_backup_check="$MERV_BASE/functions/mervlan_recover.sh"
	_update_backup_source="${1:-$MERV_BASE}"
	case "$_update_backup_source" in
		"$MERV_BASE"|"$TMP_BASE"/*) ;;
		*) return 1 ;;
	esac
	[ -d "$_update_backup_source" ] || return 1
	if [ "${2:-}" = mac ]; then
		_update_backup_check="$STAGE_DIR/functions/mervlan_recover.sh"
		update_m3_recovery_target_valid "$_update_backup_check" || return 1
	fi
	timestamp="$(date +%Y%m%d-%H%M%S 2>/dev/null | tr -d '\n')"
	[ -n "$timestamp" ] || return 1
	CURRENT_BACKUP_NAME="mervlan.backup.$timestamp"
	UPDATE_BACKUP_ID="$CURRENT_BACKUP_NAME.tar.gz"
	UPDATE_BACKUP_FINAL="$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID"
	UPDATE_BACKUP_PARTIAL="$MERVLAN_BACKUP_DIR/.$UPDATE_BACKUP_ID.partial.$$"
	UPDATE_BACKUP_META_FINAL="$UPDATE_BACKUP_FINAL.meta"
	UPDATE_BACKUP_META_PARTIAL="$UPDATE_BACKUP_META_FINAL.partial.$$"
	_update_backup_archive_parent="$TMP_BASE/preupdate-archive-source"
	_update_backup_archive_source="$_update_backup_archive_parent/${_update_backup_source##*/}"
	merv_maintenance_recovery_root_prepare || return 1
	chmod 700 "$MERVLAN_BACKUP_DIR" 2>/dev/null || return 1
	update_cleanup_files "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_META_PARTIAL" || return 1
	update_cleanup_tree "$_update_backup_archive_parent" || return 1
	update_path_absent_authoritative "$UPDATE_BACKUP_FINAL" || return 1
	update_path_absent_authoritative "$UPDATE_BACKUP_META_FINAL" || return 1
	mkdir "$_update_backup_archive_parent" 2>/dev/null || return 1
	info -c cli,vlan "Creating durable pre-update backup $UPDATE_BACKUP_ID"
	if ! {
		merv_backup_state_prepare_tree "$_update_backup_source" \
			"$_update_backup_archive_source" \
			"$_update_backup_source/settings/settings.json" "$MERV_SSH_TRUST_FILE" "$TMP_BASE" &&
		{ [ "${2:-}" != mac ] || update_m3_original_mac_capture "$_update_backup_archive_source" "$3"; } &&
		tar -czf "$UPDATE_BACKUP_PARTIAL" -C "$_update_backup_archive_parent" \
			"${_update_backup_archive_source##*/}" 2>/dev/null
	}; then
		update_cleanup_tree "$_update_backup_archive_parent" || UPDATE_PRESERVE_TMP="1"
		update_cleanup_files "$UPDATE_BACKUP_PARTIAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! update_cleanup_tree "$_update_backup_archive_parent"; then
		UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! tar -tzf "$UPDATE_BACKUP_PARTIAL" >/dev/null 2>&1; then
		update_cleanup_files "$UPDATE_BACKUP_PARTIAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! update_prepare_archive_metadata "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_ID" "$UPDATE_BACKUP_META_PARTIAL" "${2:-}"; then
		update_cleanup_files "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_META_PARTIAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! mv -f "$UPDATE_BACKUP_META_PARTIAL" "$UPDATE_BACKUP_META_FINAL" 2>/dev/null; then
		update_cleanup_files "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_META_PARTIAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! mv -f "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_FINAL" 2>/dev/null; then
		update_cleanup_files "$UPDATE_BACKUP_PARTIAL" "$UPDATE_BACKUP_META_FINAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if [ -x "$_update_backup_check" ]; then
		MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
		MERVLAN_RECOVERY_TMP_ROOT="$TMP_BASE/recovery-check" \
			sh "$_update_backup_check" check "$UPDATE_BACKUP_ID" >/dev/null 2>&1 || {
				update_cleanup_files "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_META_FINAL" || UPDATE_PRESERVE_TMP="1"
				return 1
			}
	else
		update_cleanup_files "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_META_FINAL" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	UPDATE_BACKUP_ARCHIVE_OK=1
	return 0
}

update_rc3_uint() {
	case "$1" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
	[ "${#1}" -le 2 ]
}

update_rc3_candidate_sha256() {
	_update_rc3_sha_file="$1"
	if type sha256sum >/dev/null 2>&1; then
		sha256sum "$_update_rc3_sha_file" 2>/dev/null | awk 'NR == 1 { print $1 }'
	elif type openssl >/dev/null 2>&1; then
		openssl dgst -sha256 "$_update_rc3_sha_file" 2>/dev/null | awk '{ print $NF }'
	else
		return 1
	fi
}

update_rc3_candidate_path_valid() {
	_update_rc3_path="$1"
	case "$_update_rc3_path" in
		/tmp/mervlan_rc3_trial.*/update_mervlan_repair_RC3_coordinated.sh) ;;
		*) return 1 ;;
	esac
	case "$_update_rc3_path" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
	_update_rc3_dir=${_update_rc3_path%/*}
	_update_rc3_token=${_update_rc3_dir#/tmp/mervlan_rc3_trial.}
	case "$_update_rc3_token" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
	[ ! -L /tmp ] && [ -d /tmp ] && [ ! -L "$_update_rc3_dir" ] && [ -d "$_update_rc3_dir" ] || return 1
	[ ! -L "$_update_rc3_path" ] && [ -f "$_update_rc3_path" ] && [ -x "$_update_rc3_path" ] || return 1
	_update_rc3_dir_mode=$(LC_ALL=C ls -ld "$_update_rc3_dir" 2>/dev/null) || return 1
	[ "${_update_rc3_dir_mode%% *}" = drwx------ ] || return 1
	_update_rc3_file_mode=$(LC_ALL=C ls -ld "$_update_rc3_path" 2>/dev/null) || return 1
	[ "${_update_rc3_file_mode%% *}" = -rwx------ ] || return 1
	_update_rc3_actual=$(update_rc3_candidate_sha256 "$_update_rc3_path") || return 1
	case "$_update_rc3_actual" in
		????????????????????????????????????????????????????????????????) : ;;
		*) return 1 ;;
	esac
	case "$_update_rc3_actual" in *[!0123456789abcdefABCDEF]*) return 1 ;; esac
	[ "$_update_rc3_actual" = "$UPDATE_RC3_REPAIR_SHA256" ]
}

update_rc3_input_path_shape_valid() {
	_update_rc3_path="$1"
	case "$_update_rc3_path" in
		/tmp/mervlan_rc3_trial.*/update_mervlan_repair_RC3_coordinated.sh) ;;
		*) return 1 ;;
	esac
	case "$_update_rc3_path" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
	_update_rc3_dir=${_update_rc3_path%/*}
	_update_rc3_token=${_update_rc3_dir#/tmp/mervlan_rc3_trial.}
	case "$_update_rc3_token" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
}

# BEGIN MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER
update_rc3_publication_barrier_acquire() {
	[ "${UPDATE_RC3_REPAIR_MODE:-0}" = "1" ] || return 0
	update_publication_barrier_acquire
}

update_publication_barrier_acquire() {
	type merv_action_lock_enter >/dev/null 2>&1 || return 1
	type merv_action_lock_leave >/dev/null 2>&1 || return 1
	type merv_owner_lock_state >/dev/null 2>&1 || return 1
	type merv_owner_lock_acquire >/dev/null 2>&1 || return 1
	type merv_owner_lock_owner_matches >/dev/null 2>&1 || return 1
	type merv_owner_lock_release >/dev/null 2>&1 || return 1

	UPDATE_RC3_ACTION_BARRIER_PATH="${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}"
	if [ "${MERV_ACTION_LOCK_MODE:-none}" = "self" ]; then
		[ "${MERV_ACTION_LOCK_PATH_ACTIVE:-}" = "$UPDATE_RC3_ACTION_BARRIER_PATH" ] &&
			merv_owner_lock_owner_matches "$UPDATE_RC3_ACTION_BARRIER_PATH" \
				"${MERV_ACTION_LOCK_NONCE:-}" || return 1
		UPDATE_RC3_ACTION_BARRIER_MODE="self"
		UPDATE_RC3_ACTION_BARRIER_NONCE="${MERV_ACTION_LOCK_NONCE:-}"
		UPDATE_RC3_ACTION_BARRIER_START="${MERV_ACTION_LOCK_START:-}"
		UPDATE_RC3_ACTION_BARRIER_RELEASE="0"
	else
		merv_action_lock_enter "$UPDATE_RC3_ACTION_BARRIER_PATH" || return 1
		UPDATE_RC3_ACTION_BARRIER_MODE="${MERV_ACTION_LOCK_MODE:-none}"
		UPDATE_RC3_ACTION_BARRIER_NONCE="${MERV_ACTION_LOCK_NONCE:-}"
		UPDATE_RC3_ACTION_BARRIER_START="${MERV_ACTION_LOCK_START:-}"
		case "$UPDATE_RC3_ACTION_BARRIER_MODE" in
			self)
				UPDATE_RC3_ACTION_BARRIER_RELEASE="1"
				;;
			parent)
				UPDATE_RC3_ACTION_BARRIER_RELEASE="0"
				;;
			*)
				return 1
				;;
		esac
	fi
	[ -n "$UPDATE_RC3_ACTION_BARRIER_NONCE" ] &&
		[ -n "$UPDATE_RC3_ACTION_BARRIER_START" ] || return 1

	UPDATE_RC3_MANAGER_BARRIER_PATH="$LOCKDIR/mervlan_manager.lock"
	merv_owner_lock_state "$UPDATE_RC3_MANAGER_BARRIER_PATH" >/dev/null 2>&1 || {
		update_rc3_publication_barrier_action_release || :
		return 1
	}
	[ "${MERV_OWNER_LOCK_STATE:-unknown}" = "absent" ] || {
		update_rc3_publication_barrier_action_release || :
		return 1
	}
	# Zero retries make a live or unknown Manager owner a hard prepublication
	# refusal. The action lock is acquired first, matching Manager lock order,
	# so an admitted legacy Manager cannot wait behind this runtime barrier.
	merv_owner_lock_acquire "$UPDATE_RC3_MANAGER_BARRIER_PATH" 420 0 \
		rc3-repair-manager-barrier || {
		update_rc3_publication_barrier_action_release || :
		return 1
	}
	UPDATE_RC3_MANAGER_BARRIER_NONCE="${MERV_LOCK_NONCE:-}"
	if [ -z "$UPDATE_RC3_MANAGER_BARRIER_NONCE" ] ||
	   ! merv_owner_lock_owner_matches "$UPDATE_RC3_MANAGER_BARRIER_PATH" \
	     "$UPDATE_RC3_MANAGER_BARRIER_NONCE"; then
		update_mark_recovery_required
		error -c cli,vlan "RC3 Repair could not authenticate its Manager publication barrier; maintenance state retained"
		return 1
	fi
	UPDATE_RC3_MANAGER_BARRIER_OWNED="1"
	info -c cli,vlan "RC3 Repair Manager publication barrier acquired under Update maintenance ownership"
	return 0
}

update_rc3_publication_barrier_release_manager() {
	[ "${UPDATE_RC3_MANAGER_BARRIER_OWNED:-0}" = "1" ] || return 0
	merv_owner_lock_release "$UPDATE_RC3_MANAGER_BARRIER_PATH" \
		"$UPDATE_RC3_MANAGER_BARRIER_NONCE" || return 1
	UPDATE_RC3_MANAGER_BARRIER_OWNED="0"
	UPDATE_RC3_MANAGER_BARRIER_NONCE=""
	return 0
}

update_rc3_publication_barrier_action_release() {
	[ "${UPDATE_RC3_ACTION_BARRIER_RELEASE:-0}" = "1" ] || return 0
	merv_action_lock_leave "$UPDATE_RC3_ACTION_BARRIER_PATH" \
		"$UPDATE_RC3_ACTION_BARRIER_NONCE" "$UPDATE_RC3_ACTION_BARRIER_START" self || return 1
	UPDATE_RC3_ACTION_BARRIER_RELEASE="0"
	UPDATE_RC3_ACTION_BARRIER_NONCE=""
	UPDATE_RC3_ACTION_BARRIER_START=""
	UPDATE_RC3_ACTION_BARRIER_MODE="none"
	return 0
}
# END MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER

update_rc3_context_valid() {
	if [ "${MERV_UPDATE_RC3_TEST_ONLY:-0}" = 1 ]; then
		case "$MERV_BASE" in /tmp/mervlan_lean_fixture.*/addon) : ;; *) return 1 ;; esac
		_update_rc3_fixture_root=${MERV_BASE%/addon}
		case "$TMP_DIR" in "$_update_rc3_fixture_root"/*) : ;; *) return 1 ;; esac
		case "$MERV_STATE_ROOT" in "$_update_rc3_fixture_root"/*) : ;; *) return 1 ;; esac
		case "$UPDATE_MAINTENANCE_LOCK" in "$_update_rc3_fixture_root"/*) : ;; *) return 1 ;; esac
		case "$MERVLAN_BACKUP_DIR" in "$_update_rc3_fixture_root"/*) : ;; *) return 1 ;; esac
	else
		[ "$MERV_BASE" = /jffs/addons/mervlan ] || return 1
		[ "$TMP_DIR" = /tmp/mervlan_tmp ] || return 1
		[ "$MERV_STATE_ROOT" = /jffs/addons/mervlan_state ] || return 1
		[ "$UPDATE_MAINTENANCE_LOCK" = /tmp/mervlan_tmp/locks/mervlan_maintenance.lock ] || return 1
		[ "$MERVLAN_BACKUP_DIR" = /jffs/addons/mervlan_backups ] || return 1
	fi
	return 0
}

update_rc3_recovery_helpers_ready() {
	_update_rc3_backup_root="$MERVLAN_BACKUP_DIR"
	_update_rc3_helper="$MERV_BASE/functions/mervlan_recover.sh"
	_update_rc3_state="$MERV_BASE/settings/lib_maintenance_recovery.sh"
	_update_rc3_update_state="$MERV_BASE/settings/lib_update_state.sh"
	_update_rc3_installed_helper="$_update_rc3_backup_root/recover.sh"
	_update_rc3_installed_state="$_update_rc3_backup_root/recovery_state.sh"
	_update_rc3_installed_update_state="$_update_rc3_backup_root/update_state.sh"
	run_update_step "RC3 recovery-helper refresh" sh "$MERV_BASE/functions/mervlan_backup.sh" inventory "rc3repair-$$" || return 1
	for _update_rc3_file in "$_update_rc3_helper" "$_update_rc3_state" "$_update_rc3_update_state" \
		"$_update_rc3_installed_helper" "$_update_rc3_installed_state" "$_update_rc3_installed_update_state"; do
		[ ! -L "$_update_rc3_file" ] && [ -f "$_update_rc3_file" ] || return 1
	done
	cmp -s "$_update_rc3_helper" "$_update_rc3_installed_helper" || return 1
	cmp -s "$_update_rc3_state" "$_update_rc3_installed_state" || return 1
	cmp -s "$_update_rc3_update_state" "$_update_rc3_installed_update_state" || return 1
	_update_rc3_mode=$(LC_ALL=C ls -ld "$_update_rc3_installed_helper" 2>/dev/null) || return 1
	[ "${_update_rc3_mode%% *}" = -rwx------ ] || return 1
	_update_rc3_mode=$(LC_ALL=C ls -ld "$_update_rc3_installed_state" 2>/dev/null) || return 1
	[ "${_update_rc3_mode%% *}" = -rw------- ] || return 1
	_update_rc3_mode=$(LC_ALL=C ls -ld "$_update_rc3_installed_update_state" 2>/dev/null) || return 1
	[ "${_update_rc3_mode%% *}" = -rw------- ] || return 1
	MERVLAN_RECOVERY_BACKUP_ROOT="$_update_rc3_backup_root" \
	MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
	MERVLAN_RECOVERY_TMP_ROOT="$TMP_BASE" \
	MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" \
		"$_update_rc3_installed_helper" check "$UPDATE_BACKUP_ID" >/dev/null 2>&1
}

update_rc3_read_result() {
	_update_rc3_result_file="$UPDATE_RC3_REPAIR_RESULT_FILE"
	[ ! -L "$_update_rc3_result_file" ] && [ -f "$_update_rc3_result_file" ] || return 1
	[ "$(LC_ALL=C ls -ld "$_update_rc3_result_file" 2>/dev/null | awk '{print $1}')" = -rw------- ] || return 1
	[ "$(wc -l < "$_update_rc3_result_file" 2>/dev/null | tr -d '[:space:]')" = 6 ] || return 1
	exec 3<"$_update_rc3_result_file" || return 1
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	[ "$_update_rc3_line" = format=1 ] || { exec 3<&-; return 1; }
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	case "$_update_rc3_line" in result=*) UPDATE_RC3_RESULT=${_update_rc3_line#result=} ;; *) exec 3<&-; return 1 ;; esac
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	case "$_update_rc3_line" in verified=*) UPDATE_RC3_VERIFIED=${_update_rc3_line#verified=} ;; *) exec 3<&-; return 1 ;; esac
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	case "$_update_rc3_line" in eligible=*) UPDATE_RC3_ELIGIBLE=${_update_rc3_line#eligible=} ;; *) exec 3<&-; return 1 ;; esac
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	case "$_update_rc3_line" in published=*) UPDATE_RC3_PUBLISHED=${_update_rc3_line#published=} ;; *) exec 3<&-; return 1 ;; esac
	IFS= read -r _update_rc3_line <&3 || { exec 3<&-; return 1; }
	case "$_update_rc3_line" in rescue=*) UPDATE_RC3_RESCUE=${_update_rc3_line#rescue=} ;; *) exec 3<&-; return 1 ;; esac
	exec 3<&-
	update_rc3_uint "$UPDATE_RC3_VERIFIED" && update_rc3_uint "$UPDATE_RC3_ELIGIBLE" && \
		update_rc3_uint "$UPDATE_RC3_PUBLISHED" || return 1
	[ "$UPDATE_RC3_ELIGIBLE" = 57 ] || return 1
	case "$UPDATE_RC3_RESULT:$UPDATE_RC3_RESCUE" in
		published-verified:unchanged|rollback-verified:unchanged|prepublication-failed:unchanged|recovery-required:unchanged|recovery-required:unverified) return 0 ;;
		*) return 1 ;;
	esac
}

update_run_rc3_repair_candidate() {
	UPDATE_RC3_REPAIR_CHILD_ACTIVE=0
	update_rc3_context_valid || fail_update rc3_context "RC3 candidate is restricted to the canonical installation and Update paths"
	update_rc3_candidate_path_valid "$UPDATE_RC3_REPAIR_INPUT" || fail_update rc3_candidate "Candidate path, permissions, or pinned SHA-256 do not match"
	[ -n "$UPDATE_RC3_REPAIR_REF" ] || fail_update rc3_candidate "A pinned source commit or ref is required"
	case "$UPDATE_RC3_REPAIR_REF" in ''|*[!A-Za-z0-9._/-]*|*..*|*//*|/*|*/) fail_update rc3_candidate "Candidate source ref is malformed" ;; esac
	[ "${#UPDATE_RC3_REPAIR_REF}" -le 96 ] || fail_update rc3_candidate "Candidate source ref is too long"
	update_cleanup_tree "$UPDATE_BACKUP_SOURCE_DIR" || fail_update rc3_backup "Could not prepare the temporary pre-publication backup source"
	cp -pR "$MERV_BASE" "$UPDATE_BACKUP_SOURCE_DIR" 2>/dev/null && \
		update_filter_source_tree "$UPDATE_BACKUP_SOURCE_DIR" || {
			UPDATE_PRESERVE_TMP=1
			fail_update rc3_backup "Could not prepare the filtered durable recovery source"
		}
	UPDATE_BACKUP_SOURCE_KB=$(update_path_size_kb "$UPDATE_BACKUP_SOURCE_DIR")
	case "$UPDATE_BACKUP_SOURCE_KB" in ''|*[!0-9]*|0) fail_update rc3_backup "Pre-publication backup size could not be measured" ;; esac
	update_require_space_kb "$MERVLAN_BACKUP_DIR" "$UPDATE_BACKUP_SOURCE_KB" "persistent backup" "$UPDATE_JFFS_RESERVE_KB"
	UPDATE_BACKUP_ARCHIVE_OK=0
	create_durable_preupdate_backup "$UPDATE_BACKUP_SOURCE_DIR" || fail_update rc3_backup "Durable recovery archive creation or validation failed"
	UPDATE_RC3_REPAIR_BACKUP_PATH="$UPDATE_BACKUP_FINAL"
	BACKUP_READY=1
	UPDATE_ACTIVATION_STARTED=0
	update_record_phase durable-backup rc3_repair_prepublication_backup || fail_update journal "Could not persist the RC3 durable-backup journal"
	update_rc3_recovery_helpers_ready || fail_update rc3_recovery "Persistent recovery helper validation failed"
	UPDATE_RC3_REPAIR_RESULT_FILE="$TMP_BASE/rc3-repair.result"
	UPDATE_RC3_REPAIR_ENGINE="$TMP_BASE/rc3-repair-engine.sh"
	update_path_absent_authoritative "$UPDATE_RC3_REPAIR_ENGINE" || fail_update rc3_candidate "Private candidate copy path is obstructed"
	cp "$UPDATE_RC3_REPAIR_INPUT" "$UPDATE_RC3_REPAIR_ENGINE" && chmod 700 "$UPDATE_RC3_REPAIR_ENGINE" || fail_update rc3_candidate "Could not prepare private candidate copy"
	_update_rc3_copied_sha=$(update_rc3_candidate_sha256 "$UPDATE_RC3_REPAIR_ENGINE") || fail_update rc3_candidate "Could not hash the private candidate copy"
	[ "$_update_rc3_copied_sha" = "$UPDATE_RC3_REPAIR_SHA256" ] || fail_update rc3_candidate "Private candidate copy hash changed"
	update_rc3_publication_barrier_acquire || fail_update rc3_manager_barrier "Could not establish exclusive Manager/action locks before RC3 Repair publication"
	info -c cli,vlan "Starting RC3 Repair candidate as a child of the authenticated Update owner"
	UPDATE_RC3_REPAIR_CHILD_ACTIVE=1
	if [ "${MERV_UPDATE_RC3_TEST_ONLY:-0}" = 1 ]; then
		MERV_BASE="$MERV_BASE" MERV_REPAIR_TMP_ROOT="${MERV_UPDATE_RC3_TEST_REPAIR_TMP_ROOT:-/tmp}" \
		MERV_REPAIR_PROC_ROOT="${MERV_REPAIR_TEST_PROC_ROOT:-/proc}" \
		MERV_REPAIR_MEMINFO="${MERV_REPAIR_TEST_MEMINFO:-/proc/meminfo}" \
		MERV_REPAIR_LOCK="$UPDATE_MAINTENANCE_LOCK" \
		MERV_REPAIR_LEGACY_LOCK_ROOT="${UPDATE_MAINTENANCE_LOCK%/*}" \
		MERV_STATE_ROOT="$MERV_STATE_ROOT" MERV_UPDATE_JOURNAL="$MERV_UPDATE_JOURNAL" \
		MERV_UPDATE_QUIESCE_FILE="$MERV_UPDATE_QUIESCE_FILE" \
		MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" \
		MERV_REPAIR_UPDATE_CHILD=1 MERV_REPAIR_UPDATE_TEST_MODE=1 \
		MERV_REPAIR_TEST_ONLY=1 MERV_REPAIR_UPDATE_RUN_ID="$UPDATE_RUN_ID" \
		MERV_REPAIR_UPDATE_BACKUP_ID="$UPDATE_BACKUP_ID" \
		MERV_REPAIR_UPDATE_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
		MERV_REPAIR_UPDATE_TMP_BASE="$TMP_BASE" \
		MERV_REPAIR_RESULT_FILE="$UPDATE_RC3_REPAIR_RESULT_FILE" \
		MERV_REPAIR_FAIL_AT="${MERV_UPDATE_RC3_TEST_FAIL_AT:-}" \
		MERV_REPAIR_TEST_FAIL_AT="${MERV_UPDATE_RC3_TEST_FAIL_AT:-}" \
		MERV_REPAIR_TEST_PAUSE_AT="${MERV_UPDATE_RC3_TEST_PAUSE_AT:-}" \
		TEST_ARCHIVE="${MERV_UPDATE_RC3_TEST_ARCHIVE:-}" \
		MERV_REPAIR_CURL="${MERV_UPDATE_RC3_TEST_CURL:-curl}" \
		"$UPDATE_RC3_REPAIR_ENGINE" "$UPDATE_RC3_REPAIR_REF"
	else
		MERV_BASE="$MERV_BASE" MERV_REPAIR_TMP_ROOT=/tmp \
		MERV_REPAIR_PROC_ROOT=/proc MERV_REPAIR_MEMINFO=/proc/meminfo \
		MERV_REPAIR_LOCK="$UPDATE_MAINTENANCE_LOCK" \
		MERV_REPAIR_LEGACY_LOCK_ROOT="$LOCKDIR" \
		MERV_STATE_ROOT="$MERV_STATE_ROOT" MERV_UPDATE_JOURNAL="$MERV_UPDATE_JOURNAL" \
		MERV_UPDATE_QUIESCE_FILE="$MERV_UPDATE_QUIESCE_FILE" \
		MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" \
		MERV_REPAIR_UPDATE_CHILD=1 MERV_REPAIR_UPDATE_TEST_MODE=0 \
		MERV_REPAIR_TEST_ONLY=0 MERV_REPAIR_UPDATE_RUN_ID="$UPDATE_RUN_ID" \
		MERV_REPAIR_UPDATE_BACKUP_ID="$UPDATE_BACKUP_ID" \
		MERV_REPAIR_UPDATE_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
		MERV_REPAIR_UPDATE_TMP_BASE="$TMP_BASE" \
		MERV_REPAIR_RESULT_FILE="$UPDATE_RC3_REPAIR_RESULT_FILE" \
		MERV_REPAIR_TEST_FAIL_AT= MERV_REPAIR_TEST_PAUSE_AT= \
		"$UPDATE_RC3_REPAIR_ENGINE" "$UPDATE_RC3_REPAIR_REF"
	fi
	UPDATE_RC3_CHILD_RC=$?
	UPDATE_RC3_REPAIR_CHILD_ACTIVE=0
	UPDATE_RC3_RESULT= UPDATE_RC3_VERIFIED= UPDATE_RC3_ELIGIBLE= UPDATE_RC3_PUBLISHED= UPDATE_RC3_RESCUE=
	if ! update_rc3_read_result; then
		if [ "$UPDATE_RC3_CHILD_RC" -ne 0 ] && \
		   [ "$(merv_update_journal_get activation_started 0)" = 0 ]; then
			UPDATE_RC3_RESULT=prepublication-failed
			UPDATE_RC3_VERIFIED=0 UPDATE_RC3_ELIGIBLE=57 UPDATE_RC3_PUBLISHED=0 UPDATE_RC3_RESCUE=unchanged
		else
			update_mark_recovery_required
			update_record_phase finalization-failed rc3_result_unverifiable || :
			error -c cli,vlan "RC3 Repair result is missing or malformed; keep maintenance quiesced and run $MERVLAN_BACKUP_DIR/recover.sh check $UPDATE_BACKUP_ID before explicit restore"
			return 1
		fi
	fi
	case "$UPDATE_RC3_RESULT" in
		published-verified)
			[ "$UPDATE_RC3_CHILD_RC" -eq 0 ] && [ "$UPDATE_RC3_VERIFIED" = 58 ] && \
				[ "$UPDATE_RC3_PUBLISHED" = 57 ] && [ "$UPDATE_RC3_RESCUE" = unchanged ] || {
					update_mark_recovery_required
					update_record_phase finalization-failed rc3_publish_result_mismatch || :
					return 1
				}
			UPDATE_RC3_TERMINAL=published
			;;
		rollback-verified)
			[ "$UPDATE_RC3_CHILD_RC" -ne 0 ] && [ "$UPDATE_RC3_VERIFIED" = 58 ] && \
				[ "$UPDATE_RC3_PUBLISHED" -le 57 ] && [ "$UPDATE_RC3_RESCUE" = unchanged ] || {
					update_mark_recovery_required
					update_record_phase finalization-failed rc3_rollback_result_mismatch || :
					return 1
				}
			UPDATE_RC3_TERMINAL=rollback
			;;
		prepublication-failed)
			[ "$UPDATE_RC3_CHILD_RC" -ne 0 ] && [ "$(merv_update_journal_get activation_started 0)" = 0 ] && \
				[ "$UPDATE_RC3_VERIFIED" = 0 ] && [ "$UPDATE_RC3_PUBLISHED" = 0 ] || {
					update_mark_recovery_required
					update_record_phase finalization-failed rc3_prepublication_result_mismatch || :
					return 1
				}
			UPDATE_RC3_TERMINAL=prepublication
			;;
		recovery-required)
			update_mark_recovery_required
			update_record_phase finalization-failed rc3_child_recovery_required || :
			error -c cli,vlan "RC3 Repair requires recovery; preserve $TMP_BASE and $UPDATE_BACKUP_FINAL, then use the standalone recovery helper only under an approved recovery plan"
			return 1
			;;
		*)
			update_mark_recovery_required
			update_record_phase finalization-failed rc3_unknown_result || :
			return 1
			;;
	esac
	UPDATE_ACTIVATION_STARTED=0
	UPDATE_RECOVERY_REQUIRED=0
	UPDATE_PRESERVE_TMP=0
	UPDATE_PRESERVE_JFFS=0
	UPDATE_SUCCESS_FINALIZING=1
	if ! cleanup_tmp 0; then
		update_mark_recovery_required
		update_record_phase finalization-failed rc3_workspace_cleanup_failed || :
		UPDATE_SUCCESS_FINALIZING=0
		return 1
	fi
	if ! merv_update_quiesce_clear; then
		update_mark_recovery_required
		update_record_phase finalization-failed rc3_quiesce_clear_failed || :
		UPDATE_SUCCESS_FINALIZING=0
		return 1
	fi
	UPDATE_QUIESCE_ACTIVE=0
	_update_rc3_detail="rc3_repair_${UPDATE_RC3_TERMINAL}_verified"
	update_record_phase completed "$_update_rc3_detail" || {
		update_mark_recovery_required
		UPDATE_SUCCESS_FINALIZING=0
		return 1
	}
	merv_update_journal_clear || {
		update_mark_recovery_required
		UPDATE_SUCCESS_FINALIZING=0
		return 1
	}
	UPDATE_SUCCESS_FINALIZING=0
	if ! merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$UPDATE_MAINTENANCE_LOCK_NONCE"; then
		UPDATE_MAINTENANCE_LOCK_OWNED=1
		update_mark_recovery_required
		return 1
	fi
	UPDATE_MAINTENANCE_LOCK_OWNED=0
	# Keep both existing publication barriers until Update maintenance has
	# ended. A legacy Manager that honors only mervlan_manager.lock may already
	# be waiting there; it must not wake while quiescence is still active.
	if ! update_rc3_publication_barrier_release_manager; then
		update_mark_recovery_required
		update_record_phase finalization-failed rc3_manager_barrier_release_failed || :
		return 1
	fi
	if ! update_rc3_publication_barrier_action_release; then
		update_mark_recovery_required
		update_record_phase finalization-failed rc3_action_barrier_release_failed || :
		return 1
	fi
	trap - EXIT INT TERM
	if [ "$UPDATE_RC3_TERMINAL" = published ]; then
		info -c cli,vlan "RC3 Repair published 57 files; all 58 entries verified and the production Repair entrypoint remained unchanged; durable backup retained at $UPDATE_BACKUP_FINAL"
		return 0
	fi
	if [ "$UPDATE_RC3_TERMINAL" = rollback ]; then
		error -c cli,vlan "RC3 Repair publication failed; complete 58-entry rollback verified; transaction evidence and durable backup retained"
	else
		error -c cli,vlan "RC3 Repair stopped before publication; durable backup retained"
	fi
	return 1
}

write_update_undo_marker() {
	_update_archive_id="$1"
	_update_from="$2"
	_update_to="$3"
	case "$_update_archive_id" in mervlan.backup.*.tar.gz) ;; *) return 1 ;; esac
	[ -f "$MERVLAN_BACKUP_DIR/$_update_archive_id" ] || return 1
	mkdir -p "$UPDATE_UNDO_ROOT" 2>/dev/null || return 1
	chmod 700 "$UPDATE_UNDO_ROOT" 2>/dev/null || return 1
	_update_marker_tmp="$UPDATE_UNDO_MARKER.$$"
	printf '%s\n%s\n%s\n%s\n' \
		"$_update_archive_id" "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo unknown)" \
		"${_update_from:-unknown}" "${_update_to:-unknown}" > "$_update_marker_tmp" 2>/dev/null || return 1
	if ! chmod 600 "$_update_marker_tmp" 2>/dev/null; then
		update_cleanup_files "$_update_marker_tmp" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
	if ! mv -f "$_update_marker_tmp" "$UPDATE_UNDO_MARKER" 2>/dev/null; then
		update_cleanup_files "$_update_marker_tmp" || UPDATE_PRESERVE_TMP="1"
		return 1
	fi
}

BACKUP_LIST="settings/settings.json
tmp/mac_shield.db
tmp/mac_shield_override.db
tmp/client_name_override.db"

SSH_KEY_RELATIVE=""
# Preserve the configured private key so we can restore it after the swap
case "$SSH_KEY" in
	"$MERV_BASE"/*) SSH_KEY_RELATIVE="${SSH_KEY#$MERV_BASE/}" ;;
esac

SSH_PUBKEY_RELATIVE=""
case "$SSH_PUBKEY" in
	"$MERV_BASE"/*) SSH_PUBKEY_RELATIVE="${SSH_PUBKEY#$MERV_BASE/}" ;;
esac

if [ -n "$SSH_KEY_RELATIVE" ]; then
	BACKUP_LIST="$BACKUP_LIST
$SSH_KEY_RELATIVE"
fi

if [ -n "$SSH_PUBKEY_RELATIVE" ]; then
	BACKUP_LIST="$BACKUP_LIST
$SSH_PUBKEY_RELATIVE"
fi

CORE_STAGE_FILES="install.sh
uninstall.sh
changelog.txt
mervlan.asp
functions/mervlan_boot.sh
functions/mervlan_boot_wrap.sh
functions/mervlan_manager.sh
functions/hw_probe.sh
functions/mervlan_trunk.sh
functions/mervlan_wan.sh
functions/save_settings.sh
functions/settings_reconcile.sh
functions/update_mervlan.sh
settings/settings.json
settings/var_settings.sh
settings/log_settings.sh
settings/lib_json.sh
settings/lib_owner_lock.sh
settings/lib_ssh.sh
settings/lib_backup_state.sh
settings/lib_update_state.sh
settings/lib_maintenance_recovery.sh
settings/lib_node_reconcile.sh
settings/lib_settings_reconcile.sh
templates/mervlan_templates.sh
www/index.html
www/vlan_form_style.css
www/vlan_index_style.css"

OPTIONAL_STAGE_FILES="README.md
settings/lib_action_ack.sh
functions/heal_event.sh
functions/service-event-handler.sh
functions/mervlan_backup.sh
functions/sync_nodes.sh
functions/collect_clients.sh
functions/post_apply_worker.sh
functions/collect_local_clients.sh
functions/dropbear_sshkey_gen.sh
functions/execute_nodes.sh
functions/mac_refresh.sh
functions/mac_client_meta.sh
settings/lib_br0_guard.sh
settings/lib_debug.sh
settings/lib_ssid_filter.sh
settings/lib_stp.sh
settings/lib_mervqt.sh
settings/lib_radio.sh
settings/mac_shield_snapshot.sh
www/help.html
www/view_logs.html
www/vendor/marked.umd.js
www/vendor/github-markdown-dark.css
www/vendor/THIRD_PARTY_LICENSES.md
docs/HELP.md
docs/diagrams/topology-1_local.svg
docs/diagrams/topology-2_aimesh.svg
docs/diagrams/topology-3_standalone-ap.svg
docs/diagrams/topology-4_node-to-main.svg
docs/images/mervlan_help.svg
docs/images/mervlan_manager.svg"

# required directories in a valid package
CORE_STAGE_DIRS="functions settings templates www"

# optional directories are allowed to differ between branches
OPTIONAL_STAGE_DIRS="www/vendor docs docs/diagrams docs/images"

# ========================================================================== #
# SETTINGS.JSON MERGE HELPERS                                                #
# ========================================================================== #

# BEGIN M3 PARENT LATE LIBRARIES
# Dormant preparation only. It does not authenticate the provenance of the
# previously initialized libraries and therefore does not authorize Repair.
UPDATE_M3_PARENT_LATE_READY=0
update_m3_parent_late_prepare() {
	# A failed or repeated preparation cannot re-source or reset live state.
	[ "${UPDATE_M3_PARENT_LATE_ATTEMPTED:-0}" = 0 ] || return 1
	UPDATE_M3_PARENT_LATE_ATTEMPTED=1
	UPDATE_M3_PARENT_LATE_READY=0
	[ "${UPDATE_M3_PARENT_INITIALIZED:-0}" = 1 ] || return 1
	update_m3_parent_late_valid || return 1
	[ -z "${LIB_NODE_JOBS_LOADED:-}" ] && [ -z "${LIB_MAC_SHIELD_SNAPSHOT_LOADED:-}" ] || return 1
	! type mnj_pool_run >/dev/null 2>&1 && ! type merv_mac_push_db_to_nodes >/dev/null 2>&1 || return 1
	[ "$TMP_BASE" = "$TMP_DIR/updates.$$" ] && [ ! -L "$TMP_DIR" ] && [ -d "$TMP_DIR" ] &&
	[ ! -L "$TMP_BASE" ] && [ -d "$TMP_BASE" ] &&
	[ "$(LC_ALL=C ls -ld "$TMP_BASE" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
	[ ! -L "$MERV_BASE" ] && [ -d "$MERV_BASE" ] &&
	[ ! -L "$MERV_BASE/settings" ] && [ -d "$MERV_BASE/settings" ] || return 1
	_m3pl_dir="$TMP_BASE/m3-parent-libs"
	(umask 077; mkdir "$_m3pl_dir") 2>/dev/null || return 1
	for _m3pl_file in lib_node_jobs.sh mac_shield_snapshot.sh; do
		_m3pl_source="$MERV_BASE/settings/$_m3pl_file"
		[ ! -L "$_m3pl_source" ] && [ -f "$_m3pl_source" ] && [ -r "$_m3pl_source" ] || return 1
		_m3pl_size=$(wc -c <"$_m3pl_source" 2>/dev/null | tr -d '[:space:]') || return 1
		case "$_m3pl_size" in ''|*[!0-9]*) return 1 ;; esac
		[ "${#_m3pl_size}" -le 7 ] && [ "$_m3pl_size" -gt 0 ] && [ "$_m3pl_size" -le 1048576 ] || return 1
		cp "$_m3pl_source" "$_m3pl_dir/$_m3pl_file" || return 1
		[ ! -L "$_m3pl_dir/$_m3pl_file" ] && [ -f "$_m3pl_dir/$_m3pl_file" ] &&
		cmp -s "$_m3pl_source" "$_m3pl_dir/$_m3pl_file" || return 1
		_m3pl_hash=$(update_m3_sha256 "$_m3pl_source") &&
		[ "$(update_m3_sha256 "$_m3pl_dir/$_m3pl_file")" = "$_m3pl_hash" ] || return 1
		case "$_m3pl_file" in
			lib_node_jobs.sh) UPDATE_M3_NODE_JOBS_SHA256=$_m3pl_hash ;;
			mac_shield_snapshot.sh) UPDATE_M3_MAC_SNAPSHOT_SHA256=$_m3pl_hash ;;
		esac
	done
	readonly UPDATE_M3_NODE_JOBS_SHA256 UPDATE_M3_MAC_SNAPSHOT_SHA256
	# Recheck both originals immediately before importing either private copy.
	for _m3pl_file in lib_node_jobs.sh mac_shield_snapshot.sh; do
		[ ! -L "$MERV_BASE/settings/$_m3pl_file" ] && [ -f "$MERV_BASE/settings/$_m3pl_file" ] &&
		[ ! -L "$_m3pl_dir/$_m3pl_file" ] && [ -f "$_m3pl_dir/$_m3pl_file" ] &&
		cmp -s "$MERV_BASE/settings/$_m3pl_file" "$_m3pl_dir/$_m3pl_file" || return 1
	done
	_m3pl_live_base=$MERV_BASE
	MERV_BASE="$_update_private_dir/parent"
	if ! . "$_m3pl_dir/lib_node_jobs.sh"; then MERV_BASE=$_m3pl_live_base; return 1; fi
	[ -n "${LIB_NODE_JOBS_LOADED:-}" ] && type mnj_pool_run >/dev/null 2>&1 &&
	update_m3_parent_late_valid || { MERV_BASE=$_m3pl_live_base; return 1; }
	if ! . "$_m3pl_dir/mac_shield_snapshot.sh"; then MERV_BASE=$_m3pl_live_base; return 1; fi
	MERV_BASE=$_m3pl_live_base
	[ -n "${LIB_MAC_SHIELD_SNAPSHOT_LOADED:-}" ] && type merv_mac_push_db_to_nodes >/dev/null 2>&1 &&
	update_m3_parent_late_valid || return 1
	UPDATE_M3_PARENT_LATE_READY=1
	# These guards prevent the late-load branches from returning to installed
	# code. Only the state guard stays writable for the verified cache handoff.
	readonly VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED \
		LIB_ACTION_LOCK_LOADED LIB_JSON_LOADED LIB_SSH_LOADED LIB_SSH_TRUST_LOADED \
		LIB_RADIO_LOADED LIB_BACKUP_STATE_LOADED LIB_MERVQT_LOADED \
		LIB_MAINTENANCE_RECOVERY_LOADED LIB_NODE_JOBS_LOADED LIB_MAC_SHIELD_SNAPSHOT_LOADED \
		UPDATE_M3_PARENT_LATE_READY
}
# END M3 PARENT LATE LIBRARIES

# BEGIN M3 PRIVATE SSH PROBE
# Dormant preparation: the child launcher imports only this audited closure.
# These exact identities must be re-audited when any dependency changes.
UPDATE_M3_PROBE_READY=0
update_m3_probe_prepare() {
	[ "${UPDATE_M3_PROBE_ATTEMPTED:-0}" = 0 ] || return 1
	UPDATE_M3_PROBE_ATTEMPTED=1
	UPDATE_M3_PROBE_READY=0
	[ "${UPDATE_M3_PARENT_INITIALIZED:-0}" = 1 ] &&
	[ "${UPDATE_M3_PARENT_LATE_READY:-0}" = 1 ] && update_m3_parent_late_valid || return 1
	[ -z "${MERV_SSH_TEST_PROBE_FILE:-}" ] || return 1
	case "$MERV_BASE" in /*) ;; *) return 1 ;; esac
	case "$MERV_BASE" in *..*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
	case "$TMP_BASE" in /*/updates."$$") ;; *) return 1 ;; esac
	case "$TMP_BASE" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
	case "$_update_private_dir" in /tmp/mervlan-update-controller."$$".*) ;; *) return 1 ;; esac
	_m3sp_stamp=${_update_private_dir#"/tmp/mervlan-update-controller.$$."}
	case "$_m3sp_stamp" in ''|*[!0-9]*) return 1 ;; esac
	[ "$0" = "$_update_private_dir/controller.sh" ] &&
	[ ! -L "$_update_private_dir" ] && [ -d "$_update_private_dir" ] &&
	[ "$(LC_ALL=C ls -ld "$_update_private_dir" 2>/dev/null | cut -c1-10)" = drwx------ ] &&
	[ ! -L "$_update_private_dir/parent" ] && [ -d "$_update_private_dir/parent" ] &&
	[ ! -L "$_update_private_dir/parent/settings" ] && [ -d "$_update_private_dir/parent/settings" ] &&
	[ ! -L "$MERV_BASE" ] && [ -d "$MERV_BASE" ] &&
	[ ! -L "$MERV_BASE/functions" ] && [ -d "$MERV_BASE/functions" ] &&
	[ ! -L "$MERV_BASE/settings" ] && [ -d "$MERV_BASE/settings" ] || return 1
	_m3sp_dir="$_update_private_dir/ssh-probe"
	(umask 077; mkdir "$_m3sp_dir" && mkdir "$_m3sp_dir/settings") 2>/dev/null || return 1
	_m3sp_checks=
	for _m3sp_rel in functions/ssh_hostkey_probe.sh settings/var_settings.sh settings/lib_json.sh settings/lib_identity.sh settings/lib_ssh_trust.sh; do
		_m3sp_source="$MERV_BASE/$_m3sp_rel"
		case "$_m3sp_rel" in
			functions/*) _m3sp_dest="$_m3sp_dir/probe.sh"; _m3sp_expected=$UPDATE_M3_ORIGINAL_PROBE_SHA256 ;;
			*) _m3sp_dest="$_m3sp_dir/$_m3sp_rel"
			   _m3sp_expected=$(printf '%s\n' "$UPDATE_M3_PARENT_PROFILE" | awk -v path="$_m3sp_rel" '$3==path {print $1}') ;;
		esac
		[ -n "$_m3sp_expected" ] &&
		[ "$(update_m3_sha256 "$_m3sp_source")" = "$_m3sp_expected" ] || return 1
		case "$_m3sp_rel" in functions/*) [ -x "$_m3sp_source" ] || return 1 ;; esac
		case "$_m3sp_rel" in settings/*)
			[ ! -L "$_update_private_dir/parent/$_m3sp_rel" ] &&
			[ -f "$_update_private_dir/parent/$_m3sp_rel" ] &&
			cmp -s "$_m3sp_source" "$_update_private_dir/parent/$_m3sp_rel" || return 1 ;;
		esac
		cp "$_m3sp_source" "$_m3sp_dest" || return 1
		[ ! -L "$_m3sp_dest" ] && [ -f "$_m3sp_dest" ] &&
		cmp -s "$_m3sp_source" "$_m3sp_dest" &&
		[ "$(update_m3_sha256 "$_m3sp_dest")" = "$_m3sp_expected" ] || return 1
		_m3sp_checks="${_m3sp_checks}${_m3sp_dest#"$_m3sp_dir"/} $_m3sp_expected
"
	done
	# Recheck the entire source set after all copies, before publishing a path.
	for _m3sp_rel in functions/ssh_hostkey_probe.sh settings/var_settings.sh settings/lib_json.sh settings/lib_identity.sh settings/lib_ssh_trust.sh; do
		case "$_m3sp_rel" in functions/*) _m3sp_dest="$_m3sp_dir/probe.sh" ;; *) _m3sp_dest="$_m3sp_dir/$_m3sp_rel" ;; esac
		[ ! -L "$MERV_BASE/$_m3sp_rel" ] && [ -f "$MERV_BASE/$_m3sp_rel" ] &&
		[ ! -L "$_m3sp_dest" ] && [ -f "$_m3sp_dest" ] &&
		cmp -s "$MERV_BASE/$_m3sp_rel" "$_m3sp_dest" || return 1
	done
	{
		printf "#!/bin/sh\n_m3_live_base='%s'\n_m3_target_base='%s/updated_tree'\n_m3_probe_rows='%s'\n" \
			"$MERV_BASE" "$TMP_BASE" "$_m3sp_checks" || return 1
		cat <<'M3_PROBE_LAUNCHER'
_m3_dir=${0%/*}
_m3_outer=${_m3_dir%/*}
for _m3_private in "$_m3_outer" "$_m3_dir" "$_m3_dir/settings"; do
  [ ! -L "$_m3_private" ] && [ -d "$_m3_private" ] &&
  [ "$(LC_ALL=C ls -ld "$_m3_private" 2>/dev/null | cut -c1-10)" = drwx------ ] || exit 2
done
_m3_check() {
  [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
  if type sha256sum >/dev/null 2>&1; then
    _m3_vector=$(printf abc | sha256sum 2>/dev/null) || return 1
    [ "${_m3_vector%% *}" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] || return 1
    _m3_line=$(sha256sum "$1" 2>/dev/null) || return 1
    _m3_hash=${_m3_line%% *}
  elif type openssl >/dev/null 2>&1; then
    _m3_vector=$(printf abc | openssl dgst -sha256 2>/dev/null) || return 1
    [ "${_m3_vector##* }" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] || return 1
    _m3_line=$(openssl dgst -sha256 "$1" 2>/dev/null) || return 1
    _m3_hash=${_m3_line##* }
  else return 1; fi
  [ "$_m3_hash" = "$2" ]
}
while IFS=' ' read -r _m3_rel _m3_expected; do
  [ -n "$_m3_rel" ] || break
  _m3_check "$_m3_dir/$_m3_rel" "$_m3_expected" || exit 2
done <<M3_PROBE_ROWS
$_m3_probe_rows
M3_PROBE_ROWS
unset VAR_SETTINGS_LOADED LIB_JSON_LOADED LIB_IDENTITY_LOADED LIB_SSH_TRUST_LOADED
_m3_data_base=${MERV_M3_PROBE_TARGET_TREE:-$_m3_live_base}
if [ "$_m3_data_base" != "$_m3_live_base" ]; then
  [ "$_m3_data_base" = "$_m3_target_base" ] || exit 2
  for _m3_private in "${_m3_data_base%/*}" "$_m3_data_base"; do
    [ ! -L "$_m3_private" ] && [ -d "$_m3_private" ] &&
    [ "$(LC_ALL=C ls -ld "$_m3_private" 2>/dev/null | cut -c1-10)" = drwx------ ] || exit 2
  done
fi
MERV_BASE=$_m3_data_base
. "$_m3_dir/settings/var_settings.sh" || exit 2
MERV_BASE=$_m3_dir
. "$_m3_dir/settings/lib_json.sh" || exit 2
. "$_m3_dir/settings/lib_identity.sh" || exit 2
. "$_m3_dir/settings/lib_ssh_trust.sh" || exit 2
MERV_BASE=$_m3_live_base
[ -n "${VAR_SETTINGS_LOADED:-}" ] && [ -n "${LIB_JSON_LOADED:-}" ] && [ -n "${LIB_IDENTITY_LOADED:-}" ] && [ -n "${LIB_SSH_TRUST_LOADED:-}" ] || exit 2
for _m3_fn in merv_has json_get_flag merv_identity_proc_start merv_identity_matches merv_ssh_trust_normalize_host merv_ssh_trust_normalize_port; do
  type "$_m3_fn" >/dev/null 2>&1 || exit 2
done
. "$_m3_dir/probe.sh"
exit 2
M3_PROBE_LAUNCHER
	} >"$_m3sp_dir/launcher.sh" || return 1
	[ ! -L "$_m3sp_dir/launcher.sh" ] && [ -f "$_m3sp_dir/launcher.sh" ] &&
	sh -n "$_m3sp_dir/launcher.sh" &&
	UPDATE_M3_PROBE_LAUNCHER_SHA256=$(update_m3_sha256 "$_m3sp_dir/launcher.sh") || return 1
	MERV_SSH_HOSTKEY_PROBE_CMD="$_m3sp_dir/launcher.sh"
	MERV_SSH_TEST_PROBE_FILE=''
	export MERV_SSH_HOSTKEY_PROBE_CMD MERV_STATE_ROOT MERV_SSH_TRUST_ROOT MERV_SSH_TRUST_FILE MERV_SSH_TRUST_PENDING_ROOT \
		MERV_SSH_TRUST_REQUESTS_ROOT MERV_SSH_TRUST_STAGING_ROOT MERV_SSH_TRUST_QUARANTINE_ROOT MERV_SSH_TRUST_LOCK_PATH
	UPDATE_M3_PROBE_READY=1
	readonly MERV_SSH_HOSTKEY_PROBE_CMD MERV_SSH_TEST_PROBE_FILE UPDATE_M3_PROBE_READY UPDATE_M3_PROBE_LAUNCHER_SHA256
}
# END M3 PRIVATE SSH PROBE

# merge_settings_json — Merge old settings into new defaults (skip Hardware)
# Args: $1=old_settings_file, $2=new_settings_file
# Behavior: Preserves user values from old file, keeps new keys from updated
#           defaults, and skips all keys under Hardware.
merge_settings_json() {
	old_file="$1"
	new_file="$2"
	[ -f "$old_file" ] || return 0
	if ! type merv_settings_merge_preserved >/dev/null 2>&1; then
		# A prepared integrated parent must never import target JSON code.
		[ "${UPDATE_M3_PARENT_LATE_READY:-0}" != 1 ] || return 1
		_update_merge_library="${MERVLAN_UPDATED_TREE_DIR:-}/settings/lib_json.sh"
		[ -f "$_update_merge_library" ] || return 1
		unset LIB_JSON_LOADED
		. "$_update_merge_library" || return 1
	fi
	if ! merv_settings_merge_preserved "$old_file" "$new_file" "${TMP_BASE:-/tmp}"; then
		return 1
	fi
	cnt="${MERV_SETTINGS_MERGE_EXTRACTED:-0}"
	[ -n "$cnt" ] || cnt=0
	if [ "$cnt" -gt 0 ] 2>/dev/null; then
		info -c cli,vlan "settings.json merge: extracted $cnt scalar values"
	else
		warn -c cli,vlan "settings.json merge: extracted 0 values (old file format mismatch?)"
	fi
}

# ========================================================================== #
# BACKUP METADATA → settings.json                                            #
# ========================================================================== #

# ========================================================================== #
# BACKUP METADATA → settings.json                                            #
# ========================================================================== #

update_backup_metadata() {
    # Always reset all three slots so the JSON shape is stable
    _update_metadata_failed=0
    if ! json_set_array "BACKUP_1" "none none none"; then _update_metadata_failed=1; fi
    if ! json_set_array "BACKUP_2" "none none none"; then _update_metadata_failed=1; fi
    if ! json_set_array "BACKUP_3" "none none none"; then _update_metadata_failed=1; fi

    # No backup directory or no archives → nothing to record
    [ -d "$MERVLAN_BACKUP_DIR" ] || { [ "$_update_metadata_failed" -eq 0 ]; return $?; }
    set -- "$MERVLAN_BACKUP_DIR"/mervlan.backup.*.tar.gz
    [ -e "$1" ] || { [ "$_update_metadata_failed" -eq 0 ]; return $?; }

    BACKUPS_LIST="$(ls "$MERVLAN_BACKUP_DIR"/mervlan.backup.*.tar.gz 2>/dev/null | sort -r)"

    # Temporary working directory for extracting changelog.txt only
    META_TMP="$TMP_DIR/backup_meta.$$"
    if ! mkdir -p "$META_TMP" 2>/dev/null; then
        warn -c cli,vlan "Could not prepare backup metadata extraction workspace"
        return 1
    fi

    idx=0
    for b in $BACKUPS_LIST; do
        idx=$((idx + 1))
        [ "$idx" -gt 3 ] && break

        base="$(basename "$b" .tar.gz)"    # mervlan.backup.YYYYMMDD-HHMMSS
        ts="${base#mervlan.backup.}"       # YYYYMMDD-HHMMSS

        # ----- date: YYYY-MM-DD -----
        date_part="${ts%%-*}"             # YYYYMMDD
        time_part="${ts#*-}"              # HHMMSS (or HHMM)

        yyyy=${date_part%????}            # 2025
        mmdd=${date_part#????}            # 1213
        mm=${mmdd%??}                     # 12
        dd=${mmdd#??}                     # 13
        date_fmt="$yyyy-$mm-$dd"

        # ----- time: HH:MM -----
        hh=${time_part%${time_part#??}}
        mm_rest=${time_part#??}
        mm2=${mm_rest%${mm_rest#??}}
        [ -z "$hh" ] && hh="00"
        [ -z "$mm2" ] && mm2="00"
        time_fmt="$hh:$mm2"

        version="none"

        if [ -n "$META_TMP" ]; then
            # Find changelog.txt inside the archive (path will be like mervlan.backup.YYYY.../changelog.txt)
            cl_path="$(tar -tzf "$b" 2>/dev/null | grep '/changelog\.txt$' | head -n 1)"

            if [ -n "$cl_path" ]; then
                # Make sure directory exists for extraction
                cl_dir="$META_TMP/$(dirname "$cl_path")"
                if ! mkdir -p "$cl_dir" 2>/dev/null; then
                    warn -c cli,vlan "Could not prepare backup metadata path for $b"
                    _update_metadata_failed=1
                    continue
                fi

                # Extract ONLY changelog.txt into META_TMP
                if ! tar -xzf "$b" -C "$META_TMP" "$cl_path" >/dev/null 2>&1; then
                    warn -c cli,vlan "Could not read changelog metadata from $b"
                    _update_metadata_failed=1
                    continue
                fi

                if [ -f "$META_TMP/$cl_path" ]; then
                    # First non-empty line
                    first_line="$(sed -n '1{/^[[:space:]]*$/d;p;q}' "$META_TMP/$cl_path" 2>/dev/null)"

                    # Expecting:  "mervlan vX.XX"
                    # Grab the last whitespace-separated field as candidate version
                    candidate="${first_line##* }"

                    case "$candidate" in
                        v*)
                            version="$candidate"
                            ;;
                        *)
                            # If it doesn't start with v, keep "none"
                            :
                            ;;
                    esac
                fi
            fi
        fi

        case "$idx" in
            1) json_set_array "BACKUP_1" "$version $date_fmt $time_fmt" || _update_metadata_failed=1 ;;
            2) json_set_array "BACKUP_2" "$version $date_fmt $time_fmt" || _update_metadata_failed=1 ;;
            3) json_set_array "BACKUP_3" "$version $date_fmt $time_fmt" || _update_metadata_failed=1 ;;
        esac
    done

    # Clean up extracted changelog files so nothing lingers
    if [ -n "$META_TMP" ] && [ -d "$META_TMP" ] && ! rm -rf "$META_TMP" 2>/dev/null; then
        warn -c cli,vlan "Could not remove backup metadata extraction workspace $META_TMP"
        _update_metadata_failed=1
    fi
    [ "$_update_metadata_failed" -eq 0 ]
}


# ========================================================================== #
# CLEANUP HANDLER                                                            #
# ========================================================================== #

update_pool_state_unresolved() {
	if type mnj_pool_state_unresolved >/dev/null 2>&1; then
		mnj_pool_state_unresolved
		return $?
	fi
	case "${MNJ_POOL_ACTIVE:-0}" in ''|0) return 1 ;; *) return 0 ;; esac
}

update_abort_node_pool() {
	update_pool_state_unresolved || return 0
	if ! type mnj_pool_abort_active >/dev/null 2>&1; then
		UPDATE_POOL_ABORT_FAILED="1"
		error -c cli,vlan "Update cleanup could not reconcile active node workers; retaining locks and recovery state"
		return 1
	fi
	if ! mnj_pool_abort_active failed update-exit; then
		UPDATE_POOL_ABORT_FAILED="1"
		error -c cli,vlan "Update cleanup could not stop and reconcile active node workers; retaining locks and recovery state"
		return 1
	fi
	if ! update_pool_state_unresolved; then UPDATE_POOL_ABORT_FAILED="0"; return 0; fi
	UPDATE_POOL_ABORT_FAILED="1"
	error -c cli,vlan "Update cleanup left active node workers unresolved; retaining locks and recovery state"
	return 1
}

cleanup_tmp() {
	# EXIT-trap callers pass the real status; return status alone does not
	# alter the shell's process result under Dash or BusyBox ash.
	_update_cleanup_rc=${1:-$?}
	_update_cleanup_failed=0
	_update_pool_cleanup_ready="1"
	# A signal-path abort failure means rollback was intentionally skipped.
	# EXIT cleanup must preserve that decision rather than retrying into a
	# releasable maintenance state after the interrupted update was left active.
	if [ "$UPDATE_POOL_ABORT_FAILED" = "1" ]; then
		_update_pool_cleanup_ready="0"
		_update_cleanup_failed=1
		UPDATE_PRESERVE_TMP="1"
		UPDATE_PRESERVE_JFFS="1"
	elif [ "$UPDATE_RECOVERY_REQUIRED" = "1" ]; then
		_update_pool_cleanup_ready="0"
		_update_cleanup_failed=1
		UPDATE_PRESERVE_TMP="1"
		UPDATE_PRESERVE_JFFS="1"
	elif [ "${_update_private_handoff:-0}" != 1 ] && ! update_abort_node_pool; then
		_update_pool_cleanup_ready="0"
		_update_cleanup_failed=1
		UPDATE_PRESERVE_TMP="1"
		UPDATE_PRESERVE_JFFS="1"
	fi
	if [ "$_update_pool_cleanup_ready" = "1" ]; then
		if [ "${_update_private_handoff:-0}" != 1 ] && [ "$UPDATE_PRESERVE_JFFS" != "1" ]; then
			update_remove_jffs_stage "$UPDATE_JFFS_STAGE" || _update_cleanup_failed=1
		fi
		# UPDATE_JFFS_OLD is removed only after success or restored during rollback.
		# Preserve it if activation failed so the administrator still has the exact
		# pre-update tree beside the persistent backups.
		if [ "${_update_private_handoff:-0}" != 1 ] &&
		   [ "$UPDATE_PRESERVE_JFFS" != "1" ] && [ "$UPDATE_ACTIVATION_STARTED" != "1" ]; then
			update_remove_jffs_stage "$UPDATE_JFFS_OLD" || _update_cleanup_failed=1
		fi
		if [ "$UPDATE_PRESERVE_TMP" != "1" ] && [ -n "$TMP_BASE" ] && [ -d "$TMP_BASE" ]; then
			rm -rf "$TMP_BASE" 2>/dev/null || _update_cleanup_failed=1
		fi
		if [ "${UPDATE_RC3_MANAGER_BARRIER_OWNED:-0}" = "1" ] &&
		   [ "${UPDATE_SUCCESS_FINALIZING:-0}" != "1" ] &&
		   [ "$UPDATE_RECOVERY_REQUIRED" != "1" ]; then
			if ! update_rc3_publication_barrier_release_manager; then
				_update_cleanup_failed=1
				update_mark_recovery_required
				error -c cli,vlan "Update cleanup could not release the RC3 Manager publication barrier; maintenance and recovery state retained"
			fi
		fi
		if [ "$UPDATE_MAINTENANCE_LOCK_OWNED" = "1" ] &&
		   [ "${UPDATE_SUCCESS_FINALIZING:-0}" != "1" ] &&
		   [ "$UPDATE_RECOVERY_REQUIRED" != "1" ]; then
			if type merv_owner_lock_release >/dev/null 2>&1 &&
			   merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$UPDATE_MAINTENANCE_LOCK_NONCE" 2>/dev/null; then
				UPDATE_MAINTENANCE_LOCK_OWNED="0"
			else
				_update_cleanup_failed=1
				if [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" = 1 ]; then
					error -c cli,vlan "Update records are clear, but cleanup could not release the maintenance owner lock"
				else
					error -c cli,vlan "Update cleanup could not release the maintenance owner lock; recovery is required"
				fi
			fi
		fi
		if [ "${UPDATE_RC3_ACTION_BARRIER_RELEASE:-0}" = "1" ] &&
		   [ "${UPDATE_SUCCESS_FINALIZING:-0}" != "1" ] &&
		   [ "$UPDATE_RECOVERY_REQUIRED" != "1" ]; then
			if ! update_rc3_publication_barrier_action_release; then
				_update_cleanup_failed=1
				update_mark_recovery_required
				error -c cli,vlan "Update cleanup could not release the RC3 action publication barrier"
			fi
		fi
	else
		if [ "${_update_private_handoff:-0}" = 1 ]; then
			error -c cli,vlan "Combined Update cleanup retained the workspace and maintenance ownership for Recovery"
		elif [ "$UPDATE_RECOVERY_REQUIRED" = "1" ]; then
			error -c cli,vlan "Update cleanup preserved recovery data and maintenance owner lock because rollback recovery remains incomplete"
		else
			error -c cli,vlan "Update cleanup preserved recovery data and maintenance owner lock because active node workers remain unresolved"
		fi
	fi
	if [ -n "${TMP_BASE:-}" ] && [ -d "$TMP_BASE" ] && \
	   { [ "$UPDATE_PRESERVE_TMP" = "1" ] || [ "$_update_cleanup_failed" -ne 0 ]; }; then
		_update_retained_kb=$(update_path_size_kb "$TMP_BASE")
		case "$_update_retained_kb" in ''|*[!0-9]*|0) _update_retained_size=unknown ;;
			*) _update_retained_size="${_update_retained_kb}KB" ;;
		esac
		error -c cli,vlan "Update temporary data retained at $TMP_BASE (${_update_retained_size}); inspect before removal"
	fi
	[ "$_update_cleanup_failed" -eq 0 ] || _update_cleanup_rc=1
	return "$_update_cleanup_rc"
}

# Retire only this run's ordinary-format workspace records.
update_m3_clear_unprepared() {
	local journal_run=
	merv_update_owner_context_valid && merv_update_legacy_journal_path || return 1
	merv_update_quiesce_state
	case "$MERV_UPDATE_QUIESCE_STATE" in
		absent) ;;
		active) [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$UPDATE_RUN_ID" ] || return 1 ;;
		*) return 1 ;;
	esac
	merv_update_journal_state
	case "$MERV_UPDATE_JOURNAL_STATE" in
		absent|completed) ;;
		active)
			journal_run=$(merv_update_journal_get run_id '') &&
			[ "$journal_run" = "$UPDATE_RUN_ID" ] &&
			[ "$MERV_UPDATE_JOURNAL_ACTIVATION" = 0 ] || return 1 ;;
		*) return 1 ;;
	esac
	if [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" = 1 ]; then
		# The coordinator observed a synchronous return before original backup
		# preparation or delegation. Recheck the live owner and exact boundary.
		[ "$journal_run" = "$UPDATE_M3_PREPARATION_RUN" ] &&
		[ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_JOURNAL_QUIESCED" = 1:1 ] &&
		[ "$(merv_update_journal_get phase ''):$(merv_update_journal_get detail '')" = quiesced:none ] &&
		[ "$(merv_update_journal_get nodes_touched ''):$(merv_update_journal_get backup_ready '')" = 0:0 ] &&
		[ "$(merv_update_journal_get tmp_base ''):$(merv_update_journal_get stage_path '')" = "$TMP_BASE:$STAGE_DIR" ] &&
		[ "$(merv_update_journal_get archive_path ''):$(merv_update_journal_get original_path '')" = "$ARCHIVE:$UPDATE_ORIGINAL_DIR" ] &&
		[ "$(merv_update_journal_get jffs_stage_path ''):$(merv_update_journal_get jffs_old_path '')" = "$UPDATE_JFFS_STAGE:$UPDATE_JFFS_OLD" ] &&
		update_m3_boot_controller_valid && update_m3_context_valid &&
		merv_owner_lock_owner_matches "$UPDATE_MAINTENANCE_LOCK" "$UPDATE_MAINTENANCE_LOCK_NONCE" &&
		[ "$DESTRUCTIVE_TOUCHED:$UPDATE_ACTIVATION_STARTED:$TEARDOWN_DONE:$UPDATE_NODES_TOUCHED" = 0:0:0:0 ] &&
		[ "${UPDATE_M3_REPAIR_DELEGATION_ATTEMPTED:-0}:$UPDATE_M3_PUBLISH_ATTEMPTED:$UPDATE_M3_RUNTIME_ATTEMPTED" = 0:0:0 ] &&
		[ "$UPDATE_POOL_ABORT_FAILED" = 0 ] && ! update_pool_state_unresolved &&
		update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
		merv_maintenance_recovery_direct_gate &&
		update_m3_publication_original_valid "$MERV_BASE" || {
			error -c cli,vlan "Preparation cleanup could not verify the transaction owner, installed control files, or pre-mutation state."
			return 1
		}
		info -c cli,vlan "No installation replacement or Repair publication occurred. Retiring the failed preparation transaction."
		update_cleanup_tree "$TMP_BASE" && update_path_absent_authoritative "$TMP_BASE" || {
			error -c cli,vlan "Could not retire the private preparation workspace."
			return 1
		}
	fi
	merv_update_quiesce_clear &&
	merv_update_state_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" &&
	{ [ -z "$journal_run" ] || merv_update_journal_clear; } &&
	{ [ -z "$journal_run" ] || merv_update_state_absent_authoritative "$MERV_UPDATE_JOURNAL"; } &&
	sync
}

# BEGIN MERVLAN_UPDATE_CLEANUP_EXIT_CONTRACT
update_cleanup_on_exit() {
	_update_exit_prior_rc=$?
	trap - EXIT
	if [ "${UPDATE_RC3_REPAIR_CHILD_ACTIVE:-0}" = "1" ]; then
		update_mark_recovery_required
	fi
	if type update_m3_preparation_unresolved >/dev/null 2>&1 && update_m3_preparation_unresolved &&
	   [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" != 1 ]; then
		update_mark_recovery_required
	fi
	if [ "${_update_private_handoff:-0}" = 1 ] && [ "$UPDATE_M3_LIFECYCLE_STARTED" = 1 ] &&
	   { [ "$UPDATE_M3_PREPARATION_ENTERED" = 0 ] || [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" = 1 ]; } &&
	   [ "$UPDATE_RECOVERY_REQUIRED" = 0 ]; then
		if update_m3_clear_unprepared; then
			UPDATE_PRESERVE_TMP=0
			if [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" = 1 ]; then
				info -c cli,vlan "Update journal and quiescence records cleared."
			fi
		else
			error -c cli,vlan "Could not confirm safe Update transaction retirement. Recovery is required."
			update_mark_recovery_required
		fi
	fi
	case "${UPDATE_M3_FLEET:-none}" in
		active|unconfirmed)
			error -c cli,vlan "Target committed and transaction retired. Fleet completion is unconfirmed. Inspect retained Node jobs under $TMP_DIR/node_jobs and controller evidence at $TMP_BASE and $_update_private_dir before further Node work."
			[ "$_update_exit_prior_rc" -ne 0 ] || _update_exit_prior_rc=1
			exit "$_update_exit_prior_rc"
			;;
	esac
	cleanup_tmp "$_update_exit_prior_rc" || :
	if [ "${_update_private_handoff:-0}" = 1 ]; then
		if [ "$UPDATE_RECOVERY_REQUIRED" = 1 ]; then
			if [ "$UPDATE_M3_TARGET_RETIRED" = 1 ] || [ "$UPDATE_M3_ORIGINAL_RESTORED" = 1 ]; then
				error -c cli,vlan "Transaction retired, but controller cleanup is incomplete. Private evidence retained at $_update_private_dir"
			else
				error -c cli,vlan "Combined Update requires Recovery because the preparation or mutation boundary could not be retired. Private evidence retained at $_update_private_dir"
			fi
		elif [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}:$UPDATE_MAINTENANCE_LOCK_OWNED" = 1:1 ]; then
			error -c cli,vlan "Maintenance release is unconfirmed. Private evidence retained at $_update_private_dir"
		elif ! update_m3_cleanup_controller; then
			error -c cli,vlan "Could not remove the private Update controller at $_update_private_dir"
			_update_cleanup_failed=1
		fi
	fi
	if [ "${UPDATE_M3_RETIRABLE_PREPARATION_FAILURE:-0}" = 1 ] && [ "$UPDATE_RECOVERY_REQUIRED" = 0 ] &&
	   [ "$UPDATE_MAINTENANCE_LOCK_OWNED" = 0 ]; then
		info -c cli,vlan "Update maintenance ownership released."
		if [ "${_update_cleanup_failed:-1}" = 0 ]; then
			info -c cli,vlan "Failed Update transaction retired."
			if [ "$UPDATE_M3_PREPARATION_STEP" = "DHCP Hold verification" ]; then
				warn -c cli,vlan "DHCP Hold verification remains an admission requirement. Check the DHCP Hold evidence before retrying."
			fi
		fi
	fi
	# cleanup_tmp sets this flag independently of the original action status.
	# Preserve an existing failure/signal code; turn prior success into failure
	# when cleanup could not remove scratch data or release owned state.
	if [ "${_update_cleanup_failed:-1}" -ne 0 ] && [ "$_update_exit_prior_rc" -eq 0 ]; then
		_update_exit_prior_rc=1
	fi
	if [ "${_update_private_handoff:-0}" = 1 ] && [ "$UPDATE_M3_TARGET_RETIRED" = 1 ]; then
		if [ "$_update_exit_prior_rc" = 0 ] && [ "$UPDATE_M3_FLEET" = partial ]; then
			warn -c cli,vlan "Combined Repair and Update completed successfully with warnings. MAIN target committed and transaction retired. Review the named fleet warnings. Original backup: $UPDATE_BACKUP_FINAL"
		elif [ "$_update_exit_prior_rc" = 0 ]; then
			info -c cli,vlan "Combined Repair and Update completed. Target committed and transaction retired. Original backup: $UPDATE_BACKUP_FINAL"
		else
			error -c cli,vlan "Target committed and transaction retired. Controller exit status: $_update_exit_prior_rc"
		fi
	fi
	exit "$_update_exit_prior_rc"
}
# END MERVLAN_UPDATE_CLEANUP_EXIT_CONTRACT

handle_update_signal() {
	_update_signal_status="$1"
	[ "$UPDATE_SIGNAL_HANDLING" = "0" ] || exit "$_update_signal_status"
	UPDATE_SIGNAL_HANDLING="1"
	trap - INT TERM
	warn -c cli,vlan "Update interrupted; stopping safely"
	if [ "${UPDATE_M3_TARGET_RETIRED:-0}" = 1 ] || [ "${UPDATE_M3_ORIGINAL_RESTORED:-0}" = 1 ]; then
		exit "$_update_signal_status"
	fi
	if [ "${UPDATE_M3_RUNTIME_ATTEMPTED:-0}" = 1 ]; then
		update_mark_recovery_required
		error -c cli,vlan "Combined Update was interrupted during runtime, finalization, or Recovery. Transaction evidence is retained."
		exit "$_update_signal_status"
	fi
	if update_m3_preparation_unresolved; then
		update_mark_recovery_required
		error -c cli,vlan "Update preparation was interrupted; recovery evidence and maintenance ownership are retained"
		exit "$_update_signal_status"
	fi
	[ "${_update_private_handoff:-0}" != 1 ] || exit "$_update_signal_status"
	if [ "${UPDATE_RC3_REPAIR_CHILD_ACTIVE:-0}" = "1" ]; then
		update_mark_recovery_required
		update_record_phase finalization-failed rc3_candidate_interrupted || :
		error -c cli,vlan "RC3 Repair child was interrupted; installed-file state is uncertain. Keep the maintenance owner and quiesce marker; validate and restore the durable backup through the standalone recovery helper under an approved recovery plan."
		exit "$_update_signal_status"
	fi
	_update_signal_pool_ready="1"
	if ! update_abort_node_pool; then
		_update_signal_pool_ready="0"
		UPDATE_PRESERVE_TMP="1"
		UPDATE_PRESERVE_JFFS="1"
	fi
	if [ "$_update_signal_pool_ready" = "1" ] && update_activation_started; then
		if restore_update_original_tree; then
			error -c cli,vlan "Interrupted update rolled back to the original main-router installation"
		else
			update_mark_recovery_required
			error -c cli,vlan "Interrupted update rollback failed; recovery data and the maintenance owner lock remain preserved"
		fi
	fi
	exit "$_update_signal_status"
}

trap update_cleanup_on_exit EXIT
trap 'handle_update_signal 130' INT
trap 'handle_update_signal 143' TERM

update_m3_admit_local_settings() {
	[ ! -L "$SETTINGS_FILE" ] && [ -r "$SETTINGS_FILE" ] && [ -f "$SETTINGS_FILE" ] &&
	json_validate_file "$SETTINGS_FILE" &&
	[ "$(json_get_flag IS_NODE '' "$SETTINGS_FILE")" = 0 ] &&
	update_path_absent_authoritative "$MERV_BASE/.is_node" ||
		fail_update preflight "Combined Update requires valid settings on the main router"
	PRE_BOOT_ENABLED=$(json_get_section_value General BOOT_ENABLED "$SETTINGS_FILE")
	case "$PRE_BOOT_ENABLED" in
		0|1) ;;
		*) fail_update preflight "Could not verify the original boot setting" ;;
	esac
}

update_m3_preflight_nodes() {
	local slot ip
	MERV_SSH_LAST_REASON= MERV_SSH_LAST_DETAIL= MERV_SSH_TRUST_LAST_REASON=
	merv_ssh_preflight_node_lines "$UPDATE_M3_NODES" "$SETTINGS_FILE" || return 1
	while IFS=' ' read -r slot ip; do
		merv_ssh_test "$slot" "$ip" </dev/null || return 1
	done <<M3_PREFLIGHT_NODES
$UPDATE_M3_NODES
M3_PREFLIGHT_NODES
}

update_m3_admit_nodes() (
	[ -n "$UPDATE_M3_NODES" ] || return 0
	# Use the audited original helper before preparation creates its private copy.
	MERV_SSH_HOSTKEY_PROBE_CMD="$MERV_BASE/functions/ssh_hostkey_probe.sh"
	unset MERV_SSH_TEST_PROBE_FILE MERV_SSH_PREFLIGHT_ENDPOINT_MAP MERV_SSH_SYNC_ENDPOINT_MAP \
		MERV_SSH_CONTEXT_SETTINGS_FILE MERV_SSH_CONTEXT_KEY MERV_SSH_CONTEXT_PUBKEY
	MERV_SSH_CONTEXT_READONLY=1
	[ "$(update_m3_sha256 "$MERV_SSH_HOSTKEY_PROBE_CMD")" = "$UPDATE_M3_ORIGINAL_PROBE_SHA256" ] &&
	[ ! -L "$SSH_KEY" ] && [ -f "$SSH_KEY" ] &&
	[ ! -L "$SSH_PUBKEY" ] && [ -s "$SSH_PUBKEY" ] &&
	update_preflight_nodes_with_retry update_m3_preflight_nodes
)

# ========================================================================== #
# MODE / CHANNEL PARSING                                                     #
# ========================================================================== #

# The backup/restore engine is kept separate from the download/update path,
# but update_mervlan.sh remains the public CLI entry point. If that engine is
# damaged, the standalone helper under mervlan_backups is the safe fallback.
if [ "$_update_private_handoff" = 1 ]; then
	case "$1" in
		backup|inventory|undo|restore|rc3-repair-candidate)
			fail_update cli "The Repair selector applies only to Update source selection"
			;;
	esac
fi
case "$1" in
	backup|inventory|undo)
		if [ -f "$MERV_BASE/functions/mervlan_backup.sh" ]; then
			exec sh "$MERV_BASE/functions/mervlan_backup.sh" "$@"
		fi
		echo "Backup management is unavailable: mervlan_backup.sh is missing" >&2
		exit 1
		;;
	restore)
		if [ -f "$MERV_BASE/functions/mervlan_backup.sh" ]; then
			exec sh "$MERV_BASE/functions/mervlan_backup.sh" "$@"
		fi
		echo "Restore management is unavailable because mervlan_backup.sh is missing." >&2
		echo "Use $MERVLAN_BACKUP_DIR/recover.sh list, check, and restore for emergency recovery." >&2
		exit 1
		;;
esac

#
#   update_mervlan.sh                  -> MODE=update, CHANNEL=main
#   update_mervlan.sh dev              -> MODE=update, CHANNEL=dev
#   update_mervlan.sh update dev       -> MODE=update, CHANNEL=dev
#   update_mervlan.sh refs/tags/vX.Y.Z -> MODE=update, CHANNEL=refs/tags/vX.Y.Z
#

MODE="update"
CHANNEL="main"
UPDATE_SOURCE="remote"
UPDATE_LOCAL_ARCHIVE=""
UPDATE_LOG_POLICY="keep"
UPDATE_LEGACY_FALLBACK="0"

set_update_log_policy() {
	_update_policy_arg="$1"
	case "$_update_policy_arg" in
		""|--logs=keep|keep) UPDATE_LOG_POLICY="keep" ;;
		--logs=clear|clear) UPDATE_LOG_POLICY="clear" ;;
		*) fail_update cli "Invalid update log policy: $_update_policy_arg (expected --logs=keep or --logs=clear)" ;;
	esac
}

case "$1" in
	""|main|dev|refs/*)
		# old/simple usage: first arg is the channel directly
		if [ -n "$1" ]; then
			CHANNEL="$1"
		fi
		set_update_log_policy "${2:-}"
		;;
	update)
		MODE="update"
		if [ "${2:-}" = "legacy" ]; then
			# The legacy GUI event is only a compatibility transport. It may
			# consult custom_settings.txt after the maintenance lock is owned;
			# canonical encoded refs never use this fallback path.
			CHANNEL="main"
			UPDATE_LEGACY_FALLBACK="1"
			set_update_log_policy "${3:-}"
		else
			CHANNEL="${2:-main}"
			set_update_log_policy "${3:-}"
		fi
		;;
	local)
		UPDATE_SOURCE="local"
		UPDATE_LOCAL_ARCHIVE="${2:-}"
		[ -n "$UPDATE_LOCAL_ARCHIVE" ] || fail_update cli "Local update requires an absolute archive path"
		case "$UPDATE_LOCAL_ARCHIVE" in /*) ;; *) fail_update cli "Local update archive path must be absolute" ;; esac
		[ -L "$UPDATE_LOCAL_ARCHIVE" ] && fail_update cli "Local update archive must not be a symbolic link"
		[ -f "$UPDATE_LOCAL_ARCHIVE" ] && [ -s "$UPDATE_LOCAL_ARCHIVE" ] || \
			fail_update cli "Local update archive must be a nonempty regular file"
		[ "$#" -le 3 ] || fail_update cli "Local update accepts only an archive path and optional --logs policy"
		set_update_log_policy "${3:-}"
		;;
	rc3-repair-candidate)
		MODE="rc3-repair-candidate"
		UPDATE_SOURCE="remote"
		UPDATE_LOG_POLICY="keep"
		UPDATE_RC3_REPAIR_MODE="1"
		UPDATE_RC3_REPAIR_INPUT="${2:-}"
		UPDATE_RC3_REPAIR_REF="${3:-}"
		[ "$#" -eq 3 ] || fail_update cli "RC3 candidate mode requires a private candidate path and one pinned source ref"
		update_rc3_input_path_shape_valid "$UPDATE_RC3_REPAIR_INPUT" || fail_update cli "RC3 candidate path is outside the private trial directory"
		update_rc3_context_valid || fail_update cli "RC3 candidate mode is restricted to the canonical installation and Update paths"
		[ -n "$UPDATE_RC3_REPAIR_REF" ] || fail_update cli "RC3 candidate mode requires a pinned source commit or ref"
		case "$UPDATE_RC3_REPAIR_REF" in ''|*[!A-Za-z0-9._/-]*|*..*|*//*|/*|*/) fail_update cli "RC3 source ref is malformed" ;; esac
		[ "${#UPDATE_RC3_REPAIR_REF}" -le 96 ] || fail_update cli "RC3 source ref is too long"
		;;
	*)
		echo "Usage: $0 [local /absolute/path/archive.tar.gz [--logs=keep|--logs=clear]|update [branch] [--logs=keep|--logs=clear]|backup|restore|main|dev|refs/<ref>]" >&2
		fail_update cli "Unknown mode/channel: $1"
		;;
esac

# GUI ref requests are written to custom_settings.txt by the Merlin parent form.
# Consume the newest value before resolving the download URL.  The value is
# one-shot: removing every copy prevents a custom branch/tag from unexpectedly
# overriding a later normal main/dev or CLI update.
update_gui_ref_transport_digest() {
	_update_grtd_file="${1:-}"
	[ -f "$_update_grtd_file" ] || return 1
	if type md5sum >/dev/null 2>&1; then
		_update_grtd_hash=$(md5sum "$_update_grtd_file" 2>/dev/null | awk 'NR == 1 { print $1 }')
		case "$_update_grtd_hash" in
			????????????????????????????????) printf '%s' "$_update_grtd_hash" | grep -q '^[0-9A-Fa-f][0-9A-Fa-f]*$' 2>/dev/null && { printf 'md5:%s\n' "$_update_grtd_hash"; return 0; } ;;
		esac
	fi
	if type cksum >/dev/null 2>&1; then
		_update_grtd_hash=$(cksum "$_update_grtd_file" 2>/dev/null | awk 'NR == 1 { print $1 ":" $2 }')
		case "$_update_grtd_hash" in [0-9]*:[0-9]*) printf 'cksum:%s\n' "$_update_grtd_hash"; return 0 ;; esac
	fi
	return 1
}

consume_gui_update_ref() {
	_gui_ref_file="${CUSTOM_SETTINGS_FILE:-/jffs/addons/custom_settings.txt}"
	GUI_UPDATE_REF=""
	[ -f "$_gui_ref_file" ] || return 1

	_gui_ref_raw=$(sed -n 's/^vlanmgr_update_ref=//p' "$_gui_ref_file" 2>/dev/null | tail -n 1 | tr -d '\r')
	[ -n "$_gui_ref_raw" ] || return 1
	_gui_ref_clean=$(printf '%s' "$_gui_ref_raw" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-')
	[ "$_gui_ref_clean" = "$_gui_ref_raw" ] || return 3
	case "$_gui_ref_clean" in
		*..*|*//*|*/|*/.|*.lock) return 3 ;;
	esac
	case "$_gui_ref_clean" in
		refs/heads/?*|refs/tags/v[0-9]*) GUI_UPDATE_REF="$_gui_ref_clean" ;;
		*) return 3 ;;
	esac
	_gui_ref_digest=$(update_gui_ref_transport_digest "$_gui_ref_file" 2>/dev/null) || return 2
	mkdir -p "$MERV_STATE_ROOT" 2>/dev/null || return 2
	_gui_ref_ledger="$MERV_UPDATE_CONSUMED_FILE"
	if [ -f "$_gui_ref_ledger" ] && grep -F -x -q "$_gui_ref_digest|$_gui_ref_raw" "$_gui_ref_ledger" 2>/dev/null; then
		return 1
	fi
	_gui_ref_tmp="${_gui_ref_ledger}.tmp.$$"
	( umask 077; { [ -f "$_gui_ref_ledger" ] && cat "$_gui_ref_ledger"; printf '%s|%s\n' "$_gui_ref_digest" "$_gui_ref_raw"; } > "$_gui_ref_tmp" ) 2>/dev/null || { rm -f "$_gui_ref_tmp" 2>/dev/null; return 2; }
	chmod 600 "$_gui_ref_tmp" 2>/dev/null || { rm -f "$_gui_ref_tmp" 2>/dev/null; return 2; }
	mv -f "$_gui_ref_tmp" "$_gui_ref_ledger" 2>/dev/null || { rm -f "$_gui_ref_tmp" 2>/dev/null; return 2; }
	return 0
}

# Leave a prior combined owner record in place, including after interruption.
merv_update_legacy_journal_path || {
	error -c cli,vlan "A combined or unreadable Update journal requires independent recovery"
	exit 1
}

# Acquire the same maintenance lock used by backup/restore/delete operations.
# The service-event handler locks individual event names, so it cannot by
# itself prevent an update and a restore from running at the same time. The
# owner library validates the full parent chain before creating anything.
if ! type merv_owner_lock_mutate >/dev/null 2>&1; then
	fail_update lock "Compatible maintenance lock mutation support is unavailable"
fi
if merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 1800 2 "mervlan_maintenance"; then
	UPDATE_MAINTENANCE_LOCK_OWNED="1"
	UPDATE_MAINTENANCE_LOCK_NONCE="${MERV_LOCK_NONCE:-}"
	UPDATE_MAINTENANCE_LOCK_START="${MERV_LOCK_START:-}"
	# Every child that operates inside this quiesced Update uses the exact
	# maintenance owner record; a bare MERV_UPDATE_OWNER flag is not authority.
	MERV_UPDATE_OWNER=1
	MERV_UPDATE_OWNER_PID="$$"
	MERV_UPDATE_OWNER_START="$UPDATE_MAINTENANCE_LOCK_START"
	MERV_UPDATE_OWNER_NONCE="$UPDATE_MAINTENANCE_LOCK_NONCE"
	# Child install/uninstall entry points authenticate this exact owner tuple;
	# the kind marker is descriptive and never sufficient without the journal,
	# quiesce state, and canonical owner match checked by lib_update_state.sh.
	MERV_MAINTENANCE_DELEGATION_KIND=update
	export MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START \
		MERV_UPDATE_OWNER_NONCE MERV_MAINTENANCE_DELEGATION_KIND
	if ! merv_update_owner_context_valid; then
		fail_update lock "Could not authenticate the Update maintenance owner context"
	fi
else
	fail_update busy "Another MerVLAN update, backup, restore, or deletion is already running"
fi

# Canonical ownership is necessary but not recovery authority. Ordinary Update
# must stop before GUI-ref consumption, log policy, quiesce, or any protected
# mutation when a prior transaction or foreign stage remains unresolved.
if ! type merv_maintenance_recovery_direct_gate >/dev/null 2>&1 ||
   ! merv_maintenance_recovery_direct_gate; then
	fail_update recovery "Unresolved maintenance-recovery state or foreign stage is present; explicit recovery is required"
fi

if merv_update_journal_requires_safe_boot; then
	error -c cli,vlan "An incomplete or malformed Update recovery record is active; use the recovery path before starting another Update"
	exit 1
fi

if [ "$_update_private_handoff" = 1 ]; then
	[ "$MERV_BASE:$TMP_DIR:$LOCKDIR:$MERV_STATE_ROOT" = /jffs/addons/mervlan:/tmp/mervlan_tmp:/tmp/mervlan_tmp/locks:/jffs/addons/mervlan_state ] &&
	[ "$MERV_UPDATE_JOURNAL:$MERV_UPDATE_QUIESCE_FILE" = "$MERV_STATE_ROOT/update.journal:$MERV_STATE_ROOT/update.quiesce" ] &&
	[ "$UPDATE_MAINTENANCE_LOCK:${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}" = "$LOCKDIR/mervlan_maintenance.lock:$LOCKDIR/mervlan_action.lock" ] ||
		fail_update preflight "Combined Update requires the canonical MerVLAN paths"
	merv_update_direct_admission_gate ||
		fail_update recovery "Existing Update state requires independent Recovery"
	update_m3_bind_original_publication && update_m3_publication_original_valid "$MERV_BASE" ||
		fail_update preflight "Installed MerVLAN generation is unsupported for combined Update"
	UPDATE_M3_ORIGINAL_PROBE_SHA256=$(update_m3_sha256 "$MERV_BASE/functions/ssh_hostkey_probe.sh") ||
		fail_update preflight "Could not bind the installed SSH probe"
	readonly UPDATE_M3_ORIGINAL_PROBE_SHA256
	update_m3_admit_local_settings
	UPDATE_M3_NODES=$(merv_node_list "$SETTINGS_FILE") ||
		fail_update preflight "Could not read the configured Nodes"
	readonly UPDATE_M3_NODES
	update_m3_admit_nodes ||
		fail_update ssh_trust "Combined Update blocked before mutation: configured Node trust, credentials, or connectivity could not be verified"
fi

# Read the external GUI ref only after the maintenance lock is owned.  The
# helper records a private ledger entry instead of deleting/re-writing the
# Merlin-owned custom_settings.txt transport file.
if [ "$MODE" = "update" ] && [ "$UPDATE_LEGACY_FALLBACK" = "1" ]; then
	consume_gui_update_ref
	_gui_ref_status=$?
	case "$_gui_ref_status" in
		0) CHANNEL="$GUI_UPDATE_REF"; info -c cli,vlan "Using one-shot GUI update ref: $CHANNEL" ;;
		1) ;;
		2) fail_update cli "Could not safely consume the pending GUI update ref" ;;
		*) fail_update cli "Rejected invalid pending GUI update ref" ;;
	esac
fi

# Every configured node must be host-key verified before update log policy,
# backup creation, hook teardown, or any other update mutation begins.
if [ "$_update_private_handoff" = 0 ] && [ "$MODE" = "update" ] &&
   [ -f "$SETTINGS_FILE" ] && ! update_preflight_nodes_with_retry; then
	fail_update ssh_trust "Update blocked before mutation: complete node preflight failed (${MERV_SSH_LAST_REASON:-${MERV_SSH_TRUST_LAST_REASON:-unknown}})"
fi

# Apply the selected policy only after the shared maintenance lock is owned, so
# log clearing and update execution are one ordered transaction.  Truncate in
# place to preserve the public symlink targets.
if [ "$UPDATE_LOG_POLICY" = "clear" ]; then
	if type log_clear_all >/dev/null 2>&1; then
		log_clear_all || fail_update logs "Could not clear existing MerVLAN logs"
	else
		mkdir -p "${LOGROOT:-/tmp/mervlan_tmp/logs}" 2>/dev/null || \
			fail_update logs "Could not prepare the MerVLAN log directory"
		for _update_log in "${LOGROOT:-/tmp/mervlan_tmp/logs}"/*.log; do
			[ -f "$_update_log" ] || continue
			: > "$_update_log" 2>/dev/null || fail_update logs "Could not clear ${_update_log##*/}"
		done
	fi
	info -c cli,vlan "Existing MerVLAN log history cleared by update policy; complete update log begins here"
else
	info -c cli,vlan "Update log policy: preserving existing history (subject to configured log limits)"
fi

# ========================================================================== #
# CURL RESOLUTION (update mode only)                                         #
# ========================================================================== #

# find curl binary in PATH or fallback to /usr/sbin/curl
find_curl() {
	CURL_PATH=$(merv_cmd curl 2>/dev/null) || CURL_PATH=""
	if [ -n "$CURL_PATH" ]; then
		printf '%s\n' "$CURL_PATH"
	elif [ -x /usr/sbin/curl ]; then
		printf '%s\n' "/usr/sbin/curl"
	else
		return 1
	fi
}

download_update_archive() {
	_update_download_url="$1"
	_update_download_archive="$2"
	_update_download_part="${_update_download_archive}.part"
	_update_download_attempt=1
	_update_download_delay=1
	_update_download_max_attempts=5

	[ -n "${CURL_BIN:-}" ] && [ -n "$_update_download_url" ] && [ -n "$_update_download_archive" ] || return 1
	if ! rm -f "$_update_download_archive" "$_update_download_part"; then
		error -c cli,vlan "Could not clear stale download archive before retrying"
		return 1
	fi

	while [ "$_update_download_attempt" -le "$_update_download_max_attempts" ]; do
		if ! rm -f "$_update_download_part"; then
			error -c cli,vlan "Could not clear partial archive before download attempt $_update_download_attempt/$_update_download_max_attempts"
			return 1
		fi
		info -c cli,vlan "Download attempt $_update_download_attempt/$_update_download_max_attempts"
		"$CURL_BIN" -fsL --connect-timeout 15 --max-time 300 \
			"$_update_download_url" -o "$_update_download_part"
		_update_download_rc=$?

		if [ "$_update_download_rc" -eq 0 ] && [ -s "$_update_download_part" ]; then
			if mv -f "$_update_download_part" "$_update_download_archive"; then
				info -c cli,vlan "Download completed successfully on attempt $_update_download_attempt/$_update_download_max_attempts"
				return 0
			fi
			error -c cli,vlan "Download attempt $_update_download_attempt/$_update_download_max_attempts could not publish the completed archive"
			rm -f "$_update_download_part" || \
				error -c cli,vlan "Could not remove partial archive after publish failure"
			return 1
		fi

		if ! rm -f "$_update_download_part"; then
			error -c cli,vlan "Could not remove partial archive after failed download attempt $_update_download_attempt/$_update_download_max_attempts"
			return 1
		fi
		if [ "$_update_download_rc" -eq 0 ]; then
			_update_download_reason="curl rc=0; archive empty"
		else
			_update_download_reason="curl rc=$_update_download_rc"
		fi
		warn -c cli,vlan "Download attempt $_update_download_attempt/$_update_download_max_attempts failed ($_update_download_reason)"
		if [ "$_update_download_attempt" -eq "$_update_download_max_attempts" ]; then
			error -c cli,vlan "Download failed after $_update_download_max_attempts attempts ($_update_download_reason)"
			return 1
		fi
		info -c cli,vlan "Retrying download in ${_update_download_delay}s"
		sleep "$_update_download_delay" || return 1
		_update_download_delay=$((_update_download_delay * 2))
		_update_download_attempt=$((_update_download_attempt + 1))
	done
	return 1
}

# LOCAL ARCHIVE HELPERS BEGIN
acquire_local_update_archive() {
	_update_local_source="$1"
	_update_local_dest="$2"
	_update_local_part="${_update_local_dest}.part"
	case "$_update_local_source" in /*) ;; *) return 1 ;; esac
	[ -L "$_update_local_source" ] && return 1
	[ -f "$_update_local_source" ] && [ -s "$_update_local_source" ] || return 1
	rm -f "$_update_local_dest" "$_update_local_part" 2>/dev/null || return 1
	cp -p "$_update_local_source" "$_update_local_part" 2>/dev/null || {
		rm -f "$_update_local_part" 2>/dev/null || :
		return 1
	}
	[ -s "$_update_local_part" ] && mv -f "$_update_local_part" "$_update_local_dest" 2>/dev/null || {
		rm -f "$_update_local_part" 2>/dev/null || :
		return 1
	}
	return 0
}

# Validate the archive member list before extraction. BusyBox tar renders a
# hardlink as a normal-file listing with " -> target", while symlinks start
# with `l`; reject both formats rather than resolving link targets.
validate_update_archive_members() {
	_update_archive="$1"
	_update_members="$TMP_BASE/archive.members.$$"
	_update_verbose="$TMP_BASE/archive.verbose.$$"
	_update_seen="$TMP_BASE/archive.seen.$$"
	UPDATE_ARCHIVE_TOPDIR=""
	UPDATE_ARCHIVE_RAW_READY="0"
	rm -f "$_update_members" "$_update_verbose" "$_update_seen" "$RAW_ARCHIVE" 2>/dev/null || return 1

	if tar -tzf "$_update_archive" >"$_update_members" 2>/dev/null &&
	   tar -tvzf "$_update_archive" >"$_update_verbose" 2>/dev/null; then
		:
	else
		gzip -dc "$_update_archive" >"$RAW_ARCHIVE" 2>/dev/null || return 1
		tar -tf "$RAW_ARCHIVE" >"$_update_members" 2>/dev/null &&
			tar -tvf "$RAW_ARCHIVE" >"$_update_verbose" 2>/dev/null || return 1
		UPDATE_ARCHIVE_RAW_READY="1"
	fi

	[ -s "$_update_members" ] || return 1
	: >"$_update_seen" || return 1
	_update_member_count=0
	while IFS= read -r _update_member || [ -n "$_update_member" ]; do
		_update_member_normalized="$_update_member"
		case "$_update_member_normalized" in */) _update_member_normalized=${_update_member_normalized%/} ;; esac
		case "$_update_member_normalized" in
			''|/*|*'\\'*|*//*|*' '*|*'	'*|*..*|.|./*|*/.|*/./*|..|../*|*/..|*/../*|*[!A-Za-z0-9._/-]*) return 1 ;;
		esac
		_update_member_root="${_update_member_normalized%%/*}"
		case "$_update_member_root" in ''|.|..|-*|*[!A-Za-z0-9._-]*) return 1 ;; esac
		if [ -z "$UPDATE_ARCHIVE_TOPDIR" ]; then
			UPDATE_ARCHIVE_TOPDIR="$_update_member_root"
		elif [ "$UPDATE_ARCHIVE_TOPDIR" != "$_update_member_root" ]; then
			return 1
		fi
		case "$_update_member_normalized" in
			"$UPDATE_ARCHIVE_TOPDIR"|"$UPDATE_ARCHIVE_TOPDIR"/*) : ;;
			*) return 1 ;;
		esac
		grep -Fqx "$_update_member_normalized" "$_update_seen" 2>/dev/null && return 1
		printf '%s\n' "$_update_member_normalized" >>"$_update_seen" || return 1
		_update_member_count=$((_update_member_count + 1))
		[ "$_update_member_count" -le 4096 ] || return 1
	done <"$_update_members"
	[ -n "$UPDATE_ARCHIVE_TOPDIR" ] || return 1

	while IFS= read -r _update_verbose_line || [ -n "$_update_verbose_line" ]; do
		_update_verbose_type=$(printf '%s' "$_update_verbose_line" | cut -c1)
		case "$_update_verbose_type" in -|d) ;; *) return 1 ;; esac
		case "$_update_verbose_line" in *' -> '*|*' link to '*) return 1 ;; esac
	done <"$_update_verbose"
	return 0
}
# LOCAL ARCHIVE HELPERS END

# BEGIN M3 PREPARATION HELPERS
# A matching manifest header establishes structural eligibility. The Repair
# input phase validates the full contract and executable identity.

update_m3_context_valid() {
	[ "${UPDATE_MAINTENANCE_LOCK_OWNED:-0}" = 1 ] &&
	[ "${MERV_UPDATE_OWNER_PID:-}" = "$$" ] &&
	[ "${UPDATE_QUIESCE_ACTIVE:-0}" = 1 ] &&
	[ -n "${UPDATE_RUN_ID:-}" ] &&
	merv_update_owner_context_valid && merv_update_quiesce_active || return 1
	[ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$UPDATE_RUN_ID" ] || return 1
	[ "$TMP_BASE" = "$TMP_DIR/updates.$$" ] && [ "$ARCHIVE" = "$TMP_BASE/mervlan.tar.gz" ] &&
	[ "$UPDATE_ORIGINAL_DIR" = "$TMP_BASE/original" ] &&
	[ ! -L "$TMP_DIR" ] && [ -d "$TMP_DIR" ] &&
	[ ! -L "$TMP_BASE" ] && [ -d "$TMP_BASE" ] &&
	[ "$(LC_ALL=C ls -ld "$TMP_BASE" 2>/dev/null | cut -c1-10)" = drwx------ ]
}

update_m3_archive_unchanged() {
	if [ ! -L "$ARCHIVE" ] && [ -f "$ARCHIVE" ] && [ -s "$ARCHIVE" ] &&
	   _m3_bytes=$(wc -c <"$ARCHIVE" 2>/dev/null | tr -d '[:space:]') &&
	   case "$_m3_bytes" in ''|*[!0-9]*) false ;; *) true ;; esac &&
	   [ "${#_m3_bytes}" -le 7 ] && [ "$_m3_bytes" -gt 0 ] && [ "$_m3_bytes" -le 8388608 ] &&
	   [ "$_m3_bytes" = "${UPDATE_M3_ARCHIVE_BYTES:-}" ] &&
	   _m3_digest=$(update_m3_sha256 "$ARCHIVE") &&
	   [ "$_m3_digest" = "${UPDATE_M3_ARCHIVE_SHA256:-}" ]; then
		return 0
	fi
	# Source authorization is distinct from rollback evidence and BACKUP_READY.
	UPDATE_M3_SOURCE_READY=0
	UPDATE_M3_STAGE_READY=0
	UPDATE_M3_ORIGINAL_READY=0
	UPDATE_M3_PREPUBLICATION_READY=0
	UPDATE_M3_ARCHIVE_MEASURED_SHA256=''
	return 1
}

# Called after exactly one normal local or remote acquisition into ARCHIVE.
update_m3_freeze_source() {
	UPDATE_M3_SOURCE_READY=0
	UPDATE_M3_STAGE_READY=0
	UPDATE_M3_ORIGINAL_READY=0
	UPDATE_M3_ARCHIVE_MEASURED_SHA256=''
	UPDATE_M3_ARCHIVE_EXPANDED_BYTES=''
	UPDATE_M3_ARCHIVE_MEMBER_COUNT=''
	UPDATE_M3_ARCHIVE_COMPONENT_COUNT=''
	UPDATE_M3_ARCHIVE_LOGICAL_BYTES=''
	UPDATE_PRESERVE_TMP=1
	update_m3_context_valid || return 1
	[ ! -L "$ARCHIVE" ] && [ -f "$ARCHIVE" ] && [ -s "$ARCHIVE" ] || return 1
	UPDATE_M3_ARCHIVE_BYTES=$(wc -c <"$ARCHIVE" 2>/dev/null | tr -d '[:space:]') || return 1
	case "$UPDATE_M3_ARCHIVE_BYTES" in ''|*[!0-9]*) return 1 ;; esac
	[ "${#UPDATE_M3_ARCHIVE_BYTES}" -le 7 ] && [ "$UPDATE_M3_ARCHIVE_BYTES" -gt 0 ] && [ "$UPDATE_M3_ARCHIVE_BYTES" -le 8388608 ] || return 1
	UPDATE_M3_ARCHIVE_SHA256=$(update_m3_sha256 "$ARCHIVE") || return 1
	_m3_expanded=$(gzip -dc "$ARCHIVE" 2>/dev/null | head -c 16777217 | wc -c | tr -d '[:space:]') || return 1
	case "$_m3_expanded" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_m3_expanded" -le 16777216 ] || return 1
	update_require_space_kb "$TMP_DIR" 16384 'M3 source verification' '' return || return 1
	validate_update_archive_members "$ARCHIVE" || return 1
	# Count each member and each possible implicit parent from the validated
	# list. Repeated parents deliberately overestimate extraction allocation.
	UPDATE_M3_ARCHIVE_COMPONENT_COUNT=$(awk '{ n += gsub(/\//, "/") + 1 } END { if (n > 0) print n; else exit 1 }' "$TMP_BASE/archive.members.$$") || return 1
	# The tar stream can be smaller than the logical output for sparse files.
	# Use the already validated member and verbose lists as a bounded size
	# measurement; unknown formats leave the later extraction gate closed.
	UPDATE_M3_ARCHIVE_LOGICAL_BYTES=$(awk -v want="$_update_member_count" '
		FILENAME == ARGV[1] { p=$0; sub(/\/$/, "", p); names[p]++; next }
		{
			p=$NF; sub(/\/$/, "", p); n++
			if (NF != 6 || !(p in names) || seen[p]++ || length($1) != 10 ||
			    $1 !~ /^[-d][rwxStTs-]+$/ || $3 !~ /^[0-9]+$/ || length($3) > 8) { bad=1; next }
			if (substr($1, 1, 1) == "d" && $3 != 0) { bad=1; next }
			if (substr($1, 1, 1) == "-") sum += $3
		}
		END {
			for (p in names) if (!(p in seen)) bad=1
			if (bad || n != want || sum <= 0 || sum > 16777216) exit 1
			printf "%.0f\n", sum
		}
	' "$TMP_BASE/archive.members.$$" "$TMP_BASE/archive.verbose.$$") || UPDATE_M3_ARCHIVE_LOGICAL_BYTES=''
	update_m3_archive_unchanged || return 1
	case "$_update_member_count" in ''|*[!0-9]*) return 1 ;; esac
	[ "$_update_member_count" -gt 0 ] && [ "$_update_member_count" -le 4096 ] && [ "$_m3_expanded" -gt 0 ] || return 1
	UPDATE_M3_ARCHIVE_EXPANDED_BYTES=$_m3_expanded
	UPDATE_M3_ARCHIVE_MEMBER_COUNT=$_update_member_count
	UPDATE_M3_ARCHIVE_MEASURED_SHA256=$UPDATE_M3_ARCHIVE_SHA256
	UPDATE_M3_ARCHIVE_ROOT=$UPDATE_ARCHIVE_TOPDIR
	UPDATE_M3_SOURCE_READY=1
}

update_m3_target_entries_valid() {
	local unsupported paths path
	[ ! -L "$1" ] && [ -d "$1" ] || return 1
	# Check names before splitting paths, then check each object without following links.
	unsupported=$(LC_ALL=C find "$1" -name '*[!A-Za-z0-9._-]*' -print) &&
	[ -z "$unsupported" ] && paths=$(find "$1" -print) || return 1
	while IFS= read -r path; do
		[ ! -L "$path" ] && { [ -d "$path" ] || [ -f "$path" ]; } || return 1
	done <<M3_TREE_ENTRIES
$paths
M3_TREE_ENTRIES
}

# Compare both path sets, then inspect each corresponding entry once.
# Roots may have different modes (the transaction copy is private).
update_m3_trees_equal() (
	local from=$1 to=$2 left right path old new
	LC_ALL=C
	export LC_ALL
	update_m3_target_entries_valid "$from" && update_m3_target_entries_valid "$to" &&
	left=$(cd "$from" && find . -print) && right=$(cd "$to" && find . -print) || return 1
	left=$(printf '%s\n' "$left" | sort) && right=$(printf '%s\n' "$right" | sort) &&
	[ "$left" = "$right" ] || return 1
	while IFS= read -r path; do
		[ "$path" != . ] || continue
		old=$(ls -ld "$from/$path") && new=$(ls -ld "$to/$path") || return 1
		old=${old%% *} new=${new%% *}
		[ "${old%[+.@]}" = "${new%[+.@]}" ] || return 1
		case "$old" in
			-*) cmp -s "$from/$path" "$to/$path" || return 1 ;;
			d*) ;;
			*) return 1 ;;
		esac
	done <<M3_TREE_PATHS
$left
M3_TREE_PATHS
)

# This checks the declared protocol and required modes. The verified source
# and activation inventory bind the actual bytes for runtime and fleet work.
update_m3_target_runtime_contract() {
	local tree=$1 path contract mode
	while IFS=' ' read -r path contract mode; do
		case "$contract" in fleet-*) [ -n "${UPDATE_M3_NODES:-}" ] || continue ;; esac
		[ ! -L "$tree/$path" ] && [ -f "$tree/$path" ] && [ -r "$tree/$path" ] &&
		{ [ "$mode" = library ] || [ -x "$tree/$path" ]; } &&
		grep -Fxq "# MerVLAN combined Update contract: $contract" "$tree/$path" || return 1
	done <<M3_TARGET_RUNTIME
install.sh install-reinstall-v2 executable
uninstall.sh uninstall-reinstall-v1 executable
functions/mervlan_boot.sh boot-actions-v1 executable
functions/hw_probe.sh hardware-readback-v1 executable
settings/lib_owner_lock.sh owner-mutation-v1 library
functions/mervlan_recover.sh owner-mutation-v1 executable
functions/update_mervlan_repair.sh owner-mutation-v1 executable
functions/sync_nodes.sh fleet-sync-v1 executable
settings/mac_shield_snapshot.sh fleet-mac-v1 library
M3_TARGET_RUNTIME
}

update_m3_bind_stage() {
	UPDATE_M3_STAGE_READY=0
	UPDATE_M3_ORIGINAL_READY=0
	[ "${UPDATE_M3_SOURCE_READY:-0}" = 1 ] && update_m3_context_valid && update_m3_archive_unchanged || return 1
	[ "$STAGE_DIR" = "$TMP_BASE/stage" ] || return 1
	_m3_extract="$TMP_BASE/m3-source-check"
	(umask 077; mkdir "$_m3_extract") 2>/dev/null || return 1
	tar -xzf "$ARCHIVE" -C "$_m3_extract" 2>/dev/null || return 1
	_m3_source_tree="$_m3_extract/$UPDATE_M3_ARCHIVE_ROOT"
	update_filter_source_tree "$_m3_source_tree" || return 1
	if update_path_absent_authoritative "$STAGE_DIR"; then
		local stage_kb
		stage_kb=$(update_path_size_kb "$_m3_source_tree")
		[ "$stage_kb" -gt 0 ] || return 1
		update_require_space_kb "$TMP_DIR" "$stage_kb" 'M3 target staging' '' return || return 1
		(umask 077; mkdir "$STAGE_DIR" && cp -pR "$_m3_source_tree"/. "$STAGE_DIR"/) || return 1
	fi
	update_stage_core_valid "$STAGE_DIR" &&
	update_m3_trees_equal "$_m3_source_tree" "$STAGE_DIR" || return 1
	update_m3_target_runtime_contract "$STAGE_DIR" || {
		error -c cli,vlan "Target archive lacks a required combined Update runtime or fleet contract"
		return 1
	}
	_m3_engine="$STAGE_DIR/functions/update_mervlan_repair.sh"
	_m3_manifest="$STAGE_DIR/functions/update_mervlan_repair.manifest"
	[ ! -L "$_m3_engine" ] && [ -s "$_m3_engine" ] && [ -f "$_m3_engine" ] && [ -x "$_m3_engine" ] &&
	[ ! -L "$_m3_manifest" ] && [ -s "$_m3_manifest" ] && [ -f "$_m3_manifest" ] || return 1
	[ "$(sed -n '1p' "$_m3_manifest")" = format=2 ] && [ "$(sed -n '2p' "$_m3_manifest")" = cohort=control-plane ] || return 1
	sh -n "$_m3_engine" &&
	[ "$(update_m3_sha256 "$_m3_manifest")" = 3475336656abe00c73d86526f7a385ff7b7328abd9c2a4d3b58f008e40d30c15 ] || return 1
	UPDATE_M3_ENGINE_SHA256=$(update_m3_sha256 "$_m3_source_tree/functions/update_mervlan_repair.sh") || return 1
	UPDATE_M3_MANIFEST_SHA256=$(update_m3_sha256 "$_m3_source_tree/functions/update_mervlan_repair.manifest") &&
	UPDATE_M3_TARGET_STATE_SHA256=$(update_m3_sha256 "$_m3_source_tree/settings/lib_update_state.sh") &&
	UPDATE_M3_TARGET_RECOVERY_SHA256=$(update_m3_sha256 "$_m3_source_tree/functions/mervlan_recover.sh") || return 1
	UPDATE_M3_TARGET_MAINT_SHA256=$(update_m3_sha256 "$_m3_source_tree/settings/lib_maintenance_recovery.sh") &&
	UPDATE_M3_TARGET_IDENTITY_SHA256=$(update_m3_sha256 "$_m3_source_tree/settings/lib_identity.sh") &&
	UPDATE_M3_TARGET_OWNER_SHA256=$(update_m3_sha256 "$_m3_source_tree/settings/lib_owner_lock.sh") || return 1
	readonly UPDATE_M3_ENGINE_SHA256 UPDATE_M3_MANIFEST_SHA256 UPDATE_M3_TARGET_STATE_SHA256 UPDATE_M3_TARGET_RECOVERY_SHA256 \
		UPDATE_M3_TARGET_MAINT_SHA256 UPDATE_M3_TARGET_IDENTITY_SHA256 UPDATE_M3_TARGET_OWNER_SHA256
	update_m3_repair_input_cohort_valid && update_m3_publication_target_code_valid &&
	[ "$(env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin /bin/sh "$_m3_engine" --mervlan-update-contract)" = mervlan-update-repair-v2 ] &&
	[ "$(env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin /bin/sh "$STAGE_DIR/functions/mervlan_recover.sh" --mervlan-update-contract)" = mervlan-update-recovery-v2 ] &&
	(
		MERV_BASE=/dev/null
		unset LIB_UPDATE_STATE_LOADED
		. "$STAGE_DIR/settings/lib_update_state.sh" &&
		type merv_update_m3_target_context_valid merv_update_combined_read merv_update_combined_transition >/dev/null
	) || return 1
	update_m3_archive_unchanged || return 1
	UPDATE_M3_STAGE_READY=1
}

update_m3_mac_identity() {
	local db=$1
	merv_owner_lock_path_chain_safe "${db%/*}" || return 1
	if [ -e "$db" ] || [ -L "$db" ]; then
		update_m3_sha256 "$db"
	else
		update_path_absent_authoritative "$db" && printf '%s\n' absent
	fi
}

update_m3_mac_record() {
	local active checkpoint
	active=$(update_m3_mac_identity "$1") &&
	checkpoint=$(update_m3_mac_identity "$2") || return 1
	printf 'format=1\nactive=%s\ncheckpoint=%s\n' "$active" "$checkpoint"
}

update_m3_original_mac_capture() {
	local tree=$1 mac="$1/.backup_state/mac" capacity_kb=$2 bytes
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "$MERV_MAC_DB_JFFS" = "$MERV_BASE/tmp/mac_shield.db" ] &&
	(umask 077; set -C; update_m3_mac_record "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" >"$TMP_BASE/m3-mac-before" &&
		mkdir "$mac") || return 1
	if [ -e "$MERV_MAC_DB_ACTIVE" ]; then
		cp -p "$MERV_MAC_DB_ACTIVE" "$mac/active.db" &&
		chmod 600 "$mac/active.db" || return 1
		bytes=$(wc -c <"$mac/active.db" | tr -d '[:space:]') || return 1
		case "$bytes" in ''|*[!0-9]*) return 1 ;; esac
		[ "${#bytes}" -le 9 ] && [ "$bytes" -le "$((capacity_kb * 1024))" ] || return 1
	fi
	(umask 077; update_m3_mac_record "$mac/active.db" "$tree/tmp/mac_shield.db" >"$mac/format") &&
	cmp -s "$TMP_BASE/m3-mac-before" "$mac/format" &&
	update_m3_mac_record "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" |
		cmp -s - "$mac/format"
}

update_m3_original_mac_matches() {
	local record="$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac/format"
	[ -n "${UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$record")" = "$UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256" ] &&
	update_m3_mac_record "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" | cmp -s - "$record"
}

update_m3_prepare_original() {
	local active_kb=0 active_bytes file digest
	for file in lib_update_state lib_maintenance_recovery; do
		digest=$(printf '%s\n' "$UPDATE_M3_PARENT_PROFILE" | awk -v path="settings/$file.sh" '$3==path {print $1}') &&
		[ -n "$digest" ] || return 1
		case "$file" in
			lib_update_state) UPDATE_M3_ORIGINAL_STATE_SHA256=$digest ;;
			lib_maintenance_recovery) UPDATE_M3_ORIGINAL_MAINT_SHA256=$digest ;;
		esac
	done
	UPDATE_M3_RECOVERY_IDENTITIES="$UPDATE_M3_TARGET_RECOVERY_SHA256:$UPDATE_M3_ORIGINAL_STATE_SHA256:$UPDATE_M3_TARGET_STATE_SHA256:$UPDATE_M3_ORIGINAL_MAINT_SHA256:$UPDATE_M3_TARGET_MAINT_SHA256:$UPDATE_M3_TARGET_IDENTITY_SHA256:$UPDATE_M3_TARGET_OWNER_SHA256"
	readonly UPDATE_M3_RECOVERY_IDENTITIES UPDATE_M3_ORIGINAL_STATE_SHA256 UPDATE_M3_ORIGINAL_MAINT_SHA256
	UPDATE_M3_ORIGINAL_READY=0
	BACKUP_READY=0
	UPDATE_PRESERVE_TMP=1
	[ "${UPDATE_M3_SOURCE_READY:-0}:${UPDATE_M3_STAGE_READY:-0}" = 1:1 ] && update_m3_context_valid || return 1
	[ ! -e "$UPDATE_ORIGINAL_DIR" ] && [ ! -L "$UPDATE_ORIGINAL_DIR" ] || return 1
	UPDATE_M3_PREPARATION_STEP="original snapshot preparation"
	_m3_current_kb=$(update_path_size_kb "$MERV_BASE")
	case "$_m3_current_kb" in ''|0|*[!0-9]*) return 1 ;; esac
	[ "${#_m3_current_kb}" -le 7 ] || return 1
	# Budget the active database and record separately from the original tree.
	merv_owner_lock_path_chain_safe "${MERV_MAC_DB_ACTIVE%/*}" || return 1
	if [ -e "$MERV_MAC_DB_ACTIVE" ] || [ -L "$MERV_MAC_DB_ACTIVE" ]; then
		[ ! -L "$MERV_MAC_DB_ACTIVE" ] && [ -f "$MERV_MAC_DB_ACTIVE" ] && [ -r "$MERV_MAC_DB_ACTIVE" ] || return 1
		active_bytes=$(wc -c <"$MERV_MAC_DB_ACTIVE" | tr -d '[:space:]') || return 1
		case "$active_bytes" in ''|*[!0-9]*) return 1 ;; esac
		[ "${#active_bytes}" -le 9 ] || return 1
		active_kb=$(((active_bytes + 1023) / 1024))
	fi
	update_require_space_kb "$TMP_DIR" "$((_m3_current_kb * 3 + active_kb + 8))" 'M3 original and backup workspace' '' return || return 1
	cp -pR "$MERV_BASE" "$UPDATE_ORIGINAL_DIR" 2>/dev/null && update_filter_source_tree "$UPDATE_ORIGINAL_DIR" || return 1
	update_tree_valid "$UPDATE_ORIGINAL_DIR" &&
	update_m3_recovery_target_valid "$STAGE_DIR/functions/mervlan_recover.sh" &&
	env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin /bin/sh "$STAGE_DIR/functions/mervlan_recover.sh" \
		--mervlan-update-contract "$UPDATE_ORIGINAL_DIR" >/dev/null || return 1
	_m3_original_kb=$(update_path_size_kb "$UPDATE_ORIGINAL_DIR")
	case "$_m3_original_kb" in ''|0|*[!0-9]*) return 1 ;; esac
	update_require_space_kb "$MERVLAN_BACKUP_DIR" "$((_m3_original_kb + active_kb + 8))" 'M3 persistent backup' "$UPDATE_JFFS_RESERVE_KB" return || return 1
	UPDATE_M3_PREPARATION_STEP="durable backup and Recovery cache preparation"
	UPDATE_BACKUP_ARCHIVE_OK=0
	create_durable_preupdate_backup "$UPDATE_ORIGINAL_DIR" mac "$active_kb" || return 1
	[ "${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1 ] || return 1
	case "${UPDATE_BACKUP_ID:-}" in mervlan.backup.*.tar.gz) ;; *) return 1 ;; esac
	[ "${UPDATE_BACKUP_FINAL:-}" = "$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL" ] && [ -s "$UPDATE_BACKUP_FINAL" ] && [ -f "$UPDATE_BACKUP_FINAL" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL.meta" ] && [ -f "$UPDATE_BACKUP_FINAL.meta" ] || return 1
	update_m3_publication_parent_valid &&
	update_m3_recovery_upgrade original-maint &&
	update_m3_recovery_upgrade original-state &&
	update_m3_recovery_upgrade recover || return 1
	update_m3_context_valid || return 1
	BACKUP_READY=1
	update_record_phase backup "$UPDATE_BACKUP_FINAL" || { BACKUP_READY=0; return 1; }
	merv_update_journal_active &&
	[ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	[ "$(merv_update_journal_get phase '')" = backup ] &&
	[ "$(merv_update_journal_get backup_ready '')" = 1 ] &&
	[ "$(merv_update_journal_get quiesced '')" = 1 ] &&
	[ "$(merv_update_journal_get activation_started '')" = 0 ] &&
	[ "$(merv_update_journal_get archive_path '')" = "$ARCHIVE" ] &&
	[ "$(merv_update_journal_get detail '')" = "$UPDATE_BACKUP_FINAL" ] &&
	[ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] || { BACKUP_READY=0; return 1; }
	UPDATE_M3_ORIGINAL_READY=1
}
# END M3 PREPARATION HELPERS

# BEGIN M3 PRIVATE BOOT RUNNER
# Dormant. Prepare once from the verified pre-Repair rollback snapshot under
# the Update owner. The synchronous child never owns or cleans this workspace.
update_m3_boot_private_dir() {
	[ ! -L "$1" ] && [ -d "$1" ] &&
	[ "$(LC_ALL=C ls -ld "$1" 2>/dev/null | cut -c1-10)" = drwx------ ]
}

update_m3_boot_controller_valid() {
	[ "${_update_private_handoff:-0}" = 1 ] && [ "${UPDATE_M3_PARENT_INITIALIZED:-0}" = 1 ] || return 1
	case "${_update_private_dir:-}" in /tmp/mervlan-update-controller."$$".*) ;; *) return 1 ;; esac
	case "${_update_private_dir#"/tmp/mervlan-update-controller.$$."}" in ''|*[!0-9]*) return 1 ;; esac
	[ "$0" = "$_update_private_dir/controller.sh" ] &&
	update_m3_boot_private_dir "$_update_private_dir"
}

update_m3_boot_prepare() {
	[ "${UPDATE_M3_BOOT_ATTEMPTED:-0}" = 0 ] || return 1
	UPDATE_M3_BOOT_ATTEMPTED=1
	UPDATE_M3_BOOT_READY=0
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "${UPDATE_M3_ORIGINAL_READY:-0}" = 1 ] && merv_update_journal_active &&
	[ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	[ "$(merv_update_journal_get phase '')" = backup ] &&
	[ "$(merv_update_journal_get backup_ready '')" = 1 ] &&
	[ "$(merv_update_journal_get quiesced '')" = 1 ] &&
	[ "$(merv_update_journal_get activation_started '')" = 0 ] &&
	[ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] || return 1
	case "$MERV_BASE" in /*) ;; *) return 1 ;; esac
	case "$MERV_BASE" in *..*|*//*|*[!A-Za-z0-9_./-]*|*/) return 1 ;; esac
	case "$UPDATE_RUN_ID" in ''|*[!A-Za-z0-9_.-]*) return 1 ;; esac

	local root tree dir hash area rel src live dst stored digest size original_controller_hash parent_profile
	root=$_update_private_dir
	tree=$UPDATE_ORIGINAL_DIR
	dir=$root/boot
	for stored in "$tree" "$MERV_BASE"; do
		merv_owner_lock_path_chain_safe "$stored" || return 1
		for rel in '' /functions /settings /templates; do
			[ ! -L "$stored$rel" ] && [ -d "$stored$rel" ] &&
			[ -r "$stored$rel" ] && [ -x "$stored$rel" ] || return 1
		done
	done
	update_m3_boot_private_dir "$root/parent" &&
	update_m3_boot_private_dir "$root/parent/settings" || return 1
	UPDATE_M3_BOOT_CONTROLLER_HASH=$(update_m3_sha256 "$0") || return 1
	original_controller_hash=$(update_m3_sha256 "$tree/functions/update_mervlan.sh") || return 1
	[ "$(update_m3_sha256 "$MERV_BASE/functions/update_mervlan.sh")" = "$original_controller_hash" ] &&
	[ "$(update_m3_sha256 "${_update_private_source:-}")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ] || return 1
	(umask 077; mkdir "$dir" "$dir/functions" "$dir/settings" "$dir/templates" &&
		: >"$dir/manifest") || return 1

	parent_profile=$(update_m3_parent_profile) || return 1
	# One reviewed closure in import order. '-' is authenticated absence, and
	# only the two optional rows can record it.
	while IFS=' ' read -r hash area rel; do
		src=$tree/$rel
		live=$MERV_BASE/$rel
		dst=$root/$area/$rel
		[ ! -L "$src" ] && [ ! -L "$live" ] || return 1
		if [ "$area" = optional ]; then
			area=boot
			dst=$root/$area/$rel
			if [ ! -e "$src" ] && [ ! -e "$live" ]; then hash=-; fi
		fi
		if [ "$hash" != - ]; then
			[ -f "$src" ] && [ -f "$live" ] && cmp -s "$src" "$live" || return 1
			if [ "$area" = boot ]; then
				hash=$(update_m3_sha256 "$src") || return 1
				size=$(wc -c <"$src" | tr -d '[:space:]') || return 1
				case "$size" in ''|0|*[!0-9]*) return 1 ;; esac
				[ "${#size}" -le 7 ] && [ "$size" -le 1048576 ] && cp "$src" "$dst" || return 1
			fi
			[ "$(update_m3_sha256 "$dst")" = "$hash" ] && cmp -s "$dst" "$src" || return 1
		fi
		printf '%s %s/%s\n' "$hash" "$area" "$rel" >>"$dir/manifest" || return 1
	done <<M3_BOOT_SOURCES
$parent_profile
+ boot templates/mervlan_templates.sh
+ optional settings/lib_node_reconcile.sh
+ optional settings/lib_action_ack.sh
+ boot functions/mervlan_boot.sh
M3_BOOT_SOURCES
	digest=$(update_m3_sha256 "$dir/manifest") || return 1
	(umask 077
	 {
		printf "#!/bin/sh\n_boot_manifest_hash='%s'\n_boot_root='%s'\n_boot_live='%s'\n_boot_run='%s'\n" \
			"$digest" "$root" "$MERV_BASE" "$UPDATE_RUN_ID" &&
		cat <<'M3_BOOT_LAUNCHER'
_boot_refuse() { printf '%s\n' "Private original boot refused: $1" >&2; exit 2; }
[ "$#" -eq 1 ] || _boot_refuse arguments
case "$1" in disable|setupdisable) _boot_action=$1 ;; *) _boot_refuse action ;; esac

# Bind the actual direct parent to the same live owner verified below. Read
# the kernel record so an environment PPID cannot stand in for parentage.
IFS= read -r _boot_stat <"/proc/$$/stat" || _boot_refuse parent
_boot_parent=${_boot_stat##*) }
_boot_parent=${_boot_parent#* }
_boot_parent=${_boot_parent%% *}
case "$_boot_parent" in ''|*[!0-9]*) _boot_refuse parent ;; esac
[ "$_boot_parent" = "${MERV_UPDATE_OWNER_PID:-}" ] || _boot_refuse parent
_boot_dir=${0%/*}
case "$_boot_root" in /tmp/mervlan-update-controller."$_boot_parent".*) ;; *) _boot_refuse controller ;; esac
case "${_boot_root#"/tmp/mervlan-update-controller.$_boot_parent."}" in ''|*[!0-9]*) _boot_refuse controller ;; esac
[ "$0" = "$_boot_root/boot/launcher.sh" ] && [ ! -L "$0" ] && [ -f "$0" ] || _boot_refuse launcher
for _boot_path in "$_boot_root" "$_boot_root/parent" "$_boot_root/parent/settings" \
  "$_boot_dir" "$_boot_dir/functions" "$_boot_dir/settings" "$_boot_dir/templates"; do
  [ ! -L "$_boot_path" ] && [ -d "$_boot_path" ] &&
  [ "$(LC_ALL=C ls -ld "$_boot_path" 2>/dev/null | cut -c1-10)" = drwx------ ] || _boot_refuse directory
done

# The production entry uses a fresh shell with an explicit environment.
[ -z "${VAR_SETTINGS_LOADED+x}${LOG_SETTINGS_LOADED+x}${LIB_IDENTITY_LOADED+x}${LIB_OWNER_LOCK_LOADED+x}\
${LIB_ACTION_LOCK_LOADED+x}${LIB_JSON_LOADED+x}${LIB_SSH_TRUST_LOADED+x}${LIB_SSH_LOADED+x}${LIB_RADIO_LOADED+x}\
${LIB_MERVQT_LOADED+x}${LIB_UPDATE_STATE_LOADED+x}${MERV_TEMPLATE_LIB_LOADED+x}${LIB_NODE_RECONCILE_LOADED+x}\
${LIB_ACTION_ACK_LOADED+x}" ] || _boot_refuse 'inherited library marker'
_boot_functions='merv_has merv_identity_matches merv_owner_lock_acquire merv_action_lock_enter info warn error
json_get_flag merv_ssh_trust_normalize_host merv_ssh_exec get_node_ssh_user get_node_ssh_port
merv_is_wl_base_radio merv_qt_teardown ebt_mac_shield_teardown merv_maintenance_delegation_valid
merv_update_mutation_blocked'
_boot_is_function() {
  case "$(LC_ALL=C type "$1" 2>/dev/null)" in
    "$1 is a function"|"$1 is a shell function") return 0 ;;
    *) return 1 ;;
  esac
}
for _boot_fn in $_boot_functions tpl_path action_ack_write merv_node_reconcile_active; do
  if _boot_is_function "$_boot_fn"; then _boot_refuse "preexisting function $_boot_fn"; fi
done

if type sha256sum >/dev/null 2>&1; then
  _boot_hash() { _boot_sum=$(sha256sum "$@" 2>/dev/null) && printf '%s\n' "${_boot_sum%% *}"; }
elif type openssl >/dev/null 2>&1; then
  _boot_hash() { _boot_sum=$(openssl dgst -sha256 "$@" 2>/dev/null) && printf '%s\n' "${_boot_sum##* }"; }
else _boot_refuse 'SHA-256 provider'; fi
[ "$(printf abc | _boot_hash)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] ||
  _boot_refuse 'SHA-256 self-test'
_boot_check() {
  [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] && [ "$(_boot_hash "$1")" = "$2" ]
}
_boot_manifest=$_boot_dir/manifest
[ ! -L "$_boot_manifest" ] && [ -f "$_boot_manifest" ] || _boot_refuse manifest
_boot_rows=$(cat "$_boot_manifest" && printf '.') || _boot_refuse manifest
_boot_rows=${_boot_rows%.}
[ "$(printf '%s' "$_boot_rows" | _boot_hash)" = "$_boot_manifest_hash" ] || _boot_refuse manifest
_boot_rows=${_boot_rows%?}
while IFS=' ' read -r _boot_digest _boot_rel; do
  _boot_path=$_boot_root/$_boot_rel
  case "$_boot_digest" in
    -) [ ! -L "$_boot_path" ] && [ ! -e "$_boot_path" ] || _boot_refuse "$_boot_rel" ;;
    *) _boot_check "$_boot_path" "$_boot_digest" || _boot_refuse "$_boot_rel" ;;
  esac
done <<M3_VERIFIED_BOOT_ROWS
$_boot_rows
M3_VERIFIED_BOOT_ROWS

MERV_BASE=$_boot_live
. "$_boot_root/parent/settings/var_settings.sh" || _boot_refuse variables
MERV_BASE=$_boot_root/parent
# The pinned imports are ordered so their transitive guards are satisfied.
# Even during preload, MERV_BASE cannot select an installed code path.
while IFS=' ' read -r _boot_digest _boot_rel; do
  case "$_boot_rel:$_boot_digest" in
    parent/settings/var_settings.sh:*|boot/templates/*:*|boot/functions/*:*) continue ;;
    boot/settings/lib_node_reconcile.sh:-) LIB_NODE_RECONCILE_LOADED=1 ;;
    boot/settings/lib_action_ack.sh:-) LIB_ACTION_ACK_LOADED=1 ;;
    *) . "$_boot_root/$_boot_rel" || _boot_refuse "$_boot_rel"
       case "$_boot_rel" in
         boot/settings/lib_node_reconcile.sh) _boot_is_function merv_node_reconcile_active || _boot_refuse "$_boot_rel" ;;
         boot/settings/lib_action_ack.sh) _boot_is_function action_ack_write || _boot_refuse "$_boot_rel" ;;
       esac ;;
  esac
done <<M3_VERIFIED_BOOT_ROWS
$_boot_rows
M3_VERIFIED_BOOT_ROWS
MERV_BASE=$_boot_live
[ "${VAR_SETTINGS_LOADED:-}:${LOG_SETTINGS_LOADED:-}:${LIB_JSON_LOADED:-}:\
${LIB_SSH_LOADED:-}:${LIB_OWNER_LOCK_LOADED:-}:${LIB_MERVQT_LOADED:-}:${LIB_UPDATE_STATE_LOADED:-}:\
${LIB_NODE_RECONCILE_LOADED:-}:${LIB_ACTION_ACK_LOADED:-}" = 1:1:1:1:1:1:1:1:1 ] || _boot_refuse 'library preload'
for _boot_fn in $_boot_functions; do
  _boot_is_function "$_boot_fn" || _boot_refuse "missing function $_boot_fn"
done

_boot_quiesce_valid() {
  merv_update_quiesce_active &&
    [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$_boot_run" ]
}
_boot_combined_authority() {
  merv_update_owner_context_valid && _boot_quiesce_valid && merv_update_journal_active &&
    [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = 2:repair-verified:0 ] &&
    [ "$MERV_UPDATE_COMBINED_RUN" = "$_boot_run" ] &&
    _boot_check "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_BOOT_JOURNAL" &&
    _boot_check "$MERV_UPDATE_QUIESCE_FILE" "$MERV_UPDATE_BOOT_QUIESCE" &&
    merv_owner_v2_matches "$MERV_UPDATE_BOOT_ACTION_PATH" "$MERV_UPDATE_BOOT_ACTION_PID" \
      "$MERV_UPDATE_BOOT_ACTION_START" "$MERV_UPDATE_BOOT_ACTION_NONCE" /proc &&
    merv_owner_v2_matches "$MERV_UPDATE_BOOT_MANAGER_PATH" "$_boot_parent" \
      "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_BOOT_MANAGER_NONCE" /proc
}
[ "${MERV_MAINTENANCE_DELEGATION_KIND:-}" = update ] || _boot_refuse 'Update owner or run'
if [ -n "${MERV_UPDATE_BOOT_JOURNAL:-}" ]; then
  _boot_combined_authority || _boot_refuse 'combined Update authority'
  # B0 deliberately fences format-2 in its installed mutation guard. This
  # private shell executes only the two reviewed actions under the same
  # authority checked at launch. The installed guard remains in force.
  merv_update_mutation_blocked() {
    [ "${ACTION:-}" = "$_boot_action" ] && _boot_combined_authority && return 1
    return 0
  }
else
  merv_maintenance_delegation_valid && merv_update_journal_active && _boot_quiesce_valid &&
    [ "$MERV_UPDATE_JOURNAL_FORMAT" = 1 ] &&
    [ "$(merv_update_journal_get run_id ''):$(merv_update_journal_get backup_ready ''):$(merv_update_journal_get quiesced ''):$(merv_update_journal_get activation_started '')" = "$_boot_run:1:1:0" ] ||
    _boot_refuse 'Update owner or run'
fi
. "$_boot_dir/templates/mervlan_templates.sh" &&
  [ "${MERV_TEMPLATE_LIB_LOADED:-}" = 1 ] && _boot_is_function tpl_path || _boot_refuse 'template preload'
MERV_SKIP_NODE_SYNC=1
# Explicit positional arguments work in both ash and dash. No request token
# or reconcile-pending dispatch can reach the sourced boot script.
set -- "$_boot_action" ''
. "$_boot_dir/functions/mervlan_boot.sh"
M3_BOOT_LAUNCHER
	 } >"$dir/launcher.sh") || return 1
	UPDATE_M3_BOOT_LAUNCHER_HASH=$(update_m3_sha256 "$dir/launcher.sh") &&
	/bin/sh -n "$dir/launcher.sh" || return 1
	UPDATE_M3_BOOT_RUN=$UPDATE_RUN_ID
	UPDATE_M3_BOOT_LIVE=$MERV_BASE
	UPDATE_M3_BOOT_READY=1
	readonly UPDATE_M3_BOOT_READY UPDATE_M3_BOOT_ATTEMPTED UPDATE_M3_BOOT_RUN UPDATE_M3_BOOT_LIVE \
		UPDATE_M3_BOOT_CONTROLLER_HASH UPDATE_M3_BOOT_LAUNCHER_HASH
}

update_m3_boot_run() {
	[ "$#" -eq 1 ] || return 1
	case "$1" in disable|setupdisable) ;; *) return 1 ;; esac
	[ "${UPDATE_M3_BOOT_READY:-0}" = 1 ] && update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "$UPDATE_RUN_ID" = "$UPDATE_M3_BOOT_RUN" ] && [ "$MERV_BASE" = "$UPDATE_M3_BOOT_LIVE" ] &&
	[ "$(update_m3_sha256 "$0")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ] || return 1
	local launcher journal= quiesce=
	launcher=$_update_private_dir/boot/launcher.sh
	update_m3_boot_private_dir "$_update_private_dir/boot" &&
	[ "$(update_m3_sha256 "$launcher")" = "$UPDATE_M3_BOOT_LAUNCHER_HASH" ] || return 1
	if [ "${UPDATE_M3_TEARDOWN_RUNNING:-0}" = 1 ]; then
		update_m3_teardown_authority || return 1
		journal=$UPDATE_M3_REPAIR_VERIFIED_JOURNAL
		quiesce=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") || return 1
	fi
	PATH=/sbin:/bin:/usr/sbin:/usr/bin env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin \
		MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID="$$" \
		MERV_UPDATE_OWNER_START="$MERV_UPDATE_OWNER_START" MERV_UPDATE_OWNER_NONCE="$MERV_UPDATE_OWNER_NONCE" \
		MERV_MAINTENANCE_DELEGATION_KIND=update MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" \
		MERV_STATE_ROOT="$MERV_STATE_ROOT" MERV_UPDATE_JOURNAL="$MERV_UPDATE_JOURNAL" \
		MERV_UPDATE_QUIESCE_FILE="$MERV_UPDATE_QUIESCE_FILE" MERV_NODE_RECONCILE_FILE="$MERV_NODE_RECONCILE_FILE" \
		MERV_UPDATE_BOOT_JOURNAL="$journal" MERV_UPDATE_BOOT_QUIESCE="$quiesce" \
		MERV_UPDATE_BOOT_ACTION_PATH="${UPDATE_RC3_ACTION_BARRIER_PATH:-}" MERV_UPDATE_BOOT_ACTION_PID="${UPDATE_M3_REPAIR_ACTION_PID:-}" \
		MERV_UPDATE_BOOT_ACTION_START="${UPDATE_RC3_ACTION_BARRIER_START:-}" MERV_UPDATE_BOOT_ACTION_NONCE="${UPDATE_RC3_ACTION_BARRIER_NONCE:-}" \
		MERV_UPDATE_BOOT_MANAGER_PATH="${UPDATE_RC3_MANAGER_BARRIER_PATH:-}" MERV_UPDATE_BOOT_MANAGER_NONCE="${UPDATE_RC3_MANAGER_BARRIER_NONCE:-}" \
		MERV_SSH_TRUST_ROOT="$MERV_SSH_TRUST_ROOT" MERV_SSH_TRUST_FILE="$MERV_SSH_TRUST_FILE" \
		MERV_SSH_TRUST_PENDING_ROOT="$MERV_SSH_TRUST_PENDING_ROOT" MERV_SSH_TRUST_REQUESTS_ROOT="$MERV_SSH_TRUST_REQUESTS_ROOT" \
		MERV_SSH_TRUST_STAGING_ROOT="$MERV_SSH_TRUST_STAGING_ROOT" MERV_SSH_TRUST_QUARANTINE_ROOT="$MERV_SSH_TRUST_QUARANTINE_ROOT" \
		MERV_SSH_TRUST_LOCK_PATH="$MERV_SSH_TRUST_LOCK_PATH" \
		MERV_MAC_DB_ACTIVE="$MERV_MAC_DB_ACTIVE" MERV_MAC_DB_JFFS="$MERV_MAC_DB_JFFS" \
		MERV_DHCP_HOLD_STATE_ROOT="$MERV_DHCP_HOLD_STATE_ROOT" MERV_DHCP_HOLD_LEGACY_MARKER="$MERV_DHCP_HOLD_LEGACY_MARKER" \
		LOGROOT="$LOGROOT" LOG_SYSLOG="$LOG_SYSLOG" \
		/bin/sh "$launcher" "$1"
}
# END M3 PRIVATE BOOT RUNNER

# BEGIN M3 PREPUBLICATION COORDINATION
# Acquire once through the selected source transport before binding the stage.
update_m3_acquire_selected_source() {
	[ "${UPDATE_M3_ACQUIRE_ATTEMPTED:-0}" = 0 ] || {
		UPDATE_M3_ACQUIRE_READY=0
		UPDATE_M3_PREPUBLICATION_READY=0
		return 1
	}
	UPDATE_M3_ACQUIRE_ATTEMPTED=1
	UPDATE_M3_ACQUIRE_READY=0
	UPDATE_PRESERVE_TMP=1
	update_m3_boot_controller_valid && update_m3_context_valid || return 1
	[ "${DESTRUCTIVE_TOUCHED:-1}" = 0 ] && [ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ] &&
	[ "${TEARDOWN_DONE:-1}" = 0 ] || return 1
	[ ! -e "$ARCHIVE" ] && [ ! -L "$ARCHIVE" ] &&
	[ ! -e "$ARCHIVE.part" ] && [ ! -L "$ARCHIVE.part" ] || return 1
	case "${UPDATE_SOURCE:-}" in
		local) acquire_local_update_archive "$UPDATE_LOCAL_ARCHIVE" "$ARCHIVE" || return 1 ;;
		remote) download_update_archive "$GITHUB_URL" "$ARCHIVE" || return 1 ;;
		*) return 1 ;;
	esac
	[ ! -L "$ARCHIVE" ] && [ -f "$ARCHIVE" ] && [ -s "$ARCHIVE" ] || return 1
	UPDATE_M3_ACQUIRE_SHA256=$(update_m3_sha256 "$ARCHIVE") || return 1
	UPDATE_M3_ACQUIRE_RUN=$UPDATE_RUN_ID
	UPDATE_M3_ACQUIRE_ARCHIVE=$ARCHIVE
	UPDATE_M3_ACQUIRE_READY=1
}

# Compare the filtered live tree and the Recovery-checked durable archive
# with the RAM original. The reserved Recovery payload is retained separately
# in this private workspace, not treated as part of the installed tree.
update_m3_original_code_valid() {
	local file original private
	for private in "$_update_private_dir/parent" "$_update_private_dir/parent/settings" \
		"$_update_private_dir/ssh-probe" "$_update_private_dir/ssh-probe/settings" \
		"$TMP_BASE/m3-parent-libs"; do
		update_m3_boot_private_dir "$private" || return 1
	done
	for file in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh \
		lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh \
		lib_update_state.sh lib_maintenance_recovery.sh; do
		original=$UPDATE_ORIGINAL_DIR/settings/$file
		private=$_update_private_dir/parent/settings/$file
		[ ! -L "$original" ] && [ -f "$original" ] && [ ! -L "$private" ] && [ -f "$private" ] &&
		cmp -s "$original" "$private" || return 1
	done
	for file in lib_node_jobs.sh mac_shield_snapshot.sh; do
		original=$UPDATE_ORIGINAL_DIR/settings/$file
		private=$TMP_BASE/m3-parent-libs/$file
		[ ! -L "$original" ] && [ -f "$original" ] && [ ! -L "$private" ] && [ -f "$private" ] &&
		cmp -s "$original" "$private" || return 1
	done
	for file in var_settings.sh lib_json.sh lib_identity.sh lib_ssh_trust.sh; do
		original=$UPDATE_ORIGINAL_DIR/settings/$file
		private=$_update_private_dir/ssh-probe/settings/$file
		[ ! -L "$private" ] && [ -f "$private" ] && cmp -s "$original" "$private" || return 1
	done
	original=$UPDATE_ORIGINAL_DIR/functions/ssh_hostkey_probe.sh
	private=$_update_private_dir/ssh-probe/probe.sh
	[ ! -L "$original" ] && [ -f "$original" ] && [ ! -L "$private" ] && [ -f "$private" ] &&
	cmp -s "$original" "$private" &&
	[ "${MERV_SSH_HOSTKEY_PROBE_CMD:-}" = "$_update_private_dir/ssh-probe/launcher.sh" ] &&
	[ ! -L "$MERV_SSH_HOSTKEY_PROBE_CMD" ] && [ -f "$MERV_SSH_HOSTKEY_PROBE_CMD" ]
}

update_m3_original_generation_valid() {
	local livecheck backupcheck extracted state size original_size backup_hash meta_hash stats total available reserve listing members extra
	update_m3_context_valid && update_tree_valid "$UPDATE_ORIGINAL_DIR" || return 1
	[ "${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1 ] && [ "${BACKUP_READY:-0}" = 1 ] || return 1
	[ "$UPDATE_BACKUP_FINAL" = "$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL" ] && [ -s "$UPDATE_BACKUP_FINAL" ] && [ -f "$UPDATE_BACKUP_FINAL" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL.meta" ] && [ -f "$UPDATE_BACKUP_FINAL.meta" ] || return 1
	backup_hash=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL") &&
	meta_hash=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta") &&
	update_m3_recovery_target_valid "$MERVLAN_BACKUP_DIR/recover.sh" || return 1
	for state in 'settings/lib_maintenance_recovery.sh:recovery_state.sh:-rw-------' \
		'settings/lib_update_state.sh:update_state.sh:-rw-------'; do
		local source installed mode
		source=${state%%:*}; installed=${state#*:}; mode=${installed#*:}; installed=${installed%%:*}
		[ ! -L "$UPDATE_ORIGINAL_DIR/$source" ] && [ -f "$UPDATE_ORIGINAL_DIR/$source" ] &&
		[ ! -L "$MERVLAN_BACKUP_DIR/$installed" ] && [ -f "$MERVLAN_BACKUP_DIR/$installed" ] &&
		[ "$(LC_ALL=C ls -ld "$MERVLAN_BACKUP_DIR/$installed" | cut -c1-10)" = "$mode" ] &&
		cmp -s "$UPDATE_ORIGINAL_DIR/$source" "$MERVLAN_BACKUP_DIR/$installed" || return 1
	done
	MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
	MERVLAN_RECOVERY_TMP_ROOT="$TMP_BASE" MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" \
		"$MERVLAN_BACKUP_DIR/recover.sh" check "$UPDATE_BACKUP_ID" >/dev/null 2>&1 || return 1
	size=$(update_path_size_kb "$MERV_BASE") || return 1
	case "$size" in ''|0|*[!0-9]*) return 1 ;; esac
	[ "${#size}" -le 7 ] || return 1
	original_size=$(update_path_size_kb "$UPDATE_ORIGINAL_DIR") || return 1
	case "$original_size" in ''|0|*[!0-9]*) return 1 ;; esac
	[ "${#original_size}" -le 7 ] || return 1
	# Recovery has validated the archive. Measure the additional reserved-state
	# payload from its tar listing, including a block per entry, and retain the
	# listing as private evidence. The normal reserve also covers list scratch.
	listing=$TMP_BASE/m3-backup-size-list
	members=$TMP_BASE/m3-backup-member-list
	(umask 077; set -C; : >"$listing" && : >"$members") 2>/dev/null || return 1
	tar -tzf "$UPDATE_BACKUP_FINAL" >"$members" 2>/dev/null || return 1
	tar -tvzf "$UPDATE_BACKUP_FINAL" >"$listing" 2>/dev/null || return 1
	extra=$(awk -v root="${UPDATE_ORIGINAL_DIR##*/}/.backup_state/" '
		BEGIN { stem = substr(root, 1, length(root) - 1) }
		function allowed(p) {
			return p == root || p == root "format" || p == root "ssh_trust/" || p == root "ssh_trust/known_hosts.v1" ||
			    p == root "mac/" || p == root "mac/format" || p == root "mac/active.db"
		}
		FILENAME == ARGV[1] {
			if (index($0, stem)) {
				if (!allowed($0) || member[$0]++) bad = 1
			}
			next
		}
		index($0, stem) {
			p = $NF
			if (NF != 6 || !allowed(p) || !(p in member) || seen[p]++ ||
			    length($1) != 10 || $1 !~ /^[-d][rwxStTs-]+$/ ||
			    $2 !~ /^[^[:space:]\/]+\/[^[:space:]\/]+$/ ||
			    $4 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ ||
			    $5 !~ /^[0-9][0-9]:[0-9][0-9](:[0-9][0-9])?$/ ||
			    $3 !~ /^[0-9]+$/ || length($3) > 9) { bad = 1; next }
			if ((p == root || p == root "ssh_trust/" || p == root "mac/") ?
			    (substr($1, 1, 1) != "d" || $3 != 0) :
			    (substr($1, 1, 1) != "-" || ($3 == 0 && p != root "mac/active.db"))) { bad = 1; next }
			sum += $3 + 4096
		}
		END {
			if (!(root in member) || !(root "format" in member) ||
			    !(root "mac/" in member) || !(root "mac/format" in member) ||
			    ((root "ssh_trust/" in member) != (root "ssh_trust/known_hosts.v1" in member))) bad = 1
			for (p in member) if (!(p in seen)) bad = 1
			if (bad || sum <= 0 || sum > 999999999) exit 1
			print int((sum + 1023) / 1024)
		}
	' "$members" "$listing") || return 1
	case "$extra" in ''|*[!0-9]*) return 1 ;; esac
	# The ordinary space helper calls fail_update, which can clear the active
	# journal. After backup creation a failed check must retain that evidence.
	stats=$(update_fs_stats_kb "$TMP_DIR") || return 1
	total=${stats%%|*}; available=${stats#*|}
	case "$total:$available" in *[!0-9:]*|:*|*:|0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#total}" -le 9 ] && [ "${#available}" -le 9 ] || return 1
	reserve=$((total / 20))
	[ "$reserve" -ge 2048 ] || reserve=2048
	# Small state and scratch fit in the existing reserve. For a state payload
	# larger than that reserve, budget both the payload and the full reserve.
	[ "$extra" -le "$reserve" ] || reserve=$((reserve + extra))
	[ "$available" -ge "$((size + original_size + reserve))" ] || return 1
	livecheck=$TMP_BASE/m3-live-original-check
	backupcheck=$TMP_BASE/m3-backup-original-check
	[ ! -e "$livecheck" ] && [ ! -L "$livecheck" ] &&
	[ ! -e "$backupcheck" ] && [ ! -L "$backupcheck" ] || return 1
	cp -pR "$MERV_BASE" "$livecheck" && (update_filter_source_tree "$livecheck") || return 1
	update_m3_trees_equal "$livecheck" "$UPDATE_ORIGINAL_DIR" || return 1
	(umask 077; mkdir "$backupcheck") || return 1
	tar -xzpf "$UPDATE_BACKUP_FINAL" -C "$backupcheck" 2>/dev/null || return 1
	extracted=$backupcheck/${UPDATE_ORIGINAL_DIR##*/}
	state=$extracted/.backup_state
	[ ! -L "$state" ] && [ -d "$state" ] || return 1
	mv "$state" "$backupcheck/recovery-state-evidence" || return 1
	update_m3_trees_equal "$extracted" "$UPDATE_ORIGINAL_DIR" &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$backup_hash" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$meta_hash" ] || return 1
	state=$backupcheck/recovery-state-evidence/mac/format
	cmp -s "$TMP_BASE/m3-mac-before" "$state" &&
	UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256=$(update_m3_sha256 "$state") &&
	update_m3_original_mac_matches || return 1
	UPDATE_M3_ORIGINAL_BACKUP_SHA256=$backup_hash
	UPDATE_M3_ORIGINAL_META_SHA256=$meta_hash
	readonly UPDATE_M3_ORIGINAL_BACKUP_SHA256 UPDATE_M3_ORIGINAL_META_SHA256 UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256
	update_m3_persist_prepared_candidate
}

# Keep this admission contract in sync with the original Recovery runner.
update_m3_hold_clear() {
	(
		local root=${MERV_DHCP_HOLD_STATE_ROOT:-} marker=${MERV_DHCP_HOLD_LEGACY_MARKER:-${LOCKDIR}/merv_dhcp_hold.active}
		local dir parent entry field status standard executable standard_ok=1 executable_ok=1
		merv_dhcp_hold_state_root_valid &&
		merv_dhcp_hold_valid_id "$MERV_DHCP_HOLD_CHAIN" || return 1
		# Check the nearest existing parent even when volatile directories are
		# missing after reboot. A symlink, obstruction or unreadable path is unknown.
		for dir in "${marker%/*}" "$root" "$root/owners" "$root/failsafe" "$root/handoffs" "$root/intents"; do
		  merv_owner_lock_path_chain_safe "$dir" || return 1
		  parent=$dir
		  until [ -d "$parent" ]; do
		    [ ! -L "$parent" ] && [ ! -e "$parent" ] || return 1
		    parent=${parent%/*}
		    [ -n "$parent" ] || return 1
		  done
		  [ -r "$parent" ] && [ -x "$parent" ] && ls -a "$parent" >/dev/null 2>&1 || return 1
		done
		case "${marker##*/}" in ''|.|..) return 1 ;; esac
		for entry in "$marker" "$root/state.lock" "$root/recovery.pending" "$root"/.recovery.pending.tmp.* \
		    "$root"/owners/* "$root"/owners/.[!.]* "$root"/owners/..?* \
		    "$root"/failsafe/* "$root"/failsafe/.[!.]* "$root"/failsafe/..?* \
		    "$root"/intents/* "$root"/intents/.[!.]* "$root"/intents/..?*; do
		  [ ! -L "$entry" ] && [ ! -e "$entry" ] || return 1
		done
		for entry in "$root"/handoffs/* "$root"/handoffs/.[!.]* "$root"/handoffs/..?*; do
		  if [ ! -L "$entry" ] && [ ! -e "$entry" ]; then continue; fi
		  [ ! -L "$entry" ] && [ -d "$entry" ] && [ -r "$entry" ] && [ -x "$entry" ] || return 1
		  for field in "$entry"/* "$entry"/.[!.]* "$entry"/..?*; do
		    if [ ! -L "$field" ] && [ ! -e "$field" ]; then continue; fi
		    [ ! -L "$field" ] && [ -f "$field" ] && [ -r "$field" ] || return 1
		  done
		  _merv_dhcp_handoff_load_locked "${entry##*/}" &&
		  [ "$_MERV_DHCP_HANDOFF_STATE" = completed ] &&
		  _merv_dhcp_handoff_ack_valid_locked "${entry##*/}" || return 1
		done
		status=$(merv_dhcp_hold_status) && merv_dhcp_hold_rules_absent || return 1
		printf '%s\n' "$status" | awk '
		  $0=="desired=clear" { desired++; next }
		  $0=="pending_recovery=no" { pending++; next }
		  $0=="observed=chain=no drop_exact=0 chain_rules=0 forward_exact=0 forward_target=0 input_exact=0 input_target=0" { observed++; next }
		  /^handoff .* state=completed failure_reason=none$/ { next }
		  { bad=1 }
		  END { exit !(desired==1 && pending==1 && observed==1 && !bad) }
		' || return 1
		# XT8 --Lx lists rules without built-in policy declarations. Prefer
		# explicit standard evidence, but veto positive or conflicting evidence
		# in either view (including partial output from a failed query).
		standard=$(_merv_dhcp_ebtables -t filter -L 2>/dev/null) || standard_ok=0
		executable=$(_merv_dhcp_ebtables -t filter -L --Lx 2>/dev/null) || executable_ok=0
		printf '%s\n' "$standard" '__MERVLAN_LX__' "$executable" |
		  awk -v hold="$MERV_DHCP_HOLD_CHAIN" -v std_ok="$standard_ok" -v lx_ok="$executable_ok" '
		    BEGIN { view=1 }
		    /^__MERVLAN_LX__$/ { if (++view != 2) bad=1; next }
		    NF {
		      lines[view]++
		      for (i=1; i<=NF; i++) {
		        word=$i; sub(/,$/, "", word)
		        if (word==hold) bad=1
		      }
		    }
		    /^Bridge table:/ && $0 !~ /^Bridge table: filter[[:space:]]*$/ { bad=1 }
		    $1=="Bridge" && $2=="chain:" && ($3 ~ /^(INPUT|FORWARD)(,|$)/) {
		      chain=$3; sub(/,$/, "", chain)
		      if ($3!=chain "," || NF!=7 || $4!="entries:" || $5 !~ /^[0-9]+,$/ ||
		          $6!="policy:" || $7 !~ /^(ACCEPT|DROP)$/) bad=1
		      policy=$7
		    }
		    $1=="ebtables" && /[[:space:]]-P[[:space:]]+(INPUT|FORWARD)([[:space:]]|$)/ {
		      chain=$5; policy=$6
		      if (NF!=6 || $2!="-t" || $3!="filter" || $4!="-P" || policy !~ /^(ACCEPT|DROP)$/) bad=1
		    }
		    chain!="" {
		      if (++seen[view,chain]!=1 || (chain in policies && policies[chain]!=policy)) bad=1
		      policies[chain]=policy
		      chain=""
		    }
		    END {
		      standard=seen[1,"INPUT"]==1 && seen[1,"FORWARD"]==1
		      executable=seen[2,"INPUT"]==1 && seen[2,"FORWARD"]==1
		      if (std_ok && lines[1] && !standard) bad=1
		      exit !(view==2 && !bad && ((std_ok && standard) || (lx_ok && executable)))
		    }
		  '
	) || {
		error -c cli,vlan "DHCP Hold verification rejected: clear state or filter-table evidence could not be confirmed."
		return 1
	}
}

# Establishes evidence only: it does not delegate ownership or authorize a
# child. Parent initialization must already have happened in the controller.
update_m3_prepare_prepublication() {
	local target_dev_tools
	UPDATE_M3_PREPARATION_STEP="preparation admission"
	[ "${UPDATE_M3_PREPUBLICATION_ATTEMPTED:-0}" = 0 ] || { UPDATE_M3_PREPUBLICATION_READY=0; return 1; }
	UPDATE_M3_PREPUBLICATION_ATTEMPTED=1
	UPDATE_M3_PREPUBLICATION_READY=0
	UPDATE_PRESERVE_TMP=1
	update_m3_boot_controller_valid && update_m3_context_valid && update_m3_parent_late_valid || return 1
	UPDATE_M3_PREPARATION_RUN=$UPDATE_RUN_ID
	UPDATE_M3_PREPARATION_ENTERED=1
	readonly UPDATE_M3_PREPARATION_RUN UPDATE_M3_PREPARATION_ENTERED
	[ "${UPDATE_M3_ACQUIRE_READY:-0}" = 1 ] && [ "${UPDATE_M3_ACQUIRE_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_ACQUIRE_ARCHIVE:-}" = "$ARCHIVE" ] &&
	[ "$(update_m3_sha256 "$ARCHIVE")" = "${UPDATE_M3_ACQUIRE_SHA256:-}" ] || return 1
	[ "${DESTRUCTIVE_TOUCHED:-1}" = 0 ] && [ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ] &&
	[ "${TEARDOWN_DONE:-1}" = 0 ] && [ "${MAC_DB_BACKUP_PRESENT:-0}" = 0 ] &&
	[ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] && [ "${BACKUP_READY:-0}" = 0 ] &&
	[ "${UPDATE_M3_SOURCE_READY:-0}" = 0 ] && [ "${UPDATE_M3_STAGE_READY:-0}" = 0 ] &&
	[ "${UPDATE_M3_ORIGINAL_READY:-0}" = 0 ] && [ "${UPDATE_M3_PARENT_LATE_READY:-0}" = 0 ] &&
	[ "${UPDATE_M3_PROBE_READY:-0}" = 0 ] && [ "${UPDATE_M3_BOOT_READY:-0}" = 0 ] || return 1
	UPDATE_M3_PREPARATION_STEP="source verification"
	update_m3_freeze_source && [ "$UPDATE_M3_ARCHIVE_SHA256" = "$UPDATE_M3_ACQUIRE_SHA256" ] || return 1
	UPDATE_M3_PREPARATION_STEP="target-tree validation"
	update_m3_bind_stage || return 1
	UPDATE_M3_PREPARATION_STEP="private dependency preparation"
	update_m3_parent_late_prepare && update_m3_probe_prepare || return 1
	UPDATE_M3_PREPARATION_STEP="original snapshot admission"
	# The ordinary creator cleans this staging path; do not adopt or remove
	# unexplained workspace evidence in the integrated preparation path.
	[ ! -e "$TMP_BASE/preupdate-archive-source" ] &&
	[ ! -L "$TMP_BASE/preupdate-archive-source" ] || return 1
	# Filtering the original also changes this normal target-payload indicator.
	target_dev_tools=$UPDATE_PAYLOAD_DEV_TOOLS
	UPDATE_M3_PREPARATION_STEP="DHCP Hold verification"
	update_m3_hold_clear || return 1
	UPDATE_M3_PREPARATION_STEP="original snapshot admission"
	if ! update_m3_prepare_original; then
		UPDATE_PAYLOAD_DEV_TOOLS=$target_dev_tools
		return 1
	fi
	UPDATE_PAYLOAD_DEV_TOOLS=$target_dev_tools
	UPDATE_M3_PREPARATION_STEP="original boot and backup validation"
	update_m3_boot_prepare && update_m3_original_code_valid && update_m3_original_generation_valid || return 1
	UPDATE_M3_PREPARATION_STEP="final preparation verification"
	update_m3_context_valid && update_m3_parent_late_valid &&
	[ "${UPDATE_M3_SOURCE_READY:-0}" = 1 ] && [ "${UPDATE_M3_STAGE_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_ORIGINAL_READY:-0}" = 1 ] && [ "${UPDATE_M3_PARENT_LATE_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_PROBE_READY:-0}" = 1 ] && [ "${UPDATE_M3_BOOT_READY:-0}" = 1 ] &&
	[ "$UPDATE_M3_BOOT_RUN" = "$UPDATE_RUN_ID" ] && [ "$UPDATE_M3_BOOT_LIVE" = "$MERV_BASE" ] &&
	[ "${DESTRUCTIVE_TOUCHED:-1}" = 0 ] && [ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ] &&
	[ "${TEARDOWN_DONE:-1}" = 0 ] && [ "${MAC_DB_BACKUP_PRESENT:-0}" = 0 ] &&
	[ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] && merv_update_journal_active &&
	[ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	[ "$(merv_update_journal_get phase '')" = backup ] &&
	[ "$(merv_update_journal_get backup_ready '')" = 1 ] &&
	[ "$(merv_update_journal_get quiesced '')" = 1 ] &&
	[ "$(merv_update_journal_get activation_started '')" = 0 ] &&
	[ "$(merv_update_journal_get archive_path '')" = "$ARCHIVE" ] &&
	[ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] &&
	[ "$(merv_update_journal_get detail '')" = "$UPDATE_BACKUP_FINAL" ] || return 1
	update_m3_archive_unchanged || return 1
	if ! update_m3_trees_equal "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT" "$STAGE_DIR"; then
		UPDATE_M3_STAGE_READY=0
		return 1
	fi
	UPDATE_M3_PREPUBLICATION_RUN=$UPDATE_RUN_ID
	UPDATE_M3_PREPUBLICATION_READY=1
}

# The selected archive must contain this exact reviewed M2 engine and its
# embedded 58-file contract. This is preparation evidence, not delegation.
update_m3_repair_input_context() {
	update_m3_boot_controller_valid && update_m3_context_valid && update_m3_parent_late_valid &&
	[ "${UPDATE_M3_PREPARATION_ENTERED:-0}" = 1 ] &&
	[ "${UPDATE_M3_PREPARATION_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_PREPUBLICATION_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_PREPUBLICATION_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_ACQUIRE_READY:-0}" = 1 ] && [ "${UPDATE_M3_ACQUIRE_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_ACQUIRE_ARCHIVE:-}" = "$ARCHIVE" ] &&
	[ "${UPDATE_M3_ACQUIRE_SHA256:-}" = "${UPDATE_M3_ARCHIVE_SHA256:-}" ] &&
	[ "${UPDATE_M3_SOURCE_READY:-0}" = 1 ] && [ "${UPDATE_M3_STAGE_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_ORIGINAL_READY:-0}" = 1 ] && [ "${BACKUP_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_PARENT_LATE_READY:-0}" = 1 ] && [ "${UPDATE_M3_PROBE_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_BOOT_READY:-0}" = 1 ] && [ "${UPDATE_M3_BOOT_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_BOOT_LIVE:-}" = "$MERV_BASE" ] &&
	[ "${DESTRUCTIVE_TOUCHED:-1}" = 0 ] && [ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ] &&
	[ "${TEARDOWN_DONE:-1}" = 0 ] && [ "$STAGE_DIR" = "$TMP_BASE/stage" ] &&
	[ "${UPDATE_BACKUP_FINAL:-}" = "$MERVLAN_BACKUP_DIR/${UPDATE_BACKUP_ID:-}" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL" ] && [ -s "$UPDATE_BACKUP_FINAL" ] && [ -f "$UPDATE_BACKUP_FINAL" ] &&
	[ ! -L "$UPDATE_BACKUP_FINAL.meta" ] && [ -s "$UPDATE_BACKUP_FINAL.meta" ] && [ -f "$UPDATE_BACKUP_FINAL.meta" ] || return 1
	if [ -n "${1:-}" ]; then
		case "$1" in prepared|publication-possible) ;; *) return 1 ;; esac
		update_m3_publication_classify
		[ "$UPDATE_M3_PUBLICATION_STATE" = "$1" ] || return 1
	else
		merv_update_journal_active && [ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
		[ "$(merv_update_journal_get phase '')" = backup ] &&
		[ "$(merv_update_journal_get backup_ready '')" = 1 ] &&
		[ "$(merv_update_journal_get quiesced '')" = 1 ] &&
		[ "$(merv_update_journal_get activation_started '')" = 0 ] &&
		[ "$(merv_update_journal_get archive_path '')" = "$ARCHIVE" ] &&
		[ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] &&
		[ "$(merv_update_journal_get detail '')" = "$UPDATE_BACKUP_FINAL" ] || return 1
	fi
	case "${UPDATE_M3_ARCHIVE_ROOT:-}" in mervlan-[A-Za-z0-9._-]*) ;; *) return 1 ;; esac
	case "$UPDATE_M3_ARCHIVE_ROOT" in *[!A-Za-z0-9._-]*|*..*) return 1 ;; esac
}

update_m3_repair_input_cohort_valid() {
	local manifest mode rel extra count total bytes
	manifest=$STAGE_DIR/functions/update_mervlan_repair.manifest
	[ ! -L "$manifest" ] && [ -s "$manifest" ] && [ -f "$manifest" ] &&
	[ -n "${UPDATE_M3_MANIFEST_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$manifest")" = "$UPDATE_M3_MANIFEST_SHA256" ] &&
	[ -n "${UPDATE_M3_ENGINE_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$STAGE_DIR/functions/update_mervlan_repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] || return 1
	# The pinned manifest fixes the exact entries and their ordering; count,
	# paths, regular files and syntax are nevertheless checked independently.
	exec 7<"$manifest" || return 1
	IFS= read -r mode <&7 && [ "$mode" = format=2 ] &&
	IFS= read -r mode <&7 && [ "$mode" = cohort=control-plane ] || { exec 7<&-; return 1; }
	count=0 total=0
	while IFS=' ' read -r mode rel extra <&7; do
		case "$mode:$rel:$extra" in 0644:*:|0755:*:) ;; *) exec 7<&-; return 1 ;; esac
		case "$rel" in ''|/*|*..*|*//*|*[!A-Za-z0-9._/-]*) exec 7<&-; return 1 ;; esac
		[ ! -L "$STAGE_DIR/$rel" ] && [ -f "$STAGE_DIR/$rel" ] && [ -s "$STAGE_DIR/$rel" ] || { exec 7<&-; return 1; }
		bytes=$(wc -c <"$STAGE_DIR/$rel" 2>/dev/null | tr -d '[:space:]') || { exec 7<&-; return 1; }
		case "$bytes" in ''|*[!0-9]*) exec 7<&-; return 1 ;; esac
		[ "${#bytes}" -le 7 ] && [ "$bytes" -le 8388608 ] || { exec 7<&-; return 1; }
		total=$((total + bytes)); count=$((count + 1))
		[ "$total" -le 8388608 ] && [ "$count" -le 58 ] || { exec 7<&-; return 1; }
		case "$rel" in *.sh) sh -n "$STAGE_DIR/$rel" >/dev/null 2>&1 || { exec 7<&-; return 1; } ;; esac
	done
	exec 7<&-
	[ "$count" -eq 58 ]
}

update_m3_repair_input_check() {
	local dir
	dir=${_update_private_dir:-}/repair-input
	if update_m3_repair_input_context "$@" &&
	   [ "${UPDATE_M3_REPAIR_INPUT_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	   [ "${UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256:-}" = "$UPDATE_M3_ARCHIVE_SHA256" ] &&
	   update_m3_boot_private_dir "$dir" && update_m3_boot_private_dir "$dir/source" &&
	   [ ! -L "$dir/repair.sh" ] && [ -f "$dir/repair.sh" ] &&
	   [ "$(LC_ALL=C ls -ld "$dir/repair.sh" | cut -c1-10)" = -rwx------ ] &&
	   [ ! -L "$dir/repair.manifest" ] && [ -f "$dir/repair.manifest" ] &&
	   [ "$(LC_ALL=C ls -ld "$dir/repair.manifest" | cut -c1-10)" = -rw------- ] &&
	   [ "$(update_m3_sha256 "$dir/repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] &&
	   [ "$(update_m3_sha256 "$dir/repair.manifest")" = "$UPDATE_M3_MANIFEST_SHA256" ] &&
	   cmp -s "$dir/repair.sh" "$STAGE_DIR/functions/update_mervlan_repair.sh" &&
	   cmp -s "$dir/repair.manifest" "$STAGE_DIR/functions/update_mervlan_repair.manifest" &&
	   [ ! -L "$dir/source/$UPDATE_M3_ARCHIVE_ROOT" ] &&
	   [ -d "$dir/source/$UPDATE_M3_ARCHIVE_ROOT" ]; then return 0; fi
	return 1
}

update_m3_repair_input_valid() {
	if [ "${UPDATE_M3_REPAIR_INPUT_READY:-0}" = 1 ] && update_m3_repair_input_check "$@"; then return 0; fi
	UPDATE_M3_REPAIR_INPUT_READY=0
	return 1
}

# The freeze records the bounded tar-stream size and validated member count
# against its digest. A one-byte private probe measures allocation on the
# controller filesystem; each member gets that overhead in addition to the
# entire expanded tar stream. The staged tree is an independent lower bound.
update_m3_repair_input_capacity() {
	local expanded logical count components probe block stage engine manifest required stats total available reserve
	[ "${UPDATE_M3_ARCHIVE_MEASURED_SHA256:-}" = "$UPDATE_M3_ARCHIVE_SHA256" ] || return 1
	expanded=${UPDATE_M3_ARCHIVE_EXPANDED_BYTES:-} logical=${UPDATE_M3_ARCHIVE_LOGICAL_BYTES:-} count=${UPDATE_M3_ARCHIVE_MEMBER_COUNT:-} components=${UPDATE_M3_ARCHIVE_COMPONENT_COUNT:-}
	case "$expanded:$count" in *[!0-9:]*|:*|*:|0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#expanded}" -le 8 ] && [ "$expanded" -gt 0 ] && [ "$expanded" -le 16777216 ] &&
	[ "${#count}" -le 4 ] && [ "$count" -gt 0 ] && [ "$count" -le 4096 ] || return 1
	case "$logical" in ''|0|0[0-9]*|*[!0-9]*) return 1 ;; esac
	[ "${#logical}" -le 8 ] && [ "$logical" -le 16777216 ] || return 1
	case "$components" in ''|0|0[0-9]*|*[!0-9]*) return 1 ;; esac
	[ "${#components}" -le 9 ] && [ "$components" -ge "$count" ] || return 1
	[ ! -e "$_update_private_dir/repair-input" ] && [ ! -L "$_update_private_dir/repair-input" ] || return 1
	probe=$_update_private_dir/.repair-capacity-probe
	(umask 077; mkdir "$probe") 2>/dev/null || return 1
	if ! (umask 077; printf x >"$probe/block") || [ -L "$probe/block" ] || [ ! -f "$probe/block" ]; then return 1; fi
	block=$(update_path_size_kb "$probe") || return 1
	rm -f "$probe/block" && rmdir "$probe" || return 1
	case "$block" in ''|0|0[0-9]*|*[!0-9]*) return 1 ;; esac
	[ "${#block}" -le 5 ] && [ "$block" -le 65536 ] || return 1
	[ "$components" -le "$((1000000000 / block))" ] || return 1
	stage=$(update_path_size_kb "$STAGE_DIR") || return 1
	case "$stage" in ''|0|0[0-9]*|*[!0-9]*) return 1 ;; esac
	[ "${#stage}" -le 7 ] || return 1
	engine=$(wc -c <"$STAGE_DIR/functions/update_mervlan_repair.sh" | tr -d '[:space:]') || return 1
	manifest=$(wc -c <"$STAGE_DIR/functions/update_mervlan_repair.manifest" | tr -d '[:space:]') || return 1
	case "$engine:$manifest" in *[!0-9:]*|:*|*:|0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#engine}" -le 7 ] && [ "${#manifest}" -le 7 ] && [ "$engine" -gt 0 ] && [ "$manifest" -gt 0 ] || return 1
	[ "$expanded" -ge "$logical" ] || expanded=$logical
	required=$(((expanded + 1023) / 1024 + components * block))
	[ "$required" -ge "$stage" ] || required=$stage
	required=$((required + (engine + 1023) / 1024 + (manifest + 1023) / 1024 + 4 * block))
	stats=$(update_fs_stats_kb "$_update_private_dir") || return 1
	total=${stats%%|*} available=${stats#*|}
	case "$total:$available" in *[!0-9:]*|:*|*:|0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#total}" -le 9 ] && [ "${#available}" -le 9 ] && [ "$total" -gt 0 ] && [ "$available" -le "$total" ] || return 1
	reserve=$((total / 20)); [ "$reserve" -ge 2048 ] || reserve=2048
	UPDATE_M3_REPAIR_CAPACITY_REQUIRED_KB=$required
	UPDATE_M3_REPAIR_CAPACITY_RESERVE_KB=$reserve
	[ "$available" -ge "$((required + reserve))" ] &&
	update_m3_boot_controller_valid && update_m3_context_valid
}

update_m3_repair_input_prepare() {
	local dir source
	[ "${UPDATE_M3_REPAIR_INPUT_ATTEMPTED:-0}" = 0 ] || { UPDATE_M3_REPAIR_INPUT_READY=0; return 1; }
	UPDATE_M3_REPAIR_INPUT_ATTEMPTED=1
	UPDATE_M3_REPAIR_INPUT_READY=0
	UPDATE_PRESERVE_TMP=1
	update_m3_repair_input_context && update_m3_archive_unchanged && update_m3_repair_input_cohort_valid || return 1
	update_m3_repair_input_capacity || return 1
	dir=$_update_private_dir/repair-input
	(umask 077; mkdir "$dir" && mkdir "$dir/source") 2>/dev/null || return 1
	update_m3_boot_private_dir "$dir" && update_m3_boot_private_dir "$dir/source" || return 1
	source=$dir/source/$UPDATE_M3_ARCHIVE_ROOT
	cp -pR "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT" "$source" &&
	update_m3_trees_equal "$source" "$STAGE_DIR" || return 1
	cp "$STAGE_DIR/functions/update_mervlan_repair.sh" "$dir/repair.sh" &&
	cp "$STAGE_DIR/functions/update_mervlan_repair.manifest" "$dir/repair.manifest" &&
	chmod 700 "$dir/repair.sh" && chmod 600 "$dir/repair.manifest" || return 1
	UPDATE_M3_REPAIR_INPUT_RUN=$UPDATE_RUN_ID
	UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256=$UPDATE_M3_ARCHIVE_SHA256
	update_m3_repair_input_check || return 1
	UPDATE_M3_REPAIR_INPUT_READY=1
	readonly UPDATE_M3_REPAIR_INPUT_RUN UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256
}
# END M3 PREPUBLICATION COORDINATION

# BEGIN M3 REPAIR CHILD DELEGATION
UPDATE_M3_VERIFY_BINDING=
UPDATE_M3_VERIFY_JOURNAL=
UPDATE_M3_VERIFY_MODE=

update_m3_repair_barriers_valid() {
	local path
	[ "${UPDATE_RC3_MANAGER_BARRIER_OWNED:-0}" = 1 ] &&
	[ "$UPDATE_RC3_MANAGER_BARRIER_PATH" = "$LOCKDIR/mervlan_manager.lock" ] &&
	[ "$UPDATE_RC3_ACTION_BARRIER_PATH" = "$LOCKDIR/mervlan_action.lock" ] || return 1
	case "$UPDATE_RC3_ACTION_BARRIER_MODE" in
		self) UPDATE_M3_REPAIR_ACTION_PID=$$ ;;
		parent) UPDATE_M3_REPAIR_ACTION_PID=${MERV_ACTION_LOCK_PARENT_PID:-} ;;
		*) return 1 ;;
	esac
	for path in "$UPDATE_RC3_ACTION_BARRIER_PATH" "$UPDATE_RC3_MANAGER_BARRIER_PATH"; do
		merv_owner_lock_path_chain_safe "$path" && [ -d "$path" ] &&
		[ ! -L "$path/owner" ] && [ -f "$path/owner" ] || return 1
	done
	merv_owner_v2_matches "$UPDATE_RC3_ACTION_BARRIER_PATH" "$UPDATE_M3_REPAIR_ACTION_PID" \
		"$UPDATE_RC3_ACTION_BARRIER_START" "$UPDATE_RC3_ACTION_BARRIER_NONCE" /proc &&
	merv_owner_v2_matches "$UPDATE_RC3_MANAGER_BARRIER_PATH" "$$" \
		"$MERV_UPDATE_OWNER_START" "$UPDATE_RC3_MANAGER_BARRIER_NONCE" /proc
}

update_m3_verify_binding() {
	printf '%s\n' "$UPDATE_RUN_ID|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_M3_ENGINE_SHA256|$UPDATE_M3_VERIFY_MODE|$1|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE|$UPDATE_M3_REPAIR_ACTION_PID|$UPDATE_RC3_ACTION_BARRIER_START|$UPDATE_RC3_ACTION_BARRIER_NONCE|$UPDATE_RC3_MANAGER_BARRIER_NONCE"
}

# One foreground verification child. Exit zero means admission only. This
# path has no call site in the current Repair-enabled or ordinary CLI flows.
update_m3_repair_delegate() {
	local mode dir request journal_hash quiesce_hash rc readers
	[ "$#" -eq 1 ] || return 2
	case "$1" in adaptive|full) mode=$1 ;; *) return 2 ;; esac
	[ "${UPDATE_M3_REPAIR_DELEGATION_ATTEMPTED:-0}" = 0 ] || return 2
	UPDATE_M3_REPAIR_DELEGATION_ATTEMPTED=1
	readonly UPDATE_M3_REPAIR_DELEGATION_ATTEMPTED

	[ "${UPDATE_RC3_REPAIR_MODE:-0}" = 0 ] && [ "${UPDATE_RC3_REPAIR_CHILD_ACTIVE:-0}" = 0 ] &&
	[ "${UPDATE_RC3_MANAGER_BARRIER_OWNED:-0}" = 0 ] && [ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] &&
	[ "$LOCKDIR" = /tmp/mervlan_tmp/locks ] &&
	[ "$UPDATE_MAINTENANCE_LOCK" = "$LOCKDIR/mervlan_maintenance.lock" ] &&
	[ "$(merv_update_maintenance_lock_path)" = "$UPDATE_MAINTENANCE_LOCK" ] &&
	[ "${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}" = "$LOCKDIR/mervlan_action.lock" ] &&
	[ "$MERV_STATE_ROOT" = /jffs/addons/mervlan_state ] &&
	[ "$MERV_UPDATE_JOURNAL" = "$MERV_STATE_ROOT/update.journal" ] &&
	[ "$MERV_UPDATE_QUIESCE_FILE" = "$MERV_STATE_ROOT/update.quiesce" ] &&
	[ "$(update_m3_sha256 "$0")" = "${UPDATE_M3_BOOT_CONTROLLER_HASH:-}" ] &&
	update_m3_repair_input_valid || return 2
	journal_hash=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	quiesce_hash=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") || return 2

	# The existing helper owns any acquisition or partial-acquisition cleanup.
	# Update retains both barriers on return under its existing lifecycle.
	update_publication_barrier_acquire && update_m3_repair_barriers_valid &&
	update_m3_context_valid || return 2
	dir=$_update_private_dir/repair-input
	readers=$(update_m3_repair_reader_hashes) || return 2
	request=$dir/delegation/request
	(umask 077; mkdir "$dir/delegation" &&
		printf '%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s\n' \
			mervlan-update-repair-verify-v2 "$mode" "$UPDATE_RUN_ID" "$$" \
			"$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" "$UPDATE_M3_REPAIR_ACTION_PID" \
			"$UPDATE_RC3_ACTION_BARRIER_START" "$UPDATE_RC3_ACTION_BARRIER_NONCE" "$UPDATE_RC3_MANAGER_BARRIER_NONCE" \
			"$ARCHIVE" "$UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256" "$UPDATE_M3_ENGINE_SHA256" \
			"$UPDATE_M3_ARCHIVE_ROOT" "$journal_hash" "$quiesce_hash" "$readers" >"$request.tmp" &&
		mv "$request.tmp" "$request") || return 2
	[ "$(update_m3_sha256 "$dir/repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] || return 2
	if PATH=/sbin:/bin:/usr/sbin:/usr/bin env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin \
		/bin/sh "$dir/repair.sh" --mervlan-update-verify "$mode" 8<"$request"; then
		# A zero without the one-use admission claim is an invalid result.
		update_m3_boot_private_dir "$dir/delegation/admitted" &&
		update_m3_context_valid && update_m3_repair_barriers_valid &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal_hash" ] &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] || return 2
		UPDATE_M3_VERIFY_MODE=$mode
		UPDATE_M3_VERIFY_BINDING=$(update_m3_verify_binding "$quiesce_hash") || return 2
		UPDATE_M3_VERIFY_JOURNAL=$journal_hash
		readonly UPDATE_M3_VERIFY_BINDING UPDATE_M3_VERIFY_JOURNAL UPDATE_M3_VERIFY_MODE
	else
		rc=$?
		return "$rc"
	fi
}
# END M3 REPAIR CHILD DELEGATION

# BEGIN M3 PUBLICATION JOURNAL
UPDATE_M3_PREPARED_CONFIRMED=0
UPDATE_M3_PUBLICATION_PLAN=
UPDATE_M3_INTENT_JOURNAL=
UPDATE_M3_PUBLISH_ATTEMPTED=0
UPDATE_M3_REPAIR_VERIFIED_JOURNAL=
UPDATE_M3_REPAIR_COMPLETION=

update_m3_prepared_legacy_valid() {
	local journal_hash=$1 quiesce_hash=$2
	update_m3_context_valid && merv_update_combined_owner_valid "$UPDATE_RUN_ID" &&
	merv_update_journal_active && [ "$MERV_UPDATE_JOURNAL_FORMAT" = 1 ] &&
	LC_ALL=C tr -d '\000' <"$MERV_UPDATE_JOURNAL" | cmp -s - "$MERV_UPDATE_JOURNAL" &&
	LC_ALL=C awk 'NR == 1 && $0 != "format=1" {exit 1}
		!($0 ~ "^[a-z_]+=[A-Za-z0-9._:/-]+$") {exit 1}
		/^boot_enabled=/ && $0 !~ /^boot_enabled=[01]$/ {exit 1}
		/^updated_epoch=/ && $0 !~ /^updated_epoch=[0-9]+$/ {exit 1}
		END {if (NR != 19) exit 1}' "$MERV_UPDATE_JOURNAL" &&
	[ "$(merv_update_journal_get phase ''):$(merv_update_journal_get backup_ready ''):$(merv_update_journal_get quiesced ''):$(merv_update_journal_get activation_started ''):$(merv_update_journal_get nodes_touched '')" = backup:1:1:0:0 ] &&
	[ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	[ "$(merv_update_journal_get tmp_base '')" = "$TMP_BASE" ] &&
	[ "$(merv_update_journal_get archive_path '')" = "$ARCHIVE" ] &&
	[ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] &&
	[ "$(merv_update_journal_get stage_path '')" = "$TMP_BASE/stage" ] &&
	[ "$UPDATE_BACKUP_FINAL" = "$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID" ] &&
	[ "$(merv_update_journal_get detail '')" = "$UPDATE_BACKUP_FINAL" ] &&
	printf 'format=1\nrun_id=%s\ncreated_epoch=%s\n' "$UPDATE_RUN_ID" \
		"$(sed -n 's/^created_epoch=//p' "$MERV_UPDATE_QUIESCE_FILE")" | cmp -s - "$MERV_UPDATE_QUIESCE_FILE" &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal_hash" ] &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ]
}

update_m3_prepared_candidate_valid() (
	local binding="$UPDATE_RUN_ID|$TMP_BASE|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE"
	merv_update_combined_read "$1" &&
	[ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = prepared:0 ] &&
	[ "$MERV_UPDATE_COMBINED_BINDING" = "$binding" ] &&
	[ "$(LC_ALL=C ls -ld "$1" | cut -c1-10)" = -rw------- ]
)

# Reserve a private sibling before any caller writes to it.
update_m3_private_candidate() {
	local kind=$1 prefix=$2 stamp attempt=0 path
	merv_owner_lock_path_chain_safe "${prefix%/*}" && [ -d "${prefix%/*}" ] || return 1
	stamp=$(date +%s) || return 1
	case "$stamp" in ''|*[!0-9]*) return 1 ;; esac
	while [ "$attempt" -lt 8 ]; do
		path="$prefix.$stamp.$$.$attempt"
		if [ ! -e "$path" ] && [ ! -L "$path" ] && (
			umask 077
			if [ "$kind" = dir ]; then
				mkdir "$path"
			else
				set -C
				: >"$path"
			fi
		) 2>/dev/null; then
			printf '%s\n' "$path"
			return 0
		fi
		attempt=$((attempt + 1))
	done
	return 1
}

# Seal a Recovery-only binding. The live Update still has a legacy journal.
update_m3_persist_prepared_candidate() {
	local journal_hash quiesce_hash candidate temp digest archived_trust live_trust
	journal_hash=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	quiesce_hash=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	update_m3_prepared_legacy_valid "$journal_hash" "$quiesce_hash" || return 1
	candidate="$MERV_STATE_ROOT/update.prepare.$journal_hash.$quiesce_hash"
	update_path_absent_authoritative "$candidate" || return 1
	temp=$(update_m3_private_candidate file "$candidate.tmp") || return 1
	archived_trust="$TMP_BASE/m3-backup-original-check/recovery-state-evidence/ssh_trust/known_hosts.v1"
	if ! { chmod 600 "$temp" &&
		printf 'format=2\ncombined_run=%s\nstate=prepared\ntmp_base=%s\narchive_sha256=%s\nbackup_id=%s\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=0\n' \
			"$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" "$UPDATE_BACKUP_ID" \
			"$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256" \
			"$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" >"$temp" &&
		update_m3_prepared_candidate_valid "$temp" && digest=$(update_m3_sha256 "$temp") &&
		update_m3_publication_recovery_ready &&
		live_trust=$(update_m3_mac_identity "$MERV_SSH_TRUST_FILE") &&
		[ "$(update_m3_mac_identity "$archived_trust")" = "$live_trust" ] &&
		update_m3_original_mac_matches && update_m3_archive_unchanged && sync &&
		update_m3_prepared_legacy_valid "$journal_hash" "$quiesce_hash" &&
		[ "$(update_m3_sha256 "$temp")" = "$digest" ] &&
		update_path_absent_authoritative "$candidate" && mv "$temp" "$candidate"; }; then
		rm -f "$temp"
		return 1
	fi
	sync && update_m3_prepared_candidate_valid "$candidate" &&
	[ "$(update_m3_sha256 "$candidate")" = "$digest" ] &&
	update_m3_prepared_legacy_valid "$journal_hash" "$quiesce_hash"
}

# The authenticated direct parent passes the three reader identities as data.
update_m3_repair_reader_hashes() {
	printf '%s\n' "$UPDATE_M3_PARENT_PROFILE" | awk '
		$3=="settings/lib_identity.sh" { identity=$1 }
		$3=="settings/lib_owner_lock.sh" { owner=$1 }
		$3=="settings/lib_update_state.sh" { reader=$1 }
		END { if (!identity || !owner || !reader) exit 1; print identity, owner, reader }'
}

update_m3_publication_parent_valid() {
	local profile digest area rel
	profile=$(update_m3_parent_profile) || return 1
	while IFS=' ' read -r digest area rel; do
		[ "$(update_m3_sha256 "$_update_private_dir/$area/$rel")" = "$digest" ] || return 1
	done <<M3_BOUNDARY_PARENT
$profile
M3_BOUNDARY_PARENT
	[ "$(update_m3_sha256 "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh")" = "$UPDATE_M3_NODE_JOBS_SHA256" ] &&
	[ "$(update_m3_sha256 "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh")" = "$UPDATE_M3_MAC_SNAPSHOT_SHA256" ]
}

update_m3_publication_target_valid() {
	local source
	case "${UPDATE_M3_ARCHIVE_ROOT:-}" in mervlan-[A-Za-z0-9._-]*) ;; *) return 1 ;; esac
	case "$UPDATE_M3_ARCHIVE_ROOT" in *..*|*[!A-Za-z0-9._-]*) return 1 ;; esac
	source="$_update_private_dir/repair-input/source/$UPDATE_M3_ARCHIVE_ROOT"
	merv_owner_lock_path_chain_safe "${source%/*}" &&
	update_m3_trees_equal "$source" "$STAGE_DIR" &&
	update_m3_publication_target_code_valid
}

update_m3_publication_target_code_valid() {
	[ "$(update_m3_sha256 "$STAGE_DIR/settings/lib_maintenance_recovery.sh")" = "$UPDATE_M3_TARGET_MAINT_SHA256" ] &&
	[ "$(update_m3_sha256 "$STAGE_DIR/settings/lib_identity.sh")" = "$UPDATE_M3_TARGET_IDENTITY_SHA256" ] &&
	[ "$(update_m3_sha256 "$STAGE_DIR/settings/lib_owner_lock.sh")" = "$UPDATE_M3_TARGET_OWNER_SHA256" ] &&
	[ "$(update_m3_sha256 "$STAGE_DIR/functions/mervlan_boot_wrap.sh")" = eaa9504849390f5caf56edc172210ed59169cfc78919934dc0b2bd47e48ecb5c ] &&
	update_m3_target_state_valid "$STAGE_DIR/settings/lib_update_state.sh" &&
	update_m3_recovery_target_valid "$STAGE_DIR/functions/mervlan_recover.sh"
}

# Target identities come from the private extraction of the selected archive.
update_m3_target_state_valid() {
	[ -n "${UPDATE_M3_TARGET_STATE_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$1")" = "${UPDATE_M3_TARGET_STATE_SHA256:-}" ]
}

update_m3_recovery_target_valid() {
	[ -n "${UPDATE_M3_TARGET_RECOVERY_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$1")" = "${UPDATE_M3_TARGET_RECOVERY_SHA256:-}" ]
}

update_m3_recovery_upgrade() (
	local root=$MERVLAN_BACKUP_DIR source dest mode expected temp
	case "$1" in
		recover) source="$STAGE_DIR/functions/mervlan_recover.sh"; dest=recover.sh
			mode=700; expected=$UPDATE_M3_TARGET_RECOVERY_SHA256 ;;
		original-state) source="$_update_private_dir/parent/settings/lib_update_state.sh"; dest=update_state.sh
			mode=600; expected=$UPDATE_M3_ORIGINAL_STATE_SHA256 ;;
		original-maint) source="$_update_private_dir/parent/settings/lib_maintenance_recovery.sh"; dest=recovery_state.sh
			mode=600; expected=$UPDATE_M3_ORIGINAL_MAINT_SHA256 ;;
		target-state) source="$MERV_BASE/settings/lib_update_state.sh"; dest=update_state.sh
			mode=600; expected=$UPDATE_M3_TARGET_STATE_SHA256 ;;
		target-maint) source="$MERV_BASE/settings/lib_maintenance_recovery.sh"; dest=recovery_state.sh
			mode=600; expected=$UPDATE_M3_TARGET_MAINT_SHA256 ;;
		*) return 1 ;;
	esac
	update_m3_boot_controller_valid && update_m3_context_valid &&
	merv_owner_lock_path_chain_safe "$root" && update_m3_boot_private_dir "$root" &&
	[ -n "$expected" ] && [ "$(update_m3_sha256 "$source")" = "$expected" ] || return 1
	temp=$(update_m3_private_candidate file "$root/.$dest") || return 1
	trap '[ -z "$temp" ] || rm -f "$temp"' EXIT
	cp "$source" "$temp" && chmod "$mode" "$temp" &&
	[ "$(update_m3_sha256 "$temp")" = "$expected" ] && sync &&
	update_m3_context_valid && mv -f "$temp" "$root/$dest" && temp= && sync &&
	[ "$(update_m3_sha256 "$root/$dest")" = "$expected" ]
)

update_m3_publication_recovery_ready() {
	local root=$MERVLAN_BACKUP_DIR
	update_m3_recovery_target_valid "$root/recover.sh" &&
	[ "$(LC_ALL=C ls -ld "$root/recover.sh" | cut -c1-10)" = -rwx------ ] &&
	[ "$(update_m3_sha256 "$root/update_state.sh")" = "$UPDATE_M3_ORIGINAL_STATE_SHA256" ] &&
	[ "$(LC_ALL=C ls -ld "$root/update_state.sh" | cut -c1-10)" = -rw------- ] &&
	[ "$(update_m3_sha256 "$root/recovery_state.sh")" = "$UPDATE_M3_ORIGINAL_MAINT_SHA256" ] &&
	[ "$(LC_ALL=C ls -ld "$root/recovery_state.sh" | cut -c1-10)" = -rw------- ] &&
	cmp -s "$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh" "$root/recovery_state.sh"
}

# Preparation already refreshed the original readers and installed the
# separately pinned MAC-aware Recovery executable from the frozen target.
update_m3_publication_prepare_recovery() {
	local root=$MERVLAN_BACKUP_DIR
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] &&
	update_m3_boot_controller_valid && update_m3_context_valid && update_m3_repair_barriers_valid &&
	[ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] &&
	[ "$(merv_update_journal_get phase '')" = backup ] &&
	[ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	merv_owner_lock_path_chain_safe "$root" && update_m3_boot_private_dir "$root" &&
	update_m3_publication_recovery_ready
}

update_m3_publication_classify() {
	local binding
	UPDATE_M3_PUBLICATION_STATE=unknown
	merv_update_journal_active || return 0
	if [ "${MERV_UPDATE_JOURNAL_FORMAT:-}" = 2 ]; then
		binding="$UPDATE_RUN_ID|$TMP_BASE|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE"
		[ "$MERV_UPDATE_COMBINED_BINDING" = "$binding" ] || return 0
		case "$MERV_UPDATE_COMBINED_STATE" in
			prepared|publication-possible|repair-verified|recovery-required) UPDATE_M3_PUBLICATION_STATE=$MERV_UPDATE_COMBINED_STATE ;;
			activation-started)
				[ "$MERV_UPDATE_JOURNAL_ACTIVATION" != 1 ] || UPDATE_M3_PUBLICATION_STATE=activation-started ;;
		esac
	elif [ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] &&
	     [ "$(merv_update_journal_get phase '')" = backup ] &&
	     [ "$(merv_update_journal_get run_id '')" = "$UPDATE_RUN_ID" ] &&
	     [ "$(merv_update_journal_get original_path '')" = "$UPDATE_ORIGINAL_DIR" ] &&
	     [ "$(merv_update_journal_get archive_path '')" = "$ARCHIVE" ] &&
	     [ "$(merv_update_journal_get detail '')" = "$UPDATE_BACKUP_FINAL" ] &&
	     [ "$(merv_update_journal_get backup_ready ''):$(merv_update_journal_get quiesced ''):$(merv_update_journal_get activation_started '')" = 1:1:0 ]; then
		UPDATE_M3_PUBLICATION_STATE=format-1-backup
	fi
}

update_m3_publication_refuse() {
	update_m3_publication_classify
	UPDATE_M3_PUBLICATION_BLOCKED=1
	readonly UPDATE_M3_PUBLICATION_BLOCKED
	update_mark_recovery_required
	warn -c cli,vlan "Combined Update stopped at journal state $UPDATE_M3_PUBLICATION_STATE; evidence retained"
	return 1
}

# Ordered cohort shared by Adaptive (a filtered subsequence) and Full.
# This is a private controller value, with no separate durable state.
update_m3_publication_plan() {
	local manifest="$STAGE_DIR/functions/update_mervlan_repair.manifest"
	[ "$(update_m3_sha256 "$manifest")" = "$UPDATE_M3_MANIFEST_SHA256" ] || return 1
	awk '
		BEGIN {
			rank["functions/mervlan_boot_wrap.sh"] = 1
			rank["settings/lib_update_state.sh"] = 2
			rank["functions/update_mervlan_repair.sh"] = 3
			rank["functions/mervlan_recover.sh"] = 4
		}
		NR > 2 {
			if ($2 in rank) first[rank[$2]] = $0
			else remaining[++count] = $0
		}
		END {
			if (count != 54) exit 1
			for (i = 1; i <= 4; i++) {
				if (!(i in first)) exit 1
				print first[i]
			}
			for (i = 1; i <= count; i++) print remaining[i]
		}
	' "$manifest"
}

update_m3_publication_readback() {
	local expected=$1 root=$MERVLAN_BACKUP_DIR reported
	reported=$(MERVLAN_RECOVERY_BACKUP_ROOT="$root" MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
		MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" "$root/recover.sh" update-status) || return 1
	update_m3_publication_classify
	[ "$UPDATE_M3_PUBLICATION_STATE" = "$expected" ] &&
	[ "$reported" = "$(printf 'combined_state=%s\nbackup_id=%s\n' "$expected" "$UPDATE_BACKUP_ID")" ] &&
	merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid
}

update_m3_record_publication_boundary() {
	local next="${1:-}" root=$MERVLAN_BACKUP_DIR plan previous input_state quiesce_hash journal_hash
	local candidate candidate_hash
	case "$next" in
		prepared) previous=format-1-backup; input_state= ;;
		publication-possible) previous=prepared; input_state=prepared ;;
		*) return 1 ;;
	esac
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] &&
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "$(update_m3_sha256 "$0")" = "${UPDATE_M3_BOOT_CONTROLLER_HASH:-}" ] &&
	[ "$(merv_update_maintenance_lock_path)" = "$UPDATE_MAINTENANCE_LOCK" ] &&
	merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid &&
	[ "${DESTRUCTIVE_TOUCHED:-1}:${UPDATE_ACTIVATION_STARTED:-1}:${TEARDOWN_DONE:-1}:${UPDATE_NODES_TOUCHED:-0}" = 0:0:0:0 ] &&
	[ "${UPDATE_RC3_REPAIR_CHILD_ACTIVE:-0}:${UPDATE_RC3_REPAIR_MODE:-0}" = 0:0 ] &&
	quiesce_hash=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	[ -n "${UPDATE_M3_VERIFY_BINDING:-}" ] &&
	[ "$UPDATE_M3_VERIFY_BINDING" = "$(update_m3_verify_binding "$quiesce_hash")" ] &&
	update_m3_boot_private_dir "$_update_private_dir/repair-input/delegation/admitted" || return 1
	update_m3_publication_classify
	[ "$UPDATE_M3_PUBLICATION_STATE" = "$previous" ] || return 1
	case "$next" in
		prepared)
			[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$UPDATE_M3_VERIFY_JOURNAL" ] &&
			update_m3_publication_prepare_recovery || return 1 ;;
		publication-possible)
			[ "${UPDATE_M3_PREPARED_CONFIRMED:-0}" = 1 ] || return 1 ;;
	esac
	merv_owner_lock_path_chain_safe "$root" && update_m3_boot_private_dir "$root" &&
	update_m3_publication_recovery_ready &&
	update_m3_repair_input_valid "$input_state" &&
	plan=$(update_m3_publication_plan) || return 1
	if [ "$next" = publication-possible ]; then
		[ "$plan" = "$UPDATE_M3_PUBLICATION_PLAN" ] || return 1
	fi
	update_m3_repair_barriers_valid && update_m3_hold_clear || return 1
	if [ "$next" = prepared ]; then
		candidate="$MERV_STATE_ROOT/update.prepare.$UPDATE_M3_VERIFY_JOURNAL.$quiesce_hash"
		update_m3_prepared_legacy_valid "$UPDATE_M3_VERIFY_JOURNAL" "$quiesce_hash" &&
		candidate_hash=$(update_m3_sha256 "$candidate") && update_m3_prepared_candidate_valid "$candidate" &&
		[ "$(update_m3_sha256 "$candidate")" = "$candidate_hash" ] || return 1
	fi
	update_m3_publication_parent_valid && update_m3_original_code_valid &&
	update_m3_publication_original_valid && update_m3_publication_target_valid &&
	update_m3_original_mac_matches || return 1
	if ! merv_update_combined_transition "$next" "$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
		"$UPDATE_BACKUP_ID" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256"; then
		update_m3_publication_refuse; return 1
	fi
	if ! journal_hash=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") ||
	   ! update_m3_publication_readback "$next" ||
	   [ "$journal_hash" != "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" ]; then
		update_m3_publication_refuse; return 1
	fi
	if [ "$next" = prepared ]; then
		if ! { [ "$journal_hash" = "$candidate_hash" ] &&
		       [ "$(update_m3_sha256 "$candidate")" = "$candidate_hash" ] &&
		       [ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] &&
		       merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid &&
		       rm -f "$candidate" && sync && update_path_absent_authoritative "$candidate" &&
		       [ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal_hash" ] &&
		       [ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] &&
		       merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid; }; then
			update_m3_publication_refuse; return 1
		fi
		UPDATE_M3_PUBLICATION_PLAN=$plan
		UPDATE_M3_PREPARED_CONFIRMED=1
		readonly UPDATE_M3_PUBLICATION_PLAN UPDATE_M3_PREPARED_CONFIRMED
	else
		UPDATE_M3_INTENT_JOURNAL=$journal_hash
		readonly UPDATE_M3_INTENT_JOURNAL
	fi
}
# END M3 PUBLICATION JOURNAL

# BEGIN M3 UPDATE-OWNED PUBLICATION
update_m3_publication_authority() {
	local quiesce
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] &&
	[ -n "$UPDATE_M3_INTENT_JOURNAL" ] &&
	[ "$UPDATE_M3_INTENT_JOURNAL" = "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" ] &&
	merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid &&
	quiesce=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	[ "$UPDATE_M3_VERIFY_BINDING" = "$(update_m3_verify_binding "$quiesce")" ]
}

update_m3_publication_backup_valid() {
	update_m3_boot_private_dir "$MERVLAN_BACKUP_DIR" &&
	merv_owner_lock_path_chain_safe "$MERVLAN_BACKUP_DIR" &&
	update_m3_publication_recovery_ready &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ]
}

update_m3_publication_child() {
	local op=$1 dir=$_update_private_dir/repair-input request quiesce readers
	request=$dir/$op/request
	readers=$(update_m3_repair_reader_hashes) && update_m3_publication_authority &&
	quiesce=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	[ "$UPDATE_M3_VERIFY_BINDING" = "$(update_m3_verify_binding "$quiesce")" ] &&
	[ "$(update_m3_sha256 "$dir/repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] &&
	(umask 077; mkdir "$dir/$op" &&
		printf '%s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s %s\n%s %s %s\n' \
			"mervlan-update-repair-$op-v2" "$UPDATE_M3_VERIFY_MODE" "$UPDATE_RUN_ID" "$$" \
			"$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" "$UPDATE_M3_REPAIR_ACTION_PID" \
			"$UPDATE_RC3_ACTION_BARRIER_START" "$UPDATE_RC3_ACTION_BARRIER_NONCE" "$UPDATE_RC3_MANAGER_BARRIER_NONCE" \
			"$ARCHIVE" "$UPDATE_M3_ARCHIVE_SHA256" "$UPDATE_M3_ENGINE_SHA256" "$UPDATE_M3_ARCHIVE_ROOT" \
			"$UPDATE_M3_INTENT_JOURNAL" "$quiesce" "$readers" "$2" "$3" "$4" >"$request") || return 1
	PATH=/sbin:/bin:/usr/sbin:/usr/bin env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin \
		/bin/sh "$dir/repair.sh" "--mervlan-update-$op" "$UPDATE_M3_VERIFY_MODE" 8<"$request" &&
	update_m3_boot_private_dir "$dir/$op/admitted" && update_m3_publication_authority
}

update_m3_published_protected_valid() {
	local digest perms rel destination count=0
	while IFS=' ' read -r digest perms rel; do
		case "$rel" in ''|/*|*..*|*//*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
		destination=$MERV_BASE/$rel
		merv_owner_lock_path_chain_safe "${destination%/*}" || return 1
		if [ "$digest:$perms" = -:- ]; then
			update_path_absent_authoritative "$destination" || return 1
		else
			[ "$(update_m3_sha256 "$destination")" = "$digest" ] &&
			[ "$(LC_ALL=C ls -ld "$destination" | cut -c1-10)" = "$perms" ] || return 1
		fi
		count=$((count+1))
	done <"$1"
	[ "$count" -eq 8 ]
}

update_m3_published_cohort_valid() {
	local mode rel kind oldmode size original target path selected destination count=0
	while IFS=' ' read -r mode rel; do
		IFS='|' read -r kind oldmode size original target path selected <&6 || return 1
		[ "$rel" = "$path" ] || return 1
		destination=$MERV_BASE/$rel
		merv_owner_lock_path_chain_safe "${destination%/*}" &&
		[ "$(update_m3_sha256 "$destination")" = "$target" ] || return 1
		case "$mode:$(LC_ALL=C ls -ld "$destination" | cut -c1-10)" in
			0644:-rw-r--r--|0755:-rwxr-xr-x) ;;
			*) return 1 ;;
		esac
		count=$((count+1))
	done <"$1" 6<"$2"
	[ "$count" -eq 58 ]
}

# Private controller call only. No Repair-enabled CLI callsite.
update_m3_publish_repair() {
	[ "$#" -eq 1 ] && [ "$1" = "$UPDATE_M3_VERIFY_MODE" ] &&
	[ "$UPDATE_M3_PUBLISH_ATTEMPTED" = 0 ] &&
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] && [ -n "$UPDATE_M3_INTENT_JOURNAL" ] || return 1
	UPDATE_M3_PUBLISH_ATTEMPTED=1
	readonly UPDATE_M3_PUBLISH_ATTEMPTED
	if ! update_m3_publication_authority || ! update_m3_publish_repair_once; then
		update_m3_publication_refuse
		return 1
	fi
}

update_m3_publish_repair_once() {
	local dir=$_update_private_dir/repair-input cohort plan protected expected_count result result_hash journal
	update_m3_boot_controller_valid && update_m3_context_valid && update_m3_hold_clear &&
	[ "$(update_m3_sha256 "$0")" = "${UPDATE_M3_BOOT_CONTROLLER_HASH:-}" ] &&
	[ "${DESTRUCTIVE_TOUCHED:-1}:${UPDATE_ACTIVATION_STARTED:-1}:${TEARDOWN_DONE:-1}:${UPDATE_NODES_TOUCHED:-0}" = 0:0:0:0 ] &&
	update_m3_publication_parent_valid && update_m3_original_code_valid &&
	update_m3_publication_original_valid && update_m3_publication_recovery_ready &&
	update_m3_publication_target_valid && update_m3_original_mac_matches &&
	update_m3_repair_input_valid publication-possible &&
	[ "$(update_m3_publication_plan)" = "$UPDATE_M3_PUBLICATION_PLAN" ] &&
	(umask 077; set -C; printf '%s\n' "$UPDATE_M3_PUBLICATION_PLAN" >"$dir/ordered.cohort") &&
	cohort=$(update_m3_sha256 "$dir/ordered.cohort") &&
	update_m3_publication_child plan "$cohort" - - || return 1
	plan=$(update_m3_sha256 "$dir/plan/work/classified") &&
	protected=$(update_m3_sha256 "$dir/plan/work/protected.proof") &&
	expected_count=$(awk -F'|' '
		NF != 7 || $7 !~ /^[01]$/ { bad=1 }
		{ count += $7 }
		END { if (bad || NR != 58) exit 1; print count+0 }
	' "$dir/plan/work/classified") &&
	{ [ "$UPDATE_M3_VERIFY_MODE" != full ] || [ "$expected_count" = 58 ]; } &&
	update_m3_published_protected_valid "$dir/plan/work/protected.proof" &&
	update_m3_hold_clear &&
	update_m3_publication_child publish "$cohort" "$plan" "$protected" || return 1
	result=$dir/publish/work/result
	[ ! -L "$result" ] && [ -f "$result" ] &&
	printf 'mervlan-update-repair-result-v1 %s %s %s %s %s\n' \
		"$UPDATE_RUN_ID" "$UPDATE_M3_VERIFY_MODE" "$plan" "$expected_count" "$UPDATE_M3_INTENT_JOURNAL" |
		cmp -s - "$result" || return 1
	result_hash=$(update_m3_sha256 "$result") &&
	[ "$(update_m3_sha256 "$dir/ordered.cohort")" = "$cohort" ] &&
	[ "$(update_m3_sha256 "$dir/plan/work/classified")" = "$plan" ] &&
	[ "$(update_m3_sha256 "$dir/plan/work/protected.proof")" = "$protected" ] &&
	update_m3_published_cohort_valid "$dir/ordered.cohort" "$dir/plan/work/classified" &&
	update_m3_published_protected_valid "$dir/plan/work/protected.proof" &&
	update_m3_publication_authority &&
	merv_update_combined_transition repair-verified "$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
		"$UPDATE_BACKUP_ID" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256" &&
	journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	update_m3_publication_readback repair-verified &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal" ] &&
	[ "$(update_m3_sha256 "$dir/plan/work/classified")" = "$plan" ] &&
	[ "$(update_m3_sha256 "$result")" = "$result_hash" ] || return 1
	UPDATE_M3_REPAIR_COMPLETION=$(update_m3_repair_completion_binding "$journal") || return 1
	UPDATE_M3_REPAIR_VERIFIED_JOURNAL=$journal
	readonly UPDATE_M3_REPAIR_VERIFIED_JOURNAL UPDATE_M3_REPAIR_COMPLETION
}

update_m3_repair_completion_binding() {
	local dir=$_update_private_dir/repair-input plan result
	plan=$(update_m3_sha256 "$dir/plan/work/classified") &&
	result=$(update_m3_sha256 "$dir/publish/work/result") || return 1
	printf '%s\n' "$1|$UPDATE_M3_VERIFY_BINDING|$plan|$result|$UPDATE_M3_BOOT_LAUNCHER_HASH"
}
# END M3 UPDATE-OWNED PUBLICATION

# backup_main_mac_db_for_update
# Save the main router's MAC shield DB to RAM before teardown.
# Uses -f (not -s) so an empty DB (no clients locked) is still preserved.
# The user-file backup may already contain a JFFS copy at the destination;
# replace it only after the selected live database is copied and compared.
backup_main_mac_db_for_update() {
    MAC_DB_BACKUP_PRESENT=0
    [ ! -L "$BACKUP_DIR" ] && [ -d "$BACKUP_DIR" ] &&
        [ ! -L "$BACKUP_DIR/tmp" ] || return 1
    if [ ! -d "$BACKUP_DIR/tmp" ]; then
        mkdir "$BACKUP_DIR/tmp" 2>/dev/null || return 1
    fi
    [ ! -L "$BACKUP_DIR/tmp" ] && [ -d "$BACKUP_DIR/tmp" ] || return 1

    _msrc=""
    for _mdb_candidate in "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS"; do
        [ -n "$_mdb_candidate" ] && [ ! -L "$_mdb_candidate" ] || return 1
        if [ -f "$_mdb_candidate" ]; then
            _msrc="$_mdb_candidate"
            break
        fi
        update_path_absent_authoritative "$_mdb_candidate" || return 1
    done

    if [ -z "$_msrc" ]; then
        info -c cli,vlan "MERV_MAC: no existing MAC shield db found; restore will be skipped"
        return 0
    fi

    _mdb_parent=${_msrc%/*}
    _mdb_dest="$BACKUP_DIR/tmp/mac_shield.db"
    [ ! -L "$_mdb_parent" ] && [ -d "$_mdb_parent" ] && [ -r "$_msrc" ] &&
        [ ! -L "$_mdb_dest" ] || return 1
    if [ -e "$_mdb_dest" ] && [ ! -f "$_mdb_dest" ]; then return 1; fi
    : "${MERV_UPDATE_MAC_BACKUP_SEQ:=0}"
    case "$MERV_UPDATE_MAC_BACKUP_SEQ" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
    [ "${#MERV_UPDATE_MAC_BACKUP_SEQ}" -le 6 ] || return 1
    MERV_UPDATE_MAC_BACKUP_SEQ=$((MERV_UPDATE_MAC_BACKUP_SEQ + 1))
    _mdb_tmp="$BACKUP_DIR/tmp/.mac_shield.preupdate.$$.${MERV_UPDATE_MAC_BACKUP_SEQ}"
    (umask 077; set -C; : > "$_mdb_tmp") 2>/dev/null || return 1
    if ! cp -p "$_msrc" "$_mdb_tmp" 2>/dev/null ||
       [ -L "$_mdb_tmp" ] || [ ! -f "$_mdb_tmp" ] ||
       [ -L "$_msrc" ] || [ ! -f "$_msrc" ] ||
       ! cmp -s "$_msrc" "$_mdb_tmp"; then
        warn -c cli,vlan "MERV_MAC: failed to preserve pre-update db"
        return 1
    fi
    [ ! -L "$_mdb_dest" ] || return 1
    if [ -e "$_mdb_dest" ] && [ ! -f "$_mdb_dest" ]; then return 1; fi
    mv -f "$_mdb_tmp" "$_mdb_dest" 2>/dev/null || return 1
    [ ! -L "$_mdb_dest" ] && [ -f "$_mdb_dest" ] &&
        [ ! -L "$_msrc" ] && [ -f "$_msrc" ] && cmp -s "$_msrc" "$_mdb_dest" || return 1
    MAC_DB_BACKUP_PRESENT=1
    _mcount=$(awk 'NF==4' "$_mdb_dest" 2>/dev/null | wc -l | tr -d ' ')
    info -c cli,vlan "MERV_MAC: preserved pre-update db (${_mcount:-0} entries)"
    return 0
}

# BEGIN M3 ORIGINAL TEARDOWN
UPDATE_M3_TEARDOWN_ATTEMPTED=0
UPDATE_M3_TEARDOWN_RUNNING=0
UPDATE_M3_TEARDOWN_COMPLETION=

update_main_teardown_action() {
	local action=$1
	shift
	run_update_step "pre-update main $action" "$@" "$action"
}

update_main_teardown_dhcp() {
	local status
	status=$(merv_dhcp_hold_status 2>/dev/null) || return 1
	if printf '%s\n' "$status" | grep -qx 'desired=hold'; then return 2; fi
	merv_dhcp_hold_release || return 3
	merv_dhcp_hold_rules_absent || return 4
}

update_m3_teardown_authority() {
	local quiesce journal=${UPDATE_M3_REPAIR_VERIFIED_JOURNAL:-}
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] && [ -n "$journal" ] &&
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "${UPDATE_ACTIVATION_STARTED:-1}:${DESTRUCTIVE_TOUCHED:-1}:${UPDATE_NODES_TOUCHED:-0}" = 0:0:0 ] &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal" ] &&
	merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid &&
	quiesce=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	[ "$UPDATE_M3_VERIFY_BINDING" = "$(update_m3_verify_binding "$quiesce")" ]
}

update_m3_teardown_inputs_valid() {
	update_m3_teardown_authority &&
	[ "$MERV_QT_CHAIN:$MERV_MAC_CHAIN:$MERV_DHCP_HOLD_CHAIN" = MERV_QT:MERV_MAC:MERV_DHCP_HOLD ] &&
	[ "$(update_m3_sha256 "$0")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ] &&
	[ "$UPDATE_M3_REPAIR_COMPLETION" = "$(update_m3_repair_completion_binding "$UPDATE_M3_REPAIR_VERIFIED_JOURNAL")" ] &&
	[ "$(update_m3_sha256 "$_update_private_dir/repair-input/repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] &&
	[ "$(update_m3_sha256 "$_update_private_dir/boot/launcher.sh")" = "$UPDATE_M3_BOOT_LAUNCHER_HASH" ] &&
	update_m3_publication_parent_valid && update_m3_original_code_valid &&
	update_m3_publication_backup_valid
}

update_m3_teardown_mac_prepare() {
	update_m3_original_mac_matches &&
	backup_main_mac_db_for_update &&
	update_m3_teardown_mac_saved_valid &&
	update_m3_original_mac_matches
}

# The ordinary activation scratch copy stays active-first. The archive
# separately authenticates both original locations for future rollback.
update_m3_teardown_mac_saved_valid() {
	local record="$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac/format" digest
	[ "$(update_m3_sha256 "$record")" = "$UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256" ] || return 1
	digest=$(sed -n 's/^active=//p' "$record") || return 1
	if [ "$digest" = absent ]; then
		digest=$(sed -n 's/^checkpoint=//p' "$record") || return 1
	fi
	if [ "$digest" = absent ]; then
		[ "$MAC_DB_BACKUP_PRESENT" = 0 ] &&
		update_path_absent_authoritative "$BACKUP_DIR/tmp/mac_shield.db"
	else
		[ "$MAC_DB_BACKUP_PRESENT" = 1 ] &&
		[ "$(update_m3_sha256 "$BACKUP_DIR/tmp/mac_shield.db")" = "$digest" ]
	fi
}

update_m3_teardown_markers_absent() {
	local file=$1 rc
	shift
	merv_owner_lock_path_chain_safe "${file%/*}" || return 1
	if [ ! -e "$file" ] && [ ! -L "$file" ]; then
		update_path_absent_authoritative "$file"
		return $?
	fi
	[ ! -L "$file" ] && [ -f "$file" ] && [ -r "$file" ] || return 1
	# Look for both halves, including an orphaned end marker.
	while [ "$#" -gt 0 ]; do
		rc=0
		LC_ALL=C grep -Fq -e "### >>> MERVLAN START: ${file##*/} [tpl=$1.v" \
			-e "### <<< MERVLAN END: ${file##*/} [tpl=$1.v" "$file" || rc=$?
		[ "$rc" = 1 ] || return 1
		shift
	done
}

# Keep the paired verifier identical to the one embedded in Recovery.
_merv_combined_inventory() {
  local standard executable rc=0
  standard=$(LC_ALL=C ebtables -t filter -L 2>/dev/null) &&
  executable=$(LC_ALL=C ebtables -t filter -L --Lx 2>/dev/null) || {
    printf '%s\n' 'ebtables inventory: listing acquisition failed' >&2
    return 1
  }
  # Standard supplies the built-in chains. --Lx may omit their policies
  # and may be empty after teardown. Compare evidence per chain, in order.
  printf '%s\n' "$standard" '__MERVLAN_LX__' "$executable" | LC_ALL=C awk '
    function builtin(c) { return c ~ /^(INPUT|FORWARD|OUTPUT)$/ }
    function rule(first, c, view,    i,j,n,a,t,s) {
      if ($first=="!") { s=" !"; first++ }
      if ($first !~ /^-[[:alpha:]]|^--[[:alpha:]]/ || c=="") { bad=1; return }
      for (i=first; i<=NF; i++) {
        t=$i
        if (t ~ /^(-j|--jump)$/ && (i==NF || $(i+1) ~ /^-/)) bad=1
        if (i>first && $(i-1) ~ /^(-s|-d|--mac-source|--mac-destination)$/) {
          n=split(t,a,":")
          for (j=1; j<=n && a[j] ~ /^[[:xdigit:]][[:xdigit:]]?$/; j++) {}
          if (n==6 && j==7) {
            t=""
            for (j=1; j<=n; j++)
              t=t (j==1 ? "" : ":") (length(a[j])==1 ? "0" : "") tolower(a[j])
          }
        }
        s=s " " t
      }
      rules[view,c,++count[view,c]]=s
      names[c]=1
    }
    /^__MERVLAN_LX__$/ { if (++lx!=1) bad=1; next }
    !NF { next }
    !lx && /^Bridge table: filter[[:space:]]*$/ { if (++table!=1) bad=1; next }
    !lx && /^Bridge chain:/ {
      chain=$3; sub(/,$/, "", chain)
      if (!table || NF!=7 || chain !~ /^[A-Za-z0-9_.:-]+$/ || $3!=chain "," ||
          $4!="entries:" || $5 !~ /^[0-9]+,$/ || $6!="policy:" ||
          $7 !~ /^(ACCEPT|DROP|RETURN)$/ || (builtin(chain) && $7=="RETURN") ||
          ++declared[0,chain]!=1) bad=1
      entries[chain]=$5+0; policy[chain]=$7; names[chain]=1
      next
    }
    !lx && ($1 ~ /^-/ || $1=="!") { rule(1,chain,0); next }
    lx && $1=="ebtables" && $2=="-t" && $3=="filter" && $5 ~ /^[A-Za-z0-9_.:-]+$/ {
      c=$5; names[c]=1
      if ($4=="-N" && NF==5 && !builtin(c) && ++declared[1,c]==1) next
      if ($4=="-P" && NF==6 && $6 ~ /^(ACCEPT|DROP|RETURN)$/ && !(c in lx_policy)) {
        lx_policy[c]=$6; next
      }
      if ($4=="-A" && NF>=6) { rule(6,c,1); next }
    }
    { bad=1 }
    END {
      if (bad || lx!=1 || table!=1 || !declared[0,"INPUT"] ||
          !declared[0,"FORWARD"] || !declared[0,"OUTPUT"]) exit 2
      for (c in names)
        if (!declared[0,c] || (!builtin(c) && !declared[1,c]) ||
            (c in lx_policy && lx_policy[c]!=policy[c])) exit 2
      for (c in names) {
        if (count[0,c]+0!=entries[c] || count[0,c]+0!=count[1,c]+0) exit 3
        for (i=1; i<=count[0,c]; i++) if (rules[0,c,i]!=rules[1,c,i]) exit 3
      }
    }
  ' || rc=$?
  case "$rc" in
    0) printf '%s\n' "$standard" ;;
    2) printf '%s\n' 'ebtables inventory: malformed or conflicting chain evidence' >&2; return 1 ;;
    *) printf '%s\n' 'ebtables inventory: conflicting rule identity or count' >&2; return 1 ;;
  esac
}

_merv_combined_parent_jumps() {
  merv_ebtables_verify_parent_jumps "$1" "$2" &&
  [ "$(merv_ebtables_rule_count_exact "$1" INPUT "-j $2")" = 1 ] &&
  [ "$(merv_ebtables_rule_count_exact "$1" FORWARD "-j $2")" = 1 ]
}

_merv_combined_chain_absent() {
  printf '%s\n' "$1" | awk -v chain="$2" '
    { for (i=1; i<=NF; i++) { word=$i; sub(/,$/, "", word); if (word==chain) bad=1 } }
    END { exit bad }'
}

update_m3_teardown_postconditions() {
	local expected=$_update_private_dir/teardown.settings cron listing dump db
	[ ! -L "$SETTINGS_FILE" ] && [ -f "$SETTINGS_FILE" ] &&
	cmp -s "$expected" "$SETTINGS_FILE" && [ -f "$PUBLIC_SETTINGS_FILE" ] &&
	cmp -s "$expected" "$PUBLIC_SETTINGS_FILE" || return 1
	[ ! -L "$PUBLIC_SETTINGS_FILE" ] || [ "$PUBLIC_SETTINGS_FILE" -ef "$SETTINGS_FILE" ] || return 1
	update_m3_teardown_markers_absent "$SERVICES_START" "$TEMPLATE_SERVICES" "$TEMPLATE_SERVICES_ADDON" &&
	update_m3_teardown_markers_absent "$SERVICE_EVENT_WRAPPER" "$TEMPLATE_SERVICE_EVENT" || return 1
	cron=$(merv_cmd cru) || cron=/usr/sbin/cru
	listing=$("$cron" l 2>/dev/null) || return 1
	printf '%s\n' "$listing" | awk '
		/(^|[[:space:]#])mervlan_health([[:space:]#]|$)|\/functions\/heal_event\.sh[[:space:]]+cron/ { bad=1 }
		END { exit bad }
	' || return 1
	update_m3_hold_clear || return 1
	dump=$(_merv_combined_inventory) || return 1
	_merv_combined_chain_absent "$dump" "$MERV_QT_CHAIN" &&
	_merv_combined_chain_absent "$dump" "$MERV_MAC_CHAIN" || {
		error -c cli,vlan "Teardown inventory: residual quarantine or MAC Shield chain evidence."
		return 1
	}
	for db in "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS"; do
		merv_owner_lock_path_chain_safe "${db%/*}" &&
		update_path_absent_authoritative "$db" || return 1
	done
	update_m3_teardown_mac_saved_valid
}

update_m3_teardown_binding() {
	local settings mac=none
	settings=$(update_m3_sha256 "$_update_private_dir/teardown.settings") || return 1
	if [ "$MAC_DB_BACKUP_PRESENT" = 1 ]; then
		mac=$(update_m3_sha256 "$BACKUP_DIR/tmp/mac_shield.db") || return 1
	fi
	printf '%s\n' "$UPDATE_M3_REPAIR_COMPLETION|$settings|$mac"
}

# The existing journal remains unresolved through teardown. Only this live
# controller can consume completion. Restarted controllers require Recovery.
update_m3_teardown_ready() {
	[ -n "$UPDATE_M3_TEARDOWN_COMPLETION" ] && [ "$TEARDOWN_DONE" = 1 ] &&
	[ "$UPDATE_M3_TEARDOWN_COMPLETION" = "$(update_m3_teardown_binding)" ] &&
	update_m3_teardown_authority && update_m3_teardown_postconditions
}

# Status 2 means an admitted boot action failed without establishing completion.
# Other failures are eligible for the existing rollback authority check.
update_m3_teardown_original() {
	local status=0
	[ -n "$UPDATE_M3_REPAIR_COMPLETION" ] &&
	[ "$UPDATE_M3_TEARDOWN_ATTEMPTED:${TEARDOWN_DONE:-1}:${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0:0:0 ] || return 1
	UPDATE_M3_TEARDOWN_ATTEMPTED=1
	readonly UPDATE_M3_TEARDOWN_ATTEMPTED
	update_m3_teardown_execute || status=$?
	if [ "$status" = 0 ] && UPDATE_M3_TEARDOWN_COMPLETION=$(update_m3_teardown_binding); then
		readonly UPDATE_M3_TEARDOWN_COMPLETION
		return 0
	fi
	if [ "$TEARDOWN_DONE" = 1 ] && update_m3_teardown_authority; then
		merv_update_combined_transition recovery-required "$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
			"$UPDATE_BACKUP_ID" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256" || :
	fi
	update_m3_publication_refuse || :
	[ "$status" != 2 ] || return 2
	return 1
}

update_m3_teardown_execute() {
	local UPDATE_M3_TEARDOWN_RUNNING=1 expected=$_update_private_dir/teardown.settings
	update_m3_teardown_inputs_valid &&
	[ "$BACKUP_DIR" = "$TMP_BASE/backup" ] &&
	merv_owner_lock_path_chain_safe "$BACKUP_DIR" &&
	(umask 077; set -C; mkdir -p "$BACKUP_DIR" && cat "$UPDATE_ORIGINAL_DIR/settings/settings.json" >"$expected") &&
	cmp -s "$expected" "$TMP_BASE/m3-backup-original-check/original/settings/settings.json" &&
	[ ! -L "$SETTINGS_FILE" ] && [ -f "$SETTINGS_FILE" ] && cmp -s "$expected" "$SETTINGS_FILE" &&
	json_set_flag BOOT_ENABLED 0 "$expected" &&
	[ "$(json_get_flag BOOT_ENABLED '' "$expected")" = 0 ] &&
	update_m3_teardown_mac_prepare && update_m3_teardown_authority && update_m3_hold_clear || return 1

	TEARDOWN_DONE=1
	update_main_teardown_action disable update_m3_boot_run || return 2
	update_m3_hold_clear || return 1
	update_main_teardown_action setupdisable update_m3_boot_run || return 2
	update_m3_teardown_authority &&
	update_m3_teardown_postconditions && sync &&
	update_m3_teardown_authority || return 1
}
# END M3 ORIGINAL TEARDOWN

update_normalize_script_permissions() {
	local _update_permission_root="$1" f depth target
	[ -d "$_update_permission_root" ] || return 1

	# Default: runtime shell entry points are executable (755).
	for depth in "" "*/" "*/*/"; do
		for f in "$_update_permission_root"/${depth}*.sh; do
			[ -f "$f" ] 2>/dev/null || continue
			chmod 755 "$f" 2>/dev/null || return 1
		done
	done

	# Every settings library is source-only data and must remain non-executable.
	for target in "$_update_permission_root"/settings/lib_*.sh; do
		[ -f "$target" ] || continue
		chmod 644 "$target" 2>/dev/null || return 1
	done

	for target in \
		"$_update_permission_root/settings/var_settings.sh" \
		"$_update_permission_root/settings/log_settings.sh" \
		"$_update_permission_root/settings/mac_shield_snapshot.sh" \
		"$_update_permission_root/templates/mervlan_templates.sh"
	do
		[ -f "$target" ] || continue
		chmod 644 "$target" 2>/dev/null || return 1
	done
}

# BEGIN M3 VERIFIED TARGET ASSEMBLY
UPDATE_M3_TARGET_TREE_SEAL=

update_m3_target_inventory() (
	LC_ALL=C
	export LC_ALL
	update_m3_target_entries_valid "$1" && cd "$1" || return 1
	paths=$(find . -print) && paths=$(printf '%s\n' "$paths" | sort) || return 1
	overlays="
${2:-}
"
	while IFS= read -r path; do
		entry=$(ls -ld "$path") || return 1
		IFS=' ' read -r mode links rest <<M3_TARGET_MODE
$entry
M3_TARGET_MODE
		case "$mode" in
			d?????????) digest=- ;;
			-?????????)
				[ "$links" = 1 ] || return 1
				case "$overlays" in *"
${path#./}
"*) continue ;; esac
				digest=$(update_m3_sha256 "$path") || return 1
				;;
			*) return 1 ;;
		esac
		printf '%s %s %s\n' "$path" "$mode" "$digest" || return 1
	done <<M3_TARGET_PATHS
$paths
M3_TARGET_PATHS
	# A streaming comparison also requires this successful end of traversal.
	printf 'end\n'
)

update_m3_target_inputs_valid() {
	update_m3_teardown_ready &&
	[ "${UPDATE_M3_PARENT_LATE_READY:-0}:${UPDATE_M3_PROBE_READY:-0}" = 1:1 ] &&
	[ -z "${MERV_SSH_TEST_PROBE_FILE:-}" ] &&
	[ -n "${UPDATE_M3_PROBE_LAUNCHER_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$MERV_SSH_HOSTKEY_PROBE_CMD")" = "$UPDATE_M3_PROBE_LAUNCHER_SHA256" ] &&
	type merv_settings_merge_preserved >/dev/null 2>&1 &&
	[ "$STAGE_DIR" = "$TMP_BASE/stage" ] &&
	update_m3_publication_target_valid &&
	update_m3_trees_equal "$TMP_BASE/m3-backup-original-check/original" "$UPDATE_ORIGINAL_DIR" &&
	merv_owner_lock_path_chain_safe "$BACKUP_DIR/tmp" &&
	update_m3_teardown_mac_saved_valid &&
	update_m3_teardown_authority
}

update_m3_target_capacity() {
	local stage original mac=0 stats total available reserve
	stage=$(update_path_size_kb "$STAGE_DIR") &&
	original=$(update_path_size_kb "$UPDATE_ORIGINAL_DIR") || return 1
	if [ "$MAC_DB_BACKUP_PRESENT" = 1 ]; then
		mac=$(update_path_size_kb "$BACKUP_DIR/tmp/mac_shield.db") || return 1
	fi
	# The original tree bounds preserved-file and merge scratch allocation.
	case "$stage:$original:$mac" in *[!0-9:]*|:*|*::*|*:|0:*|*:0:*|0[0-9]*:*|*:0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#stage}" -le 7 ] && [ "${#original}" -le 7 ] && [ "${#mac}" -le 7 ] || return 1
	# Use the ordinary RAM reserve without fail_update's lifecycle effects.
	stats=$(update_fs_stats_kb "$TMP_BASE") || return 1
	total=${stats%%|*}; available=${stats#*|}
	case "$total:$available" in *[!0-9:]*|:*|*:|0[0-9]*:*|*:0[0-9]*) return 1 ;; esac
	[ "${#total}" -le 9 ] && [ "${#available}" -le 9 ] &&
	[ "$total" -gt 0 ] && [ "$available" -le "$total" ] || return 1
	reserve=$((total / 20))
	[ "$reserve" -ge 2048 ] || reserve=2048
	[ "$available" -ge "$((stage + original + mac + reserve))" ]
}

update_m3_target_user_data() {
	local tree=$1 pass=$2 rel source target mode
	while IFS= read -r rel; do
		case "$rel" in ''|/*|*/|.|./*|*/./*|*/.|*..*|*//*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
		source=$UPDATE_ORIGINAL_DIR/$rel
		target=$tree/$rel
		mode=
		case "$rel" in
			settings/settings.json|tmp/mac_shield_override.db|tmp/client_name_override.db)
				[ "$rel" != "$SSH_KEY_RELATIVE" ] && [ "$rel" != "$SSH_PUBKEY_RELATIVE" ] || return 1 ;;
			tmp/mac_shield.db)
				[ "$rel" != "$SSH_KEY_RELATIVE" ] && [ "$rel" != "$SSH_PUBKEY_RELATIVE" ] || return 1
				source=$BACKUP_DIR/$rel ;;
			*.sh) return 1 ;;
			"$SSH_KEY_RELATIVE") [ "$rel" != "$SSH_PUBKEY_RELATIVE" ] || return 1; mode=600 ;;
			"$SSH_PUBKEY_RELATIVE") mode=644 ;;
			*) return 1 ;;
		esac
		merv_owner_lock_path_chain_safe "${source%/*}" &&
		merv_owner_lock_path_chain_safe "${target%/*}" &&
		[ ! -L "$source" ] && [ ! -L "$target" ] || return 1
		if [ -e "$target" ]; then
			[ -f "$target" ] || return 1
			case "$rel" in
				"$SSH_KEY_RELATIVE"|"$SSH_PUBKEY_RELATIVE")
					case "$rel" in .ssh/*) ;; *) [ ! -x "$target" ] || return 1 ;; esac ;;
			esac
		fi
		if [ -f "$source" ]; then
			[ -r "$source" ] || return 1
			if [ "$pass" = prepare ]; then
				(umask 077; mkdir -p "${target%/*}") || return 1
			elif [ "$rel" = settings/settings.json ]; then
				merge_settings_json "$source" "$target" || return 1
			else
				cp -p "$source" "$target" && cmp -s "$source" "$target" || return 1
				[ -z "$mode" ] || chmod "$mode" "$target" || return 1
			fi
		else
			update_path_absent_authoritative "$source" || return 1
			[ "$rel" != settings/settings.json ] || return 1
			if [ "$pass" = apply ] && { [ "$rel" = tmp/mac_shield.db ] || [ -n "$mode" ]; }; then
				# An absent original must not inherit a bundled database or key.
				if [ -f "$target" ]; then rm -f "$target" || return 1; fi
				update_path_absent_authoritative "$target" || return 1
			fi
		fi
	done <<M3_TARGET_USER_FILES
$BACKUP_LIST
M3_TARGET_USER_FILES
}

update_m3_target_trust_identity() {
	local archived="$TMP_BASE/m3-backup-original-check/recovery-state-evidence/ssh_trust/known_hosts.v1"
	local identity
	identity=$(update_m3_mac_identity "$MERV_SSH_TRUST_FILE") &&
	[ "$(update_m3_mac_identity "$archived")" = "$identity" ] || return 1
	printf '%s\n' "$identity"
}

update_m3_target_preflight() (
	umask 077
	trust=$(update_m3_target_trust_identity) || return 1
	live_trust=$MERV_SSH_TRUST_FILE
	MERV_M3_PROBE_TARGET_TREE=$1
	MERV_STATE_ROOT=$2
	MERV_SSH_TRUST_ROOT=$2/ssh_trust
	MERV_SSH_TRUST_FILE=$MERV_SSH_TRUST_ROOT/known_hosts.v1
	MERV_SSH_TRUST_PENDING_ROOT=$MERV_SSH_TRUST_ROOT/pending
	MERV_SSH_TRUST_REQUESTS_ROOT=$MERV_SSH_TRUST_ROOT/requests
	MERV_SSH_TRUST_STAGING_ROOT=$MERV_SSH_TRUST_ROOT/staging
	MERV_SSH_TRUST_QUARANTINE_ROOT=$MERV_SSH_TRUST_ROOT/quarantine
	MERV_SSH_TRUST_LOCK_PATH=$MERV_SSH_TRUST_ROOT/state.lock
	MERV_SSH_TRUST_TEST_MODE=0
	MERV_SSH_PREFLIGHT_ENDPOINT_MAP=
	export MERV_M3_PROBE_TARGET_TREE
	update_path_absent_authoritative "$MERV_SSH_TRUST_ROOT" &&
	mkdir "$MERV_SSH_TRUST_ROOT" || return 1
	if [ "$trust" != absent ]; then
		cp "$live_trust" "$MERV_SSH_TRUST_FILE" &&
		[ "$(update_m3_sha256 "$MERV_SSH_TRUST_FILE")" = "$trust" ] || return 1
	fi
	local nodes
	nodes=$(merv_node_list "$1/settings/settings.json") &&
	[ "$nodes" = "${UPDATE_M3_NODES:-}" ] &&
	merv_ssh_preflight_settings_file "$1/settings/settings.json"
)

update_m3_target_binding() {
	local inventory journal trust
	inventory=$(update_m3_sha256 "$1") &&
	journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	trust=$(update_m3_target_trust_identity) || return 1
	printf '%s\n' "$UPDATE_RUN_ID|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$UPDATE_M3_TEARDOWN_COMPLETION|$journal|$trust|$inventory"
}

update_m3_target_tree_valid() {
	update_m3_boot_private_dir "$1" &&
	update_stage_core_valid "$1" && update_tree_valid "$1" &&
	[ -x "$1/install.sh" ] && [ -x "$1/functions/mervlan_boot.sh" ]
}

# A failed admission invalidates the in-memory seal. The evidence stays in RAM.
update_m3_target_tree_ready() {
	local tree="$TMP_BASE/updated_tree" proof="$TMP_BASE/m3-target-proof" binding
	if [ -n "$UPDATE_M3_TARGET_TREE_SEAL" ] &&
	   update_m3_teardown_authority && update_m3_boot_private_dir "$proof" &&
	   update_m3_target_tree_valid "$tree" &&
	   binding=$(update_m3_target_binding "$proof/inventory") &&
	   [ "$binding" = "$UPDATE_M3_TARGET_TREE_SEAL" ] &&
	   ( update_m3_target_inventory "$tree" | cmp -s - "$proof/inventory" ) &&
	   update_m3_teardown_authority && update_m3_hold_clear; then
		return 0
	fi
	UPDATE_M3_TARGET_TREE_SEAL=
	return 1
}

update_m3_build_target_tree() {
	local tree="$TMP_BASE/updated_tree" proof="$TMP_BASE/m3-target-proof" seal boot
	UPDATE_M3_TARGET_TREE_SEAL=
	UPDATE_PRESERVE_TMP=1
	update_m3_target_inputs_valid && update_m3_target_capacity &&
	update_path_absent_authoritative "$tree" && update_path_absent_authoritative "$proof" &&
	(umask 077; mkdir "$tree" "$proof") &&
	cp -a "$STAGE_DIR"/. "$tree"/ && chmod 700 "$tree" &&
	update_m3_trees_equal "$STAGE_DIR" "$tree" &&
	update_normalize_script_permissions "$tree" &&
	update_m3_target_user_data "$tree" prepare || return 1
	# Check every non-overlay entry against the normalized, verified copy.
	(umask 077; set -C; update_m3_target_inventory "$tree" "$BACKUP_LIST" >"$proof/payload") &&
	update_m3_target_user_data "$tree" apply &&
	boot=$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json") || return 1
	case "$boot" in 0|1) ;; *) return 1 ;; esac
	[ "$(json_get_section_value General BOOT_ENABLED "$tree/settings/settings.json")" = "$boot" ] &&
	update_m3_target_tree_valid "$tree" &&
	(umask 077; set -C; update_m3_target_inventory "$tree" >"$proof/inventory") &&
	awk -v overlays="$BACKUP_LIST" '
		BEGIN { n=split(overlays,list,"\n"); for (i=1; i<=n; i++) skip["./" list[i]]=1 }
		$2 !~ /^-/ || !($1 in skip)
	' "$proof/inventory" | cmp -s - "$proof/payload" &&
	seal=$(update_m3_target_binding "$proof/inventory") &&
	update_m3_teardown_authority && update_m3_hold_clear &&
	[ "$(update_m3_sha256 "$MERV_SSH_HOSTKEY_PROBE_CMD")" = "$UPDATE_M3_PROBE_LAUNCHER_SHA256" ] &&
	update_m3_target_preflight "$tree" "$proof" || return 1
	UPDATE_M3_TARGET_TREE_SEAL=$seal
	MERVLAN_UPDATED_TREE_DIR=$tree
	PRE_BOOT_ENABLED=$boot
}
# END M3 VERIFIED TARGET ASSEMBLY

# BEGIN M3 PERSISTENT ACTIVATION
UPDATE_M3_ACTIVATION_ATTEMPTED=0
UPDATE_M3_ACTIVATION_COMPLETE=0

update_m3_activation_paths_valid() {
	case "$MERV_BASE" in */|/jffs|/jffs/addons|/tmp|'') return 1 ;; esac
	[ "$MERVLAN_BACKUP_DIR" = "${MERV_BASE%/*}/mervlan_backups" ] &&
	[ "$MERVLAN_BACKUP_DIR" != "$MERV_BASE" ] &&
	[ "$UPDATE_JFFS_STAGE" = "$MERVLAN_BACKUP_DIR/.mervlan.new.$$" ] &&
	[ "$UPDATE_JFFS_OLD" = "$MERVLAN_BACKUP_DIR/.mervlan.old.$$" ] &&
	[ "$MERV_MAINTENANCE_RECOVERY_ROOT" = "$MERVLAN_BACKUP_DIR" ] &&
	[ "$MERV_MAINTENANCE_RECOVERY_MARKER" = "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] &&
	merv_owner_lock_path_chain_safe "$MERV_BASE" &&
	merv_owner_lock_path_chain_safe "$MERVLAN_BACKUP_DIR" &&
	[ -d "${MERV_BASE%/*}" ] && [ -d "$MERVLAN_BACKUP_DIR" ] &&
	[ -r "$MERVLAN_BACKUP_DIR" ] && [ -x "$MERVLAN_BACKUP_DIR" ] &&
	update_path_absent_authoritative "$MERV_MAINTENANCE_RECOVERY_MARKER"
}

update_m3_activation_same_fs() {
	local path fs backup_fs
	backup_fs=$(df -Pk "$MERVLAN_BACKUP_DIR" | awk 'NR==2 && NF==6 {print $1, $6}') || return 1
	[ -n "$backup_fs" ] || return 1
	for path in "${MERV_BASE%/*}" "$@"; do
		fs=$(df -Pk "$path" | awk 'NR==2 && NF==6 {print $1, $6}') &&
		[ "$fs" = "$backup_fs" ] || return 1
	done
}

update_m3_activation_capacity() {
	local target original evidence stats total available reserve
	target=$(update_path_size_kb "$TMP_BASE/updated_tree") &&
	original=$(update_path_size_kb "$UPDATE_ORIGINAL_DIR") &&
	evidence=$(update_path_size_kb "$TMP_BASE/m3-backup-original-check/recovery-state-evidence") &&
	stats=$(update_fs_stats_kb "$MERVLAN_BACKUP_DIR") || return 1
	total=${stats%%|*}; available=${stats#*|}
	case "$target:$original:$evidence:$total:$available:$UPDATE_JFFS_RESERVE_KB" in
		*[!0-9:]*|:*|*::*|*:|0*:*|*:0[0-9]*:*|*:0[0-9]*) return 1 ;;
	esac
	[ "${#target}" -le 7 ] && [ "${#original}" -le 7 ] && [ "${#evidence}" -le 7 ] &&
	[ "${#total}" -le 9 ] && [ "${#available}" -le 9 ] && [ "${#UPDATE_JFFS_RESERVE_KB}" -le 9 ] &&
	[ "$original" -gt 0 ] && [ "$evidence" -gt 0 ] &&
	[ "$total" -gt 0 ] && [ "$available" -le "$total" ] || return 1
	# Recovery needs room for an independent original copy while both
	# forward slots are still on flash.
	reserve=$((total / 20))
	[ "$reserve" -ge 2048 ] || reserve=2048
	[ "$reserve" -ge "$UPDATE_JFFS_RESERVE_KB" ] || reserve=$UPDATE_JFFS_RESERVE_KB
	[ "$available" -ge "$((target + original + evidence + reserve))" ]
}

update_m3_activation_inode() {
	local entry
	[ ! -L "$1" ] && [ -d "$1" ] && entry=$(LC_ALL=C ls -di "$1") || return 1
	entry=${entry%% *}
	case "$entry" in ''|*[!0-9]*) return 1 ;; esac
	printf '%s\n' "$entry"
}

update_m3_activation_inventory_matches() {
	local proof="$TMP_BASE/m3-target-proof/inventory"
	[ "$(update_m3_sha256 "$proof")" = "$UPDATE_M3_ACTIVATION_INVENTORY" ] &&
	( update_m3_target_inventory "$1" | cmp -s - "$proof" )
}

# Only the canonical controller can advance the two forward renames. This
# predicate remains valid with the installation displaced.
update_m3_activation_authority() {
	local quiesce stat
	[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}:${UPDATE_NODES_TOUCHED:-0}" = 0:0 ] &&
	IFS= read -r stat </proc/self/stat && [ "${stat%% *}" = "$$" ] &&
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "$(update_m3_sha256 "$0")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ] &&
	[ "$(merv_update_maintenance_lock_path)" = "$UPDATE_MAINTENANCE_LOCK" ] &&
	update_m3_repair_barriers_valid &&
	quiesce=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	[ "$quiesce" = "${1-$quiesce}" ] &&
	[ "$UPDATE_M3_VERIFY_BINDING" = "$(update_m3_verify_binding "$quiesce")" ] &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$UPDATE_M3_ACTIVATION_JOURNAL" ] || return 1
	update_m3_publication_classify
	[ "$UPDATE_M3_PUBLICATION_STATE:$MERV_UPDATE_COMBINED_BINDING" = "activation-started:$UPDATE_M3_ACTIVATION_BINDING" ] &&
	update_m3_activation_paths_valid && update_m3_hold_clear
}

update_m3_activation_installed_valid() {
	update_path_absent_authoritative "$UPDATE_JFFS_STAGE" &&
	update_m3_activation_same_fs "$MERV_BASE" "$UPDATE_JFFS_OLD" &&
	[ "$(update_m3_activation_inode "$UPDATE_JFFS_OLD")" = "$UPDATE_M3_ACTIVATION_ORIGINAL_INODE" ] &&
	[ "$(update_m3_activation_inode "$MERV_BASE")" = "$UPDATE_M3_ACTIVATION_STAGE_INODE" ]
}

# Private handoff for the next milestone. The journal still fences runtime.
update_m3_activation_ready() {
	[ "$UPDATE_M3_ACTIVATION_COMPLETE" = 1 ] &&
	update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
	update_m3_publication_backup_valid && update_m3_activation_installed_valid &&
	update_m3_activation_inventory_matches "$MERV_BASE" && update_m3_activation_authority
}

update_m3_activate_target() {
	local tree="$TMP_BASE/updated_tree" journal
	[ "$UPDATE_M3_ACTIVATION_ATTEMPTED" = 0 ] || return 1
	UPDATE_M3_ACTIVATION_ATTEMPTED=1
	readonly UPDATE_M3_ACTIVATION_ATTEMPTED
	update_mark_recovery_required
	update_m3_target_tree_ready &&
	[ "${UPDATE_ACTIVATION_STARTED:-1}:${DESTRUCTIVE_TOUCHED:-1}:${UPDATE_NODES_TOUCHED:-0}" = 0:0:0 ] &&
	[ "${BACKUP_READY:-0}:${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1:1 ] &&
	[ "$UPDATE_BACKUP_FINAL" = "$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID" ] &&
	update_m3_activation_paths_valid && merv_maintenance_recovery_direct_gate &&
	update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
	update_path_absent_authoritative "$UPDATE_JFFS_STAGE" &&
	update_path_absent_authoritative "$UPDATE_JFFS_OLD" &&
	update_m3_activation_same_fs "$MERV_BASE" && update_m3_activation_capacity &&
	UPDATE_M3_ACTIVATION_ORIGINAL_INODE=$(update_m3_activation_inode "$MERV_BASE") || return 1
	update_m3_publication_classify
	[ "$UPDATE_M3_PUBLICATION_STATE" = repair-verified ] || return 1
	UPDATE_M3_ACTIVATION_BINDING=$MERV_UPDATE_COMBINED_BINDING
	UPDATE_M3_ACTIVATION_INVENTORY=${UPDATE_M3_TARGET_TREE_SEAL##*|}
	readonly UPDATE_M3_ACTIVATION_BINDING UPDATE_M3_ACTIVATION_INVENTORY UPDATE_M3_ACTIVATION_ORIGINAL_INODE
	update_m3_teardown_authority && update_m3_hold_clear &&
	merv_update_combined_transition activation-started "$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
		"$UPDATE_BACKUP_ID" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256" &&
	journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	update_m3_publication_recovery_ready && update_m3_publication_readback activation-started &&
	[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal" ] || return 1
	UPDATE_M3_ACTIVATION_JOURNAL=$journal
	readonly UPDATE_M3_ACTIVATION_JOURNAL
	UPDATE_ACTIVATION_STARTED=1

	update_m3_activation_authority && merv_maintenance_recovery_direct_gate &&
	update_path_absent_authoritative "$UPDATE_JFFS_STAGE" &&
	update_path_absent_authoritative "$UPDATE_JFFS_OLD" &&
	(umask 077; mkdir "$UPDATE_JFFS_STAGE") &&
	cp -a "$tree"/. "$UPDATE_JFFS_STAGE"/ &&
	UPDATE_M3_ACTIVATION_STAGE_INODE=$(update_m3_activation_inode "$UPDATE_JFFS_STAGE") &&
	update_m3_activation_inventory_matches "$UPDATE_JFFS_STAGE" &&
	sync && update_m3_publication_backup_valid &&
	update_m3_activation_same_fs "$MERV_BASE" "$UPDATE_JFFS_STAGE" &&
	[ "$(update_m3_activation_inode "$MERV_BASE")" = "$UPDATE_M3_ACTIVATION_ORIGINAL_INODE" ] &&
	[ "$(update_m3_activation_inode "$UPDATE_JFFS_STAGE")" = "$UPDATE_M3_ACTIVATION_STAGE_INODE" ] &&
	update_path_absent_authoritative "$UPDATE_JFFS_OLD" &&
	update_m3_activation_authority &&
	update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
	mv "$MERV_BASE" "$UPDATE_JFFS_OLD" || return 1
	readonly UPDATE_M3_ACTIVATION_STAGE_INODE
	DESTRUCTIVE_TOUCHED=1

	sync && update_path_absent_authoritative "$MERV_BASE" &&
	[ "$(update_m3_activation_inode "$UPDATE_JFFS_OLD")" = "$UPDATE_M3_ACTIVATION_ORIGINAL_INODE" ] &&
	update_m3_activation_same_fs "$UPDATE_JFFS_OLD" "$UPDATE_JFFS_STAGE" &&
	[ "$(update_m3_activation_inode "$UPDATE_JFFS_STAGE")" = "$UPDATE_M3_ACTIVATION_STAGE_INODE" ] &&
	update_m3_activation_inventory_matches "$UPDATE_JFFS_STAGE" &&
	update_path_absent_authoritative "$MERV_BASE" &&
	update_m3_activation_authority &&
	update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
	mv "$UPDATE_JFFS_STAGE" "$MERV_BASE" &&
	sync && update_m3_activation_installed_valid &&
	update_m3_activation_inventory_matches "$MERV_BASE" &&
	update_m3_activation_authority || return 1
	UPDATE_M3_ACTIVATION_COMPLETE=1
	readonly UPDATE_M3_ACTIVATION_COMPLETE
}
# END M3 PERSISTENT ACTIVATION

# BEGIN M3 TARGET RUNTIME
UPDATE_M3_RUNTIME_COMPLETE=
unset _m3_live_rollback

# Verify the source used by the final readback, including the installed
# assets that the public projection is compared against.
update_m3_runtime_code_valid() {
	local path digest file dir=$_update_private_dir/target-runtime
	update_m3_boot_private_dir "$dir" &&
	[ "$(update_m3_sha256 "$dir/code")" = "$UPDATE_M3_RUNTIME_CODE" ] || return 1
	while IFS=' ' read -r digest path; do
		file=$MERV_BASE/$path
		merv_owner_lock_path_chain_safe "${file%/*}" &&
		[ "$(update_m3_sha256 "$file")" = "$digest" ] || return 1
	done <"$dir/code"
}

update_m3_runtime_authority() {
	update_m3_activation_authority "$UPDATE_M3_RUNTIME_QUIESCE" &&
	update_path_absent_authoritative "$UPDATE_JFFS_STAGE" &&
	[ "$(update_m3_activation_inode "$MERV_BASE")" = "$UPDATE_M3_ACTIVATION_STAGE_INODE" ] &&
	[ "$(update_m3_activation_inode "$UPDATE_JFFS_OLD")" = "$UPDATE_M3_ACTIVATION_ORIGINAL_INODE" ] &&
	[ "$(update_m3_target_trust_identity)" = "$UPDATE_M3_RUNTIME_TRUST" ] &&
	merv_owner_v2_matches "$LOCKDIR/vlan_event.lock" "$$" "$MERV_UPDATE_OWNER_START" "$UPDATE_M3_RUNTIME_HEAL" /proc &&
	update_m3_runtime_fence_matches
}

update_m3_runtime_fence_matches() {
	local fence="$MERV_STATE_ROOT/target-runtime.started"
	[ -n "${UPDATE_M3_RUNTIME_BOOT_ID:-}" ] && [ ! -L "$fence" ] &&
	[ -d "$fence" ] && [ ! -L "$fence/boot" ] && [ -f "$fence/boot" ] &&
	printf '%s|%s\n' "$UPDATE_M3_RUNTIME_BOOT_ID" "$UPDATE_M3_ACTIVATION_BINDING" |
		cmp -s - "$fence/boot"
}

update_m3_runtime_fence_identity() {
	local fence="$MERV_STATE_ROOT/target-runtime.started" inode digest
	if update_path_absent_authoritative "$fence"; then
		printf '%s\n' absent
	else
		update_m3_runtime_fence_matches &&
		inode=$(update_m3_activation_inode "$fence") &&
		digest=$(update_m3_sha256 "$fence/boot") || return 1
		printf '%s|%s\n' "$inode" "$digest"
	fi
}

update_m3_runtime_fence_publish() (
	local fence="$MERV_STATE_ROOT/target-runtime.started" stage
	umask 077
	stage=$(update_m3_private_candidate dir "$fence.new") || return 1
	trap '[ -z "$stage" ] || { rm -f "$stage/boot"; rmdir "$stage" 2>/dev/null || :; }' EXIT
	printf '%s|%s\n' "$UPDATE_M3_RUNTIME_BOOT_ID" "$UPDATE_M3_ACTIVATION_BINDING" >"$stage/boot" &&
	update_path_absent_authoritative "$fence" && mv "$stage" "$fence" && stage= && sync &&
	update_m3_runtime_fence_matches
)

update_m3_runtime_child() {
	local entry=$1 arg=$2 pid start grant_rc=0 wait_rc=0 hash probe quiesce
	local dir=$_update_private_dir/target-runtime previous=${_m3_runtime_workers:-uncertain} grant
	grant="$dir/${entry##*/}.$arg"
	update_m3_runtime_authority || return 1
	if ! update_path_absent_authoritative "$grant"; then
		_m3_runtime_workers=uncertain
		return 1
	fi
	[ "$(update_m3_sha256 "$dir/code")" = "$UPDATE_M3_RUNTIME_CODE" ] || return 1
	hash=$(awk -v entry="$entry" '$2==entry {print $1}' "$dir/code") &&
	probe=$(awk '$2=="functions/hw_probe.sh" {print $1}' "$dir/code") &&
	[ -n "$hash" ] && [ -n "$probe" ] || return 1
	quiesce=$UPDATE_M3_RUNTIME_QUIESCE
	_m3_runtime_workers=uncertain
	env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin \
		MERV_BASE="$MERV_BASE" MERV_SKIP_NODE_SYNC=1 MERV_STATE_ROOT="$MERV_STATE_ROOT" \
		MERV_STATE_ROOT_OVERRIDE="$MERV_STATE_ROOT" MERVLAN_RUNTIME_TMP_OVERRIDE="$TMP_DIR" \
		MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID="$$" MERV_UPDATE_OWNER_START="$MERV_UPDATE_OWNER_START" \
		MERV_UPDATE_OWNER_NONCE="$MERV_UPDATE_OWNER_NONCE" MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" \
		MERV_MAC_DB_ACTIVE="$MERV_MAC_DB_ACTIVE" MERV_MAC_DB_JFFS="$MERV_MAC_DB_JFFS" \
		MERV_DHCP_HOLD_STATE_ROOT="$MERV_DHCP_HOLD_STATE_ROOT" MERV_DHCP_HOLD_LEGACY_MARKER="$MERV_DHCP_HOLD_LEGACY_MARKER" \
		MERV_M3_RT_DIR="$dir" MERV_M3_RT_CONTROLLER="$_update_private_dir" \
		MERV_M3_RT_CONTROLLER_HASH="$UPDATE_M3_BOOT_CONTROLLER_HASH" MERV_M3_RT_CODE="$UPDATE_M3_RUNTIME_CODE" \
		MERV_M3_RT_RUN="$UPDATE_RUN_ID" MERV_M3_RT_BINDING="$UPDATE_M3_ACTIVATION_BINDING" \
		MERV_M3_RT_JOURNAL="$UPDATE_M3_ACTIVATION_JOURNAL" MERV_M3_RT_QUIESCE="$quiesce" \
		MERV_M3_RT_BOOT="$UPDATE_M3_RUNTIME_BOOT" MERV_M3_RT_ENTRY_HASH="$hash" MERV_M3_RT_PROBE_HASH="$probe" \
		MERV_M3_RT_SHA256_PROVIDER="$UPDATE_M3_SHA256_PROVIDER" \
		MERV_M3_RT_ACTION_PID="$UPDATE_M3_REPAIR_ACTION_PID" MERV_M3_RT_ACTION_START="$UPDATE_RC3_ACTION_BARRIER_START" \
		MERV_M3_RT_ACTION_NONCE="$UPDATE_RC3_ACTION_BARRIER_NONCE" MERV_M3_RT_MANAGER_NONCE="$UPDATE_RC3_MANAGER_BARRIER_NONCE" \
		MERV_M3_RT_HEAL_NONCE="$UPDATE_M3_RUNTIME_HEAL" \
		/bin/sh -c '
			entry=$1 arg=$2
			case "$entry:$arg" in
				uninstall.sh:reinstall|install.sh:reinstall|functions/mervlan_boot.sh:setupenable) ;;
				functions/mervlan_boot.sh:enable) [ "$MERV_M3_RT_BOOT" = 1 ] || exit 1 ;;
				functions/mervlan_boot.sh:disable) [ "$MERV_M3_RT_BOOT" = 0 ] || exit 1 ;;
				*) exit 1 ;;
			esac
			grant="$MERV_M3_RT_DIR/${entry##*/}.$arg"
			attempt=0
			while [ "$attempt" -lt 30 ]; do
				[ ! -L "$grant" ] && [ -f "$grant" ] && break
				kill -0 "$MERV_UPDATE_OWNER_PID" 2>/dev/null || exit 1
				sleep 1
				attempt=$((attempt + 1))
			done
			{
				IFS= read -r pid && IFS= read -r MERV_M3_RT_CHILD_START &&
				[ "$pid" = "$$" ]
			} <"$grant" || exit 1
			# Authenticate code before the entrypoint can source it. Only
			# reinstall publishes the public asset inputs.
			hash_file() {
				local line
				[ ! -L "$1" ] && [ -f "$1" ] || return 1
				case "$MERV_M3_RT_SHA256_PROVIDER" in
					sum) line=$(sha256sum "$1") && printf "%s\n" "${line%% *}" ;;
					openssl) line=$(openssl dgst -sha256 "$1") && printf "%s\n" "${line##* }" ;;
					*) return 1 ;;
				esac
			}
			[ "$(hash_file "$MERV_M3_RT_DIR/code")" = "$MERV_M3_RT_CODE" ] &&
			[ -x "$MERV_BASE/$entry" ] && [ -x "$MERV_BASE/functions/hw_probe.sh" ] || exit 1
			for path in functions settings templates; do
				[ ! -L "$MERV_BASE/$path" ] && [ -d "$MERV_BASE/$path" ] || exit 1
			done
			# Detect added optional shell inputs as well as missing ones.
			paths=$(
				cd "$MERV_BASE" || exit 1
				unsupported=$(LC_ALL=C find functions settings templates -name "*[!A-Za-z0-9._-]*" -print) &&
				[ -z "$unsupported" ] && entries=$(find functions settings templates -print) || exit 1
				while IFS= read -r path; do
					[ ! -L "$path" ] || exit 1
					[ -d "$path" ] && continue
					[ -f "$path" ] || exit 1
					case "$path" in *.sh) printf "%s\n" "$path" || exit 1 ;; esac
				done <<M3_RUNTIME_ENTRIES
$entries
M3_RUNTIME_ENTRIES
			) && paths=$(printf "%s\n" "$paths" | LC_ALL=C sort) &&
			expected=$(awk "\$2 ~ /^(functions|settings|templates)\// && \$2 ~ /[.]sh\$/ { print \$2 }" "$MERV_M3_RT_DIR/code") &&
			[ "$paths" = "$expected" ] || exit 1
			while IFS=" " read -r digest path; do
				case "$path" in
					www/*|docs/*|mervlan.asp|changelog.txt) [ "$entry" = install.sh ] || continue ;;
				esac
				parent=${path%/*}
				while [ "$parent" != "$path" ]; do
					[ ! -L "$MERV_BASE/$parent" ] && [ -d "$MERV_BASE/$parent" ] || exit 1
					path_parent=${parent%/*}
					[ "$path_parent" != "$parent" ] || break
					parent=$path_parent
				done
				[ "$(hash_file "$MERV_BASE/$path")" = "$digest" ] || exit 1
			done <"$MERV_M3_RT_DIR/code"
			MERV_M3_RT_CHILD_PID=$pid
			export MERV_M3_RT_CHILD_PID MERV_M3_RT_CHILD_START
			exec /bin/sh "$MERV_BASE/$entry" "$arg"
		' m3-target-launch "$entry" "$arg" </dev/null &
	pid=$!
	if start=$(merv_identity_proc_start "$pid") &&
	   merv_update_combined_owner_valid "$UPDATE_RUN_ID" && update_m3_repair_barriers_valid; then
		(umask 077; set -C
		 printf '%s\n' "$pid" "$start" "$entry" "$arg" "$hash" "$probe" \
			"$UPDATE_M3_RUNTIME_CODE" "$UPDATE_M3_RUNTIME_BOOT" "$UPDATE_M3_ACTIVATION_JOURNAL" "$quiesce" "$UPDATE_M3_ACTIVATION_BINDING" \
			"$UPDATE_MAINTENANCE_LOCK" "$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" \
			"$UPDATE_M3_REPAIR_ACTION_PID" "$UPDATE_RC3_ACTION_BARRIER_START" "$UPDATE_RC3_ACTION_BARRIER_NONCE" \
			"$UPDATE_RC3_MANAGER_BARRIER_NONCE" "$UPDATE_M3_RUNTIME_HEAL" "$UPDATE_M3_BOOT_CONTROLLER_HASH" \
			>"$dir/grant.new" &&
		 mv -f "$dir/grant.new" "$grant") || grant_rc=$?
	else
		grant_rc=1
	fi
	wait "$pid" || wait_rc=$?
	# Only the installer EXIT handler can report a settled failure (76).
	# An ordinary failure status may hide an interrupted nested worker.
	case "$grant_rc:$entry:$wait_rc" in
		0:*:0|0:install.sh:76) _m3_runtime_workers=settled ;;
		0:*) return "$wait_rc" ;;
		*:1)
			if update_path_absent_authoritative "$grant"; then
				_m3_runtime_workers=$previous
			fi ;;
		*:0) ;;
		*) return "$wait_rc" ;;
	esac
	[ "$grant_rc" = 0 ] || return "$grant_rc"
	[ "$wait_rc" = 0 ] || return "$wait_rc"
	update_m3_runtime_authority
}

update_m3_runtime_mac_valid() {
	[ "$(update_m3_mac_identity "$MERV_MAC_DB_ACTIVE")" = "$UPDATE_M3_RUNTIME_MAC" ] &&
	[ "$(update_m3_mac_identity "$MERV_MAC_DB_JFFS")" = "$UPDATE_M3_RUNTIME_MAC" ]
}

update_m3_runtime_restore_mac() {
	local db current temp src=$BACKUP_DIR/tmp/mac_shield.db
	update_m3_teardown_mac_saved_valid || return 1
	for db in "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS"; do
		update_m3_runtime_authority && current=$(update_m3_mac_identity "$db") || return 1
		[ "$current" = "$UPDATE_M3_RUNTIME_MAC" ] && continue
		if [ "$UPDATE_M3_RUNTIME_MAC" = absent ]; then
			rm -f "$db" || return 1
		else
			merv_owner_lock_path_chain_safe "${db%/*}" && mkdir -p "${db%/*}" &&
			temp=$(update_m3_private_candidate file "${db%/*}/.mervlan-target-mac") || return 1
			if ! { cp -p "$src" "$temp" && [ "$(update_m3_sha256 "$temp")" = "$UPDATE_M3_RUNTIME_MAC" ] &&
				update_m3_runtime_authority && mv -f "$temp" "$db"; }; then
				rm -f "$temp"
				return 1
			fi
		fi
	done
	sync && update_m3_runtime_mac_valid
}

# Reuse the read side of R3B projection and hook verification in a clean
# shell. Extract definitions from the pinned cached executable, never from
# its output or from an unverified installed library.
update_m3_runtime_verify() {
	local dir=$_update_private_dir/target-runtime cached="$MERVLAN_BACKUP_DIR/recover.sh"
	update_m3_runtime_authority && update_m3_runtime_code_valid && update_m3_runtime_mac_valid &&
	update_m3_publication_recovery_ready &&
	[ "$(update_m3_sha256 "$dir/hardware.identity")" = "$UPDATE_M3_RUNTIME_HARDWARE" ] || return 1
	env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERV_BASE="$MERV_BASE" MERV_STATE_ROOT="$MERV_STATE_ROOT" \
		MERV_MAC_DB_ACTIVE="$MERV_MAC_DB_ACTIVE" MERV_MAC_DB_JFFS="$MERV_MAC_DB_JFFS" \
		/bin/sh -s "$dir" "$cached" "$UPDATE_M3_RUNTIME_BOOT" "$0" <<'M3_TARGET_VERIFY' || return 1
_rr_work=$1 _rr_enabled=$3 _rr_tree=$MERV_BASE _rr_live=$MERV_BASE
_rr_fail() { printf '[MerVLAN Update] Target runtime verification failed: %s\n' "$1" >&2; exit 1; }
_rr_authority() { return 1; } # Disallow all publication paths in this reader.
sed -n '/^_rr_file_equal() {$/,/^_rr_hold_clear() {$/ { /^_rr_hold_clear() {$/!p; };
	/^_rr_hook() {$/,/^}$/p' "$2" >"$_rr_work/readback.sh" &&
. "$_rr_work/readback.sh" || _rr_fail 'Recovery verifier'
for lib in var_settings log_settings lib_owner_lock lib_json lib_radio lib_ssh lib_mervqt lib_ssid_filter lib_br0_guard mac_shield_snapshot; do
	. "$MERV_BASE/settings/$lib.sh" || _rr_fail "$lib"
done
. "$MERV_BASE/templates/mervlan_templates.sh" &&
. /usr/sbin/helper.sh || _rr_fail 'templates or Merlin helpers'
sed -n '/^install_path_present() {$/,/^}$/p;
	/^install_path_chain_safe() {$/,/^}$/p;
	/^install_external_webui_root_validate() {$/,/^}$/p' "$MERV_BASE/install.sh" >"$_rr_work/webroot.sh" &&
. "$_rr_work/webroot.sh" || _rr_fail 'public root verifier'
_rr_menu_generated=/tmp/menuTree.js
_rr_menu_effective=/www/require/modules/menuTree.js
# Run only the pure catalog generator against scratch output. Reinstall
# already ran the hardware probe and published the live catalog.
sed -n '/^merv_generate_public_hardware_profiles() {$/,/^}$/p' "$MERV_BASE/functions/hw_probe.sh" >"$_rr_work/catalog.sh" &&
/bin/sh -c 'MERV_BASE=$1 PUBLIC_SETTINGS_DIR=$2; . "$2/catalog.sh" && merv_generate_public_hardware_profiles' \
	m3-target-catalog "$MERV_BASE" "$_rr_work" || _rr_fail catalog
{
	IFS= read -r raw && IFS= read -r model
} <"$_rr_work/hardware.identity" || _rr_fail hardware
printf '%s\n' "$raw" "$model" | cmp -s - "$_rr_work/hardware.identity" || _rr_fail hardware
[ -n "$model" ] && [ -n "$raw" ] && [ "$(nvram get productid)" = "$raw" ] &&
[ ! -L "$SETTINGS_FILE" ] && [ -f "$SETTINGS_FILE" ] &&
[ "$(json_get_flag MODEL '' "$SETTINGS_FILE")" = "$model" ] &&
[ "$(json_get_flag PRODUCTID '' "$SETTINGS_FILE")" = "$model" ] &&
[ "$(json_get_section_value General BOOT_ENABLED "$SETTINGS_FILE")" = "$_rr_enabled" ] &&
[ "$(json_get_flag IS_NODE '' "$SETTINGS_FILE")" = 0 ] &&
[ ! -e "$MERV_BASE/.is_node" ] && [ ! -L "$MERV_BASE/.is_node" ] || _rr_fail 'hardware identity, boot setting or MAIN role'
_rr_public_projection || _rr_fail 'public projection'
_rr_hook "$TEMPLATE_SERVICES_ADDON" "$SERVICES_START" 1 &&
_rr_hook "$TEMPLATE_SERVICE_EVENT" "$SERVICE_EVENT_WRAPPER" 1 &&
_rr_hook "$TEMPLATE_SERVICES" "$SERVICES_START" "$_rr_enabled" || _rr_fail hooks
_rr_cru=$(merv_cmd cru) && _rr_cron=$("$_rr_cru" l) || _rr_fail cron
printf '%s\n' "$_rr_cron" | awk -v enabled="$_rr_enabled" -v path="$_rr_live/functions/heal_event.sh" '
	/mervlan_health/ || index($0, path " cron") {
		seen++
		if ($1=="*/5" && $2=="*" && $3=="*" && $4=="*" && $5=="*" && $6==path &&
		    $7=="cron" && $8=="#mervlan_health#" && NF==8) exact++
	}
	END { exit !(enabled==1 ? seen==1 && exact==1 : seen==0) }
' || _rr_fail cron
# The controller digest was verified by runtime authority before this spawn.
sed -n '/^_merv_combined_inventory() {$/,/^}$/p;
	/^_merv_combined_parent_jumps() {$/,/^}$/p;
	/^_merv_combined_chain_absent() {$/,/^}$/p' "$4" >"$_rr_work/inventory.sh" &&
. "$_rr_work/inventory.sh" || _rr_fail 'inventory verifier'
_rr_pairs=$(merv_qt_expected_iface_vid_list) || _rr_fail 'managed interface mapping'
_rr_dump=$(_merv_combined_inventory) || _rr_fail 'rule inventory'
if [ -n "$_rr_pairs" ] || ! _merv_combined_chain_absent "$_rr_dump" "$MERV_QT_CHAIN"; then
  _merv_combined_parent_jumps "$_rr_dump" "$MERV_QT_CHAIN" || _rr_fail 'quarantine chain evidence'
  merv_qt_verify_exact "$_rr_dump" || _rr_fail 'quarantine rule identity'
fi
if [ "$_rr_enabled" = 1 ]; then
  _merv_combined_parent_jumps "$_rr_dump" "$MERV_MAC_CHAIN" || _rr_fail 'MAC Shield chain evidence'
  merv_mac_shield_verify_exact "$_rr_dump" || _rr_fail 'MAC Shield rule identity'
else
  _merv_combined_chain_absent "$_rr_dump" "$MERV_MAC_CHAIN" || _rr_fail 'MAC Shield chain evidence'
fi
M3_TARGET_VERIFY
	update_m3_runtime_authority
}

update_m3_runtime_target_once() {
	local dir=$_update_private_dir/target-runtime inventory="$TMP_BASE/m3-target-proof/inventory" action=disable
	[ "$MERV_BASE" = /jffs/addons/mervlan ] &&
	[ "$UPDATE_MAINTENANCE_LOCK" = "$LOCKDIR/mervlan_maintenance.lock" ] &&
	[ "$MERV_MAC_DB_JFFS" = "$MERV_BASE/tmp/mac_shield.db" ] &&
	[ "$MERV_MAC_DB_ACTIVE" != "$MERV_MAC_DB_JFFS" ] &&
	[ ! -L "$SETTINGS_FILE" ] && [ "$(json_get_flag IS_NODE '' "$SETTINGS_FILE")" = 0 ] &&
	update_path_absent_authoritative "$MERV_BASE/.is_node" &&
	update_m3_teardown_mac_saved_valid &&
	cmp -s "$UPDATE_ORIGINAL_DIR/settings/settings.json" "$TMP_BASE/m3-backup-original-check/original/settings/settings.json" &&
	UPDATE_M3_RUNTIME_MAC=$(update_m3_mac_identity "$BACKUP_DIR/tmp/mac_shield.db") &&
	UPDATE_M3_RUNTIME_TRUST=$(update_m3_target_trust_identity) &&
	UPDATE_M3_RUNTIME_QUIESCE=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") &&
	UPDATE_M3_RUNTIME_BOOT=$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json") &&
	[ "$UPDATE_M3_RUNTIME_BOOT" = "$PRE_BOOT_ENABLED" ] &&
	[ "$UPDATE_M3_RUNTIME_BOOT" = "$(json_get_section_value General BOOT_ENABLED "$MERV_BASE/settings/settings.json")" ] || return 1
	case "$UPDATE_M3_RUNTIME_BOOT" in 1) action=enable ;; 0) ;; *) return 1 ;; esac
	[ "$(update_m3_sha256 "$inventory")" = "$UPDATE_M3_ACTIVATION_INVENTORY" ] &&
	(umask 077; set -C
	 mkdir "$dir" &&
	 cat "/proc/$$/cmdline" >"$dir/controller.argv" &&
	 LC_ALL=C awk '
		$1 ~ /^\.\/(functions|settings|templates)\/.*[.]sh$/ ||
		$1 ~ /^\.\/(www|docs)\// ||
		$1 ~ /^\.\/(install\.sh|uninstall\.sh|mervlan\.asp|changelog\.txt)$/ {
			if ($2 ~ /^-/ && NF==3) { sub(/^\.\//, "", $1); print $3, $1 }
		}' "$inventory" >"$dir/code") &&
	update_m3_target_state_valid "$MERV_BASE/settings/lib_update_state.sh" &&
	UPDATE_M3_RUNTIME_CODE=$(update_m3_sha256 "$dir/code") &&
	update_m3_activation_ready &&
	IFS= read -r UPDATE_M3_RUNTIME_BOOT_ID </proc/sys/kernel/random/boot_id &&
	printf '%s\n' "$UPDATE_M3_RUNTIME_BOOT_ID" |
		LC_ALL=C grep -Eq '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' || return 1
	readonly UPDATE_M3_RUNTIME_MAC UPDATE_M3_RUNTIME_TRUST UPDATE_M3_RUNTIME_QUIESCE \
		UPDATE_M3_RUNTIME_BOOT UPDATE_M3_RUNTIME_CODE UPDATE_M3_RUNTIME_BOOT_ID

	# Record the boot before admitting any target mutator. A failed publish
	# can leave a visible fence that still needs a flush and exact readback.
	merv_owner_v2_matches "$LOCKDIR/vlan_event.lock" "$$" "$MERV_UPDATE_OWNER_START" "$UPDATE_M3_RUNTIME_HEAL" /proc &&
	update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" || return 1
	_m3_runtime_fence=publishing
	update_m3_runtime_fence_publish || return $?
	_m3_runtime_fence=published
	update_m3_runtime_child uninstall.sh reinstall &&
	update_m3_runtime_child install.sh reinstall &&
	UPDATE_M3_RUNTIME_HARDWARE=$(update_m3_sha256 "$dir/hardware.identity") &&
	update_m3_runtime_restore_mac &&
	update_m3_runtime_child functions/mervlan_boot.sh setupenable &&
	update_m3_runtime_child functions/mervlan_boot.sh "$action" &&
	sync && update_m3_runtime_verify || return $?
	readonly UPDATE_M3_RUNTIME_HARDWARE
}

# Return 1 for restored, 2 for incomplete Recovery, and 3 for deferred
# Recovery. A restored original is still a failed Update.
update_m3_runtime_fail() {
	local status=$1 fence journal _m3_live_rollback=
	case "${_m3_runtime_workers:-uncertain}:$heal_clear" in
		none:1|settled:1) ;;
		*)
			error -c cli,vlan "Update failed (status $status). Worker quiescence is unconfirmed. Recovery is deferred until manual reboot."
			return 3 ;;
	esac
	if merv_update_combined_owner_valid "$UPDATE_RUN_ID" &&
	   [ "$UPDATE_MAINTENANCE_LOCK" = "$LOCKDIR/mervlan_maintenance.lock" ] &&
	   [ "$(update_m3_sha256 "$0")" = "$UPDATE_M3_BOOT_CONTROLLER_HASH" ] &&
	   update_m3_rollback_authority finalize &&
	   journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	   [ "$journal" = "$UPDATE_M3_ACTIVATION_JOURNAL" ] &&
	   fence=$(update_m3_runtime_fence_identity) &&
	   { case "$fence:$_m3_runtime_fence:$_m3_runtime_workers" in
		   absent:none:none|absent:publishing:none) true ;;
		   absent:*) false ;;
		   *:publishing:none|*:published:none|*:published:settled)
			   sync && [ "$(update_m3_runtime_fence_identity)" = "$fence" ] ;;
		   *) false ;;
	     esac; } &&
	   update_path_absent_authoritative "$LOCKDIR/vlan_event.lock"; then
		# One execution-local handoff. Never export this value or reuse it
		# after original Recovery starts, even if Recovery is interrupted.
		_m3_live_rollback="$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE|$UPDATE_RUN_ID|$journal|$fence"
		_m3_runtime_workers=uncertain
		if update_m3_rollback_original finalize; then
			error -c cli,vlan "Update failed (status $status). Original MerVLAN was restored."
			return 1
		fi
	fi
	error -c cli,vlan "Update failed (status $status). Original Recovery is incomplete."
	return 2
}

update_m3_runtime_target() {
	[ "${UPDATE_M3_RUNTIME_ATTEMPTED:-0}" = 0 ] || return 2
	UPDATE_M3_RUNTIME_ATTEMPTED=1
	readonly UPDATE_M3_RUNTIME_ATTEMPTED
	UPDATE_M3_RUNTIME_COMPLETE=
	update_mark_recovery_required
	local rc=1 lock="$LOCKDIR/vlan_event.lock" UPDATE_M3_RUNTIME_HEAL heal_clear=0
	local _m3_runtime_workers=none _m3_runtime_fence=none
	if [ "$UPDATE_M3_ACTIVATION_COMPLETE" = 1 ] && update_m3_activation_authority &&
	   merv_owner_lock_acquire "$lock" 0 0 vlan_event; then
		UPDATE_M3_RUNTIME_HEAL=$MERV_LOCK_NONCE
		rc=0
		update_m3_runtime_target_once || rc=$?
		if merv_owner_lock_release "$lock" "$UPDATE_M3_RUNTIME_HEAL" &&
		   update_path_absent_authoritative "$lock"; then
			heal_clear=1
		fi
	elif update_path_absent_authoritative "$lock"; then
		heal_clear=1
	fi
	if [ "$rc" = 0 ]; then
		[ "$heal_clear" = 1 ] && update_m3_activation_authority || rc=$?
	fi
	if [ "$rc" != 0 ]; then
		update_m3_runtime_fail "$rc"
		return $?
	fi
	UPDATE_M3_RUNTIME_COMPLETE="$UPDATE_M3_ACTIVATION_BINDING|$UPDATE_M3_ACTIVATION_JOURNAL|$UPDATE_M3_RUNTIME_CODE|$UPDATE_M3_RUNTIME_HARDWARE|$UPDATE_M3_RUNTIME_BOOT"
}

update_m3_target_runtime_ready() {
	[ -n "${UPDATE_M3_RUNTIME_COMPLETE:-}" ] || return 1
	# Heal remains fenced by the maintenance journal and owner after the
	# runtime lock is released. Verify the current handoff, not the projection
	# already verified under that lock.
	if [ "$UPDATE_M3_RUNTIME_COMPLETE" = "$UPDATE_M3_ACTIVATION_BINDING|$UPDATE_M3_ACTIVATION_JOURNAL|$UPDATE_M3_RUNTIME_CODE|$UPDATE_M3_RUNTIME_HARDWARE|$UPDATE_M3_RUNTIME_BOOT" ] &&
	   update_m3_activation_installed_valid &&
	   update_m3_runtime_fence_matches &&
	   [ "$(update_m3_target_trust_identity)" = "$UPDATE_M3_RUNTIME_TRUST" ] &&
	   [ "$(update_m3_sha256 "$_update_private_dir/target-runtime/hardware.identity")" = "$UPDATE_M3_RUNTIME_HARDWARE" ] &&
	   update_m3_runtime_mac_valid && update_m3_activation_authority; then
		return 0
	fi
	UPDATE_M3_RUNTIME_COMPLETE=
	return 1
}
# END M3 TARGET RUNTIME

# BEGIN M3 TARGET FINALIZATION
# Only the canonical Update process can publish the target commit.
# The cached reader must survive both sides of the rename.
update_m3_finalize_target() {
	local root=$MERVLAN_BACKUP_DIR journal LIB_UPDATE_STATE_LOADED
	[ "$UPDATE_M3_RUNTIME_ATTEMPTED" = 1 ] &&
	[ -n "${UPDATE_M3_RUNTIME_COMPLETE:-}" ] || return 2
	update_mark_recovery_required
	! update_pool_state_unresolved || return 2
	if ! { update_m3_target_runtime_ready &&
	       update_path_absent_authoritative "$LOCKDIR/vlan_event.lock" &&
	       update_m3_publication_recovery_ready &&
	       update_m3_recovery_upgrade target-state &&
	       update_m3_recovery_upgrade target-maint &&
	       update_m3_target_state_valid "$root/update_state.sh" &&
	       LIB_UPDATE_STATE_LOADED= &&
	       . "$root/update_state.sh" &&
	       update_m3_activation_authority "$UPDATE_M3_RUNTIME_QUIESCE" &&
	       merv_update_combined_transition target-committed "$UPDATE_RUN_ID" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
		       "$UPDATE_BACKUP_ID" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256"; }; then
		# A failed flush or readback can leave a visible commit. Only the
		# exact unchanged activation journal permits automatic rollback.
		UPDATE_M3_RUNTIME_COMPLETE=
		if [ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$UPDATE_M3_ACTIVATION_JOURNAL" ]; then
			local _m3_runtime_workers=settled _m3_runtime_fence=published heal_clear=1
			update_m3_runtime_fail 1
			return $?
		fi
		error -c cli,vlan "Target commit could not be confirmed. Retain transaction evidence and inspect the journal before retrying."
		return 2
	fi
	UPDATE_M3_RUNTIME_COMPLETE=
	if ! { journal=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") &&
	       update_m3_recovery_target_valid "$root/recover.sh" &&
	       (
		       MERVLAN_RECOVERY_SOURCE_ONLY=1
		       MERVLAN_RECOVERY_ACTIVE_ROOT=$MERV_BASE
		       MERVLAN_RECOVERY_BACKUP_ROOT=$root
		       MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
		       unset MERVLAN_RECOVERY_UPDATE_STATE_HELPER
		       . "$root/recover.sh" && recovery_retire_target live "$journal"
	       ); }; then
		error -c cli,vlan "Target committed. Transaction retirement is incomplete."
		return 2
	fi
	# Retirement proves durable absence. Keep the owner, barriers and RAM
	# workspace until its authenticated Sync child has completed.
	UPDATE_M3_TARGET_RETIRED=1 UPDATE_RECOVERY_REQUIRED=0 UPDATE_PRESERVE_TMP=0 UPDATE_QUIESCE_ACTIVE=0
}
# END M3 TARGET FINALIZATION

# BEGIN M3 ORIGINAL ROLLBACK
update_m3_rollback_authority() {
	update_m3_boot_controller_valid && update_m3_context_valid &&
	merv_update_owner_context_valid && update_m3_repair_barriers_valid &&
	[ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] || return 1
	update_m3_publication_classify
	case "$UPDATE_M3_PUBLICATION_STATE:${MERV_UPDATE_JOURNAL_ACTIVATION:-}:${1:-files}" in
		prepared:0:*|publication-possible:0:*|repair-verified:0:*|recovery-required:0:*)
			[ "${UPDATE_ACTIVATION_STARTED:-1}" = 0 ] ;;
		activation-started:1:finalize|recovery-required:1:finalize) return 0 ;;
		*) return 1 ;;
	esac
}

# The controller retains its maintenance owner and both barriers
# even when publication or teardown has fenced further Update work.
update_m3_rollback_original() {
	local mode=${1:-files}
	update_mark_recovery_required
	(
		update_m3_publication_parent_valid &&
		[ "$MERV_MAC_DB_JFFS" = "$MERV_BASE/tmp/mac_shield.db" ] || exit 1
		case "$mode" in
			finalize)
				update_m3_boot_controller_valid && merv_update_owner_context_valid &&
				merv_owner_lock_path_chain_safe "$MERVLAN_BACKUP_DIR" &&
				update_m3_recovery_target_valid "$MERVLAN_BACKUP_DIR/recover.sh" &&
				[ "$(LC_ALL=C ls -ld "$MERVLAN_BACKUP_DIR/recover.sh" | cut -c1-10)" = -rwx------ ] || exit 1 ;;
			*)
				update_m3_rollback_authority && update_m3_publication_recovery_ready || exit 1 ;;
		esac
		MERVLAN_RECOVERY_SOURCE_ONLY=1
		MERVLAN_RECOVERY_ACTIVE_ROOT=$MERV_BASE
		MERVLAN_RECOVERY_BACKUP_ROOT=$MERVLAN_BACKUP_DIR
		MERVLAN_RECOVERY_STATE_ROOT=$MERV_STATE_ROOT
		MERVLAN_RECOVERY_TMP_ROOT="$TMP_BASE/m3-restore"
		unset MERVLAN_RECOVERY_STATE_HELPER MERVLAN_RECOVERY_UPDATE_STATE_HELPER
		. "$MERVLAN_RECOVERY_BACKUP_ROOT/recover.sh" || exit 1
		recovery_combined_restore live "$MERV_MAC_DB_ACTIVE" "$mode"
	)
}
# END M3 ORIGINAL ROLLBACK

update_m3_note_original_restored() {
	UPDATE_M3_ORIGINAL_RESTORED=1 UPDATE_RECOVERY_REQUIRED=0 UPDATE_PRESERVE_TMP=0 UPDATE_QUIESCE_ACTIVE=0
}

update_m3_abort_forward() {
	# After verified Repair and before target runtime, Recovery can still
	# reconcile teardown or a partial activation from the genuine original.
	error -c cli,vlan "Combined Update failed before target runtime during $1"
	if update_m3_rollback_authority finalize && update_m3_rollback_original finalize; then
		update_m3_note_original_restored
		error -c cli,vlan "Original MerVLAN was restored and its Recovery transaction retired"
	else
		update_mark_recovery_required
	fi
	return 1
}

# The existing Sync child owns both pools and their cancellation. Foreground
# execution keeps this controller's owner live through child EXIT cleanup.
update_m3_run_fleet() {
	local rc=0 nodes
	[ -n "${UPDATE_M3_NODES:-}" ] || return 0
	UPDATE_M3_FLEET=partial
	if ! { [ "$UPDATE_M3_TARGET_RETIRED" = 1 ] &&
	       update_m3_repair_barriers_valid &&
	       update_path_absent_authoritative "$MERV_UPDATE_JOURNAL" &&
	       update_path_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" &&
	       update_path_absent_authoritative "$MERV_STATE_ROOT/target-runtime.started" &&
	       update_m3_runtime_code_valid && update_m3_runtime_mac_valid &&
	       [ -x "$SYNC_SCRIPT" ] &&
	       nodes=$(merv_node_list "$SETTINGS_FILE") && [ "$nodes" = "$UPDATE_M3_NODES" ] &&
	       merv_action_lock_export_child_context; }; then
		warn -c cli,vlan "Configured Nodes were not synchronized: post-commit fleet admission failed"
		return 0
	fi
	info -c cli,vlan "Synchronizing configured Nodes with staged per-Node activation"
	UPDATE_M3_FLEET=active
	env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin MERV_BASE="$MERV_BASE" \
		MERV_UPDATE_OWNER=1 MERV_MAINTENANCE_SYNC=1 MERV_MAINTENANCE_DELEGATION_KIND=update \
		MERV_UPDATE_OWNER_PID="$$" MERV_UPDATE_OWNER_START="$MERV_UPDATE_OWNER_START" \
		MERV_UPDATE_OWNER_NONCE="$MERV_UPDATE_OWNER_NONCE" \
		MERV_ACTION_LOCK_PARENT_HELD=1 MERV_ACTION_LOCK_PARENT_PID="$MERV_ACTION_LOCK_PARENT_PID" \
		MERV_ACTION_LOCK_PARENT_START="$MERV_ACTION_LOCK_PARENT_START" \
		MERV_ACTION_LOCK_PARENT_NONCE="$MERV_ACTION_LOCK_PARENT_NONCE" \
		MERV_COMBINED_SYNC_MANAGER_NONCE="$UPDATE_RC3_MANAGER_BARRIER_NONCE" \
		MERV_COMBINED_SYNC_MAC="$UPDATE_M3_RUNTIME_MAC" \
		/bin/sh "$SYNC_SCRIPT" </dev/null || rc=$?
	if ! update_path_absent_authoritative "$LOCKDIR/sync_nodes.lock"; then
		rc=10
	fi
	case "$rc" in
		0) UPDATE_M3_FLEET=ok ;;
		1|75)
			UPDATE_M3_FLEET=partial
			warn -c cli,vlan "Configured Node synchronization or MAC Shield distribution completed with failures. Review the named Sync Nodes warnings."
			;;
		*) UPDATE_M3_FLEET=unconfirmed; return 1 ;;
	esac
}

update_m3_run_combined() {
	local status=0 nodes
	update_m3_admit_local_settings
	nodes=$(merv_node_list "$SETTINGS_FILE") && [ "$nodes" = "$UPDATE_M3_NODES" ] ||
		fail_update preflight "The configured Node set changed during admission"
	update_m3_acquire_selected_source || fail_update acquiring "Could not acquire the selected archive"
	if ! update_m3_prepare_prepublication; then
		case "$UPDATE_M3_PREPARATION_STEP" in
			"source verification"|"target-tree validation"|"private dependency preparation"|"DHCP Hold verification"|"original snapshot preparation")
				UPDATE_M3_RETIRABLE_PREPARATION_FAILURE=1 ;;
		esac
		fail_update "$UPDATE_M3_PREPARATION_STEP" "Could not prepare the combined Update."
	fi
	update_m3_repair_input_prepare || fail_update repair_input "Could not prepare the authenticated Repair input"
	update_cleanup_tree "$TMP_BASE/m3-source-check" || :
	update_cleanup_tree "$TMP_BASE/m3-live-original-check" || :
	update_m3_repair_delegate "$_update_repair_mode" || fail_update repair_verify "Delegated Repair verification failed"
	update_m3_record_publication_boundary prepared || fail_update prepared "Could not confirm the prepared boundary"
	update_m3_record_publication_boundary publication-possible ||
		fail_update publication_intent "Could not confirm Repair publication intent"
	update_m3_publish_repair "$_update_repair_mode" || fail_update repair_publish "Repair publication could not be verified"

	update_m3_teardown_original || {
		if [ "$?" = 1 ]; then
			update_m3_abort_forward teardown
		else
			error -c cli,vlan "Original teardown worker completion is unconfirmed. Reboot manually before the dedicated combined Recovery procedure. Inspect the retained state with $MERVLAN_BACKUP_DIR/recover.sh update-status."
		fi
		return 1
	}
	update_m3_build_target_tree || { update_m3_abort_forward 'target assembly'; return 1; }
	update_m3_activate_target || { update_m3_abort_forward activation; return 1; }
	update_cleanup_tree "$STAGE_DIR" || :
	update_cleanup_tree "$TMP_BASE/updated_tree" || :

	# Runtime and finalization already own any automatic rollback attempt.
	# A retired target is outside the original rollback policy.
	update_m3_runtime_target || status=$?
	if [ "$status" = 0 ]; then
		update_m3_finalize_target || status=$?
	fi
	case "$status:$UPDATE_M3_TARGET_RETIRED" in
		1:0) update_m3_note_original_restored ;;
		0:1) update_m3_run_fleet || status=$? ;;
		*:1) ;;
		*) update_mark_recovery_required ;;
	esac
	return "$status"
}

if [ "$UPDATE_RC3_REPAIR_MODE" = "1" ]; then
	GITHUB_REF="$UPDATE_RC3_REPAIR_REF"
	GITHUB_URL=""
	info -c cli,vlan "Using pinned Repair candidate source ref: $GITHUB_REF"
elif [ "$UPDATE_SOURCE" = "remote" ]; then
	# Resolve curl only for remote source acquisition. Local archive mode must
	# remain usable on router images with no curl binary at all.
	CURL_BIN="$(find_curl)" || \
		fail_update curl "curl not found (tried PATH and /usr/sbin/curl); cannot update MerVLAN."

	case "$CHANNEL" in
		""|main) GITHUB_REF="refs/heads/main" ;;
		dev) GITHUB_REF="refs/heads/dev" ;;
		refs/*) GITHUB_REF="$CHANNEL" ;;
		*) GITHUB_REF="refs/heads/$CHANNEL" ;;
	esac
	GITHUB_URL="https://codeload.github.com/r80xcore/mervlan/tar.gz/$GITHUB_REF"
	info -c cli,vlan "Using Git ref: $GITHUB_REF"
else
	GITHUB_REF="local"
	GITHUB_URL=""
	info -c cli,vlan "Using local update archive source"
fi

# ========================================================================== #
# BASIC VALIDATION (update mode)                                             #
# ========================================================================== #

if [ ! -d "$MERV_BASE" ]; then
	fail_update cli "MerVLAN base directory missing at $MERV_BASE"
fi
if ! update_reconcile_stale_stages; then
	UPDATE_PRESERVE_JFFS="1"
	fail_update recovery "Active MerVLAN files are incomplete. Staged recovery trees were preserved; use $MERVLAN_BACKUP_DIR/recover.sh before updating."
fi

update_check_jffs_health || fail_update jffs_health "JFFS health/read-write check failed; Update was stopped before mutation"

if ! update_prior_tmp_workspaces_clear; then
	fail_update recovery "Prior Update temporary workspace at $UPDATE_PRIOR_TMP_PATH (size_kb=$UPDATE_PRIOR_TMP_SIZE) remains; inspect it before retrying"
fi

# Updates temporarily hold the download, extracted source, stage, and updated
# tree in RAM. Check temporary filesystem headroom before creating this run's
# workspace or downloading anything.
UPDATE_CURRENT_KB=$(update_path_size_kb "$MERV_BASE")
update_require_space_kb "$TMP_DIR" "$((UPDATE_CURRENT_KB * 3))" "temporary update workspace"
mkdir -p "$TMP_DIR" 2>/dev/null || \
	fail_update workspace "Failed to prepare temporary Update root at $TMP_DIR"
if ! ( umask 077; mkdir "$TMP_BASE" ) 2>/dev/null; then
	UPDATE_PRESERVE_TMP="1"
	fail_update workspace "Could not exclusively allocate Update workspace at $TMP_BASE; any existing path was preserved"
fi
if [ "$_update_private_handoff" = 1 ]; then
	UPDATE_PRESERVE_TMP=0
	mkdir "$BACKUP_DIR" 2>/dev/null || fail_update workspace "Failed to prepare the backup workspace"
	UPDATE_M3_LIFECYCLE_STARTED=1
else
	mkdir "$STAGE_DIR" "$BACKUP_DIR" 2>/dev/null || \
		fail_update workspace "Failed to prepare stage and backup directories under $TMP_BASE"
fi
update_record_phase workspace || fail_update journal "Could not persist the workspace Update journal"

# Freeze new MerVLAN mutations before the long download/extraction window. The
# existing guards remain owned by their current worker until it finishes; the
# explicit idle wait below prevents Update from tearing down a live critical
# section or letting a new heal/manager run start midway through extraction.
if ! merv_update_quiesce_begin "$UPDATE_RUN_ID"; then
	fail_update quiescing "Could not publish the Update maintenance-quiesce marker"
fi
UPDATE_QUIESCE_ACTIVE="1"
update_record_phase quiescing || fail_update journal "Could not persist the quiescing Update journal"
if ! update_wait_for_runtime_idle; then
	fail_update quiescing "Active MerVLAN runtime work did not reach a safe idle state"
fi
update_record_phase quiesced || fail_update journal "Could not persist the quiesced Update journal"

if [ "$_update_private_handoff" = 1 ]; then
	update_m3_run_combined
	exit $?
fi

if [ "$UPDATE_RC3_REPAIR_MODE" = "1" ]; then
	update_run_rc3_repair_candidate
	exit $?
fi

# ========================================================================== #
# CAPTURE CURRENT VERSION (BEFORE UPDATE)                                    #
# ========================================================================== #

OLD_VERSION=""
if [ -f "$MERV_BASE/changelog.txt" ]; then
	OLD_VERSION=$(sed -n '1{/^[[:space:]]*$/d;p;q}' "$MERV_BASE/changelog.txt" 2>/dev/null)
fi

# ========================================================================== #
# CAPTURE ORIGINAL BOOT STATE (BEFORE TEARDOWN)                              #
# ========================================================================== #
if [ -f "$MERV_BASE/settings/settings.json" ]; then
	if merv_has json_get_section_value; then
		PRE_BOOT_ENABLED="$(json_get_section_value "General" "BOOT_ENABLED" "$MERV_BASE/settings/settings.json" 2>/dev/null)"
	elif merv_has json_get_flag; then
		PRE_BOOT_ENABLED="$(json_get_flag "BOOT_ENABLED" "0" "$MERV_BASE/settings/settings.json" 2>/dev/null)"
	elif grep -q '"BOOT_ENABLED"[[:space:]]*:[[:space:]]*"1"' "$MERV_BASE/settings/settings.json" 2>/dev/null; then
		PRE_BOOT_ENABLED="1"
	fi
fi
[ "$PRE_BOOT_ENABLED" = "1" ] || PRE_BOOT_ENABLED="0"
update_record_phase preflight || fail_update journal "Could not persist the preflight Update journal"

# ========================================================================== #
# NODE/SSH HELPERS                                                           #
# ========================================================================== #

list_configured_nodes() {
	[ -f "$SETTINGS_FILE" ] || return 1
	merv_node_list
}

has_configured_nodes() {
	nodes=$(list_configured_nodes)
	[ -n "$nodes" ]
}

backup_remote_node_dbs() {
    nodes=$(list_configured_nodes)
    if [ -z "$nodes" ]; then
        return 0
    fi
    if ! ssh_keys_effectively_installed; then
        return 0
    fi

    mkdir -p "$NODE_DB_STAGE" 2>/dev/null || {
        warn -c cli,vlan "Could not create node db staging dir; skipping MAC shield backup for nodes"
        return 1
    }

    while read -r node_id node_ip; do
        [ -n "$node_ip" ] || continue
        local_file="$NODE_DB_STAGE/node${node_id}.db"

        if merv_ssh_exec "$node_id" "$node_ip" \
            "cat /tmp/mervlan_tmp/mac_shield.db 2>/dev/null || cat /jffs/addons/mervlan/tmp/mac_shield.db 2>/dev/null" \
            > "$local_file" 2>/dev/null && [ -s "$local_file" ]
        then
            info -c cli,vlan "MAC shield db backed up from NODE${node_id} ($node_ip)"
        else
            if ! update_cleanup_files "$local_file"; then
                UPDATE_PRESERVE_TMP="1"
                warn -c cli,vlan "MAC shield db backup failed and its local partial file could not be removed"
            fi
            warn -c cli,vlan "MAC shield db not found or unreachable on NODE${node_id} ($node_ip); skipping"
        fi
    done <<EOF
$nodes
EOF

    return 0
}

restore_remote_node_dbs() {
    nodes=$(list_configured_nodes)
    if [ -z "$nodes" ]; then
        if ! update_cleanup_tree "$NODE_DB_STAGE"; then UPDATE_PRESERVE_TMP="1"; return 1; fi
        return 0
    fi
    if ! ssh_keys_effectively_installed; then
        if ! update_cleanup_tree "$NODE_DB_STAGE"; then UPDATE_PRESERVE_TMP="1"; return 1; fi
        return 0
    fi

    while read -r node_id node_ip; do
        [ -n "$node_ip" ] || continue
        local_file="$NODE_DB_STAGE/node${node_id}.db"

        [ -s "$local_file" ] || continue

        if merv_ssh_exec "$node_id" "$node_ip" "mkdir -p /jffs/addons/mervlan/tmp" >/dev/null 2>&1 &&
           merv_ssh_stream_file "$node_id" "$node_ip" "$local_file" "/jffs/addons/mervlan/tmp/mac_shield.db" 2>/dev/null
        then
            info -c cli,vlan "MAC shield db restored to NODE${node_id} ($node_ip)"
        else
            warn -c cli,vlan "MAC shield db restore failed for NODE${node_id} ($node_ip); node will rebuild on next cron tick"
        fi
    done <<EOF
$nodes
EOF

    if ! update_cleanup_tree "$NODE_DB_STAGE"; then UPDATE_PRESERVE_TMP="1"; return 1; fi
    return 0
}

# ========================================================================== #
# MAIN MAC DB RESTORE (POST-UPDATE)                                         #
# ========================================================================== #

# restore_main_mac_db_after_update
# Copy the preserved MAC shield DB back into the active and JFFS locations.
# Returns 0 if the active DB was restored successfully (caller may push to nodes),
# 1 if it was not (JFFS may still have succeeded, but push should not run).
restore_main_mac_db_after_update() {
    _msrc="$BACKUP_DIR/tmp/mac_shield.db"
    if [ ! -f "$_msrc" ]; then
        [ "${MAC_DB_BACKUP_PRESENT:-0}" = "1" ] && \
            warn -c cli,vlan "MERV_MAC: preserved db missing during restore"
        return 1
    fi

    _mcount=$(awk 'NF==4' "$_msrc" 2>/dev/null | wc -l | tr -d ' ')
    _mactive_ok=0
    _mjffs_ok=0

    if ! mkdir -p "$(dirname "$MERV_MAC_DB_ACTIVE")" 2>/dev/null; then
        warn -c cli,vlan "MERV_MAC: could not prepare the active db directory"
        _mactive_ok=0
    fi
    if [ "$_mactive_ok" = "0" ] && cp -p "$_msrc" "$MERV_MAC_DB_ACTIVE" 2>/dev/null; then
        _mactive_ok=1
    else
        warn -c cli,vlan "MERV_MAC: active db restore failed"
    fi

    if ! mkdir -p "$(dirname "$MERV_MAC_DB_JFFS")" 2>/dev/null; then
        warn -c cli,vlan "MERV_MAC: could not prepare the JFFS db directory"
        _mjffs_ok=0
    fi
    if [ "$_mjffs_ok" = "0" ] && cp -p "$_msrc" "$MERV_MAC_DB_JFFS" 2>/dev/null; then
        _mjffs_ok=1
    else
        warn -c cli,vlan "MERV_MAC: JFFS checkpoint restore failed"
    fi

    if [ "$_mactive_ok" = "1" ] || [ "$_mjffs_ok" = "1" ]; then
        info -c cli,vlan "MERV_MAC: restored pre-update db (${_mcount:-0} entries, active=${_mactive_ok} jffs=${_mjffs_ok})"
    else
        warn -c cli,vlan "MERV_MAC: db restore failed for both active and JFFS locations"
        return 1
    fi

    [ "$_mactive_ok" = "1" ] && return 0 || return 1
}

# ========================================================================== #
# BACKUP ORIGINAL FILES                                                      #
# ========================================================================== #

info -c cli,vlan "Backing up user configuration files"
for rel_path in $BACKUP_LIST; do
	src="$MERV_BASE/$rel_path"
	if [ -f "$src" ]; then
		dest="$BACKUP_DIR/$rel_path"
		mkdir -p "$(dirname "$dest")" 2>/dev/null || \
			fail_update backup_user_files "Failed to create backup directory for $rel_path"
		cp -p "$src" "$dest" 2>/dev/null || \
			fail_update backup_user_files "Failed to back up $rel_path"
	fi
done

# ========================================================================== #

update_record_phase downloading || fail_update journal "Could not persist the downloading Update journal"
if [ "$UPDATE_SOURCE" = "local" ]; then
	info -c cli,vlan "Acquiring MerVLAN archive from local file"
	acquire_local_update_archive "$UPDATE_LOCAL_ARCHIVE" "$ARCHIVE" || \
		fail_update downloading "Could not safely acquire the local update archive"
else
	info -c cli,vlan "Downloading latest MerVLAN snapshot using: $CURL_BIN"
	download_update_archive "$GITHUB_URL" "$ARCHIVE" || \
		fail_update downloading "Download failed after 5 attempts"
fi

# Never extract a locally supplied (or remotely acquired) archive until its
# complete member list, single root, and BusyBox link representation are safe.
if ! validate_update_archive_members "$ARCHIVE"; then
	fail_update extracting "Archive failed pre-extraction path or link validation"
fi

# The archive is the first large RAM allocation. The original check above is
# only a conservative baseline; refresh it with the actual compressed size and
# reserve room for the current tree plus the expanded/staged copy before tar
# starts writing into /tmp.
UPDATE_ARCHIVE_KB=$(update_path_size_kb "$ARCHIVE")
case "$UPDATE_ARCHIVE_KB" in ''|0) fail_update downloading "Downloaded archive size could not be measured" ;; esac
update_require_space_kb "$TMP_DIR" "$((UPDATE_CURRENT_KB * 2))" "archive and extraction workspace"

info -c cli,vlan "Extracting archive into staging area"
update_record_phase extracting || fail_update journal "Could not persist the extracting Update journal"
if [ "${UPDATE_ARCHIVE_RAW_READY:-0}" = "1" ]; then
	info -c cli,vlan "tar gzip support unavailable; using checked gzip-to-RAM fallback"
	UPDATE_RAW_ARCHIVE_KB=$(update_path_size_kb "$RAW_ARCHIVE")
	case "$UPDATE_RAW_ARCHIVE_KB" in ''|0) fail_update extracting "Decompressed archive size could not be measured" ;; esac
	update_require_space_kb "$TMP_DIR" "$((UPDATE_CURRENT_KB * 2))" "checked gzip extraction workspace"
	tar -xf "$RAW_ARCHIVE" -C "$TMP_BASE" || fail_update extracting "Failed to extract decompressed archive"
	update_cleanup_files "$RAW_ARCHIVE" || fail_update extracting "Could not remove the checked gzip fallback archive"
else
	tar -xzf "$ARCHIVE" -C "$TMP_BASE" || fail_update extracting "Failed to extract archive"
fi

topdir="$TMP_BASE/$UPDATE_ARCHIVE_TOPDIR"
[ -d "$topdir" ] || fail_update extracting "Archive root did not extract as one directory"


# Publish the human-readable update banner once both versions are known. The
# installed UI version is the source of truth for the current version; the
# staged changelog is the source of truth for the selected target ref.
UPDATE_FROM_VERSION=$(update_html_version "$MERV_BASE/www/index.html" 2>/dev/null) || UPDATE_FROM_VERSION="unknown"
UPDATE_TO_VERSION=$(update_changelog_version "$topdir/changelog.txt" 2>/dev/null) || UPDATE_TO_VERSION="unknown"
UPDATE_CHANNEL_LABEL=$(update_channel_label)
info -c cli,vlan "#################################################"
info -c cli,vlan "MerVLAN is updating! Please do not turn off the router/node(s) during the update."
info -c cli,vlan "Updating from $UPDATE_FROM_VERSION to $UPDATE_TO_VERSION from $UPDATE_CHANNEL_LABEL"
info -c cli,vlan "#################################################"

	update_filter_source_tree "$topdir" || \
		fail_update extracting "Could not filter developer-only files from the update payload"
	info -c cli,vlan "Update payload filtered: dev-tools=${UPDATE_PAYLOAD_DEV_TOOLS:-0}"
	UPDATE_EXTRACTED_KB=$(update_path_size_kb "$topdir")
update_require_space_kb "$TMP_DIR" "$UPDATE_EXTRACTED_KB" "temporary update staging"
cp -a "$topdir"/. "$STAGE_DIR"/ 2>/dev/null || \
	fail_update extracting "Failed to copy extracted files into staging"
if ! update_cleanup_tree "$topdir"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update extracting "Validated archive source could not be removed from RAM staging"
fi
UPDATE_STAGE_KB=$(update_path_size_kb "$STAGE_DIR")
case "$UPDATE_STAGE_KB" in ''|0) fail_update extracting "Staged tree size could not be measured" ;; esac
update_require_space_kb "$TMP_DIR" "$UPDATE_CURRENT_KB" "validated stage and rollback workspace"

# ========================================================================== #
# VALIDATE STAGED CONTENT                                                    #
# ========================================================================== #

info -c cli,vlan "Validating staged files"
update_stage_core_valid "$STAGE_DIR" || \
	fail_update validating "Validation failed; downloaded archive is missing core MerVLAN files. Include validation and file warnings when reporting this issue."

for optional in $OPTIONAL_STAGE_FILES; do
	if [ ! -f "$STAGE_DIR/$optional" ]; then
		warn -c cli,vlan "Optional staged file missing: $optional This may be expected if the update has removed this file/files, but if not, it could indicate an incomplete download or archive structure change. Include this info when reporting potential issues."
	fi
done

for d in $OPTIONAL_STAGE_DIRS; do
	if [ ! -d "$STAGE_DIR/$d" ]; then
		warn -c cli,vlan "Optional staged directory missing: $d/ This may be expected if the update has removed this directory/directories, but if not, it could indicate an incomplete download or archive structure change. Include this info when reporting potential issues."
	fi
done

info -c cli,vlan "Staged content validated successfully"
update_record_phase staged || fail_update journal "Could not persist the staged Update journal"

# Complete and validate the durable pre-update archive before hooks are disabled
# or the active installation is touched. Build its source in RAM and apply the
# same payload filter as the incoming tree first. Developer archives, evidence,
# and other non-runtime files are not needed to recover the addon and must not
# make a first cleanup update fail its JFFS check.
if ! update_cleanup_tree "$UPDATE_BACKUP_SOURCE_DIR" ||
   ! cp -pR "$MERV_BASE" "$UPDATE_BACKUP_SOURCE_DIR" 2>/dev/null ||
   ! update_filter_source_tree "$UPDATE_BACKUP_SOURCE_DIR"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update backing_up "Could not prepare the filtered pre-update rollback source"
fi
UPDATE_BACKUP_SOURCE_KB=$(update_path_size_kb "$UPDATE_BACKUP_SOURCE_DIR")
info -c cli,vlan "Pre-update rollback payload filtered to ${UPDATE_BACKUP_SOURCE_KB} KB"
update_require_space_kb "$MERVLAN_BACKUP_DIR" "$UPDATE_BACKUP_SOURCE_KB" "persistent backup" "$UPDATE_JFFS_RESERVE_KB"
UPDATE_BACKUP_ARCHIVE_OK=0
if ! create_durable_preupdate_backup "$UPDATE_BACKUP_SOURCE_DIR"; then
	if ! update_cleanup_files "${UPDATE_BACKUP_PARTIAL:-}" "${UPDATE_BACKUP_META_PARTIAL:-}"; then UPDATE_PRESERVE_TMP="1"; fi
	fail_update backing_up "Failed to create and validate the durable pre-update backup"
fi

update_record_phase durable-backup || fail_update journal "Could not persist the durable-backup Update journal"

# Keep the filtered rollback copy in RAM. It is intentionally temporary and is
# not a substitute for the durable archive above.
update_require_space_kb "$TMP_DIR" "$UPDATE_BACKUP_SOURCE_KB" "temporary rollback"
if ! update_cleanup_tree "$UPDATE_ORIGINAL_DIR"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update preparing_rollback "Could not remove the previous temporary rollback copy"
fi
if ! mv "$UPDATE_BACKUP_SOURCE_DIR" "$UPDATE_ORIGINAL_DIR" 2>/dev/null || \
	[ ! -f "$UPDATE_ORIGINAL_DIR/settings/settings.json" ]; then
	if ! update_cleanup_tree "$UPDATE_ORIGINAL_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
	fail_update preparing_rollback "Failed to create and validate the temporary rollback copy"
fi
UPDATE_ORIGINAL_KB=$(update_path_size_kb "$UPDATE_ORIGINAL_DIR")
case "$UPDATE_ORIGINAL_KB" in ''|0) fail_update preparing_rollback "Temporary rollback size could not be measured" ;; esac
update_require_space_kb "$TMP_DIR" "$UPDATE_STAGE_KB" "updated-tree copy workspace"
BACKUP_READY="1"
update_record_phase backup || fail_update journal "Could not persist the backup Update journal"

# Preserve main MAC DB before teardown destroys it (setupdisable removes the DB)
if ! backup_main_mac_db_for_update; then
	fail_update backing_up "Could not prepare the pre-update MAC Shield preservation area"
fi

# Temporarily quiesce runtime behavior, then remove old-version injections so
# target templates can be installed cleanly after the swap.
if [ -x "$BOOT_SCRIPT" ]; then
	TEARDOWN_DONE="1"
	info -c cli,vlan "Disabling MerVLAN hooks on main router before swap"

	# Stop active manager/cron behavior on the main router only. Nodes remain on
	# their working installation until their replacement has been transferred.
	if ! update_main_teardown_action disable env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT"; then
		fail_update teardown "Could not disable MerVLAN hooks before update activation"
	fi
	# Remove the main service/addon injections without a second implicit node
	# sweep; nodedisable below owns node template teardown explicitly.
	if ! update_main_teardown_action setupdisable env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT"; then
		fail_update teardown "Could not remove MerVLAN hooks before update activation"
	fi
	_update_dhcp_status_rc=0
	update_main_teardown_dhcp || _update_dhcp_status_rc=$?
	case "$_update_dhcp_status_rc" in
		1) fail_update teardown "DHCP Hold state could not be verified after hook teardown" ;;
		2) fail_update teardown "DHCP Hold ownership remained active after runtime quiesce" ;;
		3) fail_update teardown "Could not reconcile DHCP Hold after runtime quiesce" ;;
		4) fail_update teardown "DHCP Hold rules remained active after runtime quiesce" ;;
	esac
	update_record_phase quiesced-guards-released || fail_update journal "Could not persist the released-guard Update journal"

	info -c cli,vlan "Configured nodes remain active until staged replacement begins"
else
	warn -c cli,vlan "mervlan_boot.sh not executable; skipping pre-update teardown"
fi

# ========================================================================== #
# REPLACE INSTALLATION                                                       #
# ========================================================================== #

MERVLAN_UPDATED_TREE_DIR="$TMP_BASE/updated_tree"

info -c cli,vlan "Building updated tree at $MERVLAN_UPDATED_TREE_DIR"
if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update building_tree "Could not remove the previous temporary updated tree"
fi

UPDATE_STAGE_KB=$(update_path_size_kb "$STAGE_DIR")
update_require_space_kb "$TMP_DIR" "$UPDATE_STAGE_KB" "temporary updated-tree staging"
mkdir -p "$MERVLAN_UPDATED_TREE_DIR" 2>/dev/null || \
	fail_update building_tree "Failed to create temporary install directory"

if ! cp -a "$STAGE_DIR"/. "$MERVLAN_UPDATED_TREE_DIR"/ 2>/dev/null; then
	if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
	fail_update building_tree "Failed to copy staged files into $MERVLAN_UPDATED_TREE_DIR"
fi
UPDATE_UPDATED_KB=$(update_path_size_kb "$MERVLAN_UPDATED_TREE_DIR")
case "$UPDATE_UPDATED_KB" in ''|0) fail_update building_tree "Updated tree size could not be measured" ;; esac
if ! update_cleanup_tree "$STAGE_DIR"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update building_tree "Validated staging copy could not be removed from RAM"
fi

# CHMOD: normalize script permissions in new tree
info -c cli,vlan "Normalizing script permissions in new tree"
update_normalize_script_permissions "$MERVLAN_UPDATED_TREE_DIR" || \
	fail_update permissions "Could not normalize script permissions in updated tree"


# ========================================================================== #
# RESTORE USER DATA                                                          #
# ========================================================================== #

info -c cli,vlan "Restoring preserved files"
for rel_path in $BACKUP_LIST; do
	backup_file="$BACKUP_DIR/$rel_path"
	target="$MERVLAN_UPDATED_TREE_DIR/$rel_path"
	if [ -f "$backup_file" ]; then
		if [ "$rel_path" = "settings/settings.json" ]; then
			info -c cli,vlan "Merging settings.json (preserve user keys, keep new defaults, skip Hardware)"
			if ! merge_settings_json "$backup_file" "$target"; then
				if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
				fail_update restoring_user_data "Failed to merge settings.json"
			fi
			continue
		fi
		if ! mkdir -p "$(dirname "$target")" 2>/dev/null; then
			if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
			fail_update restoring_user_data "Failed to recreate directory for $rel_path"
		fi
		if ! cp -p "$backup_file" "$target" 2>/dev/null; then
			if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
			fail_update restoring_user_data "Failed to restore $rel_path"
		fi
		if [ -n "$SSH_KEY_RELATIVE" ] && [ "$rel_path" = "$SSH_KEY_RELATIVE" ]; then
			if ! chmod 600 "$target" 2>/dev/null; then
				fail_update restoring_user_data "Could not secure the restored SSH private key"
			fi
		elif [ -n "$SSH_PUBKEY_RELATIVE" ] && [ "$rel_path" = "$SSH_PUBKEY_RELATIVE" ]; then
			if ! chmod 644 "$target" 2>/dev/null; then
				fail_update restoring_user_data "Could not secure the restored SSH public key"
			fi
		fi
	fi
done

# The downloaded tree may change node endpoints or MAC identity. Revalidate
# the complete target settings before creating the activation stage or swapping
# the live installation, so a bad update cannot leave the router ahead of its
# node trust state.
if ! merv_ssh_preflight_settings_file "$MERVLAN_UPDATED_TREE_DIR/settings/settings.json"; then
	if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then UPDATE_PRESERVE_TMP="1"; fi
	fail_update ssh_trust "Update blocked: target settings failed complete SSH trust preflight"
fi

info -c cli,vlan "Preparing validated JFFS activation stage"
mkdir -p "$MERVLAN_BACKUP_DIR" 2>/dev/null || \
	fail_update preparing_activation "Failed to prepare $MERVLAN_BACKUP_DIR"
update_require_space_kb "$MERVLAN_BACKUP_DIR" "$UPDATE_STAGE_KB" "temporary JFFS activation stage" "$UPDATE_JFFS_RESERVE_KB"
if ! update_remove_jffs_stage "$UPDATE_JFFS_STAGE" || ! update_remove_jffs_stage "$UPDATE_JFFS_OLD"; then
	UPDATE_PRESERVE_JFFS="1"
	fail_update preparing_activation "Could not clear the exact previous JFFS activation paths"
fi
if ! cp -pR "$MERVLAN_UPDATED_TREE_DIR" "$UPDATE_JFFS_STAGE" 2>/dev/null || \
   [ ! -f "$UPDATE_JFFS_STAGE/settings/settings.json" ] || \
   [ ! -x "$UPDATE_JFFS_STAGE/install.sh" ] || \
   [ ! -x "$UPDATE_JFFS_STAGE/functions/mervlan_boot.sh" ]; then
	if ! update_remove_jffs_stage "$UPDATE_JFFS_STAGE"; then UPDATE_PRESERVE_JFFS="1"; fi
	fail_update preparing_activation "Failed to create a complete activation stage at $UPDATE_JFFS_STAGE"
fi
if ! update_cleanup_tree "$MERVLAN_UPDATED_TREE_DIR"; then
	UPDATE_PRESERVE_TMP="1"
	fail_update preparing_activation "Validated JFFS stage was created, but its source tree could not be removed"
fi

info -c cli,vlan "Swapping active installation with same-filesystem renames"
if ! mv "$MERV_BASE" "$UPDATE_JFFS_OLD" 2>/dev/null; then
	fail_update swapping_installation "Failed to preserve the active installation at $UPDATE_JFFS_OLD"
fi
DESTRUCTIVE_TOUCHED="1"
UPDATE_ACTIVATION_STARTED="1"
update_record_phase activation-started || fail_update journal "Could not persist the activation-started Update journal"
if ! mv "$UPDATE_JFFS_STAGE" "$MERV_BASE" 2>/dev/null; then
	fail_update swapping_installation "Failed to activate the validated installation stage"
fi
update_record_phase activated || fail_update journal "Could not persist the activated Update journal"

# ========================================================================== #
# OPTIONAL POST-UPDATE TASKS                                                 #
# ========================================================================== #

refresh_public_install() {
	local uninstall_script="$MERV_BASE/uninstall.sh"
	local install_script="$MERV_BASE/install.sh"

	info -c cli,vlan "Reprovisioning public/runtime installation with log preservation"

	if [ ! -x "$uninstall_script" ]; then
		warn -c cli,vlan "Skipping public refresh: $uninstall_script not executable"
		return 1
	fi
	if [ ! -x "$install_script" ]; then
		warn -c cli,vlan "Skipping public refresh: $install_script not executable"
		return 1
	fi

	if ! run_update_step "public uninstall" env MERV_UPDATE_OWNER=1 sh "$uninstall_script" reinstall; then
		warn -c cli,vlan "Public uninstall failed; install may be stale"
		return 1
	fi

	if ! run_update_step "public install" env MERV_UPDATE_OWNER=1 sh "$install_script" reinstall; then
		warn -c cli,vlan "Public install refresh failed"
		return 1
	fi

	info -c cli,vlan "Public install refreshed"
	return 0
}

runtime_report_matches() {
	_runtime_report="$1"
	_runtime_role="$2"
	_runtime_expected_cron=absent
	[ "$PRE_BOOT_ENABLED" = "1" ] && _runtime_expected_cron=present

	case "$_runtime_report" in REPORT\ *) ;; *) return 1 ;; esac
	case " $_runtime_report " in *" boot=$PRE_BOOT_ENABLED "*) ;; *) return 1 ;; esac
	case " $_runtime_report " in *" event=active "*) ;; *) return 1 ;; esac
	case " $_runtime_report " in *" cron=$_runtime_expected_cron "*) ;; *) return 1 ;; esac

	case "$_runtime_role" in
		main)
			case " $_runtime_report " in *" addon=active "*) ;; *) return 1 ;; esac
			case " $_runtime_report " in *" is_node=no "*) return 0 ;; *) return 1 ;; esac
			;;
		node)
			case " $_runtime_report " in *" addon=node-on "*) ;; *) return 1 ;; esac
			case " $_runtime_report " in *" is_node=yes "*) return 0 ;; *) return 1 ;; esac
			;;
		*) return 1 ;;
	esac
}

verify_updated_runtime_state() {
	_verify_scope="${1:-all}"
	_verify_action=disable
	[ "$PRE_BOOT_ENABLED" = "1" ] && _verify_action=enable

	_verify_main_report=""
	if ! _verify_main_report=$(sh "$BOOT_SCRIPT" report 2>/dev/null); then
		warn -c cli,vlan "Main runtime report command failed during update verification"
	fi
	if ! runtime_report_matches "$_verify_main_report" main; then
		warn -c cli,vlan "Main runtime verification mismatch; retrying target-version hook reconciliation"
		if ! run_update_step "runtime verification setupenable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" setupenable; then
			warn -c cli,vlan "Main target-version hook reconciliation setup failed"
		fi
		if ! run_update_step "runtime verification boot state" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" "$_verify_action"; then
			warn -c cli,vlan "Main target-version boot-state reconciliation failed"
		fi
		_verify_main_report=""
		if ! _verify_main_report=$(sh "$BOOT_SCRIPT" report 2>/dev/null); then
			warn -c cli,vlan "Main runtime retry report command failed"
		fi
	fi
	if ! runtime_report_matches "$_verify_main_report" main; then
		error -c cli,vlan "Main runtime verification failed after retry: ${_verify_main_report:-no report}"
		return 1
	fi
	info -c cli,vlan "Verified main runtime: configured-node baseline active, BOOT_ENABLED=$PRE_BOOT_ENABLED"
	[ "$_verify_scope" = "main" ] && return 0

	_verify_nodes=""
	if ! _verify_nodes=$(list_configured_nodes 2>/dev/null); then
		error -c cli,vlan "Could not read the configured-node set during update verification"
		return 1
	fi
	[ -n "$_verify_nodes" ] || return 0
	if ! ssh_keys_effectively_installed; then
		warn -c cli,vlan "Node runtime verification skipped because SSH keys are unavailable"
		UPDATE_PARTIAL=1
		return 0
	fi

	while read -r _verify_node_id _verify_node_ip; do
		[ -n "$_verify_node_ip" ] || continue
		_verify_remote="cd '$MERV_BASE/functions' && MERV_NODE_CONTEXT=1 sh ./mervlan_boot.sh report"
		_verify_node_report=""
		if ! _verify_node_report=$(merv_ssh_exec "$_verify_node_id" "$_verify_node_ip" "$_verify_remote" 2>/dev/null); then
			warn -c cli,vlan "NODE${_verify_node_id} ($_verify_node_ip) runtime report command failed"
		fi
		if ! runtime_report_matches "$_verify_node_report" node; then
			warn -c cli,vlan "NODE${_verify_node_id} ($_verify_node_ip) runtime mismatch; retrying target-version node reconciliation"
			_verify_remote="cd '$MERV_BASE/functions' && MERV_NODE_CONTEXT=1 sh ./mervlan_boot.sh nodeenable --local && MERV_NODE_CONTEXT=1 sh ./mervlan_boot.sh '$_verify_action' && MERV_NODE_CONTEXT=1 sh ./mervlan_boot.sh report"
			_verify_node_report=""
			if ! _verify_node_report=$(merv_ssh_exec "$_verify_node_id" "$_verify_node_ip" "$_verify_remote" 2>/dev/null); then
				warn -c cli,vlan "NODE${_verify_node_id} ($_verify_node_ip) retry report command failed"
			fi
		fi
		if runtime_report_matches "$_verify_node_report" node; then
			info -c cli,vlan "Verified NODE${_verify_node_id} ($_verify_node_ip): baseline active, BOOT_ENABLED=$PRE_BOOT_ENABLED"
		else
			warn -c cli,vlan "NODE${_verify_node_id} ($_verify_node_ip) runtime verification failed after retry: ${_verify_node_report:-no report}"
			UPDATE_PARTIAL=1
		fi
	done <<EOF
$_verify_nodes
EOF
	return 0
}


# Optionally refresh hardware profile on the upgraded installation
if [ -x "$HW_PROBE" ]; then
	info -c cli,vlan "Refreshing hardware profile via hw_probe.sh"
	if ! run_update_step "hardware probe" env MERV_UPDATE_OWNER=1 sh "$HW_PROBE"; then
		warn -c cli,vlan "hw_probe.sh reported errors; hardware profile may be stale"
		UPDATE_PARTIAL=1
	fi
else
	warn -c cli,vlan "hw_probe.sh not executable; skipping hardware probe refresh"
fi

# Ensure the public install view reflects the refreshed files before re-adding hooks
refresh_public_install || \
	fail_update refreshing_public "Target files were activated, but comprehensive public/runtime reprovisioning failed"
update_record_phase public-refresh || fail_update journal "Could not persist the public-refresh Update journal"

# Restore the main MAC DB: refresh_public_install runs uninstall.sh which can
# remove the DB. Restore it now so enable/nodeenable see the correct state.
# Capture return value: 0 = active DB restored (safe to push), 1 = active failed.
MAC_DB_RESTORE_OK=0
if [ "$MAC_DB_BACKUP_PRESENT" = "1" ]; then
    restore_main_mac_db_after_update && MAC_DB_RESTORE_OK=1 || MAC_DB_RESTORE_OK=0
fi

# Reapply target-version service/addon templates, establish every configured
# node baseline, then explicitly enforce BOOT_ENABLED in either direction.
if [ -x "$BOOT_SCRIPT" ]; then
	info -c cli,vlan "Re-applying MerVLAN hooks on the main router"

	# Main setup remains local until the target has been fully verified. Nodes
	# continue running their previous working tree during this phase.
	if ! run_update_step "main setupenable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" setupenable; then
		warn -c cli,vlan "mervlan_boot.sh setupenable returned non-zero (continuing)"
		UPDATE_PARTIAL=1
	fi
	# PRE_BOOT_ENABLED is the authoritative pre-maintenance setting.  Always run
	# one target-version action so changed templates are refreshed or confirmed
	# absent instead of relying on pre-swap teardown side effects.
	if [ "$PRE_BOOT_ENABLED" = "1" ]; then
		info -c cli,vlan "PRE_BOOT_ENABLED=1; enabling MerVLAN boot on main router"
		if ! run_update_step "main enable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" enable; then
			warn -c cli,vlan "mervlan_boot.sh enable returned non-zero (continuing)"
			UPDATE_PARTIAL=1
		fi
	else
		info -c cli,vlan "PRE_BOOT_ENABLED=0; enforcing disabled boot state with target templates"
		if ! run_update_step "main disable" env MERV_UPDATE_OWNER=1 MERV_SKIP_NODE_SYNC=1 sh "$BOOT_SCRIPT" disable; then
			warn -c cli,vlan "mervlan_boot.sh disable returned non-zero (continuing)"
			UPDATE_PARTIAL=1
		fi
	fi
else
	warn -c cli,vlan "mervlan_boot.sh not executable; skipping post-update hook setup"
	fail_update hooks "Target mervlan_boot.sh is unavailable; runtime reconciliation cannot continue"
fi

# Prove the main router is healthy before replacing a single node file.
verify_updated_runtime_state main || \
	fail_update reconciliation "Target runtime state could not be verified on the main router before node synchronization"
update_record_phase main-verified || fail_update journal "Could not persist the main-verified Update journal"

# Roll nodes forward one at a time. sync_nodes.sh validates a complete remote
# stage, swaps it, verifies nodeenable/report, and restores the old node tree on
# failure. An offline node remains on its previous working installation.
if ssh_keys_effectively_installed && has_configured_nodes; then
	UPDATE_NODES_TOUCHED="1"
	update_record_phase node-sync || fail_update journal "Could not persist the node-sync Update journal"
	if [ -x "$SYNC_SCRIPT" ]; then
		info -c cli,vlan "Synchronizing nodes with staged per-node activation"
		if ! run_update_step "post-update node synchronization" env MERV_UPDATE_OWNER=1 MERV_MAINTENANCE_SYNC=1 sh "$SYNC_SCRIPT"; then
			warn -c cli,vlan "One or more nodes retained their previous installation"
			UPDATE_PARTIAL=1
		fi
	else
		warn -c cli,vlan "sync_nodes.sh not executable; skipping node sync"
		UPDATE_PARTIAL=1
	fi
	_node_boot_action=disable
	[ "$PRE_BOOT_ENABLED" = "1" ] && _node_boot_action=enable
	if ! run_update_step "post-update node boot state" env MERV_UPDATE_OWNER=1 sh "$BOOT_SCRIPT" "$_node_boot_action"; then
		warn -c cli,vlan "Could not apply the saved boot state to every configured node"
		UPDATE_PARTIAL=1
	fi
else
	info -c cli,vlan "Node sync skipped (no nodes configured or SSH keys absent)"
fi

# Push the restored main MAC DB to all configured nodes so the cluster's
# shield state is consistent after the update.
# Only push when active DB restore succeeded: merv_mac_push_db_to_nodes reads
# MERV_MAC_DB_ACTIVE, so a failed active restore would push the wrong content.
if [ "$MAC_DB_BACKUP_PRESENT" = "1" ] && [ "$MAC_DB_RESTORE_OK" = "1" ] && \
   ssh_keys_effectively_installed && has_configured_nodes; then

	[ -n "${LIB_MERVQT_LOADED:-}" ] || . "$MERV_BASE/settings/lib_mervqt.sh" 2>/dev/null || \
		{ warn -c cli,vlan "MERV_MAC: failed to load lib_mervqt.sh; restored db not pushed to nodes"; UPDATE_PARTIAL=1; }

	[ -n "${LIB_MAC_SHIELD_SNAPSHOT_LOADED:-}" ] || . "$MERV_BASE/settings/mac_shield_snapshot.sh" 2>/dev/null || \
		{ warn -c cli,vlan "MERV_MAC: failed to load mac_shield_snapshot.sh; restored db not pushed to nodes"; UPDATE_PARTIAL=1; }

	_push_nodes="$(list_configured_nodes 2>/dev/null)"

	if [ -z "$_push_nodes" ]; then
		warn -c cli,vlan "MERV_MAC: restored db not pushed; no configured nodes returned by list_configured_nodes"
		UPDATE_PARTIAL=1
	elif ! type merv_mac_push_db_to_nodes >/dev/null 2>&1; then
		warn -c cli,vlan "MERV_MAC: restored db not pushed; merv_mac_push_db_to_nodes unavailable"
		UPDATE_PARTIAL=1
	else
		MERV_MAC_LAST_PUSH_TOTAL=0
		MERV_MAC_LAST_PUSH_OK=0
		MERV_MAC_LAST_PUSH_FAILED=0
		merv_mac_push_db_to_nodes "$_push_nodes"
		info -c cli,vlan "MERV_MAC: restored db pushed to nodes ${MERV_MAC_LAST_PUSH_OK:-0}/${MERV_MAC_LAST_PUSH_TOTAL:-0}"
		[ "${MERV_MAC_LAST_PUSH_FAILED:-0}" = "0" ] || UPDATE_PARTIAL=1
	fi
fi

# Verify actual target state after every setup/node/boot action.  The main unit
# is essential and triggers rollback on a persistent mismatch; named node
# failures remain a truthful partial success so one offline AP does not discard
# an otherwise valid update.
verify_updated_runtime_state || \
	fail_update reconciliation "Target runtime state could not be verified on the main router"

# ========================================================================== #
# COMPRESS BACKUP AND PRUNE OLD ARCHIVES                                     #
# ========================================================================== #

# The durable backup was completed and validated before teardown. Confirm it is
# still present before publishing Undo Update.
if [ "$UPDATE_BACKUP_ARCHIVE_OK" != "1" ] || [ ! -f "$UPDATE_BACKUP_FINAL" ] || [ ! -f "$UPDATE_BACKUP_FINAL.meta" ]; then
	warn -c cli,vlan "Durable pre-update backup is no longer complete"
	UPDATE_BACKUP_ARCHIVE_OK=0
	UPDATE_PARTIAL=1
fi

# Keep only the 3 newest compressed backups
if [ -d "$MERVLAN_BACKUP_DIR" ]; then
	set -- "$MERVLAN_BACKUP_DIR"/mervlan.backup.*.tar.gz
	if [ -e "$1" ]; then
		BACKUPS_LIST="$(ls "$MERVLAN_BACKUP_DIR"/mervlan.backup.*.tar.gz 2>/dev/null | sort -r)"
		count=0
		for b in $BACKUPS_LIST; do
			count=$((count + 1))
			if [ "$count" -le 3 ]; then
				continue
			fi
			info -c cli,vlan "Removing old backup: $b"
			if ! update_cleanup_files "$b" "$b.meta"; then
				warn -c cli,vlan "Could not remove old backup $b"
				UPDATE_PARTIAL=1
			fi
		done
	fi
fi

# Update backup metadata in settings.json to reflect newest 3 backups
update_backup_metadata

NEW_VERSION=""
if [ -f "$MERV_BASE/changelog.txt" ]; then
	NEW_VERSION=$(sed -n '1{/^[[:space:]]*$/d;p;q}' "$MERV_BASE/changelog.txt" 2>/dev/null)
fi

# The automatic archive already contains the exact pre-update system. Keep only
# a volatile marker for the one-click Undo Update action instead of duplicating
# that archive in RAM. The shortcut disappears when /tmp is cleared or rebooted.
if [ "$UPDATE_BACKUP_ARCHIVE_OK" = "1" ] && \
   write_update_undo_marker "$CURRENT_BACKUP_NAME.tar.gz" "$OLD_VERSION" "$NEW_VERSION"; then
	info -c cli,vlan "Undo Update is available until the router reboots"
else
	if ! update_cleanup_files "$UPDATE_UNDO_MARKER"; then
		UPDATE_PRESERVE_TMP="1"
	fi
	warn -c cli,vlan "Update completed without a temporary Undo Update shortcut"
	UPDATE_PARTIAL=1
fi

# Publish the fresh mixed automatic/manual inventory for the Restore tab when
# the installed target contains the backup manager. Older downgrade targets do
# not have this optional file and continue without GUI backup management.
if [ -f "$MERV_BASE/functions/mervlan_backup.sh" ]; then
	run_update_step "backup inventory refresh" sh "$MERV_BASE/functions/mervlan_backup.sh" inventory "update-$$" || \
		{ warn -c cli,vlan "Could not refresh backup inventory after update"; UPDATE_PARTIAL=1; }
fi

# ========================================================================== #
# FINALIZATION                                                               #
# ========================================================================== #

if [ -n "$OLD_VERSION" ] || [ -n "$NEW_VERSION" ]; then
	info -c cli,vlan "MerVLAN version summary (update):"
	[ -n "$OLD_VERSION" ] && info -c cli,vlan "  From: $OLD_VERSION"
	[ -n "$NEW_VERSION" ] && info -c cli,vlan "  To:   $NEW_VERSION"
fi

if [ -f "$MERV_BASE/changelog.txt" ]; then
	info -c cli,vlan "Changelog (current version):"
	awk '
		/^#####/ { exit }
		{ print }
	' "$MERV_BASE/changelog.txt"
fi


# Complete cleanup while the owner and journal are still active. The EXIT trap
# is deliberately held in a finalization mode so a cleanup failure retains the
# journal/stage evidence and cannot release a still-ambiguous transaction.
UPDATE_SUCCESS_FINALIZING="1"
UPDATE_ACTIVATION_STARTED="0"
_update_final_cleanup_rc=0
cleanup_tmp || _update_final_cleanup_rc=$?
if [ "$_update_final_cleanup_rc" -ne 0 ]; then
	error -c cli,vlan "Update final cleanup or maintenance-owner release failed; recovery is required"
	UPDATE_SUCCESS_FINALIZING="0"
	UPDATE_PRESERVE_TMP="1"
	UPDATE_PRESERVE_JFFS="1"
	exit 1
fi

# Do not report success while the maintenance marker is still suppressing
# normal manager/heal/boot work. A failed clear leaves the journal intact so
# the next boot enters the safe recovery path instead of running an ambiguous
# runtime state.
if ! merv_update_quiesce_clear; then
	update_record_phase finalization-failed "quiesce_marker_clear_failed" || :
	error -c cli,vlan "Update could not clear the maintenance-quiesce marker; recovery is required"
	UPDATE_SUCCESS_FINALIZING="0"
	UPDATE_PRESERVE_TMP="1"
	UPDATE_PRESERVE_JFFS="1"
	type log_maintain_all >/dev/null 2>&1 && log_maintain_all
	exit 1
fi
UPDATE_QUIESCE_ACTIVE="0"
update_record_phase completed || {
	error -c cli,vlan "Update completed, but the final lifecycle journal could not be written"
	UPDATE_SUCCESS_FINALIZING="0"
	UPDATE_PRESERVE_TMP="1"
	UPDATE_PRESERVE_JFFS="1"
	exit 1
}
if ! merv_update_journal_clear; then
	error -c cli,vlan "Update completed, but the lifecycle journal could not be cleared"
	UPDATE_SUCCESS_FINALIZING="0"
	UPDATE_PRESERVE_TMP="1"
	UPDATE_PRESERVE_JFFS="1"
	exit 1
fi

# Owner release is the last protected lifecycle mutation. No success text or
# nonessential reporting is emitted until this exact owner record is gone.
UPDATE_SUCCESS_FINALIZING="0"
if ! merv_owner_lock_release "$UPDATE_MAINTENANCE_LOCK" "$UPDATE_MAINTENANCE_LOCK_NONCE"; then
	error -c cli,vlan "Update completed, but maintenance-owner release failed; recovery is required"
	UPDATE_MAINTENANCE_LOCK_OWNED="1"
	exit 1
fi
UPDATE_MAINTENANCE_LOCK_OWNED="0"
trap - EXIT INT TERM

if [ "$UPDATE_PARTIAL" = "1" ] && [ -f "$UPDATE_UNDO_MARKER" ]; then
	warn -c cli,vlan "MerVLAN update completed successfully with warnings. Undo Update is available until the router reboots; review the named warning entries above."
elif [ "$UPDATE_PARTIAL" = "1" ]; then
	warn -c cli,vlan "MerVLAN update completed successfully with warnings. Review the named warning entries above."
elif [ -f "$UPDATE_UNDO_MARKER" ]; then
	info -c cli,vlan "MerVLAN update completed successfully. Undo Update is available until the router reboots."
else
	info -c cli,vlan "MerVLAN update completed successfully"
fi
type log_maintain_all >/dev/null 2>&1 && log_maintain_all

exit 0

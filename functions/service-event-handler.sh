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
#          - File: service-event-handler.sh || version="0.74"                  #
# ============================================================================ #
# - Purpose:    Event handler for http and service events                      #
# ============================================================================ #

# ========================================================================== #
# BASIC INITIALIZATION                                                       #
# ========================================================================== #

: "${MERV_BASE:=/jffs/addons/mervlan}"

# ========================================================================== #
# HANDLER TUNABLES (self-contained)                                          #
# ========================================================================== #
# All timing knobs for this handler live here so they can be found and tuned
# in one place. These are deliberately NOT sourced from settings/var_settings.sh:
# the handler runs in the DHCP-sensitive hot path and must stay dependency-free
# and lightweight. Each uses ${VAR:-default} so an env override still wins for
# testing.
#
#   LOCKDIR              — shared lock/stamp directory (matches var_settings.sh)
#   DEBOUNCE_SECONDS     — reject the same event re-firing within this window
#   STALE_LOCK_SECONDS   — reclaim a held .lock left behind by a crashed script.
#                          Must exceed the longest script this handler launches.
#   MERV_HEAL_EVENT_DEBOUNCE — handler-level debounce for heal storms (rc floods)
#   MERV_HEAL_DELAY      — fire-and-forget delay before launching heal_event.sh
#                          for non-wireless system events
LOCKDIR="${LOCKDIR:-/tmp/mervlan_tmp/locks}"
MERV_HEAL_EVENT_DEBOUNCE="${MERV_HEAL_EVENT_DEBOUNCE:-5}"
MERV_HEAL_DELAY="${MERV_HEAL_DELAY:-3}"

if [ -z "${LIB_ACTION_LOCK_LOADED:-}" ] && [ -f "$MERV_BASE/settings/lib_action_lock.sh" ]; then
  . "$MERV_BASE/settings/lib_action_lock.sh" 2>/dev/null || exit 1
fi
if [ -z "${LIB_ACTION_ACK_LOADED:-}" ] && [ -f "$MERV_BASE/settings/lib_action_ack.sh" ]; then
  . "$MERV_BASE/settings/lib_action_ack.sh" 2>/dev/null || exit 1
fi
if [ -z "${LIB_ACTION_PROGRESS_LOADED:-}" ] && [ -f "$MERV_BASE/settings/lib_action_progress.sh" ]; then
  . "$MERV_BASE/settings/lib_action_progress.sh" 2>/dev/null || :
fi

# ========================================================================== #
# PARAMETER EXTRACTION & VALIDATION — Parse event action from arguments      #
# ========================================================================== #

# Extract primary action name from arguments ($1 preferred, $2 fallback)
# Example: "save_vlanmgr" from first argument, or from second if first empty
RAW="$1"
SECOND="$2"

# Fallback logic: if RAW is empty but SECOND is provided, use SECOND as action
# Handles cases where first arg is empty/missing but second contains the event
if [ -z "${RAW}" ] && [ -n "${SECOND}" ]; then
  RAW="${SECOND}"
fi

# Exit early if no action was provided in any argument position
# Log the missing action for diagnostic purposes before exit
if [ -z "${RAW}" ]; then
  logger -t "VLANMgr" "handler: no action provided (args: '$1' '$2' '$3')"
  exit 0
fi

# Keep the original spelling for the isolated Developer Tools transport and
# the closed maintenance archive transport.  The normal event path
# intentionally normalizes dashes to underscores, but Developer Tools request
# IDs and archive identities must be correlated exactly in their respective
# public results.  The archive raw spelling is consumed only by the narrow
# archive-action decoder below, after the ordinary parser has accepted the
# action alphabet.
DEVTOOLS_RAW_ACTION="$RAW"
MAINTENANCE_RAW_ACTION="$RAW"

# Normalize action format: convert dashes to underscores for case matching
# Example: "save-vlanmgr" becomes "save_vlanmgr" (case statement uses underscores)
RAW_NORM="$(printf '%s' "$RAW" | tr '-' '_')"
case "$RAW_NORM" in
  ''|*[!A-Za-z0-9._-]*)
    logger -t "VLANMgr" "handler: rejected unsafe action name"
    exit 1
    ;;
esac
RAW="$RAW_NORM"

# ========================================================================== #
# EVENT PARSING — Extract TYPE and EVENT components from action string       #
# ========================================================================== #

# Parse TYPE and EVENT from RAW action using pattern: TYPE_EVENT
# Two formats supported:
#   1. ACTION already contains underscore: TYPE_EVENT (e.g., "save_vlanmgr")
#   2. ACTION is single word: use TYPE=$1, EVENT=$2 (e.g., "restart" + "$2")
# After parsing, reconstruct RAW as TYPE_EVENT for consistency
case "${RAW_NORM:-$RAW}" in
  *_*)
    # Format 1: action already contains underscore (TYPE_EVENT pattern)
    # Extract TYPE as everything before first underscore (${RAW%%_*})
    # Extract EVENT as everything after first underscore (${RAW#*_})
    TYPE="${RAW%%_*}"
    EVENT="${RAW#*_}"
    ;;
  *)
    # Format 2: single-word action, EVENT is separate argument
    # Set TYPE to the action, EVENT to second argument, reconstruct RAW
    TYPE="${RAW}"
    EVENT="${SECOND}"
    RAW="${TYPE}_${EVENT}"
    ;;
esac

# The event router consumes only this sanitized spelling.  Normalize the
# second argument as well for the legacy TYPE EVENT calling convention.
TYPE_NORM=$(printf '%s' "$TYPE" | tr 'A-Z' 'a-z' | tr '-' '_')
EVENT_NORM=$(printf '%s' "$EVENT" | tr 'A-Z' 'a-z' | tr '-' '_')
case "$TYPE_NORM" in ''|*[!A-Za-z0-9_.-]*) exit 1 ;; esac
case "$EVENT_NORM" in *[!A-Za-z0-9_.-]*) exit 1 ;; esac
TYPE="$TYPE_NORM"
EVENT="$EVENT_NORM"
RAW="${TYPE}_${EVENT}"

# Build combined normalized name for downstream heal handlers
if [ -n "$EVENT_NORM" ]; then
  COMBINED_NORM="${TYPE_NORM}_${EVENT_NORM}"
else
  COMBINED_NORM="$TYPE_NORM"
fi
COMBINED_NORM=$(printf '%s' "$COMBINED_NORM" | tr -s '_' '_' | sed 's/^_//; s/_$//')

# Log parsed event details for audit trail (helps with debugging)
logger -t "VLANMgr" "handler: RAW='${RAW}' TYPE='${TYPE}' EVENT='${EVENT}' (args: '$1' '$2' '$3')"

# ========================================================================== #
# NODE GUARD — Block MerVLAN UI/API events on nodes                          #
# ========================================================================== #

SETTINGS_FILE="/jffs/addons/mervlan/settings/settings.json"
CUSTOM_SETTINGS_FILE="/jffs/addons/custom_settings.txt"

get_action_request_token() {
  grep '^vlanmgr_action_request_token=' "$CUSTOM_SETTINGS_FILE" 2>/dev/null | \
    tail -n1 | cut -d'=' -f2- | \
    tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'
}

get_progress_request_token() {
  grep '^vlanmgr_progress_token=' "$CUSTOM_SETTINGS_FILE" 2>/dev/null | \
    tail -n1 | cut -d'=' -f2- | \
    tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-'
}

decode_hex_ascii() {
  _dha_hex="$1"
  case "$_dha_hex" in ''|*[!0-9a-f]*) return 1 ;; esac
  [ $(( ${#_dha_hex} % 2 )) -eq 0 ] || return 1
  _dha_escaped=""
  while [ -n "$_dha_hex" ]; do
    _dha_pair="${_dha_hex%${_dha_hex#??}}"
    _dha_hex="${_dha_hex#??}"
    _dha_oct=$(printf '%03o' "$((0x$_dha_pair))") || return 1
    _dha_escaped="${_dha_escaped}\\${_dha_oct}"
  done
  printf '%b' "$_dha_escaped"
}

get_verified_action_token() {
  _vat_action="$1"
  _vat_base="$2"
  _vat_hex="${_vat_action#${_vat_base}_vrt_}"
  [ "$_vat_hex" != "$_vat_action" ] || return 1
  _vat_token=$(decode_hex_ascii "$_vat_hex") || return 1
  _vat_clean=$(printf '%s' "$_vat_token" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-')
  [ -n "$_vat_token" ] && [ "$_vat_clean" = "$_vat_token" ] || return 1
  printf '%s\n' "$_vat_token"
}

get_progress_action_token() {
  _pat_action="${1:-}"
  case "$_pat_action" in
    sshtrustprobe_vlanmgr_pgt_*_nsl_*)
      _pat_tail="${_pat_action#sshtrustprobe_vlanmgr_pgt_}"
      _pat_hex="${_pat_tail%%_nsl_*}"
      ;;
    *_pgt_*) _pat_hex="${_pat_action#*_pgt_}" ;;
    *) return 1 ;;
  esac
  _pat_token=$(decode_hex_ascii "$_pat_hex") || return 1
  _pat_clean=$(printf '%s' "$_pat_token" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-')
  [ -n "$_pat_token" ] && [ "$_pat_clean" = "$_pat_token" ] || return 1
  printf '%s\n' "$_pat_token"
}

get_ssh_trust_probe_node_slots() {
  _stps_action="${1:-}"
  _stps_tail="${_stps_action#sshtrustprobe_vlanmgr_pgt_}"
  [ "$_stps_tail" != "$_stps_action" ] || return 1
  case "$_stps_tail" in
    *_nsl_*) _stps_slots="${_stps_tail#*_nsl_}" ;;
    *) return 1 ;;
  esac
  case "$_stps_slots" in
    ''|*[!0-9.]*|.*|*..*|*.) return 1 ;;
  esac
  _stps_seen=" "
  _stps_max=10
  for _stps_slot in $(printf '%s' "$_stps_slots" | tr '.' ' '); do
    case "$_stps_slot" in
      ''|0|0[0-9]*) return 1 ;;
    esac
    [ "$_stps_slot" -ge 1 ] 2>/dev/null && [ "$_stps_slot" -le "$_stps_max" ] 2>/dev/null || return 1
    case "$_stps_seen" in *" $_stps_slot "*) return 1 ;; esac
    _stps_seen="${_stps_seen}${_stps_slot} "
  done
  printf '%s\n' "$_stps_slots"
}

decode_update_ref_action() {
  _ura_encoded="${1#updateref_vlanmgr_}"
  [ "$_ura_encoded" != "$1" ] || return 1
  [ -n "$_ura_encoded" ] && [ "${#_ura_encoded}" -le 260 ] || return 1
  case "$_ura_encoded" in *[!0-9a-fokht_]* ) return 1 ;; esac
  _ura_policy=keep
  _ura_mode=off
  _ura_token=
  case "$_ura_encoded" in
    [oaf][kc]_*)
      _ura_prefix=${_ura_encoded%%_*}
      case "$_ura_prefix" in a*) _ura_mode=adaptive ;; f*) _ura_mode=full ;; esac
      case "$_ura_prefix" in *c) _ura_policy=clear ;; esac
      _ura_encoded=${_ura_encoded#*_}
      _ura_token=${_ura_encoded%%_*}
      [ "${#_ura_token}" -eq 12 ] || return 1
      case "$_ura_token" in *[!0-9a-f]*) return 1 ;; esac
      _ura_encoded=${_ura_encoded#*_}
      case "$_ura_encoded" in [ht]_*) ;; *) return 1 ;; esac ;;
  esac
  _ura_kind="${_ura_encoded%%_*}"
  _ura_hex="${_ura_encoded#*_}"
  [ "$_ura_hex" != "$_ura_encoded" ] || return 1
  case "$_ura_kind" in
    k|c)
      [ "$_ura_kind" = "c" ] && _ura_policy=clear
      _ura_encoded="$_ura_hex"
      _ura_kind="${_ura_encoded%%_*}"
      _ura_hex="${_ura_encoded#*_}"
      [ "$_ura_hex" != "$_ura_encoded" ] || return 1
      ;;
  esac
  case "$_ura_kind" in h|t) ;; *) return 1 ;; esac
  _ura_name=$(decode_hex_ascii "$_ura_hex") || return 1
  [ "${#_ura_hex}" -eq "$((2 * ${#_ura_name}))" ] || return 1
  [ "${#_ura_name}" -le 120 ] || return 1
  _ura_clean=$(printf '%s' "$_ura_name" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-')
  [ -n "$_ura_name" ] && [ "$_ura_clean" = "$_ura_name" ] || return 1
  case "$_ura_name" in *..*|*//*|/*|*/|.*|*.lock) return 1 ;; esac

  case "$_ura_kind" in
    h) _ura_ref=refs/heads/$_ura_name ;;
    t) case "$_ura_name" in v[0-9]*) _ura_ref=refs/tags/$_ura_name ;; *) return 1 ;; esac ;;
  esac
  printf '%s|%s|%s|%s\n' "$_ura_ref" "$_ura_policy" "$_ura_mode" "$_ura_token"
}

decode_maintenance_action() {
  _dma_action="$1"
  _dma_base="$2"
  _dma_payload_required="$3"
  _dma_encoded="${_dma_action#${_dma_base}_}"
  [ "$_dma_encoded" != "$_dma_action" ] || return 1
  _dma_token_hex="${_dma_encoded%%_*}"
  if [ "$_dma_encoded" = "$_dma_token_hex" ]; then
    _dma_payload_hex=""
  else
    _dma_payload_hex="${_dma_encoded#*_}"
  fi
  [ -n "$_dma_token_hex" ] && [ "${#_dma_token_hex}" -le 64 ] || return 1
  _dma_token=$(decode_hex_ascii "$_dma_token_hex") || return 1
  _dma_token_clean=$(printf '%s' "$_dma_token" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-')
  [ -n "$_dma_token" ] && [ "$_dma_token" = "$_dma_token_clean" ] || return 1
  if [ "$_dma_payload_required" = "1" ]; then
    [ -n "$_dma_payload_hex" ] && [ "${#_dma_payload_hex}" -le 320 ] || return 1
    _dma_payload=$(decode_hex_ascii "$_dma_payload_hex") || return 1
  else
    [ -z "$_dma_payload_hex" ] || return 1
    _dma_payload=""
  fi
  printf '%s|%s\n' "$_dma_token" "$_dma_payload"
}

decode_maintenance_archive_action() {
  _dmaa_action="$1"
  _dmaa_base="$2"
  _dmaa_encoded="${_dmaa_action#${_dmaa_base}_}"
  [ "$_dmaa_encoded" != "$_dmaa_action" ] || return 1
  _dmaa_token_hex="${_dmaa_encoded%%_*}"
  _dmaa_archive_key="${_dmaa_encoded#*_}"
  [ "$_dmaa_archive_key" != "$_dmaa_encoded" ] || return 1
  [ -n "$_dmaa_token_hex" ] && [ "${#_dmaa_token_hex}" -le 64 ] || return 1
  _dmaa_token=$(decode_hex_ascii "$_dmaa_token_hex") || return 1
  _dmaa_token_clean=$(printf '%s' "$_dmaa_token" | tr -cd 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-')
  [ -n "$_dmaa_token" ] && [ "$_dmaa_token" = "$_dmaa_token_clean" ] || return 1

  case "$_dmaa_archive_key" in
    a.*)
      _dmaa_archive_tail=${_dmaa_archive_key#a.}
      printf '%s\n' "$_dmaa_archive_tail" | grep -Eq '^[0-9]{8}-[0-9]{6}(-[0-9]+)?$' || return 1
      _dmaa_archive_id="mervlan.backup.${_dmaa_archive_tail}.tar.gz"
      ;;
    m.*)
      printf '%s\n' "$_dmaa_archive_key" | grep -Eq '^m\.[0-9]{8}-[0-9]{6}\.[A-Za-z0-9][A-Za-z0-9_-]{0,23}$' || return 1
      _dmaa_archive_tail=${_dmaa_archive_key#m.}
      _dmaa_timestamp=${_dmaa_archive_tail%%.*}
      _dmaa_tag=${_dmaa_archive_tail#*.}
      _dmaa_archive_id="mervlan.manual.backup.${_dmaa_timestamp}.${_dmaa_tag}.tar.gz"
      ;;
    *) return 1 ;;
  esac
  maintenance_archive_valid "$_dmaa_archive_id" || return 1
  printf '%s|%s\n' "$_dmaa_token" "$_dmaa_archive_id"
}

maintenance_archive_action_for_decode() {
  _maad_base="$1"
  _maad_normalized="$2"
  case "${MAINTENANCE_RAW_ACTION:-}" in
    "${_maad_base}"_*)
      _maad_encoded=${MAINTENANCE_RAW_ACTION#${_maad_base}_}
      _maad_token_hex=${_maad_encoded%%_*}
      case "$_maad_token_hex" in
        ''|*[!0-9a-f]*) printf '%s\n' "$_maad_normalized" ;;
        *) printf '%s\n' "$MAINTENANCE_RAW_ACTION" ;;
      esac
      ;;
    *)
      printf '%s\n' "$_maad_normalized"
      ;;
  esac
}

maintenance_tag_valid() {
  printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9_-]{0,23}$'
}

maintenance_archive_valid() {
  _mav_id="$1"
  [ "${_mav_id##*/}" = "$_mav_id" ] || return 1
  case "$_mav_id" in *..*|*[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*) return 1 ;; esac
  printf '%s\n' "$_mav_id" | grep -Eq '^mervlan\.backup\.[A-Za-z0-9_-]+\.tar\.gz$|^mervlan\.manual\.backup\.[0-9]{8}-[0-9]{6}\.[A-Za-z0-9][A-Za-z0-9_-]{0,23}\.tar\.gz$'
}

json_get_flag() {
    key="$1"
    def="$2"
    file="${3:-$SETTINGS_FILE}"

    [ -n "$key" ] || { printf '%s\n' "$def"; return 0; }
    [ -s "$file" ] || { printf '%s\n' "$def"; return 0; }

    # Very simple: grab VALUE from "KEY": "VALUE"
    val="$(sed -n "s/^[[:space:]]*\"$key\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$file" | head -n 1)"

    [ -n "$val" ] || val="$def"
    printf '%s\n' "$val"
}

IS_NODE_FLAG=0
if [ -s "$SETTINGS_FILE" ]; then
  case "$(json_get_flag IS_NODE 0 "$SETTINGS_FILE" 2>/dev/null)" in
    1|yes|on|true)
      IS_NODE_FLAG=1
      ;;
  esac
fi

APP_EVENT=0
case "${TYPE}_${EVENT}" in
  save_vlanmgr|save_vlanmgr_pgt_*|apply_vlanmgr|apply_vlanmgr_pgt_*|sync_vlanmgr|sync_vlanmgr_pgt_*|syncsettings_vlanmgr|syncsettings_vlanmgr_pgt_*|executenodes_vlanmgr|executenodes_vlanmgr_pgt_*|\
  executenodesonly_vlanmgr|executenodesonly_vlanmgr_pgt_*|genkey_vlanmgr|genkey_vlanmgr_pgt_*|enableservice_vlanmgr|\
  disableservice_vlanmgr|enableservice_vlanmgr_vrt_*|disableservice_vlanmgr_vrt_*|checkservice_vlanmgr|collectclients_vlanmgr|collectclients_vlanmgr_pgt_*|\
  clearclilog_vlanmgr|update_vlanmgr|updatedev_vlanmgr|updaterelease_vlanmgr|updateref_vlanmgr_*|\
  backupinventory_vlanmgr_*|manualbackup_vlanmgr_*|deletebackup_vlanmgr_*|deleteallbackups_vlanmgr_*|restorebackup_vlanmgr_*|\
  undorestore_vlanmgr_*|undoupdate_vlanmgr_*|\
  hwprobe_vlanmgr|hwprobe_vlanmgr_vrt_*|macrefresh_vlanmgr|macrefresh_vlanmgr_pgt_*|\
  sshtrustprobe_vlanmgr|sshtrustprobe_vlanmgr_pgt_*|sshtrustprobe_vlanmgr_vrt_*|sshtrustenroll_vlanmgr_vrt_*|sshtrustresume_vlanmgr_vrt_*|\
  sshtruststatus_vlanmgr|sshtruststatus_vlanmgr_pgt_*|sshtruststatus_vlanmgr_vrt_*|sshtrustrevoke_vlanmgr_vrt_*|sshtrustabort_vlanmgr_vrt_*|\
  pulllogs_vlanmgr|pulllogs_vlanmgr_*|macclientmeta_vlanmgr|macclientmeta_vlanmgr_pgt_*)
    APP_EVENT=1
    ;;
esac

if [ "$IS_NODE_FLAG" -eq 1 ] && [ "$APP_EVENT" -eq 1 ]; then
  logger -t "VLANMgr" "handler: ignoring ${TYPE}_${EVENT} on node (IS_NODE=1)"
  exit 0
fi

# ========================================================================== #
# DEVELOPER TOOLS FAST PATH — dev-only, MAIN-only, no lifecycle state        #
# ========================================================================== #
# This path is intentionally placed after parsing and node detection, but
# before PAUSE, lock, progress, acknowledgement, or normal dispatch logic.
# It accepts one closed action grammar and invokes only the fixed read-only
# status / boot command or the installed router self-test entry point.

devtools_request_id_valid() {
  _dt_rid="$1"
  [ -n "$_dt_rid" ] || return 1
  [ "${#_dt_rid}" -le 96 ] || return 1
  case "$_dt_rid" in *[!a-z0-9-]*) return 1 ;; esac
  return 0
}

devtools_main_settings_valid() {
  _dt_settings_file="$1"
  # Current settings keep identity under General. Prefer that canonical block
  # so a stray top-level duplicate cannot make a node look like MAIN; retain
  # the flat-key read only for older installations without the block.
  _dt_is_node="$(sed -n \
    '/^[[:space:]]*"General"[[:space:]]*:[[:space:]]*{/,/^[[:space:]]*}/ {
      s/^[[:space:]]*"IS_NODE"[[:space:]]*:[[:space:]]*"\([^"]*\)"[[:space:]]*,[[:space:]]*$/\1/p
      s/^[[:space:]]*"IS_NODE"[[:space:]]*:[[:space:]]*"\([^"]*\)"[[:space:]]*$/\1/p
    }' \
    "$_dt_settings_file" 2>/dev/null | head -n 1)"
  if [ -z "$_dt_is_node" ]; then
    _dt_is_node="$(json_get_flag IS_NODE __missing__ "$_dt_settings_file" 2>/dev/null)"
  fi
  [ "$_dt_is_node" = "0" ] || return 1
  return 0
}

devtools_read_setting() {
  _dtr_section="$1"
  _dtr_key="$2"
  _dtr_default="$3"
  _dtr_file="$4"
  _dtr_value=""
  case "$_dtr_section:$_dtr_key" in
    General:BOOT_ENABLED|General:IS_NODE|Hardware:PRODUCTID)
      _dtr_value="$(sed -n \
        "/^[[:space:]]*\"$_dtr_section\"[[:space:]]*:[[:space:]]*{/,/^[[:space:]]*}/ {
          s/^[[:space:]]*\"$_dtr_key\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\"[[:space:]]*,[[:space:]]*$/\1/p
          s/^[[:space:]]*\"$_dtr_key\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\"[[:space:]]*$/\1/p
        }" \
        "$_dtr_file" 2>/dev/null | head -n 1)"
      ;;
  esac
  if [ -z "$_dtr_value" ]; then
    _dtr_value="$(json_get_flag "$_dtr_key" __missing__ "$_dtr_file" 2>/dev/null)"
  fi
  if [ -n "$_dtr_value" ] && [ "$_dtr_value" != "__missing__" ]; then
    printf '%s\n' "$_dtr_value"
  else
    printf '%s\n' "$_dtr_default"
  fi
}

devtools_cron_state() {
  type cru >/dev/null 2>&1 || {
    printf 'unknown\n'
    return 0
  }
  if cru l 2>/dev/null | grep -Fq "${MERV_BASE%/}/functions/heal_event.sh cron"; then
    printf 'present\n'
  else
    printf 'absent\n'
  fi
}

# Source the canonical MAC Shield primitives only after the development and
# MAIN gates have accepted a local request.  This action is intentionally
# local-only: it must never enumerate, contact, or modify nodes.
devtools_load_mac_shield_primitives() {
  [ -f "${MERV_BASE%/}/settings/var_settings.sh" ] || return 1
  [ -f "${MERV_BASE%/}/settings/lib_mervqt.sh" ] || return 1
  . "${MERV_BASE%/}/settings/var_settings.sh" || return 1
  . "${MERV_BASE%/}/settings/lib_mervqt.sh" || return 1
  type merv_mac_shield_debug_disabled >/dev/null 2>&1 || return 1
  type ebt_mac_shield_init_and_apply >/dev/null 2>&1 || return 1
  type merv_mac_shield_verify_exact >/dev/null 2>&1 || return 1
  return 0
}

devtools_mac_shield_debug_state() {
  devtools_load_mac_shield_primitives || return 1
  if merv_mac_shield_debug_disabled; then
    printf 'off\n'
  else
    printf 'on\n'
  fi
}

devtools_mac_shield_debug_action() {
  _dtm_mode="$1"
  _dtm_request_id="$2"
  devtools_load_mac_shield_primitives || return 1
  _dtm_flag="${MERV_MAC_SHIELD_DEBUG_FLAG:-/tmp/var/wwwext/mervlan/tmp/mac_shield_off}"
  case "$_dtm_flag" in
    /tmp/var/wwwext/mervlan/tmp/mac_shield_off) ;;
    *) return 1 ;;
  esac
  _dtm_dir=${_dtm_flag%/*}
  [ -n "$_dtm_dir" ] && mkdir -p "$_dtm_dir" 2>/dev/null || return 1
  _dtm_db=$(merv_mac_best_db 2>/dev/null || printf '')

  case "$_dtm_mode" in
    off)
      # Publish the intentional-empty state before flushing any MAC DROP rule.
      (umask 077; : > "$_dtm_flag") || return 1
      if ebt_mac_shield_init_and_apply "$_dtm_db" && merv_mac_shield_verify_exact; then
        printf 'mac_shield_debug=off\n'
        return 0
      fi
      # Do not leave a half-disabled state when the requested transition fails.
      rm -f "$_dtm_flag" 2>/dev/null || :
      ebt_mac_shield_init_and_apply "$_dtm_db" >/dev/null 2>&1 || :
      merv_mac_shield_verify_exact >/dev/null 2>&1 || :
      return 1
      ;;
    on)
      rm -f "$_dtm_flag" 2>/dev/null || return 1
      ebt_mac_shield_init_and_apply "$_dtm_db" || return 1
      merv_mac_shield_verify_exact || return 1
      printf 'mac_shield_debug=on\n'
      return 0
      ;;
    *) return 1 ;;
  esac
}

devtools_publish_result() {
  _dtp_request_id="$1"
  _dtp_operation="$2"
  _dtp_case="$3"
  _dtp_rc="$4"
  _dtp_capture="$5"
  _dtp_public_base="${PUBLIC_MERV_BASE:-/www/user/mervlan}"
  case "$_dtp_public_base" in
    ''|/|*..*|*//*|*[!A-Za-z0-9/_-]*)
      logger -t "VLANMgr" "handler: Developer Tools public root is unsafe"; return 1 ;;
    /*) ;;
    *) logger -t "VLANMgr" "handler: Developer Tools public root is not absolute"; return 1 ;;
  esac
  _dtp_result_dir="${_dtp_public_base%/}/tmp/results"
  mkdir -p "$_dtp_result_dir" 2>/dev/null || {
    logger -t "VLANMgr" "handler: Developer Tools result directory unavailable"
    return 1
  }
  _dtp_stamp="$(date +%s 2>/dev/null || printf '0')"
  case "$_dtp_stamp" in ''|*[!0-9]*) _dtp_stamp=0 ;; esac
  _dtp_tmp="$_dtp_result_dir/.dev_tools_result.${_dtp_stamp}.$_dtp_request_id.$$"
  if ! {
    printf 'request_id=%s\n' "$_dtp_request_id"
    printf 'operation=%s\n' "$_dtp_operation"
    [ -n "$_dtp_case" ] && printf 'case=%s\n' "$_dtp_case"
    printf 'exit_code=%s\n' "$_dtp_rc"
    if [ "$_dtp_rc" -eq 0 ] 2>/dev/null; then
      printf 'status=ok\n'
    else
      printf 'status=failed\n'
    fi
    printf 'output:\n'
    if [ -f "$_dtp_capture" ]; then
      cat "$_dtp_capture"
    fi
    printf '\n'
  } >"$_dtp_tmp" 2>/dev/null; then
    rm -f "$_dtp_tmp" 2>/dev/null || :
    logger -t "VLANMgr" "handler: Developer Tools result staging failed"
    return 1
  fi
  chmod 644 "$_dtp_tmp" 2>/dev/null || {
    rm -f "$_dtp_tmp" 2>/dev/null || :
    logger -t "VLANMgr" "handler: Developer Tools result permission setup failed"
    return 1
  }
  mv -f "$_dtp_tmp" "$_dtp_result_dir/dev_tools_result.json" 2>/dev/null || {
    rm -f "$_dtp_tmp" 2>/dev/null || :
    logger -t "VLANMgr" "handler: Developer Tools result publication failed"
    return 1
  }
  return 0
}

devtools_fast_path() {
  _dt_action="$DEVTOOLS_RAW_ACTION"
  _dt_operation=""
  _dt_case=""
  _dt_request_id=""

  case "$_dt_action" in
    devtools_vlanmgr_status_rid_*)
      _dt_operation=status
      _dt_request_id="${_dt_action#devtools_vlanmgr_status_rid_}"
      ;;
    devtools_vlanmgr_cronenable_rid_*)
      _dt_operation=cronenable
      _dt_request_id="${_dt_action#devtools_vlanmgr_cronenable_rid_}"
      ;;
    devtools_vlanmgr_crondisable_rid_*)
      _dt_operation=crondisable
      _dt_request_id="${_dt_action#devtools_vlanmgr_crondisable_rid_}"
      ;;
    devtools_vlanmgr_macshieldoff_rid_*)
      _dt_operation=macshieldoff
      _dt_request_id="${_dt_action#devtools_vlanmgr_macshieldoff_rid_}"
      ;;
    devtools_vlanmgr_macshieldon_rid_*)
      _dt_operation=macshieldon
      _dt_request_id="${_dt_action#devtools_vlanmgr_macshieldon_rid_}"
      ;;
    devtools_vlanmgr_selftest_*_rid_*)
      _dt_selftest_tail="${_dt_action#devtools_vlanmgr_selftest_}"
      _dt_case="${_dt_selftest_tail%_rid_*}"
      _dt_request_id="${_dt_selftest_tail#${_dt_case}_rid_}"
      _dt_operation=selftest
      ;;
    *)
      logger -t "VLANMgr" "handler: rejected malformed Developer Tools action"
      return 1
      ;;
  esac

  devtools_request_id_valid "$_dt_request_id" || {
    logger -t "VLANMgr" "handler: rejected invalid Developer Tools request id"
    return 1
  }
  if [ "$_dt_operation" = "selftest" ]; then
    [ -n "$_dt_case" ] || {
      logger -t "VLANMgr" "handler: rejected empty Developer Tools self-test case"
      return 1
    }
    case "$_dt_case" in
      *[!a-z0-9-]*|all)
        logger -t "VLANMgr" "handler: rejected invalid Developer Tools self-test case"
        return 1
        ;;
    esac
  fi

  # The served addon must identify an exact development build and the local
  # settings must prove this process is MAIN.  No fallback to a public or
  # caller-supplied marker is permitted: uncertainty rejects the request.
  _dt_index_file="${MERV_BASE%/}/www/index.html"
  [ -s "$_dt_index_file" ] || {
    logger -t "VLANMgr" "handler: Developer Tools refused without installed index marker"
    return 1
  }
  _dt_version_marker="$(sed -n 's/^[[:space:]]*<!--[[:space:]]*index\.html version="\([^"]*\)"[[:space:]]*-->[[:space:]]*$/\1/p' "$_dt_index_file" 2>/dev/null | head -n 1)"
  case "$_dt_version_marker" in
    *-dev) ;;
    *) logger -t "VLANMgr" "handler: Developer Tools refused without -dev index marker"; return 1 ;;
  esac
  [ -s "$SETTINGS_FILE" ] || {
    logger -t "VLANMgr" "handler: Developer Tools refused without MAIN settings"
    return 1
  }
  devtools_main_settings_valid "$SETTINGS_FILE" || {
    logger -t "VLANMgr" "handler: Developer Tools refused on non-MAIN settings"
    return 1
  }
  [ "${MERV_NODE_CONTEXT:-0}" = "0" ] || {
    logger -t "VLANMgr" "handler: Developer Tools refused in node context"
    return 1
  }
  [ ! -e "${MERV_BASE%/}/.is_node" ] || {
    logger -t "VLANMgr" "handler: Developer Tools refused with node sentinel"
    return 1
  }

  _dt_public_base="${PUBLIC_MERV_BASE:-/www/user/mervlan}"
  case "$_dt_public_base" in
    ''|/|*..*|*//*|*[!A-Za-z0-9/_-]*)
      logger -t "VLANMgr" "handler: Developer Tools public root is unsafe"; return 1 ;;
    /*) ;;
    *) logger -t "VLANMgr" "handler: Developer Tools public root is not absolute"; return 1 ;;
  esac
  _dt_result_dir="${_dt_public_base%/}/tmp/results"
  mkdir -p "$_dt_result_dir" 2>/dev/null || {
    logger -t "VLANMgr" "handler: Developer Tools result directory unavailable"
    return 1
  }
  _dt_stamp="$(date +%s 2>/dev/null || printf '0')"
  case "$_dt_stamp" in ''|*[!0-9]*) _dt_stamp=0 ;; esac
  _dt_capture="$_dt_result_dir/.dev_tools_capture.${_dt_stamp}.$_dt_request_id.$$"

  # Keep the command surface closed.  Request data is passed only as a
  # validated self-test argument; no eval, shell fragment, or path is accepted.
  case "$_dt_operation" in
    status)
      {
        _dt_boot="$(devtools_read_setting General BOOT_ENABLED unknown "$SETTINGS_FILE")"
        case "$_dt_boot" in
          1|yes|on|enabled|true) _dt_boot=1 ;;
          0|no|off|disabled|false) _dt_boot=0 ;;
          *) _dt_boot=unknown ;;
        esac
        _dt_hardware="$(devtools_read_setting Hardware PRODUCTID Unknown "$SETTINGS_FILE")"
        if [ -z "$_dt_hardware" ] || [ "$_dt_hardware" = "Unknown" ]; then
          if type nvram >/dev/null 2>&1; then
            _dt_hardware="$(nvram get productid 2>/dev/null)"
          fi
        fi
        [ -n "$_dt_hardware" ] || _dt_hardware=Unknown

        _dt_loader=missing
        if [ -f /jffs/scripts/services-start ]; then
          if grep -Fq "${MERV_BASE%/}/functions/mervlan_boot_wrap.sh install" /jffs/scripts/services-start 2>/dev/null ||
             grep -Fq "${MERV_BASE%/}/install.sh" /jffs/scripts/services-start 2>/dev/null; then
            _dt_loader=active
          else
            _dt_loader=custom
          fi
        fi

        _dt_service_event=missing
        if [ -f /jffs/scripts/service-event ]; then
          if grep -Fq "service-event disabled" /jffs/scripts/service-event 2>/dev/null; then
            _dt_service_event=disabled
          elif grep -Fq "${MERV_BASE%/}/functions/service-event-handler.sh" /jffs/scripts/service-event 2>/dev/null; then
            _dt_service_event=active
          else
            _dt_service_event=custom
          fi
        fi

        _dt_cron="$(devtools_cron_state)"
        _dt_mac_debug="$(devtools_mac_shield_debug_state 2>/dev/null || printf 'unknown')"
        _dt_mac_state=unknown
        _dt_mac_rule_count=unknown
        if type ebtables >/dev/null 2>&1; then
          _dt_mac_listing="$(ebtables -t filter -L MERV_MAC 2>/dev/null)"
          _dt_mac_rc=$?
          if [ "$_dt_mac_rc" -eq 0 ]; then
            _dt_mac_rule_count="$(printf '%s\n' "$_dt_mac_listing" | grep -c '^-s ' 2>/dev/null)"
            case "$_dt_mac_rule_count" in
              ''|*[!0-9]*) _dt_mac_rule_count=0 ;;
            esac
            if [ "$_dt_mac_rule_count" -gt 0 ] 2>/dev/null; then
              _dt_mac_state=on
            else
              _dt_mac_state=off
            fi
          fi
        fi

        # These two installed scripts expose read-only status views for the
        # observation and live-test state. Keep them after the direct probes;
        # they add body data for the Developer Tools parser without starting
        # workers, requesting work, or changing lifecycle state.
        if [ -f "${MERV_BASE%/}/functions/post_apply_worker.sh" ]; then
          /bin/sh "${MERV_BASE%/}/functions/post_apply_worker.sh" status 2>&1
        else
          printf 'observation_worker=not-installed\n'
          printf 'pending_snapshots=Unknown\n'
          printf 'pending_client_collections=Unknown\n'
        fi
        if [ -f "${MERV_BASE%/}/dev-tools/safety/mervlan_live_test_guard.sh" ]; then
          /bin/sh "${MERV_BASE%/}/dev-tools/safety/mervlan_live_test_guard.sh" status 2>&1
        else
          printf 'live_test_guard=Not installed\n'
          printf 'recovery_pending=Unknown\n'
        fi

        printf 'build=%s\n' "$_dt_version_marker"
        printf 'hardware=%s\n' "$_dt_hardware"
        printf 'boot_enabled=%s\n' "$_dt_boot"
        printf 'addon_loader=%s\n' "$_dt_loader"
        printf 'service_event=%s\n' "$_dt_service_event"
        printf 'periodic_recovery_cron=%s\n' "$_dt_cron"
        printf 'mac_shield=%s\n' "$_dt_mac_state"
        printf 'mac_rule_count=%s\n' "$_dt_mac_rule_count"
        printf 'mac_shield_debug=%s\n' "$_dt_mac_debug"
        printf 'observation_worker=unknown\n'
        printf 'pending_snapshots=unknown\n'
        printf 'pending_client_collections=unknown\n'
        printf 'live_test_guard=unknown\n'
        printf 'recovery_pending=unknown\n'
        printf 'MAIN hw=%s boot=%s addon=%s service-event=%s cron=%s is_node=no mac_shield=%s\n' \
          "$_dt_hardware" "$_dt_boot" "$_dt_loader" "$_dt_service_event" "$_dt_cron" "$_dt_mac_state"
      } >"$_dt_capture" 2>&1
      _dt_rc=$?
      ;;
    cronenable|crondisable)
      /bin/sh "${MERV_BASE%/}/functions/mervlan_boot.sh" "$_dt_operation" >"$_dt_capture" 2>&1
      _dt_rc=$?
      _dt_cron_observed="$(devtools_cron_state)"
      printf 'cron_verification=%s\n' "$_dt_cron_observed" >>"$_dt_capture"
      if [ "$_dt_rc" -eq 0 ] 2>/dev/null; then
        if [ "$_dt_operation" = "cronenable" ] && [ "$_dt_cron_observed" != "present" ]; then
          printf 'Developer Tools cron verification failed: cru l did not show the configured heal entry\n' >>"$_dt_capture"
          _dt_rc=1
        elif [ "$_dt_operation" = "crondisable" ] && [ "$_dt_cron_observed" != "absent" ]; then
          printf 'Developer Tools cron verification failed: cru l still shows the configured heal entry\n' >>"$_dt_capture"
          _dt_rc=1
        fi
      fi
      ;;
    macshieldoff)
      devtools_mac_shield_debug_action off "$_dt_request_id" >"$_dt_capture" 2>&1
      _dt_rc=$?
      ;;
    macshieldon)
      devtools_mac_shield_debug_action on "$_dt_request_id" >"$_dt_capture" 2>&1
      _dt_rc=$?
      ;;
    selftest)
      /bin/sh "${MERV_BASE%/}/dev-tools/tests/router/mervlan_selftest.sh" "$_dt_case" >"$_dt_capture" 2>&1
      _dt_rc=$?
      ;;
    *) return 1 ;;
  esac
  devtools_publish_result "$_dt_request_id" "$_dt_operation" "$_dt_case" "$_dt_rc" "$_dt_capture"
  _dt_publish_rc=$?
  rm -f "$_dt_capture" 2>/dev/null || :
  [ "$_dt_publish_rc" -eq 0 ] || return 1
  return "$_dt_rc"
}

# Route every Developer Tools-looking action into the isolated path.  This
# prevents malformed requests from falling through to normal event handling.
case "$DEVTOOLS_RAW_ACTION" in
  devtools_vlanmgr_*)
    devtools_fast_path
    exit $?
    ;;
esac

# ========================================================================== #
# PAUSE GUARD — Suppress router-triggered events when PAUSE is active        #
# ========================================================================== #
# APP_EVENT=1 (UI buttons) always pass through so the UI remains responsive.
# APP_EVENT=0 (router-native events like wifi/eth changes) are suppressed.
if [ "$APP_EVENT" = "0" ] && [ -s "$SETTINGS_FILE" ]; then
  _pause_flag=$(json_get_flag PAUSE off "$SETTINGS_FILE" 2>/dev/null)
  if [ "$_pause_flag" = "on" ]; then
    logger -t "VLANMgr" "handler: PAUSED — suppressed router event '${RAW}'"
    exit 0
  fi
fi

# ========================================================================== #
# DEBOUNCE & LOCK SETUP — Initialize locking for concurrent execution        #
# ========================================================================== #

# NL1 is a read-only diagnostic, not an ordinary mutating action. Route before
# lock-parent creation; use the raw spelling to reject normalized aliases.
case "$RAW" in
  pulllogs_vlanmgr|pulllogs_vlanmgr_*)
    node_log_action_valid "$DEVTOOLS_RAW_ACTION" || exit 1
    [ "$APP_EVENT" = 1 ] && devtools_main_settings_valid "$SETTINGS_FILE" &&
      [ "${MERV_NODE_CONTEXT:-0}" = 0 ] && [ ! -e "$MERV_BASE/.is_node" ] &&
      [ ! -L "$MERV_BASE/.is_node" ] || exit 1
    _nl_action="$DEVTOOLS_RAW_ACTION"
    _nl_token=${_nl_action##*_vrt_}
    _nl_target=${_nl_action#pulllogs_vlanmgr_}; _nl_target=${_nl_target%_vrt_*}
    if [ ! -f "$MERV_BASE/functions/pull_node_logs.sh" ]; then
      node_log_ack "$_nl_action" error 'Node log viewer worker unavailable; reinstall or Update.' >/dev/null 2>&1 || :
      exit 0
    fi
    (
      trap - EXIT INT TERM
      unset MERV_ACTION_LOCK_PARENT_HELD MERV_ACTION_LOCK_PARENT_PID \
        MERV_ACTION_LOCK_PARENT_START MERV_ACTION_LOCK_PARENT_NONCE \
        MERV_PROGRESS_TOKEN MERV_ACTION_ACK_STAGE
      exec </dev/null >/dev/null 2>&1
      if [ "$_nl_target" = clear ]; then
        exec sh "$MERV_BASE/functions/pull_node_logs.sh" clear "$_nl_token"
      else
        exec sh "$MERV_BASE/functions/pull_node_logs.sh" manual "${_nl_target#n}" "$_nl_token"
      fi
    ) &
    exit 0
    ;;
esac

# Prepare the durable lock parent. The action lock library owns all lock state;
# this handler does not reclaim locks by age or by raw directory presence.
mkdir -p "$LOCKDIR" 2>/dev/null || {
  logger -t "VLANMgr" "handler: lock directory could not be created; refusing dispatch"
  exit 1
}

# ========================================================================== #
# DISPATCH HELPER FUNCTION — Execute scripts with debounce and locking       #
# ========================================================================== #

# dispatch_if_executable — Execute script with atomic locking and debounce
# Args: $1=script_path, $@=remaining_args (passed to script)
# Returns: 0 on successful execution or skip, 1+ from script execution errors
# Explanation: Uses mkdir atomic lock to prevent concurrent execution. Debounce
#   window (3s by default) prevents rapid re-execution of same event. Cleans up
#   locks on exit or signal (EXIT, INT, TERM). Logs all actions for audit.
dispatch_if_executable() {
  local SCRIPT_PATH="$1"
  shift
  logger -t "VLANMgr" "handler: dispatch raw=${RAW:-} script=${SCRIPT_PATH##*/}"

  # Only explicitly progress-enabled actions receive a progress token. This
  # prevents a stale custom-settings value from leaking into unrelated actions.
  MERV_PROGRESS_TOKEN=""
  case "${RAW:-}" in
    updateref_vlanmgr_*) MERV_PROGRESS_TOKEN="${_encoded_update_token:-}" ;;
    sync_vlanmgr|syncsettings_vlanmgr|apply_vlanmgr)
      MERV_PROGRESS_TOKEN="$(get_progress_request_token)"
      ;;
    save_vlanmgr_pgt_*|sync_vlanmgr_pgt_*|syncsettings_vlanmgr_pgt_*|apply_vlanmgr_pgt_*|executenodes_vlanmgr_pgt_*|executenodesonly_vlanmgr_pgt_*|genkey_vlanmgr_pgt_*|macrefresh_vlanmgr_pgt_*|macclientmeta_vlanmgr_pgt_*|collectclients_vlanmgr_pgt_*|repairmain_vlanmgr_pgt_*|repairdev_vlanmgr_pgt_*|sshtrustprobe_vlanmgr_pgt_*|sshtruststatus_vlanmgr_pgt_*|sshtrustrevoke_vlanmgr_pgt_*)
      MERV_PROGRESS_TOKEN="$(get_progress_action_token "${RAW:-}")"
      ;;
    hwprobe_vlanmgr) MERV_PROGRESS_TOKEN="${1:-}" ;;
    hwprobe_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" hwprobe_vlanmgr)" ;;
    enableservice_vlanmgr) MERV_PROGRESS_TOKEN="${2:-}" ;;
    enableservice_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" enableservice_vlanmgr)" ;;
    disableservice_vlanmgr) MERV_PROGRESS_TOKEN="${2:-}" ;;
    disableservice_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" disableservice_vlanmgr)" ;;
    sshtrustprobe_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustprobe_vlanmgr)" ;;
    sshtrustenroll_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustenroll_vlanmgr)" ;;
    sshtrustresume_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustresume_vlanmgr)" ;;
    sshtruststatus_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtruststatus_vlanmgr)" ;;
    sshtrustrevoke_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustrevoke_vlanmgr)" ;;
    sshtrustabort_vlanmgr_vrt_*) MERV_PROGRESS_TOKEN="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustabort_vlanmgr)" ;;
  esac

  # Do not inherit a capability marker from the service environment. Only an
  # authenticated repair launch below may export this one-purpose handoff.
  unset MERV_REPAIR_DEFER_WEBUI_TERMINAL

  # Every dispatched script receives a parent-owned identity lock. Unknown or
  # malformed owner metadata is treated as busy and is never reclaimed by age.
  _se_key=$(printf '%s' "${RAW:-${SCRIPT_PATH##*/}}" | tr -cd 'A-Za-z0-9._-')
  [ -n "$_se_key" ] || return 1
  # Progress-token actions carry the token in their dispatch spelling, but the
  # correlated acknowledgement is a public action contract.  Keep lock
  # refusals observable by the browser under the same base action it requested.
  # (For example, save_vlanmgr_pgt_<token> acknowledges as save_vlanmgr.)
  case "$_se_key" in
    *_pgt_*) _se_ack_action="${_se_key%%_pgt_*}" ;;
    *_vrt_*) _se_ack_action="${_se_key%%_vrt_*}" ;;
    *) _se_ack_action="$_se_key" ;;
  esac
  case "$_se_key:${_encoded_update_token:-}" in
    updateref_vlanmgr_*:?*) _se_ack_action=updateref_vlanmgr ;;
  esac
  # Maintenance actions publish a shared worker result only after admission.
  # Correlate refusals using the standard dispatcher acknowledgement for each
  # action's decoded token.
  case "$_se_key:${1:-}:${2:-}" in
    backupinventory_vlanmgr_*:inventory:*)
      MERV_PROGRESS_TOKEN="${2:-}"
      _se_ack_action=backupinventory_vlanmgr ;;
    manualbackup_vlanmgr_*:backup:create)
      MERV_PROGRESS_TOKEN="${5:-}"
      _se_ack_action=manualbackup_vlanmgr ;;
    deletebackup_vlanmgr_*:backup:delete)
      MERV_PROGRESS_TOKEN="${5:-}"
      _se_ack_action=deletebackup_vlanmgr ;;
    deleteallbackups_vlanmgr_*:backup:delete-all)
      MERV_PROGRESS_TOKEN="${4:-}"
      _se_ack_action=deleteallbackups_vlanmgr ;;
    restorebackup_vlanmgr_*:restore:*)
      MERV_PROGRESS_TOKEN="${4:-}"
      _se_ack_action=restorebackup_vlanmgr ;;
    undorestore_vlanmgr_*:undo:restore)
      MERV_PROGRESS_TOKEN="${4:-}"
      _se_ack_action=undorestore_vlanmgr ;;
    undoupdate_vlanmgr_*:undo:update)
      MERV_PROGRESS_TOKEN="${4:-}"
      _se_ack_action=undoupdate_vlanmgr ;;
  esac
  case "$MERV_PROGRESS_TOKEN" in
    ''|*[!A-Za-z0-9._-]*) MERV_PROGRESS_TOKEN="" ;;
  esac
  [ "${#MERV_PROGRESS_TOKEN}" -le 96 ] || MERV_PROGRESS_TOKEN=""
  export MERV_PROGRESS_TOKEN
  _se_progress_action=$_se_key
  if [ "$_se_ack_action" = updateref_vlanmgr ]; then
    _se_progress_action=$_se_ack_action
  fi
  _se_repair_action=""
  case "$_se_ack_action:$SCRIPT_PATH" in
    repairmain_vlanmgr:"${MERV_BASE:-/jffs/addons/mervlan}/functions/update_mervlan_repair.sh") _se_repair_action=repairmain_vlanmgr ;;
    repairdev_vlanmgr:"${MERV_BASE:-/jffs/addons/mervlan}/functions/update_mervlan_repair.sh") _se_repair_action=repairdev_vlanmgr ;;
  esac
  _se_auto_sync=0
  if [ "$_se_key:${1:-}" = syncsettings_vlanmgr:--settings-only ] &&
     [ -n "${MERV_SETTINGS_AUTO_EXPECT:-}" ] &&
     action_ack_token_valid "${MERV_SETTINGS_AUTO_TOKEN:-}"; then
    _se_auto_sync=1
    MERV_PROGRESS_TOKEN="$MERV_SETTINGS_AUTO_TOKEN"
    _se_key="syncsettings_vlanmgr.$MERV_PROGRESS_TOKEN"
  fi
  _se_event_lock="${LOCKDIR%/}/${_se_key}.lock"
  merv_action_lock_enter "$_se_event_lock"
  _se_event_rc=$?
  if [ "$_se_event_rc" -ne 0 ]; then
    if [ "$_se_auto_sync" -eq 1 ] && [ "$_se_event_rc" -eq 3 ]; then return 76; fi
    merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_se_progress_action" "$_se_key" "Preparing action..."
    if [ "$_se_event_rc" -eq 3 ]; then
      merv_action_progress_fail "Another action is already running; this event was not started."
    else
      merv_action_progress_fail "The event action owner could not be verified; no work was started."
    fi
    if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_lock_failure >/dev/null 2>&1; then
      action_ack_lock_failure "$MERV_PROGRESS_TOKEN" "$_se_ack_action" "$_se_event_rc" event >/dev/null 2>&1 || \
        logger -t "VLANMgr" "handler: lock-failure acknowledgement failed for $_se_key"
    fi
    logger -t "VLANMgr" "handler: $_se_key owner lock unavailable (rc=$_se_event_rc); refusing dispatch"
    return 75
  fi
  _se_event_nonce="$MERV_ACTION_LOCK_NONCE"; _se_event_start="$MERV_ACTION_LOCK_START"
  _se_event_mode="${MERV_ACTION_LOCK_MODE:-none}"
  logger -t "VLANMgr" "handler: event lock acquired action=$_se_key token=${MERV_PROGRESS_TOKEN:-none}"
  _se_global_needed=0
  case "$SCRIPT_PATH" in
    */mervlan_manager.sh|*/execute_nodes.sh|*/sync_nodes.sh|*/save_settings.sh|*/hw_probe.sh|*/update_mervlan.sh|*/update_mervlan_manager.sh|*/update_mervlan_repair.sh|*/backup_mervlan.sh|*/mervlan_recover.sh|*/mac_refresh.sh|*/mervlan_boot.sh|*/ssh_trust_action.sh|*/mac_client_meta.sh|*/dropbear_sshkey_gen.sh) _se_global_needed=1 ;;
  esac
  _se_global_nonce=""; _se_global_start=""
  if [ "$_se_global_needed" -eq 1 ]; then
    merv_action_lock_enter "${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}"
    _se_global_rc=$?
    if [ "$_se_global_rc" -ne 0 ]; then
      _se_event_release_rc=0
      merv_action_lock_leave "$_se_event_lock" "$_se_event_nonce" "$_se_event_start" "$_se_event_mode" >/dev/null 2>&1 || _se_event_release_rc=1
      if [ "$_se_event_release_rc" -ne 0 ]; then
        logger -t "VLANMgr" "handler: event lock cleanup failed after global lock contention; retained for recovery"
        merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_se_key" "$_se_key" "Preparing action..."
        merv_action_progress_fail "The action lock could not be reconciled; recovery is required."
        if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_error >/dev/null 2>&1; then
          action_ack_error "$MERV_PROGRESS_TOKEN" "$_se_ack_action" \
            '{"reason":"cleanup-failed","lock":"event"}' \
            "The event action lock could not be cleaned up; recovery is required." \
            '["action-lock-cleanup-failed"]' action-lock-cleanup-failed >/dev/null 2>&1 || :
        fi
        return 75
      fi
      if [ "$_se_auto_sync" -eq 1 ] && [ "$_se_global_rc" -eq 3 ]; then return 76; fi
      merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_se_progress_action" "$_se_key" "Preparing action..."
      if [ "$_se_global_rc" -eq 3 ]; then
        merv_action_progress_fail "Another configuration action is already running; this action was not started."
      else
        merv_action_progress_fail "The global action owner could not be verified; no work was started."
      fi
      if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_lock_failure >/dev/null 2>&1; then
        action_ack_lock_failure "$MERV_PROGRESS_TOKEN" "$_se_ack_action" "$_se_global_rc" global >/dev/null 2>&1 || \
          logger -t "VLANMgr" "handler: global lock-failure acknowledgement failed for $_se_key"
      fi
      logger -t "VLANMgr" "handler: global action lock unavailable (rc=$_se_global_rc); refusing $_se_key"
      return 75
    fi
    _se_global_nonce="$MERV_ACTION_LOCK_NONCE"; _se_global_start="$MERV_ACTION_LOCK_START"
    _se_global_mode="${MERV_ACTION_LOCK_MODE:-none}"
    logger -t "VLANMgr" "handler: global lock acquired action=$_se_key token=${MERV_PROGRESS_TOKEN:-none}"
  fi
  _se_ack_stage=0
  _se_sync_ack=0
  _se_sync_ack_dir=""
  _se_sync_worker_reaped=0
  case "$_se_ack_action:$SCRIPT_PATH:${1:-}" in
    *:*/save_settings.sh:*)
      [ -n "${MERV_PROGRESS_TOKEN:-}" ] && _se_ack_stage=1
      ;;
    syncsettings_vlanmgr:*/sync_nodes.sh:--settings-only|sshtrustresume_vlanmgr:*/ssh_trust_action.sh:resume)
      if [ -n "$MERV_PROGRESS_TOKEN" ]; then
        _se_sync_ack=1
        case "$SCRIPT_PATH" in */ssh_trust_action.sh) _se_sync_ack=2 ;; esac
        if [ "$_se_event_mode" = self ] && [ "$_se_global_mode" = self ] &&
           action_ack_token_valid "$MERV_PROGRESS_TOKEN" && merv_identity_nonce_valid "$_se_global_nonce"; then
          # An exclusively created directory binds the stage to this dispatch
          # even when an abandoned request used the same browser token.
          _se_sync_dir="$ACTION_ACK_PENDING_DIR/sync.$_se_global_nonce"
          if (umask 077; mkdir -p "$ACTION_ACK_PENDING_DIR" && mkdir "$_se_sync_dir") 2>/dev/null; then
            _se_ack_stage=2
            _se_sync_ack_dir="$_se_sync_dir"
          else
            logger -t "VLANMgr" "handler: private settings Sync acknowledgement directory unavailable"
          fi
        fi
      fi
      ;;
  esac
  _se_sync_discard_stage() {
    [ -n "$_se_sync_ack_dir" ] || return 0
    rm -f "$_se_sync_ack_dir/$MERV_PROGRESS_TOKEN.json" "$_se_sync_ack_dir/$MERV_PROGRESS_TOKEN.json.resume" 2>/dev/null || :
    rmdir "$_se_sync_ack_dir" 2>/dev/null || :
  }
  _se_sync_publish_stage() (
    ACTION_ACK_PENDING_DIR="$_se_sync_ack_dir"
    _se_sync_stage="$ACTION_ACK_PENDING_DIR/$MERV_PROGRESS_TOKEN.json"
    if [ "$_se_sync_ack" -eq 2 ]; then
      _se_sync_result_action=sshtrustresume_vlanmgr
    else
      _se_sync_result_action=syncsettings_vlanmgr
    fi
    action_ack_settings_sync_has_trust "$MERV_PROGRESS_TOKEN" "$_se_sync_result_action" 2>/dev/null && return 0
    _se_sync_outcome=$(action_ack_settings_sync_outcome "$_se_sync_stage" "$MERV_PROGRESS_TOKEN" "$_se_worker_result_rc") || return 1
    if [ "$_se_auto_sync" -eq 1 ] && [ "$_se_sync_outcome:$_se_worker_result_rc" = deferred:0 ]; then
      # This attempt is reaped and released. The bounded owner may try again.
      return 76
    fi
    if [ "$_se_sync_ack" -eq 2 ]; then
      # The private worker envelope belongs to Sync. Only the dispatcher can
      # turn it into the resume action's public receipt after both locks settle.
      sed 's/"action":"syncsettings_vlanmgr"/"action":"sshtrustresume_vlanmgr"/' \
        "$_se_sync_stage" > "$_se_sync_stage.resume" || return 1
      _action_ack_publish_json "$_se_sync_stage.resume" "$MERV_PROGRESS_TOKEN"
    else
      action_ack_publish_staged "$MERV_PROGRESS_TOKEN"
    fi
  )
  _se_release_owner_locks() {
    [ "${_se_cleanup_done:-0}" -eq 0 ] || return "${_se_release_rc:-0}"
    _se_cleanup_done=1
    _se_release_rc=0
    # Retire only the settled sequential worker's advisory record while
    # dispatcher ownership still excludes another request.
    case "$_se_ack_action:${_encoded_update_mode:-}:${_se_worker_pid:-}" in
      updateref_vlanmgr:adaptive:|updateref_vlanmgr:full:)
        TMPDIR=/tmp/mervlan_tmp MERV_PROGRESS_ROOT=/tmp/mervlan_tmp/progress \
          merv_progress_remove "$_encoded_update_token-repair" >/dev/null 2>&1 || : ;;
    esac
    if ! merv_action_lock_leave "$_se_event_lock" "$_se_event_nonce" "$_se_event_start" "$_se_event_mode" >/dev/null 2>&1; then
      _se_release_rc=1
      logger -t "VLANMgr" "handler: event lock cleanup failed; ownership was not proven"
    fi
    if [ -n "$_se_global_nonce" ]; then
      if ! merv_action_lock_leave "${MERV_ACTION_LOCK_PATH:-$LOCKDIR/mervlan_action.lock}" "$_se_global_nonce" "$_se_global_start" "$_se_global_mode" >/dev/null 2>&1; then
        _se_release_rc=1
        logger -t "VLANMgr" "handler: global action-lock cleanup failed; ownership was not proven"
      fi
    fi
    return "$_se_release_rc"
  }
  _se_cleanup_done=0
  _se_repair_deferred=0
  # Publish a terminal repair result after the worker has deferred its own
  # terminal record. Prefer the shared helper, but keep this narrow fallback
  # independent of the pre-repair helper copy that the repair may just have
  # replaced. It accepts only the already validated repair token/action and
  # writes a fixed format-v2 record in the approved transient progress root.
  _se_repair_terminal_progress() {
    _se_rtp_state="$1"
    case "${_se_repair_deferred:-0}:$_se_rtp_state:${_se_repair_action:-}" in
      1:complete:repairmain_vlanmgr|1:complete:repairdev_vlanmgr|1:failed:repairmain_vlanmgr|1:failed:repairdev_vlanmgr) : ;;
      *) return 1 ;;
    esac
    case "${MERV_PROGRESS_TOKEN:-}" in
      ''|*[!A-Za-z0-9._-]*) return 1 ;;
    esac
    [ "${#MERV_PROGRESS_TOKEN}" -le 96 ] || return 1
    _se_rtp_root="${MERV_PROGRESS_ROOT:-/tmp/mervlan_tmp/progress}"
    case "$_se_rtp_root" in
      /tmp/mervlan_tmp/progress|/tmp/mervlan_tmp/progress/*|/tmp/mervlan_tmp/selftest.?*) : ;;
      *) return 1 ;;
    esac
    case "$_se_rtp_root" in
      */) return 1 ;;
    esac
    # Guard the shared helper too: Repair can run with a pre-repair copy
    # of that helper still loaded.
    merv_owner_lock_path_chain_safe "$_se_rtp_root" || return 1
    _se_rtp_path="$_se_rtp_root/$MERV_PROGRESS_TOKEN.json"
    [ ! -L "$_se_rtp_path" ] && [ ! -d "$_se_rtp_path" ] || return 1
    if type merv_action_progress_init >/dev/null 2>&1 && \
       { [ "$_se_rtp_state" = complete ] && type merv_action_progress_complete >/dev/null 2>&1 || \
         [ "$_se_rtp_state" = failed ] && type merv_action_progress_fail >/dev/null 2>&1; }; then
      MERV_ACTION_PROGRESS_ENABLED=0
      MERV_ACTION_PROGRESS_LAST_RC=1
      merv_action_progress_init "$MERV_PROGRESS_TOKEN" "$_se_repair_action" \
        'Emergency MerVLAN Repair' 'Finalizing WebUI action ownership...' >/dev/null 2>&1 || :
      if [ "${MERV_ACTION_PROGRESS_ENABLED:-0}" -eq 1 ]; then
        case "$_se_rtp_state" in
          complete) merv_action_progress_complete 'Emergency repair completed' >/dev/null 2>&1 || : ;;
          failed) merv_action_progress_fail 'Repair action did not reach safe WebUI completion.' >/dev/null 2>&1 || : ;;
        esac
        [ "${MERV_ACTION_PROGRESS_LAST_RC:-1}" -eq 0 ] && return 0
      fi
    fi
    case "$_se_rtp_state" in
      complete) _se_rtp_phase=complete; _se_rtp_message='Emergency repair completed'; _se_rtp_error=null ;;
      failed) _se_rtp_phase=failed; _se_rtp_message='Repair action did not reach safe WebUI completion.'; _se_rtp_error='"Repair action did not reach safe WebUI completion."' ;;
      *) return 1 ;;
    esac
    # Action already loaded the owner-lock path checks. Reuse those even if
    # the progress library was unavailable during Repair.
    merv_owner_lock_parent_prepare "$_se_rtp_path" || return 1
    merv_identity_nonce_next || return 1
    _se_rtp_now=$(date +%s 2>/dev/null || printf '0')
    case "$_se_rtp_now" in ''|*[!0-9]*) _se_rtp_now=0 ;; esac
    (
      cd -P "$_se_rtp_root" && [ "$(pwd -P)" = "$_se_rtp_root" ] || exit 1
      _se_rtp_path="./$MERV_PROGRESS_TOKEN.json"
      [ ! -L "$_se_rtp_path" ] && { [ ! -e "$_se_rtp_path" ] || [ -f "$_se_rtp_path" ]; } || exit 1
      _se_rtp_tmp="$_se_rtp_path.tmp.$MERV_IDENTITY_NONCE.repair-finalize"
      [ ! -L "$_se_rtp_tmp" ] && [ ! -e "$_se_rtp_tmp" ] || exit 1
      umask 077
      set -C
      exec 3>"$_se_rtp_tmp" || exit 1
      {
        printf '{"format_version":2,"token":"%s","action":"%s","label":"Emergency MerVLAN Repair"' \
          "$MERV_PROGRESS_TOKEN" "$_se_repair_action"
        printf ',"state":"%s","mode":"determinate","phase":"%s","current":1,"total":1,"percent":100' \
          "$_se_rtp_state" "$_se_rtp_phase"
        printf ',"message":"%s","error":%s,"started_at":%s,"owner_pid":0,"owner_start":0,"owner_nonce":"dispatcher"' \
          "$_se_rtp_message" "$_se_rtp_error" "$_se_rtp_now"
        printf ',"terminal_state":"%s","updated_at":%s}\n' "$_se_rtp_state" "$_se_rtp_now"
      } >&3 && exec 3>&- &&
        chmod 644 "$_se_rtp_tmp" &&
        [ ! -L "$_se_rtp_path" ] && [ ! -d "$_se_rtp_path" ] &&
        mv -f "$_se_rtp_tmp" "$_se_rtp_path" || { rm -f "$_se_rtp_tmp"; exit 1; }
    ) 2>/dev/null
  }
  _se_worker_pid=""
  _se_worker_start=""
  _se_reconcile_worker() {
    [ -n "${_se_worker_pid:-}" ] || return 0
    # A published worker PID without its authenticated start identity is an
    # unknown lifecycle state; never signal by PID alone.  Because the
    # dispatcher launched this direct child, waiting is a safe way to reap it
    # and establish termination before any lock cleanup is attempted.
    if [ -z "${_se_worker_start:-}" ]; then
      wait "$_se_worker_pid" 2>/dev/null
      _se_worker_pid=""
      return 0
    fi
    if merv_identity_matches "$_se_worker_pid" "$_se_worker_start" 2>/dev/null; then
      kill -TERM "$_se_worker_pid" 2>/dev/null || :
      if [ "$_se_ack_action" = updateref_vlanmgr ]; then
        # A sequential manager reaps Repair or Update before its own exit.
        # Keep the borrowed action owner live through that cleanup.
        wait "$_se_worker_pid" 2>/dev/null || :
        if merv_identity_matches "$_se_worker_pid" "$_se_worker_start" 2>/dev/null; then return 1; fi
        _se_worker_pid=""
        _se_worker_start=""
        return 0
      fi
      _se_n=0
      while [ "$_se_n" -lt 5 ] && merv_identity_matches "$_se_worker_pid" "$_se_worker_start" 2>/dev/null; do
        sleep 1
        _se_n=$((_se_n + 1))
      done
      if merv_identity_matches "$_se_worker_pid" "$_se_worker_start" 2>/dev/null; then
        kill -KILL "$_se_worker_pid" 2>/dev/null || :
        sleep 1
      fi
    fi
    if merv_identity_matches "$_se_worker_pid" "$_se_worker_start" 2>/dev/null; then
      return 1
    fi
    wait "$_se_worker_pid" 2>/dev/null || :
    _se_worker_pid=""
    _se_worker_start=""
    return 0
  }
  _se_signal_handling=0
  _se_signal_status=0
  _se_handle_signal() {
    _se_signal_status="$1"
    [ "${_se_signal_handling:-0}" -eq 0 ] || exit "$_se_signal_status"
    _se_signal_handling=1
    trap - INT TERM
    logger -t "VLANMgr" "handler: action=$_se_key interrupted (rc=$_se_signal_status); stopping before normal completion"
    _se_reconcile_worker
    _se_worker_rc=$?
    _se_sync_discard_stage
    if [ "$_se_worker_rc" -ne 0 ]; then
      logger -t "VLANMgr" "handler: supervised worker identity could not be reconciled; retaining dispatcher locks"
      [ "${_se_repair_deferred:-0}" -eq 1 ] && _se_repair_terminal_progress failed || :
      if [ "$_se_ack_action" = updateref_vlanmgr ]; then
        merv_action_progress_fail "Update worker cleanup is unconfirmed. Review Recovery status."
      fi
      trap - EXIT
      exit 75
    fi
    _se_release_owner_locks
    _se_release_rc=$?
    if [ "$_se_ack_action" = updateref_vlanmgr ]; then
      merv_action_progress_fail "Update was interrupted. Review the VLAN Manager log and Recovery status."
    fi
    [ "${_se_repair_deferred:-0}" -eq 1 ] && _se_repair_terminal_progress failed || :
    if [ "${_se_ack_stage:-0}" -eq 1 ] && [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_discard_staged >/dev/null 2>&1; then
      action_ack_discard_staged "$MERV_PROGRESS_TOKEN" >/dev/null 2>&1 || :
      action_ack_error "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
        '{"local_saved":"unknown","node_sync":"unknown"}' \
        "Settings save interrupted; no success result was published." \
        '["interrupted"]' interrupted >/dev/null 2>&1 || \
        logger -t "VLANMgr" "handler: interruption acknowledgement could not be published"
    fi
    [ "$_se_release_rc" -eq 0 ] || logger -t "VLANMgr" "handler: interrupted action cleanup failed; ownership retained for recovery"
    exit "$_se_signal_status"
  }
  trap '_se_release_owner_locks' EXIT
  trap '_se_handle_signal 130' INT
  trap '_se_handle_signal 143' TERM
  if [ "$_se_ack_action" = updateref_vlanmgr ]; then
    merv_action_progress_init "$MERV_PROGRESS_TOKEN" "$_se_ack_action" "MerVLAN Update" "Starting Update..."
  fi
  # ASUSWRT may mount the JFFS tree with execution disabled even when the
  # executable bit is present.  Invoke the shell workers through BusyBox sh so
  # an action cannot disappear with a bare 126 before it publishes its ack.
  if [ -f "$SCRIPT_PATH" ] &&
     { [ "$_se_auto_sync" -eq 0 ] || [ "$_se_ack_stage" -eq 2 ]; }; then
    # Only workers whose dispatcher actually owns the global lock may inherit
    # the parent-held marker. Observation requests do not own that lock and
    # must let a nested SSH trust probe acquire it itself.
    _se_export_rc=0
    if [ "$_se_global_needed" -eq 1 ]; then
      merv_action_lock_export_child_context || _se_export_rc=1
    else
      merv_action_lock_clear_child_context
    fi
    if [ "$_se_export_rc" -ne 0 ]; then
      # An authenticated child context is part of the launch precondition.
      # Refuse to start any worker when export fails.
      logger -t "VLANMgr" "handler: could not export authenticated global lock context; worker was not launched"
      merv_action_progress_init "${MERV_PROGRESS_TOKEN:-}" "$_se_progress_action" "$_se_key" "Preparing action..."
      merv_action_progress_fail "The action owner context was invalid; no work was started."
      if [ -n "${MERV_PROGRESS_TOKEN:-}" ] && type action_ack_error >/dev/null 2>&1; then
        action_ack_error "$MERV_PROGRESS_TOKEN" "$_se_ack_action" \
          '{"reason":"child-context-export-failed"}' \
          "The action owner context was invalid; no work was started." \
          '["child-context-export-failed"]' child-context-export-failed >/dev/null 2>&1 || :
      fi
      _se_script_rc=75
    else
      MERV_ACTION_ACK_STAGE="$_se_ack_stage"
      if [ -n "$_se_repair_action" ] && [ -n "${MERV_PROGRESS_TOKEN:-}" ] && \
         [ "$_se_global_needed" -eq 1 ] && [ -n "$_se_global_nonce" ]; then
        MERV_REPAIR_DEFER_WEBUI_TERMINAL=v1
        export MERV_REPAIR_DEFER_WEBUI_TERMINAL
        _se_repair_deferred=1
      fi
      export MERV_ACTION_LOCK_PARENT_HELD MERV_ACTION_LOCK_PARENT_PID \
        MERV_ACTION_LOCK_PARENT_START MERV_ACTION_LOCK_PARENT_NONCE \
        MERV_ACTION_ACK_STAGE MERV_REPAIR_DEFER_WEBUI_TERMINAL
      logger -t "VLANMgr" "handler: worker start action=$_se_key token=${MERV_PROGRESS_TOKEN:-none} global=$_se_global_needed"
      # Execute the script as the supervised child itself.  The dispatcher
      # records its authenticated PID/start identity before waiting, allowing
      # signal reconciliation without descendant-wide kills.
      if [ "$_se_ack_stage" -eq 2 ]; then
        ACTION_ACK_PENDING_DIR="$_se_sync_ack_dir" sh "$SCRIPT_PATH" "$@" &
      else
        sh "$SCRIPT_PATH" "$@" &
      fi
      _se_worker_pid=$!
      # lib_action_lock loads lib_identity; use that lightweight, authoritative
      # identity API directly.  merv_proc_start_time is a lib_mervqt wrapper
      # and is intentionally not loaded by this DHCP-sensitive dispatcher.
      _se_worker_start=$(merv_identity_proc_start "$_se_worker_pid" 2>/dev/null || printf '')
      case "$_se_worker_start" in
        ''|*[!0-9]*)
          # Never issue an unauthenticated PID kill.  The direct child is
          # reaped by wait; until that completes the dispatcher retains its
          # locks and cannot publish terminal success.
          wait "$_se_worker_pid" 2>/dev/null
          _se_script_rc=75
          _se_worker_pid=""
          _se_worker_start=""
          ;;
        *)
          wait "$_se_worker_pid" 2>/dev/null
          _se_script_rc=$?
          if [ "$_se_ack_stage" -eq 2 ] && [ "$_se_worker_start" -gt 0 ] 2>/dev/null && [ "$_se_script_rc" -lt 127 ]; then
            _se_sync_worker_reaped=1
          fi
          _se_worker_pid=""
          _se_worker_start=""
          ;;
      esac
    fi
  else
    logger -t "VLANMgr" "handler: missing script ${SCRIPT_PATH##*/}"
    _se_script_rc=1
  fi
  _se_script_rc=${_se_script_rc:-$?}
  _se_worker_result_rc=$_se_script_rc
  [ "$_se_script_rc" -eq 0 ] || logger -t "VLANMgr" "handler: $_se_key script failed (rc=$_se_script_rc)"
  logger -t "VLANMgr" "handler: worker return action=$_se_key token=${MERV_PROGRESS_TOKEN:-none} rc=$_se_script_rc"
  _se_release_owner_locks
  _se_release_rc=$?
  trap - EXIT INT TERM
  logger -t "VLANMgr" "handler: locks released action=$_se_key token=${MERV_PROGRESS_TOKEN:-none} rc=$_se_release_rc"
  _se_ack_finalized=0
  _se_sync_publish_rc=1
  if [ "$_se_sync_ack" -eq 1 ] ||
     { [ "$_se_sync_ack" -eq 2 ] && [ -n "$_se_sync_ack_dir" ] &&
       [ -f "$_se_sync_ack_dir/$MERV_PROGRESS_TOKEN.json" ]; }; then
    _se_ack_finalized=1
    if [ "$_se_ack_stage" -eq 2 ] && [ "$_se_sync_worker_reaped" -eq 1 ] &&
       [ "$_se_release_rc" -eq 0 ]; then
      # Never substitute a generic ACK after any attempt at publication: the
      # per-token copy may already be visible even when a side copy failed.
      _se_sync_publish_stage
      _se_sync_publish_rc=$?
      case "$_se_sync_publish_rc" in
        0|76) ;;
        *) logger -t "VLANMgr" "handler: settled settings Sync acknowledgement unavailable" ;;
      esac
    fi
  fi
  _se_sync_discard_stage
  if [ "$_se_auto_sync" -eq 1 ]; then
    case "$_se_sync_publish_rc" in 0|76) return "$_se_sync_publish_rc" ;; *) return 75 ;; esac
  fi
  _se_save_followup=""
  if [ "$_se_ack_stage" -eq 1 ] && [ -n "${MERV_PROGRESS_TOKEN:-}" ]; then
    if [ "$_se_worker_result_rc" -eq 0 ] && [ "$_se_release_rc" -eq 0 ]; then
      _se_save_stage="$ACTION_ACK_PENDING_DIR/$MERV_PROGRESS_TOKEN.json"
      _se_save_prefix='{"request_token":"'"$MERV_PROGRESS_TOKEN"'","action":"save_vlanmgr","status":'
      # A scoped receipt without the matching token has no immediate wake.
      # Only pre-scope legacy receipts retain the older generic due behavior.
      _se_save_followup=$(awk -v prefix="$_se_save_prefix" -v token="auto.$_se_global_nonce" '
        NR == 1 && index($0, prefix) == 1 && /"local_saved":"1","(public_settings":"failed",")?node_sync":"pending"/ {
          if (index($0, "\"sync_token\":\"" token "\"")) {
            id = $0
            sub(/^.*"obligation_id":"/, "", id)
            sub(/".*$/, "", id)
            if (id ~ /^[0-9.]+$/) result = id
          } else if (index($0, "\"save_scope\":\"") == 0) result = "due"
        }
        END { if (NR == 1) print result }
      ' "$_se_save_stage" 2>/dev/null)
    fi
    if [ "$_se_release_rc" -ne 0 ]; then
      action_ack_discard_staged "$MERV_PROGRESS_TOKEN" >/dev/null 2>&1 || :
      action_ack_error "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
        '{"local_saved":"1","node_sync":"unknown"}' \
        "Settings were saved, but backend lock cleanup failed; recovery is required." \
        '["action-lock-cleanup-failed"]' cleanup-failed >/dev/null 2>&1 || \
        logger -t "VLANMgr" "handler: cleanup-failure acknowledgement could not be published"
      _se_ack_finalized=1
    elif [ "$_se_script_rc" -ne 0 ]; then
      action_ack_discard_staged "$MERV_PROGRESS_TOKEN" >/dev/null 2>&1 || :
      action_ack_error "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
        '{"local_saved":"0","node_sync":"unknown"}' \
        "Settings save worker failed before a terminal result was available." \
        '["save-worker-failed"]' worker-failed >/dev/null 2>&1 || \
        logger -t "VLANMgr" "handler: worker-failure acknowledgement could not be published"
      _se_ack_finalized=1
    elif action_ack_publish_staged "$MERV_PROGRESS_TOKEN" >/dev/null 2>&1; then
      logger -t "VLANMgr" "handler: acknowledgement published action=save_vlanmgr token=${MERV_PROGRESS_TOKEN}"
      _se_ack_finalized=1
    else
      action_ack_error "$MERV_PROGRESS_TOKEN" "save_vlanmgr" \
        '{"local_saved":"1","node_sync":"unknown"}' \
        "Settings were saved, but the correlated acknowledgement could not be published." \
        '["ack-publication-failed"]' ack-publication-failed >/dev/null 2>&1 || \
        logger -t "VLANMgr" "handler: staged Save acknowledgement publication failed"
      _se_ack_finalized=1
    fi
  fi
  if [ "$_se_release_rc" -ne 0 ]; then
    logger -t "VLANMgr" "handler: $_se_key completed with cleanup failure; refusing success"
    if [ "$_se_script_rc" -eq 0 ]; then
      _se_script_rc=75
      if [ "$_se_ack_finalized" -eq 0 ] && type action_ack_error >/dev/null 2>&1 && [ -n "${MERV_PROGRESS_TOKEN:-}" ]; then
        action_ack_error "$MERV_PROGRESS_TOKEN" "$_se_ack_action" '{"reason":"cleanup-failed"}' "Action completed but backend ownership cleanup failed; recovery is required." '[]' cleanup-failed >/dev/null 2>&1 || logger -t "VLANMgr" "handler: cleanup-failure acknowledgement could not be published"
      fi
    fi
  fi
  if [ "${_se_repair_deferred:-0}" -eq 1 ]; then
    if [ "$_se_worker_result_rc" -eq 0 ] && [ "$_se_release_rc" -eq 0 ] && [ "$_se_script_rc" -eq 0 ]; then
      if ! _se_repair_terminal_progress complete; then
        logger -t "VLANMgr" "handler: repair terminal progress publication failed after lock release"
        _se_script_rc=75
      fi
    else
      _se_repair_terminal_progress failed || logger -t "VLANMgr" "handler: repair cleanup-failure progress publication failed"
    fi
  fi
  if [ "$_se_ack_action" = updateref_vlanmgr ]; then
    if [ "$_se_script_rc" -eq 0 ] && [ "$_se_release_rc" -eq 0 ]; then
      merv_action_progress_complete "Update completed."
    else
      merv_action_progress_fail "Update did not complete. Review the VLAN Manager log and Recovery status."
    fi
  fi
  # Correlated Saves wake only their backend-issued obligation. Uncorrelated
  # legacy Saves retain the generic due wake; other scoped follow-ups own it.
  case "${RAW:-}" in
    save_vlanmgr|save_vlanmgr_pgt_*)
      if [ "$_se_script_rc" -eq 0 ] && [ "$_se_release_rc" -eq 0 ] &&
         [ -f "$MERV_BASE/functions/settings_reconcile.sh" ]; then
        [ -n "$MERV_PROGRESS_TOKEN" ] || _se_save_followup=due
        if [ -n "$_se_save_followup" ]; then
          (
            trap - EXIT INT TERM
            unset MERV_ACTION_LOCK_PARENT_HELD MERV_ACTION_LOCK_PARENT_PID \
              MERV_ACTION_LOCK_PARENT_START MERV_ACTION_LOCK_PARENT_NONCE \
              MERV_PROGRESS_TOKEN MERV_ACTION_ACK_STAGE
            exec </dev/null >/dev/null 2>&1
            if [ "$_se_save_followup" = due ]; then
              exec sh "$MERV_BASE/functions/settings_reconcile.sh" due
            fi
            exec sh "$MERV_BASE/functions/settings_reconcile.sh" run-wait \
              "$_se_save_followup" "auto.$_se_global_nonce"
          ) &
        fi
      fi
      ;;
  esac
  return "$_se_script_rc"

        # Still within debounce window — rapid re-fire; skip
        # Outside debounce but within stale threshold — script is still running; skip
        # Older than stale threshold — lock was abandoned by a crashed script; reclaim
      # No stamp file — fall back to pid + created metadata written at acquire
        # window — on a busy router a crashed holder's PID is quickly recycled
        # PID dead or absent — decide purely on lock age.
  # Lock acquired (fresh, or reclaimed above) — record ownership metadata before
}

# ========================================================================== #
# EVENT ROUTER — Dispatch events to appropriate handler functions            #
# ========================================================================== #

# Main event dispatch table: maps TYPE_EVENT patterns to handler scripts
# Each case calls dispatch_if_executable with script path and optional args
# Patterns support wildcards (*) for pattern matching on TYPE or EVENT
case "${TYPE}_${EVENT}" in
  # MerVLAN application handlers (explicit handlers for UI/API calls)
  save_vlanmgr|save_vlanmgr_pgt_*)
    # Save VLAN settings to JSON file (triggered by web form submission)
    dispatch_if_executable "/jffs/addons/mervlan/functions/save_settings.sh"
    ;;
  apply_vlanmgr)
    # Apply configured VLAN settings to system (triggered by "Apply" button)
    dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_manager.sh"
    ;;
  apply_vlanmgr_pgt_*)
    # Progress-token variant; the dispatch helper decodes and exports the
    # token before mervlan_manager.sh is launched.
    dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_manager.sh"
    ;;
  sync_vlanmgr)
    # Sync VLAN configuration to remote nodes (triggered manually)
    dispatch_if_executable "/jffs/addons/mervlan/functions/sync_nodes.sh"
    ;;
  sync_vlanmgr_pgt_*)
    # Progress-token variant; the dispatch helper decodes and exports the
    # token before sync_nodes.sh is launched.
    dispatch_if_executable "/jffs/addons/mervlan/functions/sync_nodes.sh"
    ;;
  syncsettings_vlanmgr)
    # Sync settings only to remote nodes
    dispatch_if_executable "/jffs/addons/mervlan/functions/sync_nodes.sh" --settings-only
    ;;
  syncsettings_vlanmgr_pgt_*)
    # Progress-token variant for settings-only sync
    dispatch_if_executable "/jffs/addons/mervlan/functions/sync_nodes.sh" --settings-only
    ;;
  executenodes_vlanmgr)
    # Execute VLAN Manager workflow on configured nodes (runs execute_nodes.sh)
    dispatch_if_executable "/jffs/addons/mervlan/functions/execute_nodes.sh"
    ;;
  executenodes_vlanmgr_pgt_*)
    # Progress-token variant; execute_nodes.sh owns the aggregate status.
    dispatch_if_executable "/jffs/addons/mervlan/functions/execute_nodes.sh"
    ;;
  executenodesonly_vlanmgr)
    # Execute VLAN Manager workflow on configured nodes (runs execute_nodes.sh)
    dispatch_if_executable "/jffs/addons/mervlan/functions/execute_nodes.sh" nodesonly
    ;;
  executenodesonly_vlanmgr_pgt_*)
    # Progress-token variant; execute_nodes.sh owns the aggregate status.
    dispatch_if_executable "/jffs/addons/mervlan/functions/execute_nodes.sh" nodesonly
    ;;
  genkey_vlanmgr)
    # Generate SSH keys for node communication (triggered during setup)
    dispatch_if_executable "/jffs/addons/mervlan/functions/dropbear_sshkey_gen.sh"
    ;;
  genkey_vlanmgr_pgt_*)
    # Progress-token variant; the key generator owns the status lifecycle.
    dispatch_if_executable "/jffs/addons/mervlan/functions/dropbear_sshkey_gen.sh"
    ;;
  enableservice_vlanmgr)
    # Enable MerVLAN auto-start on boot (triggered by service toggle)
    _action_token="$(get_action_request_token)"
    dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_boot.sh" enable "$_action_token"
    ;;
  enableservice_vlanmgr_vrt_*)
    _action_token="$(get_verified_action_token "${TYPE}_${EVENT}" enableservice_vlanmgr)"
    if [ -n "$_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_boot.sh" enable "$_action_token"
    else
      logger -t "VLANMgr" "handler: rejected enable action with invalid verification token"
    fi
    ;;
  disableservice_vlanmgr)
    # Disable MerVLAN auto-start on boot (triggered by service toggle)
    _action_token="$(get_action_request_token)"
    dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_boot.sh" disable "$_action_token"
    ;;
  disableservice_vlanmgr_vrt_*)
    _action_token="$(get_verified_action_token "${TYPE}_${EVENT}" disableservice_vlanmgr)"
    if [ -n "$_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_boot.sh" disable "$_action_token"
    else
      logger -t "VLANMgr" "handler: rejected disable action with invalid verification token"
    fi
    ;;
  checkservice_vlanmgr)
    # Check MerVLAN service status (triggered by status query)
    dispatch_if_executable "/jffs/addons/mervlan/functions/mervlan_boot.sh" status
    ;;
  collectclients_vlanmgr)
    # Collect client list from router and nodes (triggered by refresh request)
    dispatch_if_executable "/jffs/addons/mervlan/functions/post_apply_worker.sh" request collect
    ;;
  collectclients_vlanmgr_pgt_*)
    # Progress-token variant lets collection publish the SSH trust challenge
    # before any local or node inventory work starts.
    dispatch_if_executable "/jffs/addons/mervlan/functions/post_apply_worker.sh" request collect
    ;;
  clearclilog_vlanmgr)
    # Clear CLI output log file (triggered by Clear button in UI)
    # Uses : to truncate file in place; no script needed
    : > /tmp/mervlan_tmp/logs/cli_output.log 2>/dev/null || :
    logger -t "VLANMgr" "handler: clearclilog_vlanmgr - CLI log truncated"
    ;;
  update_vlanmgr)
    # Update MerVLAN addon from stable channel (triggered by update request)
    dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" update main
    ;;
  updatedev_vlanmgr)
    # Update MerVLAN addon from development channel (triggered by update request)
    dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" update dev
    ;;
  repairmain_vlanmgr|repairmain_vlanmgr_pgt_*)
    # Repair only the main-branch update/runtime components before a separate update.
    dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan_repair.sh" main
    ;;
  repairdev_vlanmgr|repairdev_vlanmgr_pgt_*)
    # Repair only the dev-branch update/runtime components before a separate update.
    dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan_repair.sh" dev
    ;;
  updateref_vlanmgr_*)
    if _encoded_update_request="$(decode_update_ref_action "${TYPE}_${EVENT}")"; then
      IFS='|' read -r _encoded_update_ref _encoded_update_policy _encoded_update_mode _encoded_update_token <<UPDATE_REQUEST
$_encoded_update_request
UPDATE_REQUEST
        logger -t "VLANMgr" "handler: decoded explicit update ref '$_encoded_update_ref' (logs=$_encoded_update_policy)"
        if [ "$_encoded_update_mode" = off ]; then
          dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" update "$_encoded_update_ref" "--logs=$_encoded_update_policy"
        else
          dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan_manager.sh" update "$_encoded_update_ref" "--logs=$_encoded_update_policy" "--repair=$_encoded_update_mode"
        fi
    else
      logger -t "VLANMgr" "handler: rejected invalid encoded update ref from '${TYPE}_${EVENT}'"
    fi
    ;;
  updaterelease_vlanmgr)
    # Legacy transport: the update worker may consult custom_settings.txt only
    # after owning the maintenance lock. Canonical ref actions use the encoded
    # updateref_vlanmgr_* path above and never depend on this fallback.
    dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" update legacy
    ;;
  backupinventory_vlanmgr_*)
    _maint_decoded=$(decode_maintenance_action "${TYPE}_${EVENT}" backupinventory_vlanmgr 0)
    _maint_token=${_maint_decoded%%|*}
    if [ -n "$_maint_decoded" ] && [ -n "$_maint_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" inventory "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed backup inventory action"
    fi
    ;;
  manualbackup_vlanmgr_*)
    _maint_decoded=$(decode_maintenance_action "${TYPE}_${EVENT}" manualbackup_vlanmgr 1)
    _maint_token=${_maint_decoded%%|*}
    _maint_payload=${_maint_decoded#*|}
    if [ -n "$_maint_decoded" ] && maintenance_tag_valid "$_maint_payload"; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" backup create "$_maint_payload" yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed manual backup action"
    fi
    ;;
  deletebackup_vlanmgr_*)
    _maint_action=$(maintenance_archive_action_for_decode deletebackup_vlanmgr "${TYPE}_${EVENT}")
    _maint_decoded=$(decode_maintenance_archive_action "$_maint_action" deletebackup_vlanmgr)
    _maint_token=${_maint_decoded%%|*}
    _maint_payload=${_maint_decoded#*|}
    if [ -n "$_maint_decoded" ] && maintenance_archive_valid "$_maint_payload"; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" backup delete "$_maint_payload" yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed backup deletion action"
    fi
    ;;
  deleteallbackups_vlanmgr_*)
    _maint_decoded=$(decode_maintenance_action "${TYPE}_${EVENT}" deleteallbackups_vlanmgr 0)
    _maint_token=${_maint_decoded%%|*}
    if [ -n "$_maint_decoded" ] && [ -n "$_maint_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" backup delete-all yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed delete-all action"
    fi
    ;;
  restorebackup_vlanmgr_*)
    _maint_action=$(maintenance_archive_action_for_decode restorebackup_vlanmgr "${TYPE}_${EVENT}")
    _maint_decoded=$(decode_maintenance_archive_action "$_maint_action" restorebackup_vlanmgr)
    _maint_token=${_maint_decoded%%|*}
    _maint_payload=${_maint_decoded#*|}
    if [ -n "$_maint_decoded" ] && maintenance_archive_valid "$_maint_payload"; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" restore "$_maint_payload" yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed restore action"
    fi
    ;;
  undorestore_vlanmgr_*)
    _maint_decoded=$(decode_maintenance_action "${TYPE}_${EVENT}" undorestore_vlanmgr 0)
    _maint_token=${_maint_decoded%%|*}
    if [ -n "$_maint_decoded" ] && [ -n "$_maint_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" undo restore yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed Undo Restore action"
    fi
    ;;
  undoupdate_vlanmgr_*)
    _maint_decoded=$(decode_maintenance_action "${TYPE}_${EVENT}" undoupdate_vlanmgr 0)
    _maint_token=${_maint_decoded%%|*}
    if [ -n "$_maint_decoded" ] && [ -n "$_maint_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/update_mervlan.sh" undo update yes "$_maint_token"
    else
      logger -t "VLANMgr" "handler: rejected malformed Undo Update action"
    fi
    ;;
  hwprobe_vlanmgr)
    # Re-run hardware probe to refresh the Hardware profile in settings.json
    _action_token="$(get_action_request_token)"
    dispatch_if_executable "/jffs/addons/mervlan/functions/hw_probe.sh" "$_action_token"
    ;;
  hwprobe_vlanmgr_vrt_*)
    _action_token="$(get_verified_action_token "${TYPE}_${EVENT}" hwprobe_vlanmgr)"
    if [ -n "$_action_token" ]; then
      # Correlated APMO requests receive an explicit action acknowledgement.
      dispatch_if_executable "/jffs/addons/mervlan/functions/hw_probe.sh" "$_action_token"
    else
      logger -t "VLANMgr" "handler: rejected HW probe with invalid verification token"
    fi
    ;;
  macrefresh_vlanmgr)
    # Clear and rebuild the MERV_MAC per-client shield db from a fresh snapshot
    dispatch_if_executable "/jffs/addons/mervlan/functions/mac_refresh.sh"
    ;;
  macrefresh_vlanmgr_pgt_*)
    # Progress-token variant; mac_refresh.sh owns terminal action status.
    dispatch_if_executable "/jffs/addons/mervlan/functions/mac_refresh.sh"
    ;;
  macclientmeta_vlanmgr)
    # Materialize MAC override + client name DBs, re-enforce shield, refresh inventory
    dispatch_if_executable "/jffs/addons/mervlan/functions/mac_client_meta.sh"
    ;;
  macclientmeta_vlanmgr_pgt_*)
    # Progress-token variant; mac_client_meta.sh owns terminal action status.
    dispatch_if_executable "/jffs/addons/mervlan/functions/mac_client_meta.sh"
    ;;
  sshtrustprobe_vlanmgr)
    _trust_action_token="$(get_action_request_token)"
    dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" probe "$_trust_action_token"
    ;;
  sshtrustprobe_vlanmgr_pgt_*_nsl_*)
    _trust_node_slots="$(get_ssh_trust_probe_node_slots "${TYPE}_${EVENT}")"
    _trust_action_token="$(get_progress_action_token "${TYPE}_${EVENT}")"
    if [ -n "$_trust_node_slots" ]; then
      MERV_SSH_TRUST_NODE_SLOTS="$_trust_node_slots"
      export MERV_SSH_TRUST_NODE_SLOTS
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" probe
      unset MERV_SSH_TRUST_NODE_SLOTS
    elif [ -n "$_trust_action_token" ]; then
      action_ack_error "$_trust_action_token" sshtrustprobe_vlanmgr '{"reason":"invalid-node-selection"}' "The SSH trust probe rejected the selected node list." '[]' ssh-trust-invalid >/dev/null 2>&1 || logger -t "VLANMgr" "handler: invalid SSH trust node selection acknowledgement failed"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust probe with invalid selected-node transport"
    fi
    ;;
  sshtrustprobe_vlanmgr_pgt_*)
    dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" probe
    ;;
  sshtrustprobe_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustprobe_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" probe "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust probe with invalid verification token"
    fi
    ;;
  sshtruststatus_vlanmgr)
    _trust_action_token="$(get_action_request_token)"
    dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" status "$_trust_action_token"
    ;;
  sshtruststatus_vlanmgr_pgt_*)
    dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" status
    ;;
  sshtruststatus_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtruststatus_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" status "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust status request with invalid verification token"
    fi
    ;;
  sshtrustenroll_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustenroll_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" enroll "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust enrollment with invalid verification token"
    fi
    ;;
  sshtrustresume_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustresume_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" resume "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust resume with invalid verification token"
    fi
    ;;
  sshtrustrevoke_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustrevoke_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" revoke "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust revocation with invalid verification token"
    fi
    ;;
  sshtrustabort_vlanmgr_vrt_*)
    _trust_action_token="$(get_verified_action_token "${TYPE}_${EVENT}" sshtrustabort_vlanmgr)"
    if [ -n "$_trust_action_token" ]; then
      dispatch_if_executable "/jffs/addons/mervlan/functions/ssh_trust_action.sh" abort "$_trust_action_token"
    else
      logger -t "VLANMgr" "handler: rejected SSH trust abort with invalid verification token"
    fi
    ;;
  # System event handlers (triggered by Asuswrt-Merlin events)
  # Wildcard patterns catch restart_* and service events (wireless, WAN, LAN, NET, FW, NAT, DNS)
  # NOTE: httpd intentionally excluded — httpd restarts don't affect VLANs and cause event floods
  *restart*|*wireless*|*wan*|*lan*|*net*|*firewall*|*nat*|*reload*|*dnsmasq*)
    # Skip httpd events that slip through via *restart* pattern
    case "$COMBINED_NORM" in
      *httpd*) 
        logger -t "VLANMgr" "handler: skipping httpd event ${COMBINED_NORM} (excluded)"
        exit 0
        ;;
    esac

    # Handler-level debounce for system events (prevents heal storms from rc event floods)
    HEAL_STAMP="$LOCKDIR/heal_event.last"
    HEAL_WINDOW="$MERV_HEAL_EVENT_DEBOUNCE"
    now="$(date +%s 2>/dev/null || echo 0)"
    last="$(cat "$HEAL_STAMP" 2>/dev/null || echo 0)"
    case "$last" in ''|*[!0-9]*) last=0 ;; esac
    if [ $((now - last)) -lt "$HEAL_WINDOW" ]; then
      logger -t "VLANMgr" "handler: heal_event debounced (window=${HEAL_WINDOW}s) for ${COMBINED_NORM}"
      exit 0
    fi
    printf '%s\n' "$now" >"$HEAL_STAMP" 2>/dev/null || :

    # Inline shield re-link: runs synchronously in the event handler (~50ms)
    # BEFORE the fire-and-forget sleep delay. Closes the ~3-8s unprotected
    # window between rc flushing ebtables and heal_event.sh's first tick.
    # Only re-links jump rules for existing chains — never creates chains
    # (chain creation and DROP rule rebuild remain heal_event.sh's job).
    # BusyBox-safe: chain name patterns don't start with '-', no grep flag clash.
    if type ebtables >/dev/null 2>&1; then
      # Proactive DHCP gate: block DHCP DISCOVER/REQUEST in br0 while
      # re-linking MERV_QT/MERV_MAC jump rules. Closes the ~2ms re-link
      # window where FORWARD has no chain jump but per-interface DROP rules
      # are intact (orphan state). Transient — removed after re-link.
      # Remove any stale gate first so duplicate rules never accumulate.
      ebtables -t filter -D FORWARD -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
      ebtables -t filter -D INPUT -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
      ebtables -t filter -I FORWARD -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
      ebtables -t filter -I INPUT -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
      for _se_chain in MERV_QT MERV_MAC; do
        if ebtables -t filter -L "$_se_chain" >/dev/null 2>&1; then
          ebtables -t filter -L FORWARD 2>/dev/null | grep -qF "$_se_chain" || \
            ebtables -t filter -I FORWARD -j "$_se_chain" 2>/dev/null || true
          ebtables -t filter -L INPUT 2>/dev/null | grep -qF "$_se_chain" || \
            ebtables -t filter -I INPUT -j "$_se_chain" 2>/dev/null || true
        fi
      done
      ebtables -t filter -D FORWARD -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
      ebtables -t filter -D INPUT -p IPv4 --ip-proto udp --ip-dport 67 \
        --logical-in br0 -j DROP 2>/dev/null || true
    fi

    # Fire-and-forget heal so rc can continue applying its own changes.
    # Wireless events use delay=0: heal_event.sh has a pre-entry wait loop
    # that actively polls for restart activity instead of a blind sleep.
    # All other system events keep the default delay so they fire after the
    # relevant service has had time to begin its work.
    case "$COMBINED_NORM" in
      *wireless*|*restart_wl*|*wl_restart*|*wl_start*|*wl_stop*)
        _se_heal_delay=0
        ;;
      *)
        _se_heal_delay="$MERV_HEAL_DELAY"
        ;;
    esac
    logger -t "VLANMgr" "handler: queued heal_event ${COMBINED_NORM} (async, delay=${_se_heal_delay}s)"
    (
      sleep "$_se_heal_delay"
      /jffs/addons/mervlan/functions/heal_event.sh "$COMBINED_NORM"
    ) >/dev/null 2>&1 &
    ;;
  *)
    # Unknown event: no matching handler found
    logger -t "VLANMgr" "handler: no match for ${TYPE}_${EVENT}, ignoring"
    ;;
esac

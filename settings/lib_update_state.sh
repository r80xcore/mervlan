#!/bin/sh
# ============================================================================ #
# MerVLAN Update lifecycle state and maintenance-quiesce helpers             #
# ============================================================================ #
# This file stores only small, non-secret phase metadata. It is deliberately
# separate from the addon's real backup archives and never copies a source
# tree to the router.

[ -n "${LIB_UPDATE_STATE_LOADED:-}" ] && return 0 2>/dev/null

: "${MERV_STATE_ROOT:=/jffs/addons/mervlan_state}"
: "${MERV_UPDATE_JOURNAL:=$MERV_STATE_ROOT/update.journal}"
: "${MERV_UPDATE_QUIESCE_FILE:=$MERV_STATE_ROOT/update.quiesce}"

# The Update journal is policy, but live maintenance ownership is still the
# canonical v2 owner record.  Load it here so every Update-aware entry point
# uses the same authenticated predicate rather than reimplementing a flag
# check.  A missing/invalid library fails closed for maintenance contexts.
[ -n "${LIB_OWNER_LOCK_LOADED:-}" ] ||
  [ ! -r "${MERV_BASE:-/jffs/addons/mervlan}/settings/lib_owner_lock.sh" ] ||
  . "${MERV_BASE:-/jffs/addons/mervlan}/settings/lib_owner_lock.sh"

merv_update_state_path_valid() {
  local _mus_path="${1:-}"
  case "$MERV_STATE_ROOT" in
    /*) : ;;
    *) return 1 ;;
  esac
  case "$MERV_STATE_ROOT" in
    ''|*..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;;
    *) : ;;
  esac
  case "$_mus_path" in
    "$MERV_STATE_ROOT/update.journal"|"$MERV_STATE_ROOT/update.quiesce") : ;;
    *) return 1 ;;
  esac
  _mus_current=/
  _mus_rest=${MERV_STATE_ROOT#/}
  while [ -n "$_mus_rest" ]; do
    case "$_mus_rest" in
      */*) _mus_component=${_mus_rest%%/*}; _mus_rest=${_mus_rest#*/} ;;
      *) _mus_component=$_mus_rest; _mus_rest='' ;;
    esac
    case "$_mus_component" in ''|.|..) return 1 ;; esac
    _mus_current="$_mus_current$_mus_component"
    if ls -ld "$_mus_current" >/dev/null 2>&1; then
      [ ! -L "$_mus_current" ] && [ -d "$_mus_current" ] || return 1
    fi
    _mus_current="$_mus_current/"
  done
  return 0
}

merv_update_state_parent_prepare() {
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" || return 1
  _mus_current=/
  _mus_rest=${MERV_STATE_ROOT#/}
  while [ -n "$_mus_rest" ]; do
    case "$_mus_rest" in
      */*) _mus_component=${_mus_rest%%/*}; _mus_rest=${_mus_rest#*/} ;;
      *) _mus_component=$_mus_rest; _mus_rest='' ;;
    esac
    _mus_current="$_mus_current$_mus_component"
    if ! ls -ld "$_mus_current" >/dev/null 2>&1; then
      mkdir "$_mus_current" 2>/dev/null || return 1
    fi
    [ ! -L "$_mus_current" ] && [ -d "$_mus_current" ] || return 1
    _mus_current="$_mus_current/"
  done
  return 0
}

merv_update_state_absent_authoritative() {
  _mus_absent_path="${1:-}"
  ls -ld "$_mus_absent_path" >/dev/null 2>&1 && return 1
  _mus_absent_parent=${_mus_absent_path%/*}
  [ -n "$_mus_absent_parent" ] || _mus_absent_parent=/
  # A first modern maintenance run may legitimately have no durable-state
  # root yet (for example, an exact v0.53.15 installation).  Walk to the
  # nearest existing ancestor without following links; absence is authoritative
  # when that ancestor is a readable/searchable directory.  An existing but
  # unsafe component remains an obstruction and is never treated as absent.
  while [ -n "$_mus_absent_parent" ]; do
    if ls -ld "$_mus_absent_parent" >/dev/null 2>&1; then
      [ ! -L "$_mus_absent_parent" ] && [ -d "$_mus_absent_parent" ] &&
        [ -r "$_mus_absent_parent" ] && [ -x "$_mus_absent_parent" ]
      return $?
    fi
    [ "$_mus_absent_parent" != / ] || return 1
    _mus_absent_parent=${_mus_absent_parent%/*}
    [ -n "$_mus_absent_parent" ] || _mus_absent_parent=/
  done
  return 1
}

# Ordinary direct maintenance admission is not recovery authorization.  The
# canonical owner must be followed by a complete Update-state classification:
# any active/malformed/unobservable journal or quiesce marker blocks, and a
# completed journal is safe only when every recorded transaction tree is gone.
merv_update_direct_admission_gate() {
  local _mudag_quiesce_rc _mudag_journal_rc _mudag_key _mudag_path

  merv_update_quiesce_state
  _mudag_quiesce_rc=$?
  case "${MERV_UPDATE_QUIESCE_STATE:-unknown}" in
    absent) [ "$_mudag_quiesce_rc" -eq 1 ] || return 1 ;;
    *) return 1 ;;
  esac

  merv_update_journal_state
  _mudag_journal_rc=$?
  case "${MERV_UPDATE_JOURNAL_STATE:-unknown}" in
    absent)
      [ "$_mudag_journal_rc" -eq 1 ] || return 1
      return 0
      ;;
    completed)
      [ "$_mudag_journal_rc" -eq 0 ] || return 1
      ;;
    *) return 1 ;;
  esac

  # These are the durable trees that can still contain the previous
  # transaction's source or rollback projection.  Archives and diagnostics
  # are not ownership authority; recorded stage/original trees are.
  for _mudag_key in stage_path original_path jffs_stage_path jffs_old_path; do
    _mudag_path=$(merv_update_journal_get "$_mudag_key" none 2>/dev/null) || return 1
    case "$_mudag_path" in
      none|'') continue ;;
      /*) ;;
      *) return 1 ;;
    esac
    case "$_mudag_path" in
      *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;;
    esac
    if ls -ld "$_mudag_path" >/dev/null 2>&1; then
      [ ! -L "$_mudag_path" ] && [ -d "$_mudag_path" ] || return 1
      return 1
    fi
    merv_update_state_absent_authoritative "$_mudag_path" || return 1
  done
  return 0
}

merv_update_state_value() {
  # Journal values are one-line metadata. Reject control characters and the
  # delimiter so a malformed branch/path cannot change the journal grammar.
  local _mus_value="${1:-}"
  _mus_value=$(printf '%s' "$_mus_value" | tr ' ' '_')
  case "$_mus_value" in
    *[!A-Za-z0-9._:/-]*) return 1 ;;
  esac
  printf '%s' "$_mus_value"
}

# Human-readable failure detail is diagnostic data, unlike structural journal
# fields such as paths, refs, phases, and ownership identifiers. Encode it to
# the journal's one-line grammar instead of weakening that grammar globally.
merv_update_journal_detail_value() {
  local _mujdv_value
  _mujdv_value=$(printf '%s' "${1:-none}" | LC_ALL=C tr -c 'A-Za-z0-9._:/-' '_' | cut -c 1-160)
  [ -n "$_mujdv_value" ] || _mujdv_value=none
  printf '%s' "$_mujdv_value"
}

# Format 2 deliberately has no legacy run_id or phase. An older boot
# wrapper cannot extract an installer-recovery credential from this record.
merv_update_legacy_journal_path() {
  local header
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" || return 1
  merv_update_state_absent_authoritative "$MERV_UPDATE_JOURNAL" && return 0
  [ ! -L "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_JOURNAL" ] &&
  IFS= read -r header <"$MERV_UPDATE_JOURNAL" || return 1
  if grep -q '^combined_run=' "$MERV_UPDATE_JOURNAL"; then return 1; fi
  case "$header" in format=1) return 0 ;; format=*) return 1 ;; esac
  [ "$(grep -c '^format=' "$MERV_UPDATE_JOURNAL")" = 1 ] && grep -qx 'format=1' "$MERV_UPDATE_JOURNAL"
}

# Read one bounded snapshot. Canonical order rejects duplicate, missing and
# unexpected keys, including a legacy run_id alongside a combined run.
merv_update_combined_read() {
  local file="$1" bytes record state run tmp archive backup digest meta pid start nonce activation
  [ ! -L "$file" ] && [ -f "$file" ] || return 1
  bytes=$(wc -c <"$file") || return 1
  [ "$bytes" -gt 0 ] && [ "$bytes" -le 4096 ] || return 1
  [ "$(tr -d '\000' <"$file" | wc -c)" = "$bytes" ] || return 1
  [ "$(wc -l <"$file" | tr -d '[:space:]')" = 12 ] || return 1
  record=$(LC_ALL=C awk '
    BEGIN {
      split("format combined_run state tmp_base archive_sha256 backup_id backup_sha256 backup_meta_sha256 owner_pid owner_start owner_nonce activation_started", keys, " ")
    }
    {
      prefix = keys[NR] "="
      value = substr($0, length(prefix) + 1)
      if (NR > 12 || index($0, prefix) != 1 || value !~ /^[A-Za-z0-9_.:\/-]+$/) exit 2
      v[NR] = value
    }
    END {
      if (NR != 12 || v[1] != "2" || v[2] !~ /^[A-Za-z0-9_.-]+$/ || length(v[2]) > 120 ||
          v[4] !~ /^\/[A-Za-z0-9_.\/-]+$/ || v[4] ~ /\/\.|\.\.|\/\// || length(v[4]) > 512 ||
          v[6] !~ /^mervlan\.backup\.[A-Za-z0-9_-]+\.tar\.gz$/ || length(v[6]) > 120 ||
          v[9] !~ /^[1-9][0-9]*$/ || v[10] !~ /^[1-9][0-9]*$/ || length(v[9]) > 10 || length(v[10]) > 20 ||
          v[11] !~ /^[A-Za-z0-9_.:-]+$/ || length(v[11]) > 160) exit 2
      suffix = "/updates." v[9]
      if (substr(v[4], length(v[4]) - length(suffix) + 1) != suffix) exit 2
      for (i = 5; i <= 8; i++) if (i != 6 && (length(v[i]) != 64 || v[i] !~ /^[0-9a-f]+$/)) exit 2
      flags = v[3] ":" v[12]
      if (flags !~ /^(prepared|publication-possible|repair-verified):0$/ &&
          flags !~ /^(activation-started|target-committed):1$/ && flags !~ /^(recovery-required|reconciled):[01]$/) exit 2
      printf "%s|%s", v[3], v[2]
      for (i = 4; i <= 12; i++) printf "|%s", v[i]
      printf "\n"
    }' "$file") || return 1
  IFS='|' read -r state run tmp archive backup digest meta pid start nonce activation <<MERV_UPDATE_RECORD
$record
MERV_UPDATE_RECORD
  MERV_UPDATE_COMBINED_STATE=$state
  MERV_UPDATE_COMBINED_RUN=$run
  MERV_UPDATE_COMBINED_TMP=$tmp
  MERV_UPDATE_COMBINED_BACKUP_ID=$backup
  MERV_UPDATE_COMBINED_BACKUP_SHA256=$digest
  MERV_UPDATE_COMBINED_META_SHA256=$meta
  MERV_UPDATE_COMBINED_BINDING="$run|$tmp|$archive|$backup|$digest|$meta|$pid|$start|$nonce"
  MERV_UPDATE_JOURNAL_ACTIVATION=$activation
}

merv_update_combined_owner_valid() {
  local lock stat
  # A shell subshell can inherit $$ but is not the canonical writer.
  IFS= read -r stat </proc/self/stat && [ "${stat%% *}" = "$$" ] &&
  [ "${MERV_UPDATE_OWNER_PID:-}" = "$$" ] && merv_update_owner_context_valid &&
  lock=$(merv_update_maintenance_lock_path) &&
  [ ! -L "$lock/owner" ] && [ -f "$lock/owner" ] && merv_update_quiesce_active &&
  [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$1" ]
}

merv_update_combined_hash() {
  local value
  [ ! -L "$1" ] && [ -f "$1" ] && [ -s "$1" ] || return 1
  if type sha256sum >/dev/null 2>&1; then
    value=$(sha256sum "$1") || return 1
    printf '%s\n' "${value%% *}"
  else
    value=$(openssl dgst -sha256 "$1" 2>/dev/null) || return 1
    printf '%s\n' "${value##* }"
  fi
}

# Dormant state primitive. Callers own semantic proof for each milestone.
# A failed sync after rename leaves the new state in place and returns failure.
merv_update_combined_transition() {
  [ "$#" = 7 ] || return 1
  local next="$1" run="$2" tmp="$3" archive="$4" backup="$5" digest="$6" meta="$7"
  local previous binding activation=0 candidate snapshot bytes backup_root backup_path
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" &&
  [ ! -L "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_JOURNAL" ] || return 1
  bytes=$(wc -c <"$MERV_UPDATE_JOURNAL") || return 1
  [ "$bytes" -gt 0 ] && [ "$bytes" -le 4096 ] || return 1
  snapshot=$(cat "$MERV_UPDATE_JOURNAL") || return 1
  merv_update_combined_owner_valid "$run" && merv_update_journal_active || return 1
  binding="$run|$tmp|$archive|$backup|$digest|$meta|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE"
  if [ "$MERV_UPDATE_JOURNAL_FORMAT" = 2 ]; then
    previous=$MERV_UPDATE_COMBINED_STATE
    activation=$MERV_UPDATE_JOURNAL_ACTIVATION
    [ "$binding" = "$MERV_UPDATE_COMBINED_BINDING" ] || return 1
  else
    previous=legacy
    [ "$(merv_update_journal_get phase '')" = backup ] &&
    [ "$(merv_update_journal_get run_id '')" = "$run" ] &&
    [ "$(merv_update_journal_get tmp_base '')" = "$tmp" ] &&
    [ "$(merv_update_journal_get archive_path '')" = "$tmp/mervlan.tar.gz" ] &&
    [ "$(merv_update_journal_get original_path '')" = "$tmp/original" ] &&
    [ "$(merv_update_journal_get stage_path '')" = "$tmp/stage" ] &&
    [ "$(merv_update_journal_get detail '')" = "${MERVLAN_BACKUP_DIR:-/jffs/addons/mervlan_backups}/$backup" ] &&
    [ "$(merv_update_journal_get backup_ready ''):$(merv_update_journal_get quiesced ''):$(merv_update_journal_get activation_started ''):$(merv_update_journal_get nodes_touched '')" = 1:1:0:0 ] || return 1
  fi
  case "$previous:$next" in
    legacy:prepared|prepared:publication-possible|publication-possible:repair-verified) ;;
    repair-verified:activation-started) activation=1 ;;
    prepared:recovery-required|publication-possible:recovery-required|repair-verified:recovery-required|activation-started:recovery-required) ;;
    activation-started:reconciled|recovery-required:reconciled|activation-started:target-committed) ;;
    *) return 1 ;;
  esac
  backup_root=${MERVLAN_BACKUP_DIR:-/jffs/addons/mervlan_backups}
  backup_path=$backup_root/$backup
  case "${MERV_UPDATE_STATE_SEQ:-0}" in 0[0-9]*|*[!0-9]*|?????????*) return 1 ;; esac
  MERV_UPDATE_STATE_SEQ=$((${MERV_UPDATE_STATE_SEQ:-0} + 1))
  candidate="$MERV_UPDATE_JOURNAL.tmp.$$.$MERV_UPDATE_STATE_SEQ"
  (umask 077; set -C
    printf 'format=2\ncombined_run=%s\nstate=%s\ntmp_base=%s\narchive_sha256=%s\nbackup_id=%s\nbackup_sha256=%s\nbackup_meta_sha256=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nactivation_started=%s\n' \
      "$run" "$next" "$tmp" "$archive" "$backup" "$digest" "$meta" \
      "$$" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" "$activation" >"$candidate"
  ) || return 1
  (merv_update_combined_read "$candidate" && [ "$MERV_UPDATE_COMBINED_BINDING" = "$binding" ] &&
  [ "$MERV_UPDATE_COMBINED_STATE" = "$next" ] && [ "$MERV_UPDATE_JOURNAL_ACTIVATION" = "$activation" ]) &&
  merv_owner_lock_path_chain_safe "$backup_root" && merv_owner_lock_path_chain_safe "$tmp" &&
  [ "$(merv_update_combined_hash "$tmp/mervlan.tar.gz")" = "$archive" ] &&
  [ "$(merv_update_combined_hash "$backup_path")" = "$digest" ] &&
  [ "$(merv_update_combined_hash "$backup_path.meta")" = "$meta" ] &&
  sync && merv_update_combined_owner_valid "$run" &&
  [ ! -L "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_JOURNAL" ] &&
  [ "$(cat "$MERV_UPDATE_JOURNAL")" = "$snapshot" ] &&
  mv -f "$candidate" "$MERV_UPDATE_JOURNAL" && sync &&
  merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_FORMAT" = 2 ] &&
  [ "$MERV_UPDATE_COMBINED_STATE" = "$next" ] && [ "$MERV_UPDATE_COMBINED_BINDING" = "$binding" ] &&
  [ "$MERV_UPDATE_JOURNAL_ACTIVATION" = "$activation" ] && merv_update_combined_owner_valid "$run"
}

merv_update_journal_write() {
  local _muj_run="$1" _muj_phase="$2" _muj_ref="$3"
  local _muj_boot="$4" _muj_backup="$5" _muj_quiesced="$6"
  local _muj_activation="$7" _muj_nodes="$8" _muj_detail="$9"
  local _muj_tmp_base="${10:-none}" _muj_archive="${11:-none}"
  local _muj_stage="${12:-none}" _muj_original="${13:-none}"
  local _muj_jffs_stage="${14:-none}" _muj_jffs_old="${15:-none}"
  local _muj_old_version="${16:-unknown}" _muj_new_version="${17:-unknown}"
  local _muj_tmp

  merv_update_legacy_journal_path || return 1
  [ -n "$_muj_run" ] && [ -n "$_muj_phase" ] || return 1
  _muj_run=$(merv_update_state_value "$_muj_run") || return 1
  _muj_phase=$(merv_update_state_value "$_muj_phase") || return 1
  _muj_ref=$(merv_update_state_value "${_muj_ref:-unknown}") || return 1
  _muj_boot=$(merv_update_state_value "${_muj_boot:-0}") || return 1
  _muj_backup=$(merv_update_state_value "${_muj_backup:-0}") || return 1
  _muj_quiesced=$(merv_update_state_value "${_muj_quiesced:-0}") || return 1
  _muj_activation=$(merv_update_state_value "${_muj_activation:-0}") || return 1
  _muj_nodes=$(merv_update_state_value "${_muj_nodes:-0}") || return 1
  _muj_detail=$(merv_update_journal_detail_value "${_muj_detail:-none}") || return 1
  _muj_tmp_base=$(merv_update_state_value "${_muj_tmp_base:-none}") || return 1
  _muj_archive=$(merv_update_state_value "${_muj_archive:-none}") || return 1
  _muj_stage=$(merv_update_state_value "${_muj_stage:-none}") || return 1
  _muj_original=$(merv_update_state_value "${_muj_original:-none}") || return 1
  _muj_jffs_stage=$(merv_update_state_value "${_muj_jffs_stage:-none}") || return 1
  _muj_jffs_old=$(merv_update_state_value "${_muj_jffs_old:-none}") || return 1
  _muj_old_version=$(merv_update_state_value "${_muj_old_version:-unknown}") || return 1
  _muj_new_version=$(merv_update_state_value "${_muj_new_version:-unknown}") || return 1
  merv_update_state_parent_prepare || return 1
  chmod 700 "$MERV_STATE_ROOT" 2>/dev/null || return 1
  : "${MERV_UPDATE_STATE_SEQ:=0}"
  MERV_UPDATE_STATE_SEQ=$((MERV_UPDATE_STATE_SEQ + 1))
  _muj_tmp="$MERV_UPDATE_JOURNAL.tmp.$$.$MERV_UPDATE_STATE_SEQ"
  ( umask 077
    {
      printf 'format=1\n'
      printf 'run_id=%s\n' "$_muj_run"
      printf 'phase=%s\n' "$_muj_phase"
      printf 'ref=%s\n' "$_muj_ref"
      printf 'boot_enabled=%s\n' "$_muj_boot"
      printf 'backup_ready=%s\n' "$_muj_backup"
      printf 'quiesced=%s\n' "$_muj_quiesced"
      printf 'activation_started=%s\n' "$_muj_activation"
      printf 'nodes_touched=%s\n' "$_muj_nodes"
      printf 'detail=%s\n' "$_muj_detail"
      printf 'tmp_base=%s\n' "$_muj_tmp_base"
      printf 'archive_path=%s\n' "$_muj_archive"
      printf 'stage_path=%s\n' "$_muj_stage"
      printf 'original_path=%s\n' "$_muj_original"
      printf 'jffs_stage_path=%s\n' "$_muj_jffs_stage"
      printf 'jffs_old_path=%s\n' "$_muj_jffs_old"
      printf 'old_version=%s\n' "$_muj_old_version"
      printf 'new_version=%s\n' "$_muj_new_version"
      printf 'updated_epoch=%s\n' "$(date +%s 2>/dev/null || printf '0')"
    } > "$_muj_tmp"
  ) 2>/dev/null || { rm -f "$_muj_tmp" 2>/dev/null || :; return 1; }
  chmod 600 "$_muj_tmp" 2>/dev/null || { rm -f "$_muj_tmp" 2>/dev/null || :; return 1; }
  mv -f "$_muj_tmp" "$MERV_UPDATE_JOURNAL" 2>/dev/null || {
    rm -f "$_muj_tmp" 2>/dev/null || :
    return 1
  }
  return 0
}

merv_update_journal_get() {
  local _muj_key="$1" _muj_default="${2:-}"
  merv_update_legacy_journal_path || { printf '%s' "$_muj_default"; return 1; }
  [ ! -L "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_JOURNAL" ] || { printf '%s' "$_muj_default"; return 1; }
  _muj_value=$(sed -n "s/^${_muj_key}=//p" "$MERV_UPDATE_JOURNAL" 2>/dev/null | tail -n 1)
  [ -n "$_muj_value" ] || _muj_value="$_muj_default"
  printf '%s' "$_muj_value"
}

merv_update_journal_active() {
  merv_update_journal_state
  [ "${MERV_UPDATE_JOURNAL_STATE:-absent}" = active ]
}

merv_update_journal_requires_safe_boot() {
  merv_update_quiesce_state
  case "${MERV_UPDATE_QUIESCE_STATE:-absent}" in active|malformed) return 0 ;; esac
  merv_update_journal_state
  case "${MERV_UPDATE_JOURNAL_STATE:-absent}" in
    malformed) return 0 ;;
    active)
      [ "${MERV_UPDATE_JOURNAL_QUIESCED:-0}" = "1" ] ||
        [ "${MERV_UPDATE_JOURNAL_ACTIVATION:-0}" = "1" ]
      ;;
    *) return 1 ;;
  esac
}

# A completed journal is harmless when its quiesce marker is absent. Every
# other existing journal must be strictly parseable before it can be classified
# as pre-activation and therefore safe to leave behind after a dead owner.
merv_update_journal_state() {
  local header
  MERV_UPDATE_JOURNAL_FORMAT=
  MERV_UPDATE_COMBINED_STATE=
  MERV_UPDATE_JOURNAL_STATE=absent
  MERV_UPDATE_JOURNAL_QUIESCED=0
  MERV_UPDATE_JOURNAL_ACTIVATION=0
  [ ! -L "$MERV_UPDATE_JOURNAL" ] || {
    MERV_UPDATE_JOURNAL_STATE=malformed
    return 2
  }
  merv_update_state_path_valid "$MERV_UPDATE_JOURNAL" || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
  merv_update_state_absent_authoritative "$MERV_UPDATE_JOURNAL" && return 1
  [ -f "$MERV_UPDATE_JOURNAL" ] || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
  IFS= read -r header <"$MERV_UPDATE_JOURNAL" || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
  case "$header" in
    format=2)
      merv_update_combined_read "$MERV_UPDATE_JOURNAL" || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
      MERV_UPDATE_JOURNAL_FORMAT=2
      case "$MERV_UPDATE_COMBINED_STATE" in
        reconciled) MERV_UPDATE_JOURNAL_STATE=completed ;;
        *) MERV_UPDATE_JOURNAL_STATE=active; MERV_UPDATE_JOURNAL_QUIESCED=1 ;;
      esac
      return 0 ;;
    *) ;;
  esac
  _mujs_lines=$(wc -l < "$MERV_UPDATE_JOURNAL" 2>/dev/null | tr -d '[:space:]')
  [ "$_mujs_lines" = "19" ] || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
  _mujs_seen=""
  _mujs_format="" _mujs_phase="" _mujs_quiesced="" _mujs_activation=""
  for _mujs_key in format run_id phase ref boot_enabled backup_ready quiesced activation_started nodes_touched detail tmp_base archive_path stage_path original_path jffs_stage_path jffs_old_path old_version new_version updated_epoch; do
    _mujs_count=$(grep -c "^${_mujs_key}=" "$MERV_UPDATE_JOURNAL" 2>/dev/null)
    [ "$_mujs_count" = "1" ] || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
    _mujs_value=$(sed -n "s/^${_mujs_key}=//p" "$MERV_UPDATE_JOURNAL" 2>/dev/null)
    merv_update_state_value "$_mujs_value" >/dev/null || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
    case "$_mujs_key" in
      format) _mujs_format=$_mujs_value ;;
      phase) _mujs_phase=$_mujs_value ;;
      quiesced) _mujs_quiesced=$_mujs_value ;;
      activation_started) _mujs_activation=$_mujs_value ;;
    esac
  done
  [ "$_mujs_format" = "1" ] || { MERV_UPDATE_JOURNAL_STATE=malformed; return 2; }
  case "$_mujs_phase" in completed|workspace|quiescing|quiesced|preflight|downloading|extracting|staged|durable-backup|backup|quiesced-guards-released|activation-started|activated|public-refresh|main-verified|node-sync|finalization-failed|failed-*) ;; *) MERV_UPDATE_JOURNAL_STATE=malformed; return 2 ;; esac
  case "$_mujs_quiesced:$_mujs_activation" in 0:0|0:1|1:0|1:1) ;; *) MERV_UPDATE_JOURNAL_STATE=malformed; return 2 ;; esac
  MERV_UPDATE_JOURNAL_FORMAT=1
  MERV_UPDATE_JOURNAL_QUIESCED=$_mujs_quiesced
  MERV_UPDATE_JOURNAL_ACTIVATION=$_mujs_activation
  case "$_mujs_phase" in completed) MERV_UPDATE_JOURNAL_STATE=completed ;; *) MERV_UPDATE_JOURNAL_STATE=active ;; esac
  return 0
}

merv_update_maintenance_lock_path() {
  if [ "${MERV_RECOVERY_DELEGATION:-0}" = "1" ] &&
    [ -n "${MERVLAN_RECOVERY_LOCK_OVERRIDE:-}" ]; then
    printf '%s\n' "$MERVLAN_RECOVERY_LOCK_OVERRIDE"
  else
    printf '%s\n' "${MERVLAN_MAINTENANCE_LOCK_OVERRIDE:-${MERV_UPDATE_MAINTENANCE_LOCK:-${LOCKDIR:-/tmp/mervlan_tmp/locks}/mervlan_maintenance.lock}}"
  fi
}

# Return the maintenance lock's non-following lifecycle classification.  A
# dangling symlink or regular-file obstruction must not disappear behind
# `[ -e ]` (which follows links); only a verified absent path, or a complete
# owner proven dead/reused by the canonical owner classifier, is safe to treat
# as idle.  Output is intentionally a small enum so callers never log owner
# metadata or paths.
merv_update_maintenance_lock_state() {
  local _muls_lock _muls_parent _muls_state
  _muls_lock=$(merv_update_maintenance_lock_path 2>/dev/null) || {
    printf 'unknown'
    return 1
  }
  [ -n "$_muls_lock" ] || { printf 'unknown'; return 1; }
  if type merv_owner_lock_path_chain_safe >/dev/null 2>&1; then
    merv_owner_lock_path_chain_safe "$_muls_lock" || {
      printf 'unknown'
      return 1
    }
  fi

  # Probe the object itself without following it.  A failed probe is absent
  # only when its parent is readable/searchable; otherwise the state is
  # unverifiable and remains blocking.
  if ! ls -ld "$_muls_lock" >/dev/null 2>&1; then
    _muls_parent=${_muls_lock%/*}
    if [ -d "$_muls_parent" ] && [ -r "$_muls_parent" ] &&
       [ -x "$_muls_parent" ]; then
      printf 'absent'
    else
      printf 'unknown'
      return 1
    fi
    return 0
  fi
  if [ -L "$_muls_lock" ] || [ ! -d "$_muls_lock" ]; then
    printf 'unknown'
    return 0
  fi

  if type merv_owner_lock_state >/dev/null 2>&1; then
    _muls_state=$(merv_owner_lock_state "$_muls_lock" 2>/dev/null || printf 'unknown')
    case "$_muls_state" in
      absent|dead|reused|live|unknown|malformed|incomplete-grace|incomplete-expired|incomplete-unknown)
        printf '%s' "$_muls_state"
        ;;
      *)
        printf 'unknown'
        ;;
    esac
    return 0
  fi
  if type merv_lock_state >/dev/null 2>&1; then
    _muls_state=$(merv_lock_state "$_muls_lock" 2>/dev/null || printf 'unknown')
    case "$_muls_state" in
      absent) printf 'absent' ;;
      stale) printf 'dead' ;;
      active) printf 'live' ;;
      *) printf 'unknown' ;;
    esac
    return 0
  fi
  printf 'unknown'
  return 1
}

# A live Update child must present the exact canonical owner tuple.  In
# particular, MERV_UPDATE_OWNER alone is only an unauthenticated hint and
# never permits a mutating entry point to bypass maintenance quiescence.
merv_update_owner_context_valid() {
  local _muoc_lock _muoc_state
  [ "${MERV_UPDATE_OWNER:-0}" = "1" ] || return 1
  type merv_owner_v2_positive_uint >/dev/null 2>&1 || return 1
  type merv_owner_v2_nonce_valid >/dev/null 2>&1 || return 1
  type merv_owner_v2_matches >/dev/null 2>&1 || return 1
  merv_owner_v2_positive_uint "${MERV_UPDATE_OWNER_PID:-}" || return 1
  merv_owner_v2_positive_uint "${MERV_UPDATE_OWNER_START:-}" || return 1
  merv_owner_v2_nonce_valid "${MERV_UPDATE_OWNER_NONCE:-}" || return 1
  _muoc_lock=$(merv_update_maintenance_lock_path) || return 1
  _muoc_state=$(merv_update_maintenance_lock_state 2>/dev/null || printf 'unknown')
  [ "$_muoc_state" = live ] || return 1
  merv_owner_v2_matches "$_muoc_lock" "$MERV_UPDATE_OWNER_PID" \
    "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE"
}

# This grant is only for the named target entrypoint. Ordinary Update and
# maintenance predicates never consult it. The parent publishes the grant
# after spawning the exact process that will exec the target script.
merv_update_m3_target_context_valid() {
  local entry=$1 arg=$2 probe=${3:-0} dir=${MERV_M3_RT_DIR:-}
  local stat actual parent pid lock grant file
  case "$entry:$arg" in
    install.sh:reinstall|uninstall.sh:reinstall|functions/mervlan_boot.sh:setupenable) ;;
    functions/mervlan_boot.sh:enable) [ "$MERV_M3_RT_BOOT" = 1 ] || return 1 ;;
    functions/mervlan_boot.sh:disable) [ "$MERV_M3_RT_BOOT" = 0 ] || return 1 ;;
    *) return 1 ;;
  esac
  case "$dir" in /tmp/mervlan-update-controller."$MERV_UPDATE_OWNER_PID".*/target-runtime) ;; *) return 1 ;; esac
  [ "$dir" = "$MERV_M3_RT_CONTROLLER/target-runtime" ] &&
  merv_owner_lock_path_chain_safe "$dir" &&
  [ "$(LC_ALL=C ls -ld "$dir" | cut -c1-10)" = drwx------ ] &&
  [ "$(merv_update_combined_hash "$MERV_M3_RT_CONTROLLER/controller.sh")" = "$MERV_M3_RT_CONTROLLER_HASH" ] &&
  (cat "/proc/$MERV_UPDATE_OWNER_PID/cmdline" | cmp -s - "$dir/controller.argv") &&
  [ "$(merv_update_combined_hash "$dir/code")" = "$MERV_M3_RT_CODE" ] || return 1

  IFS= read -r stat </proc/self/stat || return 1
  actual=${stat%% *}
  stat=${stat##*) }
  stat=${stat#* }
  parent=${stat%% *}
  pid=$MERV_M3_RT_CHILD_PID
  case "$probe" in
    0) [ "$actual:$parent:$$" = "$pid:$MERV_UPDATE_OWNER_PID:$pid" ] ;;
    1) [ "$entry:$arg:$parent:$$" = "install.sh:reinstall:$pid:$pid" ] && [ "$actual" != "$pid" ] ;;
    *) return 1 ;;
  esac || return 1
  file="$MERV_BASE/$entry"
  [ "$0" = "$file" ] &&
  printf '%s\000' /bin/sh "$file" "$arg" | cmp -s - "/proc/$pid/cmdline" || return 1
  merv_identity_matches "$pid" "$MERV_M3_RT_CHILD_START" &&
  merv_update_owner_context_valid && merv_update_quiesce_active &&
  [ "$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE")" = "$MERV_M3_RT_RUN" ] &&
  merv_update_journal_state &&
  [ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_RUN" = "2:activation-started:1:$MERV_M3_RT_RUN" ] &&
  [ "$MERV_UPDATE_COMBINED_BINDING" = "$MERV_M3_RT_BINDING" ] &&
  [ "$(merv_update_combined_hash "$MERV_UPDATE_JOURNAL")" = "$MERV_M3_RT_JOURNAL" ] &&
  [ "$(merv_update_combined_hash "$MERV_UPDATE_QUIESCE_FILE")" = "$MERV_M3_RT_QUIESCE" ] &&
  lock=$(merv_update_maintenance_lock_path) &&
  merv_owner_v2_matches "${lock%/*}/mervlan_action.lock" "$MERV_M3_RT_ACTION_PID" "$MERV_M3_RT_ACTION_START" "$MERV_M3_RT_ACTION_NONCE" /proc &&
  merv_owner_v2_matches "${lock%/*}/mervlan_manager.lock" "$MERV_UPDATE_OWNER_PID" "$MERV_UPDATE_OWNER_START" "$MERV_M3_RT_MANAGER_NONCE" /proc &&
  merv_owner_v2_matches "${lock%/*}/vlan_event.lock" "$MERV_UPDATE_OWNER_PID" "$MERV_UPDATE_OWNER_START" "$MERV_M3_RT_HEAL_NONCE" /proc &&
  [ ! -L "$MERV_STATE_ROOT/target-runtime.started" ] && [ -d "$MERV_STATE_ROOT/target-runtime.started" ] || return 1

  grant="$dir/${entry##*/}.$arg"
  [ ! -L "$grant" ] && [ "$(LC_ALL=C ls -ld "$grant" | cut -c1-10)" = -rw------- ] &&
  [ "$(merv_update_combined_hash "$file")" = "$MERV_M3_RT_ENTRY_HASH" ] &&
  { [ "$probe" = 0 ] || [ "$(merv_update_combined_hash "$MERV_BASE/functions/hw_probe.sh")" = "$MERV_M3_RT_PROBE_HASH" ]; } &&
  printf '%s\n' "$pid" "$MERV_M3_RT_CHILD_START" "$entry" "$arg" "$MERV_M3_RT_ENTRY_HASH" "$MERV_M3_RT_PROBE_HASH" \
    "$MERV_M3_RT_CODE" "$MERV_M3_RT_BOOT" "$MERV_M3_RT_JOURNAL" "$MERV_M3_RT_QUIESCE" "$MERV_M3_RT_BINDING" \
    "$lock" "$MERV_UPDATE_OWNER_PID" "$MERV_UPDATE_OWNER_START" "$MERV_UPDATE_OWNER_NONCE" \
    "$MERV_M3_RT_ACTION_PID" "$MERV_M3_RT_ACTION_START" "$MERV_M3_RT_ACTION_NONCE" \
    "$MERV_M3_RT_MANAGER_NONCE" "$MERV_M3_RT_HEAL_NONCE" "$MERV_M3_RT_CONTROLLER_HASH" |
    cmp -s - "$grant"
}

# v0.53.26 Update parents predate the explicit delegation-kind marker.  After
# activating a newer tree they still invoke only the public/runtime
# `reinstall` children, inheriting the complete owner tuple and durable Update
# state.  Keep this bridge deliberately narrower than normal delegation: the
# caller must prove the marker is absent (so current parents use the normal
# path), the canonical owner is still live, the quiesce run matches the active
# journal, and activation has reached the durable `activated` phase.
merv_update_legacy_reinstall_context_valid() {
  local _mulr_run _mulr_quiesce_run
  [ "${MERV_UPDATE_OWNER:-0}" = "1" ] || return 1
  [ -z "${MERV_MAINTENANCE_DELEGATION_KIND:-}" ] || return 1
  merv_update_owner_context_valid || return 1
  merv_update_quiesce_active || return 1
  merv_update_journal_active || return 1
  [ "$(merv_update_journal_get phase unknown)" = "activated" ] || return 1
  [ "$(merv_update_journal_get quiesced 0)" = "1" ] || return 1
  [ "$(merv_update_journal_get activation_started 0)" = "1" ] || return 1

  _mulr_run=$(merv_update_journal_get run_id "") || return 1
  [ -n "$_mulr_run" ] || return 1
  _mulr_quiesce_run=$(sed -n 's/^run_id=//p' "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null | head -n 1)
  [ "$_mulr_quiesce_run" = "$_mulr_run" ] || return 1
  return 0
}

# Recovery is deliberately not an Update-owner bypass.  It is bound to the
# interrupted journal and to the still-live boot parent, and is refused while
# a live/unknown maintenance owner may still be operating.
merv_update_recovery_context_valid() {
  merv_update_legacy_journal_path || return 1
  [ "${MERV_UPDATE_RECOVERY:-0}" = "1" ] || return 1
  type merv_identity_positive_uint >/dev/null 2>&1 || return 1
  type merv_identity_matches >/dev/null 2>&1 || return 1
  merv_update_journal_requires_safe_boot || return 1
  merv_update_journal_state || :
  [ "$MERV_UPDATE_JOURNAL_STATE" != malformed ] || return 1
  _murc_run=$(merv_update_journal_get run_id '') || return 1
  [ -n "$_murc_run" ] && [ "${MERV_UPDATE_RECOVERY_RUN_ID:-}" = "$_murc_run" ] || return 1
  merv_update_state_value "$MERV_UPDATE_RECOVERY_RUN_ID" >/dev/null || return 1
  merv_identity_positive_uint "${MERV_UPDATE_RECOVERY_PARENT_PID:-}" || return 1
  merv_identity_positive_uint "${MERV_UPDATE_RECOVERY_PARENT_START:-}" || return 1
  merv_identity_matches "$MERV_UPDATE_RECOVERY_PARENT_PID" \
    "$MERV_UPDATE_RECOVERY_PARENT_START" || return 1
  _murc_state=$(merv_update_maintenance_lock_state 2>/dev/null || printf 'unknown')
  case "$_murc_state" in
    absent|dead|reused) return 0 ;;
    *) return 1 ;;
  esac
}

merv_update_maintenance_sync_context_valid() {
  merv_update_legacy_journal_path || return 1
  [ "${MERV_MAINTENANCE_SYNC:-0}" = "1" ] || return 1
  merv_update_owner_context_valid
}

# Sync Nodes normally runs as an authenticated child of Update.  Restore also
# owns the same canonical maintenance lock while it is rebuilding configured
# nodes, so permit that one explicit backup delegation without turning the
# MERV_MAINTENANCE_SYNC flag into a generic bypass.  Both paths still require
# their respective exact live owner contracts.
merv_maintenance_sync_context_valid() {
  [ "${MERV_MAINTENANCE_SYNC:-0}" = "1" ] || return 1
  case "${MERV_MAINTENANCE_DELEGATION_KIND:-}" in
    update)
      merv_update_maintenance_sync_context_valid
      ;;
    backup)
      merv_maintenance_delegation_valid
      ;;
    *)
      return 1
      ;;
  esac
}

# Direct install/uninstall entry points use this single delegated-owner
# contract.  The environment is only an authenticated transport for the
# exact canonical owner tuple; it is never authority by itself.  Update
# children additionally require the durable journal/quiesce state that makes
# it safe to mutate while the Update owner is live.  Backup and standalone
# recovery children are bound to the same live owner record and explicit kind.
# A standalone installer may likewise delegate only to a direct child after it
# has acquired the exact maintenance owner record itself.  This is needed for
# the installer's hardware-profile worker; it must not mistake its own parent
# owner for an unrelated active Update.
merv_maintenance_delegation_valid() {
  merv_update_legacy_journal_path || return 1
  local _mmd_kind _mmd_lock _mmd_state
  _mmd_kind="${MERV_MAINTENANCE_DELEGATION_KIND:-}"
  _mmd_lock=$(merv_update_maintenance_lock_path) || return 1
  _mmd_state=$(merv_update_maintenance_lock_state 2>/dev/null || printf 'unknown')
  [ "$_mmd_state" = live ] || return 1
  case "$_mmd_kind" in
    update)
      merv_update_owner_context_valid || return 1
      merv_update_quiesce_active || return 1
      merv_update_journal_requires_safe_boot || return 1
      ;;
    backup|recovery|install|uninstall)
      [ "${MERV_MAINTENANCE_DELEGATED:-0}" = "1" ] || return 1
      case "$_mmd_kind" in
        backup) [ "${MERV_BACKUP_DELEGATION:-0}" = "1" ] || return 1 ;;
        recovery) [ "${MERV_RECOVERY_DELEGATION:-0}" = "1" ] || return 1 ;;
        install) [ "${MERV_INSTALL_DELEGATION:-0}" = "1" ] || return 1 ;;
        uninstall) [ "${MERV_UNINSTALL_DELEGATION:-0}" = "1" ] || return 1 ;;
        *) return 1 ;;
      esac
      type merv_owner_v2_positive_uint >/dev/null 2>&1 || return 1
      type merv_owner_v2_nonce_valid >/dev/null 2>&1 || return 1
      type merv_owner_v2_matches >/dev/null 2>&1 || return 1
      merv_owner_v2_positive_uint "${MERV_MAINTENANCE_OWNER_PID:-}" || return 1
      merv_owner_v2_positive_uint "${MERV_MAINTENANCE_OWNER_START:-}" || return 1
      merv_owner_v2_nonce_valid "${MERV_MAINTENANCE_OWNER_NONCE:-}" || return 1
      merv_owner_v2_matches "$_mmd_lock" \
        "$MERV_MAINTENANCE_OWNER_PID" \
        "$MERV_MAINTENANCE_OWNER_START" \
        "$MERV_MAINTENANCE_OWNER_NONCE"
      ;;
    *)
      return 1
      ;;
  esac
}

# Acquire the shared maintenance owner for a standalone tree-mutating entry
# point, or authenticate a delegated child already running under that owner.
# Callers must invoke merv_maintenance_direct_release on every terminal path.
#
# The fresh-bootstrap mode is deliberately narrower than ordinary admission.
# The installer has already proved the exact detached/bootstrap-only shape and
# that the recovery root is absent.  It still acquires the same canonical
# owner, prepares that missing root only after ownership is live, and then
# runs the ordinary recovery/update gates.  Normal callers retain the
# fail-closed behavior for an absent recovery root.
merv_maintenance_direct_admit() {
  local _mda_mode="${1:-normal}" _mda_lock _mda_fresh=0
  merv_update_legacy_journal_path || return 1
  case "$_mda_mode" in
    normal) ;;
    fresh-bootstrap) _mda_fresh=1 ;;
    *) return 1 ;;
  esac

  if [ "$_mda_fresh" = "1" ]; then
    type merv_maintenance_recovery_root_chain_safe >/dev/null 2>&1 || return 1
    type merv_maintenance_recovery_object_present >/dev/null 2>&1 || return 1
    type merv_maintenance_recovery_root_prepare >/dev/null 2>&1 || return 1
    [ -n "${MERV_MAINTENANCE_RECOVERY_ROOT:-}" ] || return 1
    # This is a read-only precondition.  The strict installer predicate is
    # the authority that proves the complete fresh shape; this guard prevents
    # the narrow mode from being used to bypass an existing recovery object.
    merv_maintenance_recovery_root_chain_safe || return 1
    merv_maintenance_recovery_object_present "$MERV_MAINTENANCE_RECOVERY_ROOT" && return 1
  fi

  _mda_lock=$(merv_update_maintenance_lock_path) || return 1
  MERV_MAINTENANCE_ENTRY_OWNED=0
  MERV_MAINTENANCE_ENTRY_DELEGATED=0
  MERV_MAINTENANCE_ENTRY_LOCK="$_mda_lock"
  # A genuine fresh bootstrap must claim the canonical owner itself.  Do not
  # turn an externally supplied delegation environment into fresh authority.
  if [ "$_mda_fresh" = "0" ] && merv_maintenance_delegation_valid; then
    MERV_MAINTENANCE_ENTRY_DELEGATED=1
    return 0
  fi
  type merv_owner_lock_acquire >/dev/null 2>&1 || return 1
  merv_owner_lock_acquire "$_mda_lock" 1800 2 "mervlan_maintenance" || return 1
  MERV_MAINTENANCE_ENTRY_NONCE="${MERV_LOCK_NONCE:-}"
  MERV_MAINTENANCE_ENTRY_START="${MERV_LOCK_START:-}"
  MERV_MAINTENANCE_ENTRY_OWNED=1

  if [ "$_mda_fresh" = "1" ]; then
    # Recheck after claiming the owner so a concurrent appearance cannot be
    # mistaken for the root proven absent by the installer.
    if merv_maintenance_recovery_object_present "$MERV_MAINTENANCE_RECOVERY_ROOT" ||
       ! merv_maintenance_recovery_root_prepare ||
       ! chmod 700 "$MERV_MAINTENANCE_RECOVERY_ROOT" 2>/dev/null; then
      merv_maintenance_direct_release >/dev/null 2>&1 || :
      return 1
    fi
  fi

  # Ownership is necessary but not sufficient for ordinary install/uninstall
  # entry. An interrupted Update/Restore marker or unbound activation tree is
  # owned by the explicit recovery path, not by this new caller.
  if type merv_maintenance_recovery_direct_gate >/dev/null 2>&1 &&
     ! merv_maintenance_recovery_direct_gate; then
    merv_maintenance_direct_release >/dev/null 2>&1 || :
    MERV_MAINTENANCE_ENTRY_OWNED=0
    return 1
  fi
  if type merv_update_direct_admission_gate >/dev/null 2>&1 &&
     ! merv_update_direct_admission_gate; then
    merv_maintenance_direct_release >/dev/null 2>&1 || :
    MERV_MAINTENANCE_ENTRY_OWNED=0
    return 1
  fi
  return 0
}

# Export a narrow, authenticated direct-installer context for its children.
# The receiving process still verifies the live owner record; these environment
# values are only a transport for that exact identity and cannot authorize an
# unrelated process or stale maintenance state.
merv_maintenance_direct_export_install_context() {
  [ "${MERV_MAINTENANCE_ENTRY_OWNED:-0}" = "1" ] || return 1
  type merv_owner_v2_positive_uint >/dev/null 2>&1 || return 1
  type merv_owner_v2_nonce_valid >/dev/null 2>&1 || return 1
  merv_owner_v2_positive_uint "${MERV_MAINTENANCE_ENTRY_START:-}" || return 1
  merv_owner_v2_nonce_valid "${MERV_MAINTENANCE_ENTRY_NONCE:-}" || return 1
  MERV_MAINTENANCE_DELEGATED=1
  MERV_MAINTENANCE_DELEGATION_KIND=install
  MERV_INSTALL_DELEGATION=1
  MERV_MAINTENANCE_OWNER_PID="$$"
  MERV_MAINTENANCE_OWNER_START="$MERV_MAINTENANCE_ENTRY_START"
  MERV_MAINTENANCE_OWNER_NONCE="$MERV_MAINTENANCE_ENTRY_NONCE"
  export MERV_MAINTENANCE_DELEGATED MERV_MAINTENANCE_DELEGATION_KIND \
    MERV_INSTALL_DELEGATION MERV_MAINTENANCE_OWNER_PID \
    MERV_MAINTENANCE_OWNER_START MERV_MAINTENANCE_OWNER_NONCE
  return 0
}

# Export the same exact-owner contract for standalone uninstall children.
# Keeping uninstall distinct from install avoids turning one lifecycle's grant
# into a generic maintenance bypass.
merv_maintenance_direct_export_uninstall_context() {
  [ "${MERV_MAINTENANCE_ENTRY_OWNED:-0}" = "1" ] || return 1
  type merv_owner_v2_positive_uint >/dev/null 2>&1 || return 1
  type merv_owner_v2_nonce_valid >/dev/null 2>&1 || return 1
  merv_owner_v2_positive_uint "${MERV_MAINTENANCE_ENTRY_START:-}" || return 1
  merv_owner_v2_nonce_valid "${MERV_MAINTENANCE_ENTRY_NONCE:-}" || return 1
  MERV_MAINTENANCE_DELEGATED=1
  MERV_MAINTENANCE_DELEGATION_KIND=uninstall
  MERV_UNINSTALL_DELEGATION=1
  MERV_MAINTENANCE_OWNER_PID="$$"
  MERV_MAINTENANCE_OWNER_START="$MERV_MAINTENANCE_ENTRY_START"
  MERV_MAINTENANCE_OWNER_NONCE="$MERV_MAINTENANCE_ENTRY_NONCE"
  export MERV_MAINTENANCE_DELEGATED MERV_MAINTENANCE_DELEGATION_KIND \
    MERV_UNINSTALL_DELEGATION MERV_MAINTENANCE_OWNER_PID \
    MERV_MAINTENANCE_OWNER_START MERV_MAINTENANCE_OWNER_NONCE
  return 0
}

merv_maintenance_direct_release() {
  [ "${MERV_MAINTENANCE_ENTRY_OWNED:-0}" = "1" ] || return 0
  type merv_owner_lock_release >/dev/null 2>&1 || return 1
  merv_owner_lock_release "${MERV_MAINTENANCE_ENTRY_LOCK:-}" \
    "${MERV_MAINTENANCE_ENTRY_NONCE:-}" || return 1
  MERV_MAINTENANCE_ENTRY_OWNED=0
  MERV_MAINTENANCE_ENTRY_NONCE=""
  MERV_MAINTENANCE_ENTRY_START=""
  return 0
}

# Normal mutating workers use this gate before touching settings, hooks, VLAN
# state, or nodes. The Update owner is the only caller allowed to continue
# through its own quiesced maintenance window; all ordinary callers stop when
# the maintenance lock, quiesce marker, or incomplete-update recovery state is
# active. An unreadable owner record is treated as blocked rather than safe.
merv_update_mutation_blocked() {
  merv_update_legacy_journal_path || return 0
  merv_update_owner_context_valid && return 1
  # A direct installer may invoke a hardware-profile child while retaining
  # the maintenance lock.  Permit only that child context after exact owner
  # verification; ordinary processes still fail closed below.
  merv_maintenance_delegation_valid && return 1
  merv_update_journal_requires_safe_boot && return 0
  _mumb_state=$(merv_update_maintenance_lock_state 2>/dev/null || printf 'unknown')
  case "$_mumb_state" in
    absent|dead|reused) return 1 ;;
    *) return 0 ;;
  esac
}

merv_update_quiesce_begin() {
  merv_update_legacy_journal_path || return 1
  local _muq_run="${1:-}" _muq_tmp
  merv_update_state_path_valid "$MERV_UPDATE_QUIESCE_FILE" || return 1
  [ ! -L "$MERV_UPDATE_QUIESCE_FILE" ] || return 1
  [ -n "$_muq_run" ] || return 1
  _muq_run=$(merv_update_state_value "$_muq_run") || return 1
  merv_update_state_parent_prepare || return 1
  : "${MERV_UPDATE_STATE_SEQ:=0}"
  MERV_UPDATE_STATE_SEQ=$((MERV_UPDATE_STATE_SEQ + 1))
  _muq_tmp="$MERV_UPDATE_QUIESCE_FILE.tmp.$$.$MERV_UPDATE_STATE_SEQ"
  ( umask 077; printf 'format=1\nrun_id=%s\ncreated_epoch=%s\n' \
      "$_muq_run" "$(date +%s 2>/dev/null || printf '0')" > "$_muq_tmp" ) \
    2>/dev/null || { rm -f "$_muq_tmp" 2>/dev/null || :; return 1; }
  chmod 600 "$_muq_tmp" 2>/dev/null || { rm -f "$_muq_tmp" 2>/dev/null || :; return 1; }
  mv -f "$_muq_tmp" "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null || {
    rm -f "$_muq_tmp" 2>/dev/null || :
    return 1
  }
}

merv_update_quiesce_active() {
  merv_update_quiesce_state
  [ "${MERV_UPDATE_QUIESCE_STATE:-absent}" = active ]
}

merv_update_quiesce_state() {
  MERV_UPDATE_QUIESCE_STATE=absent
  merv_update_state_path_valid "$MERV_UPDATE_QUIESCE_FILE" || {
    MERV_UPDATE_QUIESCE_STATE=malformed
    return 2
  }
  [ ! -L "$MERV_UPDATE_QUIESCE_FILE" ] || {
    MERV_UPDATE_QUIESCE_STATE=malformed
    return 2
  }
  merv_update_state_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" && return 1
  [ ! -L "$MERV_UPDATE_QUIESCE_FILE" ] && [ -f "$MERV_UPDATE_QUIESCE_FILE" ] || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; }
  _muqs_lines=$(wc -l < "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null | tr -d '[:space:]')
  [ "$_muqs_lines" = "3" ] || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; }
  for _muqs_key in format run_id created_epoch; do
    _muqs_count=$(grep -c "^${_muqs_key}=" "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null)
    [ "$_muqs_count" = "1" ] || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; }
    _muqs_value=$(sed -n "s/^${_muqs_key}=//p" "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null)
    merv_update_state_value "$_muqs_value" >/dev/null || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; }
    case "$_muqs_key" in
      format) [ "$_muqs_value" = "1" ] || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; } ;;
      run_id) [ -n "$_muqs_value" ] || { MERV_UPDATE_QUIESCE_STATE=malformed; return 2; } ;;
      created_epoch) case "$_muqs_value" in ''|*[!0-9]*) MERV_UPDATE_QUIESCE_STATE=malformed; return 2 ;; esac ;;
    esac
  done
  MERV_UPDATE_QUIESCE_STATE=active
  return 0
}

merv_update_quiesce_clear() {
  merv_update_legacy_journal_path || return 1
  merv_update_state_path_valid "$MERV_UPDATE_QUIESCE_FILE" || return 1
  [ ! -L "$MERV_UPDATE_QUIESCE_FILE" ] || return 1
  merv_update_state_absent_authoritative "$MERV_UPDATE_QUIESCE_FILE" && return 0
  rm -f "$MERV_UPDATE_QUIESCE_FILE" 2>/dev/null
}

merv_update_journal_clear() {
  merv_update_legacy_journal_path || return 1
  merv_update_state_absent_authoritative "$MERV_UPDATE_JOURNAL" && return 0
  rm -f "$MERV_UPDATE_JOURNAL" 2>/dev/null
}

LIB_UPDATE_STATE_LOADED=1

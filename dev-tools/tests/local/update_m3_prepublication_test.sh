#!/bin/sh
# Synthetic coordinator checks; the maintenance owner is real, while backup and
# frozen-identity checks are controlled fixtures. Candidate creation and archive binding are production.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
case_shell=dash
case "$(readlink "/proc/$$/exe" 2>/dev/null || printf '')" in *busybox*) case_shell=busybox ;; esac
case_only=0
if [ "${1:-}" = --case ]; then
  work=$2
  case_scenario=$3
  case_only=1
else
  work=/tmp/mervlan-m3-prepublication-test.$$.$(date +%s)
  (umask 077; mkdir "$work") || exit 1
  trap 'rm -rf "$work"' EXIT HUP INT TERM
fi
src=$repo/functions/update_mervlan.sh
if [ "$case_only" = 0 ]; then
  sed -n '/^# BEGIN M3 PREPARATION HELPERS$/,/^# END M3 PREPARATION HELPERS$/p' "$src" >"$work/helpers"
  sed -n '/^# BEGIN M3 PREPUBLICATION COORDINATION$/,/^# END M3 PREPUBLICATION COORDINATION$/p' "$src" >>"$work/helpers"
  sed -n '/^update_m3_sha256_init() {/,/^}$/p' "$src" >>"$work/helpers"
  sed -n '/^# LOCAL ARCHIVE HELPERS BEGIN$/,/^# LOCAL ARCHIVE HELPERS END$/p' "$src" >>"$work/helpers"
  sed -n '/^# CORE STAGE VALIDATOR BEGIN$/,/^# CORE STAGE VALIDATOR END$/p' "$src" >>"$work/helpers"
  for fn in update_m3_sha256 update_m3_target_entries_valid update_tree_valid update_path_size_kb update_fs_stats_kb update_filter_source_tree update_rc3_recovery_helpers_ready update_path_absent_authoritative update_m3_hold_clear update_m3_private_candidate update_m3_prepared_legacy_valid update_m3_prepared_candidate_valid update_m3_persist_prepared_candidate update_m3_parent_profile update_m3_publication_parent_valid update_m3_publication_target_code_valid update_m3_target_state_valid; do
    sed -n "/^$fn() {/,/^}/p" "$src" >>"$work/helpers"
  done
  sed -n '/^update_m3_trees_equal() (/,/^)/p' "$src" >>"$work/helpers"
  sed -n '/^update_m3_prepared_candidate_valid() ($/,/^)/p;
    /^update_m3_recovery_upgrade() ($/,/^)/p;
    /^update_m3_recovery_target_valid() {/,/^}/p;
    /^update_m3_publication_recovery_ready() {/,/^}/p' "$src" >>"$work/helpers"
  sed -n '/^merv_owner_lock_path_chain_safe() {/,/^}/p' "$repo/settings/lib_owner_lock.sh" >>"$work/helpers"
  sed -n '/^update_path_size_kb() {/,/^}/p' "$src" | sed 's/^update_path_size_kb()/update_path_size_kb_real()/' >>"$work/helpers"
fi
. "$work/helpers"
git -C "$repo" show f84b598929aa7fd5ce96b3500dfeb5113e576e05:settings/lib_update_state.sh >"$work/b0-state.sh"
awk '/^diff --git / { selected=($3 == "a/settings/lib_update_state.sh") }
     selected { print }' "$repo/dev-tools/tests/local/fixtures/b0/source.patch" >"$work/b0-state.patch"
/usr/bin/patch -s "$work/b0-state.sh" <"$work/b0-state.patch"
update_m3_sha256_init || { echo 'FAIL: SHA-256 provider initialization' >&2; exit 1; }
MERV_BASE=$repo
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_update_state.sh"
. "$repo/settings/lib_radio.sh"
. "$repo/settings/lib_mervqt.sh"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
warn() { :; }
info() { :; }
run_case() {
  scenario=$1
  case_root=$work/$scenario
  TMP_DIR=$case_root/tmp TMP_BASE=$case_root/tmp/updates.$$
  ARCHIVE=$TMP_BASE/mervlan.tar.gz RAW_ARCHIVE=$TMP_BASE/mervlan.tar
  STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
  MERV_BASE=$case_root/live MERVLAN_BACKUP_DIR=$case_root/backups MERV_STATE_ROOT=$case_root/state
  MERV_MAC_DB_ACTIVE=$case_root/active.db MERV_MAC_DB_JFFS=$MERV_BASE/tmp/mac_shield.db
  MERV_UPDATE_JOURNAL=$MERV_STATE_ROOT/update.journal MERV_UPDATE_QUIESCE_FILE=$MERV_STATE_ROOT/update.quiesce
  LOCKDIR=$case_root/locks MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$case_root/locks/mervlan_maintenance.lock
  MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD MERV_DHCP_HOLD_STATE_ROOT=$LOCKDIR/dhcp_hold
  MERV_DHCP_HOLD_LEGACY_MARKER=$LOCKDIR/merv_dhcp_hold.active
  MERV_SSH_TRUST_FILE=$MERV_BASE/settings/ssh_trust/known_hosts.v1
  UPDATE_RUN_ID=run1 UPDATE_MAINTENANCE_LOCK_OWNED=0 MERV_UPDATE_OWNER_PID=$$ UPDATE_QUIESCE_ACTIVE=0
  DESTRUCTIVE_TOUCHED=0 UPDATE_ACTIVATION_STARTED=0 TEARDOWN_DONE=0 BACKUP_READY=0 UPDATE_JFFS_RESERVE_KB=1
  UPDATE_SOURCE=local GITHUB_REF=refs/heads/main UPDATE_LOCAL_ARCHIVE=$case_root/source.tar.gz
  UPDATE_M3_PARENT_INITIALIZED=1
  _update_private_dir=$case_root/controller
  CORE_STAGE_FILES='install.sh functions/update_mervlan.sh settings/settings.json' CORE_STAGE_DIRS='functions settings www'
  mkdir -p "$TMP_BASE" "$MERV_BASE/functions" "$MERV_BASE/settings" "$MERV_BASE/www" \
    "$MERVLAN_BACKUP_DIR" "$MERV_STATE_ROOT" "$case_root/build" "$LOCKDIR" \
    "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
    "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents" "$case_root/bin"
  cat >"$case_root/bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2" = -t:filter ] || exit 71
shift 2
[ "${1:-}" = -L ] || exit 71
shift
case "${1:-}" in
  MERV_DHCP_HOLD) exit 1 ;;
  FORWARD) printf '%s\n' 'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' ;;
  INPUT) printf '%s\n' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' ;;
  --Lx)
    printf '%s\n' 'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' \
      'Bridge chain: INPUT, entries: 0, policy: ACCEPT' ;;
  *) exit 71 ;;
esac
EBTABLES
  chmod 700 "$case_root/bin/ebtables" "$TMP_BASE" "$LOCKDIR" "$MERVLAN_BACKUP_DIR" "$MERV_DHCP_HOLD_STATE_ROOT" \
    "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
    "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents"
  PATH=$case_root/bin:$PATH
  export PATH
  merv_owner_lock_acquire "$MERVLAN_MAINTENANCE_LOCK_OVERRIDE" 1800 2 fixture || fail owner
  MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
  UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
  merv_update_quiesce_begin "$UPDATE_RUN_ID" || fail quiesce
  cp "$MERV_UPDATE_QUIESCE_FILE" "$case_root/quiesce-before"
  cp "$MERV_UPDATE_QUIESCE_FILE" "$case_root/quiesce-before"
  for f in install.sh uninstall.sh changelog.txt mervlan.asp functions/update_mervlan.sh functions/mervlan_boot.sh functions/mervlan_wan.sh settings/settings.json www/index.html settings/lib_maintenance_recovery.sh settings/lib_update_state.sh; do printf 'original\n' >"$MERV_BASE/$f"; done
  for f in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_node_jobs.sh mac_shield_snapshot.sh; do printf 'original %s\n' "$f" >"$MERV_BASE/settings/$f"; done
  # Recovery's read-only archive checker imports the archived backup parser.
  for f in var_settings.sh lib_json.sh lib_ssh.sh lib_ssh_trust.sh lib_identity.sh lib_owner_lock.sh lib_backup_state.sh settings.json; do
    cp "$repo/settings/$f" "$MERV_BASE/settings/$f"
  done
  for f in settings/lib_action_ack.sh settings/lib_node_reconcile.sh settings/lib_ssid_filter.sh settings/lib_br0_guard.sh \
    templates/mervlan_templates.sh functions/hw_probe.sh functions/mervlan_boot.sh; do
    mkdir -p "$MERV_BASE/${f%/*}"
    cp -p "$repo/$f" "$MERV_BASE/$f"
  done
  cp "$work/b0-state.sh" "$MERV_BASE/settings/lib_update_state.sh"
  UPDATE_M3_PARENT_PROFILE=$(
    for f in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh; do
      digest=$(update_m3_sha256 "$MERV_BASE/settings/$f") || exit 1
      printf '%s parent settings/%s\n' "$digest" "$f"
    done
  )
  readonly UPDATE_M3_PARENT_PROFILE
  printf 'original probe\n' >"$MERV_BASE/functions/ssh_hostkey_probe.sh"
  mkdir -p "$_update_private_dir/parent/settings"
  chmod 700 "$_update_private_dir/parent" "$_update_private_dir/parent/settings"
  cp "$MERV_BASE"/settings/*.sh "$_update_private_dir/parent/settings/"
  chmod 700 "$MERV_BASE/functions/mervlan_wan.sh"
  printf '#!/bin/sh\nexit 0\n' >"$MERV_BASE/functions/update_mervlan_repair.sh"
  chmod 755 "$MERV_BASE/functions/update_mervlan_repair.sh"
  printf 'format=2\ncohort=control-plane\n' >"$MERV_BASE/functions/update_mervlan_repair.manifest"
  cat >"$MERV_BASE/functions/mervlan_recover.sh" <<'RECOVER'
#!/bin/sh
[ "$1" = check ] || exit 1
archive=$MERVLAN_RECOVERY_BACKUP_ROOT/$2
[ -f "$archive.meta" ] && tar -tzf "$archive" >/dev/null 2>&1 || exit 1
[ "$(cat "$archive.meta")" = "$(sha256sum "$archive" | cut -d ' ' -f1)" ]
RECOVER
  chmod 700 "$MERV_BASE/functions/mervlan_recover.sh"
  cp -pR "$MERV_BASE" "$case_root/build/package"
  while IFS=' ' read -r mode rel; do
    case "$mode" in 0644|0755)
      mkdir -p "$case_root/build/package/$(dirname "$rel")"
      cp "$repo/$rel" "$case_root/build/package/$rel"
      chmod "$mode" "$case_root/build/package/$rel" ;;
    esac
  done <"$repo/functions/update_mervlan_repair.manifest"
  printf target >"$case_root/build/package/functions/target"
  tar -czf "$UPDATE_LOCAL_ARCHIVE" -C "$case_root/build" package
  cp -pR "$case_root/build/package" "$STAGE_DIR"
  merv_update_owner_context_valid() { [ "${OWNER_OK:-1}" = 1 ]; }
  update_m3_boot_controller_valid() { [ "${CONTROLLER_OK:-1}" = 1 ]; }
  update_m3_boot_private_dir() { [ ! -L "$1" ] && [ -d "$1" ] && [ "$(LC_ALL=C ls -ld "$1" | cut -c1-10)" = drwx------ ]; }
  update_m3_parent_late_valid() { :; }
  error() { printf '%s\n' "$*" >&2; }
  update_require_space_kb() { :; }
  update_fs_stats_kb() { case "$scenario" in low-space) printf '10000|1\n' ;; space-fits) printf '100000|12600\n' ;; space-insufficient) printf '100000|12599\n' ;; space-large-state|listing-*) printf '100000|18000\n' ;; space-large-fits) printf '100000|20000\n' ;; *) printf '10000000|9000000\n' ;; esac; }
  update_path_size_kb() { case "$scenario:$1" in space-fits:"$MERV_BASE"|space-fits:"$UPDATE_ORIGINAL_DIR"|space-insufficient:"$MERV_BASE"|space-insufficient:"$UPDATE_ORIGINAL_DIR"|space-large*:"$MERV_BASE"|space-large*:"$UPDATE_ORIGINAL_DIR"|listing-*:"$MERV_BASE"|listing-*:"$UPDATE_ORIGINAL_DIR") printf '3800\n' ;; *) update_path_size_kb_real "$@" ;; esac; }
  cp() { case "$scenario:$*" in first-copy-fail:*m3-live-original-check*) return 1 ;; *) command cp "$@" ;; esac; }
  tar() {
    if [ "${1:-}" = -tvzf ] && [ "${2:-}" = "${UPDATE_BACKUP_FINAL:-}" ]; then
      case "$scenario" in
        listing-unexpected) printf 'unrecognized successful listing\n'; return 0 ;;
        listing-empty) return 0 ;;
        listing-omitted) command tar "$@" | awk '$NF !~ /[.]backup_state/mac/format$/'; return $? ;;
        listing-malformed) command tar "$@" | awk '$NF ~ /[.]backup_state/mac/format$/ {$3="bad"} {print}'; return $? ;;
        listing-zero) command tar "$@" | awk '$NF ~ /[.]backup_state/mac/format$/ {$3="0"} {print}'; return $? ;;
        listing-bad-date) command tar "$@" | awk '$NF ~ /[.]backup_state/mac/format$/ {$4="unknown"} {print}'; return $? ;;
        listing-overflow) command tar "$@" | awk '$NF ~ /[.]backup_state/mac/format$/ {$3="1000000000"} {print}'; return $? ;;
        listing-duplicate) command tar "$@" | awk '{print} $NF ~ /[.]backup_state/mac/format$/ {print}'; return $? ;;
      esac
    fi
    case "$scenario:${1:-}" in extract-fail:-xzpf) return 1 ;; *) command tar "$@" ;; esac
  }
  update_m3_parent_late_prepare() {
    echo parent >>"$case_root/order"
    [ "$scenario" != parent-fail ] || return 1
    [ "$scenario" != archive-change ] || printf x >>"$ARCHIVE"
    [ "$scenario" != stage-change ] || printf x >>"$STAGE_DIR/functions/target"
    mkdir "$TMP_BASE/m3-parent-libs"
    chmod 700 "$TMP_BASE/m3-parent-libs"
    cp "$MERV_BASE/settings/lib_node_jobs.sh" "$MERV_BASE/settings/mac_shield_snapshot.sh" "$TMP_BASE/m3-parent-libs/"
    UPDATE_M3_NODE_JOBS_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/lib_node_jobs.sh")
    UPDATE_M3_MAC_SNAPSHOT_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/mac_shield_snapshot.sh")
    UPDATE_M3_PARENT_LATE_READY=1
  }
  update_m3_probe_prepare() {
    echo probe >>"$case_root/order"; [ "$scenario" != probe-fail ] || return 1
    mkdir -p "$_update_private_dir/ssh-probe/settings"
    chmod 700 "$_update_private_dir/ssh-probe" "$_update_private_dir/ssh-probe/settings"
    cp "$MERV_BASE/functions/ssh_hostkey_probe.sh" "$_update_private_dir/ssh-probe/probe.sh"
    for f in var_settings.sh lib_json.sh lib_identity.sh lib_ssh_trust.sh; do cp "$MERV_BASE/settings/$f" "$_update_private_dir/ssh-probe/settings/$f"; done
    MERV_SSH_HOSTKEY_PROBE_CMD=$_update_private_dir/ssh-probe/launcher.sh
    : >"$MERV_SSH_HOSTKEY_PROBE_CMD"
    UPDATE_M3_PROBE_READY=1
  }
  create_durable_preupdate_backup() {
    echo backup >>"$case_root/order"
    [ "$scenario" != backup-fail ] || return 1
    UPDATE_BACKUP_ID=mervlan.backup.test.tar.gz UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/mervlan.backup.test.tar.gz
    mkdir "$case_root/backup-build"
    cp -pR "$1" "$case_root/backup-build/original"
    mkdir "$case_root/backup-build/original/.backup_state"
    printf 'format=1\ntrust=absent\n' >"$case_root/backup-build/original/.backup_state/format"
    case "$scenario" in space-large*)
      # Recovery's actual backup-state validator accepts trailing empty lines
      # in format=1. Exercise a large payload it really recognizes, rather
      # than claiming synthetic trust bytes passed cryptographic validation.
      dd if=/dev/zero bs=1024 count=6000 2>/dev/null | tr '\000' '\n' >>"$case_root/backup-build/original/.backup_state/format" || return 1
      (
        . "$repo/settings/lib_backup_state.sh"
        merv_node_list() { :; }
        merv_backup_state_validate_tree "$case_root/backup-build/original" \
          "$case_root/backup-build/original/settings/settings.json" "$case_root"
      ) || return 1 ;;

    esac
    update_m3_original_mac_capture "$case_root/backup-build/original" "$3" || return 1
    tar -czf "$UPDATE_BACKUP_FINAL" -C "$case_root/backup-build" original
    printf 'format=1\narchive=%s\nalgorithm=md5\nchecksum=%s\n' "$UPDATE_BACKUP_ID"       "$(md5sum "$UPDATE_BACKUP_FINAL" | cut -d ' ' -f1)" >"$UPDATE_BACKUP_FINAL.meta"
    printf 'combined_recovery=%s\n' "$UPDATE_M3_RECOVERY_IDENTITIES" >>"$UPDATE_BACKUP_FINAL.meta"
    cp "$UPDATE_BACKUP_FINAL" "$case_root/backup-before"
    cp "$UPDATE_BACKUP_FINAL.meta" "$case_root/meta-before"
    UPDATE_BACKUP_ARCHIVE_OK=1
  }
  run_update_step() {
    cp "$MERV_BASE/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
    cp "$MERV_BASE/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh"
    cp "$MERV_BASE/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
    chmod 700 "$MERVLAN_BACKUP_DIR/recover.sh"; chmod 600 "$MERVLAN_BACKUP_DIR/recovery_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
  }
  update_m3_publication_backup_valid() {
    [ "${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1 ] &&
    [ ! -L "$UPDATE_BACKUP_FINAL" ] && [ -f "$UPDATE_BACKUP_FINAL" ] &&
    [ ! -L "$UPDATE_BACKUP_FINAL.meta" ] && [ -f "$UPDATE_BACKUP_FINAL.meta" ] &&
    [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
    [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] &&
    grep -Fqx "checksum=$(md5sum "$UPDATE_BACKUP_FINAL" | cut -d ' ' -f1)" "$UPDATE_BACKUP_FINAL.meta" &&
    cmp -s "$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh" &&
    cmp -s "$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" &&
    update_m3_recovery_target_valid "$MERVLAN_BACKUP_DIR/recover.sh"
  }
  update_m3_publication_original_valid() {
    [ -d "$MERV_BASE" ] && update_m3_trees_equal "$UPDATE_ORIGINAL_DIR" "$MERV_BASE"
  }
  update_record_phase() {
    [ "$scenario" != journal-fail ] || return 1
    merv_update_journal_write "$UPDATE_RUN_ID" "$1" refs/heads/main "${PRE_BOOT_ENABLED:-0}" \
      "$BACKUP_READY" "$UPDATE_QUIESCE_ACTIVE" "$UPDATE_ACTIVATION_STARTED" "${UPDATE_NODES_TOUCHED:-0}" \
      "$2" "$TMP_BASE" "$ARCHIVE" "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR" \
      "${UPDATE_JFFS_STAGE:-none}" "${UPDATE_JFFS_OLD:-none}" unknown unknown || return 1
    cp "$MERV_UPDATE_JOURNAL" "$case_root/journal" && cp "$MERV_UPDATE_JOURNAL" "$case_root/journal-before"
  }
  update_m3_boot_prepare() {
    echo boot >>"$case_root/order"
    [ "$scenario" != boot-fail ] || return 1
    case "$scenario" in
      original-change) printf changed >>"$UPDATE_ORIGINAL_DIR/install.sh" ;;
      live-change) printf changed >>"$MERV_BASE/install.sh" ;;
      corrupt-backup) printf x >>"$UPDATE_BACKUP_FINAL" ;;
      missing-meta) rm "$UPDATE_BACKUP_FINAL.meta" ;;
      recover-change) printf x >>"$MERVLAN_BACKUP_DIR/recover.sh" ;;
      wrong-journal)
        sed 's/run_id=run1/run_id=other/' "$MERV_UPDATE_JOURNAL" >"$MERV_UPDATE_JOURNAL.new"
        mv "$MERV_UPDATE_JOURNAL.new" "$MERV_UPDATE_JOURNAL"
        cp "$MERV_UPDATE_JOURNAL" "$case_root/journal" ;;
      helper-change) printf x >>"$MERVLAN_BACKUP_DIR/recovery_state.sh" ;;
      parent-generation) printf x >>"$_update_private_dir/parent/settings/lib_backup_state.sh" ;;
      probe-generation) printf x >>"$_update_private_dir/ssh-probe/probe.sh" ;;
    esac
    UPDATE_M3_BOOT_READY=1 UPDATE_M3_BOOT_RUN=$UPDATE_RUN_ID UPDATE_M3_BOOT_LIVE=$MERV_BASE
  }
  update_m3_acquire_selected_source || fail "$scenario acquisition"
  case "$scenario" in
    wrong-run) UPDATE_RUN_ID=other ;;
    wrong-owner) OWNER_OK=0 ;;
    stale-flag) UPDATE_M3_STAGE_READY=1 ;;
    acquisition-change) printf x >>"$ARCHIVE" ;;
    stale-workspace) mkdir "$TMP_BASE/preupdate-archive-source"; printf evidence >"$TMP_BASE/preupdate-archive-source/evidence" ;;
    validation-obstruction) mkdir "$TMP_BASE/m3-live-original-check"; printf evidence >"$TMP_BASE/m3-live-original-check/evidence" ;;
    listing-obstructed) printf evidence >"$TMP_BASE/m3-backup-size-list" ;;
    member-obstructed) printf evidence >"$TMP_BASE/m3-backup-member-list" ;;
  esac
  if update_m3_prepare_prepublication; then result=success; else result=failure; fi
  case "$scenario:$result" in valid:success|space-fits:success|space-large-fits:success) : ;; valid:*|space-fits:*|space-large-fits:*) fail "$scenario preparation refused" ;; *:failure) : ;; *) fail "$scenario accepted" ;; esac
  if [ "$scenario" = valid ] || [ "$scenario" = space-fits ] || [ "$scenario" = space-large-fits ]; then
    [ "$UPDATE_M3_PREPUBLICATION_READY" = 1 ] && [ "$UPDATE_M3_PREPUBLICATION_RUN" = run1 ] || fail readiness
    [ "$(cat "$case_root/order")" = "$(printf 'parent\nprobe\nbackup\nboot')" ] || fail order
    candidate="$MERV_STATE_ROOT/update.prepare.$(update_m3_sha256 "$MERV_UPDATE_JOURNAL").$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")"
    [ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] &&
      update_m3_prepared_candidate_valid "$candidate" || fail 'prepared candidate or legacy journal'
    cp "$ARCHIVE" "$case_root/archive-saved"
    printf x >>"$ARCHIVE"
    if update_m3_archive_unchanged; then fail changed-source; fi
    [ "$UPDATE_M3_PREPUBLICATION_READY" = 0 ] || fail source-revocation
    cp "$case_root/archive-saved" "$ARCHIVE"
    [ "$UPDATE_M3_PREPUBLICATION_READY" = 0 ] || fail source-revival
    # Model an intermediate installation generation: it must never cause a
    # second acquisition or replace the already captured original.
    printf 'synthetic intermediate\n' >>"$MERV_BASE/install.sh"
    if update_m3_acquire_selected_source; then fail repeated-acquisition; fi
    if update_m3_prepare_prepublication; then fail repeated; fi
    [ "$UPDATE_M3_PREPUBLICATION_READY" = 0 ] || fail repeated-readiness
    [ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] && [ -f "$candidate" ] || fail 'candidate retirement or journal transition'
    [ "$(grep -c '^backup$' "$case_root/order")" = 1 ] || fail duplicate-backup
    ! cmp -s "$MERV_BASE/install.sh" "$UPDATE_ORIGINAL_DIR/install.sh" || fail original-replaced
  else
    [ "${UPDATE_M3_PREPUBLICATION_READY:-0}" = 0 ] || fail "$scenario readiness"
    if [ "$scenario" = stage-change ]; then
      [ "$UPDATE_M3_STAGE_READY" = 0 ] || fail 'changed stage retained authorization'
      [ "$(cat "$STAGE_DIR/functions/target")" = targetx ] || fail 'changed stage was rewritten'
      cmp -s "$MERV_UPDATE_JOURNAL" "$case_root/journal-before" || fail 'changed stage advanced journal'
      candidate="$MERV_STATE_ROOT/update.prepare.$(update_m3_sha256 "$MERV_UPDATE_JOURNAL").$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")"
      update_m3_prepared_candidate_valid "$candidate" || fail 'changed stage lost Recovery candidate'
    fi
    case "$scenario" in stage-change|low-space|space-insufficient|space-large-state|listing-*|member-obstructed|first-copy-fail|extract-fail|validation-obstruction)
      [ "${BACKUP_READY:-0}" = 1 ] && [ -s "$case_root/journal" ] && [ -s "$UPDATE_BACKUP_FINAL" ] || fail 'space failure lost backup evidence'
      cmp -s "$UPDATE_BACKUP_FINAL" "$case_root/backup-before" && cmp -s "$UPDATE_BACKUP_FINAL.meta" "$case_root/meta-before" &&
      cmp -s "$case_root/journal" "$case_root/journal-before" && cmp -s "$MERV_UPDATE_QUIESCE_FILE" "$case_root/quiesce-before" || fail 'space failure changed recovery evidence' ;;
    esac
    if [ "$scenario" = stale-workspace ]; then
      [ "$(cat "$TMP_BASE/preupdate-archive-source/evidence")" = evidence ] || fail 'workspace evidence lost'
    fi
    case "$scenario" in
      listing-obstructed) [ "$(cat "$TMP_BASE/m3-backup-size-list")" = evidence ] || fail 'listing evidence lost' ;;
      member-obstructed) [ "$(cat "$TMP_BASE/m3-backup-member-list")" = evidence ] || fail 'member evidence lost' ;;
    esac
  fi
  [ "$DESTRUCTIVE_TOUCHED:$UPDATE_ACTIVATION_STARTED:$TEARDOWN_DONE" = 0:0:0 ] || fail destructive
}
scenarios=${*:-'valid parent-fail probe-fail boot-fail backup-fail journal-fail archive-change stage-change original-change live-change corrupt-backup missing-meta recover-change wrong-journal helper-change parent-generation probe-generation low-space space-fits space-insufficient space-large-state space-large-fits listing-unexpected listing-empty listing-omitted listing-malformed listing-zero listing-bad-date listing-overflow listing-duplicate listing-obstructed member-obstructed first-copy-fail extract-fail validation-obstruction wrong-run wrong-owner stale-flag acquisition-change stale-workspace'}
if [ "$case_only" = 1 ]; then
  run_case "$case_scenario"
  exit 0
fi
for scenario in $scenarios; do
  if [ "$case_shell" = busybox ]; then
    busybox ash "$0" --case "$work" "$scenario" || fail "$scenario"
  else
    dash "$0" --case "$work" "$scenario" || fail "$scenario"
  fi
done
# Exercise the real durable creator's early collision refusal, before tar or
# Recovery are reached. An orphaned metadata file is existing evidence.
sed -n '/^create_durable_preupdate_backup() {/,/^}/p' "$src" >"$work/backup-creator"
(
  . "$work/backup-creator"
  MERV_BASE=$work/collision/live TMP_BASE=$work/collision/tmp MERVLAN_BACKUP_DIR=$work/collision/backups
  mkdir -p "$MERV_BASE" "$TMP_BASE" "$MERVLAN_BACKUP_DIR"
  date() { printf '20200101-000000\n'; }
  merv_maintenance_recovery_root_prepare() { :; }
  update_cleanup_files() { :; }
  update_cleanup_tree() { :; }
  update_path_absent_authoritative() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
  meta=$MERVLAN_BACKUP_DIR/mervlan.backup.20200101-000000.tar.gz.meta
  printf 'retained evidence\n' >"$meta"
  if create_durable_preupdate_backup "$MERV_BASE"; then fail metadata-collision; fi
  [ "$(cat "$meta")" = 'retained evidence' ] || fail metadata-overwritten
) || fail metadata-collision
printf 'PASS: coordinator source, backup, ordering and refusal cases\n'

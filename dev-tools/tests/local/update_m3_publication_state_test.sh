#!/bin/sh
# Real writer, input validation, Recovery cache upgrade and legacy boot.
# Earlier controller initialization is represented by its prepared artifacts.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d /tmp/mervlan-m3-state.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
interpreter=$(readlink "/proc/$$/exe")
case "$interpreter" in *busybox*) ln -s "$interpreter" "$root/ash"; interpreter=$root/ash ;; esac
filter=${1:-all}
up=$repo/functions/update_mervlan.sh
{
  for fn in update_m3_sha256 update_m3_sha256_init update_m3_boot_private_dir update_m3_boot_controller_valid update_m3_context_valid \
    update_m3_repair_barriers_valid update_m3_archive_unchanged update_m3_target_entries_valid \
    update_m3_repair_input_context update_m3_repair_input_cohort_valid update_m3_repair_input_check \
    update_m3_repair_input_valid update_tree_valid update_mark_recovery_required update_path_absent_authoritative \
    update_m3_mac_identity update_m3_mac_record update_m3_original_mac_matches update_m3_verify_binding \
    update_m3_parent_profile update_m3_bind_original_publication update_m3_original_code_valid update_m3_publication_original_valid; do
    sed -n "/^$fn() {/,/^}/p" "$up"
  done
  sed -n '/^update_m3_trees_equal() (/,/^)/p' "$up"
  sed -n '/^# BEGIN M3 PUBLICATION JOURNAL$/,/^# END M3 PUBLICATION JOURNAL$/p' "$up"
} >"$root/helpers"
baseline=f84b598929aa7fd5ce96b3500dfeb5113e576e05
mkdir -p "$root/old" "$root/target/mervlan-fixture"
for f in functions/mervlan_boot_wrap.sh settings/lib_update_state.sh functions/mervlan_recover.sh; do
  git -C "$repo" show "$baseline:$f" >"$root/old/${f##*/}"
done
/usr/bin/patch -s "$root/old/mervlan_boot_wrap.sh" <"$repo/dev-tools/tests/local/fixtures/pre-4b2/boot-wrap.patch"
( cd "$root/old" && sha256sum -c <<'HASHES'
d14602fb568ca141b902052a4947a5041cc326e28e04d77c25a87e91cd0f930b  mervlan_boot_wrap.sh
bf49fe73c0be9de81260b7ab5e0f5e6fc5627cb6221f61cd1b8fe35eea246cf4  lib_update_state.sh
1c073d88b7c329584431b4f48499f550fb7c8e06d5420016ea831f677686dbf9  mervlan_recover.sh
HASHES
)
# Reconstruct the frozen B0 input independently. The old-generation files
# above remain separate for compatibility cases; cached Recovery pins use B0.
mkdir -p "$root/frozen-b0"
git -C "$repo" archive "$baseline" | tar -x -C "$root/frozen-b0"
/usr/bin/patch -s -p1 -d "$root/frozen-b0" <"$repo/dev-tools/tests/local/fixtures/b0/source.patch"
( cd "$root/frozen-b0" && sha256sum -c "$repo/dev-tools/tests/local/fixtures/b0/SHA256SUMS" >/dev/null )
manifest=$repo/functions/update_mervlan_repair.manifest
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755)
    case "$rel" in */*) mkdir -p "$root/target/mervlan-fixture/${rel%/*}" ;; esac
    cp "$repo/$rel" "$root/target/mervlan-fixture/$rel"
    chmod "$mode" "$root/target/mervlan-fixture/$rel" ;;
  esac
done <"$manifest"
tar -czf "$root/target.tar.gz" -C "$root/target" mervlan-fixture

cat >"$root/driver" <<'DRIVER'
set -eu
repo=$1 work=$2 scenario=$3 fixture=$4 shell=$5
FROZEN_B0=$fixture/frozen-b0
old=$fixture/old
warn() { :; }
fail() { printf 'FAIL [%s] %s\n' "$scenario" "$*" >&2; exit 1; }
reject() { if "$@" >"$work/refuse" 2>&1; then fail "unexpected success: $*"; fi; }
_update_private_dir=${0%/*}
trap 'rm -rf "$_update_private_dir"' EXIT
trap 'exit 143' TERM
_update_private_handoff=1 UPDATE_M3_PARENT_INITIALIZED=1
LOCKDIR=$work/locks MERV_STATE_ROOT=$work/state MERV_BASE=$work/live
MERVLAN_BACKUP_DIR=$work/backups TMP_DIR=$work/tmp TMP_BASE=$work/tmp/updates.$$
ARCHIVE=$TMP_BASE/mervlan.tar.gz STAGE_DIR=$TMP_BASE/stage UPDATE_ORIGINAL_DIR=$TMP_BASE/original
UPDATE_RUN_ID=update-$$ UPDATE_MAINTENANCE_LOCK=$LOCKDIR/mervlan_maintenance.lock
UPDATE_BACKUP_ID=mervlan.backup.fixture.tar.gz UPDATE_BACKUP_FINAL=$MERVLAN_BACKUP_DIR/mervlan.backup.fixture.tar.gz
UPDATE_RC3_MANAGER_BARRIER_PATH=$LOCKDIR/mervlan_manager.lock UPDATE_RC3_ACTION_BARRIER_PATH=$LOCKDIR/mervlan_action.lock
input=$_update_private_dir/repair-input
chmod 700 "$_update_private_dir"
(umask 077; mkdir -p "$TMP_BASE/m3-backup-original-check" "$UPDATE_ORIGINAL_DIR/functions" \
  "$UPDATE_ORIGINAL_DIR/settings" "$UPDATE_ORIGINAL_DIR/www" "$input" "$MERVLAN_BACKUP_DIR")
for f in install.sh uninstall.sh changelog.txt mervlan.asp functions/update_mervlan.sh functions/mervlan_boot.sh functions/mervlan_wan.sh www/index.html; do
  printf 'synthetic\n' >"$UPDATE_ORIGINAL_DIR/$f"
done
printf '%s\n' '{"General":{},"SSH":{},"Nodes":{},"SSH_USER":"admin","SSH_PORT":"22"}' >"$UPDATE_ORIGINAL_DIR/settings/settings.json"
chmod 755 "$UPDATE_ORIGINAL_DIR/functions/mervlan_wan.sh"
cp "$old/mervlan_recover.sh" "$old/mervlan_boot_wrap.sh" "$UPDATE_ORIGINAL_DIR/functions/"
cp "$old/lib_update_state.sh" "$repo/settings/lib_maintenance_recovery.sh" "$UPDATE_ORIGINAL_DIR/settings/"
for rel in functions/update_mervlan.sh functions/update_mervlan_repair.manifest \
  functions/mervlan_boot_wrap.sh settings/lib_update_state.sh functions/mervlan_recover.sh \
  functions/update_mervlan_repair.sh functions/mervlan_manager.sh \
  functions/service-event-handler.sh install.sh settings/lib_maintenance_recovery.sh; do
  case "$rel" in */*) mkdir -p "$UPDATE_ORIGINAL_DIR/${rel%/*}" ;; esac
  cp -p "$FROZEN_B0/$rel" "$UPDATE_ORIGINAL_DIR/$rel"
done
# Materialize the verified B0 closure that the controller would have copied
# before reaching the publication boundary. Keep the older boot fixtures apart.
(umask 077; mkdir -p "$_update_private_dir/parent/settings" "$_update_private_dir/ssh-probe/settings" \
  "$TMP_BASE/m3-parent-libs")
UPDATE_M3_PARENT_PROFILE=$(
  for name in var_settings lib_identity lib_owner_lock lib_action_lock log_settings lib_json lib_ssh_trust lib_ssh lib_backup_state lib_radio lib_mervqt lib_update_state lib_maintenance_recovery; do
    rel=settings/$name.sh
    digest=$(sha256sum "$FROZEN_B0/$rel") || exit 1
    printf '%s parent %s\n' "${digest%% *}" "$rel"
  done
)
readonly UPDATE_M3_PARENT_PROFILE
parent_profile=$(update_m3_parent_profile)
while IFS=' ' read -r digest area rel; do
  cp -p "$FROZEN_B0/$rel" "$UPDATE_ORIGINAL_DIR/$rel"
  cp -p "$FROZEN_B0/$rel" "$_update_private_dir/$area/$rel"
done <<EOF
$parent_profile
EOF
for file in lib_node_jobs.sh mac_shield_snapshot.sh; do
  cp -p "$FROZEN_B0/settings/$file" "$UPDATE_ORIGINAL_DIR/settings/$file"
  cp -p "$FROZEN_B0/settings/$file" "$TMP_BASE/m3-parent-libs/$file"
done
for file in var_settings.sh lib_json.sh lib_identity.sh lib_ssh_trust.sh; do
  cp -p "$FROZEN_B0/settings/$file" "$_update_private_dir/ssh-probe/settings/$file"
done
cp -p "$FROZEN_B0/functions/ssh_hostkey_probe.sh" "$UPDATE_ORIGINAL_DIR/functions/"
cp -p "$FROZEN_B0/functions/ssh_hostkey_probe.sh" "$_update_private_dir/ssh-probe/probe.sh"
MERV_SSH_HOSTKEY_PROBE_CMD=$_update_private_dir/ssh-probe/launcher.sh
: >"$MERV_SSH_HOSTKEY_PROBE_CMD"
cp -pR "$UPDATE_ORIGINAL_DIR" "$MERV_BASE"
chmod 700 "$MERVLAN_BACKUP_DIR"
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
update_m3_sha256_init || fail 'SHA-256 provider initialization'
update_m3_bind_original_publication || fail 'original publication binding'
UPDATE_M3_NODE_JOBS_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/lib_node_jobs.sh")
UPDATE_M3_MAC_SNAPSHOT_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/mac_shield_snapshot.sh")
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-backup-original-check/"
cp -pR "$UPDATE_ORIGINAL_DIR" "$TMP_BASE/m3-live-original-check"
cp "$UPDATE_ORIGINAL_DIR/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
cp "$UPDATE_ORIGINAL_DIR/settings/lib_maintenance_recovery.sh" "$MERVLAN_BACKUP_DIR/recovery_state.sh"
chmod 700 "$MERVLAN_BACKUP_DIR/recover.sh"
chmod 600 "$MERVLAN_BACKUP_DIR/"*_state.sh
tar -czf "$UPDATE_BACKUP_FINAL" -C "$TMP_BASE" original
printf 'format=1\narchive=%s\nalgorithm=md5\nchecksum=%s\n' "$UPDATE_BACKUP_ID" "$(md5sum "$UPDATE_BACKUP_FINAL" | cut -d ' ' -f1)" >"$UPDATE_BACKUP_FINAL.meta"
cp "$fixture/target.tar.gz" "$ARCHIVE"
UPDATE_M3_ARCHIVE_ROOT=mervlan-fixture
mkdir "$input/source" "$TMP_BASE/m3-source-check"
tar -xzf "$ARCHIVE" -C "$input/source"
chmod 700 "$input/source"
cp -pR "$input/source/$UPDATE_M3_ARCHIVE_ROOT" "$STAGE_DIR"
cp -pR "$STAGE_DIR" "$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT"
cp "$STAGE_DIR/functions/update_mervlan_repair.sh" "$input/repair.sh"
cp "$STAGE_DIR/functions/update_mervlan_repair.manifest" "$input/repair.manifest"
chmod 700 "$input/repair.sh"
chmod 600 "$input/repair.manifest"

# Bind Recovery to the frozen archive's code and the transaction's original readers.
frozen=$TMP_BASE/m3-source-check/$UPDATE_M3_ARCHIVE_ROOT
UPDATE_M3_TARGET_RECOVERY_SHA256=$(update_m3_sha256 "$frozen/functions/mervlan_recover.sh")
UPDATE_M3_TARGET_STATE_SHA256=$(update_m3_sha256 "$frozen/settings/lib_update_state.sh")
UPDATE_M3_TARGET_MAINT_SHA256=$(update_m3_sha256 "$frozen/settings/lib_maintenance_recovery.sh")
UPDATE_M3_TARGET_IDENTITY_SHA256=$(update_m3_sha256 "$frozen/settings/lib_identity.sh")
UPDATE_M3_TARGET_OWNER_SHA256=$(update_m3_sha256 "$frozen/settings/lib_owner_lock.sh")
UPDATE_M3_ORIGINAL_STATE_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/lib_update_state.sh")
UPDATE_M3_ORIGINAL_MAINT_SHA256=$(update_m3_sha256 "$MERV_BASE/settings/lib_maintenance_recovery.sh")
printf 'combined_recovery=%s:%s:%s:%s:%s:%s:%s\n' \
  "$UPDATE_M3_TARGET_RECOVERY_SHA256" "$UPDATE_M3_ORIGINAL_STATE_SHA256" "$UPDATE_M3_TARGET_STATE_SHA256" \
  "$UPDATE_M3_ORIGINAL_MAINT_SHA256" "$UPDATE_M3_TARGET_MAINT_SHA256" "$UPDATE_M3_TARGET_IDENTITY_SHA256" \
  "$UPDATE_M3_TARGET_OWNER_SHA256" >>"$UPDATE_BACKUP_FINAL.meta"

. "$old/lib_update_state.sh"
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 0 0 fixture || fail owner
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$ UPDATE_MAINTENANCE_LOCK_OWNED=1
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
merv_owner_lock_acquire "$UPDATE_RC3_ACTION_BARRIER_PATH" 0 0 fixture || fail action
UPDATE_RC3_ACTION_BARRIER_START=$MERV_LOCK_START UPDATE_RC3_ACTION_BARRIER_NONCE=$MERV_LOCK_NONCE
UPDATE_RC3_ACTION_BARRIER_MODE=self
UPDATE_M3_REPAIR_ACTION_PID=$$
merv_owner_lock_acquire "$UPDATE_RC3_MANAGER_BARRIER_PATH" 0 0 fixture || fail manager
UPDATE_RC3_MANAGER_BARRIER_NONCE=$MERV_LOCK_NONCE UPDATE_RC3_MANAGER_BARRIER_OWNED=1
merv_update_quiesce_begin "$UPDATE_RUN_ID"
UPDATE_QUIESCE_ACTIVE=1
merv_update_journal_write "$UPDATE_RUN_ID" backup ref 0 1 1 0 0 "$UPDATE_BACKUP_FINAL" \
  "$TMP_BASE" "$ARCHIVE" "$STAGE_DIR" "$UPDATE_ORIGINAL_DIR"
merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_STATE" = active ] || fail legacy
[ "$(wc -l <"$MERV_UPDATE_JOURNAL")" -eq 19 ] || fail 'legacy shape'
UPDATE_M3_ARCHIVE_SHA256=$(update_m3_sha256 "$ARCHIVE")
UPDATE_M3_ARCHIVE_BYTES=$(wc -c <"$ARCHIVE" | tr -d '[:space:]')
UPDATE_M3_ENGINE_SHA256=$(update_m3_sha256 "$input/repair.sh")
UPDATE_M3_MANIFEST_SHA256=$(update_m3_sha256 "$input/repair.manifest")
UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256=$UPDATE_M3_ARCHIVE_SHA256
UPDATE_M3_ORIGINAL_BACKUP_SHA256=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")
UPDATE_M3_ORIGINAL_META_SHA256=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")
MERV_MAC_DB_ACTIVE=$MERV_STATE_ROOT/mac_shield.active
MERV_MAC_DB_JFFS=$MERV_STATE_ROOT/mac_shield.checkpoint
MERV_SSH_TRUST_FILE=$MERV_STATE_ROOT/ssh_trust/known_hosts.v1
mkdir -p "$MERV_STATE_ROOT/ssh_trust" \
  "$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac" \
  "$TMP_BASE/m3-backup-original-check/recovery-state-evidence/ssh_trust"
update_m3_mac_record "$MERV_MAC_DB_ACTIVE" "$MERV_MAC_DB_JFFS" \
  >"$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac/format"
UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256=$(update_m3_sha256 \
  "$TMP_BASE/m3-backup-original-check/recovery-state-evidence/mac/format")
export MERV_MAC_DB_ACTIVE MERV_MAC_DB_JFFS MERV_SSH_TRUST_FILE UPDATE_M3_ORIGINAL_MAC_RECORD_SHA256
UPDATE_M3_BOOT_CONTROLLER_HASH=$(update_m3_sha256 "$0")
UPDATE_M3_PREPARATION_ENTERED=1 UPDATE_M3_PREPARATION_RUN=$UPDATE_RUN_ID
UPDATE_M3_PREPUBLICATION_READY=1 UPDATE_M3_PREPUBLICATION_RUN=$UPDATE_RUN_ID
UPDATE_M3_ACQUIRE_READY=1 UPDATE_M3_ACQUIRE_RUN=$UPDATE_RUN_ID UPDATE_M3_ACQUIRE_ARCHIVE=$ARCHIVE
UPDATE_M3_ACQUIRE_SHA256=$UPDATE_M3_ARCHIVE_SHA256
UPDATE_M3_SOURCE_READY=1 UPDATE_M3_STAGE_READY=1 UPDATE_M3_ORIGINAL_READY=1
UPDATE_M3_PARENT_LATE_READY=1 UPDATE_M3_PROBE_READY=1 UPDATE_M3_BOOT_READY=1
UPDATE_M3_BOOT_RUN=$UPDATE_RUN_ID UPDATE_M3_BOOT_LIVE=$MERV_BASE
UPDATE_M3_REPAIR_INPUT_READY=1 UPDATE_M3_REPAIR_INPUT_RUN=$UPDATE_RUN_ID
DESTRUCTIVE_TOUCHED=0 UPDATE_ACTIVATION_STARTED=0 TEARDOWN_DONE=0 BACKUP_READY=1 UPDATE_BACKUP_ARCHIVE_OK=1
update_m3_parent_late_valid() { :; }

cached() {
  MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
    MERVLAN_RECOVERY_TMP_ROOT="$work/recovery" MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" \
    MERVLAN_RECOVERY_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" "$MERVLAN_BACKUP_DIR/recover.sh" "$@"
}
update_m3_publication_backup_valid() {
	[ "${BACKUP_READY:-0}:${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1:1 ] &&
	[ "$UPDATE_BACKUP_FINAL" = "$MERVLAN_BACKUP_DIR/$UPDATE_BACKUP_ID" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ]
}
update_m3_repair_input_fixture_valid() {
	local dir=$_update_private_dir/repair-input
	[ "${UPDATE_M3_REPAIR_INPUT_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_REPAIR_INPUT_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256:-}" = "$UPDATE_M3_ARCHIVE_SHA256" ] &&
	[ "$(update_m3_sha256 "$dir/repair.sh")" = "$UPDATE_M3_ENGINE_SHA256" ] &&
	[ "$(update_m3_sha256 "$dir/repair.manifest")" = "$UPDATE_M3_MANIFEST_SHA256" ] &&
	cmp -s "$dir/repair.sh" "$STAGE_DIR/functions/update_mervlan_repair.sh" &&
	cmp -s "$dir/repair.manifest" "$STAGE_DIR/functions/update_mervlan_repair.manifest" &&
	update_m3_publication_target_valid && update_m3_archive_unchanged
}

primitive() {
  merv_update_combined_transition "$1" "${2:-$UPDATE_RUN_ID}" "$TMP_BASE" "$UPDATE_M3_ARCHIVE_SHA256" \
    "${3:-$UPDATE_BACKUP_ID}" "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" "$UPDATE_M3_ORIGINAL_META_SHA256"
}
# Keep the pre-4b2 original for the Recovery-cache compatibility matrix. The
# coordinator now uses the production candidate writer and promotes only after
# the canonical journal reads back byte-identically.
prepare_fixture_boundary() {
	local cached=$MERVLAN_BACKUP_DIR journal_hash quiesce_hash candidate candidate_hash
	[ "$1" = prepared ] && [ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] || return 1
	update_m3_boot_controller_valid && update_m3_context_valid &&
	[ "$(update_m3_sha256 "$0")" = "${UPDATE_M3_BOOT_CONTROLLER_HASH:-}" ] &&
	[ "${UPDATE_M3_PREPARATION_ENTERED:-0}" = 1 ] &&
	[ "${UPDATE_M3_PREPUBLICATION_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_PREPUBLICATION_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_REPAIR_INPUT_READY:-0}" = 1 ] &&
	[ "${UPDATE_M3_REPAIR_INPUT_RUN:-}" = "$UPDATE_RUN_ID" ] &&
	[ "${UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256:-}" = "$UPDATE_M3_ARCHIVE_SHA256" ] &&
	[ "${DESTRUCTIVE_TOUCHED:-1}:${UPDATE_ACTIVATION_STARTED:-1}:${TEARDOWN_DONE:-1}:${UPDATE_NODES_TOUCHED:-0}" = 0:0:0:0 ] &&
	update_m3_repair_barriers_valid && update_m3_archive_unchanged &&
	[ "${BACKUP_READY:-0}:${UPDATE_BACKUP_ARCHIVE_OK:-0}" = 1:1 ] &&
	[ "$UPDATE_BACKUP_FINAL" = "$cached/$UPDATE_BACKUP_ID" ] &&
	[ -n "${UPDATE_M3_ORIGINAL_BACKUP_SHA256:-}" ] && [ -n "${UPDATE_M3_ORIGINAL_META_SHA256:-}" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
	[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] &&
		update_m3_publication_original_valid && update_m3_repair_input_fixture_valid || return 1
	sync_scope=cache
	if { ! update_m3_publication_recovery_ready && ! update_m3_recovery_upgrade recover; } ||
	   ! MERVLAN_RECOVERY_BACKUP_ROOT="$cached" MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
	      MERVLAN_RECOVERY_TMP_ROOT="$TMP_BASE" MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" \
	      "$cached/recover.sh" check "$UPDATE_BACKUP_ID" >/dev/null 2>&1; then
		update_m3_publication_refuse; return 1
	fi
	update_m3_repair_input_fixture_valid || { update_m3_publication_refuse; return 1; }

	# Change only the controller's state API, after all old-version preparation
	# and delegation have finished. The private original files stay intact.
	unset LIB_UPDATE_STATE_LOADED
	if ! . "$cached/update_state.sh"; then update_m3_publication_refuse; return 1; fi
	readonly LIB_UPDATE_STATE_LOADED
	journal_hash=$(update_m3_sha256 "$MERV_UPDATE_JOURNAL") || return 1
	quiesce_hash=$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE") || return 1
	candidate="$MERV_STATE_ROOT/update.prepare.$journal_hash.$quiesce_hash"
	sync_scope=candidate
	case "$scenario" in candidate-failure-*)
		candidate_fault=${scenario#candidate-failure-}
		case "$candidate_fault" in
			write)
				printf() {
					case "$candidate_fault:$1" in write:*format=2*combined_run=*) return 1 ;; esac
					command printf "$@"
				}
				;;
			rename)
				mv() {
					case "$candidate_fault:$1:$2" in rename:*update.prepare.*.tmp.*:*update.prepare.*) return 1 ;; esac
					command mv "$@"
				}
				;;
		esac
		if update_m3_persist_prepared_candidate; then fail 'candidate failure unexpectedly succeeded'; fi
		sync_scope=normal
		update_m3_publication_classify
		[ "$UPDATE_M3_PUBLICATION_STATE" = format-1-backup ] &&
		[ "$(sed -n '1p' "$MERV_UPDATE_JOURNAL")" = format=1 ] &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$journal_hash" ] &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] &&
		[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
		[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] || fail 'candidate failure changed original evidence'
		case "$candidate_fault" in
			sync-after)
				[ -f "$candidate" ] && update_m3_prepared_candidate_valid "$candidate" || fail 'post-rename sync failure lost candidate evidence' ;;
			*)
				update_path_absent_authoritative "$candidate" || fail 'pre-rename candidate failure left a candidate' ;;
		esac
		if find "$MERV_STATE_ROOT" -maxdepth 1 -name 'update.prepare.*.tmp.*' -print | grep .; then
			fail 'candidate failure left a temporary file'
		fi
		reject update_m3_record_publication_boundary prepared
		[ "${UPDATE_M3_PUBLICATION_BLOCKED:-0}" = 0 ] || fail 'failed candidate write unexpectedly crossed the publication boundary'
		assert_original
		printf 'PASS candidate %s failure retained canonical format 1 and original evidence\n' "$candidate_fault"
		exit 0
		;;
	esac
	if ! update_m3_repair_barriers_valid || ! update_m3_archive_unchanged ||
	   ! update_m3_persist_prepared_candidate; then
		update_m3_publication_refuse; return 1
	fi
	candidate_hash=$(update_m3_sha256 "$candidate") || { update_m3_publication_refuse; return 1; }
	update_m3_prepared_candidate_valid "$candidate" || { update_m3_publication_refuse; return 1; }
	# The fixture provides isolated inputs and the verification receipt. Use
	# the actual boundary for transition, readback and candidate retirement.
	update_m3_repair_input_valid() { update_m3_repair_input_fixture_valid; }
	update_m3_hold_clear() { return 0; } # Hold is covered by the paired predicate contract.
	(umask 077; mkdir -p "$_update_private_dir/repair-input/delegation/admitted") || return 1
	UPDATE_M3_REPAIR_CHILD_ACTIVE=0 UPDATE_RC3_REPAIR_MODE=0 UPDATE_M3_VERIFY_MODE=adaptive
	UPDATE_M3_VERIFY_JOURNAL=$journal_hash
	UPDATE_M3_VERIFY_BINDING=$(update_m3_verify_binding "$quiesce_hash") || return 1
	case "$scenario" in boundary-retirement-rm|boundary-retirement-sync)
		boundary_retirement_candidate=$candidate
		sync_scope=normal
		if [ "$scenario" = boundary-retirement-rm ]; then
			rm() {
				case "$*" in "-f $boundary_retirement_candidate") return 1 ;; esac
				command rm "$@"
			}
		fi
		if update_m3_record_publication_boundary prepared; then fail 'boundary unexpectedly retired candidate'; fi
		merv_update_journal_state &&
		[ "$MERV_UPDATE_JOURNAL_FORMAT:$MERV_UPDATE_COMBINED_STATE" = 2:prepared ] &&
		[ "$UPDATE_M3_PUBLICATION_STATE:${UPDATE_M3_PUBLICATION_BLOCKED:-0}:$UPDATE_RECOVERY_REQUIRED" = prepared:1:1 ] ||
			fail "retirement refusal classification format=${MERV_UPDATE_JOURNAL_FORMAT:-unset} state=${MERV_UPDATE_COMBINED_STATE:-unset} pub=${UPDATE_M3_PUBLICATION_STATE:-unset} blocked=${UPDATE_M3_PUBLICATION_BLOCKED:-unset} recovery=${UPDATE_RECOVERY_REQUIRED:-unset}"
		[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$candidate_hash" ] &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] || fail 'retirement failure changed canonical evidence'
		case "$scenario" in
			boundary-retirement-rm)
				[ -f "$candidate" ] && [ "$(update_m3_sha256 "$candidate")" = "$candidate_hash" ] || fail 'failed rm lost candidate' ;;
			boundary-retirement-sync)
				update_path_absent_authoritative "$candidate" || fail 'post-rm sync failure retained candidate unexpectedly' ;;
		esac
		if update_m3_record_publication_boundary publication-possible; then fail 'blocked boundary allowed publication'; fi
		[ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$candidate_hash" ] &&
		[ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$quiesce_hash" ] || fail 'retry changed prepared evidence'
		assert_original
		printf 'PASS actual publication boundary retained evidence after candidate retirement %s failure\n' "${scenario#boundary-retirement-}"
		exit 0
		;;
	esac
	if [ "$scenario" = contract ]; then
		merv_update_combined_read "$candidate" || fail 'candidate parse'
		[ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = prepared:0 ] &&
		[ "$MERV_UPDATE_COMBINED_BINDING" = \
		  "$UPDATE_RUN_ID|$TMP_BASE|$UPDATE_M3_ARCHIVE_SHA256|$UPDATE_BACKUP_ID|$UPDATE_M3_ORIGINAL_BACKUP_SHA256|$UPDATE_M3_ORIGINAL_META_SHA256|$$|$MERV_UPDATE_OWNER_START|$MERV_UPDATE_OWNER_NONCE" ] || fail 'candidate owner binding'
		[ "$(LC_ALL=C ls -ld "$candidate" | cut -c1-10)" = -rw------- ] || fail 'candidate mode'
		printf 'format=2\nstate=prepared\n' >"$work/malformed-candidate"
		chmod 600 "$work/malformed-candidate"
		reject update_m3_prepared_candidate_valid "$work/malformed-candidate"
		sed 's/^combined_run=.*/combined_run=stale/' "$candidate" >"$work/stale-candidate"
		chmod 600 "$work/stale-candidate"
		reject update_m3_prepared_candidate_valid "$work/stale-candidate"
		sed 's/^owner_nonce=.*/owner_nonce=stale/' "$candidate" >"$work/owner-candidate"
		chmod 600 "$work/owner-candidate"
		reject update_m3_prepared_candidate_valid "$work/owner-candidate"
	cp "$candidate" "$work/mode-candidate"
		chmod 640 "$work/mode-candidate"
		reject update_m3_prepared_candidate_valid "$work/mode-candidate"
		cp "$MERV_UPDATE_JOURNAL" "$work/bound-journal"
		cp "$MERV_UPDATE_QUIESCE_FILE" "$work/bound-quiesce"
		printf x >>"$MERV_UPDATE_JOURNAL"
		if update_m3_prepared_legacy_valid "$journal_hash" "$quiesce_hash"; then fail 'changed format-1 journal retained candidate binding'; fi
		cp "$work/bound-journal" "$MERV_UPDATE_JOURNAL"
		sed 's/^run_id=.*/run_id=stale/' "$MERV_UPDATE_QUIESCE_FILE" >"$work/stale-quiesce"
		cp "$work/stale-quiesce" "$MERV_UPDATE_QUIESCE_FILE"
		if update_m3_prepared_legacy_valid "$journal_hash" "$quiesce_hash"; then fail 'changed quiesce retained candidate binding'; fi
		cp "$work/bound-quiesce" "$MERV_UPDATE_QUIESCE_FILE"
		cp "$MERV_UPDATE_JOURNAL" "$work/candidate-only-journal"
		if primitive publication-possible; then fail 'candidate alone authorized publication intent'; fi
		cmp -s "$work/candidate-only-journal" "$MERV_UPDATE_JOURNAL" || fail 'candidate-only attempt changed canonical journal'
		rm -f "$work/malformed-candidate" "$work/stale-candidate" "$work/owner-candidate" "$work/mode-candidate" "$work/stale-quiesce"
	fi
	sync_scope=prepared-transition
	sync_count=0
	update_m3_record_publication_boundary prepared || return 1
	sync_scope=normal
}

state_is() {
  merv_update_journal_state && [ "$MERV_UPDATE_JOURNAL_FORMAT" = 2 ] &&
    [ "$MERV_UPDATE_COMBINED_STATE" = "$1" ] || fail "expected $1"
}
expected_status() {
  local expected actual
  expected=$(printf 'combined_state=%s\nbackup_id=%s\n' "$1" "$UPDATE_BACKUP_ID")
  actual=$(cached update-status) || fail "cached status command failed for $1"
  [ "$actual" = "$expected" ] || fail "cached classification $1 got <$actual>"
}
legacy_boot_matrix() {
  local state="$1" bootroot="$work/legacy-$1" quiesce action rc
  mkdir -p "$bootroot/addon/settings" "$bootroot/addon/functions" "$bootroot/state" \
    "$bootroot/locks" "$bootroot/logs"
  cp "$old/mervlan_boot_wrap.sh" "$bootroot/addon/functions/"
  cp "$old/lib_update_state.sh" "$bootroot/addon/settings/"
  cp "$MERV_UPDATE_JOURNAL" "$bootroot/state/update.journal"
  cat >"$bootroot/addon/settings/var_settings.sh" <<'ENV'
TMPDIR="$BOOT_FIXTURE"
LOGDIR="$BOOT_FIXTURE/logs"
LOCKDIR="$BOOT_FIXTURE/locks"
SETTINGS_FILE="$BOOT_FIXTURE/settings.json"
BOOT_SCRIPT="$MERV_BASE/functions/mervlan_boot.sh"
. "$BOOT_REPO/settings/lib_identity.sh"
. "$BOOT_REPO/settings/lib_owner_lock.sh"
ENV
  cat >"$bootroot/addon/settings/log_settings.sh" <<'LOG'
info() { :; }
warn() { :; }
error() { :; }
LOG
  printf '%s\n' 'json_get_flag() { printf "0\n"; }' >"$bootroot/addon/settings/lib_json.sh"
  printf ':\n' >"$bootroot/addon/settings/lib_mervqt.sh"
  cat >"$bootroot/addon/install.sh" <<'ACTION'
#!/bin/sh
printf '%s\n' install >>"$BOOT_FIXTURE/actions"
ACTION
  cat >"$bootroot/addon/functions/mervlan_boot.sh" <<'ACTION'
#!/bin/sh
printf '%s\n' "$1" >>"$BOOT_FIXTURE/actions"
ACTION
  chmod 700 "$bootroot/addon/install.sh" "$bootroot/addon/functions/mervlan_boot.sh"
  "$shell" -c '
    . "$1/settings/lib_identity.sh"
    . "$1/settings/lib_owner_lock.sh"
    merv_owner_lock_acquire "$2/locks/mervlan_maintenance.lock" 0 0 fixture
  ' dead-owner "$repo" "$bootroot" || fail 'dead owner setup'
  for quiesce in retained missing malformed; do
    case "$quiesce" in
      retained) cp "$MERV_UPDATE_QUIESCE_FILE" "$bootroot/state/update.quiesce" ;;
      missing) rm -f "$bootroot/state/update.quiesce" ;;
      malformed) printf 'damaged\n' >"$bootroot/state/update.quiesce" ;;
    esac
    for action in install shield manager cron; do
      rc=0
      legacy_boot "$bootroot" "$action" || rc=$?
      case "$action" in shield) [ "$rc" = 0 ] ;; *) [ "$rc" = 75 ] ;; esac ||
        fail "intact legacy $state $quiesce $action status $rc"
    done
    [ ! -e "$bootroot/actions" ] || fail 'intact legacy wrapper reached a mutator'
  done
  # A live owner still protects install even if the reader is missing.
  rm "$bootroot/addon/settings/lib_update_state.sh"
  rc=0
  legacy_boot "$bootroot" install || rc=$?
  [ "$rc" -ne 0 ] && [ ! -e "$bootroot/actions" ] || fail 'host missing-reader import'
  # A readable partial file sources successfully without installing any of
  # the optional Update-state functions used by the real wrapper.
  : >"$bootroot/addon/settings/lib_update_state.sh"
  cp "$bootroot/locks/mervlan_maintenance.lock/owner" "$bootroot/dead-owner"
  cp "$UPDATE_MAINTENANCE_LOCK/owner" "$bootroot/locks/mervlan_maintenance.lock/owner"
  rc=0
  legacy_boot "$bootroot" install || rc=$?
  [ "$rc" = 75 ] && [ ! -e "$bootroot/actions" ] || fail 'live legacy owner did not fence install'
  cp "$bootroot/dead-owner" "$bootroot/locks/mervlan_maintenance.lock/owner"
  # After the recorded owner dies, the installed-reader import is optional.
  # Existing service hooks can enter installer projection and cron dispatch
  # even while the journal and any form of quiesce marker still exist.
  for quiesce in retained missing malformed; do
    case "$quiesce" in
      retained) cp "$MERV_UPDATE_QUIESCE_FILE" "$bootroot/state/update.quiesce" ;;
      missing) rm -f "$bootroot/state/update.quiesce" ;;
      malformed) printf 'damaged\n' >"$bootroot/state/update.quiesce" ;;
    esac
    rm -f "$bootroot/actions" "$bootroot/flags/.install_ok"
    legacy_boot "$bootroot" install || fail 'expected harmless projection sentinel'
    legacy_boot "$bootroot" cron || fail 'expected harmless cron sentinel'
    [ "$(cat "$bootroot/actions")" = "$(printf 'install\ncronenable')" ] || fail 'legacy gap not reproduced'
  done
  printf 'PASS legacy %s: intact reader fenced, missing reader failed, empty reader dispatched install and cron after owner death\n' "$state"
}

legacy_boot() {
  BOOT_FIXTURE="$1" BOOT_REPO="$repo" MERV_BASE="$1/addon" MERV_STATE_ROOT="$1/state" \
  "$shell" -c '
    mkdir() {
      if [ "$*" = "-p /tmp/mervlan_tmp/logs" ]; then return 0; fi
      /bin/mkdir "$@"
    }
    . "$0"
  ' "$1/addon/functions/mervlan_boot_wrap.sh" "$2" >"$1/output" 2>&1
}

assert_original() {
  update_m3_publication_original_valid || fail 'original or live tree changed'
  [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
  [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] || fail 'durable original changed'
}
assert_original
cp "$MERV_UPDATE_JOURNAL" "$work/format1-before"
reject update_m3_record_publication_boundary prepared
reject update_m3_record_publication_boundary publication-possible
cmp -s "$work/format1-before" "$MERV_UPDATE_JOURNAL" || fail 'unsupported original changed journal'
update_m3_publication_classify
[ "$UPDATE_M3_PUBLICATION_STATE" = format-1-backup ] || fail 'ordinary state after refusal'
cmp -s "$FROZEN_B0/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh" || fail 'unsupported original changed cache'
cached check "$UPDATE_BACKUP_ID" || fail 'old cache cannot read original'
if [ "$scenario" = contract ]; then
  owner=$MERV_UPDATE_OWNER_NONCE; MERV_UPDATE_OWNER_NONCE=wrong
  reject prepare_fixture_boundary prepared
  MERV_UPDATE_OWNER_NONCE=$owner
  cp "$MERV_UPDATE_QUIESCE_FILE" "$work/quiesce-copy"
  sed 's/^run_id=.*/run_id=other/' "$work/quiesce-copy" >"$MERV_UPDATE_QUIESCE_FILE"
  reject prepare_fixture_boundary prepared
  cp "$work/quiesce-copy" "$MERV_UPDATE_QUIESCE_FILE"
  : >"$MERV_BASE/unexpected"
  reject prepare_fixture_boundary prepared
  rm "$MERV_BASE/unexpected"
  for tree in "$STAGE_DIR" "$input/source/$UPDATE_M3_ARCHIVE_ROOT"; do
    cp "$tree/functions/mervlan_boot_wrap.sh" "$work/target-wrapper"
    cp "$old/mervlan_boot_wrap.sh" "$tree/functions/mervlan_boot_wrap.sh"
    reject update_m3_publication_target_valid
    cp "$work/target-wrapper" "$tree/functions/mervlan_boot_wrap.sh"
  done
  for f in "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta"; do
    cp "$f" "$work/saved"
    printf x >>"$f"
    reject prepare_fixture_boundary prepared
    cp "$work/saved" "$f"
  done
  cp "$ARCHIVE" "$work/archive"
  printf x >>"$ARCHIVE"
  reject prepare_fixture_boundary prepared
  [ "$UPDATE_M3_PREPUBLICATION_READY" = 0 ] || fail 'changed archive did not revoke preparation'
  cp "$work/archive" "$ARCHIVE"
  UPDATE_M3_PREPUBLICATION_READY=1 UPDATE_M3_ORIGINAL_READY=1 UPDATE_M3_SOURCE_READY=1 UPDATE_M3_STAGE_READY=1
  UPDATE_M3_REPAIR_INPUT_READY=1 UPDATE_M3_REPAIR_INPUT_RUN=$UPDATE_RUN_ID
  UPDATE_M3_REPAIR_INPUT_ARCHIVE_SHA256=$UPDATE_M3_ARCHIVE_SHA256
fi
if [ "$scenario" = cache-partial ]; then
  mv() {
    case "${2:-}:${3:-}" in
      "$MERVLAN_BACKUP_DIR"/.recover.sh.*:"$MERVLAN_BACKUP_DIR/recover.sh") return 1 ;;
    esac
    /bin/mv "$@"
  }
  reject prepare_fixture_boundary prepared
  [ "$UPDATE_M3_PUBLICATION_STATE" = format-1-backup ] || fail 'partial cache classification'
  cmp -s "$FROZEN_B0/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh" || fail 'old executable changed'
  cmp -s "$FROZEN_B0/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" || fail 'reader-first order'
  [ -z "$(find "$MERVLAN_BACKUP_DIR" -maxdepth 1 -name '.recover.sh.*' -print)" ] || fail 'failed cache temp was not retired'
  cached check "$UPDATE_BACKUP_ID" || fail 'mixed cache cannot read original'
  # Execute the retained old Recovery format-1 classifier with the B0 reader.
  MERVLAN_RECOVERY_SOURCE_ONLY=1 MERVLAN_RECOVERY_BACKUP_ROOT="$MERVLAN_BACKUP_DIR" \
  MERVLAN_RECOVERY_STATE_ROOT="$MERV_STATE_ROOT" MERVLAN_RECOVERY_ACTIVE_ROOT="$MERV_BASE" \
  "$shell" -c '. "$1"; recovery_load_update_state && recovery_update_recovery_status' recovery "$MERVLAN_BACKUP_DIR/recover.sh" ||
    fail 'mixed pair cannot classify retained format 1'
  reject prepare_fixture_boundary prepared
  assert_original
  exit 0
fi
sync_count=0
sync() {
	if [ "${sync_scope:-normal}" = candidate ]; then
		case "${candidate_fault:-}" in
			sync-before)
				if find "$MERV_STATE_ROOT" -maxdepth 1 -name 'update.prepare.*.tmp.*' -type f -print | grep . >/dev/null; then return 1; fi ;;
			sync-after)
				if [ -n "${candidate:-}" ] && [ -f "$candidate" ] &&
				   ! find "$MERV_STATE_ROOT" -maxdepth 1 -name 'update.prepare.*.tmp.*' -type f -print | grep . >/dev/null; then return 1; fi ;;
		esac
		/bin/sync; return $?
	fi
	case "${sync_scope:-normal}" in cache) /bin/sync; return $? ;; esac
	if [ "${scenario:-}" = boundary-retirement-sync ] &&
	   [ -n "${boundary_retirement_candidate:-}" ] && [ ! -e "$boundary_retirement_candidate" ] &&
	   grep -qx format=2 "$MERV_UPDATE_JOURNAL" && grep -qx state=prepared "$MERV_UPDATE_JOURNAL"; then return 1; fi
  sync_count=$((sync_count + 1))
	case "${sync_scope:-normal}:${fault:-none}:$sync_count" in
		prepared-transition:prepared-signal:1) kill -TERM "$$" ;;
		prepared-transition:fail-prepared-before:1|prepared-transition:fail-prepared-after:2) return 1 ;;
		normal:pre:1|normal:post:2|normal:prepared-signal:4) kill -TERM "$$" ;;
		normal:fail-intent-after:2) return 1 ;;
  esac
  /bin/sync
}
case "$scenario" in
  signal-prepared) fault=prepared-signal ;;
  prepared-failure-before|prepared-failure-after)
    case "$scenario" in
      prepared-failure-before) fault=fail-prepared-before; expected=format-1-backup ;;
      *) fault=fail-prepared-after; expected=prepared ;;
    esac
    reject prepare_fixture_boundary prepared
    [ "$UPDATE_M3_PUBLICATION_STATE" = "$expected" ] || fail 'failed prepared classification'
    reject prepare_fixture_boundary prepared
    assert_original
    exit 0 ;;
esac
prepare_fixture_boundary prepared || fail prepared
state_is prepared
expected_status prepared
if [ "$scenario" = contract ]; then legacy_boot_matrix prepared; fi
assert_original
cmp -s "$repo/functions/mervlan_recover.sh" "$MERVLAN_BACKUP_DIR/recover.sh" || fail 'cached executable'
cmp -s "$FROZEN_B0/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" || fail 'cached reader'
reject merv_update_journal_clear
reject merv_update_quiesce_clear
reject merv_update_journal_write other backup ref 0 1 1 0 0 none
reject merv_update_recovery_context_valid
merv_update_mutation_blocked || fail 'ordinary owner bypassed combined fence'
reject update_m3_publication_prepare_recovery
saved_verify_binding=$UPDATE_M3_VERIFY_BINDING
UPDATE_M3_VERIFY_BINDING=stale
reject update_m3_record_publication_boundary publication-possible
UPDATE_M3_VERIFY_BINDING=$saved_verify_binding
[ "$UPDATE_M3_PUBLICATION_STATE" = prepared ] || fail 'prepared fixture classification'
state_is prepared

# The controller can confirm intent after prepared with valid authority.
# Isolate journal-write fault injection through the primitive in those cases.
sync_count=0
case "$scenario" in signal-intent-pre) fault=pre ;; signal-intent-post) fault=post ;; uncertain-sync) fault=fail-intent-after ;; esac
if [ "$scenario" = uncertain-sync ]; then
  reject primitive publication-possible
  update_m3_publication_classify
  [ "$UPDATE_M3_PUBLICATION_STATE" = publication-possible ] || fail 'visible intent misclassified'
  state_is publication-possible
  expected_status publication-possible
  assert_original
  exit 0
fi
if [ "$scenario" = contract ]; then
  update_m3_record_publication_boundary publication-possible || fail intent
else
  primitive publication-possible || fail intent
fi
state_is publication-possible
expected_status publication-possible
reject primitive prepared
reject primitive activation-started
reject update_m3_record_publication_boundary repair-verified

if [ "$scenario" = contract ]; then
  legacy_boot_matrix publication-possible
  cp "$MERV_UPDATE_JOURNAL" "$work/intent"
  for malformed in unsupported downgrade duplicate missing unexpected contradictory truncated nul; do
    case "$malformed" in
      unsupported) sed '1s/2/7/' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      downgrade) sed '1s/2/1/' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      duplicate) sed '3s/.*/combined_run=duplicate/' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      missing) sed '5d' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      unexpected) sed '4s/^tmp_base=/new_key=/' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      contradictory) sed 's/activation_started=0/activation_started=1/' "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      truncated) head -c 92 "$work/intent" >"$MERV_UPDATE_JOURNAL" ;;
      nul) cat "$work/intent" >"$MERV_UPDATE_JOURNAL"; printf '\000' >>"$MERV_UPDATE_JOURNAL" ;;
    esac
    reject merv_update_journal_state
    [ "$MERV_UPDATE_JOURNAL_STATE" = malformed ] || fail "$malformed classification"
    merv_update_journal_requires_safe_boot || fail "$malformed boot gate"
    reject merv_update_journal_clear
    reject cached update-status
    cp "$work/intent" "$MERV_UPDATE_JOURNAL"
  done
  saved_live=$MERV_BASE
  MERV_BASE=$work/damaged
  cp -pR "$saved_live" "$MERV_BASE"
  rm "$MERV_BASE/settings/lib_update_state.sh"
  printf 'touch "%s"\nexit 99\n' "$work/installed-ran" >"$MERV_BASE/settings/var_settings.sh"
  printf 'touch "%s"\nexit 99\n' "$work/installed-ran" >"$MERV_BASE/install.sh"
  mv "$MERV_UPDATE_QUIESCE_FILE" "$work/quiesce-saved"
  expected_status publication-possible
  merv_update_journal_requires_safe_boot || fail 'lost fence without quiesce'
  mv "$work/quiesce-saved" "$MERV_UPDATE_QUIESCE_FILE"
  boot_rc=0
  MERV_BASE="$MERV_BASE" MERV_STATE_ROOT="$MERV_STATE_ROOT" /bin/sh "$repo/functions/mervlan_boot_wrap.sh" install     >"$work/boot-output" 2>&1 || boot_rc=$?
  [ "$boot_rc" = 75 ] && [ ! -e "$work/installed-ran" ] || fail 'unsafe boot'
  reject cached restore "$UPDATE_BACKUP_ID" no
  grep -q 'dedicated recovery procedure' "$work/refuse" || fail 'unsafe ordinary Recovery'
  cp "$old/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
  reject cached update-status
  printf 'touch "%s"\n' "$work/helper-ran" >"$MERVLAN_BACKUP_DIR/update_state.sh"
  reject cached update-status
  [ ! -e "$work/helper-ran" ] || fail 'corrupt cached helper executed'
  cp "$FROZEN_B0/settings/lib_update_state.sh" "$MERVLAN_BACKUP_DIR/update_state.sh"
  mv "$MERV_UPDATE_JOURNAL" "$work/missing-intent"
  reject cached update-status
  mv "$work/missing-intent" "$MERV_UPDATE_JOURNAL"
  cmp -s "$MERV_UPDATE_JOURNAL" "$work/intent" || fail 'recovery changed the journal'
  MERV_BASE=$saved_live
  assert_original
fi

sync_count=0
if [ "$scenario" = signal-verified ]; then fault=post; fi
primitive repair-verified || fail verified
state_is repair-verified; expected_status repair-verified
reject primitive reconciled
sync_count=0
if [ "$scenario" = signal-activation ]; then fault=post; fi
primitive activation-started || fail activation
state_is activation-started; expected_status activation-started
sync_count=0
if [ "$scenario" = signal-recovery ]; then fault=post; fi
primitive recovery-required || fail recovery
state_is recovery-required; expected_status recovery-required
[ "$MERV_UPDATE_JOURNAL_ACTIVATION" = 1 ] || fail 'lost activation boundary'
sync_count=0
if [ "$scenario" = signal-terminal ]; then fault=post; fi
primitive reconciled || fail reconciled
state_is reconciled; expected_status reconciled
[ "$MERV_UPDATE_JOURNAL_STATE" = completed ] || fail 'terminal classification'
reject merv_update_journal_clear
reject merv_update_quiesce_clear
[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
[ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] || fail original
DRIVER

for scenario in contract cache-partial candidate-failure-write candidate-failure-sync-before \
	  candidate-failure-sync-after candidate-failure-rename prepared-failure-before prepared-failure-after uncertain-sync \
	  boundary-retirement-rm boundary-retirement-sync signal-prepared signal-intent-pre signal-intent-post signal-verified signal-activation signal-recovery signal-terminal; do
	case "$filter:$scenario" in
		all:*) ;;
		preparation:contract|preparation:cache-partial|preparation:candidate-failure-*|preparation:prepared-failure-*) ;;
		retirement:boundary-retirement-*) ;;
		*) continue ;;
	esac
  work=$root/$scenario
  mkdir "$work"
  rc=0
  "$interpreter" -c '
    set -eu
    dir=/tmp/mervlan-update-controller.$$.$(/bin/date +%s%N)
    (umask 077; mkdir "$dir")
    cat "$1/helpers" "$1/driver" >"$dir/controller.sh"
    exec "$2" "$dir/controller.sh" "$3" "$4" "$5" "$1" "$2"
  ' fixture "$root" "$interpreter" "$repo" "$work" "$scenario" || rc=$?
	case "$scenario" in
		contract|cache-partial|candidate-failure-*|prepared-failure-*|uncertain-sync|boundary-retirement-*) [ "$rc" = 0 ] ;;
    signal-*) [ "$rc" = 143 ] ;;
  esac || { printf '%s exit=%s\n' "$scenario" "$rc" >&2; exit 1; }
  if [ "$rc" = 143 ]; then
    case "$scenario" in
      signal-prepared) expected=required ;;
      signal-intent-pre) expected=prepared ;;
      signal-intent-post) expected=publication-possible ;;
      signal-verified) expected=repair-verified ;;
      signal-activation) expected=activation-started ;;
      signal-recovery) expected=recovery-required ;;
      signal-terminal) expected=reconciled ;;
    esac
    result=$(MERVLAN_RECOVERY_BACKUP_ROOT="$work/backups" MERVLAN_RECOVERY_STATE_ROOT="$work/state" \
      MERVLAN_RECOVERY_ACTIVE_ROOT="$work/live" "$work/backups/recover.sh" update-status)
    printf '%s\n' "$result" | grep -Eq "^(combined_state|ordinary_update_recovery)=$expected$"
    [ -f "$work/locks/mervlan_maintenance.lock/owner" ] && [ -f "$work/backups/mervlan.backup.fixture.tar.gz" ]
  fi
  printf 'PASS %s\n' "$scenario"
done

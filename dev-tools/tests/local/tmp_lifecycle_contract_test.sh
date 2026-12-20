#!/bin/sh
# GROUP=CORE
# COLLISION=0
# Contract coverage for RAM-backed temporary workspaces used by supported
# installer, update, Sync Nodes, Execute, collection, repair, backup, and
# recovery flows. User-selected tarball staging is intentionally excluded:
# that archive is retained by contract for a later install/update.

set -eu

TEST_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
MERV_BASE=$(CDPATH= cd -- "$TEST_DIR/../../.." && pwd)

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
require() { grep -Fq "$2" "$MERV_BASE/$1" || fail "$3"; }

require install.sh 'cleanup_install_download_work()' 'installer-owned tarball workspace cleanup helper missing'
require install.sh "trap 'installer_tarball_exit_handler' EXIT" 'tarball install lacks EXIT cleanup'
require install.sh 'cleanup_install_download_work >/dev/null 2>&1 || :' 'tarball EXIT handler does not clean internal workspace'
require functions/update_mervlan.sh 'trap update_cleanup_on_exit EXIT' 'Update lacks status-propagating temporary workspace EXIT cleanup'
require functions/update_mervlan.sh 'rm -rf "$TMP_BASE"' 'Update does not remove its temporary workspace'
require functions/update_mervlan.sh 'UPDATE_PRESERVE_TMP' 'Update does not retain failed cleanup evidence explicitly'
require functions/update_mervlan.sh 'update_prior_tmp_workspaces_clear()' 'Update does not stop on a prior updates.* workspace'
require functions/update_mervlan.sh 'mkdir "$TMP_BASE"' 'Update does not allocate its PID workspace exclusively'
require functions/sync_nodes.sh "trap '_cleanup_sync_tmp' EXIT" 'Sync Nodes lacks temporary breadcrumb cleanup'
require functions/sync_nodes.sh '_sync_endpoint_map' 'Sync Nodes does not own endpoint-map cleanup'
require functions/execute_nodes.sh "trap 'execute_nodes_progress_cleanup' EXIT" 'Execute Nodes lacks EXIT cleanup'
require functions/collect_clients.sh 'trap '\''cleanup_collect; _collect_exit_final=$?; trap - EXIT; exit "$_collect_exit_final"'\'' EXIT' 'client collection lacks status-propagating EXIT cleanup'
require functions/ssh_hostkey_probe.sh "trap '_shkp_cleanup' EXIT" 'SSH probe lacks EXIT cleanup'
require functions/update_mervlan_repair.sh 'trap cleanup 0' 'Repair lacks status-aware workspace cleanup'
require functions/update_mervlan_repair.sh 'rm -rf "$WORK"' 'Repair does not remove its private successful workspace'
require functions/update_mervlan_repair.sh 'status EVIDENCE "temporary workspace retained=$WORK"' 'Repair does not retain failed-workspace evidence'
require functions/update_mervlan_repair.sh "trap 'exit 129' HUP" 'Repair lacks HUP cleanup through EXIT'
require functions/update_mervlan_repair.sh "trap 'exit 130' INT" 'Repair lacks INT cleanup through EXIT'
require functions/update_mervlan_repair.sh "trap 'exit 143' TERM" 'Repair lacks TERM cleanup through EXIT'
require functions/mervlan_backup.sh 'trap mb_exit EXIT' 'backup lacks workspace EXIT handler'
require functions/mervlan_backup.sh 'mb_cleanup "$_mb_operation_rc"' 'backup EXIT handler does not clean its workspace'
require functions/mervlan_recover.sh 'trap recovery_cleanup EXIT' 'recovery lacks workspace cleanup'
require settings/lib_progress.sh 'MERV_PROGRESS_MAX_FILES:=64' 'progress artifact retention bound missing'
require settings/lib_progress.sh 'merv_progress_prune()' 'progress artifact pruning helper missing'
require settings/lib_action_ack.sh '_aa_keep=64' 'action acknowledgement retention bound missing'
require functions/mervlan_boot.sh 'Could not remove temporary rendered template' 'boot template cleanup failure is not surfaced'
require templates/mervlan_templates.sh 'rm -f "$tmp" "$tmp_raw"' 'template renderer temporary cleanup missing'
require settings/mac_shield_snapshot.sh 'merv_nvram_inventory_prune_stale()' 'NVRAM inventory stale-artifact pruner missing'
require functions/heal_event.sh 'merv_nvram_inventory_invalidate >/dev/null 2>&1 || _heal_cron_start=' 'heal exit must invalidate uncached NVRAM inventory and suppress the cron stamp on failure'
require functions/heal_event.sh 'merv_nvram_inventory_prune_stale >/dev/null 2>&1 || _heal_cron_start=' 'heal cron must prune stale NVRAM inventory and suppress the cron stamp on failure'
require functions/post_apply_worker.sh 'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :' 'observation worker cleanup does not invalidate NVRAM inventory'
require functions/mervlan_manager.sh 'merv_iface_vid_cache_disable >/dev/null 2>&1 || :' 'manager exit cleanup does not disable NVRAM inventory cache'

test_logs=$(mktemp -d)
trap 'rm -rf "$test_logs"' EXIT
LOGROOT=$test_logs
unset LOG_chan_cli LOG_chan_vlan LOG_MAX_LINES LOG_MAX_BYTES
. "$MERV_BASE/settings/log_settings.sh"
for log in "$LOG_chan_vlan" "$LOG_chan_cli" "$LOGROOT/other.log"; do
  awk 'BEGIN { for (i=1; i<=11000; i++) printf "%05d\n", i }' >"$log"
done
log_maintain_all
[ "$(wc -l <"$LOG_chan_vlan")" -eq 10000 ] && [ "$(head -n 1 "$LOG_chan_vlan")" = 01001 ] || fail 'VLAN line retention'
for log in "$LOG_chan_cli" "$LOGROOT/other.log"; do
  [ "$(wc -l <"$log")" -eq 2000 ] && [ "$(head -n 1 "$log")" = 09001 ] || fail 'CLI/other line retention'
done
printf 'PASS: VLAN retains 10000 lines, CLI and other logs retain 2000 lines\n'
for log in "$LOG_chan_vlan" "$LOG_chan_cli" "$LOGROOT/other.log"; do
  awk 'BEGIN { for (i=1; i<=1500; i++) printf "%04d %1994s\n", i, "" }' >"$log"
done
log_maintain_all
for log in "$LOG_chan_vlan" "$LOG_chan_cli" "$LOGROOT/other.log"; do
  case "$log" in "$LOG_chan_vlan") expected=2096000; first='0453 ' ;; *) expected=1048000; first='0977 ' ;; esac
  [ "$(wc -c <"$log")" -eq "$expected" ] && [ "$(head -c 5 "$log")" = "$first" ] &&
    [ "$(tail -n 1 "$log" | cut -c1-4)" = 1500 ] || fail 'byte retention or line boundary'
done
printf 'PASS: 2096000 VLAN bytes and 1048000 CLI/other bytes retained as complete lines\n'
printf 'one\ntwo\nthree\n' >"$LOG_chan_vlan"
cp "$LOG_chan_vlan" "$LOG_chan_cli"
LOG_MAX_LINES=0 LOG_MAX_BYTES=8 log_maintain_all
[ "$(cat "$LOG_chan_vlan")" = three ] && cmp -s "$LOG_chan_vlan" "$LOG_chan_cli" || fail 'global override / disabled line limit'
printf 'one\ntwo\nthree\n' >"$LOG_chan_vlan"
LOG_MAX_LINES=2 LOG_MAX_BYTES=0 log_maintain_all
[ "$(wc -l <"$LOG_chan_vlan")" -eq 2 ] || fail 'global override / disabled byte limit'
printf 'PASS: existing global overrides and zero-limit semantics\n'
printf 'TMP_LIFECYCLE_CONTRACT_OK\n'
